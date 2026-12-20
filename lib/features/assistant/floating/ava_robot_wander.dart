import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size;

import 'package:flutter/material.dart' show IconData, Icons;

import '../../../core/theme/ava_tokens.dart' show AvaLight;
import '../../supermarket/domain/sm_holiday.dart' show HolidayOccasion, nextOccasionDate, smTashkentDate;

/// Робот 1-босқичи (эга 2026-12-20, «маъқул, роботни биринчи босқичдан бошла»; тасдиқланган намуна
/// `ava_robot_live.html`) — соф мантиқ (тест учун).
///
/// Бош экранда эркин юриш — ВАҚТ бўйича такрорланадиган давра (эга 2026-12-20, аниқлаштириш: «10 секунд бўлса шу
/// вақтнинг … ида экран периметри бўйича мўралаб юрсин, қолган … вақт давомида экран бўйлаб сузиб юрсин»; кейин —
/// «8 с / 2 с», «периметр бўйлаб доим мўралаб»): [kAvaWanderCycle] нинг [kAvaWanderEdgeShare] қисмида робот хавфсиз
/// оралиқ периметри ([AvaWanderLoop]) бўйлаб ТЎХТОВСИЗ сирпанади ва доим мўралаш ҳолатида: чап/ўнг четда ярим
/// яширинган ва ичкарига қия; оралиқнинг тепа чегарасида ҳам худди шундай — ярим яширинган (чегара чизиғи ортида,
/// чизиқдан юқориси чизилмайди) ва бироз қия, пастга қараб (эга 2026-12-20: «тескари осилиш йўқ»); пастки чегарасида —
/// эгилиб; бурчакларда қиялик силлиқ айланади. Қолган вақтда — экран ичидан бошқа томонга сузиб ўтади (тўлиқ
/// кўринади). Тепа 120 px ва пастки 150 px (хавфсиз оралиқ) — ўзгармайди.

/// Давра (эга 2026-12-20: «8 с / 2 с»).
const kAvaWanderCycle = Duration(seconds: 10);

/// Даврнинг периметр бўйлаб мўралаш улуши (қолгани — экран устида сузиш).
const kAvaWanderEdgeShare = 0.8;

double get kAvaWanderCycleSeconds => kAvaWanderCycle.inMicroseconds / 1e6;

/// Периметр қисми (8 с) ва сузиш қисми (2 с), сонияларда.
double get kAvaWanderEdgeSeconds => kAvaWanderCycleSeconds * kAvaWanderEdgeShare;
double get kAvaWanderFloatSeconds => kAvaWanderCycleSeconds - kAvaWanderEdgeSeconds;

/// Периметр бўйлаб тезлик (px/с) — секин сирпаниш.
const kAvaWanderSpeed = 60.0;

/// Дам олиш жойидан периметрга ўтиш ва «четдан чиқиб келиш» ҳаракати.
const kAvaWanderEnter = Duration(milliseconds: 600);
const kAvaWanderMove = Duration(milliseconds: 1200);

/// Чап/ўнг четда роботнинг кўринадиган қисми («ярим яширинган») ва ичкарига қиялиги (намунада 18°).
const kAvaWanderEdgeVisible = 0.6;
const kAvaWanderEdgeTilt = math.pi / 10;

/// Оралиқ тепасида — ён четлардагидек ярим яширинган ва бироз қия (эга 2026-12-20: тескари осилиш ЙЎҚ); пастида —
/// эгилиш (намунадаги `peekB`, −8°).
const kAvaWanderTopTilt = kAvaWanderEdgeTilt;
const kAvaWanderBottomTilt = -math.pi / 22.5;

/// Бурчакда қиялик шу масофада (px) силлиқ алмашади.
const kAvaWanderCorner = 70.0;

enum AvaWanderKind { edgeLeft, edgeRight, edgeTop, edgeBottom, float }

/// Ҳолат: робот квадратининг чап-юқори нуқтаси (экранда) ва қиялиги (радиан, соат йўналишида).
class AvaWanderStep {
  const AvaWanderStep(this.kind, this.at, this.tilt);

  final AvaWanderKind kind;
  final Offset at;
  final double tilt;

  bool get edge => kind != AvaWanderKind.float;

  @override
  String toString() => 'AvaWanderStep(${kind.name}, $at, $tilt)';
}

double _wrapAngle(double a) {
  var x = (a + math.pi) % (2 * math.pi);
  if (x < 0) x += 2 * math.pi;
  return x - math.pi;
}

/// Бурчакни энг қисқа йўл билан алмаштириш ([a] → [b], `t` 0…1).
double avaLerpAngle(double a, double b, double t) => a + _wrapAngle(b - a) * t;

