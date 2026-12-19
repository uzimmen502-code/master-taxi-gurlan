import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

// Бош саҳифа тезлиги ва ўқишлари (эга 2026-12-19 «розиман тузат», аудит A6 SP-1 / A2-02):
//  • пастдаги бўлим ўз Firestore сўровларини фақат кўринишга яқинлашганда бошлайди ([HomeLazyStartMixin]);
//  • жонли тингловчилар бош саҳифа кўринмаганда (бошқа таб, устида саҳифа, илова фонда) ёпилади ва қайтганда
//    БИР марта қайта уланади ([HomeLiveProbe] + [homeLiveStream]).
// Кўриниш ўзгармайди: бўлим ўз жойида (ўша баландликда) юкланиш скелетини кўрсатиб туради.

/// Олдиндан юклаш чегараси — экран баландлиги улушида: бўлим экраннинг пастки четидан шунча пастда бўлганда
/// (фойдаланувчи унга етиб келгунча маълумот келиб улгурсин) ёки тепада шунча юқорида бўлганда бошланади.
/// Ярим экран (≈ 400 px): 1 экранда «Аралаш» (бош саҳифада ≈ 1350 px да, экран ≈ 790) очилишдаёқ юкланиб, ўқишлар
/// деярли камаймасди (веб ўлчови 2026-12-19, PROPOSED).
const double kHomeLazyPrefetchScreens = 0.5;

/// Бош саҳифа кўринмай қолгач жонли тингловчилар шунча кутиб ёпилади (тез «кириб-чиқиш»да қайта уланиш —
/// ортиқча ўқиш — бўлмасин).
const Duration kHomeLivePauseGrace = Duration(seconds: 30);

/// Соф: бўлим кўринишга «яқин»ми. [top] — бўлим тепасининг экрандаги Y'и, [height] — баландлиги.
bool homeLazyNear({
  required double top,
  required double height,
  required double screenHeight,
  double prefetchScreens = kHomeLazyPrefetchScreens,
}) {
  final margin = screenHeight * prefetchScreens;
  return top < screenHeight + margin && top + height > -margin;
}

/// Бош саҳифа скролли атрофида: ичидаги [HomeLazyStartMixin] бўлимлари сўровларини кечиктиради. [recheck] — скролл
/// ёки ўлчам ўзгарганда хабар беради (бош саҳифанинг `NotificationListener`'и). Бу виджет бўлмаса (тест, бошқа
/// экран) бўлимлар аввалгидек дарҳол юкланади.
class HomeLazyScope extends InheritedWidget {
  const HomeLazyScope({
    super.key,
    required this.recheck,
    this.prefetchScreens = kHomeLazyPrefetchScreens,
    required super.child,
  });

  final Listenable recheck;
  final double prefetchScreens;

  static HomeLazyScope? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<HomeLazyScope>();

  @override
  bool updateShouldNotify(HomeLazyScope oldWidget) =>
      !identical(oldWidget.recheck, recheck) || oldWidget.prefetchScreens != prefetchScreens;
}

/// Бош саҳифа скролл/ўлчам хабарлари → [HomeLazyScope.recheck]. Фақат вертикал бош скролл (`depth == 0`):
/// бўлим ичидаги ёнга айланадиган тасмалар ҳисобга олинмайди.
class HomeLazyRecheck extends ChangeNotifier {
  bool _forced = false;

  /// Ҳамма бўлимлар дарҳол бошланадими ([forceAll]).
  bool get forced => _forced;

  /// Ҳамма бўлимлар кўринишдан қатъи назар дарҳол юклансин — масалан, тур бўлимларни ёритади ва жойи ўзгармаслиги
  /// керак (тепадаги бўлим тур пайтида юкланса, пастдагилари силжирди). Тур бир марта, шунинг учун арзон.
  void forceAll() {
    if (_forced) return;
    _forced = true;
    notifyListeners();
  }

  /// [forceAll] тугади (тур ёпилди): кейин яратиладиган бўлимлар яна кўринишга яқинлашганда юкланади.
  void endForce() => _forced = false;

  bool onNotification(Notification n) {
    if (n is ScrollUpdateNotification && n.depth == 0) {
      notifyListeners();
    } else if (n is ScrollMetricsNotification && n.depth == 0) {
      notifyListeners();
    } else if (n is ScrollEndNotification && n.depth == 0) {
      notifyListeners();
    }
    return false;
  }
}

