import 'dart:async';

import 'package:ava_gurlan/features/home/controllers/home_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V1 (эга 2026-12-20): телефон/исм/жинс роль синхронини кутмайди; синхрон натижаси кейин устун.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(HomeController.debugResetRoleSyncStarted);

  test('prefs-first: телефон/исм/жинс синхрон тугамасдан қўйилади ва хабар берилади', () async {
    SharedPreferences.setMockInitialValues({
      'user_phone': '+998 90 123-45-67',
      'user_name': ' Ali ',
      'user_gender': 'female',
      'user_role': 'user',
    });
    final sync = Completer<String>();
    final c = HomeController(roleSync: () => sync.future, autoInit: false);
    var notified = 0;
    c.addListener(() => notified++);

    final load = c.refreshUser();
    await pumpEventQueue();

    expect(sync.isCompleted, isFalse);
    expect(c.phone, '998901234567');
    expect(c.name, 'Ali');
    expect(c.gender, 'female');
    expect(c.role, 'user'); // роль фақат сервер синхронидан
    expect(notified, 1);

    sync.complete('courier');
    await load;
    expect(c.role, 'courier');
    expect(notified, 2);
    c.dispose();
  });

  test('синхрон натижаси устун: синхрон пайтида prefs ўзгарса — кейинги қиймат ютади', () async {
    SharedPreferences.setMockInitialValues({
      'user_phone': '998901111111',
      'user_name': 'Old',
      'user_role': 'admin',
    });
    final sync = Completer<String>();
    final c = HomeController(roleSync: () => sync.future, autoInit: false);
    final load = c.refreshUser();
    await pumpEventQueue();
    // Prefs'даги эски «admin» синхронгача ишлатилмайди.
    expect(c.role, 'user');
    expect(c.isAdminOrSuperadmin, isFalse);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_phone', '998902222222');
    await prefs.setString('user_name', 'New');
    sync.complete('user');
    await load;
    expect(c.role, 'user');
    expect(c.phone, '998902222222');
    expect(c.name, 'New');
    c.dispose();
  });

  test('бўш prefs (биринчи очилиш): эрта хабар йўқ, аввалгидек синхрондан кейин бир марта', () async {
    SharedPreferences.setMockInitialValues({});
    final sync = Completer<String>();
    final c = HomeController(roleSync: () => sync.future, autoInit: false);
    var notified = 0;
    c.addListener(() => notified++);
    final load = c.refreshUser();
    await pumpEventQueue();
    expect(notified, 0);
    expect(c.phone, '');
    expect(c.name, '');
    expect(c.gender, 'male');

    sync.complete('user');
    await load;
    expect(notified, 1);
    expect(c.role, 'user');
    c.dispose();
  });

  test('эскироқ секин синхрон янгисининг устига ёзмайди', () async {
    SharedPreferences.setMockInitialValues({'user_phone': '998901234567'});
    final first = Completer<String>();
    final second = Completer<String>();
    final queue = [first, second];
    final c = HomeController(roleSync: () => queue.removeAt(0).future, autoInit: false);
    final a = c.refreshUser();
    await pumpEventQueue();
    final b = c.refreshUser();
    await pumpEventQueue();
    second.complete('courier');
    await b;
    first.complete('user');
    await a;
    expect(c.role, 'courier');
    c.dispose();
  });

  group('splash\'дан кейинги такрорий роль ўқиши', () {
    test('бош экран синхронни бошлаган — такрорий ўқиш йўқ', () async {
      SharedPreferences.setMockInitialValues({'user_phone': '998901234567'});
      expect(HomeController.needsDeferredRoleSync(true), isTrue);
      var calls = 0;
      final c = HomeController(roleSync: () async {
        calls++;
        return 'user';
      }, autoInit: false);
      final load = c.refreshUser();
      await pumpEventQueue();
      // Синхрон бошланди (тугамаган бўлса ҳам) — main.dart иккинчи марта ўқимайди.
      expect(HomeController.needsDeferredRoleSync(true), isFalse);
      await load;
      expect(calls, 1);
      c.dispose();
    });

    test('бош экран йўқ (кириш тиклаш/ҳудуд танлаш) — аввалгидек синхрон қилинади', () {
      expect(HomeController.needsDeferredRoleSync(true), isTrue);
    });

    test('онбординг ўтмаган — аввалгидек синхрон йўқ', () {
      expect(HomeController.needsDeferredRoleSync(false), isFalse);
    });
  });
}
