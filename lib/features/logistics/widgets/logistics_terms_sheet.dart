// AVA ПОЧТА — ЖЎНАТИШ ШАРТЛАРИ (эга тасдиқлаган матн, 2026-12-17).
//
// Матн уч тилда (`logistics_terms_title`, `logistics_terms_p1…p9`) — uz_Cyrl, uz_Latn, ru.
// Матн ЎЗГАРТИРИЛМАЙДИ ва қоида қўшилмайди/олиб ташланмайди: ҳар банд код/қарор билан текширилган.
// Матн ўзгарса — ЯНГИ версия ([kLogisticsTermsVersion]) ва эга тасдиғи.
//
// Бандлар манбаи:
//   1 — «очиқ ҳудуд» сервер дарвозаси (9d3e97a2) + эга 2026-12-17;
//   2 — тариф divisor 6000 (functions_demand/core/tariff.js BTS_DOMESTIC_DIVISOR) + D-8 PriceSnapshot
//       (нарх буюртмада муҳрланади);
//   3 — D-11 эскроу, қабул қилувчи етказиш кодини айтгач тўланади;
//   4 — эга 2026-12-17 рўйхати;
//   5 — админ тарифи (эга: фоиз ва энг катта миқдор матнда ЁЗИЛМАЙДИ — тўловдан олдин кўрсатилади);
//   6 — D1, эга 2026-10-16 (functions/relay_escrow.js 42–61: курьер тўлайди, AVA эмас);
//   7 — cancelLogisticsOrder (курьер олгунча → ҳамёнга тўлиқ қайтади);
//   8 — эга 2026-12-17.

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';

/// Шартлар версияси — `createLogisticsOrder` га `termsVersion` сифатида юборилади.
const String kLogisticsTermsVersion = 'logistics_terms_v1_2026-12-17';

/// Сарлавҳа калити: «AVA Почта — жўнатиш шартлари».
const String kLogisticsTermsTitleKey = 'logistics_terms_title';

/// Бандлар калитлари — тартиб билан (1…9).
const List<String> kLogisticsTermsPointKeys = [
  'logistics_terms_p1',
  'logistics_terms_p2',
  'logistics_terms_p3',
  'logistics_terms_p4',
  'logistics_terms_p5',
  'logistics_terms_p6',
  'logistics_terms_p7',
  'logistics_terms_p8',
  'logistics_terms_p9',
];

Future<void> showLogisticsTermsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.ava.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const LogisticsTermsSheet(),
  );
}

/// Шартлар матни (айлантириладиган). Фақат кўрсатади — розилик жўнатиш формасидаги белгида.
class LogisticsTermsSheet extends StatelessWidget {
  const LogisticsTermsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final maxH = MediaQuery.sizeOf(context).height * 0.9;
    return ConstrainedBox(
      key: const ValueKey('logistics-terms-sheet'),
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr(kLogisticsTermsTitleKey),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: c.ink),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                key: const ValueKey('logistics-terms-list'),
                shrinkWrap: true,
                itemCount: kLogisticsTermsPointKeys.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${i + 1}.',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.brand),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        context.tr(kLogisticsTermsPointKeys[i]),
                        style: TextStyle(fontSize: 14, height: 1.4, color: c.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 46,
              child: FilledButton(
                key: const ValueKey('logistics-terms-close'),
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: c.button,
                  foregroundColor: c.brandInk,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(context.tr('close')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
