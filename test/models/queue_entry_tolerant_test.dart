import 'dart:convert';

import 'package:ava_gurlan/models/queue_entry.dart';
import 'package:ava_gurlan/repositories/queue_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-15 («ҳа, тузат»): йўловчи иловаси бузуқ `queue` маълумотида
/// йиқилмайди. Аввал `QueueEntry.fromDoc` қатъий `as` cast'лар эди — битта
/// ҳайдовчи бирор майдонга нотўғри тур ёзса, `findNextEligibleMarshrutDrivers`
/// ҲАР бир йўловчида хато берарди.

final _now = DateTime.now();
Timestamp _ts(Duration d) => Timestamp.fromDate(_now.add(d));

Map<String, dynamic> _good({Map<String, dynamic> over = const {}}) => {
      'driverName': 'Ali',
      'driverPhone': '+998901112233',
      'car': 'Damas',
      'plate': '01A123BC',
      'from': 'Ёрмиш МФЙ',
      'to': 'Гурлан бозори',
      'seatsLeft': 4,
      'price': 5000,
      'direction': 'forward',
      'stops': ['Ёрмиш МФЙ', 'Обод МФЙ', 'Гурлан бозори'],
      'lat': 41.5,
      'lng': 60.6,
      'onlineAt': _ts(const Duration(minutes: -30)),
      'plannedStartAt': _ts(const Duration(hours: -1)),
      'actualOnlineAt': _ts(const Duration(minutes: -20)),
      'queueEligibleAt': _ts(const Duration(minutes: -20)),
      'todayTrips': 2,
      'todayRejects': 1,
      'todayTimeouts': 0,
      'expiresAt': _ts(const Duration(hours: 8)),
      'taxiType': 'marshrut',
      'scheduleId': 'S1',
      ...over,
    };

