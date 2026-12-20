import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../yuk_intercity/models/yuk_listing.dart';
import '../../yuk_shared/yuk_vehicle_types.dart';
import '../models/yuk_local_driver.dart';
import '../yuk_accept_radius.dart';
import '../yuk_local_filters.dart';

/// «Туман ичида юк» умумий бўлаклари (эга 2026-12-20, тасдиқланган намуна).
/// Шрифт шкаласи — фақат 12 / 13 / 15 / 16.
class YukLocalText {
  YukLocalText._();
  static const double s12 = 12;
  static const double s13 = 13;
  static const double s15 = 15;
  static const double s16 = 16;
}

String yukLocalKm(double v) => v < 10 ? v.toStringAsFixed(1) : v.toStringAsFixed(0);

String yukLocalRadiusLabel(BuildContext context, int km) {
  if (YukAcceptRadius.isCitywide(km)) return context.tr('yuk_local_radius_city');
  return context.tr('yuk_local_radius_km').replaceAll('{n}', '$km');
}

IconData yukLocalVehicleIcon(String vehicleType) {
  switch (yukLocalChipOf(vehicleType)) {
    case YukLocalTypeChip.moto:
      return Icons.two_wheeler_rounded;
    case YukLocalTypeChip.traktor:
      return Icons.agriculture_rounded;
    default:
      return Icons.local_shipping_rounded;
  }
}

/// Тепадаги икки йўл: «Машина керак» / «Машинам бор» (доимий изоҳ ўрнига).
class YukLocalSegment extends StatelessWidget {
  const YukLocalSegment({super.key, required this.haveSelected, required this.onChanged});

  final bool haveSelected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    Widget btn(String key, bool have) {
      final on = have == haveSelected;
      return Expanded(
        child: Material(
          color: on ? c.brand : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          child: InkWell(
            key: ValueKey(key),
            borderRadius: BorderRadius.circular(11),
            onTap: () => onChanged(have),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: Text(
                context.tr(key),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: on ? c.brandInk : c.ink2,
                  fontSize: YukLocalText.s13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Row(children: [
        btn('yuk_lc_seg_need', false),
        const SizedBox(width: 4),
        btn('yuk_lc_seg_have', true),
      ]),
    );
  }
}

/// Горизонтал тур чиплари.
class YukLocalTypeChips extends StatelessWidget {
  const YukLocalTypeChips({
    super.key,
    required this.chips,
    required this.selected,
    required this.onSelected,
    this.keyPrefix = 'yuk_lc_chip_',
  });

  final List<YukLocalTypeChip> chips;
  final YukLocalTypeChip? selected;
  final ValueChanged<YukLocalTypeChip> onSelected;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final chip in chips)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Material(
              color: chip == selected ? c.ink : c.surface,
              shape: StadiumBorder(side: BorderSide(color: chip == selected ? c.ink : c.line)),
              child: InkWell(
                key: ValueKey('$keyPrefix${chip.name}'),
                customBorder: const StadiumBorder(),
                onTap: () => onSelected(chip),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Text(
                    context.tr(yukLocalChipLabelKey(chip)),
                    style: TextStyle(
                      color: chip == selected ? c.surface : c.ink,
                      fontSize: YukLocalText.s12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Бўш ҳолат картаси (эга 2026-12-20, 2-банд).
class YukLocalEmptyCard extends StatelessWidget {
  const YukLocalEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.actionLabel,
    this.onAction,
    this.footnote,
    this.onFootnote,
  });

  final IconData icon;
  final String title;
  final String? body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? footnote;
  final VoidCallback? onFootnote;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.line),
      ),
      child: Column(children: [
        Icon(icon, size: 32, color: c.brand),
        const SizedBox(height: 8),
        Text(title,
            textAlign: TextAlign.center,
            style: TextStyle(color: c.ink, fontSize: YukLocalText.s15, fontWeight: FontWeight.w800)),
        if (body != null) ...[
          const SizedBox(height: 6),
          Text(body!,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.ink2, fontSize: YukLocalText.s13, height: 1.4)),
        ],
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('yuk_lc_empty_action'),
            onPressed: onAction,
                        child: Text(actionLabel!, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
        if (footnote != null) ...[
          const SizedBox(height: 10),
          InkWell(
            onTap: onFootnote,
            child: Text(footnote!,
                textAlign: TextAlign.center,
                style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12, height: 1.4)),
          ),
        ],
      ]),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.valueKey});
  final String label;
  final String value;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
          Text(value,
              key: valueKey,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.ink, fontSize: YukLocalText.s13, fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }
}

