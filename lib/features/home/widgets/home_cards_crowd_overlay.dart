import 'dart:async';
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
/// ундан кейингиси ([callTexts]); кейинги гап чиққанда олдингиси хиралашиб йўқолади; гапираётган одам
/// фойдаланувчига юзланади (олддан кўриниш).
/// Эга 2026-12-06 («олдинги матнлар чиқиши каби плавний, катталашадиган бўлсин», «айтилган гап айтган одам билан
/// бирга юради»): чақириш гаплари ҳам оддий гаплардек — пуфаксиз, ўша ёзув, ўз одамининг тепасидан чиқиб кўтарилади
/// ва катталашади (учинчиси шифтгача, олдингилари кейингиси чиққунча); ҳар гап (оддий гап ҳам) айтган одами устида
/// у билан бирга юради.
/// Эга 2026-12-07 (етакчи қарори; эга қоидалари: «ким 3 дақиқа кутиб ўтиради» — ҳар 2 с да ёзув; ёзув карточкадан /
/// экрандан чиқмасин): гапирувчи — гап давомида энг кўп жойи борлари ичидан энг яхшиси (`_fit`, [_phrasePick]);
/// ёзуви энг катта ўлчамида сиғса — тўлиқ ўлчам, сиғмаса шу гапнинг энг катта ўлчами кичрайтирилади (охирида
/// карточка ичида — оқ ҳошия ва 4 px билан тугайди), лекин барибир кўтарилиб катталашади; энг ками — тўлиқнинг
/// [_fitFloor] улуши. Гап тушириб қолдирилмайди; навбат одатда [_talkSlack] гача, энг кўпи 1 с сурилади.
/// Эга 2026-12-07 («барча гаплар ўқиладиган даражада катта бўлсин»): ҳамма ёзув 20 px ([_phraseFont], аввал 15),
/// энг ками 0,85 ([_fitFloor], аввал 0,6); чақириш гаплари 2,75 с оралиқда ([_callStep], эга 2026-12-08; аввал 1,5 ва 0,5) — ҳар бири
/// кейингиси чиққунча тўлиқ кўринади. Сиғиш `_fit` да ёзувнинг гап давомидаги ҳақиқий ўлчами бўйича текширилади.
/// Эга 2026-12-07 («одамлар зичроқ юрсин», «ҳа, улар ҳам айтсин»): гуруҳ ҳар [_groupPeriod] (аввал 22 с), қайтувчилар
/// даври бўйлаб текис киради — узоқ жим пайтлар йўқ; пастки (FOOD City) қатордан қайтаётганлар ҳам гапиради (ёзуви
/// ўша қатор устидан чиқади); исм йўқ ҳолатда ҳам оддий гаплар ўша режа билан ([_Talks]).
/// Эга 2026-12-06 («очилгандан 1 сониядан кейин», «алмашиниб чиқсин», «ким кутиб ўтиради»): исм бўлса — биринчи
/// чақириш қатлам кўрингандан 1 с кейин ([_talkFirst]); кейин навбатма-навбат: чақириш тугагач 2 с ([_talkGap]) →
/// битта оддий гап (7 тасидан навбатдагиси, қатъий тартиб билан) → у тугагач 2 с → чақириш … ([_TalkPlan]).
/// Чақириш навбатида мос уч киши бўлмаса — кутилмайди, шу навбатда навбатдаги оддий гап. Саҳна «давом этаётган»
/// ҳолатдан бошланади ([_sceneOrigin]: Супермаркет қаторида югураётганлар ҳам, сумка билан қайтаётганлар ҳам бор).
/// Исм бўш ёки жинс номаълум — чақириш йўқ, оддий гаплар кўрингандан 1 с кейин бошланиб, ҳар бири олдингиси тугагач
/// 2 с да (қатъий тартиб, ўша ёзув қоидаси билан).
/// Эга 2026-12-15 (B вариант, «одамлар жуда зич» — намунадан танланган): гуруҳ ҳар 7 с, 2–3 киши, бирга (яқин)
/// югуради; ўтиб бўлгач гуруҳ бўлиб қайтади (аъзолар 0,6 с оралиқда, сумкага боғлиқ тезлик × 2); пастга энг кўпи
/// битта тушади (30 %), пастдан қайтаётганларнинг 25 % и тепага чиқади (аввал 15 % — дақиқасига камаймасин). Эга
/// 2026-12-15 (кўриб чиқиб): гаплар исталган одамдан, оралиқ аввалгидек ~2 с; исм билан чақиришни исталган одам(лар)
/// айтади — кетма-кетлик ва оралиқ (0 / 2,75 / 5,5 с) аввалгидек; бир вақтда битта воқеа.
/// Карточкалар ўзгармайди (дизайн, расм, матн, босиш): қатлам [IgnorePointer]. «Ҳаракатни камайтириш» ёқилган —
/// анимация йўқ; экрандан скролл билан чиққанда ёки [TickerMode] ўчганда (бошқа таб) — тўхтайди, қайтганда шу
/// жойидан давом этади; янги қатлам — яна бошидан (чақириш 1 с да).
/// Эга 2026-12-17: [runLimit] берилса (бош экран — [kHomeCrowdColdStartRun]) одамчалар ҳар совуқ ишга тушишда шунча
/// юради, кейин [kHomeCrowdFade] да эриб йўқолади.
/// Эга 2026-12-18 (12-17 даги «кейинги совуқ ишга тушишгача чиқмайди» ўрнига): биринчи юришдан кейин ДОИМ давра —
/// [kHomeCrowdRest] дам (қатлам йўқ, тикер ва кадр йўқ) → эриб кириб [kHomeCrowdShow] кўринади → эрийди → яна дам →
/// … ([homeCrowdCycleAt]). Қайта кўринганда саҳна тўхтаган жойидан давом этади (бошидан эмас). Соат — шу жараёнда
/// одамчалар жойи кўриниб турган вақт (юриш, эриш, дам — ҳаммаси): бошқа таб, устида бошқа саҳифа, илова фонда,
/// скролл билан экрандан чиққан, тур ёки қидирув натижалари очиқ — соат тўхтайди. Таб алмашиш, бош экран қайта
/// қурилиши, фондан қайтиш даврни бошидан бошламайди.
class HomeCardsCrowdOverlay extends StatefulWidget {
  const HomeCardsCrowdOverlay({
    super.key,
    required this.child,
    required this.phrases,
    this.topCardHeight = 76,
    this.ceilingKey,
    this.paused,
    this.hidden,
    this.viewerName = '',
    this.viewerGender = '',
    this.callTexts,
    this.runLimit,
    this.debugTimeOffset,
  });

  /// Эга 2026-12-17/18: бир совуқ ишга тушишда (жараён) биринчи юриш шунча, кейин [kHomeCrowdFade] да эрийди ва
  /// давра бошланади (дам [kHomeCrowdRest] → кўриниш [kHomeCrowdShow] → …; ҳисоб барча қатламлар учун битта —
  /// жараён бўйича). `null` — чекланмаган, доим кўринади (намуна ва тестлар).
  final Duration? runLimit;

  /// `true` бўлганда (бош экранда — қидирув натижалари очиқ, эга 2026-12-15; тезлик аудити P2 UX: гаплар натижалар
  /// устидан ўтарди) анимация тўхтайди ва ёзувлар карточка тепа четидан юқорига чизилмайди; `false` бўлганда ўша
  /// жойидан давом этади ([TickerMode] каби).
  final ValueListenable<bool>? paused;

  /// `true` бўлганда (бош экранда — тур очиқ, 2026-12-17 веб текшируви) қатлам умуман чизилмайди — фақат карточкалар;
  /// анимация тўхтайди ([paused] каби) ва `false` бўлганда ўша жойидан давом этади.
  final ValueListenable<bool>? hidden;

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

/// Эга 2026-12-17: бош экранда одамчалар ҳар совуқ ишга тушишда (жараён бошланиши; фондан қайтиш ҳисобланмайди)
/// биринчи марта шунча юради ([HomeCardsCrowdOverlay.runLimit]). Эга 2026-12-26 «янги тартиб»: 30 с → 5 с («одамчалар
/// 5 секунддан кейин эриб кетсин»).
const kHomeCrowdColdStartRun = Duration(seconds: 5);

/// Эга 2026-12-17: юриш (ва ҳар кўриниш) тугагач қатлам шунча вақтда силлиқ эриб йўқолади; эга 2026-12-18: дамдан
/// кейин шунча вақтда эриб киради.
const kHomeCrowdFade = Duration(seconds: 1);

/// Эга 2026-12-18: биринчи юришдан (ва ҳар кўринишдан) кейин дам — эриш бошланганидан кейинги кўриниш бошлангунча
/// (эриш шу вақт ичида); қатлам йўқ. Эга 2026-12-26: 30 с → 10 с («10 сония танаффус»).
const kHomeCrowdRest = Duration(seconds: 10);

/// Эга 2026-12-18: дамдан кейин одамчалар шунча кўринади (эриб кириш бошланганидан эриш бошлангунча). Эга 2026-12-26:
/// 10 с → 5 с («яна 5 секундлик кўриниш»).
const kHomeCrowdShow = Duration(seconds: 5);

double _sec(Duration d) => d.inMicroseconds / 1e6;

/// Эга 2026-12-18: давра соатининг [clock] (с) пайтидаги ҳолати ([run] — биринчи юриш, с):
/// * [clock] < [run] — тўлиқ кўринади;
/// * кейин ҳар [kHomeCrowdRest] + [kHomeCrowdShow] (15 с) да: эриш ([kHomeCrowdFade]) → дам ([resting], қатлам йўқ)
///   → эриб кириш ([kHomeCrowdFade]) ва кўриниш → эриш …;
/// * [restLeft] — дамда: кўриниш бошлангунча қолган вақт (с); бошқа пайт 0.
/// Масалан (run 5, эга 2026-12-26): 0–5 кўринади, 5–6 эрийди, 6–15 йўқ, 15–16 эриб киради, 16–20 кўринади, 20–21 эрийди,
/// 21–30 йўқ, 30–31 эриб киради, 31–35 кўринади …
({double opacity, bool resting, double restLeft}) homeCrowdCycleAt(double clock, {required double run}) {
  if (clock < run) return (opacity: 1.0, resting: false, restLeft: 0.0);
  final fade = _sec(kHomeCrowdFade);
  final rest = _sec(kHomeCrowdRest);
  final x = (clock - run) % (rest + _sec(kHomeCrowdShow));
  if (x < fade) return (opacity: 1 - x / fade, resting: false, restLeft: 0.0);
  if (x < rest) return (opacity: 0.0, resting: true, restLeft: rest - x);
  return (opacity: math.min(1.0, (x - rest) / fade), resting: false, restLeft: 0.0);
}

/// Дам пайтида соат шу қадамлар билан юради (тикерсиз — кадр чизилмайди); тўхтатилса — тугалланмаган қадам
/// ҳисобланмайди (дам энг кўпи шунчага узаяди).
const _restStep = 0.25;

// Шу жараёнда (совуқ ишга тушишдан бери) чекланган қатламлар даври соати, с — одамчалар жойи кўриниб турган вақт
// (юриш, эриш, дам); барча қатламлар учун битта (бош экран қайта қурилса ёки янги қатлам яратилса ҳам давом этади).
double _coldStartShown = 0;

/// Тест учун: янги совуқ ишга тушишдек — ҳисоб нолдан.
@visibleForTesting
void debugResetHomeCrowdColdStart() => _coldStartShown = 0;

/// Тест учун: шу жараёндаги давра соати (с; юриш, эриш ва дам — кўриниб турган вақт).
@visibleForTesting
double get debugHomeCrowdColdStartShown => _coldStartShown;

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

class _HomeCardsCrowdOverlayState extends State<HomeCardsCrowdOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// Қатлам кўринган вақт (с; тўхтаб турган пайтлар ҳисобланмайди) — яратилганда 0.
  final _time = ValueNotifier<double>(0);

