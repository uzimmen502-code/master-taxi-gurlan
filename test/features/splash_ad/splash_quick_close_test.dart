import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ava_gurlan/core/theme/ava_tokens.dart';
import 'package:ava_gurlan/core/widgets/app_launch_splash.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-13 («а» варианти): реклама расми бўлмаса splash илова тайёр бўлиши билан ёпилади
/// ([AppLaunchSplash.quickMinDuration] дан эрта эмас).
/// Эга 2026-12-14: реклама РАСМИ (намуна ҳам, пуллик ҳам) расм чизилган пайтдан аниқ 3,5 с туради, кейин илова тайёр
/// бўлса ёпилади, тайёр бўлмаса — тайёр бўлгунча кутади; расм чизилмаса кўрсатиш ёзилмайди.
void main() {
  Widget app({
    SplashAdLaunch? launch,
    ValueNotifier<bool>? ready,
    VoidCallback? onFinished,
    ValueChanged<SplashAd>? onShown,
    VoidCallback? onAdvertise,
    bool signal = true,
  }) =>
      AppLaunchSplash(
        launch: launch,
        ready: ready,
        onFinished: onFinished,
        onShown: onShown,
        onAdvertise: onAdvertise,
        child: MaterialApp(
          home: ready == null || !signal ? const Text('HOME') : SplashReadySignal(ready: ready, child: const Text('HOME')),
        ),
      );

  const paidAd = SplashAd(id: 'p1', version: 1, text: {'uz_Cyrl': 'Пуллик'}, paid: true);
  const houseAd = SplashAd(id: 'h1', version: 1, text: {'uz_Cyrl': 'Намуна'}, house: true);
  // 1×1 PNG. Ҳар тест ўз нусхасини олади — ImageCache калити (MemoryImage) байтлар нусхаси бўйича.
  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');
  Uint8List freshPng() => Uint8List.fromList(png);

  Finder overlay() => find.byKey(AppLaunchSplash.overlayKey);
  RawImage rawImage(WidgetTester t) =>
      t.widget<RawImage>(find.descendant(of: find.byKey(AppLaunchSplash.imageKey), matching: find.byType(RawImage)));

  group('расм йўқ — тез ёпилиш (эга 2026-12-13)', () {
    testWidgets('реклама йўқ + илова тайёр — 800 мс да ёпилади (3,5 с эмас)', (t) async {
      final ready = ValueNotifier<bool>(false);
      var finished = 0;
      await t.pumpWidget(app(ready: ready, onFinished: () => finished++));
      await t.pump(); // уй чизилди → ready
      expect(ready.value, isTrue);
      expect(overlay(), findsOneWidget);
      await t.pump(AppLaunchSplash.quickMinDuration - const Duration(milliseconds: 50));
      expect(overlay(), findsOneWidget);
      await t.pump(const Duration(milliseconds: 60));
      expect(overlay(), findsNothing);
      expect(finished, 1);
      await t.pump(AppLaunchSplash.displayDuration);
      expect(finished, 1);
    });

    testWidgets('намуна (уй) реклама РАСМСИЗ (матн) — тез ёпилади', (t) async {
      final ready = ValueNotifier<bool>(false);
      await t.pumpWidget(app(launch: const SplashAdLaunch(ad: houseAd), ready: ready));
      await t.pump();
      await t.pump(AppLaunchSplash.quickMinDuration);
      expect(overlay(), findsNothing);
    });

    testWidgets('илова кеч тайёр бўлса — тайёр бўлган заҳоти ёпилади', (t) async {
      final ready = ValueNotifier<bool>(false);
      var finished = 0;
      await t.pumpWidget(app(ready: ready, onFinished: () => finished++, signal: false));
      await t.pump(const Duration(seconds: 2));
      expect(overlay(), findsOneWidget);
      ready.value = true;
      await t.pump();
      await t.pump();
      expect(overlay(), findsNothing);
      expect(finished, 1);
    });

    testWidgets('илова тайёр бўлмаса — splash очиқ қолади (ярим илова кўрсатилмайди, захира ёпилиш йўқ)', (t) async {
      final ready = ValueNotifier<bool>(false);
      await t.pumpWidget(app(ready: ready, signal: false));
      await t.pump(const Duration(seconds: 30));
      expect(overlay(), findsOneWidget);
      ready.value = true;
      await t.pump();
      expect(overlay(), findsNothing);
    });

    testWidgets('илова тайёр бўлмасдан босилди — эслаб қолинади, тайёр бўлгач «Реклама бериш»', (t) async {
      final ready = ValueNotifier<bool>(false);
      var adv = 0, finished = 0;
      await t.pumpWidget(app(ready: ready, signal: false, onAdvertise: () => adv++, onFinished: () => finished++));
      await t.tap(find.byKey(AppLaunchSplash.tapAreaKey));
      await t.pump();
      expect([adv, finished], [0, 0]);
      expect(overlay(), findsOneWidget);
      ready.value = true;
      await t.pump();
      expect([adv, finished], [1, 1]);
      expect(overlay(), findsNothing);
    });

    testWidgets('пуллик МАТНЛИ реклама — биринчи кадрдан 3,5 с (илова тайёр бўлса ҳам), кўрсатиш бир марта', (t) async {
      final ready = ValueNotifier<bool>(false);
      final shown = <String>[];
      await t.pumpWidget(app(launch: const SplashAdLaunch(ad: paidAd), ready: ready, onShown: (a) => shown.add(a.id)));
      await t.pump();
      expect(ready.value, isTrue);
      await t.pump(AppLaunchSplash.displayDuration - const Duration(milliseconds: 1));
      expect(overlay(), findsOneWidget);
      await t.pump(const Duration(milliseconds: 1));
      expect(overlay(), findsNothing);
      expect(shown, ['p1']);
    });
  });

  group('реклама РАСМИ — чизилгандан аниқ 3,5 с (эга 2026-12-14)', () {
    test('ягона константа: 3,5 с; матнда «3,5» (3 тил — ўнлик вергул)', () {
      expect(AppLaunchSplash.displayDuration, const Duration(milliseconds: 3500));
      expect(AppLaunchSplash.displaySecondsLabel, '3,5');
      expect(AppLaunchSplash.secondsLabel(const Duration(seconds: 4)), '4');
      expect(AppLaunchSplash.secondsLabel(const Duration(milliseconds: 2500)), '2,5');
    });

    for (final ad in [
      const SplashAd(id: 'ava_house_republic', version: 1, imageUrl: 'https://x/h.webp', house: true),
      const SplashAd(id: 'paid1', version: 1, imageUrl: 'https://x/p.webp', paid: true),
    ]) {
      testWidgets('${ad.house ? 'намуна' : 'пуллик'}: кешдаги расм БИРИНЧИ кадрда, 3,5 с, кейин ёпилади; кўрсатиш 1 марта',
          (t) async {
        final bytes = freshPng();
        // main(): маҳаллий байтлар олдиндан декодланади (тармоқ йўқ).
        expect(await t.runAsync(() => AppLaunchSplash.warmUpImage(bytes)), isTrue);
        final ready = ValueNotifier<bool>(false);
        final shown = <String>[];
        var finished = 0;
        await t.pumpWidget(app(
          launch: SplashAdLaunch(ad: ad, imageBytes: bytes),
          ready: ready,
          onShown: (a) => shown.add(a.id),
          onFinished: () => finished++,
        ));
        // Биринчи кадр: расм чизилган ва кўрсатиш ёзилган; уй ҳам тайёр.
        expect(rawImage(t).image, isNotNull);
        expect(shown, [ad.id]);
        expect(ready.value, isTrue);
        await t.pump(AppLaunchSplash.displayDuration - const Duration(milliseconds: 1));
        expect(overlay(), findsOneWidget, reason: 'илова тайёр, лекин 3,5 с тўлмаган');
        await t.pump(const Duration(milliseconds: 1));
        expect(overlay(), findsNothing);
        expect(finished, 1);
        expect(shown, [ad.id], reason: 'бир марта');
      });
    }

    testWidgets('3,5 с да илова ҳали тайёр эмас — тайёр бўлгунча кутади, кейин дарҳол ёпилади', (t) async {
      final bytes = freshPng();
      await t.runAsync(() => AppLaunchSplash.warmUpImage(bytes));
      final ready = ValueNotifier<bool>(false);
      var finished = 0;
      await t.pumpWidget(app(
        launch: SplashAdLaunch(ad: houseAd, imageBytes: bytes),
        ready: ready,
        signal: false,
        onFinished: () => finished++,
      ));
      await t.pump(AppLaunchSplash.displayDuration + const Duration(seconds: 10));
      expect(overlay(), findsOneWidget);
      expect(finished, 0);
      ready.value = true;
      await t.pump();
      expect(overlay(), findsNothing);
      expect(finished, 1);
    });

    testWidgets('вақт расм ЧИЗИЛГАНДАН бошланади (декодлаш кечикса — ўшандан 3,5 с)', (t) async {
      final bytes = freshPng();
      final ready = ValueNotifier<bool>(false);
      final shown = <String>[];
      await t.pumpWidget(app(launch: SplashAdLaunch(ad: houseAd, imageBytes: bytes), ready: ready, onShown: (a) => shown.add(a.id)));
      await t.pump(const Duration(seconds: 1));
      expect(rawImage(t).image, isNull, reason: 'олдиндан декодланмаган — ҳали чизилмаган');
      expect(shown, isEmpty);
      // Декодлаш тугайди (ҳақиқий вақт; сохта соат жойида), расм кейинги кадрда чизилади.
      for (var i = 0; i < 50 && rawImage(t).image == null; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      await t.pump();
      expect(rawImage(t).image, isNotNull);
      expect(shown, ['h1']);
      await t.pump(AppLaunchSplash.displayDuration - const Duration(milliseconds: 20));
      expect(overlay(), findsOneWidget, reason: 'биринчи кадрдан 4,5 с ўтди, лекин расм чизилганидан 3,5 с эмас');
      await t.pump(const Duration(milliseconds: 40));
      expect(overlay(), findsNothing);
    });

    testWidgets('расм декодланмади (бузилган файл) — кўрсатиш ЁЗИЛМАЙДИ, расмсиз ҳолатдек тез ёпилади', (t) async {
      final bad = Uint8List.fromList(const [0, 1, 2, 3, 4, 5, 6, 7]);
      expect(await t.runAsync(() => AppLaunchSplash.warmUpImage(bad)), isFalse);
      final ready = ValueNotifier<bool>(false);
      final shown = <String>[];
      await t.pumpWidget(app(launch: SplashAdLaunch(ad: houseAd, imageBytes: bad), ready: ready, onShown: (a) => shown.add(a.id)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
      await t.pump(AppLaunchSplash.quickMinDuration + const Duration(milliseconds: 50));
      expect(overlay(), findsNothing);
      expect(shown, isEmpty);
    });

    testWidgets('расм чизилмасдан splash ёпилса (босилди) — кўрсатиш ёзилмайди', (t) async {
      final bytes = freshPng();
      final shown = <String>[];
      var adv = 0;
      await t.pumpWidget(app(
        launch: SplashAdLaunch(ad: houseAd, imageBytes: bytes),
        onShown: (a) => shown.add(a.id),
        onAdvertise: () => adv++,
      ));
      expect(rawImage(t).image, isNull);
      await t.tap(find.byKey(AppLaunchSplash.tapAreaKey));
      await t.pump();
      expect(adv, 1);
      expect(overlay(), findsNothing);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
      expect(shown, isEmpty);
    });
  });

  group('main() тартиби (эга 2026-12-14: splash тез очилсин)', () {
    final src = File('lib/main.dart').readAsStringSync();
    final mainBody = src.substring(src.indexOf('void main() async {'), src.indexOf('runApp(_AppLaunchRoot('));

    test("runApp'дан олдин Firebase, App Check ва сервер (GeoContext.load) КУТИЛМАЙДИ — фақат маҳаллий кеш", () {
      for (final blocked in [
        'await Firebase.initializeApp',
        'await AppCheckBootstrap.activate',
        'await GeoContext.load()',
        'syncActiveModules',
      ]) {
        expect(mainBody.contains(blocked), isFalse, reason: blocked);
      }
      // Эга 2026-12-15 (тезлик аудити, 2-тўлқин): иккала маҳаллий кеш параллел кутилади, Stage A улардан кейин.
      expect(mainBody.contains('await Future.wait<void>([ServiceConfigHolder.loadCacheOnly(), GeoContext.loadLocal()]);'),
          isTrue);
      expect(mainBody.indexOf('GeoContext.loadLocal()'), lessThan(mainBody.indexOf('_bootstrap(prefs)')));
      expect(mainBody.contains('SplashAdCache.instance'), isTrue);
      expect(mainBody.contains('AppLaunchSplash.warmUpImage('), isTrue);
      expect(mainBody.contains('.timeout(AppLaunchSplash.warmUpBudget'), isTrue);
      // Stage A (Firebase) splash кешини ўқишдан ва расм декодлашидан ОЛДИН бошланади — параллел.
      expect(mainBody.indexOf('_bootstrap(prefs)'), lessThan(mainBody.indexOf('SplashAdCache.instance')));
      expect(mainBody.indexOf('_bootstrap(prefs)'), lessThan(mainBody.indexOf('AppLaunchSplash.warmUpImage(')));
      // Тил файли — фон isolate'да, кутилмайди, MaterialApp'дан олдин бошланади.
      expect(mainBody.contains('AppLocalizations.preload(initialLocale);'), isTrue);
      expect(mainBody.contains('await AppLocalizations'), isFalse);
    });

    test('native launch экран (Android) — Flutter splash билан бир ранг (оқ/қора «тирқиш» йўқ)', () {
      const res = 'android/app/src/main/res';
      final colors = File('$res/values/colors.xml').readAsStringSync();
      final hex = RegExp(r'name="splash_bg">#([0-9A-Fa-f]{6})<').firstMatch(colors)!.group(1)!;
      expect(0xFF000000 | int.parse(hex, radix: 16), AvaLight.brand.toARGB32());
      expect(File('$res/drawable/launch_background.xml').readAsStringSync(), contains('@color/splash_bg'));
      for (final dir in ['values', 'values-night', 'values-v31', 'values-night-v31']) {
        final s = File('$res/$dir/styles.xml').readAsStringSync();
        expect(s, contains('<item name="android:windowBackground">@drawable/launch_background</item>'), reason: dir);
        expect(s, contains('<item name="android:windowBackground">@color/splash_bg</item>'), reason: '$dir NormalTheme');
        if (dir.endsWith('v31')) expect(s, contains('windowSplashScreenBackground">@color/splash_bg'), reason: dir);
      }
    });

    test("Stage A: App Check — Firebase'дан кейин, Firestore созламасидан олдин; фаол туман сервери — чегара билан", () {
      final boot = src.substring(src.indexOf('Future<_AppBoot> _bootstrap('), src.indexOf('class _AppLaunchRoot '));
      final fb = boot.indexOf('await Firebase.initializeApp');
      final ac = boot.indexOf('await AppCheckBootstrap.activate();');
      final fs = boot.indexOf('FirebaseFirestore.instance.settings');
      final geo = boot.indexOf('await GeoContext.syncActiveModules().timeout(_kGeoSyncBudget');
      expect([fb, ac, fs, geo].every((i) => i >= 0), isTrue);
      expect(fb < ac && ac < fs && fs < geo, isTrue);
      expect(boot.contains('HomeCardHints.load()') && boot.contains('HolidayCatalogCache.restore()'), isTrue);
      expect(boot.contains('AppVersionGate.loadCacheOnly()'), isTrue);
    });
  });
}
