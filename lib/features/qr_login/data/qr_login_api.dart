import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/firebase_functions_client.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../../services/device_fingerprint_service.dart';
import '../qr_login_codes.dart';

/// Сервер хатоси: ички код (`details.code`) — UI уни l10n калитига айлантиради.
class QrLoginException implements Exception {
  const QrLoginException(this.code);
  final String code;
  @override
  String toString() => 'QrLoginException($code)';
}

class QrStartResult {
  const QrStartResult({
    required this.sid,
    required this.secret,
    required this.watchId,
    required this.qrPayload,
    required this.expiresAtMs,
    this.target = kQrTargetUser,
    this.maxSessions = 0,
  });
  final String sid;
  final String secret;
  final String watchId;
  final String qrPayload;
  final int expiresAtMs;
  final String target;

  /// Сервер чегараси (эга 2026-11-29: user 7, admin 10); 0 — эски сервер (матн кўрсатилмайди).
  final int maxSessions;
}

class QrPeekResult {
  const QrPeekResult({
    required this.sid,
    this.browserLabel = '',
    this.approxCity = '',
    this.createdAtMs = 0,
    this.expiresAtMs = 0,
    this.target = kQrTargetUser,
    this.maxSessions = 0,
  });
  final String sid;
  final String browserLabel;
  final String approxCity;
  final int createdAtMs;
  final int expiresAtMs;

  /// Сервер сессиядаги мақсад (`admin` — «Админ панелга кириш» тасдиғи, эга 2026-11-29).
  final String target;
  final int maxSessions;
  bool get isAdmin => target == kQrTargetAdmin;
}

class QrConsumeResult {
  const QrConsumeResult({
    required this.customToken,
    required this.phone,
    required this.webSessionId,
    this.sessionExpiresAtMs = 0,
    this.heartbeatIntervalMs = 5 * 60 * 1000,
    this.target = kQrTargetUser,
    this.role = '',
  });
  final String customToken;
  final String phone;
  final String webSessionId;
  final int sessionExpiresAtMs;

  /// Сервер берган heartbeat оралиғи (PROPOSED 5 дақ.); жим қолса сессия тугайди.
  final int heartbeatIntervalMs;
  final String target;

  /// Админ QR: сервер текширган панел роли (UI учун; ҳуқуқ — серверда).
  final String role;
}

class QrWebSessionItem {
  const QrWebSessionItem({
    required this.webSessionId,
    this.browserLabel = '',
    this.approxCity = '',
    this.createdAtMs = 0,
    this.lastActiveAtMs = 0,
    this.target = kQrTargetUser,
  });
  final String webSessionId;
  final String browserLabel;
  final String approxCity;
  final int createdAtMs;
  final int lastActiveAtMs;
  final String target;
  bool get isAdmin => target == kQrTargetAdmin;
}

class QrWebSessionsList {
  const QrWebSessionsList({required this.enabled, required this.canManage, required this.items});
  final bool enabled;
  final bool canManage;
  final List<QrWebSessionItem> items;
}

/// Кабинетдаги «Компьютерда кириш» қатори кўринсинми (телефонда).
///
/// Эга 2026-12-26: «бу тугма профилдаги бошқа тугмалар билан бир вақтда очилсин» — сервер жавоби
/// ҳали келмаган ([answer] == null) ёки тармоқ хатоси бўлса қатор КЎРИНАДИ (аввал жавобгача яширин
/// эди — қурилма изи йиғилиб, сервер жавоб бергунча). Яшириш фақат сервер аниқ «ёпиқ» деганда ва фаол
/// web кириш йўқ бўлса (эга 2026-11-28: OFF'да ҳам чиқиш мумкин бўлсин).
bool webSessionsRowVisible(QrWebSessionsList? answer) =>
    answer == null || answer.enabled || answer.items.isNotEmpty;

/// Callable'лар интерфейси (виджет тестлари сохта нусха беради — Firebase'сиз).
abstract class QrLoginApi {
  // ── Web (кирмаган браузер) ──
  Future<bool> probeEnabled();

  /// [target] — [kQrTargetUser] (илова) ёки [kQrTargetAdmin] (админ панел).
  Future<QrStartResult> start({String target = kQrTargetUser});
  Stream<String> watch(String watchId);
  Future<QrConsumeResult> consume({required String sid, required String secret});

  // ── QR орқали кирилган web (ўз сессияси) ──
  /// «Тирикман»; сессия тугаган бўлса [QrLoginException] (`QR_WEB_SESSION_INVALID` / `QR_LOGIN_DISABLED`).
  Future<void> heartbeat(String webSessionId);

