// Аудит M7 (2026-12-07): маҳаллий такси қидирувида «атрофдаги ҳайдовчилар» рўйхати.
// `drivers` рўйхати қоидада фақат админга очиқ (2026-10-06) — оддий йўловчида сўров рад этилади. Аввал ҳар қидирувда
// ~6 марта (ҳалқа ўтиши + алоҳида 30 с таймер) сўралар эди. Энди: ҳар ҳалқада бир марта; рад этилса — қайта сўралмайди.
import 'dart:async';

import 'package:ava_gurlan/features/local_taxi/passenger/controllers/searching_controller.dart';
import 'package:ava_gurlan/features/local_taxi/services/local_trip_fare_lock_service.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/models/driver_model.dart';
import 'package:ava_gurlan/repositories/driver_repository.dart';
import 'package:ava_gurlan/repositories/local_taxi_block_repository.dart';
import 'package:ava_gurlan/repositories/rides_repository.dart';
import 'package:ava_gurlan/services/location_service.dart';
import 'package:firebase_core/firebase_core.dart';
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

class _Drivers extends Fake implements DriverRepository {
  _Drivers({this.denied = false});
  final bool denied;
  int calls = 0;

  @override
  Future<List<DriverModel>> getAvailable() async {
    calls++;
    if (denied) throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    return const [DriverModel(id: 'd1', lat: 41.0005, lng: 60.0005, isOnline: true)];
  }
}

class _Block extends Fake implements LocalTaxiBlockRepository {}

class _Fare extends Fake implements LocalTripFareLockService {}

SearchingController _controller(_Drivers drivers) => SearchingController(
      ridesRepo: _Rides(),
      driverRepo: drivers,
      locationService: const LocationService(),
      blockRepo: _Block(),
      fareLock: _Fare(),
      from: 'A',
      to: 'B',
      taxiType: 'local',
      existingTripId: 'trip1',
      pickupLat: 41.0,
      pickupLng: 60.0,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('рўйхат рад этилса (оддий йўловчи) — бутун қидирувда фақат 1 сўров', (t) async {
    final drivers = _Drivers(denied: true);
    final c = _controller(drivers);
    await c.start();
    await t.pump();
    for (var i = 0; i < 95; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(drivers.calls, 1);
    expect(c.drivers, isEmpty);
    c.dispose();
  });

  testWidgets('рухсат бор (админ) — ҳар ҳалқада бир марта: 3 ҳалқа = 3 сўров (аввал ~6)', (t) async {
    final drivers = _Drivers();
    final c = _controller(drivers);
    await c.start();
    await t.pump();
    expect(drivers.calls, 1, reason: 'чегара: бошланишда дарҳол');
    expect(c.drivers.length, 1);
    for (var i = 0; i < 95; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(drivers.calls, 3);
    expect(c.isSearching, isFalse, reason: '3 ҳалқадан кейин қидирув тугади');
    c.dispose();
  });
}
