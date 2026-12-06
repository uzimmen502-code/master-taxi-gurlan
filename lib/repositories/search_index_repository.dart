import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/utils/global_search.dart';
import '../models/search_index_entry.dart';

/// `search_index` — глобал қидирув индекси.
///
/// P0: `active==true` cache (client score).
/// P2: биринчи токен бўйича `array-contains` + cache merge (индекс ўсса ҳам топилади).
class SearchIndexRepository {
  SearchIndexRepository({
    FirebaseFirestore? db,
    @visibleForTesting Future<List<SearchIndexEntry>> Function()? loadActive,
  })  : _dbOverride = db,
        _loadActive = loadActive;

  final FirebaseFirestore? _dbOverride;
  final Future<List<SearchIndexEntry>> Function()? _loadActive;

  /// Лазй: тестда (сохта [_loadActive] билан) Firebase ишга туширилмаган бўлса ҳам нусха яратилади.
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;

  static const cacheLimit = 1500;
  static const tokenQueryLimit = 200;

  /// Ҳовуз кеши муддати (аудит H1, 2026-12-07): 5 → 30 дақиқа. Ҳовуздан ташқаридаги янги ёзувларни биринчи токен
  /// сўрови ([search] P2) барибир топади, шунинг учун узунроқ кеш натижани йўқотмайди.
  static const cacheTtl = Duration(minutes: 30);

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('search_index');

  // Кеш ИЛОВА бўйича битта (аудит H1): аввал ҳар нусхада алоҳида эди ва бош саҳифа ҳар очилишда (қидирувга
  // тегинилмаса ҳам) 1500 та ҳужжат ўқирди. Энди: биринчи қидирувда (майдонга тегинилганда) бир марта, [cacheTtl]
  // давомида қайта ўқилмайди; бир вақтдаги чақирувлар битта сўровга бирлашади.
  static Object? _cacheOwner;
  static List<SearchIndexEntry>? _cache;
  static DateTime? _cacheAt;
  static Future<List<SearchIndexEntry>>? _inflight;

  Object get _owner => _loadActive ?? _db;

  Future<List<SearchIndexEntry>> fetchActiveCached({Duration ttl = cacheTtl}) {
    final now = DateTime.now();
    final cache = _cache;
    final at = _cacheAt;
    if (cache != null && at != null && identical(_cacheOwner, _owner) && now.difference(at) < ttl) {
      return Future.value(cache);
    }
    final pending = _inflight;
    if (pending != null && identical(_cacheOwner, _owner)) return pending;
    _cacheOwner = _owner;
    final f = _inflight = (_loadActive ?? _fetchActive)().then((list) {
      _cache = list;
      _cacheAt = DateTime.now();
      return list;
    }).whenComplete(() => _inflight = null);
    return f;
  }

  Future<List<SearchIndexEntry>> _fetchActive() async {
    final snap = await _col
        .where('active', isEqualTo: true)
        .limit(cacheLimit)
        .get();
    return snap.docs
        .map(SearchIndexEntry.fromFirestore)
        .toList(growable: false);
  }

  void invalidateCache() {
    _cache = null;
    _cacheAt = null;
  }

  @visibleForTesting
  static void resetCacheForTest() {
    _cacheOwner = null;
    _cache = null;
    _cacheAt = null;
    _inflight = null;
  }

  Future<List<SearchIndexEntry>> search(String query, {int limit = 40}) async {
    final cached = await fetchActiveCached();
    final tokens = GlobalSearch.queryTokens(query);
    var pool = List<SearchIndexEntry>.from(cached);

    // P2: server-side token hit — cache лимитидан ташқари ҳам топади.
    if (tokens.isNotEmpty) {
      final first = tokens.first;
      try {
        final snap = await _col
            .where('active', isEqualTo: true)
            .where('searchTokens', arrayContains: first)
            .limit(tokenQueryLimit)
            .get();
        if (snap.docs.isNotEmpty) {
          final byId = <String, SearchIndexEntry>{
            for (final e in pool) e.id: e,
          };
          for (final doc in snap.docs) {
            byId[doc.id] = SearchIndexEntry.fromFirestore(doc);
          }
          pool = byId.values.toList(growable: false);
        }
      } catch (_) {
        // Индекс ҳали тайёр эмас ёки offline — фақат cache.
      }
    }

    return GlobalSearch.rank(pool, query, limit: limit);
  }

  /// Аҳоли бозори қидирувидаги «Дўконлар» қатори: фақат токен сўрови (1500 лик кэш ЮКЛАНМАЙДИ — бозор экрани
  /// ҳар қидирувда арзон қолсин, 36-37-банд), турини `shop` га фильтрлаб.
  Future<List<SearchIndexEntry>> searchShops(String query, {int limit = 10}) async {
    final tokens = GlobalSearch.queryTokens(query);
    if (tokens.isEmpty) return const [];
    final snap = await _col
        .where('active', isEqualTo: true)
        .where('searchTokens', arrayContains: tokens.first)
        .limit(60)
        .get();
    final shops = snap.docs
        .map(SearchIndexEntry.fromFirestore)
        .where((e) => e.type == SearchIndexEntry.typeShop && e.targetOwner.isNotEmpty)
        .toList(growable: false);
    return GlobalSearch.rank(shops, query, limit: limit);
  }
}
