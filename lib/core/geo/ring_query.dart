/// «Ҳалқалар» сўров мотори (GeoMode.rings, эга 2026-11-15).
///
/// Сукут: БАРЧА эълонлар Республика бўйича, яқиндан узоққа —
///   ring 0: фойдаланувчи тумани;
///   ring 1: вилоятнинг қолган туманлари;
///   ring 2+: бошқа вилоятлар, марказлари орасидаги масофа бўйича
///            ([regionRingOrder]).
/// Фойдаланувчи ҳудудни ЎЗИ танласа (туман/вилоят) — фақат шу ҳудуд (битта ҳалқа).
///
/// Тузилиш: тоза режа ([buildRingPlan] / [ringPlanFor]) → тоза пейжер
/// ([RingPager], сўровни [RingFetcher] орқали чақиради) → юпқа Firestore
/// адаптери ([firestoreRingFetcher]). Ҳалқа ичида тартиб — `orderField` desc.
///
/// Сўров шакли (ҳар бўлак): `status == 'active'` + қўшимча тенглик филтрлари +
/// `<districtField> in [≤30]` + `orderBy(<orderField>, desc)` + `limit`.
/// Туман ID'си йўқ эски ҳужжатлар бу режимда КЎРИНМАЙДИ (geo_query.dart'даги
/// `legacy` оқими бу ерда йўқ).
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../models/geo_area.dart' show GeoDistrict;
import 'geo_context.dart';
import 'geo_districts_cache.dart';
import 'module_geo_policy.dart' show GeoLevel;
import 'region_centers.dart';

/// Режанинг бир қадами. Туманлар рўйхати кеч аниқланади (вилоят туманлари
/// керак бўлгандагина юкланади — 14 вилоятни олдиндан ўқимаслик учун).
class RingStepSpec {
  const RingStepSpec({
    required this.ring,
    required this.regionId,
    this.onlyDistrictId = '',
    this.excludeDistrictId = '',
  });

  /// Ҳалқа рақами (0 — туман, 1 — вилоят қолгани, 2+ — бошқа вилоятлар).
  final int ring;
  final String regionId;

  /// Бўш бўлмаса — қадам фақат шу туман (вилоят юкланмайди).
  final String onlyDistrictId;

  /// Вилоят туманларидан чиқариб ташланадиган туман (ring 0 да олинган).
  final String excludeDistrictId;

  bool get needsRegionDistricts => onlyDistrictId.isEmpty;

