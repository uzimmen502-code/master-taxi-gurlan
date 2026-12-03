// «AVA ҳамкори» (эга 2026-12-03): шакл текшируви, вилоят сузгичи, ставка ўгириш, рўйхатдан ўтиш ва кабинет дарвозаси.
import 'package:ava_gurlan/features/admin_web/screens/supermarket_partner_registry_admin.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/wholesale/widgets/ship_from_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import '../wholesale/wholesale_orders_fakes.dart' show FakeGeo;
import 'sm_partner_fakes.dart';

const _place = ShipFromDraft(regionId: 'xorazm', districtId: 'gurlan', address: 'Навбаҳор МФЙ, 5-уй', lat: 41.84, lng: 60.39);

void main() {
  group('smPartnerRegProblems', () {
    test('тўлиқ — хато йўқ', () {
      expect(
        smPartnerRegProblems(legalStatus: 'farm', companyName: 'Ферма', ownerName: 'Алиев Вали', place: _place, directions: ['food'], accepted: true, stir: '305 123 456'),
        isEmpty,
      );
    });
    test('бўш — барча майдон хатоси; харитасиз жой — place', () {
      final p = smPartnerRegProblems(
          legalStatus: '', companyName: 'A', ownerName: 'Ва', place: const ShipFromDraft(regionId: 'xorazm', districtId: 'gurlan', address: 'Навбаҳор 5'),
          directions: const [], accepted: false);
      expect(p.keys.toSet(), {'legal', 'stir', 'company', 'owner', 'place', 'directions', 'offer'}, reason: 'СТИР — мажбурий (эга 2026-12-03)');
      expect(p['place'], 'wholesale_err_location_required');
    });
    test('мақом — фақат 5 та', () {
      expect(kSmLegalStatuses, ['legal_entity', 'yatt', 'farm', 'dehqon', 'self_employed']);
      expect(smPartnerRegProblems(legalStatus: 'wholesaler', companyName: 'Ферма', ownerName: 'Алиев', place: _place, directions: ['food'], accepted: true, stir: '305123456').keys,
          ['legal']);
    });
  });

  test('вилоят сузгичи: ўз вилояти — кўринади; бошқа — йўқ; вилоятсиз таклиф/харидор — кўринади', () {
    SmOffer o(String region) => SmOffer.fromMap('ps_1', {'smGroupId': 'rice', 'smRegionId': region, 'price': 1000, 'smStatus': 'active'});
    expect(smOfferInBuyerRegion(o('xorazm'), 'xorazm'), isTrue);
    expect(smOfferInBuyerRegion(o('toshkent_sh'), 'xorazm'), isFalse);
    expect(smOfferInBuyerRegion(o(''), 'xorazm'), isTrue);
    expect(smOfferInBuyerRegion(o('toshkent_sh'), ''), isTrue);
  });

  test('ставка: фоиз матни ↔ бутун bps (float йўқ), 0..50 %', () {
    expect([smPercentToBps('8'), smPercentToBps('2,5'), smPercentToBps('2.05'), smPercentToBps('0'), smPercentToBps('50')], [800, 250, 205, 0, 5000]);
    expect([smPercentToBps(''), smPercentToBps('  ')], [null, null]);
    expect([smPercentToBps('51'), smPercentToBps('2.555'), smPercentToBps('-1'), smPercentToBps('abc')], [-1, -1, -1, -1]);
    expect([smBpsToPercent(800), smBpsToPercent(250), smBpsToPercent(205), smBpsToPercent(null)], ['8', '2,5', '2,05', '']);
  });

  testWidgets('рўйхатдан ўтиш: олдиндан тўлдирилган, мақом+йўналиш+оферта танланса — серверга тўғри маълумот', (t) async {
    t.view.physicalSize = const Size(400 * 2, 2600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final svc = FakeSmPartnerService();
    await t.pumpWidget(l10nApp(home: SmPartnerRegisterScreen(service: svc, loadTaxonomy: () async => kSmprTaxonomy, geoRepository: FakeGeo(), openCabinet: false)));
    await t.pumpAndSettle();
    expect(find.text('Олтин Шоли'), findsOneWidget, reason: 'Улгуржи профилидан');
    await t.tap(find.byKey(const ValueKey('smpr_submit')));
    await t.pump();
    expect(find.byKey(const ValueKey('smpr_err_legal')), findsOneWidget, reason: 'мақом янгидан танланади');
    expect(svc.registered, isEmpty);
    await t.tap(find.byKey(const ValueKey('smpr_legal_dehqon')));
    await t.enterText(find.byKey(const ValueKey('smpr_stir')), '305123456');
    await t.tap(find.byKey(const ValueKey('smpr_dir_food')));
    await t.tap(find.byKey(const ValueKey('smpr_dir_household_chem')));
    await t.tap(find.byKey(const ValueKey('smpr_accept')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('smpr_submit')));
    await t.pumpAndSettle();
    expect(svc.registered, hasLength(1));
    final r = svc.registered.single;
    expect([r['offerVersion'], r['legalStatus'], r['districtId'], r['lat'], r['directions']],
        ['partner-offer-v1', 'dehqon', 'gurlan', 41.84, ['food', 'household_chem']]);
    expect(r.containsKey('phone'), isFalse, reason: 'телефон клиентдан юборилмайди');
    expect(r['stir'], '305123456');
  });

  testWidgets('кабинет: ҳамкор эмас — таклифлар ўрнига «Ҳамкор бўлиш»; фаол — сарлавҳа карточкаси', (t) async {
    await t.pumpWidget(l10nApp(home: SmPartnerScreen(service: FakeSmPartnerService(), loadTaxonomy: () async => kSmprTaxonomy)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_join_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_add')), findsNothing);
    await t.pumpWidget(l10nApp(home: SmPartnerScreen(key: const ValueKey('active'), service: FakeSmPartnerService(state: 'active'), loadTaxonomy: () async => kSmprTaxonomy)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_partner_header')), findsOneWidget);
    expect(find.byKey(const ValueKey('smp_add')), findsOneWidget);
  });

  testWidgets('тўхтатилган ҳамкор: «Ҳамкор бўлиш» тугмаси йўқ', (t) async {
    await t.pumpWidget(l10nApp(home: SmPartnerScreen(service: FakeSmPartnerService(state: 'suspended'), loadTaxonomy: () async => kSmprTaxonomy)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smp_join_btn')), findsNothing);
    expect(find.byKey(const ValueKey('smp_join_text')), findsOneWidget);
  });
}
