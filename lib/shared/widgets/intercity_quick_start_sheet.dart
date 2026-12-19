import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../repositories/schedules_repository.dart';
import 'intercity_billing_flow.dart';
import 'ride_age_consent_sheet.dart';
import '../../utils/intercity_departure.dart';
import '../../utils/intercity_places.dart';

/// Shaharlararo haydovchi uchun tez ishga chiqish bottom sheet.
///
/// `DriverScheduleScreen` (to'liq ekran) o'rniga — ekran o'tishsiz, faqat
/// bottom sheet. Muvaffaqiyatli saqlansa `Navigator.pop(context, true)`.
/// Saqlash mantig'i `DriverScheduleController`dagi intercity oqimini takrorlaydi
/// (date/expiresAt/startTime/price/stops) va `SchedulesRepository`ni to'g'ridan
/// to'g'ri chaqiradi.
class IntercityQuickStartSheet extends StatefulWidget {
  const IntercityQuickStartSheet({
    super.key,
    required this.driverName,
    required this.driverPhone,
    required this.driverCar,
    required this.driverPlate,
    required this.seats,
    required this.primaryColor,
    this.clock,
    this.flow,
    this.schedulesRepo,
  });

  final String driverName;
  final String driverPhone;
  final String driverCar;
  final String driverPlate;

  /// Avtomobil sig'imidan olingan o'rindiqlar (UI yo'q — auto).
  final int seats;
  final Color primaryColor;

  /// Test uchun soat in'ektsiyasi (standart: [DateTime.now]).
  final DateTime Function()? clock;

  /// Test uchun in'ektsiya (standart: haqiqiy to'lov oqimi va repozitoriy).
  final IntercityBillingFlow? flow;
  final SchedulesRepository? schedulesRepo;

  @override
  State<IntercityQuickStartSheet> createState() =>
      _IntercityQuickStartSheetState();
}

class _IntercityQuickStartSheetState extends State<IntercityQuickStartSheet> {
  final _fromCtrl = TextEditingController();
  final _toCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();

  String _fromQuery = '';
  String _toQuery = '';
  bool _showFromSug = false;
  bool _showToSug = false;

  TimeOfDay _departure = IntercityDeparture.morningDefault;
  bool _departureIsTomorrow = false;
  bool _saving = false;

  late int _seats;

  /// Avtomobil sig'imi — yuqori chegara.
  int get _maxSeats => widget.seats > 0 ? widget.seats : 4;

  late final _repo = widget.schedulesRepo ?? SchedulesRepository();

  DateTime _now() => (widget.clock ?? DateTime.now)();

  /// Standart/saqlangan jo'nash vaqti o'tib ketgan bo'lsa (soat 15:02 da
  /// "bugun 08:00") — keyingi yarim soatlik slot yoki ertaga.
  void _applySmartDeparture() {
    final r = IntercityDeparture.smartDefault(
      now: _now(),
      preferred: _departure,
      preferredTomorrow: _departureIsTomorrow,
    );
    _departure = r.time;
    _departureIsTomorrow = r.tomorrow;
  }

  @override
  void initState() {
    super.initState();
    _seats = _maxSeats;
    _applySmartDeparture();
    _prefill();
  }

  Future<void> _prefill() async {
    final prefs = await SharedPreferences.getInstance();
    final from = prefs.getString('route_from_intercity') ?? '';
    final to = prefs.getString('route_to_intercity') ?? '';
    final price = prefs.getString('intercity_price_intercity') ?? '';
    final tomorrow = prefs.getBool('intercity_departure_tomorrow') ?? false;
    final hour = prefs.getString('intercity_departure_hour') ?? '';
    if (!mounted) return;
    setState(() {
      _fromCtrl.text = from;
      _toCtrl.text = to;
      _priceCtrl.text = price;
      _departureIsTomorrow = tomorrow;
      final parts = hour.split(':');
      if (parts.length == 2) {
        final h = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (h != null && m != null) {
          _departure = TimeOfDay(hour: h, minute: m);
        }
      }
      // Saqlangan vaqt kecha/ertalab uchun bo'lishi mumkin — hozirga moslaymiz.
      _applySmartDeparture();
    });
  }

