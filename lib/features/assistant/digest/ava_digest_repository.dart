import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../supermarket/data/sm_price_index_repository.dart' show FirebaseSmPriceIndexApi;
import '../../supermarket/domain/sm_price_index.dart';
import 'ava_digest_model.dart';

/// «Бугун AVA'да» маълумотини ўқиш (37-банд — нарх ва тезлик):
/// * туман ва мамлакат ҳужжатлари (2 get) + вилоят нарх индекси (1 get) — қурилмада [kAvaDigestDocsTtl] кэш;
/// * `getMyDigest` (шахсий) — СОАТИГА энг кўпи билан БИР чақирув (муваффақиятсиз уриниш ҳам ҳисобланади);
/// * бошқа вилоятлар (гуруҳ ҳужжати, ҳар гуруҳга 1 get) — фақат тўлиқ экранда, сессия хотирасида [kAvaDigestDocsTtl].
/// Ёзиш йўқ (ҳужжатларни фақат сервер ёзади; rules: фақат битта ҳужжат get). Сервер маълумоти кунига бир марта
/// (эрта тонгда) ҳисобланади (эга 2026-12-17) — 1 соатлик кэш етарли.
abstract class AvaDigestApi {
  /// Ҳужжат маълумоти; йўқ — `null`. Тармоқ хатоси — ташланади.
  Future<Map<String, dynamic>?> getDoc(String collection, String id);

  /// `getMyDigest({terms})` жавоби.
  Future<Map<String, dynamic>> myDigest(List<String> terms);
}

class FirebaseAvaDigestApi implements AvaDigestApi {
  FirebaseAvaDigestApi({FirebaseFirestore? db, FirebaseFunctions? functions})
      : _db = db,
        _fns = functions;

  final FirebaseFirestore? _db;
  final FirebaseFunctions? _fns;

  @override
  Future<Map<String, dynamic>?> getDoc(String collection, String id) async {
    final s = await (_db ?? FirebaseFirestore.instance).collection(collection).doc(id).get();
    return s.exists ? s.data() : null;
  }

  @override
  Future<Map<String, dynamic>> myDigest(List<String> terms) async {
    final r = await (_fns ?? FirebaseFunctions.instance)
        .httpsCallable('getMyDigest')
        .call<Object?>({if (terms.isNotEmpty) 'terms': terms});
    return _jsonSafe(r.data) as Map<String, dynamic>? ?? const {};
  }
}

/// Callable/Firestore жавобини JSON шаклига (калит — String; Timestamp — мс; бошқа тур — ташланади).
Object? _jsonSafe(Object? v) {
  if (v == null || v is String || v is bool || v is int) return v;
  if (v is double) return v.isFinite ? v : null;
  if (v is Timestamp) return v.millisecondsSinceEpoch;
  if (v is Map) {
    return <String, dynamic>{
      for (final e in v.entries)
        if (e.key is String) e.key as String: _jsonSafe(e.value),
    };
  }
  if (v is List) return [for (final x in v) _jsonSafe(x)];
  return null;
}

const kAvaDigestDocsTtl = Duration(hours: 1);
const kAvaDigestPersonalEvery = Duration(hours: 1);

/// Ҳужжат коллекциялари (сервер `daily_digest.js`: DIGEST, NATIONAL_DOC).
const kAvaDistrictDigestCollection = 'district_digest';
const kAvaDigestMetaCollection = 'district_digest_meta';
const kAvaDigestNationalId = 'national';

/// Бир очилишдаги маълумот (кэшдан ёки серверадан).
@immutable
class AvaDigestData {
  const AvaDigestData({
    this.district = AvaDigestCounts.empty,
    this.national = AvaDigestCounts.empty,
    this.personal = AvaDigestPersonal.off,
    this.region,
  });

  static const empty = AvaDigestData();

  final AvaDigestCounts district;
  final AvaDigestCounts national;
  final AvaDigestPersonal personal;

  /// Вилоят нарх индекси (эски — [SmPriceIndex.isFreshAt] бўлмаса — `null`).
  final SmPriceIndex? region;
}

class AvaDigestRepository {
  AvaDigestRepository({AvaDigestApi? api, Future<SharedPreferences> Function()? prefs, DateTime Function()? now})
      : _api = api ?? FirebaseAvaDigestApi(),
        _prefs = prefs ?? SharedPreferences.getInstance,
        _now = now ?? DateTime.now;

  final AvaDigestApi _api;
  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _now;

  static const kDocsKey = 'ava_digest_docs_v1';
  static const kPersonalKey = 'ava_digest_personal_v1';

  /// Гуруҳ ҳужжатлари — сессия хотирасида (тўлиқ экран қайта очилса қайта ўқилмайди).
  static final _groups = <String, ({SmPriceIndex? value, DateTime at})>{};

  @visibleForTesting
  static void resetForTest() => _groups.clear();

