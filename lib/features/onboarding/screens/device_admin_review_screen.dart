import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../../services/device_fingerprint_service.dart';
import '../widgets/device_binding_conflict_sheet.dart' show deviceSecurityErrorKey;

/// Админ кўриги сўрови (тест учун алмаштирилади; сукут — [DeviceBindingRepository.requestDeviceAdminReview]).
typedef DeviceAdminReviewRequest = Future<DeviceTransferRequestResult> Function();

/// Кириш учун админ тасдиғи (эга 2026-12-20: «Эски телефонингиздан тасдиқланг / Эски телефоним йўқ … бунақа қадам
/// умуман бўлмасин»; «телефон олдин бошқа рақамга боғланган бўлса админ тасдиғи қолсин»; «админда қўлда/авто қолсин»).
///
/// Сервер `device_bound_other_phone` (қурилма аввал БОШҚА рақамга боғланган) ёки `phone_bound_other_device` (қўлда
/// режим) қайтарса — БИТТА экран: мавжуд админ кўриги сўрови (`requestDeviceAdminReview`) АВТОМАТ юборилади ва ҳолат
/// оддий матнда: юборилди / кунлик лимит / рад этилган / вақтинча чекланган; хато — қисқа матн ва «Қайта уриниш».
/// Чексиз кутиш йўқ: сўров тугагач экран тўхтайди, тасдиқлангач фойдаланувчи қайта киради. Қурилма аллақачон шу
/// рақамга боғланган бўлса (`already_bound`) — `true` билан ёпилади (кириш давом этади).
class DeviceAdminReviewScreen extends StatefulWidget {
  const DeviceAdminReviewScreen({
    super.key,
    required this.result,
    required this.phone,
    required this.snapshot,
    this.request,
  });

  final DeviceBindingCheckResult result;
  final String phone;
  final DeviceFingerprintSnapshot snapshot;
  final DeviceAdminReviewRequest? request;

  @override
  State<DeviceAdminReviewScreen> createState() => _DeviceAdminReviewScreenState();
}

enum DeviceAdminReviewState { sending, sent, limit, denied, blocked, failed }

class _DeviceAdminReviewScreenState extends State<DeviceAdminReviewScreen> {
  late DeviceAdminReviewState _st;
  String _errorKey = 'ob_dev_admin_failed';

