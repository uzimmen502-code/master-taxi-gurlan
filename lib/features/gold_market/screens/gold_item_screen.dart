import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../favorites/domain/favorite_ref.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/screens/product_clip_player_screen.dart' show openProductClip;
import '../../tv_market/services/shop_stats_recorder.dart';
import '../../tv_market/widgets/product_video_badge.dart';
import '../../tv_market/widgets/shop_complaint_sheet.dart';
import '../../tv_market/widgets/tv_shop_photo_gallery.dart' show openTvShopPhotoGallery;
import '../data/gold_deps.dart';
import '../data/gold_showcase_feed.dart';
import '../gold_labels.dart';
import '../gold_nav.dart';
import '../gold_theme.dart';
import '../widgets/gold_widgets.dart';

/// «Тилла бозори» 3-экран — батафсил (эга 2026-12-18, тасдиқланган расм).
///
/// «Тилла бозори › Сирғалар», катта галерея (960 px; босилса тўлиқ экран, pinch-зум — 1600 px `photoZoom`, бўлмаса
/// 960), нуқталар, ❤ (алоҳида «Танлаш» тугмаси ЙЎҚ — юракча солиштиришга қўшади, §8), Проба / Вазн / Тош, нарх,
/// ном ва тавсиф, ▶ 10 с видео (мавжуд плеер), «Вариантлар (дизайн)» = шу бўлимнинг бошқа фаол эълонлари (D15),
/// «сотувчи киритган, AVA текширмаган» изоҳи, шикоят (мавжуд варақ), пастда «Сотувчи билан боғланиш» → 5-экран.
/// Очилганда эълон қайта ўқилади: сотилган/архив/ўчирилган — «Бу маҳсулот энди сотувда эмас».
class GoldItemScreen extends StatefulWidget {
  const GoldItemScreen({super.key, required this.item, this.deps = GoldDeps.live, this.pool = const []});

  final TvShopItem item;
  final GoldDeps deps;

  /// Витринада шу бўлимдан аллақачон юкланган эълонлар («Вариантлар» учун, янги ўқишсиз). Бўш — бўлимнинг биринчи
  /// саҳифаси ўзи юкланади ([GoldCategoryFeed]).
  final List<TvShopItem> pool;

  @override
  State<GoldItemScreen> createState() => _GoldItemScreenState();
}

class _GoldItemScreenState extends State<GoldItemScreen> {
  late TvShopItem _item = widget.item;
  late bool _available = widget.item.isActive;
  late MarketTaxonomy? _taxonomy = widget.deps.cachedTaxonomy;
  final PageController _gallery = PageController();
  int _photo = 0;
  GoldCategoryFeed? _feed;

  @override
  void initState() {
    super.initState();
    _refresh().whenComplete(_guideTip);
    if (_taxonomy == null) _loadTaxonomy();
    if (_poolVariants(widget.pool).isEmpty && widget.item.category.isNotEmpty) {
      _feed = GoldCategoryFeed(
        category: widget.item.category,
        source: widget.deps.listings,
        scope: widget.deps.geoScope(),
        firstPage: 12,
      )..ensureStarted();
    }
  }

  @override
  void dispose() {
    _gallery.dispose();
    _feed?.dispose();
    super.dispose();
  }

  /// Бўлим йўриқномаси (эга 2026-12-20, G2): сотувда — «сотувчи киритган, AVA текширмаган» (+ сотувчи билан
  /// боғланиш); сотувдан чиққан — бошқа дизайнларга қаранг. Ҳолат — мавжуд янгилашдан (янги ўқиш йўқ).
  void _guideTip() {
    if (!mounted) return;
    if (_available) {
      avaGuideTip(context, AvaGuideSections.gold, AvaGuideTriggers.gdItem,
          actions: {AvaGuideActions.contact: () => openGoldSeller(context, _item, deps: widget.deps)});
    } else {
      avaGuideTip(context, AvaGuideSections.gold, AvaGuideTriggers.gdSold);
    }
  }

