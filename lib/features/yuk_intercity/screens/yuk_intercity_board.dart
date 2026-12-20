import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../utils/intercity_places.dart';
import '../models/yuk_listing.dart';
import '../yuk_birja_store.dart';
import '../../yuk_shared/yuk_vehicle_types.dart';
import '../../../core/theme/ava_tokens.dart';

/// Шаҳарлараро юк биржаси — cargo/truck эълонлар доскаси.
///
/// Scaffold'сиз body widget: [YukIntercityScreen] ичида кўрсатилади.
/// Эга маълумотлари ([ownerId], [ownerName], [ownerPhone]) қобиқдан келади
/// ва ҳар build'да `widget.*` дан ўқилади. Муддат тугаши ва хабарлар — CF.
class YukIntercityBoard extends StatefulWidget {
  const YukIntercityBoard({
    super.key,
    required this.ownerId,
    required this.ownerName,
    required this.ownerPhone,
    this.highlightListingId,
    this.autoFrom,
    this.autoTo,
    this.store,
  });

  /// Тест/намуна учун; сукут — Firestore'дан ўқийдиган [YukBirjaStore].
  final YukBirjaStore? store;

  final String ownerId;
  final String ownerName;
  final String ownerPhone;
  final String? highlightListingId;
  final String? autoFrom;
  final String? autoTo;

  @override
  State<YukIntercityBoard> createState() => _YukIntercityBoardState();
}

class _YukIntercityBoardState extends State<YukIntercityBoard> {
  late final YukBirjaStore _store = widget.store ?? YukBirjaStore();
  final _listCtrl = ScrollController();
  final _fromCtrl = TextEditingController();
  final _toCtrl = TextEditingController();
  final _fromFocus = FocusNode();
  final _toFocus = FocusNode();

  String _tab = 'all';

  /// Драфт (ёзилмоқда) — «Қидирув»гача рўйхатга таъсир қилмайди.
  String _draftVehicle = '';

  /// Қўлланилган фильтр (фақат «Қидирув»дан кейин).
  String _appliedFrom = '';
  String _appliedTo = '';
  String _appliedVehicle = '';

  /// Жўнаш куни филтри (`null` — ҳар қандай кун): драфт ва қўлланилган.
  DateTime? _draftDay;
  DateTime? _appliedDay;

  List<String> _fromSuggestions = [];
  List<String> _toSuggestions = [];

  /// Ҳар дақиқада UI янгиланади: карточкадаги қолган вақт ва муддати ўтган
  /// эълонларнинг рўйхатдан йўқолиши (фильтр `isExpired`). Ёзув йўқ — CF ёпади.
  Timer? _uiTick;

  String get _ownerId => widget.ownerId;
  String get _ownerName => widget.ownerName;
  String get _ownerPhone => widget.ownerPhone;

  @override
  void initState() {
    super.initState();
    final from = (widget.autoFrom ?? '').trim();
    final to = (widget.autoTo ?? '').trim();
    if (from.isNotEmpty) {
      _fromCtrl.text = from;
      _appliedFrom = from;
    }
    if (to.isNotEmpty) {
      _toCtrl.text = to;
      _appliedTo = to;
    }
    unawaited(_store.load());
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① юк/машина ② йўналиш ва қидирув ③ «Юклар»/«Машиналар».
    avaGuideEnter(context, AvaGuideSections.yukIntercity);
    _uiTick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    _fromFocus.addListener(() {
      if (!_fromFocus.hasFocus) setState(() => _fromSuggestions = []);
    });
    _toFocus.addListener(() {
      if (!_toFocus.hasFocus) setState(() => _toSuggestions = []);
    });
  }

  @override
  void dispose() {
    _uiTick?.cancel();
    _listCtrl.dispose();
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    if (widget.store == null) _store.dispose();
    super.dispose();
  }

  void _onTabTap(String tab) => setState(() => _tab = tab);

  void _swapRoute() {
    final a = _fromCtrl.text;
    _fromCtrl.text = _toCtrl.text;
    _toCtrl.text = a;
    setState(() {
      _fromSuggestions = [];
      _toSuggestions = [];
    });
  }

  Locale get _locale => Localizations.localeOf(context);

  List<YukListing> get _visible {
    final list = _store.filtered(
      tab: _tab,
      from: _appliedFrom,
      to: _appliedTo,
      vehicleType: _appliedVehicle,
      departDay: _appliedDay,
    );
    final hid = (widget.highlightListingId ?? '').trim();
    if (hid.isEmpty) return list;
    final idx = list.indexWhere((e) => e.id == hid);
    if (idx <= 0) return list;
    final copy = List<YukListing>.from(list);
    final item = copy.removeAt(idx);
    copy.insert(0, item);
    return copy;
  }

  void _refreshFromSuggestions(String q) {
    setState(() {
      _fromSuggestions = IntercityPlaces.search(q, locale: _locale);
    });
  }

  void _refreshToSuggestions(String q) {
    setState(() {
      _toSuggestions = IntercityPlaces.search(q, locale: _locale);
    });
  }

  void _pickFrom(String display) {
    final canonical = IntercityPlaces.normalizeLocation(display);
    _fromCtrl.text = IntercityPlaces.displayForLocale(canonical, _locale);
    setState(() => _fromSuggestions = []);
    _fromFocus.unfocus();
  }

  void _pickTo(String display) {
    final canonical = IntercityPlaces.normalizeLocation(display);
    _toCtrl.text = IntercityPlaces.displayForLocale(canonical, _locale);
    setState(() => _toSuggestions = []);
    _toFocus.unfocus();
  }

  void _runSearch() {
    setState(() {
      _appliedFrom = IntercityPlaces.normalizeLocation(_fromCtrl.text);
      _appliedTo = IntercityPlaces.normalizeLocation(_toCtrl.text);
      _appliedVehicle = _draftVehicle;
      _appliedDay = _draftDay;
      _fromSuggestions = [];
      _toSuggestions = [];
    });
    FocusScope.of(context).unfocus();
  }

