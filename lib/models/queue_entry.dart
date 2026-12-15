import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../utils/gurlan_places.dart';

/// `queue/{driverId}` ҳужжатини ифодалайди.
class QueueEntry {
  const QueueEntry({
    required this.driverId,
    required this.driverName,
    required this.car,
    this.driverPhone = '',
    this.plate = '',
    required this.from,
    required this.to,
    required this.seatsLeft,
    this.price = 0,
    this.direction = 'forward',
    this.stops = const [],
    this.lat,
    this.lng,
    this.onlineAt,
    this.plannedStartAt,
    this.actualOnlineAt,
    this.queueEligibleAt,
    this.todayTrips = 0,
    this.todayRejects = 0,
    this.todayTimeouts = 0,
    this.expiresAt,
    this.taxiType = '',
    this.scheduleId = '',
    this.badFields = const {},
  });

  final String driverId;
  final String driverName;
  final String driverPhone;
  final String car;
  final String plate;
  final String from;
  final String to;
  final int seatsLeft;
  final int price;
  final String direction;
  final List<String> stops;
  final double? lat;
  final double? lng;
  final DateTime? onlineAt;
  final DateTime? plannedStartAt;
  final DateTime? actualOnlineAt;
  final DateTime? queueEligibleAt;
  final int todayTrips;
  final int todayRejects;
  final int todayTimeouts;
  final DateTime? expiresAt;
  final String taxiType;
  final String scheduleId;

  /// Ҳужжатда нотўғри турда келган майдонлар — сукут қийматга
  /// зарарсизлантирилди (эга 2026-12-15, «ҳа, тузат»).
  final Set<String> badFields;

  /// Бузуқ бўлса ёзув dispatch ва йўловчи рўйхатидан ТАШЛАНАДИГАН майдонлар:
  /// йўналиш, муддат, жадвал, нарх ва адолатли тартиб калитлари. Уларни
  /// сукутга алмаштириш нотўғри ҳайдовчига таклиф юбориши ёки навбатда
  /// олдинга ўтказиши мумкин. Қолганлари (исм, телефон, машина, GPS, ўрин,
  /// режа вақти) — фақат кўрсатиш учун: зарарсизлантирилади, ёзув қолади.
  static const Set<String> dispatchCriticalFields = {
    'from',
    'to',
    'direction',
    'stops',
    'scheduleId',
    'price',
    'expiresAt',
    'queueEligibleAt',
    'actualOnlineAt',
    'onlineAt',
    'todayTrips',
    'todayRejects',
    'todayTimeouts',
  };

  /// Dispatch/рўйхат учун ишончлими (критик майдонлардан бирортаси бузуқ эмас).
  bool get isDispatchSafe => !badFields.any(dispatchCriticalFields.contains);

  bool get hasExpired {
    final e = expiresAt;
    if (e == null) return false;
    return e.isBefore(DateTime.now());
  }

  bool get isTimeEligible {
    if (actualOnlineAt != null) return true;
    final eligible = queueEligibleAt;
    if (eligible == null) return false;
    return !eligible.isAfter(DateTime.now());
  }

  int get todayMisses => todayRejects + todayTimeouts;

  bool routeAllows(String fromMfy, String toMfy) {
    final normalize = GurlanPlaces.normalizeMfyName;
    final normFromMfy = normalize(fromMfy);
    final normToMfy = normalize(toMfy);

    if (stops.isEmpty) {
      if (normFromMfy.isEmpty || normToMfy.isEmpty) return true;
      final f = normalize(from).toLowerCase();
      final t = normalize(to).toLowerCase();
      return f.contains(normFromMfy.toLowerCase()) ||
          t.contains(normToMfy.toLowerCase());
    }
    final normalizedStops = stops.map(normalize).toList();
    if (normFromMfy.isNotEmpty && !normalizedStops.contains(normFromMfy)) {
      return false;
    }
    if (normToMfy.isEmpty) return true;
    if (!normalizedStops.contains(normToMfy)) return false;
    final fromIdx = normalizedStops.indexOf(normFromMfy);
    final toIdx = normalizedStops.indexOf(normToMfy);
    if (fromIdx == -1 || toIdx == -1) return false;
    return direction == 'forward' ? fromIdx < toIdx : fromIdx > toIdx;
  }

  factory QueueEntry.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      QueueEntry.fromMap(doc.id, doc.data());

