import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/device_binding_repository.dart';
import '../models/wallet_topup_status.dart';
import '../widgets/birth_date_required_prompt.dart';
import '../widgets/wallet_section.dart';
import '../widgets/wallet_telegram_link_panel.dart';
import '../widgets/wallet_topup_notice.dart';
import '../widgets/wallet_topup_requests.dart';
import '../widgets/wallet_withdraw_panel.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope, AvaBubbleModules;
import '../../assistant/guide/ava_guide.dart';
import 'user_info_screen.dart' show openUserInfoScreen;

/// Ҳамён — баланс + Telegram тўлдириш (+ сўровлар ҳолати) + ечиш.
///
/// Экран очилганда тўлдириш ишлайдими текширилади (`getWalletTopUpStatus`):
/// бот ўчиқ ёки карта созланмаган бўлса фойдаланувчи ботга бормасдан сабабини
/// кўради. Текшириш йиқилса — блокланмайди (ҳолат номаълум).
class WalletScreen extends StatefulWidget {
  const WalletScreen({
    super.key,
    required this.phone,
    this.statusLoader,
    this.suggestedAmount,
    this.profileStream,
  });

  final String phone;

  /// `users/{uid}` маълумоти (туғилган сана изоҳлари учун); тестда алмаштирилади.
  final Stream<Map<String, dynamic>?>? profileStream;

  /// Харид учун етишмаётган сумма — «қанча тўлдирасиз» қадамида таклиф бўлади.
  final int? suggestedAmount;

  /// Тест учун алмаштириладиган юкловчи.
  final Future<WalletTopUpStatus?> Function()? statusLoader;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  WalletTopUpStatus? _status;
  late final Stream<Map<String, dynamic>?> _profile;

  @override
  void initState() {
    super.initState();
    _profile = widget.profileStream ??
        FirebaseFirestore.instance
            .collection('users')
            .doc(canonicalPhoneId(widget.phone))
            .snapshots()
            .map((s) => s.data());
    _loadStatus();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① Telegram орқали тўлдириш ② сўровлар ③ пул ечиш.
    avaGuideEnter(context, AvaGuideSections.wallet);
  }

  /// Йўриқнома (G2) — профил оқимидан (янги ўқиш йўқ): туғилган кун йўқ / Telegram боғланган (ҳар бири бир марта).
  void _guideTips(Map<String, dynamic>? profile) {
    if (profile == null) return;
    if (walletBonusBirthDateHintVisible(profile)) {
      avaGuideTip(context, AvaGuideSections.wallet, AvaGuideTriggers.wlBirth,
          actions: {AvaGuideActions.birthday: () => openUserInfoScreen(context)});
    }
    if ((profile['telegramId'] ?? '').toString().trim().isNotEmpty) {
      avaGuideTip(context, AvaGuideSections.wallet, AvaGuideTriggers.wlTelegram);
    }
  }

  Future<void> _loadStatus() async {
    final s = await (widget.statusLoader ?? loadWalletTopUpStatus)();
    if (mounted) setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    // `null` (номаълум) — блокланмайди.
    final enabled = _status?.ready ?? true;
    return AvaBubbleScope(module: AvaBubbleModules.wallet, child: Scaffold(
      appBar: AppBar(
        title: Text(context.tr('wlt_title')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onPrimary,
      ),
      body: StreamBuilder<Map<String, dynamic>?>(
        stream: _profile,
        builder: (context, profileSnap) {
          // Ҳужжат ўқилмаса (хато/кутиш) — изоҳ йўқ, блок йўқ: ҳакам сервер.
          // Тезлик аудити 2-тўлқин (эга 2026-12-15): `users/{uid}` фақат шу БИТТА оқимдан — қолдиқ, Telegram
          // ва қурилма чеклови пастга маълумот бўлиб узатилади (аввал 4 та listener, ҳар build'да қайта уланарди).
          final profile = profileSnap.hasError ? null : profileSnap.data;
          _guideTips(profile);
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                WalletSection(phone: widget.phone, userData: profile, showTitle: false),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      // Эга 2026-11-29: «Ҳамёнга бонус пули олиш учун туғилган кунини киритиш хабари берилсин».
                      if (walletBonusBirthDateHintVisible(profile))
                        const BirthDateRequiredNotice(
                          key: ValueKey('wallet_birth_bonus_notice'),
                          messageKey: 'wlt_birth_bonus_notice',
                          margin: EdgeInsets.only(top: 8, bottom: 10),
                        ),
                      WalletTopUpNotice(status: _status),
                      AvaGuideSpot(
                        id: AvaGuideSpots.wlTopUp,
                        child: WalletTelegramLinkPanel(
                          phone: widget.phone,
                          userData: profile,
                          enabled: enabled,
                          suggestedAmount: widget.suggestedAmount,
                          maxAmount: _status?.maxTopUp ?? 0,
                        ),
                      ),
                      AvaGuideSpot(id: AvaGuideSpots.wlRequests, child: WalletTopUpRequests(uid: widget.phone)),
                      AvaGuideSpot(
                        id: AvaGuideSpots.wlWithdraw,
                        child: WalletWithdrawPanel(
                          phone: widget.phone,
                          birthDateRequired: withdrawBirthDateRequired(profile),
                          deviceTrustLimited: DeviceBindingRepository.deviceTrustLimitedFrom(profile),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ));
  }
}
