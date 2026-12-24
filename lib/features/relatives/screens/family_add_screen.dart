import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/relative_person.dart';
import '../data/family_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';
import 'family_edit_screen.dart' show familyDayMs, parseFamilyDate;
import 'family_person_screen.dart';

/// Сервер чиплари (tree_family.js `CHIPS`): нейтрал «ака-ука» чипи ЙЎҚ — фақат катта/кичик.
const kFamilyAddRelations = [
  'father', 'mother', 'elder_brother', 'younger_brother', 'elder_sister', 'younger_sister', 'son', 'daughter', 'spouse',
];

/// Шу таянчга (anchor) қайси чиплар кўрсатилади. Яширилади: таянчнинг отаси/онаси аллақачон бор (фақат ўзингиз учун
/// маълум — Row'да бошқаларнинг ота-онаси йўқ); жинси номаълум таянчга ўғил/қиз (сервер TREE_ANCHOR_GENDER_REQUIRED).
List<String> familyAddChipsFor(FamilyView view, FamilyRow anchor) {
  final isSelf = anchor.id == view.selfId;
  bool has(String code) => view.people.any((r) => r.code == code);
  return [
    for (final rel in kFamilyAddRelations)
      if (!(isSelf && rel == 'father' && has('father')) &&
          !(isSelf && rel == 'mother' && has('mother')) &&
          !((rel == 'son' || rel == 'daughter') && anchor.gender != 'male' && anchor.gender != 'female'))
        rel,
  ];
}

/// «Қариндош қўшиш» (`addTreeRelative`, S1 §8). Сукут — ўзингизга нисбатан («Отангиз», «Укангиз»…); «Бошқа
/// қариндошнинг…» — шажарадаги исталган одамга нисбатан (амаки = отангизнинг акаси/укаси, набира = ўғлингизнинг
/// ўғли/қизи ва ҳ.к.). Қариндошлик номини СЕРВЕР ҳисоблайди. Бир экран — бир `opId` (такрор босиш — битта натижа).
class FamilyAddScreen extends StatefulWidget {
  const FamilyAddScreen({super.key, required this.store, this.initialRelation, this.personal});

  final FamilyViewStore store;

  /// Масалан «Оила боғланиши» таклифидан — `spouse`.
  final String? initialRelation;
  final Map<String, RelativePerson> Function()? personal;

  @override
  State<FamilyAddScreen> createState() => _FamilyAddScreenState();
}

class _FamilyAddScreenState extends State<FamilyAddScreen> {
  String _opId = newFamilyOpId();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _birth = TextEditingController();
  final _deathYear = TextEditingController();
  String _anchorId = '';
  bool _otherAnchor = false;
  String? _relation;
  bool _deceased = false;
  bool _withOtherParent = true;
  bool _marryOtherParent = true;
  bool _busy = false;
  String? _nameErr;
  String? _phoneErr;
  String? _birthErr;
  String? _deathErr;

  FamilyView get _view => widget.store.view ?? FamilyView.empty;

  @override
  void initState() {
    super.initState();
    _anchorId = _view.selfId;
    final init = widget.initialRelation;
    if (init != null && kFamilyAddRelations.contains(init)) _relation = init;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _birth.dispose();
    _deathYear.dispose();
    super.dispose();
  }

  FamilyRow get _anchor =>
      _view.byId(_anchorId) ?? _view.self ?? FamilyRow(id: _view.selfId, code: 'self', side: 'close', group: 'self');

  bool get _anchorIsSelf => _anchorId == _view.selfId;

  /// Ўзингизнинг ҳозирги турмуш ўртоғингиз (фарзанднинг иккинчи ота-онаси сукути, Q4).
  FamilyRow? get _mySpouse {
    for (final r in _view.people) {
      if (r.isCurrentSpouse) return r;
    }
    return null;
  }

  FamilyRow? _myParent(String code) {
    for (final r in _view.people) {
      if (r.code == code) return r;
    }
    return null;
  }

  String _chipLabel(String rel) => context.tr(_anchorIsSelf ? 'famn_add_you_$rel' : 'famn_add_of_$rel');

