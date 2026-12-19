import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/geo/geo_context.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/session_shuffle.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/widgets/tv_ad_label.dart';
import '../../tv_market/widgets/tv_clip_poster.dart';
import 'ava_section.dart';
import 'home_lazy.dart';

/// 11-бўлим: AVAGram.
///
/// Тавсиф талаби бўйича бу ерда ФАҚАТ МУҚОВАЛАР — видео ўз-ўзидан
/// ўйнамайди. Эски `HomeVideoStage` экран баландлигининг 80% ини
/// эгаллаган карточкаларда видеони овозсиз автоматик ўйнатар,
/// `TvPlayerPool` ни ушлаб турар ва HLS сегментларини олдиндан
/// юкларди. Ўйнатиш энди фақат AVAGram экранида.
class HomeAvagramSection extends StatefulWidget {
  const HomeAvagramSection({
    super.key,
    required this.onOpenAll,
    required this.onOpenClip,
  });

  /// «Барчаси →» — AVAGram экрани.
  final VoidCallback onOpenAll;

  /// Муқова босилганда — ўша клипдан бошлаб очиш.
  final void Function(TvClip clip) onOpenClip;

  static const limit = 5;

  @override
  State<HomeAvagramSection> createState() => _HomeAvagramSectionState();
}

class _HomeAvagramSectionState extends State<HomeAvagramSection> with HomeLazyStartMixin<HomeAvagramSection> {
  final _repo = TvClipsRepository();
  final _scroll = ScrollController();
  final Random _rnd = sessionRandom();

  AvaSectionStatus _status = AvaSectionStatus.loading;
  List<TvClip> _clips = const [];

  /// Чексиз лента курсорлари — қаранг: [TvClipsRepository.fetchHomePage].
  DocumentSnapshot<Map<String, dynamic>>? _nearbyCursor;
  DocumentSnapshot<Map<String, dynamic>>? _allCursor;
  bool _nearbyExhausted = false;
  bool _hasMore = true;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  /// Лента — бўлим кўринишга яқинлашганда (эга 2026-12-19, [HomeLazyStartMixin]); аввал `initState`да эди.
  @override
  void onHomeNear() => unawaited(_load());

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || !_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels < pos.maxScrollExtent - 240) return;
    unawaited(_load(more: true));
  }

  Future<void> _load({bool more = false}) async {
    if (more) {
      _loadingMore = true;
    } else if (mounted) {
      setState(() => _status = AvaSectionStatus.loading);
    }
    try {
      // AVAGram модул танлови (D-GEO-1): Республика танланган бўлса туман
      // устуворлиги йўқ; акс ҳолда танланган/фаол туман биринчи.
      final scope = GeoContext.homeScopeFor('tv_market');
      final page = await _repo.fetchHomePage(
        districtId:
            scope.level == GeoLevel.nation ? '' : scope.area.districtId,
        limit: HomeAvagramSection.limit,
        excludeIds: more ? {for (final c in _clips) c.id} : const {},
        nearbyCursor: more ? _nearbyCursor : null,
        allCursor: more ? _allCursor : null,
        nearbyExhausted: more && _nearbyExhausted,
      );
      if (!mounted) return;
      setState(() {
        // Ҳар саҳифа келганда аралаштирилади, аввалгилари ўрнида қолади —
        // сеанс уруғи туфайли ҳар очилишда тартиб бошқача бўлади.
        _clips = mergeShuffled(
          current: _clips,
          incoming: more ? [..._clips, ...page.clips] : page.clips,
          idOf: (c) => c.id,
          random: _rnd,
        );
        _nearbyCursor = page.nearbyCursor;
        _allCursor = page.allCursor;
        _nearbyExhausted = page.nearbyExhausted;
        _hasMore = page.hasMore;
        _status =
            _clips.isEmpty ? AvaSectionStatus.empty : AvaSectionStatus.ready;
      });
    } catch (e) {
      debugPrint('[HomeAvagram] $e');
      if (!mounted) return;
      if (!more) setState(() => _status = AvaSectionStatus.error);
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AvaSection(
      moduleId: 'tv_market',
      title: context.tr('home_nav_avagram'),
      status: _status,
      onSeeAll: widget.onOpenAll,
      onRetry: _load,
      skeletonRows: 1,
      child: SizedBox(
        // Муқова 140 + оралиқ 4 + сарлавҳанинг бир қатори. Қатъий 168
        // бўлса, шрифт катталашганда ёзув муқовадан тошиб кетади.
        height: 144 +
            MediaQuery.textScalerOf(context)
                .scale(AvaText.caption.fontSize ?? 12) *
                1.5,
        child: ListView.separated(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          itemCount: _clips.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, i) => _ClipCover(
            clip: _clips[i],
            onTap: () => widget.onOpenClip(_clips[i]),
          ),
        ),
      ),
    );
  }
}

class _ClipCover extends StatelessWidget {
  const _ClipCover({required this.clip, required this.onTap});

  final TvClip clip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AvaRadius.card),
      child: SizedBox(
        width: 112,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AvaRadius.card),
              child: SizedBox(
                height: 140,
                width: 112,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: c.surface2),
                    TvClipPoster(url: clip.posterUrl),
                    if (clip.isAd)
                      Positioned(left: 6, top: 6, child: TvAdLabel(clip: clip, compact: true)),
                    // Видео эканини билдирувчи белги — автоматик
                    // ўйнатиш ўрнига.
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius:
                              BorderRadius.circular(AvaRadius.chip),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.all(3),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              clip.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AvaText.caption.copyWith(color: c.ink2),
            ),
          ],
        ),
      ),
    );
  }
}
