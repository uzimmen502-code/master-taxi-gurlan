// «Реклама бериш» маркази ва тепа банер скриншотлари (эга 2026-11-29) — ҲАҚИҚИЙ виджетлар, сохта нархлар, ёруғ тема.
// Фақат `AVA_SCREENS=1` билан (оддий прогонда ўтказиб юборилади):
//   $env:AVA_SCREENS='1'; $env:AVA_SHOTS_DIR='<папка>'; flutter test test/features/ad_center/ad_center_shots_test.dart
// Натижа: <AVA_SHOTS_DIR ёки build/screens>/adc_*.png (375×812 dp, pixelRatio 2).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/ad_center/ad_center_screen.dart';
import 'package:ava_gurlan/features/ad_center/home_ticker_paid.dart';
import 'package:ava_gurlan/features/home/widgets/home_info_ticker.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_purchase_service.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

final _enabled = Platform.environment['AVA_SCREENS'] == '1';
final _dir = Platform.environment['AVA_SHOTS_DIR'] ?? 'build/screens';

class _Prices implements AdCenterPriceSource {
  @override
  Future<SplashAdPurchaseInfo> splashInfo(String placement) async => placement == AdPlacementIds.homeTopTicker
      ? const SplashAdPurchaseInfo(available: false)
      : const SplashAdPurchaseInfo(available: true, perDay: {'district': 20000, 'region': 60000, 'republic': 150000});

  @override
  Future<({Map<String, Map<int, int>> pricing, Map<String, num> scope})> tvPricing() async =>
      (pricing: <String, Map<int, int>>{}, scope: <String, num>{});
}

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    inter.addFont(Future.value(ByteData.view(File('assets/fonts/Inter-$w.ttf').readAsBytesSync().buffer)));
  }
  await inter.load();
  final root = Platform.environment['FLUTTER_ROOT'] ?? r'C:\develop\flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

class _Host extends StatelessWidget {
  const _Host({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

Future<void> _shoot(WidgetTester t, String name, Widget screen, {Future<void> Function(WidgetTester t)? before}) async {
  final key = GlobalKey();
  await t.binding.setSurfaceSize(const Size(375, 812));
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      locale: const Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
      supportedLocales: const [
        Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
        Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Latn'),
        Locale('ru'),
      ],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: _Host(child: screen),
    ),
  ));
  for (var i = 0; i < 20 && find.byType(_Host).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  await t.pump(const Duration(milliseconds: 500));
  if (before != null) await before(t);
  await t.pump(const Duration(milliseconds: 500));
  Directory(_dir).createSync(recursive: true);
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 2);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    if (_enabled) await _loadFonts();
  });

  for (final k in AdPlacementKind.values) {
    testWidgets('adc_center_${k.name}', (t) async {
      await _shoot(t, 'adc_center_${k.name}', AdCenterScreen(initial: k, prices: _Prices(), onOpen: (_) {}, onMyAds: () {}));
    }, skip: !_enabled);
  }

  testWidgets('adc_ticker_paid', (t) async {
    final now = DateTime.now();
    await _shoot(
      t,
      'adc_ticker_paid',
      Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: HomeInfoTicker(
              ads: const [],
              paidAds: [
                HomeTickerPaidAd(
                  id: 'x',
                  title: 'Гурлан нон уйи',
                  caption: 'Иссиқ нон ҳар куни 7:00 дан',
                  linkUrl: 'https://ava.uz',
                  startAt: now.subtract(const Duration(hours: 1)),
                  endAt: now.add(const Duration(days: 1)),
                ),
              ],
              onCta: () {},
            ),
          ),
        ),
      ),
      before: (t) async {
        await t.pump(HomeInfoTicker.textInterval);
        await t.pump(const Duration(seconds: 1));
      },
    );
  }, skip: !_enabled);
}
