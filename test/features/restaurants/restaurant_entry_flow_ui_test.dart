import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/restaurants/data/restaurants_repository.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurant_models.dart';
import 'package:ava_gurlan/features/restaurants/merchant/restaurant_entry_flow.dart';
import 'package:ava_gurlan/features/restaurants/merchant/restaurant_register_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Бир фойдаланувчи БИР НЕЧТА кафе-ресторан очади (эга, 2026-10-17; сервер
/// чегара қўймайди, D-REST-15). Аввал битта кафеда варақсиз панелга тушарди ва
/// иккинчисини очиш йўли йўқ эди.
class _FakeRepo implements RestaurantsRepository {
  _FakeRepo(this.mine);

  final List<Restaurant> mine;

  @override
  Stream<List<Restaurant>> watchMine(String ownerUid) => Stream.value(mine);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const _cafe1 = Restaurant(id: 'c1', name: 'Gurlan osh', legalType: 'yatt', ownerUid: 'u1', status: 'approved');
const _cafe2 = Restaurant(id: 'c2', name: 'Plov markazi', legalType: 'llc', ownerUid: 'u1', status: 'applied');
const _home1 = Restaurant(id: 'h1', name: 'Oshxona', legalType: 'individual', ownerUid: 'u1', status: 'approved');

Future<void> _open(WidgetTester t, _FakeRepo repo, {required bool homeCook}) async {
  SharedPreferences.setMockInitialValues({});
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Builder(
      builder: (context) => Scaffold(
        body: ElevatedButton(
          onPressed: () => openRestaurantBusiness(
            context,
            ownerUid: 'u1',
            homeCook: homeCook,
            repository: repo,
          ),
          child: const Text('go'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('go'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('кафеси йўқ — тўғридан-тўғри рўйхатдан ўтиш', (t) async {
    await _open(t, _FakeRepo(const []), homeCook: false);
    expect(find.byType(RestaurantRegisterScreen), findsOneWidget);
  });

  testWidgets('БИТТА кафе бор — варақ очилади (панелга тўғридан-тўғри эмас) ва «яна очиш» бор', (t) async {
    await _open(t, _FakeRepo(const [_cafe1]), homeCook: false);
    expect(find.text('restaurants_m_choose_cafe'), findsOneWidget);
    expect(find.text('Gurlan osh'), findsOneWidget);
    expect(find.text('restaurants_m_status_approved'), findsOneWidget);
    expect(find.text('restaurants_m_open_cafe'), findsOneWidget);
    expect(find.byType(RestaurantRegisterScreen), findsNothing);
  });

  testWidgets('«яна очиш» босилса — иккинчи кафени рўйхатдан ўтказиш экрани (кафе: homeCook=false)', (t) async {
    await _open(t, _FakeRepo(const [_cafe1]), homeCook: false);
    await t.tap(find.text('restaurants_m_open_cafe'));
    await t.pumpAndSettle();
    final screen = t.widget<RestaurantRegisterScreen>(find.byType(RestaurantRegisterScreen));
    expect(screen.homeCook, isFalse);
  });

  testWidgets('бир нечта кафе — ҳаммаси ўз ҳолати билан, яна очиш ҳам бор', (t) async {
    await _open(t, _FakeRepo(const [_cafe1, _cafe2]), homeCook: false);
    expect(find.text('Gurlan osh'), findsOneWidget);
    expect(find.text('Plov markazi'), findsOneWidget);
    expect(find.text('restaurants_m_status_approved'), findsOneWidget);
    expect(find.text('restaurants_m_status_applied'), findsOneWidget);
    expect(find.text('restaurants_m_open_cafe'), findsOneWidget);
  });

  testWidgets('кафе банди уй ошпазини КЎРСАТМАЙДИ — фақат уй ошпази бўлса янги кафе экрани', (t) async {
    await _open(t, _FakeRepo(const [_home1]), homeCook: false);
    expect(find.byType(RestaurantRegisterScreen), findsOneWidget);
    expect(find.text('Oshxona'), findsNothing);
  });

  testWidgets('уй ошпази: битта бор — варақ ва «уй ошпази бўлиш» (яна очиш), homeCook=true', (t) async {
    await _open(t, _FakeRepo(const [_home1, _cafe1]), homeCook: true);
    expect(find.text('Oshxona'), findsOneWidget);
    expect(find.text('Gurlan osh'), findsNothing);
    await t.tap(find.text('home_create_home_cook'));
    await t.pumpAndSettle();
    final screen = t.widget<RestaurantRegisterScreen>(find.byType(RestaurantRegisterScreen));
    expect(screen.homeCook, isTrue);
  });

  group('батч 153: кафе-ресторанлар экранидаги қизил «+» (openRestaurantPlus)', () {
    late List<String> log;
    Future<void> plus(WidgetTester t, _FakeRepo repo, {String? uid = '998901234567'}) async {
      log = [];
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => openRestaurantPlus(
                context,
                ownerUid: uid,
                onNeedPhone: () => log.add('need_phone'),
                repository: repo,
                openBusiness: (_, {required bool homeCook}) async => log.add('business:$homeCook'),
                openMenu: (_, r) async => log.add('menu:${r.id}'),
              ),
              child: const Text('plus'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('plus'));
      await t.pumpAndSettle();
    }

    testWidgets('меҳмон (телефон йўқ) — телефон сўрови, Firestore ўқилмайди', (t) async {
      await plus(t, _FakeRepo(const [_cafe1]), uid: null);
      expect(log, ['need_phone']);
      await plus(t, _FakeRepo(const [_cafe1]), uid: '');
      expect(log, ['need_phone']);
    });

    testWidgets('бизнеси йўқ — танлов «Кафе-ресторан очиш» / «Уй ошпази бўлиш» → мавжуд оқим', (t) async {
      await plus(t, _FakeRepo(const []));
      expect(find.byKey(const ValueKey('rest-plus-cafe')), findsOneWidget);
      expect(find.byKey(const ValueKey('rest-plus-home-cook')), findsOneWidget);
      expect(find.text('restaurants_m_open_cafe'), findsOneWidget);
      expect(find.text('home_create_home_cook'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('rest-plus-home-cook')));
      await t.pumpAndSettle();
      expect(log, ['business:true']);
      await plus(t, _FakeRepo(const []));
      await t.tap(find.byKey(const ValueKey('rest-plus-cafe')));
      await t.pumpAndSettle();
      expect(log, ['business:false']);
    });

    testWidgets('бизнеси йўқ, танлов ёпилди — ҳеч нарса очилмайди', (t) async {
      await plus(t, _FakeRepo(const []));
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(log, isEmpty);
    });

    testWidgets('битта бизнес (кафе ёки уй ошпази) — тўғридан-тўғри таом қўшиш (Меню)', (t) async {
      await plus(t, _FakeRepo(const [_home1]));
      expect(log, ['menu:h1']);
    });

    testWidgets('бир нечта — танлов, кейин танланганининг Менюси', (t) async {
      await plus(t, _FakeRepo(const [_cafe1, _home1]));
      expect(log, isEmpty);
      await t.tap(find.byKey(const ValueKey('rest-plus-pick-h1')));
      await t.pumpAndSettle();
      expect(log, ['menu:h1']);
    });
  });

  testWidgets('уй ошпази варағи «ресторан» эмас: ўз сарлавҳаси ва ошхона белгиси', (t) async {
    await _open(t, _FakeRepo(const [_home1]), homeCook: true);
    expect(find.text('restaurants_m_choose_home_cook'), findsOneWidget);
    expect(find.text('restaurants_m_choose_cafe'), findsNothing);
    expect(find.byIcon(Icons.soup_kitchen_rounded), findsOneWidget);
    expect(find.byIcon(Icons.restaurant_rounded), findsNothing);
  });
}
