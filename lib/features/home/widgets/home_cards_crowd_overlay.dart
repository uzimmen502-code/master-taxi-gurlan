import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// «Бозорлар» бўлимидаги «AVA Супермаркет» + остидаги карточка (2026-12-06 дан «FOOD City») устидаги анимация
/// қатлами (эга 2026-12-01; намуна тасдиқланган). Эга 2026-12-04 (А вариант): гўё Супермаркетдан харид қилиб
/// қайтишаётгандек:
///  • юқори карточка пасти бўйлаб гуруҳлар (9–10 / 6–7 киши) чапдан ўнгга, ҳар бири ўз тезлигида югуради;
///  • гуруҳ ўтиб бўлгач — ўша карточка пасти бўйлаб ўнгдан чапга сумка билан секин қайтади
///    (кичик сумка — тезроқ; катта сумка — секин, гавда олдинга эгилган); қайтиш тугамасдан янги гуруҳ келади
///    (бир чизиқда: бирлари киради, бирлари сумка билан чиқади);
///  • қайтаётганлар [phrases] (7 та, эга матни) ни навбат билан айтади: ёзув бошдан кичик чиқиб, кўтарилиб
///    узлуксиз катталашади ва [HomeCardsCrowdOverlay.ceilingKey] (қидирув майдончаси) остида хиралашиб эрийди
///    (эга 2026-12-04; аввал — юқори карточканинг тепа четида).
/// Эга 2026-12-06: ҳар гуруҳнинг ~30 % и Супермаркет қаторининг ТУРЛИ жойларидан пастки карточка қаторига тушади —
/// ҳар бири ўз усулида: осилиб, сирпаниб ёки сакраб; пастга тушганлар пастки қатор бўйлаб югуриб ўтади ва ўша
/// қатордан сумка билан қайтади (гапирмайди — гаплар фақат Супермаркет қаторидагилардан); пастдан
/// қайтаётганларнинг ~15 % и йўлда тепага чиқиб олиб, қайтишни Супермаркет қаторида тугатади. Пастки карточка
/// бўлмаса (фақат Супермаркет) — ҳеч ким тушмайди. Қолган 70 % аввалгидек (ўша уруғ, ўша ҳаракат).
/// Эга 2026-12-06 («исм билан чақириш»): Супермаркет қаторида бир томонга кетма-кет юраётган уч киши (сумка билан
/// қайтаётганлар ёки югурувчилар) фойдаланувчини исми билан чақиради — 0,0 с олдиндаги, 0,5 с орқасидаги, 1,0 с
/// ундан кейингиси ([callTexts]); ҳар гап ўша одамнинг тепасида пуфакда, у билан бирга юради; кейинги гап чиққанда
/// олдингиси хиралашиб йўқолади; гапираётган одам фойдаланувчига юзланади (олддан кўриниш).
/// Эга 2026-12-06 («очилгандан 1 сониядан кейин», «алмашиниб чиқсин», «ким кутиб ўтиради»): исм бўлса — биринчи
/// чақириш қатлам кўрингандан 1 с кейин ([_talkFirst]); кейин навбатма-навбат: чақириш тугагач 2 с ([_talkGap]) →
/// битта оддий гап (7 тасидан навбатдагиси, тартиб билан) → у тугагач 2 с → чақириш … ([_TalkPlan]). Чақириш
/// навбатида мос уч киши бўлмаса — кутилмайди, шу навбатда кейинги оддий гап. Саҳна «давом этаётган» ҳолатдан
/// бошланади ([_sceneOrigin]: Супермаркет қаторида югураётганлар ҳам, сумка билан қайтаётганлар ҳам бор). Исм бўш
/// ёки жинс номаълум — чақириш йўқ, оддий гаплар аввалгидек (ҳар гуруҳда 7 та).
/// Карточкалар ўзгармайди (дизайн, расм, матн, босиш): қатлам [IgnorePointer]. «Ҳаракатни камайтириш» ёқилган —
/// анимация йўқ; экрандан скролл билан чиққанда ёки [TickerMode] ўчганда (бошқа таб) — тўхтайди, қайтганда шу
/// жойидан давом этади; янги қатлам — яна бошидан (чақириш 1 с да).
class HomeCardsCrowdOverlay extends StatefulWidget {
  const HomeCardsCrowdOverlay({
    super.key,
    required this.child,
    required this.phrases,
    this.topCardHeight = 76,
    this.ceilingKey,
    this.viewerName = '',
    this.viewerGender = '',
    this.callTexts,
    this.debugTimeOffset,
  });

  final Widget child;
  final List<String> phrases;
  final double topCardHeight;

  /// Эга 2026-12-06: фойдаланувчи исми (тўлиқ бўлиши мумкин — биринчи сўзи олинади, [homeCrowdFirstName]).
  final String viewerName;

  /// `'male'` / `'female'` (`users.gender` қийматлари); бошқа қиймат — номаълум, чақириш йўқ.
  final String viewerGender;

  /// Чақириш матнлари (тил файлидан, `{name}` — исм ўрни). `null` — чақириш йўқ.
  final HomeCrowdCallTexts? callTexts;

  /// Эга 2026-12-04: ёзувлар шу виджетнинг (бош экранда — қидирув майдончаси) пастки четигача кўтарилиб
  /// катталашади ва ўша ерда эрийди; ҳар кадрда ўлчанади (майдонча остида натижалар очилса — уларнинг остигача).
  /// `null` ёки ўлчаб бўлмаса — Супермаркет карточкасининг тепа чети.
  final GlobalKey? ceilingKey;

  /// Фақат намуна/тест учун: саҳна шу пайтдан бошланади (сония; painter вақти = шу + 0,5 + кўринган вақт).
  /// `null` (иловада) — [_sceneOrigin].
  final double? debugTimeOffset;

  @override
  State<HomeCardsCrowdOverlay> createState() => _HomeCardsCrowdOverlayState();
}

/// Эга 2026-12-06: чақириш гаплари шаблонлари (`home_crowd_call_*`): 1–2-гап — жинс бўйича, 3-гап — ҳаммага.
typedef HomeCrowdCallTexts = ({String male1, String female1, String male2, String female2, String third});

/// Исмнинг биринчи сўзи; [_nameMax] белгидан узун бўлса — қисқартирилиб «…» билан.
String homeCrowdFirstName(String full) {
  final t = full.trim();
  if (t.isEmpty) return '';
  final first = t.split(RegExp(r'\s+')).first;
  final c = first.characters;
  return c.length <= _nameMax ? first : '${c.take(_nameMax - 1)}…';
}

/// Уч гап (олдиндаги, орқасидаги, ундан кейинги одам учун). `null` — кетма-кетлик кўрсатилмайди: матн йўқ,
/// исм бўш ёки жинс `'male'` / `'female'` эмас (таклиф, 2026-12-06 — эга тасдиғи кутилмоқда).
List<String>? homeCrowdCallLines({required String name, required String gender, HomeCrowdCallTexts? texts}) {
  final first = homeCrowdFirstName(name);
  final g = gender.trim().toLowerCase();
  if (texts == null || first.isEmpty || (g != 'male' && g != 'female')) return null;
  final female = g == 'female';
  return [
    (female ? texts.female1 : texts.male1).replaceAll('{name}', first),
    (female ? texts.female2 : texts.male2).replaceAll('{name}', first),
    texts.third.replaceAll('{name}', first),
  ];
}

class _HomeCardsCrowdOverlayState extends State<HomeCardsCrowdOverlay> with SingleTickerProviderStateMixin {
  /// Қатлам кўринган вақт (с; тўхтаб турган пайтлар ҳисобланмайди) — яратилганда 0.
  final _time = ValueNotifier<double>(0);

  /// Ёзувлар эрийдиган чизиқ — қатлам координатасида (манфий — карточкадан юқорида).
  final _ceiling = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker((e) {
    _measureCeiling();
    _time.value = _base + e.inMicroseconds / 1e6;
  });

  /// Тўхтатилгунча кўринган вақт — қайта ёқилганда шу ердан давом этади.
  double _base = 0;

  /// Кўринган вақт — исм билан чақириш шу пайтдан ёқилган (исм кечроқ келиши мумкин); `null` — чақириш йўқ.
  double? _callFrom;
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

