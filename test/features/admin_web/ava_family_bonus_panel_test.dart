// «AVA бонус» → «Оилавий бонус» панели (эга 2026-12-24, SPEC §9): юклаш, калькулятор, сақлаш (сабаб + baseVersion),
// «Тўхтатиш» (тасдиқ + сабаб), бюджет қизил огоҳлантириши, фақат кўриш (canEdit:false), версия зиддияти.
// Сурат (эга кўриши учун): $env:AVA_SCREENS='1'; flutter test test/features/admin_web/ava_family_bonus_panel_test.dart
//   → D:\tmp\sm_mockups\family_bonus_admin.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/ava_family_bonus_panel.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:ava_gurlan/features/admin_web/utils/family_bonus_config.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _shots = Platform.environment['AVA_SCREENS'] == '1';

class _Fake extends AdminFamilyBonusService {
  _Fake({this.canEdit = true, this.granted = 1000000, this.conflictOnce = false});

  final bool canEdit;
  final int granted;
  bool conflictOnce;
  int version = 3;
  bool paused = false;
  bool spendPaused = false;
  int gets = 0;
  final List<(FamilyBonusConfig, String, int)> saves = [];
  final List<(bool, String, int)> pauses = [];
  final List<(bool, String, int)> spendCalls = [];

  @override
  Future<FamilyBonusState> getConfig() async {
    gets++;
    return FamilyBonusState.fromMap({
      'ok': true,
      'exists': true,
      'canEdit': canEdit,
      'version': version,
      'grantsPaused': paused,
      'spendPaused': spendPaused,
      'spendPausedAtMs': spendPaused ? 1766570000000 : null,
      'spendPauses': const [],
      'config': const FamilyBonusConfig(stage: 'public', budgetReference: 5000000).toMap(),
      'defaults': const FamilyBonusConfig().toMap(),
      'counters': {
        'grantedAmount': granted,
        'grantedCount': 12,
        'spentAmount': 300000,
        'expiredAmount': 0,
        'revokedAmount': 0,
        'forfeitedAmount': 0,
        'registration': {'grantedAmount': 500000, 'grantedCount': 10},
        'relative': {'grantedAmount': 480000, 'grantedCount': 1},
        'car': {'grantedAmount': 20000, 'grantedCount': 1, 'claimedCount': 2},
      },
      'activeAmount': granted - 300000,
      'updatedAtMs': 1766570000000,
      'updatedBy': '***4567',
    });
  }

  @override
  Future<({bool changed, int version})> setConfig(FamilyBonusConfig config, {required String reason, required int baseVersion}) async {
    if (conflictOnce) {
      conflictOnce = false;
      version++;
      throw FirebaseFunctionsException(code: 'failed-precondition', message: 'x', details: {'code': 'CONFIG_VERSION_CONFLICT'});
    }
    saves.add((config, reason, baseVersion));
    version++;
    return (changed: true, version: version);
  }

  @override
  Future<({bool changed, int version})> setPaused(bool p, {required String reason, required int baseVersion}) async {
    pauses.add((p, reason, baseVersion));
    paused = p;
    version++;
    return (changed: true, version: version);
  }

  @override
  Future<({bool changed, int version})> setSpendPaused(bool p, {required String reason, required int baseVersion}) async {
    spendCalls.add((p, reason, baseVersion));
    spendPaused = p;
    version++;
    return (changed: true, version: version);
  }

  @override
  Future<List<FamilyBonusVersion>> listVersions({int limit = 50}) async => [
        FamilyBonusVersion.fromMap({
          'version': 3, 'atMs': 1766570000000, 'by': '***4567', 'reason': 'Ички синов', 'changedKeys': ['stage'],
          'kind': 'config', 'stage': 'internal', 'grantsPaused': false,
        }),
        FamilyBonusVersion.fromMap({
          'version': 2, 'atMs': 1766560000000, 'by': '***4567', 'reason': 'Тўхтатилди', 'changedKeys': ['grantsPaused'],
          'kind': 'pause', 'stage': 'off', 'grantsPaused': true,
        }),
        FamilyBonusVersion.fromMap({
          'version': 1, 'atMs': 1766550000000, 'by': '***4567', 'reason': 'Текширув',
          'changedKeys': ['spendPaused', 'relative.ageGap.parentYears', 'car.onePerPerson', 'янги.калит'],
          'kind': 'spend_pause', 'stage': 'off', 'grantsPaused': false, 'spendPaused': true,
        }),
      ];
}

