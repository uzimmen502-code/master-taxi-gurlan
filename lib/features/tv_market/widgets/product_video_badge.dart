import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../models/product_video.dart';

/// Маҳсулот расмидаги ягона видео белгиси (эга 2026-12-07): «▶ 0:10» — қора ярим шаффоф пилла, оқ матн.
/// Давомийлик номаълум бўлса фақат «▶». [onTap] берилса тап зонаси камида 44×44 (пилла [alignment]
/// бўйича жойлашади), акс ҳолда фақат безак.
class ProductVideoBadge extends StatelessWidget {
  const ProductVideoBadge({
    super.key,
    this.seconds = 0,
    this.onTap,
    this.alignment = Alignment.bottomLeft,
  });

  /// [ProductVideoRef] дан қулай ясаш.
  factory ProductVideoBadge.ref(ProductVideoRef ref, {Key? key, VoidCallback? onTap, Alignment alignment = Alignment.bottomLeft}) =>
      ProductVideoBadge(key: key, seconds: ref.seconds, onTap: onTap, alignment: alignment);

  /// Бутун сония: 0 = номаълум.
  final int seconds;
  final VoidCallback? onTap;
  final Alignment alignment;

  static const minTapSize = 44.0;

  static String labelFor(int seconds) => ProductVideoRef(clipId: '-', seconds: seconds).label;

  @override
  Widget build(BuildContext context) {
    final label = labelFor(seconds);
    final pill = Container(
      key: const ValueKey('product-video-badge-pill'),
      padding: EdgeInsets.fromLTRB(4, 3, label.isEmpty ? 4 : 8, 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
          if (label.isNotEmpty) ...[
            const SizedBox(width: 2),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, height: 1.1),
            ),
          ],
        ],
      ),
    );
    final a11y = seconds > 0
        ? context.tr('product_video_badge_a11y_seconds').replaceAll('{seconds}', '$seconds')
        : context.tr('product_video_badge_a11y');
    if (onTap == null) {
      return Semantics(label: a11y, image: true, child: ExcludeSemantics(child: pill));
    }
    return Semantics(
      button: true,
      label: a11y,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: minTapSize, minHeight: minTapSize),
            child: Align(alignment: alignment, widthFactor: 1, heightFactor: 1, child: pill),
          ),
        ),
      ),
    );
  }
}
