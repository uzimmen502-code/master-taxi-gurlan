import 'dart:math' as math;
import 'dart:ui' as ui;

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
///
/// Пуфакчадаги қўшимча ҳаракатлар (эга 2026-12-14):
/// * [AvaRobot.sway] — экранда тинч турганда енгил тебраниш ([avaSway]: ±3°, ±2 px, 2,4 с) — «тириклик белгиси»;
/// * [AvaRobot.laugh] — мўралашдан қайтганда кулги ва кўз қисиш ([avaLaughFace]).
///
/// Тезкорлик (аудит P1): ҳар кадрда blur ЙЎҚ — соя ва ёғдулар олдиндан тайёрланган юмшоқ градиент/қатламли чизиқ;
/// бўёқ ва шейдерлар бир марта яратилади; ҳамма ҳаракат роботнинг ўз тикерида ва ўз қатламида ([RepaintBoundary]) —
/// пуфакча қатлами, overlay ва остидаги экран қайта чизилмайди.
enum AvaRobotMood { idle, listening, thinking, happy }

/// Кўз шакли (кулги ва кўз қисишда): очиқ, кулаётган (^), юмуқ (кўз қисилган).
enum AvaRobotEye { open, laugh, closed }

/// Тебраниш (эга 2026-12-14, #3: «экранда турганда енгил тебраниб турсин»): ±3° қиялик, ±2 px тепа-паст
/// (маятникдек: четларда кўтарилади, ўртада пасаяди), давр 2,4 с, синусоида (силлиқ).
const kAvaSwayAngle = 3 * math.pi / 180;
const kAvaSwayLift = 2.0;
const kAvaSwayPeriod = 2.4;

/// Тебраниш бошланиши / тўхташи (сакраш, суриш, мўралаш, кулги бошланганда): амплитуда шу вақтда 0 ↔ 1 (сакраб
/// кетмасин).
const kAvaSwayRampIn = Duration(milliseconds: 400);
const kAvaSwayRampOut = Duration(milliseconds: 120);

/// Кулги (эга 2026-12-14, #2: «мўралашдан экранга қайтганида кулсин ва кўзини қисиб қўйсин»): босилгандан
/// бошлаб 0,75 с — бош 3 марта сакраб чайқалади, оғиз «ҳа-ҳа-ҳа» очилиб-ёпилади; [kAvaWinkFrom]…[kAvaWinkTo]
/// фазада (≈285 мс) бир кўз юмилади (қисади), кейин очилади.
const kAvaLaughDuration = Duration(milliseconds: 750);
const kAvaWinkFrom = 0.35;
const kAvaWinkTo = 0.73;

/// Кулгида бош сакраши (px) ва чайқалиши (радиан).
const kAvaLaughBounce = 3.0;
const kAvaLaughShake = 5 * math.pi / 180;

/// Тебраниш [t] (с) пайтида: қиялик (радиан) ва тепа-паст силжиш (px, + — пастга); [amp] — амплитуда 0…1.
({double angle, double dy}) avaSway(double t, [double amp = 1]) {
  if (amp <= 0) return (angle: 0.0, dy: 0.0);
  final w = 2 * math.pi * t / kAvaSwayPeriod;
  return (angle: amp * kAvaSwayAngle * math.sin(w), dy: amp * kAvaSwayLift * math.cos(2 * w));
}

/// Кулгидаги юз: кўзлар, оғиз очиқлиги ([mouth] 0 — табассум, 0…1 — очиқ оғиз), бош сакраши ([bounce] px,
/// манфий — юқорига) ва чайқалиши ([shake] радиан).
typedef AvaRobotFace = ({AvaRobotEye left, AvaRobotEye right, double mouth, double bounce, double shake});

