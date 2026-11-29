import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart';
import '../services/admin_supermarket_service.dart';

/// «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29) — админ: созламалар, шартномалар, «АВА махсус таклифи».
/// Ҳаммаси серверда текширилади ва аудитга ёзилади (sm_farmer_direct.js); бу экран фақат киритади ва кўрсатади.
class SmFarmersAdminTab extends StatefulWidget {
  const SmFarmersAdminTab({super.key, required this.service, this.db});

  final AdminSupermarketService service;
  final FirebaseFirestore? db;

  @override
  State<SmFarmersAdminTab> createState() => _SmFarmersAdminTabState();
}

/// Шартнома мажбуриятлари (эга 2026-11-29, CONFIRMED; сервер OBLIGATIONS_VERSION 'rice-v1').
const kSmFarmerObligations = <String>[
  '1. Келишилган ҳажмдаги гуручни етказиб бериш.',
  '2. Аниқ манзилни кўрсатиш (гуруч турган жой, курьер шу ердан олади).',
  '3. Бозорда нарх ўзгарса, иловадаги нархни дарҳол ўзгартириш.',
  '4. Нарх ўзгартирилмасдан буюртма тушса, гуручни шу эски нархда сотиш.',
  '5. Сифат тавсифга мос бўлиши (нав, ҳосил йили, саралаш, синган дон улуши). Мос келмаса — сотилган суммадан −15 % жарима ва харидорга пул қайтарилади.',
  '6. Қолдиқни тўғри кўрсатиш: тугаса — дарҳол «тугади»; қолдиқ бор деб турган ҳолда буюртмани рад этмаслик.',
  '7. Буюртма тушгач, белгиланган вақт ичида курьерга топшириш.',
  '8. Харидор телефони ва манзилидан фақат шу буюртма учун фойдаланиш.',
];

