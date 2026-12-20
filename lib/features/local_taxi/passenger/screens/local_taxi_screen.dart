import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/l10n/l10n_extension.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/taxi_agreement_sheet.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/map_picker_result.dart';
import '../../../../models/saved_place.dart';
import '../../../../repositories/driver_repository.dart';
import '../../../../repositories/local_taxi_block_repository.dart';
import '../../../../repositories/user_repository.dart';
import '../../../../services/location_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../local_taxi_colors.dart';
import '../../../map_picker/screens/map_picker_screen.dart';
import '../../../driver_hub/open_driver_work.dart' show DriverPlusButton;
import '../../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../../assistant/guide/ava_guide.dart';
import '../controllers/local_taxi_controller.dart';
import '../../../driver_home/screens/driver_home_screen.dart';
import '../../../../shared/navigation/ensure_car_info_via_profile.dart';
import '../../../../shared/widgets/driver_application_feedback.dart';
import 'local_taxi_active_trip_screen.dart';
import 'searching_screen.dart';
import '../../../../services/user_audience.dart';

class LocalTaxiScreen extends StatelessWidget {
  const LocalTaxiScreen({super.key, this.startDriverOnOpen = false});

  /// «＋» менюсидан «Ҳайдовчи бўлиш»: экран очилиши билан ҳайдовчи оқими бошланади.
  final bool startDriverOnOpen;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) {
        final c = LocalTaxiController(
          locationService: ctx.read<LocationService>(),
        );
        c.init();
        return c;
      },
      child: _LocalTaxiView(startDriverOnOpen: startDriverOnOpen),
    );
  }
}

class _LocalTaxiView extends StatefulWidget {
  const _LocalTaxiView({required this.startDriverOnOpen});

  final bool startDriverOnOpen;

  @override
  State<_LocalTaxiView> createState() => _LocalTaxiViewState();
}

class _LocalTaxiViewState extends State<_LocalTaxiView> {
  static const _heroStart = LocalTaxiColors.accent;
  static const _heroEnd = LocalTaxiColors.primary;

  final TextEditingController _fromCtrl = TextEditingController();
  final TextEditingController _toCtrl = TextEditingController();
  final FocusNode _fromFocus = FocusNode();
  final FocusNode _toFocus = FocusNode();

  double? _pickupLat;
  double? _pickupLng;

  /// Pickup xaritadan / saqlangan joydan tanlangan (GPS emas).
  bool _pickupManual = false;
  double? _dropoffLat;
  double? _dropoffLng;

  bool _bootstrapped = false;
  bool _isSearching = false;
  bool _isSubmitting = false;
  LocalTaxiController? _controllerRef;

