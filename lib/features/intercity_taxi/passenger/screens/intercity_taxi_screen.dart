import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/service_config_holder.dart';
import '../../../../core/l10n/l10n_extension.dart';
import '../../../../core/l10n/language_picker_sheet.dart';
import '../../../../core/l10n/locale_notifier.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/phone_launcher.dart';
import '../../../../models/intercity_ride.dart';
import '../../../../repositories/intercity_bookings_repository.dart';
import '../../../../repositories/intercity_rides_repository.dart';
import '../../../../utils/intercity_places.dart';
import '../../../../utils/locale_utils.dart';
import '../controllers/intercity_taxi_controller.dart';
import '../../intercity_tap_target.dart';
import '../controllers/me_and_passengers_controller.dart';
import '../intercity_colors.dart';
import '../services/intercity_place_history.dart';
import '../widgets/intercity_no_rides_view.dart';
import '../widgets/intercity_place_field.dart';
import '../widgets/intercity_ride_card.dart';
import '../widgets/intercity_pickup_sheet.dart';
import '../widgets/intercity_settlement_watcher.dart';
import '../widgets/me_and_passengers_panel.dart';
import '../../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope, AvaBubbleModules;
import '../../../assistant/guide/ava_guide.dart';
import '../../../driver_hub/open_driver_work.dart' show DriverPlusButton;

class IntercityTaxiScreen extends StatelessWidget {
  final String? autoFrom;
  final String? autoTo;
  final String? openPickupForBookingId;

  const IntercityTaxiScreen({
    super.key,
    this.autoFrom,
    this.autoTo,
    this.openPickupForBookingId,
  });

  @override
  Widget build(BuildContext context) {
    return AvaBubbleScope(module: AvaBubbleModules.taxi, child: MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (ctx) => IntercityTaxiController(
            ridesRepo: ctx.read<IntercityRidesRepository>(),
            bookingsRepo: ctx.read<IntercityBookingsRepository>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => MeAndPassengersController(
            repo: IntercityBookingsRepository(),
            userPhone: '',
          ),
        ),
      ],
      child: _IntercityTaxiView(
        autoFrom: autoFrom,
        autoTo: autoTo,
        openPickupForBookingId: openPickupForBookingId,
      ),
    ));
  }
}

class _IntercityTaxiView extends StatefulWidget {
  const _IntercityTaxiView({
    this.autoFrom,
    this.autoTo,
    this.openPickupForBookingId,
  });

  final String? autoFrom;
  final String? autoTo;
  final String? openPickupForBookingId;

  @override
  State<_IntercityTaxiView> createState() => _IntercityTaxiViewState();
}

class _IntercityTaxiViewState extends State<_IntercityTaxiView> {
  final _fromCtrl = TextEditingController();
  final _toCtrl = TextEditingController();
  final _fromFocus = FocusNode();
  final _toFocus = FocusNode();

  bool _bootstrapped = false;
  IntercityTaxiController? _controllerRef;
  MeAndPassengersController? _panelRef;
  bool _pickupPromptHandled = false;

  Timer? _debounce;
  bool _showFromSug = false;
  bool _showToSug = false;
  List<String> _fromSuggestions = const [];
  List<String> _toSuggestions = const [];
  List<String> _fromRecent = const [];
  List<String> _toRecent = const [];
  String? _lastRouteFrom;
  String? _lastRouteTo;

  void _bindControllers() {
    final c = context.read<IntercityTaxiController>();
    context.read<MeAndPassengersController>().attachPassengerReset(c.resetPassengers);

    if (_controllerRef != c) {
      _controllerRef?.removeListener(_applyControllerToTextFields);
      _controllerRef?.removeListener(_handleError);
      _controllerRef = c;
      _controllerRef!.addListener(_applyControllerToTextFields);
      _controllerRef!.addListener(_handleError);
    }
  }

  Locale get _currentLocale => Localizations.localeOf(context);

