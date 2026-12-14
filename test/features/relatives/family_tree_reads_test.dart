// Насаб дарахти ўқишлари (эга 2026-12-15, 3-тўлқин «тузат»):
//  1) redirect'лар id бўйича алоҳида `get()` эмас — `whereIn(documentId)` 30 талик бўлаклар (O(id/30));
//  2) users ҳужжатининг бошқа майдонлари ўзгарганда компонент қайта очилмайди, redirect қайта ўқилмайди;
//  3) id'лар ўзгармаса (исм таҳрири) redirect кэшдан; merge'да (компонент тугуни ўчади) — қайта ўқилади;
//  4) қариндош формаси тармоқни кутмасдан очилади, номзодлар форма ичида юкланади.
import 'dart:async';
import 'dart:io';

import 'package:ava_gurlan/features/relatives/screens/relative_form_screen.dart';
import 'package:ava_gurlan/features/relatives/services/family_tree_bundle.dart';
import 'package:ava_gurlan/features/relatives/services/tree_redirect_resolver.dart';
import 'package:ava_gurlan/models/relative_person.dart';
import 'package:ava_gurlan/models/tree_person.dart';
import 'package:ava_gurlan/repositories/relatives_repository.dart';
import 'package:ava_gurlan/repositories/tree_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Meta = ({String componentId, String personId});

