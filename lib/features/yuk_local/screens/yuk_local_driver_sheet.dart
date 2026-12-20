import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../services/location_service.dart';
import '../models/yuk_local_driver.dart';
import '../repositories/yuk_local_drivers_repository.dart';
import '../yuk_accept_radius.dart';
import '../yuk_local_filters.dart';
import '../yuk_local_schedule.dart';
import 'yuk_local_place_field.dart';
import 'yuk_local_widgets.dart';

/// «Машинам бор» эълони — ихчам шакл (эга 2026-12-20, тасдиқланган намуна):
/// тур чиплари, рақам, сиғим, иш вақти, «Қаергача боради», жой (GPS ёки харита).
/// Кузов ўлчами ва ҳолат («Бўш/Банд») — фақат таҳрирда / аввалги қиймат сақланади.
Future<bool?> showYukLocalDriverSheet({
  required BuildContext context,
  required String ownerId,
  required String ownerName,
  required String ownerPhone,
  YukLocalDriver? initial,
  YukLocalDriversRepository? repository,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AvaLight.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _YukLocalDriverSheet(
      ownerId: ownerId,
      ownerName: ownerName,
      ownerPhone: ownerPhone,
      initial: initial,
      repository: repository,
    ),
  );
}

class _YukLocalDriverSheet extends StatefulWidget {
  const _YukLocalDriverSheet({
    required this.ownerId,
    required this.ownerName,
    required this.ownerPhone,
    this.initial,
    this.repository,
  });

  final YukLocalDriversRepository? repository;
  final String ownerId;
  final String ownerName;
  final String ownerPhone;
  final YukLocalDriver? initial;

  @override
  State<_YukLocalDriverSheet> createState() => _YukLocalDriverSheetState();
}

class _YukLocalDriverSheetState extends State<_YukLocalDriverSheet> {
  late final _repo = widget.repository ?? YukLocalDriversRepository();
  final _plate = TextEditingController();
  final _capacity = TextEditingController();

  String _vehicle = 'moto';
  int _radiusKm = YukAcceptRadius.defaultKm;
  int _workStart = 8 * 60;
  int _workEnd = 20 * 60;
  bool _busy = false;
  String? _error;

  /// «Бўш» / «Банд» (аудит P-3) — таҳрирда кўрсатилади; янги эълон — «Бўш».
  YukLocalLoadStatus _loadStatus = YukLocalLoadStatus.empty;

  /// Янги танланган жой. `null` + таҳрир — аввалги жой сақланади (аудит P-3:
  /// таҳрир машинани эга турган жойга «кўчирмасин»).
  YukLocalPlace? _place;

