// «Харажатлар ҳисоботи» (эга 2026-12-06) — умумий кўриниш: меъёр/ҳолат ранглари, UNKNOWN (0 эмас),
// бюджет, 14 кун, хато ҳолатлари; админ бўлими (MaterialLocalizations йўқолмайди).
import 'package:ava_gurlan/features/ops_report/ops_cost_report_admin_section.dart';
import 'package:ava_gurlan/features/ops_report/ops_cost_report_api.dart';
import 'package:ava_gurlan/features/ops_report/ops_cost_report_models.dart';
import 'package:ava_gurlan/features/ops_report/widgets/ops_cost_report_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart';

class _FakeApi implements OpsCostReportApi {
  _FakeApi(this._load);
  final Future<OpsCostReportBundle> Function() _load;
  int calls = 0;

  @override
  Future<OpsCostReportBundle> load() {
    calls++;
    return _load();
  }
}

Map<String, dynamic> _metric(int? value, int norm, String status, {String? reason, int? ratio}) => {
      'value': value,
      'norm': norm,
      'ratioPct': ratio,
      'status': status,
      'reason': reason,
    };

Map<String, dynamic> _report(String date, {String overall = 'OK', bool monitoringOk = true}) => {
      'date': date,
      'overallStatus': overall,
      'monitoringStatus': monitoringOk ? 'OK' : 'ERROR',
      'ownerActionRequired': overall != 'OK',
      'anomalies': overall == 'ANOMALY' ? ['firestoreWrites'] : <String>[],
      'metrics': {
        'firestoreReads': _metric(null, 85850, 'UNKNOWN', reason: 'PERMISSION_DENIED'),
        'firestoreWrites': _metric(overall == 'ANOMALY' ? 4900000 : 300, 270, overall == 'ANOMALY' ? 'ANOMALY' : 'OK',
            ratio: overall == 'ANOMALY' ? 1814815 : 111),
        'firestoreDeletes': _metric(4, 4, 'OK', ratio: 100),
        'gen1Executions': _metric(20000, 18389, 'OK', ratio: 109),
        'cloudRunRequests': _metric(12, 5, 'HIGH', ratio: 240),
        'logBytes': _metric(60000000, 70000000, 'OK', ratio: 86),
      },
      'topFunctions': {
        'status': 'OK',
        'items': [
          {'name': 'onShopItemWrite', 'executions': 9100000},
        ],
      },
      'budget': {'status': 'OK', 'items': <Object>[]},
      'thresholds': {
        'monthlyCostNorm': {'currencyCode': 'USD', 'minMinor': 2500, 'maxMinor': 3500, 'basis': 'PROPOSED'},
      },
    };

OpsCostReportBundle _bundle({bool withBudget = true, bool stale = false, List<Map<String, dynamic>>? reports}) =>
    OpsCostReportBundle.fromMap({
      'reports': reports ?? [_report('2026-12-05', overall: 'ANOMALY', monitoringOk: false), _report('2026-12-04')],
      'budgets': withBudget
          ? [
              {
                'budgetId': 'budget-1',
                'budgetDisplayName': 'AVA ойлик',
                'currencyCode': 'USD',
                'currencyExponent': 2,
                'costMinor': 2100,
                'budgetMinor': 3500,
                'usedBp': 6000,
                'alertThresholdBp': 5000,
                'forecastThresholdBp': null,
                'status': 'OK',
              },
            ]
          : <Object>[],
      'budgetPeriodMonth': withBudget ? '2026-12' : null,
      'expectedLatestDate': '2026-12-05',
      'reportStale': stale,
    });

Future<void> _pump(WidgetTester tester, OpsCostReportApi api) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(evL10nApp(home: Scaffold(body: OpsCostReportView(key: UniqueKey(), api: api)), locale: evUzCyrl));
  await tester.pumpAndSettle();
}

