import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../supermarket/domain/sm_taxonomy.dart';
import '../services/admin_supermarket_service.dart';

/// «Йўналишлар» (эга 2026-12-01): бош экрандаги плиткалар — номи (3 тил), расми, тартиби, категориялари.
/// Ҳар категория фақат битта йўналишда; категорияси йўқ йўналиш мижозга «Тез орада». Ёзувчи — сервер
/// `adminSetSupermarketDepartments` (версия, аудит). Сервер рўйхати бўлмаса — илова сукути кўрсатилади
/// (номлар тил файлларидан), биринчи «Сақлаш» уни серверга ёзади.
class SmDepartmentsAdminTab extends StatefulWidget {
  const SmDepartmentsAdminTab({super.key, required this.service});

  final AdminSupermarketService service;

  @override
  State<SmDepartmentsAdminTab> createState() => _SmDepartmentsAdminTabState();
}

class _SmDepartmentsAdminTabState extends State<SmDepartmentsAdminTab> {
  bool _loading = true;
  String? _loadError;
  SmTaxonomy _tx = SmTaxonomy.empty;
  List<SmDepartment> _list = const [];
  int _version = 0;
  bool _fromServer = false;
  String _updatedBy = '';
  DateTime? _updatedAt;
  int _sel = 0;
  bool _dirty = false;
  bool _busy = false;
  bool _uploading = false;
  List<String> _errors = const [];
  final Map<String, TextEditingController> _names = {
    for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) l: TextEditingController(),
  };
  final _newId = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _names.values) {
      c.dispose();
    }
    _newId.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final raw = await widget.service.loadTaxonomyRaw();
      final tx = SmTaxonomy.fromMap(raw);
      final server = raw != null && raw['departments'] is List && (raw['departments'] as List).isNotEmpty;
      var list = tx.departments;
      if (!server) {
        list = [
          for (final d in list) d.copyWith(names: await widget.service.defaultDepartmentNames(d.id)),
        ];
      }
      final at = raw?['departmentsUpdatedAt'];
      if (!mounted) return;
      setState(() {
        _tx = tx;
        _list = list;
        _fromServer = server;
        _version = (raw?['departmentsVersion'] as num?)?.toInt() ?? 0;
        _updatedBy = '${raw?['departmentsUpdatedBy'] ?? ''}';
        _updatedAt = at is Timestamp ? at.toDate() : null;
        _sel = 0;
        _dirty = false;
        _errors = const [];
        _loading = false;
      });
      _fillNames();
    } catch (e) {
      debugPrint('[SmAdmin] SM_DEPARTMENTS_LOAD_FAILED: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = 'Йўналишларни юклаб бўлмади. Қайта уриниб кўринг.';
        });
      }
    }
  }

  void _fillNames() {
    if (_list.isEmpty) return;
    final d = _list[_sel];
    for (final e in _names.entries) {
      e.value.text = d.names[e.key] ?? '';
    }
  }

  /// Таҳрир майдонларини танланган йўналишга ёзиш (бошқасига ўтишдан/сақлашдан олдин).
  void _commitNames() {
    if (_list.isEmpty) return;
    final names = {for (final e in _names.entries) if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim()};
    final d = _list[_sel];
    if (names.toString() == d.names.toString()) return;
    _replace(_sel, d.copyWith(names: names));
  }

  void _replace(int i, SmDepartment d) {
    final next = [..._list];
    next[i] = d;
    _list = next;
    _dirty = true;
  }

  void _select(int i) {
    _commitNames();
    setState(() => _sel = i);
    _fillNames();
  }

  void _move(int i, int delta) {
    _commitNames();
    final j = i + delta;
    if (j < 0 || j >= _list.length) return;
    final next = [..._list];
    final t = next[i];
    next[i] = next[j];
    next[j] = t;
    setState(() {
      _list = [for (final (k, d) in next.indexed) d.copyWith(order: k)];
      if (_sel == i) {
        _sel = j;
      } else if (_sel == j) {
        _sel = i;
      }
      _dirty = true;
    });
  }

  void _toggleCategory(String catId, bool on) {
    final d = _list[_sel];
    final ids = [...d.categoryIds];
    on ? ids.add(catId) : ids.remove(catId);
    // Таксономия тартибида сақланади.
    final order = [for (final c in _tx.categories) c.id];
    ids.sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
    setState(() => _replace(_sel, d.copyWith(categoryIds: ids)));
  }

  void _addNew() {
    final id = _newId.text.trim();
    final problems = <String>[
      if (!kSmIdRe.hasMatch(id)) 'ID: кичик лотин ҳарф билан бошланади (a-z, 0-9, _), 2–40 белги',
      if (_list.any((d) => d.id == id)) 'Бу ID аллақачон бор',
      if (_list.length >= 12) 'Йўналишлар 12 тадан ошмасин',
    ];
    if (problems.isNotEmpty) return setState(() => _errors = problems);
    _commitNames();
    setState(() {
      _list = [..._list, SmDepartment(id: id, order: _list.length, categoryIds: const [])];
      _sel = _list.length - 1;
      _dirty = true;
      _errors = const [];
      _newId.clear();
    });
    _fillNames();
  }

  void _remove(int i) {
    if (_list.length <= 1) return;
    setState(() {
      final next = [..._list]..removeAt(i);
      _list = [for (final (k, d) in next.indexed) d.copyWith(order: k)];
      _sel = _sel.clamp(0, _list.length - 1);
      _dirty = true;
    });
    _fillNames();
  }

  Future<void> _photo() async {
    final d = _list[_sel];
    setState(() => _uploading = true);
    try {
      final url = await widget.service.pickAndUploadDepartmentImage(d.id);
      if (url != null && mounted) setState(() => _replace(_sel, _list[_sel].copyWith(imageUrl: url)));
    } catch (e) {
      debugPrint('[SmAdmin] SM_DEPT_PHOTO_UPLOAD_FAILED: $e');
      if (mounted) setState(() => _errors = ['Расм юкланмади. Қайта уриниб кўринг.']);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Клиент текшируви (сервер `validateSupermarketDepartments` кўзгуси, Кирилл матн).
  List<String> _validate() => [
        for (final d in _list)
          if (const ['uz_Cyrl', 'uz_Latn', 'ru'].any((l) => (d.names[l] ?? '').trim().isEmpty))
            '«${d.names['uz_Cyrl'] ?? d.id}»: номи 3 тилда бўлиши шарт',
      ];

  Future<void> _save() async {
    _commitNames();
    final errs = _validate();
    setState(() => _errors = errs);
    if (errs.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.service.saveDepartments([for (final (k, d) in _list.indexed) d.copyWith(order: k).toMap()], _version);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Йўналишлар сақланди')));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _errors = ['$e']);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _maskPhone(String p) => p.length >= 9 ? '${p.substring(0, p.length - 7)} *** ** ${p.substring(p.length - 2)}' : p;

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_loadError!, key: const ValueKey('sm_dept_load_error')),
          const SizedBox(height: 8),
          FilledButton(onPressed: _load, child: const Text('Қайта уриниш')),
        ]),
      );
    }
    if (_tx.categories.isEmpty) {
      return const Center(child: Text('Аввал «Тоифалар ва гуруҳлар» табида таксономия яратинг.'));
    }
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900;
      final list = _listPanel();
      final editor = _list.isEmpty ? const SizedBox.shrink() : _editorPanel();
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_fromServer)
              Container(
                key: const ValueKey('sm_dept_default_note'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.amber.shade50, borderRadius: BorderRadius.circular(8)),
                child: const Text('Ҳозир иловадаги сукут рўйхати кўрсатиляпти. «Сақлаш» босилгач, у серверга ёзилади ва '
                    'бундан кейин шу ердан бошқарилади.'),
              ),
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: list),
                const SizedBox(width: 16),
                Expanded(child: editor),
              ])
            else ...[
              list,
              const SizedBox(height: 16),
              editor,
            ],
            if (_errors.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final e in _errors) Text(e, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (_dirty)
                TextButton(key: const ValueKey('sm_dept_reset'), onPressed: _busy ? null : _load, child: const Text('Бекор')),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('sm_dept_save'),
                onPressed: _busy || (!_dirty && _fromServer) ? null : _save,
                child: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Сақлаш'),
              ),
            ]),
          ],
        ),
      );
    });
  }

  Widget _listPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Бош экрандаги йўналишлар', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: Column(children: [
            for (final (i, d) in _list.indexed)
              ListTile(
                key: ValueKey('sm_dept_row_${d.id}'),
                selected: i == _sel,
                selectedTileColor: Colors.orange.shade50,
                onTap: () => _select(i),
                leading: Row(mainAxisSize: MainAxisSize.min, children: [
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    InkWell(key: ValueKey('sm_dept_up_${d.id}'), onTap: i == 0 ? null : () => _move(i, -1), child: const Icon(Icons.keyboard_arrow_up, size: 20)),
                    InkWell(key: ValueKey('sm_dept_down_${d.id}'), onTap: i == _list.length - 1 ? null : () => _move(i, 1), child: const Icon(Icons.keyboard_arrow_down, size: 20)),
                  ]),
                  const SizedBox(width: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: d.imageUrl.isEmpty
                          ? ColoredBox(color: Colors.grey.shade200, child: const Icon(Icons.image_outlined, size: 20))
                          : Image.network(d.imageUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                    ),
                  ),
                ]),
                title: Text(d.names['uz_Cyrl']?.isNotEmpty == true ? d.names['uz_Cyrl']! : d.id),
                subtitle: Text('${d.categoryIds.length} та категория'),
                trailing: Chip(
                  key: ValueKey('sm_dept_state_${d.id}'),
                  label: Text(d.isOpen ? 'Очиқ' : 'Тез орада', style: const TextStyle(fontSize: 12)),
                  backgroundColor: d.isOpen ? Colors.green.shade50 : Colors.grey.shade200,
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              key: const ValueKey('sm_dept_new_id'),
              controller: _newId,
              decoration: const InputDecoration(
                  labelText: 'Янги йўналиш ID (лотин, масалан stationery)', border: OutlineInputBorder(), isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(key: const ValueKey('sm_dept_add'), onPressed: _addNew, icon: const Icon(Icons.add), label: const Text('Янги')),
        ]),
        if (_updatedAt != null || _updatedBy.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Охирги ўзгариш: ${_maskPhone(_updatedBy)}'
            '${_updatedAt == null ? '' : ' · ${_updatedAt!.toLocal().toString().substring(0, 16)}'} · версия $_version',
            key: const ValueKey('sm_dept_last_change'),
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
        ],
      ],
    );
  }

  Widget _editorPanel() {
    final d = _list[_sel];
    final owner = <String, String>{
      for (final x in _list)
        if (x.id != d.id)
          for (final c in x.categoryIds) c: x.names['uz_Cyrl'] ?? x.id,
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text('Таҳрирлаш: ${d.names['uz_Cyrl'] ?? d.id}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              if (_list.length > 1)
                TextButton.icon(
                  key: const ValueKey('sm_dept_remove'),
                  onPressed: () => _remove(_sel),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Ўчириш'),
                ),
            ]),
            const SizedBox(height: 8),
            const Text('Расм (бош экран плиткаси)', style: TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: d.imageUrl.isEmpty
                      ? ColoredBox(color: Colors.grey.shade200, child: const Icon(Icons.image_outlined))
                      : Image.network(d.imageUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const ValueKey('sm_dept_photo'),
                onPressed: _uploading ? null : _photo,
                icon: _uploading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.upload_outlined),
                label: Text(d.imageUrl.isEmpty ? 'Расм юклаш' : 'Расм алмаштириш'),
              ),
            ]),
            const SizedBox(height: 12),
            const Text('Номи (3 тилда, мажбурий)', style: TextStyle(fontSize: 12)),
            for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru'])
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: TextField(
                  key: ValueKey('sm_dept_name_$l'),
                  controller: _names[l],
                  onChanged: (_) => setState(() => _dirty = true),
                  decoration: InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true),
                ),
              ),
            const SizedBox(height: 12),
            const Text('Категориялар (ҳар бири фақат битта йўналишда)', style: TextStyle(fontSize: 12)),
            for (final c in _tx.categories)
              CheckboxListTile(
                key: ValueKey('sm_dept_cat_${c.id}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: d.categoryIds.contains(c.id),
                onChanged: owner.containsKey(c.id) ? null : (v) => _toggleCategory(c.id, v == true),
                title: Text(c.name('uz_Cyrl')),
                subtitle: owner.containsKey(c.id) ? Text('«${owner[c.id]}» йўналишида', style: const TextStyle(fontSize: 11)) : null,
              ),
            const SizedBox(height: 4),
            Text('Категорияси йўқ йўналиш мижозга «Тез орада» бўлиб кўринади.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          ],
        ),
      ),
    );
  }
}
