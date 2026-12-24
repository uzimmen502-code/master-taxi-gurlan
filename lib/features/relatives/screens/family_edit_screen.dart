import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/relative_person.dart';
import '../../../repositories/relatives_repository.dart';
import '../data/family_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';

/// Туғилган кун (Тошкент куни) → сервер `birthDateMs`: шу куннинг Тошкент пешини (UTC+5 12:00 = UTC 07:00) —
/// [FamilyPersonInfo.birthDate] қайта ўқиганда ўша кун чиқади, вақт минтақаси силжимайди.
int familyDayMs(DateTime d) => DateTime.utc(d.year, d.month, d.day, 7).millisecondsSinceEpoch;

/// Киритилган сана: `кк.оо.йййй` / `йййй-оо-кк` → кун; фақат `йййй` → йил. Бўш — иккаласи null. Нотўғри — [FormatException].
({DateTime? date, int? year}) parseFamilyDate(String raw, {DateTime? now}) {
  final t = raw.trim();
  if (t.isEmpty) return (date: null, year: null);
  final today = now ?? DateTime.now();
  if (RegExp(r'^\d{4}$').hasMatch(t)) {
    final y = int.parse(t);
    if (y < 1800 || y > today.year) throw const FormatException('year');
    return (date: null, year: y);
  }
  final d = parseBirthDate(t);
  if (d == null || d.year < 1800 || d.isAfter(today)) throw const FormatException('date');
  return (date: d, year: null);
}

/// Одамни таҳрирлаш (`updateTreePerson`, фақат ўзгарган майдонлар + `expectedUpdatedAtMs`). AVA'га уланган тирик
/// одамнинг исми/туғилган куни қулф (эга 12-24) — бу экран унга очилмайди; сервер ҳам рад этади (TREE_CLAIMED_LOCKED).
/// Телефон — фақат шахсий ёзувингиз бўлса (рақам умумий тугунда сақланмайди, I4).
class FamilyEditScreen extends StatefulWidget {
  const FamilyEditScreen({super.key, required this.store, required this.person, this.personal, this.savePhone});

  final FamilyViewStore store;
  final FamilyRow person;
  final RelativePerson? personal;

  /// Тест учун (бўлмаса [RelativesRepository.updatePersonCrm]).
  final Future<void> Function(String phone)? savePhone;

  @override
  State<FamilyEditScreen> createState() => _FamilyEditScreenState();
}

class _FamilyEditScreenState extends State<FamilyEditScreen> {
  final String _opId = newFamilyOpId();
  late final TextEditingController _name = TextEditingController(text: widget.person.name.trim());
  late final TextEditingController _birth = TextEditingController(text: _initialBirth());
  late final TextEditingController _phone = TextEditingController(text: widget.personal?.phone ?? '');
  late String _gender = widget.person.gender;
  String? _nameErr;
  String? _birthErr;
  String? _phoneErr;
  bool _busy = false;

  String _initialBirth() {
    final p = widget.person;
    if (p.birthDate != null) return KinshipL10n.date(p.birthDate!);
    return p.birthYear?.toString() ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _birth.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final p = widget.person;
    final name = _name.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    ({DateTime? date, int? year}) birth;
    setState(() {
      _nameErr = name.length < 2 ? context.tr('famn_err_name') : null;
      _birthErr = null;
      _phoneErr = null;
    });
    try {
      birth = parseFamilyDate(_birth.text);
    } on FormatException {
      setState(() => _birthErr = context.tr('rel_birth_manual_invalid'));
      return;
    }
    final phoneRaw = _phone.text.trim();
    final phone = phoneRaw.isEmpty ? '' : canonicalPhoneId(phoneRaw);
    if (widget.personal != null && phoneRaw.isNotEmpty && phone.length < 12) {
      setState(() => _phoneErr = context.tr('famn_err_phone'));
      return;
    }
    if (_nameErr != null) return;

    final args = <String, dynamic>{'opId': _opId, 'nodeId': p.id, 'expectedUpdatedAtMs': p.updatedAtMs};
    if (name != p.name.trim()) args['fullName'] = name;
    if (_gender != p.gender && (_gender == 'male' || _gender == 'female')) args['gender'] = _gender;
    final oldDate = p.birthDate;
    if (birth.date != null) {
      if (oldDate == null || KinshipL10n.date(oldDate) != KinshipL10n.date(birth.date!)) {
        args['birthDateMs'] = familyDayMs(birth.date!);
      }
    } else if (birth.year != null) {
      if (birth.year != p.birthYear || oldDate != null) {
        args['birthYear'] = birth.year;
        if (oldDate != null) args['birthDateMs'] = null;
      }
    } else if (oldDate != null || p.birthYear != null) {
      if (oldDate != null) args['birthDateMs'] = null;
      if (p.birthYear != null) args['birthYear'] = null;
    }
    final phoneChanged = widget.personal != null && phone != canonicalPhoneId(widget.personal!.phone);

    setState(() => _busy = true);
    try {
      if (args.length > 3) await widget.store.api.updateTreePerson(args);
      if (phoneChanged) await _savePhone(phone);
      await widget.store.refresh();
      if (!mounted) return;
      familySnack(context, context.tr('famn_saved'));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _savePhone(String phone) async {
    if (widget.savePhone != null) return widget.savePhone!(phone);
    final r = widget.personal!;
    await RelativesRepository().updatePersonCrm(
      widget.store.uid,
      r.id,
      phone: phone,
      address: r.address,
      relationDegree: r.relationDegree,
      side: r.side,
      notes: r.notes,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr('famn_edit')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const ValueKey('famn_edit_name'),
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: context.tr('famn_name_label'), errorText: _nameErr),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('famn_edit_birth'),
            controller: _birth,
            keyboardType: TextInputType.datetime,
            decoration: InputDecoration(
              labelText: context.tr('famn_birth_label'),
              hintText: context.tr('rel_birth_manual_hint'),
              helperText: context.tr('famn_birth_helper'),
              errorText: _birthErr,
            ),
          ),
          const SizedBox(height: 16),
          Text(context.tr('famn_gender_label'), style: FamilyStyle.secondary),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            FamilyChip(
              key: const ValueKey('famn_edit_male'),
              label: context.tr('rel_gender_male'),
              selected: _gender == 'male',
              onTap: () => setState(() => _gender = 'male'),
            ),
            FamilyChip(
              key: const ValueKey('famn_edit_female'),
              label: context.tr('rel_gender_female'),
              selected: _gender == 'female',
              onTap: () => setState(() => _gender = 'female'),
            ),
          ]),
          if (widget.personal != null) ...[
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('famn_edit_phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: context.tr('famn_phone_label'),
                hintText: context.tr('famn_phone_hint'),
                helperText: context.tr('famn_phone_private'),
                errorText: _phoneErr,
              ),
            ),
          ],
          const SizedBox(height: 24),
          FamilyPrimaryButton(
            key: const ValueKey('famn_edit_save'),
            label: context.tr('famn_save'),
            busy: _busy,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}
