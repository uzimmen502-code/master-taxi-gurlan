import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../../core/geo/geo_districts_cache.dart';
import '../../../core/utils/formatters.dart' show phonesMatch;
import '../../ads/utils/ad_search_text.dart';
import '../models/tv_clip.dart';
import '../models/tv_clip_stats.dart';
import '../models/tv_comment.dart';
import '../services/tv_liked_mirror.dart';
import '../services/tv_storage_service.dart';
import '../utils/tv_clip_search.dart';
import '../utils/tv_clip_shuffle.dart';
import '../utils/tv_news_window.dart';
import '../utils/tv_playback_sampling.dart';
import 'tv_shop_repository.dart';

/// `fetchNearby`/`fetchByRegion`/`fetchAllActive` учун сахифаланган натижа —
/// TvMarketFeedScreen шу орқали "пастга свайп" пайтида кейинги қисмни
/// юклайди (илгари бу методлар доим биргина қатъий `limit`ли натижа
/// қайтарар, шунинг учун лентада ~40 тадан кейин видео тугаб қоларди).
class TvClipBatch {
  const TvClipBatch({
    required this.clips,
    this.cursor,
    this.hasMore = false,
  });

  final List<TvClip> clips;
  final DocumentSnapshot<Map<String, dynamic>>? cursor;
  final bool hasMore;
}

/// Вилоят лентасида бир туман сўрови: [cursor]дан кейин [limit] тагача. Натижа — ўйналадиган клиплар,
/// кейинги курсор ва сервер қайтарган ХОМ ҳужжатлар сони (туман тугаганини шу бўйича биламиз).
typedef TvRegionDistrictFetch = Future<({List<TvClip> clips, Object? cursor, int raw})> Function(
  String districtId,
  Object? cursor,
  int limit,
);

/// Вилоят лентасининг саҳифалаш ҳолати ([TvClipsRepository.fetchByRegion]; тезлик аудити 12-14, P0-7).
///
/// Ҳар туманнинг ўз курсори ва ўқилган, лекин ҳали кўрсатилмаган клиплар захираси бор. Саҳифа: захираси
/// [limit]дан кам ва тугамаган туманлар кейинги [limit] тасини ПАРАЛЛЕЛ олади, кейин барча захиралар `createdAt`
/// бўйича бирлаштирилиб энг янги [limit] таси берилади. Тугамаган ҳар туманда [limit] та захира борлиги учун
/// бу умумий тартибдаги айнан кейинги [limit] та. Ҳар ҳужжат бир марта ўқилади (аввал — квадрат).
class TvRegionFeedCursor {
  TvRegionFeedCursor({required this.regionId, Future<List<String>> Function(String regionId)? districtsOf})
      : _districtsOf = districtsOf ?? GeoDistrictsCache.districtIdsOf;

  final String regionId;
  final Future<List<String>> Function(String regionId) _districtsOf;

  List<String>? _districts;
  final _cursors = <String, Object?>{};
  final _buffers = <String, List<TvClip>>{};
  final _done = <String>{};
  final _seen = <String>{};
  Future<void> _queue = Future.value();

  /// Параллел чақириқлар навбатга қўйилади (бир туман курсори икки марта ишлатилмасин).
  Future<TvClipBatch> next(int limit, TvRegionDistrictFetch fetch) {
    final run = _queue.then((_) => _next(limit, fetch));
    _queue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<TvClipBatch> _next(int limit, TvRegionDistrictFetch fetch) async {
    // Туман ID'лари — сеанс кеши (T4, эга 2026-12-07). Бўш (хато) натижа эслаб қолинмайди.
    var districts = _districts;
    if (districts == null) {
      districts = await _districtsOf(regionId);
      if (districts.isNotEmpty) _districts = districts;
    }
    if (districts.isEmpty) return const TvClipBatch(clips: []);
    await Future.wait([
      for (final d in districts)
        if (!_done.contains(d) && (_buffers[d]?.length ?? 0) < limit)
          () async {
            final res = await fetch(d, _cursors[d], limit);
            _cursors[d] = res.cursor;
            if (res.raw < limit) _done.add(d);
            (_buffers[d] ??= []).addAll(res.clips.where((c) => _seen.add(c.id)));
          }(),
    ]);
    final merged = [for (final d in districts) ...?_buffers[d]]
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    final page = merged.length > limit ? merged.sublist(0, limit) : merged;
    final taken = {for (final c in page) c.id};
    for (final b in _buffers.values) {
      b.removeWhere((c) => taken.contains(c.id));
    }
    return TvClipBatch(
      clips: tvApplyAdTierPriority(tvShuffleClips(page)),
      hasMore: merged.length > page.length || districts.any((d) => !_done.contains(d)),
    );
  }
}

/// `playbackStats` намуна ёзувининг калитлари (rules `tvStatsPlaybackOk` рўйхати билан бир хил):
/// ҳамма қиймат — `FieldValue.increment(>=0)`, `updatedAt` — сервер вақти.
Map<String, Object> tvPlaybackStatsIncrements({
  required Duration watched,
  required Duration buffered,
  required int bufferEvents,
  Duration? firstFrame,
  required bool completed,
  required bool skipped,
  bool hadError = false,
}) {
  int nn(int v) => v < 0 ? 0 : v;
  return {
    'views': FieldValue.increment(1),
    'watchedMs': FieldValue.increment(nn(watched.inMilliseconds)),
    'bufferMs': FieldValue.increment(nn(buffered.inMilliseconds)),
    'bufferEvents': FieldValue.increment(nn(bufferEvents)),
    if (firstFrame != null) 'firstFrameMsSum': FieldValue.increment(nn(firstFrame.inMilliseconds)),
    if (firstFrame != null) 'firstFrameSamples': FieldValue.increment(1),
    if (completed) 'completedViews': FieldValue.increment(1),
    if (skipped) 'skippedViews': FieldValue.increment(1),
    if (hadError) 'errors': FieldValue.increment(1),
    'updatedAt': FieldValue.serverTimestamp(),
  };
}

/// Home / TV Market клип саҳифаси — курсор билан давом эттириш учун.
class TvClipPage {
  const TvClipPage({
    required this.clips,
    this.nearbyCursor,
    this.allCursor,
    this.nearbyExhausted = false,
    this.hasMore = false,
  });

  final List<TvClip> clips;
  final DocumentSnapshot<Map<String, dynamic>>? nearbyCursor;
  final DocumentSnapshot<Map<String, dynamic>>? allCursor;
  final bool nearbyExhausted;
  final bool hasMore;
}

class TvClipsRepository {
  TvClipsRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('tv_clips');