class _SmFarmersAdminTabState extends State<SmFarmersAdminTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _contracts = const [];
  List<Map<String, dynamic>> _sellers = const [];
  Map<String, dynamic>? _settings;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _offers = const [];

  FirebaseFirestore get _db => widget.db ?? FirebaseFirestore.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.service.farmerContracts();
      final s = await widget.service.loadFarmerSettings();
      final offers = await _db.collection('platform_products').where('smPartnerKey', isGreaterThan: '').limit(500).get();
      if (!mounted) return;
      setState(() {
        _contracts = r.contracts;
        _sellers = r.sellers;
        _settings = s;
        _offers = offers.docs.where((d) => d.data()['smSeller'] is Map).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
        _SettingsCard(
          key: ValueKey('farm_settings_${_settings?['version']}'),
          initial: _settings,
          onSave: (s, v) async {
            try {
              await widget.service.saveFarmerSettings(s, expectedVersion: v);
              _snack('Созламалар сақланди');
              await _load();
            } catch (e) {
              // Фойдаланувчига ички код кўрсатилмайди (25-банд) — тафсилот логда.
              debugPrint('[SmFarmersAdmin] FARMER_SETTINGS_SAVE_FAILED: $e');
              _snack('Созламаларни сақлаб бўлмади. Майдонларни текшириб, қайта уриниб кўринг.');
            }
          },
        ),
        const SizedBox(height: 16),
        Row(children: [
          const Expanded(child: Text('Шартномалар', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          FilledButton.icon(
            key: const ValueKey('farm_contract_new'),
            onPressed: _sellers.isEmpty ? null : () => _editContract(null),
            icon: const Icon(Icons.add),
            label: const Text('Янги шартнома'),
          ),
        ]),
        if (_sellers.isEmpty) const Text('Тасдиқланган Улгуржи сотувчиси (ҳамкор) йўқ — аввал ҳамкор тасдиқланади.'),
        for (final c in _contracts)
          Card(
            child: ListTile(
              key: ValueKey('farm_contract_${c['sellerId']}'),
              title: Text('${c['farmName'] ?? ''} · ${c['sellerType'] == 'farmer' ? 'Деҳқон' : 'Қайта сотувчи'}'),
              subtitle: Text('№ ${c['contractNo'] ?? ''} · ${c['signedAt'] ?? ''} — ${(c['validUntil'] ?? '') == '' ? 'муддатсиз' : c['validUntil']} · '
                  '${c['acceptance'] is Map ? 'оферта (иловада тасдиқ) · ' : ''}'
                  '${c['committedKg'] ?? 0} кг · ҳамкор: ${c['companyName'] ?? ''} · v${c['version'] ?? 0}'),
              trailing: Chip(
                label: Text(c['active'] == true ? 'Кучда' : '${c['status']}'),
                backgroundColor: c['active'] == true ? Colors.green.shade100 : Colors.grey.shade200,
              ),
              onTap: () => _editContract(c),
            ),
          ),
        const SizedBox(height: 16),
        const Text('Ҳамкор таклифлари (шартномали) — «AVA махсус таклифи»', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        if (_offers.isEmpty) const Text('Ҳозирча йўқ.'),
        for (final d in _offers) _offerTile(d),
      ],
    );
  }

  Widget _offerTile(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final x = d.data();
    final seller = x['smSeller'] as Map;
    final special = x['smSpecial'] is Map ? x['smSpecial'] as Map : null;
    final untilMs = special?['untilMs'] is num ? (special!['untilMs'] as num).toInt() : null;
    final on = untilMs != null && untilMs > DateTime.now().millisecondsSinceEpoch;
    return Card(
      child: ListTile(
        key: ValueKey('farm_offer_${d.id}'),
        title: Text('${x['name'] ?? d.id} · ${formatMoney((x['price'] as num?)?.toInt() ?? 0)}'),
        subtitle: Text('${seller['farmName'] ?? ''} · ${x['smGroupId'] ?? ''} · қолдиқ ${x['stock'] ?? 0} · ${x['smStatus'] ?? ''}'
            '${on ? ' · махсус: ${formatDateShort(DateTime.fromMillisecondsSinceEpoch(untilMs))} гача' : ''}'),
        trailing: on
            ? TextButton(
                onPressed: () => _special(d.id, remove: true),
                child: const Text('Махсусни олиш'),
              )
            : OutlinedButton(
                key: ValueKey('farm_special_${d.id}'),
                onPressed: () => _special(d.id),
                child: const Text('Махсус таклиф'),
              ),
      ),
    );
  }

  Future<void> _special(String productId, {bool remove = false}) async {
    if (remove) {
      try {
        await widget.service.setSpecialOffer(productId);
        _snack('Олинди');
        await _load();
      } catch (e) {
        _snack('$e');
      }
      return;
    }
    final days = TextEditingController(text: '7');
    final vol = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('AVA махсус таклифи'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Нарх — деҳқон белгилаган жорий нарх (келишилган арзон нархни деҳқон ўзи қўяди). Сотувчи, нарх, ҳажм ва муддат харидорга очиқ кўрсатилади.'),
          TextField(controller: days, decoration: const InputDecoration(labelText: 'Муддат (кун, 1–366)'), keyboardType: TextInputType.number),
          TextField(controller: vol, decoration: const InputDecoration(labelText: 'Акция ҳажми (ихтиёрий)'), keyboardType: TextInputType.number),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'Изоҳ (ихтиёрий)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Бекор')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сақлаш')),
        ],
      ),
    );
    if (ok != true) return;
    final d = int.tryParse(days.text.trim()) ?? 0;
    if (d < 1 || d > 366) return _snack('Муддат нотўғри');
    try {
      await widget.service.setSpecialOffer(productId,
          untilMs: DateTime.now().add(Duration(days: d)).millisecondsSinceEpoch,
          volume: num.tryParse(vol.text.trim().replaceAll(',', '.')),
          note: note.text.trim());
      _snack('Сақланди');
      await _load();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _editContract(Map<String, dynamic>? c) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ContractDialog(service: widget.service, sellers: _sellers, initial: c),
    );
    if (saved == true) await _load();
  }
}