  /// Жўнаш кунини танлаш — бугундан [YukListing.maxDepartDays] кунгача
  /// (эълонлар 5 сутка яшайди, ундан узоқ кунда эълон бўлмайди).
  Future<void> _pickDraftDay() async {
    final today = YukListing.dayOf(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _draftDay ?? today,
      firstDate: today,
      lastDate: today.add(const Duration(days: YukListing.maxDepartDays)),
    );
    if (picked == null || !mounted) return;
    setState(() => _draftDay = YukListing.dayOf(picked));
  }

  bool _isMine(YukListing item) =>
      _ownerId.isNotEmpty && phonesMatch(item.ownerId, _ownerId);

  Future<void> _call(YukListing item) async {
    if (_isMine(item)) {
      _snack(context.tr('yuk_own_listing_call'));
      return;
    }
    // Йўриқнома (эга 2026-12-20, G2): нарх ва шартлар телефонда, AVA пул олмайди (бир марта; қайтганда).
    avaGuideTip(context, AvaGuideSections.yukIntercity, AvaGuideTriggers.yiCall);
    final ok = await callPhone(item.phone);
    if (!ok && mounted) _snack(context.tr('yuk_call_fail'));
  }

  Future<void> _report(YukListing item) async {
    if (_isMine(item)) return;
    if (_ownerId.isEmpty) {
      _snack(context.tr('yuk_need_phone'));
      return;
    }
    const reasons = <String>[
      'yuk_report_fake',
      'yuk_report_phone',
      'yuk_report_spam',
      'yuk_report_abuse',
    ];
    final key = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: ctx.ava.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('yuk_report_title'),
              style: TextStyle(color: ctx.ava.ink, fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(context.tr('yuk_ic_report_hint'), style: TextStyle(color: ctx.ava.ink2, fontSize: 14, height: 1.35)),
            const SizedBox(height: 12),
            for (final r in reasons)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  context.tr(r),
                  style: TextStyle(color: ctx.ava.ink, fontSize: 16),
                ),
                onTap: () => Navigator.of(ctx).pop(r),
              ),
          ],
        ),
      ),
    );
    if (key == null || !mounted) return;
    final ok = await _store.reportListing(
      item: item,
      reason: context.tr(key),
      reporterId: _ownerId,
    );
    if (!mounted) return;
    _snack(ok ? context.tr('yuk_report_ok') : context.tr('yuk_report_fail'));
  }

  Future<void> _close(YukListing item) async {
    if (!_isMine(item)) {
      _snack(context.tr('yuk_close_only_own'));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('yuk_close_title')),
        content: Text('${item.from} → ${item.to}\n${context.tr('yuk_close_confirm')}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('close'),
                style: const TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final closed = await _store.closeListing(
      id: item.id,
      currentOwnerId: _ownerId,
    );
    if (!mounted) return;
    _snack(closed
        ? context.tr('yuk_closed_ok')
        : context.tr('yuk_close_only_own'));
    setState(() {});
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _openCreate({required bool cargo}) async {
    if (_ownerId.isEmpty) {
      _snack(context.tr('yuk_need_phone'));
      return;
    }
    final created = await showModalBottomSheet<YukListing>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreateListingSheet(
        isCargo: cargo,
        ownerId: _ownerId,
        ownerName: _ownerName,
        ownerPhone: _ownerPhone,
      ),
    );
    if (created == null) return;
    try {
      await _store.addListing(created);
      if (!mounted) return;
      setState(() => _tab = 'all');
      _snack(context.tr('yuk_posted_ok'));
    } catch (e) {
      if (!mounted) return;
      _snack(context.tr('yuk_need_phone'));
      debugPrint('yuk create failed: $e');
    }
  }

  Future<void> _openEdit(YukListing item) async {
    if (!_isMine(item)) {
      _snack(context.tr('yuk_close_only_own'));
      return;
    }
    final updated = await showModalBottomSheet<YukListing>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreateListingSheet(
        isCargo: item.isCargo,
        ownerId: _ownerId,
        ownerName: _ownerName,
        ownerPhone: _ownerPhone,
        initial: item,
      ),
    );
    if (updated == null) return;
    final ok = await _store.updateListing(
      updated: updated,
      currentOwnerId: _ownerId,
    );
    if (!mounted) return;
    _snack(ok ? context.tr('yuk_edited_ok') : context.tr('yuk_close_only_own'));
    setState(() {});
  }

  // Эга 2026-11-30: «Шаҳарлараро юк ташиш экранини UI/UX ни қайтадан профессионал даражада … рангларини ўқимишли
  // қил, интерфейс ёзувларини кўпайтир, экран ниҳоятда чиройли ва сурилишлар ҳам силлиқ бўлсин».
  // Битта силлиқ сурилувчи варақ (CustomScrollView, BouncingScrollPhysics): таништирув → амаллар → қидирув →
  // ёпишиб турадиган турлар → эълонлар; тортиб янгилаш. Ёруғ AVA ранглари (ўқиладиган контраст).
  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        if (!_store.ready) {
          return Center(child: CircularProgressIndicator(color: c.brand));
        }
        final items = _visible;
        final active = _store.listings.where((e) => e.isActive).toList();
        final cargoN = active.where((e) => e.isCargo).length;
        final truckN = active.length - cargoN;
        final err = _store.error;
        final filtered = _appliedFrom.isNotEmpty || _appliedTo.isNotEmpty || _appliedVehicle.isNotEmpty || _appliedDay != null;
        return RefreshIndicator(
          color: c.brand,
          onRefresh: _store.reload,
          child: CustomScrollView(
            controller: _listCtrl,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              if (err != null) SliverToBoxAdapter(child: _YukErrorBanner(onRetry: _store.reload)),
              SliverToBoxAdapter(child: _YukIntro(active: active.length, cargo: cargoN, trucks: truckN)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: AvaGuideSpot(id: AvaGuideSpots.yiActions, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: _YukActionCard(
                        key: const ValueKey('yuk_action_cargo'),
                        icon: Icons.inventory_2_rounded,
                        tint: _kCargoBlue,
                        title: context.tr('yuk_ic_action_cargo_title'),
                        subtitle: context.tr('yuk_ic_action_cargo_sub'),
                        onTap: () => _openCreate(cargo: true),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _YukActionCard(
                        key: const ValueKey('yuk_action_truck'),
                        icon: Icons.local_shipping_rounded,
                        tint: _kTruckGreen,
                        title: context.tr('yuk_ic_action_truck_title'),
                        subtitle: context.tr('yuk_ic_action_truck_sub'),
                        onTap: () => _openCreate(cargo: false),
                      ),
                    ),
                  ])),
                ),
              ),
              SliverToBoxAdapter(
                child: AvaGuideSpot(id: AvaGuideSpots.yiSearch, child: _YukSearchCard(
                  fromCtrl: _fromCtrl,
                  toCtrl: _toCtrl,
                  fromFocus: _fromFocus,
                  toFocus: _toFocus,
                  fromSuggestions: _fromSuggestions,
                  toSuggestions: _toSuggestions,
                  vehicle: _draftVehicle,
                  onVehicle: (v) => setState(() => _draftVehicle = v),
                  onFromChanged: _refreshFromSuggestions,
                  onToChanged: _refreshToSuggestions,
                  onPickFrom: _pickFrom,
                  onPickTo: _pickTo,
                  onSwap: _swapRoute,
                  day: _draftDay,
                  onDay: (d) => setState(() => _draftDay = d),
                  onPickDay: _pickDraftDay,
                  onSearch: _runSearch,
                )),
              ),
              SliverPersistentHeader(
                pinned: true,
                delegate: _YukTabsHeader(
                  tab: _tab,
                  all: active.length,
                  cargo: cargoN,
                  trucks: truckN,
                  onTap: _onTabTap,
                  bg: c.bg,
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    filtered
                        ? context.tr('yuk_ic_results_filtered').replaceAll('{n}', '${items.length}')
                        : context.tr('yuk_ic_results').replaceAll('{n}', '${items.length}'),
                    key: const ValueKey('yuk_results_line'),
                    style: TextStyle(color: c.ink2, fontSize: 14, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
              if (items.isEmpty)
                SliverToBoxAdapter(
                  child: _YukEmpty(
                    error: err != null,
                    filtered: filtered,
                    onCargo: () => _openCreate(cargo: true),
                    onTruck: () => _openCreate(cargo: false),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                  sliver: SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final item = items[i];
                      return _ListingCard(
                        key: ValueKey('yuk_card_${item.id}'),
                        item: item,
                        mine: _isMine(item),
                        onCall: () => _call(item),
                        onEdit: () => _openEdit(item),
                        onClose: () => _close(item),
                        onReport: () => _report(item),
                      );
                    },
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
                  child: Text(
                    context.tr('yuk_ic_footer'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.ink3, fontSize: 13, height: 1.4),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

const _kCargoBlue = Color(0xFF2563EB);
const _kTruckGreen = Color(0xFF15803D);

class _YukErrorBanner extends StatelessWidget {
  const _YukErrorBanner({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(AvaRadius.card)),
      child: Row(children: [
        Icon(Icons.wifi_off_rounded, color: c.danger, size: 22),
        const SizedBox(width: 10),
        Expanded(child: Text(context.tr('yuk_load_error'), style: TextStyle(color: c.ink, fontSize: 14, height: 1.3))),
        TextButton(onPressed: onRetry, child: Text(context.tr('yuk_retry'))),
      ]),
    );
  }
}

/// Таништирув: нима учун бу экран, қандай ишлайди, ҳозир нечта эълон бор.
class _YukIntro extends StatelessWidget {
  const _YukIntro({required this.active, required this.cargo, required this.trucks});

  final int active;
  final int cargo;
  final int trucks;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    Widget stat(IconData icon, String text, Color tint) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: tint),
            const SizedBox(width: 6),
            Text(text, style: TextStyle(color: c.ink, fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        );
    return Container(
      key: const ValueKey('yuk_intro'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.brandSoft, Color.lerp(c.brandSoft, c.surface, 0.55)!],
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: c.brand, borderRadius: BorderRadius.circular(14)),
            child: Icon(Icons.route_rounded, color: c.brandInk, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(context.tr('yuk_ic_intro_title'),
                style: TextStyle(color: c.ink, fontSize: 20, fontWeight: FontWeight.w800, height: 1.2)),
          ),
        ]),
        const SizedBox(height: 10),
        Text(context.tr('yuk_ic_intro_body'), style: TextStyle(color: c.ink2, fontSize: 15, height: 1.45)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          stat(Icons.campaign_rounded, context.tr('yuk_ic_stat_active').replaceAll('{n}', '$active'), c.brandText),
          stat(Icons.inventory_2_rounded, context.tr('yuk_ic_stat_cargo').replaceAll('{n}', '$cargo'), _kCargoBlue),
          stat(Icons.local_shipping_rounded, context.tr('yuk_ic_stat_trucks').replaceAll('{n}', '$trucks'), _kTruckGreen),
        ]),
      ]),
    );
  }
}

