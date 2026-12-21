// 2-тўлқин (эга 2026-12-15 «2-тўлқинни бошла»; тезлик аудити 12-14, 12.4 A гуруҳи): ҳамкор кабинети маҳсулотлар келиши
// билан чизилади (буюртмалар ва ҳолат кейин); «Маҳсулот қўшиш» дарҳол очилади, икки марта босилса — битта шакл;
// бозор «+»и параллел ва бир марта; расмлар — чеклов, 3 тадан параллел, етим файлларсиз; SKU_EXISTS қайта уринишда.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:ava_gurlan/features/business_map/screens/business_product_form_screen.dart';
import 'package:ava_gurlan/features/my_shop/my_shop_entry.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart' show SupermarketAccessCache;
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:ava_gurlan/features/wholesale/services/wholesale_import_service.dart';
import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'sm_partner_fakes.dart';

Finder _k(String k) => find.byKey(ValueKey(k));
Map<String, String> _n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};

/// Битта категория — шакл тўлдириш йўли `sm_partner_test` даги каби.
final _tx = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'vegetables', 'order': 1, 'icon': 'vegetables', 'names': _n('Сабзавот'),
      'groups': [
        {'id': 'potato', 'order': 1, 'names': _n('Картошка'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': []},
      ],
    },
  ],
});

SmPartnerOffer _offer(String sku) => SmPartnerOffer.fromMap({
      'productId': 'ps_k_$sku', 'sku': sku, 'name': 'Гуруч $sku', 'price': 18000, 'smGroupId': 'rice', 'stock': 10,
      'smModeration': 'approved', 'smPartnerStatus': 'active', 'smStatus': 'active',
    });

/// Ҳолат ва буюртмалар жавоби дарвоза очилгунча кутади.
class _GateSvc extends FakeSmPartnerService {
  _GateSvc() : super(state: 'active');
  final regGate = Completer<void>();
  final ordersGate = Completer<void>();
  int regCalls = 0;
  int offersCalls = 0;
  List<SmPartnerOffer> offers = [_offer('s1')];

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    regCalls++;
    await regGate.future;
    return super.registration(districtId: districtId, businessId: businessId);
  }

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async {
    await ordersGate.future;
    return super.myOrders();
  }

  @override
  Future<List<SmPartnerOffer>> myOffers() async {
    offersCalls++;
    return offers;
  }
}

/// upsert жавоблари навбат билан ([results]: Exception — ташланади, String — productId).
class _SaveSvc extends FakeSmPartnerService {
  _SaveSvc() : super(state: 'active');
  final results = <Object>[];
  final calls = <(String, Map<String, dynamic>, bool)>[];

  /// Берилса — жавоб шу очилгунча кутади (секин тармоқ).
  Completer<void>? gate;

  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async {
    calls.add((sku, offer, createOnly));
    final g = gate;
    if (g != null) await g.future;
    final r = results.isEmpty ? 'ps_k_$sku' : results.removeAt(0);
    if (r is Exception) throw r;
    return r as String;
  }
}

