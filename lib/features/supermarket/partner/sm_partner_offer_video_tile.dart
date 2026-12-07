import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/services/tv_clip_link.dart';
import '../../tv_market/widgets/product_video_tile.dart';

/// Ҳамкор таклифи шаклида расмлар қаторидан кейинги ихтиёрий «＋ Видео (10 сониягача)» (эга 2026-12-07).
/// Фақат САҚЛАНГАН таклифга ([productId] маълум): клип `linkKind = 'sm_offer'`, `linkId = productId`,
/// `productVideo: true` билан яратилади (ваколат — rules, 10 с — сервер). Янги таклифда «аввал сақланг».
/// Байроқ ўчиқ бўлса умуман кўринмайди. Таклиф `upsert`ига `video` ЮБОРИЛМАЙДИ — белгини сервер ёзади.
class SmPartnerOfferVideoTile extends StatelessWidget {
  const SmPartnerOfferVideoTile({super.key, required this.productId, this.loader, this.publisher});

  final String productId;

  /// Тест учун.
  final Future<List<TvClip>> Function()? loader;
  final Future<bool> Function()? publisher;

  @override
  Widget build(BuildContext context) {
    final ready = productId.isNotEmpty;
    return ProductVideoGate(
      builder: (context, enabled) {
        if (!enabled) return const SizedBox.shrink();
        String phone = '';
        try {
          phone = (FirebaseAuth.instance.currentUser?.phoneNumber ?? '').replaceAll('+', '');
        } catch (_) {}
        return Padding(
          key: const ValueKey('smp_video'),
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ProductVideoTile(
                key: ValueKey('smp_video_tile_$productId'),
                gated: false,
                linkReady: ready,
                myPhone: phone,
                size: 72,
                loader: loader ??
                    () => TvClipsRepository().fetchLinkedClips(linkKind: TvClipLink.kindSmOffer, linkId: productId),
                publisher: publisher ??
                    () => TvClipLink.publish(
                          Navigator.of(context),
                          kind: TvClipLink.kindSmOffer,
                          linkId: productId,
                          productVideo: true,
                        ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr(ready ? 'product_video_form_hint' : 'product_video_save_first'),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
