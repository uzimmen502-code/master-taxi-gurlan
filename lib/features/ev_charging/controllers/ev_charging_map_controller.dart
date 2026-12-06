import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../models/ev_charging_station.dart';
import '../../../repositories/ev_station_repository.dart';
import '../../../services/location_service.dart';
import '../../../utils/geo_hash.dart';

/// ⚡ Xarita ekrani holati — atrofdagi stansiyalar, GPS, ixtiyoriy filtr.
///
/// O'qish rejasi (audit 12-07; avval barcha ~456 faol stansiyaga real-vaqt listener):
/// - ochilishda — barcha faol stansiyalar BIR MARTA ([EvStationRepository.fetchAllActive], 10 daqiqalik sessiya
///   keshi): butun mamlakat ko'rinishi (ega 2026-09-22) va safar rejasi to'liq ro'yxatni talab qiladi;
/// - bandlik («Бўш/Банд», 30 daqiqa amal qiladi) yangiligi — kamera to'xtaganda ko'ringan `geohash4` katakchalari
///   [cellRefreshAfter] dan eski bo'lsa bir martalik qayta o'qiladi, ekran ko'rinib turganda har [pollEvery] da ham;
///   xarita juda keng (>30 katakcha, «яқинлаштиринг») bo'lsa — o'qilmaydi.
class EvChargingMapController extends ChangeNotifier {
  EvChargingMapController({
    required EvStationRepository repository,
    required LocationService locationService,
    this.cellRefreshAfter = const Duration(minutes: 2),
    this.pollEvery = const Duration(minutes: 2),
    DateTime Function()? now,
  })  : _repository = repository,
        _locationService = locationService,
        _now = now ?? DateTime.now;

  final EvStationRepository _repository;
  final LocationService _locationService;
  final DateTime Function() _now;

  /// Ko'ringan katakcha shu muddatdan eski bo'lsa qayta o'qiladi.
  final Duration cellRefreshAfter;

  /// Ekran ko'rinib turganda ko'ringan katakchalarni tekshirish oralig'i.
  final Duration pollEvery;

  double? _lat;
  double? _lng;
  List<EvChargingStation> _stations = const [];

  /// Katakcha (geohash4) → oxirgi o'qilgan vaqt.
  final Map<String, DateTime> _cellFetchedAt = {};
  List<String> _visibleCells = const [];
  Timer? _poll;
  bool _active = true;

  /// Ixtiyoriy filtr — `AC`/`DC`/`AC+DC` (bo'sh — hammasi).
  String? chargingTypeFilter;

  bool loading = true;
  String? error;

  double? get lat => _lat;
  double? get lng => _lng;
  bool get hasLocation => _lat != null && _lng != null;

  List<EvChargingStation> get stations {
    final filter = chargingTypeFilter;
    if (filter == null || filter.isEmpty) return _stations;
    return _stations.where((s) => s.chargingTypes.contains(filter)).toList();
  }

  /// Филтрланмаган тўлиқ рўйхат — сафар режаси учун.
  /// AC/DC филтри фақат харита кўриниши учун; режа эса машинанинг ўз
  /// разъёмига қараб танлайди, шунинг учун унга ҳамма нуқта керак.
  List<EvChargingStation> get allStations => _stations;

  /// GPS йўқ бўлганда харита маркази — Ўзбекистон ўртаси (бутун мамлакат
  /// кўринади, [fallbackZoom]).
  static const fallbackLat = 41.3;
  static const fallbackLng = 64.6;
  static const fallbackZoom = 5.6;

  /// Харита учун марказ: GPS бўлса — у, бўлмаса — мамлакат ўртаси.
  double get centerLat => _lat ?? fallbackLat;
  double get centerLng => _lng ?? fallbackLng;

  /// Stansiya katakchasi — `geohash4` maydoni bilan bir xil (to'liq `geohash` boshi; bo'lmasa koordinatadan).
  static String cellOf(EvChargingStation s) => s.geohash.length >= 4
      ? s.geohash.substring(0, 4)
      : GeoHash.encode(s.latitude, s.longitude, precision: 4);

