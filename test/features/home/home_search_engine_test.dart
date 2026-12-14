// Тезлик аудити 2026-12-14 P0 «Бош экран қидируви» (эга 2026-12-15, 2-тўлқин): ҳовузлар кешда, сўровда тармоқ
// йўқ, калитлар бир марта, Супермаркет гуруҳлари қўшилади (Супермаркет қидирувидаги ўша қоида билан).
//   flutter test test/features/home/home_search_engine_test.dart
import 'package:ava_gurlan/core/utils/catalog_search.dart';
import 'package:ava_gurlan/core/utils/global_search.dart';
import 'package:ava_gurlan/features/home/controllers/home_search_engine.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_search.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/utils/tv_clip_search.dart';
import 'package:ava_gurlan/models/search_index_entry.dart';
import 'package:ava_gurlan/repositories/search_index_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../supermarket/sm_fixture.dart';

SearchIndexEntry entry(String id, String title,
        {String type = SearchIndexEntry.typeMarketAd,
        String module = 'cheap_products_home',
        List<String> tokens = const [],
        bool active = true,
        DateTime? updatedAt}) =>
    SearchIndexEntry(
      id: id,
      type: type,
      moduleId: module,
      title: title,
      subtitle: 'Онлайн бозор',
      keywords: const ['бозор', 'bozor'],
      searchTokens: tokens,
      active: active,
      updatedAt: updatedAt,
    );

TvClip clip(String id, String title, {String district = 'gurlan', int day = 1}) => TvClip(
      id: id,
      videoUrl: '',
      posterUrl: '',
      title: title,
      price: 0,
      districtId: district,
      districtLabel: 'Гурлан',
      ownerPhone: '',
      ownerName: '',
      category: 'product',
      createdAt: DateTime(2026, 12, day),
    );

/// Ўқишлар ҳисобчиси (Firestore ўрнига).
class Reads {
  int pool = 0, token = 0, changed = 0, clipPool = 0, clipRemote = 0, sm = 0;
  int get total => pool + token + changed + clipPool + clipRemote + sm;
}

