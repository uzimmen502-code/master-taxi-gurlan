import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_tier_bar.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/catalog_search.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../services/geo_math_service.dart';
import '../../../services/location_service.dart';
import '../models/yuk_local_driver.dart';
import '../repositories/yuk_local_drivers_repository.dart';
import '../yuk_accept_radius.dart';
import '../yuk_local_ranking.dart';
import '../yuk_local_schedule.dart';
import '../../yuk_shared/yuk_vehicle_types.dart';
import 'yuk_local_driver_sheet.dart';
import '../../../core/theme/ava_tokens.dart';

/// Туман ичида юк қатнови — жойлашув + иш вақти (онлайн йўқ).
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
  });

  /// Пуш ёки бош саҳифа қатори: шу эълон юклангач детали бир марта очилади.
  final String? highlightListingId;

  /// Меҳмон (телефонсиз) «Кабинет»га ўтиш тугмаси. `null` — тугма йўқ.
  final VoidCallback? onRegister;

  /// «＋» → «Юк ташувчи»: экран очилиши билан эълон варағи (эга, 2026-10-19 —
  /// экрандаги алоҳида «Эълон бериш» тугмаси олиб ташланди, функцияси «＋» га кўчган).
  /// Доим янги эълон (бир нечта эълон рухсат); GPS рухсат диалогидан кейин очилади.
  final bool openPublishOnStart;

  final String ownerId;
  final String ownerName;
  final String ownerPhone;

  /// Тест/намуна учун: сохта репозиторий ва қидирувчи координатаси (GPS сўралмайди).
  final YukLocalDriversRepository? repository;
  final ({double lat, double lng})? debugCoords;

  @override
  State<YukLocalNearbyPanel> createState() => YukLocalNearbyPanelState();
}

