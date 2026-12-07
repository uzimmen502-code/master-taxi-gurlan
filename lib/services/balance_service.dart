import 'package:cloud_functions/cloud_functions.dart';

/// Кошелёк (қайтим, сут кредити) — Cloud Functions орқали.
class BalanceService {
  BalanceService._();

  static final FirebaseFunctions _fn = FirebaseFunctions.instance;

  static Future<Map<String, dynamic>> creditChange({
    required String userPhone,
    required int orderTotal,
    required int cashPaid,
    required String refType,
    required String refId,
    required String module,
    required String idempotencyKey,
    String? operatorPhone,
  }) async {
    final callable = _fn.httpsCallable('creditChange');
    final result = await callable.call(<String, dynamic>{
      'userPhone': userPhone,
      'orderTotal': orderTotal,
      'cashPaid': cashPaid,
      'refType': refType,
      'refId': refId,
      'module': module,
      'idempotencyKey': idempotencyKey,
      if (operatorPhone != null && operatorPhone.isNotEmpty)
        'operatorPhone': operatorPhone,
    });
    return Map<String, dynamic>.from(result.data as Map);
  }

  /// Birthday bonus — admin Phone Auth + `grantBirthdayBonus` CF.
  static Future<Map<String, dynamic>> grantBirthdayBonus({
    required String uid,
    required int year,
    required int amount,
    String operatorPhone = '',
  }) async {
    final callable = _fn.httpsCallable('grantBirthdayBonus');
    final result = await callable.call(<String, dynamic>{
      'uid': uid,
      'year': year,
      // Сумма серверда (`settings/birthday_bonus`); бу ерда фақат экран эскирмаганини текшириш учун.
      'amount': amount,
      if (operatorPhone.isNotEmpty) 'operatorPhone': operatorPhone,
    });
    return Map<String, dynamic>.from(result.data as Map);
  }

  /// Birthday bonus суммаси — сервердан (эга 2026-12-07): `{amount, version, source, cap, blockedReason}`.
  static Future<BirthdayBonusSettings> getBirthdayBonusSettings() async {
    final result = await _fn.httpsCallable('adminGetBirthdayBonusSettings').call(<String, dynamic>{});
    return BirthdayBonusSettings.fromMap(Map<String, dynamic>.from(result.data as Map));
  }

  /// Суммани ўзгартириш — ягона йўл (версия текшируви + admin_audit серверда). Бутун сўм.
  static Future<void> setBirthdayBonusAmount({
    required int amount,
    required int expectedVersion,
  }) async {
    await _fn.httpsCallable('adminSetBirthdayBonusAmount').call(<String, dynamic>{
      'amount': amount,
      'expectedVersion': expectedVersion,
    });
  }
}

/// `adminGetBirthdayBonusSettings` жавоби (пул — бутун сўм).
class BirthdayBonusSettings {
  const BirthdayBonusSettings({
    required this.amount,
    required this.version,
    required this.cap,
    this.blockedReason,
  });

  final int amount;
  final int version;
  final int cap;

  /// `BIRTHDAY_BONUS_DISABLED` / `BIRTHDAY_BONUS_OVER_CAP` — бериш мумкин эмас.
  final String? blockedReason;

  factory BirthdayBonusSettings.fromMap(Map<String, dynamic> m) {
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    final reason = m['blockedReason'];
    return BirthdayBonusSettings(
      amount: asInt(m['amount']),
      version: asInt(m['version']),
      cap: asInt(m['cap']),
      blockedReason: reason is String && reason.isNotEmpty ? reason : null,
    );
  }
}
