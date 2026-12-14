// Эга 2026-12-14: «Авиа билетлар» — бош саҳифа «Эълон ва хизматлар» карточкаси («Поезд чипталари»дан кейин), модул
// `air_tickets` (созлама йўқ — ЯШИРИН). Босилса — 6 авиакомпаниянинг РАСМИЙ сайтлари варағи (эга жадвали ва тартиби);
// қатор босилса — варақ ёпилади ва сайт ташқарида дарҳол очилади (умумлаштирилган `openExternalUrl`).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/home_directions.dart';
import 'package:ava_gurlan/features/home/home_module_gate.dart';
import 'package:ava_gurlan/features/home/widgets/home_ads_services_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_travel_tickets.dart';
import 'package:ava_gurlan/features/home/widgets/service_circle_tile.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _adult = '${DateTime.now().year - 30}-01-01';

/// Эга жадвали (2026-12-14) — айнан шу тартиб ва шу ҳаволалар.
const _expected = [
  ('Uzbekistan Airways', 'https://www.uzairways.com/en'),
  ('Qanot Sharq', 'https://qanotsharq.com/uz'),
  ('Centrum Air', 'https://centrum-air.com/en'),
  ('Silk Avia', 'https://silk-avia.com/en/'),
  ('Air Samarkand', 'https://airsamarkand.com/'),
  ('Fly Khiva', 'https://www.flykhiva.uz/'),
];

HomeAdsServicesActions _actions({VoidCallback? air}) => HomeAdsServicesActions(
      openUserInfo: () {},
      openVacancies: () {},
      openTutors: () {},
      openRelativesAdd: () {},
      openDating: () {},
      openAds: () {},
      openLogistics: () {},
      openPayTransfers: () {},
      openRestaurants: () {},
      openRailwayTickets: () {},
      openAirTickets: air ?? () {},
    );

/// Сохта сайт очувчи: чақириқлар ва натижа.
class _Sites {
  _Sites({this.result = true});

  final bool result;
  final calls = <(String, String)>[];

  Future<bool> open(String url, {required String id}) async {
    calls.add((url, id));
    return result;
  }
}

/// Бош саҳифа ўрнида: «Авиа билетлар» карточкаси (ҳақиқий дарвоза + қулф) — варақни очади.
Widget _home(HomeGatedOpener opener, _Sites sites) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (c) => SingleChildScrollView(
            child: HomeLiteSection(
              title: 'section',
              cards: buildHomeAdsServicesCards(
                c,
                ids: const ['air_tickets'],
                a: _actions(air: () => opener.tap(c, () => showAirTicketsSheet(c, openSite: sites.open))),
              ),
            ),
          ),
        ),
      ),
    );

const _card = ValueKey('home_lite_card_air_tickets');
const _sheet = ValueKey('air_tickets_sheet');

void _enable(ModuleStatus status) => ServiceConfigHolder.setForTest(
    defaults: ServiceModuleConfig({'air_tickets': status}), enforce: true);

