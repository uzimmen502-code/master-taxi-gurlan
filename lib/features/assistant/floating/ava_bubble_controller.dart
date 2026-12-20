import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/navigation/app_route_observer.dart' show isOverlayRoute;
import '../../../core/service_config_holder.dart';

/// Модул ID: админ «Ҳудудлар ва хизматлар»да туман бўйича ёқилади (42-банд: OFF → пилот туман → ҳамма).
/// Созлама йўқ — ЎЧИҚ (`kModulesOpenWhenUnset`да йўқ).
const kAvaBubbleModuleId = 'ai_bubble';

/// Пуфакча экранга мос саволлар учун экран тури ([AvaBubbleScope.module]).
abstract final class AvaBubbleModules {
  static const home = 'home';
  static const supermarket = 'supermarket';
  static const markets = 'markets';
  static const taxi = 'taxi';
  static const wallet = 'wallet';

  // Бўлим йўриқномаси (эга 2026-12-20, G2) — «Бу экран ҳақида» учун экран турлари; саволлар/салом — сукут.
  static const gold = 'gold';
  static const realty = 'realty';
  static const wholesale = 'wholesale';
  static const china = 'china';
  static const factories = 'factories';
  static const mixed = 'mixed';
  static const services = 'services';
  static const ads = 'ads';
  static const vacancies = 'vacancies';
  static const tutors = 'tutors';
  static const restaurants = 'restaurants';
  static const localTaxi = 'local_taxi';
  static const marshrut = 'marshrut';
  static const yukLocal = 'yuk_local';
  static const yukIntercity = 'yuk_intercity';
  static const insurance = 'insurance';
  static const adCenter = 'ad_center';
  static const allServices = 'all_services';
  static const ev = 'ev';
  static const businessMap = 'business_map';
  static const relatives = 'relatives';
  static const avagram = 'avagram';
}

/// Илдиз навигатор route'лари стеки — [AvaBubbleController] учун ([MaterialApp.navigatorObservers]).
class AvaBubbleRouteTracker extends NavigatorObserver {
  AvaBubbleRouteTracker(this._onChange);

  final VoidCallback _onChange;
  final List<Route<dynamic>> stack = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    stack.add(route);
    _onChange();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    stack.remove(route);
    _onChange();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    stack.remove(route);
    _onChange();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : stack.indexOf(oldRoute);
    if (newRoute != null) {
      if (i >= 0) {
        stack[i] = newRoute;
      } else {
        stack.add(newRoute);
      }
    } else if (i >= 0) {
      stack.removeAt(i);
    }
    _onChange();
  }
}

/// Пуфакча босилган пайтдаги экран ҳолати ([AvaBubbleController.target]) — мини-варақага узатилади:
/// * [module] — саволлар тури (белгисиз экранда сукут [AvaBubbleModules.home]);
/// * [scoped] — тур экран белгисидан келдими (белгисиз экран — `false`: нарх воситалари фақат белгили экранда);
/// * [subject] — экран мавзуси (Супермаркет гуруҳи id);
/// * [openGroup] — Супермаркет гуруҳини МАВЖУД Супермаркет ҳолатида (ўша контроллер ва сават) очувчи; `null` —
///   стекда Супермаркет йўқ (умумий йўл — янги Супермаркет).
typedef AvaBubbleTarget = ({String module, bool scoped, String? subject, Future<void> Function(String id)? openGroup});

/// Экраннинг пуфакчага белгиси ([AvaBubbleScope]): шу route'да яшириш ва/ёки экран тури.
class _ScopeEntry {
  _ScopeEntry({
    required this.route,
    required this.module,
    required this.hidden,
    required this.root,
    this.subject,
    this.openSubject,
    this.patrol = false,
    this.patrolTop,
  });

  final Route<dynamic> route;
  final String? module;
  final String? subject;
  final Future<void> Function(String id)? openSubject;
  final bool hidden;
  final bool root;

  /// Бош экран патрули (эга 2026-12-18) — [AvaBubbleScope.patrol].
  final bool patrol;
  final double? Function()? patrolTop;

  /// Тикер ёқиқ (кўринаётган таб). Бош саҳифадаги яширин таб (AVAGram) — `false`: таъсир қилмайди.
  bool active = true;
}