void main() {
  String t(String key) => evTr(evUzCyrl, key);

  testWidgets('ҳисобот: меъёр ва ранглар, UNKNOWN 0 эмас, бюджет, аномалия, 14 кун', (tester) async {
    await _pump(tester, _FakeApi(() async => _bundle()));

    expect(find.text(t('opsr_latest_day').replaceAll('{date}', '2026-12-05')), findsOneWidget);
    // UNKNOWN: қиймат йўқ — «UNKNOWN» ва «Номаълум», сабаби кўрсатилади; 0 ЙЎҚ.
    final reads = find.byKey(const ValueKey('opsr-metric-firestoreReads'));
    expect(find.descendant(of: reads, matching: find.text(t('opsr_value_unknown'))), findsOneWidget);
    expect(find.descendant(of: reads, matching: find.text(t('opsr_status_UNKNOWN'))), findsOneWidget);
    expect(find.descendant(of: reads, matching: find.textContaining(t('opsr_reason_PERMISSION_DENIED'))), findsOneWidget);
    expect(find.descendant(of: reads, matching: find.text('0')), findsNothing);
    // Аномалия ва юқори.
    final writes = find.byKey(const ValueKey('opsr-metric-firestoreWrites'));
    expect(find.descendant(of: writes, matching: find.text('4 900 000')), findsOneWidget);
    expect(find.descendant(of: writes, matching: find.text(t('opsr_status_ANOMALY'))), findsOneWidget);
    final run = find.byKey(const ValueKey('opsr-metric-cloudRunRequests'));
    expect(find.descendant(of: run, matching: find.text(t('opsr_status_HIGH'))), findsOneWidget);
    final logs = find.byKey(const ValueKey('opsr-metric-logBytes'));
    expect(find.descendant(of: logs, matching: find.text('60.0 MB')), findsOneWidget);
    // Аномалия рўйхати, monitoring хатоси, раҳбар аралашуви.
    expect(find.widgetWithText(Chip, t('opsr_m_firestoreWrites')), findsOneWidget);
    expect(find.byKey(const ValueKey('opsr-monitoring-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('opsr-owner-action')), findsOneWidget);
    // Бюджет: бутун сонли пул форматлаш.
    expect(find.text(r'$21.00 / $35.00 (60%)'), findsOneWidget);
    expect(find.text(t('opsr_alert_exceeded').replaceAll('{pct}', '50')), findsOneWidget);
    expect(find.textContaining(r'$25.00–$35.00'), findsOneWidget);
    // Топ функция ва 14 кун.
    expect(find.text('onShopItemWrite'), findsOneWidget);
    expect(find.byKey(const ValueKey('opsr-day-2026-12-05')), findsOneWidget);
    expect(find.byKey(const ValueKey('opsr-day-2026-12-04')), findsOneWidget);
    expect(find.byKey(const ValueKey('opsr-stale')), findsNothing);
    // Ранг: аномалия — қизил (danger), меъёрда — яшил (ok).
    final anomalyText = tester.widget<Text>(find.descendant(of: writes, matching: find.text(t('opsr_status_ANOMALY'))));
    final okText = tester.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('opsr-metric-firestoreDeletes')), matching: find.text(t('opsr_status_OK'))));
    expect(anomalyText.style!.color, isNot(okText.style!.color));
  });

  testWidgets('бюджет йўқ → UNKNOWN матни; кечиккан ҳисобот → огоҳлантириш', (tester) async {
    await _pump(tester, _FakeApi(() async => _bundle(withBudget: false, stale: true)));
    expect(find.byKey(const ValueKey('opsr-budget-none')), findsOneWidget);
    expect(find.text(t('opsr_stale').replaceAll('{date}', '2026-12-05')), findsOneWidget);
  });

  testWidgets('ҳисобот йўқ → «Ҳали ҳисобот йўқ»', (tester) async {
    await _pump(tester, _FakeApi(() async => _bundle(reports: const [])));
    expect(find.byKey(const ValueKey('opsr-empty')), findsOneWidget);
  });

  testWidgets('рухсат йўқ → фойдаланувчи матни, қайта уриниш йўқ; хато → қайта уриниш', (tester) async {
    await _pump(tester, _FakeApi(() async => throw const OpsCostReportException(OpsCostReportErrorKind.forbidden, 'OPS_REPORT_FORBIDDEN')));
    expect(find.text(t('opsr_forbidden')), findsOneWidget);
    expect(find.text(t('opsr_retry')), findsNothing);
    expect(find.textContaining('OPS_REPORT_FORBIDDEN'), findsNothing, reason: 'ички код кўрсатилмайди');

    var fail = true;
    final api = _FakeApi(() async {
      if (fail) throw const OpsCostReportException(OpsCostReportErrorKind.failed, 'internal');
      return _bundle();
    });
    await _pump(tester, api);
    expect(find.text(t('opsr_load_failed')), findsOneWidget);
    fail = false;
    await tester.tap(find.text(t('opsr_retry')));
    await tester.pumpAndSettle();
    expect(api.calls, 2);
    expect(find.byKey(const ValueKey('opsr-day-2026-12-05')), findsOneWidget);
  });

  testWidgets('админ бўлими: AppLocalizations уланмаган иловада ҳам кирилл матн, MaterialLocalizations сақланади', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: OpsCostReportAdminSection(api: _FakeApi(() async => _bundle()))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(t('opsr_title')), findsOneWidget, reason: 'AppBar сарлавҳаси uz_Cyrl');
    expect(find.byKey(const ValueKey('opsr-day-2026-12-05')), findsOneWidget);
  });

  test('моделлар: пул бутун арифметика, bp, номаълум ҳолат', () {
    expect(opsFormatMoney(14033, 'USD', 2), r'$140.33');
    expect(opsFormatMoney(-50, 'USD', 2), r'-$0.50');
    expect(opsFormatMoney(141, 'JPY', 0), '141 JPY');
    expect(opsFormatMoney(123456789, 'UZS', 2), '1 234 567.89 UZS');
    expect(opsFormatBp(7712), '77.1');
    expect(opsFormatBp(10000), '100');
    expect(opsFormatCount(1320000), '1 320 000');
    expect(opsFormatBytes(13400000000), '13.40 GB');
    expect(OpsStatus.parse('WEIRD'), OpsStatus.unknown);
    final m = OpsMetric.fromMap('firestoreReads', {'value': null, 'status': 'UNKNOWN'});
    expect(m.value, isNull);
    expect(opsFormatMetricValue('firestoreReads', m.value), isNull);
  });
}
