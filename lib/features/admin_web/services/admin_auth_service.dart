import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/utils/formatters.dart' as fmt;
import '../../qr_login/data/qr_login_api.dart';
import '../../qr_login/qr_login_codes.dart';
import '../../qr_login/services/qr_session_keeper.dart';

/// Panel sessiyasini qaysi belgi bilan tiklash mumkin ([AdminAuthService.restoreModeFor]).
enum AdminRestoreMode { none, pin, qr }

/// Admin web auth: panel roli bor telefon + SHAXSIY PIN (`adminWebSignIn`
/// custom token; ega qarori 2026-10-08, admin audit D-1 — avval faqat
/// telefon yetarli edi). Umumiy maxfiy kod bilan kirish o'chirilgan (D-5).
///
/// Ega 2026-11-29 («2»-variant): asosiy yo'l — QR orqali (PIN'siz): bog'langan AVA telefoni (panel
/// roli bilan) admin QR'ni skanerlab tasdiqlaydi → [signInWithQr]. Sessiya foydalanuvchi QR kabi:
/// Firebase Auth SESSION persistence (brauzer yopilsa tugaydi) + server heartbeat ([QrSessionKeeper]);
/// server har heartbeat'da panel rolini tekshiradi. Telefon + PIN — zaxira yo'l (o'zgarmagan).
class AdminAuthService extends ChangeNotifier {
  AdminAuthService({FirebaseFirestore? db, QrLoginApi? qrApi})
      : _db = db ?? FirebaseFirestore.instance,
        _qrApiOverride = qrApi;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  QrLoginApi? _qrApiOverride;
  QrLoginApi get _qrApi => _qrApiOverride ??= FirebaseQrLoginApi();

  static const _kPhoneKey = 'admin_web_phone';

  /// PIN bilan ochilgan panel sessiyasining Firebase uid'i (qarang [restoreSession]).
  static const _kPinUidKey = 'admin_web_pin_uid';

  /// QR bilan ochilgan panel sessiyasi: Firebase uid + server web sessiya ID + heartbeat oralig'i.
  /// Ilova (`/`) QR kalitlaridan (`qr_ws_*`) ALOHIDA — bitta origin, localStorage umumiy.
  static const kQrUidKey = 'admin_web_qr_uid';
  static const kQrWsKey = 'admin_web_qr_ws';
  static const kQrHbKey = 'admin_web_qr_hb_ms';

  QrSessionKeeper? _qrKeeper;

  /// Joriy panel sessiyasi QR orqali ochilgan (PIN o'zgartirish taklifi ko'rsatilmaydi).
  bool get isQrSession => _qrKeeper != null;

  /// Sof qaror (testlanadi): shu brauzerda PIN bilan ochilgan uid → PIN; QR bilan ochilgan uid +
  /// sessiya ID → QR (server heartbeat bilan qo'shimcha tekshiriladi); aks holda tiklanmaydi.
  static AdminRestoreMode restoreModeFor({
    required String uid,
    String? pinUid,
    String? qrUid,
    String? qrWebSessionId,
  }) {
    if (uid.isEmpty) return AdminRestoreMode.none;
    if (pinUid == uid) return AdminRestoreMode.pin;
    if (qrUid == uid && (qrWebSessionId ?? '').isNotEmpty) return AdminRestoreMode.qr;
    return AdminRestoreMode.none;
  }

  String? _phone;
  String? _phoneDigits;
  String? _displayName;
  String? _role;

  bool isSendingOtp = false;
  bool isVerifyingOtp = false;
  String? otpError;

  /// Superadmin bergan (vaqtinchalik) PIN bilan kirildi — admin uni
  /// almashtirishi kerak (`AdminShell` taklif qiladi).
  bool mustChangePin = false;

  bool get isLoggedIn => _phoneDigits != null && _phoneDigits!.isNotEmpty;

  String? get phone => _phone;
  String? get phoneDigits => _phoneDigits;
  String? get displayName => _displayName;
  String? get role => _role;

  bool get isFinanceReader {
    final r = (_role ?? '').trim().toLowerCase();
    return r == 'finance' || r == 'auditor' || r == 'superadmin';
  }

  bool get isSuperAdmin {
    final r = (_role ?? '').trim().toLowerCase();
    return r == 'superadmin';
  }

  /// Пул амаллари (payout, инкасса, cash exchange, давр қулфи, Telegram
  /// ҳамён) — серверда `requireCallerRoles(['superadmin', 'finance'])`.
  /// Auditor фақат кўради (SoD) — тугмалар унга кўрсатилмайди.
  bool get canWriteFinance {
    final r = (_role ?? '').trim().toLowerCase();
    return r == 'finance' || r == 'superadmin';
  }

