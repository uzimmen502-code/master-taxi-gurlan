import 'dart:async';

import 'package:ava_gurlan/features/ev_charging/controllers/ev_charging_map_controller.dart';
import 'package:ava_gurlan/features/ev_charging/screens/ev_charging_map_screen.dart' show evMapErrorText;
import 'package:ava_gurlan/models/ev_charging_station.dart';
import 'package:ava_gurlan/repositories/ev_station_repository.dart';
import 'package:ava_gurlan/services/location_service.dart';
import 'package:flutter_test/flutter_test.dart';

EvChargingStation _st(String id, String geohash, {bool active = true, String? occupancy}) => EvChargingStation(
      id: id,
      latitude: 41.3,
      longitude: 69.2,
      geohash: geohash,
      chargingTypes: const [],
      connectors: const [],
      status: 'working',
      verificationStatus: 'unverified',
      confirmationCount: 0,
      reportCount: 0,
      createdBy: '',
      isActive: active,
      occupancy: occupancy,
      occupancyAt: occupancy == null ? null : DateTime.now(),
    );

class _FakeRepo implements EvStationRepository {
  List<EvChargingStation> all = const [];
  final Map<String, List<EvChargingStation>> byCell = {};
  final Map<String, EvChargingStation?> byId = {};
  int allCalls = 0;
  int watchCalls = 0;
  final cellCalls = <List<String>>[];

  @override
  Future<List<EvChargingStation>> fetchAllActive({bool force = false}) async {
    allCalls++;
    return all;
  }

  @override
  Future<List<EvChargingStation>> fetchActiveInCells(List<String> cells) async {
    cellCalls.add(List.of(cells));
    return [for (final c in cells) ...?byCell[c]];
  }

  @override
  Future<EvChargingStation?> fetchStation(String stationId) async => byId[stationId];

