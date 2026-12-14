// Эга 2026-12-14: «Поезд чипталари» — бош саҳифа «Эълон ва хизматлар» карточкаси (Суғуртадан кейин), модул
// `railway_tickets` (созлама йўқ — ЯШИРИН), «Ўзбекистон темир йўллари» расмий иловаси (Click/Payme/Paynet механизми).
// Карточкалар `home_ads_services_cards.dart` да: ҳар ID ўз карточкаси, номаълум ID — карточка йўқ.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/payment_provider_launcher.dart';
import 'package:ava_gurlan/features/home/home_directions.dart';
import 'package:ava_gurlan/features/home/home_module_gate.dart';
import 'package:ava_gurlan/features/home/widgets/home_ads_services_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_travel_tickets.dart';
import 'package:ava_gurlan/features/home/widgets/service_circle_tile.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

final _adult = '${DateTime.now().year - 30}-01-01';

HomeAdsServicesActions _actions(
  List<String> calls, {
  HomeLiteCardData? insurance,
  VoidCallback? railway,
}) =>
    HomeAdsServicesActions(
      openUserInfo: () => calls.add('user_info'),
      openVacancies: () => calls.add('vacancies'),
      openTutors: () => calls.add('tutors'),
      openRelativesAdd: () => calls.add('relatives'),
      openDating: () => calls.add('dating'),
      openAds: () => calls.add('ads'),
      openLogistics: () => calls.add('logistics'),
      openPayTransfers: () => calls.add('pay'),
      openRestaurants: () => calls.add('restaurants'),
      openRailwayTickets: railway ?? () => calls.add('railway'),
      openAirTickets: () => calls.add('air'),
      insuranceCard: insurance,
    );

/// Бўлим (ҳақиқий [HomeLiteSection]) — Scaffold ичида (SnackBar учун).
Widget _host(List<HomeLiteCardData> Function(BuildContext c) cards) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (c) => SingleChildScrollView(child: HomeLiteSection(title: 'section', cards: cards(c))),
        ),
      ),
    );

const _card = ValueKey('home_lite_card_railway_tickets');