Future<void> _big(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SmPartnerRegCache.invalidate();
    SupermarketAccessCache.resetForTest();
  });

  group('кабинет: маҳсулотлар буюртмаларни ва ҳолатни кутмайди', () {
    testWidgets('«active» белгиси: маҳсулотлар дарров; буюртмалар карточкасида кичик лоадер; ҳолат келгач «қўшиш» ёқилади', (t) async {
      await _big(t);
      final svc = _GateSvc();
      await t.pumpWidget(l10nApp(home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, partnerStateHint: 'active')));
      await t.pump();
      await t.pump();
      expect(_k('smp_offer_s1'), findsOneWidget, reason: 'рўйхат ҳолат ва буюртмаларни кутмай чизилди');
      expect(find.byType(CircularProgressIndicator).evaluate().length, 1, reason: 'бутун экран спиннери йўқ — фақат карточкадаги');
      expect(_k('smp_orders_loading'), findsOneWidget);
      expect(t.widget<FloatingActionButton>(_k('smp_add')).onPressed, isNull, reason: 'йўналишлар ҳали маълум эмас');

      svc.regGate.complete();
      await t.pump();
      await t.pump();
      expect(t.widget<FloatingActionButton>(_k('smp_add')).onPressed, isNotNull);
      expect(_k('smp_orders_loading'), findsOneWidget, reason: 'буюртмалар ҳали келмаган');
      expect(svc.offersCalls, 1, reason: 'маҳсулотлар такрор сўралмайди');

      svc.ordersGate.complete();
      await t.pumpAndSettle();
      expect(_k('smp_orders_loading'), findsNothing);
      expect(_k('smp_orders_badge'), findsOneWidget, reason: 'фейкда 1 та «Тайёр» кутаётган буюртма');
    });

    testWidgets('белгисиз: ҳолатдан кейин маҳсулотлар, буюртмалар кутилмайди', (t) async {
      await _big(t);
      final svc = _GateSvc();
      await t.pumpWidget(l10nApp(home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy)));
      await t.pump();
      expect(_k('smp_offer_s1'), findsNothing);
      svc.regGate.complete();
      await t.pump();
      await t.pump();
      expect(_k('smp_offer_s1'), findsOneWidget);
      expect(_k('smp_orders_loading'), findsOneWidget);
      svc.ordersGate.complete();
      await t.pumpAndSettle();
      expect(_k('smp_orders_badge'), findsOneWidget);
    });

    testWidgets('тез йўлдан берилган ҳолат — кабинет уни қайта сўрамайди (бир марта)', (t) async {
      await _big(t);
      final svc = _GateSvc()..ordersGate.complete();
      final given = await FakeSmPartnerService(state: 'suspended').registration();
      await t.pumpWidget(l10nApp(
          home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, partnerStateHint: 'suspended', initialRegistration: given)));
      await t.pumpAndSettle();
      expect(svc.regCalls, 0);
      expect(_k('smp_join_text'), findsOneWidget);
    });
  });

  group('«Маҳсулот қўшиш»', () {
    testWidgets('шакл каталогни (≤2000 таклиф) кутмай дарров очилади; икки марта босилса — битта шакл; навлар кейин келади', (t) async {
      await _big(t);
      final catalog = Completer<List<SmOffer>>();
      var catalogCalls = 0;
      await t.pumpWidget(l10nApp(
        home: SmPartnerScreen(
          service: FakeSmPartnerService(state: 'active'),
          loadTaxonomy: () async => kSmprTaxonomy,
          loadCatalog: (_) {
            catalogCalls++;
            return catalog.future;
          },
          loadFarmerGroups: () => Completer<Set<String>>().future,
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(_k('smp_add'));
      await t.tap(_k('smp_add'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'каталог ҳали келмаган, деҳқон гуруҳлари ҳам');
      expect(catalogCalls, 1);
      catalog.complete([
        SmOffer.fromMap('c1', {'name': 'Гуруч Кенжа', 'smGroupId': 'rice', 'smVariety': {'id': 'kenja', 'names': _n('Кенжа')}, 'price': 1000}),
      ]);
      await t.pumpAndSettle();
      await t.enterText(_k('smp_f_what'), 'кенжа');
      await t.pumpAndSettle();
      expect(_k('smp_what_hit_rice_kenja'), findsOneWidget, reason: 'кейин келган нав шаклда');
      await t.tap(_k('smp_f_close'));
      await t.pumpAndSettle();
      await t.tap(_k('smp_add'));
      await t.pumpAndSettle();
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget, reason: 'ёпилгач яна очилади');
      expect(catalogCalls, 1, reason: 'навлар экранда эсда');
    });
  });

  group('расмлар: чеклов, параллел юклаш, етим файллар', () {
    test('smUploadPhotos: бир вақтда кўпи билан 3 та; тартиб сақланади; биттаси хато — қолганлари қолади', () async {
      var active = 0;
      var maxActive = 0;
      final gates = [for (var i = 0; i < 7; i++) Completer<void>()];
      final progress = <int>[];
      final f = smUploadPhotos<int>([for (var i = 0; i < 7; i++) i], (i) async {
        active++;
        maxActive = max(maxActive, active);
        await gates[i].future;
        active--;
        if (i == 4) throw Exception('upload');
        return 'u$i';
      }, onProgress: (d, _) => progress.add(d));
      await pumpEventQueue();
      expect(active, 3);
      for (final g in gates.reversed) {
        g.complete();
        await pumpEventQueue();
      }
      final r = await f;
      expect(maxActive, 3);
      expect(r.urls, ['u0', 'u1', 'u2', 'u3', 'u5', 'u6'], reason: 'танланган тартибда');
      expect(r.failed, 1);
      expect(progress, [1, 2, 3, 4, 5, 6, 7]);
    });

    testWidgets('бўш жойдан ортиқ танланмайди; олиб ташланган ва сақланмаган расмлар ўчирилади, бозор расмига тегилмайди', (t) async {
      await _big(t);
      final maxAsked = <int>[];
      final uploaded = <String>[];
      final deleted = <String>[];
      Widget dialog() => SmPartnerOfferDialog(
            service: _SaveSvc(),
            taxonomy: _tx,
            prefill: const SmOfferPrefill(name: 'Картошка', imageUrls: ['https://market/m1.jpg']),
            pickPhotos: (max) async {
              maxAsked.add(max);
              return [for (var i = 0; i < 7; i++) XFile('p$i.jpg')];
            },
            uploadPhoto: (f) async {
              uploaded.add(f.path);
              return 'https://up/${f.path}';
            },
            deletePhotos: (urls) async => deleted.addAll(urls),
          );
      await t.pumpWidget(l10nApp(home: Scaffold(body: dialog())));
      await t.pumpAndSettle();
      await t.tap(_k('smp_f_photos'));
      await t.pumpAndSettle();
      expect(maxAsked, [4], reason: '5 тадан 1 таси бозор расми');
      expect(uploaded, ['p0.jpg', 'p1.jpg', 'p2.jpg', 'p3.jpg'], reason: 'фақат бўш жойча юкланди');
      expect(_k('smp_f_photos'), findsNothing, reason: '5/5 — қўшиш катаги йўқ');
      await t.tap(_k('smp_photo_remove_2'));
      await t.pumpAndSettle();
      expect(deleted, ['https://up/p1.jpg'], reason: 'шу шаклда юкланган, ҳеч қаерга юборилмаган');
      await t.tap(_k('smp_photo_remove_0'));
      await t.pumpAndSettle();
      expect(deleted, ['https://up/p1.jpg'], reason: 'бозор маҳсулоти расми ўчирилмайди');
      await t.pumpWidget(const MaterialApp(home: SizedBox()));
      await t.pumpAndSettle();
      expect(deleted.toSet(), {'https://up/p1.jpg', 'https://up/p0.jpg', 'https://up/p2.jpg', 'https://up/p3.jpg'},
          reason: 'сақланмай ёпилди — шу шаклда юкланганлар етим қолмайди');
      expect(deleted, isNot(contains('https://market/m1.jpg')));
    });

    testWidgets('сақлангандан кейин ёпилса — ҳеч нарса ўчирилмайди; таҳрирда аввалги расмлар ҳеч қачон ўчирилмайди', (t) async {
      await _big(t);
      final deleted = <String>[];
      final existing = SmPartnerOffer.fromMap({
        'productId': 'ps_k_e1', 'sku': 'e1', 'name': 'Картошка Қизил', 'price': 6000, 'smGroupId': 'potato', 'stock': 10,
        'smVariety': {'id': 'qizil', 'names': _n('Қизил')}, 'imageUrls': ['https://saved/s1.jpg'],
      });
      bool? result;
      await t.pumpWidget(l10nApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              key: const ValueKey('go'),
              onPressed: () async => result = await showDialog<bool>(
                context: ctx,
                builder: (_) => SmPartnerOfferDialog(
                  service: _SaveSvc(),
                  taxonomy: _tx,
                  initial: existing,
                  pickPhotos: (max) async => [XFile('n1.jpg')],
                  uploadPhoto: (f) async => 'https://up/${f.path}',
                  deletePhotos: (urls) async => deleted.addAll(urls),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await t.tap(_k('go'));
      await t.pumpAndSettle();
      await t.tap(_k('smp_photo_remove_0'));
      await t.pumpAndSettle();
      expect(deleted, isEmpty, reason: 'сақланган таклиф расми');
      await t.tap(_k('smp_f_photos'));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('smp_f_save'));
      await t.tap(_k('smp_f_save'));
      await t.pumpAndSettle();
      expect(result, isTrue);
      expect(deleted, isEmpty, reason: 'янги расм таклифга сақланди');
    });
  });

  group('сақлаш: икки марта босиш ва SKU_EXISTS', () {
    Future<void> fill(WidgetTester t) async {
      await t.tap(_k('smp_what_manual'));
      await t.pumpAndSettle();
      await t.tap(_k('smp_f_group_vegetables'));
      await t.pumpAndSettle();
      await t.tap(find.text('Картошка').last);
      await t.pumpAndSettle();
      await t.enterText(_k('smp_f_variety_other'), 'Қизил');
      await t.enterText(_k('smp_f_price'), '6000');
      await t.enterText(_k('smp_f_stock'), '10');
      await t.tap(_k('smp_f_photos'));
      await t.pumpAndSettle();
    }

    Future<bool? Function()> host(WidgetTester t, _SaveSvc svc) async {
      bool? result;
      await t.pumpWidget(l10nApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              key: const ValueKey('go'),
              onPressed: () async => result = await showDialog<bool>(
                context: ctx,
                builder: (_) => SmPartnerOfferDialog(service: svc, taxonomy: _tx, addPhotos: () async => ['https://x/p.jpg']),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      return () => result;
    }

    testWidgets('тармоқ узилди, қайта уриниш SKU_EXISTS (шу шакл артикули, маълумот бир хил) — «сақланди»', (t) async {
      await _big(t);
      final svc = _SaveSvc();
      final result = await host(t, svc);
      await t.tap(_k('go'));
      await t.pumpAndSettle();
      await fill(t);
      svc.results.add(FirebaseFunctionsException(code: 'unavailable', message: 'network'));
      svc.gate = Completer<void>();
      await t.ensureVisible(_k('smp_f_save'));
      await t.tap(_k('smp_f_save'));
      await t.tap(_k('smp_f_save'), warnIfMissed: false);
      await t.pump();
      expect(svc.calls, hasLength(1), reason: 'жавоб келгунча икки марта босиш — битта сақлаш');
      svc.gate!.complete();
      svc.gate = null;
      await t.pumpAndSettle();
      expect(svc.calls, hasLength(1));
      expect(_k('smp_f_error'), findsOneWidget);
      final sku = svc.calls.single.$1;
      svc.results.add(FirebaseFunctionsException(
          code: 'failed-precondition', message: 'SKU', details: {'code': 'SKU_EXISTS', 'productId': 'ps_k_$sku'}));
      await t.tap(_k('smp_f_save'));
      await t.pumpAndSettle();
      expect(svc.calls.map((c) => c.$1).toSet(), {sku}, reason: 'артикул шу шаклники');
      expect(result(), isTrue, reason: 'аввалги уриниш серверда сақланган');
    });

    testWidgets('маълумот ўзгартирилган бўлса — SKU_EXISTS «сақланди» деб ҳисобланмайди (хато қолади)', (t) async {
      await _big(t);
      final svc = _SaveSvc();
      final result = await host(t, svc);
      await t.tap(_k('go'));
      await t.pumpAndSettle();
      await fill(t);
      svc.results.add(FirebaseFunctionsException(code: 'unavailable', message: 'network'));
      await t.ensureVisible(_k('smp_f_save'));
      await t.tap(_k('smp_f_save'));
      await t.pumpAndSettle();
      final sku = svc.calls.single.$1;
      await t.enterText(_k('smp_f_price'), '6500');
      svc.results.add(FirebaseFunctionsException(
          code: 'failed-precondition', message: 'SKU', details: {'code': 'SKU_EXISTS', 'productId': 'ps_k_$sku'}));
      await t.ensureVisible(_k('smp_f_save'));
      await t.tap(_k('smp_f_save'));
      await t.pumpAndSettle();
      expect(result(), isNull, reason: 'шакл очиқ');
      expect(_k('smp_f_error'), findsOneWidget);
    });

    test('smpSkuExistsRetryProductId: шартлар (код, артикул, олдинги юборилган маълумот)', () {
      FirebaseFunctionsException e(Map<String, dynamic>? d) => FirebaseFunctionsException(code: 'failed-precondition', message: 'x', details: d);
      const sent = '{"price":1}';
      expect(smpSkuExistsRetryProductId(e({'code': 'SKU_EXISTS', 'productId': 'ps_k_m1'}), sku: 'm1', sent: sent, sentBefore: const [sent]), 'ps_k_m1');
      expect(smpSkuExistsRetryProductId(e({'code': 'SKU_EXISTS', 'productId': 'ps_k_m1'}), sku: 'm1', sent: sent, sentBefore: const []), isNull,
          reason: 'биринчи уриниш — бошқа жойда яратилган');
      expect(smpSkuExistsRetryProductId(e({'code': 'SKU_EXISTS', 'productId': 'ps_k_m1'}), sku: 'm1', sent: sent, sentBefore: const ['{"price":2}']),
          isNull, reason: 'маълумот бошқа');
      expect(smpSkuExistsRetryProductId(e({'code': 'SKU_EXISTS', 'productId': 'ps_k_m2'}), sku: 'm1', sent: sent, sentBefore: const [sent]), isNull,
          reason: 'бошқа артикул');
      expect(smpSkuExistsRetryProductId(e({'code': 'PRICE_INVALID'}), sku: 'm1', sent: sent, sentBefore: const [sent]), isNull);
      expect(smpSkuExistsRetryProductId(Exception('x'), sku: 'm1', sent: sent, sentBefore: const [sent]), isNull);
    });
  });

  group('бозор «+» (Деҳқон, Гўшт, Маиший)', () {
    // Эга 2026-12-22: шакл дўкон номини КУТМАЙДИ (аввал: ном ва ҳолат иккаласи кутиларди).
    testWidgets('ном ва ҳолат параллел; «фаол» — ҳолат сўрови шу заҳоти ва тез йўлга узатилади; шакл номни кутмайди; '
        'дарров белги; икки марта босилса — битта', (t) async {
      final log = <String>[];
      final nameC = Completer<String>();
      final stateC = Completer<String>();
      final regC = Completer<SmPartnerRegInfo>();
      final pushed = <Widget>[];
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => openNewProduct(
                  context,
                  market: 'farm',
                  ownPhone: () async => '998901111111',
                  loadName: (_) {
                    log.add('name');
                    return nameC.future;
                  },
                  smPartnerState: () {
                    log.add('state');
                    return stateC.future;
                  },
                  smRegistration: (_) {
                    log.add('reg');
                    return regC.future;
                  },
                  push: (s) async => pushed.add(s),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pump();
      await t.tap(find.text('go'), warnIfMissed: false);
      await t.pump();
      expect(log, ['name', 'state'], reason: 'параллел (аввал: ном → кейин ҳолат); иккинчи босиш эътиборсиз');
      expect(_k('new_product_opening'), findsOneWidget, reason: 'босилиши билан белги');
      stateC.complete('active');
      await t.pump();
      await t.pump();
      expect(log, ['name', 'state', 'reg'], reason: 'ҳолат сўрови ном кутилмай бошланди');
      expect(pushed, hasLength(1), reason: 'шакл номни кутмайди (эга 2026-12-22)');
      final q = pushed.single as SmPartnerQuickAddScreen;
      expect(q.registration, isNotNull, reason: 'тез йўл ҳолатни қайта сўрамайди');
      expect(_k('new_product_opening'), findsNothing);
      nameC.complete('Дўкон');
      expect(await (q.marketForm!('') as BusinessProductFormScreen).shopNameLater, 'Дўкон', reason: 'ном сақлашда олинади');
      regC.complete(await FakeSmPartnerService(state: 'active').registration());
      await t.tap(find.text('go'));
      await t.pump();
      expect(log.where((x) => x == 'name').length, 2, reason: 'шакл очилгач ҳимоя бўшайди');
    });

    testWidgets('дискдаги ҳолат «фаол» — сервер ҳолати сўрови белгини КУТМАЙ бошланади; диск ҳолати тез йўлга узатилади',
        (t) async {
      final log = <String>[];
      final stateC = Completer<String>();
      final pushed = <Widget>[];
      final cached = await FakeSmPartnerService(state: 'active').registration();
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => openNewProduct(
                context,
                market: 'farm',
                ownPhone: () async => '998901111111',
                loadName: (_) async => 'Дўкон',
                smCachedRegistration: (_) async => cached,
                smPartnerState: () {
                  log.add('state');
                  return stateC.future;
                },
                smRegistration: (_) {
                  log.add('reg');
                  return Completer<SmPartnerRegInfo>().future;
                },
                push: (s) async => pushed.add(s),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pump();
      expect(log, ['state', 'reg'], reason: 'белги ҳали келмаган — сервер сўрови аллақачон кетди');
      stateC.complete('active');
      await t.pump();
      await t.pump();
      expect(log.where((x) => x == 'reg').length, 1, reason: 'бир марта');
      final q = pushed.single as SmPartnerQuickAddScreen;
      expect(await q.loadCachedRegistration!(), same(cached));
    });

    testWidgets('дискда ҳолат йўқ ёки «фаол» эмас — сервер сўрови белгидан кейин (ҳамкор бўлмаганга ортиқча чақирув йўқ)',
        (t) async {
      for (final disk in <String?>[null, 'suspended']) {
        final log = <String>[];
        final cached = disk == null ? null : await FakeSmPartnerService(state: disk).registration();
        await t.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => openNewProduct(
                  context,
                  market: 'farm',
                  ownPhone: () async => '998901111111',
                  loadName: (_) async => 'Дўкон',
                  smCachedRegistration: (_) async => cached,
                  smPartnerState: () async {
                    log.add('state');
                    return 'none';
                  },
                  smRegistration: (_) {
                    log.add('reg');
                    return Completer<SmPartnerRegInfo>().future;
                  },
                  push: (s) async {},
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ));
        await t.tap(find.text('go'));
        await t.pumpAndSettle();
        expect(log, ['state'], reason: '$disk');
      }
    });

    testWidgets('тез йўл берилган ҳолатни кутади — partnerGetSmRegistration иккинчи марта чақирилмайди', (t) async {
      await _big(t);
      final svc = _GateSvc()..regGate.complete();
      final given = FakeSmPartnerService(state: 'active').registration();
      await t.pumpWidget(l10nApp(
        home: SmPartnerQuickAddScreen(
          market: 'farm',
          service: svc,
          registration: given,
          loadTaxonomy: () async => kSmprTaxonomy,
          loadFarmerGroups: () async => const {},
          loadCatalog: () async => const [],
        ),
      ));
      await t.pumpAndSettle();
      expect(svc.regCalls, 0);
      expect(find.byType(SmPartnerOfferDialog), findsOneWidget);
    });

    test('SmPartnerRegCache: 30 с ичида қайта сўралмайди; бир вақтдагилар битта; бошқа фойдаланувчи, муддат, хато, тозалаш', () async {
      var calls = 0;
      Object? fail;
      final svc = _CountSvc(() {
        calls++;
        final f = fail;
        if (f != null) throw f;
      });
      final t0 = DateTime.now();
      await Future.wait([SmPartnerRegCache.get(svc, userKey: 'a'), SmPartnerRegCache.get(svc, userKey: 'a')]);
      expect(calls, 1);
      await SmPartnerRegCache.get(svc, userKey: 'a', now: t0.add(const Duration(seconds: 29)));
      expect(calls, 1);
      await SmPartnerRegCache.get(svc, userKey: 'a', now: t0.add(const Duration(seconds: 31)));
      expect(calls, 2, reason: '30 с ўтди');
      await SmPartnerRegCache.get(svc, userKey: 'b');
      expect(calls, 3, reason: 'бошқа фойдаланувчи');
      SmPartnerRegCache.invalidate();
      fail = Exception('offline');
      await expectLater(SmPartnerRegCache.get(svc, userKey: 'b'), throwsException);
      fail = null;
      await SmPartnerRegCache.get(svc, userKey: 'b');
      expect(calls, 5, reason: 'хато кешланмайди');
    });
  });

  test('Excel base64 — UI thread\'дан ташқарида, натижа бир хил', () async {
    final bytes = Uint8List.fromList([for (var i = 0; i < 300000; i++) i % 251]);
    expect(await WholesaleImportService.fileBase64(bytes), base64Encode(bytes));
  });
}

class _CountSvc extends FakeSmPartnerService {
  _CountSvc(this.onCall) : super(state: 'active');
  final void Function() onCall;

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    onCall();
    return super.registration(districtId: districtId, businessId: businessId);
  }
}
