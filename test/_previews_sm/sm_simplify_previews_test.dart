// Эга 2026-12-08 («аввал кўриниш, кейин тестлар»): SM ҳамкор томони соддалаштириш — ҲАҚИҚИЙ виджетлар, сохта маълумот,
// Firebase'сиз. Суратлар эга тасдиқлаши учун:
//   $env:AVA_SCREENS='1'; flutter test test/_previews_sm/sm_simplify_previews_test.dart
// Натижа: test/_previews_sm/*.png (телефон 375 dp, админ 1280 dp; pixelRatio 2 / 1).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/widgets/product_video_stage_bar.dart' show AdminProductVideoService;
import 'package:ava_gurlan/features/admin_web/widgets/sm_feed_clips_panel.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart' show SmAccess;
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart' show SmOffer;
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_detail_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_markup_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_cabinet.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show smDiskImageCache;
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/supermarket/sm_fixture.dart';
import '../features/supermarket/sm_partner_fakes.dart';
import '../features/wholesale/wholesale_orders_fakes.dart' show FakeGeo;

final _enabled = Platform.environment['AVA_SCREENS'] == '1';
const _out = 'test/_previews_sm';

Map<String, String> _n(String c, [String? l, String? r]) => {'uz_Cyrl': c, 'uz_Latn': l ?? c, 'ru': r ?? c};

final _tx = SmTaxonomy.fromMap({
  'version': 9,
  'departments': [
    {'id': 'food', 'order': 1, 'names': _n('Озиқ-овқат'), 'categoryIds': ['grains', 'dairy']},
  ],
  'categories': [
    {
      'id': 'grains',
      'order': 1,
      'names': _n('Ёрма ва дон'),
      'groups': [
        {
          'id': 'rice',
          'order': 1,
          'names': _n('Гуруч', 'Guruç', 'Рис'),
          'unit': 'kg',
          'step': 1,
          'varieties': [
            {'id': 'lazer', 'names': _n('Лазер', 'Lazer', 'Лазер')},
            {'id': 'lazer_oq', 'names': _n('Лазер оқ', 'Lazer oq', 'Лазер белый')},
            {'id': 'kenja', 'names': _n('Кенжа', 'Kenja', 'Кенжа')},
            {'id': 'devzira', 'names': _n('Девзира', 'Devzira', 'Девзира')},
          ],
          'attrs': [
            {'key': 'grain', 'names': _n('Дон шакли'), 'type': 'select', 'required': true, 'options': [
              {'id': 'long', 'names': _n('Узун')},
              {'id': 'round', 'names': _n('Юмалоқ')},
            ]},
            {'key': 'grown_area', 'names': _n('Етиштирилган жойи'), 'type': 'text'},
          ],
        },
        {'id': 'flour', 'order': 2, 'names': _n('Ун', 'Un', 'Мука'), 'unit': 'kg', 'step': 1},
      ],
    },
    {
      'id': 'dairy',
      'order': 2,
      'names': _n('Сут маҳсулотлари'),
      'groups': [
        {'id': 'milk', 'order': 1, 'names': _n('Сут', 'Sut', 'Молоко'), 'unit': 'l', 'step': 1},
      ],
    },
  ],
});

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

typedef _Step = (String, Future<void> Function(WidgetTester t)?, double?);

Future<void> _shoot(WidgetTester t, Widget screen, List<_Step> steps, {Size size = const Size(375, 812), double ratio = 2}) async {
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
  for (var i = 0; i < 40 && find.byType(_Host).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await t.pump(const Duration(milliseconds: 200));
  }
  Directory(_out).createSync(recursive: true);
  for (final (name, before, scroll) in steps) {
    if (before != null) await before(t);
    await t.pump(const Duration(milliseconds: 400));
    if (scroll != null) {
      final st = t.stateList<ScrollableState>(find.byType(Scrollable)).lastWhere((s) => s.position.axis == Axis.vertical);
      st.position.jumpTo(scroll.clamp(0.0, st.position.maxScrollExtent));
      await t.pump(const Duration(milliseconds: 300));
    }
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: ratio);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  await t.pumpWidget(const SizedBox());
  await t.binding.setSurfaceSize(null);
}

