import 'dart:math' as math;

import '../models/tv_clip.dart';

/// Лентада жорий клип атрофида қайси клиплар учун «қўшимча» маълумот (лайк ҳолати, ҳисоблагич
/// дельтаси `tv_clip_stats`) ўқилиши кераклиги (T1/T4, K1; эга 2026-12-07).
///
/// * Ойна — олдинги клип + жорий + олдинда [ahead] та. Ойнада ҳали текширилмагани бўлмаса —
///   ҳеч нарса ўқилмайди (ҳар свайпда сўров кетмайди).
/// * Ойнада текширилмагани бўлса — жорийдан бошлаб [block] тагача текширилмаганлари БИР ЙЎЛА
///   олинади (кейинги бир неча свайп сўровсиз ўтади).
/// * [likeChecked] `null` — фойдаланувчи номаълум (телефон ҳали ўқилмаган): лайк сўралмайди.
/// * Ҳисоблагич: CDN лентасидаги клиплар (`statsMerged`) ва ҳозир ўқилаётганлари ([statsInflight])
///   сўралмайди.
({List<String> stats, List<String> likes}) tvClipExtrasToFetch({
  required List<TvClip> clips,
  required int index,
  required int ahead,
  required int block,
  required Set<String>? likeChecked,
  required Set<String> statsInflight,
}) {
  if (clips.isEmpty || index < 0 || index >= clips.length) {
    return (stats: const <String>[], likes: const <String>[]);
  }
  final start = math.max(0, index - 1);
  final windowEnd = math.min(clips.length, index + ahead + 1);
  final blockEnd = math.min(clips.length, math.max(windowEnd, index + block));
  final window = clips.sublist(start, windowEnd);
  final range = clips.sublist(start, blockEnd);

  bool statsMissing(TvClip c) => c.id.isNotEmpty && !c.statsMerged && !statsInflight.contains(c.id);
  bool likeMissing(TvClip c) => c.id.isNotEmpty && likeChecked != null && !likeChecked.contains(c.id);

  List<String> pick(bool Function(TvClip) missing) {
    if (!window.any(missing)) return const <String>[];
    final seen = <String>{};
    return [for (final c in range) if (missing(c) && seen.add(c.id)) c.id];
  }

  return (stats: pick(statsMissing), likes: pick(likeMissing));
}