/// Катта амал карточкаси: белги, сарлавҳа ва бир-икки қатор изоҳ.
class _YukActionCard extends StatelessWidget {
  const _YukActionCard({
    super.key,
    required this.icon,
    required this.tint,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Material(
      color: c.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: tint.withValues(alpha: 0.35), width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Icon(icon, color: tint, size: 22),
              ),
              const Spacer(),
              Icon(Icons.add_circle_rounded, color: tint, size: 24),
            ]),
            const SizedBox(height: 10),
            Text(title, style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w800, height: 1.2)),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(color: c.ink2, fontSize: 13, height: 1.35)),
          ]),
        ),
      ),
    );
  }
}

/// Қидирув: қаердан ↔ қаерга (алмаштириш), машина тури, жўнаш куни, «Қидириш».
class _YukSearchCard extends StatelessWidget {
  const _YukSearchCard({
    required this.fromCtrl,
    required this.toCtrl,
    required this.fromFocus,
    required this.toFocus,
    required this.fromSuggestions,
    required this.toSuggestions,
    required this.vehicle,
    required this.onVehicle,
    required this.onFromChanged,
    required this.onToChanged,
    required this.onPickFrom,
    required this.onPickTo,
    required this.onSwap,
    required this.day,
    required this.onDay,
    required this.onPickDay,
    required this.onSearch,
  });

