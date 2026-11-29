import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/qr_login_api.dart';
import '../qr_login_codes.dart';

/// Web: QR кўрсатиш → телефон тасдиғини кутиш → бир марталик `consume` (эга 2026-11-28).
///
/// Ягона манба: фойдаланувчи web экрани ([kQrTargetUser]) ва админ панел кириш экрани
/// ([kQrTargetAdmin], эга 2026-11-29) шу ҳолат машинасини ишлатади — UI фақат кўрсатади.
///
/// Арзон кузатиш: `qr_login_watch/{watchId}` га битта listener; QR ~2 дақ.да эскиради ва
/// [kQrAutoRefreshMax] мартагача ўзи янгиланади, кейин «Янги QR код» тугмаси (§37).
class QrLoginFlow extends ChangeNotifier {
  QrLoginFlow({
    required this.api,
    required this.onConsumed,
    this.target = kQrTargetUser,
  });

  final QrLoginApi api;
  final String target;

  /// Token олингач (Firebase sign-in ва навигация — чақирувчида). [QrLoginException] отса —
  /// ҳолат тўхтайди ва унинг коди кўрсатилади.
  final Future<void> Function(QrConsumeResult result) onConsumed;

  QrStartResult? qr;
  QrWatchState state = QrWatchState.pending;

  /// l10n калити (`qrl_*`) — тўхтаган ҳолат сабаби.
  String? errorKey;
  bool loading = false;
  bool stopped = false;
  bool _consuming = false;
  bool _disposed = false;
  int _cycles = 0;
  StreamSubscription<String>? _sub;
  Timer? _expiryTimer;

  /// QR рамкаси хира + «сканерланди / кирилмоқда».
  bool get busy => state == QrWatchState.scanned || state == QrWatchState.approved;

  void _set(VoidCallback f) {
    if (_disposed) return;
    f();
    notifyListeners();
  }

  /// Биринчи QR (ёки қўлда «Янги QR код» — [refresh]).
  Future<void> begin() => _newQr();

  void refresh() {
    _cycles = 0;
    unawaited(_newQr());
  }

  Future<void> _newQr() async {
    _sub?.cancel();
    _expiryTimer?.cancel();
    _set(() {
      loading = true;
      errorKey = null;
      stopped = false;
      state = QrWatchState.pending;
    });
    try {
      final r = await api.start(target: target);
      if (_disposed) return;
      _set(() {
        qr = r;
        loading = false;
      });
      _sub = api.watch(r.watchId).listen(_onStatus, onError: (_) {});
      final ms = r.expiresAtMs - DateTime.now().millisecondsSinceEpoch;
      _expiryTimer = Timer(Duration(milliseconds: ms.clamp(1000, 5 * 60 * 1000) + 500), _onLocalExpiry);
    } on QrLoginException catch (e) {
      _set(() {
        loading = false;
        stopped = true;
        errorKey = qrLoginErrorKey(e.code);
      });
    } catch (_) {
      _set(() {
        loading = false;
        stopped = true;
        errorKey = 'qrl_err_generic';
      });
    }
  }

  void _onStatus(String status) {
    if (_disposed) return;
    final st = qrWatchStateOf(status);
    switch (st) {
      case QrWatchState.scanned:
        _set(() => state = st);
      case QrWatchState.approved:
        _set(() => state = st);
        unawaited(_consume());
      case QrWatchState.rejected:
        _halt(st, 'qrl_web_rejected');
      case QrWatchState.expired:
        _onLocalExpiry();
      case QrWatchState.pending:
      case QrWatchState.consumed:
      case QrWatchState.unknown:
        break;
    }
  }

  void _halt(QrWatchState st, String key) {
    _sub?.cancel();
    _expiryTimer?.cancel();
    _set(() {
      state = st;
      stopped = true;
      errorKey = key;
    });
  }

  void _onLocalExpiry() {
    if (_disposed || _consuming || stopped) return;
    if (state == QrWatchState.approved) return;
    if (_cycles < kQrAutoRefreshMax) {
      _cycles += 1;
      unawaited(_newQr());
    } else {
      _halt(QrWatchState.expired, 'qrl_web_expired');
    }
  }

  Future<void> _consume() async {
    final cur = qr;
    if (_consuming || cur == null) return;
    _consuming = true;
    _expiryTimer?.cancel();
    try {
      final r = await api.consume(sid: cur.sid, secret: cur.secret);
      _sub?.cancel();
      if (_disposed) return;
      await onConsumed(r);
    } on QrLoginException catch (e) {
      if (!_disposed) _halt(QrWatchState.expired, qrLoginErrorKey(e.code));
    } catch (_) {
      if (!_disposed) _halt(QrWatchState.expired, 'qrl_err_generic');
    } finally {
      _consuming = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _expiryTimer?.cancel();
    super.dispose();
  }
}