void main() {
  group('QueueEntry.fromMap — тўғри маълумот аввалгидек', () {
    test('ҳамма майдон', () {
      final q = QueueEntry.fromMap('998901112233', _good());
      expect(q.badFields, isEmpty);
      expect(q.isDispatchSafe, isTrue);
      expect(q.driverName, 'Ali');
      expect(q.stops, ['Ёрмиш МФЙ', 'Обод МФЙ', 'Гурлан бозори']);
      expect(q.seatsLeft, 4);
      expect(q.price, 5000);
      expect(q.lat, 41.5);
      expect(q.todayTrips, 2);
      expect(q.todayMisses, 1);
      expect(q.scheduleId, 'S1');
      expect(q.isTimeEligible, isTrue);
      expect(q.hasExpired, isFalse);
    });

    test('null / йўқ майдонлар — сукут, бузуқ эмас (аввалги `?? сукут`)', () {
      final q = QueueEntry.fromMap('x', {
        'driverName': null,
        'stops': null,
        'lat': null,
        'todayTrips': null,
        'expiresAt': null,
      });
      expect(q.badFields, isEmpty);
      expect(q.direction, 'forward');
      expect(q.stops, isEmpty);
      expect(q.todayTrips, 0);
      expect(QueueEntry.fromMap('y', null).badFields, isEmpty);
    });

    test('double сонлар — toInt (аввалгидек)', () {
      final q = QueueEntry.fromMap('x', _good(over: {'price': 5000.7, 'seatsLeft': 3.0}));
      expect(q.price, 5000);
      expect(q.seatsLeft, 3);
      expect(q.badFields, isEmpty);
    });
  });

  group('QueueEntry.fromMap — бузуқ тур ЙИҚИТМАЙДИ', () {
    const weird = <Object>[
      5,
      'x',
      true,
      <Object?>[1, null],
      {'a': 1},
      double.nan,
      double.infinity,
    ];
    final fields = _good().keys.toList();

    for (final f in fields) {
      test('$f — ҳар хил нотўғри тур: хато йўқ, майдон бузуқ деб белгиланади', () {
        for (final v in weird) {
          final good = _good();
          final sameKind = (good[f] is String && v is String) ||
              (good[f] is num && v is num && v.isFinite) ||
              (good[f] is List && v is List && v.every((e) => e is String));
          late QueueEntry q;
          expect(() => q = QueueEntry.fromMap('998900000001', _good(over: {f: v})),
              returnsNormally);
          if (!sameKind) {
            expect(q.badFields, contains(f), reason: '$f=$v');
          }
        }
      });
    }

    test('Timestamp ўрнига string — сукут (null) ва бузуқ', () {
      final q = QueueEntry.fromMap('x', _good(over: {'queueEligibleAt': '2026-12-15'}));
      expect(q.queueEligibleAt, isNull);
      expect(q.badFields, {'queueEligibleAt'});
    });

    test('stops ичида string бўлмаган элемент — фақат string\'лар қолади, бузуқ', () {
      final q = QueueEntry.fromMap('x', _good(over: {'stops': ['A', 7, null, 'B']}));
      expect(q.stops, ['A', 'B']);
      expect(q.badFields, {'stops'});
      expect(q.isDispatchSafe, isFalse);
    });

    test('NaN / Infinity сонлар — 0 / null (аввал toInt() хато берарди)', () {
      final q = QueueEntry.fromMap('x', _good(over: {
        'todayTrips': double.nan,
        'price': double.infinity,
        'lat': double.nan,
      }));
      expect(q.todayTrips, 0);
      expect(q.price, 0);
      expect(q.lat, isNull);
      expect(q.badFields, {'todayTrips', 'price', 'lat'});
    });

    test('яроқсиз scheduleId (\'/\' бор) — бўш ва бузуқ (schedules.doc() йиқилмасин)', () {
      final q = QueueEntry.fromMap('x', _good(over: {'scheduleId': 'a/b'}));
      expect(q.scheduleId, '');
      expect(q.badFields, {'scheduleId'});
      expect(QueueEntry.isValidDocId('S1'), isTrue);
      for (final bad in ['', '.', '..', '__x__', 'a/b']) {
        expect(QueueEntry.isValidDocId(bad), isFalse, reason: bad);
      }
    });

    test('фақат кўрсатиш майдони бузуқ — ёзув dispatch\'га ярайди', () {
      final q = QueueEntry.fromMap('x', _good(over: {
        'driverName': 5,
        'car': ['x'],
        'lat': 'x',
        'plannedStartAt': 1,
        'seatsLeft': 'x',
      }));
      expect(q.isDispatchSafe, isTrue);
      expect(q.driverName, '');
      expect(q.lat, isNull);
    });
  });

  group('eligibleMarshrutCandidates — бузуқ ёзув ташланади, рўйхат қолади', () {
    QueueEntry e(String id, [Map<String, dynamic> over = const {}]) =>
        QueueEntry.fromMap(id, _good(over: over));

    test('бузуқ критик майдонли ҳайдовчи ташланади, қолганлари қолади', () {
      final list = QueueRepository.eligibleMarshrutCandidates(
        [
          e('d1'),
          e('d2', {'stops': ['Ёрмиш МФЙ', 1]}),
          e('d3', {'todayTrips': 'abc'}),
          e('d4', {'expiresAt': 'tomorrow'}),
          e('d5', {'driverName': 5}),
          e('d6', {'scheduleId': 'x/y'}),
        ],
        pickupMfy: 'Ёрмиш МФЙ',
        dropoffMfy: 'Гурлан бозори',
        where: 'test',
      );
      expect(list.map((q) => q.driverId), ['d1', 'd5']);
    });

    test('аввалги фильтрлар ўзгармади: истисно, нарх 0, муддат, вақт, йўналиш', () {
      final list = QueueRepository.eligibleMarshrutCandidates(
        [
          e('ok'),
          e('excluded'),
          e('noprice', {'price': 0}),
          e('expired', {'expiresAt': _ts(const Duration(minutes: -1))}),
          e('notyet', {
            'actualOnlineAt': null,
            'queueEligibleAt': _ts(const Duration(hours: 1)),
          }),
          e('noschedule', {'scheduleId': ''}),
          e('backward', {'direction': 'backward'}),
        ],
        pickupMfy: 'Ёрмиш МФЙ',
        dropoffMfy: 'Гурлан бозори',
        excludeDriverIds: {'excluded'},
        where: 'test',
      );
      expect(list.map((q) => q.driverId), ['ok']);
    });
  });

  test('scheduleSeatsLeft — бардошли', () {
    expect(QueueRepository.scheduleSeatsLeft({'seatsLeft': 3}), 3);
    expect(QueueRepository.scheduleSeatsLeft({'seatsLeft': 2.0}), 2);
    expect(QueueRepository.scheduleSeatsLeft({'seatsLeft': '3'}), 0);
    expect(QueueRepository.scheduleSeatsLeft({'seatsLeft': double.nan}), 0);
    expect(QueueRepository.scheduleSeatsLeft(null), 0);
  });

  test('лог: фақат ID думи ва майдон НОМЛАРИ (қиймат, телефон йўқ)', () {
    final q = QueueEntry.fromMap('998901234567',
        _good(over: {'driverName': 77, 'stops': ['A', 9]}));
    final line = QueueEntry.badDataLogLine(q, where: 'dispatch', result: 'skipped')!;
    final m = jsonDecode(line) as Map<String, dynamic>;
    expect(m['action'], 'queue_entry_bad_data');
    expect(m['driverTail'], '4567');
    expect(m['fields'], ['driverName', 'stops']);
    expect(m['result'], 'skipped');
    expect(line.contains('998901234567'), isFalse);
    expect(line.contains('+998901112233'), isFalse);
    expect(line.contains('Ali'), isFalse);
    expect(QueueEntry.badDataLogLine(QueueEntry.fromMap('x', _good()),
        where: 'dispatch', result: 'skipped'), isNull);
  });

  test('compareFairQueue бузуқ калитда ҳам ишлайди (сервер asTs/asInt каби — сукут)', () {
    final a = QueueEntry.fromMap('a', _good(over: {'queueEligibleAt': 'x'}));
    final b = QueueEntry.fromMap('b', _good());
    // a.queueEligibleAt null → охирида.
    expect(QueueRepository.positionInQueue([a, b], 'b'), 1);
    expect(QueueRepository.positionInQueue([a, b], 'a'), 2);
  });
}
