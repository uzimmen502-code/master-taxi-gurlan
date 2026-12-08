// Супермаркет «Олиб келганда тўлаш» (эга 2026-12-08): курьер «Пулни олдим» — фақат нақд/карта, сумма = cashDue
// (сервер ON_DELIVERY_CASH_CARD_ONLY); «Топшириш» эмас (courierSubmitPayment буюртмани якунлайди).
import 'package:ava_gurlan/features/courier/widgets/courier_payment_sheet.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

OrderModel _order({bool pod = true}) => OrderModel(
      id: 'o1', type: 'platform', subtype: 'supermarket', total: 52000, status: 'in_delivery', items: const [],
      cashDue: pod ? 52000 : 0, payOnDelivery: pod, fulfillmentStatus: 'arrived', paymentStatus: pod ? 'unpaid' : 'paid',
    );

Future<List<List<Map<String, dynamic>>>> _open(WidgetTester t, OrderModel o) async {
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
}
