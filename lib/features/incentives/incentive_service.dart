import 'package:cloud_functions/cloud_functions.dart';

import '../../core/firebase_functions_client.dart';

/// Рағбат таклифи (`getMyIncentiveOffers`, `functions/incentives.js`, эга қарори 2026-11-02).
class IncentiveOffer {
  const IncentiveOffer({
    required this.programId,
    required this.key,
    required this.title,
    required this.amount,
    this.buckets = const [],
    this.requireCar = false,
    this.claimed = false,
    this.eligible = false,
    this.needsCar = false,
    this.remaining = 0,
  });

  final String programId;
  final String key;

  /// `{uz_Cyrl, uz_Latn, ru}`.
  final Map<String, String> title;
  final int amount;

  /// `[{category, amount}]` — бўш: AVA дўконидаги исталган маҳсулот.
  final List<({String category, int amount})> buckets;
  final bool requireCar;
  final bool claimed;

  /// Ҳозир олиш мумкин (сервер шартлари бажарилган).
  final bool eligible;

  /// Фақат машина профили етишмайди — «машинангизни киритинг» таклифи.
  final bool needsCar;
  final int remaining;

  factory IncentiveOffer.fromMap(Map<dynamic, dynamic> m) {
    final t = m['title'] is Map ? (m['title'] as Map) : const {};
    final b = m['buckets'] is List ? (m['buckets'] as List) : const [];
    int i(Object? v) => v is num ? v.toInt() : 0;
    return IncentiveOffer(
      programId: '${m['programId'] ?? ''}',
      key: '${m['key'] ?? ''}',
      title: {for (final e in t.entries) '${e.key}': '${e.value}'},
      amount: i(m['amount']),
      buckets: [
        for (final x in b)
          if (x is Map) (category: '${x['category'] ?? ''}', amount: i(x['amount'])),
      ],
      requireCar: m['requireCar'] == true,
      claimed: m['claimed'] == true,
      eligible: m['eligible'] == true,
      needsCar: m['needsCar'] == true,
      remaining: i(m['remaining']),
    );
  }
}

/// Грантнинг АМАЛДАГИ муддати (`getMyIncentiveExpiry`, эга 2026-12-25 «тўхтатилган кунлар қайтарилсин»).
/// [frozen] — сарф ҳозир тўхтатилган: муддат юрмаяпти, грант ёнмайди.
typedef IncentiveExpiryOverride = ({DateTime? expiresAt, bool frozen});

/// `getMyIncentiveExpiry` жавоби `{ok, grants:[{grantId, expiresAtMs, frozen}]}` → grantId → амалдаги муддат
/// (соф функция — тест учун). Санаси ҳам, `frozen` белгиси ҳам йўқ қатор ташланади (сақланган қиймат ишлатилади).
Map<String, IncentiveExpiryOverride> incentiveExpiryOverrides(Object? data) {
  final list = data is Map && data['grants'] is List ? data['grants'] as List : const [];
  final out = <String, IncentiveExpiryOverride>{};
  for (final g in list) {
    if (g is! Map) continue;
    final id = '${g['grantId'] ?? ''}';
    final ms = g['expiresAtMs'];
    final frozen = g['frozen'] == true;
    if (id.isEmpty || (ms is! num && !frozen)) continue;
    out[id] = (expiresAt: ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null, frozen: frozen);
  }
  return out;
}

/// Сервер билан алоқа. Тестларда алмаштирилади.
class IncentiveService {
  IncentiveService({FirebaseFunctions? functions}) : _functions = functions;
  final FirebaseFunctions? _functions;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  Future<List<IncentiveOffer>> myOffers() async {
    // Бош экран callable'и — Европа нусхаси + Auth тайёрлиги (эга 2026-12-15).
    final res = await AvaFunctions.callHome<Object?>('getMyIncentiveOffers', const <String, dynamic>{}, _functions);
    final d = res.data;
    final list = d is Map && d['offers'] is List ? d['offers'] as List : const [];
    return [for (final o in list) if (o is Map) IncentiveOffer.fromMap(o)];
  }

  /// Ўз грантларимнинг АМАЛДАГИ муддати — фақат муддати сарф тўхтатилишига боғлиқ дастур (оилавий бонус) ФАОЛ
  /// грантлари. Ҳисоб серверда; илова шу грантлар учун сақланган `expiresAt` ўрнига шуни кўрсатади. Хато —
  /// чақирувчи сақланган қийматга қайтади.
  Future<Map<String, IncentiveExpiryOverride>> myExpiry() async {
    final res = await _fns.httpsCallable('getMyIncentiveExpiry').call<Object?>(const <String, dynamic>{});
    return incentiveExpiryOverrides(res.data);
  }

  /// → берилган сумма (такрор бўлса ҳам — аввалги грант суммаси).
  Future<int> claim(String programId) async {
    final res = await _fns.httpsCallable('claimIncentive').call<Object?>({'programId': programId});
    final d = res.data;
    return d is Map && d['amount'] is num ? (d['amount'] as num).toInt() : 0;
  }
}

/// Таклифлардан нима қилиш кераклиги (соф функция — тест учун).
///  • [autoClaim] — машина шарт эмас, мос келади: ўзи олинади ва табрикланади (аёллар дастури);
///  • [carOffers] — машина дастури, ҳали олинмаган: «Олиш» сўралади (машина бўлмаса — аввал профиль).
({List<IncentiveOffer> autoClaim, List<IncentiveOffer> carOffers}) planIncentiveSteps(List<IncentiveOffer> offers) {
  return (
    autoClaim: [for (final o in offers) if (!o.claimed && o.eligible && !o.requireCar) o],
    carOffers: [for (final o in offers) if (!o.claimed && o.requireCar && (o.eligible || o.needsCar)) o],
  );
}