  /// Бардошли ўқиш (эга 2026-12-15, «ҳа, тузат»): аввал қатъий `as` cast'лар
  /// эди — битта ҳайдовчи бирор майдонга нотўғри тур ёзса,
  /// `findNextEligibleMarshrutDrivers` ҲАР бир йўловчида йиқиларди. Энди
  /// нотўғри майдон сукут қийматга алмаштирилади ва [badFields] га ёзилади;
  /// тўғри маълумотда натижа аввалгидек.
  factory QueueEntry.fromMap(String id, Map<String, dynamic>? data) {
    final r = _TolerantReader(data ?? const <String, dynamic>{});
    final scheduleId = r.str('scheduleId');
    // Жадвал ID'си `schedules.doc(id)` га тушади — '/' ва ҳ.к. бўлса SDK хато
    // ташлайди (бутун рўйхат йиқилади). Яроқсиз ID — бузуқ майдон.
    final validScheduleId = scheduleId.isEmpty || isValidDocId(scheduleId);
    if (!validScheduleId) r.bad.add('scheduleId');
    return QueueEntry(
      driverId: id,
      driverName: r.str('driverName'),
      driverPhone: r.str('driverPhone'),
      car: r.str('car'),
      plate: r.str('plate'),
      from: r.str('from'),
      to: r.str('to'),
      seatsLeft: r.integer('seatsLeft'),
      price: r.integer('price'),
      direction: r.str('direction', fallback: 'forward'),
      stops: r.strList('stops'),
      lat: r.dbl('lat'),
      lng: r.dbl('lng'),
      onlineAt: r.date('onlineAt'),
      plannedStartAt: r.date('plannedStartAt'),
      actualOnlineAt: r.date('actualOnlineAt'),
      queueEligibleAt: r.date('queueEligibleAt'),
      todayTrips: r.integer('todayTrips'),
      todayRejects: r.integer('todayRejects'),
      todayTimeouts: r.integer('todayTimeouts'),
      expiresAt: r.date('expiresAt'),
      taxiType: r.str('taxiType'),
      scheduleId: validScheduleId ? scheduleId : '',
      badFields: Set.unmodifiable(r.bad),
    );
  }

  /// Firestore ҳужжат ID'си сифатида яроқлими (`collection.doc(id)` хато
  /// бермайди). Сервер нусхаси: `functions/marshrut_queue_position.js`
  /// `isValidDocId`.
  static bool isValidDocId(String id) =>
      id.isNotEmpty &&
      id.length <= 1500 &&
      !id.contains('/') &&
      id != '.' &&
      id != '..' &&
      !(id.startsWith('__') && id.endsWith('__'));

  // ─── Бузуқ маълумот логи (PII'сиз) ────────────────────────────────────

  static final Set<String> _reported = <String>{};
  static const int _maxReported = 200;

  /// Бузуқ ёзув ҳақида БИР МАРТА (жараён давомида ҳар ҳайдовчи+майдонлар учун)
  /// тузилган лог: ҳайдовчи ID'сининг фақат охирги 4 белгиси, майдон НОМЛАРИ
  /// (қийматлар эмас). [result]: `skipped` (рўйхатдан ташланди) ёки
  /// `neutralised` (сукут қиймат билан қолди).
  static void reportBadData(
    QueueEntry q, {
    required String where,
    required String result,
  }) {
    final line = badDataLogLine(q, where: where, result: result);
    if (line == null) return;
    final key = '$where|${q.driverId}|${(q.badFields.toList()..sort()).join(',')}';
    if (_reported.contains(key) || _reported.length >= _maxReported) return;
    _reported.add(key);
    debugPrint(line);
  }

  /// Лог қатори (бузуқ майдон бўлмаса — null).
  @visibleForTesting
  static String? badDataLogLine(
    QueueEntry q, {
    required String where,
    required String result,
  }) {
    if (q.badFields.isEmpty) return null;
    final id = q.driverId;
    return jsonEncode({
      'action': 'queue_entry_bad_data',
      'where': where,
      'driverTail': id.length > 4 ? id.substring(id.length - 4) : id,
      'fields': q.badFields.toList()..sort(),
      'result': result,
      'errorCode': 'QUEUE_ENTRY_BAD_TYPE',
    });
  }
}

/// Тури нотўғри майдонни сукутга алмаштириб, номини [bad] га қўшади.
/// null / йўқ майдон — бузуқ эмас (аввалги `?? сукут` билан бир хил).
class _TolerantReader {
  _TolerantReader(this.d);

  final Map<String, dynamic> d;
  final Set<String> bad = <String>{};

  String str(String k, {String fallback = ''}) {
    final v = d[k];
    if (v == null) return fallback;
    if (v is String) return v;
    bad.add(k);
    return fallback;
  }

  /// `(x as num?)?.toInt() ?? 0` — NaN/±Infinity'да `toInt()` хато берарди.
  int integer(String k) {
    final v = d[k];
    if (v == null) return 0;
    if (v is num && v.isFinite) return v.toInt();
    bad.add(k);
    return 0;
  }

  double? dbl(String k) {
    final v = d[k];
    if (v == null) return null;
    if (v is num && v.isFinite) return v.toDouble();
    bad.add(k);
    return null;
  }

  DateTime? date(String k) {
    final v = d[k];
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    bad.add(k);
    return null;
  }

  /// Ҳар элемент string бўлиши шарт; бўлмаса — бузуқ (кўрсатиш учун фақат
  /// string элементлар қолади).
  List<String> strList(String k) {
    final v = d[k];
    if (v == null) return const [];
    if (v is! List) {
      bad.add(k);
      return const [];
    }
    final out = <String>[];
    for (final e in v) {
      if (e is String) {
        out.add(e);
      } else {
        bad.add(k);
      }
    }
    return List.unmodifiable(out);
  }
}