/// Кулги фазаси [p] (0…1, [kAvaLaughDuration] бўйича) учун юз; кулги йўқ (p ≤ 0 ёки p ≥ 1) — `null`.
/// * 0 … [kAvaWinkFrom] — кулади: кўзлар ^ ^, оғиз очиқ;
/// * [kAvaWinkFrom] … [kAvaWinkTo] — кўз қисади: чап кўз очиқ, ўнг кўз юмуқ, ҳали кулади;
/// * [kAvaWinkTo] … 1 — иккала кўз очиқ, табассум (кейин одатдаги юз).
AvaRobotFace? avaLaughFace(double p) {
  if (p <= 0 || p >= 1) return null;
  final x = p / kAvaWinkTo;
  final ha = p < kAvaWinkTo ? math.sin(3 * math.pi * x) : 0.0;
  final (left, right) = p < kAvaWinkFrom
      ? (AvaRobotEye.laugh, AvaRobotEye.laugh)
      : p < kAvaWinkTo
          ? (AvaRobotEye.open, AvaRobotEye.closed)
          : (AvaRobotEye.open, AvaRobotEye.open);
  return (
    left: left,
    right: right,
    mouth: p < kAvaWinkTo ? 0.45 + 0.55 * ha.abs() : 0.0,
    bounce: -kAvaLaughBounce * ha.abs(),
    shake: kAvaLaughShake * ha,
  );
}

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
  const AvaRobot({
    super.key,
    this.size = 48,
    this.mood = AvaRobotMood.idle,
    this.animate = true,
    this.back = false,
    this.sway = false,
    this.laugh,
  });

  final double size;
  final AvaRobotMood mood;
  final bool animate;

  /// Орқа томони (эга 2026-12-14, пуфакча v2: тик ўқ атрофида айланишда орқаси томошабинга қараганда) — юзсиз
  /// дубулға орқаси; юз ҳеч қачон кўзгудагидек тескари чизилмайди.
  final bool back;

  /// Енгил тебраниш ([avaSway]); роботнинг ўз тикерида (фақат [animate] ва анимация ёқиқ бўлса), ёқилиш/ўчиш
  /// силлиқ ([kAvaSwayRampIn], [kAvaSwayRampOut]).
  final bool sway;

  /// Кулги фазаси 0…1 ([avaLaughFace]); пуфакчадаги битта [AnimationController]. Тингланади — ўзгарганда фақат
  /// робот қатлами қайта чизилади (виджетлар қайта қурилмайди).
  final ValueListenable<double>? laugh;

  @override
  State<AvaRobot> createState() => AvaRobotState();
}

class AvaRobotState extends State<AvaRobot> with SingleTickerProviderStateMixin {
  /// Ўтган вақт (сония). Битта тикер ҳамма ҳаракатни беради: ҳар ҳаракатнинг ўз даври бор (канвасдаги CSS).
  final _t = ValueNotifier<double>(0);

  /// Тебраниш амплитудаси 0…1 (тикерда [AvaRobot.sway] томон силлиқ ўзгаради).
  final _sway = ValueNotifier<double>(0);
  late final _ticker = createTicker(_tick);
  Duration _last = Duration.zero;

  bool get _shouldRun => widget.animate && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _tick(Duration elapsed) {
    // Тикер ўчиқ турган (TickerMode) кадрлардан кейин сакраб кетмасин — қадам энг кўпи 1/30 с.
    final dt = math.min((elapsed - _last).inMicroseconds / 1e6, 1 / 30);
    _last = elapsed;
    final target = widget.sway ? 1.0 : 0.0;
    final a = _sway.value;
    if (a < target) {
      _sway.value = math.min(target, a + dt * 1e6 / kAvaSwayRampIn.inMicroseconds);
    } else if (a > target) {
      _sway.value = math.max(target, a - dt * 1e6 / kAvaSwayRampOut.inMicroseconds);
    }
    _t.value = elapsed.inMicroseconds / 1e6;
  }

