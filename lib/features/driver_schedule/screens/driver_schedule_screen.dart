import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../repositories/marshrut_driver_repository.dart';
import '../../../repositories/schedules_repository.dart';
import '../../../shared/widgets/intercity_billing_flow.dart';
import '../../../shared/widgets/mfy_field.dart';
import '../../../shared/widgets/ride_age_consent_sheet.dart';
import '../../../shared/widgets/seat_selector.dart';
import '../../../core/theme/app_theme.dart';
import '../../../utils/gurlan_places.dart';
import '../../../utils/intercity_places.dart';
import '../controllers/driver_schedule_controller.dart';

class DriverScheduleScreen extends StatelessWidget {
  const DriverScheduleScreen({
    super.key,
    required this.taxiType,
    required this.driverName,
    required this.driverPhone,
    required this.driverCar,
    required this.driverPlate,
    this.initialRouteStops,
    this.initialRouteReversed = false,
    this.initialSeats,
  });

  final String taxiType;
  final String driverName;
  final String driverPhone;
  final String driverCar;
  final String driverPlate;
  /// Панельдан «қайтиш рейси» — маршрут олдиндан тўлдирилади.
  final List<String>? initialRouteStops;
  final bool initialRouteReversed;
  final int? initialSeats;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) {
        final c = DriverScheduleController(
          taxiType: taxiType,
          driverName: driverName,
          driverPhone: driverPhone,
          driverCar: driverCar,
          driverPlate: driverPlate,
          schedulesRepo: ctx.read<SchedulesRepository>(),
          marshrutDriverRepo: ctx.read<MarshrutDriverRepository>(),
          initialRouteStops: initialRouteStops,
          initialRouteReversed: initialRouteReversed,
          initialSeats: initialSeats,
        );
        if (taxiType == 'intercity') {
          // Шаҳарлараро рейс тўловсиз эълон қилинмайди (D-TAXI-13).
          final flow = IntercityBillingFlow();
          c.intercityPublisher = ({
            required farePerSeat,
            required from,
            required to,
            required scheduleDate,
            required startTime,
            required seats,
            required departureAt,
          }) =>
              flow.publish(
                ctx,
                primaryColor: AppColors.primary,
                farePerSeat: farePerSeat,
                from: from,
                to: to,
                scheduleDate: scheduleDate,
                startTime: startTime,
                seats: seats,
                departureAt: departureAt,
              );
          c.intercityRefund = flow.refundQuietly;
        }
        c.init();
        return c;
      },
      child: const _DriverScheduleView(),
    );
  }
}

class _DriverScheduleView extends StatefulWidget {
  const _DriverScheduleView();

  @override
  State<_DriverScheduleView> createState() => _DriverScheduleViewState();
}

class _DriverScheduleViewState extends State<_DriverScheduleView> {
  static const _blue = AppColors.primary;

  final _fromSearchCtrl = TextEditingController();
  final _midSearchCtrl = TextEditingController();
  final _toSearchCtrl = TextEditingController();

  final _fromAddrCtrl = TextEditingController();
  final _toAddrCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();

  String _fromQuery = '';
  bool _showFromSug = false;

  String _midQuery = '';
  bool _showMidSug = false;

  String _toQuery = '';
  bool _showToSug = false;

  List<String> _fromAddrSug = const [];
  List<String> _toAddrSug = const [];
  Timer? _debounce;

