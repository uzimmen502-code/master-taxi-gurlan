import 'package:ava_gurlan/core/widgets/app_launch_splash.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-13 («а» варианти): пуллик реклама бўлмаса splash илова тайёр бўлиши билан ёпилади
/// ([AppLaunchSplash.quickMinDuration] дан эрта эмас); пуллик реклама — аввалгидек аниқ 4 с.
void main() {
  Widget app({SplashAdLaunch? launch, ValueNotifier<bool>? ready, VoidCallback? onFinished}) => AppLaunchSplash(
        launch: launch,
        ready: ready,
        onFinished: onFinished,
        child: MaterialApp(
          home: ready == null ? const Text('HOME') : SplashReadySignal(ready: ready, child: const Text('HOME')),
        ),
      );

  const paidAd = SplashAd(id: 'p1', version: 1, text: {'uz_Cyrl': 'Пуллик'}, paid: true);
  const houseAd = SplashAd(id: 'h1', version: 1, text: {'uz_Cyrl': 'Намуна'}, house: true);

  testWidgets('реклама йўқ + илова тайёр — 800 мс да ёпилади (4 с эмас)', (t) async {
    final ready = ValueNotifier<bool>(false);
    var finished = 0;
    await t.pumpWidget(app(ready: ready, onFinished: () => finished++));
    await t.pump(); // уй чизилди → ready
    expect(ready.value, isTrue);
    expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
    await t.pump(AppLaunchSplash.quickMinDuration - const Duration(milliseconds: 50));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
    await t.pump(const Duration(milliseconds: 60));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
    expect(finished, 1);
    await t.pump(AppLaunchSplash.displayDuration);
    expect(finished, 1);
  });

  testWidgets('намуна (уй) реклама ҳам тез ёпилади', (t) async {
    final ready = ValueNotifier<bool>(false);
    await t.pumpWidget(app(launch: const SplashAdLaunch(ad: houseAd), ready: ready));
    await t.pump();
    await t.pump(AppLaunchSplash.quickMinDuration);
    expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
  });

  testWidgets('илова кеч тайёр бўлса — тайёр бўлган заҳоти ёпилади', (t) async {
    final ready = ValueNotifier<bool>(false);
    var finished = 0;
    await t.pumpWidget(AppLaunchSplash(
      ready: ready,
      onFinished: () => finished++,
      child: const MaterialApp(home: Text('HOME')),
    ));
    await t.pump(const Duration(seconds: 2));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
    ready.value = true;
    await t.pump();
    await t.pump();
    expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
    expect(finished, 1);
  });

  testWidgets('илова тайёр бўлмаса — захира: 4 с да ёпилади', (t) async {
    final ready = ValueNotifier<bool>(false);
    await t.pumpWidget(AppLaunchSplash(ready: ready, child: const MaterialApp(home: Text('HOME'))));
    await t.pump(AppLaunchSplash.displayDuration - const Duration(milliseconds: 1));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
  });

  testWidgets('пуллик реклама — илова тайёр бўлса ҳам аниқ 4 с', (t) async {
    final ready = ValueNotifier<bool>(false);
    final shown = <String>[];
    await t.pumpWidget(AppLaunchSplash(
      launch: const SplashAdLaunch(ad: paidAd),
      ready: ready,
      onShown: (a) => shown.add(a.id),
      child: MaterialApp(home: SplashReadySignal(ready: ready, child: const Text('HOME'))),
    ));
    await t.pump();
    expect(ready.value, isTrue);
    await t.pump(AppLaunchSplash.displayDuration - const Duration(milliseconds: 1));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1));
    expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
    expect(shown, ['p1']);
  });
}