  /// Ҳисоблагичлар дельтаси (K1, эга 2026-12-07) — қаранг: [TvClipStats].
  CollectionReference<Map<String, dynamic>> get _stats =>
      _db.collection(TvClipStats.collection);

  /// Бир нечта клипнинг ҳали йиғилмаган ҳисоблагичлари — 30 тадан `documentId in` сўровлари
  /// (параллел). Фақат МАВЖУД ҳужжатлар ўқилади (ҳужжат кунда бир йиғилиб ўчирилади — кўпинча
  /// кам). Хато — бўш натижа: сонлар клип ҳужжатидагича кўрсатилади (best-effort).
  Future<Map<String, TvClipStats>> fetchStatsMap(Iterable<String> clipIds) async {
    final ids = clipIds.where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const {};
    final out = <String, TvClipStats>{};
    await Future.wait(chunksOf(ids, 30).map((part) async {
      try {
        final snap = await _stats.where(FieldPath.documentId, whereIn: part).get();
        for (final d in snap.docs) {
          out[d.id] = TvClipStats.fromMap(d.data());
        }
      } catch (e) {
        debugPrint('[TvClips] stats: $e');
      }
    }));
    return out;
  }

  /// [clips] сонларига `tv_clip_stats` дельтасини қўшади ([TvClip.statsMerged] бўлганлари
  /// ўқилмайди ва ўзгармайди). Тартиб сақланади.
  Future<List<TvClip>> withStats(List<TvClip> clips) async {
    final need = [for (final c in clips) if (!c.statsMerged) c.id];
    if (need.isEmpty) return clips;
    final stats = await fetchStatsMap(need);
    return [for (final c in clips) c.statsMerged ? c : c.withStats(stats[c.id])];
  }

  List<TvClip>? _searchPool;
  String? _searchPoolKey;
  DateTime? _searchPoolAt;

  /// Томошабин лентаси учун ҳужжатларни клипга ўгиради ва transcode'и
  /// йиқилганларини чиқариб ташлайди (қаранг: [TvClip.isPlayable]).
  ///
  /// Буни Firestore сўровининг ўзида қилиб бўлмайди: эски клипларда
  /// `processingStatus` майдони умуман йўқ, `isNotEqualTo` эса майдони
  /// йўқ ҳужжатларни ҳам натижадан ташлаб юборади — яъни бутун эски
  /// архив лентадан йўқолган бўларди.
  ///
  /// Эга 2026-12-08: СМ таклифи видеоси админ рухсатисиз ([TvClip.feedHeld]) лентага чиқмайди.
  List<TvClip> _playable(
    Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) =>
      docs.map(TvClip.fromFirestore).where((c) => c.isPlayable && !c.feedHeld).toList();

  /// Маҳсулот/эълон саҳифасидаги боғланган видео — лента рухсатига боғлиқ эмас (фақат transcode).
  List<TvClip> _playableLinked(
    Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) =>
      docs.map(TvClip.fromFirestore).where((c) => c.isPlayable).toList();

  /// `categories` берилса — AVAGram'нинг «Кун янгиликлари» / «Реклама ва
  /// Эълонлар» таблари учун `category whereIn` фильтри (max 30 қиймат).
  /// `null`/бўш = AVAGram (барча category).
  Query<Map<String, dynamic>> _withCategory(
    Query<Map<String, dynamic>> q,
    List<String>? categories,
  ) {
    if (categories == null || categories.isEmpty) return q;
    return q.where('category', whereIn: categories);
  }

  /// Яқиндаги клиплар — шу туман, сўнг янги. `regionId` берилса — «вилоят»
  /// ва «республика» қамровли эълонлар ҳам туман фильтридан қатъи назар
  /// шу лентага қўшилади (🟡6 — эълон ҳудуд қамрови).
  Future<TvClipBatch> fetchNearby({
    required String districtId,
    int limit = 20,
    List<String>? categories,
    String regionId = '',
    DocumentSnapshot<Map<String, dynamic>>? cursor,
  }) async {
    var q = _col
        .where('status', isEqualTo: 'active')
        .where('districtId', isEqualTo: districtId);
    q = _withCategory(q, categories);
    var ordered = q.orderBy('createdAt', descending: true);
    if (cursor != null) ordered = ordered.startAfterDocument(cursor);
    // Таб 'ad'ни ичига олмаса (мас. фақат 'news') — қамровли эълонлар
    // ўша табга умуман тегишли эмас. Фақат биринчи саҳифада қўшилади —
    // бу рўйхат ўзи саҳифаланмайди (кичик, қатъий чегарали), акс ҳолда
    // ҳар кейинги саҳифада такрор чиқаверарди. Асосий сўров билан ПАРАЛЛЕЛ (тезлик аудити 12-14: аввал кетма-кет;
    // [_fetchScopedAds] хатони ўзи ушлайди).
    final adOk = categories == null || categories.isEmpty || categories.contains('ad');
    final scopedAds = regionId.isNotEmpty && adOk && cursor == null
        ? _fetchScopedAds(excludeDistrictId: districtId, regionId: regionId)
        : null;
    final snap = await ordered.limit(limit).get();
    final items = _playable(snap.docs);
    if (scopedAds != null) {
      final scoped = await scopedAds;
      for (final c in scoped) {
        if (items.every((e) => e.id != c.id)) items.add(c);
      }
    }
    return TvClipBatch(
      clips: tvApplyAdTierPriority(tvShuffleClips(items)),
      cursor: snap.docs.isNotEmpty ? snap.docs.last : cursor,
      hasMore: snap.docs.length >= limit,
    );
  }

  /// «Вилоят»/«республика» қамровли пуллик реклама — бошқа туманнинг
  /// эълони бўлса ҳам феддда кўринади. Кичик, чекланган сўров (20 та) —
  /// катта ҳудудларда ҳам лентани тўлдириб юбормаслик учун.
  Future<List<TvClip>> _fetchScopedAds({
    required String excludeDistrictId,
    required String regionId,
  }) async {
    try {
      final snap = await _col
          .where('category', isEqualTo: 'ad')
          .where('status', isEqualTo: 'active')
          .where('adScope', whereIn: ['region', 'national'])
          .orderBy('createdAt', descending: true)
          .limit(20)
          .get();
      return _playable(snap.docs)
          .where((c) =>
              c.districtId != excludeDistrictId &&
              (c.adScope == 'national' || c.regionId == regionId))
          .toList();
    } catch (e) {
      return const [];
    }
  }

