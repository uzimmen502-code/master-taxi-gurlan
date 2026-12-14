import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/utils/catalog_search.dart';
import '../../../core/utils/global_search.dart';
import '../../../models/search_index_entry.dart';
import '../../../repositories/search_index_repository.dart';
import '../../ads/utils/ad_search_text.dart';
import '../../supermarket/domain/sm_offer.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../../supermarket/supermarket_controller.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/utils/tv_clip_search.dart';
import '../home_module_gate.dart';

/// Супермаркет натижаси — гуруҳ (босилса ўша гуруҳ саҳифаси, Аралашдаги каби).
class HomeSmHit {
  const HomeSmHit({required this.group, this.category, this.cheapest, this.imageUrl = ''});

  final SmGroup group;
  final SmCategory? category;

  /// Энг арзон МАВЖУД таклиф нархи ([smCheapestActivePrice]); йўқ — `null`.
  final int? cheapest;

  /// Гуруҳ қаторидаги каби — арзонидан бошлаб биринчи расмли таклиф.
  final String imageUrl;
}

/// Бир сўров натижаси. [supermarketPending] — Супермаркет каталоги ҳали юкланмоқда (бошқа натижалар уни кутмайди;
/// тайёр бўлгач [HomeSearchEngine.supermarketReady] — сўров қайта ҳисобланади, тармоқсиз).
typedef HomeSearchResult = ({
  List<SearchIndexEntry> entries,
  List<TvClip> clips,
  List<HomeSmHit> supermarket,
  bool supermarketPending,
});

/// Туман клип ҳовузи: [complete] — туманда (ёки ҳамма жойда) барча фаол клиплар ҳовузда (чегарага етмаган).
typedef HomeClipPool = ({List<TvClip> clips, bool complete});

/// Супермаркет каталоги — харидор кўрадигани (вилоят ва деҳқон сузгичлари [SupermarketController] да, ягона қоида).
typedef HomeSmCatalog = ({SmTaxonomy taxonomy, Map<String, List<SmOffer>> offersByGroup});

/// Бош экран қидируви (тезлик аудити 2026-12-14 P0, эга 2026-12-15 «2-тўлқин»).
///
/// Аввал: ҳар сўровда `search_index` токен сўрови (≤200), клип ҳовузи (≤400, 45 с) ва 3 та клип токен сўрови
/// (≤3×80); ҳар ҳужжатнинг ҳар сўзи учун транслитерация UI оқимида қайта ҳисобланарди (1,4–2,0 с, ўлчанган).
/// Энди:
///  • ҳовузлар сессияда ([SearchIndexRepository] — 30 дақ + ўзгарганлар; клиплар — 45 с, аввалгидек; Супермаркет —
///    [SmCatalogCache] орқали [SupermarketController]); майдонга тегинилганда олдиндан юкланади ([warm]);
///  • ҳар ҳужжатнинг кирилл/лотин калитлари БИР МАРТА ([CatalogSearch.prepare]); кўп бўлса — фон isolate'да;
///  • сўров — фақат калитларни солиштириш (тармоқ йўқ). Ҳовуз чегарага етган бўлсагина аввалги токен сўровлари
///    (ҳовуздан ташқаридаги ёзувлар учун; токен/сўров бўйича кешланади);
///  • натижа тартиби, сони ва бўлимлари аввалгидек ([GlobalSearch.rank], клиплар — балл, кейин янгиси);
///    Супермаркет гуруҳлари — Супермаркет қидирувидаги ўша қоида (`smSearchGroups`) билан; бош экранда ТЕПАДА
///    (эга 2026-12-15 «ҳа», `HomeGlobalSearchBar`).
class HomeSearchEngine {
  HomeSearchEngine({
    SearchIndexRepository? index,
    Future<HomeClipPool> Function(String districtId)? loadClipPool,
    Future<List<TvClip>> Function(String query, String districtId)? searchClipsRemote,
    Future<HomeSmCatalog?> Function({required bool refresh})? loadSupermarket,
    SupermarketController Function()? supermarketController,
    bool Function()? supermarketEnabled,
    Future<List<CatalogSearchKeys>> Function(List<CatalogSearchInput> inputs)? prepareInBackground,
  })  : _index = index ?? SearchIndexRepository(),
        _loadClipPool = loadClipPool,
        _searchClipsRemote = searchClipsRemote,
        _loadSupermarket = loadSupermarket,
        _newSupermarketController = supermarketController ?? SupermarketController.new,
        _supermarketEnabled = supermarketEnabled ?? (() => HomeModuleGate.canOpen('supermarket')),
        _prepareInBackground = prepareInBackground;

  /// Иловада битта (кеш ва калитлар бош саҳифа қайта қурилганда йўқолмасин).
  static HomeSearchEngine instance = HomeSearchEngine();

