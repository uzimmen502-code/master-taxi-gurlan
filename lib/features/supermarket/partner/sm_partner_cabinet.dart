import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_taxonomy.dart';
import '../widgets/sm_showcase_widgets.dart' show SmCoverImage;
import '../widgets/sm_widgets.dart' show smUnitLabel;
import 'sm_partner_service.dart';

/// Ҳамкор кабинети қайта дизайни (эга 2026-12-07 «маъқул», макет item4_cabinet_proposal): ҳолатлар қатори, рўйхатда
/// расм + рангли ҳолат белгиси + фильтр, Excel — пастда битта ихчам қатор. Фақат кўриниш — бизнес мантиқ ўзгармади.

/// Маҳсулотнинг кабинетдаги битта ҳолати (белги ва фильтр учун).
enum SmpOfferState { onSale, review, out, hidden, rejected }

/// Ҳолат (сервер майдонларидан, тартиб муҳим): рад этилган → ҳамкор яширган → модерацияда → бошқа сабаб билан
/// яширин → тугаган (миқдор 0 ёки сервер «тугади») → сотувда.
SmpOfferState smpOfferState(SmPartnerOffer o) {
  if (o.moderation == 'rejected') return SmpOfferState.rejected;
  if (o.partnerStatus == 'hidden') return SmpOfferState.hidden;
  if (o.moderation != 'approved') return SmpOfferState.review;
  if (o.status == 'hidden') return SmpOfferState.hidden;
  if (o.partnerStatus == 'out_of_stock' || o.status == 'out_of_stock' || (o.stock ?? 0) <= 0) return SmpOfferState.out;
  return SmpOfferState.onSale;
}

/// Сотувчига кўринадиган ҳолат (эга 2026-12-08: фақат 3 та — «Сотувда» / «Текширилмоқда» / «Тугади (миқдор киритинг)»).
/// Рад этилган — «Текширилмоқда» гуруҳида (сабаби қатор остида; таҳрирлаганда қайта текширувга кетади); ҳамкор ўзи
/// яширгани — аввалгидек менюдан бошқарилади ва белгиси қолади.
SmpOfferState smpSellerState(SmPartnerOffer o) {
  final s = smpOfferState(o);
  return s == SmpOfferState.rejected ? SmpOfferState.review : s;
}

/// Ҳолат номи калити.
String smpStateKey(SmpOfferState s) => switch (s) {
      SmpOfferState.onSale => 'smp_mod_approved',
      SmpOfferState.review || SmpOfferState.rejected => 'smp_st_review',
      SmpOfferState.out => 'smp_st_out_enter',
      SmpOfferState.hidden => 'smp_status_hidden',
    };

/// Сотувчи фильтрида кўринадиган ҳолатлар (рад этилган — «Текширилмоқда» ичида).
const kSmpSellerStates = [SmpOfferState.onSale, SmpOfferState.review, SmpOfferState.out, SmpOfferState.hidden];

({Color bg, Color fg}) _stateColors(BuildContext context, SmpOfferState s) {
  final c = context.ava;
  return switch (s) {
    SmpOfferState.onSale => (bg: c.okSoft, fg: c.ok),
    SmpOfferState.review => (bg: c.warnSoft, fg: c.warn),
    SmpOfferState.out || SmpOfferState.rejected => (bg: c.dangerSoft, fg: c.danger),
    SmpOfferState.hidden => (bg: c.surface2, fg: c.ink2),
  };
}

/// «Сотувда · Текширувда · Тугаган» — босилса шу ҳолат бўйича фильтр (қайта босилса — барчаси).
class SmpStatsRow extends StatelessWidget {
  const SmpStatsRow({super.key, required this.offers, required this.filter, required this.onFilter});

  final List<SmPartnerOffer> offers;
  final SmpOfferState? filter;
  final ValueChanged<SmpOfferState?> onFilter;

  @override
  Widget build(BuildContext context) {
    final counts = <SmpOfferState, int>{};
    for (final o in offers) {
      final s = smpSellerState(o);
      counts[s] = (counts[s] ?? 0) + 1;
    }
    Widget tile(SmpOfferState s, String id) {
      final col = _stateColors(context, s);
      final selected = filter == s;
      return Expanded(
        child: Material(
          color: col.bg,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: ValueKey('smp_stat_$id'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => onFilter(selected ? null : s),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: selected ? col.fg : Colors.transparent, width: 1.5),
              ),
              child: Column(children: [
                Text('${counts[s] ?? 0}',
                    key: ValueKey('smp_stat_${id}_n'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: col.fg)),
                const SizedBox(height: 2),
                Text(context.tr(smpStateKey(s)),
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, height: 1.15, color: context.ava.ink2)),
              ]),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        tile(SmpOfferState.onSale, 'on_sale'),
        const SizedBox(width: 8),
        tile(SmpOfferState.review, 'review'),
        const SizedBox(width: 8),
        tile(SmpOfferState.out, 'out'),
      ]),
    );
  }
}

/// «Маҳсулотларим (N)» + фильтр менюси.
class SmpListHeader extends StatelessWidget {
  const SmpListHeader({super.key, required this.total, required this.filter, required this.onFilter});

  final int total;
  final SmpOfferState? filter;
  final ValueChanged<SmpOfferState?> onFilter;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final label = filter == null ? context.tr('smp_filter_all') : context.tr(smpStateKey(filter!));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 0, 4),
      child: Row(children: [
        Expanded(
          child: Text(context.tr('smp_products_title').replaceAll('{n}', '$total'),
              key: const ValueKey('smp_products_title'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: c.ink)),
        ),
        // Қиймат — матн ('all' | ҳолат номи): null танлов «бекор» деб ҳисобланади (PopupMenuButton).
        PopupMenuButton<String>(
          key: const ValueKey('smp_filter'),
          tooltip: context.tr('smp_filter_all'),
          onSelected: (v) => onFilter(SmpOfferState.values.where((s) => s.name == v).firstOrNull),
          itemBuilder: (ctx) => [
            PopupMenuItem<String>(key: const ValueKey('smp_filter_all'), value: 'all', child: Text(ctx.tr('smp_filter_all'))),
            for (final s in kSmpSellerStates)
              PopupMenuItem<String>(key: ValueKey('smp_filter_${s.name}'), value: s.name, child: Text(ctx.tr(smpStateKey(s)))),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.filter_list_rounded, size: 20, color: c.brandText),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.brandText)),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Рўйхат қатори: расм, ном, «нарх/бирлик · Қолди: N», рангли ҳолат белгиси, меню.
class SmpOfferTile extends StatelessWidget {
  const SmpOfferTile({
    super.key,
    required this.offer,
    required this.taxonomy,
    required this.menu,
    this.onTap,
  });

  final SmPartnerOffer offer;
  final SmTaxonomy taxonomy;
  final Widget menu;
  final VoidCallback? onTap;

  String _unit(BuildContext context) {
    final o = offer;
    if (o.unit == 'pack' && o.packKind.isNotEmpty) return context.tr('sm_pack_kind_${o.packKind}');
    return smUnitLabel(context, o.unit);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final o = offer;
    final s = smpSellerState(o);
    final rejected = o.moderation == 'rejected';
    final col = _stateColors(context, s);
    final u = _unit(context);
    final price = u.isEmpty ? formatMoney(o.price) : '${formatMoney(o.price)}/$u';
    final left = context.tr('smp_left').replaceAll('{n}', smFormatNum(o.stock ?? 0));
    final img = o.imageUrls.isNotEmpty ? o.imageUrls.first : '';
    return Container(
      key: ValueKey('smp_offer_${o.sku}'),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 0, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(width: 64, height: 64, child: SmCoverImage(key: ValueKey('smp_offer_img_${o.sku}'), url: img, cacheWidth: 160)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(o.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.ink)),
                  const SizedBox(height: 2),
                  Text('$price · $left', style: TextStyle(fontSize: 14, color: c.ink2)),
                  const SizedBox(height: 6),
                  Container(
                    key: ValueKey('smp_offer_state_${o.sku}_${s.name}'),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(color: col.bg, borderRadius: BorderRadius.circular(20)),
                    child: Text(context.tr(smpStateKey(s)),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: col.fg)),
                  ),
                  if (rejected)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                          o.moderationReason.isEmpty
                              ? context.tr('smp_fix_needed')
                              : context.tr('smp_fix_reason').replaceAll('{reason}', o.moderationReason),
                          key: ValueKey('smp_offer_fix_${o.sku}'),
                          style: TextStyle(fontSize: 13, color: c.danger)),
                    ),
                  // Эга 2026-12-03: тугаган маҳсулотни кутаётган харидорлар — миқдорни киритса, уларга хабар боради.
                  if (o.waitCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(context.tr('smp_wait_count').replaceAll('{n}', '${o.waitCount}'),
                          style: TextStyle(fontSize: 13, color: c.ink2)),
                    ),
                ]),
              ),
              menu,
            ]),
          ),
        ),
      ),
    );
  }
}

/// Ихчам амал қатори (белги, сарлавҳа, изоҳ, ›).
class _SmpActionRow extends StatelessWidget {
  const _SmpActionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.onTap,
    required this.bg,
    required this.fg,
  });

  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback? onTap;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Material(
      color: c.surface2,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(children: [
            CircleAvatar(radius: 20, backgroundColor: bg, child: Icon(icon, color: fg, size: 22)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 13.5, color: c.ink2)),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: c.ink3),
          ]),
        ),
      ),
    );
  }
}

