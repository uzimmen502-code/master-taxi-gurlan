// Эга 2026-12-14 (макет тасдиқланган): ҳамкорлар реестрида оферта версияси белгиси ва «Чиқиб кетган» / «Янги офертани
// қабул қилмаган» сонлари; сотувчи тафсилотида «Оферта: vX (янгиси бор)» ва 'left' — «Чиқиб кетган» («Тўхтатилган» эмас);
// модерация навбатида «Нарх сабабли яширилган» (smPriceHold). Сервер — фейк (AdminSupermarketService).
import 'package:ava_gurlan/features/admin_web/screens/supermarket_markup_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_markup_sellers_view.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partner_registry_admin.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partners_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

Map<String, dynamic> _partner(String id, String name, String state, String status, String version, bool newer) => {
      'partnerId': id, 'companyName': name, 'legalStatus': 'yatt', 'ownerName': 'Эгаси', 'districtName': 'Гурлан',
      'regionName': 'Хоразм', 'directions': const [], 'state': state, 'status': status, 'statusReason': '',
      'offerAcceptedVersion': version, 'newerOfferAvailable': newer,
    };

class _Fake extends AdminSupermarketService {
  @override
  Future<Map<String, dynamic>> listSmPartners() async => {
        'ok': true,
        'partners': [
          _partner('998901111111', 'Олтин Шоли', 'active', 'active', 'partner-offer-v1', true),
          _partner('998902222222', 'Хоразм савдо', 'active', 'active', 'partner-offer-v2', false),
          _partner('998903333333', 'Кетган МЧЖ', 'left', 'left', 'custom-offer', false),
          _partner('998904444444', 'Янги ҳамкор', 'offer_update', 'active', '', false),
        ],
        'counts': {'total': 4, 'active': 2, 'suspended': 0, 'offer_update': 1, 'left': 1},
        'flow': {'autoReady': true, 'lowStockPct': 20},
      };

  @override
  Future<Map<String, dynamic>> getSmCommission() async => const {};

  @override
  Future<Map<String, dynamic>> getSmServiceRegions() async => const {};

  @override
  Future<List<SmPartnerQueueItem>> partnerModerationQueue({int limit = 200}) async => [
        SmPartnerQueueItem.fromMap('ps_a', {'name': 'Гуруч Лазер', 'price': 9000, 'smGroupId': 'rice', 'smPartnerKey': 'k', 'stock': 5, 'smPriceHold': true}),
        SmPartnerQueueItem.fromMap('ps_b', {'name': 'Пиёз', 'price': 3000, 'smGroupId': 'onion', 'smPartnerKey': 'k', 'stock': 2}),
      ];

  @override
  Future<bool> partnerAutoApprove() async => false;

  @override
  Future<List<String>> sampleCandidates() async => const [];

  @override
  Future<Map<String, dynamic>> getSmMarkup() async => {
        'markup': {'version': 3, 'products': <String, int>{}, 'groups': <String, int>{}, 'categories': <String, int>{}},
        'maxBps': 100000,
        'categories': const [],
        'products': const [],
      };

  @override
  Future<Map<String, dynamic>> listSmSellers({String? cursor, String? query}) async => {
        'sellers': [
          {'uid': '998903333333', 'sellerKey': 'pk_left', 'name': 'Кетган МЧЖ', 'legalForm': 'yatt', 'districtId': 'gurlan', 'phoneLast4': '3333',
            'productsCount': 0, 'ordersCount': 2, 'status': 'left', 'markupPct': null},
          {'uid': '998902222222', 'sellerKey': 'pk_ok', 'name': 'Хоразм савдо', 'legalForm': 'yatt', 'districtId': 'urganch', 'phoneLast4': '2222',
            'productsCount': 4, 'ordersCount': 9, 'status': 'active', 'markupPct': null},
        ],
        'nextCursor': null,
      };

  @override
  Future<Map<String, dynamic>> getSmSeller(String uid) async => uid == '998903333333'
      ? {'uid': uid, 'phone': '+998 90 333 33 33', 'stir': '', 'status': 'left', 'offerAcceptedVersion': 'partner-offer-v1', 'newerOfferAvailable': true}
      : {'uid': uid, 'phone': '+998 90 222 22 22', 'stir': '', 'status': 'active', 'offerAcceptedVersion': 'partner-offer-v2', 'newerOfferAvailable': false};
}

