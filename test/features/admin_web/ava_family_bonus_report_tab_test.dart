// «AVA бонус» → «Ҳисоботлар» варағи (эга 2026-12-25): энг кўп олганлар, кунлик жадвал, шубҳали ҳолатлар.
// Ҳар бўлим фақат очилганда юкланади; хато/бўш ҳолат; сигнал фильтри; «Яна юклаш»; қатор → «Фойдаланувчи» қидируви.
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/ava_family_bonus_report_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fake extends AdminFamilyBonusService {
  _Fake({this.failTopOnce = false, this.emptyTop = false});

  bool failTopOnce;
  final bool emptyTop;
  int topCalls = 0;
  int dailyCalls = 0;
  final flagCalls = <({int limit, FamilyBonusFlagCursor? cursor, String? signal})>[];

  @override
  Future<List<FamilyBonusTopRow>> reportTop() async {
    topCalls++;
    if (failTopOnce) {
      failTopOnce = false;
      throw StateError('boom');
    }
    if (emptyTop) return const [];
    return [
      FamilyBonusTopRow.fromMap({
        'phone': '998901234567',
        'grantedAmount': 145000,
        'grantedCount': 12,
        'registration': {'grantedAmount': 50000, 'grantedCount': 1},
        'relative': {'grantedAmount': 75000, 'grantedCount': 10},
        'car': {'grantedAmount': 20000, 'grantedCount': 1},
        'lastGrantAtMs': 1766570000000,
      }),
      FamilyBonusTopRow.fromMap({'phone': '998907654321', 'grantedAmount': 50000, 'grantedCount': 1}),
    ];
  }

  @override
  Future<List<FamilyBonusDayRow>> reportDaily() async {
    dailyCalls++;
    return [
      FamilyBonusDayRow.fromMap({
        'day': '20261225',
        'grantedAmount': 70000,
        'grantedCount': 2,
        'registration': {'grantedAmount': 50000, 'grantedCount': 1},
        'relative': {'grantedAmount': 0, 'grantedCount': 0},
        'car': {'grantedAmount': 20000, 'grantedCount': 1},
        'spentAmount': 30000,
        'refundedAmount': 5000,
        'expiredAmount': 1000,
      }),
      FamilyBonusDayRow.fromMap({'day': '20261224'}),
    ];
  }

  @override
  Future<FamilyBonusFlagsPage> reportFlags({int limit = 50, FamilyBonusFlagCursor? cursor, String? signal}) async {
    flagCalls.add((limit: limit, cursor: cursor, signal: signal));
    const signals = ['DEVICE_SHARED', 'FRESH_PAIR'];
    if (signal == 'FRESH_PAIR') {
      return FamilyBonusFlagsPage(signals: signals, flags: [
        FamilyBonusFlag.fromMap({'id': 'p1', 'signal': 'FRESH_PAIR', 'phone': '', 'otherPhone': '998905550011', 'count': 1}),
      ]);
    }
    if (cursor != null) {
      return FamilyBonusFlagsPage(signals: signals, flags: [
        FamilyBonusFlag.fromMap({'id': 'f2', 'signal': 'NEW_SIGNAL_X', 'phone': '998903330022', 'count': 2}),
      ]);
    }
    return FamilyBonusFlagsPage(
      signals: signals,
      nextCursor: (atMs: 1766000000000, id: 'f1'),
      flags: [
        FamilyBonusFlag.fromMap({
          'id': 'f1',
          'signal': 'DEVICE_SHARED',
          'phone': '998901234567',
          'otherPhone': '998907654321',
          'bonusKind': 'relative',
          'count': 3,
          'firstAtMs': 1766000000000,
          'lastAtMs': 1766570000000,
        }),
      ],
    );
  }
}

Future<List<String>> _pump(WidgetTester t, _Fake f, {String lang = 'uz_Cyrl'}) async {
  final opened = <String>[];
  await t.binding.setSurfaceSize(const Size(1400, 3000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: AvaFamilyBonusReportTab(service: f, initialLang: lang, onOpenUser: opened.add)),
  ));
  await t.pumpAndSettle();
  return opened;
}

