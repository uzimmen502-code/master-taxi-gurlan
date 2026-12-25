// Профилдаги «Харажатлар ҳисоботи» қатори: ФАҚАТ эга рақами (эга 2026-12-25 — роль ҳисобга олинмайди,
// superadmin/admin ҳам кўрмайди; аввал 2026-12-06 superadmin ҳам кўрарди). Профил шу
// `opsCostReportProfileRows` ни ишлатади; ҳақиқий рухсат — серверда (`requireOpsAdmin`).
// «Янги ҳисобот» белгиси (эга 2026-12-25 «Профил ичига жойлаштир»): admin_news/ops_cost_report_daily.reportDate
// ≠ қурилмада кўрилган сана → нуқта; қатор очилганда сана «кўрилди».
import 'package:ava_gurlan/features/ops_report/ops_cost_report_entry.dart';
import 'package:ava_gurlan/features/ops_report/ops_report_seen_store.dart';
import 'package:ava_gurlan/features/ops_report/screens/ops_cost_report_screen.dart';
import 'package:ava_gurlan/features/profile/widgets/cabinet_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart';

Future<void> _pumpSection(
  WidgetTester tester, {
  required String phone,
  Future<String?> Function()? latest,
  OpsReportSeenStore? seen,
}) async {
  // Ҳар чақирувда дарахт янгидан (акс ҳолда State қайта ишлатилади ва initState даги текширув такрорланмайди).
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(evL10nApp(
    locale: evUzCyrl,
    home: Scaffold(
      body: Builder(
        builder: (context) => CabinetSection(
          title: 'test',
          children: [
            CabinetRow(icon: Icons.person, title: 'other', onTap: () {}),
            ...opsCostReportProfileRows(context, phone: phone, latestDate: latest ?? () async => null, seen: seen),
          ],
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

void main() {
  const rowKey = ValueKey('profile-ops-cost-report');
  const dotKey = ValueKey('cabinet-row-badge');

  test('кўриниш қоидаси: фақат эга рақами — ҳа; бошқа рақам ёки рақамсиз — йўқ (роль йўқ)', () {
    expect(opsCostReportVisibleFor(phone: '998901112233'), isFalse);
    expect(opsCostReportVisibleFor(phone: ''), isFalse);
    // Эга рақами — ҳар қандай форматда.
    expect(opsCostReportVisibleFor(phone: '998912778777'), isTrue);
    expect(opsCostReportVisibleFor(phone: '+998 (91) 277-87-77'), isTrue);
    expect(opsCostReportVisibleFor(phone: '912778777'), isTrue);
  });

  test('роль параметри йўқ — superadmin/admin учун алоҳида йўл қолмаган (эга 2026-12-25)', () {
    // Функция фақат `phone` қабул қилади: роль орқали очилиш имкони компиляция даражасида йўқ.
    final rule = opsCostReportVisibleFor;
    expect(rule(phone: '998901112233'), isFalse);
  });

  test('белги қоидаси: охирги сана бор ва кўрилган санадан фарқли → белги; йўқ/тенг → йўқ', () {
    expect(opsReportBadgeVisible(latestDate: '2026-12-05', seenDate: null), isTrue);
    expect(opsReportBadgeVisible(latestDate: '2026-12-05', seenDate: '2026-12-04'), isTrue);
    expect(opsReportBadgeVisible(latestDate: '2026-12-05', seenDate: '2026-12-05'), isFalse);
    expect(opsReportBadgeVisible(latestDate: null, seenDate: null), isFalse, reason: 'ҳужжат йўқ/хато — белги йўқ');
    expect(opsReportBadgeVisible(latestDate: '', seenDate: null), isFalse);
    expect(kOpsReportNewsDocId, 'ops_cost_report_daily', reason: 'сервер NEWS_DOC_ID билан бир хил');
  });

  test('OpsReportSeenStore.memory: markSeen → seenDate; бўш сана ёзилмайди', () async {
    final s = OpsReportSeenStore.memory();
    expect(await s.seenDate(), isNull);
    await s.markSeen('');
    expect(await s.seenDate(), isNull);
    await s.markSeen('2026-12-05');
    expect(await s.seenDate(), '2026-12-05');
  });

  testWidgets('бошқа рақамда қатор ЙЎҚ (бўлимда ортиқча чизиқ ҳам йўқ) — роли superadmin бўлса ҳам', (tester) async {
    await _pumpSection(tester, phone: '998901112233');
    expect(find.byKey(rowKey), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets('эга рақами — қатор бор, матн уч тил файлидан; ҳисобот ҳужжати йўқ → белги йўқ', (tester) async {
    await _pumpSection(tester, phone: '998912778777');
    expect(find.byKey(rowKey), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_title')), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_profile_sub')), findsOneWidget);
    expect(find.byKey(dotKey), findsNothing);
  });

  testWidgets('эга рақами 9 хонали форматда — қатор бор', (tester) async {
    await _pumpSection(tester, phone: '912778777');
    expect(find.byKey(rowKey), findsOneWidget);
  });

  testWidgets('янги ҳисобот (кўрилмаган) → нуқта; кўрилган сана тенг → нуқта йўқ', (tester) async {
    final seen = OpsReportSeenStore.memory();
    await _pumpSection(tester, phone: '998912778777', latest: () async => '2026-12-05', seen: seen);
    expect(find.byKey(dotKey), findsOneWidget);

    await seen.markSeen('2026-12-05');
    await _pumpSection(tester, phone: '998912778777', latest: () async => '2026-12-05', seen: seen);
    expect(find.byKey(dotKey), findsNothing);

    // Эртаси куни янги ҳисобот — яна нуқта.
    await _pumpSection(tester, phone: '998912778777', latest: () async => '2026-12-06', seen: seen);
    expect(find.byKey(dotKey), findsOneWidget);
  });

  testWidgets('қатор босилди → сана «кўрилди», нуқта ўчади, ҳисобот экрани очилади', (tester) async {
    final seen = OpsReportSeenStore.memory();
    await _pumpSection(tester, phone: '998912778777', latest: () async => '2026-12-05', seen: seen);
    expect(find.byKey(dotKey), findsOneWidget);
    await tester.tap(find.byKey(rowKey));
    await tester.pump();
    expect(await seen.seenDate(), '2026-12-05');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(OpsCostReportScreen), findsOneWidget);
    expect(find.byKey(dotKey), findsNothing);
  });

  testWidgets('манба хатоси (null) → нуқта йўқ, қатор ишлайверади', (tester) async {
    await _pumpSection(tester, phone: '998912778777', latest: () async => throw StateError('offline'));
    expect(find.byKey(rowKey), findsOneWidget);
    expect(find.byKey(dotKey), findsNothing);
  });
}
