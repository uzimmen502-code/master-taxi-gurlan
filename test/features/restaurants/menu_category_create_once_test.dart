// ignore_for_file: subtype_of_sealed_class

// Категория иккинчи марта яратилмасин (эга 2026-12-15 «розиман»): ID сақлашда эмас, экранда номга боғлаб бир марта
// ясалади ([NewCategoryIds]); репозиторий шу ID билан `set` + таймаут, қайта уринишда серверда бор бўлса иккинчи
// ёзув ЮБОРИЛМАЙДИ (таомдаги [IdempotentCreator] намунаси). Барча яратиш жойлари: «Меню» табидаги «＋ Категория»
// ва «Тайёр бўлимлар», таом формасидаги «Ўз категориям» ва тизим таклифи (таом сақланаётганда).
//   flutter test test/features/restaurants/menu_category_create_once_test.dart
import 'dart:async';

import 'package:ava_gurlan/core/utils/idempotent_create.dart';
import 'package:ava_gurlan/features/restaurants/data/restaurants_repository.dart';
import 'package:ava_gurlan/features/restaurants/domain/dish_facts.dart';
import 'package:ava_gurlan/features/restaurants/domain/menu_category_choice.dart';
import 'package:ava_gurlan/features/restaurants/domain/qty_tiers.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurant_models.dart';
import 'package:ava_gurlan/features/restaurants/merchant/menu_item_form_screen.dart';
import 'package:ava_gurlan/features/restaurants/merchant/merchant_menu_tab.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'restaurants_l10n_harness.dart';

final _l10n = JsonL10nDelegate();
String _tr(String key) => _l10n.tr(key);

// ── Қалбаки Firestore: фақат collection/doc/set/get(server) ──────────────

class _Server {
  final docs = <String, Map<String, dynamic>>{};
  final writes = <String>[];
  final reads = <String>[];
  final readSources = <Source?>[];
  var _auto = 0;

  /// `null` — ёзув дарҳол сақланади ва тасдиқланади; берилса — шу жавоб.
  Future<void> Function(String path, Map<String, dynamic> data)? onSet;
}

class _Snap extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Snap(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic>? _data;
  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data;
}

class _Doc extends Fake implements DocumentReference<Map<String, dynamic>> {
  _Doc(this.s, this.path);
  final _Server s;
  @override
  final String path;
  @override
  String get id => path.split('/').last;
  @override
  CollectionReference<Map<String, dynamic>> collection(String p) => _Col(s, '$path/$p');
  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) {
    s.writes.add(path);
    final h = s.onSet;
    if (h != null) return h(path, data);
    s.docs[path] = data;
    return Future.value();
  }

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    s.reads.add(path);
    s.readSources.add(options?.source);
    return _Snap(id, s.docs[path]);
  }
}

class _Col extends Fake implements CollectionReference<Map<String, dynamic>> {
  _Col(this.s, this.path);
  final _Server s;
  @override
  final String path;
  @override
  DocumentReference<Map<String, dynamic>> doc([String? id]) => _Doc(s, '$path/${id ?? 'auto${++s._auto}'}');
}

class _Db extends Fake implements FirebaseFirestore {
  _Db(this.s);
  final _Server s;
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _Col(s, path);
}

class _NoFns extends Fake implements FirebaseFunctions {}

// ── Экранлар учун қалбаки репозиторий: ҳар яратишдаги (ном, newId) ─────────

class _Repo implements RestaurantsRepository {
  /// upsertCategory чақирувлари (янги категория): (ном, newId).
  final calls = <(String, String?)>[];

  /// Шу тартиб рақамли чақирувлар (1 дан) таймаут билан йиқилади — тармоқ узилди.
  final failCalls = <int>{};
  final savedItems = <String>[];

  /// Муваффақиятли яратилган категориялар — «Меню» табининг оқимида кўринади (Firestore каби).
  final _cats = <MenuCategory>[];
  final _catsCtrl = StreamController<List<MenuCategory>>.broadcast();

  @override
  Stream<List<MenuCategory>> watchCategories(String restaurantId) async* {
    yield List.of(_cats);
    yield* _catsCtrl.stream;
  }

  @override
  Stream<List<MenuItem>> watchMenu(String restaurantId) => Stream.value(const <MenuItem>[]);

