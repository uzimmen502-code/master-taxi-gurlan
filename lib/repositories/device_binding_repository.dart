import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../core/firebase_functions_client.dart';
import '../core/utils/formatters.dart';
import '../services/device_fingerprint_service.dart';

/// SHA-256 fingerprint hash: 64 hex belgi.
final RegExp fingerprintHashPattern = RegExp(r'^[a-f0-9]{64}$');

enum DeviceBindingStatus {
  trustedDevice,
  needsVerification,
  deviceBoundOtherPhone,
  phoneBoundOtherDevice,
  blocked,
  unknown,
}

class DeviceBindingCheckResult {
  const DeviceBindingCheckResult({
    required this.status,
    this.customToken,
    this.message,
    this.failedAttempts = 0,
    this.selfServeAvailable = false,
    this.oldDeviceLabel = '',
    this.selfServeHint = '',
    this.retryAfterMs = 0,
    this.adminReviewAvailable = false,
    this.reason = '',
    this.code = '',
  });

  final DeviceBindingStatus status;
  final String? customToken;
  final String? message;
  final int failedAttempts;
  final bool selfServeAvailable;
  final String oldDeviceLabel;
  final String selfServeHint;
  final int retryAfterMs;

  /// «Эски телефоним йўқ» → admin ko'rigi mumkin (server 2026-11-28+).
  final bool adminReviewAvailable;

  /// `account_unbound` (hisob bor, bog'langan qurilma yo'q) / `owner_rejected`.
  final String reason;

  /// Ichki kod, masalan `DEVICE_DENIED_24H` (egasi «Йўқ» degan — 24 soat).
  final String code;

  bool get skipSms => status == DeviceBindingStatus.trustedDevice;
  bool get deniedByOwner =>
      code == 'DEVICE_DENIED_24H' || reason == 'owner_rejected';
}

class DeviceTransferRequestResult {
  const DeviceTransferRequestResult({
    required this.status,
    required this.requestId,
    this.expiresAtMs,
    this.oldDeviceLabel = '',
    this.message,
    this.channel = 'old_device_push',
  });

  final String status;
  final String requestId;
  final int? expiresAtMs;
  final String oldDeviceLabel;
  final String? message;

  /// `old_device_push` (bog'langan telefon tasdiqlaydi) yoki `admin_review`.
  final String channel;
}

class DeviceTransferPendingItem {
  const DeviceTransferPendingItem({
    required this.requestId,
    this.newDeviceLabel = '',
    this.expiresAtMs,
    this.platform = '',
    this.approxCity = '',
    this.channel = 'old_device_push',
    this.createdAtMs,
  });

  final String requestId;
  final String newDeviceLabel;
  final int? expiresAtMs;
  final String platform;
  final String approxCity;
  final String channel;
  final int? createdAtMs;
}

/// «Бу сизми?» javobi natijasi.
class DeviceTransferRespondResult {
  const DeviceTransferRespondResult({
    required this.status,
    this.reauthRequired = false,
  });

  final String status;

  /// «Йўқ» → server hisobning barcha sessiyalarini bekor qildi: shu (bog'langan)
  /// telefon o'z bog'lanishi bilan jim qayta kirishi kerak.
  final bool reauthRequired;
}

class DeviceBindingRepository {
  DeviceBindingRepository({
    FirebaseFunctions? functions,
    FirebaseFirestore? firestore,
  })  : _functions = functions ?? AvaFunctions.auth,
        _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFunctions _functions;
  final FirebaseFirestore _db;

  /// Yangi tizim: faqat 64 hex SHA-256 hash.
  static bool isValidFingerprintHash(String value) {
    return fingerprintHashPattern.hasMatch(value.trim().toLowerCase());
  }

  static String normalizeFingerprintHash(String value) =>
      value.trim().toLowerCase();

