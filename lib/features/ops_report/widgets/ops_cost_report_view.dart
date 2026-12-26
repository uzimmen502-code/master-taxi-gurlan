import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../ops_cost_report_api.dart';
import '../ops_cost_report_models.dart';
import '../ops_report_seen_store.dart';

/// «Харажатлар ҳисоботи» — админ панел ва superadmin/эга Профили учун УМУМИЙ кўриниш (минимал панел, Guard §13).
/// Ҳамма ҳисоб серверда; бу ер фақат кўрсатади. Маълумот йўқ — «Номаълум (UNKNOWN)», ҳеч қачон 0.
class OpsCostReportView extends StatefulWidget {
  const OpsCostReportView({super.key, this.api, this.seen});

  /// Тестда алмаштирилади; сукут — `getOpsCostReport` callable.
  final OpsCostReportApi? api;

  /// Юкланганда охирги ҳисобот санаси «кўрилди» (Профил қаторидаги белги ўчади; эга 2026-12-25).
  final OpsReportSeenStore? seen;

  @override
  State<OpsCostReportView> createState() => OpsCostReportViewState();
}

class OpsCostReportViewState extends State<OpsCostReportView> {
  late final OpsCostReportApi _api = widget.api ?? FirebaseOpsCostReportApi();
  late final OpsReportSeenStore _seen = widget.seen ?? OpsReportSeenStore();
  late Future<OpsCostReportBundle> _future = _load();

  Future<OpsCostReportBundle> _load() async {
    final b = await _api.load();
    // Белги учун: кўрсатилган охирги сана «кўрилди» (кутилмайди — кўрсатишни тутиб турмасин).
    if (b.reports.isNotEmpty) unawaited(_seen.markSeen(b.reports.first.date));
    return b;
  }

  void reload() {
    final next = _load();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<OpsCostReportBundle>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return _ErrorState(error: snap.error, onRetry: reload);
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        return RefreshIndicator(
          onRefresh: () async {
            reload();
            try {
              await _future;
            } catch (_) {}
          },
          child: _ReportBody(bundle: snap.data!),
        );
      },
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.onRetry});
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final forbidden = error is OpsCostReportException &&
        (error as OpsCostReportException).kind == OpsCostReportErrorKind.forbidden;
    if (error is! OpsCostReportException) debugPrint('[OpsCostReport] OPS_REPORT_LOAD_FAILED: $error');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(forbidden ? Icons.lock_outline : Icons.cloud_off_outlined, size: 40, color: context.ava.ink2),
          const SizedBox(height: 12),
          Text(
            context.tr(forbidden ? 'opsr_forbidden' : 'opsr_load_failed'),
            textAlign: TextAlign.center,
          ),
          if (!forbidden) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: Text(context.tr('opsr_retry'))),
          ],
        ]),
      ),
    );
  }
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({required this.bundle});
  final OpsCostReportBundle bundle;

  @override
  Widget build(BuildContext context) {
    final latest = bundle.reports.isEmpty ? null : bundle.reports.first;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      children: [
        if (bundle.reportStale)
          _Banner(
            key: const ValueKey('opsr-stale'),
            text: context.tr('opsr_stale').replaceAll('{date}', bundle.expectedLatestDate),
            status: OpsStatus.high,
          ),
        if (latest != null && latest.ownerActionRequired)
          _Banner(
            key: const ValueKey('opsr-owner-action'),
            text: context.tr('opsr_owner_action'),
            status: latest.overallStatus == OpsStatus.anomaly ? OpsStatus.anomaly : OpsStatus.high,
          ),
        _BudgetCard(items: bundle.budgets, periodMonth: bundle.budgetPeriodMonth, norm: latest?.monthlyNorm),
        if (latest == null)
          _Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Text(context.tr('opsr_empty'), key: const ValueKey('opsr-empty')),
            ),
          )
        else ...[
          _LatestDayCard(report: latest),
          _PulseCard(report: latest),
          if (latest.robot != null) _RobotCard(robot: latest.robot!),
          _HistoryCard(reports: bundle.reports),
        ],
      ],
    );
  }
}