  void _sync() {
    if (_shouldRun) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
      _sway.value = 0;
      _t.value = 0;
    }
  }

  /// Тест учун: ҳозирги тебраниш (қиялик радиан, силжиш px).
  @visibleForTesting
  ({double angle, double dy}) get debugSway => avaSway(_t.value, _sway.value);

  /// Тест учун: ҳозирги кулги юзи (кулги йўқ — `null`); чизувчи айнан шуни чизади.
  @visibleForTesting
  AvaRobotFace? get debugFace => widget.back ? null : avaLaughFace(widget.laugh?.value ?? 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AvaRobot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    _sway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: AvaRobotPainter(
            mood: widget.mood,
            time: _t,
            back: widget.back,
            sway: _sway,
            laugh: widget.laugh,
          ),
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

/// Эллипс шаклидаги радиал градиент матрицаси: бирлик доира → маркази ([cx], [cy]), ярим ўқлари [rx], [ry].
Float64List _ellipse(double cx, double cy, double rx, double ry) =>
    Float64List.fromList([rx, 0, 0, 0, 0, ry, 0, 0, 0, 0, 1, 0, cx, cy, 0, 1]);

/// Гаусс хиралашган чет профили (blur ўрнига; σ қадамлари: −2σ, −σ, чет, +σ, +2σ, +3σ) — [peak] алфа билан.
List<Color> _softEdge(Color c, double peak) => [
      for (final k in const [1.0, 0.977, 0.841, 0.5, 0.159, 0.023, 0.0]) c.withValues(alpha: peak * k),
    ];

class AvaRobotPainter extends CustomPainter {
  AvaRobotPainter({required this.mood, required this.time, this.back = false, this.sway, this.laugh})
      : super(repaint: Listenable.merge([time, laugh]));

  final AvaRobotMood mood;
  final ValueListenable<double> time;

  /// Орқа томони: дубулға, қулоқлар ва антенна; юз (экран, кўз, табассум) ЙЎҚ — ўрнида орқа қопқоқ ва шамоллатгич.
  final bool back;

  /// Тебраниш амплитудаси 0…1 (вақт билан бир тикерда янгиланади).
  final ValueListenable<double>? sway;

  /// Кулги фазаси 0…1 ([avaLaughFace]).
  final ValueListenable<double>? laugh;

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
  static const _visorGlow = Rect.fromLTWH(50, 74, 100, 72);
  static const _earL = Rect.fromLTWH(10, 88, 26, 44);
  static const _earR = Rect.fromLTWH(164, 88, 26, 44);

  /// Кулаётган кўз (^) ва кўз қисилгандаги юмуқ кўз (ясси ёй) — кўз марказига нисбатан.
  static final _laughArc = Path()
    ..moveTo(-11, 5)
    ..quadraticBezierTo(0, -9, 11, 5);
  static final _winkArc = Path()
    ..moveTo(-11, 3)
    ..quadraticBezierTo(0, -5, 11, 3);
  static final _smile = Path()
    ..moveTo(90, 131)
    ..quadraticBezierTo(100, 139, 110, 131);

  // ─── Бир марта яратиладиган бўёқлар (ҳар кадрда шейдер/blur йўқ) ────────────

  /// Соя (аввал: helmet + 9 px, MaskFilter.blur σ10, #1F2328 25 %): дубулғага мос эллипсда хиралашган чет профили
  /// бўйича радиал градиент (σ = 10 бирлик: чет 73 × 69 дан 3σ ташқарида 0).
  static const _shadowRect = Rect.fromLTRB(100 - 103, 117 - 99, 100 + 103, 117 + 99);
  static final _shadowPaint = Paint()
    ..shader = ui.Gradient.radial(
      Offset.zero,
      1,
      _softEdge(const Color(0xFF1F2328), 0.25),
      const [0, 0.505, 0.604, 0.703, 0.802, 0.901, 1],
      TileMode.clamp,
      _ellipse(100, 117, 103, 99),
    );

  static final _antennaPaint = Paint()
    ..color = AvaRobotColors.antenna
    ..strokeWidth = 5
    ..strokeCap = StrokeCap.round;
  static final _earPaints = [for (final ear in const [_earL, _earR]) Paint()..shader = _earShader(ear, 1)];
  static final _helmetPaint = Paint()
    ..shader = const LinearGradient(
      begin: Alignment(-1, -1),
      end: Alignment(-0.2, 1),
      colors: [AvaRobotColors.helmetTop, AvaRobotColors.helmetBottom],
    ).createShader(const Rect.fromLTWH(28, 40, 144, 136));
  static final _helmetEdgePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = AvaRobotColors.helmetEdge;
  static final _glossPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xE6FFFFFF);
  static final _visorPaint = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [AvaRobotColors.visorTop, AvaRobotColors.visorBottom],
    ).createShader(_visor);
  static final _visorGlowPaint = Paint()
    ..shader = const RadialGradient(colors: [Color(0x597DF3FF), Color(0x007DF3FF)]).createShader(_visorGlow);
  static final _visorGlossPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round
    ..color = const Color(0x2EFFFFFF);

  /// Кўз (баландлиги бўйича: 26 — одатий, 20 — ўйлаш): тўлдириш ва ёғду. Ёғду (аввал: MaskFilter.blur σ4,
  /// 70 %) — кўз атрофида эллипс радиал градиент, чети кўздан 3σ = 12 бирлик ташқарида 0.
  static final _eyeFills = <double, Paint>{};
  static final _eyeGlows = <double, Paint>{};
  static Paint _eyeFill(double h) => _eyeFills.putIfAbsent(
      h, () => Paint()..shader = _eyeShader(Rect.fromCenter(center: Offset.zero, width: 20, height: h)));
  static Paint _eyeGlow(double h) => _eyeGlows.putIfAbsent(
        h,
        () => Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            _softEdge(AvaRobotColors.eyeTop, 0.7),
            const [0, 0.15, 0.32, 0.49, 0.66, 0.83, 1],
            TileMode.clamp,
            _ellipse(0, 0, 22, h / 2 + 12),
          ),
      );
  static Rect _eyeGlowRect(double h) => Rect.fromCenter(center: Offset.zero, width: 44, height: h + 24);

  /// Ёй шаклидаги кўз ва оғиз чизиғи (6,5) ва унинг ёғдуси (аввал: MaskFilter.blur σ4, 60 %) — ўрнига учта кенг
  /// ярим шаффоф чизиқ (хиралашиш профилига яқин).
  static final _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6.5
    ..strokeCap = StrokeCap.round
    ..shader = _eyeShader(const Rect.fromLTWH(-11, -9, 22, 14));
  static final _arcGlow = [
    for (final (w, a) in const [(22.0, 0.05), (15.0, 0.10), (10.0, 0.22)])
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = AvaRobotColors.eyeTop.withValues(alpha: a),
  ];
  static final _smilePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xE67DF3FF);

  /// Кулаётган очиқ оғиз: ичи ярим шаффоф, чети табассум рангида.
  static final _mouthFill = Paint()..color = const Color(0x4D7DF3FF);
  static final _mouthEdge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xE67DF3FF);
  static final _mouthGlow = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 9
    ..strokeJoin = StrokeJoin.round
    ..color = AvaRobotColors.eyeTop.withValues(alpha: 0.12);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final face = back ? null : avaLaughFace(laugh?.value ?? 0);
    canvas.save();
    canvas.scale(size.width / 200, size.height / 200);
    final unitsPerPx = 200 / size.height;

    // Бош ҳаракати: кутишда «нафас» (3.2 с, −3), хурсандда сакраш (1.6 с); тебраниш ва кулги — устига (бош
    // маркази атрофида; соя ҳам бош билан бирга).
    var dy = mood == AvaRobotMood.happy
        ? _keys(avaPhase(t, 1.6), const [(0, 0), (.3, -4), (.6, 1), (1, 0)])
        : _keys(avaPhase(t, 3.2), const [(0, 0), (.5, -3), (1, 0)]);
    var angle = 0.0;
    final s = avaSway(t, sway?.value ?? 0);
    angle += s.angle;
    dy += s.dy * unitsPerPx;
    if (face != null) {
      angle += face.shake;
      dy += face.bounce * unitsPerPx;
    }
    if (angle != 0) {
      canvas.translate(100, 108 + dy);
      canvas.rotate(angle);
      canvas.translate(-100, -108);
    } else {
      canvas.translate(0, dy);
    }

    // Соя (канвас: drop-shadow 0 7px 12px rgba(31,35,40,.25)) — тайёр градиент, blur йўқ.
    canvas.drawOval(_shadowRect, _shadowPaint);

    // Антенна ва учи (учи 2.4 с да милтиллайди).
    canvas.drawLine(const Offset(100, 44), const Offset(100, 24), _antennaPaint);
    final tipOpacity = _keys(avaPhase(t, 2.4), const [(0, 1), (.5, .55), (1, 1)]);
    canvas.drawCircle(
      const Offset(100, 20),
      8,
      Paint()..shader = _earShader(const Rect.fromLTWH(92, 12, 16, 16), tipOpacity),
    );

    // Қулоқлар.
    canvas.drawRRect(RRect.fromRectAndRadius(_earL, const Radius.circular(13)), _earPaints[0]);
    canvas.drawRRect(RRect.fromRectAndRadius(_earR, const Radius.circular(13)), _earPaints[1]);

    // Дубулға (#FFC75A асосида градиент) ва ялтироқ из.
    canvas.drawPath(_helmet, _helmetPaint);
    canvas.drawPath(_helmet, _helmetEdgePaint);
    canvas.drawPath(_gloss, _glossPaint);

    if (back) {
      _paintBack(canvas);
      canvas.restore();
      return;
    }

    // Юз — қора экран, ичида ҳаворанг ёғду.
    canvas.drawRRect(RRect.fromRectAndRadius(_visor, const Radius.circular(36)), _visorPaint);
    canvas.drawOval(_visorGlow, _visorGlowPaint);
    canvas.drawPath(_visorGloss, _visorGlossPaint);

    if (face != null) {
      _paintLaugh(canvas, face);
      canvas.restore();
      return;
    }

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
        for (final x in const [80.0, 120.0]) {
          _paintArcEye(canvas, x, _laughArc);
        }
        canvas.drawPath(_smile, _smilePaint);
    }
    canvas.restore();
  }

  /// Ёй шаклидаги кўз (^ ёки юмуқ) ёғдуси билан.
  static void _paintArcEye(Canvas canvas, double x, Path arc) {
    canvas.save();
    canvas.translate(x, 108);
    for (final g in _arcGlow) {
      canvas.drawPath(arc, g);
    }
    canvas.drawPath(arc, _arcPaint);
    canvas.restore();
  }

  /// Кулги ва кўз қисиш ([avaLaughFace]): кўзлар [AvaRobotEye] бўйича; очиқ оғиз «ҳа-ҳа-ҳа» билан очилиб-ёпилади,
  /// охирида — табассум.
  static void _paintLaugh(Canvas canvas, AvaRobotFace f) {
    for (final (x, eye) in [(80.0, f.left), (120.0, f.right)]) {
      switch (eye) {
        case AvaRobotEye.open:
          canvas.save();
          canvas.translate(x, 108);
          canvas.drawOval(_eyeGlowRect(26), _eyeGlow(26));
          canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 20, height: 26), const Radius.circular(9)),
            _eyeFill(26),
          );
          canvas.restore();
        case AvaRobotEye.laugh:
          _paintArcEye(canvas, x, _laughArc);
        case AvaRobotEye.closed:
          _paintArcEye(canvas, x, _winkArc);
      }
    }
    if (f.mouth > 0) {
      // Юқори лаб — 127 да (ўртаси бироз эгилган), пастки — 6…14 бирлик чуқурликда.
      final depth = 6 + 8 * f.mouth;
      final mouth = Path()
        ..moveTo(86, 127)
        ..quadraticBezierTo(100, 129, 114, 127)
        ..quadraticBezierTo(100, 127 + 2 * depth, 86, 127)
        ..close();
      canvas.drawPath(mouth, _mouthGlow);
      canvas.drawPath(mouth, _mouthFill);
      canvas.drawPath(mouth, _mouthEdge);
    } else {
      canvas.drawPath(_smile, _smilePaint);
    }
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
    final rr = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: 20, height: height), const Radius.circular(9));
    final glowRect = _eyeGlowRect(height);
    final glow = _eyeGlow(height);
    final fill = _eyeFill(height);
    for (final x in const [80.0, 120.0]) {
      canvas.save();
      canvas.translate(x + look.dx, 108 + look.dy);
      canvas.scale(scale, sy);
      canvas.drawOval(glowRect, glow);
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
  bool shouldRepaint(AvaRobotPainter old) =>
      old.mood != mood || old.time != time || old.back != back || old.sway != sway || old.laugh != laugh;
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