class YukLocalNearbyPanelState extends State<YukLocalNearbyPanel>
    with WidgetsBindingObserver {
  static const _muted = AvaLight.ink2;
  static const _accent = AvaLight.brand;
  static const _green = AvaLight.ok;

  // `late` — меҳмон ҳолатида Firestore'га умуман мурожаат қилинмайди.
  late final _repo = widget.repository ?? YukLocalDriversRepository();
  final _ranker = YukLocalRanking();
  final _searchCtrl = TextEditingController();

  StreamSubscription<List<YukLocalDriver>>? _sub;
  StreamSubscription<List<YukLocalDriver>>? _mineSub;
  List<YukLocalDriver> _raw = [];
  List<YukLocalDriverRanked> _ranked = [];

  /// Ўз эълонлари — бир рақам остида бир нечта.
  List<YukLocalDriver> _mine = const [];

  /// Биринчи GPS рухсат сўрови тугади (рухсат берилди/рад этилди/хато) —
  /// «＋» варағи тизим диалоги устига очилмаслиги учун.
  final _gpsPromptDone = Completer<void>();
  double? _userLat;
  double? _userLng;
  bool _loadingGps = true;
  bool _loadingList = true;
  String? _error;
  String _query = '';

  static const _geoModule = 'yuk_local';

  /// D-GEO-6: аввал туман, вилоят — тугма билан (танлов сақланади).
  GeoScope _scope = GeoContext.scopeFor(_geoModule);

  /// Очиқ каталог сўровининг калити — фақат доира ўзгарса қайта уланади.
  String _catalogKey = '';

  /// GPS бор — масофа/ETA бўйича саралаш; йўқ бўлса танланган ҳудуд
  /// эълонлари масофасиз (3а-босқич; аввал рўйхат умуман ёпиқ эди).
  bool get _hasSearcherGps => _userLat != null && _userLng != null;

  /// Сервер сўрови доираси. Туман даражасида GPS бўлса — вилоят туманлари:
  /// қўшни туман ҳайдовчиси радиуси етса кўринади
  /// ([YukLocalRanking.keepForDistrict]). GPS йўқ — фақат туман.
  GeoScope get _queryScope {
    if (_scope.level == GeoLevel.district &&
        _hasSearcherGps &&
        _scope.area.regionId.trim().isNotEmpty) {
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
    if (state == AppLifecycleState.resumed && mounted && _isGpsError(_error)) {
      ensureGps();
    }
  }

  /// Меҳмон (телефонсиз): рўйхат ва рақамлар фақат рўйхатдан ўтганларга
  /// (эга қарори 2026-10-31, O-7; rules ҳам шуни талаб қилади).
  bool get _isGuest => widget.ownerId.isEmpty;

  /// [YukLocalNearbyPanel.highlightListingId] детали бир марта очилсин.
  bool _highlightDone = false;

  /// Ўз эълонларининг биринчи жавоби келди (ёки хато) — 10 та фаол эълон
  /// чегарасини текширишдан олдин кутилади («＋» экран очилиши билан варақ очади).
  final _mineLoaded = Completer<void>();

  void _markMineLoaded() {
    if (!_mineLoaded.isCompleted) _mineLoaded.complete();
  }

  Future<void> _bootstrap() async {
    if (_isGuest) {
      _loadingList = false;
      _loadingGps = false;
      return;
    }
    // GPS рухсати диалоги рўйхат юкланишини блокламаслиги керак.
    unawaited(ensureGps());
    _subscribeCatalog();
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
      // Ўз эълонлари ўқилмаса ҳам оқим «unhandled» хато бермасин (рўйхат бўш қолади).
      onError: (Object e, StackTrace st) {
        _markMineLoaded();
        debugPrint(jsonEncode({
          'action': 'yukLocalWatchMine',
          'result': 'error',
          'errorCode': 'YUK_LOCAL_MINE_${e is FirebaseException ? e.code : e.runtimeType}',
        }));
      },
    );
    if (widget.openPublishOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openPublish());
      });
    }
  }

  void _markGpsPromptDone() {
    if (!_gpsPromptDone.isCompleted) _gpsPromptDone.complete();
  }

  /// Каталог оқими — [_queryScope] ўзгарганда (даража тугмаси ёки GPS
  /// пайдо бўлди/йўқолди) қайта уланади. Эски рўйхат янгиси келгунча
  /// қолади — экран «милтилламайди».
  void _subscribeCatalog() {
    final q = _queryScope;
    if (_sub != null && q.key == _catalogKey) return;
    _catalogKey = q.key;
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
        debugPrint(jsonEncode({
          'action': 'yukLocalWatchCatalog',
          'result': 'error',
          'errorCode': 'YUK_LOCAL_LIST_${e is FirebaseException ? e.code : e.runtimeType}',
        }));
        if (!mounted) return;
        setState(() {
          _loadingList = false;
          _error = 'yuk_load_error';
        });
      },
    );
  }

  void _setScope(GeoScope s) {
    setState(() {
      _scope = s;
      _recompute();
    });
    _subscribeCatalog();
  }

  bool _isGpsError(String? key) =>
      _isGpsHardError(key) || key == 'yuk_local_gps_timeout';

  bool _isGpsHardError(String? key) =>
      key == 'yuk_local_need_gps' ||
      key == 'yuk_local_gps_settings' ||
      key == 'yuk_local_gps_disabled';

  /// Қидирувчи GPS — масофа бўйича саралаш учун. Йўқ бўлса рўйхат
  /// танланган ҳудуд бўйича масофасиз қолади.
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
      _markGpsPromptDone();
      _subscribeCatalog();
      return;
    }
    setState(() => _loadingGps = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        setState(() {
          _loadingGps = false;
          _userLat = null;
          _userLng = null;
          _error = 'yuk_local_gps_disabled';
          _recompute();
        });
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      // Рухсат диалоги ёпилди — координатани кутмасдан «＋» варағига йўл.
      _markGpsPromptDone();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() {
          _loadingGps = false;
          _userLat = null;
          _userLng = null;
          _error = perm == LocationPermission.deniedForever
              ? 'yuk_local_gps_settings'
              : 'yuk_local_need_gps';
          _recompute();
        });
        return;
      }
      final coords = await const LocationService().getCurrentCoords();
      if (!mounted) return;
      setState(() {
        _userLat = coords.lat;
        _userLng = coords.lng;
        _loadingGps = false;
        if (_isGpsError(_error)) {
          _error = null;
        }
        _recompute();
      });
    } on LocationException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingGps = false;
        _userLat = null;
        _userLng = null;
        _error = switch (e.kind) {
          LocationErrorKind.permissionDenied => 'yuk_local_gps_settings',
          LocationErrorKind.serviceDisabled => 'yuk_local_gps_disabled',
          LocationErrorKind.timeout => 'yuk_local_gps_timeout',
          LocationErrorKind.lookupFailed => 'yuk_local_gps_timeout',
        };
        _recompute();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingGps = false;
        _userLat = null;
        _userLng = null;
        _error = 'yuk_local_gps_timeout';
        _recompute();
      });
    } finally {
      // Хизмат ўчиқ / хато — диалог бўлмади, варақ кутиб қолмасин.
      _markGpsPromptDone();
      // GPS пайдо бўлди/йўқолди — сўров доираси ўзгариши мумкин.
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
    if (!mounted) return;
    await ensureGps();
  }

  void _recompute() {
    final lat = _userLat;
    final lng = _userLng;

    // GPS бор — масофа бўйича; йўқ — танланган ҳудуд эълонлари масофасиз.
    final all = lat != null && lng != null
        ? _ranker.rank(drivers: _raw, userLat: lat, userLng: lng)
        : _ranker.listWithoutGps(drivers: _raw);
    // Туман даражаси: шу туман + радиуси етадиган қўшни туман ҳайдовчиси.
    final others = _scope.level == GeoLevel.district
        ? YukLocalRanking.keepForDistrict(all, _scope.area.districtId)
        : all;

    if (_mine.isEmpty) {
      _ranked = others;
      return;
    }

    final withoutMine = others
        .where((r) => !phonesMatch(r.driver.ownerId, widget.ownerId))
        .toList();

    // Эга ЎЗ эълонларининг ҲАММАСИНИ кўради — муддати ўтганини ҳам (30 кун
    // ичида сервер ўчирмагунча): узайтириши ёки ўчириши учун (аудит O-3).
    _ranked = [
      for (final mine in _mine) _rankMine(mine, lat, lng),
      ...withoutMine,
    ];
  }

  /// [YukLocalNearbyPanel.highlightListingId]: эълон ўз рўйхатида ёки
  /// каталогда пайдо бўлгач детали бир марта очилади.
  void _maybeOpenHighlight() {
    final id = (widget.highlightListingId ?? '').trim();
    if (_highlightDone || id.isEmpty || !mounted) return;
    YukLocalDriverRanked? row;
    for (final r in _ranked) {
      if (r.driver.id == id) {
        row = r;
        break;
      }
    }
    if (row == null) return;
    _highlightDone = true;
    final found = row;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openDetails(found));
    });
  }

  YukLocalDriverRanked _rankMine(
    YukLocalDriver mine,
    double? lat,
    double? lng,
  ) {
    double straight = 0;
    double road = 0;
    var eta = 0;
    var inRadius = true;
    final known = lat != null && lng != null && mine.hasGps;
    if (known) {
      straight =
          const GeoMathService().haversineKm(lat, lng, mine.lat!, mine.lng!);
      road = straight * YukLocalRanking.roadFactor;
      eta = (road / YukLocalRanking.avgSpeedKmh * 60).ceil().clamp(1, 999);
      inRadius = mine.coversDistance(straight);
    }
    return YukLocalDriverRanked(
      driver: mine,
      straightKm: straight,
      roadKm: road,
      etaMinutes: eta,
      inRadius: inRadius,
      distanceKnown: known,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _mineSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Фақат шу табдаги (Туман ичида) эълонлар ичидан.
  List<YukLocalDriverRanked> _filtered(BuildContext context) {
    final q = _query.trim();
    if (q.isEmpty) return _ranked;
    return _ranked
        .where((row) => _matchesLocalQuery(context, row.driver, q))
        .toList();
  }

  bool _matchesLocalQuery(
    BuildContext context,
    YukLocalDriver d,
    String query,
  ) {
    final vehicleLabel = context.tr(yukVehicleLabelKey(d.vehicleType));
    final fields = <String>[
      d.ownerName,
      d.phone,
      d.plateNumber,
      d.locationLabel,
      vehicleLabel,
      d.vehicleType,
      if (d.capacityKg > 0) '${d.capacityKg.round()}',
    ];
    if (CatalogSearch.matches(query, fields)) return true;
    // Табиий substring (рақам / қисқа сўз): CatalogSearch сўз/stem га қаттиқроқ.
    final hay = fields.join(' ').toLowerCase();
    final tokens =
        query.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    return tokens.every((t) => hay.contains(t));
  }

  /// «＋» → «Юк ташувчи»: ҲАР ДОИМ янги эълон (бир рақамда бир нечта эълон рухсат,
  /// янги эълон очишнинг ягона йўли — «＋»; мавжудлари рўйхатда таҳрирланади).
  /// GPS рухсат диалоги тугашини (вақт чегараси билан) кутади — тизим диалоги
  /// варақ устига тушмасин.
  Future<void> _openPublish() async {
    try {
      await _gpsPromptDone.future.timeout(_gpsPromptTimeout);
    } catch (_) {
      // Вақт тугади ёки хато — барибир варақ очилади (аввалги хатти-ҳаракат).
    }
    if (!mounted) return;
    await _openDriverSheet(null);
  }

  /// Фойдаланувчи GPS рухсат диалогида ўйлаб туриши мумкин.
  static const _gpsPromptTimeout = Duration(seconds: 30);

  /// Мавжуд эълонни таҳрирлаш (фақат шу эълон ўзгаради).
  Future<void> _editAd(YukLocalDriver driver) => _openDriverSheet(driver);

  Future<void> _openDriverSheet(YukLocalDriver? initial) async {
    if (widget.ownerId.isEmpty) {
      _snack(context.tr('yuk_need_phone'));
      return;
    }
    if (initial == null) {
      // 10 та фаол эълон чегараси (эга 2026-10-31). Сервер ҳам текширади —
      // бу ерда форма тўлдирилгандан кейин эълон «йўқолиб» қолмаслиги учун.
      try {
        await _mineLoaded.future.timeout(const Duration(seconds: 5));
      } catch (_) {
        // Вақт тугади — сервер барибир текширади.
      }
      if (!mounted) return;
      if (!YukLocalSchedule.canAddListing(_mine.map((d) => d.expiresAt))) {
        _snack(context.tr('yuk_local_limit_reached').replaceAll(
            '{n}', '${YukLocalSchedule.maxActiveListings}'));
        return;
      }
    }
    final ok = await showYukLocalDriverSheet(
      context: context,
      ownerId: widget.ownerId,
      ownerName: widget.ownerName,
      ownerPhone: widget.ownerPhone,
      initial: initial,
    );
    if (ok == true && mounted) {
      // Аввал ҳеч қандай тасдиқ йўқ эди — иш вақтидан ташқари берилган эълон
      // рўйхатда кўринмаса, эга «жойланмади» деб қайта берарди (аудит P-2).
      _snack(context.tr(
        initial == null ? 'yuk_local_published_ok' : 'yuk_local_saved_ok',
      ));
      await ensureGps();
    }
  }

  /// «Узайтириш» (+30 кун, сервер ҳисоблайди).
  Future<void> _renew(YukLocalDriver d) async {
    try {
      final until = await _repo.renewListing(d.id);
      debugPrint(jsonEncode({
        'action': 'yukLocalRenew',
        'listingId': d.id,
        'result': 'ok',
      }));
      if (!mounted) return;
      _snack(until == null
          ? context.tr('yuk_local_renewed_ok')
          : context
              .tr('yuk_local_renewed_until')
              .replaceAll('{date}', _dateLabel(until)));
    } catch (e) {
      final code = e is FirebaseFunctionsException ? e.code : '${e.runtimeType}';
      final reason = e is FirebaseFunctionsException && e.details is Map
          ? '${(e.details as Map)['code'] ?? ''}'
          : '';
      debugPrint(jsonEncode({
        'action': 'yukLocalRenew',
        'listingId': d.id,
        'result': 'error',
        'errorCode': reason.isNotEmpty ? reason : 'YUK_LOCAL_RENEW_$code',
      }));
      if (!mounted) return;
      _snack(switch (reason) {
        'YUK_RENEW_TOO_EARLY' => context.tr('yuk_local_renew_too_early'),
        'YUK_ACTIVE_LIMIT' => context.tr('yuk_local_limit_reached').replaceAll(
            '{n}', '${YukLocalSchedule.maxActiveListings}'),
        _ => context.tr('yuk_local_renew_fail'),
      });
    }
  }

  String _dateLabel(DateTime d) {
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(l.day)}.${two(l.month)}.${l.year}';
  }

  Future<void> _deleteMine(YukLocalDriver mine) async {
    if (widget.ownerId.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AvaLight.surface,
        title: Text(
          context.tr('yuk_local_delete'),
          style: const TextStyle(color: AvaLight.ink),
        ),
        content: Text(
          context.tr('yuk_local_delete_confirm'),
          style: const TextStyle(color: AvaLight.ink2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              context.tr('yuk_local_delete'),
              style: const TextStyle(color: AvaLight.danger),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteMine(mine.id);
      if (!mounted) return;
      _snack(context.tr('yuk_local_deleted_ok'));
    } catch (e) {
      debugPrint(jsonEncode({
        'action': 'yukLocalDelete',
        'listingId': mine.id,
        'result': 'error',
        'errorCode': 'YUK_LOCAL_DELETE_${e is FirebaseException ? e.code : e.runtimeType}',
      }));
      if (!mounted) return;
      _snack(context.tr('yuk_local_delete_fail'));
    }
  }

  Future<void> _call(YukLocalDriver d) async {
    if (_isMine(d)) {
      _snack(context.tr('yuk_local_own_card'));
      return;
    }
    final ok = await callPhone(d.phone.isNotEmpty ? d.phone : d.ownerId);
    if (!ok && mounted) _snack(context.tr('yuk_call_fail'));
  }

  /// Картага босилганда — тўлиқ маълумот ва асосий амаллар.
  /// Рўйхат ихчам бўлиши учун кузов/қамров радиуси/тўғри масофа шу ерда.
  Future<void> _openDetails(YukLocalDriverRanked row) async {
    final d = row.driver;
    final mine = _isMine(d);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AvaLight.bg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        void run(VoidCallback action) {
          Navigator.of(sheetCtx).pop();
          action();
        }

        final vehicle = context.tr(yukVehicleLabelKey(d.vehicleType));
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AvaLight.line,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  d.plateNumber.isEmpty ? vehicle : '$vehicle · ${d.plateNumber}',
                  style: const TextStyle(
                    color: AvaLight.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (d.ownerName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    d.ownerName,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 14),
                _detailRow(
                  context.tr('yuk_local_now'),
                  d.locationLabel.isEmpty ? '—' : d.locationLabel,
                ),
                if (row.distanceKnown) ...[
                  _detailRow(
                    context.tr('yuk_local_to_you'),
                    context
                        .tr('yuk_local_radius_km')
                        .replaceAll('{n}', _km(row.roadKm)),
                  ),
                  _detailRow(
                    context.tr('yuk_local_eta'),
                    context
                        .tr('yuk_local_eta_min')
                        .replaceAll('{n}', '${row.etaMinutes}'),
                  ),
                ],
                _detailRow(
                  context.tr('yuk_capacity'),
                  d.capacityKg > 0
                      ? '${formatPrice(d.capacityKg)}${context.tr('yuk_kg_short')}'
                      : '—',
                ),
                _detailRow(context.tr('yuk_local_body'), _body(d)),
                _detailRow(
                  context.tr('yuk_local_radius_title'),
                  _radiusLabel(d.acceptRadiusKm),
                ),
                _detailRow(
                  context.tr('yuk_local_work_hours'),
                  '${YukLocalSchedule.formatMinutes(d.workStartMinutes)}'
                  ' – ${YukLocalSchedule.formatMinutes(d.workEndMinutes)}',
                ),
                if (!d.isDemo && d.expiresAt != null)
                  _detailRow(
                    context.tr('yuk_local_expires'),
                    _expiresLabel(d.expiresAt!),
                  ),
                if (!row.inRadius)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 6),
                    child: Text(
                      context.tr('yuk_local_out_of_radius'),
                      style: const TextStyle(
                        color: AvaLight.warn,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                if (mine && YukLocalSchedule.canRenew(d.expiresAt)) ...[
                  _MiniBtn(
                    key: const ValueKey('yuk_local_renew_btn'),
                    label: context.tr('yuk_local_renew'),
                    fg: AvaLight.brandInk,
                    border: _accent,
                    fill: _accent,
                    onTap: () => run(() => _renew(d)),
                  ),
                  const SizedBox(height: 8),
                ],
                if (!mine)
                  _MiniBtn(
                    label: context.tr('yuk_call'),
                    fg: AvaLight.brandInk,
                    border: _green,
                    fill: _green,
                    onTap: () => run(() => _call(d)),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _MiniBtn(
                          label: context.tr('edit'),
                          fg: AvaLight.ink,
                          border: _accent,
                          fill: AvaLight.ink2,
                          onTap: () => run(() => _editAd(d)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _MiniBtn(
                          label: context.tr('yuk_local_delete'),
                          fg: AvaLight.ink,
                          border: AvaLight.danger,
                          fill: AvaLight.dangerSoft,
                          onTap: () => run(() => _deleteMine(d)),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _detailRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            // Узун ёзувлар («Грузоподъёмность») иккига бўлинмаслиги учун
            // ном қиймату қаторидан кўпроқ жой олади.
            flex: 3,
            child: Text(
              k,
              style: const TextStyle(color: _muted, fontSize: 13),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AvaLight.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isMine(YukLocalDriver d) =>
      widget.ownerId.isNotEmpty &&
      phonesMatch(widget.ownerId, d.ownerId);

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _km(double v) {
    if (v < 10) return v.toStringAsFixed(1);
    return v.toStringAsFixed(0);
  }

  String _expiresLabel(DateTime exp) {
    if (exp.isBefore(DateTime.now())) return context.tr('yuk_local_expired');
    final days = exp.difference(DateTime.now()).inDays;
    if (days <= 0) return context.tr('yuk_local_expires_soon');
    return context.tr('yuk_days_left').replaceAll('{n}', '$days');
  }

  /// Ихчам картадаги ЯККА факт қатори: «300 кг · 4.8 км · 11 дақ».
  /// Жой номи, кузов, қамров радиуси ва тўғри масофа — деталь варағида. Жой
  /// номи картага сиғмай кесилади («Гурлан марк…»), кесилган матн эса фойда
  /// бермайди; масофа ва ETA «қанча яқин» саволига аллақачон жавоб беради.
  ///
  /// GPS йўқ ([YukLocalDriverRanked.distanceKnown] = false) — масофа ўрнида
  /// жой номи (у ҳолда «қанча яқин»га бошқа жавоб йўқ).
  String _factsLine(YukLocalDriverRanked row) {
    final d = row.driver;
    return [
      if (d.capacityKg > 0)
        '${formatPrice(d.capacityKg)}${context.tr('yuk_kg_short')}',
      if (row.distanceKnown) ...[
        context.tr('yuk_local_radius_km').replaceAll('{n}', _km(row.roadKm)),
        context.tr('yuk_local_eta_short').replaceAll('{n}', '${row.etaMinutes}'),
      ] else if (d.locationLabel.trim().isNotEmpty)
        d.locationLabel.trim(),
    ].join(' · ');
  }

  String _body(YukLocalDriver d) {
    if (d.bodyLengthM <= 0 && d.bodyWidthM <= 0 && d.bodyHeightM <= 0) {
      return '—';
    }
    String f(double v) =>
        v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    return context.trMsg('taxi_misc_body_dims', params: {
      'l': f(d.bodyLengthM),
      'w': f(d.bodyWidthM),
      'h': f(d.bodyHeightM),
    });
  }

  String _radiusLabel(int km) {
    if (YukAcceptRadius.isCitywide(km)) {
      return context.tr('yuk_local_radius_city');
    }
    return context.tr('yuk_local_radius_km').replaceAll('{n}', '$km');
  }

  /// GPS йўқ — рўйхат ёпилмайди (3а), фақат «ёқсангиз яқинлари биринчи».
  Widget _gpsHintBlock(BuildContext context) {
    avaGuideTip(context, AvaGuideSections.yukLocal, AvaGuideTriggers.ylGps);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        children: [
          Text(
            context.tr('yuk_local_gps_hint'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, height: 1.35, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _enableGpsCta,
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: AvaLight.brandInk,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: Text(context.tr('yuk_local_open_gps_settings')),
            ),
          ),
        ],
      ),
    );
  }

  /// Меҳмон: рўйхат ўрнида «Кабинетда рўйхатдан ўтинг» (эга матни 2026-10-31).
  Widget _guestGate(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.local_shipping_rounded, size: 56, color: _accent),
            const SizedBox(height: 16),
            Text(
              context.tr('yuk_local_guest_message'),
              key: const ValueKey('yuk_local_guest_message'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AvaLight.ink,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (widget.onRegister != null) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: widget.onRegister,
                  style: FilledButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: AvaLight.brandInk,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text(context.tr('yuk_local_guest_cta')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Таништирув + «Эълон қўшиш» карточкаси (эга 2026-11-30: шаҳарлараро юк билан бир хил ёруғ услуб; «Эълон қўшиш»
  /// экран очилганда доим кўринади — эга 2026-10-31).
  Widget _addButton(BuildContext context) {
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AvaGuideSpot(id: AvaGuideSpots.ylIntro, radius: 20, child: Container(
          key: const ValueKey('yuk_local_intro'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [c.okSoft, Color.lerp(c.okSoft, c.surface, 0.5)!]),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: c.ok, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.near_me_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(context.tr('yuk_lc_intro_title'),
                    style: TextStyle(color: c.ink, fontSize: 20, fontWeight: FontWeight.w800, height: 1.2)),
              ),
            ]),
            const SizedBox(height: 10),
            Text(context.tr('yuk_lc_intro_body'), style: TextStyle(color: c.ink2, fontSize: 15, height: 1.45)),
          ]),
        )),
        const SizedBox(height: 12),
        AvaGuideSpot(id: AvaGuideSpots.ylAdd, radius: 18, child: Material(
          color: c.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: c.ok.withValues(alpha: 0.35), width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('yuk_local_add_btn'),
            onTap: () => _openDriverSheet(null),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: c.okSoft, shape: BoxShape.circle),
                  child: Icon(Icons.add_road_rounded, color: c.ok, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(context.tr('yuk_lc_add_title'), style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(context.tr('yuk_lc_add_sub'), style: TextStyle(color: c.ink2, fontSize: 13, height: 1.35)),
                  ]),
                ),
                Icon(Icons.add_circle_rounded, color: c.ok, size: 28),
              ]),
            ),
          ),
        )),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isGuest) return _guestGate(context);
    // GPS биринчи уриниши тугагунча кутамиз — рўйхат кейин қайта
    // сараланиб «сакрамасин».
    final loading = _loadingList || (_loadingGps && !_hasSearcherGps && _mine.isEmpty);
    final noGps = !_hasSearcherGps && !_loadingGps;
    final visible = _filtered(context);
    return CustomScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: GeoTierBar(
            moduleId: _geoModule,
            scope: _scope,
            onChanged: _setScope,
          ),
        ),
        SliverToBoxAdapter(child: _addButton(context)),
        SliverPersistentHeader(
          pinned: true,
          delegate: _StickySearchBar(
            child: _searchField(context),
          ),
        ),
        if (noGps) SliverToBoxAdapter(child: _gpsHintBlock(context)),
        SliverToBoxAdapter(child: _headerBlock(context, visible)),
        if (loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator(color: _accent)),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _query.trim().isEmpty
                          ? context.tr('yuk_local_empty')
                          : context.tr('yuk_local_search_empty'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: _muted),
                    ),
                    // Туманда йўқ — «Вилоят бўйича» таклифи (ўзи ўтмайди).
                    if (_query.trim().isEmpty)
                      GeoWiderHint(
                        moduleId: _geoModule,
                        scope: _scope,
                        onChanged: _setScope,
                      ),
                  ],
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                childCount: visible.length,
                (_, i) {
                  final row = visible[i];
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: i == visible.length - 1 ? 0 : 12,
                    ),
                    child: _LocalTruckCard(
                      row: row,
                      mine: _isMine(row.driver),
                      facts: _factsLine(row),
                      onCall: () => _call(row.driver),
                      onDetails: () => _openDetails(row),
                      onEdit: () => _editAd(row.driver),
                      onDelete: () => _deleteMine(row.driver),
                      onRenew: _isMine(row.driver) &&
                              YukLocalSchedule.canRenew(row.driver.expiresAt)
                          ? () => _renew(row.driver)
                          : null,
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  /// Қидирув майдони АТАЙЛАБ картадан бошқача: карта фони `_card`
  /// (0xFF131A22) ва 12px бурчак — майдон эса ундан ОЧРОҚ фон, ёрқин чегара
  /// ва тўлиқ юмалоқ шакл. Аввал иккиси бир хил эди, шу сабабли майдон «яна
  /// битта карта» бўлиб кўзга ташланмасди.
  Widget _searchField(BuildContext context) => AvaGuideSpot(
      id: AvaGuideSpots.ylSearch, radius: 24, child: _searchFieldBody(context));

  Widget _searchFieldBody(BuildContext context) {
    return TextField(
      controller: _searchCtrl,
      style: const TextStyle(color: AvaLight.ink, fontSize: 14),
      cursorColor: _accent,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: context.tr('yuk_local_search_hint'),
        hintStyle: const TextStyle(color: AvaLight.ink3, fontSize: 13),
        prefixIcon: const Icon(
          Icons.search,
          color: AvaLight.ink2,
          size: 22,
        ),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: context.tr('yuk_local_search_clear'),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _query = '');
                },
                icon: const Icon(
                  Icons.close,
                  color: AvaLight.ink2,
                  size: 20,
                ),
              ),
        isDense: true,
        filled: true,
        fillColor: AvaLight.bg,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(99),
          borderSide: const BorderSide(color: AvaLight.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(99),
          borderSide: const BorderSide(color: AvaLight.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(99),
          borderSide: const BorderSide(color: _accent, width: 2),
        ),
      ),
      onChanged: (v) => setState(() => _query = v),
    );
  }

  /// Саноқ / ўз эълонлари — қидирувдан пастда (GPS хатоси тўлиқ экранда).
  Widget _headerBlock(BuildContext context, List<YukLocalDriverRanked> visible) {
    return Column(
      children: [
        if (_mine.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                context
                    .tr('yuk_local_my_ads_count')
                    .replaceAll('{n}', '${_mine.length}'),
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            ),
          ),
        if (_error == 'yuk_load_error')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              context.tr('yuk_load_error'),
              style: const TextStyle(color: AvaLight.danger, fontSize: 13),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              // GPS йўқ — «яқиндаги» дея олмаймиз (масофа номаълум).
              _query.trim().isEmpty && _hasSearcherGps
                  ? '${visible.length} ${context.tr('yuk_local_nearby_count')}'
                  : context
                      .tr('yuk_local_search_count')
                      .replaceAll('{n}', '${visible.length}'),
              style: const TextStyle(color: _muted, fontSize: 13),
            ),
          ),
        ),
      ],
    );
  }
}

