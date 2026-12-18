import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../markets/data/market_search.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../tv_market/models/tv_shop.dart';
import '../data/gold_deps.dart';
import '../domain/gold_market.dart';
import '../gold_labels.dart';
import '../gold_nav.dart';
import '../gold_theme.dart';
import '../widgets/gold_widgets.dart';

/// «Тилла бозори» ичидаги қидирув (1/2-экран 🔍). Янги қидирув тизими эмас — мавжуд бозор экрани сервер қидируви
/// ([MarketSearchRequest]: `searchTokens`, `market == gold`, `status == active`, энг янгиси олдин, 40 тадан саҳифа;
/// қолган сўзлар — [marketServerItemMatches]). Тилла Аралаш/умумий қидирувга тушмайди (D3) — фақат шу ерда.
class GoldSearchScreen extends StatefulWidget {
  const GoldSearchScreen({super.key, this.deps = GoldDeps.live});

  final GoldDeps deps;

  @override
  State<GoldSearchScreen> createState() => _GoldSearchScreenState();
}

class _GoldSearchScreenState extends State<GoldSearchScreen> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  int _gen = 0;
  String _query = '';
  MarketSearchRequest? _req;
  final List<TvShopItem> _hits = [];
  Object? _cursor;
  bool _hasMore = false;
  bool _loading = false;
  late final MarketTaxonomy? _taxonomy = widget.deps.cachedTaxonomy;

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    setState(() => _query = v);
    _debounce = Timer(kMarketSearchDebounce, () {
      if (mounted) _start(v);
    });
  }

  void _start(String q) {
    _gen++;
    _hits.clear();
    _cursor = null;
    _hasMore = false;
    _req = q.trim().length < kMarketSearchMinChars ? null : MarketSearchRequest.forQuery(q, market: kGoldMarketId);
    setState(() {});
    if (_req != null) {
      _hasMore = true;
      _loadPage();
    }
  }

  Future<void> _loadPage() async {
    final req = _req;
    if (req == null || _loading || !_hasMore) return;
    final gen = _gen;
    setState(() => _loading = true);
    try {
      final page = await widget.deps.listings.search(req, startAfter: _cursor);
      if (!mounted || gen != _gen) return;
      setState(() {
        for (final i in page.items) {
          if (i.isActive && isGoldMarket(i.market) && marketServerItemMatches(i, _query) && !_hits.any((h) => h.id == i.id)) {
            _hits.add(i);
          }
        }
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (e) {
      debugPrint('[GoldMarket] ${marketSearchErrorCode(e)} tokenLen=${req.token.length} error=${e.runtimeType}');
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _hasMore = false;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('search_error_internet'))));
    }
  }

  Widget _row(TvShopItem item) {
    final summary = goldSummaryLine(context, item.attrs, taxonomy: _taxonomy);
    final price = item.priceLabel(context.tr);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GoldFrame(
        key: ValueKey('gold-search-${item.id}'),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => openGoldItem(context, item, deps: widget.deps),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox.square(dimension: 76, child: GoldNetImage(url: item.thumbAt(0), maxDecode: 320)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: GoldDark.ink, fontWeight: FontWeight.w700, fontSize: 15)),
                    if (summary.isNotEmpty) Text(summary, style: const TextStyle(color: GoldDark.gold, fontSize: 13)),
                    if (price.isNotEmpty)
                      Text(price, style: const TextStyle(color: GoldDark.ink, fontWeight: FontWeight.w800, fontSize: 16)),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: GoldDark.gold),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final deps = widget.deps;
    final short = _query.trim().length < kMarketSearchMinChars;
    return GoldMarketTheme(
      child: Scaffold(
        backgroundColor: GoldDark.bg,
        appBar: GoldTopBar(
          title: context.tr('home_module_gold_market'),
          onFavorites: () => openGoldSelected(context, deps: deps),
          favorites: deps.favorites,
        ),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: TextField(
              key: const ValueKey('gold-search-field'),
              controller: _ctrl,
              autofocus: true,
              onChanged: _onChanged,
              style: const TextStyle(color: GoldDark.ink),
              cursorColor: GoldDark.gold,
              decoration: InputDecoration(
                hintText: context.tr('gold_search_hint'),
                hintStyle: const TextStyle(color: GoldDark.muted),
                prefixIcon: const Icon(Icons.search_rounded, color: GoldDark.gold),
                filled: true,
                fillColor: GoldDark.surface,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: GoldDark.goldDeep),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: GoldDark.gold, width: 1.6),
                ),
              ),
            ),
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.extentAfter < 300) _loadPage();
                return false;
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
                children: [
                  for (final i in _hits) _row(i),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator(color: GoldDark.gold)),
                    )
                  else if (_hits.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: Text(
                        context.tr(short ? 'gold_search_min' : 'gold_search_empty'),
                        key: const ValueKey('gold-search-state'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: GoldDark.muted, fontSize: 15),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