  @visibleForTesting
  static void resetForTest([HomeSearchEngine? engine]) => instance = engine ?? HomeSearchEngine();

  /// Аввалги чегаралар: индекс натижаси 30 та, видео 6 та; Супермаркет гуруҳи — видео каби 6 та.
  static const indexLimit = 30;
  static const clipLimit = 6;
  static const supermarketLimit = 6;

  /// Клип ҳовузи муддати — аввалги [TvClipsRepository] қидирув ҳовузи билан бир хил (янги қоида эмас).
  static const clipPoolTtl = Duration(seconds: 45);

  /// Супермаркет белгиси (1 ўқиш) шундан тез-тез текширилмайди.
  static const supermarketRefreshGap = Duration(seconds: 45);

  /// Шунча ва ундан кўп ҳужжат калитлари фон isolate'да ҳисобланади (кам бўлса — isolate очиш қимматроқ).
  static const backgroundPrepareMin = 200;

  final SearchIndexRepository _index;
  final Future<HomeClipPool> Function(String districtId)? _loadClipPool;
  final Future<List<TvClip>> Function(String query, String districtId)? _searchClipsRemote;
  final Future<HomeSmCatalog?> Function({required bool refresh})? _loadSupermarket;
  final SupermarketController Function() _newSupermarketController;
  final bool Function() _supermarketEnabled;
  final Future<List<CatalogSearchKeys>> Function(List<CatalogSearchInput> inputs)? _prepareInBackground;

  TvClipsRepository? _clipsRepo;
  TvClipsRepository get _clips => _clipsRepo ??= TvClipsRepository();

  // ───── Калитлар ─────

  /// Ҳар ҳужжат объектига боғланган калитлар: ҳовуз янгиланса ўзгармаган ҳужжатлар қайта ҳисобланмайди.
  final _keys = Expando<CatalogSearchKeys>('homeSearchKeys');
  final _preparing = Expando<Future<void>>('homeSearchPreparing');

  Future<List<CatalogSearchKeys>> _prepare(List<CatalogSearchInput> inputs, {int? weight}) async {
    if ((weight ?? inputs.length) < backgroundPrepareMin) return catalogSearchPrepareAll(inputs);
    try {
      final bg = _prepareInBackground;
      if (bg != null) return await bg(inputs);
      return await compute(catalogSearchPrepareAll, inputs, debugLabel: 'home_search_keys');
    } catch (e) {
      // Isolate очилмади (кам учрайди) — шу оқимда (натижа бир хил).
      debugPrint('[HomeSearch] HOME_SEARCH_PREPARE_BG_FAILED: $e');
      return catalogSearchPrepareAll(inputs);
    }
  }

  /// [items] нинг калитлари тайёр бўлсин (йўқлари бир марта ҳисобланади; бир вақтдаги чақирувлар бирлашади).
  Future<void> _ensureKeys<T extends Object>(List<T> items, CatalogSearchInput Function(T item) input) {
    final running = _preparing[items];
    if (running != null) return running;
    final missing = [for (final i in items) if (_keys[i] == null) i];
    if (missing.isEmpty) return Future.value();
    final f = _preparing[items] = () async {
      try {
        final keys = await _prepare([for (final i in missing) input(i)]);
        for (var i = 0; i < missing.length; i++) {
          _keys[missing[i]] = keys[i];
        }
      } finally {
        _preparing[items] = null;
      }
    }();
    return f;
  }

  static CatalogSearchInput _clipInput(TvClip c) =>
      (fields: TvClipSearch.matchFields(c), title: c.title, extra: TvClipSearch.extraFields(c));

  // ───── Клип ҳовузи (сессияда, туман бўйича) ─────

  final _clipPools = <String, ({HomeClipPool pool, DateTime at})>{};
  final _clipInflight = <String, Future<HomeClipPool>>{};
  final _clipRemote = <String, ({List<TvClip> list, DateTime at})>{};

  Future<HomeClipPool> _defaultClipPool(String districtId) async {
    // Аввалги [TvClipsRepository] қидирув ҳовузи билан бир хил сўров ва чегара ([TvClipSearch.poolLimit]).
    final batch = districtId.isEmpty
        ? await _clips.fetchAllActive(limit: TvClipSearch.poolLimit)
        : await _clips.fetchNearby(districtId: districtId, limit: TvClipSearch.poolLimit);
    return (clips: batch.clips, complete: !batch.hasMore);
  }

