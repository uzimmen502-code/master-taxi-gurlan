// «AVA оилавий бонус» админ сервиси (эга 2026-12-25): сарфни тўхтатиш ва ҳисобот callable'лари — юбориладиган шакл
// ва жавобни ўқиш. Шартнома: `.claude/agent_specs/family_bonus/progress_controls.md` («Callable шартномаси»).
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Rec extends AdminFamilyBonusService {
  _Rec(this.answers);

  final Map<String, Map<String, dynamic>> answers;
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> invoke(String name, Map<String, dynamic> data) async {
    calls.add((name, data));
    final part = data['part'];
    return answers[part == null ? name : '$name:$part'] ?? const {};
  }
}

void main() {
  test('setSpendPaused → adminSetFamilyBonusSpendPaused {paused, reason, baseVersion}', () async {
    final s = _Rec({
      'adminSetFamilyBonusSpendPaused': {'ok': true, 'changed': true, 'version': 8},
    });
    final r = await s.setSpendPaused(true, reason: 'Текширув', baseVersion: 7);
    expect(s.calls.single.$1, 'adminSetFamilyBonusSpendPaused');
    expect(s.calls.single.$2, {'paused': true, 'reason': 'Текширув', 'baseVersion': 7});
    expect(r.changed, isTrue);
    expect(r.version, 8);
  });

  test('state: spendPaused / spendPausedAtMs / spendPauses; эски жавобда — ёқилган', () {
    final s = FamilyBonusState.fromMap({
      'exists': true,
      'version': 4,
      'spendPaused': true,
      'spendPausedAtMs': 1766570000000,
      'spendPauses': [
        {'startMs': 1766000000000, 'endMs': 1766086400000},
        {'startMs': 'x'},
        'бузуқ',
      ],
    });
    expect(s.spendPaused, isTrue);
    expect(s.spendPausedAtMs, 1766570000000);
    expect(s.spendPauses, hasLength(1));
    expect(s.spendPauses.single.startMs, 1766000000000);
    expect(s.spendPauses.single.endMs, 1766086400000);
    final old = FamilyBonusState.fromMap({'exists': true, 'version': 4});
    expect(old.spendPaused, isFalse);
    expect(old.spendPausedAtMs, isNull);
    expect(old.spendPauses, isEmpty);
  });

  test('тарих: kind spend_pause ва spendPaused; номаълум kind — config', () {
    final v = FamilyBonusVersion.fromMap({'version': 5, 'kind': 'spend_pause', 'spendPaused': true, 'grantsPaused': false});
    expect(v.kind, 'spend_pause');
    expect(v.spendPaused, isTrue);
    expect(FamilyBonusVersion.fromMap({'version': 4, 'kind': 'pause', 'grantsPaused': true}).kind, 'pause');
    expect(FamilyBonusVersion.fromMap({'version': 3, 'kind': 'нимадир'}).kind, 'config');
    expect(FamilyBonusVersion.fromMap({'version': 3}).spendPaused, isFalse);
  });

  test('ҳисобот top: {part: top} → қаторлар (сумма бутун сон)', () async {
    final s = _Rec({
      'adminGetFamilyBonusReport:top': {
        'ok': true,
        'part': 'top',
        'top': [
          {
            'phone': '998901234567',
            'grantedAmount': 145000,
            'grantedCount': 12,
            'registration': {'grantedAmount': 50000, 'grantedCount': 1},
            'relative': {'grantedAmount': 75000, 'grantedCount': 10},
            'car': {'grantedAmount': 20000, 'grantedCount': 1},
            'lastGrantAtMs': 1766570000000,
          },
          {'grantedAmount': 1},
          'бузуқ',
        ],
      },
    });
    final rows = await s.reportTop();
    expect(s.calls.single.$1, 'adminGetFamilyBonusReport');
    expect(s.calls.single.$2, {'part': 'top'});
    expect(rows, hasLength(1), reason: 'телефонсиз қатор ташланади');
    expect(rows.single.phone, '998901234567');
    expect(rows.single.grantedAmount, 145000);
    expect(rows.single.grantedCount, 12);
    expect(rows.single.relative.grantedAmount, 75000);
    expect(rows.single.car.grantedCount, 1);
    expect(rows.single.lastGrantAtMs, 1766570000000);
  });

  test('ҳисобот daily: {part: daily} → кунлар сервер тартибида', () async {
    final s = _Rec({
      'adminGetFamilyBonusReport:daily': {
        'days': [
          {
            'day': '20261225',
            'grantedAmount': 70000,
            'grantedCount': 2,
            'registration': {'grantedAmount': 50000, 'grantedCount': 1},
            'relative': {'grantedAmount': 0, 'grantedCount': 0},
            'car': {'grantedAmount': 20000, 'grantedCount': 1},
            'spentAmount': 30000,
            'refundedAmount': 5000,
            'expiredAmount': 1000,
          },
          {'day': '20261224'},
          {'grantedAmount': 5},
        ],
      },
    });
    final days = await s.reportDaily();
    expect(s.calls.single.$2, {'part': 'daily'});
    expect([for (final d in days) d.day], ['20261225', '20261224']);
    expect(days.first.spentAmount, 30000);
    expect(days.first.refundedAmount, 5000);
    expect(days.first.expiredAmount, 1000);
    expect(days.first.registration.grantedAmount, 50000);
    expect(days.last.grantedAmount, 0);
  });

  test('ҳисобот flags: limit, cursor ва signal фақат берилганда; nextCursor ва signals ўқилади', () async {
    final s = _Rec({
      'adminGetFamilyBonusReport:flags': {
        'flags': [
          {
            'id': 'f1',
            'signal': 'DEVICE_SHARED',
            'phone': '998901234567',
            'otherPhone': '998907654321',
            'plateKey': '',
            'pairKey': 'a_b',
            'bonusKind': 'relative',
            'count': 3,
            'firstAtMs': 1766000000000,
            'lastAtMs': 1766570000000,
            'detail': {'x': 1},
          },
          {'signal': 'FRESH_PAIR'},
        ],
        'nextCursor': {'atMs': 1766000000000, 'id': 'f1'},
        'signals': ['DEVICE_SHARED', 'FRESH_PAIR'],
      },
    });
    final first = await s.reportFlags();
    expect(s.calls.single.$2, {'part': 'flags', 'limit': 50});
    expect(first.flags, hasLength(1), reason: 'id йўқ қатор ташланади');
    expect(first.flags.single.signal, 'DEVICE_SHARED');
    expect(first.flags.single.otherPhone, '998907654321');
    expect(first.flags.single.count, 3);
    expect(first.flags.single.firstAtMs, 1766000000000);
    expect(first.nextCursor, (atMs: 1766000000000, id: 'f1'));
    expect(first.signals, ['DEVICE_SHARED', 'FRESH_PAIR']);

    await s.reportFlags(limit: 20, cursor: first.nextCursor, signal: 'FRESH_PAIR');
    expect(s.calls.last.$2, {
      'part': 'flags',
      'limit': 20,
      'cursor': {'atMs': 1766000000000, 'id': 'f1'},
      'signal': 'FRESH_PAIR',
    });
  });

  test('ҳисобот flags: nextCursor йўқ ёки бузуқ — null (охирги саҳифа)', () async {
    final s = _Rec({
      'adminGetFamilyBonusReport:flags': {'flags': [], 'nextCursor': null},
    });
    final p = await s.reportFlags();
    expect(p.nextCursor, isNull);
    expect(p.flags, isEmpty);
    expect(p.signals, isEmpty);
  });

  test('ҳисобот expiry: {part: expiry, phone} → грант бўйича амалдаги муддат', () async {
    final s = _Rec({
      'adminGetFamilyBonusReport:expiry': {
        'spendPaused': true,
        'grants': [
          {
            'grantId': 'g1',
            'bonusKind': 'registration',
            'status': 'active',
            'expiresAtMs': 1800000000000,
            'baseExpiresAtMs': 1797321600000,
            'extraDays': 31,
            'frozen': true,
          },
          {'bonusKind': 'car'},
        ],
      },
    });
    final r = await s.reportExpiry('998901234567');
    expect(s.calls.single.$1, 'adminGetFamilyBonusReport');
    expect(s.calls.single.$2, {'part': 'expiry', 'phone': '998901234567'});
    expect(r.spendPaused, isTrue);
    expect(r.grants.keys, ['g1']);
    final g = r.grants['g1']!;
    expect(g.expiresAtMs, 1800000000000);
    expect(g.baseExpiresAtMs, 1797321600000);
    expect(g.extraDays, 31);
    expect(g.frozen, isTrue);
    expect(g.status, 'active');
  });
}