  // TickerMode ўчганда (бошқа таб, устида бошқа саҳифа) тикер фақат «овозсиз» бўлади, вақти эса юраверади —
  // шунинг учун бу ерда тўхтатилади: қайтганда навбатма-навбат режа ўша жойидан давом этади.
  void _sync() {
    final run = _onScreen && TickerMode.valuesOf(context).enabled && !MediaQuery.disableAnimationsOf(context);
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _base = _time.value;
      _ticker.stop();
    }
  }

  // Чақириш гаплари — исм/тил/шрифт ўзгаргандагина қайта ўлчанади (ҳар кадрда эмас).
  List<TextPainter>? _callTp;
  String _callKey = '';

  List<TextPainter>? _callPainters(String? family) {
    final lines = homeCrowdCallLines(name: widget.viewerName, gender: widget.viewerGender, texts: widget.callTexts);
    _callFrom = lines == null ? null : (_callFrom ?? _time.value);
    final key = lines == null ? '' : '${lines.join('\n')}|$family';
    if (key != _callKey) {
      _disposeCallPainters();
      _callKey = key;
      _callTp = lines == null
          ? null
          : [
              for (final l in lines)
                TextPainter(
                  text: TextSpan(
                    text: l,
                    style: TextStyle(
                        fontFamily: family, fontSize: 12.5, fontWeight: FontWeight.w800, height: 1.15, color: _callInk),
                  ),
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  ellipsis: '…',
                )..layout(maxWidth: 240),
            ];
    }
    return _callTp;
  }

  void _disposeCallPainters() {
    for (final tp in _callTp ?? const <TextPainter>[]) {
      tp.dispose();
    }
    _callTp = null;
  }

  @override
  void dispose() {
    _scroll?.removeListener(_checkVisible);
    _ticker.dispose();
    _time.dispose();
    _ceiling.dispose();
    _disposeCallPainters();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    final family = DefaultTextStyle.of(context).style.fontFamily;
    final calls = _callPainters(family);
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
                    calls: calls,
                    callFrom: _callFrom,
                    start: widget.debugTimeOffset,
                    fontFamily: family,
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
const _phraseSlots = 7; // эга матнидаги гаплар сони (home_crowd_p1..p7)

// Эга 2026-12-06 — исм билан чақириш. Вақтлар (с) — кетма-кетлик бошидан.
const _callStep = 0.5; // гаплар оралиғи (эга: 0,0 / 0,5 / 1,0 с)
const _callPop = 0.12; // гап пайдо бўлиши (пуфак 60 % дан 100 % гача катталашади)
const _callFade = 0.25; // кейинги гап чиққанда олдингиси шунча вақтда хиралашиб йўқолади
const _callLast = 1.6; // учинчи гап туриши (ундан кейин гап йўқ) — таклиф
const _callLen = 2 * _callStep + _callLast + _callFade; // бутун кетма-кетлик

// Эга 2026-12-06 — навбатма-навбат режа ([_TalkPlan]).
const _talkFirst = 1.0; // биринчи чақириш — қатлам кўрингандан 1 с кейин
const _talkGap = 2.0; // ҳар бири (чақириш ёки оддий гап) олдингиси тугагач шунча вақтдан кейин — кутилмайди
// Чақириш навбатида мос уч киши шу вақт ичида пайдо бўлса — чақириш шу пайтда (оралиқ ≤ 2 × [_talkGap] = 4 с), акс
// ҳолда навбат пайтида оддий гап (режа олдиндан ҳисобланади — ҳеч қачон кутиб турилмайди).
const _callPatience = _talkGap;
const _talkScan = 0.05; // шу қадам билан текширилади
const _sceneFrom = 2 * _groupPeriod + 1; // саҳна бошланиши шу пайтдан қидирилади (2-гуруҳ югуради, олдингилари қайтади)
const _sceneSpan = 8 * _groupPeriod; // номзодлар оралиғи (176 с)
const _sceneWindow = 120.0; // номзод шу биринчи 2 дақиқадаги чақиришлар сони бўйича баҳоланади
const _sceneRes = 0.1; // номзодлар қадами (с)

// Уч киши орасидаги масофа (px) пуфак кейингисига ўтаётганда: гаплар навбат билан чиқади (олдингиси 0,25 с да
// эрийди, янгиси устида), пуфак думи ҳар доим ўз одамининг боши устида ва у юзланган — бошлар 10 px оралиқда ҳам
// ажралади; 90 px дан узоқлари — бир гуруҳ эмас.
const _callMinGap = 10.0, _callMaxGap = 90.0;
const _callEdge = 14.0; // гапираётган одам карточка четидан шунча ичкарида
const _callInk = Color(0xFF15803D); // оддий гаплар ранги
const _nameMax = 14;

/// Эга 2026-12-06: гуруҳнинг шунча улуши пастки карточка қаторига тушади (гуруҳда `round(n × 0.3)` киши).
const _downShare = 0.30;

/// Эга 2026-12-06: пастки қатордан қайтаётганларнинг шунча улуши тепага чиқиб олади (гуруҳлар бўйлаб ўртача).
const _climbShare = 0.15;

/// Пастки карточка бор деб ҳисобланадиган энг кам масофа (Супермаркет қатори → қатлам пасти, px). Оддий ҳолатда
/// 86 (карточка 76 + оралиқ 10); фақат Супермаркет карточкаси бўлса — 0.
const _minLowerGap = 40.0;

const _climbDur = 2.0; // тепага чиқиш (с): 0.25 тайёрланиш + 5 тортилиш + 0.25 тикланиш
const _climbPulls = 5;

/// Пастга тушиш усули (эга 2026-12-06: «осилиб, сирпаниб, сакраб»). [dur] — давомийлиги (с), [adv] — шу вақтда
/// ўнгга силжиш (px; қўнган жойи = тушиш жойи + [adv]).
enum _Descent {
  hang(1.64, 3),
  slide(1.25, 64),
  jump(1.0, 44);

  const _Descent(this.dur, this.adv);
  final double dur;
  final double adv;
}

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

  // Эга 2026-12-06 — пастга тушиш / тепага чиқиш режаси (вақтлар гуруҳ бошидан, с).
  _Descent? descent; // `null` — Супермаркет қаторида қолади
  bool dropOdd = false, climbs = false, climbOdd = false; // қадам фазаси — тоқ (тушиш/чиқиш бошида оёқ ҳолати)
  double xDrop = 0, tDrop = 0, xLand = 0, tLand = 0, xClimb = 0, tClimb = double.infinity;
  late double tExit; // югуриб ўтиб, ўнг четдан чиққан вақт (тушмаганларда = [tTop])

  double get h => 19.0 * sc;
  double get strideRun => 1.05 * h;
  double get strideWalk => 0.62 * h * (bag == 2 ? 0.85 : 1);
  double get walkLean => const [0.06, 0.18, 0.40][bag];
  double get bagHandAng => bag == 0 ? -0.35 : -0.95 - bag * 0.12; // сумка тутган қўл — орқага чўзилган
}

class _Group {
  _Group(this.k, double w, bool lower)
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
      p.tExit = p.tTop;
      end = math.max(end, p.tTop);
      first = math.min(first, p.tTop);
    }
    // Гуруҳ тўлиқ ўтиб бўлгач қайтиш бошланади; чиқиш тартиби сақланади.
    for (final p in people) {
      p.tRet = end + 0.4 + (p.tTop - first) + p.retJitter;
    }
    retStart = end + 0.4;
    if (lower) _planDescents(w);
  }

  final int k;
  final double start;
  final List<_Person> people;
  late final double retStart;
  final Map<int, double> speakerX = {};

  /// Эга 2026-12-06. Алоҳида уруғ — тушмайдиганларнинг ранги, тезлиги, вақти аввалгидек қолади.
  void _planDescents(double w) {
    final lo = w * 0.12, hi = w - 30 - _Descent.slide.adv; // энг узун силжиш — сирпаниш; қўниш жойи четдан 30 px ичкарида
    if (hi - lo < 60) return; // жуда тор экран — ҳамма тепада
    final r = math.Random(k * 104729 + 31);
    final n = people.length;
    final dc = (n * _downShare).round(); // 9–10 → 3, 6–7 → 2
    final order = [for (var j = 0; j < n; j++) j]..shuffle(r);
    final s0 = r.nextInt(_Descent.values.length);
    final slot = (hi - lo) / dc; // ҳар бири ўз бўлагида — тушиш жойлари турлича
    final down = <_Person>[];
    for (var s = 0; s < dc; s++) {
      final p = people[order[s]];
      final d = p.descent = _Descent.values[(s0 + s) % _Descent.values.length];
      // Тушиш жойи — бутун қадамда (оёқлар тик): югуришдан тушишга ўтиш сакраб кетмайди.
      final m = ((lo + (s + 0.25 + 0.5 * r.nextDouble()) * slot + 25) / p.strideRun).round();
      p
        ..dropOdd = m.isOdd
        ..xDrop = m * p.strideRun - 25
        ..tDrop = p.delay + m * p.strideRun / p.vRun
        ..tLand = p.tDrop + d.dur
        ..xLand = p.xDrop + d.adv
        ..tExit = p.tLand + (w + 25 - p.xLand) / p.vRun
        ..tRet = math.max(p.tRet, p.tExit + 0.4);
      down.add(p);
    }
    // ~15 %: Вейл кетма-кетлиги (олтин кесим) — чиқувчилар гуруҳлар бўйлаб текис (узоқ узилишсиз), ўртача улуш 15 %.
    if ((k * 0.6180339887498949) % 1.0 < _climbShare * dc) {
      final p = down[r.nextInt(dc)];
      final m = ((w + 25 - w * (0.3 + 0.4 * r.nextDouble())) / p.strideWalk).round();
      p
        ..climbs = true
        ..climbOdd = m.isOdd
        ..xClimb = w + 25 - m * p.strideWalk
        ..tClimb = p.tRet + m * p.strideWalk / p.vRet;
    }
  }

  double retX(_Person p, double t, double w) => t <= p.tClimb
      ? w + 25 - (t - p.tRet) * p.vRet
      : p.xClimb - math.max(0.0, t - p.tClimb - _climbDur) * p.vRet;
  bool isReturning(_Person p, double t, double w) => t >= p.tRet && retX(p, t, w) > -30;

  /// Супермаркет қаторидаги x: [dir] −1 — сумка билан қайтиш, +1 — югуриш (тушгунча).
  double rowX(_Person p, double t, double w, int dir) => dir < 0 ? retX(p, t, w) : -25 + (t - p.delay) * p.vRun;

  /// [p] нинг [t] (гуруҳ бошидан) вақтдаги ҳолати [s] га; `false` — кўринмайди. Бир вақтда фақат битта ҳолат
  /// (қайтиш доим чиқиб кетгандан кейин).
  bool locate(_Person p, double t, double w, _Spot s) {
    final runT = t - p.delay;
    if (runT > 0 && t < p.tExit) {
      s.act = _Act.run;
      if (p.descent == null || t < p.tDrop) {
        s
          ..x = -25 + runT * p.vRun
          ..dist = runT * p.vRun
          ..low = false;
      } else if (t < p.tLand) {
        s
          ..act = _Act.descend
          ..u = t - p.tDrop;
      } else {
        final dist = (t - p.tLand) * p.vRun;
        s
          ..x = p.xLand + dist
          ..dist = dist
          ..low = true;
      }
      return true;
    }
    if (!isReturning(p, t, w)) return false;
    s.x = retX(p, t, w);
    if (t < p.tClimb) {
      s
        ..act = _Act.walk
        ..dist = (t - p.tRet) * p.vRet
        ..low = p.descent != null;
    } else if (t < p.tClimb + _climbDur) {
      s
        ..act = _Act.climb
        ..u = t - p.tClimb;
    } else {
      s
        ..act = _Act.walk
        ..dist = (t - p.tClimb - _climbDur) * p.vRet
        ..low = false;
    }
    return true;
  }
}

// ─── Исм билан чақириш режаси (эга 2026-12-06) ───────────────────────────────