Future<void> _pump(WidgetTester t, Widget w) async {
  await t.binding.setSurfaceSize(const Size(1280, 4000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(theme: AppTheme.light, home: Scaffold(body: w)));
  await t.pumpAndSettle();
}

Text _text(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key)));

bool _enabled(WidgetTester t, String key) {
  final w = t.widget(find.byKey(ValueKey(key)));
  if (w is ButtonStyleButton) return w.onPressed != null;
  if (w is TextField) return w.enabled != false;
  throw StateError('$key: ${w.runtimeType}');
}

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    inter.addFont(Future.value(ByteData.view(File('assets/fonts/Inter-$w.ttf').readAsBytesSync().buffer)));
  }
  await inter.load();
  final root = Platform.environment['FLUTTER_ROOT'] ?? r'C:\develop\flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

void main() {
  testWidgets('сурат (фақат AVA_SCREENS=1)', (t) async {
    await t.runAsync(_loadFonts);
    final key = GlobalKey();
    await t.binding.setSurfaceSize(const Size(1100, 3300));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light,
          home: Scaffold(body: AvaFamilyBonusPanel(service: _Fake(granted: 6000000)))),
    ));
    await t.pumpAndSettle();
    final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final img = await b.toImage(pixelRatio: 1);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(r'D:\tmp\sm_mockups').createSync(recursive: true);
      File(r'D:\tmp\sm_mockups\family_bonus_admin.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }, skip: !_shots);

  testWidgets('юклаш: версия, тарих, калькулятор 145 000, ўзгартириш превьюни дарҳол янгилайди', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    expect(find.text('Оилавий бонус'), findsOneWidget);
    expect(_text(t, 'fb_version').data, '(версия 3)');
    expect(find.byKey(const ValueKey('fb_history_3')), findsOneWidget);
    expect(find.byKey(const ValueKey('fb_history_2')), findsOneWidget);
    expect(_text(t, 'fb_calc_total').data, 'Жами: 145 000 сўм');

    // Формадаги қиймат (сақланмаган) — превьюга дарҳол таъсир қилади.
    await t.enterText(find.byKey(const ValueKey('fb_rest_amount')), '0');
    await t.pump();
    expect(_text(t, 'fb_calc_total').data, 'Жами: 120 000 сўм');
    await t.enterText(find.byKey(const ValueKey('fb_calc_n')), '5');
    await t.pump();
    expect(_text(t, 'fb_calc_total').data, 'Жами: 120 000 сўм');
    await t.tap(find.byKey(const ValueKey('fb_calc_car')));
    await t.pump();
    expect(_text(t, 'fb_calc_total').data, 'Жами: 100 000 сўм');
  });

  testWidgets('сақлаш: сабабсиз ўчиқ; сабаб + baseVersion билан юборади, кейин қайта юклайди', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    expect(_enabled(t, 'fb_save'), isFalse, reason: 'сабаб йўқ');
    await t.enterText(find.byKey(const ValueKey('fb_reg_amount')), '60000');
    await t.enterText(find.byKey(const ValueKey('fb_reason')), 'Пилот учун оширилди');
    await t.pump();
    expect(_enabled(t, 'fb_save'), isTrue);
    await t.tap(find.byKey(const ValueKey('fb_save')));
    await t.pumpAndSettle();
    expect(f.saves, hasLength(1));
    final (cfg, reason, base) = f.saves.single;
    expect(base, 3);
    expect(reason, 'Пилот учун оширилди');
    expect(cfg.registrationAmount, 60000);
    expect(cfg.stage, 'public');
    expect(cfg.toMap().containsKey('internalPhones'), isFalse);
    expect(cfg.toMap()['relative']['tiers'], [{'count': 5, 'amount': 10000}]);
    expect(_text(t, 'fb_msg').data, 'Сақланди: версия 4.');
    expect(f.gets, 2);
  });

  testWidgets('H1 (эга 2026-12-25): босқич фақат Ўчиқ / Ҳамма учун; ички синов рақамлари ва пилот туманлари майдони йўқ', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    expect(find.byKey(const ValueKey('fb_stage_off')), findsOneWidget);
    expect(find.byKey(const ValueKey('fb_stage_public')), findsOneWidget);
    expect(find.byKey(const ValueKey('fb_stage_internal')), findsNothing);
    expect(find.byKey(const ValueKey('fb_stage_pilot')), findsNothing);
    expect(find.byKey(const ValueKey('fb_phones')), findsNothing);
    expect(find.byKey(const ValueKey('fb_districts')), findsNothing);
  });

  testWidgets('нотўғри поғона (ўсмайди) — хато кўринади, сақлаш ўчиқ; қатор қўшиш/олиб ташлаш', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    await t.tap(find.byKey(const ValueKey('fb_tier_add')));
    await t.pump();
    expect(find.byKey(const ValueKey('fb_tier_count_1')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('fb_tier_count_1')), '3');
    await t.enterText(find.byKey(const ValueKey('fb_reason')), 'синов');
    await t.pump();
    expect(find.byKey(const ValueKey('fb_tiers_error')), findsOneWidget);
    expect(find.byKey(const ValueKey('fb_errors')), findsOneWidget);
    expect(_enabled(t, 'fb_save'), isFalse);
    await t.tap(find.byKey(const ValueKey('fb_tier_remove_1')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('fb_tier_count_1')), findsNothing);
    expect(find.byKey(const ValueKey('fb_errors')), findsNothing);
    expect(_enabled(t, 'fb_save'), isTrue);
  });

  testWidgets('Тўхтатиш: тасдиқ ойнаси, сабаб шарт, версия ошади, сақланмаган форма сақланиб қолади', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    expect(_text(t, 'fb_pause_status').data, 'Ёқилган — янги бонуслар берилмоқда');
    await t.enterText(find.byKey(const ValueKey('fb_reg_amount')), '70000');
    await t.tap(find.byKey(const ValueKey('fb_pause_btn')));
    await t.pumpAndSettle();
    expect(find.text('Бонус беришни тўхтатасизми?'), findsOneWidget);
    expect(_enabled(t, 'fb_pause_ok'), isFalse);
    await t.enterText(find.byKey(const ValueKey('fb_pause_reason')), 'Бюджет тугади');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fb_pause_ok')));
    await t.pumpAndSettle();
    expect(f.pauses.single, (true, 'Бюджет тугади', 3));
    expect(_text(t, 'fb_pause_status').data, 'Тўхтатилган — янги бонус берилмайди');
    expect(_text(t, 'fb_version').data, '(версия 4)');
    expect(t.widget<TextField>(find.byKey(const ValueKey('fb_reg_amount'))).controller!.text, '70000');
    // Кейинги сақлаш янги версия устига.
    await t.enterText(find.byKey(const ValueKey('fb_reason')), 'Рўйхат бонуси');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fb_save')));
    await t.pumpAndSettle();
    expect(f.saves.single.$3, 4);
  });

  testWidgets('ёш фарқи ва «битта машина бонуси» (эга 2026-12-25): юкланади, чегара хатоси, сақлашда юборилади', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    expect(t.widget<TextField>(find.byKey(const ValueKey('fb_gap_parent'))).controller!.text, '15');
    expect(t.widget<TextField>(find.byKey(const ValueKey('fb_gap_grand'))).controller!.text, '30');
    expect(t.widget<Switch>(find.byKey(const ValueKey('fb_car_one_per_person'))).value, isTrue);
    expect(find.byKey(const ValueKey('fb_car_one_off_hint')), findsNothing);
    expect(_text(t, 'fb_gap_hint').data, contains('бонус берилмайди'));
    expect(_text(t, 'fb_gap_hint').data, contains('сақланиб қолади'));

    await t.enterText(find.byKey(const ValueKey('fb_gap_parent')), '18');
    await t.enterText(find.byKey(const ValueKey('fb_gap_grand')), '0');
    await t.enterText(find.byKey(const ValueKey('fb_reason')), 'Ёш фарқи кучайтирилди');
    await t.pump();
    expect(find.byKey(const ValueKey('fb_errors')), findsOneWidget);
    expect(find.textContaining('Бобо-буви ёш фарқи: 1–100 йил.'), findsWidgets);
    expect(_enabled(t, 'fb_save'), isFalse);

    await t.enterText(find.byKey(const ValueKey('fb_gap_grand')), '35');
    await t.tap(find.byKey(const ValueKey('fb_car_one_per_person')));
    await t.pump();
    expect(find.byKey(const ValueKey('fb_car_one_off_hint')), findsOneWidget);
    expect(_text(t, 'fb_car_one_off_hint').data, contains('бир нечта бонус олиши мумкин'));
    expect(_enabled(t, 'fb_save'), isTrue);
    await t.tap(find.byKey(const ValueKey('fb_save')));
    await t.pumpAndSettle();
    final (cfg, _, base) = f.saves.single;
    expect(base, 3);
    expect(cfg.ageGapParentYears, 18);
    expect(cfg.ageGapGrandparentYears, 35);
    expect(cfg.carOnePerPerson, isFalse);
    expect(cfg.toMap()['relative']['ageGap'], {'parentYears': 18, 'grandparentYears': 35});
    expect(cfg.toMap()['car']['onePerPerson'], isFalse);
  });

  testWidgets('Сарфлашни тўхтатиш: алоҳида карта, сабаб шарт, callable, ҳолат ва «қачондан»; форма сақланиб қолади', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    // Иккита алоҳида карта: янги бонус бериш ва берилганини сарфлаш.
    expect(find.byKey(const ValueKey('fb_pause_card')), findsOneWidget);
    expect(find.byKey(const ValueKey('fb_spend_card')), findsOneWidget);
    expect(find.text('Янги бонус бериш'), findsOneWidget);
    expect(find.text('Берилган бонусни сарфлаш'), findsOneWidget);
    expect(_text(t, 'fb_spend_status').data, 'Ёқилган — бонус буюртмаларда қўлланмоқда');
    expect(find.byKey(const ValueKey('fb_spend_since')), findsNothing);
    final note = _text(t, 'fb_spend_note').data!;
    expect(note, contains('мижоз ўз пули билан тўлайди'));
    expect(note, contains('Бекор қилинган буюртмалар бонуси барибир қайтарилади'));
    expect(note, contains('муддатига қайтариб қўшилади'));
    expect(note, contains('ҳеч нарса йўқолмайди'));
    expect(find.descendant(of: find.byKey(const ValueKey('fb_spend_btn')), matching: find.text('Сарфлашни тўхтатиш')), findsOneWidget);

    await t.enterText(find.byKey(const ValueKey('fb_reg_amount')), '70000');
    await t.tap(find.byKey(const ValueKey('fb_spend_btn')));
    await t.pumpAndSettle();
    expect(find.text('Бонус сарфлашни тўхтатасизми?'), findsOneWidget);
    expect(_enabled(t, 'fb_pause_ok'), isFalse, reason: 'сабаб мажбурий');
    await t.enterText(find.byKey(const ValueKey('fb_pause_reason')), 'Фирибгарлик текшируви');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fb_pause_ok')));
    await t.pumpAndSettle();
    expect(f.spendCalls.single, (true, 'Фирибгарлик текшируви', 3));
    expect(f.pauses, isEmpty, reason: 'янги бонус беришга тегилмайди');
    expect(_text(t, 'fb_spend_status').data, 'Тўхтатилган — бонус буюртмаларга қўлланмайди');
    expect(_text(t, 'fb_spend_since').data, 'Сарф тўхтатилган вақт: 24.12.2025 14:53');
    expect(_text(t, 'fb_pause_status').data, 'Ёқилган — янги бонуслар берилмоқда');
    expect(_text(t, 'fb_version').data, '(версия 4)');
    expect(_text(t, 'fb_msg').data, 'Бонус сарфлаш тўхтатилди.');
    expect(t.widget<TextField>(find.byKey(const ValueKey('fb_reg_amount'))).controller!.text, '70000');
    expect(find.descendant(of: find.byKey(const ValueKey('fb_spend_btn')), matching: find.text('Сарфлашни давом эттириш')), findsOneWidget);

    // Давом эттириш — янги версия устига.
    await t.tap(find.byKey(const ValueKey('fb_spend_btn')));
    await t.pumpAndSettle();
    expect(find.text('Бонус сарфлашни давом эттирасизми?'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('fb_pause_reason')), 'Текширув тугади');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fb_pause_ok')));
    await t.pumpAndSettle();
    expect(f.spendCalls.last, (false, 'Текширув тугади', 4));
    expect(_text(t, 'fb_spend_status').data, 'Ёқилган — бонус буюртмаларда қўлланмоқда');
    expect(find.byKey(const ValueKey('fb_spend_since')), findsNothing);
    expect(_text(t, 'fb_msg').data, 'Бонус сарфлаш давом эттирилди.');
  });

  testWidgets('Сарфлашни тўхтатиш: canEdit:false — карта ва «қачондан» кўринади, тугма ўчиқ', (t) async {
    final ro = _Fake(canEdit: false)..spendPaused = true;
    await _pump(t, AvaFamilyBonusPanel(service: ro));
    expect(find.byKey(const ValueKey('fb_spend_card')), findsOneWidget);
    expect(_text(t, 'fb_spend_status').data, 'Тўхтатилган — бонус буюртмаларга қўлланмайди');
    expect(find.byKey(const ValueKey('fb_spend_since')), findsOneWidget);
    expect(_enabled(t, 'fb_spend_btn'), isFalse);
  });

  testWidgets('Сарфлашни тўхтатиш: тасдиқ ойнаси бекор қилинса — чақирилмайди', (t) async {
    final f = _Fake();
    await _pump(t, AvaFamilyBonusPanel(service: f));
    await t.tap(find.byKey(const ValueKey('fb_spend_btn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('fb_pause_cancel')));
    await t.pumpAndSettle();
    expect(f.spendCalls, isEmpty);
  });

  testWidgets('тарих: spend_pause қатори ва ўзгарган калитлар тушунарли ёрлиқ билан', (t) async {
    await _pump(t, AvaFamilyBonusPanel(service: _Fake()));
    final row = find.byKey(const ValueKey('fb_history_1'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.textContaining('сарфни тўхтатиш/давом эттириш')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.textContaining('сарф тўхтатилган')), findsOneWidget);
    final sub = find.descendant(of: row, matching: find.textContaining('Ўзгарган:'));
    final text = t.widget<Text>(sub).data!;
    expect(text, contains('Берилган бонусни сарфлаш'));
    expect(text, contains('Ота-она боладан камида, йил'));
    expect(text, contains('Бир кишига умрда битта машина бонуси'));
    expect(text, contains('янги.калит'));
    expect(find.descendant(of: find.byKey(const ValueKey('fb_history_3')), matching: find.textContaining('Ўзгарган: Босқич')), findsOneWidget);
  });

  testWidgets('бюджет: берилган > кўрсатма — қизил огоҳлантириш; автоматик тўхтамаслик ёзилган', (t) async {
    await _pump(t, AvaFamilyBonusPanel(service: _Fake(granted: 6000000)));
    expect(find.byKey(const ValueKey('fb_budget_over')), findsOneWidget);
    expect(find.textContaining('ЎЗ-ЎЗИДАН ТЎХТАМАЙДИ'), findsOneWidget);
    expect(_text(t, 'fb_budget_ref').data, contains('120%'));
    expect(_text(t, 'fb_c_active').data, '5 700 000 сўм');
  });

  testWidgets('бюджет ичида — огоҳлантириш йўқ', (t) async {
    await _pump(t, AvaFamilyBonusPanel(service: _Fake(granted: 1000000)));
    expect(find.byKey(const ValueKey('fb_budget_over')), findsNothing);
  });

  testWidgets('canEdit:false — фақат кўриш: майдонлар, Сақлаш ва Тўхтатиш ўчиқ; калькулятор ишлайди', (t) async {
    final f = _Fake(canEdit: false);
    await _pump(t, AvaFamilyBonusPanel(service: f));
    expect(find.byKey(const ValueKey('fb_readonly')), findsOneWidget);
    expect(_enabled(t, 'fb_save'), isFalse);
    expect(_enabled(t, 'fb_pause_btn'), isFalse);
    expect(_enabled(t, 'fb_reg_amount'), isFalse);
    expect(_enabled(t, 'fb_reason'), isFalse);
    expect(_enabled(t, 'fb_tier_add'), isFalse);
    await t.enterText(find.byKey(const ValueKey('fb_calc_n')), '0');
    await t.pump();
    expect(_text(t, 'fb_calc_total').data, 'Жами: 70 000 сўм');
  });

  testWidgets('версия зиддияти: қайта юклайди ва тушунарли хабар', (t) async {
    final f = _Fake(conflictOnce: true);
    await _pump(t, AvaFamilyBonusPanel(service: f));
    await t.enterText(find.byKey(const ValueKey('fb_reason')), 'синов');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fb_save')));
    await t.pumpAndSettle();
    expect(f.saves, isEmpty);
    expect(f.gets, 2);
    expect(_text(t, 'fb_version').data, '(версия 4)');
    expect(_text(t, 'fb_msg').data, contains('Бошқа админ'));
  });

  testWidgets('тил алмашади: лотин ва рус', (t) async {
    await _pump(t, AvaFamilyBonusPanel(service: _Fake(), initialLang: 'uz_Latn'));
    expect(find.text('Oilaviy bonus'), findsOneWidget);
    expect(_text(t, 'fb_calc_total').data, "Jami: 145 000 so'm");
    await t.tap(find.text('Рус'));
    await t.pumpAndSettle();
    expect(find.text('Семейный бонус'), findsOneWidget);
    expect(_text(t, 'fb_calc_total').data, 'Итого: 145 000 сум');
  });
}