/// Хавфсиз оралиқ периметри — эга 2026-12-20 «робот экраннинг тепа қисмида юрмасин»: ТЕПА ТОМОН ЙЎҚ, «U» йўл:
/// чап чет (тепадан пастга) → паст (чапдан ўнгга) → ўнг чет (пастдан тепага); учига етганда орқага қайтади
/// ([wrap] — бориб-келиш). Чап/ўнг — экран четидан ярим чиқиб ([kAvaWanderEdgeVisible]); паст — [lane] пасти (пастки
/// 150 px дан юқорида); вертикал четлар [laneTop] дан пастда (тепа 120 px га кирмайди). Бош экранда [lane] тепаси —
/// қидирув остида.
class AvaWanderLoop {
  AvaWanderLoop({required this.size, required ({double top, double bottom}) lane, required this.robot, this.margin = 12})
      : hidden = (1 - kAvaWanderEdgeVisible) * robot,
        laneTop = lane.top,
        top = lane.top,
        bottom = math.max(lane.top, lane.bottom);

  final Size size;
  final double robot;
  final double margin;
  final double hidden;

  /// Хавфсиз оралиқ тепаси (кесиш чизиғи).
  final double laneTop;

  /// Вертикал четларнинг тепаси (= [laneTop]; тепа томон йўқ).
  final double top;
  final double bottom;

  double get left => -hidden;
  double get right => size.width - robot + hidden;
  double get _w => right - left;
  double get _h => bottom - top;

  /// «U» йўл узунлиги: чап + паст + ўнг.
  double get length => 2 * _h + _w;

  /// Бориб-келиш: `d` ни [0, length] га келтиради (учига етгач орқага қайтади, тепадан ўтмайди).
  double wrap(double d) {
    final l = length;
    if (l <= 0) return 0;
    final p = 2 * l;
    var x = d % p;
    if (x < 0) x += p;
    return x > l ? p - x : x;
  }

  static const _tilts = [kAvaWanderEdgeTilt, kAvaWanderBottomTilt, -kAvaWanderEdgeTilt];
  static const _kinds = [AvaWanderKind.edgeLeft, AvaWanderKind.edgeBottom, AvaWanderKind.edgeRight];

  /// Йўлдаги [d] нуқта: жой, қиялик (бурчакда силлиқ) ва томон.
  AvaWanderStep point(double d) {
    final w = _w, h = _h;
    final x = wrap(d);
    final int side;
    final double u, len;
    final Offset at;
    if (x < h) {
      side = 0;
      u = x;
      len = h;
      at = Offset(left, top + x);
    } else if (x < h + w) {
      side = 1;
      u = x - h;
      len = w;
      at = Offset(left + u, bottom);
    } else {
      side = 2;
      u = math.min(x - h - w, h);
      len = h;
      at = Offset(right, bottom - u);
    }
    final base = _tilts[side];
    final cz = math.min(kAvaWanderCorner, len / 2);
    var tilt = base;
    // Бурчак фақат чап↔паст ва паст↔ўнг орасида; «U» нинг тепа учларида қўшни томон йўқ.
    if (cz > 0 && u < cz && side > 0) {
      tilt = avaLerpAngle(_tilts[side - 1], base, 0.5 + 0.5 * u / cz);
    } else if (cz > 0 && len - u < cz && side < 2) {
      tilt = avaLerpAngle(_tilts[side + 1], base, 0.5 + 0.5 * (len - u) / cz);
    }
    return AvaWanderStep(_kinds[side], at, tilt);
  }

  /// [p] (робот чап-юқори нуқтаси) га энг яқин йўл нуқтасининг масофаси.
  double nearest(Offset p) {
    final x = p.dx.clamp(left, right).toDouble();
    final y = p.dy.clamp(top, bottom).toDouble();
    final dLeft = x - left, dBottom = bottom - y, dRight = right - x;
    final m = [dLeft, dBottom, dRight].reduce(math.min);
    if (m == dLeft) return y - top;
    if (m == dBottom) return _h + (x - left);
    return _h + _w + (bottom - y);
  }
}

/// Битта давра режаси: периметрда [start] дан [dir] йўналишда сирпаниш, кейин [control] орқали [floatTo] га сузиш.
class AvaWanderCycle {
  const AvaWanderCycle({
    required this.loop,
    required this.start,
    required this.dir,
    required this.floatTo,
    required this.control,
  });

  final AvaWanderLoop loop;
  final double start;
  final int dir;
  final double floatTo;
  final Offset control;

  /// Периметр қисми охиридаги масофа (сузиш шу ердан бошланади).
  double get edgeEnd => start + dir * kAvaWanderSpeed * kAvaWanderEdgeSeconds;
}

/// Янги давра: йўналиш тасодифий; сузиш — периметрнинг қарама-қаршироқ томонига (35–65 % узоқда), экран ичидаги
/// тасодифий нуқта орқали (хавфсиз оралиқ ичида).
AvaWanderCycle avaWanderCycle(math.Random rng, AvaWanderLoop loop, {required double start}) {
  final dir = rng.nextBool() ? 1 : -1;
  final end = start + dir * kAvaWanderSpeed * kAvaWanderEdgeSeconds;
  // «U» йўлда (бориб-келиш) масофа қўшиш акс этиб яқин жойга қайтиши мумкин — шунинг учун йўл бўйлаб
  // 35–65 % олдинга, айланма тарзда (0…length ичида) танланади: ҳар доим бошқа жой.
  final l = loop.length;
  final e = loop.wrap(end);
  final floatTo = l <= 0 ? 0.0 : (e + l * (0.35 + 0.3 * rng.nextDouble())) % l;
  final xMin = loop.margin;
  final xMax = math.max(xMin, loop.size.width - loop.margin - loop.robot);
  final control = Offset(
    xMin + rng.nextDouble() * (xMax - xMin),
    loop.laneTop + rng.nextDouble() * (loop.bottom - loop.laneTop),
  );
  return AvaWanderCycle(loop: loop, start: loop.wrap(start), dir: dir, floatTo: floatTo, control: control);
}

