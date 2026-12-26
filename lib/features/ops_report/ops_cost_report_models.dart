// «Харажатлар ҳисоботи» (AVA SYSTEM GUARD 3.3 «минимал Guard», эга 2026-12-06) — callable
// `getOpsCostReport` жавоби моделлари. Ҳисоб-китоб ва ҳолатлар СЕРВЕРДА (functions/ops_cost_report.js);
// бу ер фақат ўқийди ва форматлайди (44-банд). Маълумот йўқ — `null` (UI «UNKNOWN» кўрсатади, 0 эмас).

/// Сервер ҳолатлари: OK · HIGH · ANOMALY · UNKNOWN (бошқаси → UNKNOWN).
enum OpsStatus {
  ok,
  high,
  anomaly,
  unknown;

  static OpsStatus parse(Object? v) => switch (v) {
        'OK' => OpsStatus.ok,
        'HIGH' => OpsStatus.high,
        'ANOMALY' => OpsStatus.anomaly,
        _ => OpsStatus.unknown,
      };

  /// l10n калити қисми (`opsr_status_OK` …).
  String get wire => switch (this) {
        OpsStatus.ok => 'OK',
        OpsStatus.high => 'HIGH',
        OpsStatus.anomaly => 'ANOMALY',
        OpsStatus.unknown => 'UNKNOWN',
      };
}

/// Ҳисоботдаги кўрсаткичлар тартиби — сервер `METRICS` билан бир хил калитлар.
const List<String> kOpsMetricKeys = [
  'firestoreReads',
  'firestoreWrites',
  'firestoreDeletes',
  'gen1Executions',
  'cloudRunRequests',
  'logBytes',
];

int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
String _str(Object? v) => v == null ? '' : v.toString();
Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.map((k, x) => MapEntry(k.toString(), x)) : const <String, dynamic>{};
List<Object?> _list(Object? v) => v is List ? v : const [];

class OpsMetric {
  const OpsMetric({
    required this.key,
    required this.value,
    required this.norm,
    required this.ratioPct,
    required this.status,
    required this.reason,
  });

  factory OpsMetric.fromMap(String key, Object? raw) {
    final m = _map(raw);
    return OpsMetric(
      key: key,
      value: _int(m['value']),
      norm: _int(m['norm']),
      ratioPct: _int(m['ratioPct']),
      status: OpsStatus.parse(m['status']),
      reason: m['reason'] == null ? null : _str(m['reason']),
    );
  }

  final String key;

  /// `null` — маълумот йўқ (UNKNOWN), ҳеч қачон 0 деб кўрсатилмайди.
  final int? value;
  final int? norm;
  final int? ratioPct;
  final OpsStatus status;
  final String? reason;
}

class OpsTopFunction {
  const OpsTopFunction(this.name, this.executions);
  final String name;
  final int executions;
}

class OpsBudgetItem {
  const OpsBudgetItem({
    required this.budgetId,
    required this.displayName,
    required this.currencyCode,
    required this.currencyExponent,
    required this.costMinor,
    required this.budgetMinor,
    required this.usedBp,
    required this.alertThresholdBp,
    required this.forecastThresholdBp,
    required this.status,
  });

  factory OpsBudgetItem.fromMap(Object? raw) {
    final m = _map(raw);
    return OpsBudgetItem(
      budgetId: _str(m['budgetId']),
      displayName: _str(m['budgetDisplayName']),
      currencyCode: _str(m['currencyCode']),
      currencyExponent: _int(m['currencyExponent']) ?? 2,
      costMinor: _int(m['costMinor']),
      budgetMinor: _int(m['budgetMinor']),
      usedBp: _int(m['usedBp']),
      alertThresholdBp: _int(m['alertThresholdBp']),
      forecastThresholdBp: _int(m['forecastThresholdBp']),
      status: OpsStatus.parse(m['status']),
    );
  }

  final String budgetId;
  final String displayName;
  final String currencyCode;
  final int currencyExponent;

  /// Пул — бутун минор бирлик (USD → цент); float йўқ.
  final int? costMinor;
  final int? budgetMinor;

  /// Бюджетнинг неча basis point'и ишлатилган (10000 = 100 %).
  final int? usedBp;
  final int? alertThresholdBp;
  final int? forecastThresholdBp;
  final OpsStatus status;
}

class OpsMonthlyNorm {
  const OpsMonthlyNorm({required this.currencyCode, required this.minMinor, required this.maxMinor, required this.basis});

  static OpsMonthlyNorm? fromMap(Object? raw) {
    final m = _map(raw);
    final min = _int(m['minMinor']);
    final max = _int(m['maxMinor']);
    if (min == null || max == null) return null;
    return OpsMonthlyNorm(currencyCode: _str(m['currencyCode']), minMinor: min, maxMinor: max, basis: _str(m['basis']));
  }