  /// Вилоят бўйича лента — туман танланмаганда ишлатилади.
  ///
  /// Клипдаги денормал `regionId` майдонига ЭМАС, шу вилоятга қарашли
  /// туманлар рўйхатига (`districtId`, ҳар доим мавжуд, ҳеч қачон бўш
  /// қолмайдиган майдон) таянади. Сабаб: жойлаштириш пайтида вилоят
  /// аниқланмай қолса (масалан тармоқ хатоси), клипда `regionId` умуман
  /// ёзилмай қолиши мумкин (`tv_clip.dart` — фақат бўш бўлмаса ёзади) —
  /// бундай клип ҳеч қачон бирор вилоят фильтрида чиқмасди, ҳатто ўз
  /// туманида тўғри кўринаётган бўлса ҳам.
  ///
  /// Саҳифалаш ҳолати [state]да (ҳар туман курсори + ўқилган, ҳали кўрсатилмаган клиплар) — ҳар ҳужжат БИР
  /// марта ўқилади (тезлик аудити 12-14, P0-7). Аввал ҳар «яна юклаш»да ҳар туман чегараси 40 тага ошиб,
  /// олдинги ҳужжатлар қайта ўқиларди (k-саҳифада k×40, жами квадрат). Тартиб ва натижа аввалгидек: туманлар
  /// бирлашмаси `createdAt` бўйича, саҳифа ичида аралаштириш ва реклама даражаси.
  Future<TvClipBatch> fetchByRegion({
    required TvRegionFeedCursor state,
    int limit = 40,
    List<String>? categories,
  }) {
    // Firestore бир сўровда иккита `whereIn` (categories + districtId)ни
    // қўллаб-қувватламагани учун ҳар туман учун алоҳида (параллел) сўров.
    return state.next(limit, (districtId, cursor, n) async {
      var q = _col
          .where('status', isEqualTo: 'active')
          .where('districtId', isEqualTo: districtId);
      q = _withCategory(q, categories);
      var ordered = q.orderBy('createdAt', descending: true);
      if (cursor is DocumentSnapshot<Map<String, dynamic>>) ordered = ordered.startAfterDocument(cursor);
      final snap = await ordered.limit(n).get();
      return (
        clips: _playable(snap.docs),
        cursor: snap.docs.isEmpty ? cursor : snap.docs.last,
        raw: snap.docs.length,
      );
    });
  }

  /// «Кун янгиликлари» нуқтаси учун: ҳудуддаги энг сўнгги фаол янгиликлар (кичик сўров, саҳифалаш йўқ).
  /// Туман ва республика — битта сўров (≤[perQuery]); вилоят — ҳар туман учун биттадан (≤ туманлар сони ўқиш).
  /// Сўров шакли `fetchNearby`/`fetchAllActive` билан бир хил (`category whereIn ['news']`) — янги индекс керак эмас.
  Future<List<TvClip>> fetchLatestNews({
    String districtId = '',
    String regionId = '',
    int perQuery = 3,
  }) async {
    const news = ['news'];
    Future<List<TvClip>> top(Query<Map<String, dynamic>> q, int n) async {
      final snap = await _withCategory(q, news).orderBy('createdAt', descending: true).limit(n).get();
      return _playable(snap.docs);
    }

    final active = _col.where('status', isEqualTo: 'active');
    if (districtId.isNotEmpty) {
      return top(active.where('districtId', isEqualTo: districtId), perQuery);
    }
    if (regionId.isNotEmpty) {
      final districts = await GeoDistrictsCache.districtIdsOf(regionId);
      final lists = await Future.wait([
        for (final d in districts) top(active.where('districtId', isEqualTo: d), 1),
      ]);
      return [for (final l in lists) ...l];
    }
    return top(active, perQuery);
  }

  /// «Кун янгиликлари» таби учун: фаоллашгандан кейинги 24 соат ичидаги товар/хизмат клиплари
  /// (эга 2026-11-19, `tv_news_window.dart`). Саҳифаланмайди — ойна 24 соат, рўйхат кичик
  /// ([perQuery] билан чекланган); фақат биринчи саҳифага қўшилади ([_fetchScopedAds] нақши).
  /// Туман — 1 сўров; вилоят — ҳар туманга 1 сўров (асосий вилоят сўрови каби); республика — 1.
  /// Индекслар: `status, districtId, category, activatedAt desc` ва `status, category, activatedAt desc`.
  /// Индекс ҳали йўқ ёки тармоқ хатоси бўлса — бўш рўйхат (таб янгиликлар билан ишлайверади).
  Future<List<TvClip>> fetchFreshNonNews({
    String districtId = '',
    String regionId = '',
    int perQuery = 40,
    DateTime? now,
  }) async {
    final cutoff = Timestamp.fromDate((now ?? DateTime.now()).subtract(kTvNewsWindow));
    Future<List<TvClip>> run(Query<Map<String, dynamic>> q, int n) async {
      final snap = await q
          .where('category', whereIn: kTvFreshCategories)
          .where('activatedAt', isGreaterThanOrEqualTo: cutoff)
          .orderBy('activatedAt', descending: true)
          .limit(n)
          .get();
      return _playable(snap.docs);
    }

    try {
      final active = _col.where('status', isEqualTo: 'active');
      if (districtId.isNotEmpty) {
        return await run(active.where('districtId', isEqualTo: districtId), perQuery);
      }
      if (regionId.isNotEmpty) {
        final districts = await GeoDistrictsCache.districtIdsOf(regionId);
        final lists = await Future.wait([
          for (final d in districts) run(active.where('districtId', isEqualTo: d), perQuery),
        ]);
        return [for (final l in lists) ...l];
      }
      return await run(active, perQuery);
    } catch (e) {
      return const [];
    }
  }

  /// Тавсиялар (шу ҳудуд, лайк/кўриш бўйича).
  Future<List<TvClip>> fetchRecommended({
    required String districtId,
    int limit = 20,
  }) async {
    final snap = await _col
        .where('status', isEqualTo: 'active')
        .where('districtId', isEqualTo: districtId)
        .orderBy('viewCount', descending: true)
        .limit(limit)
        .get();
    return tvShuffleClips(_playable(snap.docs));
  }

  /// Уй лентаси — аввал шу туман, етишмаса барча фаол клиплар.
  Future<List<TvClip>> fetchHomeClips({
    required String districtId,
    int limit = 7,
  }) async {
    final page = await fetchHomePage(districtId: districtId, limit: limit);
    return page.clips;
  }

