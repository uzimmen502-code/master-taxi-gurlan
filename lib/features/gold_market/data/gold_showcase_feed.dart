import 'package:flutter/foundation.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/ring_query.dart';
import '../../markets/data/market_listings_source.dart';
import '../../tv_market/models/tv_shop.dart';
import '../domain/gold_market.dart';

/// Витрина (2-экран) ва «Вариантлар (дизайн)» (3-экран) учун БИТТА бўлимнинг фаол эълонлари.
///
/// Янги сўров тизими эмас: мавжуд «Бозорлар» ҳалқа пейжери ([RingPager]) ва манбаси ([MarketListingSource]:
/// сервер рўйхати `market_lists/gold` ёки кешли ҳалқа сўровлари; `status == active` + `market == gold` +
/// `category` + туман, `createdAt desc`). Биринчи саҳифа кичик ва биринчи бўш бўлмаган ҳалқадан кейиноқ қайтади,
/// кейингилари — фойдаланувчи охирига яқинлашганда ([loadMore]). Real-time тингловчи ЙЎҚ (14-банд).
class GoldCategoryFeed extends ChangeNotifier {
  GoldCategoryFeed({
    required this.category,
    required MarketListingSource source,
    required GeoScope scope,
    this.firstPage = 8,
    this.pageSize = 20,
  }) : _pager = RingPager<TvShopItem>(
          plan: ringPlanFor(scope),
          fetch: source.fetcher(MarketFilter(market: kGoldMarketId, category: category)),
          districtsOf: source.districtsOf,
        );

  final String category;
  final int firstPage;
  final int pageSize;
  final RingPager<TvShopItem> _pager;

  final List<TvShopItem> _items = [];
  final Set<String> _ids = {};
  bool _loading = false;
  bool _started = false;
  bool _disposed = false;
  Object? _error;

  /// Юкланган фаол эълонлар (такрорсиз, ҳалқа тартибида).
  List<TvShopItem> get items => List.unmodifiable(_items);
  bool get loading => _loading;
  bool get started => _started;
  Object? get error => _error;
  bool get hasMore => _pager.hasMore;

  /// Юклаш тугади ва бўлим бўш (бўш ҳолат кўрсатилади).
  bool get isEmpty => _started && !_loading && _error == null && _items.isEmpty && !hasMore;

  /// Биринчи марта кўринганда (ялқов юклаш): бир марта.
  void ensureStarted() {
    if (_started) return;
    _started = true;
    loadMore();
  }

  /// Кейинги саҳифа (параллел чақириқ — бир марта). Хато — ҳолатда ва логда (PII'сиз), қайта уриниш шу жойдан.
  Future<void> loadMore() async {
    if (_loading || !_pager.hasMore) return;
    _started = true;
    _loading = true;
    _error = null;
    _notify();
    final sw = Stopwatch()..start();
    try {
      final first = _items.isEmpty;
      final page = await _pager.next(first ? firstPage : pageSize, firstNonEmpty: first);
      for (final r in page) {
        final i = r.item;
        // Манба филтри серверда; бу — ҳимоя (кешдаги эски нусха, бошқа бўлим, фаол эмас).
        if (!i.isActive || !isGoldMarket(i.market) || i.category != category || !_ids.add(i.id)) continue;
        _items.add(i);
      }
    } catch (e) {
      _error = e;
      debugPrint('[GoldMarket] GOLD_SHOWCASE_LOAD_FAILED category=$category '
          'loaded=${_items.length} durationMs=${sw.elapsedMilliseconds} error=${e.runtimeType}');
    } finally {
      _loading = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
