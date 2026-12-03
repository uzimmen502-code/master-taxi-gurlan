import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../models/ev_charging_station.dart';

/// 13-band: faqat mavjud maydonlar ko'rsatiladi, "jamoa tomonidan kiritilgan"
/// ishonchlilik ogohlantirishi doimiy — narx/quvvat mavjud bo'lganda ayniqsa
/// ko'rinadigan (170-band).
///
/// 2026-09-22: очиқ манба импорти учун ном + «Очиқ манбадан • ...» белгиси
/// қўшилди ([EvChargingStation.isImported]) — фойдаланувчи манба (OSM/TOK
/// BOR/Yashil Energiya) кимлигини кўради, лекин бу ҳам жамоа огоҳлантириши
/// каби «жойида текширилмаган» деган маънони англатади.
class EvStationCard extends StatelessWidget {
  const EvStationCard({
    super.key,
    required this.station,
    required this.distanceKm,
    required this.onNavigate,
    this.onSetOccupancy,
    this.onOwnerDelete,
  });

  final EvChargingStation station;
  final double? distanceKm;
  final VoidCallback onNavigate;

  /// Эга ўз станциясини ўчиради (эга 2026-12-03). `null` — тугма йўқ (эга эмас).
  final Future<void> Function()? onOwnerDelete;

  /// «Ҳозир банд / бўш» — жамоа хабари. `null` бўлса тугмалар йўқ.
  final Future<void> Function({required bool busy})? onSetOccupancy;

