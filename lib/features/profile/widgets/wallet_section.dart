import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/user_repository.dart';
import 'wallet_ledger_list.dart';

class WalletSection extends StatelessWidget {
  const WalletSection({
    super.key,
    required this.phone,
    required this.userData,
    this.showTitle = true,
  });

  final String phone;

  /// `users/{uid}` маълумоти — экраннинг ЯГОНА user оқимидан ([WalletScreen]); `null` — ҳали келмаган
  /// ёки хато (қолдиқ 0, аввалги каби). Тезлик аудити 2-тўлқин (эга 2026-12-15): аввал бу виджет ўзи
  /// ҳар build'да янги `users/{uid}` listener очарди.
  final Map<String, dynamic>? userData;
  final bool showTitle;

  static const _green = AppColors.primaryText;
  static const _blue = AppColors.primaryText;

  @override
  Widget build(BuildContext context) {
    final uid = phoneDigits(phone);
    final balances = UserRepository.walletBalancesFromData(userData);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      // Пул бўлиб кўринади (эга 2026-11-02): шахсий пул + AVA бонуси битта сумма; остида бонус қисми.
      child: Builder(
        builder: (context) {
          final incentive = balances.incentive;
          final bal = balances.bonus + incentive;
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _blue.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showTitle)
                  Text(
                    '💳 ${context.tr('wlt_title')}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                if (showTitle) const SizedBox(height: 6),
                Text.rich(
                  TextSpan(
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: _green,
                    ),
                    children: [
                      TextSpan(
                        text: formatPrice(bal),
                        style: const TextStyle(fontSize: 30.8), // 28 × 1.1
                      ),
                      TextSpan(text: ' ${context.tr('wlt_currency')}'),
                    ],
                  ),
                ),
                if (incentive > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    context.tr('wlt_incentive_part').replaceAll('{amount}', formatPrice(incentive)),
                    key: const ValueKey('wallet_incentive_part'),
                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700, fontWeight: FontWeight.w600),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  context.tr('wlt_intro'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 12),
                WalletLedgerList(
                  uid: uid,
                  since: walletLedgerSince(5),
                  title: context.tr('wlt_hist5_title'),
                  emptyMessage: context.tr('wlt_hist5_empty'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
