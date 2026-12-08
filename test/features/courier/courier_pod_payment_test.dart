// Супермаркет «Олиб келганда тўлаш» (эга 2026-12-08): курьер «Пулни олдим» — фақат нақд/карта, сумма = cashDue
// (сервер ON_DELIVERY_CASH_CARD_ONLY); «Топшириш» эмас (courierSubmitPayment буюртмани якунлайди).
import 'package:ava_gurlan/features/courier/widgets/courier_payment_sheet.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

OrderModel _order({bool pod = true, bool code = true, bool verified = false}) => OrderModel(
      id: 'o1', type: 'platform', subtype: 'supermarket', total: 52000, status: 'in_delivery', items: const [],
      cashDue: pod ? 52000 : 0, payOnDelivery: pod, fulfillmentStatus: 'arrived', paymentStatus: pod ? 'unpaid' : 'paid',
      smDeliveryCodeRequired: code, smDeliveryCodeVerified: verified,
    );

Future<List<List<Map<String, dynamic>>>> _open(WidgetTester t, OrderModel o,
    {Future<Map<String, dynamic>> Function(String code)? onVerifyCode}) async {
  SharedPreferences.setMockInitialValues({});
  await t.binding.setSurfaceSize(const Size(500, 1400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final submitted = <List<Map<String, dynamic>>>[];
  await t.pumpWidget(l10nApp(
    delegate: JsonL10nDelegate(),
    home: Scaffold(
      body: CourierPaymentSheet(
        order: o,
        onSubmit: (lines) async {
          submitted.add(lines);
          return {'ok': true, 'orderTotal': 52000};
        },
        onVerifyCode: onVerifyCode,
      ),
    ),
  ));
  await t.pumpAndSettle();
  return submitted;
}

void main() {
  testWidgets('payOnDelivery: cashDue кўрсатилади, фақат нақд/карта; юборилган қатор — нақд, cashDue', (t) async {
    final d = JsonL10nDelegate();
    final submitted = await _open(t, _order());
    expect(find.byKey(const ValueKey('courier_pod_due')), findsOneWidget);
    expect(find.text(d.tr('courier_pay_mode_cash')), findsOneWidget);
    expect(find.text(d.tr('courier_pay_mode_card')), findsOneWidget);
    expect(find.text(d.tr('courier_pay_mode_wallet')), findsNothing);
    expect(find.text(d.tr('courier_pay_mode_product')), findsNothing);
    await t.tap(find.text(d.tr('courier_submit_payment')));
    await t.pumpAndSettle();
    expect(submitted.single, [
      {'kind': 'cash', 'amount': 52000, 'qty': 1, 'unit': 'сўм'},
    ]);
  });

  testWidgets('payOnDelivery: кам сумма — ҳамёндан тўлдирилмайди, юборилмайди', (t) async {
    final submitted = await _open(t, _order());
    await t.enterText(find.byType(TextField).first, '40000');
    await t.pump();
    await t.tap(find.text(JsonL10nDelegate().tr('courier_submit_payment')));
    await t.pumpAndSettle();
    expect(submitted, isEmpty);
  });

  test('модел: payOnDelivery йўқ — false (эски буюртма)', () {
    expect(_order(pod: false).payOnDelivery, isFalse);
    expect(_order().collectibleDue, 52000);
  });

  // ── Ихтиёрий топшириш коди (эга 2026-12-08) ──
  group('ихтиёрий код', () {
    final d = JsonL10nDelegate();
    Finder k(String s) => find.byKey(ValueKey(s));

    testWidgets('код тўғри — «Код тасдиқланди»; кейин «Пулни олдим» (нақд = cashDue)', (t) async {
      final codes = <String>[];
      final submitted = await _open(t, _order(), onVerifyCode: (c) async {
        codes.add(c);
        return {'ok': true, 'verified': true};
      });
      expect(find.text(d.tr('courier_pod_code_hint')), findsOneWidget);
      await t.enterText(k('courier_pod_code'), '123456');
      await t.tap(k('courier_pod_verify'));
      await t.pumpAndSettle();
      expect(codes, ['123456']);
      expect(k('courier_pod_code_ok'), findsOneWidget);
      await t.tap(find.text(d.tr('courier_submit_payment')));
      await t.pumpAndSettle();
      expect(submitted.single.single['amount'], 52000);
    });

    testWidgets('код нотўғри / қулф — хато матни; «Пулни олдим» барибир ишлайди', (t) async {
      var reply = 'DELIVERY_CODE_INVALID';
      final submitted = await _open(t, _order(), onVerifyCode: (c) async {
        throw FirebaseFunctionsException(code: 'failed-precondition', message: reply, details: {'code': reply});
      });
      await t.enterText(k('courier_pod_code'), '000000');
      await t.tap(k('courier_pod_verify'));
      await t.pumpAndSettle();
      expect(find.text(d.tr('courier_code_err_invalid')), findsOneWidget);
      reply = 'DELIVERY_CODE_LOCKED';
      await t.tap(k('courier_pod_verify'));
      await t.pumpAndSettle();
      expect(find.text(d.tr('courier_code_err_locked')), findsOneWidget);
      expect(k('courier_pod_code_ok'), findsNothing);
      await t.tap(find.text(d.tr('courier_submit_payment')));
      await t.pumpAndSettle();
      expect(submitted.length, 1, reason: 'код тасдиқланмаган бўлса ҳам ёпилади');
    });

    testWidgets('кодсиз — «Пулни олдим» дарҳол; бўш код текширилса — «Кодни киритинг» (серверга кетмайди)', (t) async {
      var calls = 0;
      final submitted = await _open(t, _order(), onVerifyCode: (c) async {
        calls++;
        return {'verified': true};
      });
      await t.tap(k('courier_pod_verify'));
      await t.pumpAndSettle();
      expect(calls, 0);
      expect(find.text(d.tr('courier_code_err_required')), findsOneWidget);
      await t.tap(find.text(d.tr('courier_submit_payment')));
      await t.pumpAndSettle();
      expect(submitted.single.single, {'kind': 'cash', 'amount': 52000, 'qty': 1, 'unit': 'сўм'});
    });

    testWidgets('аввал тасдиқланган (smDeliveryCodeVerifiedAt) — дарҳол «Код тасдиқланди»', (t) async {
      await _open(t, _order(verified: true), onVerifyCode: (c) async => {'verified': true});
      expect(k('courier_pod_code_ok'), findsOneWidget);
      expect(k('courier_pod_code'), findsNothing);
    });

    testWidgets('ҳамён буюртмаси / кодсиз буюртма — код қатори йўқ (аввалгидек)', (t) async {
      await _open(t, _order(pod: false), onVerifyCode: (c) async => {'verified': true});
      expect(k('courier_pod_code_section'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await _open(t, _order(code: false), onVerifyCode: (c) async => {'verified': true});
      expect(k('courier_pod_code_section'), findsNothing);
    });

    test('хато коди → калит', () {
      String key(String c) => courierCodeErrorKey(FirebaseFunctionsException(code: 'x', message: c, details: {'code': c}));
      expect(key('ARRIVE_FIRST'), 'courier_code_err_arrive_first');
      expect(key('NOT_ON_DELIVERY_ORDER'), 'courier_code_err_not_pod');
      expect(key('DELIVERY_CODE_REQUIRED'), 'courier_code_err_required');
      expect(courierCodeErrorKey(Exception('net')), 'courier_code_err_generic');
    });
  });
}
