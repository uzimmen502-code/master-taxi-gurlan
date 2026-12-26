// «Робот» банди (эга 2026-12-26: «харажатни ошиб кетишини назорат қилиш учун кунлик ҳисоботга қўшимча банд кирит»):
// сервер `report.robot` (functions/ops_cost_report.js evaluateRobot) — роботнинг сервер функциялари чақирувлари,
// олдинги кунлар ўртачасига нисбати, барча чақирувлардаги улуши, бир фаол фойдаланувчига тўғри келиши.
// Модел: null — UNKNOWN (0 эмас); эски ҳисоботда банд йўқ → карта кўрсатилмайди. Ҳисоб — серверда, бу ер фақат кўрсатади.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/ops_report/ops_cost_report_api.dart';
import 'package:ava_gurlan/features/ops_report/ops_cost_report_models.dart';
import 'package:ava_gurlan/features/ops_report/ops_report_seen_store.dart';
import 'package:ava_gurlan/features/ops_report/widgets/ops_cost_report_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart';

class _FakeApi implements OpsCostReportApi {
  _FakeApi(this.bundle);
  final OpsCostReportBundle bundle;
  @override
  Future<OpsCostReportBundle> load() async => bundle;
}

Map<String, dynamic> _report(String date, {Map<String, dynamic>? robot}) => {
      'date': date,
      'overallStatus': 'OK',
      'monitoringStatus': 'OK',
      'ownerActionRequired': false,
      'anomalies': <String>[],
      'metrics': <String, dynamic>{},
      'topFunctions': {'status': 'OK', 'items': <Object>[]},
      'budget': {'status': 'OK', 'items': <Object>[]},
      'thresholds': <String, dynamic>{},
      if (robot != null) 'robot': robot,
    };

OpsCostReportBundle _bundle(Map<String, dynamic> report) => OpsCostReportBundle.fromMap({
      'reports': [report],
      'budgets': <Object>[],
      'budgetPeriodMonth': null,
      'expectedLatestDate': '2026-12-05',
      'reportStale': false,
    });

Future<void> _pump(WidgetTester tester, Map<String, dynamic> report) async {
  tester.view.physicalSize = const Size(1080, 4000); // ListView lazy — карта пастда, баланд экран керак
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(evL10nApp(
    locale: evUzCyrl,
    home: Scaffold(body: OpsCostReportView(api: _FakeApi(_bundle(report)), seen: OpsReportSeenStore.memory())),
  ));
  await tester.pumpAndSettle();
}

// Сервер ёзадиган шакл (functions/test/ops_cost_report_pure.test.js R4 билан бир хил майдонлар).
const _robot = {
  'status': 'HIGH',
  'reason': null,
  'total': 1250,
  'norm': 500,
  'normDays': 7,
  'ratioPct': 250,
  'shareBp': 625,
  'perActiveUserX100': 3125,
  'items': [
    {'name': 'getMyDigest', 'executions': 1240},
    {'name': 'robotReportUnknown', 'executions': 9},
    {'name': 'dailyDigestRun', 'executions': 1},
  ],
};

Finder _inRobot(Finder f) => find.descendant(of: find.byKey(const ValueKey('opsr-robot')), matching: f);

