import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../favorites/domain/favorite_ref.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/widgets/product_video_badge.dart';
import '../../tv_market/widgets/tv_shop_photo_gallery.dart' show precacheCardCovers;
import '../data/gold_deps.dart';
import '../data/gold_market_stats.dart';
import '../data/gold_showcase_feed.dart';
import '../gold_labels.dart';
import '../gold_nav.dart';
import '../gold_theme.dart';
import '../widgets/gold_widgets.dart';

/// «Тилла бозори» 2-экран — витрина (эга 2026-12-18, тасдиқланган расм).
///
/// Бўлимлар ВЕРТИКАЛ (босилган бўлимдан бошлаб; пастда кейинги бўлим карточкаси қисман кўринади), бўлим ичида
/// эълонлар ГОРИЗОНТАЛ катта расмда. Ҳар эълонда: ном, «3,24 г · 585 · Циркон» (D13), нарх, ❤, → (батафсил).
/// Чип «Сирғалар 1/10» = бўлим тартиби / бўлимлар сони (INFERRED, аудит §4-9). Кейинги бўлим карточкасидаги
/// «… сўмдан» — сервер статистикаси `market_stats/gold` (D14); йўқ бўлса — қатор кўрсатилмайди.
/// Маълумот: [GoldCategoryFeed] (мавжуд ҳалқа пейжери), ялқов ва саҳифалаб; real-time тингловчи йўқ.
/// Тепада қизил «+» ([GoldAddButton], эга 2026-12-18 2-тур) — форма кўринаётган бўлим билан, тафсилотлар қадамидан.
class GoldShowcaseScreen extends StatefulWidget {
  const GoldShowcaseScreen({super.key, required this.initialCategory, this.deps = GoldDeps.live});

  final String initialCategory;
  final GoldDeps deps;

  /// Стекдаги витрина экранлари сони («Яна дизайнлар» витринага ҚАЙТИШИ учун, [goldMoreDesigns]).
  static int liveCount = 0;

  @override
  State<GoldShowcaseScreen> createState() => _GoldShowcaseScreenState();
}

class _GoldShowcaseScreenState extends State<GoldShowcaseScreen> {
  late MarketTaxonomy? _taxonomy = widget.deps.cachedTaxonomy;
  GoldMarketStats _stats = GoldMarketStats.empty;
  late List<String> _ids = goldCategoryIds(_taxonomy);
  late int _index = _ids.indexOf(widget.initialCategory).clamp(0, _ids.length - 1);
  late final PageController _vertical = PageController(initialPage: _index);
  late final GeoScope _scope = widget.deps.geoScope();
  final Map<String, GoldCategoryFeed> _feeds = {};

  @override
  void initState() {
    super.initState();
    GoldShowcaseScreen.liveCount++;
    if (_taxonomy == null) _loadTaxonomy();
    _loadStats();
  }

  @override
  void dispose() {
    GoldShowcaseScreen.liveCount--;
    for (final f in _feeds.values) {
      f.dispose();
    }
    _vertical.dispose();
    super.dispose();
  }

  Future<void> _loadTaxonomy() async {
    try {
      final t = await widget.deps.taxonomy();
      if (!mounted) return;
      final current = _ids[_index];
      final ids = goldCategoryIds(t);
      setState(() {
        _taxonomy = t;
        // Тартиб/рўйхат ўзгарса ҳам жорий бўлим сақланади.
        if (ids.contains(current)) {
          _ids = ids;
          final i = ids.indexOf(current);
          if (i != _index) {
            _index = i;
            if (_vertical.hasClients) _vertical.jumpToPage(i);
          }
        }
      });
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_TAXONOMY_LOAD_FAILED: ${e.runtimeType}');
    }
  }

  Future<void> _loadStats() async {
    final s = await widget.deps.stats();
    if (mounted) setState(() => _stats = s);
  }

  GoldCategoryFeed _feedFor(String id) =>
      _feeds.putIfAbsent(id, () => GoldCategoryFeed(category: id, source: widget.deps.listings, scope: _scope));

