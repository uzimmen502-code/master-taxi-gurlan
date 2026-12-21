// Эга 2026-12-13 («маҳсулот қўшиш мураккаб ва узоқ жараён бўлмасин»): бозор / Улгуржи / завод маҳсулотидан
// «Супермаркетга ҳам қўшиш» — тез йўл. Фаол ҳамкорга кабинет (маҳсулотлар, буюртмалар) юкланмайди: фақат ҳамкор
// ҳолати (сервердан), категориялар, деҳқон гуруҳлари; шакл каталогни (навлар) кутмайди; номдан топилган биринчи мос
// таклиф ажратиб кўрсатилади. Сервер ҳолати фаол бўлмаса — кабинет.
import 'dart:async';

import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_partner_fakes.dart';

Map<String, String> _n(String c, [String? l, String? r]) => {'uz_Cyrl': c, 'uz_Latn': l ?? c, 'ru': r ?? c};
Finder _k(String k) => find.byKey(ValueKey(k));

final _tx = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'grain', 'order': 1, 'names': _n('Ёрма'),
      'groups': [
        {'id': 'rice', 'order': 1, 'names': _n('Гуруч', 'Guruç', 'Рис'), 'unit': 'kg', 'step': 1, 'varieties': [
          {'id': 'lazer', 'names': _n('Лазер', 'Lazer')},
        ]},
        {'id': 'flour', 'order': 2, 'names': _n('Ун', 'Un', 'Мука'), 'unit': 'kg', 'step': 1},
      ],
    },
  ],
  'departments': [
    {'id': 'food', 'order': 0, 'names': _n('Озиқ-овқат'), 'categoryIds': ['grain']},
  ],
});

class _Svc extends FakeSmPartnerService {
  _Svc({super.state = 'active', this.failReg});
  final Object? failReg;
  int regCalls = 0, offersCalls = 0, ordersCalls = 0;
  final upserts = <(String, Map<String, dynamic>)>[];

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) {
    regCalls++;
    if (failReg != null && regCalls == 1) return Future.error(failReg!);
    return super.registration(districtId: districtId, businessId: businessId);
  }

  @override
  Future<List<SmPartnerOffer>> myOffers() {
    offersCalls++;
    return super.myOffers();
  }

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() {
    ordersCalls++;
    return super.myOrders();
  }

  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async {
    upserts.add((sku, offer));
    return 'ps_$sku';
  }
}

SmOffer _catalogOffer(String id, String group, String varId, String name) =>
    SmOffer.fromMap(id, {'name': name, 'smGroupId': group, 'smVariety': {'id': varId, 'names': _n(name)}, 'price': 1000});