  /// Home чексиз лента: [excludeIds] аллақачон кўрсатилганлар.
  Future<TvClipPage> fetchHomePage({
    required String districtId,
    int limit = 7,
    Set<String> excludeIds = const {},
    DocumentSnapshot<Map<String, dynamic>>? nearbyCursor,
    DocumentSnapshot<Map<String, dynamic>>? allCursor,
    bool nearbyExhausted = false,
    List<String>? categories,
  }) async {
    final out = <TvClip>[];
    final seen = {...excludeIds};
    var nCur = nearbyCursor;
    var aCur = allCursor;
    var nExh = nearbyExhausted || districtId.isEmpty;
    var aExh = false;

    Future<QuerySnapshot<Map<String, dynamic>>> run(
      Query<Map<String, dynamic>> base,
      DocumentSnapshot<Map<String, dynamic>>? cursor,
      int lim,
    ) {
      var q = base;
      if (cursor != null) q = q.startAfterDocument(cursor);
      return q.limit(lim).get();
    }

    Query<Map<String, dynamic>> nearbyQ() => _withCategory(
          _col
              .where('status', isEqualTo: 'active')
              .where('districtId', isEqualTo: districtId),
          categories,
        ).orderBy('createdAt', descending: true);

    Query<Map<String, dynamic>> allQ() => _withCategory(
          _col.where('status', isEqualTo: 'active'),
          categories,
        ).orderBy('createdAt', descending: true);

    if (!nExh && out.length < limit) {
      final snap = await run(nearbyQ(), nCur, limit);
      for (final d in snap.docs) {
        nCur = d;
        final c = TvClip.fromFirestore(d);
        // `seen` барибир белгиланади (тарихда бўлса), тариф жадвали
        // «Реклама жойлашуви»: basic/visibility Home'да кўринмайди.
        if (seen.add(c.id) && c.showsOnHome && c.isPlayable && !c.feedHeld) out.add(c);
      }
      nExh = snap.docs.length < limit;
    }

    while (out.length < limit && !aExh) {
      final need = limit - out.length;
      final snap = await run(allQ(), aCur, need + 8);
      if (snap.docs.isEmpty) {
        aExh = true;
        break;
      }
      for (final d in snap.docs) {
        aCur = d;
        final c = TvClip.fromFirestore(d);
        if (seen.add(c.id) && c.showsOnHome && c.isPlayable && !c.feedHeld) {
          out.add(c);
          if (out.length >= limit) break;
        }
      }
      if (snap.docs.length < need + 8) aExh = true;
    }

    return TvClipPage(
      clips: tvApplyAdTierPriority(tvShuffleClips(out)),
      nearbyCursor: nCur,
      allCursor: aCur,
      nearbyExhausted: nExh,
      hasMore: !nExh || !aExh,
    );
  }

  /// Уйдаги бир клип (витрина). Биттагина керак бўлса ҳам бир нечтаси
  /// сўралади — энг янгиси transcode'да йиқилган бўлса, витрина бўш
  /// қолмай, ундан кейингиси кўрсатилади.
  Future<TvClip?> fetchHomeClip({required String districtId}) async {
    final snap = await _col
        .where('status', isEqualTo: 'active')
        .where('districtId', isEqualTo: districtId)
        .orderBy('createdAt', descending: true)
        .limit(5)
        .get();
    final items = _playable(snap.docs);
    return items.isEmpty ? null : items.first;
  }

  /// Фаол клиплардан охиргиси — индексга боғлиқ эмас (fallback).
  Future<TvClip?> fetchLatestActive() async {
    final snap = await _col
        .where('status', isEqualTo: 'active')
        .orderBy('createdAt', descending: true)
        .limit(5)
        .get();
    final items = _playable(snap.docs);
    return items.isEmpty ? null : items.first;
  }

  /// Барча фаол клиплар — ҳудудсиз (fallback).
  Future<TvClipBatch> fetchAllActive({
    int limit = 30,
    List<String>? categories,
    DocumentSnapshot<Map<String, dynamic>>? cursor,
  }) async {
    var q = _col.where('status', isEqualTo: 'active');
    q = _withCategory(q, categories);
    var ordered = q.orderBy('createdAt', descending: true);
    if (cursor != null) ordered = ordered.startAfterDocument(cursor);
    final snap = await ordered.limit(limit).get();
    return TvClipBatch(
      clips: tvApplyAdTierPriority(tvShuffleClips(_playable(snap.docs))),
      cursor: snap.docs.isNotEmpty ? snap.docs.last : cursor,
      hasMore: snap.docs.length >= limit,
    );
  }

  Future<List<TvClip>> _recentSearchPool(String districtId) async {
    final key = districtId.isEmpty ? '*' : districtId;
    final now = DateTime.now();
    if (_searchPool != null &&
        _searchPoolKey == key &&
        _searchPoolAt != null &&
        now.difference(_searchPoolAt!) < const Duration(seconds: 45)) {
      return _searchPool!;
    }
    final list = districtId.isEmpty
        ? (await fetchAllActive(limit: TvClipSearch.poolLimit)).clips
        : (await fetchNearby(
            districtId: districtId,
            limit: TvClipSearch.poolLimit,
          )).clips;
    _searchPool = list;
    _searchPoolKey = key;
    _searchPoolAt = now;
    return list;
  }

  Future<List<TvClip>> _bySearchToken(String token) async {
    if (token.length < AdSearchText.minTokenLen) return const [];
    try {
      final snap = await _col
          .where('status', isEqualTo: 'active')
          .where('searchTokens', arrayContains: token)
          .limit(TvClipSearch.tokenQueryLimit)
          .get();
      return _playable(snap.docs);
    } catch (_) {
      return const [];
    }
  }

  /// Сарлавҳа / тавсиф / туман / категория — CatalogSearch + токен сўрови.
  Future<List<TvClip>> searchByTitle({
    required String query,
    String districtId = '',
    int limit = TvClipSearch.resultLimit,
  }) async {
    final q = query.trim();
    if (q.length < AdSearchText.minTokenLen) return const [];

    final probe = <String>{};
    for (final t in AdSearchText.queryTokens(q)) {
      if (t.length >= AdSearchText.minTokenLen) probe.add(t);
      if (probe.length >= 3) break;
    }

    final parts = await Future.wait<List<TvClip>>([
      _recentSearchPool(districtId),
      ...probe.map(_bySearchToken),
    ]);

    final byId = <String, TvClip>{};
    for (final list in parts) {
      for (final c in list) {
        if (districtId.isNotEmpty && c.districtId != districtId) continue;
        byId[c.id] = c;
      }
    }

    final hit = byId.values.where((c) => TvClipSearch.matches(c, q)).toList();
    hit.sort((a, b) {
      final byScore = TvClipSearch.score(b, q).compareTo(TvClipSearch.score(a, q));
      if (byScore != 0) return byScore;
      final at = a.createdAt?.millisecondsSinceEpoch ?? 0;
      final bt = b.createdAt?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });
    if (hit.length > limit) return hit.sublist(0, limit);
    return hit;
  }