/// Қидирув қатори — рўйхат сурилганда тепада ёпишиб қолади.
/// Баландлик = майдон (~48) + вертикал паддинг (8+8). Фон экран фони билан
/// бир хил — остидан ўтаётган карталар «ёриб» кўринмаслиги учун.
class _StickySearchBar extends SliverPersistentHeaderDelegate {
  _StickySearchBar({required this.child});

  final Widget child;

  static const double _height = 64;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(
      color: AvaLight.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: SizedBox(height: 56, child: child),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _StickySearchBar oldDelegate) =>
      child != oldDelegate.child;
}

/// Яқиндаги юк машинаси карточкаси (эга 2026-11-30: «туманлараро — шаҳарлараро билан айнан бир хил бўлмасин»):
/// ўзига хос — яшил урғу, масофа ва етиб келиш вақти ўнгда йирик («қанча яқин» — асосий савол), чапда машина,
/// рақам, юк кўтариши ва жой; ҳолат белгилари (иш вақтида / ташқарида, меники, намойиш). Босилса — тўлиқ маълумот.
/// Бўлим йўриқномаси (эга 2026-12-20, G2): кўринганда бир марта маслаҳат (ўзи ҳеч нарса чизмайди).
class _GuideTip extends StatelessWidget {
  const _GuideTip({required this.trigger});

