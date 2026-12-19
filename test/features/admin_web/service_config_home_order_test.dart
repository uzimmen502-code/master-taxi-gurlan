// Эга 2026-12-06: «Веб Админда "Ҳудудлар ва хизматлар" рўйхати Телефон Бош экранидаги йўналишлар билан бир хил ва
// бир тилда бўлсин (Кириллда)». Қаторлар тартиби ва номи — бош экран манбаларидан (uz_Cyrl); бош экранда йўқ модуллар
// созламаси йўқолмайди («Бошқа модуллар»); катак босилганда сақланадиган конфиг аввалгидек.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/admin_web/screens/service_config_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/utils/module_matrix_rows.dart';
import 'package:ava_gurlan/features/home/home_directions.dart';
import 'package:ava_gurlan/features/home/home_services_catalog.dart'
    show HomeServiceActions, allServicesScreenItems, buildHomeServices;
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/home/widgets/service_spotlight_item.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/models/geo_area.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:ava_gurlan/repositories/service_config_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final Map<String, String> _cyr =
    (jsonDecode(File('assets/lang/uz_Cyrl.json').readAsStringSync()) as Map).map((k, v) => MapEntry('$k', '$v'));
String _tr(String key) => _cyr[key] ?? key;

final _groups = buildModuleMatrixGroups(tr: _tr);
ModuleMatrixGroup _group(String id) => _groups.firstWhere((g) => g.id == id);
ModuleMatrixRow _row(String moduleId) =>
    _groups.expand((g) => g.rows).firstWhere((r) => r.moduleId == moduleId);

class _Repo implements ServiceConfigRepository {
  _Repo({this.defaults = ServiceModuleConfig.empty, this.enforce = false});

  final ServiceModuleConfig defaults;
  final bool enforce;

  @override
  Future<({ServiceModuleConfig config, bool enforce})> fetchModuleDefaults() async =>
      (config: defaults, enforce: enforce);

  @override
  Future<List<GeoRegion>> fetchRegions({bool activeOnly = true}) async =>
      const [GeoRegion(id: 'xorazm', name: 'Xorazm', nameUz: 'Хоразм')];

  @override
  Future<List<GeoDistrict>> fetchDistricts(String regionId, {bool activeOnly = true}) async =>
      [GeoDistrict(id: 'd0', regionId: regionId, name: 'Gurlan', nameUz: 'Гурлан', order: 0)];

  @override
  Future<List<ServiceArea>> fetchServiceAreasForRegion(String regionId, {bool activeOnly = true}) async =>
      [ServiceArea(id: 'a0', districtId: 'd0', regionId: regionId, name: 'MFY', nameUz: 'МФЙ', order: 0)];

  @override
  Future<Map<String, ({ServiceModuleConfig config, Set<String> manualModules})>> fetchAreaModulesBatch(
          Iterable<String> ids) async =>
      {};

