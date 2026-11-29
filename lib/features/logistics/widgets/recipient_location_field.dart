// AVA LOGISTICS — «Қабул қилувчи манзили — харитада белгилаш» (эга 2026-11-29).
//
// Иловадаги МАВЖУД харита танлагичи (`MapPickerScreen`, google_maps_flutter —
// такси, бизнес харита, уй-жой, Улгуржи ҳам шуни ишлатади) очилади; янги харита
// стеки йўқ. Нуқта ИХТИЁРИЙ (эски APK юбормайди, манзил матни бор), лекин
// уйгача етказишда тавсия этилади. Текширув ва сақлаш — серверда (18, 40-банд).

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/map_picker_result.dart';
import '../../map_picker/screens/map_picker_screen.dart';
import '../domain/logistics_models.dart';

/// Харита танлагичини очиш — тестда алмаштирилади.
typedef RecipientPinPicker = Future<RecipientPin?> Function(BuildContext context, RecipientPin? current);

/// Мавжуд [MapPickerScreen] орқали нуқта олиш. Танланмаса — `null`.
Future<RecipientPin?> pickRecipientPinOnMap(BuildContext context, RecipientPin? current) async {
  final r = await Navigator.of(context).push<MapPickerResult>(
    MaterialPageRoute(
      builder: (_) => MapPickerScreen(
        title: context.tr('logistics_recipient_pin_title'),
        initialLat: current?.lat,
        initialLng: current?.lng,
      ),
    ),
  );
  // «Сақланган жойлар»даги координатасиз ёзув (0,0) — нуқта эмас.
  if (r == null || (r.lat == 0 && r.lng == 0)) return null;
  return RecipientPin(lat: r.lat, lng: r.lng);
}

class RecipientLocationField extends StatelessWidget {
  const RecipientLocationField({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.picker = pickRecipientPinOnMap,
  });

  final RecipientPin? value;
  final ValueChanged<RecipientPin?> onChanged;
  final bool enabled;
  final RecipientPinPicker picker;

  Future<void> _pick(BuildContext context) async {
    final p = await picker(context, value);
    if (p != null) onChanged(p);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final pin = value;
    if (pin == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('recipient-pin-add'),
            onPressed: enabled ? () => _pick(context) : null,
            style: OutlinedButton.styleFrom(
              foregroundColor: c.brand,
              side: BorderSide(color: c.brand.withValues(alpha: 0.5)),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.add_location_alt_outlined, size: 18),
            label: Text(context.tr('logistics_recipient_pin_add')),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr('logistics_recipient_pin_hint'),
            style: TextStyle(fontSize: 11, color: c.ink3),
          ),
        ],
      );
    }
    return Container(
      key: const ValueKey('recipient-pin-set'),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: c.brandSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.brand.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.location_on, color: c.brand, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('logistics_recipient_pin_set'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink),
                ),
                const SizedBox(height: 2),
                Text(pin.label, style: TextStyle(fontSize: 12, color: c.ink2)),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('recipient-pin-edit'),
            tooltip: context.tr('logistics_recipient_pin_change'),
            onPressed: enabled ? () => _pick(context) : null,
            icon: Icon(Icons.edit_location_alt_outlined, color: c.brand),
          ),
          IconButton(
            key: const ValueKey('recipient-pin-clear'),
            tooltip: context.tr('logistics_recipient_pin_remove'),
            onPressed: enabled ? () => onChanged(null) : null,
            icon: Icon(Icons.close, color: c.danger),
          ),
        ],
      ),
    );
  }
}
