// «Илова пульси» — фаол фойдаланувчилар (эга 2026-12-25 «рухсат бошла»): кирган фойдаланувчи `users/{uid}.lastActiveAt`
// ни Тошкент кунига БИР МАРТА ёзади (илова очилганда ва фонга чиқиб қайтганда). Сервер кунлик ҳисоботда
// «кеча 00:00 дан бери фаол»ларни count() билан санайди (functions/ops_cost_report.js loadPulse); эски
// `dailyReport20` ҳам шу майдонга таянарди (ҳеч ким ёзмасди).
// Нарх: 1 ёзув/фойдаланувчи/кун + users trigger'лари (onUserProfileReady — профил майдонлари ўзгармаса 0 ўқиш;
// onUserShellRevived — `deleted` бўлмаса дарҳол қайтади). Rules ўзгармади: эгаси ўз ҳужжатини янгилайди
// (fcm `_saveToken` йўли), `lastActiveAt` ҳимояланган рўйхатда эмас (functions/test/users_role_rules.test.js G4).
// Ёзув хато бўлса кун калити сақланмайди — кейинги очилишда қайта (ҳар очилишда кўпи билан 1 уриниш).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils/formatters.dart';

/// Қурилмада охирги ёзилган Тошкент куни (`YYYY-MM-DD`).
const String kUserActivityPingDayKey = 'user_activity_ping_day_v1';

/// Соф мантиқ (тестланади): бугун ҳали ёзилмаганми.
bool userActivityPingDue({required String? lastPingDay, required String todayKey}) => lastPingDay != todayKey;

class UserActivityPing {
  UserActivityPing._();

  /// Кунига бир марта `users/{uid}.lastActiveAt = serverTimestamp`. Қайтаради: ёзилдими.
  /// [write] — тестда алмаштирилади (сукут — Firestore merge).
  static Future<bool> pingIfNeeded({
    DateTime? now,
    SharedPreferences? prefs,
    Future<void> Function(String uid)? write,
  }) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final phone = p.getString('user_phone') ?? '';
      if (phone.isEmpty) return false; // кирмаган — ёзилмайди
      final todayKey = tashkentDayKey(now ?? DateTime.now());
      if (!userActivityPingDue(lastPingDay: p.getString(kUserActivityPingDayKey), todayKey: todayKey)) return false;
      await (write ?? _writeFirestore)(canonicalPhoneId(phone));
      // Фақат сервер қабул қилгандан кейин — акс ҳолда кейинги очилишда қайта уринилади.
      await p.setString(kUserActivityPingDayKey, todayKey);
      return true;
    } catch (e) {
      debugPrint('[UserActivityPing] $e');
      return false;
    }
  }

  static Future<void> _writeFirestore(String uid) => FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .set({'lastActiveAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
}