  /// Эгаси клиплари. Бу ерда [_playable] АТАЙИН қўлланмайди — эгаси ўз
  /// клипи transcode'да йиқилганини кўриши керак, акс ҳолда видео
  /// изсиз йўқолгандек туюлади.
  Future<List<TvClip>> fetchByOwner(String phone, {int limit = 50}) async {
    final snap = await _col
        .where('ownerPhone', isEqualTo: phone)
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get();
    return snap.docs.map(TvClip.fromFirestore).toList();
  }

  /// БОШҚА эганинг клиплари — оммавий калит `ownerUid` бўйича (махфийлик 2-қисм, эга 2026-12-15, шартнома §3/§8:
  /// индекс `ownerUid ASC, createdAt DESC` сервер деплойи билан келади). [_playable] қўлланмайди ([fetchByOwner]
  /// каби — чақирувчи фаолини ўзи танлайди). Эски клипда `ownerUid` ҳали йўқ бўлса — у бу рўйхатга тушмайди
  /// (backfill'гача; cutoff'гача сервер backfill'ни қайта юргизади).
  Future<List<TvClip>> fetchByOwnerUid(String ownerUid, {int limit = 50}) async {
    final uid = ownerUid.trim();
    if (uid.isEmpty) return const [];
    final snap = await _col
        .where('ownerUid', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get();
    return snap.docs.map(TvClip.fromFirestore).toList();
  }

  /// Аниқ ID'лар бўйича (завод саҳифаси: маҳсулотларга бириктирилган видеолар, эга 2026-11-29). Ҳар бири битта
  /// `get` ([max] гача — N+1 чекланган); йўқ/ўқилмаган ID ташлаб кетилади; [ownerPhone] берилса — фақат шу
  /// эганинг клиплари (бегона клип ID'си маҳсулотга ёзилган бўлса ҳам кўрсатилмайди).
  Future<List<TvClip>> fetchByIds(Iterable<String> ids, {String ownerPhone = '', int max = 10}) async {
    final unique = ids.where((s) => s.isNotEmpty).toSet().take(max).toList();
    final out = await Future.wait(unique.map((id) async {
      try {
        final d = await _col.doc(id).get();
        return d.exists ? TvClip.fromFirestore(d) : null;
      } catch (e) {
        debugPrint('[TvClips] fetchByIds $id: $e');
        return null;
      }
    }));
    return [
      for (final c in out)
        if (c != null && (ownerPhone.isEmpty || phonesMatch(c.ownerPhone, ownerPhone))) c,
    ];
  }

  /// Эълон/ресторанга боғланган ФАОЛ видео (`linkId` бўйича). Клип эгаси
  /// [ownerPhone] (эълон эгаси) билан бир хил бўлмаса — кўрсатилмайди:
  /// бегона одам ўз клипини чужой эълонга "боғлаб" қўя олмасин.
  /// Фақат тенглик фильтрлари — индекс керак эмас.
  ///
  /// [trustLink] + [linkKind] — боғлашнинг ўзи ишончли бўлган турлар (ресторан:
  /// қоида фақат а'золарга рухсат беради): эгалик солиштирилмайди (ходим
  /// юклаган видео ҳам кўринади), лекин тур албатта мос бўлиши шарт.
  Future<TvClip?> fetchLinked({
    required String linkId,
    required String ownerPhone,
    bool trustLink = false,
    String linkKind = '',
  }) async {
    if (linkId.isEmpty) return null;
    // [linkKind] серверда ҳам сузилади (тенглик — индекс керак эмас): ресторан `linkId`сида унинг
    // ТАОМ видеолари ҳам бор, limit(10) ичида ресторан видеоси улардан сиқиб чиқарилмасин.
    var q = _col.where('linkId', isEqualTo: linkId);
    if (linkKind.isNotEmpty) q = q.where('linkKind', isEqualTo: linkKind);
    final snap = await q.where('status', isEqualTo: 'active').limit(10).get();
    return pickLinkedClip(
      _playableLinked(snap.docs),
      ownerPhone: ownerPhone,
      trustLink: trustLink,
      linkKind: linkKind,
    );
  }

  /// Эга панели учун: шу `linkId`га боғланган, [ownerPhones] (эга ва
  /// ходимлар) юклаган клиплар — ҳар қандай ҳолатда (текширувда ва рад
  /// этилган ҳам), янгиси биринчи. Битта сўров, фақат `linkId` бўйича
  /// (қўшимча индекс керак эмас); таркиб клиентда сузилади.
  ///
  /// [linkKind] берилса — фақат шу тур: ресторан ва унинг ТАОМлари видеоси `linkId` (ресторан id)
  /// ни бўлишади, шунинг учун турсиз ўқилса таом видеоси ресторан видеоси ўрнига ўтиб, `supersededClips`
  /// уни ўчириб юборарди.
  Future<List<TvClip>> fetchLinkedByPhones({
    required String linkId,
    required Iterable<String> ownerPhones,
    String linkKind = '',
  }) async {
    if (linkId.isEmpty) return const [];
    var q = _col.where('linkId', isEqualTo: linkId);
    if (linkKind.isNotEmpty) q = q.where('linkKind', isEqualTo: linkKind);
    final snap = await q.limit(20).get();
    return tvClipsNewestFirst(
      snap.docs
          .map(TvClip.fromFirestore)
          .where((c) => linkKind.isEmpty || c.linkKind == linkKind)
          .where((c) => ownerPhones.any((p) => phonesMatch(c.ownerPhone, p))),
    );
  }

  /// Эга панели: БИТТА таомнинг видеолари (`restaurant_item`) — ҳар қандай ҳолатда (текширувда/рад
  /// этилган ҳам), янгиси биринчи. Телефон бўйича сузилмайди: боғлаш ваколати `firestore.rules`да
  /// (фақат шу рестораннинг а'зоси), яъни бу ҳужжатларнинг ҳаммаси қонуний. Тенгликлар (`linkKind`,
  /// `linkId`, `linkItemId`) — қўшимча индекс керак эмас.
  Future<List<TvClip>> fetchItemClips({required String restaurantId, required String itemId}) async {
    if (restaurantId.isEmpty || itemId.isEmpty) return const [];
    final snap = await _col
        .where('linkKind', isEqualTo: 'restaurant_item')
        .where('linkId', isEqualTo: restaurantId)
        .where('linkItemId', isEqualTo: itemId)
        .limit(20)
        .get();
    return tvClipsNewestFirst(snap.docs.map(TvClip.fromFirestore));
  }

  /// Эга панели: БИТТА эълонга (`linkKind` + `linkId`, масалан `realty_listing`) боғланган клиплар —
  /// ҳар қандай ҳолатда (текширувда/рад этилган ҳам), янгиси биринчи. Телефон бўйича сузилмайди:
  /// боғлаш ваколати `firestore.rules`да (жамоа ходими юклаган видео ҳам қонуний). Иккита тенглик —
  /// қўшимча индекс керак эмас.
  Future<List<TvClip>> fetchLinkedClips({required String linkKind, required String linkId}) async {
    if (linkKind.isEmpty || linkId.isEmpty) return const [];
    final snap = await _col
        .where('linkKind', isEqualTo: linkKind)
        .where('linkId', isEqualTo: linkId)
        .limit(20)
        .get();
    return tvClipsNewestFirst(snap.docs.map(TvClip.fromFirestore));
  }

  /// Мижоз: рестораннинг БАРЧА таом видеолари, `itemId → клип` — БИР сўров (ҳар таом учун алоҳида
  /// эмас, 36-қоида). Тенгликлар — индекс керак эмас; чегара [limit] (бир ресторан).
  Future<Map<String, TvClip>> fetchRestaurantItemClips(String restaurantId, {int limit = 200}) async {
    if (restaurantId.isEmpty) return const {};
    final snap = await _col
        .where('linkKind', isEqualTo: 'restaurant_item')
        .where('linkId', isEqualTo: restaurantId)
        .where('status', isEqualTo: 'active')
        .limit(limit)
        .get();
    return pickRestaurantItemClips(_playableLinked(snap.docs));
  }

  /// Рўйхат учун: шу тур (`linkKind`) бўйича фаол боғланган клиплар,
  /// `linkId → клип` — БИР сўров (ҳар карта учун алоҳида сўров эмас, 36-қоида).
  /// Эгалик текшируви карта томонида (`phonesMatch`). Чегара — [limit].
  Future<Map<String, TvClip>> fetchLinkedMap(
    String linkKind, {
    int limit = 200,
  }) async {
    final snap = await _col
        .where('linkKind', isEqualTo: linkKind)
        .where('status', isEqualTo: 'active')
        .limit(limit)
        .get();
    // Бир `linkId`да бир нечта клип бўлса — ЯНГИСИ (аввал охиргиси тасодифий).
    final out = <String, TvClip>{};
    for (final c in tvClipsNewestFirst(_playableLinked(snap.docs))) {
      out.putIfAbsent(c.linkId, () => c);
    }
    return out;
  }

  /// Эгаси ўз клипини ўчиради — аввал Firestore, сўнг файллар.
  Future<void> deleteOwnClip(TvClip clip) async {
    await _col.doc(clip.id).delete();
    if (clip.shopItemId.isNotEmpty) {
      try {
        await TvShopRepository(db: _db).removeClipFromItem(
          itemId: clip.shopItemId,
          clipId: clip.id,
        );
      } catch (_) {}
    }
    await TvStorageService().deleteClipFiles(
      videoUrl: clip.videoUrl,
      posterUrl: clip.posterUrl,
    );
  }

  Future<void> patchOwnerName({
    required String clipId,
    required String ownerName,
  }) async {
    final name = tvOwnerDisplayName(ownerName);
    if (clipId.isEmpty || name.isEmpty) return;
    await _col.doc(clipId).update({'ownerName': name});
  }

  /// Эгаси ном/нарх/тавсиф/видеони янгилайди. status ва likeCount тегилмайди.
  Future<void> updateOwnClip({
    required String clipId,
    required String title,
    required int price,
    required String description,
    required String category,
    required List<String> searchTokens,
    required bool showPhone,
    String? videoUrl,
    String? posterUrl,
  }) async {
    if (clipId.isEmpty) return;
    final data = <String, dynamic>{
      'title': title.trim(),
      'price': price,
      'description': description.trim(),
      'category': category,
      'searchTokens': searchTokens,
      'showPhone': showPhone,
    };
    if (videoUrl != null && videoUrl.isNotEmpty) data['videoUrl'] = videoUrl;
    if (posterUrl != null && posterUrl.isNotEmpty) data['posterUrl'] = posterUrl;
    await _col.doc(clipId).update(data);
  }

  /// Эга AVA саҳифаларига жойлаш розилигини қайтариб олади: сервер `socialConsent != true`
  /// клипни ҳеч бир тармоққа жойламайди. Розилик вақти/версияси (тарих учун) қолади —
  /// қоида уларни ўзгартиришга йўл қўймайди.
  Future<void> withdrawSocialConsent(String clipId) async {
    if (clipId.isEmpty) return;
    await _col.doc(clipId).update({'socialConsent': false, 'socialNetworks': <String>[]});
  }

  Future<bool> isLiked({
    required String clipId,
    required String likerId,
  }) async {
    if (clipId.isEmpty || likerId.isEmpty) return false;
    final snap = await _col.doc(clipId).collection('likes').doc(likerId).get();
    return snap.exists;
  }

  /// Лайк ҳолати. Байроқ `config/tv_feed.likedMirrorRead` ёқиқ бўлса (эга 2026-12-15) — кўзгудан
  /// (`users/{likerId}/liked_tv_clips`, сақланганлар каби 30 тадан БИТТА `documentId in` сўрови; [tvResolveLikedClipIds]).
  /// Ўчиқ бўлса ёки кўзгу ўқилмаса — аввалги йўл ([_likedPerClip], ўзгаришсиз).
  Future<Set<String>> likedClipIds({
    required String likerId,
    required Iterable<String> clipIds,
  }) async {
    if (likerId.isEmpty) return <String>{};
    final ids = clipIds.where((id) => id.isNotEmpty).toSet();
    return tvResolveLikedClipIds(
      likerId: likerId,
      ids: ids.toList(),
      mirrorOn: ids.isNotEmpty && TvLikedMirrorFlag.current(db: _db),
      queryMirror: (part) async {
        final snap = await _db
            .collection('users')
            .doc(likerId)
            .collection(kTvLikedMirrorCollection)
            .where(FieldPath.documentId, whereIn: part)
            .get();
        return snap.docs.map((d) => d.id);
      },
      perClip: () => _likedPerClip(likerId, ids),
    );
  }

  /// Аввалги йўл: ҲАР клип учун битта ҳужжат (`likes/{me}`), лекин ПАРАЛЛЕЛ (T1, эга 2026-12-07):
  /// аввал 40 тагача ўқиш КЕТМА-КЕТ эди (40 × тармоқ кечикиши). `likes` ҳар клипнинг ичида — бир сўровга
  /// кўзгу орқали йиғилади ([likedClipIds]). Ўқиб бўлмаганлари «лайк йўқ» ҳисобланади.
  Future<Set<String>> _likedPerClip(String likerId, Set<String> ids) async {
    final out = <String>{};
    await Future.wait(ids.map((id) async {
      try {
        final snap = await _col.doc(id).collection('likes').doc(likerId).get();
        if (snap.exists) out.add(id);
      } catch (e) {
        debugPrint('[TvClips] liked $id: $e');
      }
    }));
    return out;
  }

  /// Бир фойдаланувчи — бир лайк. Ҳисоблагич ±1 — `tv_clip_stats/{clipId}`да (K1, эга 2026-12-07):
  /// клип ҳужжатига ёзув 5 серверий триггерни уйғотарди. Rules ±1 ни ўз `likes` ҳужжатининг
  /// яратилиши/ўчирилишига боғлайди. Дельта манфий бўлиши мумкин (эски иловада босилган лайк).
  /// Кўзгуни (`users/{likerId}/liked_tv_clips`) сервер триггери ёзади — бу ерда ёзилмайди; натижа
  /// [TvRecentLikeToggles]га тушади: триггер улгургунча ўқилган эски кўзгу маҳаллий ҳолатни бузмасин (эга 2026-12-15).
  Future<bool> toggleLike({
    required String clipId,
    required String likerId,
  }) async {
    if (clipId.isEmpty || likerId.isEmpty) return false;
    final likeRef = _col.doc(clipId).collection('likes').doc(likerId);
    final statsRef = _stats.doc(clipId);
    final liked = await _db.runTransaction((tx) async {
      final likeSnap = await tx.get(likeRef);
      if (likeSnap.exists) {
        tx.delete(likeRef);
        tx.set(statsRef, {'likeCount': FieldValue.increment(-1)}, SetOptions(merge: true));
        return false;
      }
      tx.set(likeRef, {'createdAt': FieldValue.serverTimestamp()});
      tx.set(statsRef, {'likeCount': FieldValue.increment(1)}, SetOptions(merge: true));
      return true;
    });
    TvRecentLikeToggles.record(likerId: likerId, clipId: clipId, liked: liked);
    return liked;
  }

  /// Haqiqiy ko‘rish: viewer 24 soatda 1 marta; `tv_clip_stats.viewCount` +1 (K1, эга 2026-12-07 —
  /// аввал клип ҳужжатига ёзиларди). Rules +1 ни шу ёзувдаги `views/{me}` (сервер вақти, 24 соат)
  /// га боғлайди. Тармоқ/rules хатоси — `false` (кўриш кейинги сафар ёзилади), хато ташланмайди.
  Future<bool> recordView({
    required String clipId,
    required String viewerId,
    required String ownerPhone,
  }) async {
    if (clipId.isEmpty || viewerId.isEmpty) return false;
    final clipRef = _col.doc(clipId);
    final viewRef = clipRef.collection('views').doc(viewerId);
    final statsRef = _stats.doc(clipId);

    // `tv_public_profiles.totalViewCount` БУ ЕРДА ЁЗИЛМАЙДИ.
    //
    // Илгари ҳар кўриш учун учинчи ёзув (ва иккинчи ўқиш) шу
    // транзакцияда бўларди. У энди серверда, кунда бир марта
    // ҳисобланади (`reconcileTvProfileViews`) — клипларнинг
    // `viewCount` йиғиндиси + ўчирилганларининг улуши.
    //
    // Нима учун: кўриш ёзуви энг кўп такрорланадиган ёзув, профиль
    // счётчиги эса фақат канал сарлавҳасида кўрсатилади — реал вақтда
    // аниқ бўлиши шарт эмас. Ўлчов: 10k DAU'да 3 ёзув → 2 ёзув
    // (`docs/video-architecture/cost_model.py`, E варианти).
    try {
      return await _db.runTransaction((tx) async {
        final viewSnap = await tx.get(viewRef);
        final now = DateTime.now();
        if (viewSnap.exists) {
          final ts = viewSnap.data()?['viewedAt'];
          if (ts is Timestamp) {
            if (now.difference(ts.toDate()) < const Duration(hours: 24)) {
              return false;
            }
          }
          tx.update(viewRef, {'viewedAt': FieldValue.serverTimestamp()});
        } else {
          tx.set(viewRef, {'viewedAt': FieldValue.serverTimestamp()});
        }
        tx.set(statsRef, {'viewCount': FieldValue.increment(1)}, SetOptions(merge: true));
        return true;
      });
    } catch (e) {
      // Масалан, қурилма соати олдинда: илова «24 соат ўтди» деди, сервер вақти бўйича ўтмаган —
      // rules рад этади. Кўриш шунчаки ҳисобланмайди (илгари бу ушланмаган async хато эди).
      debugPrint('[TvClips] recordView $clipId: $e');
      return false;
    }
  }

  /// Playback sifat метрикалари — denormalized counter (`viewCount` билан
  /// бир хил нақш). Monitoring Center шу майдонлардан rebuffer ratio,
  /// completion rate, first-frame time ҳисоблайди.
  ///
  /// K1 (эга 2026-12-07): `tv_clip_stats/{clipId}.playbackStats`га ёзилади (клип ҳужжати эмас —
  /// у 5 триггерни уйғотарди); сервер кунда бир марта `tv_clips.playbackStats`га йиғади, шунинг
  /// учун Monitoring Center (`analytics_repository`) ўша майдонни ўқийверади (≤1 кун кечикиш).
  ///
  /// ЁЗУВ НАМУНА БЎЙИЧА: ҳар playback эмас, уларнинг
  /// [kTvPlaybackStatsSampleRate] улуши. Сабаби ва нима учун ўртачалар
  /// бузилмаслиги — `tv_playback_sampling.dart` да.
  ///
  /// [sampled] — қарор ташқаридан берилиши мумкин (тест учун); `null`
  /// бўлса шу ерда тасодифий ҳал қилинади.
  Future<void> recordPlaybackStats({
    required String clipId,
    required Duration watched,
    required Duration buffered,
    required int bufferEvents,
    Duration? firstFrame,
    required bool completed,
    required bool skipped,
    bool hadError = false,
    bool? sampled,
  }) async {
    if (clipId.isEmpty) return;
    if (!(sampled ?? tvRollPlaybackSample())) return;
    final data = <String, dynamic>{
      'playbackStats': tvPlaybackStatsIncrements(
        watched: watched,
        buffered: buffered,
        bufferEvents: bufferEvents,
        firstFrame: firstFrame,
        completed: completed,
        skipped: skipped,
        hadError: hadError,
      ),
    };
    try {
      // `set(merge)` ичма-ич map'ни ҳам бирлаштиради; ҳужжат йўқ бўлса яратилади.
      await _stats.doc(clipId).set(data, SetOptions(merge: true));
    } catch (_) {
      // Klip o'chirilgan yoki write muvaffaqiyatsiz — analitika uchun
      // retry qilinmaydi (viewCount'dagi kabi best-effort).
    }
  }

  /// Бир очилишда кўрсатиладиган изоҳлар (T6, эга 2026-12-07): аввал энг ЭСКИ 200 таси ўқиларди —
  /// кўп изоҳли клипда янгилари умуман кўринмасди ва ҳар очилиш 200 ўқиш эди.
  static const commentsPageSize = 30;

  /// Изоҳлар — ЯНГИСИ БИРИНЧИ, энг сўнгги [limit] таси. Шифт уларни чат тарзида пастдан юқорига
  /// кўрсатади (`ListView(reverse: true)`): янгиси пастда, эскилари юқорида.
  Future<List<TvComment>> fetchComments(String clipId, {int limit = commentsPageSize}) async {
    if (clipId.isEmpty) return const [];
    final snap = await _col
        .doc(clipId)
        .collection('comments')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get();
    return snap.docs.map(TvComment.fromFirestore).toList();
  }

  /// Тайёр савол қўшади (тезкор, spam хавфи паст) — `commentCount` +1. Ёзилган изоҳни қайтаради
  /// (шифт уни рўйхатни қайта ўқимасдан қўшади); ёзилмаса `null`.
  Future<TvComment?> addQuickComment({
    required String clipId,
    required String authorUid,
    required String authorName,
    required String key,
  }) async {
    if (!tvCommentQuickKeys.contains(key)) return null;
    return _addComment(
      clipId: clipId,
      authorUid: authorUid,
      authorName: authorName,
      type: 'quick',
      key: key,
    );
  }

  /// Эркин матнли изоҳ (≤ [tvCommentTextMaxLen] белги) — `commentCount` +1. Ёзилган изоҳни
  /// қайтаради; ёзилмаса `null`.
  Future<TvComment?> addTextComment({
    required String clipId,
    required String authorUid,
    required String authorName,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed.length > tvCommentTextMaxLen) return null;
    return _addComment(
      clipId: clipId,
      authorUid: authorUid,
      authorName: authorName,
      type: 'text',
      text: trimmed,
    );
  }

  /// Изоҳ + `tv_clip_stats.commentCount` +1 (K1, эга 2026-12-07 — аввал клип ҳужжатига ёзиларди).
  /// `lastCommentId` — rules ҳисоблагични шу ёзувдаги ЯНГИ изоҳ ҳужжатига боғлайди.
  /// Махфийлик 2-қисм (эга 2026-12-15, шартнома §2): муаллиф — `authorUid` (Auth uid), `authorPhone` ЁЗИЛМАЙДИ.
  Future<TvComment?> _addComment({
    required String clipId,
    required String authorUid,
    required String authorName,
    required String type,
    String key = '',
    String text = '',
  }) async {
    if (clipId.isEmpty || authorUid.isEmpty) return null;
    final commentRef = _col.doc(clipId).collection('comments').doc();
    await _db.runTransaction((tx) async {
      tx.set(commentRef, {
        'authorUid': authorUid,
        'authorName': authorName,
        'type': type,
        if (key.isNotEmpty) 'key': key,
        if (text.isNotEmpty) 'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.set(
        _stats.doc(clipId),
        {'commentCount': FieldValue.increment(1), 'lastCommentId': commentRef.id},
        SetOptions(merge: true),
      );
    });
    return TvComment(
      id: commentRef.id,
      authorUid: authorUid,
      authorName: authorName,
      type: type,
      key: key,
      text: text,
      createdAt: DateTime.now(),
    );
  }

  /// Муаллиф ўз изоҳини ўчиради (эга 2026-12-03; rules: `comments` delete — муаллиф ёки админ).
  /// `commentCount` КАМАЙТИРИЛМАЙДИ: rules клиентга фақат +1 га рухсат беради (ҳисоблагич тахминий қолади).
  Future<void> deleteComment({required String clipId, required String commentId}) async {
    if (clipId.isEmpty || commentId.isEmpty) return;
    await _col.doc(clipId).collection('comments').doc(commentId).delete();
  }

  /// Берилган клиплардан қайсилари сақланган — фақат лента ойнасидагилари (тезлик аудити 12-14, P0-7: аввал
  /// лента ҲАР очилганда 200 тагача сақланган ҳужжат ўқиларди). `documentId in` (≤30 тадан, параллел): ўқиш —
  /// топилганлар сони (бўш жавоб — 1). Rules: `users/{uid}/saved_tv_clips` — эгаси ўқийди (аввалги сўров каби).
  Future<Set<String>> savedClipIds(String userId, Iterable<String> clipIds) async {
    final ids = clipIds.where((id) => id.isNotEmpty).toSet().toList();
    if (userId.isEmpty || ids.isEmpty) return {};
    final col = _db.collection('users').doc(userId).collection('saved_tv_clips');
    final out = <String>{};
    await Future.wait(chunksOf(ids, 30).map((part) async {
      final snap = await col.where(FieldPath.documentId, whereIn: part).get();
      out.addAll(snap.docs.map((d) => d.id));
    }));
    return out;
  }

  Future<bool> toggleSave({
    required String userId,
    required String clipId,
  }) async {
    if (userId.isEmpty || clipId.isEmpty) return false;
    final ref = _db
        .collection('users')
        .doc(userId)
        .collection('saved_tv_clips')
        .doc(clipId);
    final snap = await ref.get();
    if (snap.exists) {
      await ref.delete();
      return false;
    }
    await ref.set({
      'clipId': clipId,
      'savedAt': FieldValue.serverTimestamp(),
    });
    return true;
  }
}