  /// Web'нинг ўз «Чиқиш»и (фақат шу сессия; token бекор қилинмайди).
  Future<void> revokeSelf(String webSessionId);

  // ── Телефон (боғланган қурилма) ──
  Future<QrPeekResult> peek(String sid);

  /// [target] — peek қайтарган мақсад; админ QR тасдиғида сервер `confirmTarget: 'admin'` талаб қилади
  /// (эски илова умумий матн кўрсатади — у админ QR'ни тасдиқлай олмайди).
  Future<void> decide(String sid, {required bool approve, String target = kQrTargetUser});
  Future<QrWebSessionsList> listSessions();

  /// [webSessionId] ёки [all]. Сервер refresh token'ларни бекор қилса — шу телефон
  /// ўз боғланиши билан дарҳол жим қайта киради (ичида).
  Future<int> revoke({String? webSessionId, bool all = false});

  /// «Шу телефонни асосий қилиш» (ега 2026-12-01): рақам бошқа қурилмага (масалан, эски
  /// браузерга) боғланган бўлса — мавжуд `requestDeviceAdminReview` орқали админ кўриги.
  /// Қайтаради: `pending` (сўров бор/юборилди) ёки `already_bound`.
  /// [autoOnly] — экран очилганда автомат уриниш: сервер фақат дарҳол кўчира олса кўчиради, акс ҳолда
  /// `not_auto` (сўров ҳам, админ хабари ҳам йўқ).
  Future<String> requestMakeMainDevice({bool autoOnly = false});
}

String _codeOf(Object e) {
  if (e is FirebaseFunctionsException) {
    final d = e.details;
    if (d is Map && d['code'] is String) return d['code'] as String;
    return e.code;
  }
  return 'UNKNOWN';
}

Map<String, dynamic> _map(Object? data) =>
    data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

int _int(Object? v) => (v is num) ? v.toInt() : 0;
String _str(Object? v) => (v ?? '').toString();

/// Firebase (`europe-west1` auth callable'лари) орқали.
class FirebaseQrLoginApi implements QrLoginApi {
  FirebaseQrLoginApi({
    FirebaseFunctions? functions,
    FirebaseFirestore? firestore,
    DeviceFingerprintService? fingerprint,
  })  : _functions = functions ?? AvaFunctions.auth,
        _db = firestore ?? FirebaseFirestore.instance,
        _fingerprint = fingerprint ?? DeviceFingerprintService();

  final FirebaseFunctions _functions;
  final FirebaseFirestore _db;
  final DeviceFingerprintService _fingerprint;
  DeviceFingerprintSnapshot? _snapshot;

