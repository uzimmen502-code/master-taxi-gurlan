// Сотувчининг ЖЎНАТИШ МАНЗИЛИ формаси (У1, 2026-10-09) — рўйхатдан ўтишда
// ва кейин («Менинг маҳсулотларим» баннери) бир хил виджет.
//
// Вилоят/туман — `geo_regions`/`geo_districts` (логистика формаси билан
// бир хил манба, `ServiceConfigRepository`); етказиш ҳақи зонаси туман
// бўйича аниқланади, шунинг учун иккаласи мажбурий. Манзил матни — курьер
// олиб кетиши учун. Координата ихтиёрий (GPS тугмаси).

import 'package:flutter/material.dart';

import '../../../core/geo/uz_bounds.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/service_config_holder.dart';
import '../../../models/geo_area.dart';
import '../../../models/map_picker_result.dart';
import '../../../repositories/service_config_repository.dart';
import '../../../services/location_service.dart';
import '../../map_picker/screens/map_picker_screen.dart';

/// Форма қиймати — соф, Firestore'сиз (тест учун).
class ShipFromDraft {
  const ShipFromDraft({
    this.regionId = '',
    this.districtId = '',
    this.address = '',
    this.lat,
    this.lng,
  });

  final String regionId;
  final String districtId;
  final String address;
  final double? lat;
  final double? lng;

  ShipFromDraft copyWith({
    String? regionId,
    String? districtId,
    String? address,
    double? lat,
    double? lng,
    bool clearCoords = false,
  }) =>
      ShipFromDraft(
        regionId: regionId ?? this.regionId,
        districtId: districtId ?? this.districtId,
        address: address ?? this.address,
        lat: clearCoords ? null : (lat ?? this.lat),
        lng: clearCoords ? null : (lng ?? this.lng),
      );

  /// Хато калити ёки `null` (тўғри). Вилоят + туман + манзил (≥5) шарт.
  ///
  /// [requireCoords] — ЯНГИ рўйхатдан ўтишда (эга, 2026-10-23): координата ҳам шарт ва Ўзбекистон
  /// чегарасида (rules `wholesaleSellerLocationRequiredOk` билан бир хил). Эски сотувчининг манзилини
  /// таҳрири қатъий эмас (`false`).
  String? validate({bool requireCoords = false}) {
    if (regionId.trim().isEmpty) return 'wholesale_err_region_required';
    if (districtId.trim().isEmpty) return 'wholesale_err_district_required';
    if (address.trim().length < 5) return 'wholesale_err_address_required';
    if (address.trim().length > 300) return 'wholesale_err_address_required';
    if (requireCoords && !inUzbekistanBounds(lat, lng)) return 'wholesale_err_location_required';
    return null;
  }
}

class ShipFromFields extends StatefulWidget {
  const ShipFromFields({
    super.key,
    required this.value,
    required this.onChanged,
    this.geoRepository,
    this.locate,
    this.locationRequired = false,
    this.titleKey = 'wholesale_ship_from_title',
    this.helpKey = 'wholesale_ship_from_help',
    this.addressLabelKey = 'wholesale_field_ship_address',
    this.compact = false,
  });

  /// Ихчам кўриниш (эга 2026-12-03, «AVA ҳамкори» формаси): вилоят+туман бир қаторда, тугмалар кичик. Сукут — эскиси.
  final bool compact;

  /// Сарлавҳа/изоҳ/манзил ёрлиғи калитлари: харидорнинг ЕТКАЗИШ манзили ҳам
  /// шу виджет билан олинади (4-босқич чекаути), фақат матн бошқа.
  final String titleKey;
  final String helpKey;
  final String addressLabelKey;

  final ShipFromDraft value;
  final ValueChanged<ShipFromDraft> onChanged;

  /// Янги рўйхатдан ўтишда: координата мажбурий (матн шуни айтади). Таҳрирда — ихтиёрий.
  final bool locationRequired;
  final ServiceConfigRepository? geoRepository;

  /// Тестда алмаштириш учун; стандарт — GPS.
  final Future<({double lat, double lng})?> Function()? locate;

  @override
  State<ShipFromFields> createState() => _ShipFromFieldsState();
}

class _ShipFromFieldsState extends State<ShipFromFields> {
  late final ServiceConfigRepository _geo = widget.geoRepository ?? ServiceConfigRepository();
  List<GeoRegion> _regions = const [];
  final Map<String, List<GeoDistrict>> _districts = {};
  bool _locating = false;