  final TextEditingController fromCtrl;
  final TextEditingController toCtrl;
  final FocusNode fromFocus;
  final FocusNode toFocus;
  final List<String> fromSuggestions;
  final List<String> toSuggestions;
  final String vehicle;
  final ValueChanged<String> onVehicle;
  final ValueChanged<String> onFromChanged;
  final ValueChanged<String> onToChanged;
  final ValueChanged<String> onPickFrom;
  final ValueChanged<String> onPickTo;
  final VoidCallback onSwap;
  final DateTime? day;
  final ValueChanged<DateTime?> onDay;
  final VoidCallback onPickDay;
  final VoidCallback onSearch;

  InputDecoration _deco(BuildContext context, String label, String hint, IconData icon, Color iconColor) {
    final c = context.ava;
    OutlineInputBorder b(Color col, [double w = 1]) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: col, width: w));
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(color: c.ink2, fontSize: 14),
      hintStyle: TextStyle(color: c.ink3, fontSize: 14),
      prefixIcon: Icon(icon, color: iconColor, size: 22),
      filled: true,
      fillColor: c.bg,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: b(c.line),
      enabledBorder: b(c.line),
      focusedBorder: b(c.brand, 1.6),
    );
  }

  Widget _suggestions(BuildContext context, List<String> items, ValueChanged<String> onPick) {
    if (items.isEmpty) return const SizedBox.shrink();
    final c = context.ava;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      constraints: const BoxConstraints(maxHeight: 200),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: items.length,
        separatorBuilder: (_, __) => Divider(height: 1, color: c.line),
        itemBuilder: (_, i) => InkWell(
          onTap: () => onPick(items[i]),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Icon(Icons.location_on_outlined, size: 18, color: c.brandText),
              const SizedBox(width: 10),
              Expanded(child: Text(items[i], style: TextStyle(color: c.ink, fontSize: 15))),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final today = YukListing.dayOf(DateTime.now());
    final tomorrow = today.add(const Duration(days: 1));
    final custom = day != null && day != today && day != tomorrow;
    Widget chip(String label, bool selected, VoidCallback onTap, {Key? key, IconData? icon}) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            key: key,
            avatar: icon == null ? null : Icon(icon, size: 16, color: selected ? c.brandInk : c.ink2),
            label: Text(label),
            selected: selected,
            showCheckmark: false,
            onSelected: (_) => onTap(),
            labelStyle: TextStyle(
                color: selected ? c.brandInk : c.ink, fontSize: 14, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
            selectedColor: c.brand,
            backgroundColor: c.bg,
            side: BorderSide(color: selected ? c.brand : c.line),
            shape: const StadiumBorder(),
          ),
        );
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(t, style: TextStyle(color: c.ink, fontSize: 14, fontWeight: FontWeight.w700)),
        );
    return Container(
      key: const ValueKey('yuk_search_card'),
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.travel_explore_rounded, color: c.brandText, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(context.tr('yuk_ic_search_title'),
                style: TextStyle(color: c.ink, fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(context.tr('yuk_ic_search_hint'), style: TextStyle(color: c.ink2, fontSize: 13, height: 1.35)),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                key: const ValueKey('yuk_from_field'),
                controller: fromCtrl,
                focusNode: fromFocus,
                onChanged: onFromChanged,
                textInputAction: TextInputAction.next,
                style: TextStyle(color: c.ink, fontSize: 16),
                decoration: _deco(context, context.tr('yuk_from'), context.tr('yuk_ic_from_hint'), Icons.trip_origin_rounded, _kCargoBlue),
              ),
              _suggestions(context, fromSuggestions, onPickFrom),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('yuk_to_field'),
                controller: toCtrl,
                focusNode: toFocus,
                onChanged: onToChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => onSearch(),
                style: TextStyle(color: c.ink, fontSize: 16),
                decoration: _deco(context, context.tr('yuk_to'), context.tr('yuk_ic_to_hint'), Icons.place_rounded, c.danger),
              ),
              _suggestions(context, toSuggestions, onPickTo),
            ]),
          ),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            key: const ValueKey('yuk_swap'),
            tooltip: context.tr('yuk_ic_swap'),
            onPressed: onSwap,
            style: IconButton.styleFrom(backgroundColor: c.brandSoft, foregroundColor: c.brandText),
            icon: const Icon(Icons.swap_vert_rounded),
          ),
        ]),
        const SizedBox(height: 16),
        label(context.tr('yuk_ic_vehicle_label')),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(children: [
            chip(context.tr('yuk_ic_vehicle_any'), vehicle.isEmpty, () => onVehicle(''), key: const ValueKey('yuk_vehicle_any')),
            for (final t in yukVehicleTypesForIntercity())
              chip(context.tr(t.labelKey), vehicle == t.value, () => onVehicle(t.value), key: ValueKey('yuk_vehicle_${t.value}')),
          ]),
        ),
        const SizedBox(height: 14),
        label(context.tr('yuk_ic_day_label')),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(children: [
            chip(context.tr('yuk_ic_day_any'), day == null, () => onDay(null), key: const ValueKey('yuk_day_any')),
            chip(context.tr('yuk_ic_day_today'), day == today, () => onDay(today), key: const ValueKey('yuk_day_today')),
            chip(context.tr('yuk_ic_day_tomorrow'), day == tomorrow, () => onDay(tomorrow), key: const ValueKey('yuk_day_tomorrow')),
            chip(custom ? yukDepartLabel(context, day!) : context.tr('yuk_ic_day_pick'), custom, onPickDay,
                key: const ValueKey('yuk_filter_day'), icon: Icons.event_rounded),
          ]),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('yuk_search_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: c.button,
            foregroundColor: c.brandInk,
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: onSearch,
          icon: const Icon(Icons.search_rounded, size: 22),
          label: Text(context.tr('yuk_ic_search_btn'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
      ]),
    );
  }
}

