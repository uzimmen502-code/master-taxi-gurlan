import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/relative_event.dart';
import '../data/family_api.dart' show familyErrorCode, newFamilyOpId;
import '../data/family_messages_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';

/// Ёзишни олдиндан тўлдириш (эски «Саналар»дан, эга 12-24 «ок»).
@immutable
class FamilyComposePrefill {
  const FamilyComposePrefill({this.type = 'other', this.title = '', this.text = '', this.date, this.place = ''});
  final String type;
  final String title;
  final String text;
  final DateTime? date;
  final String place;
}

/// Оилавий хабар ёзиш / таҳрирлаш (S5 5 ва 7-босқич). Олувчиларни СЕРВЕР аниқлайди (`previewFamilyMessageRecipients`):
/// йўналиш танланади, сони кўрсатилади; собиқ турмуш ўртоғи томони ўз-ўзидан қўшилмайди (сервер). Чегара йўқ (эга
/// §17а-1). Таҳрирда фақат ўзгарган майдонлар юборилади (`expectedVersion` — бошқа қурилмадаги ўзгариш устидан ёзилмайди);
/// push фақат сана/вақт/жой ўзгарса (сервер қарори).
class FamilyMessageComposeScreen extends StatefulWidget {
  const FamilyMessageComposeScreen({super.key, required this.store, required this.api, this.edit, this.prefill});

  final FamilyViewStore store;
  final FamilyMessagesApi api;
  final FamilyMessage? edit;
  final FamilyComposePrefill? prefill;

  @override
  State<FamilyMessageComposeScreen> createState() => _FamilyMessageComposeScreenState();
}

class _FamilyMessageComposeScreenState extends State<FamilyMessageComposeScreen> {
  late String _type;
  late final TextEditingController _title;
  late final TextEditingController _text;
  late final TextEditingController _place;
  DateTime? _date;
  TimeOfDay? _time;
  final _sides = <String>{};
  Map<String, dynamic>? _preview;
  Timer? _debounce;
  int _previewSeq = 0;
  bool _busy = false;

  /// Бир амал — бир opId (қайта босилса ёки тармоқ узилиб қайта юборилса — сервер сақланган натижани қайтаради, §21).
  final String _opId = newFamilyOpId();