/// Навбатма-навбат режадаги воқеа (вақтлар — умумий painter вақти, с): чақириш — [speakers] (олдиндаги, орқасидаги,
/// ундан кейинги; (гуруҳ, `people` индекси)), [dir] — улар юраётган томон (+1 — югурувчилар чапдан ўнгга, −1 — сумка
/// билан қайтаётганлар ўнгдан чапга) ёки оддий гап — [n]-гап (0..6), [x] — гапирувчи.
class _Talk {
  _Talk.call(this.at, this.dir, this.speakers)
      : n = -1,
        x = 0;
  _Talk.phrase(this.at, this.n, this.x)
      : dir = 0,
        speakers = const [];

  final double at, x;
  final int dir, n;
  final List<(int, int)> speakers;

  bool get isCall => n < 0;
  double get end => at + (isCall ? _callLen : _phraseLife);

  /// [k]-гуруҳнинг [i]-одами нечанчи гапни айтади (−1 — гапирмайди).
  int lineOf(int k, int i) {
    for (var j = 0; j < speakers.length; j++) {
      if (speakers[j].$1 == k && speakers[j].$2 == i) return j;
    }
    return -1;
  }
}

/// Эга 2026-12-06 («алмашиниб чиқсин», «ким кутиб ўтиради»): ҳар бири олдингиси тугагач [_talkGap] да бошланади —
/// чақириш → оддий гап (тартиб билан, 7 тадан кейин яна 1-си) → чақириш … Чақириш навбатида мос уч киши ([trioAt])
/// навбатдан кейин [_callPatience] ичида пайдо бўлса — чақириш ўша пайтда (оралиқ ≤ 4 с), бўлмаса — навбат пайтида
/// кейинги оддий гап, чақириш кейинги навбатда яна синаб кўрилади. Биринчи навбат [first] да. Натижа фақат вақтга
/// боғлиқ (детерминистик, олдиндан ҳисобланади): қатлам тўхтаб қайта ёқилса — ўша жойидан давом этади; янги қатлам
/// (вақт бошидан) — ўша режа қайта ҳисобланади.
class _TalkPlan {
  _TalkPlan(this.w, this.lower, this.first);

  final double w;
  final bool lower;
  final double first;
  final _ev = <_Talk>[];
  final _groups = <int, _Group>{};
  final _spot = _Spot();
  final _pose = _Pose();
  int _n = 0; // кейинги оддий гап
  bool _cut = false; // эски воқеалар унутилган

  _Group _g(int k) => _groups.putIfAbsent(k, () => _Group(k, w, lower));

  void _reset() {
    _ev.clear();
    _groups.clear();
    _n = 0;
    _cut = false;
  }

  void _extend(double t) {
    while (_ev.isEmpty || _ev.last.at <= t) {
      _ev.add(_next());
    }
    final k = (_ev.last.at / _groupPeriod).floor() - 3;
    _groups.removeWhere((key, _) => key < k);
  }

  /// [until] гача бошланган воқеалар (тартиб билан).
  List<_Talk> upTo(double until) {
    if (_cut) _reset();
    _extend(until);
    return [for (final e in _ev) if (e.at <= until) e];
  }

  /// [t] пайтидаги чақириш ёки оддий гап; `null` — оралиқ (ёки биринчи чақиригача).
  _Talk? at(double t) {
    if (_cut && t < _ev.first.at) _reset();
    _extend(t);
    // Painter соатлаб ишласа ҳам рўйхат ўсмайди: анча олдин тугаганлари унутилади.
    while (_ev.length > 2 && _ev.first.end < t - 30) {
      _ev.removeAt(0);
      _cut = true;
    }
    for (var i = _ev.length - 1; i >= 0; i--) {
      final e = _ev[i];
      if (e.at <= t) return t < e.end ? e : null;
    }
    return null;
  }

  _Talk _next() {
    final prev = _ev.isEmpty ? null : _ev.last;
    final s = prev == null ? first : prev.end + _talkGap;
    if (prev == null || !prev.isCall) {
      for (var i = 0; i * _talkScan <= _callPatience + 1e-9; i++) {
        final c = trioAt(s + i * _talkScan);
        if (c != null) return _Talk.call(s + i * _talkScan, c.$1, c.$2);
      }
      // Мос уч киши йўқ — кутилмайди: шу навбатда оддий гап.
    }
    final n = _n;
    _n = (_n + 1) % _phraseSlots;
    return _Talk.phrase(s, n, speakerAt(s, n) ?? w / 2);
  }

  /// [s] пайтида Супермаркет қаторида бир томонга юраётган (югурувчилар ёки сумка билан қайтаётганлар), ёнма-ён
  /// (ораларида шу қатордаги бошқа ҳеч ким йўқ — тушаётган / чиқаётганлар ҳам, painter чизадиган ҳамма гуруҳлар) уч
  /// киши: (томон, [олдиндаги, орқасидаги, ундан кейинги]); [_trioHolds] қоидалари. Иккала хили бўлса —
  /// қайтаётганлар (секин юради, пуфак осон ўқилади).
  (int, List<(int, int)>)? trioAt(double s) {
    final kNow = (s / _groupPeriod).floor();
    final row = <(double, int, int, int)>[]; // (x, гуруҳ, индекс, томон: +1, −1; 0 — тушяпти / чиқяпти)
    for (var k = math.max(0, kNow - 2); k <= kNow; k++) {
      final g = _g(k), lt = s - g.start;
      for (var i = 0; i < g.people.length; i++) {
        final p = g.people[i];
        if (!g.locate(p, lt, w, _spot)) continue;
        if (_spot.act == _Act.descend) {
          _descendPose(p, _spot.u, 0, 1, _pose); // x қаторлар баландлигига боғлиқ эмас
          row.add((_pose.x, k, i, 0));
        } else if (_spot.act == _Act.climb) {
          row.add((_spot.x, k, i, 0));
        } else if (!_spot.low) {
          row.add((_spot.x, k, i, _spot.act == _Act.run ? 1 : -1));
        }
      }
    }
    row.sort((a, b) => a.$1.compareTo(b.$1));
    (int, List<(int, int)>)? runners;
    for (var i = 0; i + 2 < row.length; i++) {
      final dir = row[i].$4;
      if (dir == 0 || row[i + 1].$4 != dir || row[i + 2].$4 != dir) continue;
      if (dir > 0 && runners != null) continue;
      // Олдиндаги — юриш томонида: қайтаётганларда чапда, югурувчиларда ўнгда.
      final sp = [for (var j = 0; j < 3; j++) (row[i + j].$2, row[i + j].$3)];
      final trio = dir < 0 ? sp : sp.reversed.toList();
      if (!_trioHolds(dir, trio, s)) continue;
      if (dir < 0) return (dir, trio);
      runners = (dir, trio);
    }
    return runners;
  }

  /// Уч киши гаплари давомида: ҳар бири ўз гапи бошидан хиралашиб йўқолгунча Супермаркет қаторида, ўша ҳаракатда ва
  /// карточка ичида ([_callEdge] — пуфак думи ўз одамининг устида қолади); пуфак кейингисига ўтаётганда (0,5–0,75 с
  /// да 1–2-одам, 1,0–1,25 с да 2–3-одам) оралиқ [_callMinGap]…[_callMaxGap]; кетма-кетлик охиригача тартиби
  /// сақланади (бири бошқасини қувиб ўтмайди).
  bool _trioHolds(int dir, List<(int, int)> sp, double s) {
    double x(int j, double t) {
      final g = _g(sp[j].$1);
      return g.rowX(g.people[sp[j].$2], t - g.start, w, dir);
    }

    double behind(int j, double t) => (x(j + 1, t) - x(j, t)) * -dir; // орқадагигача (юриш томонига тескари)
    // Пуфак кейингисига ўтаётганда (иккаласи кўринадиган [_callFade]) — ким гапиргани ажралсин.
    for (var j = 0; j < 2; j++) {
      for (final t in [s + _lineStart(j + 1), s + _lineStart(j + 1) + _callFade]) {
        final d = behind(j, t);
        if (d < _callMinGap || d > _callMaxGap) return false;
      }
    }
    final e = s + _callLen;
    if (behind(0, e) <= 0 || behind(1, e) <= 0) return false;
    final act = dir > 0 ? _Act.run : _Act.walk;
    for (var j = 0; j < 3; j++) {
      final g = _g(sp[j].$1), p = g.people[sp[j].$2];
      for (final t in [s + _lineStart(j), s + _lineFade(j) + _callFade]) {
        if (!g.locate(p, t - g.start, w, _spot) || _spot.act != act || _spot.low) return false;
        if (_spot.x < _callEdge || _spot.x > w - _callEdge) return false;
      }
    }
    return true;
  }

  /// [s] пайтида [n]-оддий гапни айтадиган, Супермаркет қаторида сумка билан қайтаётган одамнинг x и (карточка
  /// ичида; пастга тушганлар гапирмайди); `null` — ҳеч ким йўқ.
  double? speakerAt(double s, int n) {
    final kNow = (s / _groupPeriod).floor();
    final xs = <double>[];
    for (var k = math.max(0, kNow - 2); k <= kNow; k++) {
      final g = _g(k), lt = s - g.start;
      for (final p in g.people) {
        if (p.descent != null || !g.isReturning(p, lt, w)) continue;
        final x = g.retX(p, lt, w);
        if (x > 40 && x < w - 30) xs.add(x);
      }
    }
    if (xs.isEmpty) return null;
    xs.sort();
    return xs[n % xs.length];
  }

  /// [s] пайтида Супермаркет қаторида (карточка ичида) югураётганлар сони.
  int runnersAt(double s) {
    final kNow = (s / _groupPeriod).floor();
    var n = 0;
    for (var k = math.max(0, kNow - 2); k <= kNow; k++) {
      final g = _g(k), lt = s - g.start;
      for (final p in g.people) {
        if (g.locate(p, lt, w, _spot) && _spot.act == _Act.run && !_spot.low && _spot.x > 0 && _spot.x < w) n++;
      }
    }
    return n;
  }
}

final _origins = <(double, bool), double>{};