  @override
  void initState() {
    super.initState();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① йўналиш ② кун ③ «Рейсларни қидириш».
    avaGuideEnter(context, AvaGuideSections.intercity);
    _fromCtrl.addListener(_syncFromController);
    _toCtrl.addListener(_syncToController);
    _fromFocus.addListener(_onFromFocusChanged);
    _toFocus.addListener(_onToFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final panelCtrl = context.read<MeAndPassengersController>();
      _panelRef = panelCtrl;
      panelCtrl.addListener(_onPanelUpdate);
      await panelCtrl.loadIfActive();
      if (!mounted) return;
      _schedulePickupPrompt(panelCtrl);
      if (!panelCtrl.hasActiveBooking) {
        await _loadLastSearch();
        await _loadPlaceHistory();
        if (!mounted) return;
        // Oxirgi qidiruv bo'lmasa "Qaerdan?" ni foydalanuvchining uy hududi
        // bilan to'ldiramiz (telefonda allaqachon saqlangan; yangi ruxsat yo'q).
        if (widget.autoFrom == null) _prefillFromHomeRegion();
      }
      if (widget.autoFrom != null && widget.autoTo != null) {
        await _autoSearch(
          widget.autoFrom!,
          widget.autoTo!,
        );
      }
    });
  }

  void _schedulePickupPrompt(MeAndPassengersController panelCtrl) {
    final bookingId = widget.openPickupForBookingId?.trim();
    if (bookingId == null || bookingId.isEmpty) return;
    panelCtrl.requestPickupPrompt(bookingId);
    _onPanelUpdate();
  }

  void _onPanelUpdate() {
    if (!mounted || _pickupPromptHandled) return;
    final panelCtrl = _panelRef;
    if (panelCtrl == null || !panelCtrl.shouldOpenPickupSheet) return;
    _pickupPromptHandled = true;
    panelCtrl.consumePickupPrompt();
    final booking = panelCtrl.myBooking;
    if (booking == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      IntercityPickupSheet.show(context, booking: booking);
    });
  }

  Future<void> _autoSearch(String from, String to) async {
    if (!mounted) return;
    final c = context.read<IntercityTaxiController>();

    _fromCtrl.text = IntercityPlaces.displayForLocale(from, _currentLocale);
    _toCtrl.text = IntercityPlaces.displayForLocale(to, _currentLocale);
    c.selectFrom(from);
    c.selectTo(to);

    await _saveLastSearch(from, to);
    await IntercityPlaceHistory.addFrom(from);
    await IntercityPlaceHistory.addTo(to);

    if (!mounted) return;
    context.read<MeAndPassengersController>().collapseForSearch();
    await c.search();
  }

  Future<void> _saveLastSearch(String from, String to) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_intercity_from', from);
    await prefs.setString('last_intercity_to', to);
    if (!mounted) return;
    setState(() {
      _lastRouteFrom = from;
      _lastRouteTo = to;
    });
  }

  Future<void> _loadLastSearch() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final from = prefs.getString('last_intercity_from') ?? '';
    final to = prefs.getString('last_intercity_to') ?? '';
    setState(() {
      _lastRouteFrom = from.isNotEmpty ? from : null;
      _lastRouteTo = to.isNotEmpty ? to : null;
    });
    if (from.isNotEmpty) {
      _fromCtrl.text = IntercityPlaces.displayForLocale(from, _currentLocale);
      context.read<IntercityTaxiController>().selectFrom(from);
    }
    if (to.isNotEmpty) {
      _toCtrl.text = IntercityPlaces.displayForLocale(to, _currentLocale);
      context.read<IntercityTaxiController>().selectTo(to);
    }
  }

  /// "Qaerdan?" bo'sh bo'lsa va uy hududi (viloyat/tuman) ma'lum bo'lsa —
  /// shu hududga mos aniq joy bilan to'ldiradi. Aniq moslik bo'lmasa hech narsa.
  void _prefillFromHomeRegion() {
    if (!mounted || _fromCtrl.text.trim().isNotEmpty) return;
    final canonical = IntercityPlaces.canonicalFromRegionDistrict(
      regionLabel: ServiceConfigHolder.regionLabel,
      districtLabel: ServiceConfigHolder.districtLabel,
    );
    if (canonical.isEmpty) return;
    _fromCtrl.text = IntercityPlaces.displayForLocale(canonical, _currentLocale);
    context.read<IntercityTaxiController>().selectFrom(canonical);
  }

  Future<void> _loadPlaceHistory() async {
    final from = await IntercityPlaceHistory.loadFrom();
    final to = await IntercityPlaceHistory.loadTo();
    if (!mounted) return;
    setState(() {
      _fromRecent = from;
      _toRecent = to;
    });
  }

  void _hideAllSuggestions() {
    setState(() {
      _showFromSug = false;
      _showToSug = false;
      _fromSuggestions = const [];
      _toSuggestions = const [];
    });
  }

  void _onFromFocusChanged() {
    if (!mounted) return;
    if (_fromFocus.hasFocus) {
      setState(() {
        _showToSug = false;
        _showFromSug = true;
        _fromSuggestions = IntercityPlaces.mergedSuggestions(
          query: _fromCtrl.text,
          locale: _currentLocale,
          recentCanonical: _fromRecent,
        );
      });
    } else {
      setState(() => _showFromSug = false);
    }
  }

  void _onToFocusChanged() {
    if (!mounted) return;
    if (_toFocus.hasFocus) {
      setState(() {
        _showFromSug = false;
        _showToSug = true;
        _toSuggestions = IntercityPlaces.mergedSuggestions(
          query: _toCtrl.text,
          locale: _currentLocale,
          recentCanonical: _toRecent,
        );
      });
    } else {
      setState(() => _showToSug = false);
    }
  }

  void _onFromQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _fromSuggestions = IntercityPlaces.mergedSuggestions(
          query: _fromCtrl.text,
          locale: _currentLocale,
          recentCanonical: _fromRecent,
        );
        _showFromSug = true;
      });
    });
  }

  void _onToQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _toSuggestions = IntercityPlaces.mergedSuggestions(
          query: _toCtrl.text,
          locale: _currentLocale,
          recentCanonical: _toRecent,
        );
        _showToSug = true;
      });
    });
  }

  Future<void> _applyFromSelection(
    String displayLabel, {
    bool saveHistory = true,
  }) async {
    final canonical = IntercityPlaces.normalizeLocation(displayLabel);
    if (!mounted) return;
    final c = context.read<IntercityTaxiController>();
    _fromCtrl.text = IntercityPlaces.displayForLocale(canonical, _currentLocale);
    c.selectFrom(canonical);
    if (saveHistory) {
      await IntercityPlaceHistory.addFrom(canonical);
      _fromRecent = await IntercityPlaceHistory.loadFrom();
    }
    setState(() {
      _showFromSug = false;
      _fromSuggestions = const [];
    });
    _fromFocus.unfocus();
  }

  Future<void> _applyToSelection(
    String displayLabel, {
    bool saveHistory = true,
  }) async {
    final canonical = IntercityPlaces.normalizeLocation(displayLabel);
    if (!mounted) return;
    final c = context.read<IntercityTaxiController>();
    _toCtrl.text = IntercityPlaces.displayForLocale(canonical, _currentLocale);
    c.selectTo(canonical);
    if (saveHistory) {
      await IntercityPlaceHistory.addTo(canonical);
      _toRecent = await IntercityPlaceHistory.loadTo();
    }
    setState(() {
      _showToSug = false;
      _toSuggestions = const [];
    });
    _toFocus.unfocus();
  }

  Future<void> _applyLastRouteChip() async {
    final from = _lastRouteFrom;
    final to = _lastRouteTo;
    if (from == null || to == null) return;
    await _applyFromSelection(
      IntercityPlaces.displayForLocale(from, _currentLocale),
      saveHistory: false,
    );
    if (!mounted) return;
    await _applyToSelection(
      IntercityPlaces.displayForLocale(to, _currentLocale),
      saveHistory: false,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindControllers();
    if (_bootstrapped) return;
    _bootstrapped = true;
  }

  bool _commitRouteFromFields(IntercityTaxiController c) {
    return c.commitRouteFromText(
      fromText: _fromCtrl.text,
      toText: _toCtrl.text,
    );
  }

  /// Controllerda swap/select bo'lganda matn maydonlarini sync qilish.
  void _applyControllerToTextFields() {
    if (!mounted) return;
    final c = _controllerRef!;
    final locale = Localizations.localeOf(context);

    if (c.selectedFromLocation != null) {
      final fromDisp =
          IntercityPlaces.displayForLocale(c.selectedFromLocation!, locale);
      if (_fromCtrl.text != fromDisp) {
        _fromCtrl.text = fromDisp;
      }
    }
    if (c.selectedToLocation != null) {
      final toDisp =
          IntercityPlaces.displayForLocale(c.selectedToLocation!, locale);
      if (_toCtrl.text != toDisp) {
        _toCtrl.text = toDisp;
      }
    }
  }

  void _syncFromController() {
    if (!mounted) return;
    if (_fromCtrl.text.trim().isEmpty) {
      context.read<IntercityTaxiController>().selectFrom('');
    }
  }

  void _syncToController() {
    if (!mounted) return;
    if (_toCtrl.text.trim().isEmpty) {
      context.read<IntercityTaxiController>().selectTo('');
    }
  }

  void _handleError() {
    if (!mounted) return;
    // Faqat haqiqiy xatolar snackbar bilan. "Reys topilmadi" xato emas —
    // u natijalar sahifasidagi bo'sh holatda (takror xabar yo'q).
    final err = _controllerRef!.errorMessage;
    if (err == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.warning_amber, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.trMsg(err),
            style: const TextStyle(color: Colors.white),
          ),
        ),
      ]),
      backgroundColor: IntercityColors.danger,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
    _controllerRef!.clearError();
  }

  Future<bool> _ensureLanguageSelected() async {
    if (await LocaleUtils.hasManualLocale()) return true;
    if (!mounted) return false;

    final chosen = await showLanguagePickerSheet(
      context,
      includeFollowDevice: false,
    );
    if (chosen == null || !mounted) return false;
    final loc = chosen.locale;
    if (loc == null) return false;
    await context.read<LocaleNotifier>().setLocale(loc);
    return true;
  }

  Future<void> _onSearchTap() async {
    if (!await _ensureLanguageSelected()) return;
    if (!mounted) return;
    final c = context.read<IntercityTaxiController>();
    if (c.isLoading || c.isSearching) return;
    _commitRouteFromFields(c);
    final from = c.selectedFromLocation ?? '';
    final to = c.selectedToLocation ?? '';
    if (from.isNotEmpty && to.isNotEmpty) {
      await _saveLastSearch(from, to);
      await IntercityPlaceHistory.addFrom(from);
      await IntercityPlaceHistory.addTo(to);
      if (mounted) {
        final recentFrom = await IntercityPlaceHistory.loadFrom();
        final recentTo = await IntercityPlaceHistory.loadTo();
        if (!mounted) return;
        setState(() {
          _fromRecent = recentFrom;
          _toRecent = recentTo;
        });
      }
    }
    _hideAllSuggestions();
    if (!mounted) return;
    context.read<MeAndPassengersController>().collapseForSearch();
    await c.search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _panelRef?.removeListener(_onPanelUpdate);
    _controllerRef?.removeListener(_applyControllerToTextFields);
    _controllerRef?.removeListener(_handleError);
    _fromCtrl.removeListener(_syncFromController);
    _toCtrl.removeListener(_syncToController);
    _fromFocus.removeListener(_onFromFocusChanged);
    _toFocus.removeListener(_onToFocusChanged);
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    super.dispose();
  }

  void _callDriver(String phone) {
    callPhone(phone);
  }

  double _panelBottomPadding(
    BuildContext context,
    MeAndPassengersController panelCtrl, {
    double whenHidden = 24,
  }) {
    if (!panelCtrl.isPanelVisible) return whenHidden;
    return MediaQuery.of(context).size.height * panelCtrl.sheetExtent + 12;
  }

  void _bookRide(IntercityRide ride) {
    final taxiCtrl = context.read<IntercityTaxiController>();
    taxiCtrl.resetPassengersForRide(ride.availableSeats);
    context.read<MeAndPassengersController>().showPassengerPick(ride);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<IntercityTaxiController>();
    final today = DateTime.now();
    final tomorrow = today.add(const Duration(days: 1));

    // Натижалар кўринганда тизим «орқага» тугмаси модулдан чиқармасин —
    // экран ичидаги «орқага» каби қидирув шаклига қайтарсин.
    return PopScope(
      canPop: !c.hasSearched,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) c.resetSearch();
      },
      child: Scaffold(
        backgroundColor: IntercityColors.bg,
        appBar: c.hasSearched
            ? null
            : AppBar(
                backgroundColor: AppColors.appBar,
                foregroundColor: IntercityColors.onPrimary,
                elevation: 0,
                leading: IconButton(
                  tooltip: context.tr('back'),
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.pop(context),
                ),
                title: Text(context.tr('intercity_taxi'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                // Қизил «+» = «Ҳайдовчи бўлиш» («＋» менюсидаги ўша оқим; батч 153 5-банд).
                actions: const [DriverPlusButton()],
              ),
        body: Stack(
          children: [
            c.hasSearched
                ? _buildResultsView(c)
                : _buildSearchForm(c, today, tomorrow),
            const Positioned.fill(
              child: MeAndPassengersPanel(),
            ),
            Consumer<MeAndPassengersController>(
              builder: (_, panel, __) {
                final id = panel.myBooking?.id ?? '';
                if (id.isEmpty) return const SizedBox.shrink();
                return IntercitySettlementWatcher(bookingId: id);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultsView(IntercityTaxiController c) {
    final panelCtrl = context.watch<MeAndPassengersController>();
    return Column(
      children: [
        Container(
          color: IntercityColors.primary,
          padding: EdgeInsets.only(
            top: MediaQuery.of(context).padding.top + 8,
            bottom: 12,
            left: 16,
            right: 16,
          ),
          child: Row(
            children: [
              IntercityTapTarget(
                label: context.tr('back'),
                onTap: c.resetSearch,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: IntercityColors.onPrimary.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.arrow_back,
                      color: IntercityColors.onPrimary, size: 22),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Ikki qator: "Хоразм • Гурлан → Тошкент..." kesilib ikkala
                    // uchi o'qilmay qolmasin; UI tilida ko'rsatiladi.
                    Text(
                      '${IntercityPlaces.displayForLocale(c.selectedFromLocation ?? '', _currentLocale)}'
                      ' → '
                      '${IntercityPlaces.displayForLocale(c.selectedToLocation ?? '', _currentLocale)}',
                      style: const TextStyle(
                        color: IntercityColors.onPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      c.isSearching
                          ? context.tr('searching')
                          : '${c.rides.length} ${context.tr('rides_found')}',
                      style: TextStyle(
                        color: IntercityColors.onPrimary.withValues(alpha: 0.85),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: c.isSearching
              ? const Center(
                  child: CircularProgressIndicator(
                    color: AppColors.primaryText,
                  ),
                )
              : _guideResults(c) ?? (c.rides.isEmpty
                  ? IntercityNoRidesView(
                      reasonKey: c.emptyStateKey,
                      isToday: c.isToday,
                      canSearchNextDay:
                          c.dayOffset < IntercityTaxiController.maxDayOffset,
                      onSearchNextDay: () {
                        c.setDayOffset(c.dayOffset + 1);
                        c.search();
                      },
                      onSearchAgain: c.search,
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(
                        14,
                        12,
                        14,
                        _panelBottomPadding(context, panelCtrl),
                      ),
                      itemCount: c.rides.length,
                      itemBuilder: (_, i) => IntercityRideCard(
                        ride: c.rides[i],
                        onCall: () => _callDriver(c.rides[i].phoneNumber),
                        onBook: () => _bookRide(c.rides[i]),
                      ),
                    )),
        ),
      ],
    );
  }

  /// Йўриқнома (G2): натижа ҳолатидан маслаҳат (рейслар бор / йўқ — ҳар бири бир марта). Ҳеч нарса қурмайди.
  Widget? _guideResults(IntercityTaxiController c) {
    if (c.rides.isNotEmpty) {
      avaGuideTip(context, AvaGuideSections.intercity, AvaGuideTriggers.icRides);
    } else if (!c.isLoading) {
      avaGuideTip(context, AvaGuideSections.intercity, AvaGuideTriggers.icNoRides, actions: {
        if (c.dayOffset < IntercityTaxiController.maxDayOffset)
          AvaGuideActions.nextDay: () {
            c.setDayOffset(c.dayOffset + 1);
            c.search();
          },
      });
    }
    return null;
  }

  // ───────────────────── Search form ─────────────────────

  Widget _buildSearchForm(
      IntercityTaxiController c, DateTime today, DateTime tomorrow) {
    final panelCtrl = context.watch<MeAndPassengersController>();
    final locale = _currentLocale;
    final showLastRouteChip = _lastRouteFrom != null &&
        _lastRouteTo != null &&
        _lastRouteFrom!.isNotEmpty &&
        _lastRouteTo!.isNotEmpty;
    if (showLastRouteChip) avaGuideTip(context, AvaGuideSections.intercity, AvaGuideTriggers.icLastRoute);

    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        _hideAllSuggestions();
      },
      child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + _panelBottomPadding(context, panelCtrl, whenHidden: 0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showLastRouteChip) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                avatar: Icon(Icons.history, size: 16, color: IntercityColors.textMuted),
                label: Text(
                  '${IntercityPlaces.displayForLocale(_lastRouteFrom!, locale)}'
                  ' → '
                  '${IntercityPlaces.displayForLocale(_lastRouteTo!, locale)}',
                  style: const TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: _applyLastRouteChip,
              ),
            ),
            const SizedBox(height: 10),
          ],
          AvaGuideSpot(id: AvaGuideSpots.icRoute, child: _RouteCard(
            locale: locale,
            fromCtrl: _fromCtrl,
            toCtrl: _toCtrl,
            fromFocus: _fromFocus,
            toFocus: _toFocus,
            showFromSuggestions: _showFromSug,
            showToSuggestions: _showToSug,
            fromSuggestions: _fromSuggestions,
            toSuggestions: _toSuggestions,
            fromRecent: _fromRecent,
            toRecent: _toRecent,
            fromHint: context.tr('from'),
            toHint: context.tr('to'),
            onFromChanged: _onFromQueryChanged,
            onToChanged: _onToQueryChanged,
            onFromSelected: (v) => _applyFromSelection(v),
            onToSelected: (v) => _applyToSelection(v),
            onFromTap: () {
              setState(() {
                _showToSug = false;
                _showFromSug = true;
                _fromSuggestions = IntercityPlaces.mergedSuggestions(
                  query: _fromCtrl.text,
                  locale: locale,
                  recentCanonical: _fromRecent,
                );
              });
            },
            onToTap: () {
              setState(() {
                _showFromSug = false;
                _showToSug = true;
                _toSuggestions = IntercityPlaces.mergedSuggestions(
                  query: _toCtrl.text,
                  locale: locale,
                  recentCanonical: _toRecent,
                );
              });
            },
            onSwap: () {
              _hideAllSuggestions();
              final tmp = _fromCtrl.text;
              _fromCtrl.text = _toCtrl.text;
              _toCtrl.text = tmp;
              c.swap();
            },
            onClearFrom: () {
              _fromCtrl.clear();
              c.clearFrom();
              setState(() => _fromSuggestions = const []);
            },
            onClearTo: () {
              _toCtrl.clear();
              c.clearTo();
              setState(() => _toSuggestions = const []);
            },
          )),
          const SizedBox(height: 16),
          AvaGuideSpot(id: AvaGuideSpots.icDays, radius: 12, child: Row(children: [
            Expanded(
                child: _dateCard(
                    context.tr('today'),
                    formatPickDateLabel(
                      today,
                      yearSuffix: ' ${context.tr('icx_year_short')}',
                    ),
                    c.isToday,
                    () => c.setIsToday(true))),
            const SizedBox(width: 8),
            Expanded(
                child: _dateCard(
                    context.tr('tomorrow'),
                    formatPickDateLabel(
                      tomorrow,
                      yearSuffix: ' ${context.tr('icx_year_short')}',
                    ),
                    c.isTomorrow,
                    () => c.setIsToday(false))),
            const SizedBox(width: 8),
            // Ихтиёрий кун (3б) — ҳайдовчи рейсни 30 кунгача кўчира олади.
            Expanded(
                child: _dateCard(
                    context.tr('intercity_other_day'),
                    c.dayOffset >= 2
                        ? formatPickDateLabel(
                            c.searchDay(),
                            yearSuffix: ' ${context.tr('icx_year_short')}',
                          )
                        : '…',
                    c.dayOffset >= 2,
                    () => _pickSearchDay(c))),
          ])),
          const SizedBox(height: 24),
          AvaGuideSpot(
            id: AvaGuideSpots.icSearch,
            child: _SearchButton(
              isLoading: c.isLoading,
              onTap: c.isLoading ? null : _onSearchTap,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
    );
  }

  Future<void> _pickSearchDay(IntercityTaxiController c) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: c.dayOffset >= 2 ? c.searchDay() : today.add(const Duration(days: 2)),
      firstDate: today,
      lastDate: today.add(const Duration(days: IntercityTaxiController.maxDayOffset)),
    );
    if (picked == null || !mounted) return;
    c.setSearchDay(picked);
  }

  Widget _dateCard(String title, String date, bool sel, VoidCallback onTap) {
    return Semantics(
      button: true,
      selected: sel,
      label: '$title, $date',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            constraints:
                const BoxConstraints(minHeight: IntercityTapTarget.minSize),
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 7),
            decoration: BoxDecoration(
              gradient: sel
                  ? const LinearGradient(colors: [
                      IntercityColors.primary,
                      IntercityColors.primaryMid
                    ])
                  : null,
              color: sel ? null : IntercityColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: sel ? null : Border.all(color: IntercityColors.border),
              boxShadow: sel
                  ? [
                      BoxShadow(
                          color:
                              IntercityColors.primary.withValues(alpha: 0.3),
                          blurRadius: 6,
                          offset: const Offset(0, 2))
                    ]
                  : [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 6)
                    ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  sel ? Icons.calendar_today : Icons.calendar_today_outlined,
                  size: 14,
                  color: sel
                      ? IntercityColors.onPrimary
                      : IntercityColors.textMuted,
                ),
                const SizedBox(width: 6),
                // Учта карта (Бугун / Эртага / Бошқа кун) тор экранда сиғсин.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: sel
                                      ? IntercityColors.onPrimary
                                      : IntercityColors.text)),
                          Text(date,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: sel
                                      ? IntercityColors.onPrimary
                                      : IntercityColors.textMuted)),
                        ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

}

// ─────────────────────────────────────────────────────────────────────
// Inline widgets
// ─────────────────────────────────────────────────────────────────────

class _RouteCard extends StatelessWidget {
  const _RouteCard({
    required this.locale,
    required this.fromCtrl,
    required this.toCtrl,
    required this.fromFocus,
    required this.toFocus,
    required this.showFromSuggestions,
    required this.showToSuggestions,
    required this.fromSuggestions,
    required this.toSuggestions,
    required this.fromRecent,
    required this.toRecent,
    required this.fromHint,
    required this.toHint,
    required this.onFromChanged,
    required this.onToChanged,
    required this.onFromSelected,
    required this.onToSelected,
    required this.onFromTap,
    required this.onToTap,
    required this.onSwap,
    required this.onClearFrom,
    required this.onClearTo,
  });

  final Locale locale;
  final TextEditingController fromCtrl;
  final TextEditingController toCtrl;
  final FocusNode fromFocus;
  final FocusNode toFocus;
  final bool showFromSuggestions;
  final bool showToSuggestions;
  final List<String> fromSuggestions;
  final List<String> toSuggestions;
  final List<String> fromRecent;
  final List<String> toRecent;
  final String fromHint;
  final String toHint;
  final ValueChanged<String> onFromChanged;
  final ValueChanged<String> onToChanged;
  final ValueChanged<String> onFromSelected;
  final ValueChanged<String> onToSelected;
  final VoidCallback onFromTap;
  final VoidCallback onToTap;
  final VoidCallback onSwap;
  final VoidCallback onClearFrom;
  final VoidCallback onClearTo;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: IntercityColors.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
              color: IntercityColors.primary.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4))
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          IntercityPlaceField(
            controller: fromCtrl,
            focusNode: fromFocus,
            hint: fromHint,
            dotColor: IntercityColors.fromDot,
            showSuggestions: showFromSuggestions,
            suggestions: fromSuggestions,
            recentCanonical: fromRecent,
            locale: locale,
            onChanged: onFromChanged,
            onSelected: onFromSelected,
            onClear: onClearFrom,
            onTap: onFromTap,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              children: [
                const SizedBox(width: 4),
                Container(width: 2, height: 22, color: IntercityColors.border),
                const Spacer(),
                IntercityTapTarget(
                  label: context.tr('swap_direction'),
                  onTap: onSwap,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: IntercityColors.surfaceSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.swap_vert,
                      color: AppColors.primaryText,
                      size: 22,
                    ),
                  ),
                ),
              ],
            ),
          ),
          IntercityPlaceField(
            controller: toCtrl,
            focusNode: toFocus,
            hint: toHint,
            dotColor: IntercityColors.toDot,
            showSuggestions: showToSuggestions,
            suggestions: toSuggestions,
            recentCanonical: toRecent,
            locale: locale,
            onChanged: onToChanged,
            onSelected: onToSelected,
            onClear: onClearTo,
            onTap: onToTap,
          ),
        ],
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.isLoading, required this.onTap});
  final bool isLoading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
              colors: [IntercityColors.primary, IntercityColors.accent],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
                color: IntercityColors.primary.withValues(alpha: 0.35),
                blurRadius: 12,
                offset: const Offset(0, 4))
          ],
        ),
        child: ElevatedButton.icon(
          onPressed: onTap,
          icon: isLoading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      color: IntercityColors.onPrimary, strokeWidth: 2))
              : const Icon(Icons.search, size: 20),
          label: Text(context.tr('intercity_search'),
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5)),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            foregroundColor: IntercityColors.onPrimary,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
      ),
    );
  }
}
