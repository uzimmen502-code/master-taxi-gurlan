// «Келганда хабар беринг» + етишмовчилик 0 + қолдиқ огоҳлантириш фоизи (эга 2026-12-03).
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partner_registry_admin.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_shortage.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_waitlist.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_partner_fakes.dart';

class _FakeWaitlist extends SmWaitlistService {
  final calls = <String>[];
  Set<String> stored = {};

  @override
  Future<Set<String>> subscribed() async => stored;

  @override
  Future<void> subscribe(String productId) async {
    calls.add(productId);
    stored = {...stored, productId};
  }
}

void main() {
  testWidgets('тугма: тушунтириш (тўловсиз) → тасдиқ → серверга; кейин «Келганда хабар берамиз»', (t) async {
    final svc = _FakeWaitlist();
    final d = JsonL10nDelegate();
    await t.pumpWidget(l10nApp(delegate: d, home: Scaffold(body: Center(child: SmNotifyWhenBackButton(productId: 'ps_1', service: svc)))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('sm_wait_ps_1')));
    await t.pumpAndSettle();
    expect(find.text(d.tr('sm_wait_body')), findsOneWidget, reason: 'ҳозир тўлов йўқлиги айтилади');
    await t.tap(find.byKey(const ValueKey('sm_wait_confirm')));
    await t.pumpAndSettle();
    expect(svc.calls, ['ps_1']);
    expect(find.byKey(const ValueKey('sm_wait_done_ps_1')), findsOneWidget);
  });

  testWidgets('аввал ёзилган — дарҳол «Келганда хабар берамиз»', (t) async {
    final svc = _FakeWaitlist()..stored = {'ps_2'};
    await t.pumpWidget(l10nApp(home: Scaffold(body: SmNotifyWhenBackButton(productId: 'ps_2', service: svc))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('sm_wait_done_ps_2')), findsOneWidget);
  });

  test('remove: қурилмадаги рўйхатдан олиб ташлайди (оралиқ/такрор ҳам); йўғи ва бўш id — ўзгармайди', () async {
    SharedPreferences.setMockInitialValues({
      'sm_waitlist_ids': ['a', ' b ', 'c', 'b'],
    });
    final svc = SmWaitlistService();
    await svc.remove('b');
    expect((await SharedPreferences.getInstance()).getStringList('sm_waitlist_ids'), ['a', 'c']);
    await svc.remove('zzz');
    await svc.remove('  ');
    expect((await SharedPreferences.getInstance()).getStringList('sm_waitlist_ids'), ['a', 'c']);
    expect(await svc.subscribed(), {'a', 'c'});
    expect(await svc.recent(), ['c', 'a']);
    // Рўйхат йўқ — хатосиз, ёзилмайди; prefs хатоси — жим.
    SharedPreferences.setMockInitialValues({});
    await SmWaitlistService().remove('a');
    expect((await SharedPreferences.getInstance()).getStringList('sm_waitlist_ids'), isNull);
    await SmWaitlistService(prefs: () async => throw Exception('prefs offline')).remove('a');
  });

  test('етишмовчилик сўрови: notifyWhenBack фақат «олиб ташлаш» билан', () {
    final s = SmShortage.fromItem({
      'productId': 'ps_1', 'name': 'Ун', 'qty': 2, 'total': 18000, 'price': 9000, 'qtyStep': 1,
      'shortage': {'state': 'pending', 'availableQty': 0, 'substitutes': <Object>[]},
    })!;
    final remove = smShortagePayload(orderId: 'o1', shortage: s, choice: SmShortageChoice.remove, clientRequestId: 'k1', notifyWhenBack: true);
    expect(remove['notifyWhenBack'], isTrue);
    final reduce = smShortagePayload(orderId: 'o1', shortage: s, choice: SmShortageChoice.reduce, clientRequestId: 'k2', notifyWhenBack: true);
    expect(reduce.containsKey('notifyWhenBack'), isFalse);
  });

  testWidgets('админ: қолдиқ огоҳлантириш фоизи (1..90) сақланади', (t) async {
    final admin = FakeSmAdminService();
    t.view.physicalSize = const Size(1280 * 2, 1500 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SmPartnerRegistrySection(service: admin)))));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('smpa_low_pct')), '95');
    await t.tap(find.byKey(const ValueKey('smpa_low_pct_save')));
    await t.pumpAndSettle();
    expect(admin.pctCalls, isEmpty, reason: '90 дан ортиқ — юборилмайди');
    await t.enterText(find.byKey(const ValueKey('smpa_low_pct')), '30');
    await t.tap(find.byKey(const ValueKey('smpa_low_pct_save')));
    await t.pumpAndSettle();
    expect(admin.pctCalls, [30]);
  });
}
