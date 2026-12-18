import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../gold_market/domain/gold_market.dart';
import '../../gold_market/gold_labels.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../ops_report/ops_cost_report_admin_section.dart' show UzCyrlAppLocalizationsDelegate;
import '../../tv_market/models/tv_shop.dart';
import '../utils/gold_listing_moderation.dart';
import '../utils/listing_moderation.dart' show kListingRejectReasonMax, listingModErrorText, listingModTimeLabel;
import '../widgets/admin_reason_dialog.dart';

/// Саҳифа юкловчи: [cursor] `null` — биринчи саҳифа.
typedef GoldModLoader = Future<GoldModPage> Function(GoldModFilter filter, Object? cursor);

/// Қарор (сервер `adminModerateListing`); натижа — эълоннинг янги ҳолати.
typedef GoldModAction = Future<String> Function(String id, GoldModDecision decision, String? reason);

/// «Эълонлар модерацияси» → «Тилла бозори» таби (эга 2026-12-18, 2-тур D): БАРЧА тилла эълонлари (`market == gold`)
/// — сукут «Янги ва актив», фильтр: текширувда / актив / рад этилган / блокланган / сотилган / архивда; энг янгиси
/// олдин, саҳифалаб («Яна юклаш»). Карточка: ҳамма расмлар (320 px; босилса 1600 px), сарлавҳа, бўлим НОМИ
/// (таксономия), «3,24 г · 585 · Циркон» + ранг, узук ўлчами / занжир узунлиги / тўплам тури, ҳужжат, савдолашиш,
/// нарх, сотувчи + туман, мўлжал, сана, ҳолат, эълон №. Амаллар — сервер ШАРТНОМАСИ бўйича ([goldModActionsFor]).
/// «Авто тасдиқ» панели — умумий (экран тепасида, эга варианти «а»).
///
/// Матнлар: админ панели (кирилл); тилла майдон номлари — иловадаги ягона манба ([goldCategoryLabel],
/// [goldSummaryLine], [goldOptionLabel]) uz_Cyrl таржима билан (админда AppLocalizations йўқ — мавжуд намуна
/// `OpsCostReportAdminSection`).
class GoldModerationTab extends StatelessWidget {
  const GoldModerationTab({super.key, required this.load, required this.act, required this.loadTaxonomy});

  final GoldModLoader load;
  final GoldModAction act;
  final Future<MarketTaxonomy> Function() loadTaxonomy;

  @override
  Widget build(BuildContext context) => Localizations.override(
        context: context,
        delegates: const [UzCyrlAppLocalizationsDelegate()],
        child: _GoldModList(load: load, act: act, loadTaxonomy: loadTaxonomy),
      );
}

class _GoldModList extends StatefulWidget {
  const _GoldModList({required this.load, required this.act, required this.loadTaxonomy});

  final GoldModLoader load;
  final GoldModAction act;
  final Future<MarketTaxonomy> Function() loadTaxonomy;

  @override
  State<_GoldModList> createState() => _GoldModListState();
}

class _GoldModListState extends State<_GoldModList> with AutomaticKeepAliveClientMixin {
  GoldModFilter _filter = GoldModFilter.fresh;
  List<TvShopItem> _items = const [];
  Object? _cursor;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  MarketTaxonomy? _taxonomy;

  /// Сервер қароридан кейинги ҳолат (ҳужжат қайта ўқилмайди).
  final Map<String, String> _status = {};

  /// Амал кетаётган эълонлар (иккинчи босиш юборилмайди).
  final Set<String> _busy = {};

