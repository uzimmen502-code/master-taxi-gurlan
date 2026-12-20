import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size;

import 'package:flutter/material.dart' show IconData, Icons;

import '../../../core/theme/ava_tokens.dart' show AvaLight;
import '../../supermarket/domain/sm_holiday.dart' show HolidayOccasion, nextOccasionDate, smTashkentDate;

/// Робот 1-босқичи (эга 2026-12-20, «маъқул, роботни биринчи босқичдан бошла»; тасдиқланган намуна
/// `ava_robot_live.html`: `MOVES.wander/edge/float/peek`, `loop`, `setLook`) — соф мантиқ (тест учун).
///
/// Бош экранда эркин юриш (аввалги 20 с патрул ўрнига): ҳар ҳаракатда [kAvaWanderEdgeShare] (85 %) — периметр
/// бўйлаб хаотик мўралаш (чап/ўнг четдан ярим чиқиб, қия; хавфсиз оралиқнинг тепа/пастки чегарасида эгилиб),
/// қолгани (15 %) — экран устида сузиш (хавфсиз оралиқ ичида тасодифий нуқта). Ҳар тўхташ 2–5,5 с.

/// Бир ҳаракат (жойдан жойга) — силлиқ (намунада 1,2 с).
const kAvaWanderMove = Duration(milliseconds: 1200);

/// Тўхташ оралиғи (эга 2026-12-20: «Тўхташ 2–5,5 с»).
const kAvaWanderPauseMin = Duration(seconds: 2);
const kAvaWanderPauseMax = Duration(milliseconds: 5500);

/// Периметр бўйлаб мўралаш улуши (қолгани — экран устида сузиш).
const kAvaWanderEdgeShare = 0.85;

/// Периметр ичида (намунадаги `edge`): чап 35 %, ўнг 35 %, тепа чегара 15 %, пастки чегара 15 %.
const kAvaWanderEdgeLeft = 0.35;
const kAvaWanderEdgeRight = 0.35;
const kAvaWanderEdgeTop = 0.15;

/// Чап/ўнг четда роботнинг кўринадиган қисми («ярим чиқиб») ва қиялиги (намунада 18°).
const kAvaWanderEdgeVisible = 0.6;
const kAvaWanderEdgeTilt = math.pi / 10;

/// Пастки чегарада эгилиш (намунада −8°); тепа чегарада — тескари осилиб (намунада 180°).
const kAvaWanderBottomTilt = -math.pi / 22.5;
const kAvaWanderTopTilt = math.pi;

enum AvaWanderKind { edgeLeft, edgeRight, edgeTop, edgeBottom, float }

/// Ҳаракат нуқтаси: робот квадратининг чап-юқори нуқтаси (экранда) ва қиялиги (радиан, соат йўналишида).
class AvaWanderStep {
  const AvaWanderStep(this.kind, this.at, this.tilt);

  final AvaWanderKind kind;
  final Offset at;
  final double tilt;

  bool get edge => kind != AvaWanderKind.float;

  @override
  String toString() => 'AvaWanderStep(${kind.name}, $at, $tilt)';
}

/// Навбатдаги ҳаракат нуқтаси. [lane] — робот ТЕПА четининг хавфсиз оралиғи (тепа 120 px ва пастки 150 px дан
/// ташқарида, бош экранда — қидирув майдончаси остида); ҳамма нуқталар шу оралиқда. [robot] — робот ўлчами,
/// [margin] — экран четидан оддий ҳошия. Тасодиф — [rng] (тест учун seed'ли).
AvaWanderStep avaWanderPick(
  math.Random rng, {
  required Size size,
  required ({double top, double bottom}) lane,
  required double robot,
  double margin = 12,
}) {
  final span = math.max(0.0, lane.bottom - lane.top);
  double y() => lane.top + rng.nextDouble() * span;
  final xMin = margin;
  final xMax = math.max(xMin, size.width - margin - robot);
  double x() => xMin + rng.nextDouble() * (xMax - xMin);
  if (rng.nextDouble() >= kAvaWanderEdgeShare) {
    return AvaWanderStep(AvaWanderKind.float, Offset(x(), y()), 0);
  }
  final r = rng.nextDouble();
  final hidden = (1 - kAvaWanderEdgeVisible) * robot;
  if (r < kAvaWanderEdgeLeft) {
    return AvaWanderStep(AvaWanderKind.edgeLeft, Offset(-hidden, y()), kAvaWanderEdgeTilt);
  }
  if (r < kAvaWanderEdgeLeft + kAvaWanderEdgeRight) {
    return AvaWanderStep(AvaWanderKind.edgeRight, Offset(size.width - robot + hidden, y()), -kAvaWanderEdgeTilt);
  }
  if (r < kAvaWanderEdgeLeft + kAvaWanderEdgeRight + kAvaWanderEdgeTop) {
    return AvaWanderStep(AvaWanderKind.edgeTop, Offset(x(), lane.top), kAvaWanderTopTilt);
  }
  return AvaWanderStep(AvaWanderKind.edgeBottom, Offset(x(), lane.top + span), kAvaWanderBottomTilt);
}

/// Тўхташ: [kAvaWanderPauseMin]…[kAvaWanderPauseMax] оралиғида тасодифий.
Duration avaWanderPause(math.Random rng) {
  final lo = kAvaWanderPauseMin.inMilliseconds;
  final hi = kAvaWanderPauseMax.inMilliseconds;
  return Duration(milliseconds: lo + (rng.nextDouble() * (hi - lo)).round());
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
