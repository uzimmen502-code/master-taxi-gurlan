import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/marshrut_driver_option.dart';
import '../models/queue_entry.dart';
import '../utils/gurlan_places.dart';
import 'marshrut_driver_repository.dart';
import 'queue_daily_counters.dart';

/// `queue` collection — ҳайдовчи навбати.
///
/// Маршрут-специфик `MarshrutDriverRepository.watchQueuePosition` фақат
/// позицияни қайтаради. Бу repository эса навбат CRUD амалларини ва
/// маҳаллий ҳайдовчининг ўрнини ([readMyPosition]) тақдим этади.
class QueueRepository {
  QueueRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('queue');
  CollectionReference<Map<String, dynamic>> get _schedules =>
      _db.collection('schedules');

  /// Ўрни СЕРВЕРДА ҳисобланадиган навбат турлари (`queue_positions/<тур>`).
  /// ⚠️ Сервер нусхаси: `functions/marshrut_queue_position.js`
  /// `POSITION_TAXI_TYPES` (эга 2026-12-15) — иккаласи БИРГА ўзгарсин.
  static const Set<String> serverPositionTypes = {'marshrut', 'alone'};

  /// Ҳайдовчининг навбатдаги ўрни (1-based; навбатда йўқ → 0) — БИР МАРТА.
  ///
  /// Эга 2026-12-15 (4-тўлқин, «ҳа, тузат»): аввал ҳайдовчи бош экрани бутун
  /// фаол навбатни ТИНГЛАРДИ (`watchByType`) — ҳар уланишда N ўқиш, ҳар
  /// кириш/чиқишда ҳар онлайн ҳайдовчига 1 ўқиш. Маҳаллий навбатдаги ўрин
  /// UI'да кўрсатилмайди (буюртма ҳаммага бирдан — broadcast), фақат қайта
  /// киришни тиклаш учун сақланади (`saveLastPosition` → [join]). Энди
  /// сервер ҳисоблаган БИТТА ҳужжат (`queue_positions/<тур>.order`) керак
  /// пайтда бир марта ўқилади. Ҳужжат йўқ ёки ўқиб бўлмаса (сервер/rules
  /// ҳали чиқмаган ёки қайтарилган) — эски йўл: бутун фаол навбат бир марта
  /// (тартиб қоидаси бир хил — [compareFairQueue]).
  Future<int> readMyPosition({
    required String driverId,
    required String taxiType,
  }) async {
    if (driverId.isEmpty) return 0;
    if (!serverPositionTypes.contains(taxiType)) {
      return _legacyPositionOnce(driverId, taxiType);
    }
    return positionOnceWithFallback(
      serverOrderDoc: () async {
        final snap = await _db
            .collection(MarshrutDriverRepository.queuePositionsCollection)
            .doc(taxiType)
            .get();
        return snap.exists ? snap.data() : null;
      },
      legacy: () => _legacyPositionOnce(driverId, taxiType),
      myDriverId: driverId,
    );
  }

  /// Сервер ҳужжати яроқли бўлса — ундан ([MarshrutDriverRepository.positionFromOrderDoc]);
  /// йўқ / яроқсиз / хато (масалан `permission-denied`) — [legacy].
  @visibleForTesting
  static Future<int> positionOnceWithFallback({
    required Future<Map<String, dynamic>?> Function() serverOrderDoc,
    required Future<int> Function() legacy,
    required String myDriverId,
  }) async {
    Map<String, dynamic>? data;
    try {
      data = await serverOrderDoc();
    } catch (_) {
      data = null;
    }
    final pos = MarshrutDriverRepository.positionFromOrderDoc(data, myDriverId);
    return pos ?? await legacy();
  }

  Future<int> _legacyPositionOnce(String driverId, String taxiType) async {
    final snap = await _col
        .where('taxiType', isEqualTo: taxiType)
        .where('isActive', isEqualTo: true)
        .get();
    return positionInQueue(
        snap.docs.map(QueueEntry.fromDoc).toList(growable: false), driverId);
  }

  /// [entries] адолатли тартибда — [driverId] нинг 1-based ўрни; йўқ → 0.
  /// (`MarshrutDriverRepository` эски йўли ҳам шуни ишлатади — ягона қоида.)
  static int positionInQueue(List<QueueEntry> entries, String driverId) {
    final list = [...entries]..sort(compareFairQueue);
    final i = list.indexWhere((q) => q.driverId == driverId);
    return i < 0 ? 0 : i + 1;
  }

