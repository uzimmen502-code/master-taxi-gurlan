import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../models/wholesale_seller.dart';
import '../repositories/wholesale_sellers_repository.dart';

/// `wholesaleSellerSetSelling` хатоси → матн калити (эга 2026-12-03). Хом сервер матни кўрсатилмайди.
String wholesaleSellingErrorKey(Object e) {
  final code = e is FirebaseFunctionsException && e.details is Map ? '${(e.details as Map)['code'] ?? ''}' : '';
  return code == 'WHOLESALE_SELLER_HAS_OPEN_ORDERS' ? 'wholesale_selling_err_open_orders' : 'wholesale_action_failed';
}

/// Сотувчи кабинети: «Сотишни тўхтатиш» / «Сотишни қайта бошлаш» (эга 2026-12-03).
///
/// Тўхтатилганда маҳсулотлар харидорга кўринмайди (ўчирилмайди), янги маҳсулот қўшиб бўлмайди; тугалланмаган
/// буюртма бўлса сервер рад этади. Ҳолат — сотувчи ҳужжатидан (оқим): сервер ёзгач экран ўзи янгиланади.
class WholesaleSellingToggleTile extends StatefulWidget {
  const WholesaleSellingToggleTile({super.key, required this.seller, this.setSelling});

  final WholesaleSeller seller;

  /// Тест учун (сукут — [WholesaleSellersRepository.setSelling]).
  @visibleForTesting
  final Future<void> Function(bool selling)? setSelling;

  @override
  State<WholesaleSellingToggleTile> createState() => _WholesaleSellingToggleTileState();
}

class _WholesaleSellingToggleTileState extends State<WholesaleSellingToggleTile> {
  bool _busy = false;

  Future<void> _toggle() async {
    final paused = widget.seller.sellingPaused;
    if (!paused) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('wholesale_selling_stop_title')),
          content: Text(ctx.tr('wholesale_selling_stop_body')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
            FilledButton(
              key: const ValueKey('wholesale_selling_stop_confirm'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.tr('wholesale_selling_stop')),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final doneText = context.tr(paused ? 'wholesale_selling_resumed' : 'wholesale_selling_stopped');
    setState(() => _busy = true);
    try {
      await (widget.setSelling ?? (s) => WholesaleSellersRepository().setSelling(selling: s))(paused);
      messenger.showSnackBar(SnackBar(content: Text(doneText)));
    } catch (e) {
      debugPrint('[Wholesale] WHOLESALE_SET_SELLING_FAILED: $e');
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        backgroundColor: AppColors.error,
        content: Text(context.tr(wholesaleSellingErrorKey(e))),
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final paused = widget.seller.sellingPaused;
    return Material(
      color: paused ? Colors.orange.shade50 : Colors.transparent,
      child: ListTile(
        key: const ValueKey('wholesale-selling-toggle'),
        dense: true,
        leading: Icon(paused ? Icons.play_circle_outline : Icons.pause_circle_outline,
            color: paused ? Colors.orange.shade800 : null),
        title: Text(context.tr(paused ? 'wholesale_selling_resume' : 'wholesale_selling_stop')),
        subtitle: Text(context.tr(paused ? 'wholesale_selling_paused_hint' : 'wholesale_selling_stop_sub')),
        trailing: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.chevron_right),
        onTap: _busy ? null : _toggle,
      ),
    );
  }
}