/// Excel қатори (шаблон → файл → расмлар — [SmPartnerImportScreen]).
class SmpBulkRow extends StatelessWidget {
  const SmpBulkRow({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return _SmpActionRow(
      key: const ValueKey('smp_bulk_row'),
      icon: Icons.table_view_rounded,
      title: context.tr('smp_bulk_excel_title'),
      sub: context.tr('smp_bulk_excel_sub'),
      onTap: onTap,
      bg: c.okSoft,
      fg: c.ok,
    );
  }
}

/// «Кўп маҳсулот (20+)» бўлими (эга 2026-12-08): асосий жойда эмас, рўйхат остида — Excel (шаблон, файл, расмлар) ва
/// «Бозордаги маҳсулотларимдан олиш».
class SmpBulkSection extends StatelessWidget {
  const SmpBulkSection({super.key, required this.onExcel, required this.onFromMarket});

  final VoidCallback? onExcel;
  final VoidCallback? onFromMarket;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Column(key: const ValueKey('smp_bulk_section'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
        child: Text(context.tr('smp_bulk_section'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: c.ink2)),
      ),
      _SmpActionRow(
        key: const ValueKey('smp_from_market_row'),
        icon: Icons.storefront_rounded,
        title: context.tr('smp_from_market_title'),
        sub: context.tr('smp_from_market_sub'),
        onTap: onFromMarket,
        bg: c.brandSoft,
        fg: c.brandText,
      ),
      const SizedBox(height: 8),
      SmpBulkRow(onTap: onExcel),
    ]);
  }
}

/// Сотувчининг Бозор/Улгуржи маҳсулоти — Супермаркетга кўчириш учун (мавжуд [SmOfferPrefill] шаклига ўтади).
class SmMarketPick {
  const SmMarketPick({
    required this.id,
    required this.source,
    required this.title,
    required this.price,
    this.description = '',
    this.imageUrls = const [],
  });

  final String id;

  /// market (`tv_shop_items`) | wholesale (`wholesale_products`).
  final String source;
  final String title;
  final int price;
  final String description;
  final List<String> imageUrls;

  SmOfferPrefill get prefill => SmOfferPrefill(name: title, description: description, price: price, imageUrls: imageUrls);
}

/// «Бозордаги маҳсулотларимдан олиш» (эга 2026-12-08): белгилаш рўйхати → танланганлар қайтади; кабинет ҳар бири учун
/// мавжуд «кўчириш» шаклини навбат билан очади (кўп маҳсулотни бирданига яратиш сервер API талаб қилади — йўқ).
class SmpFromMarketScreen extends StatefulWidget {
  const SmpFromMarketScreen({super.key, required this.load});

  final Future<List<SmMarketPick>> Function() load;

  @override
  State<SmpFromMarketScreen> createState() => _SmpFromMarketScreenState();
}

class _SmpFromMarketScreenState extends State<SmpFromMarketScreen> {
  List<SmMarketPick>? _items;
  bool _failed = false;
  final Set<String> _sel = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final items = await widget.load();
      if (mounted) setState(() => _items = items);
    } catch (e) {
      debugPrint('[SmPartner] SMP_FROM_MARKET_LOAD_FAILED: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  String _k(SmMarketPick p) => '${p.source}:${p.id}';

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final items = _items;
    final picked = [for (final p in items ?? const <SmMarketPick>[]) if (_sel.contains(_k(p))) p];
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('smp_from_market_title'))),
      body: _failed
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(context.tr('smp_from_market_fail'), textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(onPressed: _load, child: Text(context.tr('wholesale_retry'))),
              ]),
            )
          : items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(context.tr('smp_from_market_empty'), key: const ValueKey('smp_from_market_empty'), textAlign: TextAlign.center),
                      ),
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(context.tr('smp_from_market_hint'), style: TextStyle(fontSize: 13.5, color: c.ink2)),
                      ),
                      for (final p in items)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.line)),
                          // Босилганда белги кўринсин: рангли қути устида ўз шаффоф Material'и (Flutter: ListTile ink).
                          child: Material(
                            type: MaterialType.transparency,
                            child: CheckboxListTile(
                              key: ValueKey('smp_pick_${_k(p)}'),
                              value: _sel.contains(_k(p)),
                              onChanged: (v) => setState(() => v == true ? _sel.add(_k(p)) : _sel.remove(_k(p))),
                              controlAffinity: ListTileControlAffinity.leading,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              secondary: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SizedBox(
                                    width: 52,
                                    height: 52,
                                    child: SmCoverImage(url: p.imageUrls.isEmpty ? '' : p.imageUrls.first, cacheWidth: 140)),
                              ),
                              title: Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink)),
                              subtitle: Text(
                                  '${formatMoney(p.price)} · ${context.tr(p.source == 'wholesale' ? 'smp_src_wholesale' : 'smp_src_market')}',
                                  style: TextStyle(fontSize: 13.5, color: c.ink2)),
                            ),
                          ),
                        ),
                    ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            key: const ValueKey('smp_from_market_go'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: picked.isEmpty ? null : () => Navigator.pop(context, picked),
            child: Text(context.tr('smp_from_market_go').replaceAll('{n}', '${picked.length}'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }
}
