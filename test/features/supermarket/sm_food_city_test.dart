// «FOOD City» (эга 2026-12-06): бош саҳифадаги «Менинг ҳафталик харид саватчам» карточкаси → «FOOD City» (таржимасиз,
// 3 тилда бир хил); босилса Супермаркетнинг «Озиқ-овқат» экрани тўғридан-тўғри (Супермаркет бош саҳифасисиз), тепада
// «Ҳафталик саватчам» / «Қайта харид» чиплари. Туғилган кунга 0..7 кун (эга 2026-12-06) — карточка ва экран сарлавҳаси
// «Туғилган кун саватчаси», туғилган кун расми, нишон йўқ; экранда саватча банери. Супермаркет ичидаги «Озиқ-овқат»
// ўзгармаган. Матнлар — ҳақиқий lang файлларидан.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_basket_birthdays.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_lists_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_basket.dart'
    show kSmBasketImageBirthday, kSmBasketImageWeekly, kSmBasketListId, smBasketBirthdayMode;
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_list.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_basket_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_department_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_food_city_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_order_history_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_bazaar_widgets.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ev_charging/ev_test_support.dart' show evL10nApp, evRu, evUzCyrl, evUzLatn;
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

/// Илова бош саҳифаси ўрнида: «Бозорлар» блоки, Супермаркет кўринади, ёнида FOOD City карточкаси (ҳақиқий фабрика).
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

  /// Карточка расмида ҳақиқатда чизилган asset (Image.asset, cacheWidth → ResizeImage).
  String cardAsset(WidgetTester t) {
    final img = t.widget<Image>(_k('home_lite_img_contain_foodcity'));
    return ((img.image as ResizeImage).imageProvider as AssetImage).assetName;
  }

  group('бош саҳифа карточкаси', () {
    testWidgets('сарлавҳа «FOOD City», изоҳ «Озиқ-овқат уйингизгача»; оддий саватча расми; эски сарлавҳа йўқ', (t) async {
      await tall(t);
      await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: _home(birthday: false, onTap: (_) {})));
      await t.pumpAndSettle();
      expect(_k('home_lite_card_foodcity'), findsOneWidget);
      expect(textOf(t, 'home_lite_title_foodcity'), 'FOOD City');
      expect(textOf(t, 'home_lite_caption_foodcity'), 'Озиқ-овқат уйингизгача');
      expect(find.text('Менинг ҳафталик харид саватчам'), findsNothing);
      expect(find.text('Туғилган кун саватчаси'), findsNothing);
      // Супермаркет карточкасидан кейин (жойи ўзгармаган).
      expect(t.getTopLeft(_k('home_lite_card_foodcity')).dy,
          greaterThan(t.getTopLeft(_k('home_lite_card_market_supermarket')).dy));
      expect(cardAsset(t), kSmBasketImageWeekly);
      // Расм ўрни қатъий 100×64.
      final img = t.getSize(_k('home_lite_image_foodcity'));
      expect([img.width, img.height], [100, 64]);
    });

    testWidgets('«FOOD City» таржимасиз — uz_Latn ва ru да ҳам айнан шу', (t) async {
      await tall(t);
      for (final l in [evUzLatn, evRu]) {
        await t.pumpWidget(evL10nApp(locale: l, home: _home(birthday: false, onTap: (_) {})));
        await t.pumpAndSettle();
        expect(textOf(t, 'home_lite_title_foodcity'), 'FOOD City', reason: '$l');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('туғилган кун режими: сарлавҳа «Туғилган кун саватчаси», туғилган кун расми, нишон йўқ', (t) async {
      await tall(t);
      await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: _home(birthday: true, onTap: (_) {})));
      await t.pumpAndSettle();
      expect(textOf(t, 'home_lite_title_foodcity'), 'Туғилган кун саватчаси');
      expect(find.text('FOOD City'), findsNothing);
      // Нишон олиб ташланган (сарлавҳанинг ўзи айтади).
      expect(find.text('🎂 Туғилган кун'), findsNothing);
      expect(find.textContaining('🎂'), findsNothing);
      expect(cardAsset(t), kSmBasketImageBirthday);
      expect(textOf(t, 'home_lite_caption_foodcity'), 'Озиқ-овқат уйингизгача');
      expect(t.getSize(_k('home_lite_card_foodcity')).height, kHomeLiteCardHeight);
    });

    // Эга 2026-12-06: «туғилган кунига 7 кун қолгандан то туғилган кун ўтгунча» — бош саҳифа ҳисоби
    // (smBasketBirthdayMode) → карточка сарлавҳаси.
    testWidgets('ойна чегаралари: 8 кун — FOOD City; 7 кун ва ўша куни — «Туғилган кун саватчаси»; эртасига — FOOD City', (t) async {
      await tall(t);
      final birth = DateTime(1990, 12, 10);
      final cases = <DateTime, String>{
        DateTime(2026, 12, 2): 'FOOD City', // 8 кун қолди
        DateTime(2026, 12, 3): 'Туғилган кун саватчаси', // 7 кун
        DateTime(2026, 12, 10): 'Туғилган кун саватчаси', // ўша куни
        DateTime(2026, 12, 11): 'FOOD City', // ўтди
      };
      for (final e in cases.entries) {
        final on = smBasketBirthdayMode(today: e.key, own: birth);
        await t.pumpWidget(evL10nApp(locale: evUzCyrl, home: _home(birthday: on, onTap: (_) {})));
        await t.pumpAndSettle();
        expect(textOf(t, 'home_lite_title_foodcity'), e.value, reason: '${e.key}');
        expect(cardAsset(t), on ? kSmBasketImageBirthday : kSmBasketImageWeekly, reason: '${e.key}');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('босилса — «Озиқ-овқат» экрани тўғридан-тўғри (сарлавҳа «FOOD City»), орқага — бош саҳифа', (t) async {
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
      // Эга 2026-12-22: сукут — «Бозор» режими (категориялар вертикал, гуруҳлар каруселда).
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen), findsNothing, reason: 'Супермаркет бош саҳифаси ўтказиб юборилади');
      expect(textOf(t, 'sm_dept_screen_title'), 'FOOD City');
      // Озиқ-овқат категориялари — бозор бўлимлари.
      expect(_k('sm_bz_section_vegetables'), findsOneWidget);
      expect(_k('sm_bz_section_dairy'), findsOneWidget);
      // Илдиз маршрут — Супермаркетники («Асосий» таби ва буюртмадан кейин шу экранга қайтади).
      expect(ModalRoute.of(t.element(find.byType(SmBazaarView)))!.settings.name, kSmHomeRouteName);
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

  group('FOOD City экрани', () {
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
      expect(t.getTopLeft(_k('foodcity_chips')).dy, lessThan(t.getTopLeft(_k('sm_bz_section_vegetables')).dy));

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

    testWidgets('оддий режим: сарлавҳа «FOOD City», банер йўқ', (t) async {
      await tall(t);
      await t.pumpWidget(screen(_controller()));
      await t.pumpAndSettle();
      expect(textOf(t, 'sm_dept_screen_title'), 'FOOD City');
      expect(_k('foodcity_birthday_banner'), findsNothing);
    });

    testWidgets('туғилган кун режими: сарлавҳа «Туғилган кун саватчаси»; чиплар ва банер қолади', (t) async {
      await tall(t);
      await t.pumpWidget(screen(_controller(), birthday: true));
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(textOf(t, 'sm_dept_screen_title'), 'Туғилган кун саватчаси');
      expect(find.text('FOOD City'), findsNothing);
      expect(_k('foodcity_chip_weekly'), findsOneWidget);
      expect(_k('foodcity_chip_reorder'), findsOneWidget);
      expect(_k('foodcity_birthday_banner'), findsOneWidget);
    });

    testWidgets('туғилган кун режими: банер → туғилган кун саватчаси (манба holiday, occasion birthday)', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(screen(c, birthday: true));
      await t.pumpAndSettle();
      expect(find.text('🎂 Туғилган кун саватчасини йиғинг ›'), findsOneWidget);
      expect(t.getTopLeft(_k('foodcity_birthday_banner')).dy, lessThan(t.getTopLeft(_k('sm_bz_section_vegetables')).dy));
      await t.tap(_k('foodcity_birthday_banner'));
      await t.pumpAndSettle();
      final basket = t.widget<SmBasketScreen>(find.byType(SmBasketScreen));
      expect(basket.holiday, isTrue);
      expect([basket.checkout?.origin, basket.checkout?.occasionId], [smOriginHoliday, 'birthday']);
      expect(identical(basket.controller, c), isTrue);
    });

    testWidgets('юкланаётганда — «FOOD City» сарлавҳали қобиқ; каталог келгач — «Озиқ-овқат»', (t) async {
      await tall(t);
      final c = SupermarketController(api: FakeSupermarketApi())..loading = true;
      await t.pumpWidget(screen(c));
      await t.pump();
      expect(_k('foodcity_loading'), findsOneWidget);
      expect(textOf(t, 'sm_dept_screen_title'), 'FOOD City');
      c
        ..loading = false
        ..setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
      await t.pumpAndSettle();
      expect(find.byType(SmBazaarView), findsOneWidget);
      expect(_k('foodcity_loading'), findsNothing);
    });

    testWidgets('юкланаётганда туғилган кун режимида — қобиқ сарлавҳаси ҳам «Туғилган кун саватчаси»', (t) async {
      await tall(t);
      final c = SupermarketController(api: FakeSupermarketApi())..loading = true;
      await t.pumpWidget(screen(c, birthday: true));
      await t.pump();
      expect(_k('foodcity_loading'), findsOneWidget);
      expect(textOf(t, 'sm_dept_screen_title'), 'Туғилган кун саватчаси');
    });
  });

  testWidgets('Супермаркет ичидаги катта «Озиқ-овқат» карточкаси ва экрани ўзгармаган (FOOD City эмас, чиплар йўқ)', (t) async {
    await tall(t);
    final c = _controller();
    await t.pumpWidget(evL10nApp(
      locale: evUzCyrl,
      home: SupermarketHomeScreen(controller: c, listsStore: _Store(), ordersLoader: () async => const []),
    ));
    await t.pumpAndSettle();
    expect(find.descendant(of: _k('sm_dept_food'), matching: find.text('Озиқ-овқат')), findsOneWidget);
    expect(find.text('FOOD City'), findsNothing);
    await t.tap(_k('sm_dept_food'));
    await t.pumpAndSettle();
    expect(find.byType(SmDepartmentScreen), findsOneWidget);
    expect(textOf(t, 'sm_dept_screen_title'), 'Озиқ-овқат');
    expect(find.text('FOOD City'), findsNothing);
    expect(_k('foodcity_chips'), findsNothing);
    expect(_k('foodcity_chip_weekly'), findsNothing);
    expect(_k('foodcity_chip_reorder'), findsNothing);
  });

  test('lang: «FOOD City» 3 тилда таржимасиз; нишон калити йўқ; туғилган кун сарлавҳаси 3 тилда', () {
    Map<String, dynamic> read(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final cyr = read('uz_Cyrl'), lat = read('uz_Latn'), ru = read('ru');
    // Эга 2026-12-06: «барча жойда "FOOD City" таржимасиз ёзилсин».
    expect([cyr['foodcity_title'], lat['foodcity_title'], ru['foodcity_title']], ['FOOD City', 'FOOD City', 'FOOD City']);
    expect(cyr['foodcity_caption'], 'Озиқ-овқат уйингизгача');
    expect(lat['foodcity_caption'], 'Oziq-ovqat uyingizgaça', reason: 'янги лотин алифбоси (ç)');
    expect(ru['foodcity_caption'], 'Продукты до двери');
    // «🎂 Туғилган кун» нишони олиб ташланди (эга 2026-12-06) — калит ҳеч бир тилда йўқ.
    for (final m in [cyr, lat, ru]) {
      expect(m.containsKey('foodcity_birthday_badge'), isFalse);
    }
    // Туғилган кун режимидаги ном — мавжуд калит.
    expect(cyr['smb_title_birthday'], 'Туғилган кун саватчаси');
    expect(lat['smb_title_birthday'], 'Tuğilgan kun savatçasi');
    expect(ru['smb_title_birthday'], 'Корзина ко дню рождения');
    expect(cyr['foodcity_birthday_banner'], '🎂 Туғилган кун саватчасини йиғинг ›');
    expect(lat['foodcity_birthday_banner'], '🎂 Tuğilgan kun savatçasini yiğing ›');
    expect(ru['foodcity_birthday_banner'], '🎂 Соберите корзину ко дню рождения ›');
    for (final k in ['foodcity_caption', 'foodcity_birthday_banner']) {
      expect(RegExp("[oOgG]['ʻ‘]|sh|ch|Sh|Ch").hasMatch(lat[k] as String), isFalse, reason: k);
    }
    // Саватча экрани сарлавҳаси (эга): калит матни ўзгармаган.
    expect(cyr['smb_title'], 'Менинг ҳафталик харид саватчам');
    expect(cyr['sm_chip_weekly'], 'Ҳафталик саватчам');
    expect(cyr['sm_reorder_tile'], 'Қайта харид');
  });
}
