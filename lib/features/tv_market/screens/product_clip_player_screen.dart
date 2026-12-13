import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../models/tv_clip.dart';
import '../repositories/tv_clips_repository.dart';
import '../services/tv_player_pool.dart';
import '../widgets/tv_clip_poster.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope;

/// «Айнан шу маҳсулот видеоси» (эга 2026-12-07): ФАҚАТ шу битта клип — айланма, овоз ўчиқ бошланади,
/// × ёпиш, овоз тугмаси, ингичка прогресс, пастда ном/нарх ва битта асосий тугма (масалан «＋ Саватга»
/// ёки «Батафсил»). AVAGram лентасидаги каби бошқа клипларга сурилиш ЙЎҚ. Плеер — умумий
/// [TvPlayerPool.shared] (бутун илова бўйича ≤2 тирик плеер), вебда — MP4.
class ProductClipPlayerScreen extends StatefulWidget {
  const ProductClipPlayerScreen({
    super.key,
    required this.clip,
    this.title = '',
    this.priceText = '',
    this.actionLabel = '',
    this.onAction,
    this.prepareOverride,
  });

  final TvClip clip;

  /// Бўш бўлса клип номи.
  final String title;
  final String priceText;

  /// Асосий тугма матни; бўш ёки [onAction] `null` бўлса тугма йўқ.
  final String actionLabel;

  /// Асосий тугма амали — плеер экрани контексти берилади (snack шу ерда чиқади).
  final void Function(BuildContext context)? onAction;

  /// Тест учун: плеерни пулсиз «тайёрлаш» (`null` қайтарса — хато ҳолати).
  final Future<VideoPlayerController?> Function(String url)? prepareOverride;

  static const closeKey = ValueKey('product-clip-close');
  static const muteKey = ValueKey('product-clip-mute');
  static const actionKey = ValueKey('product-clip-action');

  @override
  State<ProductClipPlayerScreen> createState() => _ProductClipPlayerScreenState();
}

class _ProductClipPlayerScreenState extends State<ProductClipPlayerScreen> with WidgetsBindingObserver {
  VideoPlayerController? _ctrl;
  bool _muted = true;
  bool _failed = false;
  bool _paused = false;
  late final String _url = productClipUrl(widget.clip);