/// Ёпишиб турадиган турлар: Ҳаммаси / Юклар / Бўш машиналар (сонлари билан).
class _YukTabsHeader extends SliverPersistentHeaderDelegate {
  _YukTabsHeader({
    required this.tab,
    required this.all,
    required this.cargo,
    required this.trucks,
    required this.onTap,
    required this.bg,
  });

  final String tab;
  final int all;
  final int cargo;
  final int trucks;
  final ValueChanged<String> onTap;
  final Color bg;

  static const double height = 64;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  bool shouldRebuild(_YukTabsHeader old) =>
      old.tab != tab || old.all != all || old.cargo != cargo || old.trucks != trucks || old.bg != bg;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final c = context.ava;
    Widget seg(String id, String label, int n) {
      final on = tab == id;
      return Expanded(
        child: GestureDetector(
          key: ValueKey('yuk_tab_$id'),
          onTap: () => onTap(id),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.all(3),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? c.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              boxShadow: on ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 6, offset: const Offset(0, 2))] : null,
            ),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: label),
                TextSpan(text: '  $n', style: TextStyle(color: on ? c.brandText : c.ink3, fontWeight: FontWeight.w800)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: on ? c.ink : c.ink2, fontSize: 14, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
            ),
          ),
        ),
      );
    }

    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: AvaGuideSpot(id: AvaGuideSpots.yiTabs, radius: 14, child: Container(
        decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          seg('all', context.tr('yuk_tab_all'), all),
          seg('cargo', context.tr('yuk_tab_cargo'), cargo),
          seg('truck', context.tr('yuk_tab_truck'), trucks),
        ]),
      )),
    );
  }
}

/// Йўриқнома (эга 2026-12-20, G2): ўз эълони кўринди — «Келишилди» маслаҳати (бир марта; ўзи ҳеч нарса чизмайди).
class _MineGuide extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    avaGuideTip(context, AvaGuideSections.yukIntercity, AvaGuideTriggers.yiMine);
    return const SizedBox.shrink();
  }
}

class _YukEmpty extends StatelessWidget {
  const _YukEmpty({required this.error, required this.filtered, required this.onCargo, required this.onTruck});

  final bool error;
  final bool filtered;
  final VoidCallback onCargo;
  final VoidCallback onTruck;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    // Йўриқнома (G2): бу йўналишда эълон йўқ — ўзингиз эълон беринг (икки тугма шу ерда ёритилади; бир марта).
    if (!error) avaGuideTip(context, AvaGuideSections.yukIntercity, AvaGuideTriggers.yiEmpty);
    return AvaGuideSpot(id: AvaGuideSpots.yiEmpty, child: Padding(
      key: const ValueKey('yuk_empty'),
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Column(children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
          child: Icon(error ? Icons.wifi_off_rounded : Icons.local_shipping_outlined, color: c.brandText, size: 36),
        ),
        const SizedBox(height: 14),
        Text(
          context.tr(error ? 'yuk_load_error' : (filtered ? 'yuk_ic_empty_filtered_title' : 'yuk_ic_empty_title')),
          textAlign: TextAlign.center,
          style: TextStyle(color: c.ink, fontSize: 17, fontWeight: FontWeight.w800, height: 1.3),
        ),
        if (!error) ...[
          const SizedBox(height: 6),
          Text(context.tr(filtered ? 'yuk_ic_empty_filtered_body' : 'yuk_ic_empty_body'),
              textAlign: TextAlign.center, style: TextStyle(color: c.ink2, fontSize: 14, height: 1.4)),
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(onPressed: onCargo, icon: const Icon(Icons.inventory_2_outlined), label: Text(context.tr('yuk_ic_action_cargo_title'))),
            OutlinedButton.icon(onPressed: onTruck, icon: const Icon(Icons.local_shipping_outlined), label: Text(context.tr('yuk_ic_action_truck_title'))),
          ]),
        ],
      ]),
    ));
  }
}

/// «Жўнаш: 14.10» — карта, филтр ва формада бир хил.
String yukDepartLabel(BuildContext context, DateTime day) {
  String two(int x) => x.toString().padLeft(2, '0');
  return context
      .tr('yuk_depart_on')
      .replaceAll('{d}', '${two(day.day)}.${two(day.month)}');
}

String _yukRemainingLabel(BuildContext context, YukListing item) {
  final left = item.remaining();
  if (left.inMinutes < 1) return context.tr('yuk_expires_soon');
  // Узоқ муддатли (намойиш) эълонда «4320 соат» ёзилмаслиги учун — кунда.
  if (left.inDays >= 3) {
    return context.tr('yuk_days_left').replaceAll('{n}', '${left.inDays}');
  }
  if (left.inHours >= 1) {
    return context.tr('yuk_hours_left').replaceAll('{n}', '${left.inHours}');
  }
  return context
      .tr('yuk_minutes_left')
      .replaceAll('{n}', '${left.inMinutes}');
}

/// Эълон карточкаси: тур ва қолган вақт, йўналиш (нуқта → манзил), белгиланган маълумотлар жадвали, эълон берувчи,
/// изоҳ, амаллар (катта «Қўнғироқ қилиш»).
class _ListingCard extends StatelessWidget {
  const _ListingCard({
    super.key,
    required this.item,
    required this.mine,
    required this.onCall,
    required this.onEdit,
    required this.onClose,
    required this.onReport,
  });

  final YukListing item;
  final bool mine;
  final VoidCallback onCall;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  final VoidCallback onReport;