Future<void> _type(WidgetTester t, String key, String text) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.enterText(f, text);
  await t.pump();
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

SmPartnerOffer _offer(String sku, String name, int price, num stock, {String mod = 'approved', String reason = '', String ps = 'active'}) =>
    SmPartnerOffer(
      productId: 'p_$sku',
      sku: sku,
      name: name,
      price: price,
      groupId: 'rice',
      stock: stock,
      unit: 'kg',
      moderation: mod,
      moderationReason: reason,
      partnerStatus: ps,
      status: stock > 0 ? 'active' : 'out_of_stock',
    );

class _CabinetSvc extends FakeSmPartnerService {
  _CabinetSvc() : super(state: 'active');

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    final r = await super.registration(districtId: districtId, businessId: businessId);
    return SmPartnerRegInfo(
      offerVersion: r.offerVersion,
      text: r.text,
      state: r.state,
      partner: {...?r.partner, 'stir': '305123456'},
      prefill: r.prefill,
      supermarketOpen: r.supermarketOpen,
      rates: r.rates,
      newerOfferAvailable: true,
    );
  }

  @override
  Future<List<SmPartnerOffer>> myOffers() async => [
        _offer('a1', 'Гуруч Лазер', 18000, 120),
        _offer('a2', 'Гуруч Девзира', 32000, 40, mod: 'pending'),
        _offer('a3', 'Гуруч Кенжа', 16000, 0),
        _offer('a4', 'Ун 1-нав', 7000, 30, mod: 'rejected', reason: 'Расм аниқ эмас'),
      ];
}

final _marketPicks = [
  const SmMarketPick(id: 'm1', source: 'market', title: 'Гуруч Лазер, 25 кг қоп', price: 450000),
  const SmMarketPick(id: 'm2', source: 'market', title: 'Девзира гуруч, янги ҳосил', price: 32000),
  const SmMarketPick(id: 'w1', source: 'wholesale', title: 'Ун «Олтин бошоқ» 50 кг', price: 310000),
  const SmMarketPick(id: 'w2', source: 'wholesale', title: 'Пахта ёғи 5 л', price: 98000),
];

class _AdminFake extends AdminSupermarketService {
  Map<String, String> n(String c, String l, String r) => {'uz_Cyrl': c, 'uz_Latn': l, 'ru': r};

  static Map<String, dynamic> _row(String id, String name, String g, String c, int p, int bps, String lvl, String seller) => {
        'productId': id, 'name': name, 'groupId': g, 'categoryId': c, 'unit': 'kg', 'weighed': false, 'partnerPrice': p,
        'markupBps': bps, 'markupLevel': lvl, 'markupAmount': 0, 'finalPrice': smMarkupPreviewPrice(p, bps), 'stale': false,
        'sellerKey': seller,
      };

  @override
  Future<Map<String, dynamic>> getSmMarkup() async => {
        'markup': {'version': 4, 'products': <String, int>{}, 'groups': {'rice': 300}, 'categories': <String, int>{}},
        'maxBps': 10000,
        'categories': [
          {'id': 'grains', 'names': n('Ёрма ва дон', 'Yorma va don', 'Крупы'), 'groups': [
            {'id': 'rice', 'names': n('Гуруч', 'Guruç', 'Рис')},
          ]},
        ],
        'products': [
          _row('p1', 'Гуруч Лазер', 'rice', 'grains', 18000, 300, 'group', 'u1'),
          _row('p2', 'Гуруч Девзира', 'rice', 'grains', 32000, 300, 'group', 'u1'),
          _row('p3', 'Гуруч Кенжа', 'rice', 'grains', 16000, 300, 'group', 'u2'),
        ],
      };

