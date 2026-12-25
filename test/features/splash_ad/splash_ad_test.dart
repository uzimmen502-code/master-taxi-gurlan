import 'dart:convert';
import 'dart:typed_data';

import 'package:ava_gurlan/core/utils/formatters.dart' show formatMoney;
import 'package:ava_gurlan/core/widgets/app_launch_splash.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_actions.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_cache.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_prefetcher.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_purchase_screen.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_purchase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemStore implements SplashAdStore {
  final Map<String, String> strings = {};
  final Map<String, Uint8List> images = {};
  int imageReads = 0;
  int legacyDeletes = 0;

  @override
  Future<String?> readString(String key) async => strings[key];

  @override
  Future<void> writeString(String key, String? value) async =>
      value == null ? strings.remove(key) : strings[key] = value;

  @override
  Future<Uint8List?> readImage(String adId) async {
    imageReads++;
    return images[adId];
  }

  @override
  Future<void> writeImage(String adId, Uint8List? bytes) async =>
      bytes == null ? images.remove(adId) : images[adId] = bytes;

  @override
  Future<void> deleteLegacy() async => legacyDeletes++;
}

// 1×1 шаффоф PNG.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

final _now = DateTime.utc(2026, 11, 28, 7); // Тошкент 12:00
const _img = 'https://firebasestorage.googleapis.com/x';

SplashAd _ad({
  String id = 'ad1',
  String imageUrl = '',
  Map<String, String> text = const {'uz_Cyrl': 'Гурлан нон'},
  List<String> districts = const [],
  List<String> regionIds = const [],
  int weight = 1,
  DateTime? start,
  DateTime? end,
  String linkUrl = '',
  bool house = false,
  Map<String, String> imageUrls = const {},
  bool paid = false,
}) =>
    SplashAd(
      id: id,
      version: 1,
      text: text,
      imageUrl: imageUrl,
      linkUrl: linkUrl,
      startAt: start ?? _now.subtract(const Duration(days: 1)),
      endAt: end ?? _now.add(const Duration(days: 1)),
      districts: districts,
      regionIds: regionIds,
      weight: weight,
      house: house,
      imageUrls: imageUrls,
      paid: paid,
    );

Widget _app({
  SplashAdLaunch? launch,
  String lang = 'uz_Cyrl',
  VoidCallback? onFinished,
  VoidCallback? onAdvertise,
  ValueChanged<SplashAd>? onShown,
  ValueChanged<SplashAd>? onOpenAd,
}) =>
    AppLaunchSplash(
      launch: launch,
      lang: lang,
      onFinished: onFinished,
      onAdvertise: onAdvertise,
      onShown: onShown,
      onOpenAd: onOpenAd,
      child: const MaterialApp(home: Scaffold(body: Text('HOME'))),
    );

/// Сохта сервер хизмати (нарх — серверники каби: кунлик × туманлар × кун).
class _FakeBuy extends SplashAdPurchaseService {
  _FakeBuy({this.available = true, this.balance = 500000, this.priceChangeOnce = false, this.exclusive = false});

  final bool available;

  /// Ягона жой (эга 2026-12-01): банд кунлар, таклифлар; нарх сўрови / тўлов бир марта «банд» қайтариши.
  final bool exclusive;
  List<String> busy = const [];
  Map<int, SplashSlotRange?> suggestions = const {};
  SplashSlotRange? quoteBusyOnce;
  SplashSlotRange? slotTakenOnce;
  int balance;
  bool priceChangeOnce;
  int perDistrict = 20000;
  final quotes = <SplashAdPurchaseRequest>[];
  final purchases = <(SplashAdPurchaseRequest, int)>[];
  final uploads = <String>[];

  final infoPlacements = <String>[];

  @override
  Future<SplashAdPurchaseInfo> getInfo({String placement = AdPlacementIds.splash}) async {
    infoPlacements.add(placement);
    return _info();
  }

  SplashAdPurchaseInfo _info() => SplashAdPurchaseInfo(
        available: available,
        perDay: const {'district': 20000, 'region': 60000, 'republic': 150000},
        tariffVersion: 2,
        balance: balance,
        maxDistricts: 10,
        today: '2026-11-28',
        exclusive: exclusive,
        areaLevels: exclusive ? const ['republic'] : const ['district', 'region', 'republic'],
        busyDays: busy,
        suggestions: suggestions,
      );

  int _amount(SplashAdPurchaseRequest r) {
    final per = switch (r.areaLevel) { 'district' => perDistrict * r.districts.length, 'region' => 60000, _ => 150000 };
    return per * r.days;
  }

  @override
  Future<SplashAdQuote> quote(SplashAdPurchaseRequest r) async {
    quotes.add(r);
    final a = _amount(r);
    final busyNow = quoteBusyOnce;
    quoteBusyOnce = null;
    return SplashAdQuote(
      amount: a,
      pricePerDay: a ~/ r.days,
      balance: balance,
      sufficient: a <= balance,
      tariffVersion: 2,
      slotFree: exclusive ? busyNow == null : null,
      proposal: busyNow,
    );
  }

  @override
  Future<String> purchase(SplashAdPurchaseRequest r, {required int expectedAmount}) async {
    purchases.add((r, expectedAmount));
    final taken = slotTakenOnce;
    if (taken != null) {
      slotTakenOnce = null;
      throw SplashAdPurchaseError('SLOT_TAKEN', proposal: taken);
    }
    if (priceChangeOnce) {
      priceChangeOnce = false;
      perDistrict = 25000;
      throw const SplashAdPurchaseError('PRICE_CHANGED');
    }
    balance -= expectedAmount;
    return 'sa_order';
  }

  @override
  Future<List<SplashAdOrderView>> myOrders() async => const [];

  @override
  Future<String> uploadImage({required String ownerPhone, required XFile image}) async {
    uploads.add(ownerPhone);
    return 'https://firebasestorage.googleapis.com/v0/b/x/o/ads%2F$ownerPhone%2Fa.jpg';
  }
}

class _FakeAreas implements SplashAreaSource {
  @override
  Future<List<({String id, String name})>> regions(String lang) async => const [(id: 'xorazm', name: 'Хоразм')];

  @override
  Future<List<({String id, String name})>> districts(String regionId, String lang) async =>
      const [(id: 'gurlan', name: 'Гурлан'), (id: 'urganch', name: 'Урганч')];
}

