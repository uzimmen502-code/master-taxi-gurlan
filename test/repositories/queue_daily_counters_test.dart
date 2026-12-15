import 'package:ava_gurlan/repositories/queue_daily_counters.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-15 («тузат»): шу Тошкент кунида қайта рўйхат кунлик
/// ҳисоблагичларни 0 қилмайди; фақат янги кунда 0.
/// Сервер нусхаси `counterResetAllowed` (functions/test/queue_sort_key_guard_cf
/// R5) — шу вақтлар билан бир хил натижа.

void main() {
  // Тошкент 12:00, 15-дек (UTC 07:00).
  final now = DateTime.utc(2026, 12, 15, 7);
  const queue = {'todayTrips': 6, 'todayRejects': 2, 'todayTimeouts': 1};
  const kept = QueueDailyCounters(todayTrips: 6, todayRejects: 2, todayTimeouts: 1);

  ({QueueDailyCounters counters, bool kept}) reg(DateTime? prevCreated,
          {Map<String, dynamic>? data = queue}) =>
      QueueDailyCounters.forRegistration(
          queueData: data, prevScheduleCreatedAt: prevCreated, now: now);

  test('шу кунда қайта рўйхат — ҳисоблагичлар САҚЛАНАДИ', () {
    final r = reg(DateTime.utc(2026, 12, 15, 2)); // Тошкент 07:00
    expect(r.kept, isTrue);
    expect(r.counters, kept);
    expect(r.counters.toMap(), queue);
  });

  test('эртаси кун рўйхат — 0', () {
    final r = reg(DateTime.utc(2026, 12, 14, 7));
    expect(r.kept, isFalse);
    expect(r.counters, QueueDailyCounters.zero);
    expect(r.counters.toMap(),
        {'todayTrips': 0, 'todayRejects': 0, 'todayTimeouts': 0});
  });

  test('чегара — Тошкент ярим тун (UTC 19:00), қурилма вақт зонасига боғлиқ эмас', () {
    expect(reg(DateTime.utc(2026, 12, 14, 18, 59, 59)).kept, isFalse,
        reason: 'Тошкент 14-дек 23:59:59 — ўтган кун');
    expect(reg(DateTime.utc(2026, 12, 14, 19)).kept, isTrue,
        reason: 'Тошкент 15-дек 00:00:00 — шу кун');
    // Маҳаллий (UTC эмас) DateTime ҳам бир хил натижа беради.
    expect(reg(DateTime.utc(2026, 12, 14, 19).toLocal()).kept, isTrue);
  });

  test('жадвал йўқ / createdAt йўқ / queue ҳужжати йўқ — 0 (сервер ҳам ноллашга рухсат беради)', () {
    expect(reg(null).kept, isFalse);
    expect(reg(DateTime.utc(2026, 12, 15, 2), data: null).counters,
        QueueDailyCounters.zero);
  });

  test('соат фарқи: жадвал «келажакда» — шу кун деб (сақланади; сервер ҳам ноллашни рад этади)', () {
    expect(reg(DateTime.utc(2026, 12, 15, 8)).kept, isTrue);
  });

  test('бузуқ қийматлар: string / NaN / манфий → 0', () {
    final c = QueueDailyCounters.fromMap(
        {'todayTrips': 'x', 'todayRejects': double.nan, 'todayTimeouts': -4});
    expect(c, QueueDailyCounters.zero);
    expect(QueueDailyCounters.fromMap({'todayTrips': 2.9}).todayTrips, 2);
    expect(QueueDailyCounters.fromMap(null), QueueDailyCounters.zero);
  });

  test('atLeast — ҳеч бир ҳисоблагич камаймайди (join)', () {
    const a = QueueDailyCounters(todayTrips: 5, todayRejects: 0, todayTimeouts: 2);
    const b = QueueDailyCounters(todayTrips: 3, todayRejects: 1, todayTimeouts: 2);
    expect(a.atLeast(b),
        const QueueDailyCounters(todayTrips: 5, todayRejects: 1, todayTimeouts: 2));
    expect(b.atLeast(a), a.atLeast(b));
  });
}