  Future<void> _loadTaxonomy() async {
    try {
      final t = await widget.deps.taxonomy();
      if (mounted) setState(() => _taxonomy = t);
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_TAXONOMY_LOAD_FAILED: ${e.runtimeType}');
    }
  }

  /// Эълоннинг янги ҳолати (битта ўқиш): рўйхатдаги нусха эски бўлиши мумкин (сотилган/архив). Тармоқ хатосида —
  /// қўлдаги нусха (рўйхатлар фақат фаолини беради).
  Future<void> _refresh() async {
    try {
      final fresh = await widget.deps.item(widget.item.id);
      if (!mounted) return;
      setState(() {
        if (fresh == null) {
          _available = false;
        } else {
          _item = fresh;
          _available = fresh.isActive;
        }
      });
      // Сотувчи статистикаси — мавжуд тафсилот экранидаги каби (фақат фаол, сервер тасдиқлаган).
      if (fresh != null && fresh.isActive && fresh.ownerPhone.isNotEmpty) {
        ShopStatsRecorder.productView(ownerPhone: fresh.ownerPhone, itemId: fresh.id, source: 'market');
      }
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_ITEM_REFRESH_FAILED item=${widget.item.id} error=${e.runtimeType}');
    }
  }

  List<TvShopItem> _poolVariants(Iterable<TvShopItem> pool) => [
        for (final i in pool)
          if (i.id != widget.item.id && i.isActive && i.category == widget.item.category) i,
      ];

  Future<void> _openZoom(int i) {
    final item = _item;
    final urls = [for (var k = 0; k < item.displayPhotos.length; k++) item.zoomAt(k)];
    return openTvShopPhotoGallery(context, urls: urls, initialIndex: i);
  }

  Future<void> _openVideo() async {
    final v = _item.video;
    if (v == null) return;
    await openProductClip(context, clipId: v.clipId, title: _item.title, priceText: _item.priceLabel(context.tr));
  }