// ── Умумий бўлаклар ──

class _Card extends StatelessWidget {
  const _Card({required this.child, this.title, this.trailing});
  final Widget child;
  final String? title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Expanded(
                child: Text(title!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
              if (trailing != null) trailing!,
            ]),
          ),
        child,
      ]),
    );
  }
}

({Color fg, Color bg}) _colors(BuildContext context, OpsStatus s) {
  final c = context.ava;
  return switch (s) {
    OpsStatus.ok => (fg: c.ok, bg: c.okSoft),
    OpsStatus.high => (fg: c.warn, bg: c.warnSoft),
    OpsStatus.anomaly => (fg: c.danger, bg: c.dangerSoft),
    OpsStatus.unknown => (fg: c.ink2, bg: c.surface2),
  };
}

/// Ҳолат белгиси (рангли): Меъёрда · Юқори · Аномалия · Номаълум.
class OpsStatusChip extends StatelessWidget {
  const OpsStatusChip(this.status, {super.key});
  final OpsStatus status;

  @override
  Widget build(BuildContext context) {
    final col = _colors(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: col.bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        context.tr('opsr_status_${status.wire}'),
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: col.fg),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({super.key, required this.text, required this.status});
  final String text;
  final OpsStatus status;

  @override
  Widget build(BuildContext context) {
    final col = _colors(context, status);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: col.bg, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(Icons.warning_amber_rounded, color: col.fg),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: col.fg, fontWeight: FontWeight.w600))),
      ]),
    );
  }
}

String _reasonText(BuildContext context, String? reason) {
  if (reason == null || reason.isEmpty) return '';
  final key = 'opsr_reason_$reason';
  final t = context.tr(key);
  return t == key ? reason : t;
}

// ── Бюджет ──

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.items, required this.periodMonth, required this.norm});
  final List<OpsBudgetItem> items;
  final String? periodMonth;
  final OpsMonthlyNorm? norm;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final title = periodMonth == null
        ? context.tr('opsr_budget_title')
        : '${context.tr('opsr_budget_title')} · $periodMonth';
    return _Card(
      title: title,
      trailing: items.isEmpty ? const OpsStatusChip(OpsStatus.unknown) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (items.isEmpty)
          Text(context.tr('opsr_budget_none'), key: const ValueKey('opsr-budget-none'), style: TextStyle(color: c.ink2)),
        for (final b in items) _budgetRow(context, b),
        if (norm != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context
                  .tr('opsr_norm_month')
                  .replaceAll('{min}', opsFormatMoney(norm!.minMinor, norm!.currencyCode, 2))
                  .replaceAll('{max}', opsFormatMoney(norm!.maxMinor, norm!.currencyCode, 2)),
              style: TextStyle(fontSize: 12, color: c.ink2),
            ),
          ),
      ]),
    );
  }

  Widget _budgetRow(BuildContext context, OpsBudgetItem b) {
    final c = context.ava;
    final cost = b.costMinor == null ? null : opsFormatMoney(b.costMinor!, b.currencyCode, b.currencyExponent);
    final budget = b.budgetMinor == null ? null : opsFormatMoney(b.budgetMinor!, b.currencyCode, b.currencyExponent);
    final pct = b.usedBp == null ? '—' : opsFormatBp(b.usedBp!);
    return Padding(
      key: ValueKey('opsr-budget-${b.budgetId}'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(
              cost == null || budget == null
                  ? context.tr('opsr_status_UNKNOWN')
                  : context
                      .tr('opsr_budget_line')
                      .replaceAll('{cost}', cost)
                      .replaceAll('{budget}', budget)
                      .replaceAll('{pct}', pct),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          OpsStatusChip(b.status),
        ]),
        if (b.displayName.isNotEmpty) Text(b.displayName, style: TextStyle(fontSize: 12, color: c.ink2)),
        if (b.alertThresholdBp != null)
          Text(context.tr('opsr_alert_exceeded').replaceAll('{pct}', opsFormatBp(b.alertThresholdBp!)),
              style: TextStyle(fontSize: 12, color: c.ink2)),
        if (b.forecastThresholdBp != null)
          Text(context.tr('opsr_forecast_exceeded').replaceAll('{pct}', opsFormatBp(b.forecastThresholdBp!)),
              style: TextStyle(fontSize: 12, color: c.warn)),
      ]),
    );
  }
}

