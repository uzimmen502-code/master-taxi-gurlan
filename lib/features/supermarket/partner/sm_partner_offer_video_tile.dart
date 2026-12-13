import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/services/tv_clip_link.dart';
import '../../tv_market/widgets/product_video_tile.dart';

/// Ҳамкор таклифи шаклида ихтиёрий маҳсулот видеоси ≤10 с (эга 2026-12-07) — расмлар БИЛАН БИР ҚАТОРДА, 72 px катак
/// (эга 2026-12-13: «бошқа бозорлардагидек»).
/// - Сақланган таклиф ([productId] маълум): [ProductVideoTile] — клип `linkKind = 'sm_offer'`, `linkId = productId`,
///   `productVideo: true` билан яратилади (ваколат — rules, 10 с — сервер).
/// - Янги таклиф: белгилаш катаги ([wantVideo]/[onWantVideo]); «Жойлаштириш»дан кейин шакл видео экранини ўзи очади
///   (тармоқлар ва «Рухсат бераман» — ўша экранда).
/// Байроқ ўчиқ бўлса умуман кўринмайди. Таклиф `upsert`ига `video` ЮБОРИЛМАЙДИ — белгини сервер ёзади.
class SmPartnerOfferVideoTile extends StatelessWidget {
  const SmPartnerOfferVideoTile({
    super.key,
    required this.productId,
    this.wantVideo = false,
    this.onWantVideo,
    this.loader,
    this.publisher,
  });

  final String productId;
  final bool wantVideo;
  final VoidCallback? onWantVideo;

  /// Тест учун.
  final Future<List<TvClip>> Function()? loader;
  final Future<bool> Function()? publisher;

  static const double tileSize = 72;
  static const wantKey = ValueKey('smp_video_want');

  @override
  Widget build(BuildContext context) {
    final ready = productId.isNotEmpty;
    return ProductVideoGate(
      builder: (context, enabled) {
        if (!enabled) return const SizedBox.shrink();
        if (!ready) return onWantVideo == null ? const SizedBox.shrink() : _wantTile(context);
        String phone = '';
        try {
          phone = (FirebaseAuth.instance.currentUser?.phoneNumber ?? '').replaceAll('+', '');
        } catch (_) {}
        return ProductVideoTile(
          key: ValueKey('smp_video_tile_$productId'),
          gated: false,
          linkReady: true,
          myPhone: phone,
          size: tileSize,
          loader: loader ?? () => TvClipsRepository().fetchLinkedClips(linkKind: TvClipLink.kindSmOffer, linkId: productId),
          publisher: publisher ??
              () => TvClipLink.publish(
                    Navigator.of(context),
                    kind: TvClipLink.kindSmOffer,
                    linkId: productId,
                    productVideo: true,
                  ),
        );
      },
    );
  }

  /// Янги таклиф: «Видео 10 с» катагини белгилаш (босилса — белгиланади/олиб ташланади).
  Widget _wantTile(BuildContext context) {
    final c = context.ava;
    final on = wantVideo;
    final label = context.tr('product_video_add_short');
    return Semantics(
      button: true,
      selected: on,
      label: label,
      child: ExcludeSemantics(
        // Ранг Material'нинг ўзида — босилганда белги ранг остида қолиб кетмасин.
        child: Material(
          color: on ? c.okSoft : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: on ? c.ok : c.line, width: on ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: wantKey,
            onTap: onWantVideo,
            child: SizedBox(
              width: tileSize,
              height: tileSize,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(on ? Icons.check_circle_rounded : Icons.videocam_outlined, size: 22, color: on ? c.ok : c.ink2),
                  const SizedBox(height: 2),
                  Text(label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.ink)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