  /// Ega 2026-12-06: rules `device_bindings` ga faqat egasining `get` iga ruxsat beradi va hujjat ID
  /// endi xom hash emas — bu o'qish ishlamaydi. Yangi chaqiruv qo'shilmasin (server callable'lari).
  @Deprecated('device_bindings client read removed by rules (2026-12-06); use server callables')
  Future<Map<String, dynamic>?> getBinding(String fingerprintHash) async {
    if (!isValidFingerprintHash(fingerprintHash)) return null;
    final doc = await _db
        .collection('device_bindings')
        .doc(normalizeFingerprintHash(fingerprintHash))
        .get();
    return doc.exists ? doc.data() : null;
  }

  /// `device_bindings/{hash}` — faqat hash-format ID; eski ID lar hisobga olinmaydi.
  @Deprecated('device_bindings client read removed by rules (2026-12-06); use server callables')
  Future<bool> isDeviceBound(DeviceFingerprintSnapshot snapshot) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    if (!isValidFingerprintHash(hash)) {
      return false;
    }
    final snap = await _db.collection('device_bindings').doc(hash).get();
    return snap.exists;
  }

  /// Cold start / region warmup — til ekranida fonda chaqiriladi.
  Future<void> warmup() async {
    final opts = HttpsCallableOptions(timeout: const Duration(seconds: 15));
    Future<void> ping(String name) async {
      try {
        await _functions
            .httpsCallable(name, options: opts)
            .call(<String, dynamic>{'warmup': true});
      } catch (_) {}
    }

    await Future.wait([
      ping('checkDeviceBinding'),
      ping('createPhoneSession'),
    ]);
  }

  /// Bindingdan keyin Auth custom token.
  Future<String> createPhoneSession({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    if (!isValidFingerprintHash(hash)) {
      throw StateError('deviceFingerprintHash noto\'g\'ri');
    }
    final callable = _functions.httpsCallable(
      'createPhoneSession',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
    );
    final result = await callable.call<Map<String, dynamic>>({
      'phone': phoneDigits(phone),
      'deviceFingerprintHash': hash,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final token = (data['customToken'] as String?)?.trim() ?? '';
    if (token.isEmpty) {
      throw StateError('customToken bo\'sh');
    }
    return token;
  }

  Future<DeviceBindingCheckResult> checkDeviceBinding({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    if (!isValidFingerprintHash(hash)) {
      throw StateError('deviceFingerprintHash noto\'g\'ri');
    }

    final digits = phoneDigits(phone);
    final payload = <String, dynamic>{
      'phone': digits,
      'deviceFingerprintHash': hash,
      'fingerprint': Map<String, String>.from(snapshot.components),
    };

    Future<DeviceBindingCheckResult> invoke(Duration timeout) async {
      final callable = _functions.httpsCallable(
        'checkDeviceBinding',
        options: HttpsCallableOptions(timeout: timeout),
      );
      final result = await callable.call<Map<String, dynamic>>(payload);
      final data = Map<String, dynamic>.from(result.data as Map);
      return _parseCheckResult(data);
    }

    try {
      return await invoke(const Duration(seconds: 25));
    } on FirebaseFunctionsException catch (e) {
      // Qisqa timeout / cold start: tezroq ikkinchi urinish.
      if (e.code == 'deadline-exceeded') {
        return await invoke(const Duration(seconds: 45));
      }
      rethrow;
    }
  }

  Future<DeviceTransferRequestResult> requestDeviceTransfer({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    if (!isValidFingerprintHash(hash)) {
      throw StateError('deviceFingerprintHash noto\'g\'ri');
    }
    final callable = _functions.httpsCallable(
      'requestDeviceTransfer',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
    );
    final result = await callable.call<Map<String, dynamic>>({
      'phone': phoneDigits(phone),
      'deviceFingerprintHash': hash,
      'fingerprint': Map<String, String>.from(snapshot.components),
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    return DeviceTransferRequestResult(
      status: (data['status'] ?? '').toString(),
      requestId: (data['requestId'] ?? '').toString(),
      expiresAtMs: (data['expiresAtMs'] as num?)?.toInt(),
      oldDeviceLabel: (data['oldDeviceLabel'] ?? '').toString(),
      message: data['message'] as String?,
    );
  }

  Future<DeviceTransferRequestResult> getDeviceTransferStatus({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
    required String requestId,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    final callable = _functions.httpsCallable(
      'getDeviceTransferStatus',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 30)),
    );
    final result = await callable.call<Map<String, dynamic>>({
      'phone': phoneDigits(phone),
      'deviceFingerprintHash': hash,
      'requestId': requestId,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    return DeviceTransferRequestResult(
      status: (data['status'] ?? '').toString(),
      requestId: (data['requestId'] ?? requestId).toString(),
      expiresAtMs: (data['expiresAtMs'] as num?)?.toInt(),
      oldDeviceLabel: (data['oldDeviceLabel'] ?? '').toString(),
      channel: (data['channel'] ?? 'old_device_push').toString(),
    );
  }

  /// «Эски телефоним йўқ»: admin ko'rigi so'rovi (auth yo'q — yangi qurilma).
  /// Bir qurilma uchun qayta chaqirilsa o'sha faol so'rov qaytadi.
  Future<DeviceTransferRequestResult> requestDeviceAdminReview({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
    String note = '',
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    if (!isValidFingerprintHash(hash)) {
      throw StateError('deviceFingerprintHash noto\'g\'ri');
    }
    final callable = _functions.httpsCallable(
      'requestDeviceAdminReview',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
    );
    final result = await callable.call<Map<String, dynamic>>({
      'phone': phoneDigits(phone),
      'deviceFingerprintHash': hash,
      'fingerprint': Map<String, String>.from(snapshot.components),
      if (note.trim().isNotEmpty) 'note': note.trim(),
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    return DeviceTransferRequestResult(
      status: (data['status'] ?? '').toString(),
      requestId: (data['requestId'] ?? '').toString(),
      expiresAtMs: (data['expiresAtMs'] as num?)?.toInt(),
      oldDeviceLabel: (data['oldDeviceLabel'] ?? '').toString(),
      channel: (data['channel'] ?? 'admin_review').toString(),
    );
  }

  /// `fingerprint` ham yuboriladi: OS yangilanishidan keyin hash siljigan
  /// bo'lsa server shu o'rnatmani bog'langan qurilma deb taniydi (2026-11-28).
  Future<DeviceTransferRespondResult> respondDeviceTransfer({
    required String requestId,
    required bool approve,
    required DeviceFingerprintSnapshot snapshot,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    final callable = _functions.httpsCallable(
      'respondDeviceTransfer',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
    );
    final result = await callable.call<Map<String, dynamic>>({
      'requestId': requestId,
      'approve': approve,
      'deviceFingerprintHash': hash,
      'fingerprint': Map<String, String>.from(snapshot.components),
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    return DeviceTransferRespondResult(
      status: (data['status'] ?? '').toString(),
      reauthRequired: data['reauthRequired'] == true,
    );
  }

  Future<List<DeviceTransferPendingItem>> listMyPendingDeviceTransfers({
    required DeviceFingerprintSnapshot snapshot,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    final callable = _functions.httpsCallable(
      'listMyPendingDeviceTransfers',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 30)),
    );
    final result = await callable.call<Map<String, dynamic>>({
      'deviceFingerprintHash': hash,
      'fingerprint': Map<String, String>.from(snapshot.components),
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final raw = data['items'];
    if (raw is! List) return const [];
    return raw.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return DeviceTransferPendingItem(
        requestId: (m['requestId'] ?? '').toString(),
        newDeviceLabel: (m['newDeviceLabel'] ?? '').toString(),
        expiresAtMs: (m['expiresAtMs'] as num?)?.toInt(),
        platform: (m['platform'] ?? '').toString(),
        approxCity: (m['approxCity'] ?? '').toString(),
        channel: (m['channel'] ?? 'old_device_push').toString(),
        createdAtMs: (m['createdAtMs'] as num?)?.toInt(),
      );
    }).where((e) => e.requestId.isNotEmpty).toList();
  }

  /// Bog'langan (shu) telefon uchun yangi token — «Йўқ» dan keyin server barcha
  /// sessiyalarni bekor qilganda jim qayta kirish. Ishonchli bo'lmasa `null`.
  Future<String?> trustedTokenForThisDevice({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
  }) async {
    final result = await checkDeviceBinding(phone: phone, snapshot: snapshot);
    if (result.status != DeviceBindingStatus.trustedDevice) return null;
    final token = (result.customToken ?? '').trim();
    if (token.isNotEmpty) return token;
    return createPhoneSession(phone: phone, snapshot: snapshot);
  }

  Future<void> registerDeviceBinding({
    required String phone,
    required DeviceFingerprintSnapshot snapshot,
    required String verifiedMethod,
    String? adminCode,
  }) async {
    final hash = normalizeFingerprintHash(snapshot.hash);
    if (!isValidFingerprintHash(hash)) {
      throw StateError('deviceFingerprintHash noto\'g\'ri');
    }

    final callable = _functions.httpsCallable(
      'registerDeviceBinding',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
    );
    final digits = phoneDigits(phone);
    await callable.call<Map<String, dynamic>>({
      'phone': digits,
      'verifiedMethod': verifiedMethod,
      'deviceFingerprintHash': hash,
      'fingerprint': Map<String, String>.from(snapshot.components),
      if (adminCode != null && adminCode.isNotEmpty) 'adminCode': adminCode,
    });
  }

  /// `users/{uid}.security.deviceTrustMode == limited` (24s peer-transfer).
  Future<bool> isDeviceTrustLimited(String phone) async {
    final uid = canonicalPhoneId(phone);
    if (uid.length < 12) return false;
    final snap = await _db.collection('users').doc(uid).get();
    if (!snap.exists) return false;
    return deviceTrustLimitedFrom(snap.data());
  }

  Stream<bool> watchDeviceTrustLimited(String phone) {
    final uid = canonicalPhoneId(phone);
    if (uid.length < 12) {
      return Stream<bool>.value(false);
    }
    return _db
        .collection('users')
        .doc(uid)
        .snapshots()
        .map((snap) => snap.exists && deviceTrustLimitedFrom(snap.data()));
  }

  /// `users/{uid}` маълумотидан: `security.deviceTrustMode == limited` ва муддати ўтмаган. Ҳамён экрани
  /// битта user оқимидан шу билан ҳисоблайди (тезлик аудити 2-тўлқин, эга 2026-12-15) — ягона манба.
  static bool deviceTrustLimitedFrom(Map<String, dynamic>? data) {
    final sec = data?['security'];
    if (sec is! Map) return false;
    if ((sec['deviceTrustMode'] ?? '').toString() != 'limited') return false;
    final until = sec['deviceTrustUntil'];
    if (until is Timestamp) {
      return until.toDate().isAfter(DateTime.now());
    }
    return true;
  }

  DeviceBindingCheckResult _parseCheckResult(Map<String, dynamic> data) {
    final statusRaw = (data['status'] ?? '').toString();
    final status = switch (statusRaw) {
      'trusted_device' => DeviceBindingStatus.trustedDevice,
      'needs_verification' => DeviceBindingStatus.needsVerification,
      'device_bound_other_phone' => DeviceBindingStatus.deviceBoundOtherPhone,
      'phone_bound_other_device' => DeviceBindingStatus.phoneBoundOtherDevice,
      'blocked' => DeviceBindingStatus.blocked,
      _ => DeviceBindingStatus.unknown,
    };
    return DeviceBindingCheckResult(
      status: status,
      customToken: data['customToken'] as String?,
      message: data['message'] as String?,
      failedAttempts: (data['failedAttempts'] as num?)?.toInt() ?? 0,
      selfServeAvailable: data['selfServeAvailable'] == true,
      oldDeviceLabel: (data['oldDeviceLabel'] ?? '').toString(),
      selfServeHint: (data['selfServeHint'] ?? '').toString(),
      retryAfterMs: (data['retryAfterMs'] as num?)?.toInt() ?? 0,
      adminReviewAvailable: data['adminReviewAvailable'] == true,
      reason: (data['reason'] ?? '').toString(),
      code: (data['code'] ?? '').toString(),
    );
  }
}
