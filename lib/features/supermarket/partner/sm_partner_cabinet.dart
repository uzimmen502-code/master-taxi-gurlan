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

/// Ҳолат номи калити (мавжуд модерация калитлари + «Тугаган»).
String smpStateKey(SmpOfferState s) => switch (s) {
      SmpOfferState.onSale => 'smp_mod_approved',
      SmpOfferState.review => 'smp_mod_pending',
      SmpOfferState.out => 'smp_st_out',
      SmpOfferState.hidden => 'smp_status_hidden',
      SmpOfferState.rejected => 'smp_mod_rejected',
    };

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
      final s = smpOfferState(o);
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: context.ava.ink2)),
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
            for (final s in SmpOfferState.values)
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
    final s = smpOfferState(o);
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
                  if (s == SmpOfferState.rejected && o.moderationReason.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(o.moderationReason, style: TextStyle(fontSize: 13, color: c.danger)),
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

/// Пастдаги ихчам қатор: «Кўп маҳсулотни бирданига қўшиш · Excel ва расмлар — 10 тадан кўп маҳсулот бўлса».
class SmpBulkRow extends StatelessWidget {
  const SmpBulkRow({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Material(
      color: c.surface2,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: const ValueKey('smp_bulk_row'),
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: c.okSoft,
              child: Icon(Icons.table_view_rounded, color: c.ok, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('smp_bulk_title'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 2),
                Text(context.tr('smp_bulk_sub'), style: TextStyle(fontSize: 13.5, color: c.ink2)),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: c.ink3),
          ]),
        ),
      ),
    );
  }
}
