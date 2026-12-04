import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// «Бозорлар» бўлимидаги «AVA Супермаркет» + «Менинг ҳафталик харид саватчам» карточкалари устидаги анимация
/// қатлами (эга 2026-12-01; намуна тасдиқланган). Эга 2026-12-04 (А вариант): ҳаммаси фақат Супермаркет
/// карточкасида — гўё Супермаркетдан харид қилиб қайтишаётгандек; саватча карточкаси устида ҳеч нарса чизилмайди:
///  • юқори карточка пасти бўйлаб гуруҳлар (9–10 / 6–7 киши) чапдан ўнгга, ҳар бири ўз тезлигида югуради;
///  • гуруҳ ўтиб бўлгач — ўша карточка пасти бўйлаб ўнгдан чапга сумка билан секин қайтади
///    (кичик сумка — тезроқ; катта сумка — секин, гавда олдинга эгилган); қайтиш тугамасдан янги гуруҳ келади
///    (бир чизиқда: бирлари киради, бирлари сумка билан чиқади);
///  • қайтаётганлар [phrases] (7 та, эга матни) ни навбат билан айтади: ёзув бошдан кичик чиқиб, кўтарилиб
///    узлуксиз катталашади ва [HomeCardsCrowdOverlay.ceilingKey] (қидирув майдончаси) остида хиралашиб эрийди
///    (эга 2026-12-04; аввал — юқори карточканинг тепа четида).
/// Карточкалар ўзгармайди (дизайн, расм, матн, босиш): қатлам [IgnorePointer]. «Ҳаракатни камайтириш» ёқилган —
/// анимация йўқ; экрандан скролл билан чиққанда ёки [TickerMode] ўчганда (бошқа таб) — тўхтайди, қайтганда давом этади.
class HomeCardsCrowdOverlay extends StatefulWidget {
  const HomeCardsCrowdOverlay({
    super.key,
    required this.child,
    required this.phrases,
    this.topCardHeight = 76,
    this.ceilingKey,
    this.debugTimeOffset = 0,
  });

  final Widget child;
  final List<String> phrases;
  final double topCardHeight;

  /// Эга 2026-12-04: ёзувлар шу виджетнинг (бош экранда — қидирув майдончаси) пастки четигача кўтарилиб
  /// катталашади ва ўша ерда эрийди; ҳар кадрда ўлчанади (майдонча остида натижалар очилса — уларнинг остигача).
  /// `null` ёки ўлчаб бўлмаса — Супермаркет карточкасининг тепа чети.
  final GlobalKey? ceilingKey;

  /// Фақат намуна/тест учун: вақтни олдинга суриш (сония).
  final double debugTimeOffset;

  @override
  State<HomeCardsCrowdOverlay> createState() => _HomeCardsCrowdOverlayState();
}

class _HomeCardsCrowdOverlayState extends State<HomeCardsCrowdOverlay> with SingleTickerProviderStateMixin {
  final _time = ValueNotifier<double>(0);

  /// Ёзувлар эрийдиган чизиқ — қатлам координатасида (манфий — карточкадан юқорида).
  final _ceiling = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker((e) {
    _measureCeiling();
    _time.value = _base + e.inMicroseconds / 1e6;
  });