  /// Фильтр алмашганда эски жавоб янги рўйхатга аралашмасин.
  int _gen = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadTaxonomy();
    _refresh();
  }

  Future<void> _loadTaxonomy() async {
    try {
      final t = await widget.loadTaxonomy();
      if (mounted) setState(() => _taxonomy = t);
    } catch (e) {
      // Номлар — иловадаги uz_Cyrl калитлари (тил файли), таксономиясиз ҳам кўринади.
      debugPrint('[GoldModeration] GOLD_MOD_TAXONOMY_FAILED: ${e.runtimeType}');
    }
  }

  String _statusOf(TvShopItem it) => _status[it.id] ?? it.status;

  Future<void> _refresh() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.load(_filter, null);
      if (!mounted || gen != _gen) return;
      setState(() {
        _items = mergeGoldModPages(const [], page.items);
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _status.clear();
        _loading = false;
      });
    } catch (e) {
      debugPrint('[GoldModeration] {"action":"load","filter":"${_filter.name}","result":"error","errorCode":"${_code(e)}"}');
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = 'Рўйхатни юклаб бўлмади (${_code(e)}).';
      });
    }
  }

  Future<void> _more() async {
    if (_loadingMore || !_hasMore) return;
    final gen = _gen;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.load(_filter, _cursor);
      if (!mounted || gen != _gen) return;
      setState(() {
        _items = mergeGoldModPages(_items, page.items);
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (e) {
      debugPrint('[GoldModeration] {"action":"load_more","result":"error","errorCode":"${_code(e)}"}');
      if (!mounted || gen != _gen) return;
      setState(() => _loadingMore = false);
      _snack('Кейинги саҳифани юклаб бўлмади (${_code(e)}).', error: true);
    }
  }

  static String _code(Object e) => e is FirebaseException ? e.code : 'CLIENT_ERROR';

  void _setFilter(GoldModFilter f) {
    if (f == _filter) return;
    setState(() => _filter = f);
    _refresh();
  }

  void _snack(String text, {bool error = false}) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(backgroundColor: error ? Colors.red.shade700 : null, content: Text(text)));
  }

  Future<void> _decide(TvShopItem it, GoldModDecision d) async {
    if (_busy.contains(it.id)) return;
    final title = it.title.isEmpty ? '—' : it.title;
    String? reason;
    if (d != GoldModDecision.approve) {
      final block = d == GoldModDecision.block;
      reason = await showAdminReasonDialog(
        context,
        title: block ? 'Блоклаш' : 'Рад этиш',
        message: block
            ? '«$title» — бозордан олинади ва блокланади (сотувчи қайта тиклай олмайди). Сабаб сотувчига юборилади '
                '(1–$kListingRejectReasonMax белги).'
            : '«$title» — сабаб сотувчига юборилади (1–$kListingRejectReasonMax белги).',
        minLength: 1,
        confirmLabel: block ? 'Блоклаш' : 'Рад этиш',
      );
      if (reason == null || !mounted) return;
      if (!goldModReasonOk(d, reason)) {
        _snack('Сабабни ёзинг (1–$kListingRejectReasonMax белги)', error: true);
        return;
      }
    }
    setState(() => _busy.add(it.id));
    final started = DateTime.now();
    try {
      final next = await widget.act(it.id, d, reason);
      final ms = DateTime.now().difference(started).inMilliseconds;
      debugPrint('[GoldModeration] {"action":"${d.name}","itemId":"${it.id}","result":"ok","status":"$next","duration":$ms}');
      if (!mounted) return;
      setState(() {
        _busy.remove(it.id);
        _status[it.id] = next;
        // Фильтрга энди тушмайдиган эълон рўйхатдан олинади (масалан «Янги ва актив»да рад этилгани).
        if (!_filter.statuses.contains(next)) _items = [for (final x in _items) if (x.id != it.id) x];
      });
      _snack(switch (d) {
        GoldModDecision.approve => 'Тасдиқланди: $title',
        GoldModDecision.reject => 'Рад этилди: $title',
        GoldModDecision.block => 'Блокланди: $title',
      });
    } catch (e) {
      debugPrint('[GoldModeration] {"action":"${d.name}","itemId":"${it.id}","result":"error"}');
      if (!mounted) return;
      setState(() => _busy.remove(it.id));
      _snack(listingModErrorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        key: const ValueKey('gmod_list'),
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in GoldModFilter.values)
              ChoiceChip(
                key: ValueKey('gmod_filter_${f.name}'),
                label: Text(f.label),
                selected: _filter == f,
                onSelected: (_) => _setFilter(f),
              ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: Text(
                _loading ? '${_filter.label}: …' : '${_filter.label}: ${_items.length}${_hasMore ? '+' : ''}',
                key: const ValueKey('gmod_count'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(tooltip: 'Янгилаш', icon: const Icon(Icons.refresh), onPressed: _loading ? null : _refresh),
          ]),
          if (_loading)
            const Padding(padding: EdgeInsets.symmetric(vertical: 48), child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Column(children: [
                Text(_error!, key: const ValueKey('gmod_error'), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: _refresh, child: const Text('Қайта юклаш')),
              ]),
            )
          else if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: Text('Бу ҳолатда тилла эълони йўқ', key: ValueKey('gmod_empty'))),
            )
          else ...[
            for (final it in _items)
              GoldModCard(
                key: ValueKey('gmod_card_${it.id}'),
                item: it,
                status: _statusOf(it),
                taxonomy: _taxonomy,
                busy: _busy.contains(it.id),
                onDecide: (d) => _decide(it, d),
              ),
            if (_hasMore)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Center(
                  child: _loadingMore
                      ? const CircularProgressIndicator()
                      : OutlinedButton.icon(
                          key: const ValueKey('gmod_more'),
                          onPressed: _more,
                          icon: const Icon(Icons.expand_more),
                          label: const Text('Яна юклаш'),
                        ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Битта тилла эълони карточкаси (админ). [onDecide] — ҳолатга мос тугмалар ([goldModActionsFor]).
class GoldModCard extends StatelessWidget {
  const GoldModCard({
    super.key,
    required this.item,
    required this.status,
    required this.onDecide,
    this.taxonomy,
    this.busy = false,
  });

  final TvShopItem item;

  /// Жорий ҳолат (сервер қароридан кейин янгиланган бўлиши мумкин).
  final String status;
  final MarketTaxonomy? taxonomy;
  final bool busy;
  final void Function(GoldModDecision d) onDecide;

  static Color statusColor(String s) => switch (s) {
        'active' => Colors.green.shade700,
        'pending' => Colors.orange.shade800,
        'rejected' || 'blocked' => Colors.red.shade700,
        _ => Colors.grey.shade700,
      };

  String _opt(BuildContext context, String attr) {
    final v = item.attrs[attr];
    return v is String && v.trim().isNotEmpty ? goldOptionLabel(context, attr, v.trim(), taxonomy: taxonomy) : '';
  }

  /// Узук ўлчами / занжир узунлиги / тўплам тури — бор бўлса (бўлимга қараб).
  List<String> _extras(BuildContext context) {
    final chain = item.attrs[GoldAttr.chainLenCm];
    final ring = _opt(context, GoldAttr.ringSize);
    final set = _opt(context, GoldAttr.setKind);
    return [
      if (ring.isNotEmpty) '${context.tr('gold_field_ring_size')}: $ring',
      if (chain is num && chain > 0) '${context.tr('gold_field_chain_len')}: ${chain.toInt()} ${context.tr('gold_unit_cm')}',
      if (set.isNotEmpty) '${context.tr('gold_field_set_kind')}: $set',
    ];
  }

  Future<void> _zoom(BuildContext context, int i) => showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          key: const ValueKey('gmod_zoom'),
          insetPadding: const EdgeInsets.all(24),
          child: Stack(children: [
            InteractiveViewer(
              maxScale: 5,
              child: Image.network(
                item.zoomAt(i),
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox(
                  width: 320,
                  height: 320,
                  child: Center(child: Icon(Icons.broken_image_outlined, size: 48)),
                ),
              ),
            ),
            Positioned(
              right: 4,
              top: 4,
              child: IconButton.filledTonal(
                tooltip: 'Ёпиш',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ]),
        ),
      );

  Widget _photos(BuildContext context) {
    final n = item.displayPhotos.length;
    if (n == 0) {
      return const SizedBox(
        height: 96,
        width: 96,
        child: ColoredBox(color: Color(0x11000000), child: Icon(Icons.image_not_supported_outlined)),
      );
    }
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: n,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) => InkWell(
          key: ValueKey('gmod_photo_${item.id}_$i'),
          onTap: () => _zoom(context, i),
          borderRadius: BorderRadius.circular(8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(
              item.thumbAt(i),
              width: 96,
              height: 96,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox(width: 96, height: 96, child: Icon(Icons.broken_image_outlined)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final grey = TextStyle(fontSize: 12.5, color: Colors.grey.shade700);
    final summary = goldSummaryLine(context, item.attrs, taxonomy: taxonomy);
    final color = _opt(context, GoldAttr.goldColor);
    final docs = _opt(context, GoldAttr.hasDocs);
    final bargain = _opt(context, GoldAttr.bargain);
    final seller = item.sellerName.trim().isNotEmpty ? item.sellerName.trim() : item.ownerName.trim();
    final place = item.districtLabel.trim();
    final reason = item.rejectReason.trim();
    final actions = goldModActionsFor(status);
    final sc = statusColor(status);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Container(
              key: ValueKey('gmod_status_${item.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: sc.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
              child: Text(goldModStatusLabel(status), style: TextStyle(color: sc, fontWeight: FontWeight.w700, fontSize: 12)),
            ),
            Text('№ ${goldListingNumber(item.id)}', key: ValueKey('gmod_no_${item.id}'), style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('Яратилган: ${listingModTimeLabel(item.createdAt)}', style: grey),
          ]),
          const SizedBox(height: 8),
          _photos(context),
          const SizedBox(height: 8),
          Text(item.title.isEmpty ? '—' : item.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          Text(
            goldCategoryLabel(context, item.category, taxonomy: taxonomy),
            key: ValueKey('gmod_cat_${item.id}'),
            style: TextStyle(color: Colors.brown.shade700, fontWeight: FontWeight.w600),
          ),
          if (summary.isNotEmpty || color.isNotEmpty)
            Text(
              [if (summary.isNotEmpty) summary, if (color.isNotEmpty) color].join(' · '),
              key: ValueKey('gmod_summary_${item.id}'),
            ),
          for (final e in _extras(context)) Text(e, style: grey),
          const SizedBox(height: 4),
          Text(
            [
              item.price > 0 ? formatMoney(item.price) : '—',
              if (bargain.isNotEmpty) '${context.tr('gold_field_bargain')}: $bargain',
              if (docs.isNotEmpty) '${context.tr('gold_field_has_docs')}: $docs',
            ].join(' · '),
            key: ValueKey('gmod_price_${item.id}'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            [if (seller.isNotEmpty) 'Сотувчи: $seller', if (place.isNotEmpty) place].join(' · '),
            key: ValueKey('gmod_seller_${item.id}'),
            style: grey,
          ),
          if (item.landmark.trim().isNotEmpty) Text('Мўлжал: ${item.landmark.trim()}', style: grey),
          if (reason.isNotEmpty && (status == 'rejected' || status == 'blocked'))
            Text('Сабаб: $reason', style: TextStyle(fontSize: 12.5, color: Colors.red.shade700)),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final d in actions)
                switch (d) {
                  GoldModDecision.approve => FilledButton.icon(
                      key: ValueKey('gmod_approve_${item.id}'),
                      onPressed: busy ? null : () => onDecide(d),
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('Тасдиқлаш'),
                      style: FilledButton.styleFrom(backgroundColor: Colors.green.shade700),
                    ),
                  GoldModDecision.reject => OutlinedButton.icon(
                      key: ValueKey('gmod_reject_${item.id}'),
                      onPressed: busy ? null : () => onDecide(d),
                      icon: Icon(Icons.do_not_disturb_on_outlined, size: 18, color: Colors.red.shade700),
                      label: Text('Рад этиш', style: TextStyle(color: Colors.red.shade700)),
                    ),
                  GoldModDecision.block => FilledButton.icon(
                      key: ValueKey('gmod_block_${item.id}'),
                      onPressed: busy ? null : () => onDecide(d),
                      icon: const Icon(Icons.block, size: 18),
                      label: const Text('Блоклаш'),
                      style: FilledButton.styleFrom(backgroundColor: Colors.red.shade800),
                    ),
                },
            ]),
          ],
        ]),
      ),
    );
  }
}

/// «Аралаш / дўкон» табидаги тилла эълони қатори (D3): «Тилла бозори · Сирғалар» ва «3,24 г · 585 · Циркон» —
/// ID ўрнида номлар (иловадаги ягона манба, uz_Cyrl). Ўзини uz_Cyrl таржимага ўрайди (бу табда AppLocalizations йўқ).
class ListingModGoldLine extends StatelessWidget {
  const ListingModGoldLine({super.key, required this.category, required this.attrs, this.taxonomy});

  final String category;
  final Map<String, Object?> attrs;
  final MarketTaxonomy? taxonomy;

  @override
  Widget build(BuildContext context) => Localizations.override(
        context: context,
        delegates: const [UzCyrlAppLocalizationsDelegate()],
        child: Builder(builder: (ctx) {
          final market = taxonomy?.market(kGoldMarketId)?.label(ctx.contentLang).trim() ?? '';
          final title = [
            market.isNotEmpty && market != kGoldMarketId ? market : ctx.tr('home_module_gold_market'),
            if (category.isNotEmpty) goldCategoryLabel(ctx, category, taxonomy: taxonomy),
          ].join(' · ');
          final summary = goldSummaryLine(ctx, attrs, taxonomy: taxonomy);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 12.5, color: Colors.brown.shade700, fontWeight: FontWeight.w600)),
            if (summary.isNotEmpty) Text(summary, style: const TextStyle(fontSize: 12.5)),
          ]);
        }),
      );
}
