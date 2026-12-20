import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../digest/ava_digest_hub.dart' show openAvaDigestScreen;
import 'ava_bubble_balloon.dart';
import 'ava_bubble_controller.dart';
import 'ava_bubble_messages.dart';
import 'ava_quick_sheet.dart';
import 'ava_robot.dart';

/// Пуфакча ўлчами ҲАММА экранда; ҳит-майдон ҳам камида шунча. Эга 2026-12-17 (тасдиқланган макет): +15 % —
/// 72 → 83 px (аввал 2026-12-14, пуфакча v2: 48 × 1,5 = 72). Тепа/пастки чегаралар ўзгармаган.
const kAvaBubbleSize = 83.0;

/// Аввалги ўлчамга (72 px) нисбатан — қўллар жойи бош билан бирга катталашади.
const _k = kAvaBubbleSize / 72;

/// Сакраш (эга 2026-12-14: ≈10–14 px юқорига ва пастга + тик ўқ атрофида БИТТА тўлиқ айланиш; «АИнинг ҳаракати
/// илдамроқ бўлсин» — ≈0,45 с, аввал 0,7 с). Даври (7 с) ўзгармаган; «3 сакрашдан кейин мўралаш» — бекор (эга
/// 2026-12-14, кейинги қарор: мўралаш фақат экран айлантирилганда).
const kAvaHopHeight = 12.0;
const kAvaHopDuration = Duration(milliseconds: 450);

/// Четга ўтиб мўралаш ва мўралашдан экранга қайтиш (эга 2026-12-14 «илдамроқ»: ≈0,25 с; аввал 0,45 / 0,7 с).
const kAvaPeekDuration = Duration(milliseconds: 250);

/// Айлантириш тўхтагач робот шунча кутади (янги айлантиришсиз) ва ўзи экранга, аввалги жойига сакраб чиқади, кулади
/// ва кўзини қисади — саломсиз (эга 2026-12-14: «экранга сакраб чиқсин»; ≈2 с). Кутиш пайтида яна айлантирилса —
/// қайтадан.
const kAvaPeekReturnDelay = Duration(seconds: 2);

/// Гап кўриниши ва йўқолиши — хиралашиш (эга 2026-12-14 «илдамроқ»: ≈0,15 с; аввал 0,22 с).
const kAvaBalloonFade = Duration(milliseconds: 150);

/// Сурилиб қўйиб юборилгач четга ёпишиш (эга 2026-12-14 «ҳамма ҳаракат илдамроқ»: 0,18 с; аввал 0,24 с).
const kAvaSnapDuration = Duration(milliseconds: 180);

/// Тегилмайдиган оралиқлар: тепа 120 px (AppBar тугмалари — сават, қидирув; эга тасдиқлаган таклиф) ва пастки
/// 150 px (пастки меню, «Буюртма бериш» тугмаси). Сакраганда ҳам тепа оралиққа кирмайди.
const kAvaBubbleTopBand = 120.0;
const kAvaBubbleBottomBand = 150.0;

/// Мўралаш (эга 2026-12-14): экран четида 45° қия, иккита қўли чети ушлаб туради. Кўринадиган қисми — 0,75
/// (эга 2026-12-14: «мўралаганида яна 15% кўпроқ кўриниб турсин»; аввал 0,6). Ҳит-майдон ва гап жойи шундан.
const kAvaPeekVisible = 0.75;
const kAvaPeekTilt = math.pi / 4;

/// Гап кўринадиган вақт (кейин хиралашиб йўқолади).
const kAvaBalloonShow = Duration(seconds: 6);

/// Тугмали совуқ очилиш саломи ([avaHelloHasActions]) кўриниш вақти (батч 153 7-банд): савол + 2 тугма.
const kAvaHelloActionsShow = Duration(seconds: 10);

/// Илова фонда шундан узоқ турса — «илова қайта очилди»: хабарлар қайта ўқилади ва кўрсатилади.
const kAvaReopenAfter = Duration(minutes: 30);

/// Робот атрофидаги ҳошия (ҳит-майдон роботдан кичик эмас).
const _pad = 4.0;
const _box = kAvaBubbleSize + 2 * _pad;
const _margin = 12.0;
const _hand = 18.0;

/// Робот ТЕПА чети (дам олиш ҳолатида) учун рухсат этилган оралиқ: тепа — [kAvaBubbleTopBand] (ёки AppBar пасти,
/// қайси катта бўлса) + сакраш баландлиги; паст — пастки [kAvaBubbleBottomBand] дан юқорида. Тур (эга 2026-12-17) ҳам
/// роботни шу оралиқда юритади.
({double top, double bottom}) avaBubbleBand(Size size, EdgeInsets pad) {
  final top = math.max(kAvaBubbleTopBand, pad.top + kToolbarHeight + 8) + kAvaHopHeight;
  final bottom = size.height - pad.bottom - kAvaBubbleBottomBand - kAvaBubbleSize;
  return (top: top, bottom: bottom < top ? top : bottom);
}

/// Роботнинг тинч ҳолатдаги жойи (экранда, [kAvaBubbleSize] квадрат): [right] — ўнг четда, [dy] — [avaBubbleBand]
/// оралиғидаги ўрни (0 — тепа, 1 — паст). Пуфакча шу формулада чизилади; тур (эга 2026-12-17) ⑦ қадамда шу жойни
/// ёритади.
Rect avaBubbleRestRect(Size size, EdgeInsets pad, {required bool right, required double dy}) {
  final band = avaBubbleBand(size, pad);
  final left = right ? size.width - _margin - kAvaBubbleSize : _margin;
  final top = band.top + dy.clamp(0.0, 1.0) * (band.bottom - band.top);
  return Rect.fromLTWH(left, top, kAvaBubbleSize, kAvaBubbleSize);
}

/// Бош экран патрули (эга 2026-12-18: «Робот бош экранда секин экран пастигача ва яна тепагача ҳаракатланиб турсин,
/// секин ҳаракатлансин»; тезлик — «20 секунд маъқул»): бир томонга 20 с (секин бошланиб, секин тўхтайди), ҳар учида
/// 2 с тўхтайди. Тўлиқ давра — 2 × (20 + 2) = 44 с.
const kAvaPatrolLeg = Duration(seconds: 20);
const kAvaPatrolPause = Duration(seconds: 2);
final kAvaPatrolCycle = (kAvaPatrolLeg + kAvaPatrolPause) * 2;

/// Патрул йўли тепаси қидирув майдончасидан шунча пастда (сакраганда ҳам майдончага тегмайди — устига
/// [kAvaHopHeight] ҳам қўшилади).
const kAvaPatrolGap = 8.0;

double _secs(Duration d) => d.inMicroseconds / 1e6;

/// Секин бошланиб, секин тўхташ (ease in/out, синус бўйича) — аниқ тескариси бор ([_easeInverse]): тўхтаб қолган жойдан
/// давом этганда робот сакрамайди.
double _ease(double t) => (1 - math.cos(math.pi * t.clamp(0.0, 1.0))) / 2;

double _easeInverse(double y) => math.acos(1 - 2 * y.clamp(0.0, 1.0)) / math.pi;

