// «AVA оилавий бонус» (эга 2026-12-24, SPEC §9/§10): калькулятор (tierAmount, жами), клиент текшируви,
// сервер жавобини ўқиш/юбориш шакли ва хато коди → матн калити.
import 'package:ava_gurlan/features/admin_web/screens/ava_family_bonus_panel.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:ava_gurlan/features/admin_web/utils/family_bonus_config.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

const _def = FamilyBonusConfig();

FamilyBonusConfig _cfg({
  List<FamilyBonusTier> tiers = const [FamilyBonusTier(count: 5, amount: 10000)],
  int rest = 5000,
  bool unlimited = true,
  int? maxCount,
  bool regEnabled = true,
  bool relEnabled = true,
  bool carEnabled = true,
}) =>
    FamilyBonusConfig(
      tiers: tiers,
      restAmount: rest,
      unlimited: unlimited,
      maxCount: maxCount,
      registrationEnabled: regEnabled,
      relativeEnabled: relEnabled,
      carEnabled: carEnabled,
    );

void main() {
  group('калькулятор', () {
    test('эга мисоли: N=10, машина 1, рўйхат ҳа → 50 000 + 5×10 000 + 5×5 000 + 20 000 = 145 000', () {
      final p = familyBonusPreview(_def, relatives: 10, cars: 1, registration: true);
      expect(p.registration, 50000);
      expect(p.relatives, 75000);
      expect(p.car, 20000);
      expect(p.total, 145000);
    });

    test('N=0: фақат рўйхат (+ машина)', () {
      expect(familyBonusPreview(_def, relatives: 0, cars: 0, registration: true).total, 50000);
      expect(familyBonusPreview(_def, relatives: 0, cars: 1, registration: false).total, 20000);
      expect(familyBonusPreview(_def, relatives: 0, cars: 0, registration: false).total, 0);
    });

    test('N=5: 50 000 + 5×10 000 = 100 000 (машинасиз)', () {
      expect(familyBonusPreview(_def, relatives: 5, cars: 0, registration: true).total, 100000);
    });

    test('чегара N=5/6: 5-чи 10 000, 6-чи 5 000', () {
      expect(familyBonusTierAmount(5, _def), 10000);
      expect(familyBonusTierAmount(6, _def), 5000);
      expect(familyBonusTierAmount(1, _def), 10000);
      expect(familyBonusTierAmount(100, _def), 5000);
      expect(familyBonusTierAmount(0, _def), 0);
      expect(familyBonusTierAmount(-1, _def), 0);
      expect(familyBonusPreview(_def, relatives: 6, cars: 0, registration: false).relatives, 55000);
    });

    test('unlimited=false: maxCount гача restAmount, ундан кейин 0', () {
      final c = _cfg(unlimited: false, maxCount: 8);
      expect(familyBonusTierAmount(8, c), 5000);
      expect(familyBonusTierAmount(9, c), 0);
      expect(familyBonusPreview(c, relatives: 20, cars: 0, registration: false).relatives, 5 * 10000 + 3 * 5000);
      // maxCount == охирги поғона: поғонадан кейин ҳеч нарса.
      final edge = _cfg(unlimited: false, maxCount: 5);
      expect(familyBonusTierAmount(5, edge), 10000);
      expect(familyBonusTierAmount(6, edge), 0);
    });

    test('restAmount 0: поғонадан кейингиларга 0', () {
      final c = _cfg(rest: 0);
      expect(familyBonusTierAmount(6, c), 0);
      expect(familyBonusPreview(c, relatives: 10, cars: 0, registration: false).relatives, 50000);
    });

    test('бўш поғоналар: ҳаммага restAmount (unlimited)', () {
      final c = _cfg(tiers: const []);
      expect(familyBonusTierAmount(1, c), 5000);
      expect(familyBonusPreview(c, relatives: 3, cars: 0, registration: false).relatives, 15000);
    });

    test('кўп қаторли поғоналар (кумулятив «N-гача»)', () {
      final c = _cfg(tiers: const [
        FamilyBonusTier(count: 2, amount: 30000),
        FamilyBonusTier(count: 5, amount: 20000),
        FamilyBonusTier(count: 10, amount: 10000),
      ], rest: 1000);
      expect([for (var n = 1; n <= 12; n++) familyBonusTierAmount(n, c)],
          [30000, 30000, 20000, 20000, 20000, 10000, 10000, 10000, 10000, 10000, 1000, 1000]);
      expect(familyBonusPreview(c, relatives: 12, cars: 0, registration: false).relatives, 2 * 30000 + 3 * 20000 + 5 * 10000 + 2 * 1000);
    });

    test('ўчирилган тур 0 беради', () {
      final c = _cfg(regEnabled: false, relEnabled: false, carEnabled: false);
      expect(familyBonusPreview(c, relatives: 10, cars: 1, registration: true).total, 0);
    });
  });

  group('клиент текшируви (сервер кўзгуси)', () {
    test('сукут қийматлар — тўғри', () {
      expect(familyBonusConfigErrors(_def), isEmpty);
    });

    test('ўсмайдиган поғона, 11 қатор, сумма 0 — relative.tiers', () {
      expect(familyBonusConfigErrors(_cfg(tiers: const [FamilyBonusTier(count: 5, amount: 1), FamilyBonusTier(count: 5, amount: 1)])),
          contains('VALIDATION_relative.tiers'));
      expect(familyBonusConfigErrors(_cfg(tiers: [for (var i = 1; i <= 11; i++) FamilyBonusTier(count: i, amount: 1)])),
          contains('VALIDATION_relative.tiers'));
      expect(familyBonusConfigErrors(_cfg(tiers: const [FamilyBonusTier(count: 5, amount: 0)])), contains('VALIDATION_relative.tiers'));
      expect(familyBonusConfigErrors(_cfg(tiers: const [])), contains('VALIDATION_relative.tiers'));
      expect(familyBonusConfigErrors(_cfg(tiers: [for (var i = 1; i <= 10; i++) FamilyBonusTier(count: i, amount: 1)])), isEmpty);
    });

    test('maxCount: unlimited=false да шарт ва охирги поғонадан кам эмас', () {
      expect(familyBonusConfigErrors(_cfg(unlimited: false)), ['VALIDATION_relative.maxCount']);
      expect(familyBonusConfigErrors(_cfg(unlimited: false, maxCount: 4)), ['VALIDATION_relative.maxCount']);
      expect(familyBonusConfigErrors(_cfg(unlimited: false, maxCount: 5)), isEmpty);
      expect(familyBonusConfigErrors(_cfg(unlimited: false, maxCount: 10001)), ['VALIDATION_relative.maxCount']);
    });

    test('чегаралар: сумма 10 000 000, ёш, улуш, рақам, сабаб', () {
      expect(familyBonusConfigErrors(const FamilyBonusConfig(registrationAmount: 10000000)), isEmpty);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(registrationAmount: 10000001)), ['VALIDATION_registration.amount']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageMin: 30, ageMax: 20)), ['VALIDATION_ageMax']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(maxOrderSharePct: 0)), ['VALIDATION_spend.maxOrderSharePct']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(restAmount: 0)), isEmpty);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(stage: 'public')), isEmpty);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(stage: 'internal')), ['VALIDATION_stage']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(relations: [])), ['VALIDATION_relative.relations']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(carCategories: [])), ['VALIDATION_car.categories']);
      expect(familyBonusReasonOk('ab'), isFalse);
      expect(familyBonusReasonOk('abc'), isTrue);
      expect(familyBonusReasonOk('x' * 301), isFalse);
    });
  });

  group('ёш фарқи ва «бир кишига битта машина бонуси» (эга 2026-12-25)', () {
    test('сукут 15/30/true — сервер юбормаса ҳам (эски жавоб)', () {
      expect(_def.ageGapParentYears, 15);
      expect(_def.ageGapGrandparentYears, 30);
      expect(_def.carOnePerPerson, isTrue);
      final c = FamilyBonusConfig.fromMap({
        'relative': {'enabled': true},
        'car': {'enabled': true, 'amount': 20000},
      });
      expect(c.ageGapParentYears, 15);
      expect(c.ageGapGrandparentYears, 30);
      expect(c.carOnePerPerson, isTrue);
      // Сервер `defaults` берса — ўша (fb).
      final s = FamilyBonusState.fromMap({
        'defaults': {
          'relative': {'ageGap': {'parentYears': 16, 'grandparentYears': 32}},
          'car': {'onePerPerson': false},
        },
        'config': {},
      });
      expect(s.config.ageGapParentYears, 16);
      expect(s.config.ageGapGrandparentYears, 32);
      expect(s.config.carOnePerPerson, isFalse);
    });

    test('fromMap → toMap: relative.ageGap{parentYears, grandparentYears} ва car.onePerPerson', () {
      final c = FamilyBonusConfig.fromMap({
        'relative': {'ageGap': {'parentYears': 18, 'grandparentYears': 36}},
        'car': {'onePerPerson': false},
      });
      expect(c.ageGapParentYears, 18);
      expect(c.ageGapGrandparentYears, 36);
      expect(c.carOnePerPerson, isFalse);
      final m = c.toMap();
      expect(m['relative']['ageGap'], {'parentYears': 18, 'grandparentYears': 36});
      expect(m['car']['onePerPerson'], isFalse);
      expect(_def.toMap()['relative']['ageGap'], {'parentYears': 15, 'grandparentYears': 30});
      expect(_def.toMap()['car']['onePerPerson'], isTrue);
    });

    test('чегара 1…100: шартнома хато кодлари', () {
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageGapParentYears: 1, ageGapGrandparentYears: 100)), isEmpty);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageGapParentYears: 0)), ['VALIDATION_relative.ageGap.parentYears']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageGapParentYears: 101)), ['VALIDATION_relative.ageGap.parentYears']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageGapGrandparentYears: 0)), ['VALIDATION_relative.ageGap.grandparentYears']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageGapGrandparentYears: 101)), ['VALIDATION_relative.ageGap.grandparentYears']);
      expect(familyBonusConfigErrors(const FamilyBonusConfig(ageGapParentYears: -1, ageGapGrandparentYears: -1)),
          ['VALIDATION_relative.ageGap.parentYears', 'VALIDATION_relative.ageGap.grandparentYears']);
    });

    test('хато коди → матн калити; 3 тилда матн бор', () {
      expect(familyBonusErrorKey('VALIDATION_relative.ageGap.parentYears'), 'err_relative.ageGap.parentYears');
      expect(familyBonusErrorKey('VALIDATION_relative.ageGap.grandparentYears'), 'err_relative.ageGap.grandparentYears');
      expect(familyBonusErrorKey('VALIDATION_relative.ageGap'), 'err_relative.ageGap');
      expect(familyBonusErrorKey('VALIDATION_car.onePerPerson'), 'err_car.onePerPerson');
      expect(familyBonusErrorKey('CONFIG_NOT_FOUND'), 'err_config_not_found');
      for (final k in [
        'gapHint', 'gapParent', 'gapGrand', 'carOnePerPerson', 'carOneOffHint', 'err_relative.ageGap',
        'err_relative.ageGap.parentYears', 'err_relative.ageGap.grandparentYears', 'err_car.onePerPerson',
        'spendStopTitle', 'spendOn', 'spendStopped', 'spendSince', 'spendStopNote', 'spendStopBtn', 'spendResumeBtn',
        'spendStopConfirmTitle', 'spendResumeConfirmTitle', 'kind_spend_pause', 'spendPausedTag', 'err_config_not_found',
        'regionFamilyNote',
      ]) {
        final all = [for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) familyBonusText(l, k)];
        expect(all.toSet().length, 3, reason: k);
        expect(all, everyElement(isNot(k)), reason: k);
      }
    });

    test('тарих: ўзгарган калит → тушунарли ёрлиқ; номаълум калит ўзича қолади', () {
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'stage'), 'Босқич');
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'relative.ageGap.parentYears'), familyBonusText('uz_Cyrl', 'gapParent'));
      expect(familyBonusChangedKeyLabel('ru', 'relative.ageGap.grandparentYears'), familyBonusText('ru', 'gapGrand'));
      expect(familyBonusChangedKeyLabel('uz_Latn', 'car.onePerPerson'), familyBonusText('uz_Latn', 'carOnePerPerson'));
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'registration.amount'), 'Рўйхатдан ўтиш бонуси: Сумма, сўм');
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'spendPaused'), familyBonusText('uz_Cyrl', 'spendStopTitle'));
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'grantsPaused'), familyBonusText('uz_Cyrl', 'pauseTitle'));
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'relative.tiers.0.amount'), familyBonusChangedKeyLabel('uz_Cyrl', 'relative.tiers'));
      expect(familyBonusChangedKeyLabel('uz_Cyrl', 'somethingNew.x'), 'somethingNew.x');
    });
  });

  group('сервер шакли', () {
    test('fromMap → toMap: шартнома калитлари, бутун сонлар, unlimited да maxCount null', () {
      final raw = {
        'stage': 'public',
        'ageMin': 17,
        'ageMax': 58,
        'registration': {'enabled': true, 'amount': 50000, 'registeredSinceMs': 1766530800000},
        'relative': {
          'enabled': true,
          'tiers': [{'count': 5, 'amount': 10000}],
          'restAmount': 5000,
          'unlimited': true,
          'maxCount': 12,
          'relations': ['son', 'spouse'],
          'retryDays': 30,
        },
        'car': {'enabled': false, 'amount': 20000, 'categories': ['tire', 'oil']},
        'spend': {'validityDays': 365, 'minOrderAmount': 0, 'maxOrderSharePct': 50},
        'budgetReference': 200000000000,
      };
      final m = FamilyBonusConfig.fromMap(raw).toMap();
      // H1 (эга 2026-12-25): ички синов/пилот йўқ — internalPhones/pilotDistrictIds юборилмайди (сервер рад этади).
      expect(m.keys.toSet(), {'stage', 'ageMin', 'ageMax', 'registration', 'relative', 'car', 'spend', 'budgetReference'});
      expect(m['stage'], 'public');
      expect(kFamilyBonusStages, ['off', 'public']);
      expect(FamilyBonusConfig.fromMap({...raw, 'stage': 'pilot'}).stage, 'off', reason: 'эски internal/pilot — ўчиқ');
      expect(m['relative']['maxCount'], isNull);
      expect(m['relative']['relations'], ['spouse', 'son'], reason: 'барқарор тартиб');
      expect(m['car'], {'enabled': false, 'amount': 20000, 'categories': ['oil', 'tire'], 'onePerPerson': true});
      expect(m['registration'], {'enabled': true, 'amount': 50000, 'registeredSinceMs': 1766530800000});
      expect(m['budgetReference'], 200000000000);
    });

    test('state: exists=false — defaults ишлатилади; ҳисоблагичлар', () {
      final s = FamilyBonusState.fromMap({
        'ok': true,
        'exists': false,
        'canEdit': true,
        'version': 0,
        'grantsPaused': false,
        'defaults': {'registration': {'amount': 50000}, 'budgetReference': 200000000000},
        'config': {},
        'counters': {'grantedAmount': 70000, 'car': {'grantedAmount': 20000, 'grantedCount': 1, 'claimedCount': 2}},
        'activeAmount': 60000,
        'updatedAtMs': null,
        'updatedBy': '',
      });
      expect(s.exists, isFalse);
      expect(s.config.registrationAmount, 50000);
      expect(s.counters.grantedAmount, 70000);
      expect(s.counters.car.claimedCount, 2);
      expect(s.counters.registration.grantedAmount, 0);
      expect(s.activeAmount, 60000);
      expect(s.updatedAtMs, isNull);
    });

    test('хато коди: details.code → матн калити (энг узун мос)', () {
      FirebaseFunctionsException e(String code) => FirebaseFunctionsException(code: 'invalid-argument', message: 'x', details: {'code': code});
      expect(familyBonusErrorKey(familyBonusErrorCode(e('VALIDATION_relative.tiers'))), 'err_relative.tiers');
      expect(familyBonusErrorKey(familyBonusErrorCode(e('VALIDATION_relative.tiers.2.amount'))), 'err_relative.tiers');
      expect(familyBonusErrorKey(familyBonusErrorCode(e('VALIDATION_ageMax'))), 'err_ageMax');
      expect(familyBonusErrorKey(familyBonusErrorCode(e('VALIDATION_reason'))), 'err_reason');
      expect(familyBonusErrorKey(familyBonusErrorCode(e('VALIDATION_somethingNew'))), 'err_generic');
      expect(familyBonusErrorKey(familyBonusErrorCode(e('CONFIG_VERSION_CONFLICT'))), 'conflict');
      expect(familyBonusErrorKey(familyBonusErrorCode(FirebaseFunctionsException(code: 'permission-denied', message: 'no'))), 'denied');
      expect(familyBonusErrorKey(familyBonusErrorCode(StateError('boom'))), 'saveFail');
    });

    test('3 тил: ҳар калитда кирилл, лотин ва рус матни', () {
      for (final k in ['title', 'pauseNote', 'budgetNote', 'err_relative.tiers', 'oldPrefix']) {
        final cyr = familyBonusText('uz_Cyrl', k);
        final lat = familyBonusText('uz_Latn', k);
        final ru = familyBonusText('ru', k);
        expect({cyr, lat, ru}.length, greaterThan(1), reason: k);
        expect(cyr, isNot(k));
      }
      expect(familyBonusText('uz_Latn', 'title'), 'Oilaviy bonus');
      expect(familyBonusText('ru', 'calcTotal', {'sum': '145 000 сум'}), 'Итого: 145 000 сум');
    });
  });
}
