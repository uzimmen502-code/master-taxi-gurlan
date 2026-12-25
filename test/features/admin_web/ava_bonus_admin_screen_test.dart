// «AVA бонус» экрани (эга 2026-12-25): «Ҳисоботлар» варағи оилавий бонусдан кейин (эски варақ калитлари ўзгармаган);
// ҳисобот қатори → «Эски: дастурлар» варағи → «Фойдаланувчи» қидирувига рақам; «Вилоят бюджети»да оилавий бонус изоҳи.
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/ava_bonus_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/screens/incentive_programs_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_incentives_service.dart';
import 'package:ava_gurlan/features/admin_web/utils/family_bonus_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _Bonus extends AdminFamilyBonusService {
  @override
  Future<FamilyBonusState> getConfig() async => FamilyBonusState.fromMap({
        'exists': true,
        'canEdit': true,
        'version': 1,
        'config': const FamilyBonusConfig().toMap(),
        'defaults': const FamilyBonusConfig().toMap(),
      });

  @override
  Future<List<FamilyBonusVersion>> listVersions({int limit = 50}) async => const [];

  @override
  Future<List<FamilyBonusTopRow>> reportTop() async => [
        FamilyBonusTopRow.fromMap({'phone': '998901234567', 'grantedAmount': 145000, 'grantedCount': 12}),
      ];
}

class _Regions extends AdminIncentivesService {
  @override
  Future<({int defaultBudget, List<RegionBudget> regions})> regionBudgets() async => (
        defaultBudget: 200000000000,
        regions: const [RegionBudget(regionKey: 'xorazm', budget: 200000000000, granted: 145000, grantedCount: 3)],
      );
}

const _latn = Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Latn');

Widget _app(Widget home, {Locale? locale}) => MaterialApp(
      theme: AppTheme.light,
      locale: locale,
      supportedLocales: locale == null ? const [Locale('en', 'US')] : [locale],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void main() {
  testWidgets('варақлар: эски калитлар жойида; «Ҳисоботлар» — оилавий бонусдан кейин, эски дастурлардан олдин', (t) async {
    await t.binding.setSurfaceSize(const Size(1600, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(AvaBonusAdminScreen(familyBonusService: _Bonus(), programsBuilder: (_) => const Text('stub'))));
    await t.pumpAndSettle();
    double x(String k) => t.getTopLeft(find.byKey(ValueKey(k))).dx;
    for (final k in ['family_bonus', 'reports', 'programs', 'family', 'car', 'regions']) {
      expect(find.byKey(ValueKey('ava_bonus_tab_$k')), findsOneWidget, reason: k);
    }
    expect(x('ava_bonus_tab_family_bonus'), lessThan(x('ava_bonus_tab_reports')));
    expect(x('ava_bonus_tab_reports'), lessThan(x('ava_bonus_tab_programs')));
    expect(x('ava_bonus_tab_programs'), lessThan(x('ava_bonus_tab_family')));
    expect(x('ava_bonus_tab_car'), lessThan(x('ava_bonus_tab_regions')));
    expect(find.descendant(of: find.byKey(const ValueKey('ava_bonus_tab_reports')), matching: find.text('Ҳисоботлар')), findsOneWidget);
  });

  testWidgets('ҳисобот қатори → «Эски: дастурлар» варағи очилади, қидирувга рақам берилади', (t) async {
    await t.binding.setSurfaceSize(const Size(1600, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(AvaBonusAdminScreen(
      familyBonusService: _Bonus(),
      programsBuilder: (lookup) => ListenableBuilder(
        listenable: lookup,
        builder: (_, __) => Text('lookup:${lookup.pending ?? '-'}'),
      ),
    )));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ava_bonus_tab_reports')));
    await t.pumpAndSettle();
    expect(find.textContaining('lookup:'), findsNothing, reason: 'эски дастурлар варағи ҳали очилмаган');
    await t.tap(find.byKey(const ValueKey('fbr_top')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('fbr_top_row_998901234567')));
    await t.pumpAndSettle();
    expect(find.text('lookup:998901234567'), findsOneWidget);
    expect(find.byKey(const ValueKey('fbr_top')), findsNothing, reason: 'ҳисобот варағидан чиқилди');
  });

  test('қидирув контроллери: open → кутаётган рақам, take — бир марта', () {
    final c = IncentiveUserLookupController();
    var notified = 0;
    c.addListener(() => notified++);
    expect(c.pending, isNull);
    expect(c.take(), isNull);
    c.open('998901234567');
    expect(notified, 1);
    expect(c.pending, '998901234567');
    expect(c.take(), '998901234567');
    expect(c.pending, isNull);
    expect(c.take(), isNull, reason: 'варақ қайта очилганда эски рақам қайтмайди');
    c.open('  ');
    expect(c.pending, isNull, reason: 'бўш рақам қабул қилинмайди');
    expect(notified, 1);
    c.dispose();
  });

  group('«Вилоят бюджети»: оилавий бонус изоҳи (D6)', () {
    final cases = <(Locale?, String, String)>[
      (null, 'ЎЗ-ЎЗИДАН ТЎХТАМАЙДИ', 'вилоят жамига қўшиб ҳисобланади'),
      (_latn, "O'Z-O'ZIDAN TO'XTAMAYDI", "viloyat jamiga qo'shib hisoblanadi"),
      (const Locale('ru'), 'САМА НЕ ОСТАНАВЛИВАЕТСЯ', 'учитывается в итоге по области'),
    ];
    for (final (locale, stop, counted) in cases) {
      testWidgets('тил: ${locale ?? 'сукут (uz_Cyrl)'}', (t) async {
        await t.pumpWidget(_app(Scaffold(body: RegionBudgetsPanel(service: _Regions())), locale: locale));
        await t.pumpAndSettle();
        final note = t.widget<Text>(find.byKey(const ValueKey('region_budget_family_note'))).data!;
        expect(note, contains(stop));
        expect(note, contains(counted));
        // Мавжуд қисм ўзгармаган: вилоят қатори ва сукут чегара матни.
        expect(find.byKey(const ValueKey('region_budget_xorazm')), findsOneWidget);
        expect(find.textContaining('Ҳар вилоят учун сукут чегара'), findsOneWidget);
      });
    }
  });
}
