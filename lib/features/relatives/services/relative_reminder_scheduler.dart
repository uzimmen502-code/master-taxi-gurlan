import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/notification_service.dart';

/// Эски «Саналар» таби маҳаллий эслатмалари (туғилган кун / муҳим сана, 09:00) S2'да олиб ташланди (эга 12-24):
/// туғилган кун эслатмаси энди сервер робот хабари орқали. Аввал қурилмада режалаштирилганлари бир марта бекор
/// қилинади (id'лар `relative_reminder_ids` да сақланган). Маълумот (`relatives/{uid}/events`) ЎЧИРИЛМАЙДИ.
class RelativeReminderScheduler {
  RelativeReminderScheduler._();

  static const prefsKey = 'relative_reminder_ids';

  /// Бир марта (калит ўчирилади). Хато — жим (лог).
  static Future<void> cancelLegacy({
    SharedPreferences? prefs,
    Future<void> Function(int id)? cancel,
  }) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final ids = p.getStringList(prefsKey);
      if (ids == null) return;
      final c = cancel ?? NotificationService.instance.cancelReminder;
      var n = 0;
      for (final raw in ids) {
        final id = int.tryParse(raw);
        if (id == null) continue;
        await c(id);
        n++;
      }
      await p.remove(prefsKey);
      debugPrint('[Family] action=legacy_reminders_cancel result=ok count=$n');
    } catch (e) {
      debugPrint('[Family] action=legacy_reminders_cancel result=error ${e.runtimeType}');
    }
  }
}
