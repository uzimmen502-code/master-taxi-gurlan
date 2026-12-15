// Маҳсулот шаклидаги расм қатори ёнидаги ихтиёрий «＋ Видео (10 сониягача)» плиткаси (эга 2026-12-07,
// Б варианти: барча маҳсулот бозорлари). Ҳолатлар: йўқ · ишланмоқда · текширувда · тайёр (постер + белги) ·
// рад этилган/хато. Босилса: йўқ бўлса — жойлаш; бор бўлса — варақ (кўриш · алмаштириш · ўчириш).
// Жойлаш ва боғлаш — умумий қатламда (чақирувчи [publisher] беради: `TvClipLink.publish` ёки
// `TvPublishScreen(attachItemId:)`), клип `productVideo: true` билан яратилади. Бир маҳсулотда битта видео:
// янгиси жонли бўлгач эски МАҲСУЛОТ видеоси ўчади ([TvClipLink.supersededClips], реалти/ресторан нақши; эски узун
// клиплар ва реклама клипларига тегилмайди).
// Байроқ (`getProductVideoAccess`) ўчиқ бўлса плитка умуман кўринмайди ([ProductVideoGate]).

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart' show canonicalPhoneId;
import '../models/tv_clip.dart';
import '../repositories/tv_clips_repository.dart';
import '../screens/product_clip_player_screen.dart';
import '../services/product_video_access.dart';
import '../services/tv_clip_link.dart';
import '../services/tv_clip_owner.dart' show tvMyAuthUid, tvSameOwner;
import 'product_video_badge.dart';
import 'tv_clip_poster.dart';

/// Байроқ бўйича қурувчи: `enabled == false` (ёки ҳали маълум эмас) — шакл бугунгидек.
class ProductVideoGate extends StatefulWidget {
  const ProductVideoGate({super.key, required this.builder});

  final Widget Function(BuildContext context, bool enabled) builder;

  @override
  State<ProductVideoGate> createState() => _ProductVideoGateState();
}

class _ProductVideoGateState extends State<ProductVideoGate> {
  bool _enabled = ProductVideoAccessService.cached?.enabled ?? false;

  @override
  void initState() {
    super.initState();
    if (ProductVideoAccessService.cached == null) {
      ProductVideoAccessService.get().then((v) {
        if (mounted && v.enabled != _enabled) setState(() => _enabled = v.enabled);
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _enabled);
}

/// Ҳолат калити (тест ва матн учун).
enum ProductVideoTileState { none, processing, pending, ready, error }

ProductVideoTileState productVideoTileStateOf(TvClip? clip) {
  if (clip == null) return ProductVideoTileState.none;
  if (!clip.isPlayable || clip.isBlocked) return ProductVideoTileState.error;
  if (!clip.canStartPlayback) return ProductVideoTileState.processing;
  if (clip.status == 'pending') return ProductVideoTileState.pending;
  if (clip.isActive) return ProductVideoTileState.ready;
  return ProductVideoTileState.error;
}

class ProductVideoTile extends StatefulWidget {
  const ProductVideoTile({
    super.key,
    required this.linkReady,
    required this.loader,
    required this.publisher,
    this.myPhone = '',
    this.size = 80,
    this.gated = true,
    this.deleter,
    this.opener,
  });

  /// Маҳсулот id маълум (сақланган). `false` — «аввал сақланг» изоҳи, юклаш йўқ.
  final bool linkReady;

  /// Шу маҳсулотга боғланган клиплар, янгиси биринчи (ҳар қандай ҳолатда).
  final Future<List<TvClip>> Function() loader;

  /// Жойлаш экранини очади; жойланса `true`.
  final Future<bool> Function() publisher;

  /// Жорий фойдаланувчи — ўчириш/алмаштириш фақат ўзиникига (rules ҳам шуни талаб қилади).
  final String myPhone;
  final double size;

  /// `true` — байроқ ўчиқ бўлса плитка кўринмайди.
  final bool gated;

  final Future<void> Function(TvClip clip)? deleter;
  final void Function(TvClip clip)? opener;

  static const tileKey = ValueKey('product-video-tile');

  @override
  State<ProductVideoTile> createState() => _ProductVideoTileState();
}

class _ProductVideoTileState extends State<ProductVideoTile> {
  List<TvClip> _clips = const [];
  bool _busy = false;
  late final String _me = canonicalPhoneId(widget.myPhone);

  /// Ўз клипи — uid бўйича (махфийлик 2-қисм, эга 2026-12-15); uid'и ҳали йўқ эски клип — телефон бўйича.
  bool _mine(TvClip c) =>
      _me.isEmpty || tvSameOwner(aUid: c.ownerUid, aPhone: c.ownerPhone, bUid: tvMyAuthUid(), bPhone: _me);

  @override
  void initState() {
    super.initState();
    if (widget.linkReady) _load();
  }

  @override
  void didUpdateWidget(ProductVideoTile old) {
    super.didUpdateWidget(old);
    if (!old.linkReady && widget.linkReady) _load();
  }

  Future<void> _remove(TvClip c) =>
      widget.deleter != null ? widget.deleter!(c) : TvClipsRepository().deleteOwnClip(c);

  Future<void> _load() async {
    try {
      var clips = await widget.loader();
      final gone = <String>{};
      if (_me.isNotEmpty) {
        // Фақат ЭСКИ МАҲСУЛОТ видеолари (`productVideo`): дўкон/Улгуржи товаридаги аввалги узун клиплар ва
        // пуллик реклама клиплари ўчирилмайди.
        for (final stale in TvClipLink.supersededClips(clips).where((c) => c.productVideo && _mine(c))) {
          try {
            await _remove(stale);
            gone.add(stale.id);
          } catch (_) {}
        }
      }
      if (gone.isNotEmpty) clips = clips.where((c) => !gone.contains(c.id)).toList(growable: false);
      if (mounted) setState(() => _clips = clips);
    } catch (e) {
      debugPrint('[ProductVideoTile] load $e');
    }
  }

  Future<void> _publish() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await widget.publisher();
      if (ok && mounted) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(TvClip clip) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(ctx.tr('product_video_delete_confirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('product_video_delete'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _remove(clip);
      if (mounted) await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('product_video_action_failed'))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(TvClip clip) {
    if (widget.opener != null) {
      widget.opener!(clip);
    } else {
      openProductClip(context, clip: clip);
    }
  }

  Future<void> _onTap() async {
    if (_busy) return;
    if (!widget.linkReady) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('product_video_save_first'))));
      return;
    }
    final clip = _clips.isEmpty ? null : _clips.first;
    if (clip == null) return _publish();
    final st = productVideoTileStateOf(clip);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (st == ProductVideoTileState.ready || st == ProductVideoTileState.pending)
              ListTile(
                key: const ValueKey('product-video-view'),
                leading: const Icon(Icons.play_circle_outline_rounded),
                title: Text(ctx.tr('product_video_view')),
                onTap: () => Navigator.pop(ctx, 'view'),
              ),
            ListTile(
              key: const ValueKey('product-video-replace'),
              leading: const Icon(Icons.sync_rounded),
              title: Text(ctx.tr('product_video_replace')),
              subtitle: Text(ctx.tr('product_video_replace_hint')),
              onTap: () => Navigator.pop(ctx, 'replace'),
            ),
            if (_mine(clip))
              ListTile(
                key: const ValueKey('product-video-delete'),
                leading: Icon(Icons.delete_outline, color: ctx.ava.danger),
                title: Text(ctx.tr('product_video_delete')),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'view':
        _open(clip);
      case 'replace':
        await _publish();
      case 'delete':
        await _delete(clip);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.gated) return _tile(context);
    return ProductVideoGate(builder: (context, enabled) => enabled ? _tile(context) : const SizedBox.shrink());
  }

