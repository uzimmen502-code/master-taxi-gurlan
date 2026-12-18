import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../domain/gold_market.dart';

/// «…сўмдан» (D14): бўлимдаги энг арзон ФАОЛ эълон нархи — СЕРВЕР статистикаси `market_stats/gold` (P1:
/// `functions/market_lists.js`, `{v, market, count, categories: {<id>: {minPrice, count}}, updatedAt}`; ёзиш — фақат
/// сервер, ўқиш — id бўйича). Клиент ҳисобламайди (18-банд); бир ўқиш, сеанс кеши (37-банд). Экранлар — P3.

class GoldCategoryStat {
  const GoldCategoryStat({required this.minPrice, required this.count});

  /// Энг кам нарх (бутун сўм); 0 — нархли фаол эълон йўқ («…сўмдан» кўрсатилмайди).
  final int minPrice;
  final int count;
}

class GoldMarketStats {
  const GoldMarketStats({this.categories = const {}, this.count = 0});

  static const empty = GoldMarketStats();

  final Map<String, GoldCategoryStat> categories;
  final int count;

  /// Бузилган/эски ҳужжат — бўш қиймат (crash эмас); фақат бутун мусбат сонлар олинади.
  factory GoldMarketStats.fromMap(Map<String, dynamic>? d) {
    if (d == null) return empty;
    int nat(Object? v) => v is int && v > 0 ? v : 0;
    final raw = d['categories'];
    final out = <String, GoldCategoryStat>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is Map) out['$k'] = GoldCategoryStat(minPrice: nat(v['minPrice']), count: nat(v['count']));
      });
    }
    return GoldMarketStats(categories: out, count: nat(d['count']));
  }

  /// «…сўмдан» учун нарх; йўқ ёки 0 — `null` (карточка нархсиз).
  int? minPriceOf(String category) {
    final p = categories[category]?.minPrice ?? 0;
    return p > 0 ? p : null;
  }
}

/// `market_stats/gold` — бир ўқиш, [ttl] давомида кеш; хато — бўш статистика (экран нархсиз ишлайди) ва лог.
class GoldMarketStatsRepository {
  GoldMarketStatsRepository({FirebaseFirestore? db, this.ttl = const Duration(minutes: 5)}) : _db = db;

  final FirebaseFirestore? _db;
  final Duration ttl;

  static GoldMarketStats? _cache;
  static DateTime? _cachedAt;

  @visibleForTesting
  static void debugReset() {
    _cache = null;
    _cachedAt = null;
  }

  Future<GoldMarketStats> fetch({bool refresh = false}) async {
    final at = _cachedAt;
    if (!refresh && _cache != null && at != null && DateTime.now().difference(at) < ttl) return _cache!;
    try {
      final snap = await (_db ?? FirebaseFirestore.instance).collection('market_stats').doc(kGoldMarketId).get();
      final stats = GoldMarketStats.fromMap(snap.data());
      _cache = stats;
      _cachedAt = DateTime.now();
      return stats;
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_STATS_LOAD_FAILED: ${e.runtimeType}');
      return _cache ?? GoldMarketStats.empty;
    }
  }
}