  @override
  Future<Map<String, dynamic>> listSmSellers({String? cursor, String? query}) async => {
        'sellers': [
          {'uid': '998901234567', 'sellerKey': 'u1', 'name': 'Олтин Шоли ф/х', 'legalForm': 'farm', 'districtId': 'gurlan', 'districtName': 'Гурлан', 'phoneLast4': '4567',
            'productsCount': 2, 'ordersCount': 14, 'status': 'active', 'markupPct': null},
          {'uid': '998909990012', 'sellerKey': 'u2', 'name': 'Хоразм савдо МЧЖ', 'legalForm': 'legal_entity', 'districtId': 'urganch', 'districtName': 'Урганч',
            'phoneLast4': '0012', 'productsCount': 1, 'ordersCount': 3, 'status': 'active', 'markupPct': 7.5},
          {'uid': '998905559981', 'sellerKey': 'u3', 'name': 'Собиров Ботир', 'legalForm': 'dehqon', 'districtId': 'gurlan', 'districtName': 'Гурлан', 'phoneLast4': '9981',
            'productsCount': 0, 'ordersCount': 0, 'status': 'suspended', 'markupPct': null},
        ],
        'nextCursor': null,
      };

  @override
  Future<Map<String, dynamic>> getSmSeller(String uid) async => {
        'uid': uid, 'phone': '+998 90 123 45 67', 'stir': '305 123 456',
      };
}

class _FeedFake extends AdminProductVideoService {
  @override
  Future<({List<Map<String, dynamic>> clips, String? nextCursor})> listSmFeedClips({String state = 'pending', String? cursor}) async => (
        clips: [
          {'clipId': 'c1', 'title': 'Гуруч Лазер — 10 с', 'ownerName': 'Олтин Шоли ф/х', 'productId': 'ps_k_rice1', 'districtId': 'gurlan',
            'createdAtMs': DateTime(2026, 12, 8, 10, 5).millisecondsSinceEpoch, 'videoUrl': 'https://x/v.mp4', 'feedApproval': 'pending'},
          {'clipId': 'c2', 'title': 'Девзира гуруч', 'ownerName': 'Хоразм савдо МЧЖ', 'productId': 'ps_k_rice2', 'districtId': 'urganch',
            'createdAtMs': DateTime(2026, 12, 8, 9, 40).millisecondsSinceEpoch, 'videoUrl': 'https://x/v2.mp4', 'feedApproval': 'pending'},
        ],
        nextCursor: null,
      );
}

