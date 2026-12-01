import 'dart:async';

import 'package:ava_gurlan/features/qr_login/data/qr_login_api.dart';
import 'package:ava_gurlan/features/qr_login/qr_login_codes.dart';

/// Firebase'сиз сохта callable'лар (виджет тестлари учун).
class FakeQrApi implements QrLoginApi {
  final StreamController<String> watchCtrl = StreamController<String>.broadcast();

  bool probe = true;
  int starts = 0;
  Object? startError;
  int expiresInMs = 120000;

  QrPeekResult peekResult = const QrPeekResult(
    sid: 'a',
    browserLabel: 'Chrome · Windows',
    approxCity: 'Urgench',
    createdAtMs: 1,
    expiresAtMs: 2,
    maxSessions: 7,
  );
  Object? peekError;
  final List<bool> decisions = [];
  final List<String> decideTargets = [];
  final List<String> startTargets = [];
  final List<String> heartbeats = [];
  final List<String> selfRevoked = [];
  Object? heartbeatError;
  QrConsumeResult? consumeResult;
  Object? decideError;

  final List<String> consumed = [];
  Object? consumeError;

  QrWebSessionsList list = const QrWebSessionsList(enabled: true, canManage: true, items: [
    QrWebSessionItem(webSessionId: 'w1', browserLabel: 'Chrome · Windows', lastActiveAtMs: 1),
  ]);
  int listCalls = 0;
  final List<String?> revokedIds = [];
  bool revokedAll = false;

  @override
  Future<bool> probeEnabled() async => probe;

  @override
  Future<QrStartResult> start({String target = kQrTargetUser}) async {
    starts += 1;
    startTargets.add(target);
    if (startError != null) throw startError!;
    return QrStartResult(
      sid: 'sid$starts'.padRight(32, '0'),
      secret: 'secret$starts',
      watchId: 'watch$starts',
      qrPayload: 'AVAQR1:${'sid$starts'.padRight(32, '0')}',
      expiresAtMs: DateTime.now().millisecondsSinceEpoch + expiresInMs,
      target: target,
      maxSessions: target == kQrTargetAdmin ? 10 : 7,
    );
  }

  @override
  Stream<String> watch(String watchId) => watchCtrl.stream;

  @override
  Future<QrConsumeResult> consume({required String sid, required String secret}) async {
    consumed.add('$sid|$secret');
    if (consumeError != null) throw consumeError!;
    return consumeResult ?? const QrConsumeResult(customToken: 't', phone: '998901234567', webSessionId: 'ws');
  }

  @override
  Future<QrPeekResult> peek(String sid) async {
    if (peekError != null) throw peekError!;
    return peekResult;
  }

  @override
  Future<void> decide(String sid, {required bool approve, String target = kQrTargetUser}) async {
    decisions.add(approve);
    decideTargets.add(target);
    if (decideError != null) throw decideError!;
  }

  @override
  Future<void> heartbeat(String webSessionId) async {
    heartbeats.add(webSessionId);
    if (heartbeatError != null) throw heartbeatError!;
  }

  @override
  Future<void> revokeSelf(String webSessionId) async {
    selfRevoked.add(webSessionId);
  }

  @override
  Future<QrWebSessionsList> listSessions() async {
    listCalls += 1;
    return list;
  }

  @override
  Future<int> revoke({String? webSessionId, bool all = false}) async {
    revokedIds.add(webSessionId);
    revokedAll = revokedAll || all;
    return 1;
  }

  int makeMainCalls = 0;
  final List<bool> makeMainAutoOnly = [];
  String makeMainStatus = 'pending';

  /// autoOnly чақирувда қайтадиган ҳолат (сукут — сервер кўчира олмади).
  String makeMainAutoStatus = 'not_auto';

  /// Автомат кўчгандан кейин рўйхат (null — ўзгармайди).
  QrWebSessionsList? listAfterAuto;
  Object? makeMainError;

  @override
  Future<String> requestMakeMainDevice({bool autoOnly = false}) async {
    makeMainCalls += 1;
    makeMainAutoOnly.add(autoOnly);
    if (makeMainError != null) throw makeMainError!;
    if (autoOnly) {
      if (makeMainAutoStatus == 'already_bound' && listAfterAuto != null) list = listAfterAuto!;
      return makeMainAutoStatus;
    }
    return makeMainStatus;
  }
}
