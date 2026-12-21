import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size;

import 'package:flutter/material.dart' show IconData, Icons;

import '../../../core/theme/ava_tokens.dart' show AvaLight;
import '../../supermarket/domain/sm_holiday.dart' show HolidayOccasion, nextOccasionDate, smTashkentDate;

/// Робот 1-босқичи (эга 2026-12-20, «маъқул, роботни биринчи босқичдан бошла»; тасдиқланган намуна
/// `ava_robot_live.html`) — соф мантиқ (тест учун).
///
/// Бош экранда эркин юриш (эга 2026-12-20, релиз 154: «ўнг ва чап деворларда мўралаб тепа/паст юрса етарли, тепа-паст
/// юрганида секинроқ ҳаракатлансин ва … қўлларининг деворда ушлаб юргани …, экран устидан чапдан ўнгга (ўнгдан чапга)
/// сузиб ўтиш тезроқ бўлсин, гўёки сакраб ўтса ҳам майли») — вақт бўйича давра [kAvaWanderCycle]:
/// * [kAvaWanderWallSeconds] (≈19 с; эга 2026-12-22, аввал 9 с) — ФАҚАТ чап ёки ўнг деворда ([AvaWanderWalls]) секин тепага/пастга юради, мўралаш
///   ҳолатида (75 % кўринади, 25 % экран четида яширин, ичкарига қия), оралиқ учларида орқага қайтади; иккита кафт деворни навбат билан ушлаб
///   туради ([avaClimbHands]). Тепа ва пастки томон бўйлаб юриш ЙЎҚ.
/// * [kAvaWanderJumpSeconds] (≈1 с) — бошқа деворга ёй бўйлаб тез сакраб ўтади (кафтлар йўқ), кейин ўша деворда
///   давом этади. Тепа 120 px ва пастки 150 px (хавфсиз оралиқ) — ўзгармайди: ёй ҳам оралиқ тепасидан юқорига
///   чиқмайди.

/// Давра. Эга 2026-12-22: «сакраб ўтишлар сони 50 % га камайтир» — 10 с → 20 с (сакраш 20 сонияда бир марта).
const kAvaWanderCycle = Duration(seconds: 20);

/// Даврнинг деворда юриш улуши (қолгани — бошқа деворга сакраш): 19 с деворда, сакраш аввалгидек 1 с.
const kAvaWanderWallShare = 0.95;

double get kAvaWanderCycleSeconds => kAvaWanderCycle.inMicroseconds / 1e6;

/// Деворда юриш (≈19 с) ва сакраш (≈1 с), сонияларда.
double get kAvaWanderWallSeconds => kAvaWanderCycleSeconds * kAvaWanderWallShare;
double get kAvaWanderJumpSeconds => kAvaWanderCycleSeconds - kAvaWanderWallSeconds;

/// Сакраш ёйининг энг катта баландлиги (px; оралиқ тепасидан юқорига чиқмайди).
const kAvaWanderJumpArc = 70.0;

/// Кафт деворни ушлаб турган пайтдаги йўл (px): бир кафт шунча ушлайди, кейин иккинчиси.
const kAvaWanderGripStroke = 16.0;

/// Дам олиш жойидан деворга ўтиш ва «четдан чиқиб келиш» ҳаракати.
const kAvaWanderEnter = Duration(milliseconds: 600);
const kAvaWanderMove = Duration(milliseconds: 1200);

/// Деворда роботнинг кўринадиган қисми (эга 2026-12-20: «75 % кўриниб, 25 % яширин»; аввал 0,6) ва ичкарига
/// қиялиги (намунада 18°). Кафтлар девор чизиғида ([AvaWanderWalls.left]/[AvaWanderWalls.right] дан ҳисобланади),
/// юз (кўзлар 40–60 % оралиғида) тўлиқ кўринади.
const kAvaWanderEdgeVisible = 0.75;
const kAvaWanderEdgeTilt = math.pi / 10;

enum AvaWanderKind { edgeLeft, edgeRight, float }

/// Ҳолат: робот квадратининг чап-юқори нуқтаси (экранда) ва қиялиги (радиан, соат йўналишида).
class AvaWanderStep {
  const AvaWanderStep(this.kind, this.at, this.tilt);