  /// Тўхтатилгунча ўтган вақт — қайта ёқилганда шу ердан давом этади.
  late double _base = widget.debugTimeOffset;
  ScrollPosition? _scroll;
  bool _onScreen = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisible());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = Scrollable.maybeOf(context)?.position;
    if (s != _scroll) {
      _scroll?.removeListener(_checkVisible);
      _scroll = s?..addListener(_checkVisible);
    }
    _sync();
  }

  void _checkVisible() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final visible = top + box.size.height > 0 && top < MediaQuery.sizeOf(context).height;
    if (visible != _onScreen) {
      _onScreen = visible;
      _sync();
    }
  }

  // Олдинги кадр layout'идан ўқилади (ticker фазасида) — 1 кадр кечикиш сезилмайди.
  void _measureCeiling() {
    final self = context.findRenderObject();
    final target = widget.ceilingKey?.currentContext?.findRenderObject();
    var y = 0.0;
    if (self is RenderBox && self.attached && self.hasSize && target is RenderBox && target.attached && target.hasSize) {
      y = math.min(0.0, self.globalToLocal(target.localToGlobal(Offset(0, target.size.height))).dy);
    }
    if (y != _ceiling.value) _ceiling.value = y;
  }

  void _sync() {
    final run = _onScreen && !MediaQuery.disableAnimationsOf(context);
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _base = _time.value;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _scroll?.removeListener(_checkVisible);
    _ticker.dispose();
    _time.dispose();
    _ceiling.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            // Ён томонлари ва пасти — карточкалар чегарасида; тепаси — [ceilingKey] гача (ёзувлар учун).
            child: ClipRect(
              clipper: _UpToCeiling(_ceiling),
              child: RepaintBoundary(
                child: CustomPaint(
                  key: const ValueKey('home_crowd_overlay_paint'),
                  painter: _CrowdPainter(
                    time: _time,
                    ceiling: _ceiling,
                    phrases: widget.phrases,
                    fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                    base: widget.topCardHeight - 3,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UpToCeiling extends CustomClipper<Rect> {
  _UpToCeiling(this.ceiling) : super(reclip: ceiling);

  final ValueListenable<double> ceiling;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, ceiling.value, size.width, size.height);

  @override
  bool shouldReclip(_UpToCeiling old) => old.ceiling != ceiling;
}
// ─── Модель ──────────────────────────────────────────────────────────────────

const _groupPeriod = 22.0; // янги гуруҳ ҳар 22 с (олдингилари ҳали сумка билан қайтаётган бўлади)
const _phraseGap = 2.6; // гаплар орасидаги вақт
const _phraseLife = 4.4; // битта ёзувнинг кўтарилиш вақти

const _shirts = [
  Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047), Color(0xFFFB8C00), Color(0xFF8E24AA),
  Color(0xFF00ACC1), Color(0xFFF4511E), Color(0xFF3949AB), Color(0xFFD81B60), Color(0xFF7CB342),
];
const _skins = [Color(0xFFF1C27D), Color(0xFFE0AC69), Color(0xFFC68642), Color(0xFFFFDBAC)];
const _pants = [Color(0xFF37474F), Color(0xFF263238), Color(0xFF5D4037), Color(0xFF1A237E)];
const _hairs = [Color(0xFF3E2723), Color(0xFF212121), Color(0xFF6D4C41), Color(0xFF8D6E63)];
const _bags = [
  Color(0xFFFFA500), Color(0xFF2E7D32), Color(0xFFC62828), Color(0xFF6A1B9A), Color(0xFF0277BD), Color(0xFFAD1457),
];

class _Person {
  _Person(math.Random r, int j)
      : sc = 0.82 + r.nextDouble() * 0.34,
        shirt = _shirts[r.nextInt(_shirts.length)],
        skin = _skins[r.nextInt(_skins.length)],
        pants = _pants[r.nextInt(_pants.length)],
        hair = _hairs[r.nextInt(_hairs.length)],
        vRun = 62 + r.nextDouble() * 55,
        delay = j * 0.32 + r.nextDouble() * 0.5,
        bag = r.nextInt(3),
        bagColor = _bags[r.nextInt(_bags.length)],
        retJitter = r.nextDouble() * 0.6 {
    vRet = switch (bag) { 0 => 27 + r.nextDouble() * 6, 1 => 19 + r.nextDouble() * 5, _ => 13 + r.nextDouble() * 4 };
  }

  final double sc;
  final Color shirt, skin, pants, hair, bagColor;
  final double vRun, delay, retJitter;
  final int bag; // 0 кичик (қўлда), 1 ўрта, 2 катта (ғилдиракли, тортиб)
  late final double vRet;
  late double tTop; // юқоридан чиқиб кетган вақт (группа бошидан)
  late double tRet; // сумка билан қайта пайдо бўлган вақт
}

class _Group {
  _Group(this.k, double w)
      : start = k * _groupPeriod,
        people = [] {
    final r = math.Random(k * 7919 + 17);
    final n = k.isEven ? 9 + r.nextInt(2) : 6 + r.nextInt(2);
    for (var j = 0; j < n; j++) {
      people.add(_Person(r, j));
    }
    var end = 0.0, first = double.infinity;
    for (final p in people) {
      p.tTop = p.delay + (w + 50) / p.vRun;
      end = math.max(end, p.tTop);
      first = math.min(first, p.tTop);
    }
    // Гуруҳ тўлиқ ўтиб бўлгач қайтиш бошланади; чиқиш тартиби сақланади.
    for (final p in people) {
      p.tRet = end + 0.4 + (p.tTop - first) + p.retJitter;
    }
    retStart = end + 0.4;
  }

  final int k;
  final double start;
  final List<_Person> people;
  late final double retStart;
  final Map<int, double> speakerX = {};

  double retX(_Person p, double t, double w) => w + 25 - (t - p.tRet) * p.vRet;
  bool isReturning(_Person p, double t, double w) => t >= p.tRet && retX(p, t, w) > -30;
}

// ─── Чизиш ───────────────────────────────────────────────────────────────────

class _CrowdPainter extends CustomPainter {
  _CrowdPainter({required this.time, required this.ceiling, required this.phrases, required this.base, this.fontFamily})
      : super(repaint: time);

  final ValueNotifier<double> time;

  /// Ёзувлар эрийдиган чизиқ (ticker ҳар кадрда [time] дан олдин янгилайди — алоҳида тинглаш шарт эмас).
  final ValueListenable<double> ceiling;
  final List<String> phrases;
  final String? fontFamily;

  /// Супермаркет карточкасининг пастки чети — югуриш ҳам, сумка билан қайтиш ҳам шу чизиқда.
  final double base;

  static final Map<int, _Group> _cache = {};
  static double _cacheW = -1;

  _Group _group(int k, double w) {
    if (_cacheW != w) {
      _cache.clear();
      _cacheW = w;
    }
    _cache.removeWhere((key, _) => key < k - 4);
    return _cache.putIfAbsent(k, () => _Group(k, w));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final t = time.value + 0.5;
    final kNow = (t / _groupPeriod).floor();
    // Ҳали қайтаётганлар (олдинги 2 гуруҳ) + жорий гуруҳ — ҳаммаси Супермаркет карточкаси пастида.
    for (var k = math.max(0, kNow - 2); k <= kNow; k++) {
      final g = _group(k, w);
      final lt = t - g.start;
      for (final p in g.people) {
        // Чапдан ўнгга югуриш (Супермаркетга).
        final runT = lt - p.delay;
        if (runT > 0 && lt < p.tTop) {
          final dist = runT * p.vRun;
          _drawPerson(canvas, p, x: -25 + dist, base: base, dir: 1, dist: dist, running: true);
        }
        // Ўнгдан чапга сумка билан (Супермаркетдан харид қилиб қайтиш).
        if (g.isReturning(p, lt, w)) {
          final dist = (lt - p.tRet) * p.vRet;
          _drawPerson(canvas, p, x: g.retX(p, lt, w), base: base, dir: -1, dist: dist, running: false);
        }
      }
      _drawPhrases(canvas, g, lt, w);
    }
  }

  // Гап — қайтаётган кўринувчи одамчанинг бошидан; жавоб — унинг энг яқинидаги бошқа одамчадан.
  double _speakerX(_Group g, int i, double w) => g.speakerX.putIfAbsent(i, () {
        final te = g.retStart + 1.2 + i * _phraseGap;
        final visible = [
          for (final p in g.people)
            if (g.isReturning(p, te, w) && g.retX(p, te, w) > 40 && g.retX(p, te, w) < w - 30) p,
        ];
        if (visible.isEmpty) return w / 2;
        if (i.isOdd) {
          final prev = _speakerX(g, i - 1, w);
          visible.sort((a, b) => (g.retX(a, te, w) - prev).abs().compareTo((g.retX(b, te, w) - prev).abs()));
          final other = visible.firstWhere((p) => (g.retX(p, te, w) - prev).abs() > 12, orElse: () => visible.first);
          return g.retX(other, te, w);
        }
        return g.retX(visible[(i ~/ 2) % visible.length], te, w);
      });

  void _drawPhrases(Canvas canvas, _Group g, double lt, double w) {
    for (var i = 0; i < phrases.length; i++) {
      final te = g.retStart + 1.2 + i * _phraseGap;
      final p = (lt - te) / _phraseLife;
      if (p < 0 || p > 1) continue;
      final scale = 0.42 + 0.68 * p; // узлуксиз катталашади — қидирув майдончаси остигача
      final fadeIn = (p / 0.08).clamp(0.0, 1.0);
      final fadeOut = p < 0.82 ? 1.0 : (1 - (p - 0.82) / 0.18).clamp(0.0, 1.0);
      final alpha = fadeIn * fadeOut;
      final blur = p < 0.82 ? 0.0 : (p - 0.82) / 0.18 * 2.2;
      TextPainter tp(Paint paint) => TextPainter(
            text: TextSpan(
              text: phrases[i],
              style: TextStyle(fontFamily: fontFamily, fontSize: 15, fontWeight: FontWeight.w800, height: 1.15, foreground: paint),
            ),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            maxLines: 2,
          )..layout(maxWidth: 210);
      Paint mk(Color c, {double stroke = 0}) {
        final paint = Paint()..color = c.withValues(alpha: c.a * alpha);
        if (stroke > 0) {
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeJoin = StrokeJoin.round;
        }
        if (blur > 0.05) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
        return paint;
      }

      final outline = tp(mk(Colors.white, stroke: 3.2));
      final fill = tp(mk(const Color(0xFF15803D)));
      final tw = fill.width * scale, th = fill.height * scale;
      final y0 = base - 24; // одамча боши
      final yEnd = ceiling.value + th / 2; // ёзув тепаси қидирув майдончаси остига етганда эрийди
      final cy = ui.lerpDouble(y0, yEnd, p)!;
      final cx = _speakerX(g, i, w).clamp(tw / 2 + 4, w - tw / 2 - 4); // четдан кесилмайди
      canvas
        ..save()
        ..translate(cx, cy)
        ..scale(scale);
      final off = Offset(-fill.width / 2, -fill.height / 2);
      outline.paint(canvas, off);
      fill.paint(canvas, off);
      canvas.restore();
      outline.dispose();
      fill.dispose();
    }
  }

  void _drawPerson(Canvas canvas, _Person p,
      {required double x, required double base, required int dir, required double dist, required bool running}) {
    final h = 19.0 * p.sc;
    final legLen = 0.40 * h, torso = 0.30 * h, headR = 0.14 * h, armLen = 0.30 * h;
    // Қадам фазаси босиб ўтилган йўлга боғлиқ — оёқ ер устида «сирпанмайди».
    final stride = running ? 1.05 * h : 0.62 * h * (p.bag == 2 ? 0.85 : 1);
    final ph = dist / stride * math.pi;
    final amp = running ? 0.80 : (p.bag == 2 ? 0.34 : 0.42);
    final lean = running ? 0.22 : const [0.06, 0.18, 0.40][p.bag];
    final bob = running ? -math.sin(ph).abs() * 1.4 * p.sc : -math.sin(ph).abs() * 0.5 * p.sc;
    final hip = Offset(x, base - legLen + bob);
    Offset at(Offset o, double len, double ang) => o + Offset(math.sin(ang) * dir * len, math.cos(ang) * len);

    final legPaint = Paint()
      ..color = p.pants
      ..strokeWidth = 0.10 * h
      ..strokeCap = StrokeCap.round;
    void leg(double phase) {
      final th = amp * math.sin(phase);
      final bend = (running ? 1.1 : 0.55) * math.max(0, math.cos(phase));
      final knee = at(hip, legLen * 0.52, th);
      final foot = at(knee, legLen * 0.52, th - bend);
      canvas
        ..drawLine(hip, knee, legPaint)
        ..drawLine(knee, foot, legPaint);
    }

    final shoulder = hip + Offset(math.sin(lean) * dir * torso, -math.cos(lean) * torso);
    final armPaint = Paint()
      ..color = p.skin
      ..strokeWidth = 0.075 * h
      ..strokeCap = StrokeCap.round;
    final sleeve = Paint()
      ..color = p.shirt
      ..strokeWidth = 0.085 * h
      ..strokeCap = StrokeCap.round;
    void arm(double ang, double fore) {
      final elbow = at(shoulder, armLen * 0.5, ang);
      final hand = at(elbow, armLen * 0.5, ang + fore);
      canvas
        ..drawLine(shoulder, elbow, sleeve)
        ..drawLine(elbow, hand, armPaint);
    }

    // Орқа оёқ/қўл аввал (чуқурлик).
    leg(ph + math.pi);
    if (running) arm(amp * 0.9 * math.sin(ph), 1.3);

    // Сумка ва уни тутган қўл (ҳаракатга тескари томонда).
    if (!running) {
      final handAng = p.bag == 0 ? -0.35 : -0.95 - p.bag * 0.12; // орқага чўзилган
      final hand = at(at(shoulder, armLen * 0.5, handAng), armLen * 0.5, handAng);
      final bagPaint = Paint()..color = p.bagColor;
      final handle = Paint()
        ..color = p.bagColor.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.05 * h;
      if (p.bag == 0) {
        final bw = 0.30 * h, bh = 0.30 * h;
        final r = Rect.fromLTWH(hand.dx - bw / 2, hand.dy + 0.06 * h, bw, bh);
        canvas
          ..drawArc(Rect.fromLTWH(r.left + bw * 0.2, hand.dy - 0.02 * h, bw * 0.6, 0.18 * h), math.pi, math.pi, false, handle)
          ..drawRRect(RRect.fromRectAndRadius(r, Radius.circular(0.05 * h)), bagPaint);
      } else {
        final bw = (p.bag == 1 ? 0.46 : 0.62) * h, bh = (p.bag == 1 ? 0.46 : 0.66) * h;
        final front = hand.dx - dir * 0.10 * h; // сумка олд чети (одамга яқин)
        final left = dir == -1 ? front : front - bw;
        final top = base - 0.07 * h - bh + math.sin(ph * 2).abs() * 0.4;
        final r = Rect.fromLTWH(left, top, bw, bh);
        canvas
          ..drawLine(hand, Offset(dir == -1 ? r.left + 0.08 * h : r.right - 0.08 * h, r.top), handle..strokeWidth = 0.06 * h)
          ..drawRRect(RRect.fromRectAndRadius(r, Radius.circular(0.08 * h)), bagPaint)
          ..drawRect(Rect.fromLTWH(r.left + bw * 0.15, r.top + bh * 0.35, bw * 0.7, 0.05 * h),
              Paint()..color = Colors.white.withValues(alpha: 0.55));
        final wheel = Paint()..color = const Color(0xFF263238);
        canvas
          ..drawCircle(Offset(r.left + bw * 0.22, base - 0.05 * h), 0.06 * h, wheel)
          ..drawCircle(Offset(r.right - bw * 0.22, base - 0.05 * h), 0.06 * h, wheel);
      }
      canvas
        ..drawLine(shoulder, at(shoulder, armLen * 0.5, handAng), sleeve)
        ..drawLine(at(shoulder, armLen * 0.5, handAng), hand, armPaint);
    }

    // Гавда.
    canvas.drawLine(
        hip,
        shoulder,
        Paint()
          ..color = p.shirt
          ..strokeWidth = 0.24 * h
          ..strokeCap = StrokeCap.round);
    leg(ph);
    // Олд қўл.
    arm(running ? -amp * 0.9 * math.sin(ph) : -0.42 * math.sin(ph) + 0.25, running ? 1.3 : 0.5);
    // Бош + соч.
    final neckDir = Offset(math.sin(lean) * dir, -math.cos(lean));
    final head = shoulder + neckDir * (headR + 0.05 * h);
    canvas
      ..drawCircle(head, headR, Paint()..color = p.skin)
      ..drawArc(Rect.fromCircle(center: head, radius: headR), math.pi + lean * dir - 0.2, math.pi + 0.4, false,
          Paint()
            ..color = p.hair
            ..style = PaintingStyle.stroke
            ..strokeWidth = headR * 0.7);
  }

  @override
  bool shouldRepaint(covariant _CrowdPainter old) =>
      old.phrases != phrases || old.base != base || old.ceiling != ceiling;
}
