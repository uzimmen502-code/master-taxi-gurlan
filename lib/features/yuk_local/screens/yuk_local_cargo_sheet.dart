import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../yuk_intercity/models/yuk_listing.dart';
import '../repositories/yuk_local_drivers_repository.dart';
import '../yuk_local_schedule.dart';
import 'yuk_local_place_field.dart';
import 'yuk_local_widgets.dart';

/// «Юким бор» шакли текшируви (сервер ҳам текширади — `publishYukLocalCargo`).
/// Хато калити ёки `null`.
String? validateYukLocalCargoForm({
  required String cargo,
  required String weight,
  required YukLocalPlace? from,
  required String to,
}) {
  if (cargo.trim().length < 2 || cargo.trim().length > 120) return 'yuk_lc_err_cargo';
  final w = int.tryParse(weight.trim());
  if (w == null || w <= 0 || w > 100000) return 'yuk_lc_err_weight';
  if (from == null) return 'yuk_lc_err_from';
  if (to.trim().isEmpty || to.trim().length > 120) return 'yuk_lc_err_to';
  return null;
}

/// «Юким бор» (эга 2026-12-20): нима, оғирлик, қачон, қаердан, қаерга. Нарх/буюртма йўқ —
/// машина эгалари «Машинам бор» бўлимида кўриб қўнғироқ қилади.
Future<bool?> showYukLocalCargoSheet({
  required BuildContext context,
  required String ownerName,
  YukLocalDriversRepository? repository,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AvaLight.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _CargoSheet(ownerName: ownerName, repository: repository),
  );
}

class _CargoSheet extends StatefulWidget {
  const _CargoSheet({required this.ownerName, this.repository});
  final String ownerName;
  final YukLocalDriversRepository? repository;

  @override
  State<_CargoSheet> createState() => _CargoSheetState();
}

class _CargoSheetState extends State<_CargoSheet> {
  late final _repo = widget.repository ?? YukLocalDriversRepository();
  final _what = TextEditingController();
  final _weight = TextEditingController();
  final _to = TextEditingController();
  YukLocalPlace? _from;
  YukLocalPlace? _toPlace;
  int _dayOffset = 0;
  int? _timeMinutes;
  bool _busy = false;
  String? _error;

  /// Бир шакл = бир эълон (21-банд): қайта юбориш сервер томонда идемпотент.
  late final String _id = _repo.newCargoId();

  @override
  void dispose() {
    _what.dispose();
    _weight.dispose();
    _to.dispose();
    super.dispose();
  }

