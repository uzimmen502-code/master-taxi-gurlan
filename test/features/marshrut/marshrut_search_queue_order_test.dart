import 'package:ava_gurlan/features/marshrut/passenger/controllers/marshrut_search_controller.dart';
import 'package:ava_gurlan/models/queue_entry.dart';
import 'package:ava_gurlan/models/schedule.dart';
import 'package:ava_gurlan/models/schedule_search_result.dart';
import 'package:ava_gurlan/repositories/queue_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-15 («ҳа»): йўловчи қидирув рўйхати тартиби — сервер
/// қўриқлайдиган `queue` маълумотидан (dispatch «ЧАҚИРИШ» билан бир хил
/// [QueueRepository.compareFairQueue]), ҳайдовчи ўзи ёза оладиган `schedules`
/// нусхасидан эмас. Фақат кўрсатиш тартиби.

final _t0 = Timestamp.fromDate(DateTime.utc(2026, 12, 15, 5));
Timestamp _at(int sec) =>
    Timestamp.fromMillisecondsSinceEpoch(_t0.millisecondsSinceEpoch + sec * 1000);

ScheduleSearchResult _r(String driverId,
        {String id = '', int trips = 0, Timestamp? eligible}) =>
    ScheduleSearchResult(
      schedule: Schedule(
        id: id.isEmpty ? 'S_$driverId' : id,
        driverId: driverId,
        todayTrips: trips,
        queueEligibleAt: eligible ?? _at(0),
        actualOnlineAt: _at(0),
      ),
    );

List<String> _ids(List<ScheduleSearchResult> l) =>
    l.map((r) => r.schedule.id).toList();

void main() {
  test('рўйхат навбат тартибида; навбатда йўқ ҳайдовчи кўрсатилмайди', () {
    final out = MarshrutSearchController.orderByQueue(
      [_r('a'), _r('b'), _r('c'), _r('gone')],
      ['c', 'a', 'b'],
    );
    expect(_ids(out), ['S_c', 'S_a', 'S_b']);
  });

  test('жадвал нусхаси алдаса ҳам (todayTrips: 0 / эрта вақт) — навбат тартиби устун', () {
    // «cheat» ўз schedules нусхасида ҳисоблагичларни 0 ва вақтни эрта қилди;
    // қўриқланган queue эса уни охирида кўрсатади.
    final results = [
      _r('honest1', trips: 1, eligible: _at(10)),
      _r('cheat', trips: 0, eligible: _at(-3600)),
      _r('honest2', trips: 2, eligible: _at(20)),
    ];
    final out = MarshrutSearchController.orderByQueue(
        results, ['honest1', 'honest2', 'cheat']);
    expect(_ids(out), ['S_honest1', 'S_honest2', 'S_cheat']);
    // Навбатни ўқиб бўлмаса — аввалги захира (жадвал нусхаси) тартиби.
    final fallback = MarshrutSearchController.orderByQueue(results, null);
    expect(_ids(fallback), ['S_cheat', 'S_honest1', 'S_honest2']);
  });

  test('навбат бўш — рўйхат бўш (аввалгидек: навбатда йўқ — кўрсатилмайди)', () {
    expect(MarshrutSearchController.orderByQueue([_r('a')], const []), isEmpty);
  });

  test('бир ҳайдовчининг икки жадвали — нисбий тартиби сақланади', () {
    final out = MarshrutSearchController.orderByQueue(
      [_r('a', id: 'A2'), _r('b'), _r('a', id: 'A1')],
      ['b', 'a'],
    );
    expect(_ids(out), ['S_b', 'A2', 'A1']);
  });

  test('кирувчи рўйхат ўзгармайди', () {
    final input = [_r('b'), _r('a')];
    MarshrutSearchController.orderByQueue(input, ['a', 'b']);
    expect(_ids(input), ['S_b', 'S_a']);
  });

  test('тартиб манбаи — dispatch билан бир хил compareFairQueue', () {
    QueueEntry q(String id, int trips, int eligibleSec) => QueueEntry(
          driverId: id,
          driverName: id,
          car: '',
          from: '',
          to: '',
          seatsLeft: 1,
          todayTrips: trips,
          queueEligibleAt: _at(eligibleSec).toDate(),
          actualOnlineAt: _at(0).toDate(),
        );
    final queue = [q('x', 2, 0), q('y', 0, 0), q('z', 0, -5)]
      ..sort(QueueRepository.compareFairQueue);
    final order = queue.map((e) => e.driverId).toList();
    expect(order, ['z', 'y', 'x']);
    final out = MarshrutSearchController.orderByQueue(
        [_r('x'), _r('y'), _r('z')], order);
    expect(_ids(out), ['S_z', 'S_y', 'S_x']);
  });
}