  @override
  void dispose() {
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  String _fmtTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: Colors.orange.shade700,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      content: Text(msg),
    ));
  }

  late final _flow = widget.flow ?? IntercityBillingFlow();

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _departure,
    );
    if (picked != null && mounted) setState(() => _departure = picked);
  }

  Future<void> _confirm() async {
    if (_saving) return;
    final fromText = _fromCtrl.text.trim();
    final toText = _toCtrl.text.trim();
    final priceText = _priceCtrl.text.trim().replaceAll(' ', '');

    if (fromText.isEmpty) {
      _snack(context.tr('ic_err_from_required'));
      return;
    }
    if (toText.isEmpty) {
      _snack(context.tr('ic_err_to_required'));
      return;
    }
    if (priceText.isEmpty) {
      _snack(context.tr('ic_err_price_required'));
      return;
    }

    final uid = phoneDigits(widget.driverPhone);
    if (uid.length < 9) {
      _snack(context.tr('ic_err_phone_missing'));
      return;
    }

    // Bir xil `now` — tekshiruv ham, hisoblash ham (yarim tundan o'tishda
    // ikkisi turli kun bo'lib qolmasin).
    final now = _now();
    if (IntercityDeparture.isInPast(
        now: now, tomorrow: _departureIsTomorrow, time: _departure)) {
      _snack(context.tr('ic_err_time_past'));
      return;
    }

    setState(() => _saving = true);
    HapticFeedback.mediumImpact();
    try {
      final day = _departureIsTomorrow
          ? DateTime(now.year, now.month, now.day)
              .add(const Duration(days: 1))
          : DateTime(now.year, now.month, now.day);
      final dateStr =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      final midnight = DateTime(day.year, day.month, day.day, 23, 59, 59);
      final price = int.tryParse(priceText) ?? 0;

      // D-TAXI-13: komissiya → to'lov → publish → shundan KEYIN ro'yxat.
      // Server `published` qaytarmasa reys yaratilmaydi. Sabablar
      // (`agreement_required`, `taxi_verification_required`,
      // `payment_required`) foydalanuvchiga sodda matn bilan ko'rsatiladi.
      final departureAt = DateTime(
          day.year, day.month, day.day, _departure.hour, _departure.minute);
      final billingTripId = await _flow.publish(
        context,
        primaryColor: widget.primaryColor,
        farePerSeat: price,
        from: fromText,
        to: toText,
        scheduleDate: dateStr,
        startTime: _fmtTime(_departure),
        seats: _seats,
        departureAt: departureAt,
      );
      if (billingTripId == null) {
        if (mounted) setState(() => _saving = false);
        return;
      }

      try {
        await _repo.registerDriverSchedule(
          driverId: uid,
          taxiType: 'intercity',
          driverName: widget.driverName,
          driverPhone: widget.driverPhone,
          driverCar: widget.driverCar,
          driverPlate: widget.driverPlate,
          date: dateStr,
          expiresAt: midnight,
          seats: _seats,
          fromText: fromText,
          toText: toText,
          stops: [fromText, toText],
          direction: '',
          startTime: _fmtTime(_departure),
          price: price,
          billingTripId: billingTripId,
        );
      } catch (_) {
        // Тўлов ўтган, рейс рўйхатга тушмади — комиссия қайтарилади.
        await _flow.refundQuietly(billingTripId);
        rethrow;
      }

      // Keyingi safar prefill uchun — DriverScheduleController bilan mos.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('route_from_intercity', fromText);
      await prefs.setString('route_to_intercity', toText);
      await prefs.setString('intercity_departure_hour', _fmtTime(_departure));
      await prefs.setBool('intercity_departure_tomorrow', _departureIsTomorrow);
      await prefs.setString('intercity_price_intercity', priceText);

      if (!mounted) return;
      // Ёш оралиғи розилиги (эга 2026-12-19) — биринчи рейс эълонидан КЕЙИН бир марта; «Ҳа» бўлса
      // ўз рейсига оралиқ ёзилади. Хато/ёпилса — эълон аввалгидек (у аллақачон рўйхатда).
      await maybeAskRideAgeConsent(context, syncDriverRide: true);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DriverScheduleApprovalException {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack(context.tr('taxi_not_allowed'));
    } catch (e) {
      // Ichki sabab faqat logda (25-qoida); foydalanuvchiga sodda matn.
      debugPrint('IntercityQuickStartSheet._confirm failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _snack(context.tr(e.toString().contains('permission-denied')
          ? 'ic_err_no_permission'
          : 'taxi_publish_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.primaryColor;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.92;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Material(
            color: Colors.white,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(20)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            margin: const EdgeInsets.only(bottom: 16),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade300,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Row(children: [
                          const Icon(Icons.route,
                              color: AppColors.primaryText, size: 24),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.tr('ic_sheet_title'),
                              style: const TextStyle(
                                  fontSize: 17, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ]),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _placeField(
                            ctrl: _fromCtrl,
                            hint: context.tr('ic_from_hint'),
                            color: AppColors.primaryText,
                            showSug: _showFromSug,
                            query: _fromQuery,
                            onChanged: (q) => setState(() {
                              _fromQuery = q;
                              _showFromSug = q.trim().length >= 2;
                            }),
                            onSelected: (v) => setState(() {
                              _fromCtrl.text = v;
                              _fromQuery = v;
                              _showFromSug = false;
                            }),
                          ),
                          const SizedBox(height: 12),
                          _placeField(
                            ctrl: _toCtrl,
                            hint: context.tr('ic_to_hint'),
                            color: AppColors.primaryText,
                            showSug: _showToSug,
                            query: _toQuery,
                            onChanged: (q) => setState(() {
                              _toQuery = q;
                              _showToSug = q.trim().length >= 2;
                            }),
                            onSelected: (v) => setState(() {
                              _toCtrl.text = v;
                              _toQuery = v;
                              _showToSug = false;
                            }),
                          ),
                          const SizedBox(height: 14),
                          Row(children: [
                            Expanded(
                              child: ChoiceChip(
                                label: Text(context.tr('ic_today')),
                                selected: !_departureIsTomorrow,
                                onSelected: (_) => setState(
                                    () => _departureIsTomorrow = false),
                                selectedColor: color.withValues(alpha: 0.18),
                                labelStyle: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: !_departureIsTomorrow
                                      ? AppColors.primaryText
                                      : Colors.grey,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ChoiceChip(
                                label: Text(context.tr('ic_tomorrow')),
                                selected: _departureIsTomorrow,
                                onSelected: (_) => setState(
                                    () => _departureIsTomorrow = true),
                                selectedColor: color.withValues(alpha: 0.18),
                                labelStyle: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: _departureIsTomorrow
                                      ? AppColors.primaryText
                                      : Colors.grey,
                                ),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 14),
                          Row(children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _pickTime,
                                icon: const Icon(Icons.access_time,
                                    size: 18, color: AppColors.primaryText),
                                label: Text(
                                  context.tr('ic_depart_at').replaceAll('{time}', _fmtTime(_departure)),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600),
                                ),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 14),
                                  side:
                                      BorderSide(color: Colors.grey.shade300),
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: _priceCtrl,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly
                                ],
                                decoration: InputDecoration(
                                  hintText: context.tr('ic_price_hint'),
                                  prefixIcon: const Icon(Icons.payments_outlined,
                                      color: AppColors.primaryText, size: 20),
                                  border: OutlineInputBorder(
                                      borderRadius:
                                          BorderRadius.circular(12)),
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 12),
                                ),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                            decoration: BoxDecoration(
                              border:
                                  Border.all(color: Colors.grey.shade300),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(children: [
                              const Icon(Icons.event_seat,
                                  color: AppColors.primaryText, size: 20),
                              const SizedBox(width: 8),
                              Text(context.tr('ic_seats_label'),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              const Spacer(),
                              IconButton(
                                onPressed: _seats > 1
                                    ? () => setState(() => _seats--)
                                    : null,
                                icon: const Icon(Icons.remove_circle_outline),
                                color: AppColors.primaryText,
                                constraints: const BoxConstraints(
                                    minWidth: 44, minHeight: 44),
                              ),
                              SizedBox(
                                width: 24,
                                child: Text('$_seats',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold)),
                              ),
                              IconButton(
                                onPressed: _seats < _maxSeats
                                    ? () => setState(() => _seats++)
                                    : null,
                                icon: const Icon(Icons.add_circle_outline),
                                color: AppColors.primaryText,
                                constraints: const BoxConstraints(
                                    minWidth: 44, minHeight: 44),
                              ),
                            ]),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    child: SizedBox(
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: _saving ? null : _confirm,
                        icon: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: AppColors.onPrimary))
                            : const Icon(Icons.check_circle_outline,
                                size: 22),
                        label:
                            Text(_saving
                                ? context.tr('ic_saving')
                                : context.tr('ic_confirm')),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.buttonFill,
                          foregroundColor: AppColors.onPrimary,
                          disabledBackgroundColor: Colors.grey.shade300,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _placeField({
    required TextEditingController ctrl,
    required String hint,
    required Color color,
    required bool showSug,
    required String query,
    required ValueChanged<String> onChanged,
    required ValueChanged<String> onSelected,
  }) {
    final suggestions = IntercityPlaces.search(query);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: ctrl,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: Icon(Icons.location_on, color: color, size: 20),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
        ),
        if (showSug && suggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            constraints: const BoxConstraints(maxHeight: 160),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.grey.shade200),
              borderRadius: BorderRadius.circular(10),
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: suggestions.length.clamp(0, 8),
              itemBuilder: (_, i) {
                final s = suggestions[i];
                return ListTile(
                  dense: true,
                  title: Text(s, style: const TextStyle(fontSize: 13)),
                  onTap: () => onSelected(s),
                );
              },
            ),
          ),
      ],
    );
  }
}
