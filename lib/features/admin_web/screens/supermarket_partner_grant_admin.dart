// «Админ ҳамкорга Супермаркетда сотиш ҳуқуқини беради» (эга 2026-12-25, намуна 1–2-экран): «Ҳамкор қўшиш» диалоги
// (телефон → фойдаланувчи топилади → йўналишлар → изоҳ → «Рухсат бериш») ва «Йўналишлар» диалоги. СТИР ва ҳуқуқий
// мақом сўралмайди. Ҳаммаси сервер callable'лари орқали (adminFindUserForSmGrant, adminGrantSmPartner,
// adminSetSmPartnerDirections) — ким, кимга, қачон: сервер admin_audit'га ёзади. Матнлар — Кирилл (админ конвенцияси).
import 'package:flutter/material.dart';

import '../../../core/utils/formatters.dart' show phoneDigits;
import '../services/admin_supermarket_service.dart';

/// Кичик рангли белги (намуна «tag»): «Админ рухсати», ҳолат, «Манзил: кутилмоқда».
class SmAdminTag extends StatelessWidget {
  const SmAdminTag({super.key, required this.text, required this.background, required this.foreground});

  final String text;
  final Color background;
  final Color foreground;

  static const grantBackground = Color(0xFFE6F1FB);
  static const grantForeground = Color(0xFF0C447C);
  static const waitBackground = Color(0xFFFAEEDA);
  static const waitForeground = Color(0xFF633806);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(7)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: foreground)),
      );
}

/// Телефон матни → серверга юбориладиган рақамлар (9 ёки 998 билан 12 хона) ёки `null` (тўлиқ эмас).
String? smGrantPhone(String raw) {
  final d = phoneDigits(raw);
  if (d.length == 9) return d;
  if (d.length == 12 && d.startsWith('998')) return d;
  return null;
}

/// Рўйхатда кўрсатиладиган ҳамкор номи: дўкон номи → эгасининг исми → ҳамкор id (админ қўшган ҳамкор созлашни
/// тугатмагунча дўкон номи бўлмайди).
String smAdminPartnerName(Map p) {
  for (final k in const ['companyName', 'ownerName', 'partnerId']) {
    final v = '${p[k] ?? ''}'.trim();
    if (v.isNotEmpty) return v;
  }
  return '—';
}

/// Йўналиш танлагич: «Ҳаммаси» белгиланса қолганлари ўчади (белгиси олинади ва босиб бўлмайди).
class SmDirectionsPicker extends StatelessWidget {
  const SmDirectionsPicker({
    super.key,
    required this.directions,
    required this.all,
    required this.selected,
    required this.onAll,
    required this.onToggle,
    this.enabled = true,
  });

  final List<({String id, String name})> directions;
  final bool all;
  final Set<String> selected;

  /// «Ҳаммаси» белгиси ўзгарди.
  final ValueChanged<bool> onAll;

  /// Битта йўналиш белгиси ўзгарди (ҳолатни эгаси ЖОРИЙ қийматдан янгилайди — кетма-кет босишда йўқолмасин).
  final void Function(String id, bool on) onToggle;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        CheckboxListTile(
          key: const ValueKey('smpg_dir_all'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Ҳаммаси', style: TextStyle(fontWeight: FontWeight.w700)),
          value: all,
          onChanged: !enabled ? null : (v) => onAll(v == true),
        ),
        for (final d in directions)
          CheckboxListTile(
            key: ValueKey('smpg_dir_${d.id}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(d.name),
            value: !all && selected.contains(d.id),
            onChanged: !enabled || all ? null : (v) => onToggle(d.id, v == true),
          ),
      ]);
}

Widget _box({required Key key, required Color background, required Color foreground, required IconData icon, required String text}) =>
    Container(
      key: key,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(10)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: foreground),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: foreground, fontSize: 13))),
      ]),
    );

const _auditNote = 'Ким, кимга ва қачон рухсат бергани админ журналига ёзилади.';

Widget _note(String text) => Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(color: SmAdminTag.waitBackground, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: const TextStyle(color: SmAdminTag.waitForeground, fontSize: 12, height: 1.4)),
    );

/// «Ҳамкор қўшиш» диалоги. Рухсат берилса — ҳамкор номи (хабар учун), бекор қилинса — `null`.
Future<String?> showSmGrantPartnerDialog(BuildContext context, AdminSupermarketService service) =>
    showDialog<String>(context: context, builder: (_) => SmGrantPartnerDialog(service: service));

class SmGrantPartnerDialog extends StatefulWidget {
  const SmGrantPartnerDialog({super.key, required this.service});
  final AdminSupermarketService service;

  @override
  State<SmGrantPartnerDialog> createState() => _SmGrantPartnerDialogState();
}