  Future<HomeClipPool> _clipPool(String districtId) {
    final key = districtId.isEmpty ? '*' : districtId;
    final hit = _clipPools[key];
    if (hit != null && DateTime.now().difference(hit.at) < clipPoolTtl) return Future.value(hit.pool);
    return _clipInflight[key] ??= () async {
      try {
        final pool = await (_loadClipPool ?? _defaultClipPool)(districtId);
        _clipPools[key] = (pool: pool, at: DateTime.now());
        return pool;
      } finally {
        _clipInflight.remove(key);
      }
    }();
  }

  /// Ҳовуз чегарага етган туман: аввалги йўл (ҳовуз + токен сўровлари), сўров бўйича [clipPoolTtl] кешланади.
  Future<List<TvClip>> _remoteClips(String q, String districtId) async {
    final key = '$districtId|${CatalogSearch.normalize(q)}';
    final hit = _clipRemote[key];
    if (hit != null && DateTime.now().difference(hit.at) < clipPoolTtl) return hit.list;
    final list = await (_searchClipsRemote ??
        (q, d) => _clips.searchByTitle(query: q, districtId: d, limit: clipLimit))(q, districtId);
    final now = DateTime.now();
    _clipRemote.removeWhere((_, v) => now.difference(v.at) >= clipPoolTtl);
    _clipRemote[key] = (list: list, at: now);
    return list;
  }

  Future<List<TvClip>> _searchClips(String q, String districtId) async {
    if (q.length < AdSearchText.minTokenLen) return const [];
    final pool = await _clipPool(districtId);
    if (!pool.complete) return _remoteClips(q, districtId);
    await _ensureKeys(pool.clips, _clipInput);
    final cq = CatalogSearchQuery.of(q);
    final hit = <({TvClip c, int s})>[];
    for (final c in pool.clips) {
      if (districtId.isNotEmpty && c.districtId != districtId) continue;
      final k = _keys[c]!;
      if (!CatalogSearch.matchesKeys(cq, k)) continue;
      hit.add((c: c, s: CatalogSearch.scoreKeys(cq, k)));
    }
    // [TvClipsRepository.searchByTitle] тартиби: балл, кейин янгиси.
    hit.sort((a, b) {
      final byScore = b.s.compareTo(a.s);
      if (byScore != 0) return byScore;
      final at = a.c.createdAt?.millisecondsSinceEpoch ?? 0;
      final bt = b.c.createdAt?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });
    return [for (final h in hit.take(clipLimit)) h.c];
  }

  // ───── Индекс ─────

  Future<List<SearchIndexEntry>> _searchIndex(String q) async {
    final pool = await _index.poolFor(q);
    await _ensureKeys(pool, GlobalSearch.keysInput);
    return GlobalSearch.rankKeys(pool, [for (final e in pool) _keys[e]!], q, limit: indexLimit);
  }

  // ───── Супермаркет (мавжуд контроллер ва кеш, фақат ўқиш) ─────

  SupermarketController? _smController;
  bool _smLoaded = false;
  Future<void>? _smLoading;
  DateTime? _smCheckedAt;

  /// Каталог гуруҳлари ва калитлари (каталог нусхаси ўзгармагунча; бир-бирига мос ҳолда алмашади).
  Object? _smKeysTaxonomy;
  Object? _smKeysOffers;
  List<({SmGroup group, SmCategory category, List<SmOffer> offers})> _smGroups = const [];
  List<CatalogSearchKeys> _smGroupKeys = const [];

  /// Супермаркет экранлари каби ўз контроллери ([SupermarketController.load] — [SmCatalogCache] ва рухсат кеши; харидор
  /// вилояти ва деҳқон сузгичлари шу ерда). Иккинчи марта — фақат белги ([SupermarketController.refreshIfStale]).
  Future<HomeSmCatalog?> _defaultLoadSupermarket({required bool refresh}) async {
    final c = _smController ??= _newSupermarketController();
    if (c.loadedAt == null) {
      await c.load();
    } else if (refresh) {
      await c.refreshIfStale();
    }
    if (c.taxonomy.categories.isEmpty) return null;
    return (taxonomy: c.taxonomy, offersByGroup: c.offersByGroup);
  }

  /// Юклаш / белгини текшириш — [supermarketRefreshGap] да бир марта (хато бўлса ҳам: қайта уриниш ҳар сўровда эмас).
  void _startSupermarket() {
    if (_smLoading != null) return;
    final now = DateTime.now();
    final last = _smCheckedAt;
    if (last != null && now.difference(last) < supermarketRefreshGap) return;
    _smCheckedAt = now;
    final refresh = _smLoaded;
    _smLoading = () async {
      try {
        final v = await (_loadSupermarket ?? _defaultLoadSupermarket)(refresh: refresh);
        if (v != null) {
          await _ensureSmKeys(v);
          _smLoaded = true;
        }
      } catch (e) {
        debugPrint('[HomeSearch] HOME_SEARCH_SM_LOAD_FAILED: $e');
      } finally {
        _smLoading = null;
      }
    }();
  }

