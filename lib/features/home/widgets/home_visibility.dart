import 'package:flutter/widgets.dart';

/// Бош саҳифа виджети ҳозир КЎРИНАДИМИ (аудит H7, 2026-12-07): [TickerMode] ёқиқ (бошқа таб ёки устида саҳифа
/// эмас) ВА скроллда экран ичида. Каруселлар автоматик айланиш таймерини шунга қараб тўхтатади ва давом эттиради —
/// аввал таймерлар яширин/экрандан ташқарида ҳам ишлаб, саҳифа алмаштирар ва расм декодлар эди.
///
/// Кўриниш ҳисоби — `home_cards_crowd_overlay.dart` дагидек (скролл тингловчиси + `localToGlobal`). Скроллсиз
/// (тест, оддий экран) — фақат [TickerMode].
mixin HomeVisibilityMixin<T extends StatefulWidget> on State<T> {
  ScrollPosition? _homeScroll;
  bool _homeOnScreen = true;
  bool _homeTickerOn = true;
  bool _homeVisible = true;
  bool _homeFirstCheck = false;

  /// Охирги ҳисобланган кўриниш.
  bool get homeVisible => _homeVisible;

  /// Кўриниш ўзгарганда (қуриш пайтида эмас — қўнғироқ ичида `setState` мумкин).
  void onHomeVisibilityChanged(bool visible);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _homeTickerOn = TickerMode.valuesOf(context).enabled;
    final s = Scrollable.maybeOf(context)?.position;
    if (!identical(s, _homeScroll)) {
      _homeScroll?.removeListener(_homeCheckOnScreen);
      _homeScroll = s?..addListener(_homeCheckOnScreen);
    }
    if (!_homeFirstCheck) {
      _homeFirstCheck = true;
      // Биринчи жойлашувдан кейин: пастда (экрандан ташқарида) бошланган карусел дарров тўхтайди.
      WidgetsBinding.instance.addPostFrameCallback((_) => _homeCheckOnScreen());
    }
    _homeSyncLater();
  }

  @override
  void dispose() {
    _homeScroll?.removeListener(_homeCheckOnScreen);
    _homeScroll = null;
    super.dispose();
  }

  void _homeCheckOnScreen() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final screenH = MediaQuery.maybeSizeOf(context)?.height;
    if (screenH == null) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final onScreen = top + box.size.height > 0 && top < screenH;
    if (onScreen == _homeOnScreen) return;
    _homeOnScreen = onScreen;
    _homeSync();
  }

  /// `didChangeDependencies` қуриш ичида — хабар кейинги микровазифада.
  void _homeSyncLater() {
    if ((_homeOnScreen && _homeTickerOn) == _homeVisible) return;
    Future.microtask(() {
      if (mounted) _homeSync();
    });
  }

  void _homeSync() {
    final v = _homeOnScreen && _homeTickerOn;
    if (v == _homeVisible) return;
    _homeVisible = v;
    onHomeVisibilityChanged(v);
  }
}
