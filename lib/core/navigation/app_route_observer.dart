import 'package:flutter/material.dart';

/// Home / TV Market видеоси қоплаган route учун.
final AppRouteObserver appRouteObserver = AppRouteObserver();

/// [RouteObserver] + устига ҚАНДАЙ route очилаётгани (эга 2026-12-07): AVAGram устида варақ/диалог очилса видео
/// пауза қилиниб ўша жойидан давом этади, тўлиқ экран очилса — плеерлар аввалгидек бўшатилади.
/// [RouteAware.didPushNext] қайси route очилганини айтмайди — шу ерда [pushingRoute] орқали билинади.
class AppRouteObserver extends RouteObserver<ModalRoute<void>> {
  Route<dynamic>? _pushing;
  final _pushListeners = <void Function(Route<dynamic> route)>[];

  /// Фақат `didPush` давомида (яъни [RouteAware.didPushNext] ичида) — устига очилаётган route; бошқа пайт `null`.
  Route<dynamic>? get pushingRoute => _pushing;

  /// Ҳар бир янги route (шу навигаторда) — варақ очиқ турганда унинг ичидан тўлиқ экран очилганини билиш учун.
  void addPushListener(void Function(Route<dynamic> route) listener) {
    if (!_pushListeners.contains(listener)) _pushListeners.add(listener);
  }

  void removePushListener(void Function(Route<dynamic> route) listener) => _pushListeners.remove(listener);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Тинглагичлар рўйхати олдиндан олинади: `didPushNext` ичида қўшилгани шу push'ни қайта эшитмайди.
    final listeners = List.of(_pushListeners);
    _pushing = route;
    try {
      super.didPush(route, previousRoute);
    } finally {
      _pushing = null;
    }
    for (final l in listeners) {
      l(route);
    }
  }
}

/// Остидаги экран кўриниб турадиган route: варақ (bottom sheet), диалог, меню, шаффоф саҳифа.
/// Номаълум (`null`) — тўлиқ экран деб ҳисобланади (хавфсиз томон: плеер бўшатилади).
bool isOverlayRoute(Route<dynamic>? route) => route is TransitionRoute && !route.opaque;
