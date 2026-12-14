import '../../models/search_index_entry.dart';
import 'catalog_search.dart';

/// Глобал қидирув: CatalogSearch + intent boost + geo.
class GlobalSearch {
  GlobalSearch._();

  static const _intentTaxi = {
    'такси',
    'taxi',
    'таксига',
    'йўловчи',
    'шаҳарлараро',
    'шахарлараро',
    'маршрут',
    'маҳаллий',
    'махаллий',
  };
  static const _intentJob = {
    'иш',
    'ish',
    'вакансия',
    'vakansiya',
    'эълон',
    'elon',
    'лаборант',
    'laborant',
  };
  static const _intentBread = {'нон', 'non', 'патир', 'patir', 'чўрек', 'chorek'};
  static const _intentFood = {'овқат', 'ovqat', 'таом', 'taom', 'кафе', 'kafe'};
  static const _intentShop = {
    'дўкон',
    'dukon',
    'магазин',
    'лабо',
    'labo',
    'бозор',
    'bozor',
  };
  static const _intentYuk = {'юк', 'yuk', 'грузь', 'груз'};
  static const _intentLocal = {
    'мфй',
    'mfy',
    'маҳалла',
    'махалла',
    'mahalla',
  };

  static final _wordSplit =
      RegExp(r"[^0-9a-zA-Zа-яёўқғҳА-ЯЁЎҚҒҲʻʼ']+", unicode: true);

  /// Нормаллаштирилган сўров токенлари (P2 array-contains учун ҳам).
  static List<String> queryTokens(String query) {
    return CatalogSearch.normalize(query)
        .split(_wordSplit)
        .map((w) => w.trim().toLowerCase())
        .where((w) => w.length >= 2)
        .toList(growable: false);
  }

  static List<String> _queryWords(String query) => queryTokens(query);

  /// `yuk_birja` — eski indeks yozuvlari (rebuild'gacha) uchun.
  static bool _isYukModule(String module) =>
      module == 'yuk_local' ||
      module == 'yuk_intercity' ||
      module == 'yuk_birja';

  static bool _hasAny(Set<String> words, Set<String> intent) {
    for (final w in words) {
      if (intent.contains(w)) return true;
      for (final i in intent) {
        if (w.contains(i) || i.contains(w)) return true;
      }
    }
    return false;
  }

  /// [CatalogSearch.matches] майдонлари.
  static List<String> _matchFields(SearchIndexEntry e) => [
        e.title,
        e.subtitle,
        e.from,
        e.to,
        ...e.keywords,
        ...e.searchTokens,
      ];

  /// [CatalogSearch.score] қўшимча майдонлари.
  static List<String> _scoreExtra(SearchIndexEntry e) => [
        e.subtitle,
        if (e.price != null) '${e.price}',
        e.from,
        e.to,
        ...e.keywords,
        ...e.searchTokens,
      ];

  /// Ёзувнинг олдиндан ҳисобланадиган калитлари аргументлари ([CatalogSearch.prepare], isolate'да ҳам).
  static CatalogSearchInput keysInput(SearchIndexEntry e) =>
      (fields: _matchFields(e), title: e.title, extra: _scoreExtra(e));

  /// Релевантлик балли (каттароқ = юқорироқ).
  /// Stem-only / заиф ўхшашлик → 0 (натижага чиқмайди).
  static int score(SearchIndexEntry e, String query) {
    final q = CatalogSearch.normalize(query);
    if (q.isEmpty) return 0;
    final matched = CatalogSearch.matches(q, _matchFields(e));
    final base = CatalogSearch.score(q, title: e.title, extra: _scoreExtra(e));
    return _boosted(e, q, matched: matched, base: base);
  }

  /// [score] — олдиндан ҳисобланган калитлар билан (натижа айнан бир хил). [q] — [queryOf] дан.
  static int scoreKeys(SearchIndexEntry e, CatalogSearchKeys k, GlobalSearchQuery q) {
    if (q.normalized.isEmpty) return 0;
    return _boosted(
      e,
      q.normalized,
      matched: CatalogSearch.matchesKeys(q.catalog, k),
      base: CatalogSearch.scoreKeys(q.catalog, k),
    );
  }

