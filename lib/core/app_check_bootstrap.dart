import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Firebase App Check (ega 2026-12-06, qurilma/telefon himoyasi): server callable'lari so'rov
/// haqiqiy AVA ilovasidan kelganini tekshira olishi uchun token.
///
///  • Android: release — Play Integrity; debug/profile — debug provider (token logcat'da chiqadi,
///    Firebase konsolida «Manage debug tokens» ga qo'shiladi).
///  • Web: YOQILMAYDI — repoda reCAPTCHA kaliti yo'q (veb faqat QR kirish).
///  • iOS: YOQILMAYDI — iOS Firebase sozlanmagan (GoogleService-Info.plist yo'q, bundle id namuna).
///
/// Xato ishga tushishni TO'XTATMAYDI: faqat log + Crashlytics (fatal emas).
class AppCheckBootstrap {
  AppCheckBootstrap._();

  static const _timeout = Duration(seconds: 5);

  /// Qaysi platformada yoqiladi (sof — test uchun).
  @visibleForTesting
  static bool shouldActivate({
    required bool isWeb,
    required TargetPlatform platform,
  }) =>
      !isWeb && platform == TargetPlatform.android;

  /// Android provayderi: faqat release'da Play Integrity (debug/profile build Play'dan
  /// o'rnatilmagan — Play Integrity ularga token bermaydi).
  @visibleForTesting
  static AndroidProvider androidProviderFor({required bool releaseMode}) =>
      releaseMode ? AndroidProvider.playIntegrity : AndroidProvider.debug;

  /// `Firebase.initializeApp` dan keyin, boshqa Firebase chaqiruvlaridan oldin.
  static Future<void> activate() async {
    if (!shouldActivate(isWeb: kIsWeb, platform: defaultTargetPlatform)) return;
    try {
      final appCheck = FirebaseAppCheck.instance;
      await appCheck
          .activate(androidProvider: androidProviderFor(releaseMode: kReleaseMode))
          .timeout(_timeout);
      await appCheck.setTokenAutoRefreshEnabled(true).timeout(_timeout);
    } catch (e, st) {
      debugPrint('[AppCheck] APP_CHECK_ACTIVATE_FAILED: $e');
      try {
        await FirebaseCrashlytics.instance.recordError(
          e,
          st,
          reason: 'APP_CHECK_ACTIVATE_FAILED',
          fatal: false,
        );
      } catch (_) {}
    }
  }
}
