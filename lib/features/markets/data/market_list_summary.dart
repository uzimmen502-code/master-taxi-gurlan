import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../../core/geo/ring_query.dart';
import '../../../core/utils/ttl_cache.dart';
import '../../tv_market/models/tv_shop.dart';
import 'market_listings_source.dart';
import 'market_search.dart';

/// «Бозорлар» — сервер тайёрлаган рўйхат (эга 2026-12-15 «қўш»; сервер: `functions/market_lists.js`).
///
/// Сийрак бозорда биринчи очилишда ҳалқа сўровлари 15 тагача бўларди. Сервер ҳар бозорнинг БАРЧА фаол эълонларини
/// (200 тагача) битта ҳужжатга ёзади: `market_lists/{market}`. Ҳужжат ТЎЛИҚ (`complete`) ва янги (`verifiedAt`
/// [maxAge] ичида) бўлса — ҳалқа пейжери сўровларини шу ҳужжат ичида бажаради ([marketSummaryFetcher]: Firestore
/// сўрови билан бир хил филтр ва тартиб); бўлмаса, ўқилмаса ёки рухсат йўқ бўлса — аввалги ҳалқа сўровлари.
/// Ҳужжатда сотувчи телефони, исми ва тавсиф ЙЎҚ — тафсилот экрани тўлиқ ҳужжатни ўзи қайта ўқийди.
@immutable
class MarketListSummary {
  const MarketListSummary({required this.version, required this.complete, required this.verifiedAt, required this.entries});

  /// Сервер `LIST_VERSION`.
  static const supportedVersion = 1;

  /// Сервер `CLIENT_MAX_AGE_MS` (2 соат) билан бир хил: сервер ҳар 30 дақиқада `verifiedAt` белгилайди — ундан
  /// эскиси (сервер тўхтаган) ишлатилмайди.
  static const maxAge = Duration(hours: 2);

  final int version;
  final bool complete;
  final DateTime? verifiedAt;

  /// `createdAt desc`, кейин id desc (Firestore тартиби). `raw` — сервер ёзуви (филтр учун хом қийматлар).
  final List<({Map<String, dynamic> raw, TvShopItem item})> entries;

  bool usableAt(DateTime now) {
    final at = verifiedAt;
    return version == supportedVersion && complete && at != null && now.difference(at) < maxAge;
  }

  /// Ҳужжат йўқ/бузуқ — `null`. Бузуқ ёзув ташланади (Firestore манбаси ҳам бузуқ ҳужжатни ташлайди).
  static MarketListSummary? fromMap(Map<String, dynamic>? d) {
    if (d == null) return null;
    final v = d['v'];
    final rawItems = d['items'];
    final at = d['verifiedAt'];
    final entries = <({Map<String, dynamic> raw, TvShopItem item})>[];
    if (rawItems is List) {
      for (final e in rawItems) {
        if (e is! Map) continue;
        final raw = Map<String, dynamic>.from(e);
        final id = raw['id'];
        if (id is! String || id.isEmpty || raw['createdAt'] is! Timestamp) continue;
        try {
          entries.add((raw: raw, item: TvShopItem.fromMap(id, raw)));
        } catch (err) {
          debugPrint('[MarketListSummary] skip $id: $err');
        }
      }
    }
    entries.sort((a, b) => _compareDesc(a.raw, b.raw));
    return MarketListSummary(
      version: v is int ? v : 0,
      complete: d['complete'] == true,
      verifiedAt: at is Timestamp ? at.toDate() : null,
      entries: entries,
    );
  }

  static int _compareDesc(Map<String, dynamic> a, Map<String, dynamic> b) {
    final c = (b['createdAt'] as Timestamp).compareTo(a['createdAt'] as Timestamp);
    if (c != 0) return c;
    return (b['id'] as String).compareTo(a['id'] as String);
  }
}

/// Ҳужжат ичидаги саҳифа курсори (Firestore `startAfterDocument` ўрнига).
@immutable
class MarketSummaryCursor {
  const MarketSummaryCursor(this.createdAt, this.id);
  final Timestamp createdAt;
  final String id;
}

