// Auth тайёрлиги (эга 2026-12-15, 3-тўлқин B): бош экран callable'лари сессия тиклангунча кутади, кўпи билан
// [AuthReady.timeout]; [AuthReady.arm] чақирилмаган бўлса (тестлар, Firebase'сиз) — кутмайди.
import 'dart:async';

import 'package:ava_gurlan/core/auth_ready.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(AuthReady.resetForTest);
  tearDown(AuthReady.resetForTest);

  test("arm чақирилмаган — дарҳол (Firebase Auth'га тегмайди)", () async {
    expect(AuthReady.isReady, isTrue);
    await AuthReady.wait().timeout(const Duration(milliseconds: 100));
  });

  test('сессия бор (currentUser) — дарҳол, оқим тингланмайди', () async {
    var listened = false;
    final changes = StreamController<Object?>.broadcast(onListen: () => listened = true);
    AuthReady.arm(changes: changes.stream, hasUser: () => true);
    expect(AuthReady.isReady, isTrue);
    await AuthReady.wait().timeout(const Duration(milliseconds: 100));
    expect(listened, isFalse);
    await changes.close();
  });

  test('сессия ҳали йўқ — биринчи authStateChanges ҳодисасигача кутади (null ҳам — «кирмаган» аниқ)', () async {
    final changes = StreamController<Object?>.broadcast();
    AuthReady.arm(changes: changes.stream, hasUser: () => false);
    expect(AuthReady.isReady, isFalse);
    var done = false;
    final f = AuthReady.wait().then((_) => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(done, isFalse);
    changes.add(null);
    await f;
    expect(done, isTrue);
    expect(AuthReady.isReady, isTrue);
    expect(changes.hasListener, isFalse, reason: 'биринчи ҳодисадан кейин тинглаш тўхтайди');
    await changes.close();
  });

  test("ҳодиса келмаса — timeout'дан кейин давом этади (ҳеч нарса абадий блокланмайди)", () async {
    final changes = StreamController<Object?>.broadcast();
    AuthReady.arm(changes: changes.stream, hasUser: () => false);
    final sw = Stopwatch()..start();
    await AuthReady.wait(timeout: const Duration(milliseconds: 60));
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(50));
    expect(AuthReady.isReady, isTrue, reason: 'бир марта кутилди — сессия охиригача қайта кутилмайди');
    expect(changes.hasListener, isFalse);
    final sw2 = Stopwatch()..start();
    await AuthReady.wait(timeout: const Duration(seconds: 5));
    expect(sw2.elapsedMilliseconds, lessThan(50));
    await changes.close();
  });

  test('оқим хатоси — тайёр деб ҳисобланади (аввалги хатти-ҳаракат)', () async {
    final changes = StreamController<Object?>.broadcast();
    AuthReady.arm(changes: changes.stream, hasUser: () => false);
    changes.addError(StateError('auth'));
    await AuthReady.wait().timeout(const Duration(milliseconds: 200));
    expect(AuthReady.isReady, isTrue);
    await changes.close();
  });

  test('currentUser ташласа — тайёр (кутиш йўқ)', () async {
    AuthReady.arm(changes: const Stream<Object?>.empty(), hasUser: () => throw StateError('no auth'));
    expect(AuthReady.isReady, isTrue);
    await AuthReady.wait().timeout(const Duration(milliseconds: 100));
  });

  test('arm иккинчи марта — эътиборсиз (биринчиси амалда)', () async {
    final changes = StreamController<Object?>.broadcast();
    AuthReady.arm(changes: changes.stream, hasUser: () => false);
    AuthReady.arm(changes: const Stream<Object?>.empty(), hasUser: () => true);
    expect(AuthReady.isReady, isFalse);
    changes.add(null);
    await AuthReady.wait().timeout(const Duration(milliseconds: 200));
    expect(AuthReady.isReady, isTrue);
    await changes.close();
  });
}