  /// Супермаркет каталоги юкланиши тугаши (юкланмаётган бўлса — дарҳол).
  Future<void> get supermarketReady => _smLoading ?? Future.value();

  /// Супермаркет қидирувидаги майдонлар (`smSearchGroups`, supermarket/domain/sm_search.dart) — айнан ўша рўйхат:
  /// гуруҳ номлари (3 тил), синонимлар, кўринадиган таклифлар номи ва навлари. Кўринадиган таклифи йўқ гуруҳ — йўқ.
  /// Мослиги тест билан қулфланган (test/features/home/home_search_engine_test.dart).
  Future<void> _ensureSmKeys(HomeSmCatalog sm) async {
    if (identical(_smKeysTaxonomy, sm.taxonomy) && identical(_smKeysOffers, sm.offersByGroup)) return;
    final groups = <({SmGroup group, SmCategory category, List<SmOffer> offers})>[];
    final inputs = <CatalogSearchInput>[];
    var weight = 0;
    for (final c in sm.taxonomy.categories) {
      for (final g in c.groups) {
        final offers = sm.offersByGroup[g.id] ?? const <SmOffer>[];
        if (!offers.any((o) => o.visible)) continue;
        final fields = <String>[
          ...g.names.values,
          ...g.synonyms,
          for (final o in offers)
            if (o.visible) ...[o.name, ...o.varietyNames.values],
        ];
        weight += fields.length;
        groups.add((group: g, category: c, offers: offers));
        inputs.add((fields: fields, title: '', extra: const <String>[]));
      }
    }
    final keys = await _prepare(inputs, weight: weight);
    _smGroups = groups;
    _smGroupKeys = keys;
    _smKeysTaxonomy = sm.taxonomy;
    _smKeysOffers = sm.offersByGroup;
  }

  List<HomeSmHit> _searchSupermarket(String query) {
    final q = query.trim();
    if (!_smLoaded || q.isEmpty) return const [];
    final cq = CatalogSearchQuery.of(q);
    final out = <HomeSmHit>[];
    for (var i = 0; i < _smGroups.length && out.length < supermarketLimit; i++) {
      if (!CatalogSearch.matchesKeys(cq, _smGroupKeys[i])) continue;
      final g = _smGroups[i];
      out.add(HomeSmHit(
        group: g.group,
        category: g.category,
        cheapest: smCheapestActivePrice(g.offers),
        imageUrl: smSortOffersAsc(g.offers).map((o) => o.imageUrl).firstWhere((u) => u.isNotEmpty, orElse: () => ''),
      ));
    }
    return out;
  }

  // ───── Ташқи API ─────

  /// Майдонга тегинилганда: ҳовузлар ва калитлар олдиндан (тармоқ — фақат кеш йўқ/эскирган бўлса ёки
  /// «ўзгарганлар» вақти келганда). Хато — фақат логда; қидирувнинг ўзи кейин қайта сўрайди.
  void warm({required String districtId, bool supermarket = true}) {
    unawaited(_index.refreshChanged().then((pool) => _ensureKeys(pool, GlobalSearch.keysInput)).catchError((Object e) {
      debugPrint('[HomeSearch] SEARCH_INDEX_PREFETCH_FAILED: $e');
    }));
    unawaited(_clipPool(districtId).then((p) => p.complete ? _ensureKeys(p.clips, _clipInput) : null).catchError(
      (Object e) {
        debugPrint('[HomeSearch] CLIP_POOL_PREFETCH_FAILED: $e');
      },
    ));
    if (supermarket && _supermarketEnabled()) _startSupermarket();
  }

  /// Сўров натижаси. Ҳар манба мустақил: бири йиқилса бошқалари барибир чиқади (аввалгидек).
  Future<HomeSearchResult> search(String query, {required String districtId, bool supermarket = true}) async {
    final q = query.trim();
    final r = await Future.wait<List<Object>>([
      _searchIndex(q).catchError((Object e) {
        debugPrint('[HomeSearch] SEARCH_INDEX_FAILED: $e');
        return <SearchIndexEntry>[];
      }),
      _searchClips(q, districtId).catchError((Object e) {
        debugPrint('[HomeSearch] CLIP_SEARCH_FAILED: $e');
        return <TvClip>[];
      }),
    ]);
    final smOn = supermarket && _supermarketEnabled();
    if (smOn && !_smLoaded) _startSupermarket();
    return (
      entries: r[0] as List<SearchIndexEntry>,
      clips: r[1] as List<TvClip>,
      supermarket: smOn ? _searchSupermarket(q) : const <HomeSmHit>[],
      supermarketPending: smOn && _smLoading != null,
    );
  }
}
