// «FOODCity» (эга 2026-12-06): бош саҳифадаги «Менинг ҳафталик харид саватчам» карточкаси → «FOODCity»; босилса
// Супермаркетнинг «Озиқ-овқат» экрани тўғридан-тўғри (Супермаркет бош саҳифасисиз), тепада «Ҳафталик саватчам» /
// «Қайта харид» чиплари, туғилган кун режимида — нишон ва саватча банери. Супермаркет ичидаги «Озиқ-овқат» ўзгармаган.
// Матнлар — ҳақиқий lang файлларидан (uz_Cyrl).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_basket_birthdays.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_lists_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_basket.dart' show kSmBasketListId;
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_list.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_basket_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_department_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_food_city_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_order_history_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ev_charging/ev_test_support.dart' show evL10nApp, evUzCyrl;
import 'sm_fixture.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

SupermarketController _controller() {
  final c = SupermarketController(api: FakeSupermarketApi());
  c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture, cart: SmCart.empty);
  return c;
}

class _Store implements SmListsStore {
  final lists = <SmList>[];

  @override
  Future<List<SmList>> load() async => List.of(lists);

  @override
  Future<String> create(SmList list) async {
    lists.add(SmList(id: kSmBasketListId, name: list.name, items: list.items, remind: list.remind));
    return kSmBasketListId;
  }

  @override
  Future<void> update(SmList list) async {}

  @override
  Future<void> delete(String listId) async {}
}

