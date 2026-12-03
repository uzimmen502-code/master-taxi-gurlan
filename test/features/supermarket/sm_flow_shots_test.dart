// Эга 2026-12-03 экранма-экран муҳокама — янги экранлар суратлари (эгага кўрсатиш учун).
// Натижа: build/screens/smflow_*.png (375×812 dp, pixelRatio 2).
//   flutter test test/features/supermarket/sm_flow_shots_test.dart --name <ном>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/courier/widgets/courier_sm_handover.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_address_book.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_order_placed_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_delivery_code.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_order_progress_view.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:ava_gurlan/models/user_address.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

class _Host extends StatelessWidget {
  const _Host({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class _Book extends SmAddressBook {
  @override
  Future<({List<SmSavedAddress> saved, UserAddress? profile})> load() async => (
        saved: const [
          SmSavedAddress(districtId: 'gurlan', regionId: 'xorazm', districtLabel: 'Гурлан', mahalla: 'Навоий МФЙ', street: 'Мустақиллик', house: '12', phone: '+998 90 123 45 67', lat: 41.84, lng: 60.39),
          SmSavedAddress(districtId: 'gurlan', regionId: 'xorazm', districtLabel: 'Гурлан', mahalla: 'Бўстон МФЙ', street: 'Амир Темур', house: '5', lat: 41.85, lng: 60.40),
        ],
        profile: null,
      );
}

Future<void> _shoot(WidgetTester t, String name, Widget screen, {List<Object> stops = const ['top']}) async {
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
  for (var i = 0; i < 100 && find.byType(_Host).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump(const Duration(milliseconds: 200));
  }
  Directory('build/screens').createSync(recursive: true);
  for (final stop in stops) {
    final scrollables = find.byType(Scrollable);
    if (stop != 'top' && scrollables.evaluate().isNotEmpty) {
      final st = t.stateList<ScrollableState>(scrollables).firstWhere((s) => s.position.axis == Axis.vertical,
          orElse: () => t.state<ScrollableState>(scrollables.first));
      final pos = st.position;
      pos.jumpTo((stop == 'bottom' ? pos.maxScrollExtent : (stop as num).toDouble()).clamp(0.0, pos.maxScrollExtent));
      await t.pump(const Duration(milliseconds: 300));
    }
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final suffix = stops.length == 1 ? '' : '_$stop';
    await t.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('build/screens/$name$suffix.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  await t.pumpWidget(const SizedBox());
  await t.binding.setSurfaceSize(null);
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

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '998901234567'}));

  testWidgets('checkout', (t) async {
    final c = SupermarketController(api: FakeSupermarketApi())
      ..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture, cart: SmCart.empty.add('o_red_cheap', 2000).add('p1', 3000));
    c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан', regionLabel: 'Хоразм');
    await _shoot(t, 'smflow_checkout', SmCheckoutScreen(controller: c, balance: Stream.value(500000), incentive: Stream.value(0), addressBook: _Book()),
        stops: const ['top', 'bottom']);
  });

  testWidgets('placed', (t) async {
    await _shoot(
      t,
      'smflow_placed',
      SmOrderPlacedScreen(
        result: const SmPlaceResult(orderId: 'Xy7Kq24F7A21', goodsTotal: 28000, fee: 560, hold: 29760, weighHold: 1200),
        lines: const [
          SmPlacedLine(name: 'Пиёз қизил', qtyText: '2 кг × 5 000 сўм', total: 10000, weighed: true),
          SmPlacedLine(name: 'Картошка', qtyText: '3 кг × 6 000 сўм', total: 18000, weighed: true),
        ],
        weighHoldPercent: 10,
        onContinue: () {},
      ),
      stops: const ['top', 'bottom'],
    );
  });

  testWidgets('code', (t) async {
    await _shoot(
      t,
      'smflow_order_code',
      Scaffold(
        appBar: AppBar(title: const Text('AVA Супермаркет')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          const SmOrderProgressView(status: 'in_delivery', fulfillmentStatus: 'courier_picked'),
          const SizedBox(height: 8),
          SmDeliveryCodeCard(orderId: 'o', loader: (_) async => '482913'),
        ]),
      ),
    );
  });

  testWidgets('courier', (t) async {
    await _shoot(
      t,
      'smflow_courier_code',
      Scaffold(
        body: Builder(builder: (ctx) {
          return Center(child: CourierHandoverCodeDialog(codeRequired: true, onSubmit: (_) async => null));
        }),
      ),
    );
  });

  testWidgets('partner_offer', (t) async {
    await _shoot(
      t,
      'smflow_partner_offer_tile',
      Scaffold(
        appBar: AppBar(title: const Text('Маҳсулот қўшиш')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          SmPartnerOfferTile(loadState: () async => 'none'),
        ]),
      ),
    );
  });
}
