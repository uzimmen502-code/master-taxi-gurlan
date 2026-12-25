import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/utils/formatters.dart';
import '../profile/widgets/cabinet_ui.dart';
import 'ops_report_seen_store.dart';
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

/// Сервер ёзадиган детерминистик admin_news ҳужжати (`NEWS_DOC_ID`): Профил қаторидаги «янги ҳисобот» белгиси
/// учун манба (`reportDate`). 1 ўқиш, фақат эга рақамида. Rules (firestore.rules — манба rel/*-srv, 2026-12-25):
/// `allow read: if isAdmin() || (isAuth() && targetUserId == '') || adminNewsIsMine(targetUserId)` — ҳужжат
/// `targetUserId` = эга рақами, шунинг учун эга (ва admin/superadmin) ўқийди; ҳужжат ҳали йўқ бўлса get →
/// permission-denied (resource null) — catch, белги йўқ. Бу коллекция ҲАММАГА ОЧИҚ ЭМАС (эски rules нусхасида
/// `read: true` ёзилгани адаштирмасин).
const String kOpsReportNewsDocId = 'ops_cost_report_daily';

bool opsCostReportPushOpens({String type = '', String screen = '', String source = ''}) =>
    type.trim() == kOpsReportNewsSource ||
    screen.trim() == kOpsReportNewsSource ||
    source.trim() == kOpsReportNewsSource;

/// «Харажатлар ҳисоботи» (Профил қатори ва админ панел бўлими) кўринадими: эга рақами (роли қандай бўлса ҳам)
/// ЁКИ роли admin/superadmin. Эга 2026-12-25: эрталаб «қатъий шу рақамга» деган эди, кечқурун «ҳисоботни
/// админларга ҳам очишга рухсат бераман» + саволга «ҳа» — admin ва superadmin Профилда ҳам, панелда ҳам кўради;
/// 09:00 push — фақат эга рақамига. Сервер `requireOpsAdmin` ҳам шундай (рақам ёки users.role); бу ер фақат
/// кўриниш — ҳақиқий рухсат серверда.
bool opsCostReportVisibleFor({required String role, required String phone}) {
  final r = role.trim().toLowerCase();
  if (r == 'admin' || r == 'superadmin') return true;
  return kOpsReportOwnerPhones.contains(canonicalPhoneId(phone));
}

/// Охирги ҳисобот санаси — `admin_news/ops_cost_report_daily.reportDate`. Йўқ/хато → null (белги йўқ).
Future<String?> opsReportLatestDateFromNews({FirebaseFirestore? db}) async {
  try {
    final s = await (db ?? FirebaseFirestore.instance).collection('admin_news').doc(kOpsReportNewsDocId).get();
    final v = s.data()?['reportDate'];
    return v is String && v.isNotEmpty ? v : null;
  } catch (e) {
    debugPrint('[OpsReport] latest date: $e');
    return null;
  }
}

/// Профил бўлимига қўшиладиган қаторлар (кўринмаса — бўш рўйхат, бўлимда ортиқча чизиқ қолмайди).
List<Widget> opsCostReportProfileRows(
  BuildContext context, {
  required String role,
  required String phone,
  Future<String?> Function()? latestDate,
  OpsReportSeenStore? seen,
}) {
  if (!opsCostReportVisibleFor(role: role, phone: phone)) return const [];
  return [OpsCostReportProfileRow(latestDate: latestDate, seen: seen)];
}

/// Профил қатори + «янги ҳисобот» белгиси (эга 2026-12-25 «Профил ичига жойлаштир»): қатор очилганда ҳисобот
/// санаси «кўрилди» бўлади (push/«Хабарлар» орқали очилса — экран юкланганда, `OpsCostReportView`).
class OpsCostReportProfileRow extends StatefulWidget {
  const OpsCostReportProfileRow({super.key, this.latestDate, this.seen});

  /// Тестда алмаштирилади; сукут — admin_news ҳужжати (1 ўқиш).
  final Future<String?> Function()? latestDate;
  final OpsReportSeenStore? seen;

  @override
  State<OpsCostReportProfileRow> createState() => _OpsCostReportProfileRowState();
}

class _OpsCostReportProfileRowState extends State<OpsCostReportProfileRow> {
  late final OpsReportSeenStore _seen = widget.seen ?? OpsReportSeenStore();
  String? _latest;
  bool _badge = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final r = await Future.wait<String?>([(widget.latestDate ?? opsReportLatestDateFromNews)(), _seen.seenDate()]);
    if (!mounted) return;
    setState(() {
      _latest = r[0];
      _badge = opsReportBadgeVisible(latestDate: r[0], seenDate: r[1]);
    });
  }

  @override
  Widget build(BuildContext context) {
    return CabinetRow(
      key: const ValueKey('profile-ops-cost-report'),
      icon: Icons.query_stats_rounded,
      title: context.tr('opsr_title'),
      subtitle: context.tr('opsr_profile_sub'),
      badge: _badge,
      onTap: () {
        final latest = _latest;
        if (latest != null) {
          unawaited(_seen.markSeen(latest));
          setState(() => _badge = false);
        }
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => OpsCostReportScreen(seen: _seen)),
        );
      },
    );
  }
}