  final AvaWanderKind kind;
  final Offset at;
  final double tilt;

  /// Деворда (сакраш эмас).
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

/// Иккита девор йўлаги: чап ([left], экран четидан [kAvaWanderEdgeVisible] қисми чиқиб) ва ўнг ([right]); тик оралиқ — [top]…[bottom]
/// (хавфсиз оралиқ: тепа 120 px дан, бош экранда — қидирув остидан; пастки 150 px дан юқорида).
class AvaWanderWalls {
  AvaWanderWalls({required this.size, required ({double top, double bottom}) lane, required this.robot, this.margin = 12})
      : hidden = (1 - kAvaWanderEdgeVisible) * robot,
        top = lane.top,
        bottom = math.max(lane.top, lane.bottom);

  final Size size;
  final double robot;
  final double margin;
  final double hidden;
  final double top;
  final double bottom;

  /// Хавфсиз оралиқ тепаси (кесиш чизиғи).
  double get laneTop => top;
  double get left => -hidden;
  double get right => size.width - robot + hidden;
  double get span => bottom - top;
}

/// Деворда битта бўлак: [t0]…[t1] сонияда баландлик [y0] → [y1] (силлиқ бошланиб, силлиқ тўхтайди); `y0 == y1` —
/// тўхтаб, иккала кафт билан ушлаб туради.
class AvaClimbSeg {
  const AvaClimbSeg(this.t0, this.t1, this.y0, this.y1);

  final double t0;
  final double t1;
  final double y0;
  final double y1;

  bool get pause => y0 == y1;
}

/// Битта давра (эга 2026-12-20, «жонли қаҳрамон»): [rightWall] деворда тасодифий бўлаклар ([segs]: турли масофа,
/// йўналиш, тезлик ва тўхташлар), кейин [takeoffY] дан қўллар билан итарилиб, бошқа деворнинг [jumpToY] баландлигига
/// енгил ёй бўйлаб учиб, деворни ушлаб юмшоқ тўхтайди.
class AvaWanderCycle {
  const AvaWanderCycle({
    required this.walls,
    required this.rightWall,
    required this.segs,
    required this.jumpToY,
  });

  final AvaWanderWalls walls;
  final bool rightWall;
  final List<AvaClimbSeg> segs;
  final double jumpToY;