  void _goTo(int i) {
    if (i < 0 || i >= _ids.length) return;
    _vertical.animateToPage(i, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final deps = widget.deps;
    return GoldMarketTheme(
      child: Scaffold(
        backgroundColor: GoldDark.bg,
        appBar: GoldTopBar(
          title: context.tr('home_module_gold_market'),
          onSearch: () => openGoldSearch(context, deps: deps),
          onFavorites: () => openGoldSelected(context, deps: deps),
          favorites: deps.favorites,
          // Эга 2026-12-18 (2-тур): 1-экрандаги қизил «+» витринада ҳам — шу пайт КЎРИНАЁТГАН бўлим танланган ҳолда.
          trailing: GoldAddButton(onTap: () => openGoldAdd(context, category: _ids[_index], deps: deps)),
        ),
        body: PageView.builder(
          key: const ValueKey('gold-showcase-categories'),
          controller: _vertical,
          scrollDirection: Axis.vertical,
          itemCount: _ids.length,
          onPageChanged: (i) => setState(() => _index = i),
          itemBuilder: (context, i) {
            final id = _ids[i];
            final next = i + 1 < _ids.length ? _ids[i + 1] : null;
            return _CategorySection(
              key: ValueKey('gold-section-$id'),
              id: id,
              position: i + 1,
              total: _ids.length,
              taxonomy: _taxonomy,
              feed: _feedFor(id),
              deps: deps,
              nextId: next,
              nextMinPrice: next == null ? null : _stats.minPriceOf(next),
              onNext: () => _goTo(i + 1),
            );
          },
        ),
      ),
    );
  }
}

class _CategorySection extends StatefulWidget {
  const _CategorySection({
    super.key,
    required this.id,
    required this.position,
    required this.total,
    required this.taxonomy,
    required this.feed,
    required this.deps,
    required this.nextId,
    required this.nextMinPrice,
    required this.onNext,
  });

  final String id;
  final int position;
  final int total;
  final MarketTaxonomy? taxonomy;
  final GoldCategoryFeed feed;
  final GoldDeps deps;
  final String? nextId;
  final int? nextMinPrice;
  final VoidCallback onNext;

  @override
  State<_CategorySection> createState() => _CategorySectionState();
}

class _CategorySectionState extends State<_CategorySection> {
  final PageController _pages = PageController();
  int _page = 0;

