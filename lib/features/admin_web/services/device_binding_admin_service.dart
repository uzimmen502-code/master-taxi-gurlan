import 'package:cloud_functions/cloud_functions.dart';

/// `adminListDeviceBindings` qatori (ega 2026-12-06). To'liq hash KELMAYDI va ko'rsatilmaydi:
/// [ref] — faqat admin amallari uchun (`deviceFingerprintHash`), ekranda — [keyPrefix].
class AdminDeviceBindingItem {
  const AdminDeviceBindingItem({
    required this.ref,
    required this.keyPrefix,
    this.legacy = false,
    this.phone = '',
    this.verifiedMethod = '',
    this.platform = '',
    this.label = '',
    this.isBlocked = false,
    this.failedAttempts = 0,
    this.firstRegisteredAtMs,
    this.lastSeenAtMs,
    this.updatedAtMs,
  });

  factory AdminDeviceBindingItem.fromMap(Map<dynamic, dynamic> m) {
    String s(Object? v) => v?.toString().trim() ?? '';
    int? ms(Object? v) => v is num ? v.toInt() : null;
    return AdminDeviceBindingItem(
      ref: s(m['ref']),
      keyPrefix: s(m['keyPrefix']),
      legacy: m['legacy'] == true,
      phone: s(m['phone']),
      verifiedMethod: s(m['verifiedMethod']),
      platform: s(m['platform']),
      label: s(m['label']),
      isBlocked: m['isBlocked'] == true,
      failedAttempts: ms(m['failedAttempts']) ?? 0,
      firstRegisteredAtMs: ms(m['firstRegisteredAtMs']),
      lastSeenAtMs: ms(m['lastSeenAtMs']),
      updatedAtMs: ms(m['updatedAtMs']),
    );
  }

  /// 64-hex binding kaliti; eski format qatorlarda bo'sh ('').
  final String ref;
  final String keyPrefix;
  final bool legacy;
  final String phone;
  final String verifiedMethod;
  final String platform;

  /// `brand model`.
  final String label;
  final bool isBlocked;
  final int failedAttempts;
  final int? firstRegisteredAtMs;
  final int? lastSeenAtMs;
  final int? updatedAtMs;

  /// Admin amallari (tasdiqlash/blok/rad) faqat yangi formatda; eski format — migratsiyadan keyin.
  bool get actionable => ref.isNotEmpty && !legacy;

  /// Saralash vaqti: yangilangan → oxirgi ko'rilgan → ro'yxatdan o'tgan.
  int? get sortAtMs => updatedAtMs ?? lastSeenAtMs ?? firstRegisteredAtMs;
}

/// `adminListDeviceBindings` javobi.
class AdminDeviceBindingsPage {
  const AdminDeviceBindingsPage({
    this.items = const [],
    this.total = 0,
    this.legacyCount = 0,
  });

  factory AdminDeviceBindingsPage.fromMap(Object? data) {
    final m = data is Map ? data : const {};
    final raw = m['items'] is List ? m['items'] as List : const [];
    final items = [
      for (final e in raw)
        if (e is Map) AdminDeviceBindingItem.fromMap(e),
    ];
    int n(Object? v) => v is num ? v.toInt() : 0;
    return AdminDeviceBindingsPage(
      items: sortAdminDeviceBindings(items),
      total: m['total'] is num ? n(m['total']) : items.length,
      legacyCount: n(m['legacyCount']),
    );
  }

  final List<AdminDeviceBindingItem> items;
  final int total;
  final int legacyCount;
}

/// Eng yangisi tepada; vaqti yo'qlar — oxirida.
List<AdminDeviceBindingItem> sortAdminDeviceBindings(List<AdminDeviceBindingItem> items) {
  final list = [...items];
  list.sort((a, b) {
    final at = a.sortAtMs;
    final bt = b.sortAtMs;
    if (at == null && bt == null) return 0;
    if (at == null) return 1;
    if (bt == null) return -1;
    return bt.compareTo(at);
  });
  return list;
}

