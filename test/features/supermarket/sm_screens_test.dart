import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/navigation/app_route_observer.dart';
import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/core/utils/idempotency_keys.dart';
import 'package:ava_gurlan/features/ads/screens/cheap_products_screen.dart' show aralashPlatformBadgeKey;
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_lists_repository.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_cart.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_list.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_order_progress.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_basket_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_cart_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_category_screen.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_showcase_widgets.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_checkout_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_offer_detail_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_order_cancel_bar.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_order_progress_view.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/models/platform_product.dart';
import 'package:ava_gurlan/repositories/platform_products_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

SupermarketController _controller({FakeSupermarketApi? api, SmCart? cart, SmAccess? access}) {
  final c = SupermarketController(api: api ?? FakeSupermarketApi());
  c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: access ?? smAccessFixture, cart: cart);
  c.deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
  return c;
}

/// Илова каби ([appRouteObserver] main.dart'да навигаторга уланган — пуфакча кутишидаги F3 текшируви шунга таянади).
Widget _app(Widget home, {double textScale = 1}) => MaterialApp(
      navigatorObservers: [appRouteObserver],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    );

Finder _k(String k) => find.byKey(ValueKey(k));

/// Каталог жавоби тест бошқарадиган пайтда келади ([gate]); [failWith] — юклаш хатоси (тармоқ йўқ).
class _GatedApi extends FakeSupermarketApi {
  Completer<void> gate = Completer<void>();
  Object? failWith;

  @override
  Future<SmCatalogData> loadCatalog() async {
    await gate.future;
    final e = failWith;
    if (e != null) throw e;
    return super.loadCatalog();
  }
}

/// Ҳафталик рўйхатлар — бўш, тармоқсиз (бошланғич рўйхат тестлари учун).
class _NoLists implements SmListsStore {
  @override
  Future<List<SmList>> load() async => const [];

  @override
  Future<String> create(SmList list) async => list.id;

  @override
  Future<void> update(SmList list) async {}