  Future<SharedPreferences?> _p() async {
    try {
      return await _prefs();
    } catch (e) {
      debugPrint('[AvaDigest] PREFS_UNAVAILABLE: $e');
      return null;
    }
  }

  Map<String, dynamic>? _read(SharedPreferences? p, String key) {
    try {
      final raw = p?.getString(key);
      if (raw == null || raw.isEmpty) return null;
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : null;
    } catch (e) {
      debugPrint('[AvaDigest] CACHE_READ_FAILED $key: $e');
      return null;
    }
  }

  Future<void> _write(SharedPreferences? p, String key, Map<String, dynamic> v) async {
    try {
      await p?.setString(key, jsonEncode(v));
    } catch (e) {
      debugPrint('[AvaDigest] CACHE_WRITE_FAILED $key: $e');
    }
  }

  /// Нарх ҳужжатидан фақат керакли майдонлар (Timestamp ва ортиқча майдон кэшга тушмайди).
  static Map<String, dynamic>? _priceDoc(Map<String, dynamic>? d) => d == null
      ? null
      : _jsonSafe({
          'day': d['day'],
          'rows': d['rows'],
          'lowDataBelow': d['lowDataBelow'],
          'minSellers': d['minSellers'],
        }) as Map<String, dynamic>;

  /// Маълумот: [districtId] — туман ҳужжати, [regionId] — нарх индекси, [phone] — шахсий (рақамсиз меҳмонда
  /// `getMyDigest` чақирилмайди), [terms] — қурилмадаги охирги қидирувлар (≤ 3, сервер ҳам қирқади).
  Future<AvaDigestData> load({
    required String districtId,
    required String regionId,
    required String phone,
    List<String> terms = const [],
  }) async {
    final p = await _p();
    final now = _now();
    final docs = await _loadDocs(p, now, districtId: districtId, regionId: regionId);
    final personal = await _loadPersonal(p, now, phone: phone, terms: terms);
    SmPriceIndex? region;
    final rd = docs['region'];
    if (regionId.isNotEmpty && rd is Map) {
      final idx = SmPriceIndex.fromMap(regionId, Map<String, dynamic>.from(rd), region: true);
      region = idx != null && idx.isFreshAt(now) ? idx : null;
    }
    return AvaDigestData(
      district: AvaDigestCounts.fromMap(docs['district']),
      national: AvaDigestCounts.fromMap(docs['national']),
      personal: personal,
      region: region,
    );
  }

  Future<Map<String, dynamic>> _loadDocs(SharedPreferences? p, DateTime now,
      {required String districtId, required String regionId}) async {
    final cached = _read(p, kDocsKey);
    final at = cached?['at'];
    final fresh = cached != null &&
        at is int &&
        cached['districtId'] == districtId &&
        cached['regionId'] == regionId &&
        now.millisecondsSinceEpoch - at >= 0 &&
        now.millisecondsSinceEpoch - at < kAvaDigestDocsTtl.inMilliseconds;
    if (fresh) return cached;
    final id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
    try {
      final results = await Future.wait<Map<String, dynamic>?>([
        id.hasMatch(districtId) ? _api.getDoc(kAvaDistrictDigestCollection, districtId) : Future.value(),
        _api.getDoc(kAvaDigestMetaCollection, kAvaDigestNationalId),
        id.hasMatch(regionId) ? _api.getDoc(FirebaseSmPriceIndexApi.regionCollection, regionId) : Future.value(),
      ]);
      final out = <String, dynamic>{
        'at': now.millisecondsSinceEpoch,
        'districtId': districtId,
        'regionId': regionId,
        'district': AvaDigestCounts.fromMap(results[0]).toJson(),
        'national': AvaDigestCounts.fromMap(results[1]).toJson(),
        'region': _priceDoc(results[2]),
      };
      await _write(p, kDocsKey, out);
      return out;
    } catch (e) {
      // Тармоқ хатоси — эски кэш (шу туман бўлса), йўқ — бўш (бўлимлар яширилади). 25-банд: фойдаланувчига матн йўқ.
      debugPrint('[AvaDigest] DIGEST_DOCS_READ_FAILED: $e');
      if (cached != null && cached['districtId'] == districtId) return cached;
      return const {};
    }
  }

  Future<AvaDigestPersonal> _loadPersonal(SharedPreferences? p, DateTime now,
      {required String phone, required List<String> terms}) async {
    if (phone.length < 9) return AvaDigestPersonal.off;
    final cached = _read(p, kPersonalKey);
    final at = cached?['at'];
    final sameUser = cached != null && cached['uid'] == phone;
    final recent = sameUser &&
        at is int &&
        now.millisecondsSinceEpoch - at >= 0 &&
        now.millisecondsSinceEpoch - at < kAvaDigestPersonalEvery.inMilliseconds;
    if (recent) return AvaDigestPersonal.fromMap(cached['data']);
    // Уриниш олдиндан ёзилади: хато бўлса ҳам соатига бир чақирув (сервер нархи, 37-банд).
    final attempt = <String, dynamic>{'at': now.millisecondsSinceEpoch, 'uid': phone, 'data': sameUser ? cached['data'] : null};
    await _write(p, kPersonalKey, attempt);
    try {
      final data = await _api.myDigest(terms.take(3).toList());
      await _write(p, kPersonalKey, {...attempt, 'data': data});
      return AvaDigestPersonal.fromMap(data);
    } catch (e) {
      debugPrint('[AvaDigest] MY_DIGEST_FAILED: $e');
      return AvaDigestPersonal.fromMap(attempt['data']);
    }
  }

