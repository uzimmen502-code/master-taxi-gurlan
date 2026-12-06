import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/utils/formatters.dart';
import '../profile/widgets/cabinet_ui.dart';
import 'screens/ops_cost_report_screen.dart';

/// Эга рақами — сервердаги `OPS_REPORT_OWNER_PHONES` (functions/ops_cost_report.js) нусхаси, ФАҚАТ
/// Профилда қатор кўринсинми-йўқми учун (раҳбар 2026-12-06: «бу рақам меники, Фойдаланувчи ҳолатида
/// ҳам кўришим мумкин бўлсин»). Ҳақиқий рухсатни сервер текширади (токен телефони); бу рўйхат
/// ўзгарса — серверда ҳам. Ҳар Профил очилишида callable чақирмаслик учун (харажат) клиентда.
/// `SettingsRepository.defaultDispatcherPhone` бошқа маъно — ишлатилмайди.
const Set<String> kOpsReportOwnerPhones = {'998912778777'};

/// Профилда «Харажатлар ҳисоботи» қатори: superadmin ёки эга рақами (ҳар қандай роль).
/// admin — админ панелда кўради (Профилда эмас, эга қарори).
bool opsCostReportVisibleFor({required String role, required String phone}) {
  if (role.trim().toLowerCase() == 'superadmin') return true;
  return kOpsReportOwnerPhones.contains(canonicalPhoneId(phone));
}

/// Профил бўлимига қўшиладиган қаторлар (кўринмаса — бўш рўйхат, бўлимда ортиқча чизиқ қолмайди).
List<Widget> opsCostReportProfileRows(
  BuildContext context, {
  required String role,
  required String phone,
}) {
  if (!opsCostReportVisibleFor(role: role, phone: phone)) return const [];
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
