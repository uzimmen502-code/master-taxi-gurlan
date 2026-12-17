import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../floating/ava_bubble_overlay.dart' show avaBubbleBand, kAvaBubbleSize;
import '../floating/ava_robot.dart';
import 'ava_tour_model.dart';

/// Тур кўриниши (эга дизайни 2026-12-15, прототип `ava_ai_7kun.html`):
/// * саломлашишда робот экран марказига (тепа чегарадан пастда) сузиб келади, экран хиралашади;
/// * қадамда робот ҲАҚИҚИЙ элемент ёнига боради, қолган экран хиралашади, элемент #FFA500 нур билан ёритилади,
///   керак бўлса экран ўзи сурилади ([AvaTourConfig.scrollTo]); кўпик карточкаси элементни ЁПМАЙДИ (пастида ёки
///   тепасида), «i / N  [Ўтказиб юбориш] [амал] [Кейинги]  ×»; фойдаланувчи босмагунча кутади;
/// * робот чегаралари пуфакча билан бир хил ([avaBubbleBand]: тепа 120 px ва пастки 150 px га кирмайди);
/// * робот ўчиқ (`ai_bubble` ёпиқ / ўчирилган) — роботсиз, фақат карточка ([AvaTourConfig.robot]).
/// Тур шаффоф route'да — остидаги бош экран кўриниб туради, пуфакча эса яширинади (`isOverlayRoute`).

/// Элемент атрофидаги бўшлиқ ва ёритиш радиуси (прототип: 6 px, 16 px).
const kAvaTourHolePad = 6.0;
const kAvaTourHoleRadius = 16.0;

/// Хиралаштириш (прототип `--ph-dim`: rgba(12,14,18,.58)).
const kAvaTourDim = Color(0x940C0E12);

/// Ёритиш нури — бренд #FFA500.
const kAvaTourGlow = AvaLight.brand;

/// Робот ва карточка ҳаракати (прототип: .6 с, cubic-bezier(.3,.8,.3,1)).
const kAvaTourMove = Duration(milliseconds: 600);
const kAvaTourCurve = Cubic(0.3, 0.8, 0.3, 1);

/// Карточка учун камида шунча жой қолсин (элемент жуда баланд бўлса — ёритиш шунгача қисқаради).
const kAvaTourCardMinSpace = 300.0;

@immutable
class AvaTourConfig {
  const AvaTourConfig({
    required this.steps,
    required this.registered,
    required this.rectOf,
    required this.scrollTo,
    this.firstName = '',
    this.robot = true,
    this.robotRect,
    this.adPrice,
    this.onStep,
  });

  /// Кўринадиган бўлимлар бўйича қадамлар ([buildAvaTourSteps]).
  final List<AvaTourStepSpec> steps;

  /// Рўйхатдан ўтганми (саломлашиш исм билан; амал тугмалари).
  final bool registered;
  final String firstName;

  /// Робот кўрсатиладими (`ai_bubble` ёқиқ ва фойдаланувчи ўчирмаган).
  final bool robot;

  /// Ҳақиқий элементнинг экрандаги жойи; `null` — топилмади (қадам ўтказиб юборилади).
  final Rect? Function(AvaTourStepId id) rectOf;

  /// Элементни кўринадиган жойга суриш (бош экран скролли); сурилиш тугагач қайтади.
  final Future<void> Function(AvaTourStepId id) scrollTo;

  /// Роботнинг тинч ҳолатдаги жойи (⑦ қадам — пуфакча турадиган жой).
  final Rect Function(Size size, EdgeInsets padding)? robotRect;

  /// Тепа банер реклама нархи (тарифдан, форматланган); `null` — рақамсиз матн.
  final Future<String?> Function()? adPrice;

  /// Қадам алмашди (бош экран: ① да ҳамён слайдини ушлаб туриш); `null` — қадам йўқ (саломлашиш/якун/ёпилди).
  final ValueChanged<AvaTourStepId?>? onStep;
}

/// Турни очади. Натижа — қандай тугагани ([AvaTourOutcome]); route ташқаридан ёпилса — `closed`.
Future<AvaTourOutcome> showAvaTour(BuildContext context, AvaTourConfig config) async {
  final r = await Navigator.of(context).push<AvaTourOutcome>(PageRouteBuilder<AvaTourOutcome>(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, __, ___) => AvaTourView(config: config),
    transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
  ));
  config.onStep?.call(null);
  return r ?? const AvaTourOutcome(AvaTourEnd.closed);
}

