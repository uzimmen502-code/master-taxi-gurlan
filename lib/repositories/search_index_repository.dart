import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/utils/global_search.dart';
import '../models/search_index_entry.dart';

/// `search_index` — глобал қидирув индекси.
///
/// P0: `active==true` cache (client score).
/// P2: биринчи токен бўйича `array-contains` + cache merge — фақат ҳовуз чегарага етганда (индекс ўсса ҳам
/// топилади); тўлиқ ҳовузда ҳар сўровда тармоқ йўқ ([poolFor], [refreshChanged]).
class SearchIndexRepository {
  SearchIndexRepository({
    FirebaseFirestore? db,
    @visibleForTesting Future<List<SearchIndexEntry>> Function()? loadActive,
    @visibleForTesting Future<List<SearchIndexEntry>> Function(String token)? loadByToken,
    @visibleForTesting Future<List<SearchIndexEntry>> Function(DateTime since)? loadChanged,
  })  : _dbOverride = db,
        _loadActive = loadActive,
        _loadByToken = loadByToken,
        _loadChanged = loadChanged;

  final FirebaseFirestore? _dbOverride;
  final Future<List<SearchIndexEntry>> Function()? _loadActive;
  final Future<List<SearchIndexEntry>> Function(String token)? _loadByToken;
  final Future<List<SearchIndexEntry>> Function(DateTime since)? _loadChanged;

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
      _cacheComplete = list.length < cacheLimit;
      _tokenHits.clear();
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
    _tokenHits.clear();
    _changedAt = null;
  }

  @visibleForTesting
  static void resetCacheForTest() {
    _cacheOwner = null;
    _cache = null;
    _cacheAt = null;
    _inflight = null;
    _tokenHits.clear();
    _changedAt = null;
    _cacheComplete = false;
  }

  // ───── Ҳар ҳарфда сўров йўқ (тезлик аудити 2026-12-14 P0, эга 2026-12-15) ─────
  // Аввал ҳар сўровда биринчи токен бўйича `array-contains` сўрови (200 гача ҳужжат) юбориларди — ҳовуздан
  // ташқаридаги ва янги ёзувларни топиш учун. Энди:
  //  • ҳовуз ТЎЛИҚ бўлса (фаол ёзувлар [cacheLimit] дан кам — ҳаммаси кешда) токен сўрови йўқ: у ҳовузда йўқ ёзувни
  //    топа олмайди;
  //  • ҳовуз чегарага етган бўлса — токен сўрови аввалгидек, лекин ҳар токен [cacheTtl] давомида бир марта;
  //  • янги/ўзгарган ёзувлар — [refreshChanged] (майдонга тегинилганда, [changedMinGap] да бир марта): фақат
  //    `updatedAt` кейин ўзгарганлари ўқилади (одатда 1–2 ҳужжат).

  /// Шундан тез-тез «ўзгарганлар» сўралмайди (TvClips қидирув ҳовузи муддати билан бир хил — 45 с).
  static const changedMinGap = Duration(seconds: 45);

  /// «Ўзгарганлар» шунча ва ундан кўп бўлса — ҳовуз тўлиқ қайта ўқилади (ўчирилганлар ҳам тозаланади).
  static const changedLimit = 200;

  static final _tokenHits = <String, ({List<SearchIndexEntry> list, DateTime at})>{};
  static DateTime? _changedAt;

  /// Охирги ТЎЛИҚ юклашда ҳовуз чегарага етмаганми (барча фаол ёзувлар кешда). «Ўзгарганлар» қўшилса ҳам ўзгармайди.
  static bool _cacheComplete = false;

  static bool get poolComplete => _cache != null && _cacheComplete;

  /// [query] учун ҳовуз: тўлиқ бўлса — кешнинг ўзи (тармоқсиз); чегарага етган бўлса — биринчи токен бўйича
  /// сервер ёзувлари қўшилади (токен бўйича кешланади).
  Future<List<SearchIndexEntry>> poolFor(String query) async {
    final cached = await fetchActiveCached();
    if (_cacheComplete) return cached;
    final tokens = GlobalSearch.queryTokens(query);
    if (tokens.isEmpty) return cached;
    final hits = await _tokenHitsCached(tokens.first);
    if (hits.isEmpty) return cached;
    final byId = <String, SearchIndexEntry>{for (final e in cached) e.id: e};
    for (final e in hits) {
      byId[e.id] = e;
    }
    return byId.values.toList(growable: false);
  }

  Future<List<SearchIndexEntry>> _tokenHitsCached(String token) async {
    final hit = _tokenHits[token];
    final now = DateTime.now();
    if (hit != null && now.difference(hit.at) < cacheTtl) return hit.list;
    try {
      final list = await (_loadByToken ?? _fetchByToken)(token);
      _tokenHits.removeWhere((_, v) => now.difference(v.at) >= cacheTtl);
      _tokenHits[token] = (list: list, at: now);
      return list;
    } catch (e) {
      // Индекс ҳали тайёр эмас ёки offline — фақат кеш (аввалгидек).
      debugPrint('[SearchIndex] SEARCH_INDEX_TOKEN_QUERY_FAILED: $e');
      return const [];
    }
  }

  Future<List<SearchIndexEntry>> _fetchByToken(String token) async {
    final snap = await _col
        .where('active', isEqualTo: true)
        .where('searchTokens', arrayContains: token)
        .limit(tokenQueryLimit)
        .get();
    return snap.docs.map(SearchIndexEntry.fromFirestore).toList(growable: false);
  }

  /// Кешдаги ҳовузга сўнгги ўзгаришлар: кешдаги энг кейинги `updatedAt` дан бери ёзилганлар ўқилади; фаоллари
  /// қўшилади/алмашади, фаол бўлмаганлари олиб ташланади. Кеш йўқ ёки муддати ўтган — тўлиқ юклаш. Хато — кеш
  /// ўзгармайди (кейинги тегинишда яна).
  Future<List<SearchIndexEntry>> refreshChanged({DateTime? now}) async {
    final t = now ?? DateTime.now();
    final cache = _cache;
    final at = _cacheAt;
    if (cache == null || at == null || !identical(_cacheOwner, _owner) || t.difference(at) >= cacheTtl) {
      _changedAt = t;
      return fetchActiveCached();
    }
    final last = _changedAt;
    if (last != null && t.difference(last) < changedMinGap) return cache;
    DateTime? since;
    for (final e in cache) {
      final u = e.updatedAt;
      if (u != null && (since == null || u.isAfter(since))) since = u;
    }
    if (since == null) return cache; // эски ёзувлар (updatedAt йўқ) — фақат [cacheTtl]
    _changedAt = t;
    try {
      final changed = await (_loadChanged ?? _fetchChanged)(since);
      if (!identical(_cache, cache)) return _cache ?? cache; // орада тўлиқ қайта юкланди
      if (changed.length >= changedLimit) {
        invalidateCache();
        _changedAt = t;
        return fetchActiveCached();
      }
      if (changed.isEmpty) return cache;
      final byId = <String, SearchIndexEntry>{for (final e in cache) e.id: e};
      var dirty = false;
      for (final e in changed) {
        final old = byId[e.id];
        if (e.active) {
          if (old == null || old.updatedAt != e.updatedAt) {
            byId[e.id] = e;
            dirty = true;
          }
        } else if (old != null) {
          byId.remove(e.id);
          dirty = true;
        }
      }
      if (!dirty) return cache;
      final merged = byId.values.toList(growable: false);
      _cache = merged;
      return merged;
    } catch (e) {
      debugPrint('[SearchIndex] SEARCH_INDEX_CHANGED_QUERY_FAILED: $e');
      return cache;
    }
  }

  /// `updatedAt` — бир майдонли (автоматик) индекс; `active` фильтри йўқ: фаол бўлмаганлари ҳам керак (кешдан
  /// олиб ташлаш учун). Қоида: `search_index` ўқиш ҳаммага очиқ.
  Future<List<SearchIndexEntry>> _fetchChanged(DateTime since) async {
    final snap = await _col
        .where('updatedAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
        .limit(changedLimit)
        .get();
    return snap.docs.map(SearchIndexEntry.fromFirestore).toList(growable: false);
  }

  /// Сўров бўйича натижа ([poolFor] + [GlobalSearch.rank]). Бош экран қидируви олдиндан ҳисобланган калитлар билан
  /// ишлайди (`HomeSearchEngine`); бу усул — шу натижанинг оддий шакли.
  Future<List<SearchIndexEntry>> search(String query, {int limit = 40}) async =>
      GlobalSearch.rank(await poolFor(query), query, limit: limit);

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
        // Эга — uid (махфийлик 2-қисм) ёки эски ёзувда телефон.
        .where((e) => e.type == SearchIndexEntry.typeShop && (e.targetOwnerUid.isNotEmpty || e.targetOwner.isNotEmpty))
        .toList(growable: false);
    return GlobalSearch.rank(shops, query, limit: limit);
  }
}