  bool _hydrated = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hydrated) return;
    final c = context.read<DriverScheduleController>();
    if (c.isMarshrut) {
      if (c.fromMfy.isNotEmpty) _fromSearchCtrl.text = c.fromMfy;
      if (c.toMfy.isNotEmpty) _toSearchCtrl.text = c.toMfy;
    } else {
      if (c.fromAddr.isNotEmpty) _fromAddrCtrl.text = c.fromAddr;
      if (c.toAddr.isNotEmpty) _toAddrCtrl.text = c.toAddr;
      if (c.isIntercity && c.priceText.isNotEmpty) {
        _priceCtrl.text = c.priceText;
      }
    }
    _hydrated = true;
  }

  void _syncAddressFieldsFromController(DriverScheduleController c) {
    if (c.isMarshrut) {
      if (c.fromMfy.isNotEmpty) _fromSearchCtrl.text = c.fromMfy;
      if (c.toMfy.isNotEmpty) _toSearchCtrl.text = c.toMfy;
    } else {
      _fromAddrCtrl.text = c.fromAddr;
      _toAddrCtrl.text = c.toAddr;
    }
  }

  @override
  void dispose() {
    _fromSearchCtrl.dispose();
    _midSearchCtrl.dispose();
    _toSearchCtrl.dispose();
    _fromAddrCtrl.dispose();
    _toAddrCtrl.dispose();
    _priceCtrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _showError(String msg) {
    if (!mounted) return;
    // `msg` — l10n kaliti (controller yoki RoutePointsValidator); noma'lum
    // kalit o'zi qaytadi.
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.trMsg(msg)),
      backgroundColor: Colors.red,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
  }

  Future<void> _pickDeparture(DriverScheduleController c) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: c.departureTime,
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
            colorScheme: const ColorScheme.light(
                primary: _blue, onPrimary: AppColors.onPrimary)),
        child: child!,
      ),
    );
    if (picked != null) c.setDepartureTime(picked);
  }

  Future<void> _pickTime({required bool isStart}) async {
    final c = context.read<DriverScheduleController>();
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? c.startTime : c.endTime,
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
            colorScheme: const ColorScheme.light(
                primary: _blue, onPrimary: AppColors.onPrimary)),
        child: child!,
      ),
    );
    if (picked == null) return;
    if (isStart) {
      c.setStartTime(picked);
    } else {
      c.setEndTime(picked);
    }
  }

  void _onFromAddrChanged(String q) {
    context.read<DriverScheduleController>().setFromAddr(q);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final c = context.read<DriverScheduleController>();
      setState(() => _fromAddrSug = c.isIntercity
          ? IntercityPlaces.search(q)
          : GurlanPlaces.search(q));
    });
  }

  void _onToAddrChanged(String q) {
    context.read<DriverScheduleController>().setToAddr(q);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final c = context.read<DriverScheduleController>();
      setState(() => _toAddrSug = c.isIntercity
          ? IntercityPlaces.search(q)
          : GurlanPlaces.search(q));
    });
  }

  Future<void> _onConfirm() async {
    final c = context.read<DriverScheduleController>();
    final ok = await c.confirm();
    if (!mounted) return;
    if (ok) {
      // Ёш оралиғи розилиги (эга 2026-12-19) — шаҳарлараро рейс эълонидан КЕЙИН бир марта.
      if (c.isIntercity) {
        await maybeAskRideAgeConsent(context, syncDriverRide: true);
        if (!mounted) return;
      }
      Navigator.pop(context, true);
    } else if (c.errorMessage != null) {
      _showError(c.errorMessage!);
      c.clearError();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<DriverScheduleController>();

    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: Text(context.tr('hub_action_go_work')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onPrimary,
        elevation: 0,
      ),
      body: GestureDetector(
        onTap: () {
          FocusScope.of(context).unfocus();
          setState(() {
            _fromAddrSug = const [];
            _toAddrSug = const [];
            _showFromSug = false;
            _showToSug = false;
            _showMidSug = false;
          });
        },
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _HeaderCard(controller: c),
              const SizedBox(height: 10),
              // ЙЎНАЛИШ — фақат marshrut/intercity учун. Маҳаллий такси
              // (alone) мижоз буюртмаси бўйича ишлайди, ўз йўналишини
              // белгиламайди — шунинг учун бу бўлим кўрсатилмайди.
              if (!c.isAlone) ...[
                Row(children: [
                  const Icon(Icons.route, color: AppColors.primaryText, size: 20),
                  const SizedBox(width: 8),
                  Text(context.tr('sched_route_title'),
                      style: const TextStyle(
                          fontSize: AppText.titleSmall,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primaryText,
                          letterSpacing: 1.2)),
                ]),
                const SizedBox(height: 12),
                if (c.isMarshrut) ...[
                  _buildMarshrutStops(c),
                  const SizedBox(height: 12),
                ] else if (c.isIntercity) ...[
                  _buildIntercityStops(c),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: _dayChip(
                        label: context.tr('today'),
                        selected: !c.departureIsTomorrow,
                        onTap: () => c.setDepartureIsTomorrow(false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _dayChip(
                        label: context.tr('tomorrow'),
                        selected: c.departureIsTomorrow,
                        onTap: () => c.setDepartureIsTomorrow(true),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: _compactTimeCard(
                        context.tr('departure'),
                        _fmt(c.departureTime),
                        () => _pickDeparture(c),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: _textField(
                        ctrl: _priceCtrl,
                        hint: context.tr('sched_price_hint'),
                        icon: Icons.payments_outlined,
                        inputType: TextInputType.number,
                        formatters: [FilteringTextInputFormatter.digitsOnly],
                        onChanged: c.setPriceText,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 10),
                ],
              ],
              if (c.isAlone) ...[
                _sectionTitle(context.tr('sched_work_time')),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: _timeCard(
                          context.tr('sched_time_start'), _fmt(c.startTime),
                          () => _pickTime(isStart: true))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: _timeCard(
                          context.tr('sched_time_end'), _fmt(c.endTime),
                          () => _pickTime(isStart: false))),
                ]),
                const SizedBox(height: 20),
              ],
              _SeatsCard(controller: c),
              const SizedBox(height: 14),
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: c.isSaving ? null : _onConfirm,
                  icon: c.isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.onPrimary))
                      : const Icon(Icons.check_circle_outline, size: 22),
                  label: Text(
                    c.isSaving
                        ? context.tr('saving_in_progress')
                        : context.tr('sched_confirm_btn'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.buttonFill,
                    foregroundColor: AppColors.onPrimary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Center(
                  child: Text(context.tr('sched_auto_close_note'),
                      style: TextStyle(
                          fontSize: 11, color: Colors.grey.shade400))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIntercityStops(DriverScheduleController c) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: c.canReverseRoute
              ? () {
                  c.reverseRoute();
                  _syncAddressFieldsFromController(c);
                  setState(() {});
                }
              : null,
          icon: const Icon(Icons.swap_horiz, size: 20),
          label: Text(context.tr('sched_reverse_route')),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.primaryText,
            side: const BorderSide(color: AppColors.primaryText),
            padding: const EdgeInsets.symmetric(vertical: 10),
          ),
        ),
      ),
      const SizedBox(height: 10),
      _stopLabel(context.tr('sched_from_label'), required: true),
      const SizedBox(height: 4),
      _addressField(
        ctrl: _fromAddrCtrl,
        hint: context.tr('sched_city_hint'),
        icon: Icons.trip_origin,
        iconColor: AppColors.primaryText,
        onChanged: _onFromAddrChanged,
      ),
      if (_fromAddrSug.isNotEmpty)
        _suggestList(_fromAddrSug, _fromAddrCtrl, (v) {
          c.setFromAddr(v);
        }, () => setState(() => _fromAddrSug = const [])),
      const SizedBox(height: 8),
      Row(children: [
        _stopLabel(context.tr('sched_mid_stop_label'), required: false),
        const Spacer(),
        Text(context.tr('ob_optional'),
            style: TextStyle(fontSize: 10, color: Colors.grey.shade500)),
      ]),
      const SizedBox(height: 4),
      ...c.midStops.asMap().entries.map((e) => Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Icon(Icons.more_horiz, size: 14, color: Colors.grey.shade400),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(e.value,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w500))),
              GestureDetector(
                  onTap: () => c.removeMidStop(e.key),
                  child: Icon(Icons.close, size: 16, color: Colors.grey.shade400)),
            ]),
          )),
      _addressField(
        ctrl: _midSearchCtrl,
        hint: context.tr('sched_add_mid_city'),
        icon: Icons.add_location_alt_outlined,
        iconColor: Colors.blueGrey,
        onChanged: (q) {
          setState(() {
            _midQuery = q;
            _showMidSug = q.length >= 2;
          });
        },
      ),
      if (_showMidSug && _midQuery.length >= 2)
        _suggestList(
          IntercityPlaces.search(_midQuery),
          _midSearchCtrl,
          (v) {
            final ok = c.addMidStop(v);
            if (!ok && c.errorMessage != null) {
              _showError(c.errorMessage!);
              c.clearError();
              return;
            }
            _midSearchCtrl.clear();
            setState(() {
              _midQuery = '';
              _showMidSug = false;
            });
          },
          () => setState(() => _showMidSug = false),
        ),
      const SizedBox(height: 8),
      _stopLabel(context.tr('sched_to_label'), required: true),
      const SizedBox(height: 4),
      _addressField(
        ctrl: _toAddrCtrl,
        hint: context.tr('sched_city_hint'),
        icon: Icons.flag,
        iconColor: Colors.red,
        onChanged: _onToAddrChanged,
      ),
      if (_toAddrSug.isNotEmpty)
        _suggestList(_toAddrSug, _toAddrCtrl, (v) {
          c.setToAddr(v);
        }, () => setState(() => _toAddrSug = const [])),
      if (c.allStops.length >= 2) ...[
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _blue.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _blue.withValues(alpha: 0.15)),
          ),
          child: Text(
            IntercityPlaces.shortRouteLabelFromStops(c.allStops),
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.primaryText),
          ),
        ),
      ],
    ]);
  }

  Widget _compactTimeCard(String label, String time, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 10, color: Colors.grey.shade500)),
          Text(time,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryText)),
        ]),
      ),
    );
  }

  Widget _buildMarshrutStops(DriverScheduleController c) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _stopLabel(context.tr('sched_start_point'), required: true),
      const SizedBox(height: 6),
      MfyField(
        ctrl: _fromSearchCtrl,
        hint: context.tr('mfy_select_hint'),
        iconColor: AppColors.primaryText,
        showSug: _showFromSug,
        query: _fromQuery,
        onChanged: (q) => setState(() {
          _fromQuery = q;
          _showFromSug = q.length >= 2;
        }),
        onSelected: (v) {
          final err = c.trySetFromMfy(v);
          if (err != null) {
            _showError(err);
            return;
          }
          _fromSearchCtrl.text = v;
          setState(() => _showFromSug = false);
        },
        onClear: () {
          c.setFromMfy('');
          _fromSearchCtrl.clear();
          setState(() => _showFromSug = false);
        },
      ),
      const SizedBox(height: 16),
      Row(children: [
        _stopLabel(context.tr('marshrut_mid_stops_optional'), required: false),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(8)),
          child: Text(context.tr('optional_badge'),
              style: TextStyle(
                  fontSize: AppText.labelTiny,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w600)),
        ),
      ]),
      const SizedBox(height: 8),
      ...c.midStops.asMap().entries.map((e) {
        final i = e.key;
        final stop = e.value;
        return Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _blue.withValues(alpha: 0.2))),
          child: Row(children: [
            const Icon(Icons.radio_button_unchecked,
                color: Colors.blueGrey, size: 16),
            const SizedBox(width: 8),
            Expanded(
                child: Text(stop,
                    style: const TextStyle(
                        fontSize: AppText.bodyMedium,
                        fontWeight: FontWeight.w500))),
            GestureDetector(
                onTap: () => c.removeMidStop(i),
                child: Icon(Icons.close,
                    size: 16, color: Colors.grey.shade400)),
          ]),
        );
      }),
      MfyField(
        ctrl: _midSearchCtrl,
        hint: context.tr('marshrut_add_mid_stop_hint'),
        iconColor: Colors.blueGrey,
        showSug: _showMidSug,
        query: _midQuery,
        onChanged: (q) => setState(() {
          _midQuery = q;
          _showMidSug = q.length >= 2;
        }),
        onSelected: (v) {
          final ok = c.addMidStop(v);
          if (!ok) {
            if (c.errorMessage != null) {
              _showError(c.errorMessage!);
              c.clearError();
            }
            return;
          }
          _midSearchCtrl.clear();
          setState(() {
            _midQuery = '';
            _showMidSug = false;
          });
        },
        onClear: () {
          _midSearchCtrl.clear();
          setState(() {
            _midQuery = '';
            _showMidSug = false;
          });
        },
      ),
      const SizedBox(height: 16),
      _stopLabel(context.tr('marshrut_end_point'), required: true),
      const SizedBox(height: 6),
      MfyField(
        ctrl: _toSearchCtrl,
        hint: context.tr('mfy_select_hint'),
        iconColor: Colors.red,
        showSug: _showToSug,
        query: _toQuery,
        onChanged: (q) => setState(() {
          _toQuery = q;
          _showToSug = q.length >= 2;
        }),
        onSelected: (v) {
          final err = c.trySetToMfy(v);
          if (err != null) {
            _showError(err);
            return;
          }
          _toSearchCtrl.text = v;
          setState(() => _showToSug = false);
        },
        onClear: () {
          c.setToMfy('');
          _toSearchCtrl.clear();
          setState(() => _showToSug = false);
        },
      ),
      if (c.fromMfy.isNotEmpty && c.toMfy.isNotEmpty) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _blue.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _blue.withValues(alpha: 0.15)),
          ),
          child: Row(children: [
            const Icon(Icons.route, color: AppColors.primaryText, size: 16),
            const SizedBox(width: 8),
            Expanded(
                child: Text(c.allStops.join(' → '),
                    style: const TextStyle(
                        fontSize: AppText.labelSmall,
                        color: AppColors.primaryText,
                        fontWeight: FontWeight.w600))),
          ]),
        ),
      ],
    ]);
  }

  Widget _stopLabel(String text, {required bool required}) {
    return Row(children: [
      Text(text,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      if (required) ...[
        const SizedBox(width: 4),
        const Text('*', style: TextStyle(color: Colors.red, fontSize: 14))
      ],
    ]);
  }

  Widget _addressField({
    required TextEditingController ctrl,
    required String hint,
    required IconData icon,
    required Color iconColor,
    required ValueChanged<String> onChanged,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 6,
              offset: const Offset(0, 2))
        ],
      ),
      child: TextField(
        controller: ctrl,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
          prefixIcon: Icon(icon, color: iconColor, size: 18),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(
                  color: AppColors.primaryText, width: 1.5)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          filled: true,
          fillColor: Colors.white,
        ),
      ),
    );
  }

  Widget _suggestList(
    List<String> items,
    TextEditingController ctrl,
    ValueChanged<String> onPick,
    VoidCallback onDismiss,
  ) {
    return Container(
      margin: const EdgeInsets.only(top: 2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 8,
              offset: const Offset(0, 3))
        ],
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
          children: items
              .map((p) => InkWell(
                    onTap: () {
                      ctrl.text = p;
                      onPick(p);
                      onDismiss();
                      FocusScope.of(context).unfocus();
                    },
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        child: Row(children: [
                          const Icon(Icons.location_on,
                              size: 14, color: AppColors.primaryText),
                          const SizedBox(width: 8),
                          Text(p, style: const TextStyle(fontSize: 13)),
                        ])),
                  ))
              .toList()),
    );
  }

  Widget _timeCard(String label, String time, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)
            ]),
        child: Row(children: [
          const Icon(Icons.access_time, color: AppColors.primaryText, size: 18),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: TextStyle(fontSize: 10, color: Colors.grey.shade500)),
            Text(time,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText)),
          ]),
          const Spacer(),
          Icon(Icons.chevron_right, color: Colors.grey.shade400, size: 18),
        ]),
      ),
    );
  }

  Widget _textField({
    required TextEditingController ctrl,
    required String hint,
    required IconData icon,
    TextInputType inputType = TextInputType.text,
    List<TextInputFormatter> formatters = const [],
    ValueChanged<String>? onChanged,
  }) {
    return Container(
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)
          ]),
      child: TextField(
        controller: ctrl,
        keyboardType: inputType,
        inputFormatters: formatters,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
          prefixIcon: Icon(icon, color: AppColors.primaryText, size: 20),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide:
                  const BorderSide(color: AppColors.primaryText, width: 1.5)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          filled: true,
          fillColor: Colors.white,
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => Text(t,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700));

  Widget _dayChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? AppColors.primary.withValues(alpha: 0.12) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppColors.primaryText : Colors.grey.shade300,
              width: selected ? 1.5 : 1,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: selected ? AppColors.primaryText : Colors.grey.shade700,
            ),
          ),
        ),
      ),
    );
  }

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.controller});
  final DriverScheduleController controller;

  String _emoji() {
    switch (controller.taxiType) {
      case 'marshrut':
        return '🚐';
      case 'intercity':
        return '🚌';
      default:
        return '🚕';
    }
  }

  String _label(BuildContext context) {
    switch (controller.taxiType) {
      case 'marshrut':
        return context.tr('role_type_marshrut');
      case 'intercity':
        return context.tr('intercity_taxi');
      default:
        return context.tr('role_type_local');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
      ),
      child: Row(children: [
        Text(_emoji(), style: const TextStyle(fontSize: 22)),
        const SizedBox(width: 10),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_label(context),
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryText)),
          Text('${controller.driverCar} · ${controller.driverPlate}',
              style:
                  TextStyle(fontSize: 11, color: Colors.grey.shade500)),
        ]),
      ]),
    );
  }
}