  final String currencyCode;
  final int minMinor;
  final int maxMinor;
  final String basis;
}

/// «Илова пульси» калитлари (эга 2026-12-25) — сервер `PULSE_KEYS` билан бир хил тартиб.
const List<String> kOpsPulseKeys = ['newUsers', 'orders', 'smOrders', 'activeUsers'];

/// Пульс қатори: `value == null` — маълумот йўқ (сабаби `reason`: NOT_TRACKED · QUERY_FAILED · NO_DATA · TOO_MANY),
/// ҳеч қачон 0 деб кўрсатилмайди; `0` — ҳақиқий сон (count). Эски ҳисоботда `pulse` йўқ → ҳаммаси null.
class OpsPulseItem {
  const OpsPulseItem({required this.key, required this.value, required this.reason});

  factory OpsPulseItem.fromMap(String key, Object? raw) {
    final m = _map(raw);
    return OpsPulseItem(key: key, value: _int(m['value']), reason: m['reason'] == null ? null : _str(m['reason']));
  }

  final String key;
  final int? value;
  final String? reason;
}

/// «Робот» банди (эга 2026-12-26: «харажатни ошиб кетишини назорат қилиш учун кунлик ҳисоботга қўшимча банд»):
/// роботнинг сервер функциялари чақирувлари — сервер `report.robot` (functions/ops_cost_report.js evaluateRobot).
/// `total == null` — маълумот йўқ (0 ЭМАС); меъёр — олдинги [normDays] кун ўртачаси (етарли кун йиғилмагунча null).
class OpsRobotBlock {
  const OpsRobotBlock({
    required this.status,
    required this.reason,
    required this.total,
    required this.norm,
    required this.normDays,
    required this.ratioPct,
    required this.shareBp,
    required this.perActiveUserX100,
    required this.items,
  });

  /// Эски ҳисоботда банд йўқ → `null` (карта кўрсатилмайди).
  static OpsRobotBlock? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final m = _map(raw);
    return OpsRobotBlock(
      status: OpsStatus.parse(m['status']),
      reason: m['reason'] == null ? null : _str(m['reason']),
      total: _int(m['total']),
      norm: _int(m['norm']),
      normDays: _int(m['normDays']) ?? 0,
      ratioPct: _int(m['ratioPct']),
      shareBp: _int(m['shareBp']),
      perActiveUserX100: _int(m['perActiveUserX100']),
      items: [
        for (final f in _list(m['items']))
          if (_int(_map(f)['executions']) != null)
            OpsTopFunction(_str(_map(f)['name']), _int(_map(f)['executions'])!),
      ],
    );
  }

  final OpsStatus status;
  final String? reason;
  final int? total;
  final int? norm;
  final int normDays;
  final int? ratioPct;

  /// Барча сервер (gen1) чақирувларидаги улуш, basis point (10000 = 100 %).
  final int? shareBp;

  /// Бир фаол фойдаланувчига чақирув × 100 (бутун сон).
  final int? perActiveUserX100;
  final List<OpsTopFunction> items;
}

class OpsDailyReport {
  const OpsDailyReport({
    required this.date,
    required this.metrics,
    required this.topFunctions,
    required this.topFunctionsStatus,
    required this.budgetStatus,
    required this.budgetItems,
    required this.anomalies,
    required this.overallStatus,
    required this.monitoringOk,
    required this.ownerActionRequired,
    required this.monthlyNorm,
    required this.pulse,
    this.robot,
  });

  factory OpsDailyReport.fromMap(Object? raw) {
    final m = _map(raw);
    final metrics = _map(m['metrics']);
    final top = _map(m['topFunctions']);
    final budget = _map(m['budget']);
    final thresholds = _map(m['thresholds']);
    return OpsDailyReport(
      date: _str(m['date']),
      metrics: [for (final k in kOpsMetricKeys) OpsMetric.fromMap(k, metrics[k])],
      topFunctions: [
        for (final f in _list(top['items']))
          if (_int(_map(f)['executions']) != null)
            OpsTopFunction(_str(_map(f)['name']), _int(_map(f)['executions'])!),
      ],
      topFunctionsStatus: OpsStatus.parse(top['status']),
      budgetStatus: OpsStatus.parse(budget['status']),
      budgetItems: [for (final b in _list(budget['items'])) OpsBudgetItem.fromMap(b)],
      anomalies: [for (final a in _list(m['anomalies'])) _str(a)],
      overallStatus: OpsStatus.parse(m['overallStatus']),
      monitoringOk: m['monitoringStatus'] == 'OK',
      ownerActionRequired: m['ownerActionRequired'] == true,
      monthlyNorm: OpsMonthlyNorm.fromMap(thresholds['monthlyCostNorm']),
      pulse: [for (final k in kOpsPulseKeys) OpsPulseItem.fromMap(k, _map(m['pulse'])[k])],
      robot: OpsRobotBlock.fromMap(m['robot']),
    );
  }