  @override
  void initState() {
    super.initState();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① манзил ② сақланган манзиллар ③ «Ҳайдовчи қидириш».
    if (!widget.startDriverOnOpen) avaGuideEnter(context, AvaGuideSections.localTaxi);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onGpsTap(auto: true);
      _tryResumeActiveTrip();
      if (widget.startDriverOnOpen) _onDriverTap();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bootstrapped) return;
    _bootstrapped = true;
    _controllerRef = context.read<LocalTaxiController>();
    _controllerRef!.addListener(_handleMessages);
  }

  void _handleMessages() {
    if (!mounted) return;
    final c = context.read<LocalTaxiController>();
    final info = c.infoMessage;
    final err = c.errorMessage;
    if (info != null) {
      _snack(context.trMsg(info));
      c.clearMessages();
    } else if (err != null) {
      _snack(context.trMsg(err));
      c.clearMessages();
    }
  }

  @override
  void dispose() {
    _controllerRef?.removeListener(_handleMessages);
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    super.dispose();
  }

  void _snack(String msg, [Color? backgroundColor]) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: backgroundColor,
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
  }

  // ─── Manzil maydonlari (MFY autocomplete yo'q — GPS / xarita) ─────

  /// [auto] — экран очилганда (тезлик аудити 2-тўлқин, эга 2026-12-15): янги GPS кутилаётганда яқиндаги
  /// охирги нуқта манзили дарров кўрсатилади (фақат матн; pickup — янги GPS). Фойдаланувчи орада ўзи
  /// танлаган/ёзган манзил устидан ёзилмайди. Тугма ([auto] = false) — ҳар доим янги ўлчов.
  Future<void> _onGpsTap({bool auto = false}) async {
    final ctrl = context.read<LocalTaxiController>();
    String? preview;
    final addr = await ctrl.getCurrentAddress(
      forceFresh: !auto,
      onPreview: auto
          ? (text) {
              if (!mounted || _pickupManual || _fromCtrl.text.trim().isNotEmpty) return;
              preview = text;
              setState(() => _fromCtrl.text = text);
            }
          : null,
    );
    if (!mounted) return;
    if (addr == null) {
      // Йўриқнома (эга 2026-12-20, G2): жойлашув аниқланмади — GPS ёқиш маслаҳати (бир марта).
      avaGuideTip(context, AvaGuideSections.localTaxi, AvaGuideTriggers.ltGps);
      return;
    }
    if (auto && (_pickupManual || (_fromCtrl.text.isNotEmpty && _fromCtrl.text != preview))) {
      return;
    }
    setState(() {
      _fromCtrl.text = addr;
      _pickupLat = ctrl.pickupLat;
      _pickupLng = ctrl.pickupLng;
      _pickupManual = false;
    });
  }

  Future<void> _pickOnMap({required bool isFrom}) async {
    final saved = context.read<LocalTaxiController>().savedPlaces;
    final result = await Navigator.push<MapPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => MapPickerScreen(
          title: context.tr('pick_location'),
          recentPlaces: saved,
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (result.lat.abs() < 1e-6 && result.lng.abs() < 1e-6) {
      _snack(context.tr('local_gps_required_for_search'));
      return;
    }
    // Йўриқнома (G2): харитадан танланди — «Сақланган манзиллар»га қўшиш маслаҳати (бир марта).
    avaGuideTip(context, AvaGuideSections.localTaxi, AvaGuideTriggers.ltMapPicked,
        actions: {AvaGuideActions.add: _onAddPlace});
    setState(() {
      if (isFrom) {
        _fromCtrl.text = result.label;
        _pickupLat = result.lat;
        _pickupLng = result.lng;
        _pickupManual = true;
        context.read<LocalTaxiController>().setPickupCoords(
              lat: result.lat,
              lng: result.lng,
            );
      } else {
        _toCtrl.text = result.label;
        _dropoffLat = result.lat;
        _dropoffLng = result.lng;
      }
    });
  }

  Future<QueryDocumentSnapshot<Map<String, dynamic>>?> _latestActiveLocalTrip() async {
    final prefs = await SharedPreferences.getInstance();
    final phone = prefs.getString('user_phone') ?? '';
    if (phone.isEmpty) return null;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('trips')
          .where('userPhone', isEqualTo: phone)
          .where('taxiType', isEqualTo: 'local')
          .where('status', whereIn: ['searching', 'accepted'])
          .get();
      if (snap.docs.isEmpty) return null;
      final docs = snap.docs.toList();
      docs.sort((a, b) {
        final ta = a.data()['createdAt'] as Timestamp?;
        final tb = b.data()['createdAt'] as Timestamp?;
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb.compareTo(ta);
      });
      return docs.first;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _hasActiveTripSearch() async =>
      (await _latestActiveLocalTrip()) != null;

  Future<void> _tryResumeActiveTrip() async {
    final prefs = await SharedPreferences.getInstance();
    final resumeId = prefs.getString('resume_local_trip_id') ?? '';
    if (resumeId.isNotEmpty) {
      await prefs.remove('resume_local_trip_id');
      try {
        final doc = await FirebaseFirestore.instance
            .collection('trips')
            .doc(resumeId)
            .get();
        if (doc.exists && mounted) {
          final data = doc.data() ?? {};
          final status = data['status'] as String? ?? '';
          if (status == 'accepted') {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => LocalTaxiActiveTripScreen(tripId: doc.id),
              ),
            );
            return;
          }
          if (status == 'searching') {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SearchingScreen(
                  from: (data['fromAddr'] ?? '') as String,
                  to: (data['toAddr'] ?? '') as String,
                  taxiType: 'local',
                  tripId: doc.id,
                ),
              ),
            );
            return;
          }
        }
      } catch (_) {}
    }

    final trip = await _latestActiveLocalTrip();
    if (trip == null || !mounted) return;
    final data = trip.data();
    final status = data['status'] as String? ?? '';
    if (status == 'accepted') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => LocalTaxiActiveTripScreen(tripId: trip.id),
        ),
      );
    } else if (status == 'searching') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SearchingScreen(
            from: (data['fromAddr'] ?? '') as String,
            to: (data['toAddr'] ?? '') as String,
            taxiType: 'local',
            tripId: trip.id,
          ),
        ),
      );
    }
  }

  Future<void> _onSearch() async {
    if (_isSearching) return;
    final taxi = context.read<LocalTaxiController>();
    setState(() => _isSearching = true);
    HapticFeedback.mediumImpact();
    try {
      if (_fromCtrl.text.trim().isEmpty) {
        _showGpsDialog();
        return;
      }
      // Manzil majburiy — narx server tomonidan oldindan qotiriladi.
      final dLat = _dropoffLat;
      final dLng = _dropoffLng;
      if (_toCtrl.text.trim().isEmpty ||
          dLat == null ||
          dLng == null ||
          (dLat.abs() < 1e-6 && dLng.abs() < 1e-6)) {
        _snack(context.tr('local_destination_required'));
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final phone = phoneDigits(prefs.getString('user_phone') ?? '');
      if (phone.length >= 9) {
        final until =
            await LocalTaxiBlockRepository().getBlockedUntil(phone);
        if (!mounted) return;
        if (until != null) {
          final mins =
              until.difference(DateTime.now()).inMinutes.clamp(1, 9999) + 1;
          _snack(context.trMsg('local_taxi_block_active|$mins'));
          return;
        }
      }
      try {
        // GPS majburiy (2026-07 siyosati), lekin xaritadan / saqlangan
        // joydan tanlangan pickup GPS bilan almashtirilmaydi. Янги GPS шу оқимда бир марта: очилишда
        // олинган (ёки ҳали келаётган) ўлчов қайта ишлатилади — тугма GPS'ни қайта кутмайди.
        final coords = await taxi.freshCoordsForFlow();
        if (!_pickupManual || _pickupLat == null || _pickupLng == null) {
          _pickupLat = coords.lat;
          _pickupLng = coords.lng;
        }
      } on LocationException catch (e) {
        if (!mounted) return;
        final key = switch (e.kind) {
          LocationErrorKind.permissionDenied => 'gps_permission_denied_msg',
          LocationErrorKind.serviceDisabled => 'gps_service_disabled_msg',
          LocationErrorKind.timeout => 'gps_timeout_msg',
          LocationErrorKind.lookupFailed => 'local_gps_required_for_search',
        };
        _snack(context.tr(key));
        return;
      }
      if (await _hasActiveTripSearch()) {
        if (!mounted) return;
        _snack(context.tr('local_trip_already_active'));
        return;
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SearchingScreen(
            from: _fromCtrl.text.trim(),
            to: _toCtrl.text.trim(),
            taxiType: 'local',
            pickupLat: _pickupLat,
            pickupLng: _pickupLng,
            dropoffLat: _dropoffLat,
            dropoffLng: _dropoffLng,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _showGpsDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(context.tr('location_detect_title')),
        content: Text(context.tr('location_detect_body')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('back_short'))),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              _onGpsTap().then((_) {
                if (_fromCtrl.text.isNotEmpty) _onSearch();
              });
            },
            icon: const Icon(Icons.gps_fixed),
            label: const Text('GPS'),
            style: ElevatedButton.styleFrom(
                backgroundColor: LocalTaxiColors.danger, foregroundColor: Colors.white),
          ),
        ],
      ),
    );
  }

  // ─── Saved places ─────────────────────────────────────────────────

  Future<void> _onAddPlace() async {
    final saved = context.read<LocalTaxiController>().savedPlaces;
    final picked = await Navigator.push<MapPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => MapPickerScreen(
          title: context.tr('new_location_title'),
          recentPlaces: saved,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.lat.abs() < 1e-6 && picked.lng.abs() < 1e-6) {
      _snack(context.tr('local_gps_required_for_search'));
      return;
    }
    final nameCtrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(context.tr('location_name_title')),
        content: TextField(
            controller: nameCtrl,
            autofocus: true,
            decoration: InputDecoration(
                hintText: context.tr('location_name_hint'),
                border: const OutlineInputBorder())),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('cancel'))),
          ElevatedButton(
            onPressed: () {
              final t = nameCtrl.text.trim();
              if (t.isEmpty) return;
              Navigator.pop(context, t);
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.buttonFill,
                foregroundColor: LocalTaxiColors.onPrimary),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    if (!mounted) return;
    await context.read<LocalTaxiController>().addSavedPlace(
          SavedPlace(
            name: name,
            address: picked.label,
            lat: picked.lat,
            lng: picked.lng,
          ),
        );
  }

  Future<void> _onDeletePlace(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(context.tr('delete_location_title').replaceAll('{name}', name)),
        content: Text(context.tr('delete_location_confirm')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('no'))),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: LocalTaxiColors.danger, foregroundColor: Colors.white),
            child: Text(context.tr('yes')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<LocalTaxiController>().removeSavedPlaceByName(name);
  }

  // ─── Ҳайдовчи режими (ИЧКИ панель) ─────────────────────────────────
  //
  // Маҳаллий такси ҳайдовчи режими шу илованинг ўзида юритилади (ташқи
  // `master_taxi_driver` иловаси кераксиз):
  //
  //   1. Профил тўлдирилганлигини текширамиз (`user_phone` 9+ рақам).
  //   2. Авто маълумотларини профилдан оламиз (модель / ранг / рақам).
  //   3. Ҳайдовчи тасдиқланмаган бўлса — ариза юборамиз / авто-тасдиқ.
  //   4. Тасдиқлангандан сўнг ички `DriverHomeScreen`'ни очамиз
  //      (веб — қўлланмайди, фақат мобил).
  Future<void> _onDriverTap() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    HapticFeedback.mediumImpact();
    try {
    final prefs = await SharedPreferences.getInstance();
    final phone = prefs.getString('user_phone') ?? '';
    final uid = phoneDigits(phone);

    if (!mounted) return;
    if (uid.length < 9) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: LocalTaxiColors.warning,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: Text(context.tr('fill_phone_in_profile')),
      ));
      return;
    }

    if (uid.length < 9) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: LocalTaxiColors.warning,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: Text(context.tr('fill_phone_in_profile')),
      ));
      return;
    }

    if (!await ensureCarInfoViaProfile(context)) return;
    if (!mounted) return;

    final carUid = canonicalPhoneId(uid);
    final carFromProfile = await UserRepository().getCarInfo(carUid);
    if (carFromProfile == null || !mounted) return;
    final carModel = carFromProfile['carModel'] ?? '';
    final carColor = carFromProfile['carColor'] ?? '';
    final carPlate = carFromProfile['carPlate'] ?? '';
    await prefs.setString('car_model', carModel);
    await prefs.setString('car_color', carColor);
    await prefs.setString('car_plate', carPlate);
    final carSeats = int.tryParse(carFromProfile['carSeats'] ?? '') ?? 0;
    if (carSeats > 0) await prefs.setInt('car_seats', carSeats);

    if (!mounted) return;
    final driverRepo = context.read<DriverRepository>();
    final approved = await driverRepo.isApprovedForTaxi(
      uid: uid,
      taxiType: 'local',
    );
    if (!mounted) return;

    if (!UserAudience.taxiDriverFrom(prefs)) {
      final name = prefs.getString('user_name') ?? '';
      final car = '$carModel${carColor.isEmpty ? '' : ' · $carColor'}';
      try {
        if (!mounted) return;
        if (!approved) {
          // D-TAXI-1 / D-TAXI-24.1: darhol `starter` — kelishuvsiz.
          final capOk = await ensureTaxiCapability(
            context,
            requestCapability: driverRepo.requestTaxiCapability,
            primaryColor: LocalTaxiColors.primary,
          );
          if (!capOk || !mounted) return;
          final submitResult = await driverRepo.submitDriverApplication(
            uid: uid,
            name: name,
            phone: phone,
            car: car,
            plate: carPlate,
            taxiType: 'local',
          );
          if (!mounted) return;
          if (submitResult.autoApproved) {
            await UserAudience.saveTaxiDriver(true);
            if (!mounted) return;
            // Эга, 2026-10-31: биринчи марта — табрик (конфетти); кейинги марталар — snack.
            if (await showDriverApprovedCelebrationOnce(context, phone: phone, taxiType: 'local')) return;
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              backgroundColor: LocalTaxiColors.primary,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              content: Text(
                context.tr('driver_mode_activated'),
                style: const TextStyle(color: AppColors.onPrimary),
              ),
            ));
          } else {
            await showDriverApplicationPendingFeedback(
              context,
              result: submitResult,
              snackColor: LocalTaxiColors.warning,
            );
          }
          return;
        }

        await UserAudience.saveTaxiDriver(true);
        await driverRepo.approveDriverAutomatically(
          uid: uid,
          name: name,
          phone: phone,
          car: car,
          plate: carPlate,
          taxiType: 'local',
        );
        if (!mounted) return;
        if (await showDriverApprovedCelebrationOnce(context, phone: phone, taxiType: 'local')) return;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          backgroundColor: LocalTaxiColors.primary,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          content: Text(
            context.tr('driver_mode_activated'),
            style: const TextStyle(color: AppColors.onPrimary),
          ),
        ));
      } catch (e) {
        rethrow;
      }
    }

    // ─── Ҳайдовчи панели (ИЧКИ) ─────────────────────────────────────
    // Веб GPS/реал-вақтни тўлиқ қўлламайди — фақат мобилда.
    if (kIsWeb) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: LocalTaxiColors.primary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: Text(
          context.tr('driver_mobile_only'),
          style: const TextStyle(color: AppColors.onPrimary)),
      ));
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DriverHomeScreen()),
    );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().contains('invalid_phone_format')
          ? context.tr('invalid_phone_format')
          : context.tr('driver_mode_error');
      _snack(msg, Colors.red);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  // ─── Build ────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final c = context.watch<LocalTaxiController>();
    if (c.savedPlaces.isNotEmpty) avaGuideTip(context, AvaGuideSections.localTaxi, AvaGuideTriggers.ltSaved);

    return AvaBubbleScope(module: AvaBubbleModules.localTaxi, child: Scaffold(
      backgroundColor: LocalTaxiColors.bg,
      appBar: AppBar(
        title: Text(loc.translate('local_taxi')),
        backgroundColor: AppColors.appBar,
        foregroundColor: LocalTaxiColors.onPrimary,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        // Қизил «+» = «Ҳайдовчи бўлиш» («＋» менюсидаги ўша оқим; батч 153 5-банд).
        actions: const [DriverPlusButton()],
      ),
      body: Column(
        children: [
          AvaGuideSpot(id: AvaGuideSpots.ltHero, child: _HeroCard(
            fromCtrl: _fromCtrl,
            toCtrl: _toCtrl,
            fromFocus: _fromFocus,
            toFocus: _toFocus,
            fromHint: loc.translate('from'),
            toHint: loc.translate('to'),
            mapTooltip: loc.translate('pick_on_map'),
            isGpsLoading: c.isGpsLoading,
            fromSuggestions: const [],
            toSuggestions: const [],
            onFromChanged: (_) {},
            onToChanged: (_) {},
            onGpsTap: _onGpsTap,
            onMapFromTap: () => _pickOnMap(isFrom: true),
            onMapTap: () => _pickOnMap(isFrom: false),
            onSwap: () {
              final tmp = _fromCtrl.text;
              _fromCtrl.text = _toCtrl.text;
              _toCtrl.text = tmp;
              setState(() {
                final tLat = _pickupLat;
                final tLng = _pickupLng;
                _pickupLat = _dropoffLat;
                _pickupLng = _dropoffLng;
                _dropoffLat = tLat;
                _dropoffLng = tLng;
                _pickupManual = _pickupLat != null;
              });
            },
            onPickFromSug: (_) {},
            onPickToSug: (_) {},
          )),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AvaGuideSpot(id: AvaGuideSpots.ltSaved, child: _SavedPlacesSection(
                      places: c.savedPlaces,
                      addLabel: loc.translate('add'),
                      sectionLabel: loc.translate('saved_places'),
                      onAdd: _onAddPlace,
                      onPick: (p) {
                        setState(() {
                          _fromCtrl.text =
                              p.address.isNotEmpty ? p.address : p.name;
                          if (p.hasCoordinates) {
                            _pickupLat = p.lat;
                            _pickupLng = p.lng;
                            _pickupManual = true;
                            context
                                .read<LocalTaxiController>()
                                .setPickupCoords(lat: p.lat!, lng: p.lng!);
                          }
                        });
                      },
                      onLongPress: _onDeletePlace,
                    )),
                    const SizedBox(height: 24),
                    AvaGuideSpot(id: AvaGuideSpots.ltSearch, radius: 14, child: SizedBox(
                      height: 54,
                      width: double.infinity,
                      child: Material(
                        color: Colors.transparent,
                        child: Ink(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                                colors: [_heroStart, _heroEnd]),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                  color: _heroStart.withValues(alpha: 0.4),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4))
                            ],
                          ),
                          child: Opacity(
                            opacity: _isSearching ? 0.7 : 1,
                            child: InkWell(
                              onTap: _isSearching ? null : _onSearch,
                              borderRadius: BorderRadius.circular(14),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (_isSearching)
                                    const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.4,
                                          color: LocalTaxiColors.onPrimary),
                                    )
                                  else
                                    const Icon(Icons.search,
                                        size: 22, color: LocalTaxiColors.onPrimary),
                                  const SizedBox(width: 8),
                                  Text(
                                      _isSearching
                                          ? context.tr('searching')
                                          : loc.translate('search_driver'),
                                      style: const TextStyle(
                                          fontSize: AppText.bodyLarge,
                                          fontWeight: FontWeight.bold,
                                          color: LocalTaxiColors.onPrimary)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    )),
                  ]),
            ),
          ),
        ],
      ),
    ));
  }
}

