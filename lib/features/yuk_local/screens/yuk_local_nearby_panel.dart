import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_tier_bar.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../services/geo_math_service.dart';
import '../../../services/location_service.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../yuk_intercity/models/yuk_listing.dart';
import '../../yuk_shared/yuk_vehicle_types.dart';
import '../models/yuk_local_driver.dart';
import '../repositories/yuk_local_drivers_repository.dart';
import '../yuk_local_filters.dart';
import '../yuk_local_ranking.dart';
import '../yuk_local_schedule.dart';
import 'yuk_local_cargo_sheet.dart';
import 'yuk_local_driver_sheet.dart';
import 'yuk_local_widgets.dart';

/// Туман ичида юк (эга 2026-12-20, тасдиқланган намуна): тепада «Машина керак» /
/// «Машинам бор»; тур чиплари + «Ҳозир ишлаяпти»; тўғри бўш ҳолатлар; «Юким бор»
/// эълони; меҳмон рўйхатни кўради (рақам — рўйхатдан ўтгач).
class YukLocalNearbyPanel extends StatefulWidget {
  const YukLocalNearbyPanel({
    super.key,
    required this.ownerId,
    required this.ownerName,
    required this.ownerPhone,
    this.openPublishOnStart = false,
    this.highlightListingId,
    this.onRegister,
    this.repository,
    this.debugCoords,
    this.debugNow,
  });

  /// Пуш ёки бош саҳифа қатори: шу эълон юклангач детали бир марта очилади.
  final String? highlightListingId;

  /// Меҳмон (телефонсиз): рақам/эълон учун рўйхатдан ўтиш. `null` — тугма йўқ.
  final VoidCallback? onRegister;

  /// «＋» → «Юк ташувчи»: «Машинам бор» бўлими ва янги эълон варағи.
  final bool openPublishOnStart;

  final String ownerId;
  final String ownerName;
  final String ownerPhone;

  /// Тест учун: сохта репозиторий, қидирувчи координатаси (GPS сўралмайди), вақт.
  final YukLocalDriversRepository? repository;
  final ({double lat, double lng})? debugCoords;
  final DateTime? debugNow;

  @override
  State<YukLocalNearbyPanel> createState() => YukLocalNearbyPanelState();
}

class YukLocalNearbyPanelState extends State<YukLocalNearbyPanel> with WidgetsBindingObserver {
  late final _repo = widget.repository ?? YukLocalDriversRepository();
  final _ranker = YukLocalRanking();

  StreamSubscription<List<YukLocalDriver>>? _sub;
  StreamSubscription<List<YukLocalDriver>>? _mineSub;
  StreamSubscription<List<YukListing>>? _cargoSub;
  StreamSubscription<List<YukListing>>? _myCargoSub;
  List<YukLocalDriver> _raw = [];

  /// Бошқаларнинг иш вақтидаги машиналари (доирада, сараланган).
  List<YukLocalDriverRanked> _working = const [];

  /// Доирада, фақат иш вақти сабабли яширилганлар (бўш ҳолат «б»).
  List<YukLocalDriver> _offHours = const [];

  /// Ўз машина эълонлари — бир рақам остида бир нечта.
  List<YukLocalDriver> _mine = const [];
  List<YukListing> _cargo = const [];
  List<YukListing> _myCargo = const [];

  final _gpsPromptDone = Completer<void>();
  final _mineLoaded = Completer<void>();
  double? _userLat;
  double? _userLng;
  bool _loadingGps = true;
  bool _loadingList = true;
  bool _loadingCargo = true;
  String? _error;

  /// `true` — «Машинам бор» бўлими.
  late bool _have = widget.openPublishOnStart;
  YukLocalTypeChip _chip = YukLocalTypeChip.all;
  bool _onlyFree = false;

  /// Матн қидируви (эга 2026-12-20 «юк ташишда қидирув бўлгани яхши-ку») — чиплар
  /// билан бирга; бўлим алмашганда тозаланади (машина / юк эълони — бошқа майдонлар).
  final _searchCtrl = TextEditingController();
  String _query = '';

  static const _geoModule = 'yuk_local';

  /// D-GEO-6: аввал туман, вилоят — тугма билан (танлов сақланади).
  GeoScope _scope = GeoContext.scopeFor(_geoModule);
  String _catalogKey = '';
  String _cargoKey = '';
  bool _highlightDone = false;

  /// Меҳмон (телефонсиз): рўйхат сервердан ПИИсиз (`listYukLocalPublic`); қўнғироқ,
  /// рақам ва эълон — рўйхатдан ўтгач (эга 2026-12-20 «розиман»).
  bool get _isGuest => widget.ownerId.isEmpty;
  bool get _hasSearcherGps => _userLat != null && _userLng != null;
  DateTime get _now => widget.debugNow ?? DateTime.now();