/// Пуфакча ҳолати (эга 2026-12-13, канвас BubbleDock):
/// * ҳамма экранда юради, лекин фақат бош саҳифа илдизда бўлганда (онбординг, кириш — йўқ);
/// * устида варақа/диалог бўлса, клавиатура очиқ бўлса ёки экран ўзи сўраса ([AvaBubbleScope.hidden]) — яширинади;
/// * «Бугунга яшириш» — эртагача, «Ўчириш» — Профилдан қайта ёқилгунча (фақат қурилмада, серверга ёзилмайди);
/// * жойи (чап/ўнг ва баландлик) эсда қолади.
/// Кўриниб турганда серверга мурожаат ЙЎҚ — фақат босилганда.
class AvaBubbleController extends ChangeNotifier {
  AvaBubbleController({DateTime Function()? now, bool Function()? moduleOn})
      : _now = now ?? DateTime.now,
        _moduleOn = moduleOn ?? (() => ServiceConfigHolder.isVisible(kAvaBubbleModuleId));

  /// Илованинг ягона нусхаси ([MaterialApp.builder] ва экран белгилари шуни ишлатади).
  static final AvaBubbleController instance = AvaBubbleController();

  static const kPrefOff = 'ava_bubble_off';
  static const kPrefHiddenDay = 'ava_bubble_hidden_day';
  static const kPrefSide = 'ava_bubble_side';
  static const kPrefDy = 'ava_bubble_dy';

  final DateTime Function() _now;
  final bool Function() _moduleOn;

  late final AvaBubbleRouteTracker tracker = AvaBubbleRouteTracker(_changed);
  final List<_ScopeEntry> _scopes = [];

  bool _loaded = false;
  bool _off = false;
  String _hiddenDay = '';
  bool _right = true;

  /// Рухсат этилган баландлик оралиғидаги ўрни: 0 — тепа, 1 — паст (сукут — пастки меню устида).
  double _dy = 1;

  bool get loaded => _loaded;
  bool get off => _off;
  bool get onRight => _right;
  double get dy => _dy;

