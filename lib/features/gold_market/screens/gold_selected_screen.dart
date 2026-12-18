import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../favorites/domain/favorite_ref.dart';
import '../../favorites/favorites_controller.dart';
import '../../favorites/screens/favorites_screen.dart' show FavoriteAvailability, favoriteAvailabilityOf;
import '../../markets/domain/market_taxonomy.dart';
import '../../tv_market/domain/price_unit.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/widgets/tv_shop_photo_gallery.dart' show openTvShopPhotoGallery;
import '../data/gold_deps.dart';
import '../domain/gold_market.dart';
import '../gold_labels.dart';
import '../gold_nav.dart';
import '../gold_theme.dart';
import '../widgets/gold_widgets.dart';

/// «Тилла бозори» 4-экран — «Танланган дизайнлар (N)» (эга 2026-12-18, тасдиқланган расм).
///
/// Манба — мавжуд ❤ (D10: `users/{uid}/favorites`, фақат `market == gold`; янги коллекция йўқ). Манба ҳужжатлари
/// ФАҚАТ шу экран очилганда ўқилади (мавжуд [FavoritesController.fetchSources]); сотилган/архив/ўчирилган —
/// «Мавжуд эмас» (мавжуд `favoriteSourceAvailable`). 3+2 тўр, катта расм (~70 %), вазн, нарх, × (танловдан
/// чиқариш). Расм босилса — катталашади. «Дизайнни солиштириш» → 2 тасини танлаш → ёнма-ён; ҳар карточкада
/// «Шу маҳсулотни танлаш» → 5-экран. «Яна дизайнлар» → витрина (танловлар ❤ да сақланади). Тож / «энг яхши» /
/// тавсия белгилари ЙЎҚ (§9).
class GoldSelectedScreen extends StatefulWidget {
  const GoldSelectedScreen({super.key, this.deps = GoldDeps.live});

  final GoldDeps deps;

  @override
  State<GoldSelectedScreen> createState() => _GoldSelectedScreenState();
}

class _GoldSelectedScreenState extends State<GoldSelectedScreen> {
  FavoritesController get _c => widget.deps.fav;

  final Map<String, Map<String, dynamic>?> _sources = {};
  final Set<String> _requested = {};
  late MarketTaxonomy? _taxonomy = widget.deps.cachedTaxonomy;

