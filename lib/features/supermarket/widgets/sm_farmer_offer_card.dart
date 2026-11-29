import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_access.dart';
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import 'sm_widgets.dart';

/// «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29, CONFIRMED): ҳар деҳқон таклифи алоҳида карточка —
/// нав, хўжалик, етиштирилган ҳудуд, ҳақиқий сурат ва сифат, 1 кг нархи, энг кам буюртма ва қадоқлар,
/// мавжуд миқдор, етказиш ҳақи ва вақти; «АВА махсус таклифи» белгиси (сотувчи, нарх, ҳажм, муддат очиқ).
/// Нарх ва рухсат — СЕРВЕР (44-банд); карточка фақат кўрсатади.
class SmFarmerOfferCard extends StatefulWidget {
  const SmFarmerOfferCard({
    super.key,
    required this.offer,
    required this.lang,
    required this.farmer,
    required this.deliverable,
    required this.onAdd,
    this.now,
  });

  final SmOffer offer;
  final String lang;
  final SmFarmerDirect farmer;

  /// Харидор вилоятига етказилади (деҳқон вилояти = харидор вилояти, AVA курьери).
  final bool deliverable;
  final ValueChanged<int> onAdd;
  final DateTime? now;

  @override
  State<SmFarmerOfferCard> createState() => _SmFarmerOfferCardState();
}

class _SmFarmerOfferCardState extends State<SmFarmerOfferCard> {
  late int _qty = _initialQty();

  int _initialQty() {
    final o = widget.offer;
    final firstPack = o.packsMilli.where((p) => p >= o.minOrderMilli).toList();
    return firstPack.isNotEmpty ? firstPack.first : o.minOrderMilli;
  }

  bool get _qtyOk {
    final o = widget.offer;
    final max = o.maxQtyMilli;
    return smIsValidQty(_qty, o.stepMilli) && _qty >= o.minOrderMilli && (max == null || _qty <= max);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final o = widget.offer;
    final s = o.seller;
    final now = widget.now ?? DateTime.now();
    final special = o.special != null && o.special!.activeAt(now) ? o.special : null;
    final enabled = o.available && widget.deliverable;
    final unit = smUnitLabel(context, o.unit);
    final quality = [
      o.qualityName(widget.lang),
      if (o.harvestYear != null) context.tr('sm_farmer_harvest').replaceAll('{year}', '${o.harvestYear}'),
    ].where((x) => x.isNotEmpty).join(' · ');
    return Opacity(
      opacity: enabled ? 1 : 0.6,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: special != null ? c.brand : c.line, width: special != null ? 2 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (special != null) ...[
              _Badge(
                key: ValueKey('sm_farmer_special_${o.id}'),
                text: context.tr('sm_farmer_special_badge'),
                color: c.brand,
              ),
              const SizedBox(height: 4),
              Text(
                [
                  context.tr('sm_farmer_special_until').replaceAll('{date}', formatDateShort(special.until)),
                  if (special.volumeMilli != null)
                    context.tr('sm_farmer_special_volume').replaceAll('{qty}', '${smFormatQty(special.volumeMilli!)} $unit'.trim()),
                  if (special.note.isNotEmpty) special.note,
                ].join(' · '),
                style: TextStyle(fontSize: 13, color: c.ink2),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: o.imageUrls.isEmpty ? null : () => _openPhotos(context, o.imageUrls),
                  child: SmThumb(url: o.imageUrl, size: 88),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(o.varietyName(widget.lang),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                      if (quality.isNotEmpty) Text(quality, style: TextStyle(fontSize: 14, color: c.ink2)),
                      const SizedBox(height: 4),
                      if (s != null)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(s.farmName,
                                key: ValueKey('sm_farmer_name_${o.id}'),
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink)),
                            _Badge(
                              key: ValueKey('sm_farmer_type_${o.id}'),
                              text: context.tr(s.isFarmer ? 'sm_farmer_type_farmer' : 'sm_farmer_type_reseller'),
                              color: s.isFarmer ? c.ok : c.ink2,
                            ),
                          ],
                        ),
                      if (s != null && s.grownArea.isNotEmpty)
                        Text(context.tr('sm_farmer_grown').replaceAll('{area}', s.grownArea),
                            style: TextStyle(fontSize: 14, color: c.ink2)),
                    ],
                  ),
                ),
              ],
            ),
            if (o.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(o.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: c.ink)),
            ],
            const SizedBox(height: 8),
            Text(smPricePerUnit(context, o.price, o.unit),
                key: ValueKey('sm_offer_price_${o.id}'),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.ink)),
            const SizedBox(height: 4),
            _Line(
              icon: Icons.inventory_2_outlined,
              text: o.stockMilli == null || o.stockMilli! <= 0
                  ? context.tr('sm_out_of_stock')
                  : context.tr('sm_farmer_stock').replaceAll('{qty}', '${smFormatQty(o.stockMilli!)} $unit'.trim()),
            ),
            if (o.minQtyMilli != null)
              _Line(
                icon: Icons.scale_outlined,
                text: context.tr('sm_farmer_min').replaceAll('{qty}', '${smFormatQty(o.minOrderMilli)} $unit'.trim()),
              ),
            _Line(
              key: ValueKey('sm_farmer_delivery_${o.id}'),
              icon: Icons.local_shipping_outlined,
              text: widget.deliverable
                  ? context
                      .tr('sm_farmer_delivery')
                      .replaceAll('{p}', smPercentText(widget.farmer.feePercent))
                      .replaceAll('{h}', '${widget.farmer.prepHours}')
                  : context.tr('sm_farmer_not_your_region'),
              danger: !widget.deliverable,
            ),
            if (enabled) ...[
              if (o.packsMilli.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in o.packsMilli)
                      ChoiceChip(
                        key: ValueKey('sm_farmer_pack_${o.id}_$p'),
                        label: Text('${smFormatQty(p)} $unit'.trim(), style: const TextStyle(fontSize: 15)),
                        selected: _qty == p,
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: p < o.minOrderMilli || (o.maxQtyMilli != null && p > o.maxQtyMilli!)
                            ? null
                            : (_) => setState(() => _qty = p),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SmQtyStepper(
                    qtyMilli: _qty,
                    stepMilli: o.stepMilli,
                    unitLabel: unit,
                    maxMilli: o.maxQtyMilli,
                    onChanged: (v) => setState(() => _qty = v < o.minOrderMilli ? o.minOrderMilli : v),
                  ),
                  Text(formatMoney(smLineTotal(o.price, _qty)),
                      key: ValueKey('sm_offer_total_${o.id}'),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
                ],
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: ValueKey('sm_offer_add_${o.id}'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: enabled && _qtyOk ? () => widget.onAdd(_qty) : null,
                child: Text(context.tr('sm_add_to_cart'), style: const TextStyle(fontSize: 16)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openPhotos(BuildContext context, List<String> urls) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          height: 420,
          child: PageView(
            children: [
              for (final u in urls)
                InteractiveViewer(child: Image.network(u, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox())),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
      );
}

class _Line extends StatelessWidget {
  const _Line({super.key, required this.icon, required this.text, this.danger = false});

  final IconData icon;
  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: danger ? c.danger : c.ink2),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: TextStyle(fontSize: 14, color: danger ? c.danger : c.ink))),
        ],
      ),
    );
  }
}