Widget _pill(String text, Color fg, Color bg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(color: fg, fontSize: YukLocalText.s12, fontWeight: FontWeight.w700)),
    );

/// Машина картаси (намуна): тур, исм·рақам, Бўш/Банд, Масофа / Етиб келиш / Сиғим,
/// «Масофа эълон берилган жойдан · Қаергача боради: …», [Батафсил] [Қўнғироқ қилиш].
class YukLocalTruckCard extends StatelessWidget {
  const YukLocalTruckCard({
    super.key,
    required this.row,
    required this.mine,
    required this.onCall,
    required this.onDetails,
    required this.onEdit,
    required this.onDelete,
    this.onRenew,
  });

  final YukLocalDriverRanked row;
  final bool mine;
  final VoidCallback onCall;
  final VoidCallback onDetails;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// Ўз эълони, муддати ≤3 кун ёки ўтган — «Узайтириш».
  final VoidCallback? onRenew;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final d = row.driver;
    final who = [d.ownerName.trim(), d.plateNumber.trim()].where((s) => s.isNotEmpty).join(' · ');
    final busy = d.loadStatus == YukLocalLoadStatus.busy;
    final expired = mine && d.isExpired();
    final cap = d.capacityKg > 0 ? '${formatPrice(d.capacityKg)}${context.tr('yuk_kg_short')}' : '—';
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: mine ? c.ok : c.line, width: mine ? 1.4 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onDetails,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: c.okSoft, borderRadius: BorderRadius.circular(12)),
                child: Icon(yukLocalVehicleIcon(d.vehicleType), color: c.ok, size: 24),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr(yukVehicleLabelKey(d.vehicleType)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink, fontSize: YukLocalText.s15, fontWeight: FontWeight.w800)),
                  if (who.isNotEmpty)
                    Text(who,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.ink2, fontSize: YukLocalText.s13)),
                ]),
              ),
              const SizedBox(width: 6),
              if (expired)
                _pill(context.tr('yuk_local_expired'), c.warn, c.warnSoft)
              else if (mine)
                _pill(context.tr('yuk_mine'), c.ok, c.okSoft)
              else
                _pill(context.tr(busy ? 'yuk_lc_status_busy' : 'yuk_lc_status_free'), busy ? c.warn : c.ok,
                    busy ? c.warnSoft : c.okSoft),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              _Fact(
                context.tr('yuk_lc_f_distance'),
                row.distanceKnown ? context.tr('yuk_lc_km').replaceAll('{n}', yukLocalKm(row.roadKm)) : '—',
                valueKey: ValueKey('yuk_local_km_${d.id}'),
              ),
              const SizedBox(width: 6),
              _Fact(
                context.tr('yuk_lc_f_eta'),
                row.distanceKnown ? context.tr('yuk_lc_min').replaceAll('{n}', '${row.etaMinutes}') : '—',
              ),
              const SizedBox(width: 6),
              _Fact(context.tr('yuk_lc_f_capacity'), cap),
            ]),
            const SizedBox(height: 6),
            Text(
              context.tr('yuk_lc_note').replaceAll('{to}', yukLocalRadiusLabel(context, d.acceptRadiusKm)),
              style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12),
            ),
            const SizedBox(height: 8),
            if (mine)
              Row(children: [
                if (onRenew != null) ...[
                  Expanded(
                    child: FilledButton.tonal(
                      key: ValueKey('yuk_local_renew_${d.id}'),
                      onPressed: onRenew,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                      child: FittedBox(child: Text(context.tr('yuk_local_renew'), maxLines: 1)),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: OutlinedButton(
                    onPressed: onEdit,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42), foregroundColor: c.ink),
                    child: FittedBox(child: Text(context.tr('edit'), maxLines: 1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: onDelete,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42), foregroundColor: c.danger),
                    child: FittedBox(child: Text(context.tr('delete'), maxLines: 1)),
                  ),
                ),
              ])
            else
              Row(children: [
                Expanded(
                  flex: 10,
                  child: OutlinedButton(
                    onPressed: onDetails,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42), foregroundColor: c.ink),
                    child: FittedBox(child: Text(context.tr('yuk_lc_details'), maxLines: 1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 13,
                  child: FilledButton.icon(
                    key: ValueKey('yuk_local_call_${d.id}'),
                    onPressed: onCall,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.ok,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(42),
                    ),
                    icon: const Icon(Icons.call_rounded, size: 18),
                    label: FittedBox(
                      child: Text(context.tr('yuk_ic_call_btn'),
                          maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ]),
          ]),
        ),
      ),
    );
  }
}