/// Виджетнинг экрандаги жойи (глобал); чизилмаган/ўлчанмаган — `null`.
Rect? avaTourRectOf(BuildContext? context) {
  if (context == null || !context.mounted) return null;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// [root] остидаги [key] калитли биринчи виджетнинг жойи (мавжуд ValueKey'лар бўйича — карточкалар, «＋» тугмаси;
/// бош экран кодига янги калит қўшилмайди). Фақат build'дан ташқарида чақирилади.
Rect? avaTourRectOfKey(BuildContext? root, Key key) {
  if (root == null || !root.mounted) return null;
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget.key == key) {
      found = e;
      return;
    }
    e.visitChildElements(visit);
  }

  root.visitChildElements(visit);
  return avaTourRectOf(found);
}

/// Бир нечта элементнинг умумий жойи (топилмаганлари ташланади); ҳеч бири йўқ — `null`.
Rect? avaTourUnion(Iterable<Rect?> rects) {
  Rect? out;
  for (final r in rects) {
    if (r == null) continue;
    out = out == null ? r : out.expandToInclude(r);
  }
  return out;
}

/// Роботсиз/роботли жойлашув (соф ҳисоб — тест учун): робот (бўлса), карточка тепаси ёки пасти ва энг катта баландлиги.
typedef AvaTourLayout = ({Rect? robot, double? cardTop, double? cardBottom, double cardMaxHeight});

/// Элемент жуда баланд бўлса — ёритиш карточкага жой қоладиган баландликкача қисқаради (тепаси сақланади).
Rect avaTourClipHole(Rect hole, Size size, EdgeInsets padding, {required bool robot}) {
  final bottomLimit = size.height - padding.bottom - 8;
  final below = robot ? kAvaTourHolePad + kAvaBubbleSize + 4 : 12.0;
  final maxH = bottomLimit - hole.top - below - kAvaTourCardMinSpace;
  if (hole.height <= maxH || maxH < 72) return hole;
  return Rect.fromLTWH(hole.left, hole.top, hole.width, maxH);
}

/// Жойлашув: [hole] `null` — саломлашиш/савол/якун (робот марказда, карточка остида); [robotAt] — ⑦ қадам (робот
/// ўз жойида, ёритиш унинг атрофида). Карточка ёритилган жойни ЁПМАЙДИ: пастида жой етса (ёки кўпроқ бўлса) —
/// пастида, акс ҳолда тепасида. Робот [avaBubbleBand] оралиғидан чиқмайди.
AvaTourLayout avaTourLayout({
  required Size size,
  required EdgeInsets padding,
  required Rect? hole,
  required bool robot,
  Rect? robotAt,
}) {
  const r = kAvaBubbleSize;
  final band = avaBubbleBand(size, padding);
  final topLimit = padding.top + 8;
  final bottomLimit = size.height - padding.bottom - 8;
  double clampRobot(double top) => top.clamp(band.top, band.bottom);
  final rightLeft = size.width - 12 - r;

  if (robotAt != null) {
    final h = robotAt.inflate(kAvaTourHolePad);
    final above = h.top - 10 - topLimit;
    final below = bottomLimit - h.bottom - 10;
    return above >= below
        ? (robot: robotAt, cardTop: null, cardBottom: h.top - 10, cardMaxHeight: math.max(120, above))
        : (robot: robotAt, cardTop: h.bottom + 10, cardBottom: null, cardMaxHeight: math.max(120, below));
  }

  if (hole == null) {
    final robotTop = clampRobot(band.top);
    final rect = robot ? Rect.fromLTWH((size.width - r) / 2, robotTop, r, r) : null;
    final cardTop = robot ? robotTop + r + 8 : math.max(topLimit, band.top);
    return (robot: rect, cardTop: cardTop, cardBottom: null, cardMaxHeight: math.max(120, bottomLimit - cardTop));
  }

  final gap = robot ? kAvaTourHolePad + r + 4 : 12.0;
  final spaceBelow = bottomLimit - hole.bottom - gap;
  final spaceAbove = hole.top - gap - topLimit;
  final placeBelow = spaceBelow >= kAvaTourCardMinSpace || spaceBelow >= spaceAbove;
  if (placeBelow) {
    final robotTop = clampRobot(hole.bottom + kAvaTourHolePad);
    var cardTop = robot ? math.max(hole.bottom + 12, robotTop + r + 4) : hole.bottom + 12;
    // Жой жуда кам — карточка камида 140 px бўлсин (камдан-кам: кичик экран, катта шрифт).
    cardTop = math.min(cardTop, bottomLimit - 140);
    return (
      robot: robot ? Rect.fromLTWH(rightLeft, robotTop, r, r) : null,
      cardTop: cardTop,
      cardBottom: null,
      cardMaxHeight: bottomLimit - cardTop,
    );
  }
  final robotTop = clampRobot(hole.top - kAvaTourHolePad - r);
  var cardBottom = robot ? math.min(hole.top - 12, robotTop - 4) : hole.top - 12;
  cardBottom = math.max(cardBottom, topLimit + 140);
  return (
    robot: robot ? Rect.fromLTWH(rightLeft, robotTop, r, r) : null,
    cardTop: null,
    cardBottom: cardBottom,
    cardMaxHeight: cardBottom - topLimit,
  );
}

