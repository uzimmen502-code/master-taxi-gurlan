import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// AVA AI пуфакчаси — робот боши (эга 2026-12-13: «#FFC75A + ҳаворанг кўз»; канвас тахтаси BubbleRobotPick).
/// Расм файлисиз чизилади: ўлчамлар канвасдаги SVG'дан (viewBox 200×200) айнан олинган.
///
/// Ҳолатлар (канвасдаги 4 та):
/// * [AvaRobotMood.idle] — кутиш: мижжа қоқади, чапга-ўнгга қарайди, бош оҳиста «нафас олади»;
/// * [AvaRobotMood.listening] — тинглаш: кўзлар уриб туради, қулоқлар ёнида тўлқин;
/// * [AvaRobotMood.thinking] — ўйлаш: юқорига қарайди, пастда «…» юради;
/// * [AvaRobotMood.happy] — хурсанд: кўзлар кулади (^ ^), табассум, сакрайди.
enum AvaRobotMood { idle, listening, thinking, happy }

/// Канвасдаги ранглар (CONFIRMED, эга танлови).
abstract final class AvaRobotColors {
  static const helmetTop = Color(0xFFFFDA8E);
  static const helmetBottom = Color(0xFFFFB938);
  static const helmetEdge = Color(0xFFE5A436);
  static const visorTop = Color(0xFF2C323C);
  static const visorBottom = Color(0xFF0D1015);
  static const eyeTop = Color(0xFF7DF3FF);
  static const eyeBottom = Color(0xFF22D3EE);
  static const earTop = Color(0xFF5A616B);
  static const earBottom = Color(0xFF22262C);
  static const antenna = Color(0xFF4A5058);
}

/// Робот боши. [animate] `false` ёки тизимда анимация ўчирилган бўлса — қимирламайди (ҳар кадр чизилмайди).
class AvaRobot extends StatefulWidget {
  const AvaRobot({super.key, this.size = 48, this.mood = AvaRobotMood.idle, this.animate = true, this.back = false});

  final double size;
  final AvaRobotMood mood;
  final bool animate;

  /// Орқа томони (эга 2026-12-14, пуфакча v2: тик ўқ атрофида айланишда орқаси томошабинга қараганда) — юзсиз
  /// дубулға орқаси; юз ҳеч қачон кўзгудагидек тескари чизилмайди.
  final bool back;

  @override
  State<AvaRobot> createState() => _AvaRobotState();
}

class _AvaRobotState extends State<AvaRobot> with SingleTickerProviderStateMixin {
  /// Ўтган вақт (сония). Битта тикер ҳамма ҳаракатни беради: ҳар ҳаракатнинг ўз даври бор (канвасдаги CSS).
  final _t = ValueNotifier<double>(0);
  late final _ticker = createTicker((e) => _t.value = e.inMicroseconds / 1e6);

  bool get _shouldRun => widget.animate && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _sync() {
    if (_shouldRun) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
      _t.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AvaRobot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: AvaRobotPainter(mood: widget.mood, time: _t, back: widget.back),
        ),
      );
}

/// Канвасдаги CSS анимациялари: давр (с) ва калит нуқталар.
@visibleForTesting
double avaPhase(double t, double period, [double delay = 0]) {
  final x = (t - delay) / period;
  return x - x.floorToDouble();
}

double _ease(double x) => 0.5 - 0.5 * math.cos(math.pi * x.clamp(0.0, 1.0));

/// Калит нуқталар орасида силлиқ ўтиш (`ease-in-out`): [stops] — (фаза, қиймат), фаза ўсиш тартибида.
double _keys(double p, List<(double, double)> stops) {
  for (var i = 1; i < stops.length; i++) {
    final (p1, v1) = stops[i];
    if (p <= p1) {
      final (p0, v0) = stops[i - 1];
      if (p1 == p0) return v1;
      return v0 + (v1 - v0) * _ease((p - p0) / (p1 - p0));
    }
  }
  return stops.last.$2;
}