class _SmGrantPartnerDialogState extends State<SmGrantPartnerDialog> {
  final _phone = TextEditingController();
  final _noteCtl = TextEditingController();
  List<({String id, String name})> _directions = const [];
  bool _dirsLoaded = false;
  // Эга 2026-12-25: «Ҳаммаси олдиндан белгилансин» — янги рухсат ойнаси «Ҳаммаси» билан очилади (админ хоҳласа
  // белгини олиб, айрим йўналишларни танлайди). [_dirsTouched] — админ танловни ўзи ўзгартирган: қидирув уни бузмайди.
  bool _all = true;
  bool _dirsTouched = false;
  Set<String> _selected = const {};
  bool _busy = false;
  String? _error;

  /// Қидирув натижаси: топилган фойдаланувчи ва қидирилган рақам (рухсат АЙНАН шу рақамга берилади).
  Map<String, dynamic>? _user;
  Map<String, dynamic>? _partner;
  String? _foundPhone;
  bool _notFound = false;

  @override
  void initState() {
    super.initState();
    _loadDirections();
  }

  @override
  void dispose() {
    _phone.dispose();
    _noteCtl.dispose();
    super.dispose();
  }

  Future<void> _loadDirections() async {
    try {
      final d = await widget.service.loadSmDirections();
      if (mounted) {
        setState(() {
          _directions = d;
          _dirsLoaded = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Йўналишларни юклаб бўлмади: $e');
    }
  }

  void _resetFound() {
    if (_user == null && !_notFound) return;
    setState(() {
      _user = null;
      _partner = null;
      _foundPhone = null;
      _notFound = false;
    });
  }

  Future<void> _find() async {
    if (_busy) return;
    final phone = smGrantPhone(_phone.text);
    if (phone == null) return setState(() => _error = 'Телефон рақамини тўлиқ киритинг (9 ёки 12 рақам)');
    setState(() {
      _busy = true;
      _error = null;
      _user = null;
      _partner = null;
      _foundPhone = null;
      _notFound = false;
    });
    try {
      final r = await widget.service.findUserForSmGrant(phone);
      if (!mounted) return;
      final found = r['found'] == true && r['user'] is Map;
      setState(() {
        _notFound = !found;
        if (!found) return;
        _user = Map<String, dynamic>.from(r['user'] as Map);
        _partner = r['partner'] is Map ? Map<String, dynamic>.from(r['partner'] as Map) : null;
        _foundPhone = phone;
        // Аллақачон ҳамкор бўлса — жорий йўналишлари кўрсатилади (қайта рухсат уларни янгилайди).
        final p = _partner;
        if (p != null) {
          _all = p['directionsAll'] == true;
          _selected = _all ? const {} : {for (final x in (p['directions'] is List ? p['directions'] as List : const [])) '$x'};
        } else if (!_dirsTouched) {
          // Ҳали ҳамкор эмас ва админ танловга тегмаган — сукут «Ҳаммаси» (аввалги қидирувдан қолган танлов юқмасин).
          _all = true;
          _selected = const {};
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _suspended => '${_partner?['state'] ?? ''}' == 'suspended';

  bool get _canGrant => !_busy && _foundPhone != null && !_suspended && (_all || _selected.isNotEmpty);

  Future<void> _grant() async {
    final phone = _foundPhone;
    if (!_canGrant || phone == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.grantSmPartner(
        phone: phone,
        directionsAll: _all,
        // Таксономия тартибида.
        directions: [for (final d in _directions) if (_selected.contains(d.id)) d.id],
        note: _noteCtl.text.trim(),
      );
      if (mounted) Navigator.pop(context, _userLabel());
    } catch (e) {
      if (mounted) setState(() => _error = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _userLabel() {
    final name = '${_user?['name'] ?? ''}'.trim();
    return name.isEmpty ? '+${_foundPhone ?? ''}' : name;
  }

  String _foundText() {
    final district = '${_user?['districtName'] ?? _user?['districtId'] ?? ''}'.trim();
    return ['Топилди: ${_userLabel()}', if (district.isNotEmpty) district].join(' · ');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const ValueKey('smpg_a_dialog'),
        title: const Text('Ҳамкор қўшиш'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text(
                'Фойдаланувчини телефон рақами бўйича топинг ва йўналишларни белгиланг. СТИР ва ҳуқуқий мақом сўралмайди.',
                style: TextStyle(color: Colors.black54, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('smpg_a_phone'),
                    controller: _phone,
                    autofocus: true,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Телефон рақами',
                      hintText: '+998 90 123 45 67',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => _resetFound(),
                    onSubmitted: (_) => _find(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const ValueKey('smpg_a_find'),
                  onPressed: _busy ? null : _find,
                  child: const Text('Топиш'),
                ),
              ]),
              if (_user != null)
                _box(
                  key: const ValueKey('smpg_a_found'),
                  background: const Color(0xFFEAF3DE),
                  foreground: const Color(0xFF27500A),
                  icon: Icons.how_to_reg_outlined,
                  text: _foundText(),
                ),
              if (_user != null && _partner != null)
                _box(
                  key: const ValueKey('smpg_a_already'),
                  background: _suspended ? const Color(0xFFFDECEA) : SmAdminTag.grantBackground,
                  foreground: _suspended ? const Color(0xFFC0332E) : SmAdminTag.grantForeground,
                  icon: _suspended ? Icons.block : Icons.info_outline,
                  text: _suspended
                      ? 'Бу ҳамкор тўхтатилган. Аввал рўйхатда «Фаоллаштириш»ни босинг.'
                      : 'Бу фойдаланувчи аллақачон ҳамкор: маълумоти ўчмайди, йўналишлари янгиланади.',
                ),
              if (_notFound)
                _box(
                  key: const ValueKey('smpg_a_not_found'),
                  background: const Color(0xFFFDECEA),
                  foreground: const Color(0xFFC0332E),
                  icon: Icons.person_off_outlined,
                  text: 'Бу рақам билан фойдаланувчи топилмади.',
                ),
              const Padding(
                padding: EdgeInsets.only(top: 12, bottom: 2),
                child: Text('Қайси йўналишларда сота олади', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              ),
              if (!_dirsLoaded && _error == null)
                const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator()))
              else
                SmDirectionsPicker(
                  directions: _directions,
                  all: _all,
                  selected: _selected,
                  enabled: !_busy,
                  // «Ҳаммаси» белгиланса қолганларининг белгиси олинади.
                  onAll: (all) => setState(() {
                    _dirsTouched = true;
                    _all = all;
                    _selected = const {};
                  }),
                  onToggle: (id, on) => setState(() {
                    _dirsTouched = true;
                    _selected = on ? {..._selected, id} : ({..._selected}..remove(id));
                  }),
                ),
              const SizedBox(height: 6),
              TextField(
                key: const ValueKey('smpg_a_note'),
                controller: _noteCtl,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Изоҳ (ихтиёрий)',
                  hintText: 'масалан: бозордаги савдогар',
                  isDense: true,
                  counterText: '',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, key: const ValueKey('smpg_a_error'), style: const TextStyle(color: Colors.red)),
                ),
              _note(_auditNote),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Бекор')),
          FilledButton(
            key: const ValueKey('smpg_a_grant'),
            onPressed: _canGrant ? _grant : null,
            child: const Text('Рухсат бериш'),
          ),
        ],
      );
}

/// «Йўналишлар» диалоги (исталган ҳамкор). Сақланса — `true`.
Future<bool?> showSmPartnerDirectionsDialog(BuildContext context, AdminSupermarketService service, Map<String, dynamic> partner) =>
    showDialog<bool>(context: context, builder: (_) => SmPartnerDirectionsDialog(service: service, partner: partner));

class SmPartnerDirectionsDialog extends StatefulWidget {
  const SmPartnerDirectionsDialog({super.key, required this.service, required this.partner});
  final AdminSupermarketService service;

  /// `adminListSmPartners` қатори (partnerId, directionsAll, directions).
  final Map<String, dynamic> partner;

  @override
  State<SmPartnerDirectionsDialog> createState() => _SmPartnerDirectionsDialogState();
}

class _SmPartnerDirectionsDialogState extends State<SmPartnerDirectionsDialog> {
  List<({String id, String name})> _directions = const [];
  bool _loaded = false;
  late bool _all = widget.partner['directionsAll'] == true;
  late Set<String> _selected = _all
      ? const {}
      : {for (final x in (widget.partner['directions'] is List ? widget.partner['directions'] as List : const [])) '$x'};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await widget.service.loadSmDirections();
      if (mounted) {
        setState(() {
          _directions = d;
          _loaded = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Йўналишларни юклаб бўлмади: $e');
    }
  }

  Future<void> _save() async {
    if (_busy || !(_all || _selected.isNotEmpty)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.setSmPartnerDirections(
        '${widget.partner['partnerId']}',
        directionsAll: _all,
        directions: [for (final d in _directions) if (_selected.contains(d.id)) d.id],
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = 'Хато: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const ValueKey('smpg_d_dialog'),
        title: Text('«${smAdminPartnerName(widget.partner)}» — йўналишлар'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Ҳамкор фақат белгиланган йўналишларда маҳсулот қўша олади.',
                  style: TextStyle(color: Colors.black54, fontSize: 13)),
              if (!_loaded && _error == null)
                const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator()))
              else
                SmDirectionsPicker(
                  directions: _directions,
                  all: _all,
                  selected: _selected,
                  enabled: !_busy,
                  // «Ҳаммаси» белгиланса қолганларининг белгиси олинади.
                  onAll: (all) => setState(() {
                    _all = all;
                    _selected = const {};
                  }),
                  onToggle: (id, on) => setState(() => _selected = on ? {..._selected, id} : ({..._selected}..remove(id))),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, key: const ValueKey('smpg_d_error'), style: const TextStyle(color: Colors.red)),
                ),
              _note('Ўзгариш админ журналига ёзилади.'),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Бекор')),
          FilledButton(
            key: const ValueKey('smpg_d_save'),
            onPressed: !_busy && _loaded && (_all || _selected.isNotEmpty) ? _save : null,
            child: const Text('Сақлаш'),
          ),
        ],
      );
}