enum _Phase { greet, persona, step, finish }

class AvaTourView extends StatefulWidget {
  const AvaTourView({super.key, required this.config});

  final AvaTourConfig config;

  static const cardKey = ValueKey('ava_tour_card');
  static const robotKey = ValueKey('ava_tour_robot');
  static const scrimKey = ValueKey('ava_tour_scrim');
  static const startKey = ValueKey('ava_tour_start');
  static const laterKey = ValueKey('ava_tour_later');
  static const registerKey = ValueKey('ava_tour_register');
  static const personaSkipKey = ValueKey('ava_tour_persona_skip');
  static const nextKey = ValueKey('ava_tour_next');
  static const skipKey = ValueKey('ava_tour_skip');
  static const closeKey = ValueKey('ava_tour_close');
  static const ctaKey = ValueKey('ava_tour_cta');
  static const counterKey = ValueKey('ava_tour_counter');
  static const beginKey = ValueKey('ava_tour_begin');
  static Key personaKey(AvaTourPersona p) => ValueKey('ava_tour_persona_${p.name}');

  @override
  State<AvaTourView> createState() => _AvaTourViewState();
}

class _AvaTourViewState extends State<AvaTourView> {
  AvaTourConfig get _cfg => widget.config;
  List<AvaTourStepSpec> get _steps => _cfg.steps;

  _Phase _phase = _Phase.greet;
  int _i = 0;
  AvaTourPersona? _persona;

  /// Ёритилган элемент (глобал); `null` — йўқ (саломлашиш, савол, якун ёки элемент ҳали ўлчанмаган).
  Rect? _target;

  /// Қадамга ўтиш (сурилиш, ўлчаш) — шу пайтда тугмалар ўчиқ.
  bool _moving = false;
  int _gen = 0;
  String? _adPrice;
  bool _ended = false;

  /// Охирги чизилган ёритиш ва робот жойи — кейинги қадамга ўтилаётганда шу ерда кутади.
  Rect? _lastHole;
  Rect? _lastRobot;