  /// Қадам туманлари ([regionDistricts] — вилоятнинг барча туман ID'лари).
  List<String> resolve(List<String> regionDistricts) {
    if (onlyDistrictId.isNotEmpty) return [onlyDistrictId];
    final out = <String>[];
    for (final d in regionDistricts) {
      final id = d.trim();
      if (id.isEmpty || id == excludeDistrictId || out.contains(id)) continue;
      out.add(id);
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is RingStepSpec &&
      other.ring == ring &&
      other.regionId == regionId &&
      other.onlyDistrictId == onlyDistrictId &&
      other.excludeDistrictId == excludeDistrictId;

  @override
  int get hashCode => Object.hash(ring, regionId, onlyDistrictId, excludeDistrictId);

  @override
  String toString() =>
      'RingStepSpec($ring, $regionId, only=$onlyDistrictId, exclude=$excludeDistrictId)';
}

/// Сукут режаси (Республика ҳалқалари). Туман номаълум бўлса ring 0 йўқ;
/// вилоят номаълум бўлса — ring 1 йўқ, бошқа вилоятлар алифбо тартибида.
List<RingStepSpec> buildRingPlan({
  required String userDistrictId,
  required String userRegionId,
}) {
  final district = userDistrictId.trim();
  final region = userRegionId.trim();
  final plan = <RingStepSpec>[];
  if (district.isNotEmpty) {
    plan.add(RingStepSpec(ring: 0, regionId: region, onlyDistrictId: district));
  }
  final order = regionRingOrder(region);
  var ring = 2;
  for (final r in order) {
    if (r.isEmpty) continue;
    if (r == region) {
      plan.add(RingStepSpec(ring: 1, regionId: r, excludeDistrictId: district));
    } else {
      plan.add(RingStepSpec(ring: ring++, regionId: r, excludeDistrictId: district));
    }
  }
  return plan;
}

/// Фойдаланувчи аниқ танлаган ҳудуд — битта ҳалқа (ring 0).
List<RingStepSpec> explicitRingPlan({required String districtId, required String regionId}) {
  final d = districtId.trim();
  final r = regionId.trim();
  if (d.isNotEmpty) return [RingStepSpec(ring: 0, regionId: r, onlyDistrictId: d)];
  if (r.isNotEmpty) return [RingStepSpec(ring: 0, regionId: r)];
  return const [];
}

/// [GeoScope] → режа: `nation` = сукут ҳалқалар (марказ — scope ҳудуди),
/// `region` / `district` = аниқ танлов.
List<RingStepSpec> ringPlanFor(GeoScope scope) {
  final a = scope.area;
  switch (scope.level) {
    case GeoLevel.nation:
      return buildRingPlan(userDistrictId: a.districtId, userRegionId: a.regionId);
    case GeoLevel.region:
      return explicitRingPlan(districtId: '', regionId: a.regionId);
    case GeoLevel.district:
      return explicitRingPlan(districtId: a.districtId, regionId: a.regionId);
  }
}

/// Аниқланган қадам.
class RingStep {
  const RingStep(this.ring, this.districtIds);
  final int ring;
  final List<String> districtIds;

  @override
  String toString() => 'RingStep($ring, $districtIds)';
}

/// Тоза: режа + вилоят→туманлар жадвали → бўш бўлмаган қадамлар.
List<RingStep> buildRingSteps(
  List<RingStepSpec> plan,
  Map<String, List<String>> districtsByRegion,
) {
  final out = <RingStep>[];
  for (final s in plan) {
    final ids = s.resolve(districtsByRegion[s.regionId] ?? const []);
    if (ids.isNotEmpty) out.add(RingStep(s.ring, ids));
  }
  return out;
}

/// Туман ҳужжатларидан вилоят→туманлар жадвали (GeoNames/кеш маълумоти учун).
Map<String, List<String>> districtsByRegionOf(Iterable<GeoDistrict> districts) {
  final m = <String, List<String>>{};
  for (final d in districts) {
    if (d.regionId.isEmpty || d.id.isEmpty) continue;
    (m[d.regionId] ??= []).add(d.id);
  }
  return m;
}

/// Тоза: ҳужжат режанинг қайси ҳалқасига тушади (кешдан дарҳол чизиш учун, эга 2026-11-19). Туман бўйича
/// `onlyDistrictId` қадами; бўлмаса `regionId` мос ва чиқарилган туман эмас. Ҳеч бирига тушмаса (ёки туман ID'си
/// йўқ — бу режимда кўринмайди) — `null`. Вилояти ёзилмаган ҳужжат фақат туман қадамига тушади.
int? ringOfItem(List<RingStepSpec> plan, {required String districtId, required String regionId}) {
  final d = districtId.trim();
  final r = regionId.trim();
  if (d.isEmpty) return null;
  for (final s in plan) {
    if (s.onlyDistrictId.isNotEmpty) {
      if (s.onlyDistrictId == d) return s.ring;
      continue;
    }
    if (r.isNotEmpty && s.regionId == r && d != s.excludeDistrictId) return s.ring;
  }
  return null;
}

/// Ҳалқа рақами билан элемент.
class RingItem<T> {
  const RingItem(this.item, this.ring);
  final T item;
  final int ring;
}

/// Тоза: сервер элементлари ([loaded], ҳалқа тартибида) + кешдан олдиндан чизилганлар ([seed]) — фақат
/// сервер ҳали ТУГАТМАГАН ҳалқалардагилари (`ring >= currentRing`), id бўйича такрорсиз, ҳалқа тартибида
/// сервернинг охиридан кейин. [currentRing] `null` (пейжер тугаган) — фақат [loaded].
List<RingItem<T>> mergeRingSeed<T>(
  List<RingItem<T>> loaded,
  List<RingItem<T>> seed, {
  required int? currentRing,
  required String Function(T item) idOf,
}) {
  if (seed.isEmpty || currentRing == null) return loaded;
  final seen = {for (final r in loaded) idOf(r.item)};
  final rest = [
    for (final r in seed)
      if (r.ring >= currentRing && seen.add(idOf(r.item))) r,
  ];
  if (rest.isEmpty) return loaded;
  return [...loaded, ...rest];
}

/// Бир бўлак сўров натижаси. [cursor] — кейинги саҳифа учун (Firestore'да
/// охирги ҳужжат).
class RingFetchResult<T> {
  const RingFetchResult(this.items, this.cursor, {int? rawCount}) : _rawCount = rawCount;
  final List<T> items;
  final Object? cursor;

  /// Сервер қайтарган ХОМ ҳужжатлар сони (адаптер клиентда филтрласа, [items] ундан кам бўлади —
  /// пейжер бўлак тугаганини шу сон бўйича аниқлайди). Сукут — [items] узунлиги.
  final int? _rawCount;
  int get rawCount => _rawCount ?? items.length;
}

/// [districtIds] (≤ chunkSize) бўйича [limit] тагача, [startAfter]дан кейин.
typedef RingFetcher<T> = Future<RingFetchResult<T>> Function(
  List<String> districtIds,
  Object? startAfter,
  int limit,
);

/// Олдиндан юборилган сўров ([RingPager] сийрак ҳалқаларда): [limit] — сўралган чегара, [result] — хатода `null`.
class _RingPrefetch<T> {
  const _RingPrefetch(this.limit, this.result);
  final int limit;
  final Future<RingFetchResult<T>?> result;
}

/// Ҳалқама-ҳалқа саҳифалаш: ҳалқа тугаса (сўров [limit]дан кам қайтарса)
/// кейингисига ўтади. Ҳолат фақат муваффақиятли сўровдан кейин ўзгаради —
/// хатода қайта чақириш ўша жойдан давом этади. Параллел [next] чақириқлари
/// навбатга қўйилади.
///
/// Сийрак ҳалқалар (аудит M2/M3, 2026-12-07): аввал ҳар ҳалқа сўрови КЕТМА-КЕТ эди — эълони кам бозорда (Хитой,
/// Мол) 15 қадамли режа 15 та кетма-кет сўров (≈3,6 с спиннер). Энди бирор бўлак [limit]дан кам қайтарса (ҳалқа
/// сийрак) ва саҳифа ҳали тўлмаган бўлса, кейинги [lookahead] та бўлакнинг БИРИНЧИ саҳифаси параллел сўралади
/// ([prefetchLimit] тагача) ва навбат билан ишлатилади. Натижа ва тартиб ўзгармайди: олдиндан олинган жавоб фақат
/// оддий сўров берадиган жавобга тенг бўлсагина ишлатилади, акс ҳолда ташланади ва одатий сўров юборилади.
/// Зич ҳалқада (биринчи бўлак саҳифани тўлдирса) олдиндан сўров умуман бўлмайди; ортиқча ўқиш — энг кўпи
/// `lookahead × prefetchLimit` ҳужжат (фақат фойдаланувчи кейинги саҳифани очмаса).
class RingPager<T> {
  RingPager({
    required this.plan,
    required this.fetch,
    Future<List<String>> Function(String regionId)? districtsOf,
    this.chunkSize = 30,
    this.lookahead = 5,
    this.prefetchLimit = 10,
  }) : districtsOf = districtsOf ?? GeoDistrictsCache.districtIdsOf;

  final List<RingStepSpec> plan;
  final RingFetcher<T> fetch;
  final Future<List<String>> Function(String regionId) districtsOf;
  final int chunkSize;

  /// Сийрак ҳалқадан кейин олдиндан сўраладиган бўлаклар сони (0 — ўчиқ).
  final int lookahead;

  /// Олдиндан сўровнинг энг катта [RingFetcher] `limit`и.
  final int prefetchLimit;

  int _step = 0;
  List<List<String>>? _chunks;
  int _chunk = 0;
  Object? _cursor;
  Future<void> _queue = Future.value();

  /// Қадам бўлаклари (вилоят туманлари бир марта аниқланади — асосий оқим ва олдиндан сўров учун умумий).
  final Map<int, Future<List<List<String>>>> _stepChunks = {};

  /// Олдиндан юборилган биринчи саҳифалар: калит — (қадам, бўлак).
  final Map<(int, int), _RingPrefetch<T>> _prefetched = {};

  /// Олдиндан сўровларни рўйхатга олиш (асосий оқим навбатдаги бўлакни текширишдан олдин кутади).
  Future<void>? _planning;

  Future<List<List<String>>> _chunksFor(int step) {
    final memo = _stepChunks[step];
    if (memo != null) return memo;
    final spec = plan[step];
    Future<List<List<String>>> resolve() async => chunksOf(
          spec.resolve(spec.needsRegionDistricts ? await districtsOf(spec.regionId) : const []),
          chunkSize,
        );
    final fut = resolve();
    _stepChunks[step] = fut;
    // Хато — эслаб қолинмайди (кейинги чақириқ қайта уринади); хато шу ерда «ушланади», кутганга эса етиб боради.
    fut.then((_) {}, onError: (Object _) {
      if (identical(_stepChunks[step], fut)) _stepChunks.remove(step);
    });
    return fut;
  }

  /// Жорий жойдан бошлаб [lookahead] та бўлакнинг биринчи саҳифасини (ҳали юборилмаганларини) параллел сўрайди.
  Future<void> _prefetchAhead(int limit) async {
    try {
      var s = _step;
      var c = _chunk;
      var n = 0;
      while (n < lookahead && s < plan.length) {
        final chunks = await _chunksFor(s);
        if (c >= chunks.length) {
          s++;
          c = 0;
          continue;
        }
        final key = (s, c);
        if (!_prefetched.containsKey(key)) {
          final ids = chunks[c];
          _prefetched[key] = _RingPrefetch<T>(
            limit,
            Future.sync(() => fetch(ids, null, limit)).then<RingFetchResult<T>?>((r) => r, onError: (Object e) {
              debugPrint('[RingPager] RING_PREFETCH_FAILED step=$s: $e');
              return null;
            }),
          );
        }
        n++;
        c++;
      }
    } catch (e) {
      // Олдиндан сўров — фақат тезлик учун: хато асосий оқимни тўхтатмайди (у одатий сўров юборади).
      debugPrint('[RingPager] RING_PREFETCH_PLAN_FAILED: $e');
    }
  }

  bool get hasMore => _step < plan.length;

  /// Жорий ҳалқа (тугаган бўлса — `null`).
  int? get currentRing => hasMore ? plan[_step].ring : null;

  /// [firstNonEmpty] (эга 2026-11-19, тезлик): биринчи бўш бўлмаган сўровдан кейиноқ қайтади ([pageSize]
  /// тўлишини кутмайди) — экран биринчи ҳалқа натижасини дарҳол чизади. Ҳолат (қадам/бўлак/курсор) аввалгидек
  /// сақланади: кейинги [next] шу жойдан давом этади — тартиб ва такрорсизлик ўзгармайди.
  Future<List<RingItem<T>>> next(int pageSize, {bool firstNonEmpty = false}) {
    final run = _queue.then((_) => _next(pageSize, firstNonEmpty));
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<List<RingItem<T>>> _next(int pageSize, bool firstNonEmpty) async {
    final out = <RingItem<T>>[];
    bool keepGoing() => out.length < pageSize && hasMore && !(firstNonEmpty && out.isNotEmpty);
    while (keepGoing()) {
      final spec = plan[_step];
      final chunks = _chunks ??= await _chunksFor(_step);
      if (_chunk >= chunks.length) {
        _step++;
        _chunks = null;
        _chunk = 0;
        _cursor = null;
        continue;
      }
      final want = pageSize - out.length;
      RingFetchResult<T>? res;
      // Жавоб қайси чегара билан олинган бўлса, бўлак тугаганини шу чегара бўйича аниқлаймиз.
      var asked = want;
      if (_cursor == null) {
        final planning = _planning;
        if (planning != null) await planning;
        final pre = _prefetched.remove((_step, _chunk));
        final r = pre == null ? null : await pre.result;
        if (pre != null && r != null) {
          if (pre.limit <= want) {
            // `fetch(.., pre.limit)` билан бир хил: тўлиқ бўлмаса — курсордан давом этилади.
            res = r;
            asked = pre.limit;
          } else if (r.rawCount < want) {
            // Бўлак бутунлай маълум ва саҳифага сиғади — `fetch(.., want)` ҳам айнан шуни қайтарарди.
            res = r;
          }
        }
      }
      res ??= await fetch(chunks[_chunk], _cursor, want);
      out.addAll(res.items.map((i) => RingItem<T>(i, spec.ring)));
      if (res.rawCount < asked) {
        _chunk++;
        _cursor = null;
        // Охирги бўлак тугади — ҳалқани дарҳол ёпамиз ([currentRing]/[hasMore] аниқ бўлсин; ҳалқа ичидаги
        // кейинги чақириқда қилинадиган ўтишнинг ўзи, фақат олдинроқ).
        if (_chunk >= chunks.length) {
          _step++;
          _chunks = null;
          _chunk = 0;
        }
        // Сийрак: шу чақириқда яна бўлак керак — кейингиларини параллел сўраймиз.
        if (lookahead > 0 && keepGoing()) {
          final left = pageSize - out.length;
          _planning = _prefetchAhead(left < prefetchLimit ? left : prefetchLimit);
        }
      } else {
        _cursor = res.cursor;
      }
    }
    return out;
  }
}

/// Юпқа Firestore адаптери. [districtField] — коллекцияга қараб
/// (`tv_shop_items`/`wholesale_products`/`realty_listings` — `districtId`);
/// [orderField] — `createdAt` (Улгуржи — `publishedAt`).
RingFetcher<QueryDocumentSnapshot<Map<String, dynamic>>> firestoreRingFetcher({
  required CollectionReference<Map<String, dynamic>> collection,
  String districtField = 'districtId',
  String orderField = 'createdAt',
  String statusValue = 'active',
  Map<String, Object> equals = const {},
}) {
  return (districtIds, startAfter, limit) async {
    Query<Map<String, dynamic>> q = collection.where('status', isEqualTo: statusValue);
    equals.forEach((field, value) => q = q.where(field, isEqualTo: value));
    q = q.where(districtField, whereIn: districtIds).orderBy(orderField, descending: true);
    if (startAfter is DocumentSnapshot) q = q.startAfterDocument(startAfter);
    final snap = await q.limit(limit).get();
    final docs = snap.docs;
    return RingFetchResult(docs, docs.isEmpty ? startAfter : docs.last);
  };
}
