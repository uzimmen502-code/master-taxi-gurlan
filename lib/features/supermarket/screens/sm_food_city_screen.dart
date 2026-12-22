import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../data/sm_lists_repository.dart';
import '../data/supermarket_repository.dart' show smStorageBucket;
import '../domain/sm_basket.dart' show smFoodCityTitleKey;
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_bazaar_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_basket_screen.dart';
import 'sm_department_screen.dart';
import 'sm_group_screen.dart';
import 'sm_holiday_screen.dart' show holidayBasketCheckout;
import 'sm_order_history_screen.dart';
import 'supermarket_home_screen.dart' show smOpenCart;

/// «FOOD City» (эга 2026-12-06): бош саҳифадаги карточкадан Супермаркетнинг «Озиқ-овқат» йўналиши ТЎҒРИДАН-ТЎҒРИ —
/// Супермаркет бош саҳифаси ўтказиб юборилади. Юклаш (рухсат + каталог) — Супермаркетники ([SupermarketController.load]).
///
/// Илдиз маршрут [kSmHomeRouteName] ([openSmBasket] каби): пастки «Асосий» таби ва расмийлаштиришдан кейинги «Давом
/// этиш» шу экранга қайтади, орқага — илова бош саҳифаси. Сават ва расмийлаштириш — Супермаркетнинг ўзиники.
/// [birthday] — бош саҳифа ҳисоблаган туғилган кун режими (карточка сарлавҳаси/расми билан бир манба).
Future<void> openFoodCity(
  NavigatorState nav, {
  bool birthday = false,
  SupermarketController? controller,
  SmListsStore? listsStore,
  SmOrdersLoader? ordersLoader,
}) =>
    nav.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: kSmHomeRouteName),
      builder: (_) => SmFoodCityScreen(
        birthday: birthday,
        controller: controller,
        listsStore: listsStore,
        ordersLoader: ordersLoader,
      ),
    ));

/// FOOD City экрани: юкланаётганда/хатода — ўз қобиғи; юклангач — мавжуд [SmDepartmentScreen] (Озиқ-овқат) сарлавҳаси
/// «FOOD City» (туғилган кун режимида — «Туғилган кун саватчаси», [smFoodCityTitleKey]) ва тепасида «Ҳафталик
/// саватчам» / «Қайта харид» чиплари (туғилган кун режимида — саватча банери ҳам).
class SmFoodCityScreen extends StatefulWidget {
  const SmFoodCityScreen({
    super.key,
    this.birthday = false,
    this.controller,
    this.listsStore,
    this.ordersLoader,
    this.storageBucket,
  });

  /// Тест учун (гуруҳ расми ҳаволаси); бўлмаса — [smStorageBucket].
  final String? storageBucket;

  final bool birthday;

  /// Тест учун; бўлмаса — янги контроллер (Firebase), экран ўзи юклайди.
  final SupermarketController? controller;

  /// Тест учун (саватча / «Қайта харид»); бўлмаса — Firebase.
  final SmListsStore? listsStore;
  final SmOrdersLoader? ordersLoader;

  @override
  State<SmFoodCityScreen> createState() => _SmFoodCityScreenState();
}

