// «AVA ҳамкори» (эга 2026-12-03) — админ: ҳамкорлар реестри (сонлар, тўхтатиш/фаоллаштириш) ва воситачилик ҳақи
// ставкалари (умумий / йўналиш / категория / гуруҳ / муайян ҳамкор; энг аниқ ютади). Матнлар — Кирилл (админ конвенцияси).
// Ҳаммаси сервер callable'лари орқали (supermarket.js); ставка версияланади, эски буюртмада эски ставка қолади.
import 'package:flutter/material.dart';

import '../services/admin_supermarket_service.dart';

/// Фоиз матни → бутун bps (соф; float ишлатилмайди — 8-банд): '8' → 800, '2,5' → 250, '' → null, нотўғри → -1.
int? smPercentToBps(String raw) {
  final s = raw.trim().replaceAll(',', '.').replaceAll('%', '').trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'^(\d{1,2})(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) return -1;
  final frac = (m.group(2) ?? '').padRight(2, '0');
  final bps = int.parse(m.group(1)!) * 100 + int.parse(frac);
  return bps > 5000 ? -1 : bps;
}

/// bps → фоиз матни: 800 → '8', 250 → '2,5', null → ''.
String smBpsToPercent(Object? bps) {
  if (bps is! num) return '';
  final v = bps.toInt();
  final whole = v ~/ 100;
  final frac = v % 100;
  if (frac == 0) return '$whole';
  final f = frac % 10 == 0 ? '${frac ~/ 10}' : frac.toString().padLeft(2, '0');
  return '$whole,$f';
}

const kSmLegalLabels = {
  'legal_entity': 'Юридик шахс',
  'yatt': 'ЯТТ',
  'farm': 'Фермер хўжалиги',
  'dehqon': 'Деҳқон хўжалиги',
  'self_employed': 'Ўзини ўзи банд қилган',
};

const _stateLabels = {
  'active': ('Фаол', Colors.green),
  'suspended': ('Тўхтатилган', Colors.red),
  'offer_update': ('Янги оферта кутилмоқда', Colors.orange),
  // Ҳамкорликни ўзи тугатган (сервер partnerAccessState 'left').
  'left': ('Чиқиб кетган', Colors.blueGrey),
};

/// Қабул қилинган оферта версияси ёрлиғи: 'partner-offer-v2' → 'v2'; бошқа шакл — ўзи (хом); бўш — ''.
String smOfferVersionLabel(Object? raw) {
  final s = raw is String ? raw.trim() : '';
  final m = RegExp(r'-v(\d+)$').firstMatch(s);
  return m == null ? s : 'v${m.group(1)}';
}

/// Ҳамкор/сотувчи оферта белгиси (эга 2026-12-14): янгиси бор — «Оферта vX · янгиси бор» (огоҳлантириш ранги),
/// акс ҳолда хира «Оферта vX». Қабул қилинган версия йўқ — ҳеч нарса.
Widget smOfferBadge({required Object? acceptedVersion, required bool newer, Key? key}) {
  final v = smOfferVersionLabel(acceptedVersion);
  if (v.isEmpty) return const SizedBox.shrink();
  return Container(
    key: key,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: newer ? Colors.orange.shade50 : Colors.grey.shade100,
      borderRadius: BorderRadius.circular(10),
      border: newer ? Border.all(color: Colors.orange.shade300) : null,
    ),
    child: Text(
      newer ? 'Оферта $v · янгиси бор' : 'Оферта $v',
      style: TextStyle(
        fontSize: 12,
        fontWeight: newer ? FontWeight.w700 : FontWeight.w500,
        color: newer ? Colors.orange.shade900 : Colors.black54,
      ),
    ),
  );
}

String _nm(Object? names, String fallback) => names is Map && '${names['uz_Cyrl'] ?? ''}'.isNotEmpty ? '${names['uz_Cyrl']}' : fallback;