  Widget _gallerySection(double width) {
    final item = _item;
    final photos = item.displayPhotos;
    final h = width * 0.92;
    return Column(
      children: [
        SizedBox(
          height: h,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (photos.isEmpty)
                const GoldNetImage(url: '')
              else
                PageView.builder(
                  key: const ValueKey('gold-gallery'),
                  controller: _gallery,
                  itemCount: photos.length,
                  onPageChanged: (i) => setState(() => _photo = i),
                  itemBuilder: (_, i) => GestureDetector(
                    key: ValueKey('gold-gallery-$i'),
                    onTap: () => _openZoom(i),
                    child: GoldNetImage(url: photos[i], placeholderUrl: item.thumbAt(i)),
                  ),
                ),
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.7, 1],
                      colors: [Color(0x00070605), Color(0xFF070605)],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 14,
                child: GoldHeart(
                  favorite: FavoriteRef.fromShopItem(item),
                  controller: widget.deps.favorites,
                  onAdded: () => avaGuideGoldHeartTip(context, widget.deps),
                ),
              ),
              if (item.video != null)
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: ProductVideoBadge.ref(item.video!, key: const ValueKey('gold-video'), onTap: _openVideo),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        GoldDots(count: photos.length, index: _photo),
      ],
    );
  }

  Widget _rowCell(String key, IconData icon, String label, String value) => Expanded(
        child: Row(
          key: ValueKey(key),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: GoldDark.gold, size: 24),
            const SizedBox(width: 6),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, maxLines: 1, style: const TextStyle(color: GoldDark.muted, fontSize: 12.5)),
                  Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: GoldDark.ink, fontSize: 15, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _divider() => Container(width: 1, height: 30, color: GoldDark.line);

  Widget _detailRow() {
    final v = goldDetailValues(context, _item.attrs, taxonomy: _taxonomy);
    return GoldFrame(
      key: const ValueKey('gold-detail-row'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Row(children: [
          _rowCell('gold-row-purity', Icons.layers_outlined, context.tr('gold_row_purity'), v.purity),
          _divider(),
          _rowCell('gold-row-weight', Icons.scale_outlined, context.tr('gold_row_weight'), v.weight),
          _divider(),
          _rowCell('gold-row-stone', Icons.diamond_outlined, context.tr('gold_row_stone'), v.stone),
        ]),
      ),
    );
  }

  Widget _variants(List<TvShopItem> list) {
    return GoldFrame(
      key: const ValueKey('gold-variants'),
      radius: 18,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('gold_variants'),
                style: const TextStyle(color: GoldDark.ink, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, i) {
                  final v = list[i];
                  return InkWell(
                    key: ValueKey('gold-variant-${v.id}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => openGoldItem(context, v, deps: widget.deps, pool: [_item, ...list]),
                    child: Container(
                      width: 84,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: GoldDark.goldDeep, width: 1.2),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: GoldNetImage(url: v.thumbAt(0), maxDecode: 320),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _unavailable() => Center(
        key: const ValueKey('gold-not-for-sale'),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.do_not_disturb_alt_rounded, color: GoldDark.goldDeep, size: 48),
            const SizedBox(height: 12),
            Text(context.tr('gold_not_for_sale'),
                textAlign: TextAlign.center, style: const TextStyle(color: GoldDark.ink, fontSize: 16)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final deps = widget.deps;
    final price = item.priceLabel(context.tr);
    return GoldMarketTheme(
      child: Scaffold(
        backgroundColor: GoldDark.bg,
        appBar: GoldTopBar(
          title: context.tr('home_module_gold_market'),
          crumb: item.category.isEmpty ? null : goldCategoryLabel(context, item.category, taxonomy: _taxonomy),
          onSearch: () => openGoldSearch(context, deps: deps),
          onFavorites: () => openGoldSelected(context, deps: deps),
          favorites: deps.favorites,
        ),
        body: !_available
            ? _unavailable()
            : LayoutBuilder(builder: (context, c) {
                return ListenableBuilder(
                  listenable: _feed ?? const _NoListen(),
                  builder: (context, _) {
                    final variants = _poolVariants(widget.pool.isNotEmpty ? widget.pool : (_feed?.items ?? const []));
                    return ListView(
                      key: const ValueKey('gold-item-body'),
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        _gallerySection(c.maxWidth),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _detailRow(),
                              if (price.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 14),
                                  child: Text(price,
                                      key: const ValueKey('gold-item-price'),
                                      style: const TextStyle(
                                          color: GoldDark.ink, fontSize: 30, fontWeight: FontWeight.w800)),
                                ),
                              const SizedBox(height: 6),
                              Text(item.title,
                                  style: const TextStyle(color: GoldDark.ink, fontSize: 17, fontWeight: FontWeight.w700)),
                              if (item.description.trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(item.description.trim(),
                                      style: const TextStyle(color: GoldDark.muted, fontSize: 14, height: 1.35)),
                                ),
                              const SizedBox(height: 12),
                              GoldStatusNote(
                                key: const ValueKey('gold-seller-note'),
                                text: context.tr('gold_seller_entered_note'),
                                icon: Icons.verified_user_outlined,
                              ),
                              if (variants.isNotEmpty) ...[
                                const SizedBox(height: 16),
                                _variants(variants.take(12).toList()),
                              ],
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  key: const ValueKey('gold-report'),
                                  onPressed: () => showShopComplaintSheet(
                                    context,
                                    targetType: 'shop_item',
                                    targetId: item.id,
                                    submit: deps.submitComplaint,
                                  ),
                                  icon: const Icon(Icons.flag_outlined, size: 18, color: GoldDark.muted),
                                  label: Text(context.tr('ad_report_title'),
                                      style: const TextStyle(color: GoldDark.muted)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                );
              }),
        bottomNavigationBar: !_available
            ? null
            : SafeArea(
                minimum: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                child: GoldPillButton(
                  key: const ValueKey('gold-contact'),
                  label: context.tr('gold_contact_seller'),
                  icon: Icons.storefront_outlined,
                  onTap: () => openGoldSeller(context, item, deps: deps),
                ),
              ),
      ),
    );
  }
}

/// Тингловчисиз [Listenable] (вариантлар манбаи рўйхат бўлганда).
class _NoListen implements Listenable {
  const _NoListen();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