class _SeatsCard extends StatelessWidget {
  const _SeatsCard({required this.controller});
  final DriverScheduleController controller;

  static const _blue = AppColors.primary;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2))
          ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            context.trMsg('sched_seats_title',
                params: {'max': '${c.maxSeats}'}),
            style:
                const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 14),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          GestureDetector(
            onTap: () {
              if (c.seats > 1) c.setSeats(c.seats - 1);
            },
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.seats > 1
                    ? const Color(0xFFE3F2FD)
                    : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: c.seats > 1 ? AppColors.primaryText : Colors.grey.shade300),
              ),
              child: Icon(Icons.remove,
                  color: c.seats > 1 ? AppColors.primaryText : Colors.grey, size: 20),
            ),
          ),
          const SizedBox(width: 24),
          Column(children: [
            Text('${c.seats}',
                style: const TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText)),
            Text(context.tr('sched_seat_unit'),
                style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
          ]),
          const SizedBox(width: 24),
          GestureDetector(
            onTap: () {
              if (c.seats < c.maxSeats) c.setSeats(c.seats + 1);
            },
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.seats < c.maxSeats
                    ? const Color(0xFFE3F2FD)
                    : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color:
                        c.seats < c.maxSeats ? AppColors.primaryText : Colors.grey.shade300),
              ),
              child: Icon(Icons.add,
                  color: c.seats < c.maxSeats ? AppColors.primaryText : Colors.grey,
                  size: 20),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        SeatSelector(
          value: c.seats,
          maxSeats: c.maxSeats,
          color: _blue,
          onChanged: c.setSeats,
        ),
      ]),
    );
  }
}