/// Деҳқон гуручи созламалари — тушунарли изоҳлар (майдон калити → матн). Чегаралар сервернинг
/// validateFarmerSettings чегаралари билан бир хил; сервер барибир текширади. Бўш натижа — хато йўқ.
Map<String, String> smFarmerSettingsErrors({required String fee, required String grace, required String prep, required List<String> groups}) {
  final e = <String, String>{};
  final f = num.tryParse(fee.trim().replaceAll(',', '.'));
  if (f == null || f < 0 || f > 50) e['fee'] = 'Хизмат ҳақини 0 дан 50 гача % да ёзинг (масалан 10).';
  final g = int.tryParse(grace.trim());
  if (g == null || g < 0 || g > 240) e['grace'] = '0 дан 240 гача бутун дақиқа ёзинг (масалан 30).';
  final h = int.tryParse(prep.trim());
  if (h == null || h < 1 || h > 168) e['prep'] = '1 дан 168 гача бутун соат ёзинг (масалан 24).';
  if (groups.isEmpty) e['groups'] = 'Камида битта гуруҳ ёзинг (масалан rice).';
  return e;
}

class _SettingsCard extends StatefulWidget {
  const _SettingsCard({super.key, required this.initial, required this.onSave});

  final Map<String, dynamic>? initial;
  final Future<void> Function(Map<String, dynamic> settings, int expectedVersion) onSave;

  @override
  State<_SettingsCard> createState() => _SettingsCardState();
}

class _SettingsCardState extends State<_SettingsCard> {
  late final Map<String, dynamic> _i = widget.initial ?? const {};
  late String _stage = '${_i['stage'] ?? 'off'}';
  // Эга 2026-11-29: созлама ҳали йўқ бўлса — тасдиқланган қийматлар олдиндан (хизмат ҳақи 10 % етказиш билан,
  // эски нарх кафолати 30 дақиқа); топшириш муддати тасдиқланмаган — бўш (админ ўзи ёзади).
  late final _fee = TextEditingController(text: _i['feeBps'] is num ? '${(_i['feeBps'] as num) / 100}' : '10');
  late final _grace = TextEditingController(text: '${_i['priceGraceMin'] ?? 30}');
  late final _prep = TextEditingController(text: '${_i['prepHours'] ?? ''}');
  late final _groups = TextEditingController(text: (_i['groupIds'] is List ? _i['groupIds'] as List : const ['rice']).join(', '));
  late final _testers = TextEditingController(text: (_i['testerIds'] is List ? _i['testerIds'] as List : const []).join(', '));
  bool _busy = false;
  Map<String, String> _errors = const {};

  /// Сервер `validateFarmerSettings` чегаралари билан бир хил (фақат тушунарли изоҳ учун; сервер барибир текширади).
  Map<String, String> _validate() =>
      smFarmerSettingsErrors(fee: _fee.text, grace: _grace.text, prep: _prep.text, groups: _list(_groups.text));

  List<String> _list(String s) => [for (final x in s.split(RegExp(r'[,;\s]+'))) if (x.isNotEmpty) x];