/// Бўлим State'и: [onHomeNear] БИР марта чақирилади — бўлим кўринишга яқинлашганда ([HomeLazyScope] ичида) ёки
/// дарҳол (скоупсиз). Сўровлар `initState` ўрнига шу ерда бошланади.
mixin HomeLazyStartMixin<T extends StatefulWidget> on State<T> {
  bool _lazyStarted = false;
  Listenable? _lazyRecheck;
  double _lazyPrefetch = kHomeLazyPrefetchScreens;

  /// Сўровлар бошландими.
  bool get homeLazyStarted => _lazyStarted;

  /// Бўлим сўровларини бошлаш (бир марта).
  void onHomeNear();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lazyStarted) return;
    final scope = HomeLazyScope.maybeOf(context);
    if (scope == null) {
      _lazyStart();
      return;
    }
    _lazyPrefetch = scope.prefetchScreens;
    if (!identical(scope.recheck, _lazyRecheck)) {
      _lazyRecheck?.removeListener(_lazySchedule);
      _lazyRecheck = scope.recheck..addListener(_lazySchedule);
    }
    // Биринчи жойлашувдан кейин: экранда ёки яқинида бўлса — дарҳол.
    _lazySchedule();
  }

  @override
  void dispose() {
    _lazyRecheck?.removeListener(_lazySchedule);
    _lazyRecheck = null;
    super.dispose();
  }

  bool _lazyPending = false;

  /// Текширув — кадр ЖОЙЛАШУВИДАН КЕЙИН (скролл хабари янги жойлашувдан олдин келади; бир кадрда бир марта).
  void _lazySchedule() {
    if (_lazyStarted || _lazyPending) return;
    _lazyPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _lazyPending = false;
      _lazyCheck();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _lazyCheck() {
    if (_lazyStarted || !mounted) return;
    final recheck = _lazyRecheck;
    if (recheck is HomeLazyRecheck && recheck.forced) {
      _lazyStart();
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final screenH = MediaQuery.maybeSizeOf(context)?.height;
    if (screenH == null || screenH <= 0) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (!homeLazyNear(top: top, height: box.size.height, screenHeight: screenH, prefetchScreens: _lazyPrefetch)) {
      return;
    }
    _lazyStart();
  }

  void _lazyStart() {
    if (_lazyStarted) return;
    _lazyStarted = true;
    _lazyRecheck?.removeListener(_lazySchedule);
    _lazyRecheck = null;
    onHomeNear();
  }
}

/// Бош саҳифа ҳозир фойдаланувчига кўринадими → [live]. Кўринмайди: [TickerMode] ўчиқ (бошқа таб — [AvaTabShell],
/// устида шаффоф бўлмаган саҳифа, splash) ёки илова фонда (`paused` / `hidden` / `detached`). Кўринмай қолса [live]
/// [grace] ўтгач `false` бўлади (тез қайтишда тингловчилар қайта уланмайди); кўрингач — дарҳол `true`.
class HomeLiveProbe extends StatefulWidget {
  const HomeLiveProbe({
    super.key,
    required this.live,
    this.grace = kHomeLivePauseGrace,
    this.useTickerMode = true,
    required this.child,
  });

  final ValueNotifier<bool> live;
  final Duration grace;

  /// `false` — фақат илова ҳолати (таб/саҳифа ҳисобга олинмайди).
  final bool useTickerMode;
  final Widget child;

  @override
  State<HomeLiveProbe> createState() => _HomeLiveProbeState();
}

class _HomeLiveProbeState extends State<HomeLiveProbe> with WidgetsBindingObserver {
  bool _tickerOn = true;
  bool _appOn = true;
  Timer? _pause;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final ls = WidgetsBinding.instance.lifecycleState;
    _appOn = ls == null || _isForeground(ls);
  }

  static bool _isForeground(AppLifecycleState s) => s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerOn = !widget.useTickerMode || TickerMode.valuesOf(context).enabled;
    // `didChangeDependencies` қуриш ичида — тингловчилар (StreamBuilder) кейинги микровазифада хабар олади.
    scheduleMicrotask(_sync);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appOn = _isForeground(state);
    _sync();
  }

  void _sync() {
    if (!mounted) return;
    final visible = _tickerOn && _appOn;
    if (visible) {
      _pause?.cancel();
      _pause = null;
      if (!widget.live.value) widget.live.value = true;
      return;
    }
    if (!widget.live.value || _pause != null) return;
    _pause = Timer(widget.grace, () {
      _pause = null;
      if (mounted && !(_tickerOn && _appOn)) widget.live.value = false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pause?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [open] оқими фақат [live] `true` бўлганда тингланади: `false` бўлса манба (Firestore тингловчиси) ёпилади,
/// `true` бўлганда БИР марта қайта очилади. Тингловчига (StreamBuilder) охирги қиймат қолади — янги ҳодиса йўқ.
/// Кўп марта тинглаш мумкин (broadcast) — бир нечта тингловчида ҳам манба битта.
Stream<T> homeLiveStream<T>(Stream<T> Function() open, ValueListenable<bool> live) {
  StreamSubscription<T>? sub;
  late final StreamController<T> c;
  void sync() {
    if (live.value) {
      if (sub == null && c.hasListener) {
        sub = open().listen(c.add, onError: c.addError);
      }
    } else if (sub != null) {
      final s = sub!;
      sub = null;
      unawaited(s.cancel());
    }
  }

  c = StreamController<T>.broadcast(
    onListen: () {
      live.addListener(sync);
      sync();
    },
    onCancel: () {
      live.removeListener(sync);
      final s = sub;
      sub = null;
      if (s != null) unawaited(s.cancel());
    },
  );
  return c.stream;
}
