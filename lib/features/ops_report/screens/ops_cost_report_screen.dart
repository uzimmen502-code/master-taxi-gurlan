import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../ops_cost_report_api.dart';
import '../ops_report_seen_store.dart';
import '../widgets/ops_cost_report_view.dart';

/// «Харажатлар ҳисоботи» экрани — Профил (superadmin / эга рақами) ва админ панел бўлими.
/// Ичи — умумий [OpsCostReportView]; рухсатни сервер текширади.
class OpsCostReportScreen extends StatefulWidget {
  const OpsCostReportScreen({super.key, this.api, this.seen});

  final OpsCostReportApi? api;

  /// Профил қаторидаги «янги ҳисобот» белгиси учун (юкланганда охирги сана «кўрилди»); сукут — қурилма хотираси.
  final OpsReportSeenStore? seen;

  @override
  State<OpsCostReportScreen> createState() => _OpsCostReportScreenState();
}

class _OpsCostReportScreenState extends State<OpsCostReportScreen> {
  final _viewKey = GlobalKey<OpsCostReportViewState>();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.ava.bg,
      appBar: AppBar(
        title: Text(context.tr('opsr_title')),
        actions: [
          IconButton(
            tooltip: context.tr('opsr_refresh'),
            icon: const Icon(Icons.refresh),
            onPressed: () => _viewKey.currentState?.reload(),
          ),
        ],
      ),
      body: OpsCostReportView(key: _viewKey, api: widget.api, seen: widget.seen),
    );
  }
}
