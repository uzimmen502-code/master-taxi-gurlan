// «AVA ҳамкори» скриншотлари (эга 2026-12-03) — ҲАҚИҚИЙ виджетлар, сохта маълумот, ёруғ тема.
// Фақат `AVA_SCREENS=1` билан:  $env:AVA_SCREENS='1'; flutter test test/features/supermarket/sm_partner_shots_test.dart
// Натижа: build/screens/smpr_*.png (375×812 dp, pixelRatio 2; админ — 1280×…).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partners_admin_tab.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show smDiskImageCache;
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_orders_screen.dart';
import 'package:ava_gurlan/features/courier/widgets/courier_order_tile.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_waitlist.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../wholesale/wholesale_orders_fakes.dart' show FakeGeo;
import 'sm_fixture.dart' show FakeSupermarketApi, smAccessFixture, smOffersFixture, smTaxonomyFixture;
import 'sm_partner_fakes.dart';

final _enabled = Platform.environment['AVA_SCREENS'] == '1';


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

Future<void> _shoot(WidgetTester t, String name, Widget screen,
    {Size size = const Size(375, 812), List<Object> stops = const ['top'], Future<void> Function(WidgetTester t)? before}) async {
  final key = GlobalKey();
  await t.binding.setSurfaceSize(size);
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
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24)), child: child!),
      home: _Host(child: screen),
    ),
  ));
  for (var i = 0; i < 20 && find.byType(_Host).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await t.pump(const Duration(milliseconds: 200));
  }
  if (before != null) await before(t);
  await t.pump(const Duration(milliseconds: 500));
  Directory('build/screens').createSync(recursive: true);
  for (final stop in stops) {
    final scrollables = find.byType(Scrollable);
    if (stop != 'top' && scrollables.evaluate().isNotEmpty) {
      final st = t.stateList<ScrollableState>(scrollables).firstWhere((s) => s.position.axis == Axis.vertical,
          orElse: () => t.state<ScrollableState>(scrollables.first));
      final pos = st.position;
      final target = stop == 'bottom' ? pos.maxScrollExtent : (stop as num).toDouble();
      pos.jumpTo(target.clamp(0.0, pos.maxScrollExtent));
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
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await t.binding.setSurfaceSize(null);
}

void main() {
  setUpAll(() async {
    if (!_enabled) return;
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    smDiskImageCache = false; // path_provider плагини тестда йўқ
    await _loadFonts();
  });

  testWidgets('smpr_home_banner', (t) async {
    const access = SmAccess(allowed: true, feePercent: 2, regionId: 'xorazm');
    final c = SupermarketController(api: FakeSupermarketApi(access: access))..setCatalogForTest(kSmprTaxonomy, const [], access: access);
    await _shoot(t, 'smpr_home_banner', SupermarketHomeScreen(controller: c), stops: const ['bottom']);
  }, skip: !_enabled);

  // Эга 2026-12-03: бош экран янги кўриниши (йўналишлар, категориялар, «Бугунги нархлар», ҳамкор, қайта харид/ҳафталик).
  testWidgets('sm_home_v2', (t) async {
    final c = SupermarketController(api: FakeSupermarketApi(access: smAccessFixture))
      ..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
    await _shoot(t, 'sm_home_v2', SupermarketHomeScreen(controller: c), stops: const ['top', 'bottom']);
  }, skip: !_enabled);

  testWidgets('smpr_register', (t) async {
    await _shoot(
      t,
      'smpr_register',
      SmPartnerRegisterScreen(service: FakeSmPartnerService(), loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo()),
      stops: const [0, 560, 'bottom'],
      before: (t) async {
        await t.tap(find.byKey(const ValueKey('smpr_legal_farm')));
        await t.scrollUntilVisible(find.byKey(const ValueKey('smpr_dir_food')), 200, scrollable: find.byType(Scrollable).first);
        await t.tap(find.byKey(const ValueKey('smpr_dir_food')));
        await t.scrollUntilVisible(find.byKey(const ValueKey('smpr_accept')), 200, scrollable: find.byType(Scrollable).first);
        await t.tap(find.byKey(const ValueKey('smpr_accept')));
        await t.pump();
      },
    );
  }, skip: !_enabled);

  testWidgets('smpr_register_errors', (t) async {
    await _shoot(
      t,
      'smpr_register_errors',
      SmPartnerRegisterScreen(
          service: FakeSmPartnerService(prefill: const {}), loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo()),
      stops: const [0, 'bottom'],
      before: (t) async {
        await t.scrollUntilVisible(find.byKey(const ValueKey('smpr_submit')), 300, scrollable: find.byType(Scrollable).first);
        await t.tap(find.byKey(const ValueKey('smpr_submit')));
        await t.pump();
      },
    );
  }, skip: !_enabled);

  testWidgets('smpr_join', (t) async {
    await _shoot(t, 'smpr_join', SmPartnerScreen(service: FakeSmPartnerService(), loadTaxonomy: () async => kSmprTaxonomy));
  }, skip: !_enabled);

  testWidgets('smpr_cabinet', (t) async {
    await _shoot(t, 'smpr_cabinet',
        SmPartnerScreen(service: FakeSmPartnerService(state: 'active', supermarketOpen: false), loadTaxonomy: () async => kSmprTaxonomy));
  }, skip: !_enabled);

  testWidgets('smpr_admin', (t) async {
    await _shoot(t, 'smpr_admin', Scaffold(body: SmPartnersAdminTab(service: FakeSmAdminService())),
        size: const Size(1280, 1500));
  }, skip: !_enabled);

  testWidgets('smpo_orders', (t) async {
    await _shoot(t, 'smpo_orders', SmPartnerOrdersScreen(service: FakeSmPartnerService(state: 'active')));
  }, skip: !_enabled);

  testWidgets('smpo_courier_tile', (t) async {
    const order = OrderModel(
      id: 'ordA1', type: 'platform', subtype: 'supermarket', total: 58000, status: 'ready', userName: 'Дилноза',
      address: 'Навоий МФЙ, Мустақиллик к., 12', items: [],
      pickups: [
        OrderPickup(label: 'Олтин Шоли ф/х', address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39, itemsCount: 2),
        OrderPickup(label: 'Маиший маҳсулотлар дўкони', address: 'Урганч, Ал-Хоразмий 7', lat: 41.55, lng: 60.63, itemsCount: 1),
      ],
    );
    await _shoot(t, 'smpo_courier_tile', Scaffold(
      appBar: AppBar(title: const Text('Курьер')),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: CourierOrderTile(
          order: order, index: 0, isDone: false, isCurrent: true,
          onPicked: () async {}, onArrived: () async {}, onPayment: (_) async => <String, dynamic>{}, onFinalizeRoute: () async {},
        ),
      ),
    ));
  }, skip: !_enabled);

  testWidgets('smpo_weigh_dialog', (t) async {
    final svc = FakeSmPartnerService(state: 'active')
      ..orders = [
        SmPartnerOrder.fromMap({
          'orderId': 'ordA1', 'no': 'ABC123', 'status': 'new', 'ready': false, 'partsTotal': 2,
          'lines': [
            {'productId': 'ps_l5', 'name': 'Гуруч Лазер', 'qty': 5, 'unit': 'кг'},
            {'productId': 'ps_kart', 'name': 'Картошка', 'qty': 3, 'unit': 'кг', 'weighed': true, 'maxQty': 3.3},
          ],
        }),
      ];
    await _shoot(t, 'smpo_weigh_dialog', SmPartnerOrdersScreen(service: svc), before: (t) async {
      await t.tap(find.byKey(const ValueKey('smpo_ready_ordA1')));
      await t.pumpAndSettle();
    });
  }, skip: !_enabled);

  testWidgets('smw_dialog', (t) async {
    await _shoot(t, 'smw_dialog', Scaffold(
      appBar: AppBar(title: const Text('Гуруч Лазер')),
      body: const Center(child: Padding(padding: EdgeInsets.all(16), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Ҳозир мавжуд эмас', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.red)),
        SmNotifyWhenBackButton(productId: 'ps_demo'),
      ]))),
    ), before: (t) async {
      await t.tap(find.byKey(const ValueKey('sm_wait_ps_demo')));
      await t.pumpAndSettle();
    });
  }, skip: !_enabled);
}
