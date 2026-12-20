import 'package:flutter/material.dart';

import '../assistant/guide/ava_guide.dart';
import '../tv_market/models/tv_shop.dart';
import 'data/gold_deps.dart';
import 'open_gold_market.dart' show openGoldListingForm;
import 'screens/gold_item_screen.dart';
import 'screens/gold_search_screen.dart';
import 'screens/gold_selected_screen.dart';
import 'screens/gold_seller_screen.dart';
import 'screens/gold_showcase_screen.dart';

/// Бўлим йўриқномаси (эга 2026-12-20, G2): биринчи ❤ — «Танланган дизайнлар»да солиштириш маслаҳати (бир марта).
void avaGuideGoldHeartTip(BuildContext context, GoldDeps deps) => avaGuideTip(
    context, AvaGuideSections.gold, AvaGuideTriggers.gdHeart,
    actions: {AvaGuideActions.favorites: () => openGoldSelected(context, deps: deps)});

/// «Тилла бозори» харидор экранлари орасидаги ўтишлар — ягона жой (номли маршрутлар: «Яна дизайнлар» витринага
/// қайтиши учун). Ҳар экран ўзини [GoldMarketTheme]га ўрайди.
abstract final class GoldRoutes {
  static const showcase = 'gold/showcase';
  static const item = 'gold/item';
  static const selected = 'gold/selected';
  static const seller = 'gold/seller';
  static const search = 'gold/search';
}

Future<T?> _push<T>(BuildContext context, String name, Widget screen) =>
    Navigator.of(context).push<T>(MaterialPageRoute<T>(settings: RouteSettings(name: name), builder: (_) => screen));

/// 2-экран: витрина [category] бўлимидан бошлаб.
Future<void> openGoldShowcase(BuildContext context, {required String category, GoldDeps deps = GoldDeps.live}) =>
    _push<void>(context, GoldRoutes.showcase, GoldShowcaseScreen(initialCategory: category, deps: deps));

/// 3-экран: батафсил. [pool] — шу бўлимнинг аллақачон юкланган эълонлари («Вариантлар», янги ўқишсиз).
Future<void> openGoldItem(
  BuildContext context,
  TvShopItem item, {
  GoldDeps deps = GoldDeps.live,
  List<TvShopItem> pool = const [],
}) =>
    _push<void>(context, GoldRoutes.item, GoldItemScreen(item: item, deps: deps, pool: pool));

/// 4-экран: «Танланган дизайнлар».
Future<void> openGoldSelected(BuildContext context, {GoldDeps deps = GoldDeps.live}) =>
    _push<void>(context, GoldRoutes.selected, GoldSelectedScreen(deps: deps));

/// 5-экран: «Маҳсулот эгаси».
Future<void> openGoldSeller(BuildContext context, TvShopItem item, {GoldDeps deps = GoldDeps.live}) =>
    _push<void>(context, GoldRoutes.seller, GoldSellerScreen(item: item, deps: deps));

/// Тилла бозори ичида қидирув (мавжуд бозор қидируви, `market == gold`).
Future<void> openGoldSearch(BuildContext context, {GoldDeps deps = GoldDeps.live}) =>
    _push<void>(context, GoldRoutes.search, GoldSearchScreen(deps: deps));

/// Қизил «+» (1-экран ва 2-экран витрина — эга 2026-12-18 2-тур): тилла эълони формаси. [category] — витринада шу
/// пайт кўринган бўлим: форма шу бўлим танланган ҳолда ТАФСИЛОТЛАР қадамидан бошланади; `null` (1-экран) — бўлим
/// қадамидан. [GoldDeps.openAdd] — тест/кўрик учун.
Future<void> openGoldAdd(BuildContext context, {String? category, GoldDeps deps = GoldDeps.live}) async {
  final custom = deps.openAdd;
  if (custom != null) return custom(context, category);
  await openGoldListingForm(context, category: category, startAtDetails: category != null);
}

/// «Яна дизайнлар» (4-экран): витрина стекда бўлса — унга қайтилади (танловлар ❤ да сақланган, витрина ҳолати
/// ўзгармайди); бўлмаса — 4-экран ўрнида витрина очилади ([category] бўлимидан).
void goldMoreDesigns(BuildContext context, {required String category, GoldDeps deps = GoldDeps.live}) {
  final nav = Navigator.of(context);
  if (GoldShowcaseScreen.liveCount > 0) {
    nav.popUntil((r) => r.settings.name == GoldRoutes.showcase || r.isFirst);
    return;
  }
  nav.pushReplacement<void, void>(MaterialPageRoute<void>(
    settings: const RouteSettings(name: GoldRoutes.showcase),
    builder: (_) => GoldShowcaseScreen(initialCategory: category, deps: deps),
  ));
}
