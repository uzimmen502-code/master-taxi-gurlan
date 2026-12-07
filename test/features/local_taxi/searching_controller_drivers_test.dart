// Маҳаллий такси қидирувида «атрофдаги ҳайдовчилар» харитаси (эга 2026-12-07, «ёқ албатта»).
// `drivers` рўйхати қоидада фақат админга очиқ (2026-10-06) — маркерлар энди сервер callable'идан
// (`getNearbyLocalTaxiDrivers`, [NearbyDriversService]). Экран кўринаётганда ҳар ~12 с сўралади; орқа фонда тўхтайди;
// функция deploy қилинмаган / модул ёпиқ — шу қидирувда қайта сўралмайди (эски ҳолат: бўш харита).
import 'dart:async';

import 'package:ava_gurlan/features/local_taxi/passenger/controllers/searching_controller.dart';
import 'package:ava_gurlan/features/local_taxi/services/local_trip_fare_lock_service.dart';
import 'package:ava_gurlan/features/local_taxi/services/nearby_drivers_service.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/repositories/local_taxi_block_repository.dart';
import 'package:ava_gurlan/repositories/rides_repository.dart';
import 'package:ava_gurlan/services/location_service.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Rides extends Fake implements RidesRepository {
  final _trip = StreamController<ActiveTrip>.broadcast();

  @override
  Future<ActiveTrip?> getTrip(String tripId) async => null;

  @override
  Stream<ActiveTrip> watch(String tripId) => _trip.stream;

  @override
  Future<void> updateSearchRadius(String tripId, double radiusKm) async {}

  @override
  Future<String> cancelSearch({required String tripId}) async => 'cancelled';
}

class _Nearby extends Fake implements NearbyDriversService {
  _Nearby({this.error, this.pollAfterSec = 12});

  /// Берилса — ҳар чақирувда шу хато.
  final Object? error;
  final int pollAfterSec;
  final radii = <double>[];

  int get calls => radii.length;

  @override
  Future<NearbyDriversResult> fetch({
    required double lat,
    required double lng,
    required double radiusKm,
  }) async {
    radii.add(radiusKm);
    final e = error;
    if (e != null) throw e;
    return NearbyDriversService.parse({
      'ok': true,
      'markers': [
        {'id': 'a1', 'lat': 41.0005, 'lng': 60.0005},
      ],
      'radiusKm': radiusKm,
      'pollAfterSec': pollAfterSec,
    }, fromLat: lat, fromLng: lng);
  }
}

class _Block extends Fake implements LocalTaxiBlockRepository {}

class _Fare extends Fake implements LocalTripFareLockService {}

SearchingController _controller(_Nearby nearby) => SearchingController(
      ridesRepo: _Rides(),
      locationService: const LocationService(),
      blockRepo: _Block(),
      fareLock: _Fare(),
      nearbyService: nearby,
      from: 'A',
      to: 'B',
      taxiType: 'local',
      existingTripId: 'trip1',
      pickupLat: 41.0,
      pickupLng: 60.0,
    );

FirebaseFunctionsException _fx(String code) =>
    FirebaseFunctionsException(code: code, message: code);