/// Патрул даврининг [seconds] (давра бошидан) пайтидаги ўрни: 0 — йўл тепаси, 1 — пасти. 0–20 с пастга, 20–22 с
/// пастда тўхтайди, 22–42 с тепага, 42–44 с тепада тўхтайди (ҳаракат — [_ease]).
double avaPatrolFraction(double seconds) {
  final leg = _secs(kAvaPatrolLeg);
  final pause = _secs(kAvaPatrolPause);
  final s = seconds % _secs(kAvaPatrolCycle);
  if (s < leg) return _ease(s / leg);
  if (s < leg + pause) return 1;
  if (s < 2 * leg + pause) return 1 - _ease((s - leg - pause) / leg);
  return 0;
}

/// Давра пайти (с) пастга кетаяптими (тепада тўхтаб тургани ҳам — кейин пастга).
bool avaPatrolGoingDown(double seconds) {
  final s = seconds % _secs(kAvaPatrolCycle);
  final leg = _secs(kAvaPatrolLeg);
  return s < leg || s >= 2 * leg + _secs(kAvaPatrolPause);
}

/// [avaPatrolFraction] нинг тескариси: [f] ўринга мос давра пайти ([down] — пастга кетаётган оёқда). Пастга кетаётиб
/// пастда — пастки тўхташ боши; тепага кетаётиб тепада — тепадаги тўхташ боши.
double avaPatrolSecondsFor(double f, {required bool down}) {
  final leg = _secs(kAvaPatrolLeg);
  final pause = _secs(kAvaPatrolPause);
  final v = f.clamp(0.0, 1.0);
  if (down) return v >= 1 ? leg : leg * _easeInverse(v);
  return v <= 0 ? 2 * leg + pause : leg + pause + leg * _easeInverse(1 - v);
}

/// Патрул йўли — робот ТЕПА четининг оралиғи (экранда): тепа — қидирув майдончаси пастидан [kAvaPatrolGap] +
/// [kAvaHopHeight] пастда ([searchBottom] ўлчанмаган бўлса — [avaBubbleBand] тепаси); паст — [avaBubbleBand] пасти
/// (пастки меню устида). Ҳар доим [avaBubbleBand] ичида: экран паст (640, катта шрифт, ётқизилган) бўлса йўл қисқаради
/// ёки нолга тенг бўлади (робот пастда туради).
({double top, double bottom}) avaPatrolLane(Size size, EdgeInsets pad, {double? searchBottom}) {
  final band = avaBubbleBand(size, pad);
  final top = searchBottom == null
      ? band.top
      : (searchBottom + kAvaPatrolGap + kAvaHopHeight).clamp(band.top, band.bottom).toDouble();
  return (top: top, bottom: band.bottom);
}

/// Экранга мос салом (эга 2026-12-14, 5-банд): мўралаётган робот босилганда. Белгисиз экран — «Нима ёрдам керак?».
String avaGreetingKey(String? module) => switch (module) {
      AvaBubbleModules.home => 'ava_greet_home',
      AvaBubbleModules.supermarket => 'ava_greet_supermarket',
      AvaBubbleModules.markets => 'ava_greet_markets',
      AvaBubbleModules.taxi => 'ava_greet_taxi',
      AvaBubbleModules.wallet => 'ava_greet_wallet',
      _ => 'ava_greet_default',
    };

/// Хабар босилганда (тест учун алмаштирилади; сукут — [avaRunBubbleMessage]).
typedef AvaBubbleMessageRun = Future<void> Function(
  NavigatorState nav,
  AvaBubbleMessage message,
  Future<void> Function(String groupId)? openGroup,
);

/// Илова устидаги AI пуфакча ([MaterialApp.builder] орқали бир марта уланади; ҳар экранга код ёзилмайди).
/// Кўриниш шартлари — [AvaBubbleController.visible] ва ёпиқ клавиатура.
///
/// Ҳаракат (эга 2026-12-14, пуфакча v2 — аввалги «4 с дан кейин четга» қоидаси ўрнига, ҲАММА экранда бир хил):
/// * робот ўз жойида (чап/ўнг ва баландлик эсда) кўриниб туради; ҳар 7 с да кичик сакраш + тик ўқ атрофида битта
///   тўлиқ айланиш (орқаси қараганда — юзсиз дубулға орқаси); ўзича МЎРАЛАМАЙДИ (эга 2026-12-14: «3 сакрашдан кейин
///   мўралаш» бекор);
/// * остида ер сояси ([AvaRobotGroundShadow], эга 2026-12-14: «Роботни сузиб юрганга ўхшатсин») — роботдан пастда,
///   оралиқ билан; робот кўтарилганда (тебраниш, сакраш, кулги) кичраяди ва очаради; мўралаганда — йўқ;
/// * фақат фойдаланувчи экранни айлантирса — дарҳол экран четига ўтиб МЎРАЛАЙДИ (мазмунни ёпмайди): 45° қия, 75 %
///   кўринади, иккита қўли четни ушлаган; айлантириш давом этса — мўралаб туради, гап йўқ (кўрсатилаётгани навбатга
///   қайтади);
/// * айлантириш тўхтагач [kAvaPeekReturnDelay] (≈2 с) — ўзи аввалги жойига сакраб чиқади, кулади ва кўзини қисади
///   ([kAvaLaughDuration]), САЛОМСИЗ; кейин сакраш даври ва навбатдаги хабарлар одатдагидек давом этади;
/// * мўралаётганига тегилса — хурсанд, битта сакраб жойига қайтади (0,25 с), кулади ва кўзини қисади (эга
///   2026-12-14, #2), кейин экранга мос салом айтади; ташқаридагига тегилса — мини-варақа ([openAvaBubbleAssistant]);
/// * ташқарида тинч турганда (сакраш, суриш, мўралаш, кулги пайтида эмас) — енгил тебранади (эга 2026-12-14, #3;
///   [avaSway]); гап кўриниб турганда ҳам;
/// * илова очилганда (совуқ ёки фонда ≥ 30 дақ дан кейин) — ҳақиқий маълумотдан хабарлар ([AvaBubbleMessageSources]),
///   ҳар сакрашда биттадан (гап 6 с), кейин одатдаги қоида;
/// * бармоқ билан сурилади (жойи эсда), узоқ босилса — «Бугунга яшириш» / «Ўчириш»; тепа 120 px ва пастки 150 px
///   ёпилмайди;
/// * ФАҚАТ бош экранда (эга 2026-12-18, патрул): жорий чети бўйлаб қидирув майдончаси остидан пастки меню устигача ва
///   қайтиб, тўхтовсиз секин юради ([avaPatrolLane], [avaPatrolFraction]: бир томонга 20 с, учларида 2 с). Сакраш,
///   тебраниш, ер сояси, мўралаш, босиш ва гаплар — аввалгидек. Гап кўринганда, тур, варақа/чат очиқ, бошқа таб ёки
///   устида бошқа экран, илова фонда — жойида туради (бошқа экранларда ҳам шу жойда, юрмайди), кейин ШУ жойидан давом
///   этади; айлантирилса — мўралайди, қайтгач шу жойидан давом этади; сурилса — қўйилган жойидан.
/// Тизимда «анимацияни камайтириш» ёқиқ — сакраш/айланиш, тебраниш, кулги ва патрул йўқ (мўралаш ва ўзи қайтиш —
/// анимациясиз, кулгисиз). Илова фонда, тикер ўчиқ ёки пуфакча кўринмаса — ҳамма анимация ва вақт ҳисоби тўхтайди
/// (мўралаётган бўлса — қайтгач яна [kAvaPeekReturnDelay]).
///
/// Тезкорлик (аудит P1): пуфакча ўз қатламида ([RepaintBoundary]); сакраш — Transform (жой ўзгармайди), шунинг учун
/// сакраш, айланиш ва қиялик фақат шу қатламни қайта чизади; тебраниш ва кулги — роботнинг ва ер соясининг ўз
/// қатламларида (виджетлар қайта қурилмайди, пуфакча қатлами, overlay ва остидаги экран қайта чизилмайди). Патрул —
/// қатлам ташқарисидаги Transform: ҳар кадрда фақат қатлам жойи сурилади (пуфакча виджетлари қайта қурилмайди ва
/// қайта чизилмайди, бош экран қайта қурилмайди).
class AvaBubbleOverlay extends StatefulWidget {
  const AvaBubbleOverlay({
    super.key,
    required this.child,
    required this.navigator,
    this.controller,
    this.open,
    this.messages,
    this.onMessage,
    this.hopEvery = const Duration(seconds: 7),
    this.reopenAfter = kAvaReopenAfter,
    this.animateRobot = true,
    this.now,
    this.onEvent,
    this.openNews,
  });

