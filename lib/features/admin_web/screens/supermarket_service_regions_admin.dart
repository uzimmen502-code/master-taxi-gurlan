// «AVA Супермаркет» — хизмат ҳудудлари (эга 2026-12-03; матнлар — Кирилл, админ конвенцияси).
// Ҳудуд — бутун вилоят. Қўшни вилоятнинг ўз марказидан узоқ, бошқа вилоят марказига яқин туманлари — шу ерда
// яқинроқ вилоятга бириктирилади. Ёзиш — фақат сервер (adminSetSmServiceRegions: версия қулфи, аудит, таклифлар вилояти).
import 'package:flutter/material.dart';

import '../services/admin_supermarket_service.dart';

class SmServiceRegionsSection extends StatefulWidget {
  const SmServiceRegionsSection({super.key, required this.service});
  final AdminSupermarketService service;

  @override
  State<SmServiceRegionsSection> createState() => _SmServiceRegionsSectionState();
}

typedef _Geo = ({String id, String name, String regionId});

class _SmServiceRegionsSectionState extends State<SmServiceRegionsSection> {
  Map<String, String> _overrides = {};
  int _version = 0;
  List<_Geo> _regions = const [];
  List<_Geo> _districts = const [];
  bool _loaded = false;
  bool _busy = false;
  bool _dirty = false;
  String? _msg;
  String? _pickDistrict;
  String? _pickRegion;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<_Geo> _geo(Object? raw) => [
        if (raw is List)
          for (final x in raw)
            if (x is Map) (id: '${x['id'] ?? ''}', name: '${x['name'] ?? x['id'] ?? ''}', regionId: '${x['regionId'] ?? ''}'),
      ]..sort((a, b) => a.name.compareTo(b.name));

  Future<void> _load() async {
    try {
      final r = await widget.service.getSmServiceRegions();
      if (!mounted) return;
      setState(() {
        _overrides = {
          if (r['overrides'] is Map)
            for (final e in (r['overrides'] as Map).entries) '${e.key}': '${e.value}',
        };
        _version = r['version'] is int ? r['version'] as int : 0;
        _regions = _geo(r['regions']);
        _districts = _geo(r['districts']);
        _loaded = true;
        _dirty = false;
      });
    } catch (e) {
      if (mounted) setState(() => _msg = 'Юклаб бўлмади: $e');
    }
  }

  String _regionName(String id) => _regions.firstWhere((r) => r.id == id, orElse: () => (id: id, name: id, regionId: '')).name;
  _Geo? _district(String id) {
    for (final d in _districts) {
      if (d.id == id) return d;
    }
    return null;
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final r = await widget.service.setSmServiceRegions(_version, _overrides);
      if (!mounted) return;
      setState(() => _msg = 'Сақланди. Янгиланган маҳсулотлар: ${r['offersUpdated'] ?? 0}');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _pickDistrict == null ? null : _district(_pickDistrict!);
    final regionChoices = [for (final r in _regions) if (d == null || r.id != d.regionId) r];
    return Column(
      key: const ValueKey('sm_service_regions'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Хизмат ҳудудлари', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        const Text(
          'Ҳудуд — бутун вилоят: харидорга ўз вилоятидаги барча ҳамкорларнинг маҳсулоти кўрсатилади. '
          'Қўшни вилоятнинг айрим тумани ўз вилоят марказидан узоқ, бошқа вилоят марказига яқин бўлса — уни шу ерда '
          'яқинроқ вилоятга бириктиринг. Шунда шу туман харидорлари ўша вилоят ҳамкорлари маҳсулотини кўради, '
          'шу тумандаги ҳамкорлар маҳсулоти ҳам ўша вилоятда сотилади.',
          style: TextStyle(color: Colors.black54),
        ),
        if (_msg != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_msg!, key: const ValueKey('sm_service_regions_msg'))),
        if (!_loaded && _msg == null) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
        if (_loaded) ...[
          const SizedBox(height: 8),
          if (_overrides.isEmpty) const Text('Бириктирилган туман йўқ — ҳар туман ўз вилоятида.'),
          for (final e in _overrides.entries)
            ListTile(
              key: ValueKey('sm_service_region_${e.key}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${_district(e.key)?.name ?? e.key} (${_regionName(_district(e.key)?.regionId ?? '')})'),
              subtitle: Text('→ ${_regionName(e.value)} вилояти ҳамкорлари'),
              trailing: IconButton(
                tooltip: 'Олиб ташлаш',
                icon: const Icon(Icons.close),
                onPressed: _busy ? null : () => setState(() {
                  _overrides = {..._overrides}..remove(e.key);
                  _dirty = true;
                }),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: 280,
              child: Autocomplete<_Geo>(
                key: const ValueKey('sm_service_region_district'),
                displayStringForOption: (g) => '${g.name} (${_regionName(g.regionId)})',
                optionsBuilder: (v) {
                  final q = v.text.trim().toLowerCase();
                  if (q.isEmpty) return const Iterable<_Geo>.empty();
                  return _districts.where((g) => g.name.toLowerCase().contains(q)).take(20);
                },
                onSelected: (g) => setState(() {
                  _pickDistrict = g.id;
                  if (_pickRegion == g.regionId) _pickRegion = null;
                }),
                fieldViewBuilder: (context, ctl, focus, onSubmit) => TextField(
                  controller: ctl,
                  focusNode: focus,
                  decoration: const InputDecoration(labelText: 'Туман', isDense: true, border: OutlineInputBorder()),
                ),
              ),
            ),
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String>(
                key: ValueKey('sm_service_region_target_${_pickDistrict ?? ''}'),
                initialValue: regionChoices.any((r) => r.id == _pickRegion) ? _pickRegion : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Бириктириладиган вилоят', isDense: true, border: OutlineInputBorder()),
                items: [for (final r in regionChoices) DropdownMenuItem(value: r.id, child: Text(r.name))],
                onChanged: (v) => setState(() => _pickRegion = v),
              ),
            ),
            OutlinedButton(
              key: const ValueKey('sm_service_region_add'),
              onPressed: _busy || _pickDistrict == null || _pickRegion == null
                  ? null
                  : () => setState(() {
                        _overrides = {..._overrides, _pickDistrict!: _pickRegion!};
                        _dirty = true;
                        _pickRegion = null;
                      }),
              child: const Text('Қўшиш'),
            ),
          ]),
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('sm_service_regions_save'),
            onPressed: _busy || !_dirty ? null : _save,
            child: const Text('Сақлаш'),
          ),
        ],
      ],
    );
  }
}
