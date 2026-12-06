import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/l10n/user_lang_sync.dart';
import '../core/utils/crash_report.dart';
import '../core/utils/formatters.dart';
import '../features/customer_confirm/customer_confirm_controller.dart';
import '../features/deal_chat/deal_chat_support.dart';
import '../firebase_options.dart';
import '../utils/locale_utils.dart';
import 'arrival_ringer.dart';
import 'device_transfer_inbox_service.dart';
import 'notification_delivery.dart';
import 'push_navigation.dart';
import 'user_audience.dart';

/// Background FCM — илова ёпиқ/фонда ҳам local notification (#16).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb) return;
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await NotificationDelivery.ensureInitialized();
  final n = message.notification;
  final type = message.data['type'] as String? ?? '';
  final nav = PushNavigation.enrichFcmData(
    message.data.map((k, v) => MapEntry(k, v?.toString() ?? '')),
  );
  if (n != null) {
    await NotificationDelivery.show(
      title: n.title ?? '',
      body: n.body ?? '',
      type: type.isNotEmpty ? type : 'intercity_booking_pending',
      navigationData: nav,
    );
    return;
  }
  final title = message.data['title'] as String? ?? 'Хабар';
  final body = message.data['body'] as String? ?? '';
  await NotificationDelivery.show(
    title: title,
    body: body,
    type: type,
    navigationData: nav,
  );
}

class FCMService {
  static final FCMService _instance = FCMService._internal();
  factory FCMService() => _instance;
  FCMService._internal();

  final _messaging = FirebaseMessaging.instance;
  final _db = FirebaseFirestore.instance;

  final List<StreamSubscription<QuerySnapshot>> _notifSubs = [];

  String _userPhone = '';