// ── Кеча ──

class _LatestDayCard extends StatelessWidget {
  const _LatestDayCard({required this.report});
  final OpsDailyReport report;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return _Card(
      title: context.tr('opsr_latest_day').replaceAll('{date}', report.date),
      trailing: OpsStatusChip(report.overallStatus),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final m in report.metrics) _MetricRow(metric: m),
        if (!report.monitoringOk)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(context.tr('opsr_monitoring_error'),
                key: const ValueKey('opsr-monitoring-error'), style: TextStyle(color: c.warn, fontSize: 12)),
          ),
        const Divider(height: 20),
        Text(context.tr('opsr_anomalies'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        if (report.anomalies.isEmpty)
          Text(context.tr('opsr_no_anomalies'), style: TextStyle(color: c.ink2))
        else
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in report.anomalies)
              Chip(
                label: Text(context.tr(a == 'budget' ? 'opsr_budget_title' : 'opsr_m_$a')),
                backgroundColor: c.dangerSoft,
                labelStyle: TextStyle(color: c.danger, fontWeight: FontWeight.w600),
                visualDensity: VisualDensity.compact,
              ),
          ]),
        const Divider(height: 20),
        Row(children: [
          Expanded(child: Text(context.tr('opsr_top_functions'), style: const TextStyle(fontWeight: FontWeight.w700))),
          if (report.topFunctionsStatus == OpsStatus.unknown) const OpsStatusChip(OpsStatus.unknown),
        ]),
        const SizedBox(height: 4),
        for (final f in report.topFunctions)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(child: Text(f.name, overflow: TextOverflow.ellipsis)),
              Text(context.tr('opsr_executions').replaceAll('{n}', opsFormatCount(f.executions)),
                  style: TextStyle(color: c.ink2)),
            ]),
          ),
        const SizedBox(height: 8),
        Text(context.tr('opsr_not_covered'), style: TextStyle(fontSize: 11, color: c.ink2)),
      ]),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.metric});
  final OpsMetric metric;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final value = opsFormatMetricValue(metric.key, metric.value);
    final norm = opsFormatMetricValue(metric.key, metric.norm);
    final reason = _reasonText(context, metric.reason);
    final sub = <String>[
      if (norm != null) context.tr('opsr_norm').replaceAll('{norm}', norm),
      if (metric.ratioPct != null) context.tr('opsr_ratio').replaceAll('{pct}', '${metric.ratioPct}'),
      if (value == null && reason.isNotEmpty) reason,
    ].join(' · ');
    return Padding(
      key: ValueKey('opsr-metric-${metric.key}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('opsr_m_${metric.key}'), style: const TextStyle(fontWeight: FontWeight.w600)),
            if (sub.isNotEmpty) Text(sub, style: TextStyle(fontSize: 12, color: c.ink2)),
          ]),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(value ?? context.tr('opsr_value_unknown'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          OpsStatusChip(metric.status),
        ]),
      ]),
    );
  }
}

// ── Илова пульси (эга 2026-12-25) ──