Future<void> _open(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

String _all(WidgetTester t, String key) => t
    .widgetList<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
    .join(' | ');

void main() {
  testWidgets('очилмагунча ҳеч нарса юкланмайди; изоҳ: функция ишга тушган кундан ва «фақат маълумот»', (t) async {
    final f = _Fake();
    await _pump(t, f);
    expect(f.topCalls, 0);
    expect(f.dailyCalls, 0);
    expect(f.flagCalls, isEmpty);
    final intro = t.widget<Text>(find.byKey(const ValueKey('fbr_intro'))).data!;
    expect(intro, contains('ишга туширилган кундан'));
    final note = t.widget<Text>(find.byKey(const ValueKey('fbr_flags_note'))).data!;
    expect(note, contains('фақат маълумот учун'));
    expect(note, contains('тўхтатмайди'));
  });

  testWidgets('энг кўп олганлар: очилганда юкланади, қатор → қидирувга рақам; янгилаш қайта юклайди', (t) async {
    final f = _Fake();
    final opened = await _pump(t, f);
    await _open(t, 'fbr_top');
    expect(f.topCalls, 1);
    expect(f.dailyCalls, 0);
    final row = _all(t, 'fbr_top_row_998901234567');
    expect(row, contains('998901234567'));
    expect(row, contains('145 000 сўм'));
    expect(row, contains('12 та'));
    expect(row, contains('Қариндошлар: 75 000 сўм (10)'));
    expect(row, contains('Машина: 20 000 сўм (1)'));
    expect(row, contains('24.12.2025 14:53'));
    expect(find.byKey(const ValueKey('fbr_top_row_998907654321')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('fbr_top_row_998901234567')));
    await t.pump();
    expect(opened, ['998901234567']);
    await t.tap(find.byKey(const ValueKey('fbr_top_refresh')));
    await t.pumpAndSettle();
    expect(f.topCalls, 2);
  });

  testWidgets('хато → матн ва «Қайта уриниш»; бўш рўйхат → «маълумот йўқ»', (t) async {
    final f = _Fake(failTopOnce: true);
    await _pump(t, f);
    await _open(t, 'fbr_top');
    expect(find.byKey(const ValueKey('fbr_top_error')), findsOneWidget);
    expect(find.byKey(const ValueKey('fbr_top_row_998901234567')), findsNothing);
    await t.tap(find.byKey(const ValueKey('fbr_top_retry')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('fbr_top_error')), findsNothing);
    expect(find.byKey(const ValueKey('fbr_top_row_998901234567')), findsOneWidget);
  });

  testWidgets('бўш рўйхат → «Ҳали маълумот йўқ.»', (t) async {
    await _pump(t, _Fake(emptyTop: true));
    await _open(t, 'fbr_top');
    expect(find.byKey(const ValueKey('fbr_top_empty')), findsOneWidget);
    expect(find.text('Ҳали маълумот йўқ.'), findsOneWidget);
  });

  testWidgets('кунлик жадвал: янги кун биринчи, тур бўйича сумма (сони), сарф/қайтган/ёнган', (t) async {
    final f = _Fake();
    await _pump(t, f);
    await _open(t, 'fbr_daily');
    expect(f.dailyCalls, 1);
    expect(f.topCalls, 0);
    expect(find.byKey(const ValueKey('fbr_day_20261225')), findsOneWidget);
    expect(find.text('25.12.2026'), findsOneWidget);
    expect(find.text('24.12.2026'), findsOneWidget);
    final y1 = t.getTopLeft(find.text('25.12.2026')).dy;
    final y2 = t.getTopLeft(find.text('24.12.2026')).dy;
    expect(y1, lessThan(y2));
    expect(find.text('70 000 (2)'), findsOneWidget);
    expect(find.text('50 000 (1)'), findsOneWidget);
    expect(find.text('20 000 (1)'), findsOneWidget);
    expect(find.text('30 000'), findsOneWidget);
    expect(find.text('5 000'), findsOneWidget);
    expect(find.text('1 000'), findsOneWidget);
  });

  testWidgets('шубҳали ҳолатлар: ёрлиқ + изоҳ, сигнал фильтри, «Яна юклаш», қатор → қидирув', (t) async {
    final f = _Fake();
    final opened = await _pump(t, f);
    await _open(t, 'fbr_flags');
    expect(f.flagCalls.single, (limit: 50, cursor: null, signal: null));
    final row = _all(t, 'fbr_flag_f1');
    expect(row, contains('Битта қурилма — бир нечта ҳисоб'));
    expect(row, contains('998901234567'));
    expect(row, contains('998907654321'));
    expect(row, contains('3 марта'));
    expect(row, contains('24.12.2025 14:53'));
    expect(find.byKey(const ValueKey('fbr_sig_all')), findsOneWidget);
    expect(find.byKey(const ValueKey('fbr_sig_DEVICE_SHARED')), findsOneWidget);
    expect(find.byKey(const ValueKey('fbr_sig_FRESH_PAIR')), findsOneWidget);

    // Қатор → биринчи рақам; иккинчи рақам — алоҳида тугма.
    await t.tap(find.byKey(const ValueKey('fbr_flag_f1')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fbr_flag_f1_other')));
    await t.pump();
    expect(opened, ['998901234567', '998907654321']);

    // «Яна юклаш»: курсор билан, қатор қўшилади, тугма йўқолади; номаълум сигнал — ўз номи билан.
    await t.tap(find.byKey(const ValueKey('fbr_flags_more')));
    await t.pumpAndSettle();
    expect(f.flagCalls.last, (limit: 50, cursor: (atMs: 1766000000000, id: 'f1'), signal: null));
    expect(find.byKey(const ValueKey('fbr_flag_f1')), findsOneWidget);
    expect(_all(t, 'fbr_flag_f2'), contains('NEW_SIGNAL_X'));
    expect(find.byKey(const ValueKey('fbr_flags_more')), findsNothing);

    // Фильтр: рўйхат бошидан, сигнал билан.
    await t.tap(find.byKey(const ValueKey('fbr_sig_FRESH_PAIR')));
    await t.pumpAndSettle();
    expect(f.flagCalls.last, (limit: 50, cursor: null, signal: 'FRESH_PAIR'));
    expect(find.byKey(const ValueKey('fbr_flag_f1')), findsNothing);
    expect(find.byKey(const ValueKey('fbr_flag_p1')), findsOneWidget);
    // Фақат иккинчи рақам бор — қатор ўшани очади.
    await t.tap(find.byKey(const ValueKey('fbr_flag_p1')));
    await t.pump();
    expect(opened.last, '998905550011');
    await t.tap(find.byKey(const ValueKey('fbr_sig_all')));
    await t.pumpAndSettle();
    expect(f.flagCalls.last, (limit: 50, cursor: null, signal: null));
  });

  testWidgets('3 тил: лотин ва рус', (t) async {
    await _pump(t, _Fake(), lang: 'uz_Latn');
    expect(find.text('Shubhali holatlar'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('fbr_flags_note'))).data, contains("faqat ma'lumot uchun"));
    await t.tap(find.text('Рус'));
    await t.pumpAndSettle();
    expect(find.text('Подозрительные случаи'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('fbr_intro'))).data, contains('со дня запуска'));
    await _open(t, 'fbr_flags');
    expect(_all(t, 'fbr_flag_f1'), contains('Одно устройство — несколько аккаунтов'));
  });
}
