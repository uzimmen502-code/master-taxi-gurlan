import 'package:flutter/material.dart';

import '../../../core/navigation/app_route_observer.dart';
import '../../../core/navigation/tab_visibility.dart';

/// Видео фақат жорий экран + илова актив + таб кўринганда ўйнасин.
mixin TvScreenPlayback<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver, RouteAware {
  bool tvScreenActive = true;
  bool tvAppActive = true;

  /// Пастки менюдаги AVAGram таби тирик сақланади (аудит H9, 2026-12-07): яширилганда ([TabVisibility] `false`)
  /// плеерлар бўшатилади, таб қайта танланганда жорий клип давом этади.
  bool tvTabVisible = true;
  ModalRoute<void>? _tvRoute;

  bool get tvCanPlay => tvScreenActive && tvAppActive && tvTabVisible && mounted;

  void tvOnPlaybackBlocked();
  void tvOnPlaybackAllowed();

  void tvBindPlayback() {
    WidgetsBinding.instance.addObserver(this);
  }

  void tvUnbindPlayback() {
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
    final active = state == AppLifecycleState.resumed;
    if (active == tvAppActive) return;
    tvAppActive = active;
    if (active) {
      if (tvCanPlay) tvOnPlaybackAllowed();
    } else {
      tvOnPlaybackBlocked();
    }
  }

  @override
  void didPushNext() {
    tvScreenActive = false;
    tvOnPlaybackBlocked();
  }

  @override
  void didPopNext() {
    tvScreenActive = true;
    if (tvCanPlay) tvOnPlaybackAllowed();
  }
}