  @override
  void initState() {
    super.initState();
    // Ялқов: бўлим кўринганда биринчи саҳифа.
    widget.feed.ensureStarted();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _onPage(int i, List<TvShopItem> items, double width) {
    setState(() => _page = i);
    final feed = widget.feed;
    if (i >= items.length - 3 && feed.hasMore) feed.loadMore();
    // Кейинги расм олдиндан (бир марта юкланади — диск/хотира кеши).
    if (i + 1 < items.length) precacheCardCovers(context, [items[i + 1].coverPhotoUrl], width, count: 1);
  }

  void _open(TvShopItem item) => openGoldItem(context, item, deps: widget.deps, pool: widget.feed.items);

  Widget _chip() {
    final name = goldCategoryLabel(context, widget.id, taxonomy: widget.taxonomy);
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 3, 12, 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: GoldDark.gold, width: 1.4),
        color: const Color(0x22F2C14E),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipOval(
            child: SizedBox.square(
              dimension: 22,
              child: GoldNetImage(url: goldCategoryImage(widget.id, taxonomy: widget.taxonomy), maxDecode: 96),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: GoldDark.gold, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
          Container(width: 1, height: 14, margin: const EdgeInsets.symmetric(horizontal: 8), color: GoldDark.gold),
          Text(
            '${widget.position}/${widget.total}',
            key: ValueKey('gold-cat-index-${widget.id}'),
            style: const TextStyle(color: GoldDark.ink, fontWeight: FontWeight.w800, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _state(Widget child) => Center(child: Padding(padding: const EdgeInsets.all(24), child: child));

  Widget _itemPage(TvShopItem item, MarketTaxonomy? taxonomy) {
    final summary = goldSummaryLine(context, item.attrs, taxonomy: taxonomy);
    final price = item.priceLabel(context.tr);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              key: ValueKey('gold-item-photo-${item.id}'),
              onTap: () => _open(item),
              child: GoldNetImage(url: item.coverPhotoUrl, placeholderUrl: item.thumbAt(0)),
            ),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.45, 1],
                    colors: [Color(0x00070605), Color(0xE6070605)],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: GoldHeart(
                favorite: FavoriteRef.fromShopItem(item),
                controller: widget.deps.favorites,
                onAdded: () => avaGuideGoldHeartTip(context, widget.deps),
              ),
            ),
            if (item.video != null)
              Positioned(left: 10, top: 12, child: ProductVideoBadge.ref(item.video!)),
            Positioned(
              left: 14,
              right: 12,
              bottom: 12,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: GoldDark.ink, fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        if (summary.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              summary,
                              key: ValueKey('gold-summary-${item.id}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: GoldDark.gold, fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        if (price.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                price,
                                key: ValueKey('gold-price-${item.id}'),
                                style: const TextStyle(color: GoldDark.ink, fontSize: 27, fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  GoldArrowButton(
                    key: ValueKey('gold-open-${item.id}'),
                    tooltip: context.tr('gold_open_item'),
                    onTap: () => _open(item),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pager() {
    final feed = widget.feed;
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final items = feed.items;
        if (items.isEmpty) {
          if (feed.error != null && !feed.loading) {
            return _state(Column(mainAxisSize: MainAxisSize.min, children: [
              Text(context.tr('gold_load_failed'),
                  textAlign: TextAlign.center, style: const TextStyle(color: GoldDark.muted, fontSize: 14)),
              const SizedBox(height: 8),
              TextButton(
                key: ValueKey('gold-retry-${widget.id}'),
                onPressed: feed.loadMore,
                child: Text(context.tr('gold_retry'), style: const TextStyle(color: GoldDark.gold)),
              ),
            ]));
          }
          if (feed.isEmpty) {
            // Бўлим йўриқномаси (эга 2026-12-20, G2): бўш бўлим — кейинги бўлимга ўтиш маслаҳати (бир марта).
            avaGuideTip(context, AvaGuideSections.gold, AvaGuideTriggers.gdEmpty,
                actions: {if (widget.nextId != null) AvaGuideActions.next: widget.onNext});
            return _state(Column(key: ValueKey('gold-empty-${widget.id}'), mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.diamond_outlined, color: GoldDark.goldDeep, size: 44),
              const SizedBox(height: 10),
              Text(context.tr('gold_empty_category'),
                  textAlign: TextAlign.center, style: const TextStyle(color: GoldDark.muted, fontSize: 15)),
            ]));
          }
          return _state(const CircularProgressIndicator(color: GoldDark.gold));
        }
        final page = _page.clamp(0, items.length - 1);
        return LayoutBuilder(builder: (context, c) {
          return Column(
            children: [
              Expanded(
                child: PageView.builder(
                  key: ValueKey('gold-pager-${widget.id}'),
                  controller: _pages,
                  itemCount: items.length,
                  onPageChanged: (i) => _onPage(i, items, c.maxWidth - 24),
                  itemBuilder: (_, i) => _itemPage(items[i], widget.taxonomy),
                ),
              ),
              const SizedBox(height: 10),
              GoldDots(count: items.length, index: page),
            ],
          );
        });
      },
    );
  }

  Widget _nextCard(String nextId, double height) {
    final name = goldCategoryLabel(context, nextId, taxonomy: widget.taxonomy);
    final sub = goldCategorySubtitle(context, nextId, taxonomy: widget.taxonomy);
    final min = widget.nextMinPrice;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: GoldFrame(
          radius: 18,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('gold-next-$nextId'),
              onTap: widget.onNext,
              child: Stack(
                children: [
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: height * 1.15,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => const LinearGradient(
                        colors: [Color(0x00000000), Color(0xFF000000)],
                        stops: [0, 0.35],
                      ).createShader(r),
                      child: GoldNetImage(url: goldCategoryImage(nextId, taxonomy: widget.taxonomy), maxDecode: 320),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 0, 10),
                    child: FractionallySizedBox(
                      widthFactor: 0.66,
                      alignment: Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(name,
                                style: const TextStyle(color: GoldDark.ink, fontSize: 24, fontWeight: FontWeight.w800)),
                          ),
                          if (sub.isNotEmpty)
                            Text(sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: GoldDark.muted, fontSize: 12.5)),
                          if (min != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  context.tr('gold_from_price').replaceAll('{price}', formatPrice(min)),
                                  key: ValueKey('gold-from-$nextId'),
                                  style: const TextStyle(color: GoldDark.ink, fontSize: 18, fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: GoldArrowButton(tooltip: context.tr('gold_next_category'), onTap: widget.onNext, size: 38),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = goldCategoryLabel(context, widget.id, taxonomy: widget.taxonomy);
    final sub = goldCategorySubtitle(context, widget.id, taxonomy: widget.taxonomy);
    return LayoutBuilder(builder: (context, c) {
      final compact = c.maxHeight < 560;
      final nextH = (c.maxHeight * 0.17).clamp(84.0, 124.0);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(14, 6, 14, 0), child: _chip()),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: GoldDark.ink, fontSize: compact ? 24 : 30, fontWeight: FontWeight.w800, height: 1.1),
            ),
          ),
          if (sub.isNotEmpty && !compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
              child: Text(sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: GoldDark.muted, fontSize: 14.5)),
            ),
          const SizedBox(height: 10),
          Expanded(child: _pager()),
          if (widget.nextId != null) _nextCard(widget.nextId!, nextH) else const SizedBox(height: 14),
        ],
      );
    });
  }
}
