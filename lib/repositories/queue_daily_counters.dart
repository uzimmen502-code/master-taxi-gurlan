import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../core/utils/formatters.dart';
import '../models/queue_entry.dart';

/// Навбатнинг кунлик ҳисоблагичлари (`todayTrips`, `todayRejects`,
/// `todayTimeouts`) — адолатли тартиб калитлари.
///
/// Эга 2026-12-15 («тузат»): ШУ Тошкент кунида қайта рўйхатдан ўтиш
/// (`register`, `registerDriverSchedule`) ёки навбатга қайта кириш (`join`)
/// ҳисоблагичларни 0 ҚИЛМАЙДИ — мавжудлари сақланади. Фақат ЯНГИ кунда 0.
///
/// Кунлик ноллаш учун алоҳида иш йўқ: ноллаш ҳар кунги янги жадвал (қайта
/// рўйхат) билан бўлади. «Ҳисоблагичлар қайси куники» — `queue/{id}` ҳозир
/// боғланган жадвал (`scheduleId`) ЯРАТИЛГАН Тошкент куни
/// (`schedules.createdAt` — serverTimestamp).
///
/// ⚠️ Сервер нусхаси: `functions/marshrut_queue_position.js`
/// `counterResetAllowed` (жадвалнинг `createTime`и) — сервер қўриқчиси шу
/// кунда нолланган ҳисоблагичларни тиклайди. Қоида ўзгарса иккаласи БИРГА.
class QueueDailyCounters {
  const QueueDailyCounters({
    this.todayTrips = 0,
    this.todayRejects = 0,
    this.todayTimeouts = 0,
  });

  static const QueueDailyCounters zero = QueueDailyCounters();

  final int todayTrips;
  final int todayRejects;
  final int todayTimeouts;

  /// Ҳужжатдаги қийматлар; нотўғри тур / NaN / манфий → 0 (сервер ҳам шундай
  /// ҳисоблайди: `asInt`, манфий — тикланади).
  factory QueueDailyCounters.fromMap(Map<String, dynamic>? d) =>
      QueueDailyCounters(
        todayTrips: _count(d?['todayTrips']),
        todayRejects: _count(d?['todayRejects']),
        todayTimeouts: _count(d?['todayTimeouts']),
      );

  static int _count(Object? v) {
    if (v is num && v.isFinite) {
      final n = v.toInt();
      return n < 0 ? 0 : n;
    }
    return 0;
  }

  /// Ҳар майдон бўйича каттаси (ҳеч бир ҳисоблагич камаймасин).
  QueueDailyCounters atLeast(QueueDailyCounters o) => QueueDailyCounters(
        todayTrips: todayTrips > o.todayTrips ? todayTrips : o.todayTrips,
        todayRejects:
            todayRejects > o.todayRejects ? todayRejects : o.todayRejects,
        todayTimeouts:
            todayTimeouts > o.todayTimeouts ? todayTimeouts : o.todayTimeouts,
      );

  Map<String, int> toMap() => {
        'todayTrips': todayTrips,
        'todayRejects': todayRejects,
        'todayTimeouts': todayTimeouts,
      };

  @override
  bool operator ==(Object other) =>
      other is QueueDailyCounters &&
      other.todayTrips == todayTrips &&
      other.todayRejects == todayRejects &&
      other.todayTimeouts == todayTimeouts;

  @override
  int get hashCode => Object.hash(todayTrips, todayRejects, todayTimeouts);

  @override
  String toString() =>
      'QueueDailyCounters($todayTrips, $todayRejects, $todayTimeouts)';

  /// Қайта рўйхатда ёзиладиган ҳисоблагичлар — СОФ қоида.
  ///
  /// [queueData] — ҳозирги `queue/{id}` (йўқ → null);
  /// [prevScheduleCreatedAt] — шу ҳужжат боғланган жадвал (`scheduleId`)
  /// яратилган вақт (жадвал йўқ / ўқиб бўлмади / `createdAt` йўқ → null).
  /// Жадвал ШУ Тошкент кунида (ёки «келажакда» — соат фарқи) яратилган бўлса —
  /// мавжуд ҳисоблагичлар [kept] = true; акс ҳолда (ўтган кун / номаълум) — 0.
  static ({QueueDailyCounters counters, bool kept}) forRegistration({
    required Map<String, dynamic>? queueData,
    required DateTime? prevScheduleCreatedAt,
    required DateTime now,
  }) {
    if (queueData == null || prevScheduleCreatedAt == null) {
      return (counters: zero, kept: false);
    }
    final prevDay = tashkentDayStartUtc(prevScheduleCreatedAt);
    final today = tashkentDayStartUtc(now);
    if (prevDay.isBefore(today)) return (counters: zero, kept: false);
    return (counters: QueueDailyCounters.fromMap(queueData), kept: true);
  }

  /// [forRegistration] учун маълумот — 2 ўқиш (`queue/{driverId}` ва унинг
  /// жадвали). Ўқиб бўлмаса — 0 (аввалги хатти-ҳаракат; шу кун бўлса сервер
  /// қўриқчиси тиклайди).
  static Future<({QueueDailyCounters counters, bool kept})> readForRegistration(
    FirebaseFirestore db,
    String driverId, {
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    if (driverId.isEmpty) return (counters: zero, kept: false);
    try {
      final q = await db.collection('queue').doc(driverId).get();
      final data = q.data();
      DateTime? created;
      final sid = data?['scheduleId'];
      if (sid is String && QueueEntry.isValidDocId(sid)) {
        final s = await db.collection('schedules').doc(sid).get();
        final c = s.data()?['createdAt'];
        if (c is Timestamp) created = c.toDate();
      }
      return forRegistration(
        queueData: data,
        prevScheduleCreatedAt: created,
        now: at,
      );
    } catch (_) {
      debugPrint('{"action":"queue_daily_counters_read","result":"error",'
          '"errorCode":"QUEUE_COUNTERS_READ_FAILED"}');
      return (counters: zero, kept: false);
    }
  }
}
