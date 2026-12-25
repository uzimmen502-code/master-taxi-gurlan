// «Илова пульси» (эга 2026-12-25 «шуни қўш»): сервер `report.pulse` (functions/ops_cost_report.js loadPulse) —
// кечаги янги фойдаланувчилар, буюртмалар, супермаркет буюртмалари, фаол фойдаланувчилар (ҳозирча NOT_TRACKED).
// Модел: null — UNKNOWN (0 эмас), 0 — ҳақиқий сон; эски ҳисоботда pulse йўқ → ҳаммаси null. Карта — ҳисобот экранида.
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

Map<String, dynamic> _report(String date, {Map<String, dynamic>? pulse}) => {
      'date': date,
      'overallStatus': 'OK',
      'monitoringStatus': 'OK',
      'ownerActionRequired': false,
      'anomalies': <String>[],
      'metrics': <String, dynamic>{},
      'topFunctions': {'status': 'OK', 'items': <Object>[]},
      'budget': {'status': 'OK', 'items': <Object>[]},
      'thresholds': <String, dynamic>{},
      if (pulse != null) 'pulse': pulse,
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

const _pulse = {
  'newUsers': {'value': 12, 'reason': null},
  'orders': {'value': 0, 'reason': null},
  'smOrders': {'value': null, 'reason': 'QUERY_FAILED'},
  'activeUsers': {'value': null, 'reason': 'NOT_TRACKED'},
};

void main() {
  test('модел: 4 калит сервер тартибида; null → UNKNOWN (сабаби билан), 0 — ҳақиқий сон', () {
    final r = OpsDailyReport.fromMap(_report('2026-12-05', pulse: _pulse));
    expect(r.pulse.map((p) => p.key), kOpsPulseKeys);
    expect(kOpsPulseKeys, ['newUsers', 'orders', 'smOrders', 'activeUsers']);
    expect(r.pulse[0].value, 12);
    expect(r.pulse[1].value, 0);
    expect(r.pulse[2].value, isNull);
    expect(r.pulse[2].reason, 'QUERY_FAILED');
    expect(r.pulse[3].reason, 'NOT_TRACKED');
  });

  test('модел: эски ҳисобот (pulse йўқ) — ҳаммаси null, ташланмайди', () {
    final r = OpsDailyReport.fromMap(_report('2026-12-04'));
    expect(r.pulse.length, 4);
    expect(r.pulse.every((p) => p.value == null && p.reason == null), isTrue);
    // Бузуқ қиймат (сатр) — null.
    final bad = OpsDailyReport.fromMap(_report('2026-12-04', pulse: {'newUsers': {'value': 'x'}}));
    expect(bad.pulse[0].value, isNull);
  });

  testWidgets('карта: сарлавҳа, 4 қатор — сон / 0 / UNKNOWN + сабаб (уч тил файлидан)', (tester) async {
    await _pump(tester, _report('2026-12-05', pulse: _pulse));
    expect(find.byKey(const ValueKey('opsr-pulse')), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_pulse_title')), findsOneWidget);
    for (final k in kOpsPulseKeys) {
      expect(find.byKey(ValueKey('opsr-pulse-$k')), findsOneWidget, reason: k);
      expect(find.text(evTr(evUzCyrl, 'opsr_pulse_$k')), findsOneWidget, reason: k);
    }
    expect(find.text('12'), findsOneWidget);
    expect(find.text('0'), findsOneWidget, reason: 'ҳақиқий 0 кўрсатилади');
    // UNKNOWN матни кўрсаткич қаторларида ҳам бор — фақат пульс картаси ичида санаймиз.
    final inPulse = find.descendant(of: find.byKey(const ValueKey('opsr-pulse')), matching: find.text(evTr(evUzCyrl, 'opsr_value_unknown')));
    expect(inPulse, findsNWidgets(2), reason: 'smOrders + activeUsers');
    expect(find.text(evTr(evUzCyrl, 'opsr_reason_NOT_TRACKED')), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_reason_QUERY_FAILED')), findsOneWidget);
  });

  testWidgets('карта: эски ҳисобот — 4 қатор UNKNOWN, сабабсиз', (tester) async {
    await _pump(tester, _report('2026-12-04'));
    expect(find.byKey(const ValueKey('opsr-pulse')), findsOneWidget);
    final inPulse = find.descendant(of: find.byKey(const ValueKey('opsr-pulse')), matching: find.text(evTr(evUzCyrl, 'opsr_value_unknown')));
    expect(inPulse, findsNWidgets(4));
    expect(find.descendant(of: find.byKey(const ValueKey('opsr-pulse')), matching: find.text(evTr(evUzCyrl, 'opsr_reason_NO_DATA'))), findsNothing, reason: 'reason null — сабаб ёзилмайди');
  });
}
