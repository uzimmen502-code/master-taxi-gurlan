// «AVA ёрдамчиси» → Супермаркет (эга 2026-12-23 «Қил»; озиқ-овқат ҳам — FOOD City эмас): СОТИБ ОЛИШда маҳсулот сўзи СМ гуруҳига ҳам
// боғланади (номлар 3 тилда + synonyms, луғатнинг ўша нормаллаштириши, қўшимча ва хато ёзув қоидалари). Бозорда ҳам,
// СМда ҳам — битта савол; фақат СМда — дарҳол гуруҳ (бозор кўриниши); сотиш — ўзгармайди; таксономия юкланмаган —
// аввалгидек.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_navigator.dart';
import 'package:ava_gurlan/features/assistant/robot/ava_helper_screen.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_dictionary.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_resolver.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_department_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_food_city_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show kSmHomeRouteName;
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../restaurants/restaurants_l10n_harness.dart';
import '../../supermarket/sm_fixture.dart';

Map<String, String> _n(String cyr, String lat, String ru) => {'uz_Cyrl': cyr, 'uz_Latn': lat, 'ru': ru};

final _tx = SmTaxonomy.fromMap({
  'version': 1,
  'categories': [
    {
      'id': 'vegetables',
      'order': 1,
      'names': _n('Сабзавотлар', 'Sabzavotlar', 'Овощи'),
      'groups': [
        {'id': 'potato', 'order': 1, 'names': _n('Картошка', 'Kartoşka', 'Картофель'), 'unit': 'kg', 'synonyms': ['kartofel']},
      ],
    },
    {
      'id': 'paper',
      'order': 2,
      'names': _n('Қоғоз маҳсулотлари', 'Qoğoz mahsulotlari', 'Бумажные изделия'),
      'groups': [
        {'id': 'toilet_paper', 'order': 1, 'names': _n('Туалет қоғози', 'Tualet qoğozi', 'Туалетная бумага'), 'unit': 'pack'},
        {'id': 'detergent', 'order': 2, 'names': _n('Ювиш воситаси', 'Yuviş vositasi', 'Моющее средство'), 'unit': 'piece'},
      ],
    },
  ],
  'departments': [
    {'id': 'food', 'order': 0, 'categoryIds': ['vegetables']},
    {'id': 'hygiene_kids', 'order': 1, 'categoryIds': ['paper']},
  ],
});

late RobotDictionary _dict;
late RobotResolver _r;