class _SmFoodCityScreenState extends State<SmFoodCityScreen> {
  late final SupermarketController _c = widget.controller ?? SupermarketController();

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) unawaited(_c.load());
  }

  @override
  void dispose() {
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  /// Ички экрандан қайтганда — Супермаркет бош саҳифасидаги каби: маълумот эскирган бўлса жимгина янгиланади.
  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted && widget.controller == null) unawaited(_c.refreshIfStale());
  }

  /// Саватча — Супермаркет ичидаги «Ҳафталик сават» плиткаси каби (умумий контроллер: сават битта). [birthday] —
  /// [openHolidayBasket] нинг ўша расмийлаштириш маълумоти ([holidayBasketCheckout], манба 'holiday').
  void _openBasket({bool birthday = false}) => _push(SmBasketScreen(
        controller: _c,
        store: widget.listsStore,
        ordersLoader: widget.ordersLoader,
        holiday: birthday,
        checkout: birthday ? holidayBasketCheckout(birthday: true) : null,
      ));

  List<Widget> _header(BuildContext context) {
    final t = context.ava;
    // Ички четлар ихчам — uz 375 dp да иккала чип бир қаторда; узун матнда (ru) иккинчи қаторга ўтади.
    Widget chip(String key, IconData icon, String label, VoidCallback onPressed) => ActionChip(
          key: ValueKey(key),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          labelPadding: const EdgeInsets.only(left: 4, right: 8),
          avatar: Icon(icon, size: 18),
          label: Text(label, style: const TextStyle(fontSize: 15)),
          onPressed: onPressed,
        );
    return [
      Wrap(
        key: const ValueKey('foodcity_chips'),
        spacing: 8,
        runSpacing: 8,
        children: [
          chip('foodcity_chip_weekly', Icons.event_repeat_rounded, context.tr('sm_chip_weekly'), _openBasket),
          chip('foodcity_chip_reorder', Icons.replay_rounded, context.tr('sm_reorder_tile'),
              () => _push(SmOrderHistoryScreen(controller: _c, loader: widget.ordersLoader))),
        ],
      ),
      const SizedBox(height: 12),
      if (widget.birthday) ...[
        Material(
          key: const ValueKey('foodcity_birthday_banner'),
          color: t.brandSoft,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _openBasket(birthday: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Text(context.tr('foodcity_birthday_banner'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.brandText)),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  /// «Бозор» (сукут, эга 2026-12-22) ёки «Каталог» (мавжуд йўналиш экрани). Сават — битта контроллер, режимлар орасида
  /// сақланади; бозор айланиш ҳолати — PageStorage (шу маршрут ичида).
  bool _bazaar = true;
  late final String _bucket = widget.storageBucket ?? smStorageBucket();

  Widget _modeToggle() => SmModeToggle(bazaar: _bazaar, onChanged: (v) => setState(() => _bazaar = v));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final food = _c.taxonomy.departments.where((d) => d.id == kSmFoodDepartmentId && d.isOpen).firstOrNull;
        if (food != null && _bazaar) return _bazaarScaffold(context, food);
        if (food != null) {
          return SmDepartmentScreen(
            controller: _c,
            department: food,
            title: context.tr(smFoodCityTitleKey(birthday: widget.birthday)),
            header: _header(context),
            actions: [_modeToggle()],
          );
        }
        return _shell(context);
      },
    );
  }

  /// «Виртуал бозор» (эга 2026-12-22): категориялар вертикал, гуруҳлар каруселда; гуруҳ босилса — бор таклифлар
  /// ([SmGroupScreen.bazaar]).
  Widget _bazaarScaffold(BuildContext context, SmDepartment food) => Scaffold(
        backgroundColor: context.ava.bg,
        appBar: AppBar(
          title: Text(context.tr(smFoodCityTitleKey(birthday: widget.birthday)), key: const ValueKey('sm_dept_screen_title')),
          actions: [_modeToggle(), SmCartAction(controller: _c, onTap: () => smOpenCart(context, _c))],
        ),
        bottomNavigationBar: SmBottomBar(controller: _c, onCart: () => smOpenCart(context, _c)),
        body: SmBazaarView(
          key: const ValueKey('foodcity_bazaar'),
          controller: _c,
          department: food,
          header: _header(context),
          bucket: _bucket,
          onOpenGroup: (g) => _push(SmGroupScreen(controller: _c, group: g, bazaar: true, ordersLoader: widget.ordersLoader)),
        ),
      );

  /// Юклаш / хато / «Озиқ-овқат» ҳали очилмаган — бир хил қобиқ (сарлавҳа, сават).
  Widget _shell(BuildContext context) {
    final t = context.ava;
    final Widget body;
    if (_c.loading && _c.taxonomy.categories.isEmpty) {
      body = const Center(key: ValueKey('foodcity_loading'), child: CircularProgressIndicator());
    } else if (_c.loadErrorKey != null && _c.taxonomy.categories.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(context.tr(_c.loadErrorKey!), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('foodcity_retry'),
              onPressed: _c.load,
              child: Text(context.tr('err_retry')),
            ),
          ]),
        ),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          ..._header(context),
          Text(context.tr('sm_soon'),
              key: const ValueKey('foodcity_soon'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
        ],
      );
    }
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(context.tr(smFoodCityTitleKey(birthday: widget.birthday)), key: const ValueKey('sm_dept_screen_title')),
        actions: [SmCartAction(controller: _c, onTap: () => smOpenCart(context, _c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: _c, onCart: () => smOpenCart(context, _c)),
      body: body,
    );
  }
}
