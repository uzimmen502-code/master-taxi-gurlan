import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Firebase Auth тайёрлиги — эга 2026-12-15 (3-тўлқин B).
///
/// Муаммо: веб'да сақланган сессия (IndexedDB) асинхрон тикланади — ungacha `currentUser == null` ва бош экран
/// callable'и токенсиз кетиб 401 олади (лог: `verifications.auth = MISSING`). Телефонда сессия одатда
/// `Firebase.initializeApp` билан дарҳол бор, лекин биринчи `authStateChanges` ҳодисасигача кафолат йўқ.
///
/// [arm] — `Firebase.initializeApp` (ва App Check)дан кейин БИР марта (`main.dart`). [wait] — биринчи
/// `authStateChanges` ҳодисасигача (кирган ёки кирмаганлиги аниқ бўлгунча), кўпи билан [timeout]; вақт тугаса
/// чақирув аввалгидек давом этади (ҳеч нарса блокланмайди). [arm] чақирилмаган бўлса (тестлар) — кутмайди.
abstract final class AuthReady {
  /// Кутишнинг юқори чегараси. Бош экран чақирувлари фонда — 3 с дан ортиқ кутиш фойдасиз.
  static const timeout = Duration(seconds: 3);

  static Completer<void>? _ready;
  static StreamSubscription<Object?>? _sub;

  /// [changes]/[hasUser] — тест учун (сукут: `FirebaseAuth.instance`).
  static void arm({Stream<Object?>? changes, bool Function()? hasUser}) {
    if (_ready != null) return;
    final c = _ready = Completer<void>();
    void done() {
      if (!c.isCompleted) c.complete();
      unawaited(_sub?.cancel());
      _sub = null;
    }

    try {
      if ((hasUser ?? () => FirebaseAuth.instance.currentUser != null)()) {
        done();
        return;
      }
      _sub = (changes ?? FirebaseAuth.instance.authStateChanges()).listen(
        (_) => done(),
        onError: (Object _) => done(),
      );
    } catch (e) {
      // Auth ишламаса — кутиш йўқ (аввалги хатти-ҳаракат).
      debugPrint('[AuthReady] AUTH_READY_ARM_FAILED: $e');
      done();
    }
  }

  /// Ҳолат аниқми ([arm] чақирилмаган бўлса ҳам `true` — кутиш йўқ).
  static bool get isReady => _ready?.isCompleted ?? true;

  /// Вақт тугаса — сессия охиригача «тайёр» деб белгиланади (ҳар чақирув қайта 3 с кутмасин).
  static Future<void> wait({Duration timeout = AuthReady.timeout}) {
    final c = _ready;
    if (c == null || c.isCompleted) return Future<void>.value();
    return c.future.timeout(timeout, onTimeout: () {
      debugPrint('[AuthReady] AUTH_READY_TIMEOUT ${timeout.inMilliseconds} ms');
      if (!c.isCompleted) c.complete();
      unawaited(_sub?.cancel());
      _sub = null;
    });
  }

  @visibleForTesting
  static void resetForTest() {
    unawaited(_sub?.cancel());
    _sub = null;
    _ready = null;
  }
}