  void _changed() {
    // Экран белгиси (build ичида) ва навигатор (илк route — build ичида) кадр чизилаётганда хабар бериши мумкин:
    // ўшанда пуфакча (ота виджет) шу кадр охирида янгиланади. Бошқа пайт — дарҳол: жим турган экранда кейинги кадр
    // келмаслиги мумкин (масалан, админ модулни ёқди — пуфакча кутиб қолмасин).
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks || phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => notifyListeners());
    } else {
      notifyListeners();
    }
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    _off = p.getBool(kPrefOff) ?? false;
    _hiddenDay = p.getString(kPrefHiddenDay) ?? '';
    _right = (p.getString(kPrefSide) ?? 'r') != 'l';
    _dy = (p.getDouble(kPrefDy) ?? 1).clamp(0.0, 1.0);
    _loaded = true;
    notifyListeners();
  }

  static String _day(DateTime d) => '${d.year}-${d.month}-${d.day}';

  bool get hiddenToday => _hiddenDay.isNotEmpty && _hiddenDay == _day(_now());

  /// Робот шу фойдаланувчида умуман кўринадими (экран/route шартларисиз): модул `ai_bubble` ёқиқ, қурилмада
  /// ўчирилмаган ва бугунга яширилмаган. Тур (эга 2026-12-17) шунга қараб роботли ёки роботсиз кўрсатилади.
  bool get robotEnabled => _loaded && !_off && !hiddenToday && _moduleOn();

  /// Экран тури — энг охирги очилган фаол белги (масалан, Супермаркет); йўқ — [AvaBubbleModules.home].
  String get module => scopedModule ?? AvaBubbleModules.home;

  /// Юқори экраннинг фаол белгисидаги тур; белгисиз экран — `null` (review app-logic-5: [module] ундан сукут
  /// «home» беради — саволлар учун тўғри, лекин нарх воситалари шаҳар такси/сават каби экранларда чиқмасин).
  String? get scopedModule {
    final top = _top;
    if (top == null) return null;
    for (final e in _scopes.reversed) {
      if (identical(e.route, top) && e.active && e.module != null) return e.module!;
    }
    return null;
  }

  /// Экран мавзуси (масалан, Супермаркет гуруҳи id) — энг охирги фаол белгидан; йўқ — `null`.
  String? get subject {
    final top = _top;
    if (top == null) return null;
    for (final e in _scopes.reversed) {
      if (identical(e.route, top) && e.active && e.subject != null) return e.subject;
    }
    return null;
  }

  /// [module] экранини очувчи — стекдаги ЭНГ ЮҚОРИ шу турдаги белгининг [AvaBubbleScope.openSubject]и (юқори экран
  /// бошқа бўлса ҳам, масалан Супермаркет → байрам → «Мол бозори»); йўқ — `null`. Пастдаги экран тикери ўчиқ
  /// бўлади ([_ScopeEntry.active] — `false`), шу сабаб бу ерда текширилмайди: белги экран ёпилганда ўчирилади.
  Future<void> Function(String id)? openerFor(String module) {
    final stack = tracker.stack;
    for (var i = stack.length - 1; i >= 0; i--) {
      for (final e in _scopes.reversed) {
        if (identical(e.route, stack[i]) && e.module == module && e.openSubject != null) return e.openSubject;
      }
    }
    return null;
  }

  /// Ҳозирги экран ҳолати — пуфакча босилганда бир марта олинади ([AvaBubbleTarget]).
  AvaBubbleTarget get target {
    final m = scopedModule;
    return (
      module: m ?? AvaBubbleModules.home,
      scoped: m != null,
      subject: subject,
      openGroup: openerFor(AvaBubbleModules.supermarket),
    );
  }

  Route<dynamic>? get _top => tracker.stack.isEmpty ? null : tracker.stack.last;

  /// Юқори экраннинг фаол патрул белгиси ([AvaBubbleScope.patrol]); йўқ — `null`.
  _ScopeEntry? get _patrolScope {
    final top = _top;
    if (top == null) return null;
    for (final e in _scopes.reversed) {
      if (identical(e.route, top) && e.active && e.patrol) return e;
    }
    return null;
  }

  /// Эга 2026-12-18: робот шу пайт бош экранда секин юриши мумкин — юқори экран бош саҳифа ва унинг «Бош» таби
  /// кўринмоқда (белги тикери ёқиқ: бошқа таб, устида бошқа саҳифа — йўқ). Қолган шартлар (фон, варақа, тур,
  /// «анимацияни камайтириш») — пуфакча виджетида.
  bool get patrolHere => _patrolScope != null;

  /// Патрул йўлининг тепаси учун бош экран қидирув майдончасининг пастки чети (экранда, бет тепада турганда);
  /// ўлчаб бўлмаса — `null`.
  double? patrolTop() => _patrolScope?.patrolTop?.call();

  /// Клавиатура ҳолати пуфакча виджетида ([MediaQuery]) текширилади — бу ерда қолган ҳамма шарт.
  bool get visible {
    if (!_loaded || _off || hiddenToday || !_moduleOn()) return false;
    final stack = tracker.stack;
    if (stack.isEmpty) return false;
    final root = stack.first;
    if (!_scopes.any((e) => identical(e.route, root) && e.root)) return false;
    final top = stack.last;
    if (isOverlayRoute(top)) return false;
    return !_scopes.any((e) => identical(e.route, top) && e.active && e.hidden);
  }

  /// Бўлим йўриқномаси балони (эга 2026-12-20, G1) учун юқори экран: илова асосий оқимида (илдизда бош саҳифа),
  /// устида варақа/диалог/тур йўқ — робот кўринмаса ҳам (модул ўчиқ, яширилган, экран роботни яширган: балон
  /// пастки бурчакда). Акс ҳолда — `null` (кутади).
  Route<dynamic>? get guideRoute {
    final stack = tracker.stack;
    if (stack.isEmpty) return null;
    if (!_scopes.any((e) => identical(e.route, stack.first) && e.root)) return null;
    final top = stack.last;
    return isOverlayRoute(top) ? null : top;
  }

  /// Юқори экран роботни яширган ([AvaBubbleScope.hidden]: тўлов, чат, тўлиқ экран видео) — у ерда фақат шу экраннинг
  /// ўз йўриқномаси кўрсатилади.
  bool get topHidden {
    final top = _top;
    return top != null && _scopes.any((e) => identical(e.route, top) && e.active && e.hidden);
  }

  Object register(
    Route<dynamic> route, {
    String? module,
    bool hidden = false,
    bool root = false,
    String? subject,
    Future<void> Function(String id)? openSubject,
    bool patrol = false,
    double? Function()? patrolTop,
  }) {
    final e = _ScopeEntry(
      route: route,
      module: module,
      hidden: hidden,
      root: root,
      subject: subject,
      openSubject: openSubject,
      patrol: patrol,
      patrolTop: patrolTop,
    );
    _scopes.add(e);
    _changed();
    return e;
  }

  void setActive(Object token, bool active) {
    if (token is! _ScopeEntry || token.active == active) return;
    token.active = active;
    _changed();
  }

  void unregister(Object token) {
    if (_scopes.remove(token)) _changed();
  }

  /// Модул созламаси (админ) ўзгарганда.
  void refresh() => _changed();

  Future<void> savePosition({required bool right, required double dy}) async {
    _right = right;
    _dy = dy.clamp(0.0, 1.0);
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setString(kPrefSide, right ? 'r' : 'l');
    await p.setDouble(kPrefDy, _dy);
  }

  /// Бош экран эркин юриши (эга 2026-12-20; аввал патрул 2026-12-18) тўхтаган жой: робот ҳамма экранда шу ерда туради,
  /// тур ҳам шу жойни ёритади. [right] — яқин чет (берилмаса — ўзгармайди). Фақат хотирада — қурилмага ёзилмайди
  /// (фойдаланувчи сурса — [savePosition]).
  void setPatrolDy(double dy, {bool? right}) {
    final v = dy.clamp(0.0, 1.0);
    final r = right ?? _right;
    if ((v - _dy).abs() < 1e-9 && r == _right) return;
    _dy = v;
    _right = r;
    _changed();
  }

  Future<void> hideForToday() async {
    _hiddenDay = _day(_now());
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(kPrefHiddenDay, _hiddenDay);
  }

  Future<void> setOff(bool off) async {
    _off = off;
    if (!off) _hiddenDay = '';
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setBool(kPrefOff, off);
    if (!off) await p.remove(kPrefHiddenDay);
  }

  @visibleForTesting
  void debugReset() {
    tracker.stack.clear();
    _scopes.clear();
    _loaded = false;
    _off = false;
    _hiddenDay = '';
    _right = true;
    _dy = 1;
  }
}