/// Эга 2026-12-06: қатлам кўринганда (иловада) саҳна шу пайтдан (умумий painter вақти) бошланади — «давом этаётган»:
/// Супермаркет қаторида югураётганлар бор ва роппа-роса [_talkFirst] да мос уч киши бор (биринчи чақириш 1 с да).
/// Шундай номзодлардан ([_sceneFrom] дан [_sceneSpan] ичида, [_sceneRes] қадам) биринчи чақириши сумка билан
/// қайтаётганлардан бўлгани, улардан биринчи [_sceneWindow] да энг кўп чақириш бўладигани олинади (навбатлар
/// [_TalkPlan._next] даги каби ҳисобланади; мос уч киши текшируви бир пайт учун бир марта). Эни ва пастки карточка
/// бўйича бир марта; номзод йўқ бўлса (жуда тор экран) — [_sceneFrom].
double _sceneOrigin(double w, bool lower) {
  if (_origins.length > 16) _origins.clear(); // ойна эни тез-тез ўзгарса (веб) — кеш ўсмайди
  return _origins.putIfAbsent((w, lower), () {
    final plan = _TalkPlan(w, lower, 0);
    final memo = <int, bool>{};
    bool trio(double s) => memo.putIfAbsent((s * 1000).round(), () => plan.trioAt(s) != null);
    double? best;
    var bestScore = -1;
    for (var oi = 0; oi * _sceneRes < _sceneSpan; oi++) {
      final o = _sceneFrom + oi * _sceneRes;
      final opening = plan.trioAt(o + _talkFirst);
      if (opening == null || plan.runnersAt(o) == 0) continue;
      var calls = 0, call = true, s = o + _talkFirst;
      while (s < o + _sceneWindow) {
        double? at;
        for (var i = 0; call && at == null && i * _talkScan <= _callPatience + 1e-9; i++) {
          if (trio(s + i * _talkScan)) at = s + i * _talkScan;
        }
        if (at != null) {
          calls++;
          s = at + _callLen + _talkGap;
          call = false;
        } else {
          s = s + _phraseLife + _talkGap;
          call = true;
        }
      }
      // Биринчи чақириш — иложи бўлса сумка билан қайтаётганлардан (секин юради — энг кўп кўриладиган пайт).
      final score = calls + (opening.$1 < 0 ? 1000 : 0);
      if (score > bestScore) {
        best = o;
        bestScore = score;
      }
    }
    return best ?? _sceneFrom;
  });
}

/// Биринчи чақириш пайти: кўрингандан ([o]) [_talkFirst] кейин. Исм кечроқ келса ([from] > [o]) — ўша пайтдан ва
/// ўшанда кўтарилаётган оддий гап (исм келгунча бошланганлари) тугаб, [_talkGap] ўтгандан кейин — устма-уст тушмайди.
double _talkStart(double o, double from, int phraseCount, _Group Function(int k) group) {
  var first = math.max(o + _talkFirst, from);
  if (from > o) {
    final k0 = (from / _groupPeriod).floor();
    for (var k = math.max(0, k0 - 2); k <= k0; k++) {
      final g = group(k);
      for (var i = 0; i < phraseCount; i++) {
        final te = g.start + _phraseStart(g, i);
        if (te >= o && te < from) first = math.max(first, te + _phraseLife + _talkGap);
      }
    }
  }
  return first;
}

double _lineStart(int j) => j * _callStep;
double _lineFade(int j) => j < 2 ? (j + 1) * _callStep : 2 * _callStep + _callLast;

/// [j]-гапнинг [u] (кетма-кетлик бошидан) вақтдаги шаффофлиги: дарҳол тўлиқ чиқади (катталашиб — [_callPop]),
/// кейингиси чиққанда хиралашиб йўқолади — янгиси устида тўлиқ, олдингиси унинг остидан кўринмайди.
double _callAlpha(int j, double u) {
  final a = _lineStart(j), f = _lineFade(j);
  if (u < a || u >= f + _callFade) return 0;
  if (u <= f) return 1;
  return 1 - (u - f) / _callFade;
}

/// Гапираётган одам фойдаланувчига юзланган (гапи ярим хиралашгунча).
bool _callFacing(int j, double u) => u >= _lineStart(j) && u < _lineFade(j) + _callFade / 2;

/// Оддий [i]-гапнинг бошланиши (гуруҳ бошидан) — исм йўқ ҳолатдаги жадвал (ҳар гуруҳда 7 та).
double _phraseStart(_Group g, int i) => g.retStart + 1.2 + i * _phraseGap;

/// Пуфак: гапираётганнинг боши тепасида ([sx] — унинг x, [headTop] — бошининг тепаси); экран четидан чиқмайди.
Rect _bubbleRect(double sx, double headTop, double bw, double bh, double w) {
  final cx = sx.clamp(bw / 2 + 2, math.max(bw / 2 + 2, w - bw / 2 - 2));
  final bottom = headTop - 1.5 - _bubbleTail;
  return Rect.fromLTWH(cx - bw / 2, bottom - bh, bw, bh);
}

/// Пуфак «думи» — доим гапираётганнинг устида (пуфак четга сурилган бўлса ҳам).
double _bubbleTailX(double sx, Rect r) => sx.clamp(r.left + _bubbleR + 4, r.right - _bubbleR - 4);

/// Олддан кўринишдаги бош тепаси (соч билан). Пуфак қимирламасин — қадам тебраниши ҳисобга олинмайди.
double _callHeadTop(_Person p, double base) => base - 1.08 * p.h;

const _bubbleTail = 4.0, _bubbleR = 8.0, _bubblePadH = 7.0, _bubblePadV = 3.5;

enum _Act { run, walk, descend, climb }

/// [_Group.locate] натижаси — битта қайта ишлатиладиган объект (ҳар кадрда янги объект йўқ).
class _Spot {
  _Act act = _Act.run;
  double x = 0, dist = 0, u = 0;
  bool low = false; // пастки карточка қаторида
}

// ─── Тушиш / чиқиш ҳолатлари ─────────────────────────────────────────────────
// Ҳолат калити: [гавда эгилиши, орқа оёқ: сон бурчаги, тизза; олд оёқ: сон, тизза; орқа қўл: елка, тирсак;
// олд қўл: елка, тирсак]. Бурчак 0 — пастга, мусбат — юриш томонига, π — тепага (`_drawPerson` даги каби).

const _kRun0 = [0.22, 0.0, 0.0, 0.0, 1.1, 0.0, 1.3, 0.0, 1.3]; // югуриш, қадам фазаси 0 (олд тизза букилган)
const _kRun1 = [0.22, 0.0, 1.1, 0.0, 0.0, 0.0, 1.3, 0.0, 1.3]; // югуриш, фаза π (орқа тизза букилган)
const _kCrouch = [0.5, 0.9, 2.0, 1.1, 2.1, -0.7, 0.4, -0.9, 0.4]; // чўкиш (сакраш/осилишдан олдин)
const _kFall = [0.05, -0.2, 0.5, 0.35, 0.7, -2.3, 0.2, 2.1, 0.3]; // қўнишга тушиш — қўллар ёйилган (мувозанат)
const _kLand = [0.45, 0.8, 1.9, 1.0, 2.0, 0.6, 0.5, 0.9, 0.6]; // қўниш — чўкиб, қўллар олдинда
const _kAir = [0.2, 0.9, 1.5, 1.3, 1.6, -2.2, 0.2, 2.0, 0.3]; // сакраш — оёқлар йиғилган, қўллар «V»
// Орқадан кўриниш ([_Pose.back]; карточкага юзланган): қўллар «Y» — бири юриш томонига, бири тескари (манфий бурчак).
// Осилиш: қўллар Супермаркет карточкаси четида, оёқлар осилиб турибди; тушиш — қўллар тепада.
const _kHang = [0.0, 0.12, 0.1, -0.12, -0.1, math.pi - 0.45, 0.0, -(math.pi - 0.45), 0.0];
const _kFallBack = [0.0, 0.3, 0.35, -0.3, -0.35, math.pi - 0.7, 0.2, -(math.pi - 0.7), -0.2];
// Тирмашиш (навбатма-навбат): бир қўл тепага чўзилган, бошқаси тирсаги ёнга букилган; қарама-қарши тизза кўтарилган.
const _kClimbA = [0.0, 0.25, 0.1, -1.1, -1.6, math.pi - 0.4, 0.0, -(math.pi - 1.4), -1.2];
const _kClimbB = [0.0, 1.1, 1.6, -0.25, -0.1, math.pi - 1.4, 1.2, -(math.pi - 0.4), 0.0];

/// Орқадан кўринишда қўл узунроқ — кафтлар бошдан юқорида кўринсин (осилиш/тирмашиш ўқилсин).
const _backArm = 1.25;

/// Махсус ҳолат кадри: сон суяги ўрни + бурчаклар. Битта қайта ишлатиладиган объект.
class _Pose {
  double x = 0, y = 0; // сон суяги (гавда пасти)
  double lean = 0, l1 = 0, b1 = 0, l2 = 0, b2 = 0, a1 = 0, f1 = 0, a2 = 0, f2 = 0;
  double pack = -1; // сумка: −1 йўқ; 0 — қўлда/ёнида … 1 — елкада (тепага чиқаётганда)
  bool back = false; // орқадан кўриниш (осилиш, тирмашиш): бош — соч, сумка гавда устида

  void lerp(List<double> a, List<double> b, double e) {
    double m(int i) => a[i] + (b[i] - a[i]) * e;
    lean = m(0);
    l1 = m(1);
    b1 = m(2);
    l2 = m(3);
    b2 = m(4);
    a1 = m(5);
    f1 = m(6);
    a2 = m(7);
    f2 = m(8);
  }
}

final _kTmp = List<double>.filled(9, 0); // ҳисоб учун вақтинча калит (бир марта яратилади)

double _ease(double e) => e * e * (3 - 2 * e);
double _lerp(double a, double b, double e) => a + (b - a) * e;

/// Сирпаниш: ўтириб, оёқлар йўл бўйлаб олдинда ([ang]), гавда орқага, қўллар олдинга-тепага («ура»).
void _sitKey(double ang, List<double> o) => o
  ..[0] = -0.35
  ..[1] = ang - 0.06
  ..[2] = 0.12
  ..[3] = ang
  ..[4] = 0.05
  ..[5] = 2.2
  ..[6] = 0.3
  ..[7] = 1.85
  ..[8] = 0.4;

