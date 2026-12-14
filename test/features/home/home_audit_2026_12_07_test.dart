// Аудит 2026-12-07 (бош саҳифа + таблар): H1 қидирув ҳовузи кеши, H3/H6 манба текширувлари, H4 «Эълонлар»
// тингловчиси оқмаслиги, H7 каруселлар яширинда тўхташи, H8 «охирги буюртмалар» тартиби, профил қайта ўқиш чегараси.
import 'dart:async';
import 'dart:io';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/features/home/widgets/home_ad_carousel.dart';
import 'package:ava_gurlan/features/jobs/controllers/jobs_controller.dart';
import 'package:ava_gurlan/features/profile/controllers/profile_controller.dart';
import 'package:ava_gurlan/models/job_ad.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/models/search_index_entry.dart';
import 'package:ava_gurlan/repositories/jobs_repository.dart';
import 'package:ava_gurlan/repositories/orders_repository.dart';
import 'package:ava_gurlan/repositories/search_index_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _JobsRepo extends JobsRepository {
  final sources = <StreamController<List<JobAd>>>[];

  @override
  Stream<List<JobAd>> watchScoped(
    GeoScope scope, {
    List<String> types = const ['work', 'service', 'ad'],
    int limit = 500,
  }) {
    final c = StreamController<List<JobAd>>();
    sources.add(c);
    return c.stream;
  }
}

