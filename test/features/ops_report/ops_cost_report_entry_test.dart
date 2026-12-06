// Профилдаги «Харажатлар ҳисоботи» қатори (эга 2026-12-06): фақат superadmin ёки эга рақами
// (роли user бўлса ҳам). Профил шу `opsCostReportProfileRows` ни ишлатади; рухсат — серверда.
import 'package:ava_gurlan/features/ops_report/ops_cost_report_entry.dart';
import 'package:ava_gurlan/features/profile/widgets/cabinet_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ev_charging/ev_test_support.dart';

Future<void> _pumpSection(WidgetTester tester, {required String role, required String phone}) async {
  await tester.pumpWidget(evL10nApp(
    locale: evUzCyrl,
    home: Scaffold(
      body: Builder(
        builder: (context) => CabinetSection(
          title: 'test',
          children: [
            CabinetRow(icon: Icons.person, title: 'other', onTap: () {}),
            ...opsCostReportProfileRows(context, role: role, phone: phone),
          ],
        ),
      ),
    ),
  ));
  await tester.pump();
}

void main() {
  const rowKey = ValueKey('profile-ops-cost-report');

  test('кўриниш қоидаси: superadmin ва эга рақами — ҳа; admin/dispatcher/user — йўқ', () {
    expect(opsCostReportVisibleFor(role: 'superadmin', phone: '998901112233'), isTrue);
    expect(opsCostReportVisibleFor(role: ' SuperAdmin ', phone: ''), isTrue);
    expect(opsCostReportVisibleFor(role: 'admin', phone: '998901112233'), isFalse);
    expect(opsCostReportVisibleFor(role: 'dispatcher', phone: '998901112233'), isFalse);
    expect(opsCostReportVisibleFor(role: 'user', phone: '998901112233'), isFalse);
    expect(opsCostReportVisibleFor(role: 'user', phone: ''), isFalse);
    // Эга рақами — ҳар қандай форматда ва ҳар қандай ролда.
    expect(opsCostReportVisibleFor(role: 'user', phone: '998912778777'), isTrue);
    expect(opsCostReportVisibleFor(role: 'user', phone: '+998 (91) 277-87-77'), isTrue);
    expect(opsCostReportVisibleFor(role: 'courier', phone: '912778777'), isTrue);
  });

  testWidgets('оддий фойдаланувчида қатор ЙЎҚ (бўлимда ортиқча чизиқ ҳам йўқ)', (tester) async {
    await _pumpSection(tester, role: 'user', phone: '998901112233');
    expect(find.byKey(rowKey), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets('admin ва dispatcher Профилида ҳам йўқ (админ панелда кўради)', (tester) async {
    await _pumpSection(tester, role: 'admin', phone: '998901112233');
    expect(find.byKey(rowKey), findsNothing);
    await _pumpSection(tester, role: 'dispatcher', phone: '998901112233');
    expect(find.byKey(rowKey), findsNothing);
  });

  testWidgets('superadmin — қатор бор, матн уч тил файлидан', (tester) async {
    await _pumpSection(tester, role: 'superadmin', phone: '998901112233');
    expect(find.byKey(rowKey), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_title')), findsOneWidget);
    expect(find.text(evTr(evUzCyrl, 'opsr_profile_sub')), findsOneWidget);
  });

  testWidgets('эга рақами, роли user — қатор бор', (tester) async {
    await _pumpSection(tester, role: 'user', phone: '998912778777');
    expect(find.byKey(rowKey), findsOneWidget);
  });
}
