import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/geo/geo_selector.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../data/tutor_photo_storage.dart';
import '../data/tutors_repository.dart';
import '../domain/tutor.dart';
import '../tutor_catalog.dart';

/// Ўқитувчи маълумотлари (эга 2026-11-28): ўзи киритади ва кейин янгилайди — исм, сурат, фан(лар), унвон,
/// марказ ёки мустақил, ҳудуд ва хизмат кенглиги, дарс шакли, соатлик нарх(лар), Telegram (ихтиёрий), телефон
/// (ихтиёрий). Якуний текширув ва ёзув — серверда (`tutorSaveProfile`). Натижа (pop): `true` — сақланди.
class TutorFormScreen extends StatefulWidget {
  const TutorFormScreen({super.key, required this.phone, this.initial, this.save, this.uploadPhoto});

  /// Ўқитувчи рақами (998…), сурат йўли учун.
  final String phone;
  final TutorProfile? initial;

  @visibleForTesting
  final Future<void> Function(Map<String, dynamic> profile)? save;
  @visibleForTesting
  final Future<String> Function(XFile image)? uploadPhoto;

  @override
  State<TutorFormScreen> createState() => _TutorFormScreenState();
}

class _TutorFormScreenState extends State<TutorFormScreen> {
  late final TutorCard? _c = widget.initial?.card;
  late final _name = TextEditingController(text: _c?.fullName ?? '');
  late final _center = TextEditingController(text: _c?.centerName ?? '');
  late final _telegram = TextEditingController(text: widget.initial?.telegramRaw ?? '');
  late final _phone = TextEditingController(
      text: (widget.initial?.phone ?? '').length == 12 ? '+${widget.initial!.phone}' : (widget.initial?.phone ?? ''));
  late final Map<String, TextEditingController> _prices = {
    for (final k in kTutorPriceKeys)
      k: TextEditingController(text: (_c?.prices.valueOf(k) ?? 0) > 0 ? '${_c!.prices.valueOf(k)}' : ''),
  };
  late final Set<String> _subjects = {...?_c?.subjects};
  late final List<String> _titles = [...?_c?.titles];