  /// Buyurtma va kuryer operatori (buyurtma doskasi). Ega 2026-12-07 (variant A): dispatcher faqat
  /// shu doirada — boshqa bo'limlar admin/superadmin (`admin_shell.dart` `_SectionAccess.dispatch`).
  bool get isOpsAdmin {
    final r = (_role ?? '').trim().toLowerCase();
    return r == 'admin' || r == 'superadmin' || r == 'dispatcher';
  }

  /// Foydalanuvchilar bo'limi (rol berish).
  bool get canManageUsers {
    final r = (_role ?? '').trim().toLowerCase();
    return r == 'admin' || r == 'superadmin';
  }

  /// Privileged rollar: finance / auditor / admin / superadmin.
  bool get canAssignPrivilegedRoles => isSuperAdmin;

  /// UI yorliq.
  String get roleDisplayLabel {
    switch ((_role ?? '').trim().toLowerCase()) {
      case 'superadmin':
        return 'Super Admin';
      case 'admin':
        return 'Admin';
      case 'finance':
        return 'Buxgalter';
      case 'auditor':
        return 'Auditor';
      case 'dispatcher':
        return 'Dispatcher';
      case 'seller':
        return 'Sotuvchi';
      default:
        return _role ?? 'user';
    }
  }

  static bool _isPanelRole(String? role) {
    final r = (role ?? '').trim().toLowerCase();
    return r == 'admin' ||
        r == 'superadmin' ||
        r == 'dispatcher' ||
        r == 'finance' ||
        r == 'auditor';
  }

  static List<String> _userDocIdCandidates(String rawPhone) =>
      fmt.userDocIdCandidates(rawPhone);

  Future<DocumentSnapshot<Map<String, dynamic>>?> _findUserDoc(
      String rawPhone) async {
    for (final id in _userDocIdCandidates(rawPhone)) {
      final snap = await _db.collection('users').doc(id).get();
      if (snap.exists) return snap;
    }
    return null;
  }