// ─────────────────────────────────────────────────────────────────────
// Helpers / inline widgets
// ─────────────────────────────────────────────────────────────────────

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.fromCtrl,
    required this.toCtrl,
    required this.fromFocus,
    required this.toFocus,
    required this.fromHint,
    required this.toHint,
    required this.mapTooltip,
    required this.isGpsLoading,
    required this.fromSuggestions,
    required this.toSuggestions,
    required this.onFromChanged,
    required this.onToChanged,
    required this.onGpsTap,
    required this.onMapFromTap,
    required this.onMapTap,
    required this.onSwap,
    required this.onPickFromSug,
    required this.onPickToSug,
  });

  final TextEditingController fromCtrl;
  final TextEditingController toCtrl;
  final FocusNode fromFocus;
  final FocusNode toFocus;
  final String fromHint;
  final String toHint;
  final String mapTooltip;
  final bool isGpsLoading;
  final List<String> fromSuggestions;
  final List<String> toSuggestions;
  final ValueChanged<String> onFromChanged;
  final ValueChanged<String> onToChanged;
  final VoidCallback onGpsTap;
  final VoidCallback onMapFromTap;
  final VoidCallback onMapTap;
  final VoidCallback onSwap;
  final ValueChanged<String> onPickFromSug;
  final ValueChanged<String> onPickToSug;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [
            LocalTaxiColors.accent,
            LocalTaxiColors.primaryMid,
            LocalTaxiColors.primary,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(children: [
        _addressField(
          ctrl: fromCtrl,
          focus: fromFocus,
          hint: fromHint,
          icon: Icons.circle,
          iconColor: LocalTaxiColors.fromDot,
          onChange: onFromChanged,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isGpsLoading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      color: LocalTaxiColors.onPrimary, strokeWidth: 2),
                )
              else ...[
                IconButton(
                  icon: const Icon(Icons.gps_fixed,
                      color: LocalTaxiColors.onPrimary, size: 20),
                  onPressed: onGpsTap,
                  tooltip: 'GPS',
                ),
                IconButton(
                  icon: Icon(Icons.map_outlined,
                      color: LocalTaxiColors.onPrimary.withValues(alpha: 0.75),
                      size: 20),
                  onPressed: onMapFromTap,
                  tooltip: mapTooltip,
                ),
              ],
            ],
          ),
        ),
        if (fromSuggestions.isNotEmpty)
          _suggestList(fromSuggestions, onPickFromSug),
        const SizedBox(height: 8),
        Row(children: [
          const SizedBox(width: 12),
          Container(
              width: 2,
              height: 12,
              color: LocalTaxiColors.onPrimary.withValues(alpha: 0.25)),
          const Spacer(),
          GestureDetector(
            onTap: onSwap,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                  color: LocalTaxiColors.onPrimary.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.swap_vert,
                  color: LocalTaxiColors.onPrimary, size: 18),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        _addressField(
          ctrl: toCtrl,
          focus: toFocus,
          hint: toHint,
          icon: Icons.location_on,
          iconColor: LocalTaxiColors.toDot,
          onChange: onToChanged,
          trailing: IconButton(
            icon: Icon(Icons.map_outlined,
                color: LocalTaxiColors.onPrimary.withValues(alpha: 0.75),
                size: 20),
            onPressed: onMapTap,
            tooltip: mapTooltip,
          ),
        ),
        if (toSuggestions.isNotEmpty) _suggestList(toSuggestions, onPickToSug),
      ]),
    );
  }

  Widget _addressField({
    required TextEditingController ctrl,
    required FocusNode focus,
    required String hint,
    required IconData icon,
    required Color iconColor,
    required ValueChanged<String> onChange,
    required Widget trailing,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: LocalTaxiColors.onPrimary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: LocalTaxiColors.onPrimary.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const SizedBox(width: 12),
        Icon(icon, size: 10, color: iconColor),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: ctrl,
            focusNode: focus,
            onChanged: onChange,
            cursorColor: LocalTaxiColors.onPrimary,
            style: const TextStyle(
                fontSize: AppText.bodyLarge,
                color: LocalTaxiColors.onPrimary,
                fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                  color: LocalTaxiColors.onPrimary.withValues(alpha: 0.5),
                  fontSize: AppText.bodyMedium),
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        trailing,
      ]),
    );
  }

  Widget _suggestList(List<String> list, ValueChanged<String> onPick) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 160),
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 8)
        ],
      ),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: list.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) => ListTile(
          dense: true,
          leading: const Icon(Icons.location_on, size: 16, color: Colors.grey),
          title: Text(list[i],
              style: const TextStyle(fontSize: AppText.bodyMedium)),
          onTap: () => onPick(list[i]),
        ),
      ),
    );
  }
}