  @override
  Widget build(BuildContext context) {
    final hasPriceOrPower = station.hasPrice || station.hasPowerKw;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (onSetOccupancy != null) ...[
              _OccupancyRow(
                state: station.occupancyState,
                onSet: onSetOccupancy!,
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                const Text('⚡', style: TextStyle(fontSize: 22)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    station.hasName ? station.name! : context.tr('ev_trip_station'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (station.isImported) ...[
              const SizedBox(height: 4),
              Text(
                '${context.tr('ev_card_open_source')}${station.sourceProvider?.isNotEmpty == true ? " • ${station.sourceProvider}" : ""}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.black54,
                ),
              ),
            ],
            if (station.isPaidListing) ...[
              const SizedBox(height: 4),
              Text(
                context.tr('ev_card_official_listing'),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AvaLight.ok,
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (distanceKm != null)
              _line('📍', '${distanceKm!.toStringAsFixed(1)} ${context.tr('ev_trip_km')}'),
            if (station.region?.isNotEmpty == true) _line('🗺️', station.region!),
            if (station.hasAddress) _line('🏠', station.address!),
            if (station.hasChargingType)
              _line('⚡', station.chargingTypes.join(' + ')),
            if (station.hasConnectors)
              _line(
                '🔌',
                // `Бошқа` — Firestore'даги қиймат; кўриниши тилга қараб.
                station.connectors
                    .map((c) => c == 'Бошқа' ? context.tr('ev_connector_other') : c)
                    .join(', '),
              ),
            if (station.hasPowerKw) _line('🔋', '${station.powerKw} kW'),
            if (!station.hasPowerKw && station.hasPowerRatingsKw)
              _line(
                '🔋',
                context.trMsg('ev_card_power_options',
                    params: {'values': station.powerRatingsKw.join(" / ")}),
              ),
            if (station.hasSitePowerKw)
              _line(
                '🏭',
                context.trMsg('ev_card_site_power',
                    params: {'value': '${station.sitePowerKw}'}),
              ),
            if (station.hasPrice)
              _line(
                '💰',
                '${context.trMsg('ev_card_price', params: {'price': '${station.price}'})}${hasPriceOrPower ? " *" : ""}',
              ),
            if (station.hasOperatorName) _line('🏢', station.operatorName!),
            if (station.hasWorkingHours) _line('🕒', station.workingHours!),
            if (station.hasPhone) _linkLine('📞', station.phone!, 'tel:${station.phone}'),
            if (station.hasWebsite) _linkLine('🌐', station.website!, station.website!),
            if (station.hasNote) _line('📝', station.note!),
            if (station.hasSourceReportedStatus)
              _line(
                'ℹ️',
                context.trMsg('ev_card_source_status',
                    params: {'status': '${station.sourceReportedStatus}'}),
              ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline, size: 14, color: Colors.black54),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    hasPriceOrPower
                        ? '${context.tr('ev_card_disclaimer')}*'
                        : context.tr('ev_card_disclaimer'),
                    style: const TextStyle(fontSize: 11, color: Colors.black54),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: onNavigate,
                icon: const Icon(Icons.navigation_rounded),
                label: Text(context.tr('ev_card_navigate')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryDark,
                  foregroundColor: AppColors.onPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            if (onOwnerDelete != null) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton.icon(
                  key: const ValueKey('ev_station_owner_delete'),
                  onPressed: () => _confirmOwnerDelete(context),
                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.red),
                  label: Text(context.tr('ev_owner_delete'), style: const TextStyle(color: Colors.red)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Тасдиқ: харитадан йўқолади, тўланган пул ҚАЙТАРИЛМАЙДИ (эга шарти) — матнда очиқ айтилади.
  Future<void> _confirmOwnerDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('ev_owner_delete_title')),
        content: Text(ctx.tr('ev_owner_delete_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          TextButton(
            key: const ValueKey('ev_station_owner_delete_confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('delete'), style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    final doneText = context.tr('ev_owner_deleted');
    final errText = context.tr('ev_owner_delete_failed');
    try {
      await onOwnerDelete!();
      if (navigator.canPop()) navigator.pop();
      messenger?.showSnackBar(SnackBar(content: Text(doneText)));
    } catch (e) {
      debugPrint('[EvStationCard] EV_STATION_OWNER_DELETE_FAILED: $e');
      messenger?.showSnackBar(SnackBar(content: Text(errText), backgroundColor: Colors.red));
    }
  }

  Widget _line(String emoji, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 16)),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
          ],
        ),
      );

  Widget _linkLine(String emoji, String text, String url) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: InkWell(
          onTap: () => launchUrl(
            Uri.parse(url.startsWith('http') || url.startsWith('tel:') ? url : 'https://$url'),
            mode: LaunchMode.externalApplication,
          ),
          child: Row(
            children: [
              Text(emoji, style: const TextStyle(fontSize: 16)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 15,
                    color: Colors.blue,
                    decoration: TextDecoration.underline,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
}

/// «Ҳозир қандай?» — жамоа белгиси.
///
/// Бу `status` (станция умуман ишлайдими) ДАН БОШҚА нарса: у ҳозирги
/// бандликни билдиради ва `EvChargingStation.occupancyTtl` (30 дақиқа)
/// давомида амал қилади.
class _OccupancyRow extends StatelessWidget {
  const _OccupancyRow({required this.state, required this.onSet});

  final String state;
  final Future<void> Function({required bool busy}) onSet;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final (label, tone) = switch (state) {
      'free' => (context.tr('home_ev_free'), c.ok),
      'busy' => (context.tr('home_ev_busy'), c.warn),
      _ => (context.tr('home_ev_unknown'), c.ink3),
    };

    Future<void> mark(BuildContext ctx, {required bool busy}) async {
      await onSet(busy: busy);
      if (!ctx.mounted) return;
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(content: Text(ctx.tr('ev_occupancy_saved'))),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.circle, size: 10, color: tone),
            const SizedBox(width: 6),
            Text(
              label,
              style: AvaText.productName.copyWith(color: tone),
            ),
            const Spacer(),
            Text(
              context.tr('ev_occupancy_question'),
              style: AvaText.caption.copyWith(color: c.ink3),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => mark(context, busy: false),
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text(context.tr('ev_mark_free')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.ok,
                  side: BorderSide(color: c.ok),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => mark(context, busy: true),
                icon: const Icon(Icons.hourglass_bottom_rounded, size: 18),
                label: Text(context.tr('ev_mark_busy')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.warn,
                  side: BorderSide(color: c.warn),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}