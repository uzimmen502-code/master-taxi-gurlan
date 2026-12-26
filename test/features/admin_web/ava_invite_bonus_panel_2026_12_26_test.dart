// «AVA бонус» → «Таклиф бонуси» панели (эга 2026-12-26): юклаш, мажбурий майдонлар, фақат бутун сон, сабаб узунлиги,
// сақлаш шакли (config + reason + baseVersion), версия зиддияти → қайта юклаш + хабар, фақат кўриш (admin), варақ ўрни.
import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/ava_bonus_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/screens/ava_family_bonus_panel.dart' show familyBonusDateTime;
import 'package:ava_gurlan/features/admin_web/screens/ava_invite_bonus_panel.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_invite_bonus_service.dart';
import 'package:ava_gurlan/features/admin_web/utils/family_bonus_config.dart';
import 'package:ava_gurlan/features/admin_web/utils/invite_bonus_config.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _saved = InviteBonusConfig(
  stage: 'internal',
  amount: 5000,
  maxPerInviter: 20,
  budgetTotal: 1000000,
  budgetDaily: 50000,
  validityDays: 90,
  maxOrderSharePct: 20,
  newUserWindowHours: 72,
  testerIds: ['998901234567'],
  pilotDistrictIds: ['gurlan'],
);

FirebaseFunctionsException _err(String code, {String status = 'failed-precondition'}) =>
    FirebaseFunctionsException(code: status, message: 'x', details: <String, dynamic>{'code': code});

class _Fake extends AdminInviteBonusService {
  _Fake({
    this.canEdit = true,
    this.exists = true,
    this.conflictOnce = false,
    this.changed = true,
    InviteBonusConfig? config,
  })  : config = config ?? (exists ? _saved : const InviteBonusConfig()),
        version = exists ? 4 : 0;

  final bool canEdit;
  bool exists;
  bool conflictOnce;
  bool changed;
  InviteBonusConfig config;
  int version;
  int gets = 0;
  Object? loadError;
  Object? saveError;
  final List<(InviteBonusConfig, String, int)> saves = [];

  @override
  Future<InviteBonusAdminState> getConfig() async {
    gets++;
    final e = loadError;
    if (e != null) throw e;
    return InviteBonusAdminState.fromMap({
      'ok': true,
      'exists': exists,
      'canEdit': canEdit,
      'version': version,
      'config': config.toMap(),
      'defaults': {
        'stage': 'off',
        'validityDays': 90,
        'maxOrderSharePct': 20,
        'newUserWindowHours': 72,
        'testerIds': const <String>[],
        'pilotDistrictIds': const <String>[],
        'paused': false,
      },
      'totals': {
        'rewardedInvitees': 12,
        'grantedAmount': 60000,
        'pendingClaims': 3,
        'todayGrantedAmount': 10000,
        'spentAmount': 25000,
        'expiredAmount': 0,
        'revokedAmount': 5000,
        'forfeitedAmount': 0,
      },
      'updatedAtMs': exists ? 1766570000000 : null,
      'updatedBy': exists ? '***4567' : '',
    });
  }

  @override
  Future<({bool changed, int version})> setConfig(
    InviteBonusConfig config, {
    required String reason,
    required int baseVersion,
  }) async {
    if (conflictOnce) {
      // Орада бошқа админ сақлаган: серверда янги версия ва бошқа сумма.
      conflictOnce = false;
      version++;
      this.config = const InviteBonusConfig(
          stage: 'public', amount: 7000, maxPerInviter: 10, budgetTotal: 700000, budgetDaily: 0);
      throw _err('CONFIG_VERSION_CONFLICT');
    }
    final e = saveError;
    if (e != null) throw e;
    saves.add((config, reason, baseVersion));
    if (!changed) return (changed: false, version: version);
    this.config = config;
    exists = true;
    version++;
    return (changed: true, version: version);
  }
}