  /// Туман даражасида GPS бўлса — вилоят туманлари ҳам сўралади: қўшни туман
  /// ҳайдовчиси радиуси етса кўринади ([YukLocalRanking.keepForDistrict]).
  GeoScope get _queryScope {
    if (_scope.level == GeoLevel.district && _hasSearcherGps && _scope.area.regionId.trim().isNotEmpty) {
      return _scope.copyWith(level: GeoLevel.region);
    }
    return _scope;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① яқиндаги машиналар ② қидирув (бу ерда фойдали) ③ «Машинам бор».
    avaGuideEnter(context, AvaGuideSections.yukLocal, actions: {AvaGuideActions.add: () => _openDriverSheet(null)});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _isGpsError(_error)) ensureGps();
  }

  void _markMineLoaded() {
    if (!_mineLoaded.isCompleted) _mineLoaded.complete();
  }

  void _logError(String action, Object e) {
    debugPrint(jsonEncode({
      'action': action,
      'result': 'error',
      'errorCode': '${action.toUpperCase()}_${e is FirebaseException ? e.code : e.runtimeType}',
    }));
  }

  Future<void> _bootstrap() async {
    unawaited(ensureGps());
    _subscribeCatalog();
    if (_isGuest) {
      _markMineLoaded();
      return;
    }
    _mineSub = _repo.watchMine(widget.ownerId).listen(
      (list) {
        if (!mounted) return;
        setState(() {
          _mine = list;
          _recompute();
        });
        _markMineLoaded();
        _maybeOpenHighlight();
      },
      onError: (Object e, StackTrace st) {
        _markMineLoaded();
        _logError('yukLocalWatchMine', e);
      },
    );
    _myCargoSub = _repo.watchMyCargo(widget.ownerId).listen(
      (list) {
        if (mounted) setState(() => _myCargo = list);
      },
      onError: (Object e, StackTrace st) => _logError('yukLocalWatchMyCargo', e),
    );
    if (_have) _subscribeCargo();
    if (widget.openPublishOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openPublish());
      });
    }
  }

  /// Каталог — доира ўзгарганда қайта уланади. Меҳмонга — бир марта сервердан.
  void _subscribeCatalog() {
    final q = _queryScope;
    if (q.key == _catalogKey && (_sub != null || _isGuest)) return;
    _catalogKey = q.key;
    if (_isGuest) {
      unawaited(_loadGuest(q));
      return;
    }
    _sub?.cancel();
    _sub = _repo.watchScoped(q).listen(
      (list) {
        if (!mounted) return;
        setState(() {
          _raw = list;
          _loadingList = false;
          if (_error == 'yuk_load_error') _error = null;
          _recompute();
        });
        _maybeOpenHighlight();
      },
      onError: (Object e) {
        _logError('yukLocalWatchCatalog', e);
        if (!mounted) return;
        setState(() {
          _loadingList = false;
          _error = 'yuk_load_error';
        });
      },
    );
  }

  Future<void> _loadGuest(GeoScope q) async {
    try {
      final list = await _repo.listPublic(q);
      if (!mounted || q.key != _catalogKey) return;
      setState(() {
        _raw = list;
        _loadingList = false;
        if (_error == 'yuk_load_error') _error = null;
        _recompute();
      });
    } catch (e) {
      _logError('yukLocalListPublic', e);
      if (!mounted) return;
      setState(() {
        _loadingList = false;
        _error = 'yuk_load_error';
      });
    }
  }

  /// Юк эълонлари — фақат «Машинам бор» биринчи очилганда (ўқиш тежалади, 37-банд).
  void _subscribeCargo() {
    if (_isGuest) return;
    final q = _scope;
    if (_cargoSub != null && q.key == _cargoKey) return;
    _cargoKey = q.key;
    _cargoSub?.cancel();
    _cargoSub = _repo.watchCargoScoped(q).listen(
      (list) {
        if (mounted) {
          setState(() {
            _cargo = list;
            _loadingCargo = false;
          });
        }
      },
      onError: (Object e) {
        _logError('yukLocalWatchCargo', e);
        if (mounted) setState(() => _loadingCargo = false);
      },
    );
  }

  void _setScope(GeoScope s) {
    setState(() {
      _scope = s;
      _recompute();
    });
    _subscribeCatalog();
    if (_cargoSub != null) _subscribeCargo();
  }

  void _setHave(bool have) {
    if (have == _have) return;
    _searchCtrl.clear();
    setState(() {
      _have = have;
      _query = '';
    });
    if (have) _subscribeCargo();
  }

  bool _isGpsError(String? key) => _isGpsHardError(key) || key == 'yuk_local_gps_timeout';

  bool _isGpsHardError(String? key) =>
      key == 'yuk_local_need_gps' || key == 'yuk_local_gps_settings' || key == 'yuk_local_gps_disabled';

  void _setNoGps(String error) {
    setState(() {
      _loadingGps = false;
      _userLat = null;
      _userLng = null;
      _error = error;
      _recompute();
    });
  }

  /// Қидирувчи GPS — масофа бўйича саралаш учун. Йўқ бўлса рўйхат масофасиз қолади.
  Future<void> ensureGps() async {
    if (!mounted) return;
    final dc = widget.debugCoords;
    if (dc != null) {
      setState(() {
        _userLat = dc.lat;
        _userLng = dc.lng;
        _loadingGps = false;
        _recompute();
      });
      if (!_gpsPromptDone.isCompleted) _gpsPromptDone.complete();
      _subscribeCatalog();
      return;
    }
    setState(() => _loadingGps = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) _setNoGps('yuk_local_gps_disabled');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (!_gpsPromptDone.isCompleted) _gpsPromptDone.complete();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (mounted) {
          _setNoGps(perm == LocationPermission.deniedForever ? 'yuk_local_gps_settings' : 'yuk_local_need_gps');
        }
        return;
      }
      final coords = await const LocationService().getCurrentCoords();
      if (!mounted) return;
      setState(() {
        _userLat = coords.lat;
        _userLng = coords.lng;
        _loadingGps = false;
        if (_isGpsError(_error)) _error = null;
        _recompute();
      });
    } on LocationException catch (e) {
      if (mounted) {
        _setNoGps(switch (e.kind) {
          LocationErrorKind.permissionDenied => 'yuk_local_gps_settings',
          LocationErrorKind.serviceDisabled => 'yuk_local_gps_disabled',
          LocationErrorKind.timeout => 'yuk_local_gps_timeout',
          LocationErrorKind.lookupFailed => 'yuk_local_gps_timeout',
        });
      }
    } catch (_) {
      if (mounted) _setNoGps('yuk_local_gps_timeout');
    } finally {
      if (!_gpsPromptDone.isCompleted) _gpsPromptDone.complete();
      if (mounted) _subscribeCatalog();
    }
  }

  Future<void> _enableGpsCta() async {
    final key = _error;
    if (key == 'yuk_local_gps_disabled') {
      await Geolocator.openLocationSettings();
    } else if (key == 'yuk_local_gps_settings') {
      await Geolocator.openAppSettings();
    }
    if (mounted) await ensureGps();
  }

  void _recompute() {
    final lat = _userLat;
    final lng = _userLng;
    final now = _now;
    final all = lat != null && lng != null
        ? _ranker.rank(drivers: _raw, userLat: lat, userLng: lng, now: now, onlyWorking: false)
        : _ranker.listWithoutGps(drivers: _raw, now: now, onlyWorking: false);
    final scoped =
        _scope.level == GeoLevel.district ? YukLocalRanking.keepForDistrict(all, _scope.area.districtId) : all;
    final others = scoped.where((r) => !_isMine(r.driver)).toList();
    _working = others.where((r) => r.driver.isWithinWorkHours(now)).toList();
    _offHours = [
      for (final r in others)
        if (!r.driver.isWithinWorkHours(now)) r.driver,
    ];
  }

  void _maybeOpenHighlight() {
    final id = (widget.highlightListingId ?? '').trim();
    if (_highlightDone || id.isEmpty || !mounted) return;
    YukLocalDriverRanked? row;
    for (final m in _mine) {
      if (m.id == id) row = _rankMine(m);
    }
    for (final r in _working) {
      if (row == null && r.driver.id == id) row = r;
    }
    if (row == null) return;
    _highlightDone = true;
    final found = row;
    if (_isMine(found.driver) && !_have) _setHave(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openDetails(found));
    });
  }

  YukLocalDriverRanked _rankMine(YukLocalDriver mine) {
    final lat = _userLat;
    final lng = _userLng;
    final known = lat != null && lng != null && mine.hasGps;
    if (!known) {
      return YukLocalDriverRanked(
          driver: mine, straightKm: 0, roadKm: 0, etaMinutes: 0, inRadius: true, distanceKnown: false);
    }
    final straight = const GeoMathService().haversineKm(lat, lng, mine.lat!, mine.lng!);
    final road = straight * YukLocalRanking.roadFactor;
    return YukLocalDriverRanked(
      driver: mine,
      straightKm: straight,
      roadKm: road,
      etaMinutes: (road / YukLocalRanking.avgSpeedKmh * 60).ceil().clamp(1, 999),
      inRadius: mine.coversDistance(straight),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _mineSub?.cancel();
    _cargoSub?.cancel();
    _myCargoSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _needRegister() {
    final cb = widget.onRegister;
    if (cb != null) {
      cb();
    } else {
      _snack(context.tr('yuk_lc_guest_need'));
    }
  }

  /// «＋» → «Юк ташувчи»: ҲАР ДОИМ янги эълон; GPS рухсат диалоги тугашини кутади.
  Future<void> _openPublish() async {
    try {
      await _gpsPromptDone.future.timeout(const Duration(seconds: 30));
    } catch (_) {
      // Вақт тугади — барибир варақ очилади.
    }
    if (mounted) await _openDriverSheet(null);
  }

  Future<void> _openDriverSheet(YukLocalDriver? initial) async {
    if (_isGuest) {
      _needRegister();
      return;
    }
    if (initial == null) {
      // 10 та фаол эълон чегараси (эга 2026-10-31). Сервер ҳам текширади.
      try {
        await _mineLoaded.future.timeout(const Duration(seconds: 5));
      } catch (_) {}
      if (!mounted) return;
      if (!YukLocalSchedule.canAddListing(_mine.map((d) => d.expiresAt))) {
        _snack(context.tr('yuk_local_limit_reached').replaceAll('{n}', '${YukLocalSchedule.maxActiveListings}'));
        return;
      }
    }
    final ok = await showYukLocalDriverSheet(
      context: context,
      ownerId: widget.ownerId,
      ownerName: widget.ownerName,
      ownerPhone: widget.ownerPhone,
      initial: initial,
      repository: widget.repository,
    );
    if (ok == true && mounted) {
      _snack(context.tr(initial == null ? 'yuk_local_published_ok' : 'yuk_local_saved_ok'));
      await ensureGps();
    }
  }

  Future<void> _openCargoSheet() async {
    if (_isGuest) {
      _needRegister();
      return;
    }
    final ok = await showYukLocalCargoSheet(
      context: context,
      ownerName: widget.ownerName,
      repository: widget.repository,
    );
    if (ok == true && mounted) _snack(context.tr('yuk_lc_cargo_ok'));
  }

  Future<void> _renew(YukLocalDriver d) async {
    try {
      final until = await _repo.renewListing(d.id);
      debugPrint(jsonEncode({'action': 'yukLocalRenew', 'listingId': d.id, 'result': 'ok'}));
      if (!mounted) return;
      _snack(until == null
          ? context.tr('yuk_local_renewed_ok')
          : context.tr('yuk_local_renewed_until').replaceAll('{date}', _dateLabel(until)));
    } catch (e) {
      final code = e is FirebaseFunctionsException ? e.code : '${e.runtimeType}';
      final reason =
          e is FirebaseFunctionsException && e.details is Map ? '${(e.details as Map)['code'] ?? ''}' : '';
      debugPrint(jsonEncode({
        'action': 'yukLocalRenew',
        'listingId': d.id,
        'result': 'error',
        'errorCode': reason.isNotEmpty ? reason : 'YUK_LOCAL_RENEW_$code',
      }));
      if (!mounted) return;
      _snack(switch (reason) {
        'YUK_RENEW_TOO_EARLY' => context.tr('yuk_local_renew_too_early'),
        'YUK_ACTIVE_LIMIT' =>
          context.tr('yuk_local_limit_reached').replaceAll('{n}', '${YukLocalSchedule.maxActiveListings}'),
        _ => context.tr('yuk_local_renew_fail'),
      });
    }
  }

  String _dateLabel(DateTime d) {
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(l.day)}.${two(l.month)}.${l.year}';
  }

  Future<bool> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('yuk_local_delete')),
        content: Text(context.tr('yuk_local_delete_confirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('cancel'))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('yuk_local_delete'), style: TextStyle(color: context.ava.danger)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteMine(YukLocalDriver mine) async {
    if (_isGuest || !await _confirmDelete()) return;
    try {
      await _repo.deleteMine(mine.id);
      if (mounted) _snack(context.tr('yuk_local_deleted_ok'));
    } catch (e) {
      _logError('yukLocalDelete', e);
      if (mounted) _snack(context.tr('yuk_local_delete_fail'));
    }
  }

  Future<void> _deleteCargo(YukListing item) async {
    if (_isGuest || !await _confirmDelete()) return;
    try {
      await _repo.deleteCargo(item.id);
      if (mounted) _snack(context.tr('yuk_lc_cargo_deleted'));
    } catch (e) {
      _logError('yukLocalCargoDelete', e);
      if (mounted) _snack(context.tr('yuk_local_delete_fail'));
    }
  }

  Future<void> _call(YukLocalDriver d) async {
    if (_isGuest) {
      _needRegister();
      return;
    }
    if (_isMine(d)) {
      _snack(context.tr('yuk_local_own_card'));
      return;
    }
    final ok = await callPhone(d.phone.isNotEmpty ? d.phone : d.ownerId);
    if (!ok && mounted) _snack(context.tr('yuk_call_fail'));
  }

  Future<void> _callCargo(YukListing item) async {
    final ok = await callPhone(item.phone.isNotEmpty ? item.phone : item.ownerId);
    if (!ok && mounted) _snack(context.tr('yuk_call_fail'));
  }

  /// Картага босилганда — тўлиқ маълумот ва асосий амаллар.
  Future<void> _openDetails(YukLocalDriverRanked row) async {
    final d = row.driver;
    final mine = _isMine(d);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AvaLight.bg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetCtx) {
        final c = sheetCtx.ava;
        void run(VoidCallback action) {
          Navigator.of(sheetCtx).pop();
          action();
        }

        final vehicle = context.tr(yukVehicleLabelKey(d.vehicleType));
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                    width: 40, height: 4, decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(99))),
              ),
              const SizedBox(height: 14),
              Text(d.plateNumber.isEmpty ? vehicle : '$vehicle · ${d.plateNumber}',
                  style: TextStyle(color: c.ink, fontSize: YukLocalText.s16, fontWeight: FontWeight.w800)),
              if (d.ownerName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(d.ownerName, style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
                ),
              const SizedBox(height: 14),
              if (d.locationLabel.isNotEmpty) _detailRow(context.tr('yuk_local_now'), d.locationLabel),
              if (row.distanceKnown) ...[
                _detailRow(context.tr('yuk_local_to_you'),
                    context.tr('yuk_lc_km').replaceAll('{n}', yukLocalKm(row.roadKm))),
                _detailRow(context.tr('yuk_local_eta'),
                    context.tr('yuk_lc_min').replaceAll('{n}', '${row.etaMinutes}')),
              ],
              _detailRow(
                context.tr('yuk_capacity'),
                d.capacityKg > 0 ? '${formatPrice(d.capacityKg)}${context.tr('yuk_kg_short')}' : '—',
              ),
              if (d.bodyLengthM > 0 || d.bodyWidthM > 0 || d.bodyHeightM > 0)
                _detailRow(context.tr('yuk_local_body'), _body(d)),
              _detailRow(context.tr('yuk_local_radius_title'), yukLocalRadiusLabel(context, d.acceptRadiusKm)),
              _detailRow(
                context.tr('yuk_local_work_hours'),
                '${YukLocalSchedule.formatMinutes(d.workStartMinutes)} – ${YukLocalSchedule.formatMinutes(d.workEndMinutes)}',
              ),
              if (mine && d.expiresAt != null) _detailRow(context.tr('yuk_local_expires'), _expiresLabel(d.expiresAt!)),
              if (row.distanceKnown)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    context.tr('yuk_lc_note').replaceAll('{to}', yukLocalRadiusLabel(context, d.acceptRadiusKm)),
                    style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12),
                  ),
                ),
              const SizedBox(height: 4),
              if (mine && YukLocalSchedule.canRenew(d.expiresAt)) ...[
                FilledButton(
                  key: const ValueKey('yuk_local_renew_btn'),
                  onPressed: () => run(() => _renew(d)),
                                    child: Text(context.tr('yuk_local_renew')),
                ),
                const SizedBox(height: 8),
              ],
              if (!mine)
                FilledButton.icon(
                  key: const ValueKey('yuk_local_detail_call'),
                  onPressed: () => run(() => _call(d)),
                  style: FilledButton.styleFrom(
                      backgroundColor: c.ok, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(44)),
                  icon: const Icon(Icons.call_rounded, size: 18),
                  label: Text(context.tr(_isGuest ? 'yuk_lc_guest_need' : 'yuk_ic_call_btn'),
                      textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
                )
              else
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                        onPressed: () => run(() => _openDriverSheet(d)), child: Text(context.tr('edit'))),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => run(() => _deleteMine(d)),
                      style: OutlinedButton.styleFrom(foregroundColor: c.danger),
                      child: Text(context.tr('yuk_local_delete')),
                    ),
                  ),
                ]),
            ]),
          ),
        );
      },
    );
  }

  Widget _detailRow(String k, String v) {
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: Text(k, style: TextStyle(color: c.ink2, fontSize: YukLocalText.s13))),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: Text(v,
              textAlign: TextAlign.right,
              style: TextStyle(color: c.ink, fontSize: YukLocalText.s13, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  bool _isMine(YukLocalDriver d) => !_isGuest && phonesMatch(widget.ownerId, d.ownerId);

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  String _expiresLabel(DateTime exp) {
    if (exp.isBefore(DateTime.now())) return context.tr('yuk_local_expired');
    final days = exp.difference(DateTime.now()).inDays;
    if (days <= 0) return context.tr('yuk_local_expires_soon');
    return context.tr('yuk_days_left').replaceAll('{n}', '$days');
  }

  String _body(YukLocalDriver d) {
    String f(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    return context.trMsg('taxi_misc_body_dims',
        params: {'l': f(d.bodyLengthM), 'w': f(d.bodyWidthM), 'h': f(d.bodyHeightM)});
  }

  // ─── Кўриниш ──────────────────────────────────────────────────────────────

  Widget _pad(Widget child, {double top = 0, double bottom = 8}) =>
      Padding(padding: EdgeInsets.fromLTRB(16, top, 16, bottom), child: child);

  Widget _gpsHint() {
    final c = context.ava;
    avaGuideTip(context, AvaGuideSections.yukLocal, AvaGuideTriggers.ylGps);
    return _pad(
      Row(children: [
        Expanded(
          child: Text(context.tr('yuk_local_gps_hint'), style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
        ),
        TextButton(onPressed: _enableGpsCta, child: Text(context.tr('yuk_local_open_gps_settings'))),
      ]),
    );
  }

  Widget _tierBar() => GeoTierBar(moduleId: _geoModule, scope: _scope, onChanged: _setScope);

  VoidCallback? get _seeRegion => _scope.level == GeoLevel.district
      ? () => _setScope(_scope.copyWith(level: GeoLevel.region))
      : null;

  Widget _emptyState(YukLocalEmptyState s) {
    switch (s.kind) {
      case YukLocalEmptyKind.offHours:
        final t = s.nextStartMinutes;
        return YukLocalEmptyCard(
          key: const ValueKey('yuk_lc_empty_night'),
          icon: Icons.nightlight_round,
          title: context.tr('yuk_lc_empty_night_title'),
          body: t == null
              ? context.tr('yuk_lc_empty_match_body')
              : context.tr('yuk_lc_empty_night_body').replaceAll('{time}', YukLocalSchedule.formatMinutes(t)),
          actionLabel: _seeRegion == null ? null : context.tr('yuk_lc_see_region'),
          onAction: _seeRegion,
        );
      case YukLocalEmptyKind.noSearchMatch:
        return YukLocalEmptyCard(
          key: const ValueKey('yuk_lc_empty_search'),
          icon: Icons.search_off_rounded,
          title: context.tr('yuk_local_search_empty'),
          actionLabel: context.tr('yuk_local_search_clear'),
          onAction: _clearSearch,
        );
      case YukLocalEmptyKind.noMatch:
        return YukLocalEmptyCard(
          key: const ValueKey('yuk_lc_empty_match'),
          icon: Icons.filter_alt_off_rounded,
          title: context.tr('yuk_lc_empty_match_title'),
          body: context.tr('yuk_lc_empty_match_body'),
        );
      case YukLocalEmptyKind.noListings:
      case YukLocalEmptyKind.none:
        final district = _scope.level == GeoLevel.district;
        return YukLocalEmptyCard(
          key: const ValueKey('yuk_lc_empty_none'),
          icon: Icons.local_shipping_outlined,
          title: context.tr(district ? 'yuk_lc_empty_none_title' : 'yuk_lc_empty_region_title'),
          body: district ? context.tr('yuk_lc_empty_none_body') : null,
          actionLabel: district ? context.tr('yuk_lc_see_region') : null,
          onAction: _seeRegion,
          footnote: context.tr('yuk_lc_owner_hint'),
          onFootnote: () => _setHave(true),
        );
    }
  }

  Widget _cargoCta() {
    final c = context.ava;
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.warn.withValues(alpha: 0.5))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('yuk_lc_cargo_cta'),
        onTap: _openCargoSheet,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Icon(Icons.inventory_2_rounded, color: c.warn, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('yuk_lc_cargo_cta'),
                    style: TextStyle(color: c.ink, fontSize: YukLocalText.s15, fontWeight: FontWeight.w800)),
                Text(context.tr('yuk_lc_cargo_cta_sub'), style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12)),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: c.ink2),
          ]),
        ),
      ),
    );
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _query = '');
  }

  /// Ихчам (40 px) қидирув қатори — сегмент/чиплар остида, эски катта сарлавҳасиз.
  Widget _searchField(String hintKey) {
    final c = context.ava;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c.line),
    );
    return _pad(
      SizedBox(
        height: 40,
        child: TextField(
          key: const ValueKey('yuk_lc_search'),
          controller: _searchCtrl,
          textInputAction: TextInputAction.search,
          style: TextStyle(color: c.ink, fontSize: YukLocalText.s13),
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: c.surface,
            hintText: context.tr(hintKey),
            hintStyle: TextStyle(color: c.ink2, fontSize: YukLocalText.s13),
            prefixIcon: Icon(Icons.search_rounded, size: 20, color: c.ink2),
            prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: context.tr('yuk_local_search_clear'),
                    icon: Icon(Icons.close_rounded, size: 18, color: c.ink2),
                    onPressed: _clearSearch,
                  ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            border: border,
            enabledBorder: border,
            focusedBorder: border.copyWith(borderSide: BorderSide(color: c.brand, width: 1.4)),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String key) => _pad(
        Text(context.tr(key),
            style: TextStyle(color: context.ava.ink, fontSize: YukLocalText.s15, fontWeight: FontWeight.w800)),
        top: 8,
      );

  List<Widget> _needTab() {
    final c = context.ava;
    final loading = _loadingList || (_loadingGps && !_hasSearcherGps && _raw.isEmpty);
    final visible = YukLocalListFilter.apply(
      _working,
      chip: _chip,
      onlyFree: _onlyFree,
      query: _query,
      vehicleLabel: (code) => context.tr(yukVehicleLabelKey(code)),
    );
    final empty = YukLocalListFilter.resolve(
      workingCount: _working.length,
      visibleCount: visible.length,
      offHours: _offHours,
      searching: _query.trim().isNotEmpty,
      now: _now,
    );
    final myCargo = _myCargo.where((x) => x.isActive && !x.isExpired()).toList();
    return [
      SliverToBoxAdapter(child: _tierBar()),
      SliverToBoxAdapter(
        child: _pad(YukLocalTypeChips(
          chips: YukLocalTypeChip.values,
          selected: _chip,
          onSelected: (ch) => setState(() => _chip = ch),
        )),
      ),
      SliverToBoxAdapter(
          child: AvaGuideSpot(id: AvaGuideSpots.ylSearch, radius: 12, child: _searchField('yuk_local_search_hint'))),
      if (!_hasSearcherGps && !_loadingGps) SliverToBoxAdapter(child: _gpsHint()),
      SliverToBoxAdapter(
        child: AvaGuideSpot(id: AvaGuideSpots.ylIntro, radius: 12, child: _pad(Row(children: [
          Expanded(
            child: Text(
              context.tr('yuk_lc_count').replaceAll('{n}', '${visible.length}'),
              key: const ValueKey('yuk_lc_count'),
              style: TextStyle(color: c.ink2, fontSize: YukLocalText.s12),
            ),
          ),
          InkWell(
            key: const ValueKey('yuk_lc_now_free'),
            onTap: () => setState(() => _onlyFree = !_onlyFree),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                height: 24,
                child: FittedBox(
                  child: Switch(
                    value: _onlyFree,
                    activeTrackColor: c.ok,
                    onChanged: (v) => setState(() => _onlyFree = v),
                  ),
                ),
              ),
              Text(context.tr('yuk_lc_now_free'),
                  style: TextStyle(color: c.ink, fontSize: YukLocalText.s12, fontWeight: FontWeight.w600)),
            ]),
          ),
        ]))),
      ),
      if (_error == 'yuk_load_error')
        SliverToBoxAdapter(
          child: _pad(Text(context.tr('yuk_load_error'), style: TextStyle(color: c.danger, fontSize: YukLocalText.s13))),
        ),
      if (loading)
        const SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
        )
      else if (visible.isEmpty)
        SliverToBoxAdapter(child: _pad(_emptyState(empty)))
      else
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (_, i) {
            final row = visible[i];
            return _pad(
              YukLocalTruckCard(
                row: row,
                mine: false,
                onCall: () => _call(row.driver),
                onDetails: () => _openDetails(row),
                onEdit: () {},
                onDelete: () {},
              ),
            );
          },
        ),
      SliverToBoxAdapter(child: _pad(_cargoCta(), top: 4)),
      if (myCargo.isNotEmpty) ...[
        SliverToBoxAdapter(child: _sectionTitle('yuk_lc_my_cargo')),
        for (final item in myCargo)
          SliverToBoxAdapter(
            child: _pad(YukLocalCargoCard(
              item: item,
              mine: true,
              distanceKm: null,
              onCall: () {},
              onDelete: () => _deleteCargo(item),
            )),
          ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }

  double? _cargoDistance(YukListing item) {
    final lat = _userLat;
    final lng = _userLng;
    if (lat == null || lng == null || item.fromLat == null || item.fromLng == null) return null;
    return const GeoMathService().haversineKm(lat, lng, item.fromLat!, item.fromLng!) * YukLocalRanking.roadFactor;
  }

  List<Widget> _haveTab() {
    if (_isGuest) {
      return [
        SliverToBoxAdapter(
          child: _pad(
            YukLocalEmptyCard(
              key: const ValueKey('yuk_local_guest_message'),
              icon: Icons.lock_outline_rounded,
              title: context.tr('yuk_lc_guest_need'),
              actionLabel: widget.onRegister == null ? null : context.tr('yuk_local_guest_cta'),
              onAction: widget.onRegister,
            ),
            top: 4,
          ),
        ),
      ];
    }
    final now = _now;
    final allCargo = _cargo
        .where((x) =>
            x.isActive && !x.isDemo && !x.isExpired(now) && !x.departed(now) && !phonesMatch(widget.ownerId, x.ownerId))
        .toList();
    final cargo = allCargo.where((x) => yukLocalCargoMatchesQuery(_query, x)).toList();
    if (_hasSearcherGps) {
      cargo.sort((a, b) => (_cargoDistance(a) ?? 1e9).compareTo(_cargoDistance(b) ?? 1e9));
    }
    // Бўлим йўриқномаси (G2): ўз эълонида «Узайтириш» кўринди — бир марта маслаҳат.
    if (_mine.any((m) => YukLocalSchedule.canRenew(m.expiresAt))) {
      avaGuideTip(context, AvaGuideSections.yukLocal, AvaGuideTriggers.ylExpiring);
    }
    return [
      if (_mine.isNotEmpty) ...[
        SliverToBoxAdapter(child: _sectionTitle('yuk_lc_my_cars')),
        for (final m in _mine)
          SliverToBoxAdapter(
            child: _pad(YukLocalTruckCard(
              row: _rankMine(m),
              mine: true,
              onCall: () => _call(m),
              onDetails: () => _openDetails(_rankMine(m)),
              onEdit: () => _openDriverSheet(m),
              onDelete: () => _deleteMine(m),
              onRenew: YukLocalSchedule.canRenew(m.expiresAt) ? () => _renew(m) : null,
            )),
          ),
      ],
      SliverToBoxAdapter(
        child: _pad(
          FilledButton.icon(
            key: const ValueKey('yuk_local_add_btn'),
            onPressed: () => _openDriverSheet(null),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(46),
            ),
            icon: const Icon(Icons.add_rounded),
            label: Text(context.tr('yuk_lc_add_car'),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: YukLocalText.s15)),
          ),
          top: 4,
        ),
      ),
      SliverToBoxAdapter(child: _sectionTitle('yuk_lc_cargo_list')),
      SliverToBoxAdapter(child: _tierBar()),
      if (allCargo.isNotEmpty || _query.isNotEmpty)
        SliverToBoxAdapter(child: _searchField('yuk_lc_cargo_search_hint')),
      if (_loadingCargo)
        const SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        )
      else if (cargo.isEmpty && allCargo.isNotEmpty)
        SliverToBoxAdapter(
          child: _pad(YukLocalEmptyCard(
            key: const ValueKey('yuk_lc_empty_search'),
            icon: Icons.search_off_rounded,
            title: context.tr('yuk_local_search_empty'),
            actionLabel: context.tr('yuk_local_search_clear'),
            onAction: _clearSearch,
          )),
        )
      else if (cargo.isEmpty)
        SliverToBoxAdapter(
          child: _pad(YukLocalEmptyCard(
            key: const ValueKey('yuk_lc_cargo_empty'),
            icon: Icons.inventory_2_outlined,
            title: context.tr('yuk_lc_cargo_empty'),
          )),
        )
      else
        SliverList.builder(
          itemCount: cargo.length,
          itemBuilder: (_, i) => _pad(YukLocalCargoCard(
            item: cargo[i],
            mine: false,
            distanceKm: _cargoDistance(cargo[i]),
            onCall: () => _callCargo(cargo[i]),
            onDelete: () {},
          )),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [
        SliverToBoxAdapter(
          child: AvaGuideSpot(
              id: AvaGuideSpots.ylAdd,
              radius: 12,
              child: _pad(YukLocalSegment(haveSelected: _have, onChanged: _setHave), top: 8)),
        ),
        ...(_have ? _haveTab() : _needTab()),
      ],
    );
  }
}