  final String trigger;

  @override
  Widget build(BuildContext context) {
    avaGuideTip(context, AvaGuideSections.yukLocal, trigger);
    return const SizedBox.shrink();
  }
}

class _LocalTruckCard extends StatelessWidget {
  const _LocalTruckCard({
    required this.row,
    required this.mine,
    required this.facts,
    required this.onCall,
    required this.onDetails,
    required this.onEdit,
    required this.onDelete,
    this.onRenew,
  });

  final YukLocalDriverRanked row;
  final bool mine;

  /// Ўз эълони, муддати ≤3 кун ёки ўтган — «Узайтириш».
  final VoidCallback? onRenew;

  /// Эски бир қаторли факт матни (GPS йўқ ҳолатда жой номи учун ишлатилади).
  final String facts;
  final VoidCallback onCall;
  final VoidCallback onDetails;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  static const _demoFg = Color(0xFF1D4ED8);
  static const _demoBg = Color(0xFFDBEAFE);

  String _km(double v) => v < 10 ? v.toStringAsFixed(1) : v.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final d = row.driver;
    final vehicle = context.tr(yukVehicleLabelKey(d.vehicleType));
    final working = d.isWithinWorkHours();
    final expired = mine && d.isExpired();
    Widget pill(String text, Color fg, Color bg, {IconData? icon}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 3)],
            Text(text, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        );
    final place = d.locationLabel.trim();
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: mine ? c.ok : (row.inRadius ? c.line : c.ink3.withValues(alpha: 0.5)), width: mine ? 1.4 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onDetails,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: c.okSoft, borderRadius: BorderRadius.circular(14)),
                child: Icon(Icons.local_shipping_rounded, color: c.ok, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(vehicle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink, fontSize: 16.5, fontWeight: FontWeight.w800, height: 1.2)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (d.plateNumber.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: c.ink2, width: 1.2),
                        ),
                        child: Text(d.plateNumber,
                            style: TextStyle(color: c.ink, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                      ),
                    if (d.capacityKg > 0)
                      Text('${context.tr('yuk_ic_f_capacity')}: ${formatPrice(d.capacityKg)}${context.tr('yuk_kg_short')}',
                          style: TextStyle(color: c.ink2, fontSize: 13.5)),
                  ]),
                ]),
              ),
              const SizedBox(width: 8),
              if (row.distanceKnown)
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(context.tr('yuk_local_radius_km').replaceAll('{n}', _km(row.roadKm)),
                      key: ValueKey('yuk_local_km_${d.id}'),
                      style: TextStyle(color: c.ok, fontSize: 20, fontWeight: FontWeight.w900, height: 1.1)),
                  Text(context.tr('yuk_lc_eta').replaceAll('{n}', '${row.etaMinutes}'),
                      style: TextStyle(color: c.ink2, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ]),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (expired)
                pill(context.tr('yuk_local_expired'), c.warn, c.warnSoft, icon: Icons.history_rounded)
              else if (mine)
                pill(context.tr('yuk_mine'), c.ok, c.okSoft, icon: Icons.verified_rounded),
              if (d.isDemo) pill(context.tr('yuk_demo_badge'), _demoFg, _demoBg),
              pill(context.tr(working ? 'yuk_lc_working' : 'yuk_lc_not_working'), working ? c.ok : c.warn,
                  working ? c.okSoft : c.warnSoft, icon: working ? Icons.circle : Icons.nightlight_round),
              if (!row.inRadius) pill(context.tr('yuk_local_out_of_radius'), c.ink2, c.surface2),
              if (place.isNotEmpty)
                pill(place, c.ink2, c.surface2, icon: Icons.place_outlined),
            ]),
            const SizedBox(height: 10),
            if (mine && onRenew != null) const _GuideTip(trigger: AvaGuideTriggers.ylExpiring),
            if (d.isDemo) const _GuideTip(trigger: AvaGuideTriggers.ylDemo),
            if (mine)
              Row(children: [
                if (onRenew != null) ...[
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onRenew,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                      icon: const Icon(Icons.update_rounded, size: 18),
                      label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('yuk_local_renew'), maxLines: 1)),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onEdit,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: c.ink),
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('edit'), maxLines: 1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onDelete,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: c.danger),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('delete'), maxLines: 1)),
                  ),
                ),
              ])
            else
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onDetails,
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: c.ink),
                    icon: const Icon(Icons.info_outline_rounded, size: 18),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('yuk_lc_details'), maxLines: 1)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    key: ValueKey('yuk_local_call_${d.id}'),
                    onPressed: onCall,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.ok,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    icon: const Icon(Icons.call_rounded, size: 18),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(context.tr('yuk_ic_call_btn'), maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w800))),
                  ),
                ),
              ]),
          ]),
        ),
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    super.key,
    required this.label,
    required this.fg,
    required this.border,
    required this.fill,
    required this.onTap,
  });

  final String label;
  final Color fg;
  final Color border;
  final Color fill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border.withValues(alpha: 0.7)),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: fg,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}
