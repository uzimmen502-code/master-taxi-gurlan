import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import 'sm_partner_service.dart';

/// «Гуруч — деҳқондан тўғридан-тўғри» оммавий офертаси (эга 2026-11-29): деҳқон матнни ва ПРОФИЛИДАН олинган
/// маълумотни кўради ва тасдиқлайди — тасдиқ = имзо (сервер `partnerAcceptSmFarmerOffer`: версия, вақт, ким — сақланади, аудит).
class SmFarmerContractCard extends StatelessWidget {
  const SmFarmerContractCard({super.key, required this.info, required this.onOpen});

  final SmFarmerOfferInfo info;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = info.contract;
    final suspended = info.status == 'suspended' || info.status == 'ended';
    final String line;
    if (c == null) {
      line = context.tr('smp_farm_none');
    } else if (suspended) {
      line = context.tr('smp_farm_suspended');
    } else if (!info.acceptedCurrent) {
      line = context.tr('smp_farm_reaccept');
    } else {
      line = context.tr('smp_farm_active').replaceAll('{no}', '${c['contractNo'] ?? ''}').replaceAll('{date}', '${c['signedAt'] ?? ''}');
    }
    return Card(
      key: const ValueKey('smp_farm_card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('smp_farm_title'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 4),
          Text(line, key: const ValueKey('smp_farm_status'), style: TextStyle(color: suspended ? Colors.red : null)),
          if (!suspended) ...[
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('smp_farm_open'),
              onPressed: onOpen,
              child: Text(context.tr(c == null || !info.acceptedCurrent ? 'smp_farm_open' : 'smp_farm_update')),
            ),
          ],
        ]),
      ),
    );
  }
}

class SmFarmerOfferDialog extends StatefulWidget {
  const SmFarmerOfferDialog({super.key, required this.service, required this.info});

  final SmPartnerService service;
  final SmFarmerOfferInfo info;

  @override
  State<SmFarmerOfferDialog> createState() => _SmFarmerOfferDialogState();
}

/// Эга 2026-11-29: маълумотни тизим ўзи фойдаланувчи профилидан олади ва имзолайди — шаклда киритиш ЙЎҚ.
/// Профилда етишмаса (ном, манзил, туман, харитадаги жой) — тасдиқ тугмаси ўчиқ, «профилни тўлдиринг».
class _SmFarmerOfferDialogState extends State<SmFarmerOfferDialog> {
  bool _agree = false;
  bool _busy = false;
  String? _error;

  Future<void> _accept() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final no = await widget.service.acceptFarmerOffer(widget.info.offerVersion);
      if (mounted) Navigator.of(context).pop(no);
    } catch (e) {
      if (!mounted) return;
      var msg = context.tr('smp_err_generic');
      if (e is FirebaseFunctionsException && e.details is Map && (e.details as Map)['messages'] is Map) {
        msg = '${((e.details as Map)['messages'] as Map)[context.contentLang] ?? msg}';
      }
      setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String key, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.w600)),
            TextSpan(text: value.isEmpty ? '—' : value),
          ]),
          key: ValueKey('smp_farm_p_$key'),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    final p = widget.info.profile;
    final pickup = p['pickup'] is Map ? p['pickup'] as Map : const {};
    final missing = widget.info.missing;
    return AlertDialog(
      title: Text(context.tr('smp_farm_title')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Container(
              key: const ValueKey('smp_farm_text'),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(8)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final s in widget.info.textFor(lang))
                  Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(s, style: const TextStyle(fontSize: 14))),
              ]),
            ),
            const SizedBox(height: 12),
            Text(context.tr('smp_farm_profile_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            _row('name', context.tr('smp_farm_name'), '${p['farmName'] ?? ''}'),
            _row('type', context.tr('smp_farm_type'),
                context.tr(p['sellerType'] == 'reseller' ? 'smp_farm_type_reseller' : 'smp_farm_type_farmer')),
            _row('grown', context.tr('smp_farm_grown'), '${p['grownArea'] ?? ''}'),
            _row('address', context.tr('smp_farm_address'), '${pickup['address'] ?? ''}'),
            if (missing.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  context.tr('smp_farm_missing').replaceAll('{list}', missing.map((m) => context.tr('smp_farm_missing_$m')).join(', ')),
                  key: const ValueKey('smp_farm_missing'),
                  style: const TextStyle(color: Colors.red),
                ),
              )
            else
              CheckboxListTile(
                key: const ValueKey('smp_farm_agree'),
                contentPadding: EdgeInsets.zero,
                value: _agree,
                onChanged: (v) => setState(() => _agree = v == true),
                title: Text(context.tr('smp_farm_agree')),
              ),
            if (_error != null) Text(_error!, key: const ValueKey('smp_farm_error'), style: const TextStyle(color: Colors.red)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.tr('smp_cancel'))),
        FilledButton(
          key: const ValueKey('smp_farm_accept'),
          onPressed: _busy || !_agree || missing.isNotEmpty ? null : _accept,
          child: Text(context.tr('smp_farm_accept')),
        ),
      ],
    );
  }
}