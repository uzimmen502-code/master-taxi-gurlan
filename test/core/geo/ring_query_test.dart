import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/geo/module_geo_policy.dart';
import 'package:ava_gurlan/core/geo/region_centers.dart';
import 'package:ava_gurlan/core/geo/ring_query.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('regionRingOrder', () {
    test('14 вилоят, такрорсиз', () {
      final o = regionRingOrder('xorazm');
      expect(o.length, 14);
      expect(o.toSet().length, 14);
      expect(o.toSet(), kRegionCenters.keys.toSet());
    });

    test('Хоразм: xorazm биринчи, кейин Қорақалпоғистон', () {
      final o = regionRingOrder('xorazm');
      expect(o.take(2), ['xorazm', 'qoraqalpogiston']);
      // Водий — энг узоқда.
      expect(o.indexOf('andijon'), greaterThan(o.indexOf('buxoro')));
    });

    test('Тошкент шаҳри: вилоят дарҳол кейин', () {
      final o = regionRingOrder('toshkent_shahri');
      expect(o.take(2), ['toshkent_shahri', 'toshkent_viloyati']);
      expect(o.last, 'qoraqalpogiston');
    });

    test('номаълум вилоят — барқарор алифбо', () {
      final sorted = kRegionCenters.keys.toList()..sort();
      expect(regionRingOrder(''), sorted);
      expect(regionRingOrder('  '), sorted);
      expect(regionRingOrder('mars'), ['mars', ...sorted]);
    });

    test('haversine: Урганч–Нукус ≈ 130 км', () {
      final km = haversineKm(kRegionCenters['xorazm']!, kRegionCenters['qoraqalpogiston']!);
      expect(km, inInclusiveRange(110, 150));
      expect(haversineKm((41.0, 60.0), (41.0, 60.0)), 0);
    });
  });

  group('buildRingPlan / buildRingSteps', () {
    final byRegion = {
      'xorazm': ['gurlan', 'urganch', 'xiva'],
      'qoraqalpogiston': ['nukus', 'beruniy'],
      'buxoro': ['buxoro_sh'],
    };

    test('туман → вилоят қолгани → бошқа вилоятлар масофа бўйича', () {
      final plan = buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm');
      expect(plan.first, const RingStepSpec(ring: 0, regionId: 'xorazm', onlyDistrictId: 'gurlan'));
      expect(plan[1], const RingStepSpec(ring: 1, regionId: 'xorazm', excludeDistrictId: 'gurlan'));
      expect(plan[2].regionId, 'qoraqalpogiston');
      expect(plan[2].ring, 2);
      expect(plan.length, 1 + 14);

      final steps = buildRingSteps(plan, byRegion);
      expect(steps[0].ring, 0);
      expect(steps[0].districtIds, ['gurlan']);
      expect(steps[1].districtIds, ['urganch', 'xiva']);
      expect(steps[2].districtIds, ['nukus', 'beruniy']);
      // Туманлари маълум бўлмаган вилоятлар — бўш қадам ташланади.
      expect(steps.map((s) => s.ring).toList(), [0, 1, 2, plan.firstWhere((s) => s.regionId == 'buxoro').ring]);
    });

    test('туман номаълум — ring 0 йўқ, вилоят бутун', () {
      final plan = buildRingPlan(userDistrictId: '', userRegionId: 'xorazm');
      expect(plan.first.ring, 1);
      expect(buildRingSteps(plan, byRegion).first.districtIds, ['gurlan', 'urganch', 'xiva']);
    });

    test('ҳеч нарса номаълум — 14 вилоят алифбода, ring 2 дан', () {
      final plan = buildRingPlan(userDistrictId: '', userRegionId: '');
      expect(plan.length, 14);
      expect(plan.first.ring, 2);
      expect(plan.first.regionId, 'andijon');
    });

    test('аниқ танлов — битта ҳалқа', () {
      const a = GeoArea(regionId: 'xorazm', districtId: 'gurlan');
      expect(ringPlanFor(const GeoScope(level: GeoLevel.district, area: a)),
          [const RingStepSpec(ring: 0, regionId: 'xorazm', onlyDistrictId: 'gurlan')]);
      expect(ringPlanFor(const GeoScope(level: GeoLevel.region, area: a)),
          [const RingStepSpec(ring: 0, regionId: 'xorazm')]);
      expect(ringPlanFor(const GeoScope(level: GeoLevel.nation, area: a)).length, 15);
      expect(explicitRingPlan(districtId: '', regionId: ''), isEmpty);
    });
  });

  group('RingPager', () {
    // Сохта манба: туман → ҳужжатлар (янгиси биринчи). Курсор — индекс.
    final data = {
      'gurlan': ['g1', 'g2', 'g3'],
      'urganch': ['u1'],
      'xiva': <String>[],
      'nukus': ['n1', 'n2'],
    };
    final regions = {
      'xorazm': ['gurlan', 'urganch', 'xiva'],
      'qoraqalpogiston': ['nukus'],
    };

    late List<List<String>> calls;
    late int regionLoads;

    RingPager<String> pager(List<RingStepSpec> plan, {int chunk = 30}) => RingPager<String>(
          plan: plan,
          chunkSize: chunk,
          districtsOf: (r) async {
            regionLoads++;
            return regions[r] ?? const [];
          },
          fetch: (ids, after, limit) async {
            calls.add(ids);
            final all = [for (final d in ids) ...data[d] ?? const <String>[]];
            final start = after == null ? 0 : (after as int) + 1;
            final page = all.skip(start).take(limit).toList();
            return RingFetchResult(page, page.isEmpty ? after : start + page.length - 1);
          },
        );

    setUp(() {
      calls = [];
      regionLoads = 0;
    });

    test('ҳалқама-ҳалқа, ҳалқа рақами билан; тугагач hasMore=false', () async {
      final p = pager(buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm'));
      final first = await p.next(2);
      expect(first.map((e) => e.item), ['g1', 'g2']);
      expect(first.every((e) => e.ring == 0), isTrue);
      expect(regionLoads, 0, reason: 'ring 0 вилоят юкламайди');

      final second = await p.next(3);
      expect(second.map((e) => e.item), ['g3', 'u1', 'n1']);
      expect(second.map((e) => e.ring), [0, 1, 2]);
      expect(calls[2], ['urganch', 'xiva'], reason: 'ring 1 — gurlan чиқарилган');

      final rest = await p.next(50);
      expect(rest.map((e) => e.item), ['n2']);
      expect(p.hasMore, isFalse);
      expect(await p.next(5), isEmpty);
    });

    test('30 дан кўп туман — бўлакларга', () async {
      final p = pager([const RingStepSpec(ring: 0, regionId: 'xorazm')], chunk: 2);
      final items = await p.next(10);
      expect(items.map((e) => e.item), ['g1', 'g2', 'g3', 'u1']);
      expect(calls.first, ['gurlan', 'urganch']);
      expect(calls.last, ['xiva']);
    });

    test('сўров хатоси — ҳолат ўзгармайди, қайта чақириш давом этади', () async {
      var fail = true;
      final p = RingPager<String>(
        plan: const [RingStepSpec(ring: 0, regionId: 'xorazm', onlyDistrictId: 'gurlan')],
        districtsOf: (_) async => const [],
        fetch: (ids, after, limit) async {
          if (fail) throw StateError('offline');
          return RingFetchResult(data['gurlan']!.take(limit).toList(), null);
        },
      );
      await expectLater(p.next(2), throwsStateError);
      fail = false;
      expect((await p.next(2)).map((e) => e.item), ['g1', 'g2']);
    });

    test('параллел next — навбатда, такрорсиз', () async {
      final p = pager(buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm'));
      final r = await Future.wait([p.next(2), p.next(2)]);
      expect(r[0].map((e) => e.item), ['g1', 'g2']);
      expect(r[1].map((e) => e.item), ['g3', 'u1']);
    });

    // Эга 2026-11-19 (тезлик): биринчи саҳифа биринчи бўш бўлмаган сўровдан кейиноқ.
    test('firstNonEmpty: биринчи бўш бўлмаган ҳалқадан кейин қайтади; давоми тартибда, такрорсиз', () async {
      final p = pager(buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm'));
      final first = await p.next(8, firstNonEmpty: true);
      expect(first.map((e) => e.item), ['g1', 'g2', 'g3'], reason: 'ring 0 тўлиқ, ring 1 кутилмайди');
      expect(calls.length, 1);
      expect(regionLoads, 0);
      final rest = await p.next(50);
      expect(rest.map((e) => e.item), ['u1', 'n1', 'n2']);
      expect(rest.map((e) => e.ring), [1, 2, 2]);
      final all = [...first, ...rest].map((e) => e.item).toList();
      expect(all.toSet().length, all.length, reason: 'такрорсиз');
    });

    test('firstNonEmpty: бўш ҳалқалар ўтказиб юборилади (ring 0 бўш → ring 1)', () async {
      final p = pager(buildRingPlan(userDistrictId: 'xiva', userRegionId: 'xorazm'));
      final first = await p.next(8, firstNonEmpty: true);
      expect(first.map((e) => e.item), ['g1', 'g2', 'g3', 'u1']);
      expect(first.every((e) => e.ring == 1), isTrue);
      expect(calls.first, ['xiva']);
    });

    test('firstNonEmpty: pageSize дан кўп бўлса — pageSize билан чекланади (чегара)', () async {
      final p = pager(buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm'));
      final first = await p.next(2, firstNonEmpty: true);
      expect(first.map((e) => e.item), ['g1', 'g2']);
      expect((await p.next(2, firstNonEmpty: true)).map((e) => e.item), ['g3']);
      expect(p.currentRing, 1);
    });

    test('firstNonEmpty: ҳаммаси бўш — бўш рўйхат, hasMore=false', () async {
      final p = pager(const [RingStepSpec(ring: 0, regionId: 'xorazm', onlyDistrictId: 'xiva')]);
      expect(await p.next(8, firstNonEmpty: true), isEmpty);
      expect(p.hasMore, isFalse);
    });
  });

  // Аудит M2/M3 (2026-12-07): сийрак ҳалқаларда кейинги бўлаклар параллел сўралади — натижа ўзгармайди.
  group('RingPager: сийрак ҳалқаларда олдиндан сўров', () {
    // 6 вилоят: кўпи бўш (Хитой/Мол каби), биттаси зич.
    final regions = {
      'r0': ['d0', 'd1'],
      'r1': ['d2'],
      'r2': ['d3'],
      'r3': ['d4'],
      'r4': ['d5'],
      'r5': ['d6', 'd7'],
    };
    final data = <String, List<String>>{
      'd0': ['a1'],
      'd1': <String>[],
      'd2': <String>[],
      'd3': ['c1', 'c2'],
      'd4': <String>[],
      'd5': [for (var i = 0; i < 25; i++) 'e$i'],
      'd6': ['f1'],
      'd7': <String>[],
    };
    final plan = [
      const RingStepSpec(ring: 0, regionId: 'r0', onlyDistrictId: 'd0'),
      const RingStepSpec(ring: 1, regionId: 'r0', excludeDistrictId: 'd0'),
      for (var i = 1; i < 6; i++) RingStepSpec(ring: i + 1, regionId: 'r$i', excludeDistrictId: 'd0'),
    ];

    RingPager<String> make({
      int lookahead = 5,
      List<List<String>>? calls,
      List<int>? limits,
      Duration delay = Duration.zero,
      bool Function(List<String> ids)? failWhen,
      void Function(int inFlight)? onInFlight,
    }) {
      var inFlight = 0;
      return RingPager<String>(
        plan: plan,
        lookahead: lookahead,
        districtsOf: (r) async => regions[r] ?? const [],
        fetch: (ids, after, limit) async {
          calls?.add(ids);
          limits?.add(limit);
          inFlight++;
          onInFlight?.call(inFlight);
          try {
            if (delay > Duration.zero) await Future<void>.delayed(delay);
            if (failWhen?.call(ids) ?? false) throw StateError('offline');
            final all = [for (final d in ids) ...data[d] ?? const <String>[]];
            final start = after == null ? 0 : (after as int) + 1;
            final page = all.skip(start).take(limit).toList();
            return RingFetchResult(page, page.isEmpty ? after : start + page.length - 1);
          } finally {
            inFlight--;
          }
        },
      );
    }

    Future<List<String>> drain(RingPager<String> p, List<int> sizes, {bool firstNonEmpty = false}) async {
      final out = <String>[];
      for (final s in sizes) {
        out.addAll((await p.next(s, firstNonEmpty: firstNonEmpty && out.isEmpty)).map((e) => '${e.item}@${e.ring}'));
      }
      while (p.hasMore) {
        out.addAll((await p.next(7)).map((e) => '${e.item}@${e.ring}'));
      }
      return out;
    }

    test('натижа ва тартиб олдиндан сўровсиз пейжер билан бир хил (турли саҳифа ўлчамлари)', () async {
      for (final sizes in [
        [8],
        [1, 1, 1],
        [3, 20],
        [30],
        [2, 5, 9],
      ]) {
        for (final fne in [false, true]) {
          final base = await drain(make(lookahead: 0), sizes, firstNonEmpty: fne);
          final fast = await drain(make(), sizes, firstNonEmpty: fne);
          expect(fast, base, reason: 'sizes=$sizes firstNonEmpty=$fne');
          expect(fast.toSet().length, fast.length, reason: 'такрорсиз');
        }
      }
    });

    test('сийрак ҳалқалар — кейинги бўлаклар параллел сўралади (кетма-кет эмас)', () async {
      var maxInFlight = 0;
      final p = make(delay: const Duration(milliseconds: 5), onInFlight: (n) => maxInFlight = n > maxInFlight ? n : maxInFlight);
      final first = await p.next(30);
      expect(first.map((e) => e.item).take(4), ['a1', 'c1', 'c2', 'e0']);
      expect(maxInFlight, greaterThan(1), reason: 'бўш ҳалқалар бир вақтда сўралди');
    });

    test('зич биринчи бўлак — олдиндан сўров йўқ (ортиқча ўқиш йўқ)', () async {
      final calls = <List<String>>[];
      final p = RingPager<String>(
        plan: plan,
        districtsOf: (r) async => regions[r] ?? const [],
        fetch: (ids, after, limit) async {
          calls.add(ids);
          return RingFetchResult([for (var i = 0; i < limit; i++) 'x$i'], limit - 1);
        },
      );
      final page = await p.next(10);
      expect(page.length, 10);
      expect(calls.length, 1);
    });

    test('чегара: олдиндан олинган жавоб саҳифадан катта бўлса — ташланади, одатий сўров юборилади', () async {
      final calls = <List<String>>[];
      final limits = <int>[];
      final p = make(calls: calls, limits: limits);
      // a1 (ring0) → бўш ring1 → олдиндан сўровлар limit=9; c1,c2 дан кейин want 7, e* бўлагининг limit 9 даги
      // жавоби 9 та (тўлиқ эмас) — ташланиб, limit 7 билан қайта сўралади (саҳифа 10 тадан ошмайди).
      final page = await p.next(10);
      expect(page.map((e) => e.item), ['a1', 'c1', 'c2', 'e0', 'e1', 'e2', 'e3', 'e4', 'e5', 'e6']);
      final d5 = [for (var i = 0; i < calls.length; i++) if (calls[i].contains('d5')) limits[i]];
      expect(d5, [9, 7], reason: 'олдиндан (9) ташланди, одатий сўров ҳақиқий want (7) билан');
      final rest = await p.next(50);
      expect(rest.first.item, 'e7', reason: 'курсор одатий сўровдан — такрор/тушиб қолиш йўқ');
    });

    test('олдиндан сўров хатоси — одатий сўровга қайтади, натижа тўғри', () async {
      var d3Calls = 0;
      final p = make(failWhen: (ids) => ids.contains('d3') && ++d3Calls == 1);
      final page = await p.next(4);
      expect(page.map((e) => e.item), ['a1', 'c1', 'c2', 'e0']);
      expect(d3Calls, 2, reason: 'олдиндан сўров хато → одатий сўров');
    });
  });

  group('ringOfItem / mergeRingSeed (кешдан дарҳол чизиш)', () {
    final plan = buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm');

    test('туман → 0; вилоятнинг бошқа тумани → 1; бошқа вилоят → масофа ҳалқаси; туман ID йўқ → null', () {
      expect(ringOfItem(plan, districtId: 'gurlan', regionId: 'xorazm'), 0);
      expect(ringOfItem(plan, districtId: 'gurlan', regionId: ''), 0);
      expect(ringOfItem(plan, districtId: 'xiva', regionId: 'xorazm'), 1);
      expect(ringOfItem(plan, districtId: 'nukus', regionId: 'qoraqalpogiston'), 2);
      expect(ringOfItem(plan, districtId: 'xiva', regionId: ''), isNull, reason: 'вилояти ёзилмаган — фақат туман');
      expect(ringOfItem(plan, districtId: '', regionId: 'xorazm'), isNull);
    });

    test('аниқ танлов: ҳудуддан ташқари → null', () {
      final d = explicitRingPlan(districtId: 'gurlan', regionId: 'xorazm');
      expect(ringOfItem(d, districtId: 'gurlan', regionId: 'xorazm'), 0);
      expect(ringOfItem(d, districtId: 'xiva', regionId: 'xorazm'), isNull);
      final r = explicitRingPlan(districtId: '', regionId: 'xorazm');
      expect(ringOfItem(r, districtId: 'xiva', regionId: 'xorazm'), 0);
      expect(ringOfItem(r, districtId: 'nukus', regionId: 'qoraqalpogiston'), isNull);
    });

    test('mergeRingSeed: тугаган ҳалқа кеши ташланади, такрорсиз, сервердан кейин', () {
      const loaded = [RingItem('a', 0), RingItem('b', 1)];
      const seed = [RingItem('a', 0), RingItem('z', 0), RingItem('b', 1), RingItem('c', 1), RingItem('d', 2)];
      expect(mergeRingSeed(loaded, seed, currentRing: 1, idOf: (s) => s).map((r) => r.item), ['a', 'b', 'c', 'd']);
      expect(mergeRingSeed(const <RingItem<String>>[], seed, currentRing: 0, idOf: (s) => s).map((r) => r.item),
          ['a', 'z', 'b', 'c', 'd']);
      expect(mergeRingSeed(loaded, seed, currentRing: null, idOf: (s) => s).map((r) => r.item), ['a', 'b'],
          reason: 'пейжер тугади — фақат сервер');
      expect(mergeRingSeed(loaded, const <RingItem<String>>[], currentRing: 0, idOf: (s) => s), same(loaded));
    });
  });

  group('GeoMode.rings сиёсати', () {
    const ids = [
      'livestock_market',
      'auto_market',
      'meat_market',
      'farm_market',
      'electronics_market',
      'appliances_market',
      'wholesale_market',
      'china_market',
      'realty',
    ];

    test('9 модул — rings', () {
      for (final id in ids) {
        expect(geoPolicyFor(id).mode, GeoMode.rings, reason: id);
      }
    });

    test('Аралаш бозор ва бошқалар ўзгармаган', () {
      expect(geoPolicyFor('cheap_products_home').mode, GeoMode.tiered);
      expect(geoPolicyFor('tv_market').mode, GeoMode.tiered);
      expect(geoPolicyFor('jobs').mode, GeoMode.tiered);
    });

    test('7-босқич (эга 2026-11-15): Улгуржи/Хитой/Уй-жой — сукут Республика ҳалқалари, вилоят/туман танлови, сақланмайди', () {
      for (final id in ['wholesale_market', 'china_market', 'realty']) {
        final p = geoPolicyFor(id);
        expect(p.levels, [GeoLevel.nation, GeoLevel.region, GeoLevel.district], reason: id);
        expect(p.defaultLevel, GeoLevel.nation, reason: id);
        expect(p.persistSelection, isFalse, reason: id);
      }
      expect(geoPolicyFor('realty').usesLocation, isTrue);
    });

    test('янги бозорлар: сукут Республика (ҳалқалар), танлов сақланмайди', () {
      for (final id in ids.take(4)) {
        final p = geoPolicyFor(id);
        expect(p.defaultLevel, GeoLevel.nation, reason: id);
        expect(p.persistSelection, isFalse, reason: id);
      }
    });
  });
}