double _ease(double t) => (1 - math.cos(math.pi * t.clamp(0.0, 1.0))) / 2;

/// Давранинг [seconds] пайтидаги ҳолати: 0…8 с — периметрда (доим мўралаб), 8…10 с — сузиш (силлиқ, тўлиқ кўринади).
/// Давра охирида робот кейинги давра бошида ([AvaWanderCycle.floatTo]) туради — ҳаракат узилмайди.
AvaWanderStep avaWanderPose(AvaWanderCycle c, double seconds) {
  final s = seconds.clamp(0.0, kAvaWanderCycleSeconds).toDouble();
  final edge = kAvaWanderEdgeSeconds;
  if (s < edge) return c.loop.point(c.start + c.dir * kAvaWanderSpeed * s);
  final k = _ease((s - edge) / kAvaWanderFloatSeconds);
  final a = c.loop.point(c.edgeEnd);
  final b = c.loop.point(c.floatTo);
  final m = 1 - k;
  final at = a.at * (m * m) + c.control * (2 * m * k) + b.at * (k * k);
  final tilt = k < 0.5 ? avaLerpAngle(a.tilt, 0, k * 2) : avaLerpAngle(0, b.tilt, (k - 0.5) * 2);
  return AvaWanderStep(AvaWanderKind.float, at, tilt);
}

/// «Четдан чиқиб келиш» (бош экранга қайтганда): робот ўз томонидаги экран четидан ярим чиқиб, қия ([from]) —
/// ўша баландликда оддий жойига ([to]) киради; кейин бир марта сакраш + қўл силкитиш.
({AvaWanderStep from, AvaWanderStep to}) avaWanderEntrance({
  required Size size,
  required bool right,
  required double top,
  required double robot,
  double margin = 12,
}) {
  final hidden = (1 - kAvaWanderEdgeVisible) * robot;
  final from = right
      ? AvaWanderStep(AvaWanderKind.edgeRight, Offset(size.width - robot + hidden, top), -kAvaWanderEdgeTilt)
      : AvaWanderStep(AvaWanderKind.edgeLeft, Offset(-hidden, top), kAvaWanderEdgeTilt);
  final to = AvaWanderStep(AvaWanderKind.float, Offset(right ? size.width - margin - robot : margin, top), 0);
  return (from: from, to: to);
}

/// Кун вақтига кўра кўриниш (эга 2026-12-20, Тошкент вақти UTC+5): 04:00–10:59 тонг (ёруғ нур), 11:00–17:59 оддий,
/// 18:00–22:59 кеч (бир оз хира), 23:00–03:59 тун (кўзлар уйқусираган).
enum AvaRobotLook { morning, day, evening, night }

AvaRobotLook avaRobotLookAt(DateTime now) {
  final h = now.toUtc().add(const Duration(hours: 5)).hour;
  if (h >= 4 && h < 11) return AvaRobotLook.morning;
  if (h >= 11 && h < 18) return AvaRobotLook.day;
  if (h >= 18 && h < 23) return AvaRobotLook.evening;
  return AvaRobotLook.night;
}

/// Кичик белги (роботни ёпмайди): тонг — қуёш, кеч — ой, тун — уйқу; кун — йўқ. Material иконкалари ва AVA ранглари
/// (эмодзи эмас — Android ва вебда бир хил чизилади; вебда эмодзи шрифти юкланмаса бўш катак чиқарди).
({IconData icon, Color color})? avaRobotLookBadge(AvaRobotLook look) => switch (look) {
      AvaRobotLook.morning => (icon: Icons.wb_sunny_rounded, color: AvaLight.brand),
      AvaRobotLook.evening => (icon: Icons.nightlight_round, color: AvaLight.brandText),
      AvaRobotLook.night => (icon: Icons.bedtime_rounded, color: AvaLight.ink2),
      AvaRobotLook.day => null,
    };

/// Байрам қалпоғи (эга 2026-12-20, 5-банд): бугун (Тошкент) байрам саватчаси календаридаги байрам куними — илова
/// аллақачон юклаган каталог ([occasions]; янги ўқиш йўқ). Туғилган кунлар — йўқ.
bool avaHolidayToday(Iterable<HolidayOccasion> occasions, DateTime now) {
  final today = smTashkentDate(now.toUtc());
  for (final o in occasions) {
    if (o.isBirthday || !o.isOn) continue;
    final d = nextOccasionDate(o, today);
    if (d != null && d.year == today.year && d.month == today.month && d.day == today.day) return true;
  }
  return false;
}
