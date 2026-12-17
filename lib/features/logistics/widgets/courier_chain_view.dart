// AVA LOGISTICS — курьерлар занжири (эга 2026-12-17, CONFIRMED).
//
// Жўнатувчи (буюртма экрани) ва қабул қилувчи (кузатув экрани) учун БИТТА виджет: занжир
// тартибида ҳар бўлак — қадам, курьер исми, машина, рақам, ТЕЛЕФОН, вақтлар; «Қўнғироқ»
// фақат шу бўлак фаол бўлганда (сервер `canCall`). Маълумот ва рухсат — серверда
// (`getShipmentTracking` / `listIncomingParcels({shipmentId})`); бу ерда фақат кўрсатиш.
// Мижозга «LEG» сўзи кўрсатилмайди (45-банд) — «1-курьер», «2-курьер».

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../intercity_taxi/intercity_driver_alert_text.dart' show formatPhoneForCallHint;
import '../domain/shipment_tracking.dart';
import '../ui/logistics_text.dart';

/// Қўнғироқ қилувчи (тестда алмаштирилади); `null` — мавжуд [callPhone] (`tel:`).
typedef ChainPhoneCaller = Future<bool> Function(String phone);

class CourierChainView extends StatelessWidget {
  const CourierChainView({super.key, required this.legs, this.caller});

  final List<TrackingLeg> legs;
  final ChainPhoneCaller? caller;

  @override
  Widget build(BuildContext context) {
    if (legs.isEmpty) return const SizedBox.shrink();
    final c = context.ava;
    return Column(
      key: const ValueKey('courier-chain'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('logistics_track_title'),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.ink2),
        ),
        const SizedBox(height: 6),
        for (final leg in legs) ...[
          _LegRow(leg: leg, multi: legs.length > 1, caller: caller ?? callPhone),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

class _LegRow extends StatelessWidget {
  const _LegRow({required this.leg, required this.multi, required this.caller});

  final TrackingLeg leg;
  final bool multi;
  final ChainPhoneCaller caller;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final i = leg.legIndex;
    final courier = leg.courier;
    final active = leg.canCall;
    final title = multi
        ? context.tr('logistics_track_courier_n').replaceAll('{n}', '${i + 1}')
        : context.tr('logistics_track_courier');
    final car = courier == null
        ? ''
        : [courier.carLabel, courier.carPlate].where((s) => s.trim().isNotEmpty).join(' · ');
    final times = <String>[
      if (leg.assignedAt != null) '${context.tr('logistics_track_assigned_at')}: ${logisticsDateLabel(leg.assignedAt)}',
      if (leg.pickedUpAt != null) '${context.tr('logistics_track_picked_at')}: ${logisticsDateLabel(leg.pickedUpAt)}',
      if (leg.completedAt != null)
        '${context.tr(leg.isLast ? 'logistics_track_delivered_at' : 'logistics_track_handed_at')}: '
            '${logisticsDateLabel(leg.completedAt)}',
    ];
    return Container(
      key: ValueKey('chain-leg-$i'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: active ? c.brandSoft : c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: active ? c.brand.withValues(alpha: 0.4) : c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                leg.step == TrackingStep.done ? Icons.check_circle : Icons.local_shipping_outlined,
                size: 15,
                color: leg.step == TrackingStep.done ? c.ok : c.brand,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.ink)),
              ),
              Text(
                context.tr(leg.step.l10nKey),
                key: ValueKey('chain-step-$i'),
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: active ? c.brand : c.ink2),
              ),
            ],
          ),
          if (courier != null && courier.name.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(courier.name, key: ValueKey('chain-name-$i'), style: TextStyle(fontSize: 13, color: c.ink)),
          ],
          if (car.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(car, key: ValueKey('chain-car-$i'), style: TextStyle(fontSize: 12, color: c.ink2)),
          ],
          if (leg.hasPhone) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.phone, size: 14, color: c.ink3),
                const SizedBox(width: 6),
                Expanded(
                  child: SelectableText(
                    formatPhoneForCallHint(leg.phone!),
                    key: ValueKey('chain-phone-$i'),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.ink),
                  ),
                ),
                if (leg.showCall)
                  FilledButton.icon(
                    key: ValueKey('chain-call-$i'),
                    onPressed: () async {
                      final ok = await caller(leg.phone!);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(context.tr('logistics_track_call_failed'))),
                        );
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: c.ok,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.call, size: 16),
                    label: Text(context.tr('logistics_track_call'), style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ],
          for (final t in times) ...[
            const SizedBox(height: 2),
            Text(t, style: TextStyle(fontSize: 11, color: c.ink3)),
          ],
        ],
      ),
    );
  }
}