  @override
  Stream<List<EvChargingStation>> watchAllActive() {
    watchCalls++;
    return const Stream.empty();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Loc implements LocationService {
  _Loc({this.fail = false, this.allowed});
  final bool fail;

  /// `getCoordsIfAllowed` натижаси: `null` — GPS/рухсат ҳали йўқ (хабар қолади). Тест ичида ўзгартирилади.
  LocationCoords? allowed;

  @override
  Future<LocationCoords?> getCoordsIfAllowed({Duration timeout = const Duration(seconds: 6)}) async => allowed;

  @override
  Future<LocationCoords> getCurrentCoords({
    Duration mediumTimeout = const Duration(seconds: 5),
    Duration highTimeout = const Duration(seconds: 10),
  }) async {
    if (fail) throw const LocationException(LocationErrorKind.permissionDenied);
    return const LocationCoords(lat: 41.6, lng: 60.6);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Geo аудит, 0-босқич: GPS бўлмаса ҳам станциялар юкланади. Аудит 12-07: listener ЙЎҚ — бир марталик ўқиш +
/// кўринган катакчалар бўйича бандлик янгиланиши.
void main() {
  test('GPS рад этилса ҳам станциялар юкланади (бир марта, listener йўқ), марказ — мамлакат ўртаси', () async {
    final repo = _FakeRepo()..all = [_st('a', 'tz6v1')];
    final c = EvChargingMapController(repository: repo, locationService: _Loc(fail: true));
    await c.init();
    await Future<void>.delayed(Duration.zero);
    expect(repo.allCalls, 1);
    expect(repo.watchCalls, 0, reason: 'бутун мамлакат listener\'и очилмайди');
    expect(c.stations.map((s) => s.id), ['a']);
    expect(c.error, isNotNull);
    expect(c.loading, isFalse);
    expect(c.hasLocation, isFalse);
    expect(c.centerLat, EvChargingMapController.fallbackLat);
    expect(c.centerLng, EvChargingMapController.fallbackLng);
    c.dispose();
  });

  test('GPS ёқилгандан кейин refreshLocation «GPS ўчиқ» хабарини ўчиради ва маркази GPS бўлади', () async {
    final repo = _FakeRepo();
    final loc = _Loc(fail: true); // аввал GPS ўчиқ
    final c = EvChargingMapController(repository: repo, locationService: loc);
    await c.init();
    expect(c.error, isNotNull);

    // GPS ҳали ўчиқ: хабар қолади, координата йўқ.
    expect(await c.refreshLocation(), isFalse);
    expect(c.error, isNotNull);
    expect(c.hasLocation, isFalse);

    // Фойдаланувчи GPS'ни ёқди.
    loc.allowed = const LocationCoords(lat: 41.5, lng: 60.4);
    var notified = 0;
    c.addListener(() => notified++);
    expect(await c.refreshLocation(), isTrue);
    expect(c.error, isNull, reason: 'GPS ёқилгач хабар ўчиши шарт');
    expect(c.hasLocation, isTrue);
    expect(c.centerLat, 41.5);
    expect(c.centerLng, 60.4);
    expect(notified, 1, reason: 'экран қайта чизилсин');
    expect(repo.allCalls, 1, reason: 'станциялар қайта ўқилмайди (ортиқча Firestore ўқиш йўқ)');
    c.dispose();
  });

  test('recenterOnGps ҳам эски «GPS ўчиқ» хабарини ўчиради; станциялар қайта ўқилмайди', () async {
    final repo = _FakeRepo();
    final c = EvChargingMapController(repository: repo, locationService: _Loc(fail: true));
    await c.init();
    expect(c.error, isNotNull);
    c.recenterOnGps(41.2, 60.1);
    expect(c.error, isNull);
    expect(c.hasLocation, isTrue);
    expect(repo.allCalls, 1);
    c.dispose();
  });

  test('refreshLocation контроллер ёпилгандан кейин тугаса — хато бермайди', () async {
    final loc = _Loc(fail: true);
    final c = EvChargingMapController(repository: _FakeRepo(), locationService: loc);
    await c.init();
    loc.allowed = const LocationCoords(lat: 41.5, lng: 60.4);
    c.dispose();
    expect(await c.refreshLocation(), isFalse);
  });

  test('GPS бор — марказ GPS, хато йўқ, тўлиқ рўйхат бир марта', () async {
    final repo = _FakeRepo();
    final c = EvChargingMapController(repository: repo, locationService: _Loc());
    await c.init();
    expect(repo.allCalls, 1);
    expect(c.error, isNull);
    expect(c.centerLat, 41.6);
    expect(c.centerLng, 60.6);
    c.dispose();
  });

  group('кўринган катакчалар бўйича бандлик', () {
    test('катакча янгиланади: эски бандлик алмашади, нофаол бўлгани чиқади; бошқа катакча тегилмайди', () async {
      var now = DateTime(2026, 12, 7, 10);
      final repo = _FakeRepo()
        ..all = [_st('a', 'tz6v1'), _st('b', 'tz6v2'), _st('x', 'tp001')]
        ..byCell['tz6v'] = [_st('a', 'tz6v1', occupancy: 'busy')];
      final c = EvChargingMapController(repository: repo, locationService: _Loc(), now: () => now);
      await c.init();
      await Future<void>.delayed(Duration.zero);
      await c.onViewport(['tz6v']);
      expect(repo.cellCalls, [
        ['tz6v'],
      ]);
      expect(c.stations.map((s) => s.id).toSet(), {'a', 'x'}, reason: 'b энди фаол эмас (катакчада йўқ)');
      expect(c.stations.firstWhere((s) => s.id == 'a').occupancy, 'busy');

      // Муддат ичида (2 дақиқадан кам) — қайта ўқилмайди.
      now = now.add(const Duration(seconds: 119));
      await c.onViewport(['tz6v']);
      expect(repo.cellCalls.length, 1);
      // Чегара: роппа-роса 2 дақиқа — қайта ўқилади.
      now = now.add(const Duration(seconds: 1));
      await c.onViewport(['tz6v']);
      expect(repo.cellCalls.length, 2);
      c.dispose();
    });

    test('харита жуда кенг (null) — ўқилмайди; force — муддатга қарамай', () async {
      final repo = _FakeRepo();
      final c = EvChargingMapController(repository: repo, locationService: _Loc());
      await c.init();
      await c.onViewport(null);
      expect(repo.cellCalls, isEmpty);
      await c.refreshVisible(force: true, extraCells: c.cellsAroundLocation);
      expect(repo.cellCalls.single, isNotEmpty, reason: 'GPS атрофидаги катакчалар');
      await c.refreshVisible(force: true, extraCells: c.cellsAroundLocation);
      expect(repo.cellCalls.length, 2);
      c.dispose();
    });

    test('refreshStation янгилайди / нофаолни олиб ташлайди; removeStation', () async {
      final repo = _FakeRepo()..all = [_st('a', 'tz6v1'), _st('b', 'tz6v2')];
      final c = EvChargingMapController(repository: repo, locationService: _Loc());
      await c.init();
      await Future<void>.delayed(Duration.zero);
      repo.byId['a'] = _st('a', 'tz6v1', occupancy: 'free');
      await c.refreshStation('a');
      expect(c.stations.firstWhere((s) => s.id == 'a').occupancy, 'free');
      repo.byId['b'] = _st('b', 'tz6v2', active: false);
      await c.refreshStation('b');
      expect(c.stations.map((s) => s.id), ['a']);
      c.removeStation('a');
      expect(c.stations, isEmpty);
      c.dispose();
    });

    test('фонда (setActive(false)) даврий текширув тўхтайди', () async {
      final repo = _FakeRepo();
      final c = EvChargingMapController(
        repository: repo,
        locationService: _Loc(),
        pollEvery: const Duration(milliseconds: 20),
        cellRefreshAfter: Duration.zero,
      );
      await c.init();
      await c.onViewport(['tz6v']);
      c.setActive(false);
      final before = repo.cellCalls.length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(repo.cellCalls.length, before);
      c.setActive(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(repo.cellCalls.length, greaterThan(before));
      c.dispose();
    });
  });

  test('GPS хабари: калит матнга айлантирилади (хом калит экранга чиқмайди)', () {
    String tr(String k) => k == 'loc_err_service_disabled' ? 'GPS ўчиқ' : k;
    expect(evMapErrorText(tr, 'loc_err_service_disabled'), 'GPS ўчиқ');
    expect(evMapErrorText(tr, null), isNull);
    expect(evMapErrorText(tr, ''), isNull);
  });
}