Future<bool?> _open(WidgetTester t, _Svc svc, SmOfferPrefill prefill, {Future<List<SmOffer>> Function()? catalog}) async {
  await t.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => t.binding.setSurfaceSize(null));
  bool? result;
  await t.pumpWidget(l10nApp(
    delegate: JsonL10nDelegate(),
    home: Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('go'),
            onPressed: () async {
              result = await Navigator.push<bool>(
                ctx,
                MaterialPageRoute(
                  builder: (_) => SmPartnerQuickAddScreen(
                    prefill: prefill,
                    service: svc,
                    loadTaxonomy: () async => _tx,
                    loadFarmerGroups: () async => const {},
                    loadCatalog: catalog ?? () async => const [],
                    addPhotos: () async => ['https://x/p.jpg'],
                  ),
                ),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    ),
  ));
  await t.tap(_k('go'));
  await t.pumpAndSettle();
  return result;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('фаол ҳамкор: шакл дарров — кабинет (маҳсулотлар, буюртмалар) юкланмайди; энг мос таклиф ажратилган', (t) async {
    final svc = _Svc();
    await _open(t, svc, const SmOfferPrefill(name: 'Гуруч Лазер', price: 18000, imageUrls: ['https://x/p.jpg']));
    expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
    expect(svc.regCalls, 1, reason: 'ҳамкор ҳолати сервердан');
    expect(svc.offersCalls, 0, reason: 'маҳсулотлар рўйхати керак эмас');
    expect(svc.ordersCalls, 0, reason: 'буюртмалар керак эмас');
    expect(find.byType(SmPartnerScreen), findsNothing);
    expect(t.widget<TextField>(_k('smp_f_what')).controller!.text, 'Гуруч Лазер');
    expect(t.widget<ListTile>(_k('smp_what_hit_rice_lazer')).selected, isTrue, reason: 'биринчи мос таклиф ажратилган');
    expect(t.widget<TextField>(_k('smp_f_price')).controller!.text, '18000');
  });

  testWidgets('ҳамкор ўзи ёзса — ажратиш йўқ (фақат кўчирилган ном учун)', (t) async {
    await _open(t, _Svc(), const SmOfferPrefill(name: 'Гуруч Лазер'));
    await t.enterText(_k('smp_f_what'), 'лаз');
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(_k('smp_what_hit_rice_lazer')).selected, isFalse);
  });

  testWidgets('шакл каталогни кутмайди; навлар кейин келса — тугма бўлиб чиқади', (t) async {
    final catalog = Completer<List<SmOffer>>();
    await _open(t, _Svc(), const SmOfferPrefill(name: 'Ун'), catalog: () => catalog.future);
    expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'каталог ҳали келмаган');
    await t.tap(_k('smp_what_hit_flour_'));
    await t.pumpAndSettle();
    expect(_k('smp_f_variety_other'), findsOneWidget, reason: 'тайёр нав йўқ — ёзиш майдони');
    catalog.complete([_catalogOffer('o1', 'flour', 'oliy', 'Олий')]);
    await t.pumpAndSettle();
    expect(_k('smp_variety_oliy'), findsOneWidget, reason: 'каталогдан келган нав');
  });

  testWidgets('каталог хатоси — шакл ишлайверади', (t) async {
    await _open(t, _Svc(), const SmOfferPrefill(name: 'Ун'), catalog: () async => throw Exception('offline'));
    expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
  });

  testWidgets('сақланса — саҳифа `true` билан ёпилади; upsert янги таклиф (createOnly)', (t) async {
    final svc = _Svc();
    bool? result;
    await t.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(l10nApp(
      delegate: JsonL10nDelegate(),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            key: const ValueKey('go'),
            onPressed: () async => result = await Navigator.push<bool>(
              ctx,
              MaterialPageRoute(
                builder: (_) => SmPartnerQuickAddScreen(
                  prefill: const SmOfferPrefill(name: 'Гуруч Лазер', price: 18000, imageUrls: ['https://x/p.jpg']),
                  service: svc,
                  loadTaxonomy: () async => _tx,
                  loadFarmerGroups: () async => const {},
                  loadCatalog: () async => const [],
                ),
              ),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await t.tap(_k('go'));
    await t.pumpAndSettle();
    await t.tap(_k('smp_what_hit_rice_lazer'));
    await t.pumpAndSettle();
    await t.enterText(_k('smp_f_stock'), '5');
    await t.ensureVisible(_k('smp_f_save'));
    await t.tap(_k('smp_f_save'));
    await t.pumpAndSettle();
    expect(svc.upserts, hasLength(1));
    expect(svc.upserts.single.$2['smGroupId'], 'rice');
    expect(svc.upserts.single.$2['imageUrls'], ['https://x/p.jpg']);
    expect(result, isTrue);
    expect(find.byType(SmPartnerQuickAddScreen), findsNothing);
  });

  testWidgets('сервер ҳолати фаол эмас (кеш эскирган) — шакл эмас, кабинет', (t) async {
    final svc = _Svc(state: 'suspended');
    await _open(t, svc, const SmOfferPrefill(name: 'Гуруч'));
    expect(find.byType(SmPartnerOfferDialog), findsNothing);
    expect(find.byType(SmPartnerScreen), findsOneWidget);
    expect(find.byType(SmPartnerQuickAddScreen), findsNothing, reason: 'алмаштирилди');
  });

  // Эга 2026-12-22: дискдаги ҳолат «фаол» — шакл дарров, сервер фонда; сервер «фаол эмас» деса — кабинетга алмаштирилади.
  testWidgets('кеш «фаол»: шакл сервер жавобисиз; сервер «тўхтатилган» — кабинет', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final reg = Completer<SmPartnerRegInfo>();
    final cached = await _Svc().registration();
    await t.pumpWidget(l10nApp(
      delegate: JsonL10nDelegate(),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            key: const ValueKey('go'),
            onPressed: () => Navigator.push<bool>(
              ctx,
              MaterialPageRoute(
                builder: (_) => SmPartnerQuickAddScreen(
                  prefill: const SmOfferPrefill(name: 'Гуруч'),
                  service: _Svc(state: 'suspended'),
                  registration: reg.future,
                  loadCachedRegistration: () async => cached,
                  saveCachedRegistration: (_) async {},
                  loadTaxonomy: () async => _tx,
                  loadFarmerGroups: () async => const {},
                  loadCatalog: () async => const [],
                ),
              ),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await t.tap(_k('go'));
    await t.pumpAndSettle();
    expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'сервер жавоби кутилмади');
    reg.complete(await _Svc(state: 'suspended').registration());
    await t.pumpAndSettle();
    expect(find.byType(SmPartnerOfferDialog), findsNothing);
    expect(find.byType(SmPartnerScreen), findsOneWidget);
    expect(find.byType(SmPartnerQuickAddScreen), findsNothing, reason: 'алмаштирилди');
  });

  test('SmPartnerRegDisk: фақат қарор майдонлари (PII йўқ), телефон бўйича, 7 кун, тозалаш', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final full = SmPartnerRegInfo.fromMap({
      'offerVersion': 'v1',
      'state': 'active',
      'supermarketOpen': true,
      'partner': {'companyName': 'Олтин', 'stir': '123456789', 'address': 'Гурлан', 'directions': ['food']},
    });
    final t0 = DateTime(2026, 12, 22, 10);
    await SmPartnerRegDisk.write('+998 90 111 11 11', full, now: t0);
    final raw = (await SharedPreferences.getInstance()).getString(SmPartnerRegDisk.keyFor('998901111111'))!;
    expect(raw.contains('Олтин') || raw.contains('123456789') || raw.contains('Гурлан'), isFalse, reason: '40-банд');
    final back = (await SmPartnerRegDisk.read('901111111', now: t0.add(const Duration(days: 6))))!;
    expect((back.state, back.supermarketOpen), ('active', true));
    expect(back.directions, ['food']);
    expect(back.usesSmFormFor('farm', _tx), isTrue);
    expect(await SmPartnerRegDisk.read('998901111111', now: t0.add(const Duration(days: 8))), isNull, reason: 'эски');
    expect(await SmPartnerRegDisk.read('998902222222', now: t0), isNull, reason: 'бошқа телефон');
    expect(await SmPartnerRegDisk.read('', now: t0), isNull);
    await SmPartnerRegDisk.clearAll();
    expect(await SmPartnerRegDisk.read('998901111111', now: t0), isNull);
  });

  testWidgets('ҳолат юкланмаса — хабар ва «Қайта уриниш»', (t) async {
    final svc = _Svc(failReg: Exception('network'));
    await _open(t, svc, const SmOfferPrefill(name: 'Гуруч'));
    expect(_k('smp_quick_error'), findsOneWidget);
    expect(find.byType(SmPartnerOfferDialog), findsNothing);
    await t.tap(_k('smp_quick_retry'));
    await t.pumpAndSettle();
    expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
    expect(svc.regCalls, 2);
  });

  // Ягона карта тугмаси қайси саҳифани очади (ҳақиқий сервисларсиз — фақат танлов).
  test('ягона карта: фаол + кўчириш — тез йўл; фаол — кабинет; тўхтатилган + кўчириш — кабинет; йўқ — рўйхатдан ўтиш', () {
    const p = SmOfferPrefill(name: 'Гуруч');
    expect(const SmBecomePartnerBanner(state: 'active', prefill: p).target(), isA<SmPartnerQuickAddScreen>());
    expect(const SmBecomePartnerBanner(state: 'active').target(), isA<SmPartnerScreen>());
    expect(const SmBecomePartnerBanner(state: 'suspended', prefill: p).target(), isA<SmPartnerScreen>());
    expect(const SmBecomePartnerBanner(state: 'offer_update', prefill: p).target(), isA<SmPartnerScreen>());
    final reg = const SmBecomePartnerBanner(state: 'none', prefill: p, businessId: 'b1').target();
    expect(reg, isA<SmPartnerRegisterScreen>());
    expect((reg as SmPartnerRegisterScreen).offerPrefill, same(p));
    expect((const SmBecomePartnerBanner(state: 'active').target() as SmPartnerScreen).offerPrefill, isNull,
        reason: 'кабинет энди кўчириш шаклини ўзи очмайди (тез йўл бор)');
  });
}