/// Экраннинг пуфакча белгиси. Экран дарахтининг исталган жойида туради (route'ини ўзи топади):
/// * [hidden] — шу экранда пуфакча кўринмайди (AI чат, тўлиқ экран видео, тўлов, сафар харитаси, онбординг);
/// * [module] — шу экранга мос саволлар ([AvaBubbleModules]);
/// * [root] — бош саҳифа: пуфакча фақат шу илдизда бўлганда ишлайди;
/// * [subject] — экран мавзуси (Супермаркет гуруҳи id — «Вилоятларда нарх» воситаси учун). Экран умри давомида ўзгармайди.
/// * [openSubject] — пуфакча воситасидан бошқа мавзуни (Супермаркет гуруҳини) ШУ экран ҳолатида очиш (ўша
///   SupermarketController ва сават; review app-logic-1). Рўйхатдан ўтказилганда бир марта олинади.
/// * [patrol] — бош саҳифанинг «Бош» таби: шу кўринаётганда робот эркин юради (эга 2026-12-20, аввалги 2026-12-18
///   патрул ўрнига — `ava_robot_wander.dart`); [patrolTop] — юриш оралиғи тепаси учун қидирув майдончасининг пастки
///   чети (бет тепада турганда).
/// Бош саҳифанинг яширин табида (тикер ўчиқ, масалан AVAGram танланмаган) белги таъсир қилмайди.
class AvaBubbleScope extends StatefulWidget {
  const AvaBubbleScope({
    super.key,
    this.module,
    this.hidden = false,
    this.root = false,
    this.subject,
    this.openSubject,
    this.patrol = false,
    this.patrolTop,
    this.controller,
    required this.child,
  });

  final String? module;
  final bool hidden;
  final bool root;
  final String? subject;
  final Future<void> Function(String id)? openSubject;
  final bool patrol;
  final double? Function()? patrolTop;

  /// Тест учун (сукут — [AvaBubbleController.instance]).
  final AvaBubbleController? controller;
  final Widget child;

  @override
  State<AvaBubbleScope> createState() => _AvaBubbleScopeState();
}

class _AvaBubbleScopeState extends State<AvaBubbleScope> {
  AvaBubbleController get _c => widget.controller ?? AvaBubbleController.instance;
  Object? _token;
  Route<dynamic>? _route;
  ValueListenable<bool>? _ticker;

  void _onTicker() {
    final t = _token;
    if (t != null) _c.setActive(t, _ticker?.value ?? true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _route)) {
      final old = _token;
      if (old != null) _c.unregister(old);
      _route = route;
      _token =
          route == null
              ? null
              : _c.register(
                  route,
                  module: widget.module,
                  hidden: widget.hidden,
                  root: widget.root,
                  subject: widget.subject,
                  openSubject: widget.openSubject,
                  patrol: widget.patrol,
                  // Ҳар чақирилганда виджетнинг жорий функцияси (қайта қурилганда алмашса ҳам).
                  patrolTop: widget.patrolTop == null ? null : () => widget.patrolTop?.call(),
                );
    }
    final ticker = TickerMode.getNotifier(context);
    if (!identical(ticker, _ticker)) {
      _ticker?.removeListener(_onTicker);
      _ticker = ticker..addListener(_onTicker);
    }
    _onTicker();
  }

  @override
  void dispose() {
    _ticker?.removeListener(_onTicker);
    final t = _token;
    if (t != null) _c.unregister(t);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