  /// Тест учун: саломдаги [Кўриш] — туман янгиликлари (сукут — [openAvaDigestScreen] `scrollToNews`, робот
  /// варағидаги «Ҳудудингиздаги янгиликлар» билан бир хил).
  final Future<void> Function(NavigatorState nav)? openNews;

  final Widget child;

  /// Илдиз навигатор (варақа ва чат шу орқали очилади).
  final NavigatorState? Function() navigator;
  final AvaBubbleController? controller;

  /// Тест учун (сукут — [openAvaBubbleAssistant]). Босилган пайтдаги экран ҳолатини ([AvaBubbleTarget]) overlay ўзи
  /// узатади — тест фақат очувчини алмаштиради, узатиш қатори текширувдан четда қолмайди (review bubble-nav-2).
  final AvaBubbleAssistantOpen? open;

  /// Хабарлар юкловчиси (сукут — [AvaBubbleMessageSources.production]).
  final AvaBubbleMessagesLoader? messages;

  /// Хабар босилганда (сукут — [avaRunBubbleMessage]).
  final AvaBubbleMessageRun? onMessage;
  final Duration hopEvery;
  final Duration reopenAfter;
  final bool animateRobot;

  /// Тест учун соат (фонда турган вақт).
  final DateTime Function()? now;

  /// Тест ва кузатув учун ҳодисалар: `cycle`, `hop`, `peek`, `out` (мўралаётганига тегилди), `return` (айлантириш
  /// тўхтагач ўзи чиқди), `balloon:<id>`, `greeting:<key>`, `balloon_end`, `action:<id>`, `app_open`, `messages:<n>`,
  /// `pause`, `patrol` (бош экран патрули юра бошлади ёки давом этди), `patrol_stop` (жойида тўхтади).
  final ValueChanged<String>? onEvent;

  @override
  State<AvaBubbleOverlay> createState() => _AvaBubbleOverlayState();
}

enum _Pose { out, peek }

/// Гап: маълумот хабари ([message]), экранга мос салом ([greetingKey]) ёки совуқ очилиш саломи ([hello]).
class _Balloon {
  const _Balloon.message(AvaBubbleMessage this.message)
      : greetingKey = null,
        hello = null;
  const _Balloon.greeting(String this.greetingKey)
      : message = null,
        hello = null;
  const _Balloon.hello(AvaHelloRequest this.hello)
      : message = null,
        greetingKey = null;

  final AvaBubbleMessage? message;
  final String? greetingKey;
  final AvaHelloRequest? hello;
}

class _AvaBubbleOverlayState extends State<AvaBubbleOverlay> with TickerProviderStateMixin, WidgetsBindingObserver {
  AvaBubbleController get _c => widget.controller ?? AvaBubbleController.instance;
  DateTime _now() => (widget.now ?? DateTime.now)();

  _Pose _pose = _Pose.out;
  bool _happy = false;

  /// Пуфакча кўринади (контроллер шартлари ва клавиатура ёпиқ).
  bool _shown = false;
  bool _keyboard = false;
  bool _resumed = true;
  bool _tickerOn = true;
  bool _reduceMotion = false;
  bool _wasRunning = false;
  bool _inDeps = false;

  /// Илова очилди (совуқ ёки фонда ≥ [AvaBubbleOverlay.reopenAfter]) — пуфакча кўринганда хабарлар ўқилади.
  bool _appOpenPending = true;
  DateTime? _leftAt;
  int _loadGen = 0;

  /// Сакраш вақти келди, лекин гап кўриниб турибди / сурилмоқда — гап тугагач сакрайди.
  bool _cycleDeferred = false;

  /// Сакрашда айланиш бор (жойига қайтиш сакрашида — йўқ).
  bool _hopSpin = true;
  bool _snapping = false;

  /// Суриш пайтида роботнинг чап-юқори нуқтаси (экранда).
  Offset? _drag;
  Timer? _cycle;
  Timer? _happyTimer;
  Timer? _balloonTimer;
  Timer? _snapTimer;

  /// Мўралаётганда: айлантириш тўхтагандан [kAvaPeekReturnDelay] кейин ўзи қайтиш.
  Timer? _returnTimer;

  /// Фойдаланувчи бармоғи билан айлантирган рўйхат (унинг ўзи айланиши — fling — ҳам айлантириш ҳисобланади; бошқа
  /// рўйхатларнинг ўзича айланиши, масалан карусель — йўқ). Шу рўйхат тўхтагач ([ScrollEndNotification]) — `null`.
  BuildContext? _scrollFrom;
  final _queue = <AvaBubbleMessage>[];
  _Balloon? _balloon;
  ValueListenable<TickerModeData>? _tickerNotifier;

  late final AnimationController _hop;
  late final AnimationController _peek;
  late final AnimationController _fade;

  /// Кулги ва кўз қисиш фазаси (0…1, [kAvaLaughDuration]); роботга узатилади — у тинглайди (фақат робот қатлами).
  late final AnimationController _laugh;
  final _robotKey = GlobalKey();

  /// Роботнинг бош ҳаракати — робот ёзади, ер сояси ўқийди (бир кадрда).
  final _motion = AvaRobotMotion();

  /// Бош экран патрули (эга 2026-12-18): қиймат — давра пайти / [kAvaPatrolCycle]. Тўхтатилса — қиймати сақланади.
  late final AnimationController _patrol;

  /// Патрул роботнинг баландлигини белгилайди (биринчи марта юргандан бери; сурилганда — йўқ, қўйилган жойидан
  /// қайта бошланади). Тўхтаб турганда ҳам — ўша жойида (ҳамма экранда).
  bool _patrolOwns = false;

  /// Йўл тепаси учун қидирув майдончаси пасти — патрул ҳар бошланганда ўлчанади (юриш пайтида йўл ўзгармайди).
  double? _patrolSearch;

  /// Охирги чизилган экран ўлчами ва ҳошиялари (патрул йўли шулардан).
  Size? _size;
  EdgeInsets _padding = EdgeInsets.zero;

  bool get _running => _shown && _resumed && _tickerOn;

