import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../data/qr_login_api.dart';

/// QR орқали кирилган web сессиясини «тирик» сақлаш ва тугаганини сезиш (ягона манба).
///
/// Фойдаланувчи web ([QrWebSessionGuard]) ва админ панел (`AdminAuthService`, эга 2026-11-29)
/// шуни ишлатади:
/// - heartbeat: дарҳол бир марта ва ҳар [intervalMs] да (сервер 15 дақ. жимликдан кейин тугатади);
///   сервер `QR_WEB_SESSION_INVALID` / `QR_LOGIN_DISABLED` деса — [onEnded];
/// - `qr_web_sessions/{id}` ҳолати ≠ active (телефондан «Чиқиш», бошқа компьютерда кириш, админ роли
///   олинди) — дарҳол [onEnded];
/// - Firebase сессияси узилса (вкладка/refresh token) — [onEnded]. Жим қайта кириш ЙЎҚ.
class QrSessionKeeper {
  QrSessionKeeper({
    required this.api,
    required this.webSessionId,
    required this.onEnded,
    int intervalMs = 5 * 60 * 1000,
    Stream<bool>? signedInChanges,
    bool Function()? isSignedIn,
    Stream<String?> Function(String webSessionId)? statusOf,
  })  : intervalMs = intervalMs.clamp(60 * 1000, 30 * 60 * 1000),
        _signedInChanges = signedInChanges,
        _isSignedIn = isSignedIn,
        _statusOf = statusOf;

  final QrLoginApi api;
  final String webSessionId;
  final int intervalMs;
  final VoidCallback onEnded;
  final Stream<bool>? _signedInChanges;
  final bool Function()? _isSignedIn;
  final Stream<String?> Function(String webSessionId)? _statusOf;

  StreamSubscription<bool>? _authSub;
  StreamSubscription<String?>? _docSub;
  Timer? _timer;
  bool _ended = false;

  bool get isRunning => _authSub != null;

  bool get _signedIn => (_isSignedIn ?? () => FirebaseAuth.instance.currentUser != null)();

  /// Сервер жавоби «сессия тугаган» маъносидаги кодлар.
  static bool isEndCode(String code) => code == 'QR_WEB_SESSION_INVALID' || code == 'QR_LOGIN_DISABLED';

  void start() {
    stop();
    _ended = false;
    final changes = _signedInChanges ?? FirebaseAuth.instance.authStateChanges().map((u) => u != null);
    _authSub = changes.listen((signedIn) {
      if (!signedIn) {
        _end();
      } else {
        _watchDoc();
      }
    });
    // Дарҳол: браузер вкладкани тиклаган бўлса ҳам сервер сессияси тугаган бўлса — шу заҳоти чиқиш.
    unawaited(beat());
    _timer = Timer.periodic(Duration(milliseconds: intervalMs), (_) => unawaited(beat()));
  }

  void stop() {
    _authSub?.cancel();
    _authSub = null;
    _docSub?.cancel();
    _docSub = null;
    _timer?.cancel();
    _timer = null;
  }

  /// Битта heartbeat. `true` — сессия тирик (ёки тармоқ хатоси — кейинги уриниш).
  Future<bool> beat() async {
    if (_ended || !_signedIn) return !_ended;
    try {
      await api.heartbeat(webSessionId);
      return true;
    } on QrLoginException catch (e) {
      if (isEndCode(e.code)) {
        _end();
        return false;
      }
      debugPrint('[qr_session] heartbeat: ${e.code}');
      return true;
    } catch (e) {
      debugPrint('[qr_session] heartbeat: $e');
      return true;
    }
  }

  void _watchDoc() {
    if (_docSub != null) return;
    final stream = (_statusOf ?? _firestoreStatus)(webSessionId);
    _docSub = stream.listen(
      (status) {
        if (status != 'active') _end();
      },
      onError: (_) {
        // Рухсат йўқ (масалан бошқа рақам билан кирилган) — тинглаш тўхтайди, heartbeat давом этади.
        _docSub = null;
      },
    );
  }

  static Stream<String?> _firestoreStatus(String id) => FirebaseFirestore.instance
      .collection('qr_web_sessions')
      .doc(id)
      .snapshots()
      .map((s) => s.exists ? (s.data()?['status'] ?? '').toString() : null);

  void _end() {
    if (_ended) return;
    _ended = true;
    stop();
    onEnded();
  }
}