Future<void> _flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeTree implements TreeRepository {
  final meta = StreamController<_Meta>.broadcast();
  final comps = <String, StreamController<List<TreePerson>>>{};
  final componentListens = <String>[];

  /// «Сервер»даги tree_redirects.
  final redirectsDb = <String, String>{};

  /// Бўлак сўровлари сони (= Firestore ўқиш, бўш натижа ҳам 1).
  int queries = 0;

  /// Эски йўл (ҳар id га `get()`) қанча ўқиш қилган бўларди.
  int perIdGetsEquivalent = 0;
  Object? failNext;

  @override
  Stream<_Meta> watchMyTreeMeta(String uid) => meta.stream;

  @override
  Stream<List<TreePerson>> watchComponent(String componentId) {
    componentListens.add(componentId);
    if (componentId.isEmpty) return Stream.value(const <TreePerson>[]);
    return comps
        .putIfAbsent(componentId, StreamController<List<TreePerson>>.broadcast)
        .stream;
  }

  @override
  Future<Map<String, String>> fetchRedirectsForIds(Iterable<String> ids) {
    final err = failNext;
    if (err != null) {
      failNext = null;
      return Future.error(err);
    }
    return TreeRepository.resolveRedirectsChunked(ids, (chunk) async {
      queries++;
      perIdGetsEquivalent += chunk.length;
      return {
        for (final id in chunk)
          if (redirectsDb[id] != null) id: redirectsDb[id]!,
      };
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRel implements RelativesRepository {
  final people = StreamController<List<RelativePerson>>.broadcast();

  @override
  Stream<List<RelativePerson>> watchPeople(String userId) => people.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 50 кишилик оила: p0 — «Мен», қолганлари ота/она/турмуш ўртоғи билан боғланган.
/// Эски формат: шахсий ёзувларда firstName/lastName/createdAt йўқ, тугунларда claimedBy/ownerUid йўқ.
List<RelativePerson> _personal(int n, {Map<String, String> rename = const {}}) => [
      for (var i = 0; i < n; i++)
        RelativePerson(
          id: 'p$i',
          fullName: rename['p$i'] ?? 'Киши $i',
          fatherId: i == 0 ? null : 'p${(i - 1) ~/ 2}',
          spouseId: i.isOdd && i + 1 < n ? 'p${i + 1}' : null,
          isSelf: i == 0,
        ),
    ];

List<TreePerson> _component(int n, String cid) => [
      for (var i = 0; i < n; i++)
        TreePerson(
          id: 'p$i',
          fullName: 'Киши $i',
          fatherId: i == 0 ? null : 'p${(i - 1) ~/ 2}',
          spouseId: i.isOdd && i + 1 < n ? 'p${i + 1}' : null,
          componentId: cid,
        ),
    ];

void main() {
  group('resolveRedirectsChunked — whereIn бўлаклари', () {
    Future<Map<String, String>> run(
      Iterable<String> ids,
      Map<String, String> db,
      List<List<String>> calls,
    ) =>
        TreeRepository.resolveRedirectsChunked(ids, (chunk) async {
          calls.add(chunk);
          return {
            for (final id in chunk)
              if (db[id] != null) id: db[id]!,
          };
        });

    test('60 id, redirect йўқ — 2 сўров (30+30), эски йўлда 60 get', () async {
      final calls = <List<String>>[];
      final r = await run([for (var i = 0; i < 60; i++) 'n$i'], const {}, calls);
      expect(r, isEmpty);
      expect(calls.length, 2);
      expect(calls.every((c) => c.length <= TreeRepository.redirectChunkSize), isTrue);
    });

    test('61 id — 3 сўров (чегара 30)', () async {
      final calls = <List<String>>[];
      await run([for (var i = 0; i < 61; i++) 'n$i'], const {}, calls);
      expect(calls.map((c) => c.length).toList(), [30, 30, 1]);
    });

    test('бўш / яроқсиз id — сўров йўқ', () async {
      final calls = <List<String>>[];
      final r = await run(['', 'a/b'], const {}, calls);
      expect(r, isEmpty);
      expect(calls, isEmpty);
    });

    test('нишон аввал сўралган бўлса — қайта сўралмайди (битта қадам)', () async {
      final calls = <List<String>>[];
      final r = await run(['a', 'b', 'c'], {'a': 'b'}, calls);
      expect(r, {'a': 'b'});
      expect(calls.length, 1);
    });

    test('занжир A→B→C (B, C тўпламда йўқ) — ҳал бўлади', () async {
      final calls = <List<String>>[];
      final r = await run(['a'], {'a': 'b', 'b': 'c'}, calls);
      expect(r, {'a': 'b', 'b': 'c'});
      expect(resolveTreePersonId('a', r), 'c');
      expect(calls.map((c) => c.single).toList(), ['a', 'b', 'c']);
    });

    test('цикл A→B→A — тугайди', () async {
      final calls = <List<String>>[];
      final r = await run(['a'], {'a': 'b', 'b': 'a'}, calls);
      expect(r, {'a': 'b', 'b': 'a'});
      expect(calls.length, 2);
    });
  });

  group('FamilyTreeBundleSource — ўқишлар сони', () {
    late _FakeTree tree;
    late _FakeRel rel;
    late StreamSubscription<FamilyTreeBundle> sub;
    late List<FamilyTreeBundle> out;
    late List<Object> errors;

    setUp(() async {
      tree = _FakeTree();
      rel = _FakeRel();
      out = [];
      errors = [];
      sub = FamilyTreeBundleSource(
        userId: '998901234567',
        treeRepo: tree,
        relativesRepo: rel,
      ).watch().listen(out.add, onError: errors.add);
      await _flush();
    });

    tearDown(() async {
      await sub.cancel();
    });

    Future<void> open50() async {
      tree.meta.add((componentId: 'cmp_x', personId: 'p0'));
      await _flush();
      rel.people.add(_personal(50));
      await _flush();
      tree.comps['cmp_x']!.add(_component(50, 'cmp_x'));
      await _flush();
    }

    FamilyTreeBundle last() => out.lastWhere((b) => !b.loading);

    test('50 кишилик дарахт очилиши: O(id/30) сўров, эски йўлда ~100 get', () async {
      await open50();
      expect(errors, isEmpty);
      expect(last().renderPeople.length, 50);
      // Шахсий рўйхат (2 бўлак) + компонент келгач (2 бўлак) = 4 ўқиш.
      expect(tree.queries, 4);
      expect(tree.perIdGetsEquivalent, 100, reason: 'аввал ҳар id га алоҳида get эди');
      expect(tree.componentListens, ['cmp_x']);
    });

    test('users ҳужжати 5 марта ўзгарди (компонент ўша) — компонент қайта очилмайди, ўқиш йўқ', () async {
      await open50();
      final q = tree.queries;
      for (var i = 0; i < 5; i++) {
        tree.meta.add((componentId: 'cmp_x', personId: 'p0'));
        await _flush();
      }
      expect(tree.componentListens, ['cmp_x']);
      expect(tree.queries, q);
      expect(last().renderPeople.length, 50, reason: 'дарахт бўшаб қолмайди (липиллаш йўқ)');
    });

    test("исм таҳрири (id'лар ўша) — redirect қайта ўқилмайди", () async {
      await open50();
      final q = tree.queries;
      rel.people.add(_personal(50, rename: {'p7': 'Янги исм'}));
      await _flush();
      tree.comps['cmp_x']!.add(_component(50, 'cmp_x'));
      await _flush();
      expect(tree.queries, q);
      expect(last().personal.firstWhere((p) => p.id == 'p7').fullName, 'Янги исм');
    });

    test('янги қариндош — бир марта қайта ўқиш (≤ 2 × бўлак)', () async {
      await open50();
      final q = tree.queries;
      rel.people.add(_personal(51));
      await _flush();
      tree.comps['cmp_x']!.add(_component(51, 'cmp_x'));
      await _flush();
      expect(tree.queries - q, lessThanOrEqualTo(4));
      expect(last().renderPeople.length, 51);
    });

    test('merge p2→p1: компонент тугуни ўчди, шахсий ёзув ҳали эски — redirect топилади', () async {
      await open50();
      // Сервер: redirect + тугун ўчирилди + компонентдаги ҳаволалар p1 га (шахсий рўйхат ҳали ўзгармаган).
      tree.redirectsDb['p2'] = 'p1';
      // mergeTreePersons: ҳаволалар p2 → p1; keep тугунининг ўзида p1/p2 ҳаволалари тозаланади (clean).
      String? fix(String? x, String self) => x == 'p2' ? (self == 'p1' ? null : 'p1') : x;
      final comp = [
        for (final n in _component(50, 'cmp_x'))
          if (n.id != 'p2')
            TreePerson(
              id: n.id,
              fullName: n.fullName,
              fatherId: fix(n.fatherId, n.id),
              spouseId: fix(n.spouseId, n.id),
              componentId: 'cmp_x',
            ),
      ];
      tree.comps['cmp_x']!.add(comp);
      await _flush();
      final b = last();
      expect(b.redirects, {'p2': 'p1'});
      expect(b.renderPeople.any((p) => p.id == 'p2'), isFalse);
      expect(
        b.renderPeople.where((p) => p.fatherId == 'p2' || p.spouseId == 'p2'),
        isEmpty,
        reason: 'p2 га ҳаволалар p1 га йўналтирилди',
      );
    });

    test('redirect ўқиш хатоси — дарахт барибир чизилади, кейинги ўзгаришда қайта уринади', () async {
      await open50();
      tree.failNext = Exception('offline');
      rel.people.add(_personal(51));
      await _flush();
      expect(errors, isEmpty, reason: 'ушланмаган хато йўқ');
      expect(last().renderPeople.length, 51);
      final q = tree.queries;
      rel.people.add(_personal(51, rename: {'p3': 'X'}));
      await _flush();
      expect(tree.queries, greaterThan(q), reason: 'хато кэшланмайди');
      expect(last().personal.firstWhere((p) => p.id == 'p3').fullName, 'X');
    });

    test('компонент ўзгарди (уланиш) — янги компонент тингланади', () async {
      await open50();
      tree.meta.add((componentId: 'cmp_y', personId: 'p0'));
      await _flush();
      expect(tree.componentListens, ['cmp_x', 'cmp_y']);
    });
  });

  group('Қариндош формаси — дарҳол очилади', () {
    Widget app(Widget home) => MaterialApp(home: home);

    Future<void> openNasab(WidgetTester t) async {
      await t.tap(find.text('rel_tab_nasab'));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('номзодлар юкланаётганда форма очиқ; келгач — ота танланган кўринади', (t) async {
      final c = Completer<List<RelativePerson>>();
      const me = RelativePerson(id: 'p5', fullName: 'Ўғил Ўғлов', fatherId: 'f1');
      await t.pumpWidget(app(RelativeFormScreen(
        userId: '998901234567',
        existing: me,
        allPeople: const [RelativePerson(id: 'p6', fullName: 'Ака Акаев')],
        loadLinkCandidates: () => c.future,
      )));
      await t.pump();
      expect(find.byType(RelativeFormScreen), findsOneWidget);
      await openNasab(t);
      expect(find.byKey(const ValueKey('rel_form_links_loading')), findsOneWidget);
      expect(find.text('Ота Отаев'), findsNothing);

      c.complete(const [
        RelativePerson(id: 'p6', fullName: 'Ака Акаев'),
        RelativePerson(id: 'f1', fullName: 'Ота Отаев'),
      ]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('rel_form_links_loading')), findsNothing);
      expect(find.text('Ота Отаев'), findsOneWidget);
    });

    testWidgets('номзодлар юкланмади — форма бошланғич рўйхат билан қолади', (t) async {
      await t.pumpWidget(app(RelativeFormScreen(
        userId: '998901234567',
        allPeople: const [RelativePerson(id: 'p6', fullName: 'Ака Акаев')],
        loadLinkCandidates: () => Future.error(Exception('offline')),
      )));
      await t.pump();
      await openNasab(t);
      expect(find.byKey(const ValueKey('rel_form_links_loading')), findsNothing);
      expect(find.text('rel_nasab_need_people'), findsNothing);
      expect(find.text('rel_link_none'), findsNWidgets(3));
    });

    testWidgets('бўш рўйхат + юкланяпти — «қариндош қўшинг» эмас, кутиш белгиси', (t) async {
      final c = Completer<List<RelativePerson>>();
      await t.pumpWidget(app(RelativeFormScreen(
        userId: '998901234567',
        loadLinkCandidates: () => c.future,
      )));
      await t.pump();
      await openNasab(t);
      expect(find.byKey(const ValueKey('rel_form_links_loading')), findsOneWidget);
      expect(find.text('rel_nasab_need_people'), findsNothing);
      c.complete(const []);
      await t.pump();
      expect(find.text('rel_nasab_need_people'), findsOneWidget);
    });
  });

  group('манба қулфи', () {
    test('форма тармоқни кутмайди; users meta — distinct', () {
      final screen = File('lib/features/relatives/screens/relatives_screen.dart').readAsStringSync();
      expect(screen.contains('await _loadLinkCandidates('), isFalse,
          reason: 'форма очилишидан олдин компонент/redirect кутилмайди');
      expect(screen.contains('loadLinkCandidates: _loadLinkCandidates'), isTrue);
      final repo = File('lib/repositories/tree_repository.dart').readAsStringSync();
      expect(repo.contains('}).distinct();'), isTrue);
      expect(repo.contains("collection('tree_redirects').doc("), isFalse,
          reason: 'id бўйича алоҳида get қайтмасин');
      expect(repo.contains('FieldPath.documentId, whereIn: chunk'), isTrue);
    });
  });
}