  /// Бир жараёнда бир марта (профил қатори кўриниши учун; §37).
  static QrWebSessionsList? cachedList;

  Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> payload) async {
    try {
      final r = await _functions
          .httpsCallable(name, options: HttpsCallableOptions(timeout: const Duration(seconds: 30)))
          .call<Object?>(payload);
      return _map(r.data);
    } catch (e) {
      throw QrLoginException(_codeOf(e));
    }
  }

  Future<Map<String, dynamic>> _deviceProof() async {
    _snapshot ??= await _fingerprint.collect();
    return {
      'deviceFingerprintHash': DeviceBindingRepository.normalizeFingerprintHash(_snapshot!.hash),
      'fingerprint': Map<String, String>.from(_snapshot!.components),
    };
  }

  @override
  Future<bool> probeEnabled() async {
    try {
      final d = await _call('qrLoginStart', {'probe': true});
      return d['enabled'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<QrStartResult> start({String target = kQrTargetUser}) async {
    final d = await _call('qrLoginStart', {if (target == kQrTargetAdmin) 'target': kQrTargetAdmin});
    final got = qrTargetOf(d['target']);
    // Эски сервер target'ни билмаса — оддий web QR берарди; админ панелда уни ишлатмаймиз.
    if (target == kQrTargetAdmin && got != kQrTargetAdmin) throw const QrLoginException('QR_LOGIN_DISABLED');
    return QrStartResult(
      sid: _str(d['sid']),
      secret: _str(d['secret']),
      watchId: _str(d['watchId']),
      qrPayload: _str(d['qrPayload']),
      expiresAtMs: _int(d['expiresAtMs']),
      target: got,
      maxSessions: _int(d['maxSessions']),
    );
  }

  @override
  Future<void> heartbeat(String webSessionId) async {
    await _call('qrWebSessionHeartbeat', {'webSessionId': webSessionId});
  }

  @override
  Future<void> revokeSelf(String webSessionId) async {
    await _call('qrWebSessionRevoke', {'self': true, 'webSessionId': webSessionId});
  }

  @override
  Stream<String> watch(String watchId) => _db
      .collection('qr_login_watch')
      .doc(watchId)
      .snapshots()
      .map((s) => _str(s.data()?['status']));

  @override
  Future<QrConsumeResult> consume({required String sid, required String secret}) async {
    final d = await _call('qrLoginConsume', {'sid': sid, 'secret': secret});
    return QrConsumeResult(
      customToken: _str(d['customToken']),
      phone: _str(d['phone']),
      webSessionId: _str(d['webSessionId']),
      sessionExpiresAtMs: _int(d['sessionExpiresAtMs']),
      heartbeatIntervalMs: _int(d['heartbeatIntervalMs']) > 0 ? _int(d['heartbeatIntervalMs']) : 5 * 60 * 1000,
      target: qrTargetOf(d['target']),
      role: _str(d['role']),
    );
  }

  @override
  Future<QrPeekResult> peek(String sid) async {
    final d = await _call('qrLoginPeek', {'sid': sid, ...await _deviceProof()});
    return QrPeekResult(
      sid: sid,
      browserLabel: _str(d['browserLabel']),
      approxCity: _str(d['approxCity']),
      createdAtMs: _int(d['createdAtMs']),
      expiresAtMs: _int(d['expiresAtMs']),
      target: qrTargetOf(d['target']),
      maxSessions: _int(d['maxSessions']),
    );
  }

  @override
  Future<void> decide(String sid, {required bool approve, String target = kQrTargetUser}) async {
    await _call('qrLoginApprove', {
      'sid': sid,
      'approve': approve,
      if (target == kQrTargetAdmin) 'confirmTarget': kQrTargetAdmin,
      ...await _deviceProof(),
    });
  }

  @override
  Future<QrWebSessionsList> listSessions() async {
    final d = await _call('qrWebSessionsList', await _deviceProof());
    final raw = d['items'];
    final items = <QrWebSessionItem>[
      if (raw is List)
        for (final e in raw)
          if (e is Map && _str(e['webSessionId']).isNotEmpty)
            QrWebSessionItem(
              webSessionId: _str(e['webSessionId']),
              browserLabel: _str(e['browserLabel']),
              approxCity: _str(e['approxCity']),
              createdAtMs: _int(e['createdAtMs']),
              lastActiveAtMs: _int(e['lastActiveAtMs']),
              target: qrTargetOf(e['target']),
            ),
    ];
    final out = QrWebSessionsList(enabled: d['enabled'] == true, canManage: d['canManage'] == true, items: items);
    cachedList = out;
    return out;
  }

  @override
  Future<int> revoke({String? webSessionId, bool all = false}) async {
    final d = await _call('qrWebSessionRevoke', {
      if (webSessionId != null) 'webSessionId': webSessionId,
      if (all) 'all': true,
      ...await _deviceProof(),
    });
    if (d['reauthRequired'] == true) {
      await _reauthThisPhone();
    }
    return _int(d['revoked']);
  }

  @override
  Future<String> requestMakeMainDevice({bool autoOnly = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final phone = phoneDigits(prefs.getString('user_phone') ?? '');
    if (phone.length < 12) throw const QrLoginException('PHONE_UNKNOWN');
    final d = await _call('requestDeviceAdminReview', {
      'phone': phone,
      'note': 'qr_make_main',
      if (autoOnly) 'autoOnly': true,
      ...await _deviceProof(),
    });
    return _str(d['status']);
  }

  /// Сервер ҳисобнинг refresh token'ларини бекор қилди — шу (боғланган) телефон дарҳол
  /// янги token олади (аксинча ≤1 соатдан кейин сессия узилиб қоларди).
  Future<void> _reauthThisPhone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final phone = phoneDigits(prefs.getString('user_phone') ?? '');
      if (phone.length < 12) return;
      _snapshot ??= await _fingerprint.collect();
      final token = await DeviceBindingRepository().trustedTokenForThisDevice(phone: phone, snapshot: _snapshot!);
      if (token == null || token.isEmpty) return;
      await FirebaseAuth.instance.signInWithCustomToken(token);
      await FirebaseAuth.instance.currentUser?.getIdToken(true);
    } catch (_) {
      // Кейинги очилишда AuthRestoreScreen жим тиклайди.
    }
  }
}