/// Илова бош саҳифаси ўрнида: «Бозорлар» блоки, Супермаркет кўринади, ёнида FOODCity карточкаси (ҳақиқий фабрика).
Widget _home({required bool birthday, required void Function(BuildContext context) onTap}) => Scaffold(
      body: Builder(
        builder: (context) => MediaQuery(
          // Одамчалар анимацияси тўхтовсиз кадр сўрайди — pumpAndSettle учун ўчиқ (мавжуд тестлардаги каби).
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: SingleChildScrollView(
            child: HomeMarketsBlock(
              onOpen: (_) {},
              isVisible: (id) => id == 'supermarket',
              supermarketBasketCard: foodCityHomeCard(context, birthday: birthday, onTap: () => onTap(context)),
              loadSupermarketAccess: () async => true,
              loadTaxonomy: () async => MarketTaxonomy.fromMap(const {'version': 1}),
            ),
          ),
        ),
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SupermarketAccessCache.resetForTest();
    resetSmBasketBirthdaysCache();
  });

  Future<void> tall(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
  }

  String textOf(WidgetTester t, String key) => t.widget<Text>(_k(key)).data!;

  group('бош саҳифа карточкаси', () {
    testWidgets('сарлавҳа FOODCity, изоҳ «Озиқ-овқат уйингизгача»; оддий режимда нишон йўқ; эски сарлавҳа йўқ', (t) async {
      await tall(t);
      await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: _home(birthday: false, onTap: (_) {})));
      await t.pumpAndSettle();
      expect(_k('home_lite_card_foodcity'), findsOneWidget);
      expect(textOf(t, 'home_lite_title_foodcity'), 'FOODCity');
      expect(textOf(t, 'home_lite_caption_foodcity'), 'Озиқ-овқат уйингизгача');
      expect(_k('home_lite_badge_foodcity'), findsNothing);
      expect(find.text('Менинг ҳафталик харид саватчам'), findsNothing);
      // Супермаркет карточкасидан кейин (жойи ўзгармаган).
      expect(t.getTopLeft(_k('home_lite_card_foodcity')).dy,
          greaterThan(t.getTopLeft(_k('home_lite_card_market_supermarket')).dy));
      // Ҳозирча оддий саватча расми (эга янги расм бергунча); расм ўрни қатъий 100×64.
      final img = t.getSize(_k('home_lite_image_foodcity'));
      expect([img.width, img.height], [100, 64]);
    });

    testWidgets('туғилган кун режими: сарлавҳа ўша FOODCity + «🎂 Туғилган кун» нишони, карточка баландлиги ўзгармайди', (t) async {
      await tall(t);
      await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: _home(birthday: true, onTap: (_) {})));
      await t.pumpAndSettle();
      expect(textOf(t, 'home_lite_title_foodcity'), 'FOODCity');
      expect(find.descendant(of: _k('home_lite_badge_foodcity'), matching: find.text('🎂 Туғилган кун')), findsOneWidget);
      expect(find.text('Туғилган кун саватчаси'), findsNothing);
      expect(t.getSize(_k('home_lite_card_foodcity')).height, kHomeLiteCardHeight);
      // Нишон расм ичида.
      final badge = t.getRect(_k('home_lite_badge_foodcity'));
      final img = t.getRect(_k('home_lite_image_foodcity'));
      expect(img.contains(badge.topLeft) && img.contains(badge.bottomRight - const Offset(0.1, 0.1)), isTrue);
    });

    testWidgets('босилса — «Озиқ-овқат» экрани тўғридан-тўғри (сарлавҳа FOODCity), орқага — бош саҳифа', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(evL10nApp(
        locale: evUzCyrl,
        home: _home(
          birthday: false,
          onTap: (context) => openFoodCity(Navigator.of(context), controller: c, listsStore: _Store(), ordersLoader: () async => const []),
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(_k('home_lite_card_foodcity'));
      await t.pumpAndSettle();
      expect(find.byType(SmFoodCityScreen), findsOneWidget);
      expect(find.byType(SmDepartmentScreen), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen), findsNothing, reason: 'Супермаркет бош саҳифаси ўтказиб юборилади');
      expect(textOf(t, 'sm_dept_screen_title'), 'FOODCity');
      // Озиқ-овқат категориялари — мавжуд йўналиш экрани.
      expect(_k('sm_dept_cat_vegetables'), findsOneWidget);
      expect(_k('sm_dept_cat_dairy'), findsOneWidget);
      // Илдиз маршрут — Супермаркетники («Асосий» таби ва буюртмадан кейин шу экранга қайтади).
      expect(ModalRoute.of(t.element(find.byType(SmDepartmentScreen)))!.settings.name, kSmHomeRouteName);
      expect(find.text('Ҳафталик саватчам'), findsOneWidget);
      expect(find.text('Қайта харид'), findsOneWidget);
      expect(_k('foodcity_birthday_banner'), findsNothing);

      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.byType(SmFoodCityScreen), findsNothing);
      expect(_k('home_lite_card_foodcity'), findsOneWidget, reason: 'бош саҳифага қайтди');
      expect(_k('home_lite_card_market_supermarket'), findsOneWidget);
    });
  });

  group('FOODCity экрани', () {
    Widget screen(SupermarketController c, {bool birthday = false}) => evL10nApp(
          locale: evUzCyrl,
          home: SmFoodCityScreen(controller: c, birthday: birthday, listsStore: _Store(), ordersLoader: () async => const []),
        );

    testWidgets('«Ҳафталик саватчам» — саватча (сарлавҳаси ўзгармаган), «Қайта харид» — буюртмалар тарихи', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(screen(c));
      await t.pumpAndSettle();
      // Чиплар тепада: категориялардан олдин.
      expect(t.getTopLeft(_k('foodcity_chips')).dy, lessThan(t.getTopLeft(_k('sm_dept_cat_vegetables')).dy));

      await t.tap(_k('foodcity_chip_weekly'));
      await t.pumpAndSettle();
      final basket = t.widget<SmBasketScreen>(find.byType(SmBasketScreen));
      expect(textOf(t, 'smb_title'), 'Менинг ҳафталик харид саватчам');
      expect(basket.holiday, isFalse);
      expect(identical(basket.controller, c), isTrue, reason: 'сават битта (умумий контроллер)');

      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(_k('foodcity_chip_reorder'));
      await t.pumpAndSettle();
      expect(find.byType(SmOrderHistoryScreen), findsOneWidget);
      expect(_k('sm_history_empty'), findsOneWidget);
    });

    testWidgets('туғилган кун режими: банер → туғилган кун саватчаси (манба holiday, occasion birthday)', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(screen(c, birthday: true));
      await t.pumpAndSettle();
      expect(find.text('🎂 Туғилган кун саватчасини йиғинг ›'), findsOneWidget);
      expect(t.getTopLeft(_k('foodcity_birthday_banner')).dy, lessThan(t.getTopLeft(_k('sm_dept_cat_vegetables')).dy));
      await t.tap(_k('foodcity_birthday_banner'));
      await t.pumpAndSettle();
      final basket = t.widget<SmBasketScreen>(find.byType(SmBasketScreen));
      expect(basket.holiday, isTrue);
      expect([basket.checkout?.origin, basket.checkout?.occasionId], [smOriginHoliday, 'birthday']);
      expect(identical(basket.controller, c), isTrue);
    });

    testWidgets('юкланаётганда — FOODCity сарлавҳали қобиқ; каталог келгач — «Озиқ-овқат»', (t) async {
      await tall(t);
      final c = SupermarketController(api: FakeSupermarketApi())..loading = true;
      await t.pumpWidget(screen(c));
      await t.pump();
      expect(_k('foodcity_loading'), findsOneWidget);
      expect(textOf(t, 'sm_dept_screen_title'), 'FOODCity');
      c
        ..loading = false
        ..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
      await t.pumpAndSettle();
      expect(find.byType(SmDepartmentScreen), findsOneWidget);
      expect(_k('foodcity_loading'), findsNothing);
    });
  });

  testWidgets('Супермаркет ичидаги катта «Озиқ-овқат» карточкаси ва экрани ўзгармаган (FOODCity эмас, чиплар йўқ)', (t) async {
    await tall(t);
    final c = _controller();
    await t.pumpWidget(evL10nApp(
      locale: evUzCyrl,
      home: SupermarketHomeScreen(controller: c, listsStore: _Store(), ordersLoader: () async => const []),
    ));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('sm_dept_food'), matching: find.text('Озиқ-овқат')), findsOneWidget);
    expect(find.text('FOODCity'), findsNothing);
    await t.tap(_k('sm_dept_food'));
    await t.pumpAndSettle();
    expect(find.byType(SmDepartmentScreen), findsOneWidget);
    expect(textOf(t, 'sm_dept_screen_title'), 'Озиқ-овқат');
    expect(find.text('FOODCity'), findsNothing);
    expect(_k('foodcity_chips'), findsNothing);
    expect(_k('foodcity_chip_weekly'), findsNothing);
    expect(_k('foodcity_chip_reorder'), findsNothing);
  });

  test('lang: FOODCity калитлари 3 тилда (эга матнлари); саватча сарлавҳаси ўзгармаган', () {
    Map<String, dynamic> read(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final cyr = read('uz_Cyrl'), lat = read('uz_Latn'), ru = read('ru');
    expect([cyr['foodcity_title'], lat['foodcity_title'], ru['foodcity_title']], ['FOODCity', 'FOODCity', 'FOODCity']);
    expect(cyr['foodcity_caption'], 'Озиқ-овқат уйингизгача');
    expect(lat['foodcity_caption'], 'Oziq-ovqat uyingizgaça', reason: 'янги лотин алифбоси (ç)');
    expect(ru['foodcity_caption'], 'Продукты до двери');
    expect(cyr['foodcity_birthday_badge'], '🎂 Туғилган кун');
    expect(lat['foodcity_birthday_badge'], '🎂 Tuğilgan kun');
    expect(ru['foodcity_birthday_badge'], '🎂 День рождения');
    expect(cyr['foodcity_birthday_banner'], '🎂 Туғилган кун саватчасини йиғинг ›');
    expect(lat['foodcity_birthday_banner'], '🎂 Tuğilgan kun savatçasini yiğing ›');
    expect(ru['foodcity_birthday_banner'], '🎂 Соберите корзину ко дню рождения ›');
    for (final k in ['foodcity_caption', 'foodcity_birthday_badge', 'foodcity_birthday_banner']) {
      expect(RegExp("[oOgG]['ʻ‘]|sh|ch|Sh|Ch").hasMatch(lat[k] as String), isFalse, reason: k);
    }
    // Саватча экрани сарлавҳаси (эга): калит матни ўзгармаган.
    expect(cyr['smb_title'], 'Менинг ҳафталик харид саватчам');
    expect(cyr['sm_chip_weekly'], 'Ҳафталик саватчам');
    expect(cyr['sm_reorder_tile'], 'Қайта харид');
  });
}
