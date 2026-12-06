import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';

/// Постер дарҳол кўринади — видео келгунча бўш экран бўлмайди.
///
/// [fit] — постернинг кадрга мосланиши. Видео `AspectRatio` билан
/// марказда кўрсатиладиган жойларда (лента, Home карта) `contain`
/// берилади: акс ҳолда тепа-пастдаги қора йўлакда қирқилган постер
/// кўриниб қоларди. Қолган жойларда эски хатти-ҳаракат — `cover`.
class TvClipPoster extends StatelessWidget {
  const TvClipPoster({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
  });

  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return const ColoredBox(color: Colors.black);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final w = (MediaQuery.sizeOf(context).width * dpr).round().clamp(360, 720);
    // Тагида тим қора — `contain`да четдаги бўш жой қора бўлиб қолади.
    // Диск кеши (T5, эга 2026-12-07): аввал `Image.network` — постер ҳар сафар (лента қайта
    // очилганда, каналда, уйда) тармоқдан қайта юкланарди. Ўтиш анимациялари ўчиқ — видео
    // устидан алмашганда милтилламасин (`gaplessPlayback` ўрнига `useOldImageOnUrlChange`).
    return ColoredBox(
      color: Colors.black,
      child: CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        filterQuality: FilterQuality.low,
        memCacheWidth: w,
        useOldImageOnUrlChange: true,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholderFadeInDuration: Duration.zero,
        errorWidget: (_, __, ___) => const ColoredBox(color: Colors.black),
      ),
    );
  }
}

/// `clip.canStartPlayback == false` бўлганда постер устига қўйиладиган
/// белги — видео ҳали серверда transcode қилинмоқда, ХОМ файл ҳеч қачон
/// ўйнатилмайди (гуард [TvPlayerPool.prepare]да).
class TvClipProcessingBadge extends StatelessWidget {
  const TvClipProcessingBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withValues(alpha: 0.35),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
          ),
          const SizedBox(height: 10),
          Text(
            context.tr('tv_clip_processing'),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}