  static String _kg(BuildContext context, double? v) => '${formatPrice(v ?? 0)}${context.tr('yuk_kg_short')}';

  List<(IconData, String, String)> _facts(BuildContext context) {
    final vLabel = context.tr(yukVehicleLabelKey(item.vehicleType));
    final price = item.price > 0 ? '${formatPrice(item.price.round())} ${context.tr('sum')}' : context.tr('yuk_negotiable');
    if (item.isCargo) {
      final cargo = (item.cargo ?? '').trim();
      return [
        (Icons.scale_rounded, context.tr('yuk_ic_f_weight'), _kg(context, item.weightKg)),
        (Icons.category_rounded, context.tr('yuk_cargo_type'), cargo.isEmpty ? '—' : cargo),
        (Icons.local_shipping_rounded, context.tr('yuk_ic_f_vehicle'), vLabel),
        (Icons.payments_rounded, context.tr('yuk_ic_f_price'), price),
      ];
    }
    return [
      (Icons.fitness_center_rounded, context.tr('yuk_ic_f_capacity'), _kg(context, item.capacityKg)),
      (Icons.inventory_rounded, context.tr('yuk_ic_f_free'), _kg(context, item.freeSpaceKg)),
      (Icons.local_shipping_rounded, context.tr('yuk_ic_f_vehicle'), vLabel),
      (Icons.payments_rounded, context.tr('yuk_ic_f_price'), price),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final tint = item.isCargo ? _kCargoBlue : _kTruckGreen;
    final left = item.remaining();
    final urgent = left.inHours < 6;
    final comment = item.comment.trim();
    Widget pill(String text, Color fg, Color bg, {IconData? icon}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
            Text(text, style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ]),
        );
    Widget routeRow(IconData icon, Color col, String caption, String place) => Row(children: [
          Icon(icon, size: 18, color: col),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(caption, style: TextStyle(color: c.ink3, fontSize: 12, height: 1.2)),
              Text(place,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.ink, fontSize: 17, fontWeight: FontWeight.w800, height: 1.25)),
            ]),
          ),
        ]);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: mine ? c.brand : c.line, width: mine ? 1.4 : 1),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Сиғмаса (тор экран, узун русча матн) — кейинги қаторга ўтади, тошмайди.
        Wrap(alignment: WrapAlignment.spaceBetween, spacing: 6, runSpacing: 6, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            pill(item.isCargo ? context.tr('yuk_ic_badge_cargo') : context.tr('yuk_ic_badge_truck'), tint, tint.withValues(alpha: 0.1),
                icon: item.isCargo ? Icons.inventory_2_rounded : Icons.local_shipping_rounded),
            if (mine) pill(context.tr('yuk_mine'), c.brandText, c.brandSoft),
            if (item.isDemo) pill(context.tr('yuk_demo_badge'), const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
          ]),
          if (!item.isDemo)
            pill(_yukRemainingLabel(context, item), urgent ? c.danger : c.ink2, urgent ? c.dangerSoft : c.surface2,
                icon: Icons.schedule_rounded),
        ]),
        const SizedBox(height: 12),
        Stack(children: [
          Positioned(left: 8.5, top: 22, bottom: 22, child: Container(width: 1.5, color: c.line)),
          Column(children: [
            routeRow(Icons.trip_origin_rounded, _kCargoBlue, context.tr('yuk_from'), item.from),
            const SizedBox(height: 10),
            routeRow(Icons.place_rounded, c.danger, context.tr('yuk_to'), item.to),
          ]),
        ]),
        if (item.stops.isNotEmpty) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text('${context.tr('yuk_ic_stops')}: ${item.stops.join(', ')}',
                style: TextStyle(color: c.ink2, fontSize: 13, height: 1.3)),
          ),
        ],
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, box) {
          final w = (box.maxWidth - 8) / 2;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in _facts(context))
              Container(
                width: w,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(f.$1, size: 18, color: c.ink2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(f.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.ink3, fontSize: 11.5, height: 1.2)),
                      Text(f.$3,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.ink, fontSize: 14, fontWeight: FontWeight.w700, height: 1.3)),
                    ]),
                  ),
                ]),
              ),
          ]);
        }),
        if (item.departDate != null || item.ownerName.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(children: [
            if (item.departDate != null) ...[
              Icon(Icons.event_rounded, size: 16, color: c.brandText),
              const SizedBox(width: 4),
              Text(yukDepartLabel(context, item.departDate!),
                  style: TextStyle(color: c.ink, fontSize: 13.5, fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
            ],
            if (item.ownerName.trim().isNotEmpty) ...[
              Icon(Icons.person_rounded, size: 16, color: c.ink3),
              const SizedBox(width: 4),
              Expanded(
                child: Text(item.ownerName.trim(),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.ink2, fontSize: 13.5)),
              ),
            ],
          ]),
        ],
        if (comment.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('«$comment»', maxLines: 3, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.ink2, fontSize: 14, height: 1.4, fontStyle: FontStyle.italic)),
        ],
        const SizedBox(height: 12),
        if (mine) _MineGuide(),
        if (mine)
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onEdit,
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), foregroundColor: c.ink),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('edit'), maxLines: 1)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onClose,
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46), foregroundColor: c.danger, side: BorderSide(color: c.danger.withValues(alpha: 0.4))),
                icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('yuk_ic_close_btn'), maxLines: 1)),
              ),
            ),
          ])
        else
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: ValueKey('yuk_call_${item.id}'),
                onPressed: onCall,
                style: FilledButton.styleFrom(
                  backgroundColor: c.button,
                  foregroundColor: c.brandInk,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.call_rounded, size: 20),
                label: Text(context.tr('yuk_ic_call_btn'), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: onReport,
              style: TextButton.styleFrom(foregroundColor: c.ink3, minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.flag_outlined, size: 18),
              label: Text(context.tr('yuk_report_title')),
            ),
          ]),
      ]),
    );
  }
}