  @override
  Widget build(BuildContext context) {
    final version = (_i['version'] as num?)?.toInt() ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Созламалар (v$version)', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Text('OFF — ҳеч ким кўрмайди; INTERNAL — админ ва тестерлар; PUBLIC — ҳамма харидорлар.'),
          DropdownButton<String>(
            key: const ValueKey('farm_stage'),
            value: const ['off', 'internal', 'public'].contains(_stage) ? _stage : 'off',
            items: const [
              DropdownMenuItem(value: 'off', child: Text('OFF')),
              DropdownMenuItem(value: 'internal', child: Text('INTERNAL')),
              DropdownMenuItem(value: 'public', child: Text('PUBLIC')),
            ],
            onChanged: (v) => setState(() => _stage = v ?? _stage),
          ),
          TextField(key: const ValueKey('farm_fee'), controller: _fee, decoration: InputDecoration(labelText: 'AVA хизмат ҳақи, % (етказиш билан; харидорга қўшилади)', errorText: _errors['fee'])),
          TextField(key: const ValueKey('farm_grace'), controller: _grace, decoration: InputDecoration(labelText: 'Эски нарх кафолати, дақиқа', errorText: _errors['grace'])),
          TextField(key: const ValueKey('farm_prep'), controller: _prep, decoration: InputDecoration(labelText: 'Курьерга топшириш муддати, соат', hintText: 'масалан 24', errorText: _errors['prep'])),
          TextField(controller: _groups, decoration: InputDecoration(labelText: 'Гуруҳлар (id, вергул билан)', errorText: _errors['groups'])),
          TextField(controller: _testers, decoration: const InputDecoration(labelText: 'Тестерлар (998…, вергул билан)')),
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('farm_settings_save'),
            onPressed: _busy
                ? null
                : () async {
                    final errs = _validate();
                    setState(() => _errors = errs);
                    if (errs.isNotEmpty) return;
                    final feePct = num.tryParse(_fee.text.trim().replaceAll(',', '.'));
                    final s = <String, dynamic>{
                      'stage': _stage,
                      'feeBps': feePct == null ? -1 : (feePct * 100).round(),
                      'priceGraceMin': int.tryParse(_grace.text.trim()) ?? -1,
                      'prepHours': int.tryParse(_prep.text.trim()) ?? -1,
                      'groupIds': _list(_groups.text),
                      'testerIds': _list(_testers.text),
                    };
                    setState(() => _busy = true);
                    await widget.onSave(s, version);
                    if (mounted) setState(() => _busy = false);
                  },
            child: const Text('Сақлаш'),
          ),
        ]),
      ),
    );
  }
}

class _ContractDialog extends StatefulWidget {
  const _ContractDialog({required this.service, required this.sellers, this.initial});

  final AdminSupermarketService service;
  final List<Map<String, dynamic>> sellers;
  final Map<String, dynamic>? initial;

  @override
  State<_ContractDialog> createState() => _ContractDialogState();
}

class _ContractDialogState extends State<_ContractDialog> {
  late final Map<String, dynamic> _i = widget.initial ?? const {};
  late final Map _p = _i['pickup'] is Map ? _i['pickup'] as Map : const {};
  late String _seller = '${_i['sellerId'] ?? (widget.sellers.isEmpty ? '' : widget.sellers.first['sellerId'])}';
  late String _type = '${_i['sellerType'] ?? 'farmer'}';
  late String _status = '${_i['status'] ?? 'active'}';
  late final _farm = TextEditingController(text: '${_i['farmName'] ?? ''}');
  late final _no = TextEditingController(text: '${_i['contractNo'] ?? ''}');
  late final _signed = TextEditingController(text: '${_i['signedAt'] ?? ''}');
  late final _until = TextEditingController(text: '${_i['validUntil'] ?? ''}');
  late final _scan = TextEditingController(text: '${_i['scanUrl'] ?? ''}');
  late final _kg = TextEditingController(text: '${_i['committedKg'] ?? ''}');
  late final _grown = TextEditingController(text: '${_i['grownArea'] ?? ''}');
  late final _district = TextEditingController(text: '${_p['districtId'] ?? ''}');
  late final _addr = TextEditingController(text: '${_p['address'] ?? ''}');
  late final _lat = TextEditingController(text: '${_p['lat'] ?? ''}');
  late final _lng = TextEditingController(text: '${_p['lng'] ?? ''}');
  late final _note = TextEditingController(text: '${_i['note'] ?? ''}');
  bool _agreed = false;
  bool _busy = false;
  String? _error;

  Widget _tf(String label, TextEditingController c, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TextField(controller: c, decoration: InputDecoration(labelText: label, hintText: hint, isDense: true, border: const OutlineInputBorder())),
      );

