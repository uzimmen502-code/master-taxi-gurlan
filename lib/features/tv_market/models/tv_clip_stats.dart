import 'dart:math' as math;

/// `tv_clip_stats/{clipId}` — клип ҳисоблагичларининг ҲАЛИ ЙИҒИЛМАГАН дельтаси (аудит K1, эга 2026-12-07).
///
/// Илгари кўриш/лайк/изоҳ `tv_clips/{id}`нинг ўзига ёзиларди ва ҳар ёзув серверда 5 та триггерни
/// уйғотарди (иккитаси 4 GiB). Энди янги илова шу алоҳида ҳужжатга ёзади; сервер кунда бир марта
/// дельтани клип ҳужжатига йиғади (`functions/tv_clip_stats.js`).
///
/// Кўрсатиладиган сон = клип ҳужжати (эски иловалар ≤140 ҳали ҳам шунга ёзади + йиғилган қисм)
/// + шу дельта. Икки манба бир-бирини ТАКРОРЛАМАЙДИ (ҳар воқеа битта ҳужжатга ёзилади) — шунинг
/// учун ЙИҒИНДИ. Лайк дельтаси манфий бўлиши мумкин (эски иловада босилган лайк янги иловада олиб
/// ташланса), лекин жами 0 дан кам кўрсатилмайди. Сервердаги жуфти — `mergeTvClipCounts`.
class TvClipStats {
  const TvClipStats({
    this.viewCount = 0,
    this.likeCount = 0,
    this.commentCount = 0,
  });

  static const collection = 'tv_clip_stats';

  final int viewCount;
  final int likeCount;
  final int commentCount;

  static int _int(Object? v) => v is num ? v.toInt() : 0;

  factory TvClipStats.fromMap(Map<String, dynamic>? d) {
    final m = d ?? const <String, dynamic>{};
    return TvClipStats(
      viewCount: _int(m['viewCount']),
      likeCount: _int(m['likeCount']),
      commentCount: _int(m['commentCount']),
    );
  }

  /// Клип ҳужжатидаги сон + дельта. Кўриш/изоҳ дельтаси rules бўйича манфий бўлолмайди —
  /// ҳимоя учун 0 дан пастга тушмайди.
  ({int viewCount, int likeCount, int commentCount}) mergeInto({
    required int viewCount,
    required int likeCount,
    required int commentCount,
  }) {
    return (
      viewCount: math.max(0, viewCount + math.max(0, this.viewCount)),
      likeCount: math.max(0, likeCount + this.likeCount),
      commentCount: math.max(0, commentCount + math.max(0, this.commentCount)),
    );
  }
}