  /// Манзил харитадан тўлдирилганда матн майдони қайта қурилсин (`initialValue` ўзи янгиланмайди).
  int _addressNonce = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final regions = await _geo.fetchRegions();
    if (!mounted) return;
    setState(() => _regions = regions);
    if (widget.value.regionId.isNotEmpty) await _ensureDistricts(widget.value.regionId);
  }

  Future<void> _ensureDistricts(String regionId) async {
    if (regionId.isEmpty || _districts.containsKey(regionId)) return;
    final list = await _geo.fetchDistricts(regionId);
    if (mounted) setState(() => _districts[regionId] = list);
  }

  Future<void> _locateMe() async {
    setState(() => _locating = true);
    try {
      ({double lat, double lng})? p;
      if (widget.locate != null) {
        p = await widget.locate!();
      } else {
        final c = await const LocationService().getCurrentCoords();
        p = (lat: c.lat, lng: c.lng);
      }
      if (!mounted) return;
      if (p == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('wholesale_locate_failed'))),
        );
        return;
      }
      widget.onChanged(widget.value.copyWith(lat: p.lat, lng: p.lng));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('wholesale_locate_failed'))),
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Жойни мавжуд харита танлагичида белгилаш; манзил бўш бўлса, харита матни билан тўлдирилади.
  Future<void> _pickOnMap() async {
    final r = await Navigator.of(context).push<MapPickerResult>(
      MaterialPageRoute(builder: (_) => MapPickerScreen(title: context.tr('wholesale_pick_on_map'))),
    );
    if (r == null || !mounted) return;
    var next = widget.value.copyWith(lat: r.lat, lng: r.lng);
    if (widget.value.address.trim().isEmpty && r.label.trim().isNotEmpty) {
      next = next.copyWith(address: r.label.trim());
      setState(() => _addressNonce++);
    }
    widget.onChanged(next);
  }

  Widget _regionField(ShipFromDraft v, String? regionValue, InputDecoration Function(String) deco) => DropdownButtonFormField<String>(
        key: ValueKey('ship-region-${_regions.length}-$regionValue'),
        initialValue: regionValue,
        isExpanded: true,
        decoration: deco('logistics_region'),
        items: [for (final r in _regions) DropdownMenuItem(value: r.id, child: Text(r.nameFor(context.contentLang), overflow: TextOverflow.ellipsis))],
        onChanged: (id) {
          final rid = id ?? '';
          widget.onChanged(v.copyWith(regionId: rid, districtId: ''));
          _ensureDistricts(rid);
        },
      );

  Widget _districtField(ShipFromDraft v, List<GeoDistrict> districts, String? districtValue, InputDecoration Function(String) deco) =>
      DropdownButtonFormField<String>(
        key: ValueKey('ship-district-${v.regionId}-${districts.length}-$districtValue'),
        initialValue: districtValue,
        isExpanded: true,
        decoration: deco('logistics_district'),
        items: [for (final d in districts) DropdownMenuItem(value: d.id, child: Text(d.nameFor(context.contentLang), overflow: TextOverflow.ellipsis))],
        onChanged: v.regionId.isEmpty ? null : (id) => widget.onChanged(v.copyWith(districtId: id ?? '')),
      );

  Widget _compactButton(IconData icon, String key, VoidCallback onTap, {bool busy = false}) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: _locating ? null : onTap,
        icon: busy
            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, size: 15),
        label: Text(context.tr(key), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    final districts = _districts[v.regionId] ?? const <GeoDistrict>[];
    final regionValue = _regions.any((r) => r.id == v.regionId) ? v.regionId : null;
    final districtValue = districts.any((d) => d.id == v.districtId) ? v.districtId : null;
    InputDecoration deco(String key) =>
        InputDecoration(labelText: context.tr(key), border: const OutlineInputBorder(), isDense: true);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr(widget.titleKey), style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(context.tr(widget.helpKey), style: TextStyle(fontSize: 12, color: AppColors.sectionMuted)),
        const SizedBox(height: 10),
        if (widget.compact)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _regionField(v, regionValue, deco)),
            const SizedBox(width: 8),
            Expanded(child: _districtField(v, districts, districtValue, deco)),
          ])
        else ...[
        DropdownButtonFormField<String>(
          key: ValueKey('ship-region-${_regions.length}-$regionValue'),
          initialValue: regionValue,
          decoration: deco('logistics_region'),
          items: [for (final r in _regions) DropdownMenuItem(value: r.id, child: Text(r.nameFor(context.contentLang)))],
          onChanged: (id) {
            final rid = id ?? '';
            widget.onChanged(v.copyWith(regionId: rid, districtId: ''));
            _ensureDistricts(rid);
          },
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey('ship-district-${v.regionId}-${districts.length}-$districtValue'),
          initialValue: districtValue,
          decoration: deco('logistics_district'),
          items: [for (final d in districts) DropdownMenuItem(value: d.id, child: Text(d.nameFor(context.contentLang)))],
          onChanged: v.regionId.isEmpty ? null : (id) => widget.onChanged(v.copyWith(districtId: id ?? '')),
        ),
        ],
        const SizedBox(height: 8),
        TextFormField(
          key: ValueKey('ship-address-$_addressNonce'),
          initialValue: v.address,
          maxLength: 300,
          buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
          decoration: deco(widget.addressLabelKey),
          onChanged: (s) => widget.onChanged(v.copyWith(address: s)),
        ),
        const SizedBox(height: 8),
        if (widget.compact)
          Row(children: [
            Expanded(child: _compactButton(Icons.add_location_alt_rounded, 'wholesale_pick_on_map', _pickOnMap)),
            const SizedBox(width: 8),
            Expanded(child: _compactButton(Icons.my_location, 'ship_locate_short', _locateMe, busy: _locating)),
          ])
        else
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _locating ? null : _pickOnMap,
              icon: const Icon(Icons.add_location_alt_rounded, size: 18),
              label: Text(context.tr('wholesale_pick_on_map')),
            ),
            OutlinedButton.icon(
              onPressed: _locating ? null : _locateMe,
              icon: _locating
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.my_location, size: 18),
              label: Text(context.tr('wholesale_locate_me')),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          v.lat != null && v.lng != null
              ? context.tr('wholesale_location_set')
              : context.tr(widget.locationRequired
                  ? 'wholesale_location_required_hint'
                  : 'wholesale_location_optional'),
          style: TextStyle(fontSize: 12, color: AppColors.sectionMuted),
        ),
      ],
    );
  }
}

/// Стандарт қиймат — илова ҳозир қайси ҳудудда бўлса (сотувчи кўпинча ўз
/// туманида рўйхатдан ўтади); ўзгартириш мумкин.
ShipFromDraft shipFromDraftFromCurrentArea() => ShipFromDraft(
      regionId: ServiceConfigHolder.regionId,
      districtId: ServiceConfigHolder.districtId,
    );