void main() {
  setUpAll(() async {
    if (!_enabled) return;
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    smDiskImageCache = false;
    await _loadFonts();
  });
  setUp(() => rootBundle.clear());

  testWidgets('A: маҳсулот қўшиш — 3 қадам', (t) async {
    await _shoot(
      t,
      SmPartnerOfferDialog(service: FakeSmPartnerService(state: 'active'), taxonomy: _tx),
      [
        ('a1_add_empty', null, null),
        ('a2_add_suggestions', (t) async {
          await _type(t, 'smp_f_what', 'лаз');
          await t.pumpAndSettle();
        }, 0),
        ('a3_add_picked_price', (t) async {
          await _tap(t, 'smp_what_hit_rice_lazer');
          await _type(t, 'smp_f_price', '18000');
          await _type(t, 'smp_f_stock', '120');
          FocusManager.instance.primaryFocus?.unfocus();
          await t.pumpAndSettle();
        }, 0),
        ('a4_add_more_open', (t) async {
          await _tap(t, 'smp_more');
        }, 100000),
        ('a5_add_not_found', (t) async {
          await _tap(t, 'smp_what_change');
          await _type(t, 'smp_f_what', 'кунжут ёғи');
          FocusManager.instance.primaryFocus?.unfocus();
          await t.pumpAndSettle();
        }, 0),
        ('a6_add_manual_other_name', (t) async {
          await _tap(t, 'smp_what_manual');
        }, 0),
      ],
      size: const Size(375, 900),
    );
  }, skip: !_enabled);

  testWidgets('B+C+D: кабинет — 3 ҳолат, «Кўп маҳсулот (20+)», «Бозордан олиш»', (t) async {
    await _shoot(
      t,
      SmPartnerScreen(service: _CabinetSvc(), loadTaxonomy: () async => _tx, loadMarketProducts: () async => _marketPicks),
      [
        ('b1_cabinet_top', null, 0),
        ('b2_cabinet_bottom_bulk', null, 100000),
        ('b3_from_market_list', (t) async {
          await _tap(t, 'smp_from_market_row');
          await t.tap(find.byKey(const ValueKey('smp_pick_market:m1')));
          await t.tap(find.byKey(const ValueKey('smp_pick_wholesale:w1')));
          await t.pumpAndSettle();
        }, null),
      ],
      size: const Size(375, 900),
    );
  }, skip: !_enabled);

  testWidgets('D: профиль — оферта бир марта, «Шартнома» қатори', (t) async {
    await _shoot(
      t,
      SmPartnerRegisterScreen(service: _CabinetSvc(), loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo(), openCabinet: false),
      [
        ('d1_profile_contract_row', null, 100000),
      ],
      size: const Size(375, 900),
    );
  }, skip: !_enabled);

  testWidgets('F: расмийлаштириш — тўлов усули (ҳамён / олиб келганда)', (t) async {
    final c = SupermarketController(api: FakeSupermarketApi());
    c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
    c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
    c.addToCart('p1', 2000);
    await _shoot(
      t,
      SmCheckoutScreen(initialPin: kSmTestPin, controller: c, balance: Stream.value(30000), incentive: Stream.value(0), pickArea: (_) async => null),
      [
        ('f1_checkout_pay_wallet', null, 100000),
        ('f2_checkout_pay_on_delivery', (t) async {
          await t.ensureVisible(find.byKey(const ValueKey('sm_pay_on_delivery')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const ValueKey('sm_pay_on_delivery')));
          await t.pumpAndSettle();
        }, 100000),
      ],
      size: const Size(375, 900),
    );
  }, skip: !_enabled);

  testWidgets('H: таклиф саҳифаси — расм, кейин видео (постер ▶ 0:10)', (t) async {
    final o = SmOffer.fromMap('r1', {
      'name': 'Гуруч Лазер', 'smGroupId': 'rice', 'smVariety': {'id': 'lazer', 'names': _n('Лазер')}, 'unit': 'kg',
      'smStatus': 'active', 'stock': 40, 'price': 18000, 'imageUrls': ['https://x/1.jpg', 'https://x/2.jpg', 'https://x/3.jpg'],
      'video': {'clipId': 'clip1', 'posterUrl': 'https://x/poster.jpg', 'seconds': 10},
    }, group: _tx.group('rice'));
    final c = SupermarketController(api: FakeSupermarketApi());
    c.setCatalogForTest(_tx, [o], access: const SmAccess(allowed: true));
    await _shoot(
      t,
      SmOfferDetailScreen(controller: c, offer: o, openVideo: (_) async {}, videoFetcher: (_) async => null),
      [
        ('h1_detail_photo_then_video', (t) async {
          await t.drag(find.byKey(const ValueKey('sm_detail_photos')), const Offset(-400, 0));
          await t.pumpAndSettle();
        }, null),
      ],
    );
  }, skip: !_enabled);

  testWidgets('G: админ AVAGram модерацияси — «AVAGram\'га (Супермаркет видеолари)»', (t) async {
    await _shoot(
      t,
      Scaffold(body: SmFeedClipsPanel(service: _FeedFake())),
      [('g1_admin_sm_feed_clips', null, null)],
      size: const Size(1100, 600),
      ratio: 1,
    );
  }, skip: !_enabled);

  testWidgets('E: админ «AVA устамаси» → «Сотувчилар»', (t) async {
    await _shoot(
      t,
      Scaffold(body: SmMarkupAdminTab(service: _AdminFake())),
      [
        ('e1_admin_sellers', (t) async {
          await t.tap(find.byKey(const ValueKey('smmk_view_sellers')));
          await t.pumpAndSettle();
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
          await t.pumpAndSettle();
        }, null),
        ('e2_admin_seller_detail', (t) async {
          await t.tap(find.byKey(const ValueKey('smmk_seller_u1'))); // калит — sellerKey
          await t.pumpAndSettle();
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
          await t.pumpAndSettle();
          await t.enterText(find.byKey(const ValueKey('smmk_seller_detail_pct')), '5');
          await t.pumpAndSettle();
        }, null),
        ('e3_admin_seller_save_preview', (t) async {
          await t.tap(find.byKey(const ValueKey('smmk_seller_detail_save')));
          await t.pumpAndSettle();
        }, null),
      ],
      size: const Size(1280, 760),
      ratio: 1,
    );
  }, skip: !_enabled);
}