/// Сумка билан юриш, қадам фазаси 0 ёки π ([odd]) — `_drawPerson` нинг шу фазадаги ҳолати.
void _walkKey(_Person p, bool odd, List<double> o) => o
  ..[0] = p.walkLean
  ..[1] = 0
  ..[2] = odd ? 0.55 : 0
  ..[3] = 0
  ..[4] = odd ? 0 : 0.55
  ..[5] = p.bagHandAng
  ..[6] = 0
  ..[7] = 0.25
  ..[8] = 0.5;

/// Қўниш (0.2 с): чўкиб «зарбани ютади», кейин пастки қаторда югуришга ([_kRun0], қадам фазаси 0) ўтади.
/// [from] — тушиш ҳолати калити; қўнишда одамча яна ёни билан кўринади.
void _land(_Pose q, double u, double low, double legLen, List<double> from) {
  final v = (u / 0.2).clamp(0.0, 1.0);
  q.back = false;
  if (v < 0.4) {
    final e = _ease(v / 0.4);
    q
      ..y = _lerp(low - legLen, low - 0.56 * legLen, e)
      ..lerp(from, _kLand, e);
  } else {
    final e = _ease((v - 0.4) / 0.6);
    q
      ..y = _lerp(low - 0.56 * legLen, low - legLen, e)
      ..lerp(_kLand, _kRun0, e);
  }
}

/// Тушиш кадри ([u] — тушиш бошидан, с). [top] / [low] — Супермаркет / пастки карточка қатори (оёқ чизиғи).
void _descendPose(_Person p, double u, double top, double low, _Pose q) {
  final h = p.h, legLen = 0.40 * h;
  final run = p.dropOdd ? _kRun1 : _kRun0;
  final d = p.descent!, x0 = p.xDrop, dy = low - top;
  final stand = top - legLen, crouch = top - 0.56 * legLen;
  q
    ..pack = -1
    ..back = false;
  switch (d) {
    case _Descent.hang:
      // Қўл учлари Супермаркет карточкасининг пастки четида (қўл 0.3h × [_backArm], гавда 0.3h — [_solve] даги каби).
      final hangY = top + 3 - 0.30 * _backArm * h * math.cos(_kHang[7]) + 0.30 * h * math.cos(_kHang[0]);
      if (u < 0.22) {
        final e = _ease(u / 0.22);
        q
          ..x = x0
          ..y = _lerp(stand, crouch, e)
          ..lerp(run, _kCrouch, e);
      } else if (u < 0.47) {
        // Карточкага ўгирилиб, четдан осилади.
        final e = _ease((u - 0.22) / 0.25);
        q
          ..x = x0 + d.adv * e
          ..y = _lerp(crouch, hangY, e)
          ..back = e > 0.5
          ..lerp(_kCrouch, _kHang, e);
      } else if (u < 1.02) {
        final s = (u - 0.47) / 0.55;
        final swing = 0.35 * math.sin(s * 3 * math.pi) * (1 - 0.6 * s); // оёқлар осилиб тебранади
        q
          ..x = x0 + d.adv
          ..y = hangY
          ..back = true
          ..lerp(_kHang, _kHang, 0)
          ..l1 += swing
          ..l2 += swing;
      } else if (u < 1.44) {
        final s = (u - 1.02) / 0.42;
        q
          ..x = x0 + d.adv
          ..y = _lerp(hangY, low - legLen, s * s) // қўйиб юборади — эркин тушиш, тезланиб
          ..back = true
          ..lerp(_kHang, _kFallBack, _ease(math.min(1.0, s / 0.4)));
      } else {
        q.x = x0 + d.adv;
        _land(q, u - 1.44, low, legLen, _kFallBack);
      }
    case _Descent.slide:
      // Йўл: x = x0 + adv·s, y = top + dy·(1 − (1 − s)²) — бошида тик, пастда текис (болалар сирпанчиғи каби).
      if (u < 0.22) {
        final e = _ease(u / 0.22);
        _sitKey(math.atan2(d.adv, 2 * dy), _kTmp);
        q
          ..x = x0
          ..y = _lerp(stand, top - 0.08 * h, e)
          ..lerp(run, _kTmp, e);
      } else if (u < 1.02) {
        final s = _ease((u - 0.22) / 0.8);
        _sitKey(math.atan2(d.adv, 2 * dy * (1 - s)), _kTmp);
        q
          ..x = x0 + d.adv * s
          ..y = top + dy * (1 - (1 - s) * (1 - s)) - 0.08 * h
          ..lerp(_kTmp, _kTmp, 0);
      } else {
        final e = _ease(math.min(1.0, (u - 1.02) / 0.23));
        _sitKey(math.pi / 2, _kTmp);
        q
          ..x = x0 + d.adv
          ..y = _lerp(low - 0.08 * h, low - legLen, e)
          ..lerp(_kTmp, _kRun0, e);
      }
    case _Descent.jump:
      if (u < 0.18) {
        final e = _ease(u / 0.18);
        q
          ..x = x0
          ..y = _lerp(stand, crouch, e)
          ..lerp(run, _kCrouch, e);
      } else if (u < 0.80) {
        // Парабола: оёқлар top дан 16 px юқорига кўтарилиб, low га тушади (горизонтал тезлик доимий).
        final s = (u - 0.18) / 0.62;
        const apex = 16.0;
        final v = 2 * apex + 2 * math.sqrt(apex * apex + apex * dy), g = v + dy;
        final tuck = s < 0.2 ? _lerp(0.56, 0.75, s / 0.2) : (s < 0.75 ? 0.75 : _lerp(0.75, 1.0, (s - 0.75) / 0.25));
        q
          ..x = x0 + d.adv * s
          ..y = top - v * s + g * s * s - tuck * legLen;
        if (s < 0.2) {
          q.lerp(_kCrouch, _kAir, _ease(s / 0.2));
        } else if (s < 0.75) {
          q.lerp(_kAir, _kAir, 0);
        } else {
          q.lerp(_kAir, _kFall, _ease((s - 0.75) / 0.25));
        }
      } else {
        q.x = x0 + d.adv;
        _land(q, u - 0.8, low, legLen, _kFall);
      }
  }
}

/// Тепага чиқиш кадри ([u] — чиқиш бошидан, с): сумкани елкага олиб, карточкага ўгирилади (орқадан кўриниш),
/// навбатма-навбат тортилиб чиқади ва Супермаркет қаторида яна сумка билан юришга ўтади (қадам фазаси 0).
void _climbPose(_Person p, double u, double top, double low, _Pose q) {
  final legLen = 0.40 * p.h;
  q.x = p.xClimb;
  if (u < 0.25) {
    final e = _ease(u / 0.25);
    _walkKey(p, p.climbOdd, _kTmp);
    q
      ..y = low - legLen
      ..pack = e
      ..back = e > 0.5
      ..lerp(_kTmp, _kClimbA, e);
  } else if (u < _climbDur - 0.25) {
    final c = (u - 0.25) / (_climbDur - 0.5) * _climbPulls;
    final i = math.min(c.floor(), _climbPulls - 1);
    final e = _ease(math.min(1.0, c - i));
    q
      ..y = _lerp(low - legLen, top - legLen, (i + e) / _climbPulls)
      ..pack = 1
      ..back = true;
    i.isEven ? q.lerp(_kClimbA, _kClimbB, e) : q.lerp(_kClimbB, _kClimbA, e);
  } else {
    final e = _ease(math.min(1.0, (u - _climbDur + 0.25) / 0.25));
    _walkKey(p, false, _kTmp);
    q
      ..y = top - legLen
      ..pack = 1 - e
      ..back = e < 0.5
      ..lerp(_climbPulls.isOdd ? _kClimbB : _kClimbA, _kTmp, e);
  }
}

/// Махсус ҳолатдаги одамча бўғинлари (чизиш ва тест чегараси учун ягона ҳисоб).
class _Joints {
  Offset hip = Offset.zero, k1 = Offset.zero, f1 = Offset.zero, k2 = Offset.zero, f2 = Offset.zero;
  Offset sh = Offset.zero, e1 = Offset.zero, h1 = Offset.zero, e2 = Offset.zero, h2 = Offset.zero, head = Offset.zero;
  double headR = 0;
}

void _solve(_Person p, int dir, _Pose q, _Joints j) {
  final h = p.h;
  final legLen = 0.40 * h, torso = 0.30 * h, armLen = 0.30 * h * (q.back ? _backArm : 1);
  Offset at(Offset o, double len, double ang) => o + Offset(math.sin(ang) * dir * len, math.cos(ang) * len);
  final hip = j.hip = Offset(q.x, q.y);
  j.k1 = at(hip, legLen * 0.52, q.l1);
  j.f1 = at(j.k1, legLen * 0.52, q.l1 - q.b1);
  j.k2 = at(hip, legLen * 0.52, q.l2);
  j.f2 = at(j.k2, legLen * 0.52, q.l2 - q.b2);
  final sh = j.sh = hip + Offset(math.sin(q.lean) * dir * torso, -math.cos(q.lean) * torso);
  j.e1 = at(sh, armLen * 0.5, q.a1);
  j.h1 = at(j.e1, armLen * 0.5, q.a1 + q.f1);
  j.e2 = at(sh, armLen * 0.5, q.a2);
  j.h2 = at(j.e2, armLen * 0.5, q.a2 + q.f2);
  j.headR = 0.14 * h;
  j.head = sh + Offset(math.sin(q.lean) * dir, -math.cos(q.lean)) * (j.headR + 0.05 * h);
}

// ─── Чизиш ───────────────────────────────────────────────────────────────────

class _CrowdPainter extends CustomPainter {
  _CrowdPainter({
    required this.time,
    required this.ceiling,
    required this.phrases,
    required this.base,
    this.calls,
    this.callFrom,
    this.start,
    this.fontFamily,
  }) : super(repaint: time);

  /// Қатлам кўринган вақт (с). Умумий painter вақти = кўринган пайт ([start] + 0,5 ёки [_sceneOrigin]) + шу.
  final ValueNotifier<double> time;