Future<void> _seconds(WidgetTester t, int n) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(seconds: 1));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('бошланишда дарҳол, кейин ҳар 12 с; маркер масофа билан; радиус кенгайганда дарҳол 5 км билан',
      (t) async {
    final nearby = _Nearby();
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    expect(nearby.calls, 1, reason: 'дарҳол');
    expect(c.drivers.length, 1);
    expect(c.drivers.first.driver.id, 'a1');
    expect(c.drivers.first.distanceKm, greaterThan(0));
    await _seconds(t, 12);
    expect(nearby.calls, 2, reason: '12 с');
    await _seconds(t, 18); // 30 с — 2-ҳалқа
    await t.pump(const Duration(milliseconds: 1));
    await t.pump(const Duration(milliseconds: 1));
    expect(nearby.radii.last, 5.0, reason: 'радиус кенгайди — дарҳол сўралди');
    c.dispose();
  });

  testWidgets('қидирув тугагач (3 ҳалқа) сўров тўхтайди', (t) async {
    final nearby = _Nearby();
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    await _seconds(t, 95);
    expect(c.isSearching, isFalse);
    final after = nearby.calls;
    await _seconds(t, 60);
    expect(nearby.calls, after);
    c.dispose();
  });

  testWidgets('функция ҳали deploy қилинмаган (not-found) — 1 сўров, бўш харита, қайта сўралмайди', (t) async {
    final nearby = _Nearby(error: _fx('not-found'));
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    await _seconds(t, 95);
    expect(nearby.calls, 1);
    expect(c.drivers, isEmpty);
    expect(c.errorMessage, isNull, reason: 'хато фойдаланувчига кўрсатилмайди');
    c.dispose();
  });

  testWidgets('модул ёпиқ (failed-precondition) — 1 сўров', (t) async {
    final nearby = _Nearby(error: _fx('failed-precondition'));
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    await _seconds(t, 40);
    expect(nearby.calls, 1);
    c.dispose();
  });

  testWidgets('вақтинчалик хато (unavailable) — кетма-кет 3 марта, кейин тўхтайди', (t) async {
    final nearby = _Nearby(error: _fx('unavailable'));
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    await _seconds(t, 95);
    expect(nearby.calls, lessThanOrEqualTo(4));
    expect(nearby.calls, greaterThanOrEqualTo(3));
    final after = nearby.calls;
    await _seconds(t, 30);
    expect(nearby.calls, after);
    c.dispose();
  });

  testWidgets('орқа фон: сўров тўхтайди; қайтганда дарҳол', (t) async {
    final nearby = _Nearby();
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    expect(nearby.calls, 1);
    c.setNearbyPollingActive(false);
    await _seconds(t, 25);
    expect(nearby.calls, 1, reason: 'орқа фонда сўров йўқ');
    c.setNearbyPollingActive(true);
    await t.pump(const Duration(milliseconds: 1));
    expect(nearby.calls, 2, reason: 'қайтганда дарҳол');
    c.dispose();
  });

  testWidgets('сервер pollAfterSec=20 — оралиқ 20 с', (t) async {
    final nearby = _Nearby(pollAfterSec: 20);
    final c = _controller(nearby);
    await c.start();
    await t.pump(const Duration(milliseconds: 1));
    await _seconds(t, 19);
    expect(nearby.calls, 1);
    await _seconds(t, 1);
    expect(nearby.calls, 2);
    c.dispose();
  });

  group('NearbyDriversService.parse', () {
    test('нотўғри ёзувлар ташланади, яқинидан саралайди, фақат id/lat/lng ишлатилади', () {
      final r = NearbyDriversService.parse({
        'markers': [
          {'id': 'far', 'lat': 41.02, 'lng': 60.0},
          {'id': 'near', 'lat': 41.001, 'lng': 60.0, 'phone': '998901112233'},
          {'id': '', 'lat': 41.0, 'lng': 60.0},
          {'id': 'x', 'lat': '41', 'lng': 60.0},
          {'id': 'y', 'lat': 95.0, 'lng': 60.0},
          {'id': 'z', 'lat': 0, 'lng': 0},
          'junk',
        ],
        'pollAfterSec': 12,
      }, fromLat: 41.0, fromLng: 60.0);
      expect(r.drivers.map((d) => d.driver.id), ['near', 'far']);
      expect(r.drivers.first.driver.phone, isEmpty);
      expect(r.drivers.first.driver.name, isEmpty);
      expect(r.pollAfter, const Duration(seconds: 12));
    });

    test('pollAfterSec чегараланади (10..60), йўқ бўлса 12', () {
      Duration p(Object? v) =>
          NearbyDriversService.parse({'markers': [], 'pollAfterSec': v}, fromLat: 41, fromLng: 60).pollAfter;
      expect(p(1), const Duration(seconds: 10));
      expect(p(600), const Duration(seconds: 60));
      expect(p(null), const Duration(seconds: 12));
      expect(p('x'), const Duration(seconds: 12));
      expect(NearbyDriversService.parse(null, fromLat: 41, fromLng: 60).drivers, isEmpty);
    });

    test('доимий/вақтинчалик хато ажратилади', () {
      for (final c in ['not-found', 'unimplemented', 'failed-precondition', 'permission-denied',
        'unauthenticated', 'invalid-argument']) {
        expect(NearbyDriversService.isPermanentError(_fx(c)), isTrue, reason: c);
      }
      for (final c in ['unavailable', 'resource-exhausted', 'deadline-exceeded', 'internal']) {
        expect(NearbyDriversService.isPermanentError(_fx(c)), isFalse, reason: c);
      }
      expect(NearbyDriversService.isPermanentError(StateError('x')), isFalse);
    });
  });
}
