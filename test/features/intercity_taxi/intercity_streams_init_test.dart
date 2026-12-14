// ignore_for_file: subtype_of_sealed_class
// Тезлик аудити 2-тўлқин (эга 2026-12-15), 4-банд — шаҳарлараро: (а) ҳисоб-китоб кузатувчиси оқимни build()
// ичида яратарди — ота панел ҳар янгиланганда listener қайта уланарди; (б) ҳайдовчи панели init'ида 3 та
// кетма-кет await. Энди оқим state'да; `autoAcceptBookings` ўқиши ёзувлар билан параллел, ёзувлар тартиби
// эса ўзгармаган (аввал муддати ўтган рейслар ёпилади, кейин панел очилади).

import 'dart:async';

import 'package:ava_gurlan/features/intercity_taxi/driver/controllers/intercity_driver_panel_controller.dart';
import 'package:ava_gurlan/features/intercity_taxi/passenger/widgets/intercity_settlement_watcher.dart';
import 'package:ava_gurlan/models/intercity_booking.dart';
import 'package:ava_gurlan/repositories/intercity_bookings_repository.dart';
import 'package:ava_gurlan/repositories/schedules_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _log = <String>[];

class _Doc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    _log.add('panel.set isOnPanel=${data['isOnPanel']}');
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      const Stream.empty();
}

class _Col extends Fake implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _Doc();
}

class _Db extends Fake implements FirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    expect(path, 'intercity_drivers');
    return _Col();
  }
}

class _Schedules extends Fake implements SchedulesRepository {
  final closeExpired = Completer<bool>();

  @override
  Future<bool> closeExpiredForDriver(String driverId) {
    _log.add('schedules.closeExpired');
    return closeExpired.future;
  }
}

class _Bookings implements IntercityBookingsRepository {
  final autoAccept = Completer<bool>();

  @override
  Future<bool> getDriverAutoAccept(String driverId) {
    _log.add('bookings.autoAccept');
    return autoAccept.future;
  }

  @override
  Stream<List<IntercityBooking>> watchByDriver(String driverId, {bool includeArchived = false}) =>
      const Stream.empty();

  @override
  Stream<List<IntercityBooking>> watchPendingByDriver(String driverId) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('IntercityDriverPanelController.init — мустақил ўқиш параллел', () {
    setUp(_log.clear);

    test('autoAccept ўқиши ёзувларни кутмайди; ёпиш → панел очиш тартиби сақланади', () async {
      final schedules = _Schedules();
      final bookings = _Bookings();
      final c = IntercityDriverPanelController(
        driverId: '998901234567',
        driverName: 'Ali',
        driverPhone: '998901234567',
        driverCar: 'Cobalt',
        driverPlate: '90A123BC',
        bookingsRepo: bookings,
        schedulesRepo: schedules,
        db: _Db(),
      );
      final init = c.init();
      await Future<void>.delayed(Duration.zero);
      expect(_log, ['schedules.closeExpired', 'bookings.autoAccept'],
          reason: 'аввал autoAccept фақат ёпиш ВА панел очилгандан кейин сўраларди');

      bookings.autoAccept.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(_log.contains('panel.set isOnPanel=true'), isFalse,
          reason: 'панел муддати ўтган рейслар ёпилгандан КЕЙИН очилади (ёзувлар тартиби ўзгармаган)');

      schedules.closeExpired.complete(false);
      await init;
      expect(_log, ['schedules.closeExpired', 'bookings.autoAccept', 'panel.set isOnPanel=true']);
      expect(c.autoAccept, isTrue);
      c.dispose();
    });
  });

  group('IntercitySettlementWatcher — оқим state\'да', () {
    testWidgets('ота қайта чизилганда listener қайта очилмайди; брон алмашса — янгиси', (tester) async {
      final calls = <String>[];
      Stream<Map<String, dynamic>?> watch(String id) {
        calls.add(id);
        return Stream<Map<String, dynamic>?>.value({'settlementState': 'none'});
      }

      for (var i = 0; i < 4; i++) {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: IntercitySettlementWatcher(bookingId: 'b1', watchBooking: watch)),
        ));
        await tester.pump();
      }
      expect(calls, ['b1'], reason: 'аввал ҳар build — янги listener');

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: IntercitySettlementWatcher(bookingId: 'b2', watchBooking: watch)),
      ));
      await tester.pump();
      expect(calls, ['b1', 'b2']);
    });

    testWidgets('pending ҳисоб-китоб — диалог бир марта', (tester) async {
      final ctrl = StreamController<Map<String, dynamic>?>.broadcast();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: IntercitySettlementWatcher(bookingId: 'b1', watchBooking: (_) => ctrl.stream)),
      ));
      ctrl.add({'settlementId': 's1', 'settlementState': 'pending', 'settlementAmount': 5000});
      await tester.pump();
      await tester.pump();
      expect(find.text('ic_ux_settle_title'), findsOneWidget);
      ctrl.add({'settlementId': 's1', 'settlementState': 'pending', 'settlementAmount': 5000});
      await tester.pump();
      await tester.pump();
      expect(find.text('ic_ux_settle_title'), findsOneWidget);
    });
  });
}