  Future<void> _save() async {
    final contract = <String, dynamic>{
      'sellerType': _type,
      'farmName': _farm.text.trim(),
      'contractNo': _no.text.trim(),
      'signedAt': _signed.text.trim(),
      'validUntil': _until.text.trim(),
      'scanUrl': _scan.text.trim(),
      'committedKg': int.tryParse(_kg.text.trim()) ?? 0,
      'grownArea': _grown.text.trim(),
      'status': _status,
      'note': _note.text.trim(),
      'pickup': {
        'districtId': _district.text.trim(),
        'address': _addr.text.trim(),
        'lat': double.tryParse(_lat.text.trim().replaceAll(',', '.')) ?? 0,
        'lng': double.tryParse(_lng.text.trim().replaceAll(',', '.')) ?? 0,
      },
    };
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.saveFarmerContract(_seller, contract);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.initial != null;
    return AlertDialog(
      title: Text(editing ? 'Шартнома (янги версия тарихга ёзилади)' : 'Янги шартнома'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('farm_c_seller'),
              initialValue: widget.sellers.any((s) => s['sellerId'] == _seller) ? _seller : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Ҳамкор (тасдиқланган Улгуржи сотувчиси)'),
              items: [
                for (final s in widget.sellers)
                  DropdownMenuItem(value: '${s['sellerId']}', child: Text('${s['companyName']} · ${s['sellerId']}')),
              ],
              onChanged: editing ? null : (v) => setState(() => _seller = v ?? _seller),
            ),
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Мақом'),
              items: const [
                DropdownMenuItem(value: 'farmer', child: Text('Деҳқон / етиштирувчи хўжалик')),
                DropdownMenuItem(value: 'reseller', child: Text('Қайта сотувчи')),
              ],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            _tf('Хўжалик номи (харидорга кўринади)', _farm),
            _tf('Шартнома рақами', _no),
            _tf('Имзоланган сана', _signed, hint: 'YYYY-MM-DD'),
            _tf('Амал қилиш муддати (ихтиёрий; бўш — бекор қилингунча)', _until, hint: 'YYYY-MM-DD'),
            _tf('Сканер нусхаси (https ҳавола, ихтиёрий)', _scan),
            _tf('Келишилган ҳажм, кг', _kg),
            _tf('Етиштирилган жой (харидорга кўринади)', _grown, hint: 'Масалан: Гурлан тумани, Навбаҳор МФЙ'),
            _tf('Олиш жойи — туман id', _district, hint: 'gurlan'),
            _tf('Олиш жойи — аниқ манзил (курьерга)', _addr),
            Row(children: [
              Expanded(child: _tf('Кенглик (lat)', _lat)),
              const SizedBox(width: 8),
              Expanded(child: _tf('Узунлик (lng)', _lng)),
            ]),
            DropdownButtonFormField<String>(
              initialValue: _status,
              decoration: const InputDecoration(labelText: 'Ҳолат'),
              items: const [
                DropdownMenuItem(value: 'active', child: Text('Кучда')),
                DropdownMenuItem(value: 'suspended', child: Text('Тўхтатилган')),
                DropdownMenuItem(value: 'ended', child: Text('Тугаган')),
              ],
              onChanged: (v) => setState(() => _status = v ?? _status),
            ),
            _tf('Изоҳ (ички)', _note),
            const SizedBox(height: 8),
            const Text('Деҳқон мажбуриятлари:', style: TextStyle(fontWeight: FontWeight.w700)),
            for (final o in kSmFarmerObligations) Text(o, style: const TextStyle(fontSize: 13)),
            CheckboxListTile(
              key: const ValueKey('farm_c_agreed'),
              contentPadding: EdgeInsets.zero,
              value: _agreed,
              onChanged: (v) => setState(() => _agreed = v == true),
              title: const Text('Шартномада шу мажбуриятлар бор ва деҳқон имзолаган'),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Бекор')),
        FilledButton(
          key: const ValueKey('farm_c_save'),
          onPressed: _busy || !_agreed || _seller.isEmpty ? null : _save,
          child: const Text('Сақлаш'),
        ),
      ],
    );
  }
}
