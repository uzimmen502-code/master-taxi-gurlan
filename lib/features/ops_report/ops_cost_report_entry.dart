import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/utils/formatters.dart';
import '../profile/widgets/cabinet_ui.dart';
import 'screens/ops_cost_report_screen.dart';

/// Эга рақами — сервердаги `OPS_REPORT_OWNER_PHONES` (functions/ops_cost_report.js) нусхаси, ФАҚАТ
/// Профилда қатор / админ панелда бўлим кўринсинми-йўқми учун (раҳбар 2026-12-06: «бу рақам меники,
/// Фойдаланувчи ҳолатида ҳам кўришим мумкин бўлсин»). Ҳақиқий рухсатни сервер текширади (токен
/// телефони); бу рўйхат ўзгарса — серверда ҳам. Ҳар Профил очилишида callable чақирмаслик учун
/// (харажат) клиентда. `SettingsRepository.defaultDispatcherPhone` бошқа маъно — ишлатилмайди.
const Set<String> kOpsReportOwnerPhones = {'998912778777'};

/// Сервер push'и ва «Хабарлар» банди (functions/ops_cost_report.js `NEWS_SOURCE`): `type`/`screen` (push) ёки
/// `source` (admin_news) = `ops_cost_report` → «Харажатлар ҳисоботи» экрани (эга 2026-12-25: 09:00 ҳисобот push
/// билан келсин). Push маълумотига ишонилмайди — экран рухсатни серверда текширади (`getOpsCostReport`).
const String kOpsReportNewsSource = 'ops_cost_report';

bool opsCostReportPushOpens({String type = '', String screen = '', String source = ''}) =>
    type.trim() == kOpsReportNewsSource ||
    screen.trim() == kOpsReportNewsSource ||
    source.trim() == kOpsReportNewsSource;

/// «Харажатлар ҳисоботи» (Профил қатори ва админ панел бўлими) кўринадими: ФАҚАТ эга рақами.
/// Эга 2026-12-25: «суперадмин демасдан қатъий равишда шу рақамга бириктир» — роль ҳисобга олинмайди,
/// superadmin/admin ҳам кўрмайди (аввал, 2026-12-06: superadmin Профилда, admin панелда кўрарди).
/// Сервер `requireOpsAdmin` ҳам фақат рақамни текширади.
bool opsCostReportVisibleFor({required String phone}) =>
    kOpsReportOwnerPhones.contains(canonicalPhoneId(phone));

/// Профил бўлимига қўшиладиган қаторлар (кўринмаса — бўш рўйхат, бўлимда ортиқча чизиқ қолмайди).
List<Widget> opsCostReportProfileRows(
  BuildContext context, {
  required String phone,
}) {
  if (!opsCostReportVisibleFor(phone: phone)) return const [];
  return [
    CabinetRow(
      key: const ValueKey('profile-ops-cost-report'),
      icon: Icons.query_stats_rounded,
      title: context.tr('opsr_title'),
      subtitle: context.tr('opsr_profile_sub'),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const OpsCostReportScreen()),
      ),
    ),
  ];
}