  /// Ёзувлар эрийдиган чизиқ — қатлам координатасида (манфий — карточкадан юқорида).
  final _ceiling = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker((e) {
    _measureCeiling();
    final now = _base + e.inMicroseconds / 1e6;
    // Эга 2026-12-17/18: кўринган (юрган) вақт давра соатига қўшилади ([HomeCardsCrowdOverlay.runLimit]).
    if (widget.runLimit != null) _coldStartShown += now - _time.value;
    _time.value = now;
    if (widget.runLimit != null) _updateFade();
  });

  ({double opacity, bool resting, double restLeft}) _cycle() {
    final limit = widget.runLimit;
    if (limit == null) return (opacity: 1.0, resting: false, restLeft: 0.0);
    return homeCrowdCycleAt(_coldStartShown, run: _sec(limit));
  }

  /// Эга 2026-12-17/18: қатлам шаффофлиги — 1 (юраяпти), эриш/эриб киришда 0…1 ([homeCrowdCycleAt]).
  late final _fade = ValueNotifier<double>(_cycle().opacity);

  /// Эга 2026-12-18: дамда — қатлам дарахтда йўқ, тикер тўхтаган (саҳна вақти [_time] турибди — кейин шу жойидан
  /// давом этади), соатни [_restTimer] юритади.
  late bool _resting = _cycle().resting;
  Timer? _restTimer;

  void _updateFade() {
    final c = _cycle();
    if (c.opacity != _fade.value) _fade.value = c.opacity;
    if (c.resting == _resting) return;
    _resting = c.resting;
    debugPrint('[HomeCrowd] ${_resting ? 'REST' : 'SHOW'} clock=${_coldStartShown.toStringAsFixed(1)}s');
    _sync(); // тикер ↔ дам соати
    setState(() {}); // қатлам дарахтдан олинади / қайтади
  }

  /// Дамда соатни юритади: [_restStep] қадамлар билан (охиргиси — кўриниш бошланишигача), кадрсиз.
  void _scheduleRest() {
    if (_restTimer != null) return;
    final left = _cycle().restLeft;
    // Охирги қадам чегарадан бироз ўтади — сузувчи нуқта хатоси дамни «тугатмай» қолмасин.
    final step = left < _restStep ? left + 1e-9 : _restStep;
    _restTimer = Timer(Duration(microseconds: (step * 1e6).round()), () {
      _restTimer = null;
      if (!mounted) return;
      _coldStartShown += step;
      _updateFade();
      _sync();
    });
  }

  /// Тўхтатилгунча кўринган вақт — қайта ёқилганда шу ердан давом этади.
  double _base = 0;

  /// Кўринган вақт — исм билан чақириш шу пайтдан ёқилган (исм кечроқ келиши мумкин); `null` — чақириш йўқ.
  double? _callFrom;
  ScrollPosition? _scroll;
  bool _onScreen = true;