class AvaRobotPainter extends CustomPainter {
  AvaRobotPainter({required this.mood, required this.time, this.back = false}) : super(repaint: time);

  final AvaRobotMood mood;
  final ValueListenable<double> time;

  /// Орқа томони: дубулға, қулоқлар ва антенна; юз (экран, кўз, табассум) ЙЎҚ — ўрнида орқа қопқоқ ва шамоллатгич.
  final bool back;

  static final _helmet = Path()
    ..moveTo(100, 40)
    ..cubicTo(152, 40, 172, 62, 172, 108)
    ..cubicTo(172, 152, 146, 176, 100, 176)
    ..cubicTo(54, 176, 28, 152, 28, 108)
    ..cubicTo(28, 62, 48, 40, 100, 40)
    ..close();

  static final _gloss = Path()
    ..moveTo(58, 60)
    ..cubicTo(72, 49, 88, 46, 104, 46);

  static final _visorGloss = Path()
    ..moveTo(62, 82)
    ..cubicTo(72, 75, 84, 73, 96, 73);

  static const _visor = Rect.fromLTWH(46, 70, 108, 84);
  static const _earL = Rect.fromLTWH(10, 88, 26, 44);
  static const _earR = Rect.fromLTWH(164, 88, 26, 44);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    canvas.save();
    canvas.scale(size.width / 200, size.height / 200);

    // Бош ҳаракати: кутишда «нафас» (3.2 с, −3), хурсандда сакраш (1.6 с).
    final bob = mood == AvaRobotMood.happy
        ? _keys(avaPhase(t, 1.6), const [(0, 0), (.3, -4), (.6, 1), (1, 0)])
        : _keys(avaPhase(t, 3.2), const [(0, 0), (.5, -3), (1, 0)]);
    canvas.translate(0, bob);

    // Соя (канвас: drop-shadow 0 7px 12px rgba(31,35,40,.25)).
    canvas.drawPath(
      _helmet.shift(const Offset(0, 9)),
      Paint()
        ..color = const Color(0x401F2328)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );

    // Антенна ва учи (учи 2.4 с да милтиллайди).
    canvas.drawLine(
      const Offset(100, 44),
      const Offset(100, 24),
      Paint()
        ..color = AvaRobotColors.antenna
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    final tipOpacity = _keys(avaPhase(t, 2.4), const [(0, 1), (.5, .55), (1, 1)]);
    canvas.drawCircle(
      const Offset(100, 20),
      8,
      Paint()..shader = _earShader(const Rect.fromLTWH(92, 12, 16, 16), tipOpacity),
    );

    // Қулоқлар.
    for (final ear in const [_earL, _earR]) {
      canvas.drawRRect(RRect.fromRectAndRadius(ear, const Radius.circular(13)), Paint()..shader = _earShader(ear, 1));
    }

    // Дубулға (#FFC75A асосида градиент) ва ялтироқ из.
    canvas.drawPath(
      _helmet,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-1, -1),
          end: Alignment(-0.2, 1),
          colors: [AvaRobotColors.helmetTop, AvaRobotColors.helmetBottom],
        ).createShader(const Rect.fromLTWH(28, 40, 144, 136)),
    );
    canvas.drawPath(
      _helmet,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = AvaRobotColors.helmetEdge,
    );
    canvas.drawPath(
      _gloss,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xE6FFFFFF),
    );

    if (back) {
      _paintBack(canvas);
      canvas.restore();
      return;
    }

    // Юз — қора экран, ичида ҳаворанг ёғду.
    canvas.drawRRect(
      RRect.fromRectAndRadius(_visor, const Radius.circular(36)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AvaRobotColors.visorTop, AvaRobotColors.visorBottom],
        ).createShader(_visor),
    );
    const glow = Rect.fromLTWH(50, 74, 100, 72);
    canvas.drawOval(
      glow,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x597DF3FF), Color(0x007DF3FF)],
        ).createShader(glow),
    );
    canvas.drawPath(
      _visorGloss,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x2EFFFFFF),
    );

    switch (mood) {
      case AvaRobotMood.idle:
        _paintEyes(canvas, t, look: _look(t), scale: 1, height: 26);
      case AvaRobotMood.listening:
        final s = _keys(avaPhase(t, 1.4), const [(0, 1), (.5, 1.12), (1, 1)]);
        _paintEyes(canvas, t, look: Offset.zero, scale: s, height: 26);
        final waveOpacity = _keys(avaPhase(t, 1.4), const [(0, .25), (.5, 1), (1, .25)]);
        final wave = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = AvaRobotColors.eyeBottom.withValues(alpha: waveOpacity);
        canvas.drawPath(
            Path()
              ..moveTo(8, 94)
              ..quadraticBezierTo(2, 108, 8, 122),
            wave);
        canvas.drawPath(
            Path()
              ..moveTo(192, 94)
              ..quadraticBezierTo(198, 108, 192, 122),
            wave);
      case AvaRobotMood.thinking:
        final p = avaPhase(t, 2.6);
        final look = Offset(_keys(p, const [(0, 6), (.5, 9), (1, 6)]), _keys(p, const [(0, -7), (.5, -9), (1, -7)]));
        _paintEyes(canvas, t, look: look, scale: 1, height: 20);
        for (var i = 0; i < 3; i++) {
          final o = _keys(avaPhase(t, 1.2, i * .2), const [(0, .2), (.4, 1), (1, .2)]);
          canvas.drawCircle(
              Offset(86.0 + 14 * i, 134), 2.6, Paint()..color = AvaRobotColors.eyeTop.withValues(alpha: o));
        }
      case AvaRobotMood.happy:
        final eye = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.5
          ..strokeCap = StrokeCap.round
          ..shader = _eyeShader(const Rect.fromLTWH(-11, -9, 22, 14));
        final glowPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.5
          ..strokeCap = StrokeCap.round
          ..color = const Color(0x997DF3FF)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
        final arc = Path()
          ..moveTo(-11, 5)
          ..quadraticBezierTo(0, -9, 11, 5);
        for (final x in const [80.0, 120.0]) {
          canvas.save();
          canvas.translate(x, 108);
          canvas.drawPath(arc, glowPaint);
          canvas.drawPath(arc, eye);
          canvas.restore();
        }
        canvas.drawPath(
          Path()
            ..moveTo(90, 131)
            ..quadraticBezierTo(100, 139, 110, 131),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xE67DF3FF),
        );
    }
    canvas.restore();
  }

  /// Дубулға орқаси (эга 2026-12-14): юзсиз — ўртада оч қопқоқ, учта шамоллатгич тирқиши ва пастда винт.
  /// Чап-ўнг симметрик: тик ўқ атрофида айланишда кўзгудагидек чизилса ҳам бир хил кўринади.
  static void _paintBack(Canvas canvas) {
    const panel = Rect.fromLTWH(58, 78, 84, 70);
    canvas.drawRRect(
      RRect.fromRectAndRadius(panel, const Radius.circular(26)),
      Paint()..color = const Color(0x33B7791F),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(panel, const Radius.circular(26)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AvaRobotColors.helmetEdge,
    );
    final vent = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x8C8A5A12);
    for (var i = 0; i < 3; i++) {
      final y = 98.0 + i * 13;
      canvas.drawLine(Offset(80, y), Offset(120, y), vent);
    }
    canvas.drawCircle(const Offset(100, 138), 4, Paint()..color = AvaRobotColors.antenna);
  }

  /// Кутишда қараш (7 с): марказ → чап → марказ → ўнг → марказ.
  static Offset _look(double t) {
    final p = avaPhase(t, 7);
    final x = _keys(
        p, const [(0, 0), (.18, 0), (.24, -9), (.40, -9), (.46, 0), (.58, 0), (.64, 9), (.80, 9), (.86, 0), (1, 0)]);
    final y = _keys(
        p, const [(0, 0), (.18, 0), (.24, 1), (.40, 1), (.46, 0), (.58, 0), (.64, -2), (.80, -2), (.86, 0), (1, 0)]);
    return Offset(x, y);
  }

  /// Мижжа қоқиш (4.2 с): 90 %—96 % оралиғида кўз юмилади.
  static double _blink(double t) => _keys(avaPhase(t, 4.2), const [(0, 1), (.90, 1), (.93, .08), (.96, 1), (1, 1)]);

  void _paintEyes(Canvas canvas, double t, {required Offset look, required double scale, required double height}) {
    final sy = _blink(t) * scale;
    final r = Rect.fromCenter(center: Offset.zero, width: 20, height: height);
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(9));
    final glowPaint = Paint()
      ..color = const Color(0xB37DF3FF)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    final fill = Paint()..shader = _eyeShader(r);
    for (final x in const [80.0, 120.0]) {
      canvas.save();
      canvas.translate(x + look.dx, 108 + look.dy);
      canvas.scale(scale, sy);
      canvas.drawRRect(rr, glowPaint);
      canvas.drawRRect(rr, fill);
      canvas.restore();
    }
  }

  static Shader _eyeShader(Rect r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [AvaRobotColors.eyeTop, AvaRobotColors.eyeBottom],
      ).createShader(r);

  static Shader _earShader(Rect r, double opacity) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AvaRobotColors.earTop.withValues(alpha: opacity),
          AvaRobotColors.earBottom.withValues(alpha: opacity),
        ],
      ).createShader(r);

  @override
  bool shouldRepaint(AvaRobotPainter old) => old.mood != mood || old.time != time || old.back != back;
}

