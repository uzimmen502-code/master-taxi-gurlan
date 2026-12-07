import 'package:flutter/material.dart';

import '../../../core/navigation/app_route_observer.dart';
import '../../../core/navigation/tab_visibility.dart';

/// Видео фақат жорий экран + илова актив + таб кўринганда + устида варақ/диалог йўқ пайтда ўйнасин.
///
/// Иккита тўхташ тури (эга 2026-12-07, «ўша жойидан давом этсин»):
///  * **Пауза** ([tvOnPlaybackPaused]) — экран кўриниб турибди, устида фақат варақ/диалог/меню
///    ([isOverlayRoute]) ёки илова вақтинча `inactive` (тизим улашиш ойнаси). Плеер сақланади, ёпилганда
///    ўша жойидан давом этади.
///  * **Бўшатиш** ([tvOnPlaybackBlocked]) — тўлиқ экран очилди, таб яширилди, илова фонга кетди, хотира
///    етишмаяпти, ёки варақ ичидан тўлиқ экран очилди. ExoPlayer'лар бўшатилади (OOM тарихи, умумий pool ≤2).
mixin TvScreenPlayback<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver, RouteAware {
  bool tvScreenActive = true;
  bool tvAppActive = true;

  /// Пастки менюдаги AVAGram таби тирик сақланади (аудит H9, 2026-12-07): яширилганда ([TabVisibility] `false`)
  /// плеерлар бўшатилади, таб қайта танланганда жорий клип давом этади.
  bool tvTabVisible = true;

  /// Устида варақ/диалог/меню очиқ (экран остида кўриниб турибди) — ижро паузада, плеер сақланади.
  bool tvOverlayOpen = false;

  /// Илова фонга кетганда бир марта бўшатилади (`inactive` → `hidden` → `paused` кетма-кетлигида такрорланмасин).
  bool _tvAppReleased = false;
  bool _tvWatchingPushes = false;
  ModalRoute<void>? _tvRoute;

  bool get tvCanPlay => tvScreenActive && !tvOverlayOpen && tvAppActive && tvTabVisible && mounted;

  void tvOnPlaybackBlocked();
  void tvOnPlaybackAllowed();

  /// Пауза — плеер сақланади, кейин [tvOnPlaybackAllowed] ўша жойидан давом эттиради. Default — бўшатиш
  /// (плеерни ушлаб туришни билмайдиган экран учун хавфсиз томон).
  void tvOnPlaybackPaused() => tvOnPlaybackBlocked();

  void tvBindPlayback() {
    WidgetsBinding.instance.addObserver(this);
  }

  void tvUnbindPlayback() {
    _tvWatchPushes(false);
    if (_tvRoute != null) {
      appRouteObserver.unsubscribe(this);
      _tvRoute = null;
    }
    WidgetsBinding.instance.removeObserver(this);
  }

  /// `didChangeDependencies` дан чақирилади: route обунаси ва таб кўриниши ([TabVisibility]).
  void tvSubscribeRoute() {
    _tvSyncTabVisibility();
    final route = ModalRoute.of(context);
    if (identical(route, _tvRoute)) return;
    if (_tvRoute != null) {
      appRouteObserver.unsubscribe(this);
    }
    _tvRoute = route;
    if (route != null) {
      appRouteObserver.subscribe(this, route);
    }
  }

  void _tvSyncTabVisibility() {
    final visible = TabVisibility.of(context);
    if (visible == tvTabVisible) return;
    tvTabVisible = visible;
    if (!visible) {
      tvOnPlaybackBlocked();
      return;
    }
    // Қуриш пайтида эмас — кейинги кадрда (ижро `setState` чақиради).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (tvCanPlay) tvOnPlaybackAllowed();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (tvAppActive) return;
      tvAppActive = true;
      _tvAppReleased = false;
      if (tvCanPlay) tvOnPlaybackAllowed();
      return;
    }
    final couldPlay = tvCanPlay;
    tvAppActive = false;
    if (state == AppLifecycleState.inactive) {
      // Вақтинча (тизим улашиш ойнаси ва ҳ.к.) — экран кўриниб турибди: пауза, қайтганда ўша жойидан.
      // Фонга кетса кейин `hidden`/`paused` келади — ўшанда бўшатилади (аввалгидек).
      if (couldPlay) tvOnPlaybackPaused();
      return;
    }
    if (_tvAppReleased) return;
    _tvAppReleased = true;
    tvOnPlaybackBlocked();
  }

  /// Хотира етишмаяпти: паузадаги (варақ/inactive) плеер ҳам бўшатилади. Ўйнаётган видеога тегилмайди.
  @override
  void didHaveMemoryPressure() {
    if (!tvCanPlay) tvOnPlaybackBlocked();
  }

  @override
  void didPushNext() {
    if (isOverlayRoute(appRouteObserver.pushingRoute)) {
      final couldPlay = tvCanPlay;
      tvOverlayOpen = true;
      _tvWatchPushes(true);
      if (couldPlay) tvOnPlaybackPaused();
      return;
    }
    tvScreenActive = false;
    tvOnPlaybackBlocked();
  }

  @override
  void didPopNext() {
    tvScreenActive = true;
    tvOverlayOpen = false;
    _tvWatchPushes(false);
    if (tvCanPlay) tvOnPlaybackAllowed();
  }

  void _tvWatchPushes(bool on) {
    if (on == _tvWatchingPushes) return;
    _tvWatchingPushes = on;
    if (on) {
      appRouteObserver.addPushListener(_tvOnPushOverOverlay);
    } else {
      appRouteObserver.removePushListener(_tvOnPushOverOverlay);
    }
  }

  /// Варақ очиқ турганда унинг устига (ёки ичидан) тўлиқ экран очилди — паузадаги плеер бўшатилади.
  /// Иккинчи варақ/диалог (масалан, изоҳни ўчириш тасдиғи) — пауза давом этади.
  void _tvOnPushOverOverlay(Route<dynamic> route) {
    if (!tvOverlayOpen || isOverlayRoute(route)) return;
    _tvWatchPushes(false);
    tvOnPlaybackBlocked();
  }
}