  @override
  Future<String> upsertCategory(String restaurantId, {String? id, String? newId, required String name, required int sort}) async {
    calls.add((name, newId));
    if (failCalls.contains(calls.length)) throw TimeoutException('write');
    final out = id ?? newId ?? 'auto';
    _cats.add(MenuCategory(id: out, name: name, sort: sort));
    _catsCtrl.add(List.of(_cats));
    return out;
  }

  @override
  Future<String> upsertMenuItem(
    String restaurantId, {
    String? id,
    String? newId,
    required String name,
    required int price,
    String description = '',
    String photoUrl = '',
    String categoryId = '',
    int sort = 0,
    bool available = true,
    DateTime? stopUntil,
    DishFacts? facts,
    List<QtyTier>? qtyTiers,
    bool? preorderable,
    int preorderLeadDays = 0,
  }) async {
    savedItems.add(categoryId);
    return id ?? newId ?? 'new1';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void _tall(WidgetTester t) {
  t.view.physicalSize = const Size(390 * 3, 2400 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Future<void> _openForm(WidgetTester t, _Repo repo) async {
  _tall(t);
  await t.pumpWidget(l10nApp(
    delegate: _l10n,
    home: Builder(
      builder: (ctx) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(
            builder: (_) => MenuItemFormScreen(restaurantId: 'r1', categories: const [], repository: repo),
          )),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

Future<void> _dialogName(WidgetTester t, String name) async {
  await t.enterText(find.byKey(const ValueKey('category-name-field')), name);
  await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, _tr('restaurants_m_save'))));
  await t.pumpAndSettle();
}

void _hideSnack(WidgetTester t) => t.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).hideCurrentSnackBar();

void main() {
  final idShape = matches(RegExp(r'^[A-Za-z0-9]{20}$'));

  group('NewCategoryIds', () {
    test('бир хил ном (катта-кичик ҳарф, кирилл/лотин) — ўша ID; бошқа ном — бошқа ID', () {
      var n = 0;
      final ids = NewCategoryIds(() => 'id${++n}');
      final a = ids.forName('Palov');
      expect(ids.forName('palov '), a);
      expect(ids.forName('Палов'), a, reason: 'findByName қоидаси — кирилл/лотин бир категория');
      expect(ids.forName('Shashlik'), isNot(a));
      expect(n, 2, reason: 'ID фақат янги ном учун ясалади');
    });

    test('create: хато/таймаутда ID сақланади (қайта уриниш — ўша ID); муваффақиятдан кейин шу ном — янги ID', () async {
      var n = 0;
      final ids = NewCategoryIds(() => 'id${++n}');
      await expectLater(
        ids.create('Palov', (_) async => throw TimeoutException('write')),
        throwsA(isA<TimeoutException>()),
      );
      expect(await ids.create('palov', (id) async => id), 'id1', reason: 'қайта уриниш — ўша ID');
      // Аввалгиси яратилди (кейин, масалан, қайта номланди) — шу номдаги ЯНГИ категория эскисининг ID'сига
      // боғланмасин (у «аллақачон бор» деб ёзувсиз қайтарилар эди).
      expect(await ids.create('Palov', (id) async => id), 'id2');
      expect(n, 2);
    });
  });

  group('RestaurantsRepository.upsertCategory (newId)', () {
    const path = 'restaurants/r1/menu_categories/cat42';

    testWidgets('таймаут → қайта уриниш: ўша ID; категория серверда бор — иккинчи ёзув ЮБОРИЛМАЙДИ', (t) async {
      final s = _Server();
      final repo = RestaurantsRepository(firestore: _Db(s), functions: _NoFns());
      // 1-уриниш: ёзув серверга етиб борди, лекин жавоб келмади (тармоқ узилди).
      s.onSet = (p, data) {
        s.docs[p] = data;
        return Completer<void>().future;
      };
      final first = expectLater(
        repo.upsertCategory('r1', newId: 'cat42', name: 'Palov', sort: 0),
        throwsA(isA<TimeoutException>()),
      );
      await t.pump(kCreateWriteTimeout + const Duration(seconds: 1));
      await first;

      s.onSet = null;
      final id = await repo.upsertCategory('r1', newId: 'cat42', name: 'Palov', sort: 0);
      expect(id, 'cat42');
      expect(s.writes, [path], reason: 'битта ёзув — такрорий категория йўқ');
      expect(s.reads, [path], reason: 'қайта уринишда ўша ID серверда текширилди');
      expect(s.readSources, [Source.server], reason: 'кешдаги навбатдаги ёзув «сақланди» деб кўринмасин');
      expect(s.docs.keys, [path]);
    });

    testWidgets('1-уриниш етиб бормаган (хато) → ўша ID билан қайта ёзилади; ҳужжат битта', (t) async {
      final s = _Server();
      final repo = RestaurantsRepository(firestore: _Db(s), functions: _NoFns());
      s.onSet = (p, data) => Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
      await expectLater(
        repo.upsertCategory('r1', newId: 'cat42', name: 'Palov', sort: 0),
        throwsA(isA<FirebaseException>()),
      );
      s.onSet = null;
      expect(await repo.upsertCategory('r1', newId: 'cat42', name: 'Palov', sort: 0), 'cat42');
      expect(s.writes, [path, path]);
      expect(s.docs.keys, [path]);
      // Live rules (`restaurantMenuCategoryOk`): фақат name/sort/createdAt/updatedAt.
      expect(s.docs[path]!.keys.toSet(), {'name', 'sort', 'createdAt', 'updatedAt'});
    });

    testWidgets('биринчи уриниш — ортиқча ўқишсиз битта ёзув', (t) async {
      final s = _Server();
      final repo = RestaurantsRepository(firestore: _Db(s), functions: _NoFns());
      expect(await repo.upsertCategory('r1', newId: 'cat42', name: 'Palov', sort: 0), 'cat42');
      expect(s.writes, [path]);
      expect(s.reads, isEmpty);
    });

    testWidgets('қайта номлаш (id) — аввалгидек тўғридан-тўғри ёзув, текширувсиз, createdAt тегилмайди', (t) async {
      final s = _Server();
      final repo = RestaurantsRepository(firestore: _Db(s), functions: _NoFns());
      expect(await repo.upsertCategory('r1', id: 'c1', name: 'Osh', sort: 3), 'c1');
      expect(s.writes, ['restaurants/r1/menu_categories/c1']);
      expect(s.reads, isEmpty);
      expect(s.docs['restaurants/r1/menu_categories/c1']!.containsKey('createdAt'), isFalse);
    });
  });

  group('таом формаси', () {
    testWidgets('«Ўз категориям»: 1-уриниш таймаут → қайта уринишда ўша ном — ЎША ID', (t) async {
      final repo = _Repo()..failCalls.add(1);
      await _openForm(t, repo);
      for (var i = 0; i < 2; i++) {
        await t.ensureVisible(find.byKey(const ValueKey('category-create-own')));
        await t.tap(find.byKey(const ValueKey('category-create-own')));
        await t.pumpAndSettle();
        await _dialogName(t, 'Palov');
        if (i == 0) {
          expect(find.text(_tr('err_timeout')), findsOneWidget, reason: 'таймаут — тушунарли матн');
          _hideSnack(t);
          await t.pumpAndSettle();
        }
      }
      expect(repo.calls, hasLength(2));
      final id = repo.calls.first.$2;
      expect(id, idShape);
      expect(repo.calls.last.$2, id, reason: 'қайта уриниш иккинчи категория яратмайди');
      expect(t.widget<ChoiceChip>(find.byKey(ValueKey('category-$id'))).selected, isTrue);
    });

    testWidgets('тизим таклифи: таом сақлашда бўлим яратиш таймаут → қайта «Сақлаш» — ЎША ID, таом шунга боғланади', (t) async {
      final repo = _Repo()..failCalls.add(1);
      await _openForm(t, repo);
      await t.enterText(find.widgetWithText(TextField, _tr('restaurants_m_item_name')), 'Osh');
      await t.enterText(find.widgetWithText(TextField, _tr('restaurants_m_item_price')), '35000');
      await t.tap(find.byKey(const ValueKey('category-suggest-first')));
      await t.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, _tr('restaurants_m_save'));
      for (var i = 0; i < 2; i++) {
        await t.dragUntilVisible(save, find.byType(ListView).first, const Offset(0, -400));
        await t.pumpAndSettle();
        await t.tap(save);
        await t.pumpAndSettle();
        if (i == 0) {
          expect(repo.savedItems, isEmpty, reason: 'бўлим яратилмади — таом ҳам ёзилмади');
          expect(find.text(_tr('err_timeout')), findsOneWidget);
          _hideSnack(t);
          await t.pumpAndSettle();
        }
      }
      expect(repo.calls, hasLength(2));
      expect(repo.calls.first.$2, idShape);
      expect(repo.calls.last.$2, repo.calls.first.$2);
      expect(repo.savedItems, [repo.calls.first.$2]);
    });
  });

  group('«Меню» таби', () {
    const rest = Restaurant(id: 'r1', name: 'Oshxona', legalType: 'individual', ownerUid: 'u1', status: 'approved');

    Future<void> open(WidgetTester t, _Repo repo) async {
      _tall(t);
      await t.pumpWidget(l10nApp(delegate: _l10n, home: Scaffold(body: MerchantMenuTab(restaurant: rest, repository: repo))));
      await t.pumpAndSettle();
    }

    testWidgets('«＋ Категория»: таймаутдан кейин ўша ном — ЎША ID', (t) async {
      final repo = _Repo()..failCalls.add(1);
      await open(t, repo);
      for (var i = 0; i < 2; i++) {
        await t.tap(find.widgetWithText(ActionChip, _tr('restaurants_m_add_category')));
        await t.pumpAndSettle();
        await _dialogName(t, 'Palov');
        if (i == 0) {
          expect(find.text(_tr('err_timeout')), findsOneWidget);
          _hideSnack(t);
          await t.pumpAndSettle();
        }
      }
      expect(repo.calls, hasLength(2));
      expect(repo.calls.first.$2, idShape);
      expect(repo.calls.last.$2, repo.calls.first.$2);
    });

    testWidgets("«Тайёр бўлимлар»: 1-си таймаут → қайта босилса ўша бўлим ЎША ID, қолганлари ўз ID'си билан", (t) async {
      final repo = _Repo()..failCalls.add(1);
      await open(t, repo);
      await t.tap(find.byKey(const ValueKey('category-starter')));
      await t.pumpAndSettle();
      expect(find.text(_tr('err_timeout')), findsOneWidget);
      _hideSnack(t);
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(1), reason: '1-сида тўхтади');
      final firstTry = repo.calls.first;
      // Ҳеч бир бўлим яратилмади — тугма ҳали кўринади.
      await t.tap(find.byKey(const ValueKey('category-starter')));
      await t.pumpAndSettle();
      final retry = repo.calls.sublist(1);
      expect(retry.length, greaterThanOrEqualTo(2));
      expect(retry[0], firstTry, reason: 'ўша ном — ўша ID');
      final ids = retry.map((c) => c.$2).toList();
      expect(ids.toSet(), hasLength(ids.length), reason: "ҳар бўлимнинг ўз ID'си");
      for (final id in ids) {
        expect(id, idShape);
      }
    });

    testWidgets('«Тайёр бўлимлар»: 2-си таймаут → у «＋ Категория» орқали қайта яратилса — ЎША ID; 1-си қайта ёзилмайди',
        (t) async {
      final repo = _Repo()..failCalls.add(2);
      await open(t, repo);
      await t.tap(find.byKey(const ValueKey('category-starter')));
      await t.pumpAndSettle();
      expect(find.text(_tr('err_timeout')), findsOneWidget);
      _hideSnack(t);
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(2), reason: '2-сида тўхтади');
      final (failedName, failedId) = repo.calls[1];
      // 1-си яратилди — бошланғич тугма йўқолди, эга қолганини ўзи қўшади.
      expect(find.byKey(const ValueKey('category-starter')), findsNothing);
      // Категория чиплари қаторида «＋ Категория» энди ўнгда — қаторни суриб топамиз.
      final add = find.widgetWithText(ActionChip, _tr('restaurants_m_add_category'));
      await t.scrollUntilVisible(
        add,
        100,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right),
      );
      await t.ensureVisible(add);
      await t.pumpAndSettle();
      await t.tap(add);
      await t.pumpAndSettle();
      await _dialogName(t, failedName);
      expect(repo.calls, hasLength(3));
      expect(repo.calls.last, (failedName, failedId), reason: 'таймаутдаги ўша ҳужжат — иккинчи категория йўқ');
      expect(repo.calls.where((c) => c.$1 == repo.calls.first.$1), hasLength(1), reason: '1-си қайта ёзилмади');
    });
  });
}
