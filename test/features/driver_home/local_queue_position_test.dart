import 'package:ava_gurlan/models/queue_entry.dart';
import 'package:ava_gurlan/repositories/queue_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Маҳаллий такси навбатидаги ўрин (эга 2026-12-15, «ҳа, тузат», 4-тўлқин):
/// - ҳайдовчи бош экрани бутун навбатни ТИНГЛАМАЙДИ — сервер ҳисоблаган
///   `queue_positions/<тур>.order` бир марта ўқилади;
/// - ҳужжат йўқ / яроқсиз / ўқиб бўлмаса — эски йўл (бутун навбат бир марта);
/// - тартиб қоидаси ўзгармади: сервер `compareFairQueue` билан айнан бир хил
///   (functions/test/local_queue_position_cf.test.js A1 — шу fixture).

final _base = DateTime.utc(2026, 12, 15, 10);
DateTime _at(int sec) => _base.add(Duration(seconds: sec));

QueueEntry _q(
  String id, {
  DateTime? eligible,
  bool eligibleNull = false,
  int trips = 0,
  int rejects = 0,
  int timeouts = 0,
  DateTime? actual,
  bool actualNull = false,
  DateTime? online,
}) =>
    QueueEntry(
      driverId: id,
      driverName: id,
      car: '',
      from: '',
      to: '',
      seatsLeft: 1,
      queueEligibleAt: eligibleNull ? null : (eligible ?? _at(0)),
      todayTrips: trips,
      todayRejects: rejects,
      todayTimeouts: timeouts,
      actualOnlineAt: actualNull ? null : (actual ?? _at(0)),
      onlineAt: online ?? _at(0),
    );

void main() {
  group('compareFairQueue — сервер билан бир хил қоида', () {
    test('fixture (local_queue_position_cf A1) — айнан шу тартиб', () {
      final list = [
        _q('z1', trips: 2),
        _q('z2', trips: 1, rejects: 1, timeouts: 1),
        _q('z3', trips: 1, timeouts: 1, actualNull: true),
        _q('z4', trips: 1, timeouts: 1, actual: _at(3)),
        _q('z5', trips: 1, rejects: 1, actual: _at(1)),
        _q('z6', actual: _at(0), online: _at(9)),
        _q('z8', actual: _at(0), online: _at(2)),
        _q('z0', eligible: _at(-5)),
        _q('zn', eligibleNull: true),
      ]..sort(QueueRepository.compareFairQueue);
      expect(list.map((e) => e.driverId).toList(),
          ['z0', 'z8', 'z6', 'z5', 'z4', 'z3', 'z2', 'z1', 'zn']);
    });

    test('positionInQueue: 1-based; йўқ → 0; кирувчи рўйхат ўзгармайди', () {
      final entries = [_q('b', eligible: _at(2)), _q('a', eligible: _at(1))];
      expect(QueueRepository.positionInQueue(entries, 'a'), 1);
      expect(QueueRepository.positionInQueue(entries, 'b'), 2);
      expect(QueueRepository.positionInQueue(entries, 'zz'), 0);
      expect(QueueRepository.positionInQueue(const [], 'a'), 0);
      expect(entries.first.driverId, 'b');
    });
  });

  group('positionOnceWithFallback', () {
    test('сервер ҳужжати бор — эски йўл (бутун навбат) умуман ўқилмайди', () async {
      var legacyCalls = 0;
      final pos = await QueueRepository.positionOnceWithFallback(
        serverOrderDoc: () async => {
          'order': ['a', 'me', 'b'],
          'count': 3,
        },
        legacy: () async {
          legacyCalls++;
          return 9;
        },
        myDriverId: 'me',
      );
      expect(pos, 2);
      expect(legacyCalls, 0);
    });

    test('ҳужжатда йўқ (навбатда эмас) → 0, эски йўлсиз', () async {
      var legacyCalls = 0;
      final pos = await QueueRepository.positionOnceWithFallback(
        serverOrderDoc: () async => {'order': <String>[]},
        legacy: () async {
          legacyCalls++;
          return 4;
        },
        myDriverId: 'me',
      );
      expect(pos, 0);
      expect(legacyCalls, 0);
    });

    test('ҳужжат йўқ (сервер ҳали чиқмаган) → эски йўл', () async {
      final pos = await QueueRepository.positionOnceWithFallback(
        serverOrderDoc: () async => null,
        legacy: () async => 4,
        myDriverId: 'me',
      );
      expect(pos, 4);
    });

    test('яроқсиз ҳужжат (order рўйхат эмас) → эски йўл', () async {
      final pos = await QueueRepository.positionOnceWithFallback(
        serverOrderDoc: () async => {'order': 'x'},
        legacy: () async => 3,
        myDriverId: 'me',
      );
      expect(pos, 3);
    });

    test('ўқиб бўлмади (permission-denied: rules ҳали чиқмаган) → эски йўл',
        () async {
      final pos = await QueueRepository.positionOnceWithFallback(
        serverOrderDoc: () => Future.error(Exception('permission-denied')),
        legacy: () async => 5,
        myDriverId: 'me',
      );
      expect(pos, 5);
    });

    test('эски йўл ҳам хато берса — хато чақирувчига (offline давом этади)',
        () async {
      await expectLater(
        QueueRepository.positionOnceWithFallback(
          serverOrderDoc: () async => null,
          legacy: () => Future<int>.error(StateError('offline')),
          myDriverId: 'me',
        ),
        throwsStateError,
      );
    });
  });

  test('сервер ўрин ҳисоблайдиган турлар — marshrut ва маҳаллий (alone)', () {
    expect(QueueRepository.serverPositionTypes, {'marshrut', 'alone'});
  });
}
