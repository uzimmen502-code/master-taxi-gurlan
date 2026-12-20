import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/guide/ava_guide.dart';

/// Топшириш коди (эга 2026-12-03: «Буюртма коди тасдиқлансин»): харидор (ёки совға олувчи — AVA фойдаланувчиси)
/// 6 рақамни курьерга айтади; курьер киритмагунча буюртма «етказилди» бўлмайди. Код фақат серверда ҳисобланади
/// (`smGetDeliveryCode`), буюртма ҳужжатида йўқ.
typedef SmDeliveryCodeLoader = Future<String?> Function(String orderId);

Future<String?> smLoadDeliveryCode(String orderId) async {
  final res = await FirebaseFunctions.instance.httpsCallable('smGetDeliveryCode').call<Object?>({'orderId': orderId});
  final m = res.data is Map ? res.data as Map : const {};
  final code = m['code'];
  return code is String && RegExp(r'^\d{6}$').hasMatch(code) ? code : null;
}

/// Код кўрсатиладиган ҳолатлар (сервер CODE_OPEN_STATUSES билан бир хил): етказилгунча.
bool smDeliveryCodeVisible(String status) => const {'new', 'accepted', 'ready', 'courier', 'in_delivery'}.contains(status);

/// «123 456» кўриниши (айтишга қулай).
String smCodeSpaced(String code) => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

class SmDeliveryCodeCard extends StatefulWidget {
  const SmDeliveryCodeCard({super.key, required this.orderId, @visibleForTesting this.loader});

  final String orderId;
  final SmDeliveryCodeLoader? loader;

  @override
  State<SmDeliveryCodeCard> createState() => _SmDeliveryCodeCardState();
}

class _SmDeliveryCodeCardState extends State<SmDeliveryCodeCard> {
  late Future<String?> _f = _load();
  bool _tipped = false;

  Future<String?> _load() => (widget.loader ?? smLoadDeliveryCode)(widget.orderId);

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return FutureBuilder<String?>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.done && !snap.hasError && snap.data == null) return const SizedBox.shrink();
        final code = snap.data;
        // Йўриқнома маслаҳати (эга 2026-12-20, G1): кодли буюртма етказилмоқда — кодни қабул пайтида курьерга айтинг.
        if (code != null && !_tipped) {
          _tipped = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(AvaGuideHub.instance.tip(context, AvaGuideSections.supermarket, AvaGuideTriggers.smCodeDelivery));
            }
          });
        }
        return AvaGuideSpot(id: AvaGuideSpots.smCode, child: Container(
          key: const ValueKey('sm_delivery_code'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.brandSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.brand.withValues(alpha: 0.35)),
          ),
          child: Row(children: [
            Icon(Icons.verified_user_outlined, color: c.brandText, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('sm_code_title'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 4),
                if (snap.hasError)
                  TextButton(
                    key: const ValueKey('sm_delivery_code_retry'),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 40)),
                    onPressed: () => setState(() => _f = _load()),
                    child: Text(context.tr('err_retry')),
                  )
                else if (code == null)
                  const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Text(smCodeSpaced(code),
                      key: const ValueKey('sm_delivery_code_value'),
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 2, color: c.ink)),
                const SizedBox(height: 2),
                Text(context.tr('sm_code_hint'), style: TextStyle(fontSize: 13, color: c.ink2)),
              ]),
            ),
          ]),
        ));
      },
    );
  }
}

/// Совға олувчи (эга 2026-12-03: фақат AVA фойдаланувчиси): хабардан очилади — буюртмани ўқий олмайди (rules), фақат код.
class SmGiftCodeScreen extends StatelessWidget {
  const SmGiftCodeScreen({super.key, required this.orderId, @visibleForTesting this.loader});

  final String orderId;
  final SmDeliveryCodeLoader? loader;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('sm_gift_code_title'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Icon(Icons.card_giftcard_rounded, size: 56, color: c.brand),
        const SizedBox(height: 8),
        Text(context.tr('sm_gift_code_body'), textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: c.ink)),
        const SizedBox(height: 16),
        SmDeliveryCodeCard(orderId: orderId, loader: loader),
      ]),
    );
  }
}
