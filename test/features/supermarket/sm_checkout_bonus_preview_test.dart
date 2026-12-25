// Эга 2026-12-25 «тўлов экранини тузат»: супермаркет тўлов экрани бонусни min(бонус, товар суммаси) деб кўрсатарди —
// сервернинг 50% қоидасини, энг кам буюртмани ва «сарфни тўхтатиш»ни билмасди (экранда кўп, ечилганда кам).
// Энди сумма сервердан (`previewSupermarketIncentive` — буюртмадаги билан бир ҳисоб); қоида иловада такрорланмайди.
import 'dart:async';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

Widget _app(Widget home) => MaterialApp(theme: AppTheme.light, home: home);

SupermarketController _controller(FakeSupermarketApi api) {
  final c = SupermarketController(api: api);
  c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
  c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
  return c;
}

/// Экранни очади (товар 6 000: `p1` × 1) ва телефонни тўлдиради — тасдиқ тугмаси фақат бонус/ҳамёнга боғлиқ қолади.
Future<SupermarketController> _open(WidgetTester t, FakeSupermarketApi api,
    {int balance = 500000, int Function(int hold)? balanceOf, required int incentive, bool settle = true}) async {
  final c = _controller(api)..addToCart('p1', 1000);
  final bal = balanceOf == null ? balance : balanceOf(c.totals.holdEstimate);
  await t.binding.setSurfaceSize(const Size(420, 2000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(_app(SmCheckoutScreen(
    initialPin: kSmTestPin,
    controller: c,
    balance: Stream.value(bal),
    incentive: Stream.value(incentive),
    pickArea: (_) async => null,
  )));
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
    await t.pump();
  }
  await t.enterText(_k('sm_addr_phone'), '+998 90 123 45 67');
  await t.pump();
  return c;
}

String _text(WidgetTester t, String key) => t.widget<Text>(_k(key)).data!;
bool _confirmEnabled(WidgetTester t) => t.widget<FilledButton>(_k('sm_confirm')).onPressed != null;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('сервер ҳисоби кўрсатилади: бонус 10 000, товар 6 000, сервер 3 000 (50%) — қатор ва «бонусдан кейин» шу сумма билан', (t) async {
    final api = FakeSupermarketApi()..previewIncentiveFn = (goods) => goods ~/ 2;
    final c = await _open(t, api, balance: 500000, incentive: 10000);
    expect(c.totals.goodsTotal, 6000);
    expect(api.previewCalls, [6000], reason: 'сўровда товарлар суммаси (етказиш ҳақисиз)');
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(3000));
    expect(_text(t, 'sm_after_bonus'), formatMoney(c.totals.holdEstimate - 3000));
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('сервер кам қўллайди ва ҳамён етмайди — етишмовчилик ОЛДИНДАН кўринади (аввал тугма ёқиқ эди, сервер рад этарди)', (t) async {
    final api = FakeSupermarketApi()..previewIncentiveFn = (_) => 1000;
    final c = await _open(t, api, balance: 5000, incentive: 10000);
    final short = c.totals.holdEstimate - 1000 - 5000;
    expect(short, greaterThan(0));
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(1000));
    expect(_k('sm_wallet_short'), findsOneWidget);
    expect(_k('sm_topup'), findsOneWidget);
    expect(_confirmEnabled(t), isFalse);
    expect(api.payloads, isEmpty);
  });

  testWidgets('сервер 0 деса (сарф тўхтатилган / энг кам буюртмадан паст) — бонус қаторлари йўқ', (t) async {
    final api = FakeSupermarketApi()..previewIncentiveFn = (_) => 0;
    await _open(t, api, balance: 500000, incentive: 10000);
    expect(_k('sm_incentive_estimate'), findsNothing);
    expect(_k('sm_after_bonus'), findsNothing);
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('жавоб келгунча, ҳамён тўлиқ етади: бонус қаторлари йўқ (номаълум сумма ёзилмайди), тасдиқ кутмайди; келгач — сервер суммаси', (t) async {
    final gate = Completer<void>();
    final api = FakeSupermarketApi()
      ..previewGate = gate
      ..previewIncentiveFn = (_) => 3000;
    final c = await _open(t, api, balance: 500000, incentive: 10000, settle: false);
    expect(api.previewCalls, [6000]);
    expect(_k('sm_incentive_estimate'), findsNothing);
    expect(_k('sm_after_bonus'), findsNothing);
    expect(_k('sm_wallet_short'), findsNothing);
    expect(_confirmEnabled(t), isTrue, reason: 'ечиладиган сумма кўрсатилганидан ошмайди — кутиш шарт эмас');
    gate.complete();
    await t.pumpAndSettle();
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(3000));
    expect(_text(t, 'sm_after_bonus'), formatMoney(c.totals.holdEstimate - 3000));
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('жавоб келгунча, ҳамён бонуссиз етмайди: тасдиқ кутади, «етмайди» ёзилмайди; жавоб келгач бонус қопласа — тугма ёқилади', (t) async {
    final gate = Completer<void>();
    final api = FakeSupermarketApi()
      ..previewGate = gate
      ..previewIncentiveFn = (_) => 3000;
    await _open(t, api, balanceOf: (hold) => hold - 2000, incentive: 10000, settle: false);
    expect(_confirmEnabled(t), isFalse, reason: 'бонус қоплаш-қопламаслиги ҳали номаълум');
    expect(_k('sm_wallet_short'), findsNothing);
    expect(_k('sm_topup'), findsNothing);
    gate.complete();
    await t.pumpAndSettle();
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(3000));
    expect(_k('sm_wallet_short'), findsNothing);
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('сервер жавоб бермаса (эски сервер / тармоқ) — аввалги тахмин min(бонус, товар), буюртма бериш мумкин', (t) async {
    final api = FakeSupermarketApi(); // previewIncentiveFn йўқ → хато
    await _open(t, api, balance: 5000, incentive: 10000);
    expect(api.previewCalls, [6000]);
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(6000));
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('жавоб 8 сониядан кечикса — кутиш тугайди: аввалги тахмин, тугма ёқилади (экран осилиб қолмайди); кечиккан жавоб қабул қилинади', (t) async {
    final gate = Completer<void>();
    final api = FakeSupermarketApi()
      ..previewGate = gate
      ..previewIncentiveFn = (_) => 3000;
    await _open(t, api, balanceOf: (hold) => hold - 2000, incentive: 10000, settle: false);
    expect(_confirmEnabled(t), isFalse);
    await t.pump(kSmBonusPreviewTimeout + const Duration(seconds: 1));
    await t.pump();
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(6000));
    expect(_confirmEnabled(t), isTrue);
    gate.complete();
    await t.pumpAndSettle();
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(3000));
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('сервер «маблағ етмайди» деса — олдиндан ҳисоб қайта сўралади (эскирган сумма қолмайди)', (t) async {
    var answer = 3000;
    final api = FakeSupermarketApi()..previewIncentiveFn = (_) => answer;
    api.placeResults.add(const SmCallError('sm_err_insufficient_funds', 'INSUFFICIENT_FUNDS', details: {'required': 7000, 'balance': 1000}));
    await _open(t, api, balanceOf: (hold) => hold - 2000, incentive: 10000);
    expect(api.previewCalls, [6000]);
    answer = 0; // орада сарф тўхтатилди
    await t.ensureVisible(_k('sm_confirm'));
    await t.tap(_k('sm_confirm'));
    await t.pumpAndSettle();
    expect(api.previewCalls, [6000, 6000]);
    expect(_k('sm_incentive_estimate'), findsNothing);
    expect(_k('sm_wallet_short'), findsOneWidget);
    expect(_confirmEnabled(t), isFalse);
  });

  testWidgets('бонус йўқ (0) — сервер чақирилмайди', (t) async {
    final api = FakeSupermarketApi()..previewIncentiveFn = (_) => 3000;
    await _open(t, api, balance: 500000, incentive: 0);
    expect(api.previewCalls, isEmpty);
    expect(_k('sm_incentive_estimate'), findsNothing);
    expect(_confirmEnabled(t), isTrue);
  });

  testWidgets('товар суммаси ўзгарса — янги сумма учун қайта сўралади, эски жавоб янги суммага қўлланмайди', (t) async {
    // Экран саватни тингламайди: сумма экранда фақат қайта чизилганда ўзгаради (нарх янгиланиши, баланс/бонус оқими) —
    // шу ерда баланс оқими орқали. Биринчи сўров жавоби ушлаб турилади ва кейин келади.
    final gate = Completer<void>();
    final api = FakeSupermarketApi()
      ..previewGate = gate
      ..previewIncentiveFn = (goods) => goods == 6000 ? 1111 : goods ~/ 2;
    final c = _controller(api)..addToCart('p1', 1000);
    final balance = StreamController<int>();
    addTearDown(balance.close);
    await t.binding.setSurfaceSize(const Size(420, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(SmCheckoutScreen(
      initialPin: kSmTestPin,
      controller: c,
      balance: balance.stream,
      incentive: Stream.value(100000),
      pickArea: (_) async => null,
    )));
    balance.add(500000);
    await t.pump();
    await t.pump();
    expect(api.previewCalls, [6000]);
    api.previewGate = null;
    c.addToCart('p1', 1000);
    balance.add(500001);
    await t.pumpAndSettle();
    final goods = c.totals.goodsTotal;
    expect(goods, greaterThan(6000));
    expect(api.previewCalls, [6000, goods]);
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(goods ~/ 2));
    gate.complete(); // эски (6000 учун) жавоб энди келди — янги суммага қўлланмайди
    await t.pumpAndSettle();
    expect(_text(t, 'sm_incentive_estimate'), formatMoney(goods ~/ 2));
    expect(api.previewCalls, [6000, goods]);
  });
}
