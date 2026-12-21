import 'package:flutter/material.dart';

/// «+» босилгандан шакл очилгунча кичик белги ва тегинишни ушловчи парда (2-тўлқин, эга 2026-12-15; бозор «+»идан
/// умумийга кўчди — эга 2026-12-22, Улгуржи/Хитой «+»и ҳам). Чақирувчи шакл очилишидан ОЛДИН [OverlayEntry.remove]
/// қилади (белги янги саҳифа устида қолмасин). Overlay йўқ (тест) — `null`.
OverlayEntry? showOpeningIndicator(BuildContext context) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;
  final entry = OverlayEntry(
    builder: (_) => const Stack(children: [
      ModalBarrier(dismissible: false, color: Color(0x14000000)),
      Center(
        child: SizedBox(
          key: ValueKey('new_product_opening'),
          width: 36,
          height: 36,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
      ),
    ]),
  );
  overlay.insert(entry);
  return entry;
}