void main() {
  tearDown(ServiceConfigHolder.resetForTest);

  group('тартиб, модул, админ қатори', () {
    test('Суғурта → Поезд чипталари → Почта; суғурта йўқ бўлса — Ўқув марказларидан кейин', () {
      final ids = homeAdsServicesCardIds(
          isVisible: (_) => true, viewerBirthDate: _adult, restaurantsAllowed: true, insuranceAvailable: true);
      expect(ids.indexOf('railway_tickets'), ids.indexOf('car_insurance') + 1);
      expect(ids.indexOf('railway_tickets'), lessThan(ids.indexOf('logistics')));
      final noInsurance = homeAdsServicesCardIds(isVisible: (_) => true, viewerBirthDate: _adult, restaurantsAllowed: true);
      expect(noInsurance.indexOf('railway_tickets'), noInsurance.indexOf('tutors') + 1);
      // Модул ёпиқ — карточка йўқ (бошқалари ўрнида).
      expect(
        homeAdsServicesCardIds(isVisible: (id) => id != 'railway_tickets', viewerBirthDate: _adult, restaurantsAllowed: true),
        isNot(contains('railway_tickets')),
      );
    });

    test('админ «Ҳудудлар ва хизматлар»: қатор Суғуртадан кейин, карточка номи; доира иконкаси ва ранги', () {
      final faces = homeDirectionSections().firstWhere((s) => s.id == 'ads_services').faces;
      final ids = faces.map((f) => f.moduleId).toList();
      expect(ids.indexOf('railway_tickets'), ids.indexOf('car_insurance') + 1);
      expect(faces.firstWhere((f) => f.moduleId == 'railway_tickets').labelKey, 'home_lite_railway_title');
      expect(kHomeAdsServicesCardTitleKeys['railway_tickets'], 'home_lite_railway_title');
      expect(kHomeAdsServicesCardModules['railway_tickets'], ['railway_tickets']);
      expect(serviceIconFor('railway_tickets'), Icons.train_rounded);
      expect(olxTintFor('railway_tickets'), const Color(0xFF088F28));
    });

    test('созлама йўқ — ЯШИРИН (kModulesOpenWhenUnset да йўқ); ёқилса — кўринади ва очилади; «Ҳамкорлик» — кўринади, очилмайди',
        () {
      expect(kKnownModuleIds, contains('railway_tickets'));
      expect(kModulesOpenWhenUnset, isNot(contains('railway_tickets')));
      expect(unsetModuleStatus('railway_tickets'), ModuleStatus.hidden);
      List<String> ids() =>
          homeAdsServicesCardIds(isVisible: HomeModuleGate.showInGrid, viewerBirthDate: '', restaurantsAllowed: false);

      ServiceConfigHolder.resetForTest(); // конфиг умуман йўқ
      expect(HomeModuleGate.showInGrid('railway_tickets'), isFalse);
      for (final enforce in [false, true]) {
        // Бошқа модуллар созланган, бу модул — йўқ (янги APK модули).
        ServiceConfigHolder.setForTest(
            defaults: const ServiceModuleConfig({'jobs': ModuleStatus.enabled}), enforce: enforce);
        expect(HomeModuleGate.showInGrid('railway_tickets'), isFalse, reason: 'enforce=$enforce');
        expect(HomeModuleGate.canOpen('railway_tickets'), isFalse, reason: 'enforce=$enforce');
        expect(ids(), isNot(contains('railway_tickets')), reason: 'enforce=$enforce');
      }

      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.enabled}), enforce: true);
      expect(ids(), ['railway_tickets']);
      expect(HomeModuleGate.canOpen('railway_tickets'), isTrue);

      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.comingSoon}), enforce: true);
      expect(ids(), ['railway_tickets']);
      expect(HomeModuleGate.canOpen('railway_tickets'), isFalse);
    });
  });

  group('карточкалар (buildHomeAdsServicesCards)', () {
    testWidgets('ҳар бир homeAdsServicesCardIds ID — ўша ID ли карточка ва ўз амали; номаълум ID — карточка ЙЎҚ',
        (t) async {
      final calls = <String>[];
      final insurance = HomeLiteCardData(id: 'car_insurance', title: 'i', caption: 'i', onTap: () => calls.add('insurance'));
      final allIds = {
        ...homeAdsServicesCardIds(
          isVisible: (_) => true,
          viewerBirthDate: _adult,
          restaurantsAllowed: true,
          holidayVisible: true,
          relativesPromptVisible: true,
          birthDatePromptVisible: true,
          insuranceAvailable: true,
        ),
        // Сана йўқ — «18+» изоҳи (dating ўрнида).
        ...homeAdsServicesCardIds(
            isVisible: (_) => true, viewerBirthDate: '', restaurantsAllowed: true, datingBirthHintVisible: true),
      }.toList();
      late List<HomeLiteCardData> cards, unknown, noInsurance;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        // AppLocalizations йўқ — `context.tr` калитнинг ўзини қайтаради.
        cards = buildHomeAdsServicesCards(c, ids: allIds, a: _actions(calls, insurance: insurance));
        unknown = buildHomeAdsServicesCards(c,
            ids: const ['umuman_yoq', 'holiday', 'air_tickets_old', ''], a: _actions(calls, insurance: insurance));
        noInsurance = buildHomeAdsServicesCards(c, ids: const ['car_insurance'], a: _actions(calls));
        return const SizedBox();
      })));

      expect(allIds.toSet(), containsAll([...kHomeAdsServicesCardModules.keys, 'dating_birth', 'birth_date', 'relatives_bday']));
      expect(cards.map((e) => e.id).toList(), allIds, reason: 'ҳар ID — ўз карточкаси, тартиб ўзгармайди');
      expect(unknown, isEmpty, reason: 'аввал номаълум ID «Кафе-ресторанлар» бўлиб чиқарди');
      expect(noInsurance, isEmpty);

      const action = {
        'dating': 'dating',
        'dating_birth': 'user_info',
        'ads': 'ads',
        'restaurants': 'restaurants',
        'vacancies': 'vacancies',
        'tutors': 'tutors',
        'car_insurance': 'insurance',
        'railway_tickets': 'railway',
        'air_tickets': 'air',
        'logistics': 'logistics',
        'pay': 'pay',
        'birth_date': 'user_info',
        'relatives_bday': 'relatives',
      };
      for (final card in cards) {
        calls.clear();
        card.onTap();
        expect(calls, [action[card.id]], reason: card.id);
      }

      final rail = cards.firstWhere((e) => e.id == 'railway_tickets');
      expect(rail.title, 'home_lite_railway_title');
      expect(rail.caption, 'home_lite_railway_caption');
      expect(rail.imagePath, kHomeRailwayTicketsCardImage);
      expect(rail.imagePath, 'assets/images/services/service_railway_uty.svg');
      expect(File(rail.imagePath!).existsSync(), isTrue);
      expect(rail.fit, HomeLiteImageFit.contain);
      expect(rail.icon, Icons.train_rounded);
      final restaurants = cards.firstWhere((e) => e.id == 'restaurants');
      expect(restaurants.title, 'home_lite_restaurants_title');
      expect(restaurants.imagePath, 'assets/images/home/card_restaurants_v1.webp');
    });

    testWidgets('логотип SVG flutter_svg билан хатосиз ўқилади ва карточкада чизилади', (t) async {
      // flutter_svg'нинг ўз ўқувчиси (иловадаги йўл) — 896×1164 расм.
      final info = await t.runAsync(() => vg.loadPicture(const SvgAssetLoader(kHomeRailwayTicketsCardImage), null));
      expect(info!.size, const Size(896, 1164));
      info.picture.dispose();

      await t.pumpWidget(_host((c) => buildHomeAdsServicesCards(c, ids: const ['railway_tickets'], a: _actions([]))));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.descendant(of: find.byKey(_card), matching: find.byType(SvgPicture)), findsOneWidget);
      expect(find.byKey(const ValueKey('home_lite_title_railway_tickets')), findsOneWidget);
    });
  });

  group('босиш: дарвоза ва қулф (HomeGatedOpener)', () {
    testWidgets('«Ҳамкорлик» — home_coming_soon хабари; илова очилмайди', (t) async {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.comingSoon}), enforce: true);
      var opened = 0;
      final opener = HomeGatedOpener('railway_tickets');
      await t.pumpWidget(_host((c) => buildHomeAdsServicesCards(c,
          ids: const ['railway_tickets'], a: _actions([], railway: () => opener.tap(c, () async => opened++)))));
      await t.tap(find.byKey(_card));
      await t.pump();
      expect(opened, 0);
      expect(find.text('home_coming_soon'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
    });

    testWidgets('иккинчи босиш (очилиш тугамасдан ва танаффусда) — эътиборсиз; танаффусдан кейин яна очилади', (t) async {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.enabled}), enforce: true);
      var opened = 0;
      var done = Completer<void>();
      final opener = HomeGatedOpener('railway_tickets');
      await t.pumpWidget(_host((c) => buildHomeAdsServicesCards(c,
          ids: const ['railway_tickets'],
          a: _actions([], railway: () => opener.tap(c, () {
                opened++;
                return done.future;
              })))));
      await t.tap(find.byKey(_card));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byKey(_card));
      await t.pump(const Duration(milliseconds: 100));
      expect(opened, 1);
      expect(opener.busy, isTrue);
      done.complete();
      await t.pump();
      // Тугагач ҳам танаффус давомида эътиборсиз (review F2).
      expect(opener.busy, isTrue);
      await t.tap(find.byKey(_card));
      await t.pump();
      expect(opened, 1);
      await t.pump(kHomeGatedOpenerCooldown);
      expect(opener.busy, isFalse);
      done = Completer<void>()..complete();
      await t.tap(find.byKey(_card));
      await t.pump();
      expect(opened, 2);
      expect(find.byType(SnackBar), findsNothing);
      await t.pump(kHomeGatedOpenerCooldown);
    });

    testWidgets('ҳақиқий вақт: очилиш ~10 мс да тугайди, иккинчи босиш 150 мс дан кейин — илова БИР марта (review F2)',
        (t) async {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.enabled}), enforce: true);
      // Ишлаб чиқариш йўли: дарвоза + [openRailwayTickets] + [openExternalApp] (Android, канал дарҳол `true` — илова бор).
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('uz.ava.gurlan/external_app');
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add('${call.method}:${(call.arguments as Map)['package']}');
        return true;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final opener = HomeGatedOpener('railway_tickets');
      await t.pumpWidget(_host((c) => buildHomeAdsServicesCards(c,
          ids: const ['railway_tickets'], a: _actions([], railway: () => opener.tap(c, () => openRailwayTickets(c))))));
      await t.tap(find.byKey(_card));
      await t.pump(const Duration(milliseconds: 10));
      await t.pump(const Duration(milliseconds: 140));
      await t.tap(find.byKey(_card));
      await t.pump(const Duration(milliseconds: 10));
      expect(calls, ['openApp:com.axonlogic.uzrailway']);
      // Танаффусдан кейин яна очилади.
      await t.pump(kHomeGatedOpenerCooldown);
      expect(opener.busy, isFalse);
      await t.tap(find.byKey(_card));
      await t.pump(const Duration(milliseconds: 10));
      expect(calls, ['openApp:com.axonlogic.uzrailway', 'openApp:com.axonlogic.uzrailway']);
      await t.pump(kHomeGatedOpenerCooldown);
      // Тест танаси ичида қайтарилади: flutter_test инвариантни addTearDown'дан ОЛДИН текширади («foundation debug
      // variable was changed by the test»); addTearDown — тест эрта йиқилса ҳам тозалансин.
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('очиш хато ташласа ҳам қулф очилади', (t) async {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.enabled}), enforce: true);
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      final opener = HomeGatedOpener('railway_tickets');
      await expectLater(opener.tap(ctx, () async => throw StateError('x')), throwsStateError);
      expect(opener.busy, isFalse, reason: 'хато — ҳеч нарса очилмаган, танаффуссиз қайта уриниш мумкин');
    });

    testWidgets('очиш шу чақириқ ичида СИНХРОН (кутишсиз) — вебда попап блокер', (t) async {
      ServiceConfigHolder.setForTest(
          defaults: const ServiceModuleConfig({'railway_tickets': ModuleStatus.enabled}), enforce: true);
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      var opened = 0;
      final pending = HomeGatedOpener('railway_tickets').tap(ctx, () async => opened++);
      expect(opened, 1, reason: 'Future кутилмасдан олдин чақирилган');
      await pending;
      await t.pump(kHomeGatedOpenerCooldown);
    });
  });

  group('openRailwayTickets', () {
    testWidgets('kUzRailwayTicketsApp очилади; очилмаса — «railway_open_failed» хабари', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      final got = <ExternalApp>[];
      await openRailwayTickets(ctx, openApp: (app) async {
        got.add(app);
        return true;
      });
      await t.pump();
      expect(got.length, 1);
      expect(identical(got.single, kUzRailwayTicketsApp), isTrue);
      expect(find.byType(SnackBar), findsNothing);

      await openRailwayTickets(ctx, openApp: (_) async => false);
      await t.pump();
      expect(find.text('railway_open_failed'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });
  });

  test('l10n: 3 тилда аниқ матн', () {
    Map<String, dynamic> lang(String l) =>
        jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final cyr = lang('uz_Cyrl'), lat = lang('uz_Latn'), ru = lang('ru');
    expect(cyr['home_lite_railway_title'], 'Поезд чипталари');
    expect(cyr['home_lite_railway_caption'], 'Ўзбекистон темир йўллари расмий иловаси');
    expect(cyr['railway_open_failed'], 'Иловани очиб бўлмади. Қайта уриниб кўринг.');
    expect(lat['home_lite_railway_title'], 'Poyezd çiptalari');
    expect(lat['home_lite_railway_caption'], 'Özbekiston temir yöllari rasmiy ilovasi');
    expect(lat['railway_open_failed'], 'Ilovani oçib bölmadi. Qayta urinib köring.');
    expect(ru['home_lite_railway_title'], 'Билеты на поезд');
    expect(ru['home_lite_railway_caption'], 'Официальное приложение «Узбекистон темир йуллари»');
    expect(ru['railway_open_failed'], 'Не удалось открыть приложение. Попробуйте ещё раз.');
  });
}