  /// Фан → (тур, даража); даража `null` — ҳали танланмаган (сақланмайди).
  late final Map<String, ({String type, String? level})> _certs = {
    for (final c in _c?.certificates ?? const <TutorCertificate>[]) c.subject: (type: c.type, level: c.level),
  };
  late String _centerKind = _c?.centerKind == 'center' ? 'center' : 'independent';
  late String _scope = kTutorScopes.contains(_c?.scope) ? _c!.scope : 'district';
  late String _mode = kTutorModes.contains(_c?.lessonMode) ? _c!.lessonMode : 'offline';
  late GeoArea _area = _c == null
      ? GeoContext.active
      : GeoArea(regionId: _c.regionId, districtId: _c.districtId);
  late String _photoUrl = _c?.photoUrl ?? '';
  XFile? _newPhoto;
  Uint8List? _newPhotoBytes;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _center, _telegram, _phone, ..._prices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1080, imageQuality: 85);
    if (x == null) return;
    final bytes = await x.readAsBytes();
    if (!mounted) return;
    setState(() {
      _newPhoto = x;
      _newPhotoBytes = bytes;
    });
  }

  Future<void> _pickArea() async {
    final a = await Navigator.of(context).push<GeoArea>(MaterialPageRoute(builder: (_) => const GeoAreaPickScreen()));
    if (a != null && a.districtId.isNotEmpty && mounted) setState(() => _area = a);
  }

  int _price(String k) => int.tryParse(_prices[k]!.text.replaceAll(RegExp(r'\D'), '')) ?? 0;

  /// Клиент текшируви (сервер ҳам текширади) — биринчи хато калити ёки `null`.
  String? _validate() {
    if (_name.text.trim().length < 3) return 'tutor_err_name_invalid';
    if (_subjects.isEmpty) return 'tutor_err_subjects_required';
    if (_centerKind == 'center' && _center.text.trim().length < 2) return 'tutor_err_center_name_required';
    if (_area.districtId.isEmpty) return 'tutor_err_area_required';
    var any = false;
    for (final k in _visiblePriceKeys) {
      final v = _price(k);
      if (v == 0) continue;
      if (v < kTutorMinPrice || v > kTutorMaxPrice) return 'tutor_err_price_invalid';
      any = true;
    }
    if (!any) return 'tutor_err_price_required';
    if (!tutorTelegramLooksValid(_telegram.text)) return 'tutor_err_telegram_invalid';
    final ph = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (ph.isNotEmpty && !(ph.length == 9 || (ph.length == 12 && ph.startsWith('998')))) return 'tutor_err_phone_invalid';
    return null;
  }

  List<String> get _visiblePriceKeys => [
        for (final k in kTutorPriceKeys)
          if (k.endsWith('Online') ? tutorOffersOnline(_mode) : tutorOffersOffline(_mode)) k,
      ];

  Future<void> _save() async {
    final err = _validate();
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var photo = _photoUrl;
      if (_newPhoto != null) {
        photo = await (widget.uploadPhoto?.call(_newPhoto!) ??
            TutorPhotoStorage().upload(phone: widget.phone, image: _newPhoto!));
      }
      final visible = _visiblePriceKeys;
      final profile = <String, dynamic>{
        'fullName': _name.text.trim(),
        'photoUrl': photo,
        'subjects': [for (final s in kTutorSubjects) if (_subjects.contains(s)) s],
        'titles': _titles,
        'certificates': [
          for (final s in kTutorSubjects)
            if (_subjects.contains(s) && _certs[s]?.level != null)
              {'subject': s, 'type': _certs[s]!.type, 'level': _certs[s]!.level},
        ],
        'centerKind': _centerKind,
        'centerName': _centerKind == 'center' ? _center.text.trim() : '',
        'scope': _scope,
        'districtId': _area.districtId,
        'lessonMode': _mode,
        'prices': {for (final k in kTutorPriceKeys) k: visible.contains(k) ? _price(k) : 0},
        'telegram': _telegram.text.trim(),
        'phone': _phone.text.trim(),
      };
      await (widget.save?.call(profile) ?? TutorsRepository().save(profile));
      if (!mounted) return;
      _photoUrl = photo;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('tutor_saved'))));
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('[TutorForm] TUTOR_SAVE_FAILED: $e');
      if (mounted) setState(() => _error = tutorErrorKey(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Бир фан учун сертификат: тур (ёки «Сертификатсиз») + даража.
  Widget _certRow(String subject) {
    final types = kTutorCerts[subject]!;
    final cur = _certs[subject];
    final levels = cur == null ? const <String>[] : types[cur.type] ?? const <String>[];
    return Padding(
      key: ValueKey('tutor_form_cert_$subject'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Expanded(flex: 3, child: Text(context.tr(tutorSubjectKey(subject)))),
        const SizedBox(width: 8),
        Expanded(
          flex: 4,
          child: DropdownButton<String>(
            key: ValueKey('tutor_form_cert_type_$subject'),
            isExpanded: true,
            value: cur?.type ?? '',
            items: [
              DropdownMenuItem(value: '', child: Text(context.tr('tutor_cert_none'))),
              for (final t in types.keys) DropdownMenuItem(value: t, child: Text(context.tr(tutorCertTypeKey(t)))),
            ],
            onChanged: (v) => setState(() {
              if (v == null || v.isEmpty) {
                _certs.remove(subject);
              } else if (cur?.type != v) {
                _certs[subject] = (type: v, level: null);
              }
            }),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: DropdownButton<String>(
            key: ValueKey('tutor_form_cert_level_$subject'),
            isExpanded: true,
            value: cur?.level,
            hint: Text(context.tr('tutor_cert_level')),
            items: [
              for (final l in levels)
                DropdownMenuItem(
                  value: l,
                  child: Text(cur!.type == 'torfl'
                      ? tutorCertLevelText('torfl', l, context.tr(tutorCertTypeKey('torfl')))
                      : l),
                ),
            ],
            onChanged: cur == null ? null : (v) => setState(() => _certs[subject] = (type: cur.type, level: v)),
          ),
        ),
      ]),
    );
  }

  Widget _label(String key) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: Text(context.tr(key), style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final lang = context.contentLang;
    final areaLabel = [
      GeoNames.district(_area.districtId, lang, fallback: _area.districtId),
      GeoNames.region(_area.regionId, lang, fallback: _area.regionId),
    ].where((s) => s.isNotEmpty).join(', ');
    final ImageProvider? avatar = _newPhotoBytes != null
        ? MemoryImage(_newPhotoBytes!)
        : (_photoUrl.isNotEmpty ? NetworkImage(_photoUrl) as ImageProvider : null);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr(widget.initial == null ? 'tutor_form_title_new' : 'tutor_form_title_edit'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Center(
            child: InkWell(
              key: const ValueKey('tutor_photo'),
              customBorder: const CircleBorder(),
              onTap: _busy ? null : _pickPhoto,
              child: CircleAvatar(
                radius: 44,
                backgroundColor: c.brandSoft,
                backgroundImage: avatar,
                child: avatar == null ? Icon(Icons.add_a_photo_rounded, color: c.brandText, size: 30) : null,
              ),
            ),
          ),
          Center(
            child: TextButton(onPressed: _busy ? null : _pickPhoto, child: Text(context.tr('tutor_photo_pick'))),
          ),
          TextField(
            key: const ValueKey('tutor_name'),
            controller: _name,
            textCapitalization: TextCapitalization.words,
            maxLength: 80,
            decoration: InputDecoration(labelText: context.tr('tutor_name_label')),
          ),
          _label('tutor_subjects_label'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in kTutorSubjects)
              FilterChip(
                key: ValueKey('tutor_form_subject_$s'),
                selected: _subjects.contains(s),
                label: Text(context.tr(tutorSubjectKey(s))),
                onSelected: (v) => setState(() => v ? _subjects.add(s) : _subjects.remove(s)),
              ),
          ]),
          _label('tutor_titles_label'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in kTutorTitles)
              FilterChip(
                key: ValueKey('tutor_form_title_$t'),
                selected: _titles.contains(t),
                label: Text(context.tr(tutorTitleKey(t))),
                onSelected: (v) => setState(() {
                  if (!v) {
                    _titles.remove(t);
                  } else if (_titles.length < kTutorMaxTitles) {
                    _titles.add(t);
                  }
                }),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(context.tr('tutor_titles_note'), style: TextStyle(color: c.ink2, fontSize: 12)),
          ),
          if (_subjects.any(kTutorCerts.containsKey)) ...[
            _label('tutor_certs_label'),
            for (final s in kTutorSubjects)
              if (_subjects.contains(s) && kTutorCerts.containsKey(s)) _certRow(s),
          ],
          _label('tutor_center_label'),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'independent', label: Text(context.tr('tutor_independent'))),
              ButtonSegment(value: 'center', label: Text(context.tr('tutor_center_kind_center'))),
            ],
            selected: {_centerKind},
            onSelectionChanged: (v) => setState(() => _centerKind = v.first),
          ),
          if (_centerKind == 'center')
            TextField(
              key: const ValueKey('tutor_center_name'),
              controller: _center,
              maxLength: 80,
              decoration: InputDecoration(labelText: context.tr('tutor_center_name_label')),
            ),
          _label('tutor_area_label'),
          OutlinedButton.icon(
            key: const ValueKey('tutor_form_area'),
            onPressed: _busy ? null : _pickArea,
            icon: const Icon(Icons.place_outlined),
            label: Text(areaLabel.isEmpty ? context.tr('tutor_area_pick') : areaLabel),
          ),
          _label('tutor_scope_label'),
          SegmentedButton<String>(
            segments: [
              for (final s in kTutorScopes) ButtonSegment(value: s, label: Text(context.tr(tutorScopeKey(s)))),
            ],
            selected: {_scope},
            onSelectionChanged: (v) => setState(() => _scope = v.first),
          ),
          _label('tutor_mode_label'),
          SegmentedButton<String>(
            segments: [
              for (final m in kTutorModes) ButtonSegment(value: m, label: Text(context.tr(tutorModeKey(m)))),
            ],
            selected: {_mode},
            onSelectionChanged: (v) => setState(() => _mode = v.first),
          ),
          _label('tutor_prices_label'),
          Text(context.tr('tutor_prices_hint'), style: TextStyle(color: c.ink2, fontSize: 12)),
          for (final k in _visiblePriceKeys)
            TextField(
              key: ValueKey('tutor_form_price_$k'),
              controller: _prices[k],
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
              decoration: InputDecoration(
                labelText: context.tr('tutor_price_label_$k'),
                suffixText: context.tr('tutor_sum'),
              ),
            ),
          _label('tutor_telegram_label'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(12)),
            child: Text(context.tr('tutor_telegram_advice'), key: const ValueKey('tutor_tg_advice')),
          ),
          TextField(
            key: const ValueKey('tutor_form_telegram'),
            controller: _telegram,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: context.tr('tutor_telegram_field'),
              hintText: 't.me/kanal_nomi',
            ),
          ),
          _label('tutor_phone_label'),
          TextField(
            key: const ValueKey('tutor_form_phone'),
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: context.tr('tutor_phone_field'), hintText: '+998 90 123 45 67'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(context.tr(_error!), key: const ValueKey('tutor_form_error'), style: TextStyle(color: c.danger)),
            ),
          const SizedBox(height: 16),
          SizedBox(
            height: 50,
            child: FilledButton(
              key: const ValueKey('tutor_form_save'),
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.tr('save')),
            ),
          ),
        ],
      ),
    );
  }
}