  /// Сўров бир марта тайёрланади ([score] даги каби: аввал нормаллаштириш, кейин CatalogSearch).
  static GlobalSearchQuery queryOf(String query) {
    final q = CatalogSearch.normalize(query);
    return (normalized: q, catalog: CatalogSearchQuery.of(q));
  }

  static int _boosted(SearchIndexEntry e, String q, {required bool matched, required int base}) {
    // Gate: кучли мос ёки matches; stem-only йўқ
    if (!matched && base < CatalogSearch.strongMatchMin) return 0;
    if (base <= 0) return 0;

    var s = base + e.priorityBoost;

    final words = _queryWords(q).toSet();
    final type = e.type;
    final module = e.moduleId;

    if (_hasAny(words, _intentTaxi)) {
      if (type == SearchIndexEntry.typeIntercityRoute ||
          module == 'intercity' ||
          module == 'local_taxi' ||
          module == 'marshrut') {
        s += 120;
      }
      if (_isYukModule(module)) s += 40;
    }
    if (_hasAny(words, _intentYuk)) {
      if (type == SearchIndexEntry.typeYukListing || _isYukModule(module)) {
        s += 100;
      }
    }
    if (_hasAny(words, _intentJob)) {
      if (type == SearchIndexEntry.typeJob || module == 'jobs') s += 110;
    }
    if (_hasAny(words, _intentBread)) {
      if (type == SearchIndexEntry.typeBreadProduct || module == 'bread') {
        s += 100;
      }
    }
    if (_hasAny(words, _intentFood)) {
      // Эски food ёзувлари ресторанларга олиб боради (2026-10-11).
      if (type == SearchIndexEntry.typeFoodProduct ||
          module == 'food' ||
          module == 'restaurants') {
        s += 100;
      }
    }
    if (_hasAny(words, _intentLocal)) {
      if (type == SearchIndexEntry.typeLocalPlace || module == 'local_taxi') {
        s += 90;
      }
    }
    if (_hasAny(words, _intentShop)) {
      if (type == SearchIndexEntry.typePlatformProduct ||
          type == SearchIndexEntry.typeMarketAd ||
          module == 'platform' ||
          module == 'cheap_products_home') {
        s += 80;
      }
    }

    for (final w in words) {
      if (w.length < 3) continue;
      final from = CatalogSearch.normalize(e.from);
      final to = CatalogSearch.normalize(e.to);
      if (from.contains(w) || to.contains(w)) {
        s += 25;
        break;
      }
    }

    return s;
  }

  static List<SearchIndexEntry> rank(
    Iterable<SearchIndexEntry> pool,
    String query, {
    int limit = 40,
  }) {
    final q = CatalogSearch.normalize(query);
    if (q.isEmpty) return const [];
    final scored = <({SearchIndexEntry e, int s})>[];
    for (final e in pool) {
      if (!e.active) continue;
      final s = score(e, q);
      if (s > 0) scored.add((e: e, s: s));
    }
    return _top(scored, limit);
  }

  /// [rank] — олдиндан ҳисобланган калитлар билан ([keys] — [pool] билан бир хил тартибда). Тартиб ва натижа
  /// [rank] билан айнан бир хил.
  static List<SearchIndexEntry> rankKeys(
    List<SearchIndexEntry> pool,
    List<CatalogSearchKeys> keys,
    String query, {
    int limit = 40,
  }) {
    // [rank] даги каби: сўров аввал нормаллаштирилади, кейин [score] уни яна нормаллаштиради.
    final q = queryOf(CatalogSearch.normalize(query));
    if (q.normalized.isEmpty) return const [];
    final scored = <({SearchIndexEntry e, int s})>[];
    for (var i = 0; i < pool.length; i++) {
      final e = pool[i];
      if (!e.active) continue;
      final s = scoreKeys(e, keys[i], q);
      if (s > 0) scored.add((e: e, s: s));
    }
    return _top(scored, limit);
  }

  static List<SearchIndexEntry> _top(List<({SearchIndexEntry e, int s})> scored, int limit) {
    scored.sort((a, b) {
      final byScore = b.s.compareTo(a.s);
      if (byScore != 0) return byScore;
      return a.e.title.compareTo(b.e.title);
    });
    return scored.take(limit).map((x) => x.e).toList(growable: false);
  }
}

/// [GlobalSearch.queryOf] натижаси.
typedef GlobalSearchQuery = ({String normalized, CatalogSearchQuery catalog});
