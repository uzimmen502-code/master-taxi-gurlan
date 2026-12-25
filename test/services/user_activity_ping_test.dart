// «Илова пульси» — фаол фойдаланувчилар (эга 2026-12-25): `users.lastActiveAt` Тошкент кунига бир марта.
import 'package:ava_gurlan/core/utils/formatters.dart';
import 'package:ava_gurlan/services/user_activity_ping.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('tashkentDayKey', () {
    test('Тошкент куни чегараси (UTC+5): 18:59:59Z — шу кун, 19:00:00Z — кейинги кун; ой/кун икки хонали', () {
      expect(tashkentDayKey(DateTime.utc(2026, 12, 4, 18, 59, 59)), '2026-12-04');
      expect(tashkentDayKey(DateTime.utc(2026, 12, 4, 19, 0, 0)), '2026-12-05');
      expect(tashkentDayKey(DateTime.utc(2026, 1, 1, 3)), '2026-01-01');
    });
    test('tashkentDayStartUtc билан бир хил кун', () {
      final now = DateTime.utc(2026, 12, 4, 19, 30);
      final start = tashkentDayStartUtc(now);
      expect(tashkentDayKey(start), tashkentDayKey(now));
      expect(tashkentDayKey(start.subtract(const Duration(seconds: 1))), '2026-12-04');
    });
  });

  test('userActivityPingDue: калит йўқ ёки бошқа кун → ҳа; шу кун → йўқ', () {
    expect(userActivityPingDue(lastPingDay: null, todayKey: '2026-12-05'), isTrue);
    expect(userActivityPingDue(lastPingDay: '2026-12-04', todayKey: '2026-12-05'), isTrue);
    expect(userActivityPingDue(lastPingDay: '2026-12-05', todayKey: '2026-12-05'), isFalse);
  });

  group('UserActivityPing.pingIfNeeded', () {
    Future<SharedPreferences> prefsWith(Map<String, Object> v) async {
      SharedPreferences.setMockInitialValues(v);
      return SharedPreferences.getInstance();
    }

    final t1 = DateTime.utc(2026, 12, 5, 4); // Тошкент 2026-12-05 09:00
    final t2 = DateTime.utc(2026, 12, 5, 19, 1); // Тошкент 2026-12-06 00:01

    test('кирмаган (user_phone йўқ) — ёзилмайди, калит ҳам йўқ', () async {
      final p = await prefsWith({});
      final uids = <String>[];
      expect(await UserActivityPing.pingIfNeeded(now: t1, prefs: p, write: (u) async => uids.add(u)), isFalse);
      expect(uids, isEmpty);
      expect(p.getString(kUserActivityPingDayKey), isNull);
    });

    test('биринчи очилиш — каноник uid билан ёзилади, кун калити сақланади; шу кун қайта — ёзилмайди', () async {
      final p = await prefsWith({'user_phone': '+998 (90) 111-22-33'});
      final uids = <String>[];
      expect(await UserActivityPing.pingIfNeeded(now: t1, prefs: p, write: (u) async => uids.add(u)), isTrue);
      expect(uids, ['998901112233']);
      expect(p.getString(kUserActivityPingDayKey), '2026-12-05');
      expect(await UserActivityPing.pingIfNeeded(now: t1.add(const Duration(hours: 5)), prefs: p, write: (u) async => uids.add(u)), isFalse);
      expect(uids.length, 1, reason: 'кунига бир марта');
    });

    test('кейинги Тошкент куни (00:01) — яна ёзилади', () async {
      final p = await prefsWith({'user_phone': '998901112233', kUserActivityPingDayKey: '2026-12-05'});
      final uids = <String>[];
      expect(await UserActivityPing.pingIfNeeded(now: t2, prefs: p, write: (u) async => uids.add(u)), isTrue);
      expect(uids, ['998901112233']);
      expect(p.getString(kUserActivityPingDayKey), '2026-12-06');
    });

    test('ёзув хатоси — false, калит сақланмайди; кейинги уринишда ёзилади', () async {
      final p = await prefsWith({'user_phone': '998901112233'});
      var fail = true;
      final uids = <String>[];
      Future<void> write(String u) async {
        if (fail) throw StateError('permission-denied');
        uids.add(u);
      }
      expect(await UserActivityPing.pingIfNeeded(now: t1, prefs: p, write: write), isFalse);
      expect(p.getString(kUserActivityPingDayKey), isNull);
      fail = false;
      expect(await UserActivityPing.pingIfNeeded(now: t1, prefs: p, write: write), isTrue);
      expect(uids, ['998901112233']);
    });
  });
}