/// Ҳамкорлар реестри.
class SmPartnerRegistrySection extends StatefulWidget {
  const SmPartnerRegistrySection({super.key, required this.service});
  final AdminSupermarketService service;

  @override
  State<SmPartnerRegistrySection> createState() => _SmPartnerRegistrySectionState();
}

class _SmPartnerRegistrySectionState extends State<SmPartnerRegistrySection> {
  List<Map<String, dynamic>> _partners = const [];
  Map<String, dynamic> _counts = const {};
  bool _autoReady = true;
  final _pct = TextEditingController(text: '20');
  bool _busy = false;

  @override
  void dispose() {
    _pct.dispose();
    super.dispose();
  }

  Future<void> _savePct() async {
    final v = int.tryParse(_pct.text.trim());
    if (v == null || v < 1 || v > 90) return setState(() => _msg = 'Фоиз 1–90 оралиғида бўлсин');
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await widget.service.setSmLowStockPct(v);
      if (mounted) setState(() => _msg = 'Сақланди: $v % қолганда сотувчига хабар');
    } catch (e) {
      if (mounted) setState(() => _msg = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
  bool _loaded = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.service.listSmPartners();
      if (!mounted) return;
      setState(() {
        _partners = [for (final p in (r['partners'] is List ? r['partners'] as List : const [])) if (p is Map) Map<String, dynamic>.from(p)];
        _counts = r['counts'] is Map ? Map<String, dynamic>.from(r['counts'] as Map) : const {};
        // Сервер бермаса (эски) — авто (сервер сукути ҳам авто).
        _autoReady = !(r['flow'] is Map && (r['flow'] as Map)['autoReady'] == false);
        final pct = r['flow'] is Map ? (r['flow'] as Map)['lowStockPct'] : null;
        _pct.text = '${pct is num ? pct.toInt() : 20}';
        _loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => _msg = 'Юклаб бўлмади: $e');
    }
  }

  Future<void> _setStatus(Map<String, dynamic> p, String status) async {
    var reason = '';
    if (status == 'suspended') {
      final ctl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('«${p['companyName']}» — вақтинча тўхтатиш'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Ҳамкорнинг барча маҳсулотлари харидорлардан яширилади. Ҳамкор ўзи қайта ёқа олмайди.'),
            TextField(key: const ValueKey('smpa_reason'), controller: ctl, autofocus: true, decoration: const InputDecoration(labelText: 'Сабаб')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Бекор')),
            FilledButton(key: const ValueKey('smpa_reason_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Тўхтатиш')),
          ],
        ),
      );
      if (ok != true) return;
      reason = ctl.text.trim();
      if (reason.length < 3) return setState(() => _msg = 'Сабаб ёзинг (камида 3 белги)');
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await widget.service.setSmPartnerStatus('${p['partnerId']}', status, reason: reason);
      if (mounted) setState(() => _msg = status == 'suspended' ? 'Тўхтатилди' : 'Фаоллаштирилди');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setFlow(bool v) async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await widget.service.setSmPartnerFlow(v);
      if (mounted) setState(() => _msg = v ? 'Авто режим ёқилди' : 'Мануал режим: диспетчер чиқаради');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _count(String label, Object? n, {String? id}) => Expanded(
        child: Card(
          key: id == null ? null : ValueKey('smpa_count_$id'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Column(children: [
              Text('${n is num ? n.toInt() : 0}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!_loaded && _msg == null) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Супермаркет ҳамкорлари', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const Text('Ариза йўқ: рўйхатдан ўтиб офертани қабул қилган сотувчи дарҳол фаол. Админ тўхтата олади.',
          style: TextStyle(color: Colors.black54)),
      const SizedBox(height: 8),
      Row(key: const ValueKey('smpa_counts'), children: [
        _count('Жами', _counts['total']),
        _count('Фаол', _counts['active']),
        _count('Тўхтатилган', _counts['suspended']),
        _count('Янги оферта', _counts['offer_update']),
        _count('Чиқиб кетган', _counts['left'], id: 'left'),
        // Сервер рўйхати саҳифасиз (барча ҳамкорлар, ≤ 1000 — counts.total билан бир манба): сон рўйхатдан ҳисобланади.
        _count('Янги офертани қабул қилмаган', _partners.where((p) => p['newerOfferAvailable'] == true).length, id: 'newer_offer'),
      ]),
      // Авто/мануал (эга 2026-12-03): ҳамма ҳамкор «Тайёр» босгач буюртма курьерга ўзи чиқадими ёки диспетчер чиқарадими.
      SwitchListTile(
        key: const ValueKey('smpa_flow_auto'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Ҳамма ҳамкор тайёр бўлса — буюртма курьерга автоматик чиқади'),
        subtitle: Text(_autoReady
            ? 'Авто: диспетчер аралашмайди (керак бўлса доскада қўлда ҳам чиқаради)'
            : 'Мануал: ҳамкорлар тайёр бўлгач диспетчерга хабар боради, у доскада «Тайёр» қилади'),
        value: _autoReady,
        onChanged: _busy ? null : _setFlow,
      ),
      // Қолдиқ огоҳлантириши (эга 2026-12-03 «масалан 20 % қолганда сотувчига хабар»).
      Row(children: [
        const Expanded(child: Text('Сотувчига «маҳсулот камайди» хабари — киритган миқдорининг шу фоизи қолганда')),
        SizedBox(
          width: 80,
          child: TextField(
            key: const ValueKey('smpa_low_pct'),
            controller: _pct,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(isDense: true, suffixText: '%', border: OutlineInputBorder()),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(key: const ValueKey('smpa_low_pct_save'), onPressed: _busy ? null : _savePct, child: const Text('Сақлаш')),
      ]),
      if (_partners.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Ҳали ҳамкор йўқ')),
      for (final p in _partners)
        Card(
          key: ValueKey('smpa_${p['partnerId']}'),
          child: ListTile(
            title: Text('${p['companyName']}'),
            subtitle: Text([
              kSmLegalLabels['${p['legalStatus']}'] ?? '${p['legalStatus']}',
              '${p['ownerName']}',
              // Номлар (эга 2026-12-03); эски сервер — id.
              [p['districtName'] ?? p['districtId'], p['regionName'] ?? p['regionId']].where((x) => '${x ?? ''}'.isNotEmpty).join(', '),
              ((p['directionNames'] ?? p['directions']) is List ? (p['directionNames'] ?? p['directions']) as List : const []).join(', '),
              if ('${p['statusReason'] ?? ''}'.isNotEmpty) 'Сабаб: ${p['statusReason']}',
            ].where((x) => x.isNotEmpty).join(' · ')),
            trailing: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              smOfferBadge(
                key: ValueKey('smpa_offer_${p['partnerId']}'),
                acceptedVersion: p['offerAcceptedVersion'],
                newer: p['newerOfferAvailable'] == true,
              ),
              Chip(
                label: Text(_stateLabels['${p['state']}']?.$1 ?? '${p['state']}'),
                labelStyle: TextStyle(color: _stateLabels['${p['state']}']?.$2 ?? Colors.black54, fontSize: 12),
              ),
              if (p['status'] == 'suspended')
                TextButton(
                  key: ValueKey('smpa_activate_${p['partnerId']}'),
                  onPressed: _busy ? null : () => _setStatus(p, 'active'),
                  child: const Text('Фаоллаштириш'),
                )
              else
                TextButton(
                  key: ValueKey('smpa_suspend_${p['partnerId']}'),
                  onPressed: _busy ? null : () => _setStatus(p, 'suspended'),
                  child: const Text('Тўхтатиш', style: TextStyle(color: Colors.red)),
                ),
            ]),
          ),
        ),
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_msg!, key: const ValueKey('smpa_msg'))),
    ]);
  }
}

/// Воситачилик ҳақи ставкалари.
class SmCommissionSection extends StatefulWidget {
  const SmCommissionSection({super.key, required this.service});
  final AdminSupermarketService service;

  @override
  State<SmCommissionSection> createState() => _SmCommissionSectionState();
}

class _SmCommissionSectionState extends State<SmCommissionSection> {
  int _version = 0;
  final _default = TextEditingController();
  final Map<String, TextEditingController> _dept = {};
  final Map<String, TextEditingController> _cat = {};
  final Map<String, TextEditingController> _group = {};
  final Map<String, TextEditingController> _partner = {};
  List<Map<String, dynamic>> _departments = const [];
  List<Map<String, dynamic>> _categories = const [];
  List<Map<String, dynamic>> _partners = const [];
  bool _busy = false;
  bool _loaded = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _default.dispose();
    for (final m in [_dept, _cat, _group, _partner]) {
      for (final c in m.values) {
        c.dispose();
      }
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, dynamic>.from(x)];

  void _fill(Map<String, TextEditingController> into, Object? src) {
    into.clear();
    if (src is Map) {
      for (final e in src.entries) {
        into['${e.key}'] = TextEditingController(text: smBpsToPercent(e.value));
      }
    }
  }

  Future<void> _load() async {
    try {
      final r = await widget.service.getSmCommission();
      if (!mounted) return;
      final rates = r['rates'] is Map ? r['rates'] as Map : const {};
      setState(() {
        _version = rates['version'] is num ? (rates['version'] as num).toInt() : 0;
        _default.text = smBpsToPercent(rates['defaultBps']);
        _departments = _list(r['departments']);
        _categories = _list(r['categories']);
        _partners = _list(r['partners']);
        _fill(_cat, rates['categories']);
        _fill(_group, rates['groups']);
        _fill(_partner, rates['partners']);
        _dept.clear();
        final dr = rates['departments'] is Map ? rates['departments'] as Map : const {};
        for (final d in _departments) {
          _dept['${d['id']}'] = TextEditingController(text: smBpsToPercent(dr['${d['id']}']));
        }
        _loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => _msg = 'Юклаб бўлмади: $e');
    }
  }

  /// Бўш майдон — ставка йўқ (юқори даражага ўтади). Нотўғри қиймат — хато матни.
  ({Map<String, dynamic>? rates, String? error}) _collect() {
    Map<String, int>? level(Map<String, TextEditingController> m) {
      final out = <String, int>{};
      for (final e in m.entries) {
        final b = smPercentToBps(e.value.text);
        if (b == null) continue;
        if (b < 0) return null;
        out[e.key] = b;
      }
      return out;
    }

    final d = smPercentToBps(_default.text);
    if (d != null && d < 0) return (rates: null, error: 'Умумий ставка нотўғри (0–50 %, кўпи 2 хона каср)');
    final deps = level(_dept);
    final cats = level(_cat);
    final groups = level(_group);
    final partners = level(_partner);
    if (deps == null || cats == null || groups == null || partners == null) {
      return (rates: null, error: 'Ставка нотўғри: 0–50 %, кўпи 2 хона каср (масалан 8 ёки 2,5)');
    }
    return (rates: {'defaultBps': d, 'departments': deps, 'categories': cats, 'groups': groups, 'partners': partners}, error: null);
  }

  Future<void> _save() async {
    final c = _collect();
    if (c.error != null) return setState(() => _msg = c.error);
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await widget.service.setSmCommission(_version, c.rates!);
      if (mounted) setState(() => _msg = 'Сақланди. Янги ставка фақат янги буюртмаларга қўлланади.');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addEntry(String title, List<(String, String)> options, Map<String, TextEditingController> into) async {
    final free = [for (final o in options) if (!into.containsKey(o.$1)) o];
    if (free.isEmpty) return;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          SizedBox(
            width: 420,
            height: 420,
            child: ListView(children: [
              for (final o in free) ListTile(title: Text(o.$2), onTap: () => Navigator.pop(ctx, o.$1)),
            ]),
          ),
        ],
      ),
    );
    if (picked != null) setState(() => into[picked] = TextEditingController());
  }

  Widget _pctField(TextEditingController c, {Key? key, String? label}) => SizedBox(
        width: 90,
        child: TextField(
          key: key,
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(isDense: true, suffixText: '%', labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _entries(String title, Map<String, TextEditingController> m, String Function(String id) name, VoidCallback onAdd, String keyPrefix) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
          TextButton.icon(key: ValueKey('${keyPrefix}_add'), onPressed: onAdd, icon: const Icon(Icons.add), label: const Text('Қўшиш')),
        ]),
        for (final id in m.keys.toList())
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Expanded(child: Text(name(id))),
              _pctField(m[id]!, key: ValueKey('${keyPrefix}_$id')),
              IconButton(icon: const Icon(Icons.close), tooltip: 'Олиб ташлаш', onPressed: () => setState(() => m.remove(id))),
            ]),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    if (!_loaded && _msg == null) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
    final catName = {for (final c in _categories) '${c['id']}': _nm(c['names'], '${c['id']}')};
    final groupOpts = <(String, String)>[
      for (final c in _categories)
        for (final g in _list(c['groups'])) ('${g['id']}', '${catName['${c['id']}']} → ${_nm(g['names'], '${g['id']}')}'),
    ];
    final partnerOpts = [for (final p in _partners) ('${p['partnerId']}', '${p['companyName']}')];
    String label(List<(String, String)> opts, String id) => opts.firstWhere((o) => o.$1 == id, orElse: () => (id, id)).$2;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Воситачилик ҳақи ставкалари (версия $_version)', key: const ValueKey('smpa_rates_title'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const Text(
        'Ҳақни сотувчи тўлайди. Энг аниқ ставка қўлланади: ҳамкор → гуруҳ → категория → йўналиш → умумий. Бўш — юқори даражадагиси. '
        'Ҳар буюртмада ставка муҳрланади; ўзгартириш фақат янги буюртмаларга. Пулни тақсимлаш — тўлов босқичида.',
        style: TextStyle(color: Colors.black54),
      ),
      const SizedBox(height: 10),
      Row(children: [const Expanded(child: Text('Умумий ставка')), _pctField(_default, key: const ValueKey('smpa_rate_default'))]),
      const Divider(),
      const Text('Йўналишлар', style: TextStyle(fontWeight: FontWeight.w700)),
      for (final d in _departments)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Expanded(child: Text(_nm(d['names'], '${d['id']}'))),
            _pctField(_dept['${d['id']}']!, key: ValueKey('smpa_rate_dep_${d['id']}')),
          ]),
        ),
      const Divider(),
      _entries('Категориялар', _cat, (id) => catName[id] ?? id,
          () => _addEntry('Категория', [for (final e in catName.entries) (e.key, e.value)], _cat), 'smpa_rate_cat'),
      const Divider(),
      _entries('Гуруҳлар', _group, (id) => label(groupOpts, id), () => _addEntry('Гуруҳ', groupOpts, _group), 'smpa_rate_group'),
      const Divider(),
      _entries('Муайян ҳамкор учун махсус ставка', _partner, (id) => label(partnerOpts, id),
          () => _addEntry('Ҳамкор', partnerOpts, _partner), 'smpa_rate_partner'),
      const SizedBox(height: 8),
      FilledButton(key: const ValueKey('smpa_rates_save'), onPressed: _busy ? null : _save, child: const Text('Ставкаларни сақлаш')),
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_msg!, key: const ValueKey('smpa_rates_msg'))),
    ]);
  }
}