/// [firestoreRingFetcher] нинг ҳужжат ичидаги нусхаси: `status == active` (серверда), [MarketFilter.equals]
/// (бозор, бўлим, «Импорт» — хом қийматга аниқ тенглик), `districtId in districtIds`, `createdAt desc`, [limit].
RingFetcher<TvShopItem> marketSummaryFetcher(MarketListSummary summary, MarketFilter filter) {
  final equals = filter.equals;
  return (districtIds, startAfter, limit) async {
    final ids = districtIds.toSet();
    final after = startAfter is MarketSummaryCursor ? startAfter : null;
    final page = <({Map<String, dynamic> raw, TvShopItem item})>[];
    for (final e in summary.entries) {
      if (page.length >= limit) break;
      final r = e.raw;
      if (!ids.contains(r['districtId'])) continue;
      if (!equals.entries.every((f) => r[f.key] == f.value)) continue;
      if (after != null) {
        final c = (r['createdAt'] as Timestamp).compareTo(after.createdAt);
        if (c > 0 || (c == 0 && (r['id'] as String).compareTo(after.id) >= 0)) continue;
      }
      page.add(e);
    }
    final last = page.isEmpty ? null : page.last.raw;
    return RingFetchResult(
      [for (final e in page) e.item],
      last == null ? startAfter : MarketSummaryCursor(last['createdAt'] as Timestamp, last['id'] as String),
    );
  };
}

/// Ҳалқа манбаи устида: сервер рўйхати яроқли бўлса — ундан, бўлмаса [_inner] (аввалги сўровлар, сеанс кеши билан).
/// Бир пейжер (бир [fetcher]) бошида танланган манбада қолади — курсорлар аралашмайди.
class SummaryMarketListingSource implements MarketListingSource {
  SummaryMarketListingSource(
    this._inner, {
    Future<MarketListSummary?> Function(String market)? load,
    TtlCache<String, MarketListSummary?>? cache,
    DateTime Function()? clock,
  })  : _load = load ?? _firestoreLoad,
        _cache = cache ?? shared,
        _clock = clock ?? DateTime.now;

  /// Ҳалқа кеши ([CachedMarketListingSource.ttl]) билан бир хил ойна.
  static const ttl = CachedMarketListingSource.ttl;
  static final shared = TtlCache<String, MarketListSummary?>(ttl: ttl, maxEntries: 16);

  /// Фойдаланувчи ўзи эълон қўшгач, шу бозорда сервер рўйхати ишлатилмайди (сервер 5 дақиқада янгилайди —
  /// ўз эълони дарҳол кўринсин): аввалги ҳалқа сўровлари.
  static const bypassFor = Duration(minutes: 10);
  static final Map<String, DateTime> _bypassUntil = {};

  static void bypassMarket(String market, {DateTime? now, TtlCache<String, MarketListSummary?>? cache}) {
    _bypassUntil[market] = (now ?? DateTime.now()).add(bypassFor);
    (cache ?? shared).invalidateWhere((k) => k == market);
  }

  @visibleForTesting
  static void resetForTest() {
    _bypassUntil.clear();
    shared.clear();
  }

  final MarketListingSource _inner;
  final Future<MarketListSummary?> Function(String market) _load;
  final TtlCache<String, MarketListSummary?> _cache;
  final DateTime Function() _clock;

  /// Рухсат йўқ (rules ҳали deploy қилинмаган), тармоқ хатоси — `null` ва ШУ ҳам кешланади: ҳар экран очилишида
  /// қайта уриниб ўқиш сарфланмасин.
  static Future<MarketListSummary?> _firestoreLoad(String market) async {
    try {
      final snap = await FirebaseFirestore.instance.collection('market_lists').doc(market).get();
      return MarketListSummary.fromMap(snap.data());
    } catch (e) {
      debugPrint('[MarketListSummary] MARKET_LIST_SUMMARY_LOAD_FAILED market=$market: $e');
      return null;
    }
  }

  Future<MarketListSummary?> _summaryFor(String market) async {
    final until = _bypassUntil[market];
    if (until != null && _clock().isBefore(until)) return null;
    try {
      return await _cache.get(market, () => _load(market));
    } catch (e) {
      debugPrint('[MarketListSummary] MARKET_LIST_SUMMARY_LOAD_FAILED market=$market: $e');
      return null;
    }
  }

  @override
  RingFetcher<TvShopItem> fetcher(MarketFilter filter) {
    final fallback = _inner.fetcher(filter);
    Future<RingFetcher<TvShopItem>>? chosen;
    Future<RingFetcher<TvShopItem>> choose() => chosen ??= () async {
          final s = await _summaryFor(filter.market);
          return s != null && s.usableAt(_clock()) ? marketSummaryFetcher(s, filter) : fallback;
        }();
    return (districtIds, startAfter, limit) async => (await choose())(districtIds, startAfter, limit);
  }

  @override
  Future<List<String>> districtsOf(String regionId) => _inner.districtsOf(regionId);

  @override
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter}) =>
      _inner.search(request, startAfter: startAfter);
}