  @override
  void initState() {
    super.initState();
    _hop = AnimationController(vsync: this, duration: kAvaHopDuration);
    _peek = AnimationController(vsync: this, duration: kAvaPeekDuration);
    _fade = AnimationController(vsync: this, duration: kAvaBalloonFade);
    _laugh = AnimationController(vsync: this, duration: kAvaLaughDuration);
    _patrol = AnimationController(vsync: this, duration: kAvaPatrolCycle);
    WidgetsBinding.instance.addObserver(this);
    final ls = WidgetsBinding.instance.lifecycleState;
    _resumed = ls == null || ls == AppLifecycleState.resumed;
    _c.addListener(_onController);
    ServiceConfigHolder.revision.addListener(_c.refresh);
    AvaBubbleHello.pending.addListener(_onHello);
    if (!_c.loaded) unawaited(_c.load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final ticker = TickerMode.getValuesNotifier(context);
    if (!identical(ticker, _tickerNotifier)) {
      _tickerNotifier?.removeListener(_onTickerMode);
      _tickerNotifier = ticker..addListener(_onTickerMode);
    }
    _tickerOn = ticker.value.enabled;
    _inDeps = true;
    try {
      _sync();
      _syncPatrol();
    } finally {
      _inDeps = false;
    }
  }

  @override
  void didUpdateWidget(AvaBubbleOverlay old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      (old.controller ?? AvaBubbleController.instance).removeListener(_onController);
      _c.addListener(_onController);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cycle?.cancel();
    _happyTimer?.cancel();
    _balloonTimer?.cancel();
    _snapTimer?.cancel();
    _returnTimer?.cancel();
    _tickerNotifier?.removeListener(_onTickerMode);
    _c.removeListener(_onController);
    ServiceConfigHolder.revision.removeListener(_c.refresh);
    AvaBubbleHello.pending.removeListener(_onHello);
    _hop.dispose();
    _peek.dispose();
    _fade.dispose();
    _laugh.dispose();
    _patrol.dispose();
    _motion.dispose();
    super.dispose();
  }

  void _emit(String e) => widget.onEvent?.call(e);

  /// `setState` — фақат build'дан ташқарида ([didChangeDependencies] дан кейин build барибир келади).
  void _update(VoidCallback fn) {
    if (!mounted) return;
    if (_inDeps) {
      fn();
    } else {
      setState(fn);
    }
    // Ҳолат ўзгарди (гап, мўралаш, суриш, ёпишиш, кўриниш) — патрул юради ёки жойида тўхтайди.
    _syncPatrol();
  }

  void _onController() {
    if (!mounted) return;
    _sync();
    _update(() {});
  }

  void _onTickerMode() {
    if (!mounted) return;
    _tickerOn = _tickerNotifier?.value.enabled ?? true;
    _syncRunning();
    _update(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed || !mounted) return;
    if (!resumed) {
      _leftAt = _now();
    } else {
      final left = _leftAt;
      if (left != null && _now().difference(left) >= widget.reopenAfter) _appOpenPending = true;
    }
    _resumed = resumed;
    _emit(resumed ? 'resume' : 'background');
    if (resumed && _appOpenPending && _shown) _appOpen();
    _syncRunning();
    _update(() {});
  }

  void _sync() {
    final shown = _c.visible && !_keyboard;
    if (shown != _shown) {
      _shown = shown;
      if (shown) {
        if (_appOpenPending) _appOpen();
      } else {
        _hideBalloon(requeue: true, animate: false);
        _drag = null;
      }
    }
    _syncRunning();
  }

  void _syncRunning() {
    final r = _running;
    if (r == _wasRunning) {
      _syncPatrol();
      return;
    }
    _wasRunning = r;
    if (r) {
      _scheduleCycle();
      // Мўралаб турган эди — қайтгач яна [kAvaPeekReturnDelay] дан кейин ўзи чиқади.
      _scheduleReturn();
      _syncPatrol();
      return;
    }
    _syncPatrol();
    // Фон / яширин / тикер ўчиқ: вақт ҳисоби ва ҳаракат тўхтайди; кўрсатилаётган хабар навбатга қайтади.
    _cycle?.cancel();
    _returnTimer?.cancel();
    _cycleDeferred = false;
    if (_hop.isAnimating) _hop.stop();
    _hop.value = 0;
    if (_peek.isAnimating) _peek.value = _pose == _Pose.peek ? 1 : 0;
    _stopLaugh();
    _hideBalloon(requeue: true, animate: false);
    _emit('pause');
  }

  /// Кулги узилди (фон, суриш, мўралашга кетди): салом ҳам йўқ (кулги тугамади), юз — одатдагидек.
  void _stopLaugh() {
    if (_laugh.isAnimating) _laugh.stop();
    _laugh.value = 0;
  }

  /// Илова очилди: робот ташқарида, хабарлар (бир марта) ўқилади. Ҳар манба хатоси — фақат логда.
  void _appOpen() {
    _appOpenPending = false;
    _emit('app_open');
    if (_pose == _Pose.peek) {
      _returnTimer?.cancel();
      _pose = _Pose.out;
      _peek.value = 0;
    }
    _hideBalloon(animate: false);
    _queue.clear();
    final gen = ++_loadGen;
    final load = widget.messages ?? AvaBubbleMessageSources.production.load;
    final lang = context.contentLang;
    unawaited(() async {
      var list = const <AvaBubbleMessage>[];
      try {
        list = await load(lang);
      } catch (e) {
        debugPrint('[AvaBubble] MSG_LOAD_FAILED: $e');
      }
      if (!mounted || gen != _loadGen) return;
      _queue
        ..clear()
        ..addAll(list.where((m) => !AvaBubbleSession.acted(m.id)));
      _emit('messages:${_queue.length}');
      // Хабарлар келгунча робот мўралашга ўтган бўлса — ўзи қайтгач, сакраш даврида кўрсатилади.
    }());
  }

  // ─── Сакраш ва мўралаш ─────────────────────────────────────────────────────

  /// Ташқарида — сакраш даври; мўралаётганда — йўқ (гап ҳам, сакраш ҳам йўқ; қайтгач [_comeOut] янгидан бошлайди).
  void _scheduleCycle([Duration? after]) {
    _cycle?.cancel();
    if (!_running || _pose == _Pose.peek) return;
    _cycle = Timer(after ?? widget.hopEvery, _onCycle);
  }

  void _onCycle() {
    if (!mounted || !_running || _pose == _Pose.peek) return;
    if (_drag != null || _balloon != null || _snapping || _hop.isAnimating || _laugh.isAnimating) {
      // Гап кўриниб турганда ёки сурилаётганда сакрамайди — гап тугагач.
      _cycleDeferred = true;
      return;
    }
    _cycleDeferred = false;
    _scheduleCycle();
    _emit('cycle');
    if (_reduceMotion) {
      _afterHop();
      return;
    }
    _emit('hop');
    _hopSpin = true;
    // TickerFuture фақат охиригача бориб тугаса чақирилади (тўхтатилса — йўқ).
    _hop.forward(from: 0).then((_) {
      if (mounted) _hop.value = 0;
      _afterHop();
    });
  }

  /// Сакрашдан кейин — навбатдаги хабар (бўлса; совуқ очилиш саломи — биринчи). Ўзича мўраламайди (эга 2026-12-14:
  /// фақат айлантирилганда).
  void _afterHop() {
    if (!mounted || !_running || _pose != _Pose.out || _drag != null) return;
    if (_tryHello()) return;
    final m = _nextMessage();
    if (m != null) _showBalloon(_Balloon.message(m));
  }

  void _onHello() {
    if (mounted) _tryHello();
  }

  /// Совуқ очилиш саломи ([AvaBubbleHello]) — робот кўринган, ташқарида ва гапсиз бўлса ҳозир; акс ҳолда кейинги
  /// бўш пайтда (сакрашдан кейин, гап тугагач). `true` — кўрсатилди.
  bool _tryHello() {
    if (AvaBubbleHello.pending.value == null) return false;
    if (!_shown || !_running || _pose != _Pose.out || _drag != null || _balloon != null) return false;
    final r = AvaBubbleHello.take(_now());
    if (r == null) return false;
    _showBalloon(_Balloon.hello(r));
    return true;
  }

  AvaBubbleMessage? _nextMessage() {
    while (_queue.isNotEmpty) {
      final m = _queue.removeAt(0);
      if (!AvaBubbleSession.acted(m.id)) return m;
    }
    return null;
  }

  /// Айлантириш ҳодисаси (пуфакча остидаги ҳар қандай рўйхат). Фақат фойдаланувчи бармоғи билан айлантириш
  /// мўралатади; шу рўйхатнинг бармоқ қўйиб юборилгандан кейинги ўзи айланиши (fling) ва тўхташи — айлантириш давом
  /// этмоқда (кутиш қайтадан). Бошқа рўйхатларнинг ўзича айланиши (карусель ва ҳ.к.) — эътиборсиз.
  void _onScroll(ScrollNotification n) {
    if (!_shown || _drag != null) return;
    // Эга 2026-12-14: фақат тепага/пастга айлантириш — ёнга (карусель ва ҳ.к.) ҳисобга олинмайди.
    if (n.metrics.axis != Axis.vertical) return;
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _scrollFrom = n.context;
      _onUserScroll();
      return;
    }
    final from = _scrollFrom;
    if (from == null || !identical(n.context, from)) return;
    if (n is ScrollEndNotification) _scrollFrom = null;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) _scheduleReturn();
  }

  /// Фойдаланувчи экранни айлантирмоқда: ташқарида — дарҳол мўралашга; мўралаётган бўлса — мўралаб туради (гап
  /// йўқ). Ҳар икки ҳолда ўзи қайтиш кутиши ([kAvaPeekReturnDelay]) янгидан бошланади.
  void _onUserScroll() {
    if (_pose != _Pose.peek) _goPeek('scroll');
    _scheduleReturn();
  }

  /// Мўралаётганда — [kAvaPeekReturnDelay] дан кейин ўзи қайтиш (аввалги кутиш бекор).
  void _scheduleReturn() {
    _returnTimer?.cancel();
    if (!_running || _pose != _Pose.peek) return;
    _returnTimer = Timer(kAvaPeekReturnDelay, () {
      if (!mounted || !_running || _pose != _Pose.peek || _drag != null) return;
      debugPrint('[AvaBubble] out reason=scroll_idle');
      _comeOut(greet: false);
    });
  }

  /// Пуфакчага тегилди (ёки робот ўзи қайтди) — кейинги сакраш [AvaBubbleOverlay.hopEvery] дан кейин.
  void _interaction() {
    _cycleDeferred = false;
    _scheduleCycle();
  }

  void _goPeek(String reason) {
    if (_pose == _Pose.peek || !_shown) return;
    _cycle?.cancel();
    _cycleDeferred = false;
    _hideBalloon(requeue: true, animate: false);
    if (_hop.isAnimating) _hop.stop();
    _hop.value = 0;
    _stopLaugh();
    // Ўзи қайтаётганда (сакраб чиқаётганда) айлантирилса — хурсанд юз ҳам йўқ, тоза мўралашга.
    _happyTimer?.cancel();
    _update(() {
      _pose = _Pose.peek;
      _happy = false;
    });
    debugPrint('[AvaBubble] peek reason=$reason');
    _emit('peek');
    if (_reduceMotion || !_running) {
      _peek.value = 1;
    } else {
      _peek.animateTo(1, curve: Curves.easeInOut);
    }
  }

  /// Мўралашдан экранга қайтиш: хурсанд, битта сакраб аввалги жойига ([kAvaPeekDuration]), кулади ва кўзини қисади
  /// ([kAvaLaughDuration] — [avaLaughFace]).
  /// * [greet] — мўралаётган робот БОСИЛДИ (эга 2026-12-14, #2): кулгидан кейин экранга мос салом;
  /// * акс ҳолда — айлантириш тўхтагач ўзи қайтди (эга 2026-12-14: «экранга сакраб чиқсин»): САЛОМСИЗ.
  /// Кулги узилса (суриш, айлантириш, фон) — салом йўқ. Айлантиришда узилган гап навбатда — кейинги сакрашда.
  void _comeOut({required bool greet}) {
    _returnTimer?.cancel();
    _scrollFrom = null;
    _hideBalloon(requeue: true, animate: false);
    _happyTimer?.cancel();
    _update(() {
      _pose = _Pose.out;
      // Анимация камайтирилганда ўзи қайтиш — кулгисиз ва хурсанд юзсиз.
      _happy = greet || !_reduceMotion;
    });
    // Сакраш даври — ташқарида (мўралаётганда таймер йўқ), шунинг учун ҳолат ўзгаргандан кейин.
    _interaction();
    _emit(greet ? 'out' : 'return');
    void hello() {
      if (!mounted || !_running || _pose != _Pose.out) return;
      _showBalloon(_Balloon.greeting(avaGreetingKey(_c.scopedModule)));
      _scheduleCycle();
    }

    if (_reduceMotion) {
      // Анимациясиз: жойига дарҳол. Босилганда — хурсанд юз (қимирламайди) ва салом дарҳол (аввалгидек).
      _peek.value = 0;
      if (!greet) return;
      _happyTimer = Timer(const Duration(milliseconds: 1200), () => _update(() => _happy = false));
      hello();
      return;
    }
    // Кулги узилса ҳам хурсанд юз узоқ қолмасин.
    _happyTimer = Timer(kAvaLaughDuration + const Duration(milliseconds: 100), () => _update(() => _happy = false));
    _hopSpin = false;
    _hop.value = 0;
    _hop.animateTo(1, duration: kAvaPeekDuration).then((_) {
      if (mounted) _hop.value = 0;
    });
    _peek.animateBack(0, duration: kAvaPeekDuration, curve: Curves.easeOut);
    // TickerFuture фақат охиригача бориб тугаса чақирилади (узилса — салом йўқ).
    _laugh.forward(from: 0).then((_) {
      if (!mounted) return;
      _laugh.value = 0;
      _update(() => _happy = false);
      if (greet) hello();
    });
  }

  // ─── Бош экран патрули (эга 2026-12-18) ───────────────────────────────────

  /// Патрул шу пайт юриши керакми: бош экран («Бош» таби) юқорида ва кўриниб турибди, пуфакча кўринади, илова олдинги
  /// планда, «анимацияни камайтириш» ўчиқ, робот ташқарида (мўраламаяпти), сурилмаяпти, ёпишмаяпти ва гап йўқ.
  bool get _patrolMoving =>
      _size != null &&
      _running &&
      !_reduceMotion &&
      _pose == _Pose.out &&
      _drag == null &&
      _balloon == null &&
      !_snapping &&
      _c.patrolHere;

  ({double top, double bottom}) _lane() => avaPatrolLane(_size!, _padding, searchBottom: _patrolSearch);

  double get _patrolSeconds => _patrol.value * _secs(kAvaPatrolCycle);

  /// Патрулдаги робот тепаси (экранда) — давра пайтидан.
  double _patrolTop() {
    final lane = _lane();
    return lane.top + avaPatrolFraction(_patrolSeconds) * (lane.bottom - lane.top);
  }

  /// Робот тепаси (тинч ҳолатда, суришсиз): патрул белгилаган жой ёки сақланган жой.
  double _restTop() => _patrolOwns && _size != null
      ? _patrolTop()
      : avaBubbleRestRect(_size ?? Size.zero, _padding, right: _c.onRight, dy: _c.dy).top;

  /// [top] ни сақланган жой шаклига ([AvaBubbleController.dy] — [avaBubbleBand] ичидаги ўрни) айлантиради.
  double _dyFor(double top) {
    final band = avaBubbleBand(_size!, _padding);
    final span = band.bottom - band.top;
    return span <= 0 ? 1.0 : ((top - band.top) / span).clamp(0.0, 1.0);
  }

  /// Патрулни ҳолатга мослайди: юриши керак бўлса — ўша жойидан давом этади (биринчи марта ёки сурилгандан кейин —
  /// роботнинг ҳозирги жойидан; йўлдан ташқарида бўлса — йўлга силлиқ ёпишиб, кейин); тўхташи керак бўлса — жойида
  /// тўхтайди ва жойи контроллерга ёзилади (фақат хотирада: бошқа экранларда ва турда ҳам шу жойда).
  void _syncPatrol() {
    if (!mounted) return;
    final move = _patrolMoving;
    if (move == _patrol.isAnimating) return;
    if (!move) {
      _patrol.stop();
      if (_patrolOwns && _size != null) _c.setPatrolDy(_dyFor(_patrolTop()));
      _emit('patrol_stop');
      return;
    }
    // Робот ҳозир турган жой (йўл ўзгаришидан олдин).
    final y = _restTop();
    final oldSearch = _patrolSearch;
    _patrolSearch = _c.patrolTop() ?? _patrolSearch;
    final lane = _lane();
    final span = lane.bottom - lane.top;
    final at = y.clamp(lane.top, lane.bottom).toDouble();
    // Йўналиш сақланади (сурилгандан кейин ҳам); биринчи марта — давра боши, пастга.
    final down = avaPatrolGoingDown(_patrolSeconds);
    final keep = _patrolOwns && oldSearch == _patrolSearch;
    if (!keep) {
      final f = span <= 0 ? 1.0 : (at - lane.top) / span;
      _patrol.value = avaPatrolSecondsFor(f, down: down) / _secs(kAvaPatrolCycle);
    }
    _patrolOwns = true;
    if ((at - y).abs() > 0.5) {
      // Йўлдан ташқарида (масалан, бошқа экранда тепага сурилган) — аввал йўлга силлиқ ёпишади ([kAvaSnapDuration]).
      // Ёпишиш белгиси контроллер хабаридан олдин — қайта кирган [_syncPatrol] юрмасин.
      _snapTimer?.cancel();
      _snapping = true;
      _c.setPatrolDy(_dyFor(at));
      _update(() {});
      _snapTimer = Timer(kAvaSnapDuration + const Duration(milliseconds: 20), () => _update(() => _snapping = false));
      return;
    }
    _patrol.repeat();
    _emit('patrol');
  }

  /// Патрул силжиши: қатлам жойи ([base] — сақланган жой) устига, ҳар кадрда фақат шу Transform ўзгаради.
  double _patrolShift(double base) => _patrolOwns && _drag == null && _size != null ? _patrolTop() - base : 0;

  // ─── Гап ───────────────────────────────────────────────────────────────────

  void _showBalloon(_Balloon b) {
    _balloonTimer?.cancel();
    _update(() => _balloon = b);
    final m = b.message;
    if (m != null) debugPrint('[AvaBubble] message shown kind=${m.kind.name}');
    final h = b.hello;
    if (h != null) debugPrint('[AvaBubble] hello shown key=${avaHelloKey(h.at)} news=${h.news > 0}');
    _emit(m != null ? 'balloon:${m.id}' : (h != null ? 'hello:${avaHelloKey(h.at)}' : 'greeting:${b.greetingKey}'));
    if (_reduceMotion) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
    // Тугмали салом (савол + 2 тугма) — ўқиб, танлашга улгуриш учун узоқроқ.
    _balloonTimer = Timer(h != null && avaHelloHasActions(h) ? kAvaHelloActionsShow : kAvaBalloonShow, _hideBalloon);
  }

  /// Саломдаги [Кўриш]: туман янгиликлари (дайжест экрани, янгиликлар бўлимига айлантирилган).
  Future<void> _onHelloNews() async {
    _interaction();
    _hideBalloon(animate: false);
    final nav = widget.navigator();
    if (nav == null) return;
    _emit('hello_news');
    try {
      await (widget.openNews ?? (n) => openAvaDigestScreen(n.context, scrollToNews: true))(nav);
    } catch (e) {
      debugPrint('[AvaBubble] HELLO_NEWS_FAILED: $e');
    }
  }

  /// Саломдаги [Бошқа ёрдам]: робот варағи (салом босилгандагидек).
  Future<void> _onHelloHelp() async {
    _interaction();
    _hideBalloon(animate: false);
    _emit('hello_help');
    await _open();
  }

  /// [requeue] — кўрсатилиши узилди (яширилди, фон, айлантириш): хабар навбат бошига қайтади.
  void _hideBalloon({bool requeue = false, bool animate = true}) {
    _balloonTimer?.cancel();
    final b = _balloon;
    if (b == null) return;
    final m = b.message;
    if (requeue && m != null && !AvaBubbleSession.acted(m.id)) _queue.insert(0, m);
    void done() {
      if (!mounted || !identical(_balloon, b)) return;
      _update(() => _balloon = null);
      _emit('balloon_end');
      if (_cycleDeferred) _scheduleCycle(const Duration(milliseconds: 400));
    }

    if (!animate || _reduceMotion || !_running) {
      _fade.value = 0;
      done();
    } else {
      _fade.reverse().then((_) => done());
    }
  }

  Future<void> _onBalloonTap() async {
    final b = _balloon;
    if (b == null) return;
    _interaction();
    _hideBalloon(animate: false);
    final m = b.message;
    if (m == null) {
      // Салом — «Нима ёрдам керак?»: мини-варақа.
      await _open();
      return;
    }
    AvaBubbleSession.markActed(m.id);
    _queue.removeWhere((x) => x.id == m.id);
    unawaited(_runActed(m));
    final nav = widget.navigator();
    if (nav == null) return;
    debugPrint('[AvaBubble] message action kind=${m.kind.name} target=${m.target.name}');
    _emit('action:${m.id}');
    final run = widget.onMessage ?? (n, msg, og) => avaRunBubbleMessage(n, msg, openGroup: og);
    try {
      await run(nav, m, _c.openerFor(AvaBubbleModules.supermarket));
    } catch (e) {
      debugPrint('[AvaBubble] MSG_ACTION_FAILED kind=${m.kind.name}: $e');
    }
  }

  /// Хабар босилди — унинг ўз иши ([AvaBubbleMessage.onActed], масалан кутиш рўйхатидан олиб ташлаш); амал (экран
  /// очиш) дан мустақил, навигатор бўлмаса ҳам. Хато — фақат логда.
  Future<void> _runActed(AvaBubbleMessage m) async {
    final f = m.onActed;
    if (f == null) return;
    try {
      await f();
    } catch (e) {
      debugPrint('[AvaBubble] MSG_ACTED_FAILED kind=${m.kind.name}: $e');
    }
  }

  // ─── Босиш, суриш, меню ────────────────────────────────────────────────────

  void _onTap() {
    if (_pose == _Pose.peek) {
      _comeOut(greet: true);
      return;
    }
    _interaction();
    _hideBalloon(animate: false);
    unawaited(_open());
  }

  Future<void> _open() async {
    final nav = widget.navigator();
    if (nav == null) return;
    // Ҳолат ҲОЗИР олинади (варақа очилгач юқори route — варақа).
    final target = _c.target;
    final AvaBubbleAssistantOpen open = widget.open ?? openAvaBubbleAssistant;
    await open(
      nav,
      module: target.module,
      scoped: target.scoped,
      subject: target.subject,
      openGroup: target.openGroup,
    );
  }

  Future<void> _menu() async {
    final nav = widget.navigator();
    final ctx = nav?.overlay?.context;
    if (ctx == null) return;
    _interaction();
    final r = await showModalBottomSheet<String>(
      context: ctx,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(key: const ValueKey('ava_bubble_menu'), mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const ValueKey('ava_bubble_hide_today'),
            leading: const Icon(Icons.visibility_off_outlined),
            title: Text(c.tr('ava_bubble_hide_today')),
            onTap: () => Navigator.pop(c, 'today'),
          ),
          ListTile(
            key: const ValueKey('ava_bubble_turn_off'),
            leading: const Icon(Icons.block),
            title: Text(c.tr('ava_bubble_turn_off')),
            subtitle: Text(c.tr('ava_bubble_off_note')),
            onTap: () => Navigator.pop(c, 'off'),
          ),
        ]),
      ),
    );
    debugPrint('[AvaBubble] menu=${r ?? 'closed'}');
    if (r == 'today') {
      await _c.hideForToday();
    } else if (r == 'off') {
      await _c.setOff(true);
    }
  }

  void _panStart(Offset robotTopLeft) {
    _interaction();
    _cycle?.cancel();
    _returnTimer?.cancel();
    _hideBalloon(requeue: true, animate: false);
    if (_hop.isAnimating) _hop.stop();
    _hop.value = 0;
    _peek.stop();
    _peek.value = 0;
    _stopLaugh();
    _snapTimer?.cancel();
    _update(() {
      _pose = _Pose.out;
      _snapping = false;
      _drag = robotTopLeft;
      // Патрул қўйилган жойидан қайта бошланади (эга 2026-12-18).
      _patrolOwns = false;
    });
  }

  void _panEnd(Size size, ({double top, double bottom}) band) {
    final d = _drag;
    if (d == null) return;
    final toRight = d.dx + kAvaBubbleSize / 2 > size.width / 2;
    final span = band.bottom - band.top;
    final dy = span <= 0 ? 1.0 : ((d.dy - band.top) / span).clamp(0.0, 1.0);
    _update(() {
      _drag = null;
      _snapping = true;
    });
    _snapTimer = Timer(kAvaSnapDuration + const Duration(milliseconds: 20), () => _update(() => _snapping = false));
    debugPrint('[AvaBubble] moved side=${toRight ? 'r' : 'l'} dy=${dy.toStringAsFixed(2)}');
    unawaited(_c.savePosition(right: toRight, dy: dy));
    _interaction();
  }

  // ─── Чизиш ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Кўриниш доим контроллердан (хабарсиз ўзгарган ҳолат ҳам — масалан, кун алмашди); ҳолат фарқ қилса, вақт
    // ҳисоби ва гап кадрдан кейин мослаштирилади.
    final show = _c.visible && !_keyboard;
    if (show != _shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onController();
      });
    }
    return NotificationListener<ScrollNotification>(
      // Фойдаланувчи экранни айлантирса — дарҳол мўралашга (мазмунни ёпмайди); тўхтагач ўзи қайтади ([_onScroll]).
      onNotification: (n) {
        _onScroll(n);
        return false;
      },
      child: Stack(children: [
        Positioned.fill(child: widget.child),
        if (show) ..._bubble(context),
      ]),
    );
  }

  List<Widget> _bubble(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    _size = size;
    _padding = mq.padding;
    final band = avaBubbleBand(size, mq.padding);
    final right = _c.onRight;
    final rest = avaBubbleRestRect(size, mq.padding, right: right, dy: _c.dy);
    final outLeft = rest.left;
    final outTop = rest.top;
    // Патрул ҳолати ўзгарган (биринчи чизиш, экран ўлчами) — кадрдан кейин (бош экран ҳам жойлашиб бўлгач).
    if (_patrolMoving != _patrol.isAnimating) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncPatrol());
    }
    final peekLeft =
        right ? size.width - kAvaPeekVisible * kAvaBubbleSize : -(1 - kAvaPeekVisible) * kAvaBubbleSize;
    final b = _balloon;
    // Гап роботнинг ички томонида, ёнида (мўралаётганда гап йўқ — эга 2026-12-14). Баландлиги — роботникидек.
    return [
      AnimatedBuilder(
        animation: Listenable.merge([_hop, _peek]),
        builder: (context, _) {
          final p = _peek.value;
          final drag = _drag;
          final left = drag?.dx ?? lerpDouble(outLeft, peekLeft, p)!;
          final top = drag?.dy ?? outTop;
          final h = _hop.value;
          final lift = h == 0 ? 0.0 : -kAvaHopHeight * math.sin(math.pi * h);
          final spin = _hopSpin && h > 0 ? 2 * math.pi * Curves.easeInOut.transform(h) : 0.0;
          final tilt = (right ? -1 : 1) * kAvaPeekTilt * p;
          final peeking = _pose == _Pose.peek;
          final hands = peeking ? ((p - 0.6) / 0.4).clamp(0.0, 1.0) : 0.0;
          // Тебраниш (эга 2026-12-14, #3): ташқарида тинч турганда; сакраш/айланиш, суриш, ёпишиш, мўралаш (ва ундан
          // чиқиш), кулги пайтида — йўқ. Фон/яширин/тикер ўчиқ — роботнинг тикери тўхтайди ([AvaRobot.animate]).
          final sway = !_reduceMotion &&
              !peeking &&
              p == 0 &&
              drag == null &&
              !_snapping &&
              !_hop.isAnimating &&
              !_laugh.isAnimating;
          // Экран чети қутича ичида (қўллар шу ерда четни ушлайди).
          final boxLeft = left - _pad;
          final edgeX = right ? size.width - boxLeft : -boxLeft;
          final mood = _happy ? AvaRobotMood.happy : AvaRobotMood.idle;
          Widget robot = AvaRobot(
            // Айланиш белгиси қўшилиб-олинганда ҳам робот ҳолати (тикер, тебраниш амплитудаси) сақланади — тебраниш
            // сакраш бошида сакраб эмас, силлиқ тўхтайди.
            key: _robotKey,
            size: kAvaBubbleSize,
            mood: mood,
            animate: widget.animateRobot && _running,
            // Бош — шар (эга 2026-12-17): айланиш виджетни қисмайди (силуэт доира), робот ўзи чизади — юз шар сиртида
            // сурилади, ортга ўтганда йўқолади (кўзгудагидек тескари чизилмайди), қулоқлар шар атрофида айланади.
            yaw: spin,
            sway: sway,
            laugh: _laugh,
            motion: _motion,
            // Дубулға ортидаги соя ўрнига — ер сояси (пастда).
            dropShadow: false,
          );
          if (spin != 0) {
            // Айланиш пайти белгиси (тестлар ва кузатув учун); ўлчам ва жой ўзгармайди.
            robot = KeyedSubtree(key: const ValueKey('ava_bubble_spin'), child: robot);
          }
          final bubble = Semantics(
            button: true,
            label: context.tr('ava_bubble_title'),
            child: GestureDetector(
              key: ValueKey(peeking ? 'ava_bubble_peek' : 'ava_bubble_open'),
              behavior: HitTestBehavior.opaque,
              onTap: _onTap,
              onLongPress: () => unawaited(_menu()),
              // Патрулда — роботнинг ҳозир кўринаётган жойидан.
              onPanStart: (_) => _panStart(Offset(left, top + _patrolShift(top))),
              onPanUpdate: (d) => _update(() => _drag = (_drag ?? Offset(left, top)) + d.delta),
              onPanEnd: (_) => _panEnd(size, band),
              onPanCancel: () => _panEnd(size, band),
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned(
                  left: _pad,
                  top: _pad,
                  child: SizedBox.square(
                    key: const ValueKey('ava_bubble_robot'),
                    dimension: kAvaBubbleSize,
                    child: Transform.rotate(key: const ValueKey('ava_bubble_tilt'), angle: tilt, child: robot),
                  ),
                ),
                if (hands > 0) ...[
                  // Қўллар бошнинг тепаси ва пастида (юзни ёпмайди): чет ёнида бош ≈ ±25 px (72 px да; ўлчам билан
                  // бирга катталашади).
                  for (final (key, y) in [
                    ('ava_bubble_hand_top', _pad + kAvaBubbleSize / 2 - 26 * _k - _hand),
                    ('ava_bubble_hand_bottom', _pad + kAvaBubbleSize / 2 + 24 * _k),
                  ])
                    Positioned(
                      key: ValueKey(key),
                      left: right ? edgeX - _hand + 5 : edgeX - 5,
                      top: y,
                      child: Opacity(opacity: hands, child: AvaRobotHand(fromRight: right, size: _hand)),
                    ),
                ],
              ]),
            ),
          );
          // Ер сояси (эга 2026-12-14: «сузиб юргандек»): сакраш, айланиш ва қияликдан ташқарида — ерда қолади, робот
          // кўтарилганда кичраяди ва очаради; мўралаганда (ва мўралашга ўтиш/қайтишда) — сўнади. Ўз қатламида.
          final shadow = Positioned.fromRect(
            rect: AvaRobotGroundShadow.rectFor(kAvaBubbleSize).shift(const Offset(_pad, _pad)),
            child: AvaRobotGroundShadow(
              key: const ValueKey('ava_bubble_shadow'),
              robotSize: kAvaBubbleSize,
              motion: _motion,
              mood: mood,
              laugh: _laugh,
              elevation: -lift,
              fade: 1 - p,
            ),
          );
          // Пуфакча ўз қатламида (аудит P1): сакраш — Transform (жой ва ўлчам ўзгармайди → overlay қайта жойланмайди
          // ва қайта чизилмайди). Қатлам тепада сакраш баландлигича катта (сакраганда ҳам ҳамма жойи босилади); бўш
          // жойи босилмайди — остидаги экранга ўтади. Ер сояси қатлам остидан бироз чиқади (кесилмайди, босилмайди).
          return AnimatedPositioned(
            key: const ValueKey('ava_bubble'),
            duration: _snapping ? kAvaSnapDuration : Duration.zero,
            curve: Curves.easeOutCubic,
            left: boxLeft,
            top: top - _pad - kAvaHopHeight,
            width: _box,
            height: _box + kAvaHopHeight,
            // Бош экран патрули (эга 2026-12-18): қатлам ташқарисидаги силжиш — ҳар кадрда фақат шу Transform
            // қайта қурилади (қатлам ичи [child] сифатида сақланади, қайта чизилмайди).
            child: AnimatedBuilder(
              animation: _patrol,
              builder: (context, layer) => Transform.translate(
                key: const ValueKey('ava_bubble_patrol'),
                offset: Offset(0, _patrolShift(top)),
                child: layer,
              ),
              child: RepaintBoundary(
                key: const ValueKey('ava_bubble_layer'),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox.square(
                    dimension: _box,
                    child: Stack(clipBehavior: Clip.none, children: [
                      shadow,
                      Positioned.fill(child: Transform.translate(offset: Offset(0, lift), child: bubble)),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      if (b != null && _drag == null)
        Builder(builder: (context) {
          final hello = b.hello;
          final ask = hello != null && avaHelloHasActions(hello);
          final rest = _restTop();
          // Тугмали салом баланд: робот экраннинг пастки ярмида бўлса — гап роботнинг пастки четига тенглашиб юқорига
          // ўсади (пастки меню ва экран четидан чиқиб кетмайди, катта шрифтда ҳам).
          final up = ask && rest + kAvaBubbleSize / 2 > size.height / 2;
          return Positioned(
            key: const ValueKey('ava_bubble_balloon_slot'),
            // Патрулда гап пайтида робот жойида туради — гап ўша жойда.
            top: up ? null : rest + 6,
            bottom: up ? size.height - (rest + kAvaBubbleSize) : null,
            left: right ? null : outLeft + kAvaBubbleSize + 6,
            right: right ? size.width - outLeft + 6 : null,
            child: FadeTransition(
              opacity: _fade,
              child: AvaBubbleBalloon(
                text: b.message?.text(context) ??
                    (hello != null ? avaHelloText(context.tr, hello).title : context.tr(b.greetingKey!)),
                // Совуқ очилиш саломи: янгилик бор — савол + [Кўриш] [Бошқа ёрдам] (батч 153 7-банд); йўқ — 2-қатор
                // «Бугун нима арзон…» (амал ёзуви ўрнида).
                body: ask ? avaHelloText(context.tr, hello).line2 : null,
                buttons: ask
                    ? [
                        AvaBalloonButton(
                          key: const ValueKey('ava_hello_view'),
                          label: context.tr('ava_hello_view'),
                          primary: true,
                          onTap: () => unawaited(_onHelloNews()),
                        ),
                        AvaBalloonButton(
                          key: const ValueKey('ava_hello_help'),
                          label: context.tr('ava_hello_help'),
                          onTap: () => unawaited(_onHelloHelp()),
                        ),
                      ]
                    : const [],
                tailAtBottom: up,
                action: b.message != null
                    ? context.tr('ava_msg_view')
                    : (hello != null && !ask ? avaHelloText(context.tr, hello).line2 : null),
                maxLines: hello != null ? 3 : 2,
                onTap: () => unawaited(_onBalloonTap()),
                tailOnRight: right,
                maxWidth: math.min(
                  kAvaBalloonMaxWidth,
                  (right ? outLeft - 6 : size.width - outLeft - kAvaBubbleSize - 6) - 16 - 7,
                ),
              ),
            ),
          );
        }),
    ];
  }
}