class _SavedPlacesSection extends StatelessWidget {
  const _SavedPlacesSection({
    required this.places,
    required this.sectionLabel,
    required this.addLabel,
    required this.onAdd,
    required this.onPick,
    required this.onLongPress,
  });

  final List<SavedPlace> places;
  final String sectionLabel;
  final String addLabel;
  final VoidCallback onAdd;
  final ValueChanged<SavedPlace> onPick;
  final ValueChanged<String> onLongPress;

  static const _green = LocalTaxiColors.primary;

  IconData _iconFor(String name) {
    final l = name.toLowerCase();
    if (l.contains('уй')) return Icons.home;
    if (l.contains('иш')) return Icons.work;
    if (l.contains('дўкон') || l.contains('бозор')) return Icons.store;
    if (l.contains('мактаб')) return Icons.school;
    if (l.contains('касалхона') || l.contains('шифо')) {
      return Icons.local_hospital;
    }
    return Icons.place;
  }

  Color _colorFor(String name) {
    final l = name.toLowerCase();
    if (l.contains('уй')) return Colors.blue;
    if (l.contains('иш')) return Colors.orange;
    if (l.contains('дўкон') || l.contains('бозор')) return Colors.purple;
    if (l.contains('мактаб')) return Colors.red;
    if (l.contains('касалхона')) return AvaLight.ok;
    return Colors.grey.shade600;
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Icon(Icons.bookmark, size: 14, color: Colors.grey),
        const SizedBox(width: 4),
        Text(sectionLabel,
            style: TextStyle(
                fontSize: AppText.bodySmall,
                color: Colors.grey.shade600,
                fontWeight: FontWeight.w500)),
        const Spacer(),
        GestureDetector(
          onTap: onAdd,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _green.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: _green.withValues(alpha: 0.3)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.add, size: 12, color: AppColors.primaryText),
              const SizedBox(width: 2),
              Text(addLabel,
                  style: const TextStyle(
                      fontSize: AppText.labelSmall,
                      color: AppColors.primaryText,
                      fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      if (places.isEmpty)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(children: [
            Icon(Icons.info_outline, size: 16, color: Colors.grey.shade400),
            const SizedBox(width: 8),
            Text(sectionLabel,
                style: TextStyle(
                    fontSize: AppText.bodySmall, color: Colors.grey.shade500)),
          ]),
        )
      else
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: places
              .map((p) => GestureDetector(
                    onTap: () => onPick(p),
                    onLongPress: () => onLongPress(p.name),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.shade200),
                        boxShadow: [
                          BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 4)
                        ],
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_iconFor(p.name),
                            size: 13, color: _colorFor(p.name)),
                        const SizedBox(width: 4),
                        Text(p.name,
                            style: const TextStyle(
                                fontSize: AppText.labelSmall,
                                fontWeight: FontWeight.w600)),
                      ]),
                    ),
                  ))
              .toList(),
        ),
    ]);
  }
}