Future<void> _pump(WidgetTester t, Widget w) async {
  await t.binding.setSurfaceSize(const Size(1280, 3000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(theme: AppTheme.light, home: Scaffold(body: w)));
  await t.pumpAndSettle();
}

Finder _k(String key) => find.byKey(ValueKey(key));

String _text(WidgetTester t, String key) => t.widget<Text>(_k(key)).data!;

String _field(WidgetTester t, String key) => t.widget<TextField>(_k(key)).controller!.text;

bool _enabled(WidgetTester t, String key) {
  final w = t.widget(_k(key));
  if (w is ButtonStyleButton) return w.onPressed != null;
  if (w is TextField) return w.enabled != false;
  throw StateError('$key: ${w.runtimeType}');
}

/// Форма остидаги хатолар рўйхати матни (бўлмаса — бўш).
String _errors(WidgetTester t) => _k('ib_errors').evaluate().isEmpty
    ? ''
    : t.widgetList<Text>(find.descendant(of: _k('ib_errors'), matching: find.byType(Text))).map((w) => w.data).join('\n');

Future<void> _type(WidgetTester t, String key, String text) async {
  await t.enterText(_k(key), text);
  await t.pump();
}

Future<void> _save(WidgetTester t) async {
  await t.tap(_k('ib_save'));
  await t.pumpAndSettle();
}

class _Family extends AdminFamilyBonusService {
  @override
  Future<FamilyBonusState> getConfig() async => FamilyBonusState.fromMap({
        'exists': true,
        'canEdit': true,
        'version': 1,
        'config': const FamilyBonusConfig().toMap(),
        'defaults': const FamilyBonusConfig().toMap(),
      });

  @override
  Future<List<FamilyBonusVersion>> listVersions({int limit = 50}) async => const [];
}

void main() {
  group('юклаш', () {
    testWidgets('сақланган созлама: версия, майдонлар, ҳисоблагичлар; сабабсиз сақлаб бўлмайди', (t) async {
      final f = _Fake();
      await _pump(t, AvaInviteBonusPanel(service: f));
      expect(_text(t, 'ib_title'), 'Таклиф бонуси');
      expect(_text(t, 'ib_version'), '(версия 4)');
      expect(_text(t, 'ib_updated'), 'Охирги ўзгариш: ${familyBonusDateTime(1766570000000)} · ***4567');
      expect(_k('ib_not_saved'), findsNothing);
      expect(_k('ib_readonly'), findsNothing);
      expect([
        _field(t, 'ib_amount'),
        _field(t, 'ib_max_per_inviter'),
        _field(t, 'ib_budget_total'),
        _field(t, 'ib_budget_daily'),
        _field(t, 'ib_validity_days'),
        _field(t, 'ib_max_share'),
        _field(t, 'ib_window_hours'),
        _field(t, 'ib_testers'),
        _field(t, 'ib_districts'),
        _field(t, 'ib_reason'),
      ], ['5000', '20', '1000000', '50000', '90', '20', '72', '998901234567', 'gurlan', '']);
      expect(t.widget<SegmentedButton<String>>(_k('ib_stage')).selected, {'internal'});
      expect(t.widget<Switch>(_k('ib_paused')).value, isFalse);
      expect([
        _text(t, 'ib_total_rewardedInvitees'),
        _text(t, 'ib_total_grantedAmount'),
        _text(t, 'ib_total_todayGrantedAmount'),
        _text(t, 'ib_total_pendingClaims'),
        _text(t, 'ib_total_spentAmount'),
        _text(t, 'ib_total_expiredAmount'),
        _text(t, 'ib_total_revokedAmount'),
        _text(t, 'ib_total_forfeitedAmount'),
      ], ['12 та', '60 000 сўм', '10 000 сўм', '3 та', '25 000 сўм', '0 сўм', '5 000 сўм', '0 сўм']);
      expect(_errors(t), isEmpty);
      expect(_enabled(t, 'ib_save'), isFalse, reason: 'сабаб киритилмаган');
      expect(f.gets, 1);
    });

    testWidgets('юклаб бўлмади — хабар ва «Янгилаш»; қайта уринишда очилади', (t) async {
      final f = _Fake()..loadError = Exception('socket');
      await _pump(t, AvaInviteBonusPanel(service: f));
      expect(_text(t, 'ib_load_error'), 'Юклаб бўлмади. Қайта уриниб кўринг.');
      expect(_k('ib_form'), findsNothing);
      f.loadError = null;
      await t.tap(find.text('Янгилаш'));
      await t.pumpAndSettle();
      expect(_k('ib_form'), findsOneWidget);
      expect(f.gets, 2);
    });

    testWidgets('тил: Кир → Lot → Рус; изоҳда бонус фақат Супермаркетда сарфланиши айтилган', (t) async {
      await _pump(t, AvaInviteBonusPanel(service: _Fake()));
      expect(find.textContaining('Бонус фақат Супермаркетда сарфланади'), findsOneWidget);
      await t.tap(find.text('Lot'));
      await t.pumpAndSettle();
      expect(_text(t, 'ib_title'), 'Taklif bonusi');
      expect(find.textContaining('Bonus faqat Supermarketda sarflanadi'), findsOneWidget);
      expect(_text(t, 'ib_total_grantedAmount'), "60 000 so'm");
      await t.tap(find.text('Рус'));
      await t.pumpAndSettle();
      expect(_text(t, 'ib_title'), 'Бонус за приглашение');
      expect(find.textContaining('Бонус тратится только в Супермаркете'), findsOneWidget);
      expect(_text(t, 'ib_total_grantedAmount'), '60 000 сум');
    });
  });

  group('мажбурий майдонлар ва сақлаш', () {
    testWidgets('ҳали сақланмаган: тўртта майдон бўш → хато, сақлаш ўчиқ; тўлдирилса — сақланади', (t) async {
      final f = _Fake(exists: false);
      await _pump(t, AvaInviteBonusPanel(service: f));
      expect(_k('ib_not_saved'), findsOneWidget);
      expect(_text(t, 'ib_version'), '(версия 0)');
      expect(_k('ib_updated'), findsNothing);
      for (final k in ['ib_amount', 'ib_max_per_inviter', 'ib_budget_total', 'ib_budget_daily']) {
        expect(_field(t, k), '', reason: '$k: сукут қиймат йўқ');
      }
      final errors = _errors(t);
      expect(errors, contains('Бонус суммаси: 1 дан 10 000 000 сўмгача бутун сон.'));
      expect(errors, contains('Таклифлар чегараси: 1 дан 1 000 000 гача бутун сон.'));
      expect(errors, contains('Умумий бюджет:'));
      expect(errors, contains('Кунлик бюджет:'));

      await _type(t, 'ib_reason', 'Биринчи созлаш');
      expect(_enabled(t, 'ib_save'), isFalse, reason: 'сабаб бор, лекин мажбурий майдонлар бўш');

      await _type(t, 'ib_amount', '5000');
      await _type(t, 'ib_max_per_inviter', '20');
      await _type(t, 'ib_budget_total', '1000000');
      expect(_enabled(t, 'ib_save'), isFalse, reason: 'кунлик бюджет ҳали киритилмаган (0 ҳам аниқ ёзилиши керак)');
      await _type(t, 'ib_budget_daily', '0');
      expect(_errors(t), isEmpty);
      expect(_enabled(t, 'ib_save'), isTrue);

      await _save(t);
      expect(f.saves, hasLength(1));
      final (cfg, reason, base) = f.saves.single;
      expect(cfg.toMap(), {
        'stage': 'off',
        'amount': 5000,
        'maxPerInviter': 20,
        'budgetTotal': 1000000,
        'budgetDaily': 0,
        'testerIds': <String>[],
        'pilotDistrictIds': <String>[],
        'paused': false,
      });
      expect(reason, 'Биринчи созлаш');
      expect(base, 0);
      expect(f.gets, 2, reason: 'сақлангач қайта юкланади');
      expect(_text(t, 'ib_msg'), 'Сақланди: версия 1.');
      expect(_text(t, 'ib_version'), '(версия 1)');
      expect(_k('ib_not_saved'), findsNothing);
      expect(_field(t, 'ib_reason'), '');
      expect(_enabled(t, 'ib_save'), isFalse);
    });

    testWidgets('тўлиқ шакл: босқич, тўхтатиш, ихтиёрий майдонлар, рўйхатлар; сабаб кесилиб юборилади', (t) async {
      final f = _Fake();
      await _pump(t, AvaInviteBonusPanel(service: f));
      await t.tap(_k('ib_stage_pilot'));
      await t.pump();
      await t.tap(_k('ib_paused'));
      await t.pump();
      await _type(t, 'ib_amount', '7500');
      await _type(t, 'ib_validity_days', '');
      await _type(t, 'ib_max_share', '50');
      await _type(t, 'ib_testers', '90 123 45 67, +998 91 111 22 33');
      await _type(t, 'ib_districts', 'urganch gurlan, urganch');
      await _type(t, 'ib_reason', '  Пилот бошланди  ');
      expect(_errors(t), isEmpty);
      await _save(t);
      final (cfg, reason, base) = f.saves.single;
      expect(cfg.toMap(), {
        'stage': 'pilot',
        'amount': 7500,
        'maxPerInviter': 20,
        'budgetTotal': 1000000,
        'budgetDaily': 50000,
        'maxOrderSharePct': 50,
        'newUserWindowHours': 72,
        'testerIds': ['998901234567', '998911112233'],
        'pilotDistrictIds': ['gurlan', 'urganch'],
        'paused': true,
      });
      expect(reason, 'Пилот бошланди');
      expect(base, 4);
      expect(_text(t, 'ib_msg'), 'Сақланди: версия 5.');
    });

    testWidgets('ўзгариш йўқ — хабар, қайта юкланмайди', (t) async {
      final f = _Fake(changed: false);
      await _pump(t, AvaInviteBonusPanel(service: f));
      await _type(t, 'ib_reason', 'Текширув');
      await _save(t);
      expect(f.saves, hasLength(1));
      expect(_text(t, 'ib_msg'), 'Ўзгариш йўқ.');
      expect(f.gets, 1);
      expect(_text(t, 'ib_version'), '(версия 4)');
    });
  });

  group('фақат бутун сон ва чегаралар', () {
    testWidgets('каср, манфий ва ҳарф киритиб бўлмайди; узунлик чекланган', (t) async {
      await _pump(t, AvaInviteBonusPanel(service: _Fake()));
      await _type(t, 'ib_amount', '12.5');
      expect(_field(t, 'ib_amount'), '125');
      await _type(t, 'ib_amount', '-300 сўм');
      expect(_field(t, 'ib_amount'), '300');
      await _type(t, 'ib_amount', '1 000,50');
      expect(_field(t, 'ib_amount'), '100050');
      await _type(t, 'ib_amount', '123456789');
      expect(_field(t, 'ib_amount'), '12345678', reason: 'энг кўпи 8 рақам');
      await _type(t, 'ib_budget_daily', 'abc');
      expect(_field(t, 'ib_budget_daily'), '');
      await _type(t, 'ib_max_share', '1234');
      expect(_field(t, 'ib_max_share'), '123');
    });

    testWidgets('чегарадан ташқари қиймат — майдон остида хато ва сақлаш ўчиқ; тузатилса ёқилади', (t) async {
      await _pump(t, AvaInviteBonusPanel(service: _Fake()));
      await _type(t, 'ib_reason', 'Синов');
      expect(_enabled(t, 'ib_save'), isTrue);

      await _type(t, 'ib_amount', '0');
      expect(_errors(t), contains('Бонус суммаси: 1 дан 10 000 000 сўмгача бутун сон.'));
      expect(_enabled(t, 'ib_save'), isFalse);
      await _type(t, 'ib_amount', '10000001');
      expect(_enabled(t, 'ib_save'), isFalse);
      await _type(t, 'ib_amount', '5000');
      expect(_enabled(t, 'ib_save'), isTrue);

      // Умумий бюджет бонус суммасидан кам.
      await _type(t, 'ib_budget_total', '4999');
      expect(_errors(t), contains('Умумий бюджет: бонус суммасидан кам бўлмаган'));
      expect(_enabled(t, 'ib_save'), isFalse);
      await _type(t, 'ib_budget_total', '1000000');

      // Кунлик бюджет: суммадан кам ёки умумийдан кўп.
      await _type(t, 'ib_budget_daily', '4999');
      expect(_errors(t), contains('Кунлик бюджет: 0 (чекловсиз) ёки бонус суммасидан умумий бюджетгача бутун сон.'));
      await _type(t, 'ib_budget_daily', '1000001');
      expect(_enabled(t, 'ib_save'), isFalse);
      await _type(t, 'ib_budget_daily', '0');
      expect(_errors(t), isEmpty);

      await _type(t, 'ib_max_share', '101');
      expect(_errors(t), contains('Буюртма улуши: 1 дан 100 % гача.'));
      await _type(t, 'ib_max_share', '');
      await _type(t, 'ib_validity_days', '0');
      expect(_errors(t), contains('Бонус муддати: 1 дан 3650 кунгача.'));
      await _type(t, 'ib_validity_days', '');
      await _type(t, 'ib_testers', '12345');
      expect(_errors(t), contains('Синовчи рақамлари:'));
      await _type(t, 'ib_testers', '');
      await _type(t, 'ib_districts', 'гурлан');
      expect(_errors(t), contains('Туман ID:'));
      expect(_enabled(t, 'ib_save'), isFalse);
      await _type(t, 'ib_districts', '');
      expect(_errors(t), isEmpty);
      expect(_enabled(t, 'ib_save'), isTrue);
    });

    testWidgets('сабаб: 2 белги — ўчиқ, 3 белги — ёқилган; 300 дан ортиқ киритиб бўлмайди', (t) async {
      await _pump(t, AvaInviteBonusPanel(service: _Fake()));
      await _type(t, 'ib_reason', 'аб');
      expect(_enabled(t, 'ib_save'), isFalse);
      await _type(t, 'ib_reason', '  аб  ');
      expect(_enabled(t, 'ib_save'), isFalse, reason: 'бўшлиқ ҳисобга кирмайди');
      await _type(t, 'ib_reason', 'абв');
      expect(_enabled(t, 'ib_save'), isTrue);
      expect(t.widget<TextField>(_k('ib_reason')).maxLength, 300);
      await _type(t, 'ib_reason', 'я' * 301);
      expect(_field(t, 'ib_reason').length, 300);
      expect(_enabled(t, 'ib_save'), isTrue);
    });
  });

  group('сервер рад жавоблари', () {
    testWidgets('версия зиддияти → созлама қайта юкланади + хабар; кейинги сақлаш янги версия билан', (t) async {
      final f = _Fake(conflictOnce: true);
      await _pump(t, AvaInviteBonusPanel(service: f));
      await _type(t, 'ib_amount', '6000');
      await _type(t, 'ib_reason', 'Сумма оширилди');
      await _save(t);
      expect(f.saves, isEmpty);
      expect(f.gets, 2, reason: 'зиддиятда сервер ҳолати қайта юкланади');
      expect(_text(t, 'ib_msg'),
          'Бошқа админ шу пайтда ўзгартирди — созлама қайта юкланди. Ўзгаришларни қайта киритинг.');
      expect(_text(t, 'ib_version'), '(версия 5)');
      expect(_field(t, 'ib_amount'), '7000', reason: 'форма сервердаги қийматга қайтди');
      expect(t.widget<SegmentedButton<String>>(_k('ib_stage')).selected, {'public'});
      expect(_field(t, 'ib_reason'), '');
      expect(_enabled(t, 'ib_save'), isFalse);

      await _type(t, 'ib_amount', '6000');
      await _type(t, 'ib_reason', 'Сумма оширилди');
      await _save(t);
      final (cfg, _, base) = f.saves.single;
      expect(cfg.amount, 6000);
      expect(base, 5);
      expect(_text(t, 'ib_msg'), 'Сақланди: версия 6.');
    });

    testWidgets('рухсат йўқ / сервер текшируви / номаълум хато — тушунарли хабар, форма сақланади', (t) async {
      final f = _Fake();
      await _pump(t, AvaInviteBonusPanel(service: f));
      await _type(t, 'ib_amount', '6000');
      await _type(t, 'ib_reason', 'Синов');

      f.saveError = _err('PERMISSION_DENIED', status: 'permission-denied');
      await _save(t);
      expect(_text(t, 'ib_msg'), 'Рухсат йўқ: фақат бош админ.');

      f.saveError = _err('VALIDATION_budgetDaily', status: 'invalid-argument');
      await _save(t);
      expect(_text(t, 'ib_msg'), 'Кунлик бюджет: 0 (чекловсиз) ёки бонус суммасидан умумий бюджетгача бутун сон.');

      f.saveError = _err('VALIDATION_reason', status: 'invalid-argument');
      await _save(t);
      expect(_text(t, 'ib_msg'), 'Сабаб: 3–300 белги.');

      f.saveError = _err('VALIDATION_newField', status: 'invalid-argument');
      await _save(t);
      expect(_text(t, 'ib_msg'), 'Нотўғри қиймат: newField.');

      f.saveError = Exception('socket');
      await _save(t);
      expect(_text(t, 'ib_msg'), 'Сақлаб бўлмади. Қайта уриниб кўринг.');

      expect(f.saves, isEmpty);
      expect(f.gets, 1, reason: 'зиддиятдан бошқа хатода қайта юкланмайди');
      expect(_field(t, 'ib_amount'), '6000', reason: 'киритилган қиймат йўқолмайди');
      expect(_field(t, 'ib_reason'), 'Синов');
      expect(_enabled(t, 'ib_save'), isTrue);
    });

    test('хато коди → матн калити', () {
      expect(inviteBonusErrorKey('CONFIG_VERSION_CONFLICT'), 'conflict');
      expect(inviteBonusErrorKey('PERMISSION_DENIED'), 'denied');
      expect(inviteBonusErrorKey('CONFIG_NOT_FOUND'), 'err_config_not_found');
      expect(inviteBonusErrorKey('VALIDATION_amount'), 'err_amount');
      expect(inviteBonusErrorKey('VALIDATION_maxPerInviter'), 'err_maxPerInviter');
      expect(inviteBonusErrorKey('VALIDATION_reason'), 'err_reason');
      expect(inviteBonusErrorKey('VALIDATION_unknownField'), 'err_generic');
      expect(inviteBonusErrorKey('UNKNOWN'), 'saveFail');
      for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        for (final field in [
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
          'reason',
        ]) {
          final key = inviteBonusErrorKey('VALIDATION_$field');
          expect(key, 'err_$field');
          expect(inviteBonusText(lang, key), isNot(key), reason: '$lang $key — матн бор');
        }
      }
    });
  });

  group('фақат кўриш (admin)', () {
    testWidgets('canEdit: false — огоҳлантириш, майдонлар ва сақлаш ўчиқ, ҳеч нарса юборилмайди', (t) async {
      final f = _Fake(canEdit: false);
      await _pump(t, AvaInviteBonusPanel(service: f));
      expect(_text(t, 'ib_readonly'), 'Фақат кўриш: созламани фақат бош админ (superadmin) ўзгартира олади.');
      for (final k in [
        'ib_amount',
        'ib_max_per_inviter',
        'ib_budget_total',
        'ib_budget_daily',
        'ib_validity_days',
        'ib_max_share',
        'ib_window_hours',
        'ib_testers',
        'ib_districts',
        'ib_reason',
      ]) {
        expect(_enabled(t, k), isFalse, reason: k);
      }
      expect(t.widget<SegmentedButton<String>>(_k('ib_stage')).onSelectionChanged, isNull);
      expect(t.widget<Switch>(_k('ib_paused')).onChanged, isNull);
      expect(_enabled(t, 'ib_save'), isFalse);
      // Қийматлар ва ҳисоблагичлар кўринади.
      expect(_field(t, 'ib_amount'), '5000');
      expect(_text(t, 'ib_total_grantedAmount'), '60 000 сўм');
      await t.tap(_k('ib_stage_public'), warnIfMissed: false);
      await t.tap(_k('ib_save'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(t.widget<SegmentedButton<String>>(_k('ib_stage')).selected, {'internal'});
      expect(f.saves, isEmpty);
    });
  });

  group('«AVA бонус» экрани', () {
    testWidgets('«Таклиф бонуси» варағи — «Ҳисоботлар»дан кейин, эски варақлардан олдин; очилса панел', (t) async {
      await t.binding.setSurfaceSize(const Size(1600, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = _Fake();
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        supportedLocales: const [Locale('en', 'US')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AvaBonusAdminScreen(
          familyBonusService: _Family(),
          inviteBonusService: f,
          programsBuilder: (_) => const Text('stub'),
        ),
      ));
      await t.pumpAndSettle();
      double x(String k) => t.getTopLeft(_k(k)).dx;
      for (final k in ['family_bonus', 'reports', 'invite_bonus', 'programs', 'family', 'car', 'regions']) {
        expect(_k('ava_bonus_tab_$k'), findsOneWidget, reason: k);
      }
      expect(x('ava_bonus_tab_family_bonus'), lessThan(x('ava_bonus_tab_reports')));
      expect(x('ava_bonus_tab_reports'), lessThan(x('ava_bonus_tab_invite_bonus')));
      expect(x('ava_bonus_tab_invite_bonus'), lessThan(x('ava_bonus_tab_programs')));
      expect(find.descendant(of: _k('ava_bonus_tab_invite_bonus'), matching: find.text('Таклиф бонуси')), findsOneWidget);
      expect(f.gets, 0, reason: 'варақ очилмагунча сервер чақирилмайди');

      await t.tap(_k('ava_bonus_tab_invite_bonus'));
      await t.pumpAndSettle();
      expect(_k('ib_form'), findsOneWidget);
      expect(_text(t, 'ib_version'), '(версия 4)');
      expect(f.gets, 1);

      await t.tap(_k('ava_bonus_tab_programs'));
      await t.pumpAndSettle();
      expect(find.text('stub'), findsOneWidget, reason: 'эски дастурлар варағи ўз ўрнида');
    });

    test('манба: варақлар сони 7; ҳисоботдан «Эски: дастурлар»га ўтиш индекси 3', () {
      final src = File('lib/features/admin_web/screens/ava_bonus_admin_screen.dart').readAsStringSync();
      expect(RegExp(r'length:\s*7\b').hasMatch(src), isTrue);
      expect(src, contains('const _kProgramsTab = 3;'));
      expect("Tab(key: const ValueKey('ava_bonus_tab_".allMatches(src).length, 7);
    });
  });

  test('матнлар: тақиқланган сўзлар йўқ («ҳамён / hamyon / кошелёк», «AI», SMS)', () {
    final src = File('lib/features/admin_web/screens/ava_invite_bonus_panel.dart').readAsStringSync();
    expect(RegExp(r'ҳамён|ҳамен|hamyon|кошел|sms|смс', caseSensitive: false).hasMatch(src), isFalse);
    expect(RegExp(r'\bAI\b').hasMatch(src), isFalse);
    for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      expect(inviteBonusText(lang, 'intro'), contains('Telegram'));
      expect(inviteBonusText(lang, 'intro'), contains('AVA'));
    }
    expect(inviteBonusText('uz_Cyrl', 'spendTitle'), 'Бонусни сарфлаш (Супермаркет)');
    expect(inviteBonusText('xx', 'title'), 'Таклиф бонуси', reason: 'номаълум тил — uz_Cyrl');
    expect(inviteBonusText('ru', 'saved', {'v': '9'}), 'Сохранено: версия 9.');
  });
}