  /// Бир форма = бир ҳужжат (C-2): хатодан кейин қайта юбориш дубликат ясамайди.
  late final String _docId = widget.initial?.id ?? _repo.newListingId();

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _vehicle = i.vehicleType;
      _plate.text = i.plateNumber;
      if (i.capacityKg > 0) _capacity.text = '${i.capacityKg.round()}';
      _radiusKm = i.acceptRadiusKm;
      _workStart = i.workStartMinutes;
      _workEnd = i.workEndMinutes;
      _loadStatus = i.loadStatus == YukLocalLoadStatus.busy ? YukLocalLoadStatus.busy : YukLocalLoadStatus.empty;
    }
  }

  @override
  void dispose() {
    _plate.dispose();
    _capacity.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;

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

  Future<void> _pickWorkTime({required bool isStart}) async {
    final parts = YukLocalSchedule.splitMinutes(isStart ? _workStart : _workEnd);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: parts.$1, minute: parts.$2),
    );
    if (picked == null || !mounted) return;
    final minutes = YukLocalSchedule.timeOfDayToMinutes(picked.hour, picked.minute);
    setState(() {
      if (isStart) {
        _workStart = minutes;
      } else {
        // 00:00 танланса — кун охири (24:00).
        _workEnd = minutes == 0 ? 24 * 60 : minutes;
      }
    });
  }

  /// Рақам ва сиғим мажбурий (аудит P-1).
  String? _validate() {
    if (_plate.text.trim().isEmpty) return 'yuk_local_err_plate';
    if (_num(_capacity) <= 0) return 'yuk_local_err_capacity';
    return null;
  }

  void _log(String result, {String errorCode = ''}) {
    debugPrint(jsonEncode({
      'action': widget.initial == null ? 'yukLocalPublish' : 'yukLocalEdit',
      'listingId': _docId,
      'result': result,
      if (errorCode.isNotEmpty) 'errorCode': errorCode,
    }));
  }

  Future<void> _submit() async {
    if (_busy) return; // C-2: иккинчи босиш ҳеч нима қилмайди.
    if (widget.ownerId.isEmpty) {
      setState(() => _error = context.tr('yuk_need_phone'));
      return;
    }
    final invalid = _validate();
    if (invalid != null) {
      setState(() => _error = context.tr(invalid));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final initial = widget.initial;
      var place = _place;
      final keep = place == null && initial != null && initial.hasGps;
      if (place == null && !keep) {
        // Жой танланмаган — аввалгидек GPS'дан уриниб кўрамиз.
        try {
          final c = await const LocationService().getCurrentCoords();
          final a = (await const LocationService().addressFromCoords(c.lat, c.lng) ?? '').trim();
          place = (lat: c.lat, lng: c.lng, label: a);
        } catch (_) {
          _log('error', errorCode: 'YUK_LOCAL_GPS_UNAVAILABLE');
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = context.tr('yuk_lc_err_from');
          });
          return;
        }
      }
      final lat = keep ? initial.lat! : place!.lat;
      final lng = keep ? initial.lng! : place!.lng;
      final area = keep
          ? (districtId: initial.districtId, regionId: initial.regionId)
          : await yukLocalAreaOf(lat, lng);
      await _repo.publishListing(
        docId: _docId,
        ownerId: widget.ownerId,
        ownerName: widget.ownerName,
        phone: widget.ownerPhone,
        vehicleType: _vehicle,
        plateNumber: _plate.text.trim(),
        capacityKg: _num(_capacity),
        // Кузов шаклдан олиб ташланди — аввалги қиймат йўқолмасин.
        bodyLengthM: initial?.bodyLengthM ?? 0,
        bodyWidthM: initial?.bodyWidthM ?? 0,
        bodyHeightM: initial?.bodyHeightM ?? 0,
        acceptRadiusKm: _radiusKm,
        loadStatus: _loadStatus,
        lat: lat,
        lng: lng,
        locationLabel: keep ? initial.locationLabel : place!.label,
        workStartMinutes: _workStart,
        workEndMinutes: _workEnd,
        districtId: area.districtId,
        regionId: area.regionId,
      );
      _log('ok');
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      _log('error',
          errorCode: e is FirebaseException ? 'YUK_LOCAL_SAVE_${e.code}' : 'YUK_LOCAL_SAVE_${e.runtimeType}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = context.tr('yuk_local_publish_fail');
      });
    }
  }

  Widget _label(String key) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(context.tr(key),
            style: TextStyle(color: context.ava.ink2, fontSize: YukLocalText.s12, fontWeight: FontWeight.w700)),
      );

  Widget _timeBox(String labelKey, int minutes, VoidCallback onTap) {
    final c = context.ava;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.line),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr(labelKey), style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
            Text(YukLocalSchedule.formatMinutes(minutes),
                style: TextStyle(color: c.ink, fontWeight: FontWeight.w700, fontSize: YukLocalText.s15)),
          ]),
        ),
      ),
    );
  }

  Widget _choice(String label, bool selected, VoidCallback onTap, {Key? key}) {
    final c = context.ava;
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.okSoft,
      backgroundColor: c.bg,
      labelStyle: TextStyle(
          color: selected ? c.ok : c.ink2, fontWeight: FontWeight.w600, fontSize: YukLocalText.s12),
      side: BorderSide(color: selected ? c.ok : c.line),
      onSelected: (_) => onTap(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final initial = widget.initial;
    final keepPlace = _place == null && initial != null && initial.hasGps;
    final shownPlace = _place ??
        (keepPlace ? (lat: initial.lat!, lng: initial.lng!, label: initial.locationLabel) : null);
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
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(99)),
                ),
              ),
              const SizedBox(height: 12),
              Text(context.tr(initial == null ? 'yuk_local_publish_title' : 'yuk_local_edit_title'),
                  style: TextStyle(color: c.ink, fontWeight: FontWeight.w800, fontSize: YukLocalText.s16)),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _label('yuk_ic_f_vehicle'),
                YukLocalTypeChips(
                  chips: kYukLocalFormChips,
                  selected: yukLocalChipOf(_vehicle),
                  keyPrefix: 'yuk_lc_form_chip_',
                  onSelected: (chip) =>
                      setState(() => _vehicle = yukLocalVehicleForChip(chip, previous: _vehicle)),
                ),
                const SizedBox(height: 10),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _label('yuk_lc_plate'),
                      TextField(
                        key: const ValueKey('yuk_lc_form_plate'),
                        controller: _plate,
                        style: TextStyle(color: c.ink, fontSize: YukLocalText.s15),
                        textCapitalization: TextCapitalization.characters,
                        decoration: _deco('90 A 123 BC'),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _label('yuk_capacity_kg'),
                      TextField(
                        key: const ValueKey('yuk_lc_form_capacity'),
                        controller: _capacity,
                        style: TextStyle(color: c.ink, fontSize: YukLocalText.s15),
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: _deco('1500'),
                      ),
                    ]),
                  ),
                ]),
                if (initial != null) ...[
                  const SizedBox(height: 10),
                  _label('yuk_local_status_title'),
                  Wrap(spacing: 8, children: [
                    for (final s in const [YukLocalLoadStatus.empty, YukLocalLoadStatus.busy])
                      _choice(
                        context.tr(s == YukLocalLoadStatus.busy ? 'yuk_lc_status_busy' : 'yuk_lc_status_free'),
                        _loadStatus == s,
                        () => setState(() => _loadStatus = s),
                        key: ValueKey('yuk_local_status_${s.wire}'),
                      ),
                  ]),
                ],
                const SizedBox(height: 10),
                _label('yuk_local_work_hours'),
                Row(children: [
                  _timeBox('yuk_local_work_from', _workStart, () => _pickWorkTime(isStart: true)),
                  const SizedBox(width: 8),
                  _timeBox('yuk_local_work_to', _workEnd, () => _pickWorkTime(isStart: false)),
                ]),
                const SizedBox(height: 10),
                _label('yuk_local_radius_title'),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final o in YukAcceptRadius.options)
                    _choice(context.tr(o.labelKey), _radiusKm == o.valueKm,
                        () => setState(() => _radiusKm = o.valueKm)),
                ]),
                const SizedBox(height: 10),
                YukLocalPlaceField(
                  label: context.tr('yuk_lc_place'),
                  value: shownPlace,
                  onChanged: (p) => setState(() => _place = p),
                ),
                const SizedBox(height: 10),
                Text(context.tr('yuk_local_publish_hint'),
                    style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!,
                      key: const ValueKey('yuk_lc_form_error'),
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
                key: const ValueKey('yuk_lc_form_save'),
                onPressed: _busy ? null : _submit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: _busy
                    ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(context.tr(initial == null ? 'yuk_lc_publish' : 'save'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: YukLocalText.s15)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
