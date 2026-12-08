import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/tv_clip.dart';
import '../repositories/tv_clips_repository.dart';
import '../screens/product_clip_player_screen.dart' show productClipRelease, productClipStart;
import '../services/tv_player_pool.dart';
import 'tv_clip_poster.dart';

/// Маҳсулот видеоси галерея ичида (эга 2026-12-08): виджет яратилгандагина (галерея саҳифаси жорий бўлганда)
/// клип ўқилади ва мавжуд плеер йўли ([productClipStart], умумий пул, овоз ўчиқ, айланма) билан ўйнайди;
/// олиб ташланса (бошқа саҳифа / экран ёпилди) — тўхтайди ва декодер бўшайди. Олдиндан юклаш йўқ.
/// Босилса — [onTap] (тўлиқ плеер, «＋ Саватга» билан).
class ProductClipInlinePlayer extends StatefulWidget {
  const ProductClipInlinePlayer({
    super.key,
    required this.clipId,
    this.posterUrl = '',
    this.clip,
    this.onClip,
    this.onTap,
    this.overlay,
    this.fetcher,
    this.prepareOverride,
  });

  final String clipId;
  final String posterUrl;

  /// Аввал ўқилган клип (қайта ўқилмайди).
  final TvClip? clip;

  /// Клип ўқилгач (ота кешлаши учун).
  final ValueChanged<TvClip>? onClip;
  final VoidCallback? onTap;

  /// Ўйнамагунча постер устидаги белги (масалан ▶ 0:10).
  final Widget? overlay;

  /// Тест учун: клипни ўқиш (сукут — `tv_clips/{clipId}` бир марта).
  final Future<TvClip?> Function(String clipId)? fetcher;

  /// Тест учун: плеерни пулсиз тайёрлаш.
  final Future<VideoPlayerController?> Function(String url)? prepareOverride;

  static const muteKey = ValueKey('product-clip-inline-mute');

  @override
  State<ProductClipInlinePlayer> createState() => _ProductClipInlinePlayerState();
}

class _ProductClipInlinePlayerState extends State<ProductClipInlinePlayer> {
  VideoPlayerController? _ctrl;
  bool _muted = true;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    var clip = widget.clip;
    if (clip == null) {
      try {
        clip = widget.fetcher != null
            ? await widget.fetcher!(widget.clipId)
            : (await TvClipsRepository().fetchByIds([widget.clipId], max: 1)).firstOrNull;
      } catch (e) {
        debugPrint('[ProductClipInline] fetch ${widget.clipId}: $e');
        clip = null;
      }
      if (clip != null) widget.onClip?.call(clip);
    }
    if (_disposed || clip == null || !clip.isPlayable || clip.isBlocked) return;
    final ctrl = await productClipStart(clip, muted: _muted, prepareOverride: widget.prepareOverride);
    if (ctrl == null) return;
    if (_disposed) {
      // Саҳифадан чиқиб кетилди — тайёр бўлган плеер ҳам бўшатилади.
      productClipRelease(ctrl, pooled: widget.prepareOverride == null);
      return;
    }
    setState(() => _ctrl = ctrl);
  }

  @override
  void dispose() {
    _disposed = true;
    productClipRelease(_ctrl, pooled: widget.prepareOverride == null);
    super.dispose();
  }

  Future<void> _toggleMute() async {
    final c = _ctrl;
    setState(() => _muted = !_muted);
    if (c == null) return;
    try {
      await TvPlayerPool.shared.applyOutputVolume(c, muted: _muted);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final ready = c != null && c.value.isInitialized;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(fit: StackFit.expand, children: [
        Container(color: Colors.black, child: TvClipPoster(url: widget.posterUrl, fit: BoxFit.cover)),
        if (ready)
          Center(child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)))
        else if (widget.overlay != null)
          Center(child: widget.overlay),
        if (ready)
          Positioned(
            right: 6,
            top: 6,
            child: IconButton(
              key: ProductClipInlinePlayer.muteKey,
              onPressed: _toggleMute,
              icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white, size: 24),
              style: IconButton.styleFrom(backgroundColor: Colors.black45),
            ),
          ),
      ]),
    );
  }
}