  @override
  void initState() {
    super.initState();
    widget.paused?.addListener(_onPaused);
    widget.hidden?.addListener(_onPaused);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisible());
  }

  // Эга 2026-12-17: илова фонда (hidden / paused / detached) — тўхтайди: кадр вақти фонда ҳам юради, қайтганда саҳна
  // сакраб кетмасин ва фондаги вақт юриш ҳисобига ([HomeCardsCrowdOverlay.runLimit]) қўшилмасин.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  bool get _appVisible => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  @override
  void didUpdateWidget(covariant HomeCardsCrowdOverlay old) {
    super.didUpdateWidget(old);
    if (old.runLimit != widget.runLimit) {
      final c = _cycle();
      _fade.value = c.opacity;
      _resting = c.resting;
      _sync();
    }
    if (old.paused != widget.paused || old.hidden != widget.hidden) {
      old.paused?.removeListener(_onPaused);
      old.hidden?.removeListener(_onPaused);
      widget.paused?.addListener(_onPaused);
      widget.hidden?.addListener(_onPaused);
      _onPaused();
    }
  }

  bool get _hidden => widget.hidden?.value ?? false;
  bool get _paused => (widget.paused?.value ?? false) || _hidden;

  void _onPaused() {
    if (!mounted) return;
    // Тўхтаганда ёзувлар фақат карточкалар чегарасида (шифт = қатлам тепаси); давом этганда тикер шифтни қайта ўлчайди.
    if (_paused) _ceiling.value = 0;
    _sync();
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
      // Эга 2026-12-08: гаплар қидирув майдончасининг ЮҚОРИ чегарасигача кўтарилади (аввал — пастки чегараси).
      y = math.min(0.0, self.globalToLocal(target.localToGlobal(Offset.zero)).dy);
    }
    if (y != _ceiling.value) _ceiling.value = y;
  }

  // TickerMode ўчганда (бошқа таб, устида бошқа саҳифа) тикер фақат «овозсиз» бўлади, вақти эса юраверади —
  // шунинг учун бу ерда тўхтатилади: қайтганда навбатма-навбат режа ўша жойидан давом этади. Эга 2026-12-18: дам
  // соати ҳам шу шартлар билан (кўринмаса — дам вақти ҳисобланмайди).
  void _sync() {
    final live = _appVisible &&
        _onScreen &&
        !_paused &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    final run = live && !_resting;
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _base = _time.value;
      _ticker.stop();
    }
    if (live && _resting) {
      _scheduleRest();
    } else {
      _restTimer?.cancel();
      _restTimer = null;
    }
  }

  // Гаплар матни ва ўлчами — гаплар/исм/тил/шрифт ўзгаргандагина қайта ўлчанади (ҳар кадрда эмас).
  _TalkTexts? _texts;
  String _textsKey = '';
  final _origin = _Origin();

  _TalkTexts _talkTexts(String? family) {
    final lines = homeCrowdCallLines(name: widget.viewerName, gender: widget.viewerGender, texts: widget.callTexts);
    _callFrom = lines == null ? null : (_callFrom ?? _time.value);
    final key = '${widget.phrases.join('\n')}|${lines?.join('\n')}|$family';
    if (key != _textsKey || _texts == null) {
      _textsKey = key;
      _texts = _TalkTexts(widget.phrases, lines, family);
    }
    return _texts!;
  }

  @override
  void dispose() {
    widget.paused?.removeListener(_onPaused);
    widget.hidden?.removeListener(_onPaused);
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_checkVisible);
    _restTimer?.cancel();
    _ticker.dispose();
    _time.dispose();
    _ceiling.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    // Эга 2026-12-17/18: дам — фақат карточкалар (Stack сақланади — карточкалар қайта яратилмайди).
    if (_resting) return Stack(clipBehavior: Clip.none, children: [widget.child]);
    final family = DefaultTextStyle.of(context).style.fontFamily;
    final texts = _talkTexts(family);
    final hidden = widget.hidden;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        // [hidden] — қатлам дарахтдан олинади (ҳолат — вақт, гаплар навбати — сақланади).
        if (hidden != null)
          ValueListenableBuilder<bool>(
            valueListenable: hidden,
            builder: (_, h, layer) => h ? const SizedBox.shrink() : layer!,
            child: _layer(texts, family),
          )
        else
          _layer(texts, family),
      ],
    );
  }

  Widget _layer(_TalkTexts texts, String? family) => Positioned.fill(
        child: IgnorePointer(
          // Эга 2026-12-17: юриш тугагач силлиқ эрийди ([_fade]; 1 да шаффофлик қатлами қўшилмайди).
          child: ValueListenableBuilder<double>(
            valueListenable: _fade,
            builder: (_, o, layer) => Opacity(key: const ValueKey('home_crowd_overlay_fade'), opacity: o, child: layer),
            // Ён томонлари ва пасти — карточкалар чегарасида; тепаси — [ceilingKey] гача (ёзувлар учун).
            child: ClipRect(
              clipper: _UpToCeiling(_ceiling),
              child: RepaintBoundary(
                child: CustomPaint(
                  key: const ValueKey('home_crowd_overlay_paint'),
                  painter: _CrowdPainter(
                    time: _time,
                    ceiling: _ceiling,
                    texts: texts,
                    origin: _origin,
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
      );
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

// Эга 2026-12-15 (B вариант, «одамлар жуда зич»): янги гуруҳ ҳар 7 с, гуруҳда 2–3 киши (жуфт гуруҳ — 3, тоқ — 2):
// 21,4 киши/дақ. (аввал 16,5 с да 9–10 / 6–7 киши — 29; ундан олдин 11 с — 43,6, 22 с — 21,8).
const _groupPeriod = 7.0;
// Шунча олдинги гуруҳ ҳам чизилади (ҳар одам (_groupsBack + 1) × [_groupPeriod] ичида карточкадан чиқиб бўлади — тест;
// эга 2026-12-15: энг секин қайтувчи (катта сумка, пастки қатор, тепага чиқиш) 411 энида ~31 с — 4 × 7 етмайди, 5 × 7 = 35).
const _groupsBack = 4;
// Эга 2026-12-15: гуруҳ бирга қайтади — аъзолари шу оралиқ билан киради (аввал — бутун давр бўйлаб текис).
const _retGap = 0.6;
// Эга 2026-12-15: сумка билан қайтиш тезлиги аввалгидан шунча марта тез (сумкага боғлиқлиги сақланади).
const _retSpeedup = 2.0;
// Эга 2026-12-15: гуруҳ бирга, бир-бирига яқин югуради — бошлаш оралиғи, кейингиси олдингисидан шунча улуш секинроқ
// (қувиб ўтмайди).
const _runGap = 0.3, _runSlower = 0.025;
const _phraseLife = 4.4; // битта ёзувнинг кўтарилиш вақти
const _phraseSlots = 7; // эга матнидаги гаплар сони (home_crowd_p1..p7)

// Ёзув — оддий гап ва (эга 2026-12-06 дан) чақириш гаплари ҳам: шрифт, ўраш эни (2 қаторгача), оқ ҳошия, ранг;
// ёзув билан экран чети орасидаги энг кам жой.
const _phraseFont = 20.0, _phraseWrap = 280.0, _phraseStroke = 4.0, _textMargin = 4.0;
const _phraseInk = Color(0xFF15803D);
// Эга 2026-12-08: исм билан чақириш гаплари (уч гап) — тўқроқ яшил, оддий гаплардан ажралиб турсин.
const _callInk = Color(0xFF14532D);

// Эга 2026-12-06 — исм билан чақириш. Вақтлар (с) — кетма-кетлик бошидан.
const _callStep = 2.75; // гаплар оралиғи (эга 2026-12-08: 2,5–3 с → 0,0 / 2,75 / 5,5 с; аввал 1,5, ундан олдин 0,5)
const _callFade = 0.25; // кейинги гап чиққанда олдингиси шунча вақтда хиралашиб йўқолади
const _callFace = 1.6; // учинчи гапни айтган одам шунча фойдаланувчига юзланиб туради (гапи эса шифтгача кўтарилади)
const _callLen = 2 * _callStep + _phraseLife; // бутун кетма-кетлик — учинчи гап оддий гапдек шифт остида эригунча

// Эга 2026-12-06 — навбатма-навбат режа ([_TalkPlan]).
const _talkFirst = 1.0; // биринчи чақириш — қатлам кўрингандан 1 с кейин
const _talkGap = 2.0; // ҳар бири (чақириш ёки оддий гап) олдингиси тугагач шунча вақтдан кейин — кутилмайди
// Эга 2026-12-07: навбат шунча вақт ичида сурилиши мумкин (чақира оладиганлар / ёзуви [_fitFloor] дан
// кичраймайдиган гапирувчи шу оралиқда пайдо бўлса) — оралиқ ≤ 2,5 с; режа олдиндан ҳисобланади, ҳеч қачон кутиб
// турилмайди.
const _talkSlack = 0.5;
const _talkScan = 0.05; // шу қадам билан текширилади
// Эга 2026-12-07 (энг узун оралиқ ≤ 3 с): навбат 1 с гача ([_lookSteps] × [_talkScan]) кечроқ бошланиши мумкин —
// [_talkSlack] дан ортиғи фақат шу ёки кейинги воқеа шунда кечикмайдиган бўлса (бир қадам олдинга қараш, [_TalkPlan._next]).
const _lookSteps = 20;
// Supermarket қаторида гапира оладиган ҳеч ким шунча вақт ичида бўлмаса — жим навбат (амалда учрамайди: тестда 0).
const _quietMax = 30.0;
// Эга 2026-12-07: ёзув сиғмаса — шу гапнинг энг катта ўлчами кичрайтирилади, энг ками тўлиқнинг шу улуши (навбат
// ичида бундан каттаси бўлмаса — сиғадиган энг каттаси; ёзув барибир карточка ичида).
const _fitFloor = 0.85;
// Саҳна бошланиши шу пайтдан қидирилади (чизиладиган ҳамма олдинги гуруҳлар бор — «давом этаётган» саҳна).
const _sceneFrom = _groupsBack * _groupPeriod + 1;
// Номзодлар оралиғи — 126 с (аввал 8 × 16,5 = 132 с; эга 2026-12-15: гуруҳ 2–3 киши — чақира оладиганлар
// сийракроқ, давр сони кўпроқ).
const _sceneSpan = 18 * _groupPeriod;
const _sceneRes = 0.1; // номзодлар қадами (с)
// Саҳна бошида Супермаркет қаторида камида шунча сумка билан қайтаётган (эга 2026-12-15: гуруҳ 2–3 киши — бир
// қайтаётган гуруҳ; аввал 3).
const _sceneWalkers = 2;

// Чақириш гаплари бир одамдан кейингисига ўтаётганда икки одам орасидаги масофа (px): гаплар навбат билан чиқади,
// ҳар гап ўз одамининг боши устида ва у юзланган — бошлар 10 px оралиқда ҳам ажралади; 90 px дан узоқлари — бир гуруҳ
// эмас. Эга 2026-12-15: кейинги гапни ўша одам ҳам айтиши мумкин (бу масофа талаб қилинмайди).
const _callMinGap = 10.0, _callMaxGap = 90.0;
const _nameMax = 14;

/// Эга 2026-12-06: гуруҳнинг шунча улуши пастки карточка қаторига тушади (2026-12-15 дан — ўртача; гуруҳда 0 ёки 1 киши).
const _downShare = 0.30;
const _downWeyl = 0.41421356237309515; // √2 − 1 — гуруҳлар бўйлаб текис (тушиш ҳам, тепага чиқиш ҳам шу қиймат билан)

/// Эга 2026-12-06: пастки қатордан қайтаётганларнинг шунча улуши тепага чиқиб олади (гуруҳлар бўйлаб текис).
/// Эга 2026-12-15 («камаймасин, тепага чиқиши ҳам қизиқарли»): 15 % → 25 % — одам камайган (29 → 21,4 киши/дақ.),
/// дақиқасига чиқиш аввалгидан кам бўлмасин: 1,61 (аввал 1,36), энг узун оралиқ 84 с (аввал 99 с).
const _climbShare = 0.25;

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
  // Эга 2026-12-15: [vRun] — гуруҳ тезлиги ([_Group]: 62–117 px/с, аввал ҳар кимники алоҳида), ҳар кейингиси бир оз
  // секинроқ ([_runSlower]); бошлаш оралиғи кичик ([_runGap] + 0–0,1 с, аввал 0,32 + 0–0,5) — гуруҳ бирга югуради.
  _Person(math.Random r, int j, double groupRun)
      : sc = 0.82 + r.nextDouble() * 0.34,
        shirt = _shirts[r.nextInt(_shirts.length)],
        skin = _skins[r.nextInt(_skins.length)],
        pants = _pants[r.nextInt(_pants.length)],
        hair = _hairs[r.nextInt(_hairs.length)],
        vRun = groupRun * (1 - _runSlower * j),
        delay = j * _runGap + r.nextDouble() * 0.1,
        bag = r.nextInt(3),
        bagColor = _bags[r.nextInt(_bags.length)] {
    vRet = _retSpeedup *
        switch (bag) { 0 => 27 + r.nextDouble() * 6, 1 => 19 + r.nextDouble() * 5, _ => 13 + r.nextDouble() * 4 };
  }

  final double sc;
  final Color shirt, skin, pants, hair, bagColor;
  final double vRun, delay;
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
    // Эга 2026-12-15 (B вариант): гуруҳда 2–3 киши (аввал 9–10 / 6–7 — навбат билан, ҳозир ҳам навбат билан).
    final n = k.isEven ? 3 : 2;
    final run = 62 + r.nextDouble() * 55; // гуруҳ югуриш тезлиги (аввалги оралиқ)
    for (var j = 0; j < n; j++) {
      people.add(_Person(r, j, run));
    }
    var end = 0.0;
    for (final p in people) {
      p.tTop = p.delay + (w + 50) / p.vRun;
      p.tExit = p.tTop;
      end = math.max(end, p.tTop);
    }
    // Гуруҳ тўлиқ ўтиб бўлгач қайтиш бошланади. Эга 2026-12-15 (B вариант): гуруҳ бирга қайтади — аъзолари [_retGap]
    // оралиқ билан киради (аввал — гуруҳ даври бўйлаб текис), тезроқлари олдин (бир-бирини қувиб ўтмайди).
    final order = [...people]..sort((a, b) => b.vRet.compareTo(a.vRet));
    for (var j = 0; j < n; j++) {
      order[j].tRet = end + 0.4 + j * _retGap;
    }
    if (lower) _planDescents(w);
  }

  final int k;
  final double start;
  final List<_Person> people;

  /// Эга 2026-12-06. Алоҳида уруғ — тушмайдиганларнинг ранги, тезлиги, вақти аввалгидек қолади.
  void _planDescents(double w) {
    final lo = w * 0.12, hi = w - 30 - _Descent.slide.adv; // энг узун силжиш — сирпаниш; қўниш жойи четдан 30 px ичкарида
    if (hi - lo < 60) return; // жуда тор экран — ҳамма тепада
    final r = math.Random(k * 104729 + 31);
    final n = people.length;
    // Эга 2026-12-15 (B вариант, гуруҳ 2–3 киши): энг кўпи битта тушади; улуш аввалгидек [_downShare] — гуруҳда тушувчи
    // бўлиш эҳтимоли n × 0,3 (2 киши — 0,6, 3 киши — 0,9), Вейл кетма-кетлиги (√2 − 1) билан — гуруҳлар бўйлаб текис.
    final u = (k * _downWeyl) % 1.0;
    final dc = u < n * _downShare ? 1 : 0;
    if (dc == 0) return;
    final order = [for (var j = 0; j < n; j++) j]..shuffle(r);
    final s0 = r.nextInt(_Descent.values.length);
    final slot = (hi - lo) / dc; // ҳар бири ўз бўлагида — тушиш жойлари турлича
    final down = <_Person>[];
    for (var s = 0; s < dc; s++) {
      final p = people[order[s]];
      final d = p.descent = _Descent.values[(s0 + s) % _Descent.values.length];
      // Тушиш жойи — бутун қадамда (оёқлар тик): югуришдан тушишга ўтиш сакраб кетмайди. Эга 2026-12-15: бир киши —
      // бутун оралиқнинг 10–90 % ида (аввал ҳар бири ўз бўлагининг ўртасида).
      final m = ((lo + (s + 0.1 + 0.8 * r.nextDouble()) * slot + 25) / p.strideRun).round();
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
    // [_climbShare]: тушиш билан ўша Вейл қиймати [u] — тушувчилар ичида роппа-роса шу улуш, гуруҳлар бўйлаб текис
    // (эга 2026-12-15: аввал алоҳида олтин кесим кетма-кетлиги — оралиқ 147 с гача етарди; ҳозир энг узуни 84 с).
    if (u < _climbShare * n * _downShare) {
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

  /// Эга 2026-12-06/07: [p] [t] дан [lineW] энли оддий гапни айта оладими — сумка билан қайтаётган (Супермаркет ёки
  /// пастки қаторда; тепага чиқиш гап давомида эмас — йўли тўғри чизиқ) ва гапнинг [_sayStay] қисмида карточка ичида
  /// (эга 2026-12-15 дан; аввал гап охиригача); натижа — ёзув катталиги улуши ва жойи ([_fitFollow]); `null` — айта
  /// олмайди.
  ({double f, double room})? sayFit(_Person p, double t, double lineW, double w) {
    if (!isReturning(p, t, w)) return null;
    final t1 = t + _phraseLife;
    if (p.climbs && t1 > p.tClimb && t < p.tClimb + _climbDur) return null;
    return _fitFollow(retX(p, t, w), retX(p, t + _sayStay * _phraseLife, w), lineW, _phraseMaxScale, w,
        _phraseScale(_sayStay));
  }

  /// Сумка билан қайтаётган [p] [t] да пастки қатордами (гапи шу қатор устидан чиқади).
  bool lowAt(_Person p, double t) => p.descent != null && t < p.tClimb;

  /// Югураётган [p] пастки қатордами (қўнгандан кейин; гапи шу қатор устидан чиқади).
  bool runLowAt(_Person p, double t) => p.descent != null && t >= p.tLand;

  /// Югураётган [p] нинг x и — бир қаторда тўғри чизиқ (карточкадан чиққандан кейин ҳам давом этади: ёзуви чет олдида).
  double runX(_Person p, double t) =>
      runLowAt(p, t) ? p.xLand + (t - p.tLand) * p.vRun : -25 + (t - p.delay) * p.vRun;

  /// Эга 2026-12-15 («ёзувлар исталган одамчадан чиқсин»): [p] [t] дан оддий гапни югуриб кетаётиб айта оладими —
  /// гапнинг [_sayStay] қисмида бир қаторда (тушиш гап давомида эмас) карточка ичида, гап тугагунча сумка билан қайтиб
  /// келмайди ([sayFit] дагидек; фақат қайтаётганлардан ҳеч ким айта олмаса, [_sayPick]).
  ({double f, double room})? runFit(_Person p, double t, double lineW, double w) {
    final ts = t + _sayStay * _phraseLife, t1 = t + _phraseLife;
    if (t <= p.delay || ts >= p.tExit || t1 >= p.tRet) return null;
    if (p.descent != null && t < p.tLand && t1 > p.tDrop) return null; // гап давомида тушмайди
    return _fitFollow(runX(p, t), runX(p, ts), lineW, _phraseMaxScale, w, _phraseScale(_sayStay));
  }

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

/// Навбатма-навбат режадаги воқеа (вақтлар — умумий painter вақти, с): чақириш — [speakers] (1/2/3-гапни айтадиган;
/// (гуруҳ, `people` индекси); эга 2026-12-15 дан — исталган одам(лар): ҳар гапни бошқа одам ёки кетма-кет гапларни ўша
/// одам), [dir] — улар юраётган томон (−1 — сумка билан қайтаётганлар ўнгдан чапга) ёки оддий гап — [n]-гап (0..6),
/// [speakers] — уни айтадиган битта одам (сумка билан қайтаётган); бўш — жим ўрин (матни йўқ ёки Супермаркет қаторида
/// гапира оладиган ҳеч ким йўқ). [scales] — ҳар гапнинг ёзув катталиги улуши (1 — тўлиқ; эга 2026-12-07: сиғмаса
/// кичрайтирилган, [_fitFollow]).
class _Talk {
  _Talk.call(this.at, this.dir, this.speakers, this.scales) : n = -1;
  // Эга 2026-12-15: оддий гапни югураётган ҳам айтиши мумкин ([dir] +1, [_sayPick]).
  _Talk.phrase(this.at, this.n, (int, int)? speaker, double f, [this.dir = -1])
      : speakers = speaker == null ? const [] : [speaker],
        scales = speaker == null ? const [] : [f];

  final double at;
  final int dir, n;
  final List<(int, int)> speakers;
  final List<double> scales;

  bool get isCall => n < 0;

  /// Чизиладими (жим ўрин эмас).
  bool get said => speakers.isNotEmpty;
  double get end => at + (isCall ? _callLen : _phraseLife);

  /// [k]-гуруҳнинг [i]-одами чақириш бошидан [u] да фойдаланувчига юзланиб айтаётган гап ([_callFacing]; −1 — йўқ).
  /// Эга 2026-12-15: бир одам кетма-кет бир нечта гапни ҳам айтиши мумкин — юзланиши ҳам кетма-кет.
  int facingLine(int k, int i, double u) {
    for (var j = 0; j < speakers.length; j++) {
      if (speakers[j].$1 == k && speakers[j].$2 == i && _callFacing(j, u)) return j;
    }
    return -1;
  }
}

/// Эга 2026-12-06/07 («алмашиниб чиқсин», «ким кутиб ўтиради», «ёзув карточкадан чиқмасин»): ҳар бири олдингиси
/// тугагач [_talkGap] да (энг кўпи [_talkSlack] кечроқ) бошланади — чақириш → оддий гап (қатъий тартиб билан, 7 тадан
/// кейин яна 1-си) → чақириш … ([_next]). Ҳар гап айтган одами устида у билан бирга юради; гапирувчи — энг кўп жойи
/// бори, ёзуви сиғмаса кичрайтирилади ([_fitFollow], [_phrasePick]). Биринчи навбат [first] да. Натижа фақат вақтга боғлиқ
/// (детерминистик, олдиндан ҳисобланади): қатлам тўхтаб қайта ёқилса — ўша жойидан давом этади; янги қатлам (вақт
/// бошидан) — ўша режа қайта ҳисобланади. Бир вақтда энг кўпи битта воқеа (оддий гап ёки чақириш кетма-кетлиги).
class _TalkPlan {
  _TalkPlan(this.w, this.lower, this.first, this.texts);

  final double w;
  final bool lower;
  final double first;
  final _TalkTexts texts;
  final _ev = <_Talk>[];
  final _groups = <int, _Group>{};
  final _spot = _Spot();
  final _pose = _Pose();
  int _n = 0; // кейинги оддий гап
  (int, int)? _last; // охирги оддий гапни айтган одам (кейингисини бошқаси айтсин — тенг бўлса)
  bool _cut = false; // эски воқеалар унутилган

  _Group _g(int k) => _groups.putIfAbsent(k, () => _Group(k, w, lower));

  void _reset() {
    _ev.clear();
    _groups.clear();
    _n = 0;
    _last = null;
    _cut = false;
  }

  void _extend(double t) {
    while (_ev.isEmpty || _ev.last.at <= t) {
      _ev.add(_next());
    }
    final k = (_ev.last.at / _groupPeriod).floor() - _groupsBack - 1;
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

  /// Эга 2026-12-07: навбат [s] да. Чақириш навбатида мос уч киши [s]…[s] + [_talkSlack] да бўлса — энг эрта пайтда
  /// чақириш. Акс ҳолда навбатдаги оддий гап ([_n], қатъий тартиб) — ёзуви [_fitFloor] дан кичраймайдиган энг яхши
  /// гапирувчи бор энг эрта пайтда ([_phrasePick]; одатда навбат пайтида). Бундай одам йўқ пайтларда (карточкада
  /// сумка билан қайтаётган деярли йўқ — саҳна табиати) кутилади; шу орада мос уч киши пайдо бўлса — чақириш.
  /// [_quietMax] ичида ҳеч ким бўлмаса — жим навбат (гап кейингисига қолади). Исм йўқ ([_TalkTexts.calls] `null`) —
  /// фақат оддий гаплар, ўша қоида билан (эга 2026-12-07).
  /// Эга 2026-12-15: «мос уч киши» ўрнида — уч гапни айта оладиган исталган одам(лар) ([callAt]); навбат ичидан кейин
  /// ҳам чақириш навбатида аввал чақириш текширилади.
  _Talk _next() {
    final prev = _ev.isEmpty ? null : _ev.last;
    final s = prev == null ? first : prev.end + _talkGap;
    final callSlot = texts.calls != null && (prev == null || !prev.isCall);
    final n = _n;
    // Эга 2026-12-07: навбат ичидаги ([_talkSlack]) пайтлардан кейинги воқеа ҳам кечикмайдигани танланади (бир қадам
    // олдинга қараш: шу кутиш + кейинги кутиш энг ками; тенг бўлса — чақириш, эртароғи). Чақириш навбатида оддий гап
    // фақат ҳамма мос уч кишида кейинги гап 2,5 с дан кечикадиган бўлса кўрилади.
    _Talk? best;
    var bestCost = double.infinity, bestNext = double.infinity;
    // Нарх: 2,5 с дан ошадиган кутишлар (шу ва кейинги) жуда қиммат, қолгани — кутишлар йиғиндиси.
    double cost(double own, double next) =>
        10 * math.max(0.0, math.max(own, next) - _talkSlack) + own + next;
    void consider(_Talk c) {
      final own = c.at - s;
      if (cost(own, 0) >= bestCost) return;
      final next = _nextWait(c, n), v = cost(own, next);
      if (v < bestCost - 1e-9) {
        best = c;
        bestCost = v;
        bestNext = next;
      }
    }

    if (callSlot) {
      for (var i = 0; i <= _lookSteps; i++) {
        final t = s + i * _talkScan;
        final c = callAt(t);
        if (c != null) consider(_Talk.call(t, c.dir, c.speakers, c.scales));
      }
    }
    if (n >= texts.phrases.length) {
      if (best != null) return best!;
      _n = (n + 1) % _phraseSlots;
      return _Talk.phrase(s, n, null, 0); // матни йўқ ўрин — навбатни эгаллайди, чизилмайди
    }
    final lw = texts.phraseSize[n].w;
    if (best == null || bestNext > _talkSlack || best!.at - s > _talkSlack) {
      for (var i = 0; i <= _lookSteps; i++) {
        final t = s + i * _talkScan;
        final p = _sayPick(t, lw, w, _g, _last);
        if (p != null) consider(_Talk.phrase(t, n, (p.p.k, p.p.i), p.p.f, p.dir));
      }
    }
    if (best == null) {
      // Навбат ичида ҳеч ким йўқ — энг эрта пайт (шу орада чақира оладиганлар пайдо бўлса — чақириш).
      for (var i = _lookSteps + 1; i * _talkScan <= _quietMax - _phraseLife - _talkGap; i++) {
        final t = s + i * _talkScan;
        if (callSlot) {
          final c = callAt(t);
          if (c != null) return _Talk.call(t, c.dir, c.speakers, c.scales);
        }
        final p = _sayPick(t, lw, w, _g, _last);
        if (p != null) {
          best = _Talk.phrase(t, n, (p.p.k, p.p.i), p.p.f, p.dir);
          break;
        }
      }
    }
    final b = best;
    if (b == null) return _Talk.phrase(s + _quietMax - _phraseLife - _talkGap, n, null, 0);
    if (!b.isCall) {
      _n = (n + 1) % _phraseSlots;
      _last = b.speakers.single;
    }
    return b;
  }

  /// [c] дан кейинги воқеа навбатидан ([c] тугагач [_talkGap]) у бошлангунча кутиш (с; энг кўпи 2): чақиришдан кейин —
  /// [n]-оддий гап, оддий гапдан кейин — чақириш навбати (чақира оладиганлар ёки кейинги оддий гап).
  double _nextWait(_Talk c, int n) {
    final s2 = c.end + _talkGap;
    final nn = c.isCall ? n : (n + 1) % _phraseSlots;
    if (nn >= texts.phrases.length) return 0;
    final lw = texts.phraseSize[nn].w;
    final avoid = c.isCall ? _last : c.speakers.single;
    final calls = texts.calls != null && !c.isCall;
    for (var i = 0; i * _talkScan <= 2.0; i++) {
      final t = s2 + i * _talkScan;
      if (calls && i <= _lookSteps && callAt(t) != null) return i * _talkScan;
      if (_sayPick(t, lw, w, _g, avoid) != null) return i * _talkScan;
    }
    return 2.0;
  }

  /// Эга 2026-12-15 («битта одамча айтиши шарт ва қоида бўлмасин, истаган одамча айтсин, лекин кетма-кетлик ва
  /// оралиқ вақт сақланган ҳолда»): [s] да бошланадиган чақиришнинг уч гапи (0 / 2,75 / 5,5 с) учун гапирувчилар —
  /// Супермаркет қаторида сумка билан қайтаётган исталган одамлар (painter чизадиган ҳамма гуруҳлар); ҳар гап ўз
  /// гапирувчиси гапи давомида карточка ичида, ёзуви [_fitFloor] дан кичраймайди ([_lineFit]). Кетма-кет икки гапни
  /// бошқа-бошқа одам айтса — аввалги уч киши қоидаси ([_pairFits]); ўша одам айтса — шарт йўқ (ёзувлари бир бош
  /// устида кетма-кет кўтарилади). Гапни тугатган одам яна гапирмайди (А, Б, А — йўқ). Бир нечта бўлса — кўпроқ одам
  /// (уч киши — аввалгидек), кейин ёзувлари каттаси, кейин ёзуви одамдан кам суриладигани; `null` — мос эмас.
  ({int dir, List<(int, int)> speakers, List<double> scales})? callAt(double s) {
    final kNow = (s / _groupPeriod).floor();
    final cand = [<_Pick>[], <_Pick>[], <_Pick>[]];
    for (var k = math.max(0, kNow - _groupsBack); k <= kNow; k++) {
      final g = _g(k);
      for (var i = 0; i < g.people.length; i++) {
        for (var j = 0; j < 3; j++) {
          final f = _lineFit(g, g.people[i], s, j);
          if (f != null) cand[j].add((k: k, i: i, f: f.f, room: f.room));
        }
      }
    }
    if (cand[0].isEmpty || cand[1].isEmpty || cand[2].isEmpty) return null;
    ({int dir, List<(int, int)> speakers, List<double> scales})? best;
    var bestPeople = 0, bestRoom = double.negativeInfinity;
    bool same(_Pick a, _Pick b) => a.k == b.k && a.i == b.i;
    for (final a in cand[0]) {
      for (final b in cand[1]) {
        if (!same(a, b) && !_pairFits(a, b, 0, s)) continue;
        for (final c in cand[2]) {
          if (same(a, c) && !same(a, b)) continue; // гапни тугатган яна гапирмайди
          if (!same(b, c) && !_pairFits(b, c, 1, s)) continue;
          final people = 1 + (same(a, b) ? 0 : 1) + (same(b, c) ? 0 : 1);
          final scales = [a.f, b.f, c.f];
          final room = math.min(a.room, math.min(b.room, c.room));
          final better = best == null ||
              people > bestPeople ||
              (people == bestPeople &&
                  (_largerTexts(scales, best.scales) || (!_largerTexts(best.scales, scales) && room > bestRoom)));
          if (!better) continue;
          best = (dir: -1, speakers: [(a.k, a.i), (b.k, b.i), (c.k, c.i)], scales: scales);
          bestPeople = people;
          bestRoom = room;
        }
      }
    }
    return best;
  }

  /// [a] ёзувлари [b] дагидан каттами: энг кичиги, тенг бўлса — йиғиндиси.
  static bool _largerTexts(List<double> a, List<double> b) {
    final ma = a.reduce(math.min), mb = b.reduce(math.min);
    if ((ma - mb).abs() > 1e-9) return ma > mb;
    return a.reduce((x, y) => x + y) > b.reduce((x, y) => x + y) + 1e-9;
  }

  /// Эга 2026-12-15: [p] чақиришнинг [j]-гапини ([s] дан [_lineStart] да) айта оладими — гап бошидан унинг
  /// [_sayStay] қисми тугагунча Супермаркет қаторида сумка билан қайтаётган, карточка ичида ([_sayEdge]); ёзуви одам
  /// устида у билан юради, одам четга яқинлашса (ёки карточкадан чиқса) чет олдида тўхтаб туради ([_fitFollow] —
  /// оддий гапдагидек), [_fitFloor] дан кичраймайди. `null` — айта олмайди.
  ({double f, double room})? _lineFit(_Group g, _Person p, double s, int j) {
    // Икки четида ҳам Супермаркет қаторида юряпти — оралиқда йўли тўғри чизиқ.
    if (!g.locate(p, s + _lineStart(j) - g.start, w, _spot) || _spot.act != _Act.walk || _spot.low) return null;
    final x0 = _spot.x;
    final ts = s + _lineStart(j) + _sayStay * _phraseLife;
    if (!g.locate(p, ts - g.start, w, _spot) || _spot.act != _Act.walk || _spot.low) return null;
    final fit = _fitFollow(x0, _spot.x, texts.callSize![j].w, _lineMaxScale(j), w, _phraseScale(_sayStay));
    return fit == null || fit.f < _fitFloor ? null : fit;
  }

  /// Аввалги уч киши қоидаси (эга 2026-12-06/08), кетма-кет икки гапни бошқа-бошқа одам айтганда: [b] ([j] + 1-гап)
  /// [a] ([j]-гап) нинг орқасида (юриш томонига тескари), гап ўтаётганда (иккаласи кўринадиган [_callFade] ичида)
  /// оралиқ [_callMinGap]…[_callMaxGap] — ким гапиргани ажралсин; ўша пайтда ораларида Супермаркет қаторида бошқа ҳеч
  /// ким йўқ (тушаётган / чиқаётганлар ҳам); кетма-кетлик охиригача [b] [a] ни қувиб ўтмайди.
  bool _pairFits(_Pick a, _Pick b, int j, double s) {
    final ga = _g(a.k), gb = _g(b.k), pa = ga.people[a.i], pb = gb.people[b.i];
    double behind(double t) => gb.rowX(pb, t - gb.start, w, -1) - ga.rowX(pa, t - ga.start, w, -1);
    final t0 = s + _lineStart(j + 1);
    for (final t in [t0, t0 + _callFade]) {
      final d = behind(t);
      if (d < _callMinGap || d > _callMaxGap) return false;
    }
    if (behind(s + _callLen) <= 0) return false;
    // Ораларида бошқа ҳеч ким йўқ (гап ўтаётган пайтда).
    final lo = ga.rowX(pa, t0 - ga.start, w, -1), hi = gb.rowX(pb, t0 - gb.start, w, -1);
    final kNow = (t0 / _groupPeriod).floor();
    for (var k = math.max(0, kNow - _groupsBack); k <= kNow; k++) {
      final g = _g(k), lt = t0 - g.start;
      for (var i = 0; i < g.people.length; i++) {
        if ((k == a.k && i == a.i) || (k == b.k && i == b.i) || !g.locate(g.people[i], lt, w, _spot)) continue;
        double x;
        if (_spot.act == _Act.descend) {
          _descendPose(g.people[i], _spot.u, 0, 1, _pose); // x қаторлар баландлигига боғлиқ эмас
          x = _pose.x;
        } else if (_spot.act == _Act.climb || !_spot.low) {
          x = _spot.x;
        } else {
          continue; // пастки қаторда
        }
        if (x > lo && x < hi) return false;
      }
    }
    return true;
  }

  /// [s] пайтида Супермаркет қаторида (карточка ичида) [act] — югураётганлар ёки сумка билан қайтаётганлар сони.
  int rowCount(double s, _Act act) {
    final kNow = (s / _groupPeriod).floor();
    var n = 0;
    for (var k = math.max(0, kNow - _groupsBack); k <= kNow; k++) {
      final g = _g(k), lt = s - g.start;
      for (final p in g.people) {
        if (g.locate(p, lt, w, _spot) && _spot.act == act && !_spot.low && _spot.x > 0 && _spot.x < w) n++;
      }
    }
    return n;
  }
}

/// Гапирувчи: гуруҳ [k], `people` индекси [i], ёзув катталиги улуши [f] ва йўлидаги энг кам жой [room] ([_fitFollow]).
typedef _Pick = ({int k, int i, double f, double room});

/// [a] [b] дан яхшими: ёзуви каттароқ; тенг бўлса (одатда иккаласи тўлиқ) — [avoid] эмаси, кейин жойи кўпроғи.
bool _better(_Pick a, _Pick? b, (int, int)? avoid) {
  if (b == null) return true;
  if ((a.f - b.f).abs() > 1e-9) return a.f > b.f;
  final aa = (a.k, a.i) == avoid, ba = (b.k, b.i) == avoid;
  if (aa != ba) return ba;
  return a.room > b.room;
}

/// Эга 2026-12-07: [s] (умумий вақт) пайтида [lineW] энли оддий гапни айтадиган энг яхши одам — Супермаркет қаторидан
/// сумка билан қайтаётганлар ([_Group.sayFit]; painter чизадиган ҳамма гуруҳлар) ичидан ёзуви энг каттаси ([_better]).
/// [avoid] — олдинги гапни айтган одам: тенг бўлса бошқаси. `null` — ҳеч ким йўқ. Эга 2026-12-15: [run] — югураётганлар
/// ичидан ([_Group.runFit]).
_Pick? _phrasePick(double s, double lineW, double w, _Group Function(int k) group, (int, int)? avoid,
    {bool run = false}) {
  final kNow = (s / _groupPeriod).floor();
  _Pick? best;
  for (var k = math.max(0, kNow - _groupsBack); k <= kNow; k++) {
    final g = group(k), lt = s - g.start;
    for (var i = 0; i < g.people.length; i++) {
      final r = run ? g.runFit(g.people[i], lt, lineW, w) : g.sayFit(g.people[i], lt, lineW, w);
      if (r == null) continue;
      final c = (k: k, i: i, f: r.f, room: r.room);
      if (_better(c, best, avoid)) best = c;
    }
  }
  return best;
}

/// Эга 2026-12-15 («ёзувлар исталган одамчадан чиқсин», оралиқ ~2 с): оддий гапни айтадиган — аввалгидек сумка билан
/// қайтаётганлардан энг яхшиси; улардан ҳеч ким айта олмаса — югураётганлардан ([dir] +1). `null` — ҳеч ким йўқ.
({_Pick p, int dir})? _sayPick(double s, double lineW, double w, _Group Function(int k) group, (int, int)? avoid) {
  final p = _phrasePick(s, lineW, w, group, avoid);
  if (p != null && p.f >= _fitFloor) return (p: p, dir: -1);
  final r = _phrasePick(s, lineW, w, group, avoid, run: true);
  if (r != null && r.f >= _fitFloor) return (p: r, dir: 1);
  return null;
}

final _origins = <(double, bool, String), double>{};

/// Эга 2026-12-06: қатлам кўринганда (иловада) саҳна шу пайтдан (умумий painter вақти) бошланади — «давом этаётган»:
/// Супермаркет қаторида югураётганлар ва камида [_sceneWalkers] та сумка билан қайтаётган бор, исм бўлса — роппа-роса
/// [_talkFirst] да чақира оладиганлар бор ([_TalkPlan.callAt]; биринчи чақириш 1 с да). [_sceneFrom] дан [_sceneRes]
/// қадам билан биринчи шундай пайт (эга 2026-12-07: олдиндан узоқ ҳисоб йўқ — биринчи чизишда бир неча ўн текширув).
/// Эни, пастки карточка ва гаплар ўлчами бўйича бир марта. Чақира оладиганлар [_sceneSpan] ичида бўлмаса — биринчи
/// «давом этаётган» пайт.
double _sceneOrigin(double w, bool lower, _TalkTexts texts) {
  if (_origins.length > 16) _origins.clear(); // ойна эни тез-тез ўзгарса (веб) — кеш ўсмайди
  return _origins.putIfAbsent((w, lower, texts.key), () {
    final plan = _TalkPlan(w, lower, 0, texts);
    double? live;
    for (var oi = 0; oi * _sceneRes < _sceneSpan; oi++) {
      final o = _sceneFrom + oi * _sceneRes;
      if (plan.rowCount(o, _Act.run) == 0 || plan.rowCount(o, _Act.walk) < _sceneWalkers) continue;
      if (texts.calls == null) return o;
      live ??= o;
      if (plan.callAt(o + _talkFirst) != null) return o;
    }
    return live ?? _sceneFrom;
  });
}

/// Эга 2026-12-06: қатлам саҳнаси бошланиши ([_sceneOrigin]) — биринчи чизилганда бир марта олинади: исм кечроқ
/// келса ёки тил ўзгарса ҳам саҳна сакрамайди (эни ёки пастки карточка ўзгарсагина — қайта).
class _Origin {
  double? _w;
  bool _lower = false;
  double _o = 0;

  double of(double w, bool lower, _TalkTexts texts) {
    if (_w != w || _lower != lower) {
      _w = w;
      _lower = lower;
      _o = _sceneOrigin(w, lower, texts);
    }
    return _o;
  }
}

/// Эга 2026-12-07: қатлам гаплари — исм йўқ режа [quiet] (фақат оддий гаплар, кўрингандан [_talkFirst] кейин) ва
/// исм бўлса — [named] (чақириш ва оддий гап навбатма-навбат). Исм қатлам билан бирга бўлса — фақат [named]
/// (биринчи чақириш 1 с да); кечроқ келса ([from] > [o]) — ўшангача бошланган [quiet] гапи охиригача чизилади,
/// [named] у тугаб [_talkGap] ўтгандан кейин (ва [from] дан олдин эмас) бошланади — устма-уст тушмайди.
class _Talks {
  _Talks(this.w, this.lower, this.o, this.from, this.texts)
      : quiet = _TalkPlan(w, lower, o + _talkFirst, texts.withoutCalls) {
    if (texts.calls == null) return;
    var first = math.max(o + _talkFirst, from);
    if (from > o) {
      final before = quiet.upTo(from).where((e) => e.at < from && e.said);
      if (before.isNotEmpty) first = math.max(first, before.last.end + _talkGap);
    }
    named = _TalkPlan(w, lower, first, texts);
  }

  final double w, o, from;
  final bool lower;
  final _TalkTexts texts;
  final _TalkPlan quiet;
  _TalkPlan? named;

  /// Режа — исм бор бўлса [named], акс ҳолда [quiet].
  _TalkPlan get main => named ?? quiet;

  /// [t] пайтида чизиладиган гаплар (энг кўпи 2 та: исм келгунча бошланган оддий гап ва исм бор режа воқеаси).
  List<_Talk> at(double t) {
    final n = named;
    final q = n == null || from > o ? quiet.at(t) : null;
    final e = n?.at(t);
    return [if (q != null && (n == null || q.at < from)) q, if (e != null) e];
  }
}

double _lineStart(int j) => j * _callStep;

/// 1–2-гап кейингиси чиққанда шу пайтдан хиралашади (3-гап — оддий гапдек шифт остида эрийди).
double _lineFade(int j) => (j + 1) * _callStep;

/// [j]-гап тугайдиган пайт (кетма-кетлик бошидан): 1–2-гап — хиралашиб бўлгач, 3-гап — шифтгача кўтарилгач.
/// Эга 2026-12-08: 1–2-гап ҳам хиралашиб йўқолмайди — 3-гапдек охиригача катталашиб шифт остида эрийди.
double _lineEnd(int j) => _lineStart(j) + _phraseLife;

/// [j]-гап ёзувининг энг катта ўлчами — гапи давомида оддий гап эгри чизиғи бўйича етадигани.
double _lineMaxScale(int j) => _phraseScale(math.min(1.0, (_lineEnd(j) - _lineStart(j)) / _phraseLife));

/// [j]-гап кейингиси чиққанда хиралашиши (1 — тўлиқ): янгиси устида тўлиқ, олдингиси [_callFade] да йўқолади.
/// Эга 2026-12-08: эрта хиралашиш олиб ташланди («охиригача кўтарилсин») — ҳар гап ўз умрини тўлиқ яшайди.
double _callFadeOut(int j, double u) => 1.0;

/// Гапираётган одам фойдаланувчига юзланган: 1–2-гап ярим хиралашгунча, 3-гап — [_callFace] давомида.
bool _callFacing(int j, double u) =>
    u >= _lineStart(j) && u < (j < 2 ? _lineFade(j) : _lineStart(j) + _callFace) + _callFade / 2;

// ─── Ёзув (эга 2026-12-04; 2026-12-06 дан чақириш гаплари ҳам) ──────────────

/// Ёзув катталиги ([p] — 0..1, гап бошидан): бошдан кичик чиқиб, қидирув майдончаси остигача узлуксиз катталашади
/// (тўлиқ ўлчамда; эга 2026-12-07: сиғмаса бутун эгри чизиқ шу гап улушига кўпайтирилади — [_fitFollow]).
double _phraseScale(double p) => 0.42 + 0.68 * p;
const _phraseMaxScale = 0.42 + 0.68; // = _phraseScale(1)

/// Ёзув шаффофлиги ([p] — 0..1): тез чиқади, шифт остида эрийди.
double _phraseAlpha(double p) =>
    (p / 0.08).clamp(0.0, 1.0) * (p < 0.82 ? 1.0 : (1 - (p - 0.82) / 0.18).clamp(0.0, 1.0));

/// Ёзув TextPainter'и — чизиш ([paint] билан) ва ўлчаш учун ягона; эни — энг узун қатор (2 қаторгача ўралади).
TextPainter _phrasePainter(String text, String? family, [Paint? paint]) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
            fontFamily: family, fontSize: _phraseFont, fontWeight: FontWeight.w800, height: 1.15, foreground: paint),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 2,
      textWidthBasis: TextWidthBasis.longestLine,
    )..layout(maxWidth: _phraseWrap);

/// Эга 2026-12-06: [lineW] энли (энг узун қатори) ёзувнинг [scale] катталикдаги ярим эни — оқ ҳошия ва [_textMargin]
/// билан: ёзув маркази экран четидан камида шунча ичкарида бўлса — ёзув сиғади.
double _textHalf(double lineW, double scale) => (lineW + _phraseStroke) * scale / 2 + _textMargin;

/// Эга 2026-12-14 («матнлар кўпроқ бўлсин»; 12-08 дан одам 40 та — аввалги `_fit` қоидаси (ёзув доим айнан одам
/// устида, карточка ичида) билан гапира оладиган одам кам, тор экранда оралиқ 11 с гача етарди): оддий гап ёзуви одам
/// устида у билан бирга юради, лекин одам карточка четига яқинлашса ёзув чет олдида тўхтаб туради ([_textX]) —
/// карточкадан чиқмайди. Шунда гап давомида карточка ичида ([_sayEdge]) юрган ҳар бир қайтаётган одам гапира олади.
/// `f` — ёзув энг катта ўлчамида карточка энига сиғадиган улуш (1 — тўлиқ), `room` — ёзув одам устидан энг кўп
/// сурилиши (манфий: кам сурилгани афзал, [_better]). Эга 2026-12-15: чақириш гаплари ҳам шу қоида билан
/// ([_TalkPlan.callAt]; гапирувчилар 2 × тезликда тез ўтади; аввал — `_fit`, ёзув доим айнан одам устида).
/// [x1] — одамнинг [scale1] катталикдаги пайтдаги жойи (берилмаса — гап охири, [maxScale]); эга 2026-12-15 дан гап
/// [_sayStay] қисми тугаган пайт — ундан кейин одам карточкадан чиқиб кетса ҳам ёзув чет олдида кўтарилишда давом этади.
({double f, double room})? _fitFollow(double x0, double x1, double lineW, double maxScale, double w,
    [double? scale1]) {
  if (math.min(x0, x1) < _sayEdge || math.max(x0, x1) > w - _sayEdge) return null;
  const s0 = 0.42; // = _phraseScale(0)
  final f = math.min(1.0, (w - 2 * _textMargin) / ((lineW + _phraseStroke) * maxScale));
  // Сурилиш одам йўли бўйлаб чизиқли ўзгаради (x ҳам, катталик ҳам) — энг каттаси икки четидан бирида.
  double shift(double x, double s) => (x - _textX(x, lineW, s, w)).abs();
  return (f: f, room: -math.max(shift(x0, f * s0), shift(x1, f * (scale1 ?? maxScale))));
}

/// Гапирувчи карточка четидан камида шунча ичкарида (гавдаси тўлиқ кўринсин).
const _sayEdge = 12.0;

/// Эга 2026-12-15 (B вариант: қайтиш 2 × тез, «ёзувлар исталган одамчадан, оралиқ ~2 с», «чақириш дақиқасига
/// камаймасин»): гапирувчи гапнинг шу қисмида (бошидан) карточка ичида бўлса етарли — ёзув шу пайтгача одам
/// бошидан анча кўтарилган (қидирув майдончаси томон); кейин одам карточкадан чиқса, ёзув чет олдида тўхтаб
/// кўтарилишда давом этади ([_textX]). Аввал — гап охиригача (тез кичик сумкали одам 4,4 с карточкада бўлмайди —
/// гапирувчи топилмай 10–12 с жим оралиқлар бўларди).
const _sayStay = 0.5;

/// [x] даги одам устидаги ёзув маркази ([lineW] — энг узун қатор эни): ёзув карточкадан чиқмайди — одам четга яқин
/// бўлса, ёзув чет олдида тўхтаб туради ([_fitFollow]; эга 2026-12-15 дан чақиришда ҳам).
double _textX(double x, double lineW, double scale, double w) {
  final hw = _textHalf(lineW, scale); // оқ ҳошия ва [_textMargin] билан

  return x.clamp(hw, math.max(hw, w - hw));
}

/// Эга 2026-12-06: гаплар матни ва ўлчами — гапирувчини танлаш учун ([_fitFollow]): оддий гап ҳам, 3-чақириш гапи ҳам
/// шифтгача кўтарилади (тўлиқ катталик 1,10), 1–2-чақириш гапи — кейингиси чиқиб, хиралашгунча ([_lineMaxScale]).
/// Гаплар, исм, тил ёки шрифт ўзгаргандагина қайта ўлчанади (ҳар кадрда эмас).
class _TalkTexts {
  factory _TalkTexts(List<String> phrases, List<String>? calls, String? family) {
    ({double w, double h}) measure(String s) {
      final tp = _phrasePainter(s, family);
      final r = (w: tp.width, h: tp.height);
      tp.dispose();
      return r;
    }

    return _TalkTexts._(
        phrases, calls, [for (final s in phrases) measure(s)], calls == null ? null : [for (final s in calls) measure(s)]);
  }

  _TalkTexts._(this.phrases, this.calls, this.phraseSize, this.callSize)
      : phraseHalf = [for (final s in phraseSize) _textHalf(s.w, _phraseMaxScale)],
        callHalf = callSize == null
            ? null
            : [for (var j = 0; j < callSize.length; j++) _textHalf(callSize[j].w, _lineMaxScale(j))];

  final List<String> phrases;
  final List<String>? calls;

  /// Ёзув ўлчами 1-катталикда: эни — энг узун қатор, бўйи — қаторлар.
  final List<({double w, double h})> phraseSize;
  final List<({double w, double h})>? callSize;

  /// Тўлиқ (кичрайтирилмаган) энг катта ўлчамдаги ярим эни ([_textHalf]).
  final List<double> phraseHalf;
  final List<double>? callHalf;

  /// Режа ва саҳна кешлари калити (ўлчамлар бўйича).
  late final String key = '${phraseHalf.map((h) => h.toStringAsFixed(2)).join(',')}|'
      '${callHalf?.map((h) => h.toStringAsFixed(2)).join(',')}';

  /// Исм йўқ ҳолати (исм кечроқ келса — саҳна шундай бошланган).
  _TalkTexts get withoutCalls => _TalkTexts._(phrases, null, phraseSize, null);
}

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
    required this.texts,
    required this.origin,
    required this.base,
    this.callFrom,
    this.start,
    this.fontFamily,
  }) : super(repaint: time);

  /// Қатлам кўринган вақт (с). Умумий painter вақти = кўринган пайт ([start] + 0,5 ёки [origin]) + шу.
  final ValueNotifier<double> time;

  /// [HomeCardsCrowdOverlay.debugTimeOffset].
  final double? start;

  /// Саҳна бошланиши (State'да — бир марта, [_sceneOrigin]).
  final _Origin origin;

  /// Кўринган вақт — чақириш шу пайтдан ёқилган (чақириш гаплари бўлса).
  final double? callFrom;

  /// Ёзувлар эрийдиган чизиқ (ticker ҳар кадрда [time] дан олдин янгилайди — алоҳида тинглаш шарт эмас).
  final ValueListenable<double> ceiling;

  /// Оддий гаплар ва (эга 2026-12-06) исм билан чақириш гаплари — ўлчами билан (эгаси — State).
  final _TalkTexts texts;
  final String? fontFamily;

  /// Супермаркет карточкасининг пастки чети — югуриш ҳам, сумка билан қайтиш ҳам шу чизиқда.
  /// Пастки карточка қатори — қатлам пасти − 3 (эга 2026-12-06).
  final double base;

  static final Map<int, _Group> _cache = {};
  static double _cacheW = -1;
  static bool _cacheLower = false;
  static String _cacheTexts = '';
  static final _spot = _Spot();
  static final _pose = _Pose();
  static final _joints = _Joints();

  _Group _group(int k, double w, bool lower) {
    if (_cacheW != w || _cacheLower != lower || _cacheTexts != texts.key) {
      _cache.clear();
      _cacheW = w;
      _cacheLower = lower;
      _cacheTexts = texts.key;
    }
    _cache.removeWhere((key, _) => key < k - _groupsBack - 2);
    return _cache.putIfAbsent(k, () => _Group(k, w, lower));
  }

  static _Talks? _talks;

  /// Режалар умумий (эни, пастки карточка, кўринган пайт, исм келган пайт ва гаплар ўлчами бўйича) — янги қатлам ҳам
  /// ўша режани ишлатади.
  _Talks _talksFor(double w, bool lower, double o, double from) {
    final c = _talks;
    if (c != null && c.w == w && c.lower == lower && c.o == o && c.from == from && c.texts.key == texts.key) return c;
    return _talks = _Talks(w, lower, o, from, texts);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final low = size.height - 3;
    final lower = low - base >= _minLowerGap; // пастки (FOOD City) карточка бор
    final o = start == null ? origin.of(w, lower, texts) : start! + 0.5; // қатлам кўринган пайт
    final t = o + time.value;
    final kNow = (t / _groupPeriod).floor();
    // Эга 2026-12-06/07: исм бўлса — чақириш ва оддий гап навбатма-навбат; исм йўқ — оддий гаплар ўша режа билан
    // ([_Talks]); исм кечроқ келса — ўшангача бошланган оддий гап охиригача.
    final talks = _talksFor(w, lower, o, texts.calls == null ? double.infinity : o + callFrom!).at(t);
    _Talk? call;
    for (final e in talks) {
      if (e.isCall) call = e;
    }
    for (var k = math.max(0, kNow - _groupsBack); k <= kNow; k++) {
      final g = _group(k, w, lower);
      final lt = t - g.start;
      final cu = call == null ? -1.0 : t - call.at; // чақириш бошидан
      for (var i = 0; i < g.people.length; i++) {
        final p = g.people[i];
        final s = _spot;
        if (!g.locate(p, lt, w, s)) continue;
        switch (s.act) {
          case _Act.run:
            final line = call != null && call.dir > 0 && !s.low ? call.facingLine(k, i, cu) : -1;
            if (line >= 0) {
              // Эга 2026-12-06: чақираётган одам фойдаланувчига юзланган (югурувчи ҳам).
              _drawFront(canvas, p, x: s.x, base: base, dist: s.dist, u: cu - _lineStart(line), running: true);
            } else {
              // Чапдан ўнгга югуриш (Супермаркетга; тушганлар — пастки қаторда давом этади).
              _drawPerson(canvas, p, x: s.x, base: s.low ? low : base, dir: 1, dist: s.dist, running: true);
            }
          case _Act.walk:
            final line = call != null && call.dir < 0 && !s.low ? call.facingLine(k, i, cu) : -1;
            if (line >= 0) {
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
    }
    for (final e in talks) {
      if (!e.said) continue;
      if (e.isCall) {
        _drawCall(canvas, e, t, w, lower);
      } else {
        // Эга 2026-12-06: гап айтган одами устида у билан бирга юради (2026-12-07: сиғмаса — кичрайтирилган; пастки
        // қатордан қайтаётган ҳам гапиради — ёзуви ўша қатор устидан чиқади).
        final g = _group(e.speakers.single.$1, w, lower);
        final p = g.people[e.speakers.single.$2];
        // Эга 2026-12-15: югураётган ҳам айтиши мумкин ([_Talk.dir] +1).
        final run = e.dir > 0, at = e.at - g.start;
        _drawPhrase(canvas, texts.phrases[e.n], run ? g.runX(p, t - g.start) : g.retX(p, t - g.start, w),
            (t - e.at) / _phraseLife, w,
            factor: e.scales.single, y0: ((run ? g.runLowAt(p, at) : g.lowAt(p, at)) ? low : base) - 24);
      }
    }
  }

  /// Эга 2026-12-06: уч гап — оддий гапдек (пуфаксиз) ҳар бири ўз одамининг тепасидан чиқиб кўтарилади, катталашади ва
  /// у билан бирга юради; кейингиси чиққанда олдингиси хиралашиб йўқолади (кўтарилишда давом этиб), янгиси устида.
  void _drawCall(Canvas canvas, _Talk c, double t, double w, bool lower) {
    final u = t - c.at;
    for (var j = 0; j < 3; j++) {
      final p = (u - _lineStart(j)) / _phraseLife;
      final fade = _callFadeOut(j, u);
      if (p < 0 || p > 1 || fade <= 0) continue;
      final g = _group(c.speakers[j].$1, w, lower);
      final x = g.rowX(g.people[c.speakers[j].$2], t - g.start, w, c.dir);
      _drawPhrase(canvas, texts.calls![j], x, p, w, alpha: fade, factor: c.scales[j], ink: _callInk);
    }
  }

  /// Ёзув: [x] даги одамнинг бошидан ([y0]; `null` — Супермаркет қатори) кичик чиқиб, кўтарилиб узлуксиз катталашади
  /// ва шифт остида эрийди ([p] — 0..1, гап бошидан; [alpha] — қўшимча шаффофлик, чақиришда кейинги гап чиққанда;
  /// [factor] — шу гап катталиги улуши, эга 2026-12-07: сиғмаса < 1).
  void _drawPhrase(Canvas canvas, String text, double x, double p, double w,
      {double alpha = 1, double factor = 1, double? y0, Color ink = _phraseInk}) {
    final scale = factor * _phraseScale(p);
    final a = _phraseAlpha(p) * alpha;
    final blur = p < 0.82 ? 0.0 : (p - 0.82) / 0.18 * 2.2;
    Paint mk(Color c, {double stroke = 0}) {
      final paint = Paint()..color = c.withValues(alpha: c.a * a);
      if (stroke > 0) {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeJoin = StrokeJoin.round;
      }
      if (blur > 0.05) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
      return paint;
    }

    final outline = _phrasePainter(text, fontFamily, mk(Colors.white, stroke: _phraseStroke));
    final fill = _phrasePainter(text, fontFamily, mk(ink));
    final th = fill.height * scale;
    final yEnd = ceiling.value + th / 2; // ёзув тепаси қидирув майдончаси остига етганда эрийди
    final cy = ui.lerpDouble(y0 ?? base - 24, yEnd, p)!; // одамча бошидан
    final cx = _textX(x, fill.width, scale, w); // одам устида (у четдан чиқмайдиган пайтда гапиради)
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
      old.texts != texts ||
      old.base != base ||
      old.ceiling != ceiling ||
      old.origin != origin ||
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

  /// Сумка: 0 кичик, 1 ўрта, 2 катта (қайтиш тезлиги шунга боғлиқ).
  int bag(int i) => _g.people[i].bag;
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

/// [HomeCrowdCallProbe.lines] / [HomeCrowdCallProbe.regularLines] натижаси — painter чизадиган битта ёзув: `kind` —
/// `call` (`line` — 0..2: олдиндаги / орқасидаги / ундан кейинги), `phrase` (исм бор режадаги оддий гап, `line` — гап
/// индекси) ёки `regular` (исм йўқ жадвали, `line` — гап индекси); `group` / `person` — айтган одам ([HomeCrowdProbe]
/// индекси); `progress` — 0..1 (гап бошидан), `scale` — катталиги, `alpha` — шаффофлиги; `speakerX` — айтган одамнинг
/// x и, `x` / `y` — ёзув маркази, `width` / `height` — ёзув ўлчами (ҳозирги катталикда, ҳошиясиз); `half` /
/// `maxHalf` — ҳозирги / гап давомидаги энг катта ўлчамдаги ярим эни (оқ ҳошия ва четдан энг кам жой билан);
/// `factor` — шу гап катталиги улуши (1 — тўлиқ; эга 2026-12-07: сиғмаса < 1); `row` — айтган одам қатори (`top` /
/// `low`; ёзув шу қатор устидан чиқади); `front` — айтган одам фойдаланувчига юзланганми (чақириш).
typedef HomeCrowdLine = ({
  String kind,
  int line,
  int group,
  int person,
  String row,
  double progress,
  double scale,
  double factor,
  double alpha,
  double speakerX,
  double x,
  double y,
  double width,
  double height,
  double half,
  double maxHalf,
  bool front,
});

/// [HomeCrowdCallProbe.talk] натижаси: `kind` — `call` / `phrase` / `silent` (жим ўрин: матни йўқ ёки Супермаркет
/// қаторида гапира оладиган ҳеч ким йўқ — чизилмайди); `at` / `end` — умумий вақт; чақириш — `dir` (+1 югурувчилар,
/// −1 сумка билан қайтаётганлар), `speakers` — (гуруҳ, индекс); оддий гап — `phrase` (0..6), `speakers` — айтган одам;
/// `scales` — ҳар гапнинг катталик улуши.
typedef HomeCrowdTalk = ({
  String kind,
  double at,
  double end,
  int dir,
  List<(int, int)> speakers,
  List<double> scales,
  int phrase,
});

/// Тест учун (эга 2026-12-06): исм билан чақириш ва оддий гаплар режаси — painter билан ЎША ҳисоб. Вақтлар — умумий
/// painter вақти (с); [origin] — қатлам кўринган пайт ([debugTimeOffset] `null` — иловадагидек, [_sceneOrigin]).
/// [phrases] / [callLines] / [fontFamily] — painter'дагидек матнлар ва шрифт (ёзув ўлчами гапирувчини танлайди);
/// [callLines] `null` — исм йўқ. [nameAfter] — исм кўрингандан шунча кейин келди. [top] / [low] — Супермаркет /
/// пастки карточка қатори, [ceiling] — ёзувлар эрийдиган чизиқ (қатлам координатасида).
@visibleForTesting
class HomeCrowdCallProbe {
  HomeCrowdCallProbe({
    required this.width,
    required List<String> phrases,
    List<String>? callLines,
    String? fontFamily,
    this.top = 73,
    this.low = 159,
    this.ceiling = 0,
    this.lowerCard = true,
    double? debugTimeOffset,
    this.nameAfter = 0,
  })  : _texts = _TalkTexts(phrases, callLines, fontFamily),
        _offset = debugTimeOffset;

  final double width, top, low, ceiling, nameAfter;
  final bool lowerCard;
  final double? _offset;
  final _TalkTexts _texts;

  /// Иловадагидек ([_Origin] — биринчи чизилганда): исм қатлам билан бирга бўлса — чақириш гаплари билан, кечроқ
  /// келса — исмсиз ҳолатдаги саҳна.
  late final double origin = _offset == null
      ? _sceneOrigin(width, lowerCard, nameAfter > 0 ? _texts.withoutCalls : _texts)
      : _offset + 0.5;
  late final _Talks _talks =
      _Talks(width, lowerCard, origin, _texts.calls == null ? double.infinity : origin + nameAfter, _texts);
  _TalkPlan get _plan => _talks.main;
  final _groups = <int, _Group>{};

  static const step = _callStep, fade = _callFade, length = _callLen, first = _talkFirst, gap = _talkGap;
  static const phraseLife = _phraseLife, groupPeriod = _groupPeriod, groupsBack = _groupsBack, scan = _talkScan;
  static const quietMax = _quietMax, retGap = _retGap, retSpeedup = _retSpeedup;
  static const minGap = _callMinGap, maxGap = _callMaxGap, climbShare = _climbShare, sayStay = _sayStay;
  static const slack = _talkSlack, fitFloor = _fitFloor, margin = _textMargin, sayEdge = _sayEdge;

  _Group _g(int k) => _groups.putIfAbsent(k, () => _Group(k, width, lowerCard));

  /// Биринчи навбат пайти (исм бор режада — биринчи чақириш навбати).
  double get firstCallFrom => _plan.first;

  /// [t] пайтида чақиришни бошлай оладиганлар борми (чақириш навбати шу пайтда бўлса — чақириш бўлади). Исм йўқ —
  /// доим `false`.
  bool callAt(double t) => _texts.calls != null && _plan.callAt(t) != null;

  /// Эга 2026-12-07: [t] пайтида [n]-оддий гапни айта оладиганлар ичида энг катта ёзув улуши (1 — тўлиқ); `null` —
  /// Супермаркет қаторида гапира оладиган ҳеч ким йўқ (эга 2026-12-15: қайтаётганлар, улар бўлмаса — югураётганлар).
  double? bestFactor(double t, int n) => _sayPick(t, _texts.phraseSize[n].w, width, _g, null)?.p.f;

  /// Ёзувнинг гап давомидаги тўлиқ (кичрайтирилмаган) энг катта ўлчамдаги ярим эни (оқ ҳошия ва четдан энг кам жой
  /// билан).
  double phraseHalf(int n) => _texts.phraseHalf[n];
  double callHalf(int j) => _texts.callHalf![j];

  /// [until] гача бошланган чақириш, оддий гап ва жим ўринлар (вақт тартибида): исм бўлса — исм бор режа, йўқ бўлса
  /// (ёки [quiet]) — исм йўқ режа.
  List<HomeCrowdTalk> talk(double until, {bool quiet = false}) => [
        for (final e in (quiet ? _talks.quiet : _plan).upTo(until))
          (
            kind: e.isCall ? 'call' : (e.said ? 'phrase' : 'silent'),
            at: e.at,
            end: e.end,
            dir: e.dir,
            speakers: e.speakers,
            scales: e.scales,
            phrase: e.n,
          ),
      ];

  /// [until] гача бошланган чақиришлар.
  List<({double at, int dir, List<(int, int)> speakers})> calls(double until) => [
        for (final e in talk(until))
          if (e.kind == 'call') (at: e.at, dir: e.dir, speakers: e.speakers),
      ];

  HomeCrowdLine _line(String kind, int line, int k, int i, double p, double fade, double sx, ({double w, double h}) size,
      double maxScale, double factor, bool front, {bool lowRow = false}) {
    final scale = factor * _phraseScale(p), th = size.h * scale;
    return (
      kind: kind,
      line: line,
      group: k,
      person: i,
      row: lowRow ? 'low' : 'top',
      progress: p,
      scale: scale,
      factor: factor,
      alpha: _phraseAlpha(p) * fade,
      speakerX: sx,
      x: _textX(sx, size.w, scale, width),
      y: ui.lerpDouble((lowRow ? low : top) - 24, ceiling + th / 2, p)!,
      width: size.w * scale,
      height: th,
      half: _textHalf(size.w, scale),
      maxHalf: _textHalf(size.w, factor * maxScale),
      front: front,
    );
  }

  /// [t] пайтида чизиладиган ёзувлар (чақириш гаплари ёки оддий гап; исм кечроқ келса — ўшангача бошланган оддий гап
  /// ҳам) — painter чизадигандек.
  List<HomeCrowdLine> lines(double t) {
    final out = <HomeCrowdLine>[];
    for (final c in _talks.at(t)) {
      if (!c.said) continue;
      final u = t - c.at;
      if (!c.isCall) {
        final (k, i) = c.speakers.single;
        final g = _g(k), p = g.people[i], run = c.dir > 0;
        final sx = run ? g.runX(p, t - g.start) : g.retX(p, t - g.start, width);
        out.add(_line('phrase', c.n, k, i, u / _phraseLife, 1, sx, _texts.phraseSize[c.n], _phraseMaxScale,
            c.scales.single, false,
            lowRow: run ? g.runLowAt(p, c.at - g.start) : g.lowAt(p, c.at - g.start)));
        continue;
      }
      for (var j = 0; j < 3; j++) {
        final p = (u - _lineStart(j)) / _phraseLife, fade = _callFadeOut(j, u);
        if (p < 0 || p > 1 || fade <= 0) continue;
        final (k, i) = c.speakers[j];
        final g = _g(k);
        out.add(_line('call', j, k, i, p, fade, g.rowX(g.people[i], t - g.start, width, c.dir), _texts.callSize![j],
            _lineMaxScale(j), c.scales[j], _callFacing(j, u)));
      }
    }
    return out;
  }
}