  Future<String?> _savedPhoneRaw() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kPhoneKey);
  }

  /// Saqlangan telefon (kirish formasini to'ldirish uchun; PIN saqlanmaydi).
  Future<String?> savedPhone() => _savedPhoneRaw();

  /// Brauzerdagi Firebase Auth sessiyasini tiklash. Avval sessiya bo'lmasa
  /// saqlangan telefon bilan PIN'siz qayta kirilardi — endi PIN kerak.
  ///
  /// Ilova (`/`) va panel (`/admin/`) bitta origin — Firebase Auth sessiyasi umumiy. Shuning uchun
  /// foydalanuvchi ilovasidagi sessiya (masalan kompyuterda QR orqali kirish, 2026-11-28) panelni
  /// PIN'siz ochmasin: faqat shu brauzerda PIN bilan ochilgan sessiya (uid mos) tiklanadi. Aks holda
  /// kirish formasi ko'rinadi; ilova sessiyasi o'chirilmaydi.
  ///
  /// QR bilan ochilgan sessiya (ega 2026-11-29): Firebase SESSION persistence — brauzer yopilsa
  /// foydalanuvchi yo'qoladi va QR belgisi tozalanadi. Vkladka yangilansa — server sessiyasi
  /// heartbeat bilan tekshiriladi (tugagan/rol olingan bo'lsa tiklanmaydi).
  Future<void> restoreSession() async {
    final user = _auth.currentUser;
    final prefs = await SharedPreferences.getInstance();
    if (user == null) {
      await _clearQrMarker(prefs);
      return;
    }
    final mode = restoreModeFor(
      uid: user.uid,
      pinUid: prefs.getString(_kPinUidKey),
      qrUid: prefs.getString(kQrUidKey),
      qrWebSessionId: prefs.getString(kQrWsKey),
    );
    if (mode == AdminRestoreMode.none) return;
    String qrWs = '';
    if (mode == AdminRestoreMode.qr) {
      qrWs = prefs.getString(kQrWsKey) ?? '';
      try {
        await _qrApi.heartbeat(qrWs);
      } on QrLoginException catch (e) {
        if (QrSessionKeeper.isEndCode(e.code)) await _clearQrMarker(prefs);
        return;
      } catch (_) {
        return;
      }
    }
    try {
      await user.getIdToken(true);
      var rawPhone = user.phoneNumber ?? '';
      if (rawPhone.isEmpty) {
        final claims = await user.getIdTokenResult();
        rawPhone = (claims.claims?['phone_number'] as String?) ?? '';
      }
      if (rawPhone.isNotEmpty) {
        final snap = await _findUserDoc(rawPhone);
        if (snap != null && _isPanelRole(snap.data()?['role'] as String?)) {
          await _applyAdminSession(rawPhone: rawPhone, snap: snap);
          if (mode == AdminRestoreMode.qr) {
            _startQrKeeper(qrWs, prefs.getInt(kQrHbKey) ?? 5 * 60 * 1000);
          }
          return;
        }
      }
    } catch (_) {
      await _auth.signOut();
    }
  }

  /// Panel roli bor telefon + shaxsiy PIN — `adminWebSignIn` → custom token.
  Future<String?> signInWithPhonePin(String rawPhone, String pin) async {
    final digits = fmt.phoneDigits(rawPhone);
    if (digits.length < 9) {
      return 'Telefon raqamini to\'liq kiriting';
    }
    final p = pin.trim();
    if (!RegExp(r'^\d{6,12}$').hasMatch(p)) {
      return 'PIN — 6–12 та рақам';
    }
    isVerifyingOtp = true;
    otpError = null;
    notifyListeners();
    try {
      final callable =
          FirebaseFunctions.instance.httpsCallable('adminWebSignIn');
      final result = await callable.call<Map<String, dynamic>>({
        'phone': digits,
        'pin': p,
      });
      final data = result.data;
      final token = data['token'] as String?;
      if (token == null || token.isEmpty) {
        return 'Kirish tokeni olinmadi';
      }
      mustChangePin = data['mustChangePin'] == true;
      // Shu vkladkada avval QR (SESSION) bilan kirilgan bo'lsa ham PIN yo'li avvalgidek LOCAL qoladi.
      if (kIsWeb) await _auth.setPersistence(Persistence.LOCAL);
      await _auth.signInWithCustomToken(token);
      await _auth.currentUser?.getIdToken(true);
      final snap = await _findUserDoc(rawPhone);
      if (snap == null) {
        await _auth.signOut();
        return 'Bu telefon Firestore\'da topilmadi.';
      }
      final role = snap.data()?['role'] as String? ?? '';
      if (!_isPanelRole(role)) {
        await _auth.signOut();
        return 'Siz admin emassiz (hozirgi rol: ${role.isEmpty ? 'user' : role}).';
      }
      await _applyAdminSession(rawPhone: rawPhone, snap: snap);
      final uid = _auth.currentUser?.uid ?? '';
      if (uid.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kPinUidKey, uid);
        await _clearQrMarker(prefs);
      }
      return null;
    } on FirebaseFunctionsException catch (e) {
      return e.message ?? e.code;
    } on FirebaseAuthException catch (e) {
      return e.message ?? e.code;
    } catch (e) {
      return 'Xatolik: $e';
    } finally {
      isVerifyingOtp = false;
      notifyListeners();
    }
  }

  /// QR orqali (PIN'siz, ega 2026-11-29): server `qrLoginConsume` (target admin) bergan token.
  /// Server rolni approve/consume'da tekshirgan; bu yerda Firestore'dagi rol yana tekshiriladi
  /// (UI uchun). `null` — muvaffaqiyat, aks holda foydalanuvchiga matn.
  Future<String?> signInWithQr(QrConsumeResult r) async {
    if (r.target != kQrTargetAdmin || r.customToken.isEmpty || r.webSessionId.isEmpty) {
      return 'Бу QR админ панел учун эмас. Саҳифани янгиланг.';
    }
    isVerifyingOtp = true;
    otpError = null;
    notifyListeners();
    try {
      // Brauzer yopilsa chiqsin (foydalanuvchi QR kabi; LOCAL emas).
      if (kIsWeb) await _auth.setPersistence(Persistence.SESSION);
      await _auth.signInWithCustomToken(r.customToken);
      await _auth.currentUser?.getIdToken(true);
      final snap = await _findUserDoc(r.phone);
      final role = snap?.data()?['role'] as String? ?? '';
      if (snap == null || !_isPanelRole(role)) {
        await _endQrServerSession(r.webSessionId);
        await _auth.signOut();
        return 'Сизда админ панел роли йўқ.';
      }
      mustChangePin = false;
      await _applyAdminSession(rawPhone: r.phone, snap: snap);
      final prefs = await SharedPreferences.getInstance();
      // Sessiya turi bitta: QR bilan kirilgach eski PIN belgisi olib tashlanadi.
      await prefs.remove(_kPinUidKey);
      await prefs.setString(kQrUidKey, _auth.currentUser?.uid ?? '');
      await prefs.setString(kQrWsKey, r.webSessionId);
      await prefs.setInt(kQrHbKey, r.heartbeatIntervalMs);
      _startQrKeeper(r.webSessionId, r.heartbeatIntervalMs);
      return null;
    } on FirebaseAuthException catch (e) {
      debugPrint('[admin_qr] sign-in: ${e.code}');
      return 'Киришни якунлаб бўлмади. Қайта уриниб кўринг.';
    } catch (e) {
      debugPrint('[admin_qr] sign-in: $e');
      return 'Киришни якунлаб бўлмади. Қайта уриниб кўринг.';
    } finally {
      isVerifyingOtp = false;
      notifyListeners();
    }
  }

  void _startQrKeeper(String webSessionId, int heartbeatIntervalMs) {
    _qrKeeper?.stop();
    if (!kIsWeb) return;
    _qrKeeper = QrSessionKeeper(
      api: _qrApi,
      webSessionId: webSessionId,
      intervalMs: heartbeatIntervalMs,
      // Telefondan «Чиқиш», boshqa kompyuterda admin kirish, rol olindi, jimlik — panel yopiladi.
      onEnded: () => unawaited(logout(serverAlreadyEnded: true)),
    )..start();
  }

  Future<void> _endQrServerSession(String webSessionId) async {
    try {
      await _qrApi.revokeSelf(webSessionId);
    } catch (e) {
      debugPrint('[admin_qr] self revoke: $e');
    }
  }

  Future<void> _clearQrMarker(SharedPreferences prefs) async {
    for (final k in const [kQrUidKey, kQrWsKey, kQrHbKey]) {
      await prefs.remove(k);
    }
  }

  // `signInWithCode` (umumiy maxfiy kod) olib tashlandi — admin audit D-5.

  Future<void> _applyAdminSession({
    required String rawPhone,
    required DocumentSnapshot<Map<String, dynamic>> snap,
  }) async {
    final digits = fmt.phoneDigits(rawPhone);
    _phone = digits.startsWith('+') ? digits : '+$digits';
    _phoneDigits = snap.id;
    _displayName = (snap.data()?['name'] as String?) ?? '';
    _role = (snap.data()?['role'] as String?) ?? '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPhoneKey, _phone!);
    await prefs.setString('user_phone', _phone!);
    await prefs.setString('user_role', _role!.isNotEmpty ? _role! : 'admin');
    await prefs.setString('user_name', _displayName ?? '');
    notifyListeners();
  }

  /// O'z PIN'ini almashtirish (`adminChangeOwnPin`). `null` — muvaffaqiyat.
  Future<String?> changeOwnPin({
    required String currentPin,
    required String newPin,
  }) async {
    try {
      await FirebaseFunctions.instance
          .httpsCallable('adminChangeOwnPin')
          .call<Map<String, dynamic>>({
        'currentPin': currentPin.trim(),
        'newPin': newPin.trim(),
      });
      mustChangePin = false;
      notifyListeners();
      return null;
    } on FirebaseFunctionsException catch (e) {
      switch (e.message) {
        case 'ADMIN_PIN_WEAK':
          return 'PIN жуда оддий (бир хил ёки кетма-кет рақамлар).';
        case 'ADMIN_PIN_FORMAT':
          return 'PIN — 6–12 та рақам.';
        case 'ADMIN_PIN_SAME':
          return 'Янги PIN эскисидан фарқ қилсин.';
        case 'ADMIN_PIN_WRONG':
          return 'Жорий PIN нотўғри.';
        case 'ADMIN_PIN_LOCKED':
          return 'Кўп марта нотўғри киритилди — 15 дақиқадан кейин.';
      }
      return e.message ?? e.code;
    } catch (e) {
      return 'Xatolik: $e';
    }
  }

  /// [serverAlreadyEnded] — QR sessiyasi serverda tugagan (heartbeat/holat), qayta chaqirilmaydi.
  Future<void> logout({bool serverAlreadyEnded = false}) async {
    final keeper = _qrKeeper;
    _qrKeeper = null;
    keeper?.stop();
    if (keeper != null && !serverAlreadyEnded && _auth.currentUser != null) {
      await _endQrServerSession(keeper.webSessionId);
    }
    if (_auth.currentUser != null) {
      await _auth.signOut();
    }
    _phone = null;
    _phoneDigits = null;
    _displayName = null;
    otpError = null;
    mustChangePin = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kPhoneKey);
    await prefs.remove(_kPinUidKey);
    await _clearQrMarker(prefs);
    await prefs.remove('user_phone');
    await prefs.remove('user_role');
    await prefs.remove('user_name');
    notifyListeners();
  }
}