/// Мўралаганда экран четини ушлаб турган қўл (эга 2026-12-14, пуфакча v2): кафт экран ташқарисида, учта бармоқ
/// четдан ичкарига эгилиб чиқади. [fromRight] — ўнг четдаги қўл (бармоқлар чапга қарайди); чапдаги — кўзгудек.
/// Ранглар — қулоқ ранги ([AvaRobotColors.earTop] → [AvaRobotColors.earBottom]).
class AvaRobotHand extends StatelessWidget {
  const AvaRobotHand({super.key, required this.fromRight, this.size = 18});

  final bool fromRight;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size * 0.9),
        painter: _AvaRobotHandPainter(fromRight: fromRight),
      );
}

class _AvaRobotHandPainter extends CustomPainter {
  const _AvaRobotHandPainter({required this.fromRight});

  final bool fromRight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (!fromRight) {
      // Чап чет — кўзгудек (бармоқлар ўнгга, экран ичига).
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    // 20 × 18 бирликда чизилади; бармоқлар чапда (экран ичида), кафт ўнгда (чет ортида).
    canvas.scale(size.width / 20, size.height / 18);
    final fill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AvaRobotColors.earTop, AvaRobotColors.earBottom],
      ).createShader(const Rect.fromLTWH(0, 0, 20, 18));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFF15181C);
    // Кафт (чет ортидан кўринган қисми) — юмалоқ.
    final palm = RRect.fromRectAndRadius(const Rect.fromLTWH(12, 0.5, 8, 17), const Radius.circular(5));
    canvas.drawRRect(palm, fill);
    // Учта калта бармоқ — четдан ичкарига эгилган (учлари юмалоқ).
    for (var i = 0; i < 3; i++) {
      final f = RRect.fromRectAndRadius(Rect.fromLTWH(4, 1.2 + i * 5.4, 10.5, 4.8), const Radius.circular(2.4));
      canvas.drawRRect(f, fill);
      canvas.drawRRect(f, edge);
    }
    // Бармоқ учидаги ялтироқ.
    final gloss = Paint()..color = const Color(0x4DFFFFFF);
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(Offset(6.2, 2.9 + i * 5.4), 1.0, gloss);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AvaRobotHandPainter old) => old.fromRight != fromRight;
}