  /// Тошкент календар куни `YYYY-MM-DD`.
  final String date;
  final List<OpsMetric> metrics;
  final List<OpsTopFunction> topFunctions;
  final OpsStatus topFunctionsStatus;
  final OpsStatus budgetStatus;
  final List<OpsBudgetItem> budgetItems;
  final List<String> anomalies;
  final OpsStatus overallStatus;
  final bool monitoringOk;
  final bool ownerActionRequired;
  final OpsMonthlyNorm? monthlyNorm;

  /// «Илова пульси» — `kOpsPulseKeys` тартибида (ҳар доим 4 та).
  final List<OpsPulseItem> pulse;

  /// «Робот» банди; эски ҳисоботда — `null`.
  final OpsRobotBlock? robot;

  OpsMetric? metric(String key) {
    for (final m in metrics) {
      if (m.key == key) return m;
    }
    return null;
  }
}

class OpsCostReportBundle {
  const OpsCostReportBundle({
    required this.reports,
    required this.budgets,
    required this.budgetPeriodMonth,
    required this.expectedLatestDate,
    required this.reportStale,
  });

  factory OpsCostReportBundle.fromMap(Map<String, dynamic> m) => OpsCostReportBundle(
        reports: [for (final r in _list(m['reports'])) OpsDailyReport.fromMap(r)],
        budgets: [for (final b in _list(m['budgets'])) OpsBudgetItem.fromMap(b)],
        budgetPeriodMonth: m['budgetPeriodMonth'] == null ? null : _str(m['budgetPeriodMonth']),
        expectedLatestDate: _str(m['expectedLatestDate']),
        reportStale: m['reportStale'] == true,
      );

  /// Янгиси биринчи (сервер тартиби), кўпи билан 14 кун.
  final List<OpsDailyReport> reports;

  /// Энг янги ой бюджет ҳолати (Budget → Pub/Sub).
  final List<OpsBudgetItem> budgets;
  final String? budgetPeriodMonth;
  final String expectedLatestDate;
  final bool reportStale;
}

// ── Форматлаш (фақат кўрсатиш; пул бутун сонли арифметика билан) ──

String _group(int n) {
  final s = n.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return n < 0 ? '-$b' : b.toString();
}

/// Сон: `1 320 000`.
String opsFormatCount(int n) => _group(n);

/// Байт: `70.0 MB`, `13.40 GB` (10^n бирликлар).
String opsFormatBytes(int bytes) {
  if (bytes >= 1000000000) return '${(bytes / 1e9).toStringAsFixed(2)} GB';
  if (bytes >= 1000000) return '${(bytes / 1e6).toStringAsFixed(1)} MB';
  if (bytes >= 1000) return '${(bytes / 1e3).toStringAsFixed(1)} KB';
  return '$bytes B';
}

/// Пул минор бирликдан: `$12.35`, `UZS 1 000.00`. Бутун сон бўлиш/қолдиқ — float ЙЎҚ.
String opsFormatMoney(int minor, String currencyCode, int exponent) {
  final neg = minor < 0;
  final abs = minor.abs();
  var unit = 1;
  for (var i = 0; i < exponent; i++) {
    unit *= 10;
  }
  final major = _group(abs ~/ unit);
  final frac = exponent > 0 ? '.${(abs % unit).toString().padLeft(exponent, '0')}' : '';
  final body = currencyCode == 'USD' ? '\$$major$frac' : '$major$frac $currencyCode';
  return neg ? '-$body' : body;
}

/// Юздан бирлик → икки хонали ўнли: `205` → `2.05`, `5` → `0.05` (бутун арифметика; манфий — 0 дан бошланади).
String opsFormatHundredths(int v) {
  final n = v < 0 ? 0 : v;
  return '${_group(n ~/ 100)}.${(n % 100).toString().padLeft(2, '0')}';
}

/// Basis point → `77.1 %` кўриниши учун `77.1` (бутун арифметика).
String opsFormatBp(int bp) {
  final whole = bp ~/ 100;
  final tenth = (bp % 100) ~/ 10;
  return tenth == 0 ? '$whole' : '$whole.$tenth';
}

/// Кўрсаткич қиймати: байт ёки сон; `null` → `null` (чақирувчи UNKNOWN кўрсатади).
String? opsFormatMetricValue(String key, int? v) {
  if (v == null) return null;
  return key == 'logBytes' ? opsFormatBytes(v) : opsFormatCount(v);
}