  Widget _tile(BuildContext context) {
    final c = context.ava;
    final clip = _clips.isEmpty ? null : _clips.first;
    final st = productVideoTileStateOf(clip);
    final seconds = clip == null
        ? 0
        : clip.productVideoSeconds > 0
            ? clip.productVideoSeconds.round()
            : clip.duration;
    final (String line1, String line2, Color border) = switch (st) {
      ProductVideoTileState.none => (
          context.tr('product_video_add'),
          context.tr(widget.linkReady ? 'product_video_add_limit' : 'product_video_save_first_short'),
          AvaLight.brand,
        ),
      ProductVideoTileState.processing => (context.tr('product_video_tile_title'), context.tr('product_video_st_processing'), c.warn),
      ProductVideoTileState.pending => (context.tr('product_video_tile_title'), context.tr('product_video_st_pending'), c.warn),
      ProductVideoTileState.ready => ('', '', c.ok),
      ProductVideoTileState.error => (context.tr('product_video_tile_title'), context.tr('product_video_st_error'), c.danger),
    };
    final showPoster = clip != null && clip.posterUrl.isNotEmpty && st != ProductVideoTileState.error;
    return Semantics(
      button: true,
      label: st == ProductVideoTileState.ready
          ? context.tr('product_video_tile_title')
          : '${line1.isEmpty ? context.tr('product_video_tile_title') : line1}. $line2',
      onTap: _onTap,
      child: ExcludeSemantics(
        child: InkWell(
          key: ProductVideoTile.tileKey,
          onTap: _busy ? null : _onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: widget.size,
            height: widget.size,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: st == ProductVideoTileState.none ? AvaLight.brandSoft : c.surface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: widget.linkReady ? border : c.line, width: 1.5),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (showPoster) TvClipPoster(url: clip.posterUrl),
                if (_busy)
                  const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                else if (st == ProductVideoTileState.ready)
                  Positioned(left: 4, bottom: 4, child: ProductVideoBadge(seconds: seconds))
                else
                  Container(
                    color: showPoster ? Colors.black45 : null,
                    padding: const EdgeInsets.all(4),
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              switch (st) {
                                ProductVideoTileState.none => Icons.videocam_outlined,
                                ProductVideoTileState.error => Icons.error_outline_rounded,
                                _ => Icons.hourglass_top_rounded,
                              },
                              size: 24,
                              color: showPoster ? Colors.white : (st == ProductVideoTileState.none ? const Color(0xFF8A5A00) : border),
                            ),
                            const SizedBox(height: 2),
                            Text(line1,
                                softWrap: false,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: showPoster ? Colors.white : c.ink)),
                            Text(line2,
                                softWrap: false,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 10.5, color: showPoster ? Colors.white : c.ink3)),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
