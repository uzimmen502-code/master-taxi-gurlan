import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils/formatters.dart';
import 'user_audience.dart';

/// Foydalanuvchi roli: **admin/superadmin/dispatcher** faqat Firestore орқали.
///
/// Mobil ilovada SharedPreferences (APK yangilanganda ham) админ ролини
/// ishonchli deb qabul qilmaymiz — serverdagi `users/{uid}.role` bilan tekshiramiz.
class UserRoleSync {
  UserRoleSync({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  static const privilegedRoles = {'admin', 'superadmin', 'dispatcher'};

  static bool isPrivileged(String role) =>
      privilegedRoles.contains(role.trim().toLowerCase());

  /// Ҳайдовчи ҳуқуқи олингач аудитория белгисини дарҳол ёқиш. Эски
  /// `user_role = driver` ЭНДИ ёзилмайди (ҳайдовчилик — ҳуқуқ, `UserAudience`).
  static Future<void> forceSyncDriver() => UserAudience.saveTaxiDriver(true);

  /// Firestore ustuvor (faqat privileged); aks holda server yoki local.
  static String reconcile({
    required String localRole,
    required String? firestoreRole,
  }) {
    const protectedRoles = {'admin', 'superadmin', 'dispatcher'};
    final fs = (firestoreRole ?? '').trim();
    final fsNorm = fs.toLowerCase();

    // Firestore admin role ALWAYS wins — never overwrite with local prefs
    if (protectedRoles.contains(fsNorm)) return fsNorm;

    final local = localRole.trim().isEmpty ? 'user' : localRole.trim();
    if (isPrivileged(local)) {
      return fs.isNotEmpty ? fsNorm : 'user';
    }
    final localNorm = local.toLowerCase();
    // Profil PIN — local `courier` serverda `user`/bo'sh bo'lsa ham saqlansin.
    if (localNorm == 'courier' &&
        (fsNorm.isEmpty || fsNorm == 'user')) {
      return 'courier';
    }
    if (fs.isNotEmpty) return fsNorm;
    return local;
  }

  Future<String?> fetchFirestoreRole(String uid) async {
    if (phoneDigits(uid).length < 9) return null;
    try {
      for (final id in userDocIdCandidates(uid)) {
        final snap = await _db.collection('users').doc(id).get();
        if (snap.exists) {
          return snap.data()?['role'] as String?;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// `user_phone` бўйича ролни Firestore билан moslashtiradi, prefs'ни янгилaydi.
  Future<String> syncToPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final local = prefs.getString('user_role') ?? 'user';
    final phone = prefs.getString('user_phone') ?? '';
    final uid = phoneDigits(phone);

    if (uid.length < 9) {
      if (isPrivileged(local)) {
        await prefs.setString('user_role', 'user');
        return 'user';
      }
      return local;
    }

    final fsRole = await fetchFirestoreRole(uid);
    return applyToPreferences(prefs, localRole: local, firestoreRole: fsRole);
  }

  /// [syncToPreferences] нинг ўқишсиз қисми: сервер роли аллақачон ўқилган ҳужжатдан олинганда (профил `users/{uid}`
  /// ни битта ўқишда олади — аудит H8, 2026-12-07). [reconcile] натижаси prefs'га ёзилади.
  static Future<String> applyToPreferences(
    SharedPreferences prefs, {
    required String localRole,
    required String? firestoreRole,
  }) async {
    final resolved = reconcile(localRole: localRole, firestoreRole: firestoreRole);
    if (resolved != localRole) {
      await prefs.setString('user_role', resolved);
    }
    return resolved;
  }
}

/// Client `updateProfile` / `quickSaveRole` учун рухсат etilgan rollar.
bool isClientAssignableRole(String role) {
  const allowed = {'user', 'courier'};
  return allowed.contains(role.trim().toLowerCase());
}