  /// Dispatch timeout policy auto-paused қилган marshrut ҳайдовчилар.
  Stream<List<QueueEntry>> watchAutoPausedMarshrutDrivers() {
    return _col
        .where('taxiType', isEqualTo: 'marshrut')
        .where('isActive', isEqualTo: false)
        .where('autoPausedReason', isEqualTo: 'dispatch_timeout_streak')
        .snapshots()
        .map((snap) {
      final list = snap.docs.map(QueueEntry.fromDoc).toList();
      list.sort((a, b) => a.driverName.compareTo(b.driverName));
      return list;
    });
  }

  Future<void> reactivateAutoPausedDriver(String driverId) async {
    if (driverId.isEmpty) return;
    await _col.doc(driverId).set({
      'isActive': true,
      'dispatchTimeoutStreak': 0,
      'autoPausedReason': FieldValue.delete(),
      'autoPausedAt': FieldValue.delete(),
      'reactivatedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Ҳайдовчини навбатдан чиқариш (логик ўчириш).
  Future<void> leave(String driverId) async {
    if (driverId.isEmpty) return;
    try {
      await _col.doc(driverId).update({'isActive': false});
    } catch (_) {}
  }

  /// Йўловчи қўшилди — `seatsLeft` ни 1 камайтириш. 0 га тушса
  /// `isActive: false` ёзилади.
  Future<void> decrementSeats({
    required String driverId,
    required int currentSeats,
  }) async {
    if (driverId.isEmpty) return;
    if (currentSeats - 1 <= 0) {
      await _col.doc(driverId).update({'isActive': false});
    } else {
      await _col.doc(driverId).update({
        'seatsLeft': FieldValue.increment(-1),
      });
    }
  }

  /// Marshrut dispatch учун 1-навбат → … → 7-навбат тартиби.
  ///
  /// Йўналиш, ўрин, active ва expiry client томонда қайта фильтрланади;
  /// тартиб — [compareFairQueue]. Натижа waiting flow'га мос
  /// `MarshrutDriverOption` list.
  Future<List<MarshrutDriverOption>> findNextEligibleMarshrutDrivers({
    required String pickupMfy,
    required String dropoffMfy,
    int limit = 7,
    Set<String> excludeDriverIds = const {},
  }) async {
    final queue = await orderedEligibleMarshrutEntries(
      pickupMfy: pickupMfy,
      dropoffMfy: dropoffMfy,
      excludeDriverIds: excludeDriverIds,
    );
    return queue
        .take(limit)
        .map(MarshrutDriverOption.fromQueueEntry)
        .toList(growable: false);
  }

  /// Йўналишга мос, ўрни бор фаол marshrut ҳайдовчилари — АДОЛАТЛИ тартибда
  /// ([compareFairQueue]). Dispatch ([findNextEligibleMarshrutDrivers]) ва
  /// йўловчи қидирув рўйхатининг тартиби (эга 2026-12-15, «ҳа») — БИТТА манба.
  ///
  /// Ўқиш: фаол marshrut навбати (N) + номзодлар жадвали (≤ N) — аввалгидек.
  /// Бузуқ ҳужжат бутун рўйхатни йиқитмайди: критик майдони бузуқ ёзув
  /// ташланади, қолганлари зарарсизланади ([QueueEntry.fromMap]); логда фақат
  /// ID думи ва майдон номлари ([where] — `dispatch` / `search`).
  Future<List<QueueEntry>> orderedEligibleMarshrutEntries({
    required String pickupMfy,
    required String dropoffMfy,
    Set<String> excludeDriverIds = const {},
    String where = 'dispatch',
  }) async {
    final snap = await _col
        .where('taxiType', isEqualTo: 'marshrut')
        .where('isActive', isEqualTo: true)
        .get();
    final candidates = eligibleMarshrutCandidates(
      snap.docs.map(QueueEntry.fromDoc),
      pickupMfy: pickupMfy,
      dropoffMfy: dropoffMfy,
      excludeDriverIds: excludeDriverIds,
      where: where,
    );

    final scheduleSnaps = await Future.wait(
      candidates.map((q) => _schedules.doc(q.scheduleId).get()),
    );

    final queue = <QueueEntry>[];
    for (var i = 0; i < candidates.length; i++) {
      if (scheduleSeatsLeft(scheduleSnaps[i].data()) <= 0) continue;
      queue.add(candidates[i]);
    }
    queue.sort(compareFairQueue);
    return queue;
  }

  /// Dispatch ва қидирув учун БИР ХИЛ фильтр (соф): бузуқ (критик) ёзув,
  /// истисно, муддати ўтган, вақти келмаган, жадвалсиз, нархсиз ва йўналишга
  /// мос келмаган ҳайдовчилар ташланади.
  @visibleForTesting
  static List<QueueEntry> eligibleMarshrutCandidates(
    Iterable<QueueEntry> entries, {
    required String pickupMfy,
    required String dropoffMfy,
    Set<String> excludeDriverIds = const {},
    String where = 'dispatch',
  }) {
    final pickup = GurlanPlaces.normalizeMfyName(pickupMfy);
    final dropoff = GurlanPlaces.normalizeMfyName(dropoffMfy);
    final out = <QueueEntry>[];
    for (final q in entries) {
      if (!q.isDispatchSafe) {
        QueueEntry.reportBadData(q, where: where, result: 'skipped');
        continue;
      }
      if (q.badFields.isNotEmpty) {
        QueueEntry.reportBadData(q, where: where, result: 'neutralised');
      }
      if (excludeDriverIds.contains(q.driverId)) continue;
      if (q.hasExpired) continue;
      if (!q.isTimeEligible) continue;
      if (q.scheduleId.isEmpty) continue;
      // Narx belgilanmagan reys dispatch'ga chiqmaydi (fare=0 oldini olish).
      if (q.price <= 0) continue;
      if (!q.routeAllows(pickup, dropoff)) continue;
      out.add(q);
    }
    return out;
  }

  /// Жадвалдаги бўш ўрин (`schedules.seatsLeft`) — бардошли: нотўғри тур /
  /// NaN → 0 (ўрин йўқ деб). Аввал `as num?` cast бутун рўйхатни йиқитарди.
  @visibleForTesting
  static int scheduleSeatsLeft(Map<String, dynamic>? data) {
    final v = data?['seatsLeft'];
    return v is num && v.isFinite ? v.toInt() : 0;
  }

  /// Йўловчи камайди — `seatsLeft` ни 1 ошириш + `isActive: true`.
  Future<void> incrementSeats(String driverId) async {
    if (driverId.isEmpty) return;
    await _col.doc(driverId).set({
      'seatsLeft': FieldValue.increment(1),
      'isActive': true,
    }, SetOptions(merge: true));
  }

  /// Ҳайдовчини навбатга қўшиш. Бугунги аввалги жараёндан позицияни
  /// тиклайди (`last_queue_pos_<driverId>` SharedPreferences калити).
  Future<void> join({
    required String driverId,
    required String driverName,
    required String driverPhone,
    required String car,
    required String plate,
    required String taxiType,
    required String date,
    double? lat,
    double? lng,
  }) async {
    if (driverId.isEmpty) return;
    final sched = await _schedules
        .where('driverId', isEqualTo: driverId)
        .where('date', isEqualTo: date)
        .where('isActive', isEqualTo: true)
        .limit(1)
        .get();
    if (sched.docs.isEmpty) return;
    final data = sched.docs.first.data();
    // Жадвал майдонлари клиент ёзадиган ҳужжатдан — тури нотўғри бўлса сукут
    // (queue rules тип текшируви `join`ни рад этмасин; эга 2026-12-15).
    final plannedRaw = data['plannedStartAt'];
    final plannedStartAt = plannedRaw is Timestamp ? plannedRaw : null;
    // Эга 2026-12-15 («тузат»): навбат калитлари СЕРВЕР вақти — телефон соати
    // ёки офлайн навбатда кутган ёзув ҳайдовчини олдинга ўтказмасин; сервер
    // қўриқчиси (`onMarshrutQueueWrite`) ортга сурилган қийматни тузатади,
    // ҳалол ёзув эса унга тушмаслиги керак. Режа вақти келажакда бўлса — ўзи.
    final Object actualOnlineAt = FieldValue.serverTimestamp();
    final Object queueEligibleAt = plannedStartAt != null &&
            plannedStartAt.toDate().isAfter(DateTime.now())
        ? plannedStartAt
        : FieldValue.serverTimestamp();

    final prefs = await SharedPreferences.getInstance();
    final lastPos = prefs.getInt('last_queue_pos_$driverId') ?? 0;
    final lastDate = prefs.getString('last_queue_date_$driverId') ?? '';
    final isReEntry = lastDate == date && lastPos > 0;

    Timestamp onlineAt;
    if (isReEntry) {
      final queueSnap = await _col
          .where('taxiType', isEqualTo: taxiType)
          .where('isActive', isEqualTo: true)
          .get();
      // Бардошли: бошқа ҳайдовчининг бузуқ `onlineAt`и (Timestamp эмас)
      // ташланади — аввал `as Timestamp?` cast бу ерда йиқиларди.
      final times = queueSnap.docs
          .map((d) => d.data()['onlineAt'])
          .whereType<Timestamp>()
          .toList()
        ..sort((a, b) => a.compareTo(b));
      if (times.length >= lastPos) {
        final ref = times[lastPos - 1].toDate();
        onlineAt = Timestamp.fromDate(ref.add(const Duration(seconds: 1)));
      } else {
        onlineAt = Timestamp.now();
      }
    } else {
      onlineAt = Timestamp.now();
    }

    // Эга 2026-12-15 («тузат»): навбатга қайта кириш кунлик ҳисоблагичларни
    // НОЛЛАМАЙДИ — мавжуд `queue` қийматлари сақланади (жадвалдагидан кам
    // бўлмайди). Ноллаш фақат янги кун рўйхатида
    // ([QueueDailyCounters.readForRegistration]); `join` янги жадвал
    // яратмайди, сервер қўриқчиси ҳам бу ерда камайишни тиклайди.
    final existing = await _col.doc(driverId).get();
    final counters = QueueDailyCounters.fromMap(existing.data())
        .atLeast(QueueDailyCounters.fromMap(data));

    await _col.doc(driverId).set({
      'driverId': driverId,
      'driverName': driverName,
      'driverPhone': driverPhone,
      'car': car,
      'plate': plate,
      'taxiType': taxiType,
      'from': _strOr(data['from'], ''),
      'to': _strOr(data['to'], ''),
      'scheduleId': sched.docs.first.id,
      'seats': _numOr(data['seats'], 4),
      'seatsLeft': _numOr(data['seatsLeft'], 4),
      'date': date,
      'onlineAt': onlineAt,
      if (plannedStartAt != null) 'plannedStartAt': plannedStartAt,
      'actualOnlineAt': actualOnlineAt,
      'queueEligibleAt': queueEligibleAt,
      ...counters.toMap(),
      'isActive': true,
      'lat': lat,
      'lng': lng,
    });

    await prefs.setString('last_queue_date_$driverId', date);
  }

  /// Текущий позицияни SharedPreferences'га ёзиш — кейинги cessión'да
  /// тиклаш учун.
  Future<void> saveLastPosition({
    required String driverId,
    required int position,
  }) async {
    if (driverId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('last_queue_pos_$driverId', position);
  }

  /// Сессияни тозалаш (иш тугатилди).
  Future<void> clearLastPosition(String driverId) async {
    if (driverId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('last_queue_pos_$driverId', 0);
    await prefs.setString('last_queue_date_$driverId', '');
  }

  /// Адолатли навбат тартиби (dispatch ва ўрин).
  /// ⚠️ Сервер нусхаси: `functions/marshrut_queue_position.js` `compareFairQueue`
  /// (эга 2026-12-15) — қоида ўзгарса иккаласи БИРГА ўзгарсин.
  static int compareFairQueue(QueueEntry a, QueueEntry b) {
    final byEligible =
        _compareNullableDate(a.queueEligibleAt, b.queueEligibleAt);
    if (byEligible != 0) return byEligible;

    final byTrips = a.todayTrips.compareTo(b.todayTrips);
    if (byTrips != 0) return byTrips;

    final byMisses = a.todayMisses.compareTo(b.todayMisses);
    if (byMisses != 0) return byMisses;

    final byActualOnline =
        _compareNullableDate(a.actualOnlineAt, b.actualOnlineAt);
    if (byActualOnline != 0) return byActualOnline;

    return _compareNullableDate(a.onlineAt, b.onlineAt);
  }

  static int _compareNullableDate(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return a.compareTo(b);
  }

  static String _strOr(Object? v, String fallback) =>
      v is String ? v : fallback;

  static num _numOr(Object? v, num fallback) =>
      v is num && v.isFinite ? v : fallback;
}
