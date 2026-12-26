// «Таклиф бонуси» админ созламаси (эга 2026-12-26): соф модел, форма текшируви (сервер `validateInviteBonusConfig`
// билан бир хил чегаралар: functions/invite_bonus.js) ва callable'ларга юбориладиган шакл.
// Сумма, таклифлар чегараси ва бюджетларнинг сукут қиймати ЙЎҚ — админ киритмагунча сақлаб бўлмайди.
import 'package:ava_gurlan/features/admin_web/services/admin_invite_bonus_service.dart';
import 'package:ava_gurlan/features/admin_web/utils/invite_bonus_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// Сервер `CONFIG_KEYS` (invite_bonus.js `defaultConfig()` калитлари) — бошқа калит юборилса сервер рад этади.
const _serverKeys = {
  'stage',
  'amount',
  'maxPerInviter',
  'budgetTotal',
  'budgetDaily',
  'validityDays',
  'maxOrderSharePct',
  'newUserWindowHours',
  'testerIds',
  'pilotDistrictIds',
  'paused',
};

InviteBonusConfig _cfg({
  String stage = 'public',
  int? amount = 5000,
  int? maxPerInviter = 20,
  int? budgetTotal = 1000000,
  int? budgetDaily = 0,
  int? validityDays,
  int? maxOrderSharePct,
  int? newUserWindowHours,
  List<String> testerIds = const [],
  List<String> pilotDistrictIds = const [],
  bool paused = false,
}) =>
    InviteBonusConfig(
      stage: stage,
      amount: amount,
      maxPerInviter: maxPerInviter,
      budgetTotal: budgetTotal,
      budgetDaily: budgetDaily,
      validityDays: validityDays,
      maxOrderSharePct: maxOrderSharePct,
      newUserWindowHours: newUserWindowHours,
      testerIds: testerIds,
      pilotDistrictIds: pilotDistrictIds,
      paused: paused,
    );

List<String> _errs(InviteBonusConfig c) => inviteBonusConfigErrors(c);

class _Rec extends AdminInviteBonusService {
  _Rec(this.answers);

  final Map<String, Map<String, dynamic>> answers;
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> invoke(String name, Map<String, dynamic> data) async {
    calls.add((name, data));
    return answers[name] ?? const {};
  }
}