  double get startY => segs.first.y0;
  double get takeoffY => segs.last.y1;
}

/// Деворда ҳаракат тезлиги оралиғи (px/с) — секин, ҳар бўлакда тасодифий. Эга 2026-12-22: «30 % секин» —
/// аввалги 26…42 нинг 70 %и.
const kAvaWanderClimbSpeedMin = 18.2;
const kAvaWanderClimbSpeedMax = 29.4;

/// Бир бўлакдаги масофа (px) ва тўхташ (с) оралиқлари.
const kAvaWanderClimbMin = 24.0;
const kAvaWanderClimbMax = 130.0;
const kAvaWanderPauseMin = 0.3;
const kAvaWanderPauseMax = 1.0;

/// Сакраш ичида: итарилиш (0…15 %), учиш (15…85 %), қўнганда ушлаб юмшоқ тўхташ (85…100 %).
const kAvaWanderPushShare = 0.15;
const kAvaWanderLandShare = 0.15;

/// Итарилишда деворга босилиш ва қўнганда деворга кириб-қайтиш (px).
const kAvaWanderPushDepth = 6.0;
const kAvaWanderLandOvershoot = 6.0;

/// Янги давра: [rightWall] деворда [startY] дан тасодифий бўлаклар (масофа, йўналиш, тезлик, тўхташ — ҳар сафар
/// бошқача), сакраш — бошқа деворнинг тасодифий баландлигига (ҳаммаси хавфсиз оралиқ ичида).
AvaWanderCycle avaWanderCycle(math.Random rng, AvaWanderWalls walls, {required bool rightWall, required double startY}) {
  final wall = kAvaWanderWallSeconds;
  final segs = <AvaClimbSeg>[];
  var t = 0.0;
  var y = startY.clamp(walls.top, walls.bottom).toDouble();
  var dir = rng.nextBool() ? 1.0 : -1.0;
  double lerp(double a, double b, double r) => a + (b - a) * r;
  while (t < wall - 1e-9) {
    // Ҳаракат: тасодифий масофа ва тезлик; оралиқ четида — орқага.
    final dist = lerp(kAvaWanderClimbMin, kAvaWanderClimbMax, rng.nextDouble());
    final speed = lerp(kAvaWanderClimbSpeedMin, kAvaWanderClimbSpeedMax, rng.nextDouble());
    var target = (y + dir * dist).clamp(walls.top, walls.bottom).toDouble();
    if ((target - y).abs() < kAvaWanderClimbMin / 2) {
      dir = -dir;
      target = (y + dir * dist).clamp(walls.top, walls.bottom).toDouble();
    }
    final need = (target - y).abs() / speed;
    if (need > 1e-6) {
      final dur = math.min(need, wall - t);
      final y1 = y + (target - y) * (dur / need);
      segs.add(AvaClimbSeg(t, t + dur, y, y1));
      t += dur;
      y = y1;
    }
    if (t >= wall - 1e-9) break;
    // Тўхташ: иккала кафт билан ушлаб туради.
    final p = math.min(lerp(kAvaWanderPauseMin, kAvaWanderPauseMax, rng.nextDouble()), wall - t);
    segs.add(AvaClimbSeg(t, t + p, y, y));
    t += p;
    if (rng.nextDouble() < 0.4) dir = -dir;
  }
  if (segs.isEmpty) segs.add(AvaClimbSeg(0, wall, y, y));
  return AvaWanderCycle(
    walls: walls,
    rightWall: rightWall,
    segs: List.unmodifiable(segs),
    jumpToY: walls.top + rng.nextDouble() * walls.span,
  );
}

double _ease(double t) => (1 - math.cos(math.pi * t.clamp(0.0, 1.0))) / 2;

double _easeOut(double t) {
  final u = 1 - t.clamp(0.0, 1.0);
  return 1 - u * u;
}

/// Деворда [seconds] пайтидаги баландлик (бўлаклар бўйича, силлиқ).
double avaClimbY(AvaWanderCycle c, double seconds) {
  for (final s in c.segs) {
    if (seconds <= s.t1) {
      if (s.pause || s.t1 <= s.t0) return s.y0;
      return s.y0 + (s.y1 - s.y0) * _ease((seconds - s.t0) / (s.t1 - s.t0));
    }
  }
  return c.takeoffY;
}

/// Давранинг [seconds] пайтидаги ҳолати: деворда (мўралаб, бўлаклар бўйича) → итарилиш → ёй бўйлаб учиш (тўлиқ
/// кўринади) → бошқа деворни ушлаб юмшоқ тўхташ. Давра охирида робот кейинги давра бошида — ҳаракат узилмайди.
AvaWanderStep avaWanderPose(AvaWanderCycle c, double seconds) {
  final s = seconds.clamp(0.0, kAvaWanderCycleSeconds).toDouble();
  final w = c.walls;
  final wall = kAvaWanderWallSeconds;
  final fromX = c.rightWall ? w.right : w.left;
  final toX = c.rightWall ? w.left : w.right;
  final fromTilt = c.rightWall ? -kAvaWanderEdgeTilt : kAvaWanderEdgeTilt;
  final toTilt = -fromTilt;
  final fromKind = c.rightWall ? AvaWanderKind.edgeRight : AvaWanderKind.edgeLeft;
  final toKind = c.rightWall ? AvaWanderKind.edgeLeft : AvaWanderKind.edgeRight;
  // Девор томони: чап девор — экраннинг чапи (−1), ўнг — ўнги (+1).
  final fromSide = c.rightWall ? 1.0 : -1.0;
  if (s < wall) return AvaWanderStep(fromKind, Offset(fromX, avaClimbY(c, s)), fromTilt);
  final j = (s - wall) / kAvaWanderJumpSeconds;
  final y0 = c.takeoffY;
  if (j < kAvaWanderPushShare) {
    // Итарилиш: қўллар билан деворга босилиб, ундан итарилади.
    final u = j / kAvaWanderPushShare;
    return AvaWanderStep(fromKind, Offset(fromX + fromSide * kAvaWanderPushDepth * math.sin(math.pi * u), y0), fromTilt);
  }
  final landAt = 1 - kAvaWanderLandShare;
  final overX = toX - fromSide * kAvaWanderLandOvershoot;
  if (j < landAt) {
    // Учиш: тез бошланиб, деворга яқинлашганда секинлашади; ёй хавфсиз оралиқ тепасидан юқорига чиқмайди.
    final k = _easeOut((j - kAvaWanderPushShare) / (landAt - kAvaWanderPushShare));
    final arc = math.max(0.0, math.min(kAvaWanderJumpArc, math.min(y0, c.jumpToY) - w.top));
    final at = Offset(fromX + (overX - fromX) * k, y0 + (c.jumpToY - y0) * k - arc * 4 * k * (1 - k));
    final tilt = k < 0.5 ? avaLerpAngle(fromTilt, 0, k * 2) : avaLerpAngle(0, toTilt, (k - 0.5) * 2);
    return AvaWanderStep(AvaWanderKind.float, at, tilt);
  }
  // Қўниш: деворни ушлаб, бироз кириб юмшоқ тўхтайди.
  final u = _easeOut((j - landAt) / kAvaWanderLandShare);
  return AvaWanderStep(toKind, Offset(overX + (toX - overX) * u, c.jumpToY), toTilt);
}

/// Сакраш ичидаги қисм: итарилиш / учиш / қўниш (деворда — `null`).
enum AvaJumpPhase { push, flight, land }

AvaJumpPhase? avaJumpPhase(double seconds) {
  if (seconds < kAvaWanderWallSeconds) return null;
  final j = (seconds - kAvaWanderWallSeconds) / kAvaWanderJumpSeconds;
  if (j < kAvaWanderPushShare) return AvaJumpPhase.push;
  if (j < 1 - kAvaWanderLandShare) return AvaJumpPhase.flight;
  return AvaJumpPhase.land;
}

/// Деворда кафтлар (эга 2026-12-20: «бир қўл деворни маҳкам ушлайди, иккинчиси янги жойга ўтади; кейин алмашади»):
/// иккита кафтнинг робот марказига нисбатан тик силжиши (px) — робот баландлиги [y] бўйича учбурчак тўлқин. Ушлаб
/// турган кафт ЭКРАНДА қимирламайди (`y + rel` ўзгармас — робот ундан ўтиб кетади), иккинчиси янги жойга узатилади;
/// йўналиш ўзгарса ва тўхтаганда ҳам узилмайди.
({double a, double b}) avaClimbHands(double y) {
  const l = kAvaWanderGripStroke;
  double rel(double phase) {
    final f = phase - phase.floorToDouble();
    return f < 0.5 ? l / 2 - 2 * l * f : -l / 2 + 2 * l * (f - 0.5);
  }

  final phase = y / (2 * l);
  return (a: rel(phase), b: rel(phase + 0.5));
}

/// [y] баландликда қайси кафт деворни ушлаб турибди: `true` — биринчиси (a), `false` — иккинчиси (b).
bool avaClimbGripA(double y) {
  final phase = y / (2 * kAvaWanderGripStroke);
  return phase - phase.floorToDouble() < 0.5;
}

/// Давранинг [seconds] пайтидаги кафтлар ва қайси деворда: деворда юришда, итарилишда (кетаётган девор) ва қўнишда
/// (келган девор); учишда — `null` (кафтлар йўқ).
({double a, double b, bool rightWall})? avaClimbHandsAt(AvaWanderCycle c, double seconds) {
  final ph = avaJumpPhase(seconds);
  if (ph == AvaJumpPhase.flight) return null;
  final pose = avaWanderPose(c, seconds);
  final h = avaClimbHands(pose.at.dy);
  final right = ph == AvaJumpPhase.land ? !c.rightWall : c.rightWall;
  return (a: h.a, b: h.b, rightWall: right);
}

/// «Четдан чиқиб келиш» (бош экранга қайтганда): робот ўз томонидаги экран четидан деворлардагидек
/// ([kAvaWanderEdgeVisible]) чиқиб, қия ([from]) —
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