void main() {
  group('AppLaunchSplash — 5 с (эга 2026-11-28), ўтказиш йўқ, «Реклама бериш»', () {
    testWidgets('аниқ 3,5 сония кўринади (эга 2026-12-01: 5 → 4; 2026-12-14: 4 → 3,5), кейин бир марта onFinished', (t) async {
      var finished = 0;
      await t.pumpWidget(_app(onFinished: () => finished++));
      expect(AppLaunchSplash.displayDuration, const Duration(milliseconds: 3500)); // эга 2026-12-14
      expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
      await t.pump(const Duration(milliseconds: 3499));
      expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
      expect(finished, 0);
      await t.pump(const Duration(milliseconds: 1));
      expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
      expect(finished, 1);
      await t.pump(const Duration(seconds: 5));
      expect(finished, 1);
    });

    testWidgets('сукут матни + босиш ишораси; пастки «Реклама бериш» тугмаси ЙЎҚ (эга 2026-11-28), ўтказиш йўқ', (t) async {
      await t.pumpWidget(_app());
      expect(find.text('Бу ерда сизнинг рекламангиз бўлиши мумкин'), findsOneWidget);
      expect(find.textContaining('Босинг — реклама беринг', findRichText: true), findsOneWidget);
      expect(find.text('Реклама бериш'), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      for (final s in ['Ўтказиб юбориш', 'O\'tkazib yuborish', 'Пропустить', 'Skip']) {
        expect(find.textContaining(s), findsNothing);
      }
      expect(find.byType(CloseButton), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
      await t.pump(AppLaunchSplash.displayDuration);
    });

    testWidgets('сукут банернинг исталган жойи босилса — splash дарров ёпилади ва onAdvertise (пуллик харид)', (t) async {
      var adv = 0, finished = 0;
      await t.pumpWidget(_app(onAdvertise: () => adv++, onFinished: () => finished++));
      await t.tapAt(t.getTopLeft(find.byKey(AppLaunchSplash.tapAreaKey)) + const Offset(10, 10)); // бурчак — матндан ташқари
      await t.pump();
      expect(adv, 1);
      expect(finished, 1);
      expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
      await t.pump(AppLaunchSplash.displayDuration);
      expect(finished, 1);
    });

    testWidgets('3 тил: лотин (янги ҳарфлар) ва рус', (t) async {
      await t.pumpWidget(_app(lang: 'uz_Latn'));
      expect(find.text('Bu yerda sizning reklamangiz bölişi mumkin'), findsOneWidget);
      expect(find.textContaining('Bosing — reklama bering', findRichText: true), findsOneWidget);
      await t.pump(AppLaunchSplash.displayDuration);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_app(lang: 'ru'));
      expect(find.text('Здесь может быть ваша реклама'), findsOneWidget);
      expect(find.textContaining('Нажмите, чтобы разместить рекламу', findRichText: true), findsOneWidget);
      await t.pump(AppLaunchSplash.displayDuration);
    });

    testWidgets('кешдаги креатив: расм + «Реклама» белгиси, onShown бир марта; ҳавола босилса ёпилади', (t) async {
      final shown = <String>[];
      SplashAd? opened;
      final ad = _ad(imageUrl: _img, linkUrl: 'https://ava.uz');
      // Эга 2026-12-14: кўрсатиш расм ЧИЗИЛГАНДА ёзилади — `main()` каби олдиндан декодлаймиз (ўз нусхаси — кеш калити).
      final png = Uint8List.fromList(_png);
      await t.runAsync(() => AppLaunchSplash.warmUpImage(png));
      await t.pumpWidget(_app(
        launch: SplashAdLaunch(ad: ad, imageBytes: png),
        onShown: (a) => shown.add(a.id),
        onOpenAd: (a) => opened = a,
      ));
      await t.pump();
      expect(find.byKey(AppLaunchSplash.imageKey), findsOneWidget);
      expect(find.text('Реклама'), findsOneWidget);
      expect(shown, ['ad1']);
      await t.tap(find.byKey(AppLaunchSplash.imageKey));
      await t.pump();
      expect(opened?.id, 'ad1');
      expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
      expect(shown, ['ad1']);
    });

    testWidgets('матнли креатив (лотин автоматик)', (t) async {
      await t.pumpWidget(_app(launch: SplashAdLaunch(ad: _ad()), lang: 'uz_Latn'));
      expect(find.byKey(AppLaunchSplash.textKey), findsOneWidget);
      expect(find.text('Gurlan non'), findsOneWidget);
      await t.pump(AppLaunchSplash.displayDuration);
    });
  });

  group('SplashAd — сана ва ҳудуд', () {
    test('туман: бўш — ҳамма; рўйхат — фақат мос туман, номаълум туман — йўқ', () {
      expect(_ad().isEligible(_now, ''), isTrue);
      final g = _ad(districts: const ['gurlan']);
      expect(g.isEligible(_now, 'gurlan'), isTrue);
      expect(g.isEligible(_now, 'urganch'), isFalse);
      expect(g.isEligible(_now, ''), isFalse);
    });

    test('вилоят даражаси: вилоятдаги ҳар туман; бошқа вилоят — йўқ; туман ёки вилоят мос бўлса етарли', () {
      final r = _ad(regionIds: const ['xorazm']);
      expect(r.isEligible(_now, 'gurlan', 'xorazm'), isTrue);
      expect(r.isEligible(_now, 'yunusobod', 'toshkent'), isFalse);
      expect(r.isEligible(_now, 'gurlan', ''), isFalse);
      final both = _ad(districts: const ['chilonzor'], regionIds: const ['xorazm']);
      expect(both.isEligible(_now, 'chilonzor', 'toshkent'), isTrue);
      expect(SplashAd.areaQueryKeys('gurlan', 'xorazm'), ['all', 'd:gurlan', 'r:xorazm']);
      expect(SplashAd.areaQueryKeys('', ''), ['all']);
    });

    test('сана ойнаси: start ≤ now < end (чегара)', () {
      final a = _ad(start: _now, end: _now.add(const Duration(hours: 1)));
      expect(a.isInWindow(_now), isTrue);
      expect(a.isInWindow(_now.subtract(const Duration(milliseconds: 1))), isFalse);
      expect(a.isInWindow(_now.add(const Duration(hours: 1))), isFalse);
      expect(const SplashAd(id: 'x', version: 1).isInWindow(_now), isFalse);
    });

    test('selectForCache: ҳудуд, тугаганлар ташланади, 2 кун ичида бошланадиганлар олинади, оғирлик тартиби, чегара', () {
      final out = SplashAd.selectForCache([
        _ad(id: 'low', weight: 1),
        _ad(id: 'other', weight: 99, districts: const ['urganch']),
        _ad(id: 'big', weight: 50),
        _ad(id: 'old', weight: 90, end: _now.subtract(const Duration(minutes: 1))),
        _ad(id: 'soon', weight: 10, start: _now.add(const Duration(days: 1)), end: _now.add(const Duration(days: 3))),
        _ad(id: 'late', weight: 10, start: _now.add(const Duration(days: 5)), end: _now.add(const Duration(days: 7))),
        _ad(id: 'empty', text: const {}),
      ], _now, 'gurlan', 'xorazm');
      expect(out.map((a) => a.id), ['big', 'soon', 'low']);
      final many = [for (var i = 0; i < 12; i++) _ad(id: 'a$i', weight: i + 1)];
      expect(SplashAd.selectForCache(many, _now, '', '', max: 8).length, 8);
    });

    test('эски ҳужжат (weight йўқ) — оғирлик 1', () {
      expect(SplashAd.fromCacheMap({'id': 'x', 'startAt': 1, 'endAt': 2})!.weight, 1);
      expect(SplashAd.fromCacheMap({'id': 'x', 'weight': 0})!.weight, 1);
    });
  });

  group('SplashAdRotation — оғирлик бўйича навбат (smooth weighted round-robin)', () {
    List<String> run(List<SplashAd> ads, int n) {
      var state = <String, int>{};
      final out = <String>[];
      for (var i = 0; i < n; i++) {
        final (ad, next) = SplashAdRotation.next(ads, state);
        state = next;
        out.add(ad!.id);
      }
      return out;
    }

    test('тенг оғирлик — кетма-кет очилишлар ҳар хил (алмашиб)', () {
      final seq = run([_ad(id: 'a'), _ad(id: 'b'), _ad(id: 'c')], 9);
      for (var i = 1; i < seq.length; i++) {
        expect(seq[i], isNot(seq[i - 1]), reason: 'open $i');
      }
      expect(seq.where((x) => x == 'a').length, 3);
    });

    test('улуш тўлов миқдорига пропорционал: 40000 : 20000 : 20000 → 2 : 1 : 1', () {
      final seq = run([_ad(id: 'big', weight: 40000), _ad(id: 'm1', weight: 20000), _ad(id: 'm2', weight: 20000)], 400);
      expect(seq.where((x) => x == 'big').length, 200);
      expect(seq.where((x) => x == 'm1').length, 100);
      expect(seq.where((x) => x == 'm2').length, 100);
      // ҳар 4 очилишда (бир цикл) аниқ 2 : 1 : 1
      expect(seq.take(4).toSet(), {'big', 'm1', 'm2'});
    });

    test('3 : 1 — 40 очилишда аниқ 30 : 10', () {
      final seq = run([_ad(id: 'a', weight: 3), _ad(id: 'b', weight: 1)], 40);
      expect(seq.where((x) => x == 'a').length, 30);
      expect(seq.where((x) => x == 'b').length, 10);
    });

    test('номзод йўқ — null; эскирган ҳолат калитлари ташланади', () {
      expect(SplashAdRotation.next(const [], const {'x': 5}).$1, isNull);
      final (_, s) = SplashAdRotation.next([_ad(id: 'a')], const {'gone': 7});
      expect(s.keys, ['a']);
    });
  });

  group('SplashAdCache — фақат кеш, ҲАР очилишда реклама', () {
    Future<SplashAdCache> seeded(List<SplashAdCached> items, {Map<String, Uint8List> images = const {}}) async {
      final cache = SplashAdCache(store: _MemStore());
      await cache.saveAll(items, images: images);
      return cache;
    }

    test('очилиш тармоқсиз: кешдаги креатив ва расм', () async {
      final store = _MemStore();
      final cache = SplashAdCache(store: store);
      expect(await cache.loadForLaunch(now: _now, districtId: 'gurlan'), isNull);
      await cache.saveAll([SplashAdCached(_ad(imageUrl: _img), imageCached: true)], images: {'ad1': _png});
      final l = await cache.loadForLaunch(now: _now, districtId: 'gurlan');
      expect(l?.ad.id, 'ad1');
      expect(l?.imageBytes, _png);
      expect(store.legacyDeletes, 1, reason: 'эски v1 кеш тозаланади');
    });

    test('расм кешда йўқ — матн бўлса матн, бўлмаса сукут', () async {
      final cache = await seeded([SplashAdCached(_ad(imageUrl: _img))]);
      final l = await cache.loadForLaunch(now: _now, districtId: '');
      expect(l?.imageBytes, isNull);
      expect(l?.ad.id, 'ad1');
      final noText = await seeded([SplashAdCached(_ad(imageUrl: _img, text: const {}))]);
      expect(await noText.loadForLaunch(now: _now, districtId: ''), isNull);
    });

    test('мос эмас ҳудуд/муддат — сукут', () async {
      final cache = await seeded([
        SplashAdCached(_ad(districts: const ['gurlan'])),
        SplashAdCached(_ad(id: 'r', regionIds: const ['xorazm'])),
      ]);
      expect(await cache.loadForLaunch(now: _now, districtId: 'yunusobod', regionId: 'toshkent'), isNull);
      expect(await cache.loadForLaunch(now: _now.add(const Duration(days: 2)), districtId: 'gurlan'), isNull);
      expect((await cache.loadForLaunch(now: _now, districtId: 'xiva', regionId: 'xorazm'))?.ad.id, 'r');
    });

    test('ҲАР очилишда реклама (3/кун чегараси йўқ): 20 очилиш — 20 реклама; кетма-кет турлиси', () async {
      final cache = await seeded([SplashAdCached(_ad(id: 'a')), SplashAdCached(_ad(id: 'b'))]);
      String? prev;
      for (var i = 0; i < 20; i++) {
        final l = await cache.loadForLaunch(now: _now, districtId: '');
        expect(l, isNotNull, reason: 'open $i');
        expect(l!.ad.id, isNot(prev), reason: 'open $i');
        prev = l.ad.id;
        await cache.recordImpression(l.ad.id, _now);
      }
      final p = await cache.pendingBefore(_now.add(const Duration(days: 1)));
      expect(p[SplashAdCache.dayKey(_now)], {'a': 10, 'b': 10});
    });

    test('оғирлик (кунлик тўлов) бўйича улуш сақланади ва ҳолат қурилмада қолади (янги экземпляр)', () async {
      final store = _MemStore();
      await SplashAdCache(store: store).saveAll([
        SplashAdCached(_ad(id: 'paid', weight: 60000)),
        SplashAdCached(_ad(id: 'small', weight: 20000)),
      ]);
      final counts = <String, int>{};
      for (var i = 0; i < 40; i++) {
        // ҳар очилиш — янги илова жараёни (ҳолат фақат store'да)
        final l = await SplashAdCache(store: store).loadForLaunch(now: _now, districtId: '');
        counts[l!.ad.id] = (counts[l.ad.id] ?? 0) + 1;
      }
      expect(counts, {'paid': 30, 'small': 10});
    });

    test('йиғма: фақат бугундан олдинги кунлар юборилади', () async {
      final cache = SplashAdCache(store: _MemStore());
      final yesterday = _now.subtract(const Duration(days: 1));
      await cache.recordImpression('ad1', yesterday);
      await cache.recordImpression('ad1', yesterday);
      await cache.recordImpression('ad1', _now);
      final p = await cache.pendingBefore(_now);
      expect(p, {
        SplashAdCache.dayKey(yesterday): {'ad1': 2},
      });
      await cache.clearPending(p.keys);
      expect(await cache.pendingBefore(_now), isEmpty);
      expect(await cache.pendingBefore(_now.add(const Duration(days: 1))), {
        SplashAdCache.dayKey(_now): {'ad1': 1},
      });
    });

    test('рўйхатдан чиққан реклама расми ўчирилади', () async {
      final store = _MemStore();
      final cache = SplashAdCache(store: store);
      await cache.saveAll([SplashAdCached(_ad(id: 'x', imageUrl: _img), imageCached: true)], images: {'x': _png});
      expect(store.images.keys, ['x']);
      await cache.saveAll([SplashAdCached(_ad(id: 'y'))]);
      expect(store.images, isEmpty);
      await cache.clear();
      expect(await cache.cached(), isEmpty);
    });

    test('Тошкент санаси (UTC+5)', () {
      expect(SplashAdCache.dayKey(DateTime.utc(2026, 11, 27, 19, 1)), '2026-11-28');
      expect(SplashAdCache.dayKey(DateTime.utc(2026, 11, 27, 18, 59)), '2026-11-27');
    });
  });

  group('SplashAdPrefetcher — кейинги очилишлар учун, ҳудуд бўйича, ҳажм чегараси', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    // Эга 2026-12-01 («ҳа, қўш»): пуллик реклама модерациясиз чиқади — рад этилгани ҳар очилишда кешдан чиқади.
    test('ҳар очилишда (3 соат ичида ҳам) кешдаги пуллик реклама ҳолати текширилади; рад этилгани кешдан чиқади', () async {
      final store = _MemStore();
      final cache = SplashAdCache(store: store);
      await cache.saveAll([
        SplashAdCached(_ad(id: 'p', imageUrl: _img, paid: true), imageCached: true),
        SplashAdCached(_ad(id: 'a')),
      ], images: {'p': _png});
      SharedPreferences.setMockInitialValues({
        'splash_ad_fetched_at_v1': _now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
        'splash_ad_fetched_lang_v1': 'uz_Cyrl',
      });
      var fetches = 0;
      final asked = <List<String>>[];
      var visible = <String>{'p'};
      SplashAdPrefetcher pf() => SplashAdPrefetcher(
            cache: cache,
            now: () => _now,
            fetchAds: (d, r) async {
              fetches++;
              return const [];
            },
            sendStats: (_) async {},
            stillVisible: (ids) async {
              asked.add(ids);
              return visible;
            },
          );
      await pf().run(districtId: 'gurlan');
      expect(fetches, 0, reason: 'тўлиқ янгилаш 3 соатда бир марта');
      expect(asked, [['p']], reason: 'фақат пуллик ўқилади');
      expect((await cache.cached()).map((c) => c.ad.id), ['p', 'a']);
      visible = {};
      await pf().run(districtId: 'gurlan');
      expect((await cache.cached()).map((c) => c.ad.id), ['a'], reason: 'рад этилган пуллик реклама кешдан чиқди');
      expect(store.images.containsKey('p'), isFalse);
      asked.clear();
      await pf().run(districtId: 'gurlan');
      expect(asked, isEmpty, reason: 'пуллик йўқ — ўқиш йўқ');
    });

    test('ҳолат текшируви хато берса — кеш тегилмайди', () async {
      final cache = SplashAdCache(store: _MemStore());
      await cache.saveAll([SplashAdCached(_ad(id: 'p', paid: true))]);
      SharedPreferences.setMockInitialValues({
        'splash_ad_fetched_at_v1': _now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
        'splash_ad_fetched_lang_v1': 'uz_Cyrl',
      });
      await SplashAdPrefetcher(
        cache: cache,
        now: () => _now,
        fetchAds: (d, r) async => const [],
        sendStats: (_) async {},
        stillVisible: (_) async => throw Exception('offline'),
      ).run(districtId: 'gurlan');
      expect((await cache.cached()).map((c) => c.ad.id), ['p']);
    });

    test('бир нечта креатив ва расмлар кешланади; статистика бир чақирувда; ҳудуд калитлари узатилади', () async {
      final cache = SplashAdCache(store: _MemStore());
      await cache.recordImpression('ad1', _now.subtract(const Duration(days: 1)));
      final sent = <Map<String, Map<String, int>>>[];
      final asked = <String>[];
      var downloads = 0;
      final p = SplashAdPrefetcher(
        cache: cache,
        now: () => _now,
        fetchAds: (d, r) async {
          asked.add('$d/$r');
          return [
            _ad(id: 'a', imageUrl: _img, districts: const ['gurlan'], weight: 3),
            _ad(id: 'b', imageUrl: '$_img/b', regionIds: const ['xorazm'], weight: 1),
            _ad(id: 'c', districts: const ['xiva']),
          ];
        },
        download: (_) async {
          downloads++;
          return _png;
        },
        sendStats: (d) async => sent.add(d),
      );
      await p.run(districtId: 'gurlan', regionId: 'xorazm');
      expect(asked, ['gurlan/xorazm']);
      expect(sent.length, 1);
      expect(await cache.pendingBefore(_now), isEmpty);
      final c = await cache.cached();
      expect(c.map((x) => x.ad.id), ['a', 'b']);
      expect(c.every((x) => x.imageCached), isTrue);
      expect((await cache.loadForLaunch(now: _now, districtId: 'gurlan', regionId: 'xorazm'))?.imageBytes, _png);
      // 3 соат ичида қайта — тармоққа чиқмайди; кейин force — ўзгармаган расм қайта юкланмайди.
      await p.run(districtId: 'gurlan', regionId: 'xorazm');
      expect(downloads, 2);
      await p.refresh(districtId: 'gurlan', regionId: 'xorazm', force: true);
      expect(downloads, 2);
      expect(sent.length, 1);
    });

    test('ҳажм чегараси: сиғмаган расмли реклама — матни бўлса матн билан, бўлмаса ташланади', () async {
      final cache = SplashAdCache(store: _MemStore());
      final big = Uint8List(600);
      final p = SplashAdPrefetcher(
        cache: cache,
        now: () => _now,
        maxCacheBytes: 1000,
        fetchAds: (_, __) async => [
          _ad(id: 'a', imageUrl: '$_img/a', weight: 3),
          _ad(id: 'b', imageUrl: '$_img/b', weight: 2),
          _ad(id: 'c', imageUrl: '$_img/c', weight: 1, text: const {}),
        ],
        download: (_) async => big,
        sendStats: (_) async {},
      );
      await p.run(districtId: '');
      final c = {for (final x in await cache.cached()) x.ad.id: x.imageCached};
      expect(c, {'a': true, 'b': false});
    });

    test('статистика юборилмаса — йиғма сақланади; мос реклама йўқ — кеш тозаланади', () async {
      final cache = SplashAdCache(store: _MemStore());
      await cache.saveAll([SplashAdCached(_ad())]);
      await cache.recordImpression('ad1', _now.subtract(const Duration(days: 1)));
      final p = SplashAdPrefetcher(
        cache: cache,
        now: () => _now,
        fetchAds: (_, __) async => [_ad(districts: const ['xiva'])],
        download: (_) async => null,
        sendStats: (_) async => throw Exception('offline'),
      );
      await p.run(districtId: 'gurlan');
      expect((await cache.pendingBefore(_now)).length, 1);
      expect(await cache.loadForLaunch(now: _now, districtId: 'gurlan'), isNull);
    });
  });

  group('Намуна (уй) реклама — фақат бошқа реклама йўқ бўлганда (эга 2026-11-28)', () {
    const urls = {'uz_Cyrl': '$_img/cyr', 'uz_Latn': '$_img/lat', 'ru': '$_img/ru'};
    SplashAd house() => _ad(id: 'ava_house_republic', imageUrl: '$_img/cyr', imageUrls: urls, house: true);

    test('тил бўйича расм; йўқ тил — сукут imageUrl; forLang — расм аниқланган нусха (house сақланади)', () {
      expect(house().imageUrlFor('uz_Latn'), '$_img/lat');
      expect(house().imageUrlFor('ru'), '$_img/ru');
      expect(house().imageUrlFor('en'), '$_img/cyr');
      expect(_ad(imageUrl: _img).imageUrlFor('ru'), _img);
      final f = house().forLang('ru');
      expect([f.imageUrl, f.imageUrls, f.house, f.weight], ['$_img/ru', isEmpty, true, 1]);
    });

    test('кеш шакли: house ва imageUrls сақланади; эски кеш (майдонсиз) — оддий реклама', () {
      final back = SplashAd.fromCacheMap(house().toCacheMap())!;
      expect([back.house, back.imageUrls], [true, urls]);
      final legacy = SplashAd.fromCacheMap(_ad().toCacheMap())!;
      expect([legacy.house, legacy.imageUrls], [false, isEmpty]);
      expect(_ad().toCacheMap().containsKey('house'), isFalse);
    });

    test('selectForCache: намуна чегарага кирмайди (8 пуллик + 1 намуна), энг кўпи 1 та', () {
      final paid = [for (var i = 0; i < 9; i++) _ad(id: 'p$i', weight: 1000 + i)];
      final out = SplashAd.selectForCache(
          [house(), _ad(id: 'house2', house: true), ...paid], _now, '', '',
          max: 8);
      expect(out.where((a) => !a.house).length, 8);
      expect(out.where((a) => a.house).map((a) => a.id), ['ava_house_republic']);
      expect(out.first.id, 'p8', reason: 'пуллик оғирлик тартиби ўзгармайди');
    });

    test('очилиш: пуллик бор — намуна ҲЕЧ чиқмайди (40 очилиш); пуллик йўқ — фақат намуна', () async {
      final store = _MemStore();
      await SplashAdCache(store: store).saveAll([
        SplashAdCached(house()),
        SplashAdCached(_ad(id: 'paid', weight: 1)),
      ]);
      for (var i = 0; i < 40; i++) {
        final l = await SplashAdCache(store: store).loadForLaunch(now: _now, districtId: 'gurlan');
        expect(l?.ad.id, 'paid', reason: 'open $i');
      }
      // Пуллик муддати тугади — намуна кўринади (сукут матн эмас).
      final later = _now.add(const Duration(days: 2));
      await SplashAdCache(store: store).saveAll([
        SplashAdCached(_ad(id: 'ava_house_republic', house: true, end: later.add(const Duration(days: 300)))),
        SplashAdCached(_ad(id: 'paid', weight: 1)),
      ]);
      expect((await SplashAdCache(store: store).loadForLaunch(now: later, districtId: 'gurlan'))?.ad.id,
          'ava_house_republic');
    });

    test('пуллик бошқа ҳудудда — бу ҳудудда намуна чиқади', () async {
      final cache = SplashAdCache(store: _MemStore());
      await cache.saveAll([SplashAdCached(house()), SplashAdCached(_ad(id: 'paid', districts: const ['xiva']))]);
      expect((await cache.loadForLaunch(now: _now, districtId: 'gurlan'))?.ad.id, 'ava_house_republic');
      expect((await cache.loadForLaunch(now: _now, districtId: 'xiva'))?.ad.id, 'paid');
    });

    test('prefetcher: илова тилидаги расм юкланади; тил ўзгарса — 3 соат кутмай қайта, янги тил расми', () async {
      SharedPreferences.setMockInitialValues({});
      final cache = SplashAdCache(store: _MemStore());
      final got = <String>[];
      final p = SplashAdPrefetcher(
        cache: cache,
        now: () => _now,
        fetchAds: (_, __) async => [house()],
        download: (u) async {
          got.add(u);
          return _png;
        },
        sendStats: (_) async {},
      );
      await p.run(districtId: 'gurlan', lang: 'uz_Latn');
      expect(got, ['$_img/lat']);
      await p.run(districtId: 'gurlan', lang: 'uz_Latn');
      expect(got, ['$_img/lat'], reason: '3 соат ичида, тил ўша — тармоқ йўқ');
      await p.run(districtId: 'gurlan', lang: 'ru');
      expect(got, ['$_img/lat', '$_img/ru']);
      final l = await cache.loadForLaunch(now: _now, districtId: 'gurlan');
      expect([l?.ad.house, l?.ad.imageUrl, l?.imageBytes], [true, '$_img/ru', _png]);
    });

    testWidgets('splash: намуна — «Реклама» белгиси йўқ; креатив босилса «Реклама бериш» (ҳавола эмас)', (t) async {
      var adv = 0;
      SplashAd? opened;
      await t.pumpWidget(_app(
        launch: SplashAdLaunch(ad: house(), imageBytes: _png),
        onAdvertise: () => adv++,
        onOpenAd: (a) => opened = a,
      ));
      await t.pump();
      expect(find.byKey(AppLaunchSplash.imageKey), findsOneWidget);
      expect(find.text('Реклама'), findsNothing);
      await t.tap(find.byKey(AppLaunchSplash.imageKey));
      await t.pump();
      expect(adv, 1);
      expect(opened, isNull);
      expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
    });

    testWidgets('намуна майдонининг бурчаги (расмдан ташқари) ҳам — «Реклама бериш»', (t) async {
      var adv = 0;
      await t.pumpWidget(_app(launch: SplashAdLaunch(ad: house(), imageBytes: _png), onAdvertise: () => adv++));
      await t.pump();
      await t.tapAt(t.getTopLeft(find.byKey(AppLaunchSplash.tapAreaKey)) + const Offset(4, 4));
      await t.pump();
      expect(adv, 1);
    });

    testWidgets('пуллик креатив ҳаволасиз — босилса «Реклама бериш» (эга 2026-11-28), splash ёпилади', (t) async {
      var adv = 0;
      SplashAd? opened;
      await t.pumpWidget(_app(
        launch: SplashAdLaunch(ad: _ad(imageUrl: _img), imageBytes: _png),
        onAdvertise: () => adv++,
        onOpenAd: (a) => opened = a,
      ));
      await t.pump();
      expect(find.byKey(AppLaunchSplash.tapAreaKey), findsOneWidget);
      expect(find.text('Реклама'), findsOneWidget, reason: 'пуллик белгиси қолади');
      await t.tap(find.byKey(AppLaunchSplash.imageKey));
      await t.pump();
      expect([adv, opened], [1, null]);
      expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
    });

    testWidgets('пуллик матнли креатив ҳаволасиз — бурчаги босилса ҳам «Реклама бериш»', (t) async {
      var adv = 0;
      await t.pumpWidget(_app(launch: SplashAdLaunch(ad: _ad()), onAdvertise: () => adv++));
      await t.tapAt(t.getTopLeft(find.byKey(AppLaunchSplash.tapAreaKey)) + const Offset(4, 4));
      await t.pump();
      expect(adv, 1);
    });

    test('splashTapOpensLink: фақат https:// ҳавола (PROPOSED); http / бўш — харид', () {
      expect(splashTapOpensLink(_ad(linkUrl: 'https://ava.uz')), isTrue);
      expect(splashTapOpensLink(_ad(linkUrl: 'http://ava.uz')), isFalse);
      expect(splashTapOpensLink(_ad()), isFalse);
    });

    testWidgets('пуллик креатив http:// ҳаволали — ҳавола эмас, «Реклама бериш»', (t) async {
      var adv = 0;
      SplashAd? opened;
      await t.pumpWidget(_app(
        launch: SplashAdLaunch(ad: _ad(imageUrl: _img, linkUrl: 'http://ava.uz'), imageBytes: _png),
        onAdvertise: () => adv++,
        onOpenAd: (a) => opened = a,
      ));
      await t.pump();
      await t.tap(find.byKey(AppLaunchSplash.imageKey));
      await t.pump();
      expect([adv, opened], [1, null]);
    });
  });

  // Эга 2026-12-01: «ҳозирги келишган қоидамиз илова юкланишидаги банерга тааллуқли, бу ягона қоида».
  group('Ягона жой — пуллик реклама бор вақтда фақат у', () {
    test('пуллик бор — фақат пуллик (админ ва намуна йўқ); пуллик йўқ — админ; у ҳам йўқ — намуна', () {
      final paid = _ad(id: 'p', paid: true, weight: 12000000);
      final admin = _ad(id: 'a', weight: 5);
      final house = _ad(id: 'h', house: true);
      List<String> pick(List<SplashAd> l) => SplashAd.preferPaid<SplashAd>(l, (a) => a).map((a) => a.id).toList();
      expect(pick([admin, paid, house]), ['p']);
      expect(pick([admin, house]), ['a']);
      expect(pick([house]), ['h']);
      expect(pick(const []), isEmpty);
    });

    test('paid белгиси кешда сақланади (эски кеш — пуллик эмас)', () {
      final a = _ad(id: 'p', paid: true);
      expect(SplashAd.fromCacheMap(a.toCacheMap())!.paid, isTrue);
      expect(SplashAd.fromCacheMap(_ad(id: 'x').toCacheMap())!.paid, isFalse);
      expect(a.forLang('ru').paid, isTrue);
    });
  });

  group('«Реклама бериш» йўли', () {
    test('кирган — харид оқими; кирмаган — рўйхатдан ўтиш хабари', () {
      expect(splashAdvertiseTargetFor(phone: '+998 90 123 45 67', signedIn: true), SplashAdvertiseTarget.purchase);
      expect(splashAdvertiseTargetFor(phone: '998901234567', signedIn: false), SplashAdvertiseTarget.needLogin);
      expect(splashAdvertiseTargetFor(phone: '', signedIn: true), SplashAdvertiseTarget.needLogin);
    });

    testWidgets('харид экрани очилади; харид ёпиқ бўлса — «Админ билан чат» тайёр матн билан', (t) async {
      final key = GlobalKey<NavigatorState>();
      String? phone, chat, draft;
      await t.pumpWidget(MaterialApp(navigatorKey: key, home: const Scaffold(body: Text('HOME'))));
      final f = openSplashAdvertise(
        key.currentState!,
        lang: 'uz_Cyrl',
        readPhone: () async => '901234567',
        isSignedIn: () => true,
        purchaseBuilder: (p, onChat) {
          phone = p;
          return SplashAdPurchaseScreen(ownerPhone: p, service: _FakeBuy(available: false), areas: _FakeAreas(), onAdminChat: onChat);
        },
        chatBuilder: (id, d) {
          chat = id;
          draft = d;
          return const Scaffold(body: Text('CHAT'));
        },
      );
      await t.pumpAndSettle();
      expect(phone, '998901234567');
      expect(find.text(SplashBuyTexts.of('notAvailable', 'uz_Cyrl')), findsOneWidget);
      await t.tap(find.text(SplashBuyTexts.of('adminChat', 'uz_Cyrl')));
      await t.pumpAndSettle();
      expect(find.text('CHAT'), findsOneWidget);
      expect(chat, '998901234567');
      expect(draft, SplashAdTexts.chatDraft('uz_Cyrl'));
      key.currentState!.pop();
      await t.pumpAndSettle();
      key.currentState!.pop();
      await t.pumpAndSettle();
      await f;
    });
  });

  group('SplashAdPurchaseScreen — харид оқими', () {
    Future<_FakeBuy> open(WidgetTester t, _FakeBuy svc,
        {Future<XFile?> Function()? pick, String placement = AdPlacementIds.splash, void Function(BuildContext, int)? onTopUp}) async {
      await t.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        home: SplashAdPurchaseScreen(
          ownerPhone: '998901234567',
          service: svc,
          areas: _FakeAreas(),
          initialRegionId: 'xorazm',
          initialDistrictId: 'gurlan',
          pickImage: pick,
          placement: placement,
          onTopUp: onTopUp,
          myAdsBuilder: (_) => const Scaffold(body: Text('MY ADS')),
        ),
      ));
      await t.pumpAndSettle();
      return svc;
    }

    testWidgets('3 кун × 2 туман: сервер нархи → тасдиқ → ҳамёндан тўлов (expectedAmount) → «Менинг рекламаларим»', (t) async {
      final svc = await open(t, _FakeBuy());
      await t.tap(find.text('3 кун'));
      await t.tap(find.text('Урганч'));
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Гурлан нон');
      await t.pump();
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(svc.quotes.single.districts, ['gurlan', 'urganch']);
      expect(svc.quotes.single.days, 3);
      expect(svc.quotes.single.startDay, '2026-11-28');
      expect(find.textContaining('120 000'), findsWidgets);
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      expect(svc.purchases.single.$2, 120000);
      expect(svc.purchases.single.$1.text, 'Гурлан нон');
      expect(find.text('MY ADS'), findsOneWidget);
    });

    test('splash сўровида placement майдони йўқ (эски сервер ҳам тушунади); буюртма жойи — сукут splash', () {
      const r = SplashAdPurchaseRequest(clientRequestId: 'x1234567', days: 1, startDay: '2026-11-29', areaLevel: 'republic', text: 'Нон');
      expect(r.toMap().containsKey('placement'), isFalse);
      expect((r.toMap()['creative'] as Map).keys, ['imageUrl', 'text', 'linkUrl']);
      expect(SplashAdOrderView.fromMap(const {'orderId': 'a'}).placement, AdPlacementIds.splash);
      expect(SplashAdOrderView.fromMap(const {'orderId': 'a', 'placement': 'home_top_ticker', 'caption': 'c'}).caption, 'c');
    });

    testWidgets('маблағ етмаса — тўлов тугмаси йўқ, «Ҳисобни тўлдириш» етишмаётган сумма билан; баланс тури ёзилган (эга 2026-11-29)',
        (t) async {
      final topUps = <int>[];
      final svc = await open(t, _FakeBuy(balance: 1000), onTopUp: (_, missing) => topUps.add(missing));
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(find.text(SplashBuyTexts.of('insufficient', 'uz_Cyrl')), findsOneWidget);
      expect(find.text(SplashBuyTexts.of('balanceNote', 'uz_Cyrl')), findsOneWidget);
      expect(find.textContaining('Ҳисобда (асосий баланс)'), findsOneWidget);
      expect(find.byKey(SplashAdPurchaseScreen.payKey), findsNothing);
      // 1 кун × 1 туман × 20 000 − 1 000 = 19 000 етишмайди.
      expect(find.text(SplashBuyTexts.of('missing', 'uz_Cyrl', n: formatMoney(19000))), findsOneWidget);
      await t.tap(find.byKey(SplashAdPurchaseScreen.topUpKey));
      await t.pumpAndSettle();
      expect(topUps, [19000]);
      expect(svc.purchases, isEmpty);
    });

    testWidgets('маблағ етарли — «Ҳисобни тўлдириш» йўқ, тўлов тугмаси бор', (t) async {
      await open(t, _FakeBuy());
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(find.byKey(SplashAdPurchaseScreen.topUpKey), findsNothing);
      expect(find.byKey(SplashAdPurchaseScreen.payKey), findsOneWidget);
      expect(find.text(SplashBuyTexts.of('balanceNote', 'uz_Cyrl')), findsOneWidget);
    });

    test('админ чат қораламаси жойга мос (эга 2026-11-29, аудит №12)', () {
      expect(SplashAdTexts.chatDraft('uz_Cyrl'), contains('splash'));
      expect(SplashAdTexts.chatDraft('uz_Cyrl', placement: AdPlacementIds.homeTopTicker), contains('тепа банер'));
      expect(SplashAdTexts.chatDraft('ru', placement: AdPlacementIds.homeTopTicker), contains('верхнем баннере'));
      expect(SplashAdTexts.chatDraft('uz_Latn', placement: AdPlacementIds.homeTopTicker), contains('tepa banner'));
    });

    testWidgets('нарх ўзгарса — янги нарх кўрсатилади; қайта тўлов ЎША clientRequestId билан (идемпотент)', (t) async {
      final svc = await open(t, _FakeBuy(priceChangeOnce: true));
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      expect(find.textContaining('25 000'), findsWidgets);
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      expect(svc.purchases.length, 2);
      expect(svc.purchases[0].$1.clientRequestId, svc.purchases[1].$1.clientRequestId);
      expect(svc.purchases[1].$2, 25000);
      expect(find.text('MY ADS'), findsOneWidget);
    });

    testWidgets('мазмунсиз — нарх сўралмайди; расм танланса — ўз папкасига юкланади (бир марта)', (t) async {
      final svc = await open(t, _FakeBuy(), pick: () async => XFile.fromData(_png, name: 'a.png'));
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pump();
      expect(find.text(SplashBuyTexts.of('needContent', 'uz_Cyrl')), findsOneWidget);
      expect(svc.quotes, isEmpty);
      // Эга 2026-11-28: кириш матнидаги сония — splash вақтидан, ягона манба (эга 2026-12-14: 3,5 с).
      expect(find.text('Илова очилганда 3,5 сония кўринади. Кўп тўлаганлар кўпроқ кўрсатилади.'), findsOneWidget);
      expect(SplashBuyTexts.of('intro', 'ru', n: 5), contains('5 сек.'));
      // Эга 2026-11-28: креатив талаби расм танлаш ёнида.
      expect(find.byKey(SplashAdPurchaseScreen.creativeSpecKey), findsOneWidget);
      expect(find.text(SplashAdTexts.creativeSpec('uz_Cyrl')), findsOneWidget);
      await t.pumpAndSettle();
      await t.tap(find.text(SplashBuyTexts.of('image', 'uz_Cyrl')));
      await t.pumpAndSettle();
      await t.tap(find.text(SplashBuyTexts.of('republic', 'uz_Cyrl')));
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(svc.uploads, ['998901234567']);
      expect(svc.quotes.single.areaLevel, 'republic');
      expect(svc.quotes.single.imageUrl, contains('ads%2F998901234567%2F'));
      await t.tap(find.text(SplashBuyTexts.of('cancel', 'uz_Cyrl')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(svc.uploads.length, 1, reason: 'расм қайта юкланмайди');
    });
  });

  // Эга 2026-12-01: «бу ерда фақат битта реклама», «фақат бутун республикага сотилсин, бу ҳақда хабар берилсин»,
  // «бўш саналарни таклиф қилади», «иккинчисига ва кейингиларга … жадвали тақдим қилинади».
  group('SplashAdPurchaseScreen — ягона жой (бир кунда битта реклама, фақат республика)', () {
    Future<_FakeBuy> open(WidgetTester t, _FakeBuy svc, {VoidCallback? onOther}) async {
      await t.binding.setSurfaceSize(const Size(800, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        home: SplashAdPurchaseScreen(
          ownerPhone: '998901234567',
          service: svc,
          areas: _FakeAreas(),
          initialRegionId: 'xorazm',
          initialDistrictId: 'gurlan',
          onOtherPlacements: onOther,
          myAdsBuilder: (_) => const Scaffold(body: Text('MY ADS')),
        ),
      ));
      await t.pumpAndSettle();
      return svc;
    }

    String tr(String k, {Object? n}) => SplashBuyTexts.of(k, 'uz_Cyrl', n: n);

    testWidgets('тушунтириш: ҳар очилишда, бир кунда битта, фақат республика (хабар); туман/вилоят танлови йўқ; «кўп тўлаган» йўқ',
        (t) async {
      var other = 0;
      await open(t, _FakeBuy(exclusive: true), onOther: () => other++);
      expect(find.text(tr('oneTitle')), findsOneWidget);
      expect(find.byKey(SplashAdPurchaseScreen.introKey), findsOneWidget);
      expect(find.text(tr('heroTitle')), findsOneWidget);
      // Эга 2026-12-14: 3,5 с — харидорга ҳам шу ёзилади («3,5 сония»; кичик белги «3,5 с»).
      expect(find.text(tr('heroSub', n: '3,5')), findsOneWidget, reason: 'сония — splash вақтидан (ягона манба)');
      expect(find.text('3,5 с'), findsOneWidget);
      expect(find.text(tr('stepOne')), findsOneWidget);
      expect(find.byKey(SplashAdPurchaseScreen.republicOnlyKey), findsOneWidget);
      expect(find.text(tr('republicOnly')), findsNWidgets(2));
      expect(find.text(tr('district')), findsNothing);
      expect(find.text(tr('region')), findsNothing);
      expect(find.text('Урганч'), findsNothing);
      expect(find.textContaining('кўпроқ кўрсатилади'), findsNothing);
      expect(find.textContaining('150 000'), findsOneWidget, reason: 'республика кунлик нархи');
      await t.tap(find.byKey(SplashAdPurchaseScreen.otherPlacesKey));
      expect(other, 1);
    });

    testWidgets('«Бошқа реклама жойлари ›» — фақат ҳавола берилганда (марказдан очилганда йўқ)', (t) async {
      await open(t, _FakeBuy(exclusive: true));
      expect(find.byKey(SplashAdPurchaseScreen.otherPlacesKey), findsNothing);
      expect(find.byKey(SplashAdPurchaseScreen.introKey), findsOneWidget);
    });

    testWidgets('бугун банд — бошланиш энг яқин бўш кунга ўтади; муддат ўзгарса ҳам; сўровда фақат republic', (t) async {
      final svc = _FakeBuy(exclusive: true)
        ..busy = const ['2026-11-28', '2026-11-29', '2026-12-02']
        ..suggestions = const {
          1: (startDay: '2026-11-30', endDay: '2026-11-30'),
          3: (startDay: '2026-12-03', endDay: '2026-12-05'),
        };
      await open(t, svc);
      expect(find.text('30.11.2026'), findsOneWidget);
      expect(find.byKey(SplashAdPurchaseScreen.freeNearestKey), findsNothing, reason: 'танланган кун бўш');
      await t.tap(find.text('3 кун'));
      await t.pump();
      expect(find.text('03.12.2026'), findsOneWidget, reason: '30.11–02.12 да 02.12 банд');
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(svc.quotes.single.startDay, '2026-12-03');
      expect(svc.quotes.single.areaLevel, 'republic');
      expect(svc.quotes.single.days, 3);
    });

    testWidgets('нарх сўровида кунлар банд — жадвал таклифи; рози бўлса янги кунлар билан ҳисоб ва тўлов', (t) async {
      final svc = _FakeBuy(exclusive: true, balance: 1000000)..quoteBusyOnce = (startDay: '2026-12-01', endDay: '2026-12-01');
      await open(t, svc);
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      expect(find.text(tr('scheduleTitle')), findsOneWidget);
      expect(find.text(tr('scheduleBody', n: '01.12.2026')), findsOneWidget);
      expect(find.byKey(SplashAdPurchaseScreen.payKey), findsNothing, reason: 'банд кунлар учун тўлов сўралмайди');
      await t.tap(find.byKey(SplashAdPurchaseScreen.scheduleAcceptKey));
      await t.pumpAndSettle();
      expect(svc.quotes.map((q) => q.startDay).toList(), ['2026-11-28', '2026-12-01']);
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      expect(svc.purchases.single.$1.startDay, '2026-12-01');
      expect(find.text('MY ADS'), findsOneWidget);
    });

    testWidgets('тўлов пайтида бошқа рекламачи олиб қўйди (SLOT_TAKEN) — иккинчига жадвал; рад этса тўлов қайта юборилмайди', (t) async {
      final svc = _FakeBuy(exclusive: true, balance: 1000000)..slotTakenOnce = (startDay: '2026-11-29', endDay: '2026-11-29');
      await open(t, svc);
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      expect(find.text(tr('scheduleBody', n: '29.11.2026')), findsOneWidget);
      await t.tap(find.text(tr('cancel')));
      await t.pumpAndSettle();
      expect(svc.purchases.length, 1);
      expect(svc.balance, 1000000, reason: 'пул ечилмади');
      expect(find.text('MY ADS'), findsNothing);
    });

    testWidgets('SLOT_TAKEN → рози → ўша clientRequestId билан янги кунларга тўлов', (t) async {
      final svc = _FakeBuy(exclusive: true, balance: 1000000)..slotTakenOnce = (startDay: '2026-11-29', endDay: '2026-11-29');
      await open(t, svc);
      await t.enterText(find.byKey(SplashAdPurchaseScreen.textKey), 'Нон');
      await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
      await t.pumpAndSettle();
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      await t.tap(find.byKey(SplashAdPurchaseScreen.scheduleAcceptKey));
      await t.pumpAndSettle();
      await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
      await t.pumpAndSettle();
      expect(svc.purchases.length, 2);
      expect(svc.purchases[1].$1.startDay, '2026-11-29');
      expect(svc.purchases[0].$1.clientRequestId, svc.purchases[1].$1.clientRequestId);
      expect(find.text('MY ADS'), findsOneWidget);
    });

    test('SplashAdPurchaseInfo.fromMap / rangeFree; SplashAdQuote таклифи', () {
      final i = SplashAdPurchaseInfo.fromMap(const {
        'available': true, 'exclusive': true, 'areaLevels': ['republic'], 'today': '2026-11-28',
        'busyDays': ['2026-11-28', '2026-12-01'],
        'suggestions': {'1': {'startDay': '2026-11-29', 'endDay': '2026-11-29'}, '7': null},
      });
      expect([i.exclusive, i.areaLevels], [true, ['republic']]);
      expect(i.suggestions[1], (startDay: '2026-11-29', endDay: '2026-11-29'));
      expect(i.suggestions.containsKey(7), isTrue);
      expect(i.suggestions[7], isNull);
      expect(i.rangeFree('2026-11-29', 2), isTrue);
      expect(i.rangeFree('2026-11-29', 3), isFalse, reason: '01.12 банд');
      expect(i.rangeFree('2026-11-28', 1), isFalse);
      // Эски сервер (майдонлар йўқ) — аввалгидек: ягона жой эмас, барча даражалар.
      final old = SplashAdPurchaseInfo.fromMap(const {'available': true});
      expect([old.exclusive, old.areaLevels, old.rangeFree('2026-11-28', 7)], [false, ['district', 'region', 'republic'], true]);
      final q = SplashAdQuote.fromMap(const {'amount': 1, 'slotFree': false, 'proposal': {'startDay': 'a', 'endDay': 'b'}});
      expect([q.slotFree, q.proposal], [false, (startDay: 'a', endDay: 'b')]);
      expect(SplashAdQuote.fromMap(const {'amount': 1}).slotFree, isNull);
    });
  });

  test('ягона жой: модерациядаги (liveOnPay) реклама — ҳолати сана бўйича; рад — rejected (эга 2026-12-01 «б»)', () {
    SplashAdOrderView v(String status) => SplashAdOrderView.fromMap({
          'orderId': 'o', 'status': status, 'days': 3, 'startDay': '2026-11-27', 'endDay': '2026-11-29', 'areaLevel': 'republic',
          'liveOnPay': true,
        });
    expect(v('pending').liveOnPay, isTrue);
    expect(MySplashAdsScreenStatus.of(v('pending'), '2026-11-28'), 'active');
    expect(MySplashAdsScreenStatus.of(v('pending'), '2026-11-26'), 'scheduled');
    expect(MySplashAdsScreenStatus.of(v('pending'), '2026-11-30'), 'ended');
    expect(MySplashAdsScreenStatus.of(v('rejected'), '2026-11-28'), 'rejected');
    expect(SplashAdOrderView.fromMap(const {'orderId': 'a'}).liveOnPay, isFalse);
  });

  group('«Менинг рекламаларим»', () {
    const base = SplashAdOrderView(orderId: 'o', status: 'approved', days: 3, startDay: '2026-11-27', endDay: '2026-11-29', areaLevel: 'district');
    test('ҳолат сана бўйича', () {
      String k(SplashAdOrderView o, String d) => MySplashAdsScreenStatus.of(o, d);
      expect(k(base, '2026-11-28'), 'active');
      expect(k(base, '2026-11-26'), 'scheduled');
      expect(k(base, '2026-11-30'), 'ended');
      expect(k(const SplashAdOrderView(orderId: 'o', status: 'pending', days: 1, startDay: '', endDay: '', areaLevel: ''), '2026-11-28'), 'pending');
      expect(k(const SplashAdOrderView(orderId: 'o', status: 'rejected', days: 1, startDay: '', endDay: '', areaLevel: ''), '2026-11-28'), 'rejected');
    });
  });
}