  Future<void> init() async {
    // Станциялар GPS'га боғлиқ эмас: аввал GPS хатосида станциялар юкланмас
    // ва экранда фақат хато матни қоларди (geo аудит, 0-босқич).
    unawaited(_loadAll());
    _syncPoll();
    try {
      final coords = await _locationService.getCurrentCoords();
      _lat = coords.lat;
      _lng = coords.lng;
    } catch (e) {
      error = LocationException.userMessage(
        e is LocationException ? e.kind : LocationErrorKind.lookupFailed,
      );
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _loadAll() async {
    try {
      final list = await _repository.fetchAllActive();
      if (_disposed) return;
      _stations = list;
      notifyListeners();
    } catch (e) {
      debugPrint('[EvMap] EV_STATIONS_LOAD_FAILED: $e');
    }
  }

  /// Kamera to'xtaganda: ko'ringan katakchalar ([ViewportCells.forBounds]; juda keng bo'lsa `null`).
  Future<void> onViewport(List<String>? cells) {
    _visibleCells = cells ?? const [];
    return refreshVisible();
  }

  /// Ko'ringan (va [extraCells]) katakchalardan eskirganlari bir martalik qayta o'qiladi va ro'yxatda
  /// almashtiriladi (shu katakchadagi o'chirilgan/nofaol stansiya ro'yxatdan chiqadi). [force] — muddatga qaramasdan.
  Future<void> refreshVisible({bool force = false, Iterable<String> extraCells = const []}) async {
    if (_disposed) return;
    final cells = {..._visibleCells, ...extraCells};
    if (cells.isEmpty) return;
    final now = _now();
    final stale = <String>[
      for (final c in cells)
        if (force || _cellFetchedAt[c] == null || now.difference(_cellFetchedAt[c]!) >= cellRefreshAfter) c,
    ];
    if (stale.isEmpty) return;
    // Darhol belgilanadi — parallel chaqiruv (kamera + taymer) bir katakchani ikki marta o'qimasin.
    for (final c in stale) {
      _cellFetchedAt[c] = now;
    }
    try {
      final fresh = <EvChargingStation>[];
      for (var i = 0; i < stale.length; i += 30) {
        final end = i + 30 < stale.length ? i + 30 : stale.length;
        fresh.addAll(await _repository.fetchActiveInCells(stale.sublist(i, end)));
      }
      if (_disposed) return;
      final staleSet = stale.toSet();
      final freshIds = {for (final s in fresh) s.id};
      _stations = [
        for (final s in _stations)
          if (!staleSet.contains(cellOf(s)) && !freshIds.contains(s.id)) s,
        ...fresh,
      ];
      notifyListeners();
    } catch (e) {
      for (final c in stale) {
        _cellFetchedAt.remove(c);
      }
      debugPrint('[EvMap] EV_CELLS_REFRESH_FAILED: $e');
    }
  }

  /// Joriy GPS atrofidagi katakchalar (yangi stansiya qo'shilgandan keyin — u odatda shu yerda).
  Iterable<String> get cellsAroundLocation =>
      hasLocation ? GeoHash.neighborsForRadius(_lat!, _lng!, precision: 4) : const <String>[];

  /// Bitta stansiyani qayta o'qish (bandlik belgilangandan keyin — keyingi ochilgan kartada yangi holat).
  Future<void> refreshStation(String stationId) async {
    try {
      final s = await _repository.fetchStation(stationId);
      if (_disposed) return;
      final next = [for (final x in _stations) if (x.id != stationId) x];
      if (s != null && s.isActive) next.add(s);
      _stations = next;
      notifyListeners();
    } catch (e) {
      debugPrint('[EvMap] EV_STATION_REFRESH_FAILED: $e');
    }
  }

  /// Ega o'z stansiyasini o'chirgandan keyin — xaritadan darhol.
  void removeStation(String stationId) {
    if (!_stations.any((s) => s.id == stationId)) return;
    _stations = [for (final s in _stations) if (s.id != stationId) s];
    EvStationRepository.invalidateAllActiveCache();
    notifyListeners();
  }

  /// Ekran ko'rinmay qolganda (ilova fonda, ustida boshqa ekran) — taymer to'xtaydi; qaytganda tekshiradi.
  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    _syncPoll();
    if (active) unawaited(refreshVisible());
  }

  void _syncPoll() {
    _poll?.cancel();
    _poll = null;
    if (_active && !_disposed) {
      _poll = Timer.periodic(pollEvery, (_) => refreshVisible());
    }
  }

  void setChargingTypeFilter(String? type) {
    chargingTypeFilter = type;
    notifyListeners();
  }

  /// Manzil bo'yicha markaz o'zgartirish ("qidiruv", 11-band).
  Future<void> centerOnAddress(String address) async {
    final coords = await _locationService.coordsFromAddress(
      address,
      regionBias: 'uzbekistan',
    );
    if (coords == null || _disposed) return;
    _lat = coords.lat;
    _lng = coords.lng;
    notifyListeners();
  }

  void recenterOnGps(double lat, double lng) {
    _lat = lat;
    _lng = lng;
    // GPS нуқтаси бор — «GPS ўчиқ» хабари эскирган (аввал ҳеч қачон ўчмасди).
    error = null;
    notifyListeners();
  }

  /// GPS ёқилганда / рухсат берилганда жойлашувни қайта аниқлайди ва «GPS ўчиқ» хабарини ўчиради.
  /// Рухсат СЎРАМАЙДИ ([LocationService.getCoordsIfAllowed]): GPS ҳали йўқ бўлса хабар қолади.
  /// Экран иловага қайтганда ва GPS хизмати ёқилганда чақиради. Қайтади: хабар ўчдими.
  Future<bool> refreshLocation() async {
    final coords = await _locationService.getCoordsIfAllowed();
    if (_disposed) return false;
    if (coords == null) return false;
    _lat = coords.lat;
    _lng = coords.lng;
    error = null;
    notifyListeners();
    return true;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _poll = null;
    super.dispose();
  }
}