class _CreateListingSheet extends StatefulWidget {
  const _CreateListingSheet({
    required this.isCargo,
    required this.ownerId,
    required this.ownerName,
    required this.ownerPhone,
    this.initial,
  });

  final bool isCargo;
  final String ownerId;
  final String ownerName;
  final String ownerPhone;
  final YukListing? initial;

  @override
  State<_CreateListingSheet> createState() => _CreateListingSheetState();
}

class _CreateListingSheetState extends State<_CreateListingSheet> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _fromFocus = FocusNode();
  final _toFocus = FocusNode();
  final _cargo = TextEditingController();
  final _weight = TextEditingController();
  final _capacity = TextEditingController();
  final _free = TextEditingController();
  final _price = TextEditingController();
  final _comment = TextEditingController();
  final _stopCtrls = <TextEditingController>[];
  String _vehicle = 'fura';
  List<String> _fromSuggestions = [];
  List<String> _toSuggestions = [];

  /// Жўнаш куни — янги эълонда бугун (стандарт).
  late DateTime _departDay = widget.initial?.departDate ??
      YukListing.dayOf(DateTime.now());

  bool get _editing => widget.initial != null;

  /// Танлаш оралиғи: бугундан (таҳрирда — ўтиб кетмаган кундан) эълон
  /// ёпилиш кунигача, кўпи билан [YukListing.maxDepartDays].
  Future<void> _pickDepartDay() async {
    final today = YukListing.dayOf(DateTime.now());
    var last = today.add(const Duration(days: YukListing.maxDepartDays));
    final exp = widget.initial?.expiresAt;
    if (exp != null && YukListing.dayOf(exp).isBefore(last)) {
      last = YukListing.dayOf(exp);
    }
    if (last.isBefore(today)) last = today;
    var initial = _departDay;
    if (initial.isBefore(today)) initial = today;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: last,
    );
    if (picked == null || !mounted) return;
    setState(() => _departDay = YukListing.dayOf(picked));
  }

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    if (init != null) {
      _from.text = init.from;
      _to.text = init.to;
      _vehicle = normalizeYukVehicleType(init.vehicleType);
      if (kYukLocalOnlyVehicleValues.contains(_vehicle)) {
        _vehicle = 'fura';
      }
      _cargo.text = init.cargo ?? '';
      if (init.weightKg != null) _weight.text = '${init.weightKg!.round()}';
      if (init.capacityKg != null) {
        _capacity.text = '${init.capacityKg!.round()}';
      }
      if (init.freeSpaceKg != null) _free.text = '${init.freeSpaceKg!.round()}';
      if (init.price > 0) _price.text = init.price.toStringAsFixed(0);
      _comment.text = init.comment;
      for (final s in init.stops) {
        _stopCtrls.add(TextEditingController(text: s));
      }
    }
    _fromFocus.addListener(() {
      if (!_fromFocus.hasFocus) setState(() => _fromSuggestions = []);
    });
    _toFocus.addListener(() {
      if (!_toFocus.hasFocus) setState(() => _toSuggestions = []);
    });
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    _cargo.dispose();
    _weight.dispose();
    _capacity.dispose();
    _free.dispose();
    _price.dispose();
    _comment.dispose();
    for (final c in _stopCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  Locale get _locale => Localizations.localeOf(context);

  List<String> get _stops => _stopCtrls
      .map((c) => IntercityPlaces.normalizeLocation(c.text))
      .where((s) => s.isNotEmpty)
      .toList();

  // Эга 2026-11-30: шаҳарлараро юк экрани билан бир хил ёруғ услуб.
  InputDecoration _deco(String label) {
    final c = context.ava;
    OutlineInputBorder b(Color col, [double w = 1]) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: col, width: w));
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: c.ink2, fontSize: 15),
      filled: true,
      fillColor: c.bg,
      border: b(c.line),
      enabledBorder: b(c.line),
      focusedBorder: b(c.brand, 1.6),
    );
  }

  Widget _placeSuggestions(List<String> items, ValueChanged<String> onPick) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      constraints: const BoxConstraints(maxHeight: 160),
      decoration: BoxDecoration(
        color: context.ava.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.ava.line),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: items.length,
        separatorBuilder: (_, __) =>
            Divider(height: 1, color: context.ava.line),
        itemBuilder: (_, i) => ListTile(
          dense: true,
          leading: Icon(Icons.location_on_outlined, size: 18, color: context.ava.brandText),
          title: Text(items[i], style: TextStyle(color: context.ava.ink, fontSize: 15)),
          onTap: () => onPick(items[i]),
        ),
      ),
    );
  }

  void _submit() {
    final from = IntercityPlaces.normalizeLocation(_from.text);
    final to = IntercityPlaces.normalizeLocation(_to.text);
    if (from.isEmpty || to.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('yuk_need_route'))),
      );
      return;
    }

    final prev = widget.initial;
    final id = prev?.id ?? 'u_${DateTime.now().microsecondsSinceEpoch}';
    final createdAt = prev?.createdAt ?? DateTime.now();
    final expiresAt = prev?.expiresAt ?? createdAt.add(YukListing.ttl);

    if (widget.isCargo) {
      final w = double.tryParse(_weight.text.trim()) ?? 0;
      if (w <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('yuk_need_weight'))),
        );
        return;
      }
      Navigator.pop(
        context,
        YukListing(
          id: id,
          type: YukListingType.cargo,
          from: from,
          to: to,
          stops: _stops,
          vehicleType: normalizeYukVehicleTypeForIntercity(_vehicle),
          ownerId: widget.ownerId,
          ownerName: widget.ownerName,
          phone: widget.ownerPhone,
          status: YukListingStatus.active,
          cargo: _cargo.text.trim().isEmpty
              ? context.tr('yuk_badge_cargo')
              : _cargo.text.trim(),
          weightKg: w,
          price: double.tryParse(_price.text.trim()) ?? 0,
          comment: _comment.text.trim(),
          createdAt: createdAt,
          expiresAt: expiresAt,
          departDate: _departDay,
          stars: prev?.stars ?? 5,
        ),
      );
      return;
    }

    final cap = double.tryParse(_capacity.text.trim()) ?? 0;
    final free = double.tryParse(_free.text.trim()) ?? 0;
    if (cap <= 0 || free <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('yuk_need_capacity'))),
      );
      return;
    }
    if (free > cap) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('yuk_free_gt_cap'))),
      );
      return;
    }
    Navigator.pop(
      context,
      YukListing(
        id: id,
        type: YukListingType.truck,
        from: from,
        to: to,
        stops: _stops,
        vehicleType: normalizeYukVehicleTypeForIntercity(_vehicle),
        ownerId: widget.ownerId,
        ownerName: widget.ownerName,
        phone: widget.ownerPhone,
        status: YukListingStatus.active,
        capacityKg: cap,
        freeSpaceKg: free,
        price: double.tryParse(_price.text.trim()) ?? 0,
        comment: _comment.text.trim(),
        createdAt: createdAt,
        expiresAt: expiresAt,
        departDate: _departDay,
        stars: prev?.stars ?? 5,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.92;
    final title = _editing
        ? context.tr('edit')
        : (widget.isCargo
            ? context.tr('yuk_create_cargo')
            : context.tr('yuk_create_truck'));
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Material(
            color: context.ava.surface,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: context.ava.line,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      Text(
                        title,
                        style: TextStyle(color: context.ava.ink, fontSize: 20, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.tr('yuk_ttl_hint'),
                        style: TextStyle(color: context.ava.ink2, fontSize: 14, height: 1.35),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _from,
                          focusNode: _fromFocus,
                          onChanged: (q) => setState(() {
                            _fromSuggestions =
                                IntercityPlaces.search(q, locale: _locale);
                          }),
                          style: TextStyle(color: context.ava.ink, fontSize: 16),
                          decoration: _deco(context.tr('yuk_from')),
                        ),
                        _placeSuggestions(_fromSuggestions, (s) {
                          final c = IntercityPlaces.normalizeLocation(s);
                          _from.text =
                              IntercityPlaces.displayForLocale(c, _locale);
                          setState(() => _fromSuggestions = []);
                          _fromFocus.unfocus();
                        }),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _to,
                          focusNode: _toFocus,
                          onChanged: (q) => setState(() {
                            _toSuggestions =
                                IntercityPlaces.search(q, locale: _locale);
                          }),
                          style: TextStyle(color: context.ava.ink, fontSize: 16),
                          decoration: _deco(context.tr('yuk_to')),
                        ),
                        _placeSuggestions(_toSuggestions, (s) {
                          final c = IntercityPlaces.normalizeLocation(s);
                          _to.text =
                              IntercityPlaces.displayForLocale(c, _locale);
                          setState(() => _toSuggestions = []);
                          _toFocus.unfocus();
                        }),
                        const SizedBox(height: 10),
                        // Жўнаш куни (эга қарори 2026-10-11).
                        OutlinedButton.icon(
                          key: const ValueKey('yuk_form_depart_day'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: context.ava.ink,
                            side: BorderSide(color: context.ava.line),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            alignment: Alignment.centerLeft,
                          ),
                          onPressed: _pickDepartDay,
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(yukDepartLabel(context, _departDay)),
                        ),
                        const SizedBox(height: 10),
                        Text(context.tr('yuk_stops'),
                            style: TextStyle(color: context.ava.ink, fontSize: 14, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        ..._stopCtrls.asMap().entries.map((e) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: e.value,
                                            style: TextStyle(color: context.ava.ink, fontSize: 16),
                                    decoration:
                                        _deco(context.tr('yuk_stop_hint')),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => setState(() {
                                    _stopCtrls.removeAt(e.key).dispose();
                                  }),
                                  icon: Icon(Icons.close, color: context.ava.ink3),
                                ),
                              ],
                            ),
                          );
                        }),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => setState(
                                () => _stopCtrls.add(TextEditingController())),
                            icon: const Icon(Icons.add),
                            label: Text(context.tr('yuk_add_stop')),
                          ),
                        ),
                        if (widget.isCargo) ...[
                          TextField(
                            controller: _cargo,
                            style: TextStyle(color: context.ava.ink, fontSize: 16),
                            decoration: _deco(context.tr('yuk_cargo_type')),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _weight,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            style: TextStyle(color: context.ava.ink, fontSize: 16),
                            decoration: _deco(context.tr('yuk_weight_kg')),
                          ),
                        ] else ...[
                          TextField(
                            controller: _capacity,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            style: TextStyle(color: context.ava.ink, fontSize: 16),
                            decoration: _deco(context.tr('yuk_capacity_kg')),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _free,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            style: TextStyle(color: context.ava.ink, fontSize: 16),
                            decoration: _deco(context.tr('yuk_free_kg')),
                          ),
                        ],
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          // ignore: deprecated_member_use
                          value: _vehicle,
                          dropdownColor: context.ava.surface,
                          style: TextStyle(color: context.ava.ink, fontSize: 16),
                          decoration: _deco(context.tr('yuk_vehicle_type')),
                          items: yukVehicleTypesForIntercity()
                              .map(
                                (t) => DropdownMenuItem(
                                  value: t.value,
                                  child: Text(context.tr(t.labelKey)),
                                ),
                              )
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _vehicle = v ?? _vehicle),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _price,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          style: TextStyle(color: context.ava.ink, fontSize: 16),
                          decoration: _deco(context.tr('yuk_price_optional')),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _comment,
                          maxLines: 2,
                          style: TextStyle(color: context.ava.ink, fontSize: 16),
                          decoration: _deco(context.tr('yuk_comment')),
                        ),
                      ],
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: context.ava.button,
                        foregroundColor: context.ava.brandInk,
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      onPressed: _submit,
                      child: Text(
                        _editing
                            ? context.tr('save')
                            : context.tr('yuk_post'),
                      ),
                    ),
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
