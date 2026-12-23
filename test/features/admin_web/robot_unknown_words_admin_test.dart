// Админ «Робот: топилмаган сўзлар» (эга 2026-12-23): `adminListRobotUnknownWords({limit:100})` рўйхати,
// «Кўриб чиқилди» → `adminDismissRobotUnknownWord({id})`; хато — кўрсатилади; клиент Firestore'га чиқмайди.
import 'package:ava_gurlan/features/admin_web/screens/robot_unknown_words_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_callable.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_robot_words_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

class _FakeCallable implements AdminCallable {
  _FakeCallable({this.failList = false, this.failDismiss = false});

  final bool failList;
  final bool failDismiss;
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> payload) async {
    calls.add((name, payload));
    if (name == AdminRobotWordsService.listName) {
      if (failList) throw const AdminCallableException('permission-denied', '', 'denied');
      return {
        'ok': true,
        'items': [
          {'id': 'a1', 'word': 'тандир', 'count': 7, 'lastAt': 1766400000000},
          {'id': 'b2', 'word': 'velosiped tuzatish', 'count': 2, 'lastAt': '2026-12-22T10:00:00Z'},
          {'id': '', 'word': 'бузуқ'},
        ],
      };
    }
    if (failDismiss) throw const AdminCallableException('internal', '', 'boom');
    return {'ok': true};
  }
}

Future<void> _pump(WidgetTester tester, _FakeCallable c) async {
  await tester.pumpWidget(l10nApp(
    delegate: JsonL10nDelegate('uz_Cyrl'),
    home: RobotUnknownWordsAdminScreen(service: AdminRobotWordsService(callable: c)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('рўйхат: сўз, неча марта; бузуқ қатор ташланади; limit 100', (tester) async {
    final c = _FakeCallable();
    await _pump(tester, c);
    expect(c.calls.single.$1, 'adminListRobotUnknownWords');
    expect(c.calls.single.$2, {'limit': 100});
    expect(find.text('Робот: топилмаган сўзлар'), findsOneWidget);
    expect(find.text('тандир'), findsOneWidget);
    expect(find.text('velosiped tuzatish'), findsOneWidget);
    expect(find.textContaining('7 марта'), findsOneWidget);
    expect(find.text('бузуқ'), findsNothing, reason: 'id йўқ');
  });

  testWidgets('«Кўриб чиқилди» → dismiss callable, қатор рўйхатдан чиқади', (tester) async {
    final c = _FakeCallable();
    await _pump(tester, c);
    await tester.tap(find.byKey(const ValueKey('robot_admin_dismiss_a1')));
    await tester.pumpAndSettle();
    expect(c.calls.last.$1, 'adminDismissRobotUnknownWord');
    expect(c.calls.last.$2, {'id': 'a1'});
    expect(find.text('тандир'), findsNothing);
    expect(find.text('velosiped tuzatish'), findsOneWidget);
  });

  testWidgets('dismiss хатоси — қатор қолади, хабар', (tester) async {
    final c = _FakeCallable(failDismiss: true);
    await _pump(tester, c);
    await tester.tap(find.byKey(const ValueKey('robot_admin_dismiss_a1')));
    await tester.pumpAndSettle();
    expect(find.text('тандир'), findsOneWidget);
    expect(find.textContaining('Белгилаб бўлмади.'), findsOneWidget);
  });

  testWidgets('рухсат йўқ — хато матни ва «Янгилаш»', (tester) async {
    await _pump(tester, _FakeCallable(failList: true));
    expect(find.byKey(const ValueKey('robot_admin_error')), findsOneWidget);
    expect(find.textContaining('Рухсат йўқ'), findsOneWidget);
    expect(find.text('Янгилаш'), findsOneWidget);
  });

  test('бўш жавоб — бўш рўйхат', () async {
    final s = AdminRobotWordsService(callable: _EmptyCallable());
    expect(await s.list(), isEmpty);
  });
}

class _EmptyCallable implements AdminCallable {
  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> payload) async => {'ok': true};
}