void main() {
  setUpAll(() {
    _dict = RobotDictionary.parse(jsonDecode(File(kRobotDictionaryAsset).readAsStringSync()) as Map<String, dynamic>);
    _r = RobotResolver(_dict, sm: RobotSmIndex.fromTaxonomy(_tx));
  });

  test('«картошка оламан» → битта савол: Деҳқон бозори ёки Супермаркет (озиқ-овқат ҳам — FOOD City эмас)', () {
    final a = _r.resolve('картошка оламан') as RobotAsk;
    expect(a.questionKey, 'robot_q_market_or_sm');
    expect(a.params, {'word': 'Картошка'});
    expect(a.paramKeys, {'market': 'home_module_farm_market'});
    expect(a.choices.map((c) => c.labelKey), ['home_module_farm_market', 'robot_place_supermarket']);
    final market = a.choices.first.open!.target;
    expect(market.id, 'market.search');
    expect(market.param('marketId'), 'farm');
    expect(market.param('query'), 'картошка');
    final sm = a.choices.last.open!.target;
    expect(sm.id, 'sm.group');
    expect(sm.param('groupId'), 'potato');
  });

  test('лотин / рус / хато ёзув: «kartoshka olaman», «куплю картофель», «картошкани оламан», «картшка оламан»', () {
    for (final t in ['kartoshka olaman', 'Kartoşka olaman', 'куплю картофель', 'картошкани оламан', 'картшка оламан']) {
      final a = _r.resolve(t);
      expect(a, isA<RobotAsk>(), reason: t);
      expect((a as RobotAsk).questionKey, 'robot_q_market_or_sm', reason: t);
      expect(a.choices.last.open!.target.param('groupId'), 'potato', reason: t);
    }
  });

  test('фақат СМда: «туалет қоғози оламан» → гуруҳ дарҳол (савол йўқ), Супермаркет', () {
    final o = _r.resolve('туалет қоғози оламан') as RobotOpen;
    expect(o.target.id, 'sm.group');
    expect(o.target.param('groupId'), 'toilet_paper');
    expect(o.placeKey, 'robot_place_supermarket');
    final ru = _r.resolve('куплю туалетную бумагу');
    expect(ru, isA<RobotOpen>(), reason: 'рус келишиги');
    expect((ru as RobotOpen).target.param('groupId'), 'toilet_paper');
    expect((_r.resolve('ювиш воситаси керак') as RobotOpen).target.param('groupId'), 'detergent');
  });

  test('ниятсиз «туалет қоғози» — сотаман/оламан саволи; «Сотиб оламан» — гуруҳ дарҳол', () {
    final a = _r.resolve('туалет қоғози') as RobotAsk;
    expect(a.questionKey, 'robot_q_sell_buy');
    expect(a.choices.last.open!.target.id, 'sm.group');
  });

  test('ниятсиз «картошка» → сотаман/оламан; [Сотиб оламан] — кейинги қадам «қаердан?» (тахмин эмас)', () {
    final a = _r.resolve('картошка') as RobotAsk;
    expect(a.questionKey, 'robot_q_sell_buy');
    final buy = a.choices.last;
    expect(buy.open, isNull);
    expect(buy.retext, 'картошка');
    expect(buy.intent, RobotIntent.need);
    expect((_r.resolve(buy.retext!, mode: RobotMode.buy) as RobotAsk).questionKey, 'robot_q_market_or_sm');
  });


  test('Супермаркет аввал танланган ёки матнда айтилган («FOOD City …» ҳам) — қайта сўралмайди, Супермаркетга', () {
    final p = _r.resolve('картошка оламан', preferSm: true) as RobotOpen;
    expect(p.target.id, 'sm.group');
    expect(p.placeKey, 'robot_place_supermarket');
    final f = _r.resolve('FOOD Cityдан картошка') as RobotOpen;
    expect(f.target.param('groupId'), 'potato');
    expect(f.placeKey, 'robot_place_supermarket', reason: 'FOOD City деб ёзилса ҳам — Супермаркет');
    expect((_r.resolve('супермаркетдан туалет қоғози') as RobotOpen).target.param('groupId'), 'toilet_paper');
  });

  test('СОТИШ ўзгармайди: бозор шакли, СМ эмас', () {
    final o = _r.resolve('картошка сотаман') as RobotOpen;
    expect(o.target.id, 'market.add');
    expect(o.target.param('marketId'), 'farm');
    final t = _r.resolve('туалет қоғози сотаман') as RobotOpen;
    expect(t.target.id, 'market.add', reason: 'СМга сотиш — ҳамкор йўли, робот у ерга йўлламайди');
  });

  test('таксономия юкланмаган — аввалгидек (бозор фильтр билан, СМ саволи йўқ)', () {
    final plain = RobotResolver(_dict);
    final o = plain.resolve('картошка оламан') as RobotOpen;
    expect(o.target.id, 'market.search');
    expect(plain.resolve('туалет қоғози оламан'), isNot(isA<RobotOpen>()));
    expect(robotSmIndexPeek(), isNull, reason: 'кеш бўш — тармоққа чиқилмайди');
  });

  test('савол матни 3 тилда; харид матнларида «FOOD City» йўқ', () {
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = loadLang(l);
      expect(m['robot_q_market_or_sm'], contains('{word}'), reason: l);
      expect(m['robot_q_market_or_sm'], contains('{market}'), reason: l);
      expect(m['robot_q_market_or_food'], isNull, reason: '$l: эски FOOD City саволи олиб ташланди');
      for (final k in ['robot_q_market_or_sm', 'robot_q_sell_buy', 'robot_opt_buy', 'robot_toast_search']) {
        expect(m[k], isNot(contains('FOOD City')), reason: '$l $k');
      }
    }
  });

  testWidgets('тўлиқ экран: «Картошкани Деҳқон бозоридан … Супермаркетдан?»; [Супермаркет] → sm.group; кейин савол йўқ',
      (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 720 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final opened = <AvaTarget>[];
    await tester.pumpWidget(l10nApp(
      delegate: JsonL10nDelegate('uz_Cyrl'),
      home: AvaHelperScreen(
        initialText: 'картошка оламан',
        resolver: _r,
        open: (_, t) async {
          opened.add(t);
          return true;
        },
        reportUnknown: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Картошкани Деҳқон бозоридан оласизми ёки уйгача етказиб берадиган Супермаркетдан?'), findsOneWidget);
    expect(find.textContaining('FOOD City'), findsNothing);
    await tester.tap(find.text('Супермаркет'));
    await tester.pumpAndSettle();
    expect(opened.single.id, 'sm.group');
    expect(opened.single.param('groupId'), 'potato');
    await tester.enterText(find.byKey(const ValueKey('robot_screen_input')), 'картошка оламан');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(opened.last.id, 'sm.group', reason: 'Супермаркет танланган — қайта сўралмайди');
  });

  group('нишон sm.group → Супермаркет ичида гуруҳ «Бозор»да; орқага — Супермаркет йўналиши', () {
    test('навигатор нишони — шартномадан ташқарида, groupId мажбурий', () {
      expect(kRobotNavSpecs['sm.group']!.module, 'supermarket');
      expect(kAvaTargetIds.contains('sm.group'), isFalse);
      expect(AvaNavigator().canHandle(const AvaTarget('sm.group')), isFalse);
      expect(AvaNavigator().canHandle(const AvaTarget('sm.group', {'groupId': 'potato'})), isTrue);
    });

    testWidgets('навигатор: Супермаркет илдиз маршрути (FOOD City қобиғи эмас), гуруҳ «Бозор»да', (t) async {
      ServiceConfigHolder.setForTest(
        defaults: ServiceModuleConfig({for (final id in kKnownModuleIds) id: ModuleStatus.enabled}),
        enforce: true,
      );
      addTearDown(ServiceConfigHolder.resetForTest);
      final pushed = <Route<dynamic>>[];
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(
        navigatorObservers: [_Rec(pushed)],
        home: Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.shrink();
        })),
      ));
      pushed.clear();
      final nav = AvaNavigator(deps: AvaNavDeps(readPhone: () async => '', rootNavigator: () => null));
      expect(await nav.open(ctx, const AvaTarget('sm.group', {'groupId': 'potato'})), isTrue);
      final route = pushed.single as MaterialPageRoute;
      expect(route.settings.name, kSmHomeRouteName);
      final home = route.builder(ctx) as SupermarketHomeScreen;
      expect(home.initialGroupId, 'potato');
      expect(home.initialGroupBazaar, isTrue);
    });

    testWidgets('стек: Супермаркет → йўналиш бозори → гуруҳ (bazaar); орқага — йўналиш, кейин Супермаркет', (t) async {
      t.view.physicalSize = const Size(412 * 2, 915 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final c = SupermarketController(api: FakeSupermarketApi());
      c.setCatalogForTest(smTaxonomyFixture, smOffersFixture(), access: smAccessFixture);
      late NavigatorState nav;
      await t.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          nav = Navigator.of(context);
          return const Scaffold(body: Text('robot'));
        }),
      ));
      unawaited(openSupermarketWith(nav, controller: c, initialGroupId: 'potato', initialGroupBazaar: true));
      await t.pumpAndSettle();
      final s = t.widget<SmGroupScreen>(find.byType(SmGroupScreen));
      expect([s.bazaar, s.group.id], [true, 'potato']);
      expect(find.byType(SmFoodCityScreen), findsNothing, reason: 'FOOD City қобиғи йўқ');
      nav.pop();
      await t.pumpAndSettle();
      final d = t.widget<SmDepartmentScreen>(find.byType(SmDepartmentScreen));
      expect([d.bazaar, d.department.id], [true, 'food'], reason: 'орқага — Супермаркет йўналишининг бозори');
      nav.pop();
      await t.pumpAndSettle();
      expect(find.byType(SupermarketHomeScreen), findsOneWidget);
      nav.pop();
      await t.pumpAndSettle();
      expect(find.text('robot'), findsOneWidget);
    });
  });
}

class _Rec extends NavigatorObserver {
  _Rec(this.pushed);
  final List<Route<dynamic>> pushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushed.add(route);
}