/// Bir telefon raqamiga 2+ qurilma (avval `userId` / `signals` bo'yicha edi — bu maydonlar endi
/// kelmaydi). Ko'p qurilmalisi tepada, teng bo'lsa raqam bo'yicha.
List<({String phone, List<AdminDeviceBindingItem> devices})> groupAdminDeviceBindingsByPhone(
  List<AdminDeviceBindingItem> items,
) {
  final byPhone = <String, List<AdminDeviceBindingItem>>{};
  for (final it in items) {
    if (it.phone.isEmpty) continue;
    byPhone.putIfAbsent(it.phone, () => []).add(it);
  }
  final groups = [
    for (final e in byPhone.entries)
      if (e.value.length >= 2) (phone: e.key, devices: sortAdminDeviceBindings(e.value)),
  ];
  groups.sort((a, b) {
    final byCount = b.devices.length.compareTo(a.devices.length);
    return byCount != 0 ? byCount : a.phone.compareTo(b.phone);
  });
  return groups;
}

/// Yangi composite device binding — admin tasdiqlash (Cloud Functions).
class DeviceBindingAdminService {
  DeviceBindingAdminService({FirebaseFunctions? functions})
      : _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFunctions _functions;

  /// Ega 2026-12-06: klient `device_bindings` ni o'zi `list` qilmaydi (rules yopadi) — server
  /// (`adminListDeviceBindings`, us-central1) admin huquqini tekshirib, xavfsiz maydonlarni beradi.
  /// [limit] 1..300. Xato — `FirebaseFunctionsException` (ekran ko'rsatadi).
  Future<AdminDeviceBindingsPage> listBindings({int limit = 300, String? phone}) async {
    final res = await _functions.httpsCallable('adminListDeviceBindings').call<Object?>({
      'limit': limit.clamp(1, 300),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
    });
    return AdminDeviceBindingsPage.fromMap(res.data);
  }

  // `setAutoApprove` (adminSetDeviceBindingAutoApprove) olib tashlandi — ega 2026-11-28: server sozlamani
  // e'tiborsiz qoldiradi, admin UI'da kalit yo'q.

  Future<String?> autoApprove({
    required String adminPhone,
    required String deviceFingerprintHash,
    String? phone,
  }) async {
    try {
      final fn = _functions.httpsCallable('adminAutoApproveDeviceBinding');
      await fn.call(<String, dynamic>{
        'adminPhone': adminPhone,
        'deviceFingerprintHash': deviceFingerprintHash,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
      });
      return null;
    } on FirebaseFunctionsException catch (e) {
      return e.message ?? e.code;
    } catch (e) {
      return 'Xatolik: $e';
    }
  }

  Future<String?> manualApprove({
    required String adminPhone,
    required String deviceFingerprintHash,
    required String phone,
  }) async {
    try {
      final fn = _functions.httpsCallable('adminManualApproveDeviceBinding');
      await fn.call(<String, dynamic>{
        'adminPhone': adminPhone,
        'deviceFingerprintHash': deviceFingerprintHash,
        'phone': phone,
      });
      return null;
    } on FirebaseFunctionsException catch (e) {
      return e.message ?? e.code;
    } catch (e) {
      return 'Xatolik: $e';
    }
  }

  Future<String?> unblock({
    required String adminPhone,
    required String deviceFingerprintHash,
  }) async {
    try {
      final fn = _functions.httpsCallable('adminUnblockDeviceBinding');
      await fn.call(<String, dynamic>{
        'adminPhone': adminPhone,
        'deviceFingerprintHash': deviceFingerprintHash,
      });
      return null;
    } on FirebaseFunctionsException catch (e) {
      return e.message ?? e.code;
    } catch (e) {
      return 'Xatolik: $e';
    }
  }

  Future<String?> reject({
    required String adminPhone,
    required String deviceFingerprintHash,
  }) async {
    try {
      final fn = _functions.httpsCallable('adminRejectDeviceBinding');
      await fn.call(<String, dynamic>{
        'adminPhone': adminPhone,
        'deviceFingerprintHash': deviceFingerprintHash,
      });
      return null;
    } on FirebaseFunctionsException catch (e) {
      return e.message ?? e.code;
    } catch (e) {
      return 'Xatolik: $e';
    }
  }
}
