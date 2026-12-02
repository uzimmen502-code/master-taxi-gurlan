// «AVA ҳамкори» 2-босқич (эга 2026-12-03, вариант «а»): ҳамкор буюртмалари, «Тайёр», кабинет қатори, push, олиш жойи.
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partner_registry_admin.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_showcase.dart' show smStockShown;
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_orders_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/services/push_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_partner_fakes.dart';

void main() {
  test('буюртма ҳолати: «Тайёр» фақат new/accepted ва ҳали тайёр бўлмаганда', () {
    SmPartnerOrder o(String s, {bool ready = false}) => SmPartnerOrder.fromMap({'orderId': 'x', 'no': 'X', 'status': s, 'ready': ready});
    expect([o('new').canMarkReady, o('accepted').canMarkReady, o('new', ready: true).canMarkReady, o('ready').canMarkReady], [true, true, false, false]);
    expect([o('new').stateKey, o('accepted', ready: true).stateKey, o('ready').stateKey, o('in_delivery').stateKey, o('delivered').stateKey, o('rejected').stateKey],
        ['smpo_state_prepare', 'smpo_state_ready', 'smpo_state_waiting_courier', 'smpo_state_courier', 'smpo_state_delivered', 'smpo_state_cancelled']);
  });

  test('олиш жойи: маҳсулот сони (эски буюртма — 0)', () {
    expect(OrderPickup.fromMap({'label': 'Ферма', 'address': 'Навбаҳор', 'lat': 41.8, 'lng': 60.3, 'itemsCount': 2}).itemsCount, 2);
    expect(OrderPickup.fromMap({'label': 'Ферма', 'address': 'Навбаҳор'}).itemsCount, 0);
  });

  test('push: screen=sm_partner_orders → ҳамкор буюртмалари', () {
    expect(PushNavigation.smPartnerOrdersPush({'screen': 'sm_partner_orders'}), isTrue);
    expect(PushNavigation.smPartnerOrdersPush({'screen': 'orders'}), isFalse);
  });

  testWidgets('буюртмалар экрани: тайёрлаш керак — тепада; «Тайёр» → тасдиқ → серверга; бошқа сотувчилар кутилса — изоҳ', (t) async {
    final svc = FakeSmPartnerService(state: 'active');
    await t.pumpWidget(l10nApp(home: SmPartnerOrdersScreen(service: svc)));
    await t.pumpAndSettle();
    expect(find.text('Гуруч Лазер — 5 кг', findRichText: true), findsNothing); // маркер бор: «• »
    expect(find.textContaining('Гуруч Лазер — 5 кг'), findsOneWidget);
    expect(find.byKey(const ValueKey('smpo_ready_ordA1')), findsOneWidget);
    expect(find.byKey(const ValueKey('smpo_ready_ordB2')), findsNothing, reason: 'курьер кутаётганида тугма йўқ');
    await t.tap(find.byKey(const ValueKey('smpo_ready_ordA1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smpo_confirm_ok')));
    await t.pumpAndSettle();
    expect(svc.readyCalls, ['ordA1']);
    expect(find.byKey(const ValueKey('smpo_ready_ordA1')), findsNothing);
  });

  testWidgets('кабинет: «Буюртмалар» қатори ва кутаётганлар сони', (t) async {
    await t.pumpWidget(l10nApp(home: SmPartnerScreen(service: FakeSmPartnerService(state: 'active'), loadTaxonomy: () async => kSmprTaxonomy)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_orders_row')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('smp_orders_badge')), matching: find.text('1')), findsOneWidget);
  });

  testWidgets('мануал режим: ҳамма тайёр — «диспетчер курьерга юборади» хабари', (t) async {
    final svc = FakeSmPartnerService(state: 'active')
      ..readyAll = true
      ..readyResult = 'accepted';
    final d = JsonL10nDelegate();
    await t.pumpWidget(l10nApp(home: SmPartnerOrdersScreen(service: svc), delegate: d));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smpo_ready_ordA1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smpo_confirm_ok')));
    await t.pump();
    expect(find.text(d.tr('smpo_done_dispatcher')), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.text(d.tr('smpo_wait_dispatcher')), findsOneWidget);
  });

  testWidgets('админ: авто/мануал тугмаси серверга юборилади', (t) async {
    final admin = FakeSmAdminService();
    t.view.physicalSize = const Size(1280 * 2, 1500 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SmPartnerRegistrySection(service: admin)))));
    await t.pumpAndSettle();
    final sw = find.byKey(const ValueKey('smpa_flow_auto'));
    expect(t.widget<SwitchListTile>(sw).value, isTrue);
    await t.tap(sw);
    await t.pumpAndSettle();
    expect(admin.flowCalls, [false]);
    expect(t.widget<SwitchListTile>(sw).value, isFalse);
  });

  test('«Қолди: N» (эга 2026-12-03): сотувда ва миқдор киритилган бўлса — доим; тугаган/номаълум — йўқ', () {
    SmOffer o(Map<String, dynamic> x) => SmOffer.fromMap('ps_1', {'smGroupId': 'rice', 'smStatus': 'active', 'price': 1000, 'qtyStep': 1, ...x});
    expect(smStockShown(o({'stock': 500})), isTrue);
    expect(smStockShown(o({'stock': 0})), isFalse);
    expect(smStockShown(o({})), isFalse);
    expect(smStockShown(o({'stock': 5, 'smStatus': 'hidden'})), isFalse);
  });

  test('вазн матни: 0 дан катта, энг кўпидан ошмайди, 3 хонагача каср', () {
    expect([smParseWeight('2,5', max: 3), smParseWeight('3', max: 3), smParseWeight('0.125')], [2.5, 3, 0.125]);
    expect([smParseWeight('3.1', max: 3), smParseWeight('0'), smParseWeight('-1'), smParseWeight('abc'), smParseWeight('1.2345')],
        [null, null, null, null, null]);
  });

  testWidgets('тортиладиган: «Тайёр» → вазн ойнаси (ортиқча — хато) → серверга вазн юборилади', (t) async {
    final svc = FakeSmPartnerService(state: 'active')
      ..readyResult = 'ready'
      ..orders = [
        SmPartnerOrder.fromMap({
          'orderId': 'ordW', 'no': 'WWW111', 'status': 'new', 'ready': false,
          'lines': [{'productId': 'ps_k1', 'name': 'Картошка', 'qty': 2, 'unit': 'кг', 'weighed': true, 'maxQty': 2.2}],
        }),
      ];
    await t.pumpWidget(l10nApp(home: SmPartnerOrdersScreen(service: svc)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smpo_ready_ordW')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('smpo_weigh_ps_k1')), '3');
    await t.tap(find.byKey(const ValueKey('smpo_weigh_ok')));
    await t.pump();
    expect(svc.readyCalls, isEmpty, reason: 'чегарадан ортиқ — юборилмайди');
    await t.enterText(find.byKey(const ValueKey('smpo_weigh_ps_k1')), '1,8');
    await t.tap(find.byKey(const ValueKey('smpo_weigh_ok')));
    await t.pumpAndSettle();
    expect(svc.weightCalls.single, {'ps_k1': 1.8});
  });

  testWidgets('етишмовчилик: «Етишмайди» → мавжуд миқдор → серверга; жавоб кутилса «Тайёр» ўчиқ', (t) async {
    final svc = FakeSmPartnerService(state: 'active');
    await t.pumpWidget(l10nApp(home: SmPartnerOrdersScreen(service: svc)));
    await t.pumpAndSettle();
    final btn = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('smpo_shortage_ordA1_'));
    expect(btn, findsNWidgets(2));
    await t.tap(btn.first);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('smpo_shortage_qty')), '2');
    await t.tap(find.byKey(const ValueKey('smpo_shortage_send')));
    await t.pumpAndSettle();
    expect(svc.shortageCalls.single.$3, 2);
    svc.orders = [
      SmPartnerOrder.fromMap({
        'orderId': 'ordS', 'no': 'SSS111', 'status': 'new', 'ready': false,
        'lines': [{'productId': 'ps_x', 'name': 'Ун', 'qty': 3, 'unit': 'кг', 'shortage': 'pending'}],
      }),
    ];
    await t.pumpWidget(l10nApp(home: SmPartnerOrdersScreen(key: const ValueKey('s2'), service: svc)));
    await t.pumpAndSettle();
    expect(t.widget<ButtonStyleButton>(find.byKey(const ValueKey('smpo_ready_ordS'))).onPressed, isNull);
    expect(find.byKey(const ValueKey('smpo_shortage_state_ordS_ps_x')), findsOneWidget);
  });

  testWidgets('буюртма йўқ — тушунтириш', (t) async {
    final svc = FakeSmPartnerService(state: 'active')..orders = [];
    await t.pumpWidget(l10nApp(home: SmPartnerOrdersScreen(service: svc)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smpo_empty')), findsOneWidget);
  });
}
