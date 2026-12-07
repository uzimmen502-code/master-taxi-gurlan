// «Ҳамкор экрани жуда кеч очилади» (эга 2026-12-07): кабинет битта параллел босқичда юкланади, рўйхатдан ўтиш шакли
// кабинет жавобини қайта сўрамайди, таксономия — каталог кешидан.
import 'dart:async';

import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import '../wholesale/wholesale_orders_fakes.dart' show FakeGeo;
import 'sm_fixture.dart';
import 'sm_partner_fakes.dart';

/// Ҳолат жавоби [gate] тугагунча кутади; чақирувлар тартиби [calls] да.
class _GatedPartnerService extends FakeSmPartnerService {
  _GatedPartnerService({super.state});

  final gate = Completer<void>();
  final calls = <String>[];
  bool failOffers = false;

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async {
    calls.add('reg');
    await gate.future;
    return super.registration(districtId: districtId, businessId: businessId);
  }

  @override
  Future<List<SmPartnerOffer>> myOffers() async {
    calls.add('offers');
    if (failOffers) throw Exception('PARTNER_REQUIRED');
    return super.myOffers();
  }

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async {
    calls.add('orders');
    return super.myOrders();
  }
}

class _TaxCountingApi extends FakeSupermarketApi {
  int taxonomyLoads = 0;

  @override
  Future<SmTaxonomy> loadTaxonomy() async {
    taxonomyLoads++;
    return super.loadTaxonomy();
  }
}

void main() {
  setUp(() {
    SupermarketAccessCache.resetForTest();
    SmCatalogCache.resetForTest();
  });

  testWidgets('кабинет: ҳолат «active» маълум — маҳсулотлар ва буюртмалар ҳолат жавобини КУТМАЙ сўралади', (t) async {
    final svc = _GatedPartnerService(state: 'active');
    await t.pumpWidget(l10nApp(
        home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, partnerStateHint: 'active')));
    await t.pump();
    expect(svc.calls.toSet(), {'reg', 'offers', 'orders'}, reason: 'битта параллел босқич (аввал: reg → кейин offers+orders)');
    svc.gate.complete();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_error')), findsNothing);
    expect(svc.calls.where((c) => c == 'offers').length, 1, reason: 'маҳсулотлар такрор сўралмайди');
  });

  testWidgets('кабинет: ҳолат маълум эмас (ҳамкор эмас) — маҳсулотлар сўралмайди, буюртмалар параллел; рўйхатдан ўтиш картаси', (t) async {
    final svc = _GatedPartnerService();
    await t.pumpWidget(l10nApp(home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy)));
    await t.pump();
    expect(svc.calls.toSet(), {'reg', 'orders'});
    svc.gate.complete();
    await t.pumpAndSettle();
    expect(svc.calls, isNot(contains('offers')));
    expect(find.byKey(const ValueKey('smp_join_text')), findsOneWidget);
  });

  testWidgets('кабинет: эски «active» белгиси, сервер «suspended» — олдиндан сўралган маҳсулотлар хатоси кўрсатилмайди', (t) async {
    final svc = _GatedPartnerService(state: 'suspended')..failOffers = true;
    await t.pumpWidget(l10nApp(
        home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, partnerStateHint: 'active')));
    await t.pump();
    expect(svc.calls, contains('offers'));
    svc.gate.complete();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_join_text')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_error')), findsNothing);
  });

  testWidgets('кабинет: фаол ҳамкор, маҳсулотлар хатоси — хато кўрсатилади (яширилмайди)', (t) async {
    final svc = _GatedPartnerService(state: 'active')..failOffers = true;
    await t.pumpWidget(l10nApp(
        home: SmPartnerScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, partnerStateHint: 'active')));
    svc.gate.complete();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_error')), findsOneWidget);
  });

  testWidgets('рўйхатдан ўтиш шакли: кабинет жавоби берилса — сервер қайта сўралмайди, шакл дарҳол тўлдирилган', (t) async {
    t.view.physicalSize = const Size(400 * 2, 2600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final svc = _GatedPartnerService();
    final info = await FakeSmPartnerService().registration();
    await t.pumpWidget(l10nApp(
        home: SmPartnerRegisterScreen(
            service: svc, initialInfo: info, loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo(), openCabinet: false)));
    await t.pumpAndSettle();
    expect(svc.calls, isEmpty);
    expect(find.text('Олтин Шоли'), findsOneWidget);
  });

  testWidgets('рўйхатдан ўтиш шакли: бизнес объектидан (businessId) — берилган жавоб ишлатилмайди, сервер сўралади', (t) async {
    t.view.physicalSize = const Size(400 * 2, 2600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final svc = _GatedPartnerService()..gate.complete();
    final info = await FakeSmPartnerService().registration();
    await t.pumpWidget(l10nApp(
        home: SmPartnerRegisterScreen(
            service: svc,
            initialInfo: info,
            businessId: 'biz1',
            loadTaxonomy: () async => kSmprTaxonomy,
            geoRepository: FakeGeo(),
            openCabinet: false)));
    await t.pumpAndSettle();
    expect(svc.calls, ['reg']);
  });

  test('таксономия: каталог кешида бўлса — қайта ўқилмайди; кеш йўқ — сервердан', () async {
    final api = _TaxCountingApi();
    expect((await smTaxonomyCachedOrLoad(api)).departments.length, smTaxonomyFixture.departments.length);
    expect(api.taxonomyLoads, 1, reason: 'кеш бўш — сервердан');
    await SmCatalogCache.get(api);
    final loadsAfterCatalog = api.taxonomyLoads;
    final tx = await smTaxonomyCachedOrLoad(api);
    expect(api.taxonomyLoads, loadsAfterCatalog, reason: 'каталог кешидаги таксономия');
    expect(identical(tx, SmCatalogCache.peek(api)!.data.taxonomy), isTrue);
  });
}
