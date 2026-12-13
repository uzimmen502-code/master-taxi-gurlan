import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/firebase_functions_errors.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../../services/device_fingerprint_service.dart';
import '../controllers/onboarding_controller.dart';
import '../screens/device_transfer_pending_screen.dart';
import '../../../core/utils/user_error.dart';

/// phone_bound_other_device / device_bound_other_phone / blocked uchun tanlov.
Future<bool> showDeviceBindingConflictSheet({
  required BuildContext context,
  required DeviceBindingCheckResult result,
  required String phone,
  required String name,
  required DeviceFingerprintSnapshot snapshot,
  OnboardingController? controller,
}) async {
  final outcome = await showModalBottomSheet<ConflictAction>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => DeviceBindingConflictSheetBody(result: result),
  );

  if (!context.mounted || outcome == null || outcome == ConflictAction.dismiss) {
    return false;
  }

  if (outcome == ConflictAction.requestAdminReview) {
    return requestDeviceAdminReviewFlow(
      context: context,
      phone: phone,
      name: name,
      snapshot: snapshot,
      controller: controller,
    );
  }

  if (outcome == ConflictAction.requestTransfer) {
    try {
      final repo = DeviceBindingRepository();
      final transfer = await repo.requestDeviceTransfer(
        phone: phone,
        snapshot: snapshot,
      );
      if (!context.mounted) return false;
      if (transfer.requestId.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            // Server matni (lotincha) ko'rsatilmaydi — til bo'yicha o'z matnimiz.
            content: Text(context.tr('ob_dev_request_failed')),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return false;
      }
      final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => DeviceTransferPendingScreen(
            phone: phone,
            name: name,
            snapshot: snapshot,
            requestId: transfer.requestId,
            oldDeviceLabel: transfer.oldDeviceLabel.isNotEmpty
                ? transfer.oldDeviceLabel
                : result.oldDeviceLabel,
            expiresAtMs: transfer.expiresAtMs,
            controller: controller,
          ),
        ),
      );
      return ok == true;
    } on FirebaseFunctionsException catch (e) {
      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr(deviceSecurityErrorKey(e))),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return false;
    } catch (e) {
      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(context, e)),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return false;
    }
  }

  return false;
}

/// «Эски телефоним йўқ» → admin ko'rigi so'rovi → kutish ekrani (2026-11-28).
/// Eski qurilma kutish ekranidan ham chaqiriladi (2026-12-03: eski telefon javob bermasa — chiqish yo'li).
Future<bool> requestDeviceAdminReviewFlow({
  required BuildContext context,
  required String phone,
  required String name,
  required DeviceFingerprintSnapshot snapshot,
  OnboardingController? controller,
}) async {
  try {
    final req = await DeviceBindingRepository().requestDeviceAdminReview(
      phone: phone,
      snapshot: snapshot,
    );
    if (!context.mounted) return false;
    if (req.status == 'already_bound') return true;
    if (req.requestId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(context.tr('ob_dev_request_failed')),
        backgroundColor: Colors.red.shade700,
      ));
      return false;
    }
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceTransferPendingScreen(
          phone: phone,
          name: name,
          snapshot: snapshot,
          requestId: req.requestId,
          expiresAtMs: req.expiresAtMs,
          controller: controller,
          adminReview: true,
        ),
      ),
    );
    return ok == true;
  } on FirebaseFunctionsException catch (e) {
    if (!context.mounted) return false;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.tr(deviceSecurityErrorKey(e))),
      backgroundColor: Colors.red.shade700,
    ));
    return false;
  } catch (e) {
    if (!context.mounted) return false;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(userErrorMessage(context, e)),
      backgroundColor: Colors.red.shade700,
    ));
    return false;
  }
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
    case 'PHONE_NOT_BOUND':
      return 'ob_dev_phone_not_bound';
  }
  return onboardingErrorKey(e);
}

enum ConflictAction { requestTransfer, requestAdminReview, dismiss }

class DeviceBindingConflictSheetBody extends StatelessWidget {
  const DeviceBindingConflictSheetBody({super.key, required this.result});

  final DeviceBindingCheckResult result;

  @override
  Widget build(BuildContext context) {
    final isPhoneOther = result.status == DeviceBindingStatus.phoneBoundOtherDevice;
    final isDeviceOther = result.status == DeviceBindingStatus.deviceBoundOtherPhone;
    final isBlocked = result.status == DeviceBindingStatus.blocked;
    final accountUnbound = isPhoneOther && result.reason == 'account_unbound';
    final label = result.oldDeviceLabel.trim();

    // Matnlar kalit bo'yicha (3 til); serverdan kelgan `result.message`
    // faqat lotincha bo'lgani uchun ko'rsatilmaydi.
    String title;
    String body;
    if (isBlocked && result.deniedByOwner) {
      title = context.tr('ob_dev_denied_title');
      body = context.tr('ob_dev_denied_body');
    } else if (accountUnbound) {
      title = context.tr('ob_dev_unbound_title');
      body = context.tr('ob_dev_unbound_body');
    } else if (isPhoneOther) {
      title = context.tr('ob_dev_phone_other_title');
      body = label.isEmpty
          ? context.tr('ob_dev_phone_other_body_nolabel')
          : context.trMsg('ob_dev_phone_other_body_label',
              params: {'label': label});
    } else if (isBlocked) {
      title = context.tr('ob_dev_blocked_title');
      body = context.tr('ob_dev_blocked_body');
    } else if (isDeviceOther) {
      title = context.tr('ob_dev_device_other_title');
      body = context.tr('ob_dev_device_other_body');
    } else {
      title = context.tr('ob_dev_limited_title');
      body = context.tr('ob_dev_retry_body');
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              body,
              style: TextStyle(fontSize: 14, color: Colors.grey.shade800, height: 1.4),
            ),
            const SizedBox(height: 20),
            if (isPhoneOther && result.selfServeAvailable) ...[
              FilledButton.icon(
                key: const Key('devConflictConfirmOld'),
                onPressed: () =>
                    Navigator.pop(context, ConflictAction.requestTransfer),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.buttonFill,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.phonelink_setup),
                label: Text(context.tr('ob_dev_confirm_old')),
              ),
              const SizedBox(height: 10),
            ],
            if (isPhoneOther && result.adminReviewAvailable) ...[
              OutlinedButton.icon(
                key: const Key('devConflictNoOldPhone'),
                onPressed: () =>
                    Navigator.pop(context, ConflictAction.requestAdminReview),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.support_agent),
                label: Text(context.tr('ob_dev_no_old_phone')),
              ),
              const SizedBox(height: 10),
            ],
            OutlinedButton(
              onPressed: () => Navigator.pop(context, ConflictAction.dismiss),
              child: Text(
                isDeviceOther || isBlocked
                    ? context.tr('ob_dev_understood')
                    : context.tr('cancel'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.tr(result.adminReviewAvailable
                  ? 'ob_dev_no_old_phone_hint'
                  : 'ob_dev_lost_hint'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }
}