void main() {
  tearDown(ServiceConfigHolder.resetForTest);

  group('тартиб, модул, админ қатори', () {
    test('Суғурта → Поезд чипталари → Авиа билетлар → Почта', () {
      final ids = homeAdsServicesCardIds(
          isVisible: (_) => true, viewerBirthDate: _adult, restaurantsAllowed: true, insuranceAvailable: true);
      expect(ids.indexOf('railway_tickets'), ids.indexOf('car_insurance') + 1);
      expect(ids.indexOf('air_tickets'), ids.indexOf('railway_tickets') + 1);
      expect(ids.indexOf('logistics'), ids.indexOf('air_tickets') + 1);
      // Поезд ёпиқ — Авиа ўз ўрнида (Суғуртадан кейин).
      final noRail = homeAdsServicesCardIds(
          isVisible: (id) => id != 'railway_tickets',
          viewerBirthDate: _adult,
          restaurantsAllowed: true,
          insuranceAvailable: true);
      expect(noRail.indexOf('air_tickets'), noRail.indexOf('car_insurance') + 1);
      final faces = homeDirectionSections().firstWhere((s) => s.id == 'ads_services').faces;
      final admin = faces.map((f) => f.moduleId).toList();
      expect(admin.indexOf('air_tickets'), admin.indexOf('railway_tickets') + 1);
      expect(faces.firstWhere((f) => f.moduleId == 'air_tickets').labelKey, 'home_lite_air_title');
      expect(kHomeAdsServicesCardModules['air_tickets'], ['air_tickets']);
      expect(serviceIconFor('air_tickets'), Icons.flight_takeoff_rounded);
      expect(olxTintFor('air_tickets'), const Color(0xFF1E88E5));
    });

    test('созлама йўқ — ЯШИРИН; ёқилса — кўринади ва очилади; «Ҳамкорлик» — кўринади, очилмайди', () {
      expect(kKnownModuleIds, contains('air_tickets'));
      expect(kKnownModuleIds.indexOf('air_tickets'), kKnownModuleIds.indexOf('railway_tickets') + 1);
      expect(kModulesOpenWhenUnset, isNot(contains('air_tickets')));
      expect(unsetModuleStatus('air_tickets'), ModuleStatus.hidden);
      List<String> ids() =>
          homeAdsServicesCardIds(isVisible: HomeModuleGate.showInGrid, viewerBirthDate: '', restaurantsAllowed: false);
      ServiceConfigHolder.resetForTest();
      expect(HomeModuleGate.showInGrid('air_tickets'), isFalse);
      for (final enforce in [false, true]) {
        ServiceConfigHolder.setForTest(
            defaults: const ServiceModuleConfig({'jobs': ModuleStatus.enabled}), enforce: enforce);
        expect(ids(), isNot(contains('air_tickets')), reason: 'enforce=$enforce');
        expect(HomeModuleGate.canOpen('air_tickets'), isFalse, reason: 'enforce=$enforce');
      }
      _enable(ModuleStatus.enabled);
      expect(ids(), ['air_tickets']);
      expect(HomeModuleGate.canOpen('air_tickets'), isTrue);
      _enable(ModuleStatus.soon);
      expect(ids(), ['air_tickets']);
      expect(HomeModuleGate.canOpen('air_tickets'), isFalse);
    });
  });

  testWidgets('карточка: сарлавҳа/изоҳ калитлари, расм йўқ — иконка (contain)', (t) async {
    late List<HomeLiteCardData> cards;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      cards = buildHomeAdsServicesCards(c, ids: const ['air_tickets'], a: _actions());
      return const SizedBox();
    })));
    final air = cards.single;
    expect(air.id, 'air_tickets');
    expect(air.title, 'home_lite_air_title');
    expect(air.caption, 'home_lite_air_caption');
    expect(air.imagePath, isNull);
    expect(air.icon, Icons.flight_takeoff_rounded);
    expect(air.fit, HomeLiteImageFit.contain);
  });

  group('авиакомпаниялар рўйхати (kAirlineSites)', () {
    test('айнан 6 та, эга тартибида, аниқ ҳаволалар; фақат расмий https сайтлар (воситачи йўқ)', () {
      expect([for (final a in kAirlineSites) (a.name, a.url)], _expected);
      expect(kAirlineSites.map((a) => a.id).toSet().length, 6);
      for (final a in kAirlineSites) {
        final u = Uri.parse(a.url);
        expect(u.scheme, 'https', reason: a.name);
        expect(a.url.toLowerCase(), isNot(contains('easybooking')), reason: a.name);
      }
      expect([for (final a in kAirlineSites) if (a.checkCarrier) a.name], ['Fly Khiva']);
    });
  });

  group('варақ', () {
    testWidgets('сарлавҳа, 6 қатор тартибда, изоҳлар (Fly Khiva — ташувчини текшириш), пастда эслатма', (t) async {
      _enable(ModuleStatus.enabled);
      final sites = _Sites();
      await t.pumpWidget(_home(HomeGatedOpener('air_tickets'), sites));
      await t.tap(find.byKey(_card));
      await t.pumpAndSettle();
      expect(find.byKey(_sheet), findsOneWidget);
      expect(find.text('air_sheet_title'), findsOneWidget);
      final tiles = t.widgetList<ListTile>(find.descendant(of: find.byKey(_sheet), matching: find.byType(ListTile))).toList();
      expect([for (final w in tiles) (w.title! as Text).data], [for (final e in _expected) e.$1]);
      expect([for (final w in tiles) (w.subtitle! as Text).data], [
        for (var i = 0; i < 5; i++) 'air_official_site',
        'air_check_carrier',
      ]);
      expect(find.byKey(const ValueKey('air_sheet_note')), findsOneWidget);
      expect(find.text('air_sheet_note'), findsOneWidget);
      expect(sites.calls, isEmpty, reason: 'варақ очилганда ҳеч қайси сайт очилмайди');
    });

    testWidgets('қатор босилса — варақ ёпилади, ўша сайт БИР марта ва босиш ичида очилади; хабар йўқ', (t) async {
      _enable(ModuleStatus.enabled);
      final sites = _Sites();
      final opener = HomeGatedOpener('air_tickets');
      await t.pumpWidget(_home(opener, sites));
      await t.tap(find.byKey(_card));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('air_option_qanot_sharq')));
      // Кадр ҳам кутилмасдан — очувчи босишнинг ўзида чақирилган (вебда попап блокер).
      expect(sites.calls, [('https://qanotsharq.com/uz', 'air_tickets:qanot_sharq')]);
      await t.pumpAndSettle();
      expect(find.byKey(_sheet), findsNothing);
      expect(sites.calls.length, 1);
      await t.pump(kHomeGatedOpenerCooldown);
      expect(opener.busy, isFalse, reason: 'варақ ёпилгач (танаффусдан кейин) қулф очилади');
      expect(find.byType(SnackBar), findsNothing);

      // Яна очиб — Fly Khiva.
      await t.tap(find.byKey(_card));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('air_option_fly_khiva')));
      await t.pumpAndSettle();
      expect(sites.calls.last, ('https://www.flykhiva.uz/', 'air_tickets:fly_khiva'));
      expect(sites.calls.length, 2);
      await t.pump(kHomeGatedOpenerCooldown);
    });

    testWidgets('сайт очилмаса — «air_open_failed» хабари', (t) async {
      _enable(ModuleStatus.enabled);
      await t.pumpWidget(_home(HomeGatedOpener('air_tickets'), _Sites(result: false)));
      await t.tap(find.byKey(_card));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('air_option_uzairways')));
      await t.pump();
      await t.pump();
      expect(find.text('air_open_failed'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });

    testWidgets('карточкага икки марта босиш — битта варақ (қулф варақ ёпилгунча)', (t) async {
      _enable(ModuleStatus.enabled);
      final opener = HomeGatedOpener('air_tickets');
      await t.pumpWidget(_home(opener, _Sites()));
      // Иккинчи босиш варақ чизилишидан олдин (тез икки босиш) — карточканинг ўзига тушади, қулф уни ўтказмайди.
      await t.tap(find.byKey(_card));
      expect(opener.busy, isTrue);
      await t.tap(find.byKey(_card));
      await t.pumpAndSettle();
      expect(find.byKey(_sheet), findsOneWidget);
      Navigator.of(t.element(find.byKey(_sheet))).pop();
      await t.pumpAndSettle();
      expect(find.byKey(_sheet), findsNothing);
      await t.pump(kHomeGatedOpenerCooldown);
      expect(opener.busy, isFalse);
    });

    testWidgets('«Ҳамкорлик» — home_coming_soon хабари; варақ очилмайди', (t) async {
      _enable(ModuleStatus.comingSoon);
      final sites = _Sites();
      await t.pumpWidget(_home(HomeGatedOpener('air_tickets'), sites));
      await t.tap(find.byKey(_card));
      await t.pump();
      expect(find.byKey(_sheet), findsNothing);
      expect(find.text('home_coming_soon'), findsOneWidget);
      expect(sites.calls, isEmpty);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
    });
  });

  test('l10n: 3 тилда аниқ матн', () {
    Map<String, dynamic> lang(String l) =>
        jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final cyr = lang('uz_Cyrl'), lat = lang('uz_Latn'), ru = lang('ru');
    const keys = [
      'home_lite_air_title',
      'home_lite_air_caption',
      'air_sheet_title',
      'air_official_site',
      'air_check_carrier',
      'air_sheet_note',
      'air_open_failed',
    ];
    expect([for (final k in keys) cyr[k]], [
      'Авиа билетлар',
      'Авиакомпанияларнинг расмий сайтлари',
      'Авиакомпанияни танланг',
      'Расмий сайт',
      'Расмий сайт · брон пайтида рейсни қайси компания бажаришини текширинг',
      'Чипта авиакомпаниянинг ўз сайтида сотилади. AVA фақат йўналтиради.',
      'Сайтни очиб бўлмади. Қайта уриниб кўринг.',
    ]);
    expect([for (final k in keys) lat[k]], [
      'Avia biletlar',
      'Aviakompaniyalarning rasmiy saytlari',
      'Aviakompaniyani tanlang',
      'Rasmiy sayt',
      'Rasmiy sayt · bron paytida reysni qaysi kompaniya bajarişini tekşiring',
      'Çipta aviakompaniyaning öz saytida sotiladi. AVA faqat yönaltiradi.',
      'Saytni oçib bölmadi. Qayta urinib köring.',
    ]);
    expect([for (final k in keys) ru[k]], [
      'Авиабилеты',
      'Официальные сайты авиакомпаний',
      'Выберите авиакомпанию',
      'Официальный сайт',
      'Официальный сайт · при бронировании проверьте, какая компания выполняет рейс',
      'Билеты продаются на сайте авиакомпании. AVA только перенаправляет.',
      'Не удалось открыть сайт. Попробуйте ещё раз.',
    ]);
  });
}