  /// Солиштиришга белгиланганлар (❤ калитлари; кўпи 2 та). Экранлар алмашганда сақланади (шу экран ҳолати).
  List<String> _picked = const [];
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _c.ensureStarted();
    _c.addListener(_fetchMissing);
    _fetchMissing();
    if (_taxonomy == null) _loadTaxonomy();
  }

  @override
  void dispose() {
    _c.removeListener(_fetchMissing);
    super.dispose();
  }

  Future<void> _loadTaxonomy() async {
    try {
      final t = await widget.deps.taxonomy();
      if (mounted) setState(() => _taxonomy = t);
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_TAXONOMY_LOAD_FAILED: ${e.runtimeType}');
    }
  }

  List<FavoriteRef> get _gold => [
        for (final f in _c.items)
          if (f.collection == FavoriteCollections.tvShopItems && isGoldMarket(f.market) && _c.isFavorite(f.key)) f,
      ];

  /// Янги пайдо бўлган (ёки аввал тармоқ хатоси бўлган) ❤ учунгина ўқиш (мавжуд «Танланганлар» экрани каби).
  Future<void> _fetchMissing() async {
    final missing = _gold.where((f) => !_requested.contains(f.key) && f.isValid).toList();
    if (missing.isEmpty) return;
    _requested.addAll(missing.map((f) => f.key));
    final got = await _c.fetchSources(missing);
    if (!mounted) return;
    setState(() {
      _sources.addAll(got);
      for (final f in missing) {
        if (!got.containsKey(f.key)) _requested.remove(f.key);
      }
    });
  }

  FavoriteAvailability _state(FavoriteRef f) => favoriteAvailabilityOf(f.key, _sources);

  TvShopItem? _itemOf(FavoriteRef f) {
    if (_state(f) != FavoriteAvailability.available) return null;
    final d = _sources[f.key];
    if (d == null) return null;
    try {
      return TvShopItem.fromMap(f.itemId, d);
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_SELECTED_PARSE_FAILED item=${f.itemId} error=${e.runtimeType}');
      return null;
    }
  }

  List<String> _availableKeys() => [
        for (final f in _gold)
          if (_itemOf(f) != null) f.key,
      ];

  Future<void> _remove(FavoriteRef f) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.tr('fav_toggle_failed');
    setState(() => _picked = [for (final p in _picked) if (p != f.key) p]);
    final ok = await _c.remove(f.key);
    if (!ok && mounted) messenger.showSnackBar(SnackBar(content: Text(failed)));
  }

  void _togglePick(FavoriteRef f) {
    if (_itemOf(f) == null) return;
    setState(() => _picked = goldTogglePick(_picked, f.key));
    if (_picked.length == 2) _openCompare();
  }

  void _compare() {
    final avail = _availableKeys();
    if (avail.length < 2) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.tr('gold_compare_need_two'))));
      return;
    }
    // Мавжуд бўлмай қолганлар танловдан тушади.
    final kept = [for (final p in _picked) if (avail.contains(p)) p];
    if (avail.length == 2) {
      setState(() => _picked = avail);
      _openCompare();
      return;
    }
    if (kept.length == 2) {
      setState(() => _picked = kept);
      _openCompare();
      return;
    }
    setState(() {
      _picked = kept;
      _picking = true;
    });
  }

  Future<void> _openCompare() async {
    final byKey = {for (final f in _gold) f.key: _itemOf(f)};
    final a = byKey[_picked.first];
    final b = _picked.length > 1 ? byKey[_picked[1]] : null;
    if (a == null || b == null) return;
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'gold/compare'),
      builder: (_) => GoldCompareScreen(a: a, b: b, deps: widget.deps, taxonomy: _taxonomy),
    ));
  }

  void _moreDesigns() {
    var category = kGoldCategoryIds.first;
    for (final f in _gold) {
      final c = _itemOf(f)?.category ?? '';
      if (c.isNotEmpty) {
        category = c;
        break;
      }
    }
    goldMoreDesigns(context, category: category, deps: widget.deps);
  }

  Future<void> _zoom(FavoriteRef f, TvShopItem? item) {
    final urls = item == null
        ? [f.photoUrl]
        : [for (var k = 0; k < item.displayPhotos.length; k++) item.zoomAt(k)];
    return openTvShopPhotoGallery(context, urls: urls);
  }

  String _price(FavoriteRef f, TvShopItem? item) {
    if (item != null) return item.priceLabel(context.tr);
    final p = f.price;
    return p == null || p <= 0 ? '' : formatOfferPrice(p, PriceUnit.fromWire(f.priceUnit), context.tr);
  }

  Widget _card(FavoriteRef f) {
    final state = _state(f);
    final unavailable = state == FavoriteAvailability.unavailable;
    final item = _itemOf(f);
    final picked = _picked.contains(f.key);
    final weight = item == null ? null : goldSummaryParts(item.attrs).weight;
    final price = unavailable ? '' : _price(f, item);
    final photo = item?.coverPhotoUrl ?? f.photoUrl;
    return GoldFrame(
      key: ValueKey('gold-sel-${f.key}'),
      radius: 16,
      highlighted: picked,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 7,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  key: ValueKey('gold-sel-photo-${f.key}'),
                  onTap: _picking ? () => _togglePick(f) : () => _zoom(f, item),
                  child: Opacity(
                    opacity: unavailable ? 0.35 : 1,
                    child: GoldNetImage(url: photo, placeholderUrl: item?.thumbAt(0) ?? ''),
                  ),
                ),
                if (unavailable)
                  Center(
                    child: Container(
                      key: ValueKey('gold-unavailable-${f.key}'),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: const Color(0xCC000000), borderRadius: BorderRadius.circular(8)),
                      child: Text(context.tr('fav_unavailable'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: GoldDark.ink, fontWeight: FontWeight.w700, fontSize: 12)),
                    ),
                  ),
                if (_picking && !unavailable)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Icon(
                      picked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                      key: ValueKey('gold-pick-${f.key}'),
                      color: picked ? GoldDark.gold : GoldDark.ink,
                      size: 24,
                    ),
                  ),
                Positioned(
                  right: 4,
                  top: 4,
                  child: Tooltip(
                    message: context.tr('gold_remove_selected'),
                    child: InkResponse(
                      key: ValueKey('gold-remove-${f.key}'),
                      radius: 18,
                      onTap: () => _remove(f),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0x88000000),
                          border: Border.all(color: GoldDark.ink, width: 1.4),
                        ),
                        child: const Icon(Icons.close_rounded, color: GoldDark.ink, size: 17),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: InkWell(
              onTap: item == null
                  ? null
                  : (_picking ? () => _togglePick(f) : () => openGoldItem(context, item, deps: widget.deps)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (weight != null)
                      _infoLine(Icons.scale_outlined, '$weight ${context.tr('gold_unit_g')}', ValueKey('gold-sel-weight-${f.key}')),
                    if (price.isNotEmpty) _infoLine(Icons.payments_outlined, price, ValueKey('gold-sel-price-${f.key}')),
                    if (weight == null && price.isEmpty)
                      Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: GoldDark.muted, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoLine(IconData icon, String text, Key key) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: [
          Icon(icon, color: GoldDark.gold, size: 15),
          const SizedBox(width: 4),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(text, key: key,
                  style: const TextStyle(color: GoldDark.ink, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      );

  Widget _grid(List<FavoriteRef> list) {
    final rows = goldGridRows(list.length);
    final out = <Widget>[];
    var i = 0;
    for (final n in rows) {
      final row = list.sublist(i, i + n);
      i += n;
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SizedBox(
          height: n >= 3 ? 214 : 226,
          child: Row(children: [
            for (var k = 0; k < row.length; k++) ...[
              if (k > 0) const SizedBox(width: 9),
              Expanded(child: _card(row[k])),
            ],
          ]),
        ),
      ));
    }
    return Column(key: const ValueKey('gold-sel-grid'), children: out);
  }

  @override
  Widget build(BuildContext context) {
    final deps = widget.deps;
    return GoldMarketTheme(
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final list = _gold;
          final n = _c.countForMarket(kGoldMarketId);
          return Scaffold(
            backgroundColor: GoldDark.bg,
            appBar: GoldTopBar(
              title: context.tr('gold_selected_title_n').replaceAll('{n}', '$n'),
              onFavorites: () {},
              favorites: deps.favorites,
            ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
              children: [
                Text(context.tr('gold_selected_title'),
                    style: const TextStyle(color: GoldDark.ink, fontSize: 28, fontWeight: FontWeight.w800, height: 1.1)),
                const SizedBox(height: 4),
                Text(context.tr('gold_selected_sub'), style: const TextStyle(color: GoldDark.muted, fontSize: 15)),
                const SizedBox(height: 14),
                if (_picking)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          context.tr('gold_compare_pick').replaceAll('{n}', '${_picked.length}'),
                          key: const ValueKey('gold-pick-hint'),
                          style: const TextStyle(color: GoldDark.gold, fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('gold-pick-cancel'),
                        onPressed: () => setState(() {
                          _picking = false;
                          _picked = const [];
                        }),
                        child: Text(context.tr('cancel'), style: const TextStyle(color: GoldDark.muted)),
                      ),
                    ]),
                  ),
                if (list.isEmpty)
                  Padding(
                    key: const ValueKey('gold-sel-empty'),
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Column(children: [
                      const Icon(Icons.favorite_border_rounded, color: GoldDark.goldDeep, size: 48),
                      const SizedBox(height: 12),
                      Text(context.tr('gold_selected_empty'),
                          textAlign: TextAlign.center, style: const TextStyle(color: GoldDark.muted, fontSize: 15)),
                    ]),
                  )
                else
                  _grid(list),
              ],
            ),
            bottomNavigationBar: SafeArea(
              minimum: const EdgeInsets.fromLTRB(14, 6, 14, 10),
              child: Row(children: [
                Expanded(
                  child: GoldPillButton(
                    key: const ValueKey('gold-compare'),
                    label: context.tr('gold_compare'),
                    icon: Icons.balance_rounded,
                    primary: false,
                    onTap: list.isEmpty ? null : _compare,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GoldPillButton(
                    key: const ValueKey('gold-more'),
                    label: context.tr('gold_more_designs'),
                    icon: Icons.grid_view_rounded,
                    onTap: _moreDesigns,
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}

/// Иккита дизайн ёнма-ён катта расмда (4-экран «Дизайнни солиштириш»). Ҳар карточкада «Шу маҳсулотни танлаш» —
/// якуний танлов → 5-экран (сотувчи). «Энг яхши»/тавсия белгиси йўқ.
class GoldCompareScreen extends StatelessWidget {
  const GoldCompareScreen({super.key, required this.a, required this.b, this.deps = GoldDeps.live, this.taxonomy});

  final TvShopItem a;
  final TvShopItem b;
  final GoldDeps deps;
  final MarketTaxonomy? taxonomy;

  Widget _side(BuildContext context, TvShopItem item) {
    final v = goldDetailValues(context, item.attrs, taxonomy: taxonomy);
    final price = item.priceLabel(context.tr);
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: '$label: ', style: const TextStyle(color: GoldDark.muted)),
              TextSpan(text: value, style: const TextStyle(color: GoldDark.ink, fontWeight: FontWeight.w700)),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        );
    return GoldFrame(
      key: ValueKey('gold-compare-${item.id}'),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 3 / 4,
            child: GestureDetector(
              onTap: () => openTvShopPhotoGallery(
                context,
                urls: [for (var k = 0; k < item.displayPhotos.length; k++) item.zoomAt(k)],
              ),
              child: GoldNetImage(url: item.coverPhotoUrl, placeholderUrl: item.thumbAt(0)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Икки карточка бир хил баландликда бўлсин — ном доим 2 қатор жой олади.
                SizedBox(
                  height: 38,
                  child: Text(item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: GoldDark.ink, fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.25)),
                ),
                line(context.tr('gold_row_weight'), v.weight),
                line(context.tr('gold_row_purity'), v.purity),
                line(context.tr('gold_row_stone'), v.stone),
                if (price.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(price,
                          style: const TextStyle(color: GoldDark.ink, fontSize: 19, fontWeight: FontWeight.w800)),
                    ),
                  ),
                const SizedBox(height: 10),
                GoldPillButton(
                  key: ValueKey('gold-choose-${item.id}'),
                  label: context.tr('gold_choose_this'),
                  icon: null,
                  height: 50,
                  fontSize: 13,
                  onTap: () => openGoldSeller(context, item, deps: deps),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GoldMarketTheme(
      child: Scaffold(
        backgroundColor: GoldDark.bg,
        appBar: GoldTopBar(
          title: context.tr('gold_compare_title'),
          onFavorites: () => Navigator.of(context).maybePop(),
          favorites: deps.favorites,
        ),
        body: SingleChildScrollView(
          key: const ValueKey('gold-compare-body'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _side(context, a)),
              const SizedBox(width: 10),
              Expanded(child: _side(context, b)),
            ],
          ),
        ),
      ),
    );
  }
}
