import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/firebase_functions_errors.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../../services/device_fingerprint_service.dart';
import '../controllers/onboarding_controller.dart';
import '../screens/device_admin_review_screen.dart';

/// `phone_bound_other_device` / `device_bound_other_phone` / `blocked` (эга 2026-12-20): «эски телефон» йўллари
/// («Эски телефонингиздан тасдиқланг», «Эски телефоним йўқ», «Бу сизми?») олиб ташланди — ўрнига битта экран
/// ([DeviceAdminReviewScreen]): мавжуд админ кўриги сўрови автомат юборилади, ҳолат оддий матнда. `true` — қурилма
/// аллақачон шу рақамга боғланган (кириш давом этади).
Future<bool> showDeviceBindingConflictSheet({
  required BuildContext context,
  required DeviceBindingCheckResult result,
  required String phone,
  required String name,
  required DeviceFingerprintSnapshot snapshot,
  OnboardingController? controller,
}) async {
  final ok = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => DeviceAdminReviewScreen(result: result, phone: phone, snapshot: snapshot),
    ),
  );
  return ok == true;
}

/// Server ichki kodi (details.code) → 3 tildagi kalit; bo'lmasa umumiy xarita.
String deviceSecurityErrorKey(FirebaseFunctionsException e) {
  final d = e.details;
  final code = d is Map ? (d['code'] ?? '').toString() : '';
  switch (code) {
    case 'DEVICE_DENIED_24H':
      return 'ob_dev_denied_body';
    case 'ADMIN_REVIEW_LIMIT':
      return 'ob_dev_review_limit';
    case 'DEVICE_BINDING_RATE_LIMITED':
      return 'err_too_many';
  }
  return onboardingErrorKey(e);
}