  TvPlayerPool get _pool => TvPlayerPool.shared;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  Future<void> _start() async {
    if (!widget.clip.canStartPlayback || !widget.clip.isPlayable || _url.isEmpty) return;
    // Эга 2026-12-08: галереядаги ички плеер билан битта йўл ([productClipStart]).
    final ctrl = await productClipStart(widget.clip, muted: _muted, prepareOverride: widget.prepareOverride);
    if (!mounted) return;
    if (ctrl == null) {
      setState(() => _failed = true);
      return;
    }
    ctrl.addListener(_tick);
    setState(() => _ctrl = ctrl);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _ctrl;
    if (c == null) return;
    try {
      if (state == AppLifecycleState.resumed) {
        if (!_paused) c.play();
      } else {
        c.pause();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final c = _ctrl;
    c?.removeListener(_tick);
    // Декодерни шу заҳоти бўшатамиз (хотира: бутун иловада ≤2 плеер).
    productClipRelease(c, pooled: widget.prepareOverride == null);
    super.dispose();
  }

  Future<void> _toggleMute() async {
    final c = _ctrl;
    setState(() => _muted = !_muted);
    if (c != null) {
      try {
        await _pool.applyOutputVolume(c, muted: _muted);
      } catch (_) {}
    }
  }

  void _togglePause() {
    final c = _ctrl;
    if (c == null) return;
    setState(() => _paused = !_paused);
    try {
      _paused ? c.pause() : c.play();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final ready = c != null && c.value.isInitialized;
    final processing = !widget.clip.canStartPlayback && widget.clip.isPlayable;
    final title = widget.title.trim().isNotEmpty ? widget.title.trim() : widget.clip.title.trim();
    double progress = 0;
    if (ready) {
      final total = c.value.duration.inMilliseconds;
      if (total > 0) progress = (c.value.position.inMilliseconds / total).clamp(0.0, 1.0);
    }
    final showAction = widget.actionLabel.isNotEmpty && widget.onAction != null;
    return AvaBubbleScope(hidden: true, child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          TvClipPoster(url: widget.clip.posterUrl, fit: BoxFit.contain),
          if (ready)
            GestureDetector(
              onTap: _togglePause,
              child: Center(
                child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
              ),
            ),
          if (ready && _paused)
            const IgnorePointer(
              child: Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 72)),
            ),
          if (!ready && !_failed && !processing)
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          if (_failed || processing || !widget.clip.isPlayable)
            Center(
              child: Container(
                key: const ValueKey('product-clip-message'),
                margin: const EdgeInsets.symmetric(horizontal: 32),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  context.tr(processing ? 'product_video_processing_msg' : 'product_video_play_failed'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                  child: Row(
                    children: [
                      IconButton(
                        key: ProductClipPlayerScreen.closeKey,
                        tooltip: context.tr('product_video_close'),
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                      ),
                      const Spacer(),
                      if (ready)
                        IconButton(
                          key: ProductClipPlayerScreen.muteKey,
                          tooltip: context.tr(_muted ? 'product_video_unmute' : 'product_video_mute'),
                          onPressed: _toggleMute,
                          icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              color: Colors.white, size: 26),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      backgroundColor: Colors.white24,
                      color: Colors.white,
                    ),
                  ),
                ),
                const Spacer(),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title.isNotEmpty)
                        Text(title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                      if (widget.priceText.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(widget.priceText, style: const TextStyle(color: Colors.white70, fontSize: 14)),
                      ],
                      if (showAction) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: FilledButton(
                            key: ProductClipPlayerScreen.actionKey,
                            onPressed: () => widget.onAction!(context),
                            style: FilledButton.styleFrom(backgroundColor: AvaLight.button, foregroundColor: AvaLight.brandInk),
                            child: Text(widget.actionLabel,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ));
  }
}

/// Маҳсулот видеоси URL'и (ягона манба: тўлиқ экран ва галереядаги ички плеер) — вебда MP4, иловада 480p/HLS.
String productClipUrl(TvClip clip) => kIsWeb ? clip.mp4Url : clip.urlForQuality('480p');

/// Маҳсулот видеосини тайёрлаб ўйнатади (тўлиқ экран ва галерея учун битта йўл): умумий [TvPlayerPool.shared],
/// айланма, [muted] (сукут — овоз ўчиқ). Ўйнатиб бўлмаса — `null`. [prepareOverride] — тест учун (пулсиз).
Future<VideoPlayerController?> productClipStart(
  TvClip clip, {
  bool muted = true,
  Future<VideoPlayerController?> Function(String url)? prepareOverride,
}) async {
  final url = productClipUrl(clip);
  if (!clip.canStartPlayback || !clip.isPlayable || url.isEmpty) return null;
  final pool = TvPlayerPool.shared;
  VideoPlayerController? ctrl;
  try {
    if (prepareOverride != null) {
      ctrl = await prepareOverride(url);
    } else {
      pool.markWanted([url]);
      pool.pauseAllExcept(url);
      ctrl = await pool.prepare(url, isReady: clip.canStartPlayback);
    }
  } catch (e) {
    debugPrint('[ProductClip] prepare $e');
    return null;
  }
  if (ctrl == null || !ctrl.value.isInitialized) return null;
  try {
    await ctrl.setLooping(true);
    await pool.applyOutputVolume(ctrl, muted: muted);
    await ctrl.play();
  } catch (e) {
    debugPrint('[ProductClip] play $e');
    return null;
  }
  return ctrl;
}

/// Плеерни тўхтатиб, декодерни бўшатади (бутун иловада ≤2 плеер). [pooled] `false` — тест плеери (пулга тегмайди).
void productClipRelease(VideoPlayerController? c, {bool pooled = true}) {
  if (c != null) {
    try {
      c.pause();
      c.setVolume(0);
    } catch (_) {}
  }
  if (pooled) {
    TvPlayerPool.shared.markWanted(const []);
    unawaited(TvPlayerPool.shared.evictUnwanted());
  }
}

/// Маҳсулот видеосини битта клип режимида очади. [clip] берилмаса `tv_clips/{clipId}` бир марта ўқилади;
/// клип топилмаса/ўйнатилмаса — қисқа хабар.
Future<void> openProductClip(
  BuildContext context, {
  String clipId = '',
  TvClip? clip,
  String title = '',
  String priceText = '',
  String actionLabel = '',
  void Function(BuildContext context)? onAction,
  Future<TvClip?> Function(String clipId)? fetcher,
}) async {
  var c = clip;
  if (c == null && clipId.isNotEmpty) {
    try {
      c = fetcher != null
          ? await fetcher(clipId)
          : (await TvClipsRepository().fetchByIds([clipId], max: 1)).firstOrNull;
    } catch (e) {
      debugPrint('[ProductClip] fetch $clipId: $e');
      c = null;
    }
  }
  if (!context.mounted) return;
  if (c == null || !c.isPlayable || c.isBlocked) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(context.tr('product_video_unavailable'))),
    );
    return;
  }
  final found = c;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ProductClipPlayerScreen(
        clip: found,
        title: title,
        priceText: priceText,
        actionLabel: actionLabel,
        onAction: onAction,
      ),
    ),
  );
}
