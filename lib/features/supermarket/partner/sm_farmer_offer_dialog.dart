import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/l10n/l10n_extension.dart';
import 'sm_partner_service.dart';

/// «Гуруч — деҳқондан тўғридан-тўғри» оммавий офертаси (эга 2026-11-29): деҳқон матнни ўқийди, маълумот киритади
/// ва тасдиқлайди — тасдиқ = имзо (сервер `partnerAcceptSmFarmerOffer`: версия, вақт, ким — сақланади, аудит).
class SmFarmerContractCard extends StatelessWidget {
  const SmFarmerContractCard({super.key, required this.info, required this.onOpen});

  final SmFarmerOfferInfo info;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = info.contract;
    final suspended = info.status == 'suspended' || info.status == 'ended';
    final String line;
    if (c == null) {
      line = context.tr('smp_farm_none');
    } else if (suspended) {
      line = context.tr('smp_farm_suspended');
    } else if (!info.acceptedCurrent) {
      line = context.tr('smp_farm_reaccept');
    } else {
      line = context.tr('smp_farm_active').replaceAll('{no}', '${c['contractNo'] ?? ''}').replaceAll('{date}', '${c['signedAt'] ?? ''}');
    }
    return Card(
      key: const ValueKey('smp_farm_card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('smp_farm_title'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 4),
          Text(line, key: const ValueKey('smp_farm_status'), style: TextStyle(color: suspended ? Colors.red : null)),
          if (!suspended) ...[
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('smp_farm_open'),
              onPressed: onOpen,
              child: Text(context.tr(c == null || !info.acceptedCurrent ? 'smp_farm_open' : 'smp_farm_update')),
            ),
          ],
        ]),
      ),
    );
  }
}

class SmFarmerOfferDialog extends StatefulWidget {
  const SmFarmerOfferDialog({super.key, required this.service, required this.info, this.locate});

  final SmPartnerService service;
  final SmFarmerOfferInfo info;

  /// Тест учун: жорий жой (lat, lng); бўлмаса — Geolocator.
  final Future<({double lat, double lng})?> Function()? locate;

  @override
  State<SmFarmerOfferDialog> createState() => _SmFarmerOfferDialogState();
}

class _SmFarmerOfferDialogState extends State<SmFarmerOfferDialog> {
  late final Map<String, dynamic> _c = widget.info.contract ?? const {};
  late final Map _p = _c['pickup'] is Map ? _c['pickup'] as Map : const {};
  late String _type = '${_c['sellerType'] ?? 'farmer'}';
  late final _farm = TextEditingController(text: '${_c['farmName'] ?? ''}');
  late final _grown = TextEditingController(text: '${_c['grownArea'] ?? ''}');
  late final _kg = TextEditingController(text: _c['committedKg'] == null || _c['committedKg'] == 0 ? '' : '${_c['committedKg']}');
  late final _addr = TextEditingController(text: '${_p['address'] ?? ''}');
  late final _district = TextEditingController(text: '${_p['districtId'] ?? GeoContext.home.districtId}');
  late double? _lat = (_p['lat'] as num?)?.toDouble();
  late double? _lng = (_p['lng'] as num?)?.toDouble();
  bool _agree = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final t in [_farm, _grown, _kg, _addr, _district]) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _gps() async {
    try {
      final p = await (widget.locate ?? _deviceLocation)();
      if (p == null) throw StateError('no location');
      setState(() {
        _lat = p.lat;
        _lng = p.lng;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = context.tr('smp_farm_gps_fail'));
    }
  }

  static Future<({double lat, double lng})?> _deviceLocation() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return null;
    final pos = await Geolocator.getCurrentPosition();
    return (lat: pos.latitude, lng: pos.longitude);
  }

  bool get _ok =>
      _agree &&
      _farm.text.trim().length >= 2 &&
      _grown.text.trim().length >= 3 &&
      (int.tryParse(_kg.text.trim()) ?? 0) > 0 &&
      _addr.text.trim().length >= 5 &&
      _district.text.trim().isNotEmpty &&
      _lat != null &&
      _lng != null;

  Future<void> _accept() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final no = await widget.service.acceptFarmerOffer(widget.info.offerVersion, {
        'sellerType': _type,
        'farmName': _farm.text.trim(),
        'grownArea': _grown.text.trim(),
        'committedKg': int.parse(_kg.text.trim()),
        'pickup': {'districtId': _district.text.trim(), 'address': _addr.text.trim(), 'lat': _lat, 'lng': _lng},
      });
      if (mounted) Navigator.of(context).pop(no);
    } catch (e) {
      if (!mounted) return;
      var msg = context.tr('smp_err_generic');
      if (e is FirebaseFunctionsException && e.details is Map && (e.details as Map)['messages'] is Map) {
        msg = '${((e.details as Map)['messages'] as Map)[context.contentLang] ?? msg}';
      }
      setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _tf(String key, String label, TextEditingController c, {TextInputType? kb}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: ValueKey('smp_farm_$key'),
          controller: c,
          keyboardType: kb,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    return AlertDialog(
      title: Text(context.tr('smp_farm_title')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Container(
              key: const ValueKey('smp_farm_text'),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(8)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final s in widget.info.textFor(lang))
                  Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(s, style: const TextStyle(fontSize: 14))),
              ]),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const ValueKey('smp_farm_type'),
              initialValue: _type == 'reseller' ? 'reseller' : 'farmer',
              decoration: InputDecoration(labelText: context.tr('smp_farm_type'), border: const OutlineInputBorder(), isDense: true),
              items: [
                DropdownMenuItem(value: 'farmer', child: Text(context.tr('smp_farm_type_farmer'))),
                DropdownMenuItem(value: 'reseller', child: Text(context.tr('smp_farm_type_reseller'))),
              ],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            const SizedBox(height: 8),
            _tf('name', context.tr('smp_farm_name'), _farm),
            _tf('grown', context.tr('smp_farm_grown'), _grown),
            _tf('volume', context.tr('smp_farm_volume'), _kg, kb: TextInputType.number),
            _tf('address', context.tr('smp_farm_address'), _addr),
            _tf('district', context.tr('smp_farm_district'), _district),
            OutlinedButton.icon(
              key: const ValueKey('smp_farm_gps'),
              onPressed: _busy ? null : _gps,
              icon: const Icon(Icons.my_location),
              label: Text(context.tr('smp_farm_gps')),
            ),
            if (_lat != null && _lng != null)
              Text(
                context.tr('smp_farm_gps_ok').replaceAll('{lat}', _lat!.toStringAsFixed(5)).replaceAll('{lng}', _lng!.toStringAsFixed(5)),
                key: const ValueKey('smp_farm_gps_ok'),
              ),
            CheckboxListTile(
              key: const ValueKey('smp_farm_agree'),
              contentPadding: EdgeInsets.zero,
              value: _agree,
              onChanged: (v) => setState(() => _agree = v == true),
              title: Text(context.tr('smp_farm_agree')),
            ),
            if (_error != null) Text(_error!, key: const ValueKey('smp_farm_error'), style: const TextStyle(color: Colors.red)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.tr('smp_cancel'))),
        FilledButton(
          key: const ValueKey('smp_farm_accept'),
          onPressed: _busy || !_ok ? null : _accept,
          child: Text(context.tr('smp_farm_accept')),
        ),
      ],
    );
  }
}