  InputDecoration _deco(String hint) {
    final c = context.ava;
    OutlineInputBorder b(Color col) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: col));
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: c.ink3, fontSize: YukLocalText.s13),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      filled: true,
      fillColor: c.bg,
      border: b(c.line),
      enabledBorder: b(c.line),
      focusedBorder: b(c.brand),
    );
  }

  Widget _label(String key) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(context.tr(key),
            style: TextStyle(color: context.ava.ink2, fontSize: YukLocalText.s12, fontWeight: FontWeight.w700)),
      );

  Future<void> _pickTime() async {
    final p = YukLocalSchedule.splitMinutes(_timeMinutes ?? 9 * 60);
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p.$1, minute: p.$2));
    if (t != null && mounted) setState(() => _timeMinutes = t.hour * 60 + t.minute);
  }

  Future<void> _submit() async {
    if (_busy) return;
    final toLabel = _to.text.trim().isNotEmpty ? _to.text.trim() : (_toPlace?.label ?? '');
    final invalid = validateYukLocalCargoForm(cargo: _what.text, weight: _weight.text, from: _from, to: toLabel);
    if (invalid != null) {
      setState(() => _error = context.tr(invalid));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final from = _from!;
    try {
      final area = await yukLocalAreaOf(from.lat, from.lng);
      await _repo.publishCargo(
        listingId: _id,
        ownerName: widget.ownerName,
        cargo: _what.text,
        weightKg: int.parse(_weight.text.trim()),
        departDate: YukListing.dateKey(DateTime.now().add(Duration(days: _dayOffset))),
        departTime: _timeMinutes == null ? '' : YukLocalSchedule.formatMinutes(_timeMinutes!),
        fromLat: from.lat,
        fromLng: from.lng,
        fromLabel: from.label,
        toLabel: toLabel,
        toLat: _toPlace?.lat,
        toLng: _toPlace?.lng,
        districtId: area.districtId,
        regionId: area.regionId,
      );
      debugPrint(jsonEncode({'action': 'yukLocalCargoPublish', 'listingId': _id, 'result': 'ok'}));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      final code = e is FirebaseFunctionsException && e.details is Map
          ? '${(e.details as Map)['code'] ?? e.code}'
          : 'YUK_CARGO_${e.runtimeType}';
      debugPrint(jsonEncode({'action': 'yukLocalCargoPublish', 'listingId': _id, 'result': 'error', 'errorCode': code}));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = code == 'YUK_ACTIVE_LIMIT'
            ? context.tr('yuk_local_limit_reached').replaceAll('{n}', '${YukLocalSchedule.maxActiveListings}')
            : context.tr('yuk_lc_cargo_fail');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    Widget day(int offset, String key) => ChoiceChip(
          key: ValueKey('yuk_lc_cargo_day_$offset'),
          label: Text(context.tr(key)),
          selected: _dayOffset == offset,
          showCheckmark: false,
          selectedColor: c.okSoft,
          backgroundColor: c.bg,
          side: BorderSide(color: _dayOffset == offset ? c.ok : c.line),
          labelStyle: TextStyle(
              color: _dayOffset == offset ? c.ok : c.ink2, fontSize: YukLocalText.s12, fontWeight: FontWeight.w600),
          onSelected: (_) => setState(() => _dayOffset = offset),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                    width: 40, height: 4, decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(99))),
              ),
              const SizedBox(height: 12),
              Text(context.tr('yuk_lc_cargo_title'),
                  style: TextStyle(color: c.ink, fontWeight: FontWeight.w800, fontSize: YukLocalText.s16)),
              const SizedBox(height: 2),
              Text(context.tr('yuk_lc_cargo_cta_sub'), style: TextStyle(color: c.ink2, fontSize: YukLocalText.s13)),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _label('yuk_lc_cargo_what'),
                TextField(
                  key: const ValueKey('yuk_lc_cargo_what'),
                  controller: _what,
                  maxLength: 120,
                  style: TextStyle(color: c.ink, fontSize: YukLocalText.s15),
                  decoration: _deco(context.tr('yuk_lc_cargo_what_hint')).copyWith(counterText: ''),
                ),
                const SizedBox(height: 8),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _label('yuk_lc_cargo_weight'),
                      TextField(
                        key: const ValueKey('yuk_lc_cargo_weight'),
                        controller: _weight,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        style: TextStyle(color: c.ink, fontSize: YukLocalText.s15),
                        decoration: _deco('1000'),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _label('yuk_lc_cargo_when'),
                      Wrap(spacing: 6, children: [day(0, 'yuk_lc_today'), day(1, 'yuk_lc_tomorrow')]),
                    ]),
                  ),
                ]),
                TextButton.icon(
                  key: const ValueKey('yuk_lc_cargo_time'),
                  onPressed: _pickTime,
                  style: TextButton.styleFrom(alignment: Alignment.centerLeft, foregroundColor: c.ink),
                  icon: const Icon(Icons.schedule_rounded, size: 18),
                  label: Text(_timeMinutes == null
                      ? context.tr('yuk_lc_time_any')
                      : YukLocalSchedule.formatMinutes(_timeMinutes!)),
                ),
                YukLocalPlaceField(
                  label: context.tr('yuk_lc_cargo_from'),
                  value: _from,
                  keyPrefix: 'yuk_lc_cargo_from',
                  onChanged: (p) => setState(() => _from = p),
                ),
                const SizedBox(height: 10),
                _label('yuk_lc_cargo_to'),
                TextField(
                  key: const ValueKey('yuk_lc_cargo_to'),
                  controller: _to,
                  maxLength: 120,
                  style: TextStyle(color: c.ink, fontSize: YukLocalText.s15),
                  decoration: _deco(context.tr('yuk_lc_cargo_to_hint')).copyWith(counterText: ''),
                ),
                const SizedBox(height: 6),
                YukLocalPlaceField(
                  label: '',
                  allowGps: false,
                  value: _toPlace,
                  keyPrefix: 'yuk_lc_cargo_toplace',
                  onChanged: (p) => setState(() {
                    _toPlace = p;
                    if (_to.text.trim().isEmpty) _to.text = p.label;
                  }),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!,
                      key: const ValueKey('yuk_lc_cargo_error'),
                      style: TextStyle(color: c.danger, fontSize: YukLocalText.s13)),
                ],
              ]),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: FilledButton(
                key: const ValueKey('yuk_lc_cargo_save'),
                onPressed: _busy ? null : _submit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: _busy
                    ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(context.tr('yuk_lc_publish'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: YukLocalText.s15)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
