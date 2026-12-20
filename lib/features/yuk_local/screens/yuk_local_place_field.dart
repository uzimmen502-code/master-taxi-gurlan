import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/location_area_service.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/map_picker_result.dart';
import '../../../services/location_service.dart';
import '../../map_picker/screens/map_picker_screen.dart';
import 'yuk_local_widgets.dart';

/// Танланган жой (GPS ёки харита).
typedef YukLocalPlace = ({double lat, double lng, String label});

/// Эълон тумани — нуқтадан (эга 2026-10-31: машина ТУРГАН жой). Geocoder
/// аниқламаса (вебда йўқ) — тепадаги танланган ҳудуд.
Future<({String districtId, String regionId})> yukLocalAreaOf(double lat, double lng) async {
  final area = await LocationAreaService().areaAt(lat, lng);
  if (area != null && area.districtId.isNotEmpty) {
    return (districtId: area.districtId, regionId: area.regionId);
  }
  final active = GeoContext.active;
  return (districtId: active.districtId, regionId: active.regionId);
}

/// Жой — «Ҳозирги жой (GPS)» ЁКИ «Харитадан танлаш» (мавжуд `map_picker`).
/// GPS'сиз (вебда ҳам) эълон бериш мумкин бўлди (A1 таҳлили, U10).
class YukLocalPlaceField extends StatefulWidget {
  const YukLocalPlaceField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.keyPrefix = 'yuk_lc_place',
    this.allowGps = true,
  });

  /// «Қаерга» учун alse — ҳозирги жой маъносиз, фақат харита.
  final bool allowGps;

  final String label;
  final YukLocalPlace? value;
  final ValueChanged<YukLocalPlace> onChanged;
  final String keyPrefix;

  @override
  State<YukLocalPlaceField> createState() => _YukLocalPlaceFieldState();
}

class _YukLocalPlaceFieldState extends State<YukLocalPlaceField> {
  bool _busy = false;
  String _mode = '';
  String? _error;

  Future<String> _labelOf(double lat, double lng, String fallback) async {
    try {
      final a = (await const LocationService().addressFromCoords(lat, lng) ?? '').trim();
      if (a.isNotEmpty) return a;
    } catch (_) {
      // Geocoder йўқ (веб) — координата матни қолади.
    }
    return fallback.isNotEmpty ? fallback : '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}';
  }

  Future<void> _gps() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _mode = 'gps';
      _error = null;
    });
    try {
      final c = await const LocationService().getCurrentCoords();
      final label = await _labelOf(c.lat, c.lng, '');
      if (!mounted) return;
      widget.onChanged((lat: c.lat, lng: c.lng, label: label));
    } catch (e) {
      debugPrint(jsonEncode({'action': 'yukLocalPlaceGps', 'result': 'error', 'errorCode': 'YUK_LOCAL_GPS_${e.runtimeType}'}));
      if (mounted) setState(() => _error = context.tr('yuk_local_need_gps'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _map() async {
    if (_busy) return;
    setState(() {
      _mode = 'map';
      _error = null;
    });
    final v = widget.value;
    final r = await Navigator.of(context).push<MapPickerResult>(MaterialPageRoute(
      builder: (_) => MapPickerScreen(
        title: context.tr('yuk_lc_loc_map'),
        initialLat: v?.lat,
        initialLng: v?.lng,
      ),
    ));
    if (r == null || !mounted || (r.lat.abs() < 0.000001 && r.lng.abs() < 0.000001)) return;
    setState(() => _busy = true);
    final label = await _labelOf(r.lat, r.lng, r.label);
    if (!mounted) return;
    setState(() => _busy = false);
    widget.onChanged((lat: r.lat, lng: r.lng, label: label));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    Widget btn(String key, String mode, IconData icon, VoidCallback onTap) {
      final on = _mode == mode && widget.value != null;
      return Expanded(
        child: OutlinedButton.icon(
          key: ValueKey('${widget.keyPrefix}_$mode'),
          onPressed: _busy ? null : onTap,
          style: OutlinedButton.styleFrom(
            foregroundColor: on ? c.ok : c.ink,
            backgroundColor: on ? c.okSoft : c.surface,
            side: BorderSide(color: on ? c.ok : c.line),
            minimumSize: const Size.fromHeight(42),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          icon: Icon(icon, size: 18),
          label: FittedBox(child: Text(context.tr(key), maxLines: 1, style: const TextStyle(fontSize: YukLocalText.s12, fontWeight: FontWeight.w700))),
        ),
      );
    }

    final v = widget.value;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.label.isNotEmpty) ...[
        Text(widget.label, style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
      ],
      Row(children: [
        if (widget.allowGps) ...[
          btn('yuk_lc_loc_gps', 'gps', Icons.my_location_rounded, _gps),
          const SizedBox(width: 8),
        ],
        btn('yuk_lc_loc_map', 'map', Icons.map_outlined, _map),
      ]),
      if (_busy)
        const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator(minHeight: 2))
      else if (v != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            Icon(Icons.place_rounded, size: 16, color: c.ok),
            const SizedBox(width: 4),
            Expanded(
              child: Text(v.label.isEmpty ? context.tr('yuk_lc_loc_set') : v.label,
                  key: ValueKey('${widget.keyPrefix}_label'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.ink, fontSize: YukLocalText.s12)),
            ),
          ]),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(_error!, style: TextStyle(color: c.danger, fontSize: YukLocalText.s12)),
        ),
    ]);
  }
}