  @override
  Future<void> delete(String listId) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    SupermarketAccessCache.resetForTest();
  });

  /// Узун рўйхатлар (ListView ялқов қуради) — баланд экран.
  Future<void> tall(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(420, 2600));
    addTearDown(() => t.binding.setSurfaceSize(null));
  }

  group('AI пуфакча (эга 2026-12-13)', () {
    testWidgets('гуруҳ экрани — Супермаркет саволлари ва шу гуруҳ мавзуси («Вилоятларда нарх»); алмаштириш ҳолатида ҳам',
        (t) async {
      await tall(t);
      Finder scopeFor(String group) => find.byWidgetPredicate(
          (w) => w is AvaBubbleScope && w.module == AvaBubbleModules.supermarket && w.subject == group && !w.hidden);
      await t.pumpWidget(_app(SmGroupScreen(controller: _controller(), group: smTaxonomyFixture.group('onion')!)));
      await t.pumpAndSettle();
      expect(scopeFor('onion'), findsOneWidget);
      await t.pumpWidget(_app(SmGroupScreen(
        controller: _controller(),
        group: smTaxonomyFixture.group('potato')!,
        replaceProductId: 'o_red_cheap',
      )));
      await t.pumpAndSettle();
      expect(scopeFor('potato'), findsOneWidget);
    });

    // Review app-logic-1: пуфакчадаги «Бугун арзонлашди» қатори Супермаркет ичида ИККИНЧИ Супермаркетни (ўз саватли
    // контроллер) очмасин — гуруҳ ШУ контроллер билан очилади (сават битта, бири иккинчисини ўчирмайди).
    Future<SmGroupScreen?> openFromBubble(WidgetTester t, String groupId) async {
      final scope = t.widget<AvaBubbleScope>(
          find.byWidgetPredicate((w) => w is AvaBubbleScope && w.module == AvaBubbleModules.supermarket).last);
      expect(scope.openSubject, isNotNull);
      unawaited(scope.openSubject!(groupId));
      await t.pumpAndSettle();
      final f = find.byWidgetPredicate((w) => w is SmGroupScreen && w.group.id == groupId);
      return f.evaluate().isEmpty ? null : t.widget<SmGroupScreen>(f);
    }

    testWidgets('бош саҳифа: пуфакчадан бошқа гуруҳ — ўша контроллер билан; номаълум гуруҳ — очилмайди, қисқа хабар', (t) async {
      await tall(t);
      final c = _controller(cart: SmCart.empty.add('p1', 1000));
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      final g = await openFromBubble(t, 'potato');
      expect(g, isNotNull);
      expect(identical(g!.controller, c), isTrue, reason: 'янги SupermarketController эмас');
      expect(g.replaceProductId, isNull);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(await openFromBubble(t, 'no_such_group'), isNull);
      expect(_k('sm_bubble_group_missing'), findsOneWidget, reason: 'жимгина эмас — фойдаланувчига хабар (25-банд)');
      expect(t.takeException(), isNull);
    });

    // Review bubble-nav-1: пуфакча номлари каталогдан олдин келиши мумкин — Супермаркет ҳали юкланаётганда қатор босилса
    // аввал ҳеч нарса бўлмасди (таксономия бўш). Энди юклаш тугашини кутиб, ўша контроллер билан очади.
    testWidgets('бош саҳифа: каталог юкланаётганда пуфакчадан гуруҳ — юклаш тугагач ўша контроллер билан очилади', (t) async {
      await tall(t);
      SmCatalogCache.resetForTest();
      addTearDown(SmCatalogCache.resetForTest);
      final api = _GatedApi();
      final c = SupermarketController(api: api);
      addTearDown(c.dispose);
      unawaited(c.load());
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pump();
      expect(c.loading, isTrue);
      final scope = t.widget<AvaBubbleScope>(
          find.byWidgetPredicate((w) => w is AvaBubbleScope && w.module == AvaBubbleModules.supermarket).last);
      unawaited(scope.openSubject!('potato'));
      await t.pump();
      expect(find.byType(SmGroupScreen), findsNothing, reason: 'каталог ҳали йўқ — кутади');
      expect(_k('sm_bubble_group_missing'), findsNothing);
      api.gate.complete();
      await t.pumpAndSettle();
      final g = t.widget<SmGroupScreen>(find.byType(SmGroupScreen));
      expect(g.group.id, 'potato');
      expect(identical(g.controller, c), isTrue, reason: 'янги SupermarketController эмас');
      expect(_k('sm_bubble_group_missing'), findsNothing);
    });

    // Review bubble-wait-stale-push / bubble-wait-push-after-close (учинчи текширув): кутишдан кейин сўров эскирган
    // бўлиши мумкин — фақат охирги сўров, фақат шу экран ҳали юқорида бўлса очилади.
    Future<(SupermarketController, _GatedApi)> loadingHome(WidgetTester t, {bool pushed = false}) async {
      await tall(t);
      SmCatalogCache.resetForTest();
      addTearDown(SmCatalogCache.resetForTest);
      final api = _GatedApi();
      final c = SupermarketController(api: api);
      addTearDown(c.dispose);
      unawaited(c.load());
      if (pushed) {
        await t.pumpWidget(_app(const Scaffold(body: Text('app_home'))));
        unawaited(t.state<NavigatorState>(find.byType(Navigator))
            .push(MaterialPageRoute<void>(builder: (_) => SupermarketHomeScreen(controller: c))));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      } else {
        await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
        await t.pump();
      }
      expect(c.loading, isTrue);
      return (c, api);
    }

    AvaBubbleScope smScope(WidgetTester t) => t.widget<AvaBubbleScope>(
        find.byWidgetPredicate((w) => w is AvaBubbleScope && w.module == AvaBubbleModules.supermarket).last);

    List<String> groupStack(WidgetTester t) =>
        t.widgetList<SmGroupScreen>(find.byType(SmGroupScreen, skipOffstage: false)).map((s) => s.group.id).toList();

    testWidgets('бош саҳифа: кутиш пайтида пуфакчадан яна сўралса — фақат охиргиси, бир марта очилади', (t) async {
      final (c, api) = await loadingHome(t);
      final open = smScope(t).openSubject!;
      unawaited(open('potato'));
      unawaited(open('potato'));
      unawaited(open('onion'));
      await t.pump();
      api.gate.complete();
      await t.pumpAndSettle();
      final screens = t.widgetList<SmGroupScreen>(find.byType(SmGroupScreen, skipOffstage: false)).toList();
      expect(screens.map((s) => s.group.id), ['onion'], reason: 'устма-уст бир хил ёки эски гуруҳ очилмасин');
      expect(identical(screens.single.controller, c), isTrue);
    });

    testWidgets('бош саҳифа: кутиш пайтида бошқа экран очилса — гуруҳ унинг устига очилмайди, хабар ҳам йўқ', (t) async {
      final (_, api) = await loadingHome(t);
      unawaited(smScope(t).openSubject!('potato'));
      await t.pump();
      unawaited(t.state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('other_screen')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      api.gate.complete();
      await t.pumpAndSettle();
      expect(find.text('other_screen'), findsOneWidget);
      expect(find.byType(SmGroupScreen, skipOffstage: false), findsNothing);
      expect(_k('sm_bubble_group_missing'), findsNothing);
    });

    testWidgets('бош саҳифа: кутиш пайтида Супермаркет ёпилса — гуруҳ илова бош саҳифаси устига очилмайди', (t) async {
      final (_, api) = await loadingHome(t, pushed: true);
      unawaited(smScope(t).openSubject!('potato'));
      await t.pump();
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pump(const Duration(milliseconds: 50)); // ёпилиш анимацияси давом этяпти — экран ҳали mounted
      api.gate.complete();
      await t.pumpAndSettle();
      expect(find.text('app_home'), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen, skipOffstage: false), findsNothing);
      expect(find.byType(SmGroupScreen, skipOffstage: false), findsNothing);
      expect(_k('sm_bubble_group_missing'), findsNothing);
    });

    // Review iscurrentof-dependency-extra-rebuilds (тўртинчи текширув): маршрут ҳолати ўқилгандан кейин ҳам устида экран
    // очилиб-ёпилганда бутун бош саҳифа қайта қурилмасин (аввал ҳар push/pop'да 2 марта).
    testWidgets('бош саҳифа: пуфакча кутишидан кейин устида экран очилиб-ёпилса — бош саҳифа қайта қурилмайди', (t) async {
      final (_, api) = await loadingHome(t);
      unawaited(smScope(t).openSubject!('potato'));
      await t.pump();
      api.gate.complete();
      await t.pumpAndSettle();
      expect(groupStack(t), ['potato']);
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await t.pumpAndSettle();
      var rebuilds = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget is SupermarketHomeScreen) rebuilds++;
      };
      try {
        unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('other_screen')))));
        await t.pumpAndSettle();
        nav.pop();
        await t.pumpAndSettle();
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      expect(rebuilds, 0);
    });

    // Review initial-group-wins-over-newer-bubble-request (тўртинчи текширув): Супермаркет бошланғич гуруҳ/рўйхат билан
    // очилса (пуфакча, ҳафталик эслатма), улар каталог юклангач очилади — ишлаб чиқариш йўли ([loadOnStart]).
    /// [fromBubble] — бошланғич гуруҳ AI пуфакча нарх воситасидан ([SupermarketHomeScreen.initialFromBubble]).
    Future<(SupermarketController, _GatedApi)> initialHome(WidgetTester t,
        {String? groupId, String? listId, bool fromBubble = false}) async {
      await tall(t);
      SmCatalogCache.resetForTest();
      addTearDown(SmCatalogCache.resetForTest);
      final api = _GatedApi();
      final c = SupermarketController(api: api);
      addTearDown(c.dispose);
      await t.pumpWidget(_app(const Scaffold(body: Text('app_home'))));
      unawaited(t.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(
          builder: (_) => SupermarketHomeScreen(
              controller: c,
              loadOnStart: true,
              initialGroupId: groupId,
              initialWeeklyListId: listId,
              initialFromBubble: fromBubble,
              listsStore: _NoLists()))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(c.loading, isTrue);
      return (c, api);
    }

    // Review bubble-path-closing-when-not-current (бешинчи текширув): сўров Супермаркет устидаги экрандан келган бўлса
    // (масалан, «Бозорлар» нарх воситаси Супермаркет очувчисини чақиради) ва кутиш пайтида Супермаркет ёпилса — гуруҳ
    // илова бош саҳифаси устига, ёпилган экран контроллери билан очиларди.
    testWidgets('бош саҳифа: сўров устидаги экрандан келиб, кутиш пайтида Супермаркет ёпилса — гуруҳ очилмайди',
        (t) async {
      final (_, api) = await loadingHome(t, pushed: true);
      final open = smScope(t).openSubject!;
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('market_screen')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      unawaited(open('potato')); // Супермаркет юқорида эмас — wasCurrent false
      await t.pump();
      nav.pop(); // «Бозорлар»
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      nav.pop(); // Супермаркет
      await t.pump(const Duration(milliseconds: 50)); // ёпилиш анимацияси давом этяпти — экран ҳали mounted
      api.gate.complete();
      await t.pumpAndSettle();
      expect(find.text('app_home'), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen, skipOffstage: false), findsNothing);
      expect(groupStack(t), isEmpty);
    });

    // Review bubble-from-above-moved-on-stale-push (олтинчи текширув): сўров Супермаркет устидаги экрандан келганда
    // кутишдан кейин «фойдаланувчи бошқа экранга ўтдими» текширилмасди — гуруҳ кейин очилган чат/сават устига чиқарди.
    Future<(NavigatorState, _GatedApi, Future<void> Function(String))> requestFromAbove(WidgetTester t) async {
      final (_, api) = await loadingHome(t, pushed: true);
      final open = smScope(t).openSubject!;
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('market_screen')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      unawaited(open('potato')); // Супермаркет юқорида эмас — сўров «Бозорлар» устидан
      await t.pump();
      return (nav, api, open);
    }

    /// [tag] — қайси лог: пуфакча кутиши (сукут) ёки бошланғич очиш (`SM_INITIAL_OPEN_SKIPPED`).
    Future<List<String>> skipLogs(Future<void> Function() body, {String tag = 'SM_BUBBLE_GROUP_SKIPPED'}) async {
      final logs = <String>[];
      final orig = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null && m.contains(tag)) logs.add(m);
      };
      try {
        await body();
      } finally {
        debugPrint = orig;
      }
      return logs;
    }

    testWidgets('бош саҳифа: сўров устидаги экрандан, кутиш пайтида ҳеч нарса ўзгармаса — гуруҳ ўша экран устига очилади',
        (t) async {
      final (_, api, _) = await requestFromAbove(t);
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      });
      expect(groupStack(t), ['potato']);
      expect(find.byType(SmGroupScreen), findsOneWidget, reason: 'энг юқорида — «Бозорлар» устида');
      expect(find.text('market_screen'), findsNothing);
      expect(logs, isEmpty);
    });

    testWidgets('бош саҳифа: сўров устидаги экрандан, кутиш пайтида чат очилса — гуруҳ чат устига очилмайди', (t) async {
      final (nav, api, _) = await requestFromAbove(t);
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('ava_chat')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      });
      expect(find.text('ava_chat'), findsOneWidget);
      expect(groupStack(t), isEmpty);
      expect(_k('sm_bubble_group_missing'), findsNothing);
      expect(logs, ['[Supermarket] SM_BUBBLE_GROUP_SKIPPED group=potato reason=not_current']);
    });

    testWidgets('бош саҳифа: сўров устидаги экрандан, кутиш пайтида Супермаркет пастдан олиб ташланса — гуруҳ очилмайди',
        (t) async {
      final (nav, api, _) = await requestFromAbove(t);
      final home = ModalRoute.of(t.element(find.byType(SupermarketHomeScreen, skipOffstage: false)))!;
      final logs = await skipLogs(() async {
        nav.removeRoute(home); // «Бозорлар» юқорида қолади; бош саҳифа кейинги кадргача mounted
        api.gate.complete();
        await t.pumpAndSettle();
      });
      expect(find.text('market_screen'), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen, skipOffstage: false), findsNothing);
      expect(groupStack(t), isEmpty);
      expect(logs, ['[Supermarket] SM_BUBBLE_GROUP_SKIPPED group=potato reason=closing']);
    });

    testWidgets('бошланғич гуруҳ: каталог юклангач бир марта, ўша контроллер билан очилади', (t) async {
      final (c, api) = await initialHome(t, groupId: 'potato');
      expect(groupStack(t), isEmpty);
      api.gate.complete();
      await t.pumpAndSettle();
      expect(groupStack(t), ['potato']);
      expect(identical(t.widget<SmGroupScreen>(find.byType(SmGroupScreen)).controller, c), isTrue);
    });

    testWidgets('бошланғич гуруҳ: юклаш пайтида пуфакчадан бошқа гуруҳ танланса — фақат янгиси очилади', (t) async {
      final (c, api) = await initialHome(t, groupId: 'potato');
      unawaited(smScope(t).openSubject!('onion'));
      await t.pump();
      api.gate.complete();
      await t.pumpAndSettle();
      expect(groupStack(t), ['onion'], reason: 'эски (бошланғич) танлов янгисининг ўрнида ёки устида очилмасин');
      expect(identical(t.widget<SmGroupScreen>(find.byType(SmGroupScreen)).controller, c), isTrue);
      expect(_k('sm_bubble_group_missing'), findsNothing);
    });

    testWidgets('бошланғич ҳафталик рўйхат: юклаш пайтида пуфакчадан гуруҳ танланса — саватча эмас, гуруҳ очилади',
        (t) async {
      final (_, api) = await initialHome(t, listId: 'L1');
      unawaited(smScope(t).openSubject!('onion'));
      await t.pump();
      api.gate.complete();
      await t.pumpAndSettle();
      expect(find.byType(SmBasketScreen, skipOffstage: false), findsNothing);
      expect(groupStack(t), ['onion']);
    });

    testWidgets('бошланғич гуруҳ: юклаш пайтида устида диалог чиқса — юклангач барибир очилади (аввалгидек)', (t) async {
      // Эслатмадан совуқ ишга тушишда диалог ўзи ҳам чиқиши мумкин — мақсад йўқолмасин (фақат пуфакча сўрови ва
      // ёпилиш бекор қилади; «экран юқорида эмас» қоидаси — фақат пуфакча кутиши учун).
      final (_, api) = await initialHome(t, groupId: 'potato');
      unawaited(showDialog<void>(
          context: t.element(find.byType(SupermarketHomeScreen)), builder: (_) => const AlertDialog(content: Text('dlg'))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400)); // юклаш давом этяпти (скелет анимацияси) — pumpAndSettle эмас
      expect(find.text('dlg'), findsOneWidget);
      api.gate.complete();
      await t.pumpAndSettle();
      expect(groupStack(t), ['potato']);
    });

    // Эга 2026-12-14 (қарор 1 = B): ПУФАКЧАДАН келган бошланғич гуруҳ — каталог юкланаётганда фойдаланувчи бош саҳифа
    // устида бошқа экран очса (чат, сават, диалог), гуруҳ унинг устига очилмайди. Эслатма/янгиликлар ва бошқа бошланғич
    // гуруҳ — аввалгидек (юқоридаги диалог тести ва пастдаги икки тест).
    testWidgets('пуфакчадан бошланғич гуруҳ: устида ҳеч нарса йўқ — юклангач очилади', (t) async {
      final (c, api) = await initialHome(t, groupId: 'potato', fromBubble: true);
      expect(groupStack(t), isEmpty);
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      }, tag: 'SM_INITIAL_OPEN_SKIPPED');
      expect(groupStack(t), ['potato']);
      expect(identical(t.widget<SmGroupScreen>(find.byType(SmGroupScreen)).controller, c), isTrue);
      expect(logs, isEmpty);
    });

    testWidgets('пуфакчадан бошланғич гуруҳ: юклаш пайтида чат очилса — гуруҳ очилмайди, лог not_current', (t) async {
      final (_, api) = await initialHome(t, groupId: 'potato', fromBubble: true);
      unawaited(t.state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('ava_chat')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      }, tag: 'SM_INITIAL_OPEN_SKIPPED');
      expect(find.text('ava_chat'), findsOneWidget);
      expect(groupStack(t), isEmpty);
      expect(_k('sm_bubble_group_missing'), findsNothing);
      expect(logs, ['[Supermarket] SM_INITIAL_OPEN_SKIPPED target=group reason=not_current']);
      // Чат ёпилгач ҳам кечиккан гуруҳ ўзича очилмайди — фойдаланувчи Супермаркет бош саҳифасига қайтади.
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pumpAndSettle();
      expect(find.byType(SupermarketHomeScreen), findsOneWidget);
      expect(groupStack(t), isEmpty);
    });

    // Эга 2026-12-14 (F3, «маъқул»): каталог юкланаётганда чат очилиб, юклаш тугамасдан ЁПИЛСА ҳам — гуруҳ очилмайди
    // (аввал юклаш тугаган пайтдаги ҳолатгина текширилар — бош саҳифа юқорида бўлгани учун гуруҳ кутилмаганда очиларди).
    testWidgets('пуфакчадан бошланғич гуруҳ: юклаш пайтида чат очилиб ЁПИЛСА — гуруҳ очилмайди, лог pushed_during_wait',
        (t) async {
      final (_, api) = await initialHome(t, groupId: 'potato', fromBubble: true);
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('ava_chat')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      nav.pop();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(SupermarketHomeScreen), findsOneWidget, reason: 'чат ёпилди — бош саҳифа юқорида');
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      }, tag: 'SM_INITIAL_OPEN_SKIPPED');
      expect(groupStack(t), isEmpty);
      expect(_k('sm_bubble_group_missing'), findsNothing);
      expect(logs, ['[Supermarket] SM_INITIAL_OPEN_SKIPPED target=group reason=pushed_during_wait']);
    });

    testWidgets('бош саҳифа: пуфакча гуруҳини кутиш пайтида чат очилиб ЁПИЛСА — гуруҳ очилмайди, лог pushed_during_wait',
        (t) async {
      final (_, api) = await loadingHome(t);
      unawaited(smScope(t).openSubject!('potato'));
      await t.pump();
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('ava_chat')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      nav.pop();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      });
      expect(find.byType(SupermarketHomeScreen), findsOneWidget);
      expect(groupStack(t), isEmpty);
      expect(logs, ['[Supermarket] SM_BUBBLE_GROUP_SKIPPED group=potato reason=pushed_during_wait']);
    });

    testWidgets('пуфакчадан бошланғич гуруҳ: юклаш пайтида устида диалог чиқса — гуруҳ очилмайди', (t) async {
      final (_, api) = await initialHome(t, groupId: 'potato', fromBubble: true);
      unawaited(showDialog<void>(
          context: t.element(find.byType(SupermarketHomeScreen)), builder: (_) => const AlertDialog(content: Text('dlg'))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400)); // юклаш давом этяпти (скелет анимацияси) — pumpAndSettle эмас
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      }, tag: 'SM_INITIAL_OPEN_SKIPPED');
      expect(find.text('dlg'), findsOneWidget);
      expect(groupStack(t), isEmpty);
      expect(logs, ['[Supermarket] SM_INITIAL_OPEN_SKIPPED target=group reason=not_current']);
    });

    testWidgets('пуфакчадан ЭМАС бошланғич гуруҳ: юклаш пайтида чат очилса — аввалгидек очилади (фақат пуфакча қоидаси)',
        (t) async {
      final (_, api) = await initialHome(t, groupId: 'potato');
      unawaited(t.state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('ava_chat')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      }, tag: 'SM_INITIAL_OPEN_SKIPPED');
      expect(groupStack(t), ['potato']);
      expect(logs, isEmpty);
    });

    testWidgets('бошланғич ҳафталик рўйхат (эслатма/янгиликлар): юклаш пайтида устида экран очилса — аввалгидек очилади',
        (t) async {
      final (_, api) = await initialHome(t, listId: 'L1');
      unawaited(t.state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('ava_chat')))));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final logs = await skipLogs(() async {
        api.gate.complete();
        await t.pumpAndSettle();
      }, tag: 'SM_INITIAL_OPEN_SKIPPED');
      expect(find.byType(SmBasketScreen), findsOneWidget, reason: 'эслатма мақсади йўқолмайди');
      expect(logs, isEmpty);
    });

    testWidgets('openSupermarketWith: пуфакча белгисини экранга узатади; сукут — йўқ', (t) async {
      await tall(t);
      await t.pumpWidget(_app(const Scaffold(body: Text('app_home'))));
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(openSupermarketWith(nav, controller: _controller(), initialGroupId: 'potato', initialFromBubble: true));
      await t.pumpAndSettle();
      final s = t.widget<SupermarketHomeScreen>(find.byType(SupermarketHomeScreen, skipOffstage: false));
      expect(s.initialFromBubble, isTrue);
      expect(s.initialGroupId, 'potato');
      expect(groupStack(t), ['potato'], reason: 'устида ҳеч нарса йўқ — очилади');
      nav.popUntil((r) => r.isFirst);
      await t.pumpAndSettle();
      unawaited(openSupermarketWith(nav, controller: _controller(), initialGroupId: 'potato'));
      await t.pumpAndSettle();
      expect(t.widget<SupermarketHomeScreen>(find.byType(SupermarketHomeScreen, skipOffstage: false)).initialFromBubble,
          isFalse);
    });

    // «Қаердан олсам арзон?» натижаси (эга 2026-12-18): гуруҳ устида шу таклифнинг тафсилоти — саватга ўша ердан.
    testWidgets('openSupermarketWith initialOfferId: гуруҳ + таклиф тафсилоти; таклиф йўқ/бошқа гуруҳда — фақат гуруҳ',
        (t) async {
      await tall(t);
      await t.pumpWidget(_app(const Scaffold(body: Text('app_home'))));
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(openSupermarketWith(nav, controller: _controller(), initialGroupId: 'potato', initialOfferId: 'p1'));
      await t.pumpAndSettle();
      expect(groupStack(t), ['potato']);
      final detail = t.widget<SmOfferDetailScreen>(find.byType(SmOfferDetailScreen));
      expect(detail.offer.id, 'p1');
      nav.popUntil((r) => r.isFirst);
      await t.pumpAndSettle();
      for (final missing in ['nope', 'm1']) {
        unawaited(openSupermarketWith(nav, controller: _controller(), initialGroupId: 'potato', initialOfferId: missing));
        await t.pumpAndSettle();
        expect(groupStack(t), ['potato'], reason: missing);
        expect(find.byType(SmOfferDetailScreen), findsNothing, reason: '$missing: каталогда йўқ ёки бошқа гуруҳ');
        nav.popUntil((r) => r.isFirst);
        await t.pumpAndSettle();
      }
    });

    testWidgets('бошланғич гуруҳ: юклаш пайтида Супермаркет ёпилса — илова бош саҳифаси устига очилмайди', (t) async {
      final (_, api) = await initialHome(t, groupId: 'potato');
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pump(const Duration(milliseconds: 50)); // ёпилиш анимацияси давом этяпти — экран ҳали mounted
      api.gate.complete();
      await t.pumpAndSettle();
      expect(find.text('app_home'), findsOneWidget);
      expect(find.byType(SupermarketHomeScreen, skipOffstage: false), findsNothing);
      expect(groupStack(t), isEmpty);
    });

    testWidgets('бошланғич ҳафталик рўйхат: юклаш пайтида Супермаркет ёпилса — саватча илова бош саҳифаси устига очилмайди',
        (t) async {
      // Эслатма ва янгиликлар йўли айнан шу (review weekly-list-closing-untested): фақат гуруҳ учун текширилса, рўйхат
      // учун ёпилиш шарти тушиб қолса ҳам тестлар ўтарди.
      final (_, api) = await initialHome(t, listId: 'L1');
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pump(const Duration(milliseconds: 50));
      api.gate.complete();
      await t.pumpAndSettle();
      expect(find.text('app_home'), findsOneWidget);
      expect(find.byType(SmBasketScreen, skipOffstage: false), findsNothing);
    });

    testWidgets('бош саҳифа: каталог 30 с дан узоқ юкланса — кутиш тугайди: «йўқ» дейилмайди, кейин ўзича очилмайди',
        (t) async {
      await tall(t);
      SmCatalogCache.resetForTest();
      addTearDown(SmCatalogCache.resetForTest);
      final api = _GatedApi();
      final c = SupermarketController(api: api);
      addTearDown(c.dispose);
      unawaited(c.load());
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pump();
      final scope = t.widget<AvaBubbleScope>(
          find.byWidgetPredicate((w) => w is AvaBubbleScope && w.module == AvaBubbleModules.supermarket).last);
      var done = false;
      unawaited(scope.openSubject!('potato').then((_) => done = true));
      await t.pump(const Duration(seconds: 29));
      expect(done, isFalse, reason: '30 с гача кутади');
      await t.pump(const Duration(seconds: 2));
      expect(done, isTrue, reason: 'осилиб қолган тармоқ пуфакча чақириғини ушлаб турмайди');
      expect(find.byType(SmGroupScreen), findsNothing);
      expect(_k('sm_bubble_group_missing'), findsNothing, reason: 'каталог ҳали юкланяпти — «йўқ» дейиш нотўғри');
      api.gate.complete();
      await t.pumpAndSettle();
      expect(c.taxonomy.group('potato'), isNotNull);
      expect(find.byType(SmGroupScreen), findsNothing, reason: 'кутиш тугаган — кечиккан юклаш экранни ўзича очмайди');
    });

    testWidgets('бош саҳифа: аввалги юклаш хато — пуфакчадан гуруҳ сўралса бир марта қайта юклаб очади; яна хато — хабар',
        (t) async {
      await tall(t);
      SmCatalogCache.resetForTest();
      addTearDown(SmCatalogCache.resetForTest);
      final api = _GatedApi()
        ..failWith = Exception('offline')
        ..gate.complete();
      final c = SupermarketController(api: api);
      addTearDown(c.dispose);
      await c.load();
      expect(c.loadErrorKey, isNotNull);
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      // Тармоқ ҳали йўқ — қайта юклаш ҳам хато: гуруҳ очилмайди, юклаш хатоси матни.
      expect(await openFromBubble(t, 'potato'), isNull);
      expect(_k('sm_bubble_group_missing'), findsOneWidget);
      expect(find.descendant(of: _k('sm_bubble_group_missing'), matching: find.text(c.loadErrorKey!)), findsOneWidget);
      // Тармоқ қайтди — қайта юклайди ва ўша контроллер билан очади.
      api.failWith = null;
      final g = await openFromBubble(t, 'potato');
      expect(g, isNotNull);
      expect(identical(g!.controller, c), isTrue);
      expect(c.loadErrorKey, isNull);
    });

    testWidgets('гуруҳ экрани: пуфакчадан бошқа гуруҳ — устига, ўша контроллер билан', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(_app(SmGroupScreen(controller: c, group: smTaxonomyFixture.group('onion')!)));
      await t.pumpAndSettle();
      final g = await openFromBubble(t, 'potato');
      expect(g, isNotNull);
      expect(identical(g!.controller, c), isTrue);
      expect(find.byType(SmGroupScreen, skipOffstage: false), findsNWidgets(2), reason: '«Орқага» — пиёзга қайтади');
      await t.pageBack();
      await t.pumpAndSettle();
      expect(await openFromBubble(t, 'no_such_group'), isNull);
      expect(_k('sm_bubble_group_missing'), findsOneWidget, reason: 'жимгина эмас — фойдаланувчига хабар (25-банд)');
    });
  });

  group('1. бош саҳифа (эга 2026-12-01: 5 йўналиш)', () {
    testWidgets('йўналишлар: «Озиқ-овқат» очиқ, категорияси йўқлари «Тез орада»; «Қайта харид»; чип/манзил йўқ', (t) async {
      await tall(t);
      final c = _controller(cart: SmCart.empty.add('p1', 1000));
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      expect(_k('sm_dept_food'), findsOneWidget);
      expect(_k('sm_dept_soon_food'), findsNothing);
      for (final id in ['household_chem', 'hygiene_kids', 'home_goods', 'perfume']) {
        expect(_k('sm_dept_soon_$id'), findsOneWidget, reason: '$id: фикстурада категорияси йўқ');
      }
      expect(_k('sm_reorder_tile'), findsOneWidget);
      for (final id in ['products', 'quick', 'weekly', 'orders']) {
        expect(_k('sm_chip_$id'), findsNothing);
      }
      expect(_k('sm_address_line'), findsNothing);
      expect(_k('sm_category_vegetables'), findsNothing, reason: 'категориялар — «Озиқ-овқат» ичида');
      expect(find.text('1'), findsWidgets, reason: 'сават нишони');
      await t.enterText(_k('sm_search'), 'piyoz');
      await t.pump();
      expect(_k('sm_group_onion'), findsOneWidget);
      expect(_k('sm_departments'), findsNothing);
      await t.enterText(_k('sm_search'), 'zzzz');
      await t.pump();
      expect(_k('sm_search_none'), findsOneWidget);
    });

    testWidgets('эга 2026-12-07: «Бугунги нархлар» — «Категориялар» қаторидан ЮҚОРИДА', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      expect(_k('sm_home_today'), findsOneWidget);
      expect(_k('sm_home_categories'), findsOneWidget);
      expect(t.getTopLeft(_k('sm_home_today')).dy, lessThan(t.getTopLeft(_k('sm_home_categories')).dy));
      expect(t.getTopLeft(_k('sm_departments')).dy, lessThan(t.getTopLeft(_k('sm_home_today')).dy),
          reason: 'йўналишлар блоки ҳамон биринчи');
    });

    testWidgets('ёпиқ йўналиш — «тез орада» хабари; «Озиқ-овқат» — фақат озиқ-овқат категориялари', (t) async {
      final c = _controller();
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      await t.ensureVisible(_k('sm_dept_perfume'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_dept_perfume'));
      await t.pump();
      expect(_k('sm_dept_soon_snack'), findsOneWidget);
      await t.ensureVisible(_k('sm_dept_food'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_dept_food'));
      await t.pumpAndSettle();
      // Эга 2026-12-23: сукут «Бозор»; «Каталог» — эга 2026-12-02 категориялар рўйхати (гуруҳ плиткалари эмас).
      await t.tap(_k('foodcity_mode_catalog'));
      await t.pumpAndSettle();
      expect(_k('sm_dept_cat_vegetables'), findsOneWidget);
      expect(_k('sm_tile_onion'), findsNothing);
    });

    testWidgets('деҳқон карусели (эга 2026-12-01): бўлим ёқилган — слайд, босилса гуруҳ экрани; ёпиқ — йўқ', (t) async {
      await tall(t);
      final off = _controller();
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: off)));
      await t.pumpAndSettle();
      expect(_k('sm_farmer_carousel'), findsNothing);
      const fdOn = SmAccess(allowed: true, farmerDirect: SmFarmerDirect(enabled: true, groupIds: {'onion', 'ghost'}));
      // Эга 2026-12-07 («гуруч ҳам оддий маҳсулот»): бўлим очиқ, лекин шартномали деҳқон таклифи йўқ — карусел йўқ.
      final noFarm = _controller(access: fdOn);
      await t.pumpWidget(_app(SupermarketHomeScreen(key: const ValueKey('nofarm'), controller: noFarm)));
      await t.pumpAndSettle();
      expect(_k('sm_farmer_carousel'), findsNothing);
      final on = SupermarketController(api: FakeSupermarketApi())
        ..setCatalogForTest(smTaxonomyFixture, [
          ...smOffersFixture(),
          SmOffer.fromMap('onion_farm', {
            'name': 'Пиёз деҳқондан', 'smGroupId': 'onion', 'unit': 'kg', 'qtyStep': 1, 'smStatus': 'active', 'price': 4000,
            'stock': 100, 'smPartnerKey': 'k9',
            'smSeller': {'type': 'farmer', 'farmName': 'Ф/х', 'regionId': 'xorazm', 'contract': true},
          }),
        ], access: fdOn)
        ..deliveryArea = const GeoArea(regionId: 'xorazm', districtId: 'gurlan', districtLabel: 'Гурлан');
      await t.pumpWidget(_app(SupermarketHomeScreen(key: const ValueKey('on'), controller: on)));
      await t.pumpAndSettle();
      expect(_k('sm_farmer_carousel'), findsOneWidget);
      expect(_k('sm_farmer_slide_onion'), findsOneWidget);
      expect(_k('sm_farmer_slide_ghost'), findsNothing, reason: 'таксономияда йўқ гуруҳ — слайд йўқ');
      await t.tap(_k('sm_farmer_slide_onion'));
      await t.pumpAndSettle();
      expect(find.byType(SmGroupScreen), findsOneWidget);
    });
    testWidgets('рухсат йўқ — огоҳлантириш кўрсатилмайди (эга 2026-12-01: ҳудуд админда)', (t) async {
      final c = _controller(access: const SmAccess(allowed: false));
      await t.pumpWidget(_app(SupermarketHomeScreen(controller: c)));
      await t.pumpAndSettle();
      expect(_k('sm_not_available'), findsNothing);
      expect(_k('sm_dept_food'), findsOneWidget);
    });
  });

  group('2. категория', () {
    testWidgets('гуруҳ нархи — фақат мавжуд энг арзон таклифдан', (t) async {
      final c = _controller();
      await t.pumpWidget(_app(SmCategoryScreen(controller: c, category: smTaxonomyFixture.category('vegetables')!)));
      await t.pumpAndSettle();
      expect(_k('sm_group_onion'), findsOneWidget);
      // Эга 2026-11-29: бўш гуруҳ яширилмайди — «Ҳозирча таклиф йўқ — тез орада»; ичида ҳам шу ёзув.
      expect(_k('sm_group_empty'), findsOneWidget);
      expect(_k('sm_group_soon_empty'), findsOneWidget);
      expect(_k('sm_group_soon_onion'), findsNothing);
      final price = t.widget<Text>(_k('sm_group_price_onion')).data!;
      expect(price, 'sm_price_from', reason: 'тестда lang йўқ — калит; қиймат пастда');
    });
  });

  group('2b. бўш гуруҳ (эга 2026-11-29)', () {
    testWidgets('бўш гуруҳ экрани — «тез орада», таклиф карточкаси йўқ', (t) async {
      final c = _controller();
      await t.pumpWidget(_app(SmGroupScreen(controller: c, group: smTaxonomyFixture.group('empty')!)));
      await t.pumpAndSettle();
      expect(_k('sm_group_soon'), findsOneWidget);
      expect(find.byType(SmOfferCard), findsNothing);
    });
  });

  group('3.гуруҳ', () {
    testWidgets('витрина (сукут расмли): барча навлар, арзони аввал, тугагани охирида; саралаш; «＋ Саватга»', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(_app(SmGroupScreen(controller: c, group: smTaxonomyFixture.group('onion')!)));
      await t.pumpAndSettle();
      List<String> order() =>
          t.widgetList<SmShowcaseOfferCard>(find.byType(SmShowcaseOfferCard)).map((w) => w.offer.id).toList();
      expect(order(), ['o_white', 'o_red_cheap', 'o_red_exp', 'o_red_oos']);
      expect(_k('sm_card_o_red_hidden'), findsNothing);
      expect(t.widget<Text>(_k('sm_group_subtitle')).data, contains('sm_offers_count'));
      expect(_k('sm_card_na_o_red_oos'), findsOneWidget);
      expect(_k('sm_card_add_o_red_oos'), findsNothing, reason: 'тугаганга тез қўшиш йўқ');
      await t.ensureVisible(_k('sm_sort_desc'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_sort_desc'));
      await t.pumpAndSettle();
      expect(order(), ['o_red_exp', 'o_red_cheap', 'o_white', 'o_red_oos'], reason: 'тугагани доим охирида');
      await t.ensureVisible(_k('sm_variety_red'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_variety_red'));
      await t.pumpAndSettle();
      expect(order(), ['o_red_exp', 'o_red_cheap', 'o_red_oos']);
      await t.tap(_k('sm_card_add_o_red_cheap'));
      await t.pump();
      expect(_k('sm_added_snack'), findsOneWidget);
      expect(c.cart.lines.map((l) => '${l.productId}:${l.qtyMilli}'), ['o_red_cheap:500'], reason: 'энг кичик миқдор');
    });

    testWidgets('рўйхат кўриниши: нав → нарх ўсиши; тугагани ўчиқ; яширин йўқ; қўшиш + бирлашиш', (t) async {
      await tall(t);
      final c = _controller();
      await t.pumpWidget(_app(SmGroupScreen(controller: c, group: smTaxonomyFixture.group('onion')!)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_view_toggle'));
      await t.pumpAndSettle();
      expect(_k('sm_offer_o_white'), findsOneWidget);
      await t.ensureVisible(_k('sm_variety_red'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_variety_red'));
      await t.pumpAndSettle();
      final order = t.widgetList<SmOfferCard>(find.byType(SmOfferCard)).map((w) => w.offer.id).toList();
      expect(order, ['o_red_cheap', 'o_red_exp', 'o_red_oos'], reason: 'ASC, тугагани охирида');
      expect(_k('sm_offer_o_red_hidden'), findsNothing);
      expect(_k('sm_offer_oos_o_red_oos'), findsOneWidget);
      expect(t.widget<FilledButton>(_k('sm_offer_add_o_red_oos')).onPressed, isNull);
      expect(_k('sm_weighed_note'), findsOneWidget);
      expect(t.widget<Text>(_k('sm_offer_price_o_red_cheap')).data, contains(formatMoney(5000)));

      // Қадам 0,5 кг: бошланғич 0,5 → + → 1 кг; сатр суммаси 5 000.
      final card = _k('sm_offer_o_red_cheap');
      await t.tap(find.descendant(of: card, matching: _k('sm_qty_inc')));
      await t.pump();
      expect(t.widget<Text>(_k('sm_offer_total_o_red_cheap')).data, formatMoney(5000));
      await t.tap(_k('sm_offer_add_o_red_cheap'));
      await t.pump();
      expect(_k('sm_added_snack'), findsOneWidget);
      await t.tap(_k('sm_offer_add_o_red_cheap'));
      await t.ensureVisible(_k('sm_offer_add_o_red_exp'));
      await t.tap(_k('sm_offer_add_o_red_exp'));
      await t.pump();
      expect(c.cart.lines.map((l) => '${l.productId}:${l.qtyMilli}'), ['o_red_cheap:2000', 'o_red_exp:500']);
      // Сақланди (илова қайта очилганда ҳам).
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      final stored = await t.runAsync(() => SmCartStore().load());
      expect(stored!.count, 2);
    });

    testWidgets('пакет: бирлик нархи кўрсатилади', (t) async {
      final c = _controller();
      await t.pumpWidget(_app(SmGroupScreen(controller: c, group: smTaxonomyFixture.group('milk')!)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_view_toggle'));
      await t.pumpAndSettle();
      expect(_k('sm_offer_unit_price_m1'), findsOneWidget);
    });

    testWidgets('саватдан «Ўзгартириш»: бошқа таклиф танланса — алмашади', (t) async {
      final c = _controller(cart: SmCart.empty.add('o_red_exp', 1000));
      await t.pumpWidget(_app(SmCartScreen(controller: c)));
      await t.pumpAndSettle();
      await t.tap(_k('sm_cart_edit_o_red_exp'));
      await t.pumpAndSettle();
      expect(find.text('sm_choose_this'), findsWidgets);
      await t.tap(_k('sm_offer_add_o_red_cheap'));
      await t.pumpAndSettle();
      expect(c.cart.lines.map((l) => l.productId), ['o_red_cheap']);
    });
  });

  group('4. сават', () {
    testWidgets('±, олиб ташлаш, жами; тугаган қатор — расмийлаштириш ўчиқ', (t) async {
      await tall(t);
      final c = _controller(cart: SmCart.empty.add('o_red_cheap', 1000).add('o_red_oos', 500));
      await t.pumpWidget(_app(SmCartScreen(controller: c)));
      await t.pumpAndSettle();
      expect(t.widget<Text>(_k('sm_cart_goods_total')).data, formatMoney(5000));
      expect(t.widget<FilledButton>(_k('sm_checkout_btn')).onPressed, isNull);
      expect(_k('sm_cart_unavailable_note'), findsOneWidget);
      await t.tap(_k('sm_cart_remove_o_red_oos'));
      await t.pump();
      expect(t.widget<FilledButton>(_k('sm_checkout_btn')).onPressed, isNotNull);
      await t.tap(find.descendant(of: _k('sm_cart_line_o_red_cheap'), matching: _k('sm_qty_inc')));
      await t.pump();
      expect(c.cart.qtyOf('o_red_cheap'), 1500);
      for (var i = 0; i < 3; i++) {
        await t.tap(find.descendant(of: _k('sm_cart_line_o_red_cheap'), matching: _k('sm_qty_dec')));
        await t.pump();
      }
      expect(c.cart.isEmpty, isTrue, reason: '0 — қатор олиб ташланади');
      expect(_k('sm_cart_empty'), findsOneWidget);
    });
  });

  group('5. расмийлаштириш', () {
    Future<void> fill(WidgetTester t) async {
      await t.pumpAndSettle();
      await t.enterText(_k('sm_addr_phone'), '+998 90 123 45 67');
      await t.pump();
    }

    testWidgets('тармоқ хатосида қайта уриниш — ЎША clientRequestId; муваффақиятдан кейин сават бўш', (t) async {
      await tall(t);
      final api = FakeSupermarketApi()..placeResults.add(const SmCallError('sm_err_network', 'unavailable'));
      final c = _controller(api: api, cart: SmCart.empty.add('o_red_cheap', 1000));
      var n = 0;
      await t.pumpWidget(_app(SmCheckoutScreen(initialPin: kSmTestPin, 
        controller: c,
        balance: Stream.value(1000000),
        keys: IdempotencyKeys(generator: () => 'key-${++n}'),
        pickArea: (_) async => null,
      )));
      await t.pumpAndSettle();
      // Эга 2026-11-28: вақт оралиғи йўқ — «имкон қадар тез» матни, танлаш шарт эмас.
      expect(_k('sm_delivery_asap'), findsOneWidget);
      expect(_k('sm_slot_s1'), findsNothing);
      await fill(t);
      await t.ensureVisible(_k('sm_confirm'));
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(_k('sm_checkout_error'), findsOneWidget);
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(api.payloads.map((p) => p['clientRequestId']), ['key-1', 'key-1']);
      expect(api.payloads.last.containsKey('slotId'), isFalse); // эга 2026-11-28: вақт оралиғи йўқ
      expect(api.payloads.last.containsKey('day'), isFalse);
      expect((api.payloads.last['address'] as Map)['phone'], '+998 90 123 45 67');
      // Эга 2026-12-03: тўлиқ тасдиқ экрани (маҳсулотлар нархи билан, «Буюртмани кузатиш»).
      expect(_k('sm_order_placed'), findsOneWidget);
      expect(_k('sm_placed_track'), findsOneWidget);
      expect(c.cart.isEmpty, isTrue);
      // Нуқта харитадан — курьерга координата (эга 2026-12-03).
      expect([(api.payloads.last['address'] as Map)['lat'], (api.payloads.last['address'] as Map)['lng']], [41.84, 60.39]);
    });

    testWidgets('юбориш пайтида тугма ўчиқ (иккинчи босиш — иккинчи буюртма эмас)', (t) async {
      await tall(t);
      final done = Completer<SmPlaceResult>();
      final api = FakeSupermarketApi()..placeResults.add(done.future);
      final c = _controller(api: api, cart: SmCart.empty.add('o_red_cheap', 1000));
      await t.pumpWidget(_app(SmCheckoutScreen(initialPin: kSmTestPin, controller: c, balance: Stream.value(1000000))));
      await fill(t);
      await t.ensureVisible(_k('sm_confirm'));
      await t.tap(_k('sm_confirm'));
      await t.pump();
      expect(t.widget<FilledButton>(_k('sm_confirm')).onPressed, isNull);
      await t.tap(_k('sm_confirm'), warnIfMissed: false);
      expect(api.payloads.length, 1);
      done.complete(const SmPlaceResult(orderId: 'o', goodsTotal: 1, fee: 1, hold: 2));
      await t.pumpAndSettle();
    });

    testWidgets('сервер рад этса — янги калит; ҳамён етмаса — тўлдириш (етишмаган сумма)', (t) async {
      await tall(t);
      final api = FakeSupermarketApi()
        ..placeResults.add(const SmCallError('sm_err_insufficient_funds', 'failed-precondition'));
      final c = _controller(api: api, cart: SmCart.empty.add('o_red_cheap', 2000));
      var n = 0;
      int? topUp;
      await t.pumpWidget(_app(SmCheckoutScreen(initialPin: kSmTestPin, 
        controller: c,
        balance: Stream.value(1000),
        keys: IdempotencyKeys(generator: () => 'key-${++n}'),
        openTopUp: (_, s) => topUp = s,
      )));
      await fill(t);
      // goods 10 000 + 10% тортиладиган 1 000 + 11% 1 100 = 12 100; ҳамёнда 1 000.
      expect(t.widget<Text>(_k('sm_hold')).data, formatMoney(12100));
      expect(t.widget<Text>(_k('sm_weighed_hold')).data, formatMoney(1000));
      await t.ensureVisible(_k('sm_topup'));
      await t.tap(_k('sm_topup'));
      expect(topUp, 11100);
      expect(t.widget<FilledButton>(_k('sm_confirm')).onPressed, isNull, reason: 'ҳамён етмаса — тасдиқ ўчиқ');
      expect(api.payloads, isEmpty);
    });

    testWidgets('сервер рад этса — кейинги уриниш янги калит билан', (t) async {
      await tall(t);
      final api = FakeSupermarketApi()
        ..placeResults.add(const SmCallError('sm_err_insufficient_funds', 'INSUFFICIENT_BALANCE'));
      final c = _controller(api: api, cart: SmCart.empty.add('o_red_cheap', 2000));
      var n = 0;
      await t.pumpWidget(_app(SmCheckoutScreen(initialPin: kSmTestPin, 
        controller: c,
        balance: Stream.value(1000000),
        keys: IdempotencyKeys(generator: () => 'key-${++n}'),
      )));
      await fill(t);
      await t.ensureVisible(_k('sm_confirm'));
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(find.text('sm_err_insufficient_funds'), findsOneWidget);
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(api.payloads.map((p) => p['clientRequestId']), ['key-1', 'key-2']);
    });
  });

  group('5b. сервер матни ва туман рухсати', () {
    testWidgets('туман бўйича рухсат сўралади; рад — сервер матни, тугма ўчиқ', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeSupermarketApi(
        access: const SmAccess(
          allowed: false,
          reason: 'DISTRICT_NOT_SERVED',
          messages: {'uz_Cyrl': 'Бу ҳудудга ҳозирча етказиб бермаймиз.', 'uz_Latn': 'x', 'ru': 'y'},
        ),
      );
      final c = _controller(api: api, cart: SmCart.empty.add('o_red_cheap', 1000));
      await t.pumpWidget(_app(SmCheckoutScreen(initialPin: kSmTestPin, controller: c, balance: Stream.value(1000000))));
      await t.pumpAndSettle();
      expect(api.accessDistricts, ['gurlan']);
      expect(find.text('Бу ҳудудга ҳозирча етказиб бермаймиз.'), findsOneWidget);
      expect(t.widget<FilledButton>(_k('sm_confirm')).onPressed, isNull);
    });

    testWidgets('буюртма рад этилса — сервер берган 3 тилли матн кўрсатилади', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeSupermarketApi()
        ..placeResults.add(const SmCallError('sm_err_out_of_stock', 'OUT_OF_STOCK',
            messages: {'uz_Cyrl': 'Маҳсулот етарли эмас.', 'uz_Latn': 'Mahsulot yetarli emas.', 'ru': 'Недостаточно товара.'}));
      final c = _controller(api: api, cart: SmCart.empty.add('o_red_cheap', 1000));
      await t.pumpWidget(_app(SmCheckoutScreen(initialPin: kSmTestPin, controller: c, balance: Stream.value(1000000))));
      await t.pumpAndSettle();
      await t.enterText(_k('sm_addr_phone'), '+998901234567');
      await t.pump();
      await t.tap(_k('sm_confirm'));
      await t.pumpAndSettle();
      expect(find.text('Маҳсулот етарли эмас.'), findsOneWidget);
    });
  });

  group('6b. мижоз бекори', () {
    OrderModel o(String status) =>
        OrderModel(id: 'ord1', type: 'platform', subtype: 'supermarket', total: 1, status: status, items: const []);
    testWidgets('new — тугма, тасдиқдан кейин сервер чақирилади', (t) async {
      final calls = <String>[];
      await t.pumpWidget(_app(Scaffold(body: SmOrderCancelBar(order: o('new'), cancel: (id) async => calls.add(id)))));
      await t.tap(_k('sm_cancel_btn'));
      await t.pumpAndSettle();
      await t.tap(_k('sm_cancel_confirm'));
      await t.pumpAndSettle();
      expect(calls, ['ord1']);
      expect(_k('sm_cancel_done'), findsOneWidget);
    });
    testWidgets('accepted — тугма йўқ, дўстона изоҳ; delivered — ҳеч нарса', (t) async {
      await t.pumpWidget(_app(Scaffold(body: SmOrderCancelBar(order: o('accepted'), cancel: (_) async {}))));
      expect(_k('sm_cancel_btn'), findsNothing);
      expect(_k('sm_cancel_unavailable'), findsOneWidget);
      await t.pumpWidget(_app(Scaffold(body: SmOrderCancelBar(order: o('delivered'), cancel: (_) async {}))));
      expect(_k('sm_cancel_unavailable'), findsNothing);
    });
  });

  group('6. буюртма ҳолати', () {
    testWidgets('5 босқич: ready → 3 таси ёниқ', (t) async {
      await t.pumpWidget(_app(const Scaffold(body: SmOrderProgressView(status: 'ready'))));
      expect(_k('sm_step_accepted_on'), findsOneWidget);
      expect(_k('sm_step_preparing_on'), findsOneWidget);
      expect(_k('sm_step_ready_on'), findsOneWidget);
      expect(_k('sm_step_courier_off'), findsOneWidget);
      expect(_k('sm_step_delivered_off'), findsOneWidget);
      await t.pumpWidget(_app(const Scaffold(body: SmOrderProgressView(status: '???'))));
      expect(_k('sm_order_progress'), findsNothing);
    });
  });

  group('бош саҳифа дарвозаси', () {
    Future<void> pump(WidgetTester t, {required bool module, required bool allowed}) async {
      await t.binding.setSurfaceSize(const Size(400, 1800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomeMarketsBlock(
              key: ValueKey('$module-$allowed'),
              onOpen: (_) {},
              isVisible: (id) => id == 'supermarket' ? module : true,
              loadSupermarketAccess: () async => allowed,
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
    }

    // Эга 2026-12-03 (12-01 «доимий кўринсин» бекор): «Ҳудудлар ва хизматлар»да модул ёпиқ — карточка КЎРИНМАЙДИ;
    // очиқ бўлса — блок ТЕПАСИДА (сервер рухсатидан қатъи назар).
    testWidgets('Супермаркет карточкаси: модул очиқ — блок ТЕПАСИДА; ёпиқ — кўринмайди', (t) async {
      for (final (module, allowed) in [(true, true), (true, false), (false, true), (false, false)]) {
        await pump(t, module: module, allowed: allowed);
        final sm = _k('home_lite_card_market_supermarket');
        if (!module) {
          expect(sm, findsNothing, reason: 'module=$module allowed=$allowed');
          continue;
        }
        expect(sm, findsOneWidget, reason: 'module=$module allowed=$allowed');
        expect(t.getTopLeft(sm).dy, lessThan(t.getTopLeft(_k('home_lite_card_market_electronics')).dy));
      }
    });

    test('visibleHomeMarkets: Супермаркет доим биринчи', () {
      expect(visibleHomeMarkets((_) => true).first.id, 'supermarket');
      expect(visibleHomeMarkets((_) => true, supermarketAllowed: true).first.id, 'supermarket');
      expect(File(kHomeMarketEntries.first.imagePath!).existsSync(), isTrue);
    });
  });

  group('Улгуржи / Аралаш', () {
    test('Улгуржида platform_products йўқ (kPlatformInWholesale=false); Аралаш белгиси', () {
      expect(kPlatformInWholesale, isFalse);
      final src = File('lib/features/wholesale/screens/wholesale_market_screen.dart').readAsStringSync();
      expect(src.contains('kPlatformInWholesale'), isTrue, reason: 'Улгуржи экрани байроқни ўқийди');
      const sm = PlatformProduct(id: 'a', name: 'A', price: 1, supermarketGroupId: 'onion');
      const plain = PlatformProduct(id: 'b', name: 'B', price: 1);
      expect(aralashPlatformBadgeKey(sm), 'sm_badge');
      expect(aralashPlatformBadgeKey(plain), 'wholesale_screen_title');
      expect(sm.isSupermarket, isTrue);
    });
  });

  group('катта шрифт 1.5 / 320 px — overflow йўқ', () {
    for (final screen in ['home', 'group', 'cart', 'checkout']) {
      testWidgets(screen, (t) async {
        await t.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final c = _controller(cart: SmCart.empty.add('o_red_cheap', 1500).add('m1', 1000));
        final w = switch (screen) {
          'home' => SupermarketHomeScreen(controller: c),
          'group' => SmGroupScreen(controller: c, group: smTaxonomyFixture.group('onion')!),
          'cart' => SmCartScreen(controller: c),
          _ => SmCheckoutScreen(initialPin: kSmTestPin, controller: c, balance: Stream.value(10)),
        };
        await t.pumpWidget(_app(w, textScale: 1.5));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        // Пастгача айлантириб — ҳамма қисм чизилсин.
        final list = find.byType(Scrollable).first;
        await t.drag(list, const Offset(0, -3000));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });

  test('lang: sm_* калитлари 3 тилда; лотинда янги ҳарфлар (o\' g\' sh ch йўқ)', () {
    Map<String, dynamic> read(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final cyr = read('uz_Cyrl'), lat = read('uz_Latn'), ru = read('ru');
    final used = <String>{};
    for (final f in Directory('lib/features/supermarket').listSync(recursive: true).whereType<File>()) {
      for (final m in RegExp(r"tr\(\s*'((?:sm|home_market_supermarket)_[a-z_]+)'").allMatches(f.readAsStringSync())) {
        used.add(m.group(1)!);
      }
    }
    used.addAll(['sm_badge', 'sm_title', 'home_market_supermarket_title', 'home_market_supermarket_slogan']);
    used.addAll(['kg', 'l', 'piece', 'pack', 'bunch'].map((u) => 'sm_unit_$u'));
    used.addAll(kSmOrderStepKeys.values);
    used.addAll(kSmErrorKeys.values);
    used.addAll(['sm_err_network', 'sm_err_generic', 'sm_err_load', 'sm_day_today', 'sm_day_tomorrow']);
    used.removeWhere((k) => k == 'sm_unit_' || k == 'sm_day_' || k.endsWith('_'));
    final keys = {...cyr.keys.where((k) => k.startsWith('sm_')), ...used};
    for (final k in keys) {
      for (final m in [cyr, lat, ru]) {
        expect((m[k] as String?)?.isNotEmpty, isTrue, reason: k);
      }
      final v = lat[k] as String;
      expect(RegExp("[oOgG]['ʻ‘’]").hasMatch(v), isFalse, reason: '$k: $v');
      expect(RegExp(r'sh|ch|Sh|Ch').hasMatch(v), isFalse, reason: '$k: $v');
      expect(RegExp('[Ѐ-ӿ]').hasMatch(v), isFalse, reason: '$k: $v');
    }
    expect(cyr['sm_search_hint'], 'Қайси маҳсулот керак?');
    expect(cyr['sm_out_of_stock'], 'Ҳозир мавжуд эмас');
    expect(cyr['home_market_supermarket_title'], 'AVA Супермаркет');
  });
}