  @override
  Future<Map<String, ({ServiceModuleConfig config, Set<String> manualModules})>> fetchDistrictModulesBatch(
          Iterable<String> ids) async =>
      {};

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  group('қаторлар = телефон бош экрани йўналишлари (uz_Cyrl)', () {
    test('гуруҳлар бош экран тартибида; охирида «Бошқа модуллар»', () {
      expect(_groups.map((g) => g.title).toList(), [
        'Бозорлар',
        'Эълон ва хизматлар',
        'Транспорт ва логистика',
        'Барча хизматлар',
        kOtherModulesGroupTitle,
      ]);
      expect(_groups.last.isOther, isTrue);
    });

    testWidgets('«Бозорлар»: телефондаги карточкалар тартиби ва номи билан бир хил', (t) async {
      await t.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      // Телефондаги блок (ҳамма дарвоза очиқ); AppLocalizations йўқ — карточка сарлавҳаси калит бўлиб чизилади.
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomeMarketsBlock(
              onOpen: (_) {},
              isVisible: (_) => true,
              loadSupermarketAccess: () async => true,
              loadTaxonomy: () async => MarketTaxonomy.fromMap(const {'version': 1, 'markets': {}}),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      final titles = [
        for (final e in kHomeMarketEntries)
          (y: t.getTopLeft(find.byKey(ValueKey('home_lite_title_market_${e.id}'))).dy,
              moduleId: e.moduleId,
              text: t.widget<Text>(find.byKey(ValueKey('home_lite_title_market_${e.id}'))).data!),
      ]..sort((a, b) => a.y.compareTo(b.y));
      final phone = <String, String>{};
      for (final c in titles) {
        phone.putIfAbsent(c.moduleId, () => _tr(c.text));
      }
      final admin = _group('markets').rows;
      expect(admin.map((r) => r.moduleId).toList(), phone.keys.toList());
      expect(admin.map((r) => r.label).toList(), phone.values.toList());
      expect(admin.first.label, 'AVA Супермаркет');
    });

    testWidgets('«Барча хизматлар»: телефондаги ҳар плитка админда ўз дарвозаси қаторида, ўша ном билан', (t) async {
      late List<ServiceSpotlightItem> items;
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
      final screen = allServicesScreenItems(items);
      expect(screen, isNotEmpty);
      for (final e in screen) {
        expect(_row(e.gate).homeFaces, contains('Барча хизматлар — ${_tr(e.label)}'), reason: e.moduleId);
      }
      // Фақат «Барча хизматлар»да бўлган модуллар шу гуруҳда — плиткадаги ном билан, плиткалар тартибида.
      final firstHere = <String, String>{};
      final earlier = {
        for (final g in _groups.take(3))
          for (final r in g.rows) r.moduleId,
      };
      for (final e in screen) {
        if (!earlier.contains(e.gate)) firstHere.putIfAbsent(e.gate, () => _tr(e.label));
      }
      final admin = _group('all_services').rows;
      expect(admin.map((r) => r.moduleId).toList(), firstHere.keys.toList());
      expect(admin.map((r) => r.label).toList(), firstHere.values.toList());
    });

    test('«Эълон ва хизматлар» ва «Транспорт»: бош экран карточкалари тартиби ва сарлавҳаси', () {
      final cards = homeAdsServicesCardIds(
        isVisible: (_) => true,
        viewerBirthDate: '${DateTime.now().year - 30}-01-01',
        restaurantsAllowed: true,
      );
      final placedEarlier = _group('markets').rows.map((r) => r.moduleId).toSet();
      final ads = <String, String>{};
      for (final c in cards) {
        final modules = kHomeAdsServicesCardModules[c] ?? const <String>[];
        for (final m in modules) {
          if (placedEarlier.contains(m)) continue;
          final title = _tr(kHomeAdsServicesCardTitleKeys[c]!);
          ads.putIfAbsent(m, () => modules.length > 1 ? '$title — ${_tr(kHomeServiceLabelKeys[m]!)}' : title);
        }
      }
      expect(
        [for (final r in _group('ads_services').rows) (r.moduleId, r.label)],
        [for (final e in ads.entries) (e.key, e.value)],
      );
      expect(_row('pay_payme').label, 'Пул ўтказмалари — Payme');
      expect(_row('jobs').homeFaces, contains('Эълон ва хизматлар — ${_tr('home_section_ads')}'));
      // Эга 2026-12-19 (тур v2 8-банд): «Суғурта», «Поезд чипталари», «Авиа билетлар» — «Транспорт ва логистика»да
      // (бош экрандагидек, транспорт охирида); номи — карточка номи; модул ID'лари ўзгармаган.
      final adsIds = _group('ads_services').rows.map((r) => r.moduleId).toList();
      expect(adsIds, isNot(contains('car_insurance')));
      expect(adsIds, isNot(contains('railway_tickets')));
      expect(adsIds, isNot(contains('air_tickets')));
      expect(adsIds.indexOf('logistics'), adsIds.indexOf('tutors') + 1);
      expect(_row('railway_tickets').label, 'Поезд чипталари');
      expect(_row('railway_tickets').homeFaces, ['Транспорт ва логистика — Поезд чипталари']);
      expect(_row('air_tickets').label, 'Авиа билетлар');
      expect(_row('air_tickets').homeFaces, ['Транспорт ва логистика — Авиа билетлар']);
      expect(_row('car_insurance').label, _tr('ins_home_title'));
      expect(_row('car_insurance').label, 'Машинангизни суғурталанг');
      expect(_row('car_insurance').homeFaces, ['Транспорт ва логистика — Машинангизни суғурталанг']);

      expect(
        [for (final r in _group('transport').rows) (r.moduleId, r.label)],
        [for (final id in kHomeTransportCardOrder) (id, _tr(kHomeTransportCardTitleKeys[id]!))],
      );
      final transportIds = _group('transport').rows.map((r) => r.moduleId).toList();
      expect(transportIds.sublist(transportIds.length - 3), ['railway_tickets', 'air_tickets', 'car_insurance']);
      expect(_row('local_taxi').label, 'Маҳаллий такси');
    });

    test('ҳар бир kKnownModuleIds модули бир марта; бош экранда йўқлари — «Бошқа модуллар»да (courier, demand_intent, ai_bubble)',
        () {
      final ids = [for (final g in _groups) ...g.rows.map((r) => r.moduleId)];
      expect(ids.toSet().length, ids.length, reason: 'такрор йўқ');
      expect(ids.toSet(), kKnownModuleIds.toSet(), reason: 'ҳеч бир модул созламаси йўқолмайди');
      final onHome = {
        for (final s in homeDirectionSections())
          for (final f in s.faces) f.moduleId,
      };
      final other = _group(kOtherModulesGroupId).rows;
      expect(other.map((r) => r.moduleId).toList(), [for (final id in kKnownModuleIds) if (!onHome.contains(id)) id]);
      // «AI пуфакча» (эга 2026-12-13): плиткаси йўқ — админ уни шу ерда туман бўйича ёқади.
      expect(other.map((r) => r.moduleId).toList(), ['courier', 'demand_intent', 'ai_bubble']);
      expect(other.map((r) => r.label).toList(),
          ['Курьер хизмати', 'Уста чақириш (қидирувдан сўров)', 'AI пуфакча (робот ёрдамчи)']);
    });

    test('номлар таржима қилинган (калит эмас) ва эски лотин номлар йўқ', () {
      for (final g in _groups) {
        for (final r in g.rows) {
          expect(_cyr.containsKey(r.label), isFalse, reason: '${r.moduleId}: «${r.label}» — калит');
          expect(r.label, isNot(anyOf('Mahalliy taksi', 'Kuryer', 'Non', 'Aralash bozor', 'Tanishuv')));
        }
      }
    });
  });

  group('ServiceConfigAdminScreen', () {
    Future<List<Map<String, Object?>>> pump(WidgetTester t, {_Repo? repo}) async {
      t.view.physicalSize = const Size(1280 * 2, 2400 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final saved = <Map<String, Object?>>[];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ServiceConfigAdminScreen(
            repository: repo ?? _Repo(),
            translate: _tr,
            saveModuleConfig: (p) async {
              saved.add(p);
              return (p['changes'] as List).length;
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
      return saved;
    }

    testWidgets('гуруҳлар бош экран тартибида; «Бошқа модуллар» йиғиқ, босилса очилади', (t) async {
      await pump(t);
      final ys = [
        for (final g in _groups) t.getTopLeft(find.byKey(ValueKey('module-group-${g.id}'))).dy,
      ];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: _groups[i].title);
      }
      // Бозорлар қаторлари ўз тартибида.
      final marketYs = [for (final r in _group('markets').rows) t.getTopLeft(find.text(r.label)).dy];
      for (var i = 1; i < marketYs.length; i++) {
        expect(marketYs[i], greaterThan(marketYs[i - 1]));
      }
      expect(find.text('Курьер хизмати'), findsNothing);
      await t.tap(find.byKey(const ValueKey('module-group-other')));
      await t.pumpAndSettle();
      expect(find.text('Курьер хизмати'), findsOneWidget);
      expect(find.text('Уста чақириш (қидирувдан сўров)'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    Future<void> pick(WidgetTester t, String cellKey, String status) async {
      await t.ensureVisible(find.byKey(ValueKey(cellKey)));
      await t.tap(find.byKey(ValueKey(cellKey)));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text(status)));
      await t.pumpAndSettle();
    }

    testWidgets('Global катак: «Маҳаллий такси» → Очиқ — аввалги конфиг (local_taxi) сақланади', (t) async {
      final saved = await pump(t);
      await pick(t, 'cell-__global__-local_taxi', 'Очиқ');
      await t.tap(find.text('Baseline saqlash'));
      await t.pumpAndSettle();
      expect(find.text('  Маҳаллий такси: йўқ → Очиқ'), findsOneWidget, reason: 'тасдиқ ойнасида бош экран номи');
      await t.tap(find.widgetWithText(FilledButton, 'Сақлаш'));
      await t.pumpAndSettle();
      expect(saved, [
        {
          'scope': 'global',
          'changes': [
            {'moduleId': 'local_taxi', 'from': null, 'to': 'enabled'},
          ],
          'source': 'admin_ui',
        },
      ]);
    });

    testWidgets('Туман катаги: «Хизматлар бозори» (jobs) → Ёпиқ — туман override аввалгидек', (t) async {
      final saved = await pump(t);
      await pick(t, 'cell-__d:d0-jobs', 'Ёпиқ');
      await t.tap(find.text('Zonalarni saqlash'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Сақлаш'));
      await t.pumpAndSettle();
      expect(saved, [
        {
          'scope': 'district',
          'targetId': 'd0',
          'changes': [
            {'moduleId': 'jobs', 'from': null, 'to': 'hidden'},
          ],
          'source': 'admin_ui',
        },
      ]);
    });

    // Эга 2026-12-06: «Суғурта» ҳам шу рўйхатдан (Global + туман). Созлама йўқ — телефонда очиқ (фақат босқич),
    // экранда ҳам «Очиқ»; «Ёпиқ» қилинса `from: null` (серверда йўқ) юборилади.
    String cellText(WidgetTester t, String cellKey) => t
        .widget<Text>(find.descendant(of: find.byKey(ValueKey(cellKey)), matching: find.byType(Text)).first)
        .data!;

    testWidgets('Global катак: «Машинангизни суғурталанг» созламасиз — «Очиқ»; → Ёпиқ: car_insurance null → hidden', (t) async {
      final saved = await pump(t, repo: _Repo(defaults: ServiceModuleConfig({'jobs': ModuleStatus.enabled}), enforce: true));
      expect(saved.where((p) => p['source'] == 'apk_module_sync').expand((p) => p['changes'] as List)
          .map((c) => (c as Map)['moduleId']), isNot(contains('car_insurance')),
          reason: 'авто-синхрон суғуртани hidden қилиб ёзмайди');
      saved.clear();
      await t.ensureVisible(find.byKey(const ValueKey('cell-__global__-car_insurance')));
      expect(cellText(t, 'cell-__global__-car_insurance'), 'Очиқ');
      expect(cellText(t, 'cell-__d:d0-car_insurance'), 'Очиқ', reason: 'туман мерос — Очиқ');
      await pick(t, 'cell-__global__-car_insurance', 'Ёпиқ');
      await t.tap(find.text('Baseline saqlash'));
      await t.pumpAndSettle();
      expect(find.text('  Машинангизни суғурталанг: йўқ → Ёпиқ'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Сақлаш'));
      await t.pumpAndSettle();
      expect(saved, [
        {
          'scope': 'global',
          'changes': [
            {'moduleId': 'car_insurance', 'from': null, 'to': 'hidden'},
          ],
          'source': 'admin_ui',
        },
      ]);
    });

    testWidgets('авто-синхрон (enforce=true): етишмаган бошқа модуллар hidden ёзилади, car_insurance — йўқ', (t) async {
      final saved = await pump(t, repo: _Repo(defaults: ServiceModuleConfig({'jobs': ModuleStatus.enabled}), enforce: true));
      final sync = saved.where((p) => p['source'] == 'apk_module_sync').toList();
      expect(sync, hasLength(1));
      final ids = [for (final c in sync.single['changes'] as List) (c as Map)['moduleId']];
      expect(ids, containsAll(['local_taxi', 'tutors']));
      expect(ids, isNot(contains('car_insurance')));
      expect(ids, isNot(contains('jobs')));
    });

    testWidgets('Туман катаги: «Машинангизни суғурталанг» → Ёпиқ — туман override (null → hidden)', (t) async {
      final saved = await pump(t);
      await pick(t, 'cell-__d:d0-car_insurance', 'Ёпиқ');
      await t.tap(find.text('Zonalarni saqlash'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Сақлаш'));
      await t.pumpAndSettle();
      expect(saved, [
        {
          'scope': 'district',
          'targetId': 'd0',
          'changes': [
            {'moduleId': 'car_insurance', 'from': null, 'to': 'hidden'},
          ],
          'source': 'admin_ui',
        },
      ]);
    });
  });
}