  /// S5 робот пуфакчаси учун: қурилмадаги охирги `getMyDigest` жавоби (шу фойдаланувчи, бугунги). Тармоқ ЙЎҚ.
  Future<AvaDigestPersonal> cachedPersonal({required String phone}) async {
    final cached = _read(await _p(), kPersonalKey);
    final at = cached?['at'];
    if (cached == null || at is! int || phone.length < 9 || cached['uid'] != phone) return AvaDigestPersonal.off;
    if (avaDigestDayKey(DateTime.fromMillisecondsSinceEpoch(at)) != avaDigestDayKey(_now())) return AvaDigestPersonal.off;
    return AvaDigestPersonal.fromMap(cached['data']);
  }

  /// Совуқ очилиш саломи учун (эга 2026-12-19, «дайжест сонлари, янги ўқишсиз»): қурилмадаги дайжест кэшидан шу
  /// туманнинг БУГУНГИ «Ҳудуд янгиликлари» сонлари йиғиндиси. Тармоқ ЙЎҚ; кэш йўқ, бошқа туман ёки бошқа кун — 0.
  Future<int> cachedNewsTotal({required String districtId}) async {
    final cached = _read(await _p(), kDocsKey);
    final at = cached?['at'];
    if (cached == null || at is! int || districtId.isEmpty || cached['districtId'] != districtId) return 0;
    if (avaDigestDayKey(DateTime.fromMillisecondsSinceEpoch(at)) != avaDigestDayKey(_now())) return 0;
    return AvaDigestCounts.fromMap(cached['district']).news.values.fold<int>(0, (a, b) => a + b);
  }

  /// Бошқа вилоятлар учун гуруҳ ҳужжати (`sm_price_index_groups/{groupId}`), сессияда [kAvaDigestDocsTtl].
  Future<SmPriceIndex?> loadGroup(String groupId) async {
    final now = _now();
    final hit = _groups[groupId];
    if (hit != null && now.difference(hit.at) < kAvaDigestDocsTtl) return hit.value;
    try {
      final d = await _api.getDoc(FirebaseSmPriceIndexApi.groupCollection, groupId);
      final idx = d == null ? null : SmPriceIndex.fromMap(groupId, d, region: false);
      final v = idx != null && idx.isFreshAt(now) ? idx : null;
      _groups[groupId] = (value: v, at: now);
      return v;
    } catch (e) {
      debugPrint('[AvaDigest] SM_PRICE_GROUP_READ_FAILED $groupId: $e');
      return null;
    }
  }
}

/// Қурилмадаги белгилар (SharedPreferences, ҳар бири try/catch). Firestore'га ёзилмайди.
class AvaDigestStore {
  AvaDigestStore({Future<SharedPreferences> Function()? prefs}) : _prefs = prefs ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefs;

  /// Илова биринчи очилган пайт (мс) — меҳмон (ва аккаунт вақти номаълум бўлса) кун ҳисоби.
  static const kFirstOpen = 'ava_digest_first_open_v1';

  /// Ихчам карточка охирги кўрсатилган кун (`YYYY-MM-DD`).
  static const kCompactDay = 'ava_digest_compact_day_v1';

  Future<T?> _get<T>(T? Function(SharedPreferences p) read) async {
    try {
      return read(await _prefs());
    } catch (e) {
      debugPrint('[AvaDigest] PREFS_READ_FAILED: $e');
      return null;
    }
  }

  Future<void> _set(Future<bool> Function(SharedPreferences p) write) async {
    try {
      await write(await _prefs());
    } catch (e) {
      debugPrint('[AvaDigest] PREFS_WRITE_FAILED: $e');
    }
  }

  /// Биринчи очилиш: бор бўлса — шу; йўқ бўлса [now] ёзилади ва қайтарилади.
  Future<DateTime> firstOpen(DateTime now) async {
    final ms = await _get((p) => p.getInt(kFirstOpen));
    if (ms != null && ms > 0) return DateTime.fromMillisecondsSinceEpoch(ms);
    await _set((p) => p.setInt(kFirstOpen, now.millisecondsSinceEpoch));
    return now;
  }

  Future<String?> compactDay() => _get((p) => p.getString(kCompactDay));

  Future<void> markCompact(String day) => _set((p) => p.setString(kCompactDay, day));
}