  @override
  void initState() {
    super.initState();
    final r = widget.result;
    if (r.deniedByOwner) {
      _st = DeviceAdminReviewState.denied;
    } else if (r.status == DeviceBindingStatus.blocked) {
      _st = DeviceAdminReviewState.blocked;
    } else {
      _st = DeviceAdminReviewState.sending;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_send()));
    }
  }

  Future<DeviceTransferRequestResult> _defaultRequest() =>
      DeviceBindingRepository().requestDeviceAdminReview(phone: widget.phone, snapshot: widget.snapshot);

  Future<void> _send() async {
    if (!mounted) return;
    setState(() => _st = DeviceAdminReviewState.sending);
    var next = DeviceAdminReviewState.failed;
    var errorKey = 'ob_dev_admin_failed';
    try {
      final req = await (widget.request ?? _defaultRequest)();
      if (!mounted) return;
      if (req.status == 'already_bound') {
        debugPrint('[DeviceReview] already_bound');
        Navigator.of(context).pop(true);
        return;
      }
      if (req.requestId.isNotEmpty) next = DeviceAdminReviewState.sent;
      debugPrint('[DeviceReview] request status=${req.status} sent=${req.requestId.isNotEmpty}');
    } on FirebaseFunctionsException catch (e) {
      final key = deviceSecurityErrorKey(e);
      debugPrint('[DeviceReview] DEVICE_ADMIN_REVIEW_FAILED code=${e.code} key=$key');
      if (key == 'ob_dev_review_limit') {
        next = DeviceAdminReviewState.limit;
      } else if (key == 'ob_dev_denied_body') {
        next = DeviceAdminReviewState.denied;
      } else {
        errorKey = key;
      }
    } catch (e) {
      debugPrint('[DeviceReview] DEVICE_ADMIN_REVIEW_FAILED: $e');
    }
    if (!mounted) return;
    setState(() {
      _st = next;
      _errorKey = errorKey;
    });
  }

  void _close() => Navigator.of(context).pop(false);

  @override
  Widget build(BuildContext context) {
    final (String title, String? body, IconData icon) = switch (_st) {
      DeviceAdminReviewState.sending => (context.tr('ob_dev_admin_title'), null, Icons.admin_panel_settings_outlined),
      DeviceAdminReviewState.sent => (
          context.tr('ob_dev_admin_title'),
          context.tr('ob_dev_admin_sent'),
          Icons.mark_email_read_outlined
        ),
      DeviceAdminReviewState.limit => (
          context.tr('ob_dev_admin_title'),
          context.tr('ob_dev_review_limit'),
          Icons.hourglass_bottom_rounded
        ),
      DeviceAdminReviewState.denied => (
          context.tr('ob_dev_denied_title'),
          context.tr('ob_dev_denied_body'),
          Icons.block_rounded
        ),
      DeviceAdminReviewState.blocked => (
          context.tr('ob_dev_blocked_title'),
          context.tr('ob_dev_blocked_body'),
          Icons.lock_clock_outlined
        ),
      DeviceAdminReviewState.failed => (
          context.tr('ob_dev_admin_title'),
          context.tr(_errorKey),
          Icons.wifi_off_rounded
        ),
    };
    // AVA кўриниши (онбординг экранларидагидек; мавжуд токенлар): крем фон, пастел AppBar, бренд тугма.
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    final primary = FilledButton.styleFrom(
      backgroundColor: AppColors.buttonFill,
      foregroundColor: AppColors.onPrimary,
      minimumSize: const Size.fromHeight(50),
      elevation: 0,
      shape: shape,
      textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: AppText.titleMedium),
    );
    final retrying = _st == DeviceAdminReviewState.failed;
    return Scaffold(
      backgroundColor: AvaLight.brandSoft,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        foregroundColor: AvaLight.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          title,
          style: const TextStyle(color: AvaLight.ink, fontSize: AppText.titleLarge, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            key: ValueKey('dev_review_${_st.name}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(icon, size: 56, color: AppColors.primaryText),
              const SizedBox(height: 16),
              if (_st == DeviceAdminReviewState.sending) ...[
                const Center(
                  child: CircularProgressIndicator(key: ValueKey('dev_review_wait'), color: AppColors.primaryText),
                ),
                const SizedBox(height: 12),
                Text(
                  context.tr('ob_dev_admin_sending'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AvaLight.ink2, fontSize: AppText.bodyLarge),
                ),
              ] else
                Text(
                  body ?? '',
                  key: const ValueKey('dev_review_body'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AvaLight.ink,
                    fontSize: AppText.titleMedium,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
              const Spacer(),
              if (retrying) ...[
                FilledButton(
                  key: const ValueKey('dev_review_retry'),
                  onPressed: () => unawaited(_send()),
                  style: primary,
                  child: Text(context.tr('ob_retry')),
                ),
                const SizedBox(height: 10),
              ],
              // Ёпиш: асосий амал (юборилди/лимит/рад этилган) — бренд тугма; хатода — иккинчи даражали.
              if (_st != DeviceAdminReviewState.sending)
                retrying
                    ? TextButton(
                        key: const ValueKey('dev_review_close'),
                        onPressed: _close,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.primaryText,
                          minimumSize: const Size.fromHeight(48),
                          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppText.titleSmall),
                        ),
                        child: Text(context.tr('close')),
                      )
                    : FilledButton(
                        key: const ValueKey('dev_review_close'),
                        onPressed: _close,
                        style: primary,
                        child: Text(context.tr('close')),
                      ),
            ],
          ),
        ),
      ),
    );
  }
}
