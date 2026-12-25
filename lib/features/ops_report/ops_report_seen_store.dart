import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Қайси кунлик ҳисобот (сана) эга томонидан КЎРИЛГАНИ — қурилмада (эга 2026-12-25 «Профил ичига жойлаштир»).
/// Серверга ёзув ЙЎҚ (`InboxReadStore` каби онгли танлов: харажат қўшилмасин). Профил қаторидаги белги
/// `admin_news/ops_cost_report_daily.reportDate != seenDate` бўлса кўринади; ҳисобот экрани очилиб юкланганда
/// (Профилдан, push'дан ёки «Хабарлар»дан) охирги ҳисобот санаси «кўрилди» бўлади.
/// Чегара: бошқа қурилмада кўрилгани бу ерда белгини ўчирмайди.
class OpsReportSeenStore {
  OpsReportSeenStore({Future<SharedPreferences> Function()? prefs}) : _prefs = prefs ?? SharedPreferences.getInstance;

  static const key = 'ops_report_seen_date_v1';

  final Future<SharedPreferences> Function() _prefs;

  /// Хотирада, сақланмайди (тест).
  factory OpsReportSeenStore.memory() {
    String? v;
    return _MemorySeenStore(() => v, (d) => v = d);
  }

  Future<String?> seenDate() async {
    try {
      return (await _prefs()).getString(key);
    } catch (e) {
      debugPrint('[OpsReportSeenStore] read: $e');
      return null;
    }
  }

  Future<void> markSeen(String date) async {
    if (date.isEmpty) return;
    try {
      await (await _prefs()).setString(key, date);
    } catch (e) {
      debugPrint('[OpsReportSeenStore] save: $e');
    }
  }
}

class _MemorySeenStore extends OpsReportSeenStore {
  _MemorySeenStore(this._get, this._set) : super(prefs: () => throw StateError('memory'));
  final String? Function() _get;
  final void Function(String) _set;
  @override
  Future<String?> seenDate() async => _get();
  @override
  Future<void> markSeen(String date) async {
    if (date.isNotEmpty) _set(date);
  }
}

/// Тоза қоида: охирги ҳисобот бор ва у ҳали кўрилмаган → белги.
bool opsReportBadgeVisible({required String? latestDate, required String? seenDate}) =>
    latestDate != null && latestDate.isNotEmpty && latestDate != seenDate;
