import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/relative_person.dart';
import '../data/family_add_catalog.dart';
import '../data/family_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';
import 'family_edit_screen.dart' show familyDayMs, parseFamilyDate;
import 'family_person_screen.dart';

/// «Қариндош қўшиш» — битта экран (макет Add.dc.html, эга 2026-12-24 «ҳа»): «Исм ёки телефон рақами», «У сизга ким
/// бўлади?» — 9 асосий чип + 5 гуруҳ (Юқори авлод, Ота-она авлоди, Ўз авлодингиз, Қуйи авлод, Қуда томон), керак
/// бўлса «Қайси томон?» / «Кимнинг …?» танлови, «Танланди» хулосаси, туғилган сана. Ҳар бир чип — сервер чипи +
/// таянч одам ([familyAddCatalog]); боғловчи одам йўқ бўлса чип кўрсатилмайди. Қариндошлик номини СЕРВЕР ҳисоблайди.
/// Бир экран — бир `opId` (такрор босиш — битта натижа).
///
/// [existingNodeId] — «Қариндошлик боғланишини таҳрирлаш» (сервер `existingNodeId`, kind `set_relation`): шажарадаги
/// одамга янги боғланиш қўшилади; исм/сана майдонлари йўқ. Нотўғри боғланишни олиб ташлаш — тарихдан Undo (серверда
/// алоҳида «узиш» амали йўқ).
class FamilyAddScreen extends StatefulWidget {
  const FamilyAddScreen({super.key, required this.store, this.initialRelation, this.personal, this.existingNodeId});

  final FamilyViewStore store;

  /// Масалан «Оила боғланиши» таклифидан — `spouse`.
  final String? initialRelation;
  final Map<String, RelativePerson> Function()? personal;
  final String? existingNodeId;

  @override
  State<FamilyAddScreen> createState() => _FamilyAddScreenState();
}

class _FamilyAddScreenState extends State<FamilyAddScreen> {
  String _opId = newFamilyOpId();
  final _name = TextEditingController();
  final _birth = TextEditingController();
  final _deathYear = TextEditingController();
  String? _chipId;
  String _anchorId = '';
  bool? _older;
  String? _gender;
  bool _deceased = false;
  bool _withOtherParent = true;
  bool _marryOtherParent = true;
  bool _busy = false;
  bool _pickErr = false;
  String? _nameErr;
  String? _birthErr;
  String? _deathErr;