  /// [HomeCardsCrowdOverlay.debugTimeOffset].
  final double? start;

  /// Кўринган вақт — чақириш шу пайтдан ёқилган ([calls] бўлса).
  final double? callFrom;

  /// Ёзувлар эрийдиган чизиқ (ticker ҳар кадрда [time] дан олдин янгилайди — алоҳида тинглаш шарт эмас).
  final ValueListenable<double> ceiling;
  final List<String> phrases;

  /// Эга 2026-12-06: исм билан чақириш — уч гап (ўлчанган; эгаси — State). `null` — чақириш йўқ.
  final List<TextPainter>? calls;
  final String? fontFamily;

  /// Супермаркет карточкасининг пастки чети — югуриш ҳам, сумка билан қайтиш ҳам шу чизиқда.
  /// Пастки карточка қатори — қатлам пасти − 3 (эга 2026-12-06).
  final double base;

  static final Map<int, _Group> _cache = {};
  static double _cacheW = -1;
  static bool _cacheLower = false;
  static final _spot = _Spot();
  static final _pose = _Pose();
  static final _joints = _Joints();

  _Group _group(int k, double w, bool lower) {
    if (_cacheW != w || _cacheLower != lower) {
      _cache.clear();
      _cacheW = w;
      _cacheLower = lower;
    }
    _cache.removeWhere((key, _) => key < k - 4);
    return _cache.putIfAbsent(k, () => _Group(k, w, lower));
  }

  static _TalkPlan? _plan;

  /// Режа умумий (эни, пастки карточка ва биринчи чақириш пайти бўйича) — янги қатлам ҳам ўша режани ишлатади.
  _TalkPlan _talkPlan(double w, bool lower, double o, double from) {
    final first = _talkStart(o, from, phrases.length, (k) => _group(k, w, lower));
    final p = _plan;
    if (p != null && p.w == w && p.lower == lower && p.first == first) return p;
    return _plan = _TalkPlan(w, lower, first);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final low = size.height - 3;
    final lower = low - base >= _minLowerGap; // пастки (FOOD City) карточка бор
    final o = start == null ? _sceneOrigin(w, lower) : start! + 0.5; // қатлам кўринган пайт
    final t = o + time.value;
    final kNow = (t / _groupPeriod).floor();
    // Эга 2026-12-06: исм бўлса — чақириш ва оддий гап навбатма-навбат; гуруҳ жадвалидаги оддий гаплар — фақат исм
    // келгунча бошланганлари (исм қатлам билан бирга бўлса — ҳеч бири).
    final talkFrom = calls == null ? double.infinity : o + callFrom!;
    final talk = calls == null ? null : _talkPlan(w, lower, o, talkFrom).at(t);
    // Ҳали қайтаётганлар (олдинги 2 гуруҳ) + жорий гуруҳ.
    for (var k = math.max(0, kNow - 2); k <= kNow; k++) {
      final g = _group(k, w, lower);
      final lt = t - g.start;
      final calling = talk != null && talk.isCall;
      final cu = calling ? t - talk.at : -1.0; // чақириш бошидан
      for (var i = 0; i < g.people.length; i++) {
        final p = g.people[i];
        final s = _spot;
        if (!g.locate(p, lt, w, s)) continue;
        switch (s.act) {
          case _Act.run:
            final line = calling && talk.dir > 0 && !s.low ? talk.lineOf(k, i) : -1;
            if (line >= 0 && _callFacing(line, cu)) {
              // Эга 2026-12-06: чақираётган одам фойдаланувчига юзланган (югурувчи ҳам).
              _drawFront(canvas, p, x: s.x, base: base, dist: s.dist, u: cu - _lineStart(line), running: true);
            } else {
              // Чапдан ўнгга югуриш (Супермаркетга; тушганлар — пастки қаторда давом этади).
              _drawPerson(canvas, p, x: s.x, base: s.low ? low : base, dir: 1, dist: s.dist, running: true);
            }
          case _Act.walk:
            final line = calling && talk.dir < 0 && !s.low ? talk.lineOf(k, i) : -1;
            if (line >= 0 && _callFacing(line, cu)) {
              // Эга 2026-12-06: чақираётган одам фойдаланувчига юзланган.
              _drawFront(canvas, p, x: s.x, base: base, dist: s.dist, u: cu - _lineStart(line));
            } else {
              // Ўнгдан чапга сумка билан (харид қилиб қайтиш).
              _drawPerson(canvas, p, x: s.x, base: s.low ? low : base, dir: -1, dist: s.dist, running: false);
            }
          case _Act.descend:
            _descendPose(p, s.u, base, low, _pose);
            if (p.descent == _Descent.slide) _drawSlideTrail(canvas, p, s.u, base, low);
            _drawPose(canvas, p, 1, _pose);
          case _Act.climb:
            _climbPose(p, s.u, base, low, _pose);
            _drawPose(canvas, p, -1, _pose);
        }
      }
      _drawPhrases(canvas, g, lt, w, o - g.start, talkFrom - g.start);
    }
    if (talk == null) return;
    if (talk.isCall) {
      _drawCall(canvas, talk, t, w, lower);
    } else if (talk.n < phrases.length) {
      _drawPhrase(canvas, phrases[talk.n], talk.x, (t - talk.at) / _phraseLife, w);
    }
  }