  Future<void> init() async {
    if (!kIsWeb) {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    }

    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (settings.authorizationStatus == AuthorizationStatus.denied) return;

    await NotificationDelivery.ensureInitialized();
    await _saveToken();
    _messaging.onTokenRefresh.listen(_onTokenRefresh);
    FirebaseMessaging.onMessage.listen(_onForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(_onMessageOpened);
    final initial = await _messaging.getInitialMessage();
    if (initial != null) _onMessageOpened(initial);
  }

  /// #9 — барча телефон alias'лари бўйича `notifications` кузатиш.
  Future<void> startListeners() async {
    final prefs = await SharedPreferences.getInstance();
    _userPhone = prefs.getString('user_phone') ?? '';
    if (_userPhone.isEmpty) return;

    // Faqat raqamli shakllar (998XXXXXXXXX / 9 xonali): rules `isOwner`
    // `+998…` va bo'shliqli shaklni rad etadi, yozuvchilar esa
    // `notificationTargetPhone()` bilan faqat raqam yozadi. Avval `+` alias
    // tinglovchisi har ishga tushishda permission-denied → fatal edi
    // (Crashlytics 0d969bb7).
    final aliases = phoneAliases(_userPhone)
        .where((a) => RegExp(r'^\d{9,}$').hasMatch(a))
        .toList();
    if (aliases.isEmpty) return;

    stopListeners();

    for (final alias in aliases) {
      final sub = _db
          .collection('notifications')
          .where('targetPhone', isEqualTo: alias)
          .where('sent', isEqualTo: false)
          .snapshots()
          .listen((snap) async {
        for (final change in snap.docChanges) {
          if (change.type != DocumentChangeType.added) continue;
          final data = change.doc.data() as Map<String, dynamic>;
          final target = data['targetPhone'] as String? ?? '';
          if (!phonesMatch(target, _userPhone)) continue;

          final type = data['type'] as String? ?? '';
          final title = data['title'] as String? ?? '';
          final body = data['body'] as String? ?? '';
          final taxiType = data['taxiType'] as String? ?? 'local';
          final prefs = await SharedPreferences.getInstance();
          final isDriver = UserAudience.taxiDriverFrom(prefs);

          if (type == 'driver_request_approved' && !isDriver) {
            await change.doc.reference.update({'sent': true});
            continue;
          }

          if (type == 'courier_arrived') {
            ArrivalRinger.instance.start();
          }

          final nav = PushNavigation.enrichFcmData({
            'type': type,
            if (data['screen'] != null) 'screen': '${data['screen']}',
            if (data['tab'] != null) 'tab': '${data['tab']}',
            if (data['bookingId'] != null) 'bookingId': '${data['bookingId']}',
            if (taxiType.isNotEmpty) 'taxiType': taxiType,
          });
          await NotificationDelivery.show(
            title: title,
            body: body,
            type: type,
            navigationData: nav,
          );
          try {
            await change.doc.reference.update({'sent': true});
          } catch (_) {}
        }
      }, onError: (Object e, StackTrace st) {
        unawaited(CrashReport.nonFatal(
          e,
          st,
          reason: 'FCM_NOTIFICATIONS_LISTEN_FAILED',
        ));
      });
      _notifSubs.add(sub);
    }
  }

  /// [force] — кириш/профил сақлаш йўли (`refreshToken`): серверда ҳужжат ўзгарган бўлиши мумкин
  /// (масалан ҳисоб ўчирилиб қайта рўйхатдан ўтилганда `fcmToken`/`phone` олиб ташланган) — доим ёзилади.
  Future<void> _saveToken({String? token, bool force = false}) async {
    final t = token ?? await _messaging.getToken();
    if (t == null) return;
    final prefs = await SharedPreferences.getInstance();
    final phone = prefs.getString('user_phone') ?? '';
    if (phone.isEmpty) return;
    final uid = canonicalPhoneId(phone);
    try {
      await prefs.setString('fcm_token', t);
      // Сервер хабар матнини шу тилда ёзади (functions/notif_i18n.js).
      final lang = UserLangSync.code(await LocaleUtils.effectiveLocale());
      final signature =
          fcmUserDocSignature(uid: uid, phone: phone, token: t, lang: lang);
      // Эга 2026-12-06: ҳар ишга тушишда ёзилмасин — `updatedAt` доим ўзгаргани учун ҳар очилишда
      // onUserProfileReady + onUserShellRevived trigger'лари ишларди. Фақат майдонлар ўзгарса.
      if (!shouldWriteFcmUserDoc(
        lastSyncedSignature: prefs.getString(kFcmUserDocSyncKey),
        signature: signature,
        force: force,
      )) {
        return;
      }
      await _db.collection('users').doc(uid).set({
        'phone': phone,
        'phoneDigits': uid,
        // role intentionally omitted — only admin CF / rules change role
        'fcmToken': t,
        'appLang': lang,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      // Фақат сервер қабул қилгандан кейин — хато бўлса кейинги ишга тушишда қайта ёзилади.
      await prefs.setString(kFcmUserDocSyncKey, signature);
    } catch (_) {}
  }

  Future<void> _onTokenRefresh(String token) => _saveToken(token: token);

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    final n = message.notification;
    final type = message.data['type'] as String? ?? '';
    final nav = PushNavigation.enrichFcmData(
      PushNavigation.dataFromMessage(message),
    );
    if (type == 'courier_arrived') {
      // 7с/10с×3 ритмда қўнғироқ (foreground).
      ArrivalRinger.instance.start();
    }
    if (type == 'customer_confirm') {
      // Очиқ банер/экран рўйхатни серверданоқ қайта олади.
      CustomerConfirmSignal.bump();
    }
    if (type == 'device_transfer_request') {
      // «Бу сизми?» — илова очиқ бўлса ойна дарҳол очилади (рўйхат серверданоқ).
      unawaited(DeviceTransferInboxService.instance.checkOnce(force: true));
    }
    // «Буюртма ёзиш» чати очиқ турибди — хабар экранда кўринади, банер ортиқча.
    if (DealChatPresence.suppressForeground(message.data)) return;
    if (n != null) {
      await NotificationDelivery.show(
        title: n.title ?? '',
        body: n.body ?? '',
        type: type.isNotEmpty ? type : 'order',
        navigationData: nav,
      );
    } else if (type.isNotEmpty) {
      await NotificationDelivery.show(
        title: message.data['title'] as String? ?? 'Хабар',
        body: message.data['body'] as String? ?? '',
        type: type,
        navigationData: nav,
      );
    }
  }

  void _onMessageOpened(RemoteMessage message) {
    PushNavigation.handleData(
      PushNavigation.enrichFcmData(PushNavigation.dataFromMessage(message)),
    );
  }

  /// Кириш ва профил сақлашдан кейин — доим ёзади (force).
  Future<void> refreshToken() => _saveToken(force: true);

  void stopListeners() {
    for (final s in _notifSubs) {
      s.cancel();
    }
    _notifSubs.clear();
  }
}

/// Охирги МУВАФФАҚИЯТЛИ `users/{uid}` FCM ёзувининг имзоси (SharedPreferences).
const String kFcmUserDocSyncKey = 'fcm_user_doc_sync';

/// Ёзув ташийдиган майдонлар имзоси: uid + phone + fcmToken + appLang (`updatedAt` — ҳисобга олинмайди).
String fcmUserDocSignature({
  required String uid,
  required String phone,
  required String token,
  required String lang,
}) =>
    '$uid|$phone|$token|$lang';

/// Соф мантиқ (Firebase'сиз, тестланади): ёзиш керакми.
/// Биринчи ўрнатиш (имзо йўқ), токен янгиланиши, тил ёки рақам ўзгариши → ҳа; ҳаммаси бир хил → йўқ;
/// [force] (кириш/профил сақлаш) → доим ҳа.
bool shouldWriteFcmUserDoc({
  required String? lastSyncedSignature,
  required String signature,
  bool force = false,
}) =>
    force || lastSyncedSignature != signature;