  Future<void> _submit({String? endPrevious}) async {
    final rel = _relation;
    if (rel == null) return;
    final name = _name.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final phoneRaw = _phone.text.trim();
    final phone = phoneRaw.isEmpty ? '' : canonicalPhoneId(phoneRaw);
    ({DateTime? date, int? year}) birth = (date: null, year: null);
    int? deathYear;
    setState(() {
      _nameErr = null;
      _phoneErr = null;
      _birthErr = null;
      _deathErr = null;
    });
    if (phoneRaw.isNotEmpty && phone.length < 12) {
      setState(() => _phoneErr = context.tr('famn_err_phone'));
      return;
    }
    if (name.length < 2 && phone.isEmpty) {
      setState(() => _nameErr = context.tr('famn_err_name_or_phone'));
      return;
    }
    try {
      birth = parseFamilyDate(_birth.text);
    } on FormatException {
      setState(() => _birthErr = context.tr('rel_birth_manual_invalid'));
      return;
    }
    if (_deceased && _deathYear.text.trim().isNotEmpty) {
      deathYear = int.tryParse(_deathYear.text.trim());
      final born = birth.date?.year ?? birth.year ?? 1800;
      if (deathYear == null || deathYear < 1800 || deathYear > DateTime.now().year || deathYear < born) {
        setState(() => _deathErr = context.tr('famn_err_year'));
        return;
      }
    }
    final spouse = _mySpouse;
    final otherParentCode = rel == 'father' ? 'mother' : 'father';
    final otherParent = _myParent(otherParentCode);
    final args = <String, dynamic>{
      'opId': _opId,
      'relation': rel,
      if (!_anchorIsSelf) 'anchorId': _anchorId,
      if (name.length >= 2) 'fullName': name,
      if (phone.isNotEmpty) 'phone': phone,
      if (birth.date != null) 'birthDateMs': familyDayMs(birth.date!),
      if (birth.year != null) 'birthYear': birth.year,
      if (_deceased) 'isDeceased': true,
      if (deathYear != null) 'deathYear': deathYear,
      if ((rel == 'son' || rel == 'daughter') && _anchorIsSelf && spouse != null && _withOtherParent)
        'otherParentId': spouse.id,
      if ((rel == 'father' || rel == 'mother') && _anchorIsSelf && otherParent != null && _marryOtherParent)
        'marryOtherParent': true,
      if (endPrevious != null) 'endPrevious': endPrevious,
    };
    setState(() => _busy = true);
    try {
      final res = await widget.store.api.addTreeRelative(args);
      _opId = newFamilyOpId();
      await widget.store.refresh();
      if (!mounted) return;
      final nodeId = '${res['nodeId'] ?? ''}';
      final row = _view.byId(nodeId);
      familySnack(context, context.tr('famn_added'));
      if (res['inviteSuggested'] == true && row != null && row.canInvite) {
        // Рақам киритилган — карточкада «AVA'га таклиф қилиш» (таклиф АВТОМАТИК юборилмайди, §20.2-л).
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => FamilyPersonScreen(
              store: widget.store, personId: nodeId, personal: widget.personal ?? () => const {}),
        ));
        return;
      }
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      if (familyErrorCode(e) == 'TREE_SPOUSE_EXISTS' && endPrevious == null) {
        setState(() => _busy = false);
        final ok = await familyConfirm(
          context,
          title: context.tr('famn_spouse_exists_title'),
          body: context.tr('famn_spouse_exists_body'),
          confirmLabel: context.tr('famn_spouse_exists_yes'),
        );
        if (ok && mounted) await _submit(endPrevious: 'divorced');
        return;
      }
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final anchor = _anchor;
    final chips = familyAddChipsFor(view, anchor);
    if (_relation != null && !chips.contains(_relation)) _relation = null;
    final rel = _relation;
    final spouse = _mySpouse;
    final otherParent = rel == 'father' ? _myParent('mother') : rel == 'mother' ? _myParent('father') : null;
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr('famn_add')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              key: const ValueKey('famn_add_name'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: context.tr('famn_name_label'), errorText: _nameErr),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('famn_add_phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: context.tr('famn_phone_optional'),
                hintText: context.tr('famn_phone_hint'),
                helperText: context.tr('famn_phone_private'),
                errorText: _phoneErr,
              ),
            ),
            const SizedBox(height: 20),
            Text(context.tr(_anchorIsSelf ? 'famn_add_who_to_you' : 'famn_add_who_to_them').replaceAll(
                    '{name}', KinshipL10n.name(context, anchor)),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AvaLight.ink)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in chips)
                  FamilyChip(
                    key: ValueKey('famn_rel_$c'),
                    label: _chipLabel(c),
                    selected: rel == c,
                    onTap: () => setState(() => _relation = c),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _anchorPicker(view),
            if (rel != null) ...[
              const SizedBox(height: 16),
              Container(
                key: const ValueKey('famn_add_summary'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AvaLight.brandSoft, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  _anchorIsSelf
                      ? context.tr('famn_add_summary_you').replaceAll('{rel}', _chipLabel(rel))
                      : context
                          .tr('famn_add_summary_of')
                          .replaceAll('{name}', KinshipL10n.name(context, anchor))
                          .replaceAll('{rel}', _chipLabel(rel)),
                  style: const TextStyle(fontSize: 14, color: AvaLight.ink),
                ),
              ),
            ],
            if ((rel == 'son' || rel == 'daughter') && _anchorIsSelf && spouse != null)
              CheckboxListTile(
                key: const ValueKey('famn_add_other_parent'),
                contentPadding: EdgeInsets.zero,
                value: _withOtherParent,
                onChanged: (v) => setState(() => _withOtherParent = v ?? false),
                title: Text(context.tr('famn_add_other_parent').replaceAll('{name}', KinshipL10n.name(context, spouse))),
              ),
            if (otherParent != null && _anchorIsSelf)
              CheckboxListTile(
                key: const ValueKey('famn_add_marry_other'),
                contentPadding: EdgeInsets.zero,
                value: _marryOtherParent,
                onChanged: (v) => setState(() => _marryOtherParent = v ?? false),
                title: Text(context.tr('famn_add_marry_other').replaceAll('{name}', KinshipL10n.name(context, otherParent))),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('famn_add_birth'),
              controller: _birth,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: context.tr('famn_birth_optional'),
                hintText: context.tr('rel_birth_manual_hint'),
                helperText: context.tr('famn_birth_helper'),
                errorText: _birthErr,
              ),
            ),
            CheckboxListTile(
              key: const ValueKey('famn_add_deceased'),
              contentPadding: EdgeInsets.zero,
              value: _deceased,
              onChanged: (v) => setState(() => _deceased = v ?? false),
              title: Text(context.tr('famn_add_deceased')),
            ),
            if (_deceased)
              TextField(
                key: const ValueKey('famn_add_death_year'),
                controller: _deathYear,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: InputDecoration(labelText: context.tr('famn_death_year'), errorText: _deathErr, counterText: ''),
              ),
            const SizedBox(height: 20),
            FamilyPrimaryButton(
              key: const ValueKey('famn_add_save'),
              label: context.tr('famn_add_save'),
              busy: _busy,
              onPressed: rel == null ? null : () => _submit(),
            ),
          ],
        ),
      ),
    );
  }

  /// «Бошқа қариндошнинг…» — таянч одамни танлаш (шажарадаги кўринадиган одамлар, йўналиш бўйича).
  Widget _anchorPicker(FamilyView view) {
    final people = view.people;
    if (people.isEmpty) return const SizedBox.shrink();
    if (!_otherAnchor) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('famn_add_other_anchor'),
          onPressed: () => setState(() => _otherAnchor = true),
          icon: const Icon(Icons.account_tree_outlined, size: 18),
          label: Text(context.tr('famn_add_other_anchor')),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr('famn_add_pick_anchor'), style: FamilyStyle.secondary),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FamilyChip(
              key: const ValueKey('famn_anchor_self'),
              label: context.tr('rel_me'),
              selected: _anchorIsSelf,
              onTap: () => setState(() => _anchorId = view.selfId),
            ),
            for (final r in people)
              FamilyChip(
                key: ValueKey('famn_anchor_${r.id}'),
                label: '${KinshipL10n.name(context, r)} · ${KinshipL10n.relation(context, r)}',
                selected: _anchorId == r.id,
                onTap: () => setState(() => _anchorId = r.id),
              ),
          ],
        ),
      ],
    );
  }
}