  FamilyView get _view => widget.store.view ?? FamilyView.empty;
  String get _existingId => widget.existingNodeId ?? '';
  bool get _relink => _existingId.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _chipId = widget.initialRelation;
    _name.addListener(_onName);
  }

  void _onName() => setState(() {});

  @override
  void dispose() {
    _name.removeListener(_onName);
    _name.dispose();
    _birth.dispose();
    _deathYear.dispose();
    super.dispose();
  }

  void _pick(String id) => setState(() {
        _chipId = id;
        _anchorId = '';
        _older = null;
        _gender = null;
        _pickErr = false;
      });

  FamilyRow? _anchorOf(FamilyAddChip c) {
    if (c.anchors.isEmpty) return null;
    for (final a in c.anchors) {
      if (a.id == _anchorId) return a;
    }
    return c.anchors.first; // макет: биринчи вариант сукут танланади (хулосада кўринади)
  }

  bool _isMain(FamilyAddChip c) => kFamilyServerChips.contains(c.id);

  String _chipLabel(FamilyAddChip c) =>
      context.tr(_isMain(c) || kFamilyKinLabelChips.contains(c.id) ? 'kin_${c.id}' : 'famn_chip_${c.id}');

  String _myLabel(FamilyAddChip c) => context.tr(_isMain(c) ? 'famn_add_you_${c.id}' : 'famn_my_${c.id}');

  /// Томон варианти ёрлиғи: таянч — отангиз ёки онангиз.
  String _sideOf(FamilyRow a) => a.code == 'mother' ? 'mother' : 'father';

  String _anchorLabel(FamilyAddChip c, FamilyRow a) => c.picker == FamilyAddPicker.side
      ? context.tr('famn_side_opt_${_sideOf(a)}')
      : KinshipL10n.name(context, a);

  String? _pickerTitle(FamilyAddChip c) => switch (c.picker) {
        FamilyAddPicker.side => context.tr('famn_pick_side'),
        FamilyAddPicker.fatherOf => context.tr('famn_pick_father_of'),
        FamilyAddPicker.motherOf => context.tr('famn_pick_mother_of'),
        FamilyAddPicker.childOf => context.tr('famn_pick_child_of'),
        FamilyAddPicker.spouseOf => context.tr('famn_pick_spouse_of'),
        FamilyAddPicker.none => null,
      };

  String _detail(FamilyAddChip c, FamilyRow? a) {
    final parts = <String>[];
    if (a != null) {
      final name = KinshipL10n.name(context, a);
      final key = switch (c.picker) {
        FamilyAddPicker.side => 'famn_detail_side_${_sideOf(a)}',
        FamilyAddPicker.fatherOf => 'famn_detail_father_of',
        FamilyAddPicker.motherOf => 'famn_detail_mother_of',
        FamilyAddPicker.childOf => 'famn_detail_child_of',
        FamilyAddPicker.spouseOf => 'famn_detail_spouse_of',
        FamilyAddPicker.none => '',
      };
      if (key.isNotEmpty) parts.add(context.tr(key).replaceAll('{name}', name));
    }
    if (c.needsAge && _older != null) parts.add(context.tr(_older! ? 'famn_detail_older' : 'famn_detail_younger'));
    return parts.map((p) => ' · $p').join();
  }

  /// Таянчнинг ҳозирги турмуш ўртоғи — фарзанднинг иккинчи ота-онаси сукути (Q4: сервер тахмин қилмайди).
  FamilyRow? _otherParentFor(String? rel, FamilyRow? a) {
    if (a == null || (rel != 'son' && rel != 'daughter')) return null;
    final s = _view.spouseOf(a) ?? (a.isSelf ? _view.people.where((r) => r.isCurrentSpouse).firstOrNull : null);
    return s == null || s.id == _existingId ? null : s;
  }

  /// Ота/она қўшилганда таянчнинг иккинчи ота-онаси (эр-хотин қилиш таклифи; бўйдоқ бўлса — сервер ҳам текширади).
  FamilyRow? _marryCandidate(String? rel, FamilyRow? a) {
    if (a == null || (rel != 'father' && rel != 'mother')) return null;
    final otherId = rel == 'father' ? a.motherId : a.fatherId;
    var o = _view.visibleById(otherId);
    if (o == null && a.isSelf) o = _view.people.where((r) => r.code == (rel == 'father' ? 'mother' : 'father')).firstOrNull;
    if (o == null || _view.spouseOf(o) != null) return null;
    return o;
  }

  Future<void> _submit(FamilyAddCatalog cat, {String? endPrevious}) async {
    final c = cat.byId(_chipId);
    if (c == null) return;
    final anchor = _anchorOf(c);
    final rel = c.relationFor(older: _older, gender: _gender);
    setState(() {
      _nameErr = null;
      _birthErr = null;
      _deathErr = null;
      _pickErr = rel == null;
    });
    if (rel == null || anchor == null) return;
    final split = splitFamilyNameOrPhone(_name.text);
    final phone = split.phoneRaw.isEmpty ? '' : canonicalPhoneId(split.phoneRaw);
    ({DateTime? date, int? year}) birth = (date: null, year: null);
    int? deathYear;
    if (!_relink) {
      if (split.phoneRaw.isNotEmpty && phone.length < 12) {
        setState(() => _nameErr = context.tr('famn_err_phone'));
        return;
      }
      if (split.name.length < 2 && phone.isEmpty) {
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
    }
    final otherParent = _otherParentFor(rel, anchor);
    final marry = _marryCandidate(rel, anchor);
    final args = <String, dynamic>{
      'opId': _opId,
      'relation': rel,
      if (!anchor.isSelf && anchor.id != _view.selfId) 'anchorId': anchor.id,
      if (_relink) 'existingNodeId': _existingId,
      if (!_relink) ...{
        if (split.name.length >= 2) 'fullName': split.name,
        if (phone.isNotEmpty) 'phone': phone,
        if (c.newGender.isNotEmpty) 'gender': c.newGender,
        if (birth.date != null) 'birthDateMs': familyDayMs(birth.date!),
        if (birth.year != null) 'birthYear': birth.year,
        if (_deceased) 'isDeceased': true,
        if (deathYear != null) 'deathYear': deathYear,
      },
      if (otherParent != null && _withOtherParent) 'otherParentId': otherParent.id,
      if (marry != null && _marryOtherParent) 'marryOtherParent': true,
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
      familySnack(context, context.tr(_relink ? 'famn_relinked' : 'famn_added'));
      if (!_relink && res['inviteSuggested'] == true && row != null && row.canInvite) {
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
        if (ok && mounted) await _submit(cat, endPrevious: 'divorced');
        return;
      }
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _chips(Iterable<FamilyAddChip> chips) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final c in chips)
            FamilyChip(
              key: ValueKey('famn_rel_${c.id}'),
              label: _chipLabel(c),
              selected: _chipId == c.id,
              onTap: () => _pick(c.id),
            ),
        ],
      );

  Widget _pickerRow(String title, List<Widget> chips) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AvaLight.ink)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: chips),
        ],
      );

  Widget? _picker(FamilyAddChip c, FamilyRow? anchor) {
    final title = _pickerTitle(c);
    final rows = <Widget>[
      if (title != null)
        _pickerRow(title, [
          for (final a in c.anchors)
            FamilyChip(
              key: ValueKey('famn_anchor_${a.id}'),
              label: _anchorLabel(c, a),
              selected: anchor?.id == a.id,
              onTap: () => setState(() => _anchorId = a.id),
            ),
        ]),
      if (c.needsAge)
        _pickerRow(context.tr('famn_pick_age_${c.ageOf}'), [
          for (final o in const [true, false])
            FamilyChip(
              key: ValueKey(o ? 'famn_age_older' : 'famn_age_younger'),
              label: context.tr(o ? 'famn_opt_older' : 'famn_opt_younger'),
              selected: _older == o,
              onTap: () => setState(() {
                _older = o;
                _pickErr = false;
              }),
            ),
        ]),
      if (c.needsGender)
        _pickerRow(context.tr('famn_gender_label'), [
          for (final g in const ['male', 'female'])
            FamilyChip(
              key: ValueKey('famn_gender_$g'),
              label: context.tr('rel_gender_$g'),
              selected: _gender == g,
              onTap: () => setState(() {
                _gender = g;
                _pickErr = false;
              }),
            ),
        ]),
    ];
    if (rows.isEmpty) return null;
    return Container(
      key: const ValueKey('famn_add_picker'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AvaLight.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AvaLight.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: 10), rows[i]],
          if (_pickErr) ...[
            const SizedBox(height: 8),
            Text(context.tr('famn_err_pick'),
                key: const ValueKey('famn_add_pick_err'), style: const TextStyle(fontSize: 13, color: AvaLight.danger)),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final cat = familyAddCatalog(view, existingId: _existingId);
    final c = cat.byId(_chipId);
    if (_chipId != null && c == null) _chipId = null;
    final anchor = c == null ? null : _anchorOf(c);
    final rel = c?.relationFor(older: _older, gender: _gender) ?? c?.relation;
    final otherParent = _otherParentFor(rel, anchor);
    final marry = _marryCandidate(rel, anchor);
    final existing = _relink ? view.byId(_existingId) : null;
    final typedName = _relink
        ? (existing == null ? '' : KinshipL10n.name(context, existing))
        : splitFamilyNameOrPhone(_name.text).name;
    final picker = c == null ? null : _picker(c, anchor);
    const groupTitle = TextStyle(fontSize: 12, color: AvaLight.ink2);
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr(_relink ? 'famn_relink' : 'famn_add')),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AvaLight.line))),
          child: FamilyPrimaryButton(
            key: const ValueKey('famn_add_save'),
            label: context.tr(_relink ? 'famn_relink_save' : 'famn_add'),
            icon: Icons.add_rounded,
            busy: _busy,
            onPressed: c == null ? null : () => _submit(cat),
          ),
        ),
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            if (_relink)
              Text(
                context.tr('famn_relink_hint').replaceAll('{name}', typedName),
                key: const ValueKey('famn_relink_hint'),
                style: FamilyStyle.secondary,
              )
            else
              TextField(
                key: const ValueKey('famn_add_name'),
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: context.tr('famn_add_name_or_phone'),
                  hintText: context.tr('famn_add_name_hint'),
                  helperText: context.tr('famn_phone_private'),
                  errorText: _nameErr,
                ),
              ),
            const SizedBox(height: 14),
            Text(context.tr('famn_add_who_to_you'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AvaLight.ink)),
            const SizedBox(height: 10),
            _chips(cat.main),
            for (final g in cat.groups) ...[
              const SizedBox(height: 10),
              Text(context.tr('famn_addg_${g.id}'), key: ValueKey('famn_addg_${g.id}'), style: groupTitle),
              const SizedBox(height: 4),
              _chips(g.chips),
            ],
            if (picker != null) ...[const SizedBox(height: 14), picker],
            if (c != null) ...[
              const SizedBox(height: 14),
              Container(
                key: const ValueKey('famn_add_summary'),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: AvaLight.brandSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFFD48A)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('famn_add_selected'), style: groupTitle),
                    const SizedBox(height: 2),
                    Text(
                      '${typedName.isEmpty ? '' : '$typedName — '}${_myLabel(c)}${_detail(c, anchor)}',
                      key: const ValueKey('famn_add_summary_text'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AvaLight.ink),
                    ),
                  ],
                ),
              ),
            ],
            if (otherParent != null)
              CheckboxListTile(
                key: const ValueKey('famn_add_other_parent'),
                contentPadding: EdgeInsets.zero,
                value: _withOtherParent,
                onChanged: (v) => setState(() => _withOtherParent = v ?? false),
                title: Text(context.tr('famn_add_other_parent').replaceAll('{name}', KinshipL10n.name(context, otherParent))),
              ),
            if (marry != null)
              CheckboxListTile(
                key: const ValueKey('famn_add_marry_other'),
                contentPadding: EdgeInsets.zero,
                value: _marryOtherParent,
                onChanged: (v) => setState(() => _marryOtherParent = v ?? false),
                title: Text(context.tr('famn_add_marry_other').replaceAll('{name}', KinshipL10n.name(context, marry))),
              ),
            if (!_relink) ...[
              const SizedBox(height: 14),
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
              // Макетдан ташқари, лекин маълумот учун зарур: «Катта бобо» кўпинча марҳум — эслатма/таклиф кетмасин.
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
                  decoration:
                      InputDecoration(labelText: context.tr('famn_death_year'), errorText: _deathErr, counterText: ''),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