  /// Биринчи кадр: робот пуфакча турган жойидан бошлаб марказга «сузиб» келади (прототип: саломлашиш).
  bool _entering = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _entering = false);
    });
    final load = _cfg.adPrice;
    if (load != null) {
      unawaited(load().then((v) {
        if (mounted && v != null) setState(() => _adPrice = v);
      }, onError: (Object e) => debugPrint('[AvaTour] AD_PRICE_FAILED: $e')));
    }
  }

  void _end(AvaTourEnd end, {AvaTourStepId? step}) {
    if (_ended) return;
    _ended = true;
    debugPrint('[AvaTour] end=${end.name} step=${step?.name ?? (_phase == _Phase.step ? _steps[_i].id.name : '-')}');
    Navigator.of(context).pop(AvaTourOutcome(end, step: step, persona: _persona));
  }

  void _pickPersona(AvaTourPersona p) {
    _persona = p;
    unawaited(_goStep(0));
  }

  Future<void> _goStep(int i) async {
    if (i >= _steps.length) {
      _finish();
      return;
    }
    final gen = ++_gen;
    final s = _steps[i];
    setState(() {
      _phase = _Phase.step;
      _i = i;
      _moving = true;
    });
    _cfg.onStep?.call(s.id);
    if (s.id != AvaTourStepId.robot) {
      try {
        await _cfg.scrollTo(s.id);
      } catch (e) {
        debugPrint('[AvaTour] SCROLL_FAILED ${s.id.name}: $e');
      }
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || gen != _gen) return;
    final rect = _measure(s.id);
    if (rect == null) {
      // Элемент топилмади (масалан, кечикиб яширилди) — кейинги қадам.
      debugPrint('[AvaTour] TARGET_NOT_FOUND ${s.id.name}');
      unawaited(_goStep(i + 1));
      return;
    }
    setState(() {
      _target = rect;
      _moving = false;
    });
    // Расмлар кеч юкланиб жой силжиса — бир марта қайта ўлчанади.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted || gen != _gen) return;
    final again = _measure(s.id);
    if (again != null && again != _target) setState(() => _target = again);
  }

  Rect? _measure(AvaTourStepId id) {
    if (id == AvaTourStepId.robot) {
      final f = _cfg.robotRect;
      if (f == null) return null;
      final mq = MediaQuery.of(context);
      return f(mq.size, mq.padding);
    }
    return _cfg.rectOf(id);
  }

  void _finish() {
    _gen++;
    _cfg.onStep?.call(null);
    setState(() {
      _phase = _Phase.finish;
      _target = null;
      _moving = false;
    });
  }

  void _next() {
    if (_moving) return;
    if (_i >= _steps.length - 1) {
      _finish();
    } else {
      unawaited(_goStep(_i + 1));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final reduce = mq.disableAnimations;
    final step = _phase == _Phase.step ? _steps[_i] : null;
    final isRobotStep = step?.id == AvaTourStepId.robot;
    final rawHole = step == null || _target == null
        ? null
        : isRobotStep
            ? _target!.inflate(kAvaTourHolePad)
            : avaTourClipHole(_target!.inflate(kAvaTourHolePad), size, mq.padding, robot: _cfg.robot);
    final layout = avaTourLayout(
      size: size,
      padding: mq.padding,
      hole: isRobotStep ? null : rawHole,
      robot: _cfg.robot,
      robotAt: isRobotStep ? _target : null,
    );
    // Қадамга ўтилмоқда (сурилиш/ўлчаш): ёритиш ва робот аввалги жойида кутади, карточка яширин.
    final waiting = _phase == _Phase.step && (_target == null || _moving);
    final centre = Rect.fromCenter(center: size.center(Offset.zero), width: 0, height: 0);
    final move = reduce ? Duration.zero : kAvaTourMove;
    final hole = waiting ? _lastHole : rawHole;
    final robotAt = waiting ? (_lastRobot ?? layout.robot) : layout.robot;
    if (!waiting) {
      _lastHole = rawHole;
      _lastRobot = layout.robot;
    }
    final rest = _entering ? _cfg.robotRect?.call(size, mq.padding) : null;
    final robotRect = rest ?? robotAt ?? Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, mq.padding.top + 140, 0, 0);

    return PopScope(
      canPop: false,
      // «Орқага»: саломлашишда — «Кейинроқ», қолган ҳолатда — ёпиш.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _end(_phase == _Phase.greet ? AvaTourEnd.later : AvaTourEnd.closed);
      },
      child: Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          // Хиралаштириш + ёритиш; ҳамма босишни ушлайди (остидаги экран босилмайди).
          Positioned.fill(
            child: GestureDetector(
              key: AvaTourView.scrimKey,
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: TweenAnimationBuilder<Rect?>(
                tween: RectTween(end: hole ?? centre),
                duration: reduce ? Duration.zero : const Duration(milliseconds: 450),
                curve: Curves.easeInOutCubic,
                builder: (context, rect, _) => CustomPaint(
                  painter: AvaTourScrimPainter(hole: rect),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
          if (_cfg.robot)
            AnimatedPositioned(
              duration: move,
              curve: kAvaTourCurve,
              left: robotRect.left,
              top: robotRect.top,
              width: kAvaBubbleSize,
              height: kAvaBubbleSize,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: robotAt == null ? 0 : 1,
                  child: AvaRobot(
                    key: AvaTourView.robotKey,
                    size: kAvaBubbleSize,
                    mood: _phase == _Phase.greet || _phase == _Phase.finish ? AvaRobotMood.happy : AvaRobotMood.idle,
                    animate: !reduce,
                    sway: !reduce,
                  ),
                ),
              ),
            ),
          if (!waiting)
            Positioned(
              left: 12,
              right: 12,
              top: layout.cardTop,
              bottom: layout.cardBottom == null ? null : size.height - layout.cardBottom!,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: layout.cardMaxHeight),
                child: AnimatedSwitcher(
                  duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
                  child: KeyedSubtree(
                    key: ValueKey('${_phase.name}_$_i'),
                    child: _card(context, step),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  // ─── Карточка ──────────────────────────────────────────────────────────────

  /// Карточка: матн (жой етмаса — ўзи айланади) ва остида доим кўринадиган тугмалар қатори.
  Widget _card(BuildContext context, AvaTourStepSpec? step) {
    final c = context.ava;
    final (content, footer) = switch (_phase) {
      _Phase.greet => _greet(context),
      _Phase.persona => _personaQ(context),
      _Phase.step => _stepBody(context, step!),
      _Phase.finish => _finishBody(context),
    };
    return Container(
      key: AvaTourView.cardKey,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 30, offset: Offset(0, 10))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                  child: content,
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 14), child: footer),
            ],
          ),
        ),
      ),
    );
  }

  TextStyle _h(BuildContext context) =>
      TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.3, color: context.ava.ink);
  TextStyle _p(BuildContext context) => TextStyle(fontSize: 13.5, height: 1.5, color: context.ava.ink);
  TextStyle _sub(BuildContext context) => TextStyle(fontSize: 13, height: 1.5, color: context.ava.ink2);

  Widget _btn(String label, VoidCallback? onTap, {Key? key, bool primary = false}) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    const pad = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    const text = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700);
    if (primary) {
      return FilledButton(
        key: key,
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: AvaLight.brand,
          foregroundColor: AvaLight.brandInk,
          padding: pad,
          minimumSize: const Size(44, 40),
          shape: shape,
          textStyle: text,
        ),
        child: Text(label),
      );
    }
    return OutlinedButton(
      key: key,
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: context.ava.ink,
        side: BorderSide(color: context.ava.line),
        padding: pad,
        minimumSize: const Size(44, 40),
        shape: shape,
        textStyle: text,
      ),
      child: Text(label),
    );
  }

  (Widget, Widget) _greet(BuildContext context) {
    final reg = _cfg.registered;
    final name = _cfg.firstName.trim();
    final title = reg && name.isNotEmpty
        ? context.tr('tour_greet_title_reg').replaceAll('{name}', name)
        : context.tr('tour_greet_title_guest');
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: _h(context)),
          const SizedBox(height: 8),
          Text(context.tr(reg ? 'tour_greet_reg_p1' : 'tour_greet_guest_p1'), style: _p(context)),
          const SizedBox(height: 8),
          Text(context.tr(reg ? 'tour_greet_reg_p2' : 'tour_greet_guest_p2'), style: _p(context)),
          const SizedBox(height: 8),
          Text(context.tr(reg ? 'tour_greet_reg_sub' : 'tour_greet_guest_sub'), style: _sub(context)),
        ],
      ),
      Wrap(spacing: 6, runSpacing: 6, children: [
        _btn(context.tr('tour_btn_start'), () => setState(() => _phase = _Phase.persona),
            key: AvaTourView.startKey, primary: true),
        if (!reg) _btn(context.tr('tour_btn_register'), () => _end(AvaTourEnd.register), key: AvaTourView.registerKey),
        _btn(context.tr('tour_btn_later'), () => _end(AvaTourEnd.later), key: AvaTourView.laterKey),
      ]),
    );
  }

  (Widget, Widget) _personaQ(BuildContext context) {
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('tour_persona_title'), style: _h(context)),
          const SizedBox(height: 8),
          Text(context.tr('tour_persona_body'), style: _p(context)),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in AvaTourPersona.values)
              _btn(context.tr(kAvaTourPersonaLabelKeys[p]!), () => _pickPersona(p), key: AvaTourView.personaKey(p)),
          ]),
          const SizedBox(height: 4),
          TextButton(
            key: AvaTourView.personaSkipKey,
            onPressed: () => _pickPersona(AvaTourPersona.all),
            style: TextButton.styleFrom(foregroundColor: AvaLight.brandText, padding: EdgeInsets.zero),
            child: Text(context.tr('skip')),
          ),
        ],
      ),
    );
  }

  (Widget, Widget) _stepBody(BuildContext context, AvaTourStepSpec s) {
    final n = _steps.length;
    final mine = avaTourMineKey(_persona, s.id);
    final sub = s.id == AvaTourStepId.wallet && _adPrice != null
        ? context.tr(kAvaTourWalletSubPriceKey).replaceAll('{price}', _adPrice!)
        : context.tr(s.subKey);
    final last = _i >= n - 1;
    final ctaRegister = avaTourCtaIsRegister(s, registered: _cfg.registered);
    final cta = s.ctaKey;
    final enabled = !_moving;
    final text = Padding(
      // «×» учун жой.
      padding: const EdgeInsets.only(right: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr(s.titleKey), style: _h(context)),
          if (mine != null) ...[
            const SizedBox(height: 8),
            Container(
              key: const ValueKey('ava_tour_mine'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(color: AvaLight.brandSoft, borderRadius: BorderRadius.circular(10)),
              child: Text(
                context.tr('tour_mine_prefix').replaceAll('{text}', context.tr(mine)),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AvaLight.brandText),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(context.tr(s.bodyKey), style: _p(context)),
          const SizedBox(height: 6),
          Text(sub, key: const ValueKey('ava_tour_sub'), style: _sub(context)),
        ],
      ),
    );
    final footer = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 8,
      spacing: 8,
      children: [
        Text(
          context.tr('tour_counter').replaceAll('{i}', '${_i + 1}').replaceAll('{n}', '$n'),
          key: AvaTourView.counterKey,
          style: TextStyle(fontSize: 13, color: context.ava.ink2, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _btn(context.tr('skip'), () => _end(AvaTourEnd.skipped), key: AvaTourView.skipKey),
          if (cta != null)
            ctaRegister
                ? _btn(context.tr('tour_btn_register'), enabled ? () => _end(AvaTourEnd.register) : null,
                    key: AvaTourView.ctaKey)
                : _btn(context.tr(cta), enabled ? () => _end(AvaTourEnd.cta, step: s.id) : null,
                    key: AvaTourView.ctaKey),
          _btn(context.tr(last ? 'tour_btn_finish' : 'next'), enabled ? _next : null,
              key: AvaTourView.nextKey, primary: true),
        ]),
      ],
    );
    return (
      Stack(clipBehavior: Clip.none, children: [
        text,
        Positioned(
          top: -10,
          right: -10,
          child: IconButton(
            key: AvaTourView.closeKey,
            tooltip: context.tr('close'),
            icon: Icon(Icons.close_rounded, color: context.ava.ink2),
            onPressed: () => _end(AvaTourEnd.closed),
          ),
        ),
      ]),
      footer,
    );
  }

  (Widget, Widget) _finishBody(BuildContext context) {
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('tour_finish_title'), style: _h(context)),
          const SizedBox(height: 8),
          Text(context.tr('tour_finish_body'), style: _p(context)),
          if (_cfg.robot) ...[
            const SizedBox(height: 6),
            Text(context.tr('tour_finish_sub'), style: _sub(context)),
          ],
        ],
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: _btn(context.tr('tour_btn_begin'), () => _end(AvaTourEnd.finished),
            key: AvaTourView.beginKey, primary: true),
      ),
    );
  }
}

/// Хиралаштириш ва ёритиш: [hole] атрофи хира, ичи очиқ, чети #FFA500 чизиқ ва ташқи нур. [hole] кенглиги ~0 —
/// бутун экран хира (саломлашиш, савол, якун).
class AvaTourScrimPainter extends CustomPainter {
  const AvaTourScrimPainter({required this.hole});

  final Rect? hole;

  @override
  void paint(Canvas canvas, Size size) {
    final h = hole;
    final full = Offset.zero & size;
    final dim = Paint()..color = kAvaTourDim;
    if (h == null || h.width < 1 || h.height < 1) {
      canvas.drawRect(full, dim);
      return;
    }
    final rr = RRect.fromRectAndRadius(h, const Radius.circular(kAvaTourHoleRadius));
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(full), Path()..addRRect(rr)),
      dim,
    );
    // Ташқи нур (прототип: 0 0 22px 8px rgba(255,165,0,.55)) ва 3 px чизиқ.
    canvas.drawRRect(
      rr.inflate(4),
      Paint()
        ..color = kAvaTourGlow.withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 11),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = kAvaTourGlow,
    );
  }

  @override
  bool shouldRepaint(AvaTourScrimPainter old) => old.hole != hole;
}