  bool get _editing => widget.edit != null;
  bool get _needsDate => !kFamilyNoDateTypes.contains(_type);

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    final p = widget.prefill;
    _type = e?.type ?? p?.type ?? 'wedding';
    _title = TextEditingController(text: e?.title ?? p?.title ?? '');
    _text = TextEditingController(text: e?.text ?? p?.text ?? '');
    _place = TextEditingController(text: e?.placeText ?? p?.place ?? '');
    final at = e?.eventAtMs;
    if (at != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(at);
      _date = DateTime(d.year, d.month, d.day);
      if (e!.timeKnown) _time = TimeOfDay(hour: d.hour, minute: d.minute);
    } else if (p?.date != null) {
      final d = DateTime(p!.date!.year, p.date!.month, p.date!.day);
      final now = DateTime.now();
      // Ўтиб кетган сана юборилмайди (сервер eventAtMs ≥ кеча) — одам ўзи танлайди.
      if (!d.isBefore(DateTime(now.year, now.month, now.day))) _date = d;
    }
    if (!_editing) _sides.add('close');
    if (!_editing) _schedulePreview();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _title.dispose();
    _text.dispose();
    _place.dispose();
    super.dispose();
  }

  List<String> get _availableSides {
    final v = widget.store.view;
    if (v == null) return const ['close'];
    return [for (final s in kFamilySides) if (v.bySide(s).isNotEmpty) s];
  }

  void _schedulePreview() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _loadPreview);
  }

  Future<void> _loadPreview() async {
    final seq = ++_previewSeq;
    if (_sides.isEmpty) {
      setState(() => _preview = null);
      return;
    }
    try {
      final r = await widget.api.preview({'sides': _sides.toList()});
      if (mounted && seq == _previewSeq) setState(() => _preview = r);
    } catch (e) {
      debugPrint('[Family] action=fm_preview result=error errorCode=${familyErrorCode(e)}');
      if (mounted && seq == _previewSeq) setState(() => _preview = null);
    }
  }

  int? get _eventAtMs {
    final d = _date;
    if (d == null || !_needsDate) return null;
    final t = _time;
    // Вақт номаълум — кун ўртаси (Тошкент санаси силжимасин; сервер timeKnown:false билан вақтни кўрсатмайди).
    return DateTime(d.year, d.month, d.day, t?.hour ?? 12, t?.minute ?? 0).millisecondsSinceEpoch;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, now.day);
    final cur = _date;
    final picked = await showDatePicker(
      context: context,
      initialDate: cur == null || cur.isBefore(first) ? first : cur,
      firstDate: first,
      lastDate: DateTime(now.year + 2, now.month, now.day),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 18, minute: 0));
    if (picked != null && mounted) setState(() => _time = picked);
  }

  String? _validate() {
    if (_title.text.trim().isEmpty) return context.tr('fam_msg_err_title');
    if (_needsDate && _date == null && (_type != 'birth' && _type != 'other')) return context.tr('fam_msg_err_date');
    if (!_editing && _sides.isEmpty) return context.tr('fam_msg_err_to');
    return null;
  }

  Future<void> _submit() async {
    final err = _validate();
    if (err != null) {
      // Қайта босилса — охирги хато дарҳол (навбатда эскиси турмасин).
      ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
      familySnack(context, err);
      return;
    }
    setState(() => _busy = true);
    try {
      if (_editing) {
        await _saveEdit();
      } else {
        final place = _place.text.trim();
        final r = await widget.api.send({
          'opId': _opId,
          'type': _type,
          'title': _title.text.trim(),
          if (_text.text.trim().isNotEmpty) 'text': _text.text.trim(),
          if (_eventAtMs != null) 'eventAtMs': _eventAtMs,
          if (_eventAtMs != null) 'timeKnown': _time != null,
          if (place.isNotEmpty) 'place': {'text': place},
          'sides': _sides.toList(),
        });
        if (!mounted) return;
        familySnack(context, context.tr('fam_msg_sent'));
        Navigator.of(context).pop('${r['messageId'] ?? ''}');
      }
    } catch (e) {
      if (mounted) await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveEdit() async {
    final e = widget.edit!;
    final patch = <String, dynamic>{};
    final title = _title.text.trim();
    final text = _text.text.trim();
    final place = _place.text.trim();
    if (title != e.title) patch['title'] = title;
    if (text != e.text) patch['text'] = text;
    if (place != e.placeText) patch['place'] = place.isEmpty ? null : {'text': place};
    final at = _eventAtMs;
    if (at != e.eventAtMs) patch['eventAtMs'] = at;
    final known = _time != null;
    if (at != null && known != e.timeKnown) patch['timeKnown'] = known;
    if (patch.isEmpty) {
      Navigator.of(context).pop(e.id);
      return;
    }
    await widget.api.update({'opId': _opId, 'messageId': e.id, 'expectedVersion': e.version, 'patch': patch});
    if (!mounted) return;
    familySnack(context, context.tr('fam_msg_saved'));
    Navigator.of(context).pop(e.id);
  }

  @override
  Widget build(BuildContext context) {
    final sides = _availableSides;
    final p = _preview;
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr(_editing ? 'fam_msg_edit' : 'fam_msg_compose')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!_editing) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in kFamilyMessageTypes)
                  FamilyChip(
                    key: ValueKey('fam_type_$t'),
                    label: context.tr('fam_type_$t'),
                    selected: _type == t,
                    onTap: () => setState(() => _type = t),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          TextField(
            key: const ValueKey('fam_msg_field_title'),
            controller: _title,
            maxLength: kFamilyTitleMax,
            decoration: InputDecoration(labelText: context.tr('fam_msg_field_title')),
          ),
          TextField(
            key: const ValueKey('fam_msg_field_text'),
            controller: _text,
            maxLength: kFamilyTextMax,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(labelText: context.tr('fam_msg_field_text')),
          ),
          if (_needsDate) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('fam_msg_field_date'),
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(_date == null ? context.tr('fam_msg_field_date') : KinshipL10n.date(_date!)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('fam_msg_field_time'),
                    onPressed: _pickTime,
                    icon: const Icon(Icons.schedule_outlined, size: 18),
                    label: Text(_time == null ? context.tr('fam_msg_field_time') : _time!.format(context)),
                  ),
                ),
              ],
            ),
            TextField(
              key: const ValueKey('fam_msg_field_place'),
              controller: _place,
              maxLength: kFamilyPlaceMax,
              decoration: InputDecoration(labelText: context.tr('fam_msg_field_place')),
            ),
          ],
          if (!_editing) ...[
            const SizedBox(height: 12),
            Text(context.tr('fam_msg_to'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AvaLight.ink)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in sides)
                  FamilyChip(
                    key: ValueKey('fam_side_$s'),
                    label: KinshipL10n.side(context, s),
                    selected: _sides.contains(s),
                    onTap: () {
                      setState(() => _sides.contains(s) ? _sides.remove(s) : _sides.add(s));
                      _schedulePreview();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (p != null) ...[
              Text(context.tr('fam_msg_preview').replaceAll('{n}', '${p['withAccount'] ?? 0}'),
                  key: const ValueKey('fam_msg_preview'), style: FamilyStyle.secondary),
              if ((p['withoutAccount'] is int) && (p['withoutAccount'] as int) > 0)
                Text(context.tr('fam_msg_preview_without').replaceAll('{n}', '${p['withoutAccount']}'),
                    style: FamilyStyle.secondary),
            ],
          ],
          const SizedBox(height: 20),
          FamilyPrimaryButton(
            key: const ValueKey('fam_msg_submit'),
            label: context.tr(_editing ? 'fam_msg_save' : 'fam_msg_send'),
            icon: _editing ? Icons.check_rounded : Icons.send_rounded,
            busy: _busy,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

/// Эски «Саналар» ёзувидан (relatives/{uid}/events — шахсий эслатма) хабар шакли: тур — учрашув → йиғин, қолгани —
/// «Бошқа»; сана — навбатдаги такрор (ўтиб кетган бўлса — бўш, одам танлайди). Олувчиларни одам ўзи танлайди: эски
/// ёзувдаги `personIds` — шахсий рўйхат id'лари, шажара тугуни эмас (UNKNOWN мослиги) — шунинг учун юборилмайди.
FamilyComposePrefill familyPrefillFromOldEvent(RelativeEvent e) => FamilyComposePrefill(
      type: e.type == RelativeEventType.meeting ? 'gathering' : 'other',
      title: e.title.trim().length > kFamilyTitleMax ? e.title.trim().substring(0, kFamilyTitleMax) : e.title.trim(),
      text: e.note.trim().length > kFamilyTextMax ? e.note.trim().substring(0, kFamilyTextMax) : e.note.trim(),
      date: e.nextOccurrence,
      place: e.place.trim().length > kFamilyPlaceMax ? e.place.trim().substring(0, kFamilyPlaceMax) : e.place.trim(),
    );
