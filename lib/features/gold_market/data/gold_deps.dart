import 'package:flutter/widgets.dart';

import '../../../core/geo/geo_context.dart';
import '../../../services/contact_reveal_service.dart';
import '../../favorites/favorites_controller.dart';
import '../../markets/data/market_list_summary.dart';
import '../../markets/data/market_listings_source.dart';
import '../../markets/data/market_taxonomy_repository.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/repositories/tv_shop_repository.dart';
import '../domain/gold_market.dart';
import 'gold_market_stats.dart';

/// «Тилла бозори» харидор экранлари (1–5) БИР ХИЛ манбалардан фойдаланади — шу ерда йиғилган (янги тизим эмас, мавжуд
/// сервислар): эълонлар — «Бозорлар» ҳалқа манбаи ([SummaryMarketListingSource] → [CachedMarketListingSource] →
/// [FirestoreMarketListingSource]), таксономия — сеанс кеши, «…сўмдан» — `market_stats/gold`, ❤ — [FavoritesController],
/// рақам — `revealContact`. Экранлар уни бир-бирига узатади; тест ва веб-кўрик сохта манба беради (Firebase'сиз).
@immutable
class GoldDeps {
  const GoldDeps({
    this.source,
    this.loadTaxonomy,
    this.loadStats,
    this.loadItem,
    this.favorites,
    this.revealService,
    this.scope,
    this.submitComplaint,
    this.openChat,
    this.dial,
    this.openUrl,
    this.openAdd,
    this.myPhone,
  });

  static const live = GoldDeps();

  final MarketListingSource? source;
  final Future<MarketTaxonomy> Function()? loadTaxonomy;
  final Future<GoldMarketStats> Function()? loadStats;

  /// Тафсилот/сотувчи экрани очилганда эълоннинг ЯНГИ ҳолати (битта ўқиш; йўқ — `null`).
  final Future<TvShopItem?> Function(String id)? loadItem;
  final FavoritesController? favorites;
  final ContactRevealService? revealService;

  /// Ҳудуд (ҳалқалар режаси); бўлмаса модул қоидаси бўйича [GeoContext.scopeFor].
  final GeoScope Function()? scope;
  final Future<void> Function({required String targetType, required String targetId, required String reason})?
      submitComplaint;

  /// «Ёзиш» (мавжуд чат оқими); бўлмаса `openDealChatFlow`.
  final Future<bool> Function(BuildContext context, TvShopItem item)? openChat;

  /// Терувчи (бўлмаса `callPhone`).
  final Future<bool> Function(String phone)? dial;

  /// Ташқи ҳавола (харита қидируви; бўлмаса `launchExternalUrl`).
  final Future<bool> Function(String url)? openUrl;

  /// Қизил «+» (бўлмаса `openGoldListingForm`). `category` — витринада кўринган бўлим (1-экранда `null`).
  final Future<void> Function(BuildContext context, String? category)? openAdd;

  /// Ўз рақами (чат учун; бўлмаса `SharedPreferences` `user_phone`).
  final Future<String> Function()? myPhone;

  static MarketListingSource? _liveSource;

  /// Мавжуд бозор манбаи (сервер рўйхати → кешли ҳалқа сўровлари). Firestore фақат биринчи мурожаатда.
  MarketListingSource get listings =>
      source ?? (_liveSource ??= SummaryMarketListingSource(CachedMarketListingSource(FirestoreMarketListingSource())));

  Future<MarketTaxonomy> taxonomy() => (loadTaxonomy ?? MarketTaxonomyRepository.load)();

  /// Сеанс кешидаги таксономия (тестда/кўрикда манба берилган бўлса — йўқ, `null`).
  MarketTaxonomy? get cachedTaxonomy => loadTaxonomy == null ? MarketTaxonomyRepository.cached : null;

  Future<GoldMarketStats> stats() => (loadStats ?? GoldMarketStatsRepository().fetch)();

  Future<TvShopItem?> item(String id) => (loadItem ?? (i) => TvShopRepository().fetchItem(i))(id);

  FavoritesController get fav => favorites ?? FavoritesController.instance;

  GeoScope geoScope() => (scope ?? () => GeoContext.scopeFor(kGoldModuleId))();
}