/// «Юким бор» карта: нима, оғирлик, қачон, қаердан → қаерга.
class YukLocalCargoCard extends StatelessWidget {
  const YukLocalCargoCard({
    super.key,
    required this.item,
    required this.mine,
    required this.distanceKm,
    required this.onCall,
    required this.onDelete,
  });

  final YukListing item;
  final bool mine;

  /// Кўраётган машина эгасидан юк олинадиган жойгача (тўғри чизиқ × йўл), `null` — номаълум.
  final double? distanceKm;
  final VoidCallback onCall;
  final VoidCallback onDelete;

  static String whenLabel(BuildContext context, YukListing item, {DateTime? now}) {
    final d = item.departDate;
    String day = '';
    if (d != null) {
      final today = YukListing.dayOf(now ?? DateTime.now());
      final diff = d.difference(today).inDays;
      day = diff == 0
          ? context.tr('yuk_lc_today')
          : diff == 1
              ? context.tr('yuk_lc_tomorrow')
              : '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';
    }
    return [day, item.departTime].where((s) => s.isNotEmpty).join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final weight = (item.weightKg ?? 0) > 0 ? '${formatPrice(item.weightKg!)}${context.tr('yuk_kg_short')}' : '';
    final meta = [weight, whenLabel(context, item)].where((s) => s.isNotEmpty).join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: mine ? c.ok : c.line, width: mine ? 1.4 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.inventory_2_rounded, color: c.warn, size: 24),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.cargo ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.ink, fontSize: YukLocalText.s15, fontWeight: FontWeight.w800)),
              if (meta.isNotEmpty)
                Text(meta, style: TextStyle(color: c.ink2, fontSize: YukLocalText.s13)),
            ]),
          ),
          if (mine) _pill(context.tr('yuk_mine'), c.ok, c.okSoft),
        ]),
        const SizedBox(height: 8),
        Text('${item.from.isEmpty ? '—' : item.from}  →  ${item.to}',
            style: TextStyle(color: c.ink, fontSize: YukLocalText.s13, fontWeight: FontWeight.w600)),
        if (distanceKm != null) ...[
          const SizedBox(height: 4),
          Text(context.tr('yuk_lc_cargo_from_you').replaceAll('{n}', yukLocalKm(distanceKm!)),
              style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
        ],
        const SizedBox(height: 8),
        if (mine)
          OutlinedButton(
            key: ValueKey('yuk_lc_cargo_delete_${item.id}'),
            onPressed: onDelete,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42), foregroundColor: c.danger),
            child: Text(context.tr('delete')),
          )
        else
          FilledButton.icon(
            key: ValueKey('yuk_lc_cargo_call_${item.id}'),
            onPressed: onCall,
            style: FilledButton.styleFrom(
              backgroundColor: c.ok,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(42),
            ),
            icon: const Icon(Icons.call_rounded, size: 18),
            label: Text(context.tr('yuk_ic_call_btn'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
      ]),
    );
  }
}
