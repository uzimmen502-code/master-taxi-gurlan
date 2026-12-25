// Профилдаги «Харажатлар ҳисоботи» қатори: ФАҚАТ эга рақами (эга 2026-12-25 — роль ҳисобга олинмайди,
// superadmin/admin ҳам кўрмайди; аввал 2026-12-06 superadmin ҳам кўрарди). Профил шу
// `opsCostReportProfileRows` ни ишлатади; ҳақиқий рухсат — серверда (`requireOpsAdmin`).
import 'package:ava_gurlan/features/ops_report/ops_cost_report_entry.dart';
import 'package:ava_gurlan/features/profile/widgets/cabinet_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart';

Future<void> _pumpSection(WidgetTester tester, {required String phone}) async {
  await tester.pumpWidget(evL10nApp(
    locale: evUzCyrl,
    home: Scaffold(
      body: Builder(
        builder: (context) => CabinetSection(
          title: 'test',
          children: [
            CabinetRow(icon: Icons.person, title: 'other', onTap: () {}),
            ...opsCostReportProfileRows(context, phone: phone),
          ],
        ),
      ),
    ),
  ));
  await tester.pump();
}

void main() {
  const rowKey = ValueKey('profile-ops-cost-report');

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

  testWidgets('бошқа рақамда қатор ЙЎҚ (бўлимда ортиқча чизиқ ҳам йўқ) — роли superadmin бўлса ҳам', (tester) async {
    await _pumpSection(tester, phone: '998901112233');
    expect(find.byKey(rowKey), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets('эга рақами — қатор бор, матн уч тил файлидан', (tester) async {
    await _pumpSection(tester, phone: '998912778777');
    expect(find.byKey(rowKey), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_title')), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_profile_sub')), findsOneWidget);
  });

  testWidgets('эга рақами 9 хонали форматда — қатор бор', (tester) async {
    await _pumpSection(tester, phone: '912778777');
    expect(find.byKey(rowKey), findsOneWidget);
  });
}