Future<void> _big(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(1400, 2600));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

void main() {
  test('оферта версияси ёрлиғи: partner-offer-vN → vN; номаълум шакл — хом; бўш/нотўғри тур — бўш', () {
    expect(smOfferVersionLabel('partner-offer-v2'), 'v2');
    expect(smOfferVersionLabel('partner-offer-v10'), 'v10');
    expect(smOfferVersionLabel('custom-offer'), 'custom-offer');
    expect(smOfferVersionLabel(''), '');
    expect(smOfferVersionLabel(null), '');
    expect(smOfferVersionLabel(2), '');
  });

  test("сотувчи ҳолати: 'left' — алоҳида калит; номаълум — аввалгидек «Тўхтатилган»", () {
    expect(smSellerStatusKey('active'), 'sellerActive');
    expect(smSellerStatusKey('left'), 'sellerLeft');
    expect(smSellerStatusKey('suspended'), 'sellerSuspended');
    expect(smSellerStatusKey(null), 'sellerSuspended');
  });

  test('модерация навбати: smPriceHold фақат аниқ true', () {
    expect(SmPartnerQueueItem.fromMap('a', {'smPriceHold': true}).priceHold, isTrue);
    expect(SmPartnerQueueItem.fromMap('a', {'smPriceHold': 'true'}).priceHold, isFalse);
    expect(SmPartnerQueueItem.fromMap('a', const {}).priceHold, isFalse);
  });

  testWidgets('реестр: оферта белгиси (янгиси бор / хира / хом / йўқ), «Чиқиб кетган» ҳолати ва сонлар', (t) async {
    await _big(t);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SmPartnerRegistrySection(service: _Fake())))));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('smpa_offer_998901111111'), matching: find.text('Оферта v1 · янгиси бор')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_offer_998902222222'), matching: find.text('Оферта v2')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_offer_998903333333'), matching: find.text('Оферта custom-offer')), findsOneWidget);
    expect(_k('smpa_offer_998904444444'), findsNothing, reason: 'қабул қилинган версия йўқ');
    expect(find.descendant(of: _k('smpa_998903333333'), matching: find.text('Чиқиб кетган')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_count_left'), matching: find.text('1')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_count_left'), matching: find.text('Чиқиб кетган')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_count_newer_offer'), matching: find.text('1')), findsOneWidget);
    expect(find.descendant(of: _k('smpa_count_newer_offer'), matching: find.text('Янги офертани қабул қилмаган')), findsOneWidget);
    expect(find.text('Жами'), findsOneWidget);
  });

  testWidgets('модерация навбати: «Нарх сабабли яширилган» фақат smPriceHold таклифида', (t) async {
    await _big(t);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SmPartnersAdminTab(service: _Fake()))));
    await t.pumpAndSettle();
    expect(find.text('Модерация навбати (2)'), findsOneWidget);
    expect(find.descendant(of: _k('sm_partner_q_hold_ps_a'), matching: find.text('Нарх сабабли яширилган')), findsOneWidget);
    expect(_k('sm_partner_q_hold_ps_b'), findsNothing);
  });

  testWidgets("сотувчи: рўйхатда ва тафсилотда 'left' — «Чиқиб кетган»; «Оферта: v1 (янгиси бор)» / «v2»", (t) async {
    await _big(t);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SmMarkupAdminTab(service: _Fake()))));
    await t.pumpAndSettle();
    await t.tap(_k('smmk_view_sellers'));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('smmk_seller_pk_left'), matching: find.text('Чиқиб кетган')), findsOneWidget);
    expect(find.descendant(of: _k('smmk_seller_pk_left'), matching: find.text('Тўхтатилган')), findsNothing);
    expect(find.descendant(of: _k('smmk_seller_pk_ok'), matching: find.text('Фаол')), findsOneWidget);

    await t.tap(_k('smmk_seller_pk_left'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('smmk_seller_status')).data, 'Чиқиб кетган');
    expect(t.widget<Text>(_k('smmk_seller_offer')).data, 'v1 (янгиси бор)');
    expect(find.text('Оферта'), findsOneWidget);
    await t.tap(find.text('Ёпиш'));
    await t.pumpAndSettle();

    await t.tap(_k('smmk_seller_pk_ok'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('smmk_seller_status')).data, 'Фаол');
    expect(t.widget<Text>(_k('smmk_seller_offer')).data, 'v2');
  });
}