void main() {
  group('мажбурий майдонлар (сукут қиймат йўқ)', () {
    test('бўш созлама: сумма, чегара, умумий ва кунлик бюджет — тўрттаси ҳам хато', () {
      expect(_errs(const InviteBonusConfig()), [
        'VALIDATION_amount',
        'VALIDATION_maxPerInviter',
        'VALIDATION_budgetTotal',
        'VALIDATION_budgetDaily',
      ]);
    });

    test('тўртта майдон киритилган — хато йўқ (ихтиёрий майдонлар бўш қолиши мумкин)', () {
      expect(_errs(_cfg()), isEmpty);
      expect(_errs(_cfg(stage: 'off')), isEmpty);
    });

    test('ҳар бири алоҳида мажбурий', () {
      expect(_errs(_cfg(amount: null)), ['VALIDATION_amount']);
      expect(_errs(_cfg(maxPerInviter: null)), ['VALIDATION_maxPerInviter']);
      expect(_errs(_cfg(budgetTotal: null)), ['VALIDATION_budgetTotal']);
      expect(_errs(_cfg(budgetDaily: null)), ['VALIDATION_budgetDaily']);
    });
  });

  group('чегаралар (сервер билан бир хил)', () {
    test('босқич: фақат off / internal / pilot / public', () {
      expect(kInviteBonusStages, ['off', 'internal', 'pilot', 'public']);
      for (final s in kInviteBonusStages) {
        expect(_errs(_cfg(stage: s)), isEmpty, reason: s);
      }
      expect(_errs(_cfg(stage: 'beta')), ['VALIDATION_stage']);
      expect(_errs(_cfg(stage: '')), ['VALIDATION_stage']);
    });

    test('сумма: 1 … 10 000 000', () {
      expect(_errs(_cfg(amount: 0)), contains('VALIDATION_amount'));
      expect(_errs(_cfg(amount: -5000)), contains('VALIDATION_amount'));
      expect(_errs(_cfg(amount: 1)), isEmpty);
      expect(_errs(_cfg(amount: kInviteBonusMaxAmount, budgetTotal: kInviteBonusMaxAmount)), isEmpty);
      expect(_errs(_cfg(amount: kInviteBonusMaxAmount + 1, budgetTotal: kInviteBonusMaxBudget)), ['VALIDATION_amount']);
      expect(kInviteBonusMaxAmount, 10000000);
    });

    test('таклифлар чегараси: 1 … 1 000 000', () {
      expect(_errs(_cfg(maxPerInviter: 0)), ['VALIDATION_maxPerInviter']);
      expect(_errs(_cfg(maxPerInviter: 1)), isEmpty);
      expect(_errs(_cfg(maxPerInviter: kInviteBonusMaxPerInviter)), isEmpty);
      expect(_errs(_cfg(maxPerInviter: kInviteBonusMaxPerInviter + 1)), ['VALIDATION_maxPerInviter']);
      expect(kInviteBonusMaxPerInviter, 1000000);
    });

    test('умумий бюджет: камида битта бонус суммаси … 100 000 000 000', () {
      expect(_errs(_cfg(budgetTotal: 4999)), ['VALIDATION_budgetTotal']);
      expect(_errs(_cfg(budgetTotal: 5000)), isEmpty);
      expect(_errs(_cfg(budgetTotal: kInviteBonusMaxBudget)), isEmpty);
      expect(_errs(_cfg(budgetTotal: kInviteBonusMaxBudget + 1)), ['VALIDATION_budgetTotal']);
      expect(_errs(_cfg(budgetTotal: 0)), ['VALIDATION_budgetTotal']);
      expect(kInviteBonusMaxBudget, 100000000000);
    });

    test('кунлик бюджет: 0 (чекловсиз) ёки сумма … умумий бюджет', () {
      expect(_errs(_cfg(budgetDaily: 0)), isEmpty);
      expect(_errs(_cfg(budgetDaily: 4999)), ['VALIDATION_budgetDaily']);
      expect(_errs(_cfg(budgetDaily: 5000)), isEmpty);
      expect(_errs(_cfg(budgetDaily: 1000000)), isEmpty);
      expect(_errs(_cfg(budgetDaily: 1000001)), ['VALIDATION_budgetDaily']);
      expect(_errs(_cfg(budgetDaily: -1)), ['VALIDATION_budgetDaily']);
      // Сумма ҳали нотўғри — кунлик бюджет учун ортиқча (чалғитувчи) хато чиқмайди.
      expect(_errs(_cfg(amount: null, budgetDaily: 3)), ['VALIDATION_amount']);
    });

    test('ихтиёрий: бўш — рухсат; киритилса муддат 1…3650, улуш 1…100, ойна 1…8760', () {
      expect(_errs(_cfg(validityDays: 1, maxOrderSharePct: 1, newUserWindowHours: 1)), isEmpty);
      expect(_errs(_cfg(validityDays: 3650, maxOrderSharePct: 100, newUserWindowHours: 8760)), isEmpty);
      expect(_errs(_cfg(validityDays: 0)), ['VALIDATION_validityDays']);
      expect(_errs(_cfg(validityDays: 3651)), ['VALIDATION_validityDays']);
      expect(_errs(_cfg(maxOrderSharePct: 0)), ['VALIDATION_maxOrderSharePct']);
      expect(_errs(_cfg(maxOrderSharePct: 101)), ['VALIDATION_maxOrderSharePct']);
      expect(_errs(_cfg(newUserWindowHours: 0)), ['VALIDATION_newUserWindowHours']);
      expect(_errs(_cfg(newUserWindowHours: 8761)), ['VALIDATION_newUserWindowHours']);
    });

    test('синовчи рақамлари: 9 рақам ёки 998 билан 12 рақам; энг кўпи 50', () {
      expect(_errs(_cfg(testerIds: ['901234567', '+998 90 123 45 68', '998911112233'])), isEmpty);
      expect(_errs(_cfg(testerIds: ['12345'])), ['VALIDATION_testerIds']);
      expect(_errs(_cfg(testerIds: ['790123456789'])), ['VALIDATION_testerIds'], reason: '12 рақам, лекин 998 эмас');
      expect(_errs(_cfg(testerIds: ['abc'])), ['VALIDATION_testerIds']);
      final many = [for (var i = 0; i < 51; i++) '9012345${(i + 10).toString().padLeft(2, '0')}'];
      expect(_errs(_cfg(testerIds: many.sublist(0, 50))), isEmpty);
      expect(_errs(_cfg(testerIds: many)), ['VALIDATION_testerIds']);
      expect(inviteBonusTesterKey('90 123-45-67'), '998901234567');
      expect(inviteBonusTesterKey('+998901234567'), '998901234567');
      expect(inviteBonusTesterKey('1234567890'), isNull);
    });

    test('пилот туманлари: лотин ҳарфи/рақам/_/-, 2–60 белги; энг кўпи 50', () {
      expect(_errs(_cfg(pilotDistrictIds: ['gurlan', 'UZ-XO_01', 'ab'])), isEmpty);
      expect(_errs(_cfg(pilotDistrictIds: ['a'])), ['VALIDATION_pilotDistrictIds']);
      expect(_errs(_cfg(pilotDistrictIds: ['гурлан'])), ['VALIDATION_pilotDistrictIds']);
      expect(_errs(_cfg(pilotDistrictIds: ['bad id'])), ['VALIDATION_pilotDistrictIds']);
      expect(_errs(_cfg(pilotDistrictIds: ['a' * 61])), ['VALIDATION_pilotDistrictIds']);
      expect(_errs(_cfg(pilotDistrictIds: ['a' * 60])), isEmpty);
      final many = [for (var i = 0; i < 51; i++) 'district_$i'];
      expect(_errs(_cfg(pilotDistrictIds: many.sublist(0, 50))), isEmpty);
      expect(_errs(_cfg(pilotDistrictIds: many)), ['VALIDATION_pilotDistrictIds']);
    });

    test('сабаб: 3…300 белги (четдаги бўшлиқсиз)', () {
      expect(inviteBonusReasonOk(''), isFalse);
      expect(inviteBonusReasonOk('ab'), isFalse);
      expect(inviteBonusReasonOk('  ab  '), isFalse);
      expect(inviteBonusReasonOk('abc'), isTrue);
      expect(inviteBonusReasonOk('а' * 300), isTrue);
      expect(inviteBonusReasonOk('а' * 301), isFalse);
      expect([kInviteBonusReasonMin, kInviteBonusReasonMax], [3, 300]);
    });
  });

  group('модел', () {
    test('fromMap: фақат БУТУН сон (каср ва матн — киритилмаган); номаълум босқич — off', () {
      final c = InviteBonusConfig.fromMap({
        'stage': 'beta',
        'amount': 5000.5,
        'maxPerInviter': '20',
        'budgetTotal': 1000000.0,
        'budgetDaily': double.nan,
        'validityDays': 90,
        'testerIds': ['998901234567', ' ', null],
        'pilotDistrictIds': 'gurlan',
        'paused': 'true',
      });
      expect(c.stage, 'off');
      expect([c.amount, c.maxPerInviter, c.budgetTotal, c.budgetDaily, c.validityDays], [null, null, 1000000, null, 90]);
      expect(c.testerIds, ['998901234567']);
      expect(c.pilotDistrictIds, isEmpty);
      expect(c.paused, isFalse);
      final empty = InviteBonusConfig.fromMap(null);
      expect([empty.stage, empty.amount, empty.maxPerInviter, empty.budgetTotal, empty.budgetDaily, empty.paused],
          ['off', null, null, null, null, false]);
    });

    test('toMap: фақат сервер билган калитлар; киритилмаган сон юборилмайди; пул — int', () {
      final m = _cfg(validityDays: 60, paused: true).toMap();
      expect(m.keys.toSet().difference(_serverKeys), isEmpty);
      expect(m, {
        'stage': 'public',
        'amount': 5000,
        'maxPerInviter': 20,
        'budgetTotal': 1000000,
        'budgetDaily': 0,
        'validityDays': 60,
        'testerIds': <String>[],
        'pilotDistrictIds': <String>[],
        'paused': true,
      });
      for (final k in ['amount', 'maxPerInviter', 'budgetTotal', 'budgetDaily', 'validityDays']) {
        expect(m[k], isA<int>(), reason: k);
      }
      final bare = const InviteBonusConfig().toMap();
      expect(bare, {'stage': 'off', 'testerIds': <String>[], 'pilotDistrictIds': <String>[], 'paused': false});
    });

    test('toMap: синовчилар 998… шаклида, такрорсиз ва тартибланган; туманлар такрорсиз ва тартибланган', () {
      final m = _cfg(
        testerIds: ['+998 91 111 22 33', '90 123 45 67', '998901234567'],
        pilotDistrictIds: ['urganch', 'gurlan', 'urganch'],
      ).toMap();
      expect(m['testerIds'], ['998901234567', '998911112233']);
      expect(m['pilotDistrictIds'], ['gurlan', 'urganch']);
    });

    test('матн майдони → рўйхат: рақам ичидаги бўшлиқ сақланади; туманларда бўшлиқ ҳам ажратувчи', () {
      expect(inviteBonusSplitList('+998 90 123 45 67, 901234567;\n998911112233\r\n'),
          ['+998 90 123 45 67', '901234567', '998911112233']);
      expect(inviteBonusSplitList('gurlan, urganch  xiva\nkhiva;x1', splitOnSpace: true),
          ['gurlan', 'urganch', 'xiva', 'khiva', 'x1']);
      expect(inviteBonusSplitList('  \n , ;'), isEmpty);
    });

    test('жавоб: exists / canEdit / version / totals; бўш жавоб — хавфсиз сукут (таҳрир йўқ)', () {
      final s = InviteBonusAdminState.fromMap({
        'ok': true,
        'exists': true,
        'canEdit': true,
        'version': 7,
        'config': _cfg().toMap(),
        'defaults': {'stage': 'off', 'validityDays': 90, 'maxOrderSharePct': 20, 'newUserWindowHours': 72},
        'totals': {
          'rewardedInvitees': 12,
          'grantedAmount': 60000,
          'pendingClaims': 3,
          'todayGrantedAmount': 10000,
          'spentAmount': 25000,
          'expiredAmount': 0,
          'revokedAmount': 5000,
          'forfeitedAmount': 1.5,
        },
        'updatedAtMs': 1766570000000,
        'updatedBy': '***4567',
      });
      expect([s.exists, s.canEdit, s.version, s.updatedAtMs, s.updatedBy], [true, true, 7, 1766570000000, '***4567']);
      expect([s.config.stage, s.config.amount, s.config.budgetDaily], ['public', 5000, 0]);
      expect([s.defaults.amount, s.defaults.validityDays, s.defaults.maxOrderSharePct, s.defaults.newUserWindowHours],
          [null, 90, 20, 72]);
      final t = s.totals;
      expect([t.rewardedInvitees, t.grantedAmount, t.pendingClaims, t.todayGrantedAmount, t.spentAmount, t.revokedAmount],
          [12, 60000, 3, 10000, 25000, 5000]);
      expect(t.forfeitedAmount, 0, reason: 'каср — ҳисобга олинмайди');

      final empty = InviteBonusAdminState.fromMap(const <String, dynamic>{});
      expect([empty.exists, empty.canEdit, empty.version, empty.updatedAtMs, empty.updatedBy], [false, false, 0, null, '']);
      expect(empty.config.stage, 'off');
      expect(empty.totals.grantedAmount, 0);
    });
  });

  group('callable шакли', () {
    test('getConfig → adminGetInviteBonusConfig({})', () async {
      final s = _Rec({
        'adminGetInviteBonusConfig': {'ok': true, 'exists': false, 'canEdit': false, 'version': 0},
      });
      final state = await s.getConfig();
      expect(s.calls.single.$1, 'adminGetInviteBonusConfig');
      expect(s.calls.single.$2, isEmpty);
      expect([state.exists, state.canEdit, state.version], [false, false, 0]);
    });

    test('setConfig → adminSetInviteBonusConfig {config, reason, baseVersion}; жавоб (changed, version)', () async {
      final s = _Rec({
        'adminSetInviteBonusConfig': {'ok': true, 'changed': true, 'version': 8},
      });
      final r = await s.setConfig(_cfg(testerIds: ['901234567']), reason: 'Ички синов', baseVersion: 7);
      expect(s.calls.single.$1, 'adminSetInviteBonusConfig');
      expect(s.calls.single.$2, {
        'config': {
          'stage': 'public',
          'amount': 5000,
          'maxPerInviter': 20,
          'budgetTotal': 1000000,
          'budgetDaily': 0,
          'testerIds': ['998901234567'],
          'pilotDistrictIds': <String>[],
          'paused': false,
        },
        'reason': 'Ички синов',
        'baseVersion': 7,
      });
      expect([r.changed, r.version], [true, 8]);
    });

    test('ўзгариш йўқ / версиясиз жавоб — changed false, версия ўз ҳолида', () async {
      final s = _Rec({
        'adminSetInviteBonusConfig': {'ok': true, 'changed': false},
      });
      final r = await s.setConfig(_cfg(), reason: 'Текширув', baseVersion: 7);
      expect([r.changed, r.version], [false, 7]);
    });
  });
}