void main() {
  test('модел: серверда ёзилган майдонлар ўзгаришсиз ўқилади', () {
    final r = OpsDailyReport.fromMap(_report('2026-12-05', robot: _robot)).robot!;
    expect(r.status, OpsStatus.high);
    expect(r.reason, isNull);
    expect(r.total, 1250);
    expect(r.norm, 500);
    expect(r.normDays, 7);
    expect(r.ratioPct, 250);
    expect(r.shareBp, 625);
    expect(r.perActiveUserX100, 3125);
    expect([for (final f in r.items) '${f.name}:${f.executions}'],
        ['getMyDigest:1240', 'robotReportUnknown:9', 'dailyDigestRun:1']);
  });

  test('модел: эски ҳисобот (банд йўқ) → null; маълумот йўқ → сон null (0 ЭМАС); бузуқ қиймат ташланади', () {
    expect(OpsDailyReport.fromMap(_report('2026-12-04')).robot, isNull);
    expect(OpsDailyReport.fromMap(_report('2026-12-04', robot: const {})).robot, isNotNull);
    final unknown = OpsDailyReport.fromMap(_report('2026-12-04', robot: const {
      'status': 'UNKNOWN',
      'reason': 'PERMISSION_DENIED',
      'total': null,
      'norm': null,
      'normDays': 2,
      'items': <Object>[],
    })).robot!;
    expect(unknown.total, isNull);
    expect(unknown.status, OpsStatus.unknown);
    expect(unknown.reason, 'PERMISSION_DENIED');
    expect(unknown.shareBp, isNull);
    expect(unknown.perActiveUserX100, isNull);
    final bad = OpsDailyReport.fromMap(_report('2026-12-04', robot: const {
      'status': 'WHAT',
      'total': 'x',
      'normDays': 'y',
      'items': [
        {'name': 'a', 'executions': 'many'},
        {'name': 'b', 'executions': 3},
        'junk',
      ],
    })).robot!;
    expect(bad.status, OpsStatus.unknown);
    expect(bad.total, isNull);
    expect(bad.normDays, 0);
    expect([for (final f in bad.items) f.name], ['b']);
  });

  test('формат: юздан бирлик — бутун арифметика', () {
    expect(opsFormatHundredths(0), '0.00');
    expect(opsFormatHundredths(5), '0.05');
    expect(opsFormatHundredths(205), '2.05');
    expect(opsFormatHundredths(3125), '31.25');
    expect(opsFormatHundredths(10000), '100.00');
    expect(opsFormatHundredths(-7), '0.00');
  });

  test('матнлар: банднинг 7 калити уч тилда бор ва бўш эмас; «AI» / «ҳамён» сўзлари йўқ', () {
    const keys = [
      'opsr_robot_title',
      'opsr_robot_total',
      'opsr_robot_avg',
      'opsr_robot_avg_pending',
      'opsr_robot_share',
      'opsr_robot_per_user',
      'opsr_robot_note',
    ];
    for (final code in const ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final j = jsonDecode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>;
      for (final k in keys) {
        final v = j[k];
        expect(v is String && v.trim().isNotEmpty, isTrue, reason: '$code: $k');
        expect(RegExp(r'\bAI\b|ҳамён|hamyon|кошел', caseSensitive: false).hasMatch(v as String), isFalse,
            reason: '$code: $k');
      }
      expect((j['opsr_robot_avg'] as String).contains('{n}') && (j['opsr_robot_avg'] as String).contains('{norm}'), isTrue,
          reason: code);
      expect((j['opsr_robot_avg_pending'] as String).contains('{n}'), isTrue, reason: code);
    }
  });

  testWidgets('карта: ҳолат, жами, ўртача ва нисбат, улуш, бир фойдаланувчига, функциялар, изоҳ', (tester) async {
    await _pump(tester, _report('2026-12-05', robot: _robot));
    expect(find.byKey(const ValueKey('opsr-robot')), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_robot_title')), findsOneWidget);
    // Ҳолат белгиси — карта сарлавҳасида (серверда ҳисобланган).
    expect(find.text(evTr(evUzCyrl, 'opsr_status_HIGH')), findsOneWidget);
    expect(_inRobot(find.text(opsFormatCount(1250))), findsOneWidget, reason: 'минг ажратгичи — экраннинг умумий формати');
    final avg = evTr(evUzCyrl, 'opsr_robot_avg').replaceAll('{n}', '7').replaceAll('{norm}', '500');
    final ratio = evTr(evUzCyrl, 'opsr_ratio').replaceAll('{pct}', '250');
    expect(_inRobot(find.text('$avg · $ratio')), findsOneWidget);
    expect(_inRobot(find.text('6.25%')), findsOneWidget, reason: '625 bp');
    expect(_inRobot(find.text('31.25')), findsOneWidget, reason: '3125 / 100');
    for (final name in const ['getMyDigest', 'robotReportUnknown', 'dailyDigestRun']) {
      expect(find.byKey(ValueKey('opsr-robot-fn-$name')), findsOneWidget, reason: name);
    }
    expect(_inRobot(find.text(evTr(evUzCyrl, 'opsr_executions').replaceAll('{n}', opsFormatCount(1240)))), findsOneWidget);
    expect(_inRobot(find.text(evTr(evUzCyrl, 'opsr_robot_note'))), findsOneWidget);
  });

  testWidgets('карта: меъёр ҳали йиғиляпти — сон бор, «Номаълум» ҳолат; улуш/фойдаланувчи номаълум → UNKNOWN (0 эмас)',
      (tester) async {
    await _pump(
      tester,
      _report('2026-12-05', robot: const {
        'status': 'UNKNOWN',
        'reason': 'NO_NORM',
        'total': 0,
        'norm': null,
        'normDays': 1,
        'ratioPct': null,
        'shareBp': null,
        'perActiveUserX100': null,
        'items': [
          {'name': 'getMyDigest', 'executions': 0},
        ],
      }),
    );
    expect(_inRobot(find.text('0')), findsOneWidget, reason: 'ҳақиқий 0 кўрсатилади');
    expect(_inRobot(find.text(evTr(evUzCyrl, 'opsr_robot_avg_pending').replaceAll('{n}', '1'))), findsOneWidget);
    expect(_inRobot(find.text(evTr(evUzCyrl, 'opsr_value_unknown'))), findsNWidgets(2), reason: 'улуш + фойдаланувчи');
  });

  testWidgets('карта: Monitoring хатоси — жами UNKNOWN + сабаб; функциялар рўйхати йўқ', (tester) async {
    await _pump(
      tester,
      _report('2026-12-05', robot: const {
        'status': 'UNKNOWN',
        'reason': 'PERMISSION_DENIED',
        'total': null,
        'norm': 500,
        'normDays': 7,
        'ratioPct': null,
        'shareBp': null,
        'perActiveUserX100': null,
        'items': <Object>[],
      }),
    );
    expect(_inRobot(find.text(evTr(evUzCyrl, 'opsr_value_unknown'))), findsNWidgets(3));
    final avg = evTr(evUzCyrl, 'opsr_robot_avg').replaceAll('{n}', '7').replaceAll('{norm}', '500');
    expect(_inRobot(find.text('$avg · ${evTr(evUzCyrl, 'opsr_reason_PERMISSION_DENIED')}')), findsOneWidget);
    expect(_inRobot(find.byType(Divider)), findsNothing);
  });

  testWidgets('эски ҳисобот (банд йўқ) — карта кўрсатилмайди, қолган экран ўзгармайди', (tester) async {
    await _pump(tester, _report('2026-12-04'));
    expect(find.byKey(const ValueKey('opsr-robot')), findsNothing);
    expect(find.text(evTr(evUzCyrl, 'opsr_robot_title')), findsNothing);
    expect(find.byKey(const ValueKey('opsr-pulse')), findsOneWidget);
  });
}
