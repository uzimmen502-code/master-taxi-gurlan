// Эга 2026-12-06: бош экран йўналишлари ягона манбаси (`home_directions.dart`) — бош экран виджетлари ва админ
// «Ҳудудлар ва хизматлар» шу маълумотдан ўқийди. Бу тест бош экран коди шу жадвалларга боғлиқлигини қулфлайди.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/home/home_directions.dart';
import 'package:ava_gurlan/features/home/home_services_catalog.dart' show HomeServiceActions, buildHomeServices;
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/service_spotlight_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _adult = '${DateTime.now().year - 30}-01-01';

void main() {
  testWidgets('buildHomeServices: плиткалар тартиби, ёрлиқ калити ва дарвозаси = kHomeServiceLabelKeys / homeServiceGateFor',
      (t) async {
    late List<ServiceSpotlightItem> items;
    // AppLocalizations йўқ — `context.tr` калитнинг ўзини қайтаради: ёрлиқ = калит.
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        items = buildHomeServices(
          context,
          a: HomeServiceActions(
            push: (_) async {},
            openModule: (_) async {},
            openYukModule: (_, __) async {},
            openPayment: (_) async {},
            openDating: () async {},
            showComingSoon: () {},
          ),
        );
        return const SizedBox();
      }),
    ));
    expect(items.map((e) => e.moduleId).toList(), kHomeServiceLabelKeys.keys.toList());
    for (final e in items) {
      expect(e.label, kHomeServiceLabelKeys[e.moduleId], reason: e.moduleId);
      expect(e.gate, homeServiceGateFor(e.moduleId), reason: e.moduleId);
    }
  });

  test('kHomeAdsServicesCardModules ↔ homeAdsServicesCardIds дарвозалари бир хил', () {
    for (final MapEntry(key: card, value: modules) in kHomeAdsServicesCardModules.entries) {
      final isRestaurants = card == 'restaurants';
      // Суғурта сервер босқичи очиқ деб (эга 2026-12-06: карточка = босқич ВА модул) — дарвоза фақат модул.
      final on = homeAdsServicesCardIds(
        isVisible: (id) => modules.contains(id),
        viewerBirthDate: _adult,
        restaurantsAllowed: isRestaurants,
        insuranceAvailable: true,
      );
      final off = homeAdsServicesCardIds(
        isVisible: (_) => false,
        viewerBirthDate: _adult,
        restaurantsAllowed: false,
        insuranceAvailable: true,
      );
      expect(on, contains(card), reason: '$card: $modules ёқилса кўринади');
      expect(off, isNot(contains(card)), reason: '$card: дарвоза ёпиқ бўлса йўқ');
      expect(kHomeAdsServicesCardTitleKeys.containsKey(card), isTrue, reason: card);
    }
    // Эга 2026-12-06: «Суғурта» ҳам модул (`car_insurance`) — модулга боғланмаган карточка қолмади
    // (туғилган кун изоҳлари бу тартибда йўқ).
    final all = homeAdsServicesCardIds(
      isVisible: (_) => true,
      viewerBirthDate: _adult,
      restaurantsAllowed: true,
      insuranceAvailable: true,
    );
    expect(all, contains('car_insurance'));
    expect(all.where((c) => !kHomeAdsServicesCardModules.containsKey(c)).toList(), isEmpty);
    expect(kHomeAdsServicesCardModules['car_insurance'], ['car_insurance']);
    expect(kHomeAdsServicesCardTitleKeys['car_insurance'], 'ins_home_title');
  });

  test('homeDirectionSections: бош экран тартибида; ҳамма калит uz_Cyrl да бор ва бўш эмас', () {
    final cyr = jsonDecode(File('assets/lang/uz_Cyrl.json').readAsStringSync()) as Map<String, dynamic>;
    final sections = homeDirectionSections();
    expect(sections.map((s) => s.id).toList(), ['markets', 'ads_services', 'transport', 'all_services']);
    for (final s in sections) {
      expect((cyr[s.titleKey] as String?)?.trim(), isNotEmpty, reason: s.titleKey);
      for (final f in s.faces) {
        for (final k in [f.labelKey, if (f.detailKey != null) f.detailKey!]) {
          expect((cyr[k] as String?)?.trim(), isNotEmpty, reason: '${s.id}/${f.moduleId}: $k');
        }
      }
    }
    // «Барча хизматлар» экранида яширилган плитка йўналишлар рўйхатида ҳам йўқ.
    final all = sections.last.faces.map((f) => f.moduleId);
    expect(all, isNot(contains('courier')));
    expect(sections[1].nonModuleCardIds, isEmpty, reason: 'суғурта 2026-12-06 дан модул');
    expect(sections[1].faces.map((f) => f.moduleId), contains('car_insurance'));
  });
}
