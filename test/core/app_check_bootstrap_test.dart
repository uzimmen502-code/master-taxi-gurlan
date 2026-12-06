// Firebase App Check (ega 2026-12-06): faqat Android; release — Play Integrity, debug/profile — debug.
import 'package:ava_gurlan/core/app_check_bootstrap.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('faqat Android (veb — reCAPTCHA kaliti yo\'q, iOS — sozlanmagan)', () {
    expect(AppCheckBootstrap.shouldActivate(isWeb: false, platform: TargetPlatform.android), isTrue);
    expect(AppCheckBootstrap.shouldActivate(isWeb: true, platform: TargetPlatform.android), isFalse);
    expect(AppCheckBootstrap.shouldActivate(isWeb: false, platform: TargetPlatform.iOS), isFalse);
    expect(AppCheckBootstrap.shouldActivate(isWeb: false, platform: TargetPlatform.windows), isFalse);
  });

  test('provayder: release — Play Integrity, aks holda debug', () {
    expect(AppCheckBootstrap.androidProviderFor(releaseMode: true), AndroidProvider.playIntegrity);
    expect(AppCheckBootstrap.androidProviderFor(releaseMode: false), AndroidProvider.debug);
  });
}