FirebaseException _fx(String code) => FirebaseException(plugin: 'cloud_firestore', code: code);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('H1 — search_index ҳовузи: илова бўйича битта кеш, бир вақтдаги сўровлар бирлашади', () {
    setUp(SearchIndexRepository.resetCacheForTest);

    test('иккинчи нусха (бош саҳифа қайта очилди) — қайта ўқимайди', () async {
      var loads = 0;
      Future<List<SearchIndexEntry>> load() async {
        loads++;
        return const [];
      }

      await SearchIndexRepository(loadActive: load).fetchActiveCached();
      await SearchIndexRepository(loadActive: load).fetchActiveCached();
      expect(loads, 1);
    });

    test('бир вақтдаги иккита чақирув (майдонга тегиниш + қидирув) — битта ўқиш', () async {
      var loads = 0;
      final gate = Completer<List<SearchIndexEntry>>();
      Future<List<SearchIndexEntry>> load() {
        loads++;
        return gate.future;
      }

      final repo = SearchIndexRepository(loadActive: load);
      final a = repo.fetchActiveCached();
      final b = repo.fetchActiveCached();
      gate.complete(const []);
      await Future.wait([a, b]);
      expect(loads, 1);
    });

    test('муддат ўтса (чегара: ttl = 0) — қайта ўқийди; хато кешга ёзилмайди', () async {
      var loads = 0;
      var fail = true;
      Future<List<SearchIndexEntry>> load() async {
        loads++;
        if (fail) throw StateError('offline');
        return const [];
      }

      final repo = SearchIndexRepository(loadActive: load);
      await expectLater(repo.fetchActiveCached(), throwsStateError);
      fail = false;
      await repo.fetchActiveCached();
      await repo.fetchActiveCached(ttl: Duration.zero);
      expect(loads, 3);
      expect(SearchIndexRepository.cacheTtl, const Duration(minutes: 30));
    });

    test('бош саҳифа очилишида олдиндан юкланмайди — фақат майдонга тегинилганда', () {
      final src = File('lib/features/home/widgets/home_global_search.dart').readAsStringSync();
      // 2026-12-15: тегинишда — HomeSearchEngine.warm (ҳовузлар ва калитлар); initState'да эмас.
      final init = src.substring(src.indexOf('void initState()'), src.indexOf('void _warmOnFocus()'));
      expect(init.contains('fetchActiveCached'), isFalse);
      expect(init.contains('.warm('), isFalse);
      expect(src.contains('_focus.addListener(_warmOnFocus)'), isTrue);
      final warm = src.substring(src.indexOf('void _warmOnFocus()'));
      expect(warm.substring(0, warm.indexOf('\n  }')).contains('_engine.warm('), isTrue);
    });
  });

  group('H3 / H6 — бош саҳифа манбаси', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();

    test('H3: users ва тикер оқимлари build ичида яратилмайди (кешланган)', () {
      expect(src.contains('stream: _userStreamFor(userRepo, uid)'), isTrue);
      expect(src.contains('stream: _tickerStreamFor('), isTrue);
      expect(src.contains('? userRepo.watch(uid)'), isFalse);
    });

    test('H6: «орқага»да роллар фақат эскирган бўлса ўқилади', () {
      final body = src.substring(src.indexOf('void _onHomeResurface('), src.indexOf('Key _sectionKey('));
      expect(body.contains('if (_stale(_rolesAt)) unawaited(_refreshDriverRoles());'), isTrue);
    });
  });

  group('H4 — «Эълонлар» тингловчиси оқмайди', () {
    test('обуначи кетса манба ёпилади; ҳудуд/саҳифа ўзгарса эскиси ёпилади', () async {
      final repo = _JobsRepo();
      final c = JobsController(repo: repo);
      final s1 = c.watchAll();
      expect(identical(s1, c.watchAll()), isTrue, reason: 'қайта қурилишда янги тингловчи йўқ');
      expect(repo.sources, isEmpty, reason: 'обуначисиз манба очилмайди');

      final sub = s1.listen((_) {});
      expect(repo.sources, hasLength(1));
      repo.sources.first.add(List.filled(
          50,
          const JobAd(
              id: 'a',
              type: 'ad',
              text: 't',
              authorName: 'x',
              authorPhone: '998901234567',
              address: '',
              isUrgent: false,
              status: 'active')));
      await pumpEventQueue();
      expect(c.canLoadMore, isTrue);

      c.loadMore(); // янги калит — янги оқим
      final s2 = c.watchAll();
      expect(identical(s1, s2), isFalse);
      await sub.cancel();
      expect(repo.sources.first.hasListener, isFalse, reason: 'эски Firestore тингловчиси ЁПИЛДИ');

      final sub2 = s2.listen((_) {});
      expect(repo.sources, hasLength(2));
      await sub2.cancel();
      expect(repo.sources.last.hasListener, isFalse, reason: 'экран ёпилди — манба ҳам');
      c.dispose();
    });
  });

  group('H7 — каруселлар яширинда айланмайди', () {
    testWidgets('TickerMode ўчиқ (бошқа таб) — таймер тўхтайди; ёқилгач интервалдан кейин давом этади', (t) async {
      final on = ValueNotifier<bool>(true);
      addTearDown(on.dispose);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: on,
            builder: (_, v, child) => TickerMode(enabled: v, child: child!),
            child: HomeAdCarousel(
              placement: HomeAdPlacement.markets,
              slides: const [],
              onOpen: (_) {},
              onAdvertise: () {},
              interval: const Duration(seconds: 4),
            ),
          ),
        ),
      ));
      await t.pump();
      double dx(int i) => t.getCenter(find.byKey(ValueKey('home_ad_sample_$i'))).dx;
      expect((dx(0) - 400).abs(), lessThan(1));

      on.value = false;
      await t.pump();
      await t.pump(const Duration(seconds: 9));
      on.value = true;
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect((dx(0) - 400).abs(), lessThan(1), reason: 'яширинда навбатдаги слайдга ўтиш йиғилмади');

      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect((dx(1) - 400).abs(), lessThan(1), reason: 'кўринганда айланиш давом этди');
      await t.pumpWidget(const SizedBox());
    });

    test('банер расми 1120 px гача кичрайтириб декодланади', () {
      final img = homeAdBannerImage('https://example.com/a.jpg');
      expect(img, isA<ResizeImage>());
      expect((img as ResizeImage).width, kHomeAdBannerDecodeWidth);
      expect(img.allowUpscaling, isFalse);
    });
  });

  group('H8 — «охирги буюртмалар»', () {
    test('индекс бор — тартибли сўров; индекс йўқ (failed-precondition) — захира сўров', () async {
      var fallbacks = 0;
      final ok = await OrdersRepository.withIndexFallback(() async => 'ordered', () async {
        fallbacks++;
        return 'plain';
      });
      expect([ok, fallbacks], ['ordered', 0]);
      final fb = await OrdersRepository.withIndexFallback<String>(
          () async => throw _fx('failed-precondition'), () async => 'plain');
      expect(fb, 'plain');
    });

    test('бошқа хато (permission-denied) жим ютилмайди', () {
      expect(
        OrdersRepository.withIndexFallback<String>(() async => throw _fx('permission-denied'), () async => 'plain'),
        throwsA(isA<FirebaseException>().having((e) => e.code, 'code', 'permission-denied')),
      );
    });

    test('саралаш: энг янгиси олдин, вақтсизлари охирида', () {
      OrderModel o(String id, DateTime? at) =>
          OrderModel(id: id, type: 'bread', total: 0, status: 'new', items: const [], createdAt: at);
      final sorted = OrdersRepository.sortOrdersNewestFirst([
        o('old', DateTime(2026, 1, 1)),
        o('none', null),
        o('new', DateTime(2026, 12, 1)),
      ]);
      expect(sorted.map((e) => e.id), ['new', 'old', 'none']);
    });

    test('профил: users/{uid} га рол ЁЗИЛМАЙДИ (rules рад этарди) ва ҳужжат битта ўқилади', () {
      final src = File('lib/features/profile/controllers/profile_controller.dart').readAsStringSync();
      final load = src.substring(src.indexOf('Future<void> _load()'), src.indexOf('Future<void> reloadAddressFromPrefs()'));
      expect(load.contains('updateProfile('), isFalse);
      expect(RegExp(r'_userRepo\.getWithData\(').allMatches(load).length, 1);
      expect(load.contains('getCarInfo('), isFalse);
      expect(load.contains('syncToPreferences()'), isTrue, reason: 'фақат канон ҳужжат йўқ бўлганда (мерос алиаслар)');
    });

    test('очиқ банд 3: профил экранда йўқ буюртма/сафар тарихини ўқимайди', () {
      final src = File('lib/features/profile/controllers/profile_controller.dart').readAsStringSync();
      for (final s in ['recentByUser', 'completedByUser', 'completedByDriver', 'getStats(', 'OrdersRepository', 'TripsRepository']) {
        expect(src.contains(s), isFalse, reason: s);
      }
      expect(src.contains('_syncDriverOnlineFromFirestore()'), isTrue, reason: 'ҳайдовчи онлайн белгиси қолди');
    });

    group('очиқ банд 4: watchByUser — тартибли жонли оқим, индекс йўқ бўлса захира', () {
      test('индекс бор — тартибли оқим, захира очилмайди', () async {
        var fallbackOpened = false;
        final got = await OrdersRepository.streamWithIndexFallback<int>(
          () => Stream.fromIterable([1, 2]),
          () {
            fallbackOpened = true;
            return Stream.value(9);
          },
        ).toList();
        expect([got, fallbackOpened], [
          [1, 2],
          false
        ]);
      });

      test('failed-precondition — бир марта захирага ўтади, обуначи хатони кўрмайди; эски оқим ёпилади', () async {
        final ordered = StreamController<int>();
        final fallback = StreamController<int>();
        final got = <int>[];
        final errors = <Object>[];
        final sub = OrdersRepository.streamWithIndexFallback<int>(() => ordered.stream, () => fallback.stream)
            .listen(got.add, onError: errors.add);
        ordered.addError(_fx('failed-precondition'));
        await pumpEventQueue();
        expect(ordered.hasListener, isFalse);
        expect(fallback.hasListener, isTrue);
        fallback.add(5);
        await pumpEventQueue();
        expect([got, errors], [
          [5],
          isEmpty
        ]);
        // Чегара: захира оқимидаги навбатдаги failed-precondition энди обуначига етади (чексиз алмашиш йўқ).
        fallback.addError(_fx('failed-precondition'));
        await pumpEventQueue();
        expect(errors, hasLength(1));
        await sub.cancel();
        expect(fallback.hasListener, isFalse, reason: 'обуна бекор — манба ҳам ёпилди');
      });

      test('бошқа хато (permission-denied) захирасиз обуначига етади', () async {
        final ordered = StreamController<int>();
        var fallbackOpened = false;
        final errors = <Object>[];
        final sub = OrdersRepository.streamWithIndexFallback<int>(() => ordered.stream, () {
          fallbackOpened = true;
          return const Stream.empty();
        }).listen((_) {}, onError: errors.add);
        ordered.addError(_fx('permission-denied'));
        await pumpEventQueue();
        expect([fallbackOpened, errors.length], [false, 1]);
        await sub.cancel();
      });

      test('watchByUser сўровида orderBy createdAt desc бор', () {
        final src = File('lib/repositories/orders_repository.dart').readAsStringSync();
        final body = src.substring(src.indexOf('Stream<List<OrderModel>> watchByUser('), src.indexOf('static Stream<T> streamWithIndexFallback'));
        expect(body.contains(".orderBy('createdAt', descending: true)"), isTrue);
      });
    });

    test('H9: кабинет қайта ўқиш чегараси — 2 дақиқа', () {
      final now = DateTime(2026, 12, 7, 12);
      bool stale(Duration? ago) =>
          ProfileController.loadStale(ago == null ? null : now.subtract(ago), now: now);
      expect(stale(null), isTrue, reason: 'ҳали юкланмаган');
      expect(stale(const Duration(minutes: 1)), isFalse);
      expect(stale(const Duration(minutes: 2)), isFalse, reason: 'чегара: айнан 2 дақиқа — ҳали янги');
      expect(stale(const Duration(minutes: 3)), isTrue);
    });

    test('H10: расм URL\'и қурилмада — кабинет тармоқни кутмасдан чизади', () {
      final src = File('lib/features/profile/controllers/profile_controller.dart').readAsStringSync();
      final load = src.substring(src.indexOf('Future<void> _load()'), src.indexOf('// H8 (аудит 2026-12-07)'));
      expect(load.contains('photoUrl = prefs.getString(photoUrlPrefKey)'), isTrue);
      expect(load.contains('notifyListeners();'), isTrue, reason: 'серверни кутмасдан');
      final screen = File('lib/features/profile/screens/profile_screen.dart').readAsStringSync();
      expect(screen.contains('Image.network('), isFalse);
      expect(screen.contains('placeholder: (_, __) => initial'), isTrue);
    });
  });
}