void main() {
  late Reads reads;
  late List<SearchIndexEntry> indexPool;
  late List<TvClip> clipPool;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SearchIndexRepository.resetCacheForTest();
    reads = Reads();
    indexPool = [
      entry('a', 'Гуруч Лазер', updatedAt: DateTime(2026, 12, 10)),
      entry('b', 'guruch devzira', updatedAt: DateTime(2026, 12, 11)),
      entry('c', 'Нонвой керак', type: SearchIndexEntry.typeJob, module: 'jobs'),
      entry('d', 'Сут 1 литр'),
    ];
    clipPool = [
      clip('v1', 'Гуруч сотамиз', day: 3),
      clip('v2', 'Devzira guruch', day: 5),
      clip('v3', 'Пиёз', day: 7),
    ];
  });

  SearchIndexRepository repo({List<SearchIndexEntry> changed = const []}) => SearchIndexRepository(
        loadActive: () async {
          reads.pool += indexPool.length;
          return indexPool;
        },
        loadByToken: (t) async {
          reads.token++;
          return [entry('far_$t', 'Гуруч узоқдаги')];
        },
        loadChanged: (since) async {
          reads.changed++;
          return changed;
        },
      );

  HomeSearchEngine engine({
    SearchIndexRepository? index,
    bool clipComplete = true,
    Future<HomeSmCatalog?> Function({required bool refresh})? sm,
    bool smOn = false,
    Future<List<CatalogSearchKeys>> Function(List<CatalogSearchInput>)? bg,
  }) =>
      HomeSearchEngine(
        index: index ?? repo(),
        loadClipPool: (d) async {
          reads.clipPool += clipPool.length;
          return (clips: clipPool, complete: clipComplete);
        },
        searchClipsRemote: (q, d) async {
          reads.clipRemote++;
          return const [];
        },
        loadSupermarket: sm ?? ({required bool refresh}) async => null,
        supermarketEnabled: () => smOn,
        prepareInBackground: bg,
      );

  group('ҳовуз кеши — сўровда тармоқ йўқ', () {
    test('иккинчи (ва кейинги) сўров — 0 қўшимча ўқиш; натижа аввалги алгоритм билан бир хил', () async {
      final e = engine();
      final r1 = await e.search('guruch', districtId: 'gurlan');
      final afterFirst = reads.total;
      expect(afterFirst, indexPool.length + clipPool.length, reason: 'фақат ҳовузлар (бир марта)');
      expect(reads.token, 0, reason: 'ҳовуз тўлиқ — токен сўрови йўқ');

      for (final q in ['gu', 'gur', 'guru', 'гуруч', 'guruch', 'нон']) {
        await e.search(q, districtId: 'gurlan');
      }
      expect(reads.total, afterFirst, reason: 'кейинги сўровлар — 0 ўқиш');

      // Натижа — аввалги GlobalSearch.rank ва TvClipSearch тартиби.
      expect(r1.entries.map((x) => x.id), GlobalSearch.rank(indexPool, 'guruch', limit: 30).map((x) => x.id));
      final old = clipPool.where((c) => TvClipSearch.matches(c, 'guruch')).toList()
        ..sort((a, b) {
          final s = TvClipSearch.score(b, 'guruch').compareTo(TvClipSearch.score(a, 'guruch'));
          return s != 0 ? s : b.createdAt!.compareTo(a.createdAt!);
        });
      expect(r1.clips.map((c) => c.id), old.map((c) => c.id));
      expect(r1.clips.map((c) => c.id), ['v1', 'v2']);
    });

    test('бош экран қайта қурилса (янги нусха эмас — ягона engine) — ҳовуз қайта ўқилмайди', () async {
      final e = engine();
      HomeSearchEngine.resetForTest(e);
      await HomeSearchEngine.instance.search('гуруч', districtId: 'gurlan');
      final n = reads.total;
      await HomeSearchEngine.instance.search('гуруч лазер', districtId: 'gurlan');
      expect(reads.total, n);
      HomeSearchEngine.resetForTest();
    });

    test('ҳовуз чегарага етган (≥ cacheLimit) — токен сўрови аввалгидек, лекин ҳар токен БИР марта', () async {
      indexPool = [
        for (var i = 0; i < SearchIndexRepository.cacheLimit; i++) entry('p$i', 'Пиёз $i'),
      ];
      final e = engine();
      final r = await e.search('гуруч', districtId: 'gurlan');
      expect(reads.token, 1);
      expect(r.entries.map((x) => x.id), contains('far_гуруч'), reason: 'ҳовуздан ташқаридаги ёзув топилади');
      await e.search('гуруч', districtId: 'gurlan');
      await e.search('гуруч лазер', districtId: 'gurlan'); // биринчи токен ўша
      expect(reads.token, 1, reason: 'токен кешда');
    });

    test('клип ҳовузи чегарага етган туман — аввалги йўл (токен сўровлари), сўров бўйича кешланади', () async {
      final e = engine(clipComplete: false);
      await e.search('guruch', districtId: 'gurlan');
      await e.search('guruch', districtId: 'gurlan');
      expect(reads.clipRemote, 1);
    });

    test('калитлар кўп бўлса — фон isolate орқали (бир марта), ўзгармаган ёзувлар қайта ҳисобланмайди', () async {
      indexPool = [for (var i = 0; i < 400; i++) entry('p$i', 'Гуруч $i')];
      var bgCalls = 0, bgDocs = 0;
      final e = engine(bg: (inputs) async {
        bgCalls++;
        bgDocs += inputs.length;
        return catalogSearchPrepareAll(inputs);
      });
      await e.search('гуруч', districtId: 'gurlan');
      await e.search('guruch', districtId: 'gurlan');
      expect(bgCalls, 1);
      expect(bgDocs, 400);
    });
  });

  group('янги/ўзгарган ёзувлар — фақат «ўзгарганлар» (майдонга тегинилганда)', () {
    test('янги фаол ёзув қўшилади, фаол бўлмагани олиб ташланади; 45 с ичида қайта сўралмайди', () async {
      final r = repo(changed: [
        entry('new', 'Гуруч янги', updatedAt: DateTime(2026, 12, 12)),
        entry('a', 'Гуруч Лазер', active: false, updatedAt: DateTime(2026, 12, 12)),
      ]);
      final e = engine(index: r);
      e.warm(districtId: 'gurlan'); // биринчи тегиниш — тўлиқ ҳовуз
      await pumpEventQueue();
      expect(reads.pool, indexPool.length);
      // Кейинги тегиниш — «ўзгарганлар» (45 с тўсиғи биринчи юклашдан): синов учун вақтни ўтказиб юборамиз.
      final merged = await r.refreshChanged(now: DateTime.now().add(const Duration(seconds: 50)));
      expect(reads.changed, 1);
      expect(merged.map((x) => x.id), containsAll(['b', 'c', 'd', 'new']));
      expect(merged.map((x) => x.id), isNot(contains('a')));
      final res = await e.search('гуруч', districtId: 'gurlan');
      expect(res.entries.map((x) => x.id), contains('new'));
      expect(res.entries.map((x) => x.id), isNot(contains('a')));
      await r.refreshChanged(now: DateTime.now().add(const Duration(seconds: 60)));
      expect(reads.changed, 1, reason: '45 с тўсиғи');
      expect(reads.pool, indexPool.length, reason: 'тўлиқ ҳовуз қайта ўқилмади');
    });
  });

  group('Супермаркет', () {
    late SupermarketController controller;

    setUp(() {
      SupermarketController.warmImages = false;
      SmCatalogCache.resetForTest();
      SupermarketAccessCache.resetForTest(smAccessFixture);
      controller = SupermarketController(api: FakeSupermarketApi());
    });

    HomeSearchEngine smEngine({FakeSupermarketApi? api}) => HomeSearchEngine(
          index: repo(),
          loadClipPool: (d) async => (clips: const <TvClip>[], complete: true),
          supermarketController: () => api == null ? controller : SupermarketController(api: api),
          supermarketEnabled: () => true,
        );

    test('гуруҳлар натижада — Супермаркет қидируви (smSearchGroups) билан айнан бир хил; тармоқсиз', () async {
      final e = smEngine();
      e.warm(districtId: 'gurlan');
      await e.supermarketReady;
      for (final q in ['пиёз', 'piyoz', 'лук', 'Қизил', 'сут', 'картошка', 'гуруч', 'offer']) {
        final r = await e.search(q, districtId: 'gurlan');
        expect(r.supermarketPending, isFalse);
        final expected = smSearchGroups(controller.taxonomy, controller.offersByGroup, q).take(6).map((g) => g.id);
        expect(r.supermarket.map((h) => h.group.id), expected, reason: q);
      }
      final onion = (await e.search('piyoz', districtId: 'gurlan')).supermarket.single;
      expect(onion.group.id, 'onion');
      expect(onion.category?.id, 'vegetables');
      expect(onion.cheapest, smCheapestActivePrice(controller.offersByGroup['onion']!));
    });

    test('каталог ҳали юкланмаган — бошқа натижалар кутмайди (pending), тайёр бўлгач ҳисобланади', () async {
      final api = FakeSupermarketApi();
      final e = smEngine(api: api);
      final first = await e.search('piyoz', districtId: 'gurlan');
      expect(first.supermarketPending, isTrue);
      expect(first.supermarket, isEmpty);
      await e.supermarketReady;
      final second = await e.search('piyoz', districtId: 'gurlan');
      expect(second.supermarketPending, isFalse);
      expect(second.supermarket.map((h) => h.group.id), ['onion']);
      final loads = api.catalogLoads;
      for (final q in ['pi', 'piy', 'пиёз', 'сут']) {
        await e.search(q, districtId: 'gurlan');
      }
      expect(api.catalogLoads, loads, reason: 'сўровларда каталог қайта ўқилмайди');
    });

    test('модул ёпиқ — Супермаркет қидирилмайди ва юкланмайди', () async {
      var loads = 0;
      final e = HomeSearchEngine(
        index: repo(),
        loadClipPool: (d) async => (clips: const <TvClip>[], complete: true),
        loadSupermarket: ({required bool refresh}) async {
          loads++;
          return null;
        },
        supermarketEnabled: () => false,
      );
      e.warm(districtId: 'gurlan');
      final r = await e.search('piyoz', districtId: 'gurlan');
      expect(r.supermarket, isEmpty);
      expect(r.supermarketPending, isFalse);
      expect(loads, 0);
    });

    test('юклаш хатоси — ҳар сўровда қайта уринилмайди (45 с)', () async {
      var loads = 0;
      final e = HomeSearchEngine(
        index: repo(),
        loadClipPool: (d) async => (clips: const <TvClip>[], complete: true),
        loadSupermarket: ({required bool refresh}) async {
          loads++;
          throw StateError('offline');
        },
        supermarketEnabled: () => true,
      );
      await e.search('piyoz', districtId: 'gurlan');
      await e.supermarketReady;
      final r = await e.search('piyoz', districtId: 'gurlan');
      await e.search('piyoz лук', districtId: 'gurlan');
      expect(loads, 1);
      expect(r.supermarketPending, isFalse);
    });

    test('кўринадиган таклифи йўқ гуруҳ ва яширин таклиф номи — топилмайди (smSearchGroups каби)', () async {
      controller.setCatalogForTest(smTaxonomyFixture, [
        offer('h', price: 1000, status: 'hidden'),
        offer('m1', group: 'milk', price: 12000, variety: '', varietyNames: const {}, unit: 'pack', step: 1),
      ]);
      final e = HomeSearchEngine(
        index: repo(),
        loadClipPool: (d) async => (clips: const <TvClip>[], complete: true),
        loadSupermarket: ({required bool refresh}) async =>
            (taxonomy: controller.taxonomy, offersByGroup: controller.offersByGroup),
        supermarketEnabled: () => true,
      );
      e.warm(districtId: 'gurlan');
      await e.supermarketReady;
      expect((await e.search('пиёз', districtId: 'gurlan')).supermarket, isEmpty);
      expect((await e.search('сут', districtId: 'gurlan')).supermarket.map((h) => h.group.id), ['milk']);
      expect(smSearchGroups(controller.taxonomy, controller.offersByGroup, 'пиёз'), isEmpty);
    });
  });

  test('бир манба йиқилса — бошқалари барибир чиқади (аввалгидек)', () async {
    final e = HomeSearchEngine(
      index: SearchIndexRepository(loadActive: () async => throw StateError('offline')),
      loadClipPool: (d) async => (clips: clipPool, complete: true),
      supermarketEnabled: () => false,
    );
    final r = await e.search('guruch', districtId: 'gurlan');
    expect(r.entries, isEmpty);
    expect(r.clips.map((c) => c.id), ['v1', 'v2']);
  });
}