class _PulseCard extends StatelessWidget {
  const _PulseCard({required this.report});
  final OpsDailyReport report;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return _Card(
      title: context.tr('opsr_pulse_title'),
      child: Column(key: const ValueKey('opsr-pulse'), children: [
        for (final p in report.pulse)
          Padding(
            key: ValueKey('opsr-pulse-${p.key}'),
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('opsr_pulse_${p.key}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (p.value == null && _reasonText(context, p.reason).isNotEmpty)
                    Text(_reasonText(context, p.reason), style: TextStyle(fontSize: 12, color: c.ink2)),
                ]),
              ),
              const SizedBox(width: 8),
              Text(
                p.value == null ? context.tr('opsr_value_unknown') : '${p.value}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ]),
          ),
      ]),
    );
  }
}

// ── Робот: сервер чақирувлари (эга 2026-12-26 — харажат назорати) ──

class _RobotCard extends StatelessWidget {
  const _RobotCard({required this.robot});
  final OpsRobotBlock robot;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final unknown = context.tr('opsr_value_unknown');
    final reason = _reasonText(context, robot.reason);
    final sub = <String>[
      if (robot.norm != null)
        context
            .tr('opsr_robot_avg')
            .replaceAll('{n}', '${robot.normDays}')
            .replaceAll('{norm}', opsFormatCount(robot.norm!))
      else
        context.tr('opsr_robot_avg_pending').replaceAll('{n}', '${robot.normDays}'),
      if (robot.ratioPct != null) context.tr('opsr_ratio').replaceAll('{pct}', '${robot.ratioPct}'),
      if (robot.total == null && reason.isNotEmpty) reason,
    ].join(' · ');
    Widget line(String key, String label, String value) => Padding(
          key: ValueKey('opsr-robot-$key'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 8),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        );
    return _Card(
      title: context.tr('opsr_robot_title'),
      trailing: OpsStatusChip(robot.status),
      child: Column(key: const ValueKey('opsr-robot'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          key: const ValueKey('opsr-robot-total'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('opsr_robot_total'), style: const TextStyle(fontWeight: FontWeight.w600)),
                if (sub.isNotEmpty) Text(sub, style: TextStyle(fontSize: 12, color: c.ink2)),
              ]),
            ),
            const SizedBox(width: 8),
            Text(robot.total == null ? unknown : opsFormatCount(robot.total!),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
        line('share', context.tr('opsr_robot_share'),
            robot.shareBp == null ? unknown : '${opsFormatHundredths(robot.shareBp!)}%'),
        line('per-user', context.tr('opsr_robot_per_user'),
            robot.perActiveUserX100 == null ? unknown : opsFormatHundredths(robot.perActiveUserX100!)),
        if (robot.items.isNotEmpty) const Divider(height: 16),
        for (final f in robot.items)
          Padding(
            key: ValueKey('opsr-robot-fn-${f.name}'),
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(child: Text(f.name, overflow: TextOverflow.ellipsis)),
              Text(context.tr('opsr_executions').replaceAll('{n}', opsFormatCount(f.executions)),
                  style: TextStyle(color: c.ink2)),
            ]),
          ),
        const SizedBox(height: 8),
        Text(context.tr('opsr_robot_note'), style: TextStyle(fontSize: 11, color: c.ink2)),
      ]),
    );
  }
}

// ── 14 кун ──

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.reports});
  final List<OpsDailyReport> reports;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    String short(OpsDailyReport r, String key) =>
        opsFormatMetricValue(key, r.metric(key)?.value) ?? '—';
    return _Card(
      title: context.tr('opsr_history'),
      child: Column(children: [
        for (final r in reports)
          Padding(
            key: ValueKey('opsr-day-${r.date}'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(width: 92, child: Text(r.date, style: const TextStyle(fontWeight: FontWeight.w600))),
              Expanded(
                child: Text(
                  '${context.tr('opsr_short_reads')} ${short(r, 'firestoreReads')} · '
                  '${context.tr('opsr_short_writes')} ${short(r, 'firestoreWrites')} · '
                  '${context.tr('opsr_short_calls')} ${short(r, 'gen1Executions')}',
                  style: TextStyle(fontSize: 12, color: c.ink2),
                ),
              ),
              OpsStatusChip(r.overallStatus),
            ]),
          ),
      ]),
    );
  }
}
