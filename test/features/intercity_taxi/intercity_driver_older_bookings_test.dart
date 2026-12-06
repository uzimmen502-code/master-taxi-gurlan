// ignore_for_file: subtype_of_sealed_class
// Аудит M9 (2026-12-07, мувофиқлаштирувчи): ҳайдовчи панели жонли саҳифаси чекланган (200), лекин эски бронлар
// ЯШИРИЛМАЙДИ — «Яна кўрсатиш» курсор билан саҳифалайди; ҳар брон етиб бориладиган бўлиб қолади.
import 'package:ava_gurlan/features/intercity_taxi/driver/controllers/intercity_driver_panel_controller.dart';
import 'package:ava_gurlan/models/intercity_booking.dart';
import 'package:ava_gurlan/repositories/intercity_bookings_repository.dart';
import 'package:ava_gurlan/repositories/schedules_repository.dart';
import 'package:ava_gurlan/services/intercity_pickup_route_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

class _Doc extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic> _data;
  @override
  Map<String, dynamic> data() => _data;
  @override
  bool get exists => true;
}

const _limit = IntercityBookingsRepository.driverBookingsLimit;

/// i — қанча катта бўлса, шунча эски.
IntercityBooking _b(int i, {bool archived = false}) => IntercityBooking.fromDoc(_Doc('b$i', {
      'driverId': 'd1',
      'userPhone': '998901234567',
      'status': 'completed',
      'archivedByDriver': archived,
      'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1).subtract(Duration(minutes: i))),
    }));

/// Сервердаги ҳамма бронлар: b0 (энг янги) … b[total-1].
class _Repo extends Fake implements IntercityBookingsRepository {
  _Repo(this.total, {this.archivedFrom = 1 << 30});
  final int total;
  final int archivedFrom;
  final calls = <String>[];

  IntercityBooking at(int i) => _b(i, archived: i >= archivedFrom);

  @override
  Future<IntercityBookingPage> fetchOlderByDriver(String driverId,
      {required String afterBookingId, DocumentSnapshot<Map<String, dynamic>>? cursor, int limit = _limit}) async {
    final after = cursor?.id ?? afterBookingId;
    calls.add(after);
    final start = int.parse(after.substring(1)) + 1;
    final items = [for (var i = start; i < total && i < start + limit; i++) at(i)];
    return IntercityBookingPage(
      items: items,
      cursor: items.isEmpty ? null : _Doc(items.last.id, const {}),
      hasMore: items.length >= limit,
    );
  }
}

class _Schedules extends Fake implements SchedulesRepository {}

class _Route extends Fake implements IntercityPickupRouteService {}

IntercityDriverPanelController _c(_Repo repo) => IntercityDriverPanelController(
      driverId: 'd1',
      driverName: '',
      driverPhone: '',
      driverCar: '',
      driverPlate: '',
      bookingsRepo: repo,
      schedulesRepo: _Schedules(),
      pickupRouteService: _Route(),
    );

void main() {
  test('450 та брон: жонли 200 + «Яна кўрсатиш» икки марта — ҳаммаси, такрорсиз, тартибда', () async {
    final repo = _Repo(450);
    final c = _c(repo)..applyLivePageForTest([for (var i = 0; i < _limit; i++) repo.at(i)], includeArchived: true);
    expect(c.hasOlderBookings, isTrue);
    await c.loadOlderBookings();
    expect(c.bookings.length, 400);
    expect(c.hasOlderBookings, isTrue);
    await c.loadOlderBookings();
    expect(c.bookings.length, 450);
    expect(c.hasOlderBookings, isFalse, reason: 'охирги саҳифа');
    expect(c.bookings.map((b) => b.id).toSet().length, 450);
    expect(c.bookings.first.id, 'b0');
    expect(c.bookings.last.id, 'b449');
    expect(repo.calls, ['b199', 'b399'], reason: 'биринчиси — энг эски жонли брондан, кейин курсордан');
  });

  test('жонли саҳифа тўлмаган — эски бронлар йўқ, тугма йўқ (манфий)', () async {
    final repo = _Repo(30);
    final c = _c(repo)..applyLivePageForTest([for (var i = 0; i < 30; i++) repo.at(i)]);
    expect(c.hasOlderBookings, isFalse);
    await c.loadOlderBookings();
    expect(repo.calls, isEmpty);
  });

  test('чегара: роппа-роса 200 та — бир сўров, бўш саҳифа, тугма йўқолади', () async {
    final repo = _Repo(_limit);
    final c = _c(repo)..applyLivePageForTest([for (var i = 0; i < _limit; i++) repo.at(i)]);
    expect(c.hasOlderBookings, isTrue);
    await c.loadOlderBookings();
    expect(c.hasOlderBookings, isFalse);
    expect(c.bookings.length, _limit);
  });

  test('архив филтри эски саҳифага ҳам қўлланади (панел — архивсиз)', () async {
    final repo = _Repo(260, archivedFrom: 250);
    final c = _c(repo)..applyLivePageForTest([for (var i = 0; i < _limit; i++) repo.at(i)]);
    await c.loadOlderBookings();
    expect(c.bookings.length, 250);
    expect(c.bookings.any((b) => b.archivedByDriver), isFalse);
  });

  test('янги брон келиб жонли саҳифадан сурилган эски брон йўқолмайди', () async {
    final repo = _Repo(450);
    final c = _c(repo)..applyLivePageForTest([for (var i = 0; i < _limit; i++) repo.at(i)], includeArchived: true);
    await c.loadOlderBookings(); // b200..b399
    final newer = IntercityBooking.fromDoc(_Doc('new1', {
      'driverId': 'd1',
      'status': 'pending',
      'createdAt': Timestamp.fromDate(DateTime(2026, 12, 2)),
    }));
    c.applyLivePageForTest([newer, for (var i = 0; i < _limit - 1; i++) repo.at(i)], includeArchived: true);
    final ids = c.bookings.map((b) => b.id).toSet();
    expect(ids, contains('b199'), reason: 'сурилган брон сақланди');
    expect(ids.length, 401);
  });
}