  // Гап — қайтаётган кўринувчи одамчанинг бошидан; жавоб — унинг энг яқинидаги бошқа одамчадан.
  // Эга 2026-12-06: фақат Супермаркет қаторидан қайтаётганлар гапиради (пастга тушганлар — йўқ).
  double _speakerX(_Group g, int i, double w) => g.speakerX.putIfAbsent(i, () {
        final te = _phraseStart(g, i);
        final visible = [
          for (final p in g.people)
            if (p.descent == null && g.isReturning(p, te, w) && g.retX(p, te, w) > 40 && g.retX(p, te, w) < w - 30) p,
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

  /// Эга 2026-12-06: уч гап пуфакда — ҳар бири ўз одамининг тепасида, у билан бирга юради; янгиси устида.
  void _drawCall(Canvas canvas, _Talk c, double t, double w, bool lower) {
    final u = t - c.at;
    for (var j = 0; j < 3; j++) {
      final alpha = _callAlpha(j, u);
      if (alpha <= 0) continue;
      final g = _group(c.speakers[j].$1, w, lower);
      final p = g.people[c.speakers[j].$2];
      final sx = g.rowX(p, t - g.start, w, c.dir);
      final tp = calls![j];
      final r = _bubbleRect(sx, _callHeadTop(p, base), tp.width + 2 * _bubblePadH, tp.height + 2 * _bubblePadV, w);
      final tx = _bubbleTailX(sx, r);
      final tip = Offset(tx, r.bottom + _bubbleTail);
      final pop = 0.6 + 0.4 * _ease(((u - _lineStart(j)) / _callPop).clamp(0.0, 1.0));
      const rad = _bubbleR;
      final shape = Path()
        ..moveTo(r.left + rad, r.top)
        ..lineTo(r.right - rad, r.top)
        ..arcToPoint(Offset(r.right, r.top + rad), radius: const Radius.circular(rad))
        ..lineTo(r.right, r.bottom - rad)
        ..arcToPoint(Offset(r.right - rad, r.bottom), radius: const Radius.circular(rad))
        ..lineTo(tx + 4, r.bottom)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(tx - 4, r.bottom)
        ..lineTo(r.left + rad, r.bottom)
        ..arcToPoint(Offset(r.left, r.bottom - rad), radius: const Radius.circular(rad))
        ..lineTo(r.left, r.top + rad)
        ..arcToPoint(Offset(r.left + rad, r.top), radius: const Radius.circular(rad))
        ..close();
      canvas.save();
      if (alpha < 0.999) {
        canvas.saveLayer(Rect.fromLTRB(r.left - 4, r.top - 4, r.right + 4, tip.dy + 4),
            Paint()..color = Color.fromRGBO(0, 0, 0, alpha));
      }
      canvas
        ..translate(tip.dx, tip.dy)
        ..scale(pop)
        ..translate(-tip.dx, -tip.dy)
        ..drawPath(
            shape.shift(const Offset(0, 1)),
            Paint()
              ..color = const Color(0x33000000)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5))
        ..drawPath(shape, Paint()..color = Colors.white)
        ..drawPath(
            shape,
            Paint()
              ..color = _callInk.withValues(alpha: 0.45)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1);
      tp.paint(canvas, Offset(r.left + _bubblePadH, r.top + _bubblePadV));
      if (alpha < 0.999) canvas.restore();
      canvas.restore();
    }
  }

  /// Исм йўқ ҳолатдаги жадвал (ҳар гуруҳда 7 гап). Фақат [from]…[until] (гуруҳ бошидан) оралиғида бошланганлари:
  /// қатлам кўрингандан олдин бошлангани ярмидан чиқиб қолмайди; исм келгандан кейин — навбатма-навбат режа.
  void _drawPhrases(Canvas canvas, _Group g, double lt, double w, double from, double until) {
    for (var i = 0; i < phrases.length; i++) {
      final te = _phraseStart(g, i);
      final p = (lt - te) / _phraseLife;
      if (te < from || te >= until || p < 0 || p > 1) continue;
      _drawPhrase(canvas, phrases[i], _speakerX(g, i, w), p, w);
    }
  }

  /// Оддий гап: [x] даги одамнинг бошидан кичик чиқиб, кўтарилиб узлуксиз катталашади ва шифт остида эрийди
  /// ([p] — 0..1, гап бошидан).
  void _drawPhrase(Canvas canvas, String text, double x, double p, double w) {
    final scale = 0.42 + 0.68 * p; // узлуксиз катталашади — қидирув майдончаси остигача
    final fadeIn = (p / 0.08).clamp(0.0, 1.0);
    final fadeOut = p < 0.82 ? 1.0 : (1 - (p - 0.82) / 0.18).clamp(0.0, 1.0);
    final alpha = fadeIn * fadeOut;
    final blur = p < 0.82 ? 0.0 : (p - 0.82) / 0.18 * 2.2;
    TextPainter tp(Paint paint) => TextPainter(
          text: TextSpan(
            text: text,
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
    final cx = x.clamp(tw / 2 + 4, w - tw / 2 - 4); // четдан кесилмайди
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

  /// Сирпанаётганнинг ортидан хира из (кўзга «сирпаниш» деб ўқилсин).
  void _drawSlideTrail(Canvas canvas, _Person p, double u, double top, double low) {
    if (u < 0.22 || u > 1.02) return;
    final s = _ease((u - 0.22) / 0.8), adv = _Descent.slide.adv, dy = low - top;
    double x(double v) => p.xDrop + adv * v;
    double y(double v) => top + dy * (1 - (1 - v) * (1 - v)) + 0.02 * p.h;
    final path = Path()..moveTo(x(math.max(0.0, s - 0.3)), y(math.max(0.0, s - 0.3)));
    for (var i = 1; i <= 3; i++) {
      final v = math.max(0.0, s - 0.3 + 0.1 * i);
      path.lineTo(x(v), y(v));
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = p.shirt.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.09 * p.h
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  /// Тушиш / тепага чиқиш ҳолатидаги одамча (`_drawPerson` билан бир хил ўлчам ва ранглар).
  void _drawPose(Canvas canvas, _Person p, int dir, _Pose q) {
    final j = _joints;
    _solve(p, dir, q, j);
    final h = p.h;
    final legPaint = Paint()
      ..color = p.pants
      ..strokeWidth = 0.10 * h
      ..strokeCap = StrokeCap.round;
    final armPaint = Paint()
      ..color = p.skin
      ..strokeWidth = 0.075 * h
      ..strokeCap = StrokeCap.round;
    final sleeve = Paint()
      ..color = p.shirt
      ..strokeWidth = 0.085 * h
      ..strokeCap = StrokeCap.round;
    // Орқа оёқ/қўл аввал (чуқурлик). Тепага кўтарилган қўллар — бошдан кейин (бош ортида кўринмай қолмасин).
    final backUp = q.a1.abs() > math.pi / 2;
    canvas
      ..drawLine(j.hip, j.k1, legPaint)
      ..drawLine(j.k1, j.f1, legPaint);
    if (!backUp) {
      canvas
        ..drawLine(j.sh, j.e1, sleeve)
        ..drawLine(j.e1, j.h1, armPaint);
    }
    // Сумка: ёнидан (юриш ҳолати) елкага ўтади; орқадан кўринишда — гавда устида (рюкзак).
    void bag() {
      final bw = const [0.30, 0.46, 0.62][p.bag] * h * 0.8, bh = const [0.30, 0.46, 0.66][p.bag] * h * 0.8;
      final side = Offset(j.hip.dx - dir * 0.30 * h, j.hip.dy + 0.40 * h - bh / 2 - 0.07 * h);
      final pack = Offset((j.hip.dx + j.sh.dx) / 2 - (q.back ? 0 : dir * 0.17 * h), (j.hip.dy + j.sh.dy) / 2);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset.lerp(side, pack, q.pack)!, width: bw, height: bh), Radius.circular(0.07 * h)),
          Paint()..color = p.bagColor);
    }

    if (q.pack >= 0 && !q.back) bag();
    canvas.drawLine(
        j.hip,
        j.sh,
        Paint()
          ..color = p.shirt
          ..strokeWidth = 0.24 * h
          ..strokeCap = StrokeCap.round);
    if (q.pack >= 0 && q.back) bag();
    canvas
      ..drawLine(j.hip, j.k2, legPaint)
      ..drawLine(j.k2, j.f2, legPaint);
    if (q.back) {
      // Бошнинг орқаси — соч.
      canvas.drawCircle(j.head, j.headR * 1.1, Paint()..color = p.hair);
    } else {
      canvas
        ..drawCircle(j.head, j.headR, Paint()..color = p.skin)
        ..drawArc(Rect.fromCircle(center: j.head, radius: j.headR), math.pi + q.lean * dir - 0.2, math.pi + 0.4, false,
            Paint()
              ..color = p.hair
              ..style = PaintingStyle.stroke
              ..strokeWidth = j.headR * 0.7);
    }
    if (backUp) {
      canvas
        ..drawLine(j.sh, j.e1, sleeve)
        ..drawLine(j.e1, j.h1, armPaint);
    }
    canvas
      ..drawLine(j.sh, j.e2, sleeve)
      ..drawLine(j.e2, j.h2, armPaint);
  }

  /// Эга 2026-12-06: чақираётган одам — олддан кўриниш (фойдаланувчига юзланган): оёқлар ёнма-ён (жойида қадам),
  /// чап қўл кўтарилиб силкинади, бошда соч, кўз ва очиқ оғиз; сумка — ўнг қўлида / ёнида ([running] — югурувчи:
  /// сумкасиз, ўнг қўли бўш). Ўлчам ва ранглар — `_drawPerson` дагидек. [u] — гапи бошланганидан (с).
  void _drawFront(Canvas canvas, _Person p,
      {required double x, required double base, required double dist, required double u, bool running = false}) {
    final h = p.h;
    final legLen = 0.40 * h, torso = 0.30 * h, headR = 0.14 * h, armLen = 0.30 * h * 1.1;
    final ph = dist / (running ? p.strideRun : p.strideWalk) * math.pi;
    final hip = Offset(x, base - legLen - math.sin(ph).abs() * 0.5 * p.sc);
    final sh = hip - Offset(0, torso);
    final legPaint = Paint()
      ..color = p.pants
      ..strokeWidth = 0.10 * h
      ..strokeCap = StrokeCap.round;
    for (final side in const [-1.0, 1.0]) {
      final lift = math.max(0.0, math.sin(ph) * side) * 0.10 * h; // навбат билан оёқ кўтарилади
      canvas.drawLine(hip + Offset(side * 0.05 * h, 0), Offset(x + side * 0.09 * h, base - lift), legPaint);
    }
    final armPaint = Paint()
      ..color = p.skin
      ..strokeWidth = 0.075 * h
      ..strokeCap = StrokeCap.round;
    final sleeve = Paint()
      ..color = p.shirt
      ..strokeWidth = 0.085 * h
      ..strokeCap = StrokeCap.round;
    final bagPaint = Paint()..color = p.bagColor;
    // Ўнг қўл ва сумка (гавдадан олдин — қўл гавда ортидан чиқади).
    final shR = sh + Offset(0.10 * h, 0.02 * h);
    final Offset handR;
    if (running) {
      handR = shR + Offset(0.14 * h, armLen * 0.9);
    } else if (p.bag == 0) {
      handR = shR + Offset(0.10 * h, armLen * 0.95);
      final bw = 0.30 * h;
      canvas
        ..drawArc(Rect.fromLTWH(handR.dx - bw * 0.3, handR.dy - 0.02 * h, bw * 0.6, 0.18 * h), math.pi, math.pi, false,
            Paint()
              ..color = p.bagColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.05 * h)
        ..drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(handR.dx - bw / 2, handR.dy + 0.06 * h, bw, 0.30 * h), Radius.circular(0.05 * h)),
            bagPaint);
    } else {
      final bw = (p.bag == 1 ? 0.40 : 0.50) * h, bh = (p.bag == 1 ? 0.46 : 0.66) * h;
      final r = Rect.fromLTWH(x + 0.24 * h, base - 0.07 * h - bh, bw, bh);
      handR = Offset(r.center.dx, r.top - 0.10 * h);
      final wheel = Paint()..color = const Color(0xFF263238);
      canvas
        ..drawLine(handR, Offset(r.center.dx, r.top), bagPaint..strokeWidth = 0.06 * h)
        ..drawRRect(RRect.fromRectAndRadius(r, Radius.circular(0.08 * h)), bagPaint)
        ..drawRect(Rect.fromLTWH(r.left + bw * 0.15, r.top + bh * 0.35, bw * 0.7, 0.05 * h),
            Paint()..color = Colors.white.withValues(alpha: 0.55))
        ..drawCircle(Offset(r.left + bw * 0.25, base - 0.05 * h), 0.06 * h, wheel)
        ..drawCircle(Offset(r.right - bw * 0.25, base - 0.05 * h), 0.06 * h, wheel);
    }
    final elbowR = Offset.lerp(shR, handR, 0.5)! + Offset(0.03 * h, 0);
    canvas
      ..drawLine(shR, elbowR, sleeve)
      ..drawLine(elbowR, handR, armPaint)
      // Гавда (олддан — бир оз кенгроқ).
      ..drawLine(
          hip,
          sh,
          Paint()
            ..color = p.shirt
            ..strokeWidth = 0.28 * h
            ..strokeCap = StrokeCap.round);
    // Чап қўл — тепада силкинади («Ҳой!»).
    final shL = sh + Offset(-0.10 * h, 0.02 * h);
    final elbowL = shL + Offset(-math.sin(0.95) * armLen * 0.5, -math.cos(0.95) * armLen * 0.5);
    final wave = 0.25 + 0.35 * math.sin(u * 2 * math.pi * 3);
    final handL = elbowL + Offset(-math.sin(wave) * armLen * 0.5, -math.cos(wave) * armLen * 0.5);
    canvas
      ..drawLine(shL, elbowL, sleeve)
      ..drawLine(elbowL, handL, armPaint);
    // Бош: юз, тепада соч, икки кўз ва очиқ оғиз (чақиряпти).
    final head = sh - Offset(0, headR + 0.05 * h);
    final ink = Paint()..color = const Color(0xFF263238);
    canvas
      ..drawCircle(head, headR, Paint()..color = p.skin)
      ..drawArc(Rect.fromCircle(center: head, radius: headR), math.pi - 0.15, math.pi + 0.3, false,
          Paint()
            ..color = p.hair
            ..style = PaintingStyle.stroke
            ..strokeWidth = headR * 0.7)
      ..drawCircle(head + Offset(-0.38 * headR, 0.12 * headR), 0.15 * headR, ink)
      ..drawCircle(head + Offset(0.38 * headR, 0.12 * headR), 0.15 * headR, ink)
      ..drawOval(Rect.fromCenter(center: head + Offset(0, 0.55 * headR), width: 0.34 * headR, height: 0.26 * headR),
          Paint()..color = const Color(0xFF8D2B2B));
  }

  void _drawPerson(Canvas canvas, _Person p,
      {required double x, required double base, required int dir, required double dist, required bool running}) {
    final h = p.h;
    final legLen = 0.40 * h, torso = 0.30 * h, headR = 0.14 * h, armLen = 0.30 * h;
    // Қадам фазаси босиб ўтилган йўлга боғлиқ — оёқ ер устида «сирпанмайди».
    final stride = running ? p.strideRun : p.strideWalk;
    final ph = dist / stride * math.pi;
    final amp = running ? 0.80 : (p.bag == 2 ? 0.34 : 0.42);
    final lean = running ? 0.22 : p.walkLean;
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
      final handAng = p.bagHandAng; // орқага чўзилган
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
      old.phrases != phrases ||
      old.base != base ||
      old.ceiling != ceiling ||
      old.calls != calls ||
      old.callFrom != callFrom ||
      old.start != start;
}

// ─── Тест учун ───────────────────────────────────────────────────────────────

/// [HomeCrowdProbe.at] натижаси: `act` — `run` / `walk` / `descend` / `climb`; `row` — `top` / `low` (махсус
/// ҳолатда `null`); `yTop` / `yBottom` — одамчанинг (бош, қўл, оёқ) вертикал чегараси; `xMin` / `xMax` — горизонтал.
typedef HomeCrowdState = ({String act, String? row, double x, double xMin, double xMax, double yTop, double yBottom});

/// Тест учун (эга 2026-12-06): `k`-гуруҳ модели — ким тушади/чиқади ва ҳолати; painter билан ЎША ҳисоб.
/// [top] / [low] — Супермаркет / пастки карточка қатори (бош экранда 73 / 159), [lowerCard] — пастки карточка борми.
@visibleForTesting
class HomeCrowdProbe {
  HomeCrowdProbe(int group, {required this.width, this.top = 73, this.low = 159, this.lowerCard = true})
      : _g = _Group(group, width, lowerCard);

  final double width, top, low;
  final bool lowerCard;
  final _Group _g;
  final _s = _Spot();
  final _q = _Pose();
  final _j = _Joints();

  int get count => _g.people.length;
  double get start => _g.start;
  bool down(int i) => _g.people[i].descent != null;
  String? descent(int i) => _g.people[i].descent?.name;
  bool climbs(int i) => _g.people[i].climbs;
  double dropX(int i) => _g.people[i].xDrop;

  /// Вақтлар — гуруҳ бошидан (с).
  double dropAt(int i) => _g.people[i].tDrop;
  double landAt(int i) => _g.people[i].tLand;
  double returnAt(int i) => _g.people[i].tRet;
  double climbAt(int i) => _g.people[i].tClimb;
  double climbEndAt(int i) => _g.people[i].tClimb + _climbDur;

  /// Қайтиш тугаб, чап четдан чиққан вақт.
  double doneAt(int i) {
    final p = _g.people[i];
    return p.climbs ? climbEndAt(i) + (p.xClimb + 30) / p.vRet : p.tRet + (width + 55) / p.vRet;
  }

  HomeCrowdState? at(int i, double t) {
    final p = _g.people[i];
    if (!_g.locate(p, t, width, _s)) return null;
    final h = p.h;
    switch (_s.act) {
      case _Act.run || _Act.walk:
        final base = _s.low ? low : top;
        return (
          act: _s.act.name,
          row: _s.low ? 'low' : 'top',
          x: _s.x,
          xMin: _s.x - 0.75 * h, // катта сумка орқада
          xMax: _s.x + 0.75 * h,
          yTop: base - 1.1 * h,
          yBottom: base + 0.05 * h,
        );
      case _Act.descend || _Act.climb:
        final dir = _s.act == _Act.descend ? 1 : -1;
        _s.act == _Act.descend ? _descendPose(p, _s.u, top, low, _q) : _climbPose(p, _s.u, top, low, _q);
        _solve(p, dir, _q, _j);
        final pts = [_j.hip, _j.k1, _j.f1, _j.k2, _j.f2, _j.sh, _j.e1, _j.h1, _j.e2, _j.h2];
        final r = _j.headR * 1.35; // соч чизиғи билан
        return (
          act: _s.act.name,
          row: null,
          x: _q.x,
          xMin: math.min(pts.map((o) => o.dx).reduce(math.min), _j.head.dx - r) - 0.6 * h, // сумка
          xMax: math.max(pts.map((o) => o.dx).reduce(math.max), _j.head.dx + r) + 0.6 * h,
          yTop: math.min(pts.map((o) => o.dy).reduce(math.min), _j.head.dy - r),
          yBottom: pts.map((o) => o.dy).reduce(math.max),
        );
    }
  }
}

/// [HomeCrowdCallProbe.lines] натижаси: `line` — 0..2 (олдиндаги / орқасидаги / ундан кейинги), `person` — гуруҳдаги
/// индекс ([HomeCrowdProbe] билан бир хил), `alpha` — шаффофлик, `speakerX` / `headTop` — гапираётган одам,
/// `tailX` / `bubbleBottom` — пуфак думи ва пасти (берилган пуфак ўлчами бўйича), `front` — юзланганми.
typedef HomeCrowdCallLine = ({
  int group,
  int line,
  int person,
  double alpha,
  double speakerX,
  double headTop,
  double tailX,
  double bubbleLeft,
  double bubbleRight,
  double bubbleBottom,
  bool front,
});

/// [HomeCrowdCallProbe.talk] натижаси: `kind` — `call` / `phrase`; `at` / `end` — умумий вақт; чақириш — `dir`
/// (+1 югурувчилар, −1 сумка билан қайтаётганлар), `speakers` — (гуруҳ, индекс); оддий гап — `phrase` (0..6), `x`.
typedef HomeCrowdTalk = ({
  String kind,
  double at,
  double end,
  int dir,
  List<(int, int)> speakers,
  int phrase,
  double x,
});

/// Тест учун (эга 2026-12-06): исм билан чақириш ва оддий гаплар режаси — painter билан ЎША ҳисоб. Вақтлар — умумий
/// painter вақти (с); [origin] — қатлам кўринган пайт ([debugTimeOffset] `null` — иловадагидек, [_sceneOrigin]).
/// [nameAfter] — исм кўрингандан шунча кейин келди; [phraseCount] — оддий гаплар сони.
@visibleForTesting
class HomeCrowdCallProbe {
  HomeCrowdCallProbe({
    required this.width,
    this.top = 73,
    this.lowerCard = true,
    double? debugTimeOffset,
    this.nameAfter = 0,
    this.phraseCount = _phraseSlots,
  }) : origin = debugTimeOffset == null ? _sceneOrigin(width, lowerCard) : debugTimeOffset + 0.5;

  final double width, top, origin, nameAfter;
  final bool lowerCard;
  final int phraseCount;
  late final _TalkPlan _plan = _TalkPlan(width, lowerCard, _talkStart(origin, origin + nameAfter, phraseCount, _g));
  final _groups = <int, _Group>{};

  static const step = _callStep, fade = _callFade, length = _callLen, first = _talkFirst, gap = _talkGap;
  static const phraseLife = _phraseLife, phraseGap = _phraseGap, groupPeriod = _groupPeriod;
  static const minGap = _callMinGap, maxGap = _callMaxGap, edge = _callEdge;

  _Group _g(int k) => _groups.putIfAbsent(k, () => _Group(k, width, lowerCard));

  /// Биринчи навбат пайти.
  double get firstCallFrom => _plan.first;

  /// [t] пайтида мос уч киши борми (чақириш навбати шу пайтда бўлса — чақириш бўлади).
  bool trioAt(double t) => _plan.trioAt(t) != null;

  /// Исм бўлганда: [until] гача бошланган чақириш ва оддий гаплар (вақт тартибида).
  List<HomeCrowdTalk> talk(double until) => [
        for (final e in _plan.upTo(until))
          (
            kind: e.isCall ? 'call' : 'phrase',
            at: e.at,
            end: e.end,
            dir: e.dir,
            speakers: e.speakers,
            phrase: e.n,
            x: e.x,
          ),
      ];

  /// [until] гача бошланган чақиришлар.
  List<({double at, int dir, List<(int, int)> speakers})> calls(double until) => [
        for (final e in talk(until))
          if (e.kind == 'call') (at: e.at, dir: e.dir, speakers: e.speakers),
      ];

  /// [t] пайтида кўринадиган чақириш гаплари (пуфак ўлчами — [bubbleWidth] × [bubbleHeight]).
  List<HomeCrowdCallLine> lines(double t, {double bubbleWidth = 110, double bubbleHeight = 22}) {
    final c = _plan.at(t);
    if (c == null || !c.isCall) return const [];
    final out = <HomeCrowdCallLine>[];
    final u = t - c.at;
    for (var j = 0; j < 3; j++) {
      final alpha = _callAlpha(j, u);
      if (alpha <= 0) continue;
      final (k, i) = c.speakers[j];
      final g = _g(k), p = g.people[i];
      final sx = g.rowX(p, t - g.start, width, c.dir), headTop = _callHeadTop(p, top);
      final r = _bubbleRect(sx, headTop, bubbleWidth, bubbleHeight, width);
      out.add((
        group: k,
        line: j,
        person: i,
        alpha: alpha,
        speakerX: sx,
        headTop: headTop,
        tailX: _bubbleTailX(sx, r),
        bubbleLeft: r.left,
        bubbleRight: r.right,
        bubbleBottom: r.bottom,
        front: _callFacing(j, u),
      ));
    }
    return out;
  }

  /// Исм йўқ: гуруҳлар жадвалидаги оддий гаплар — [origin] дан (кўрингандан олдин бошланганлари чизилмайди)
  /// [until] гача бошланганлари, вақт тартибида.
  List<({int group, int phrase, double at})> regularPhrases(double until) => [
        for (var k = math.max(0, (origin / _groupPeriod).floor() - 2); k * _groupPeriod <= until; k++)
          for (var i = 0; i < phraseCount; i++)
            if (_g(k).start + _phraseStart(_g(k), i) case final a when a >= origin && a <= until)
              (group: k, phrase: i, at: a),
      ]..sort((a, b) => a.at.compareTo(b.at));
}
