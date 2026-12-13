// Эга 2026-11-29: «Веб Админ панелидаги Бренд рангни ўзгартир, ўқиш жуда ёмон» — «Б» (оқ меню, оқ тепа қатор);
// деҳқон гуручи созламалари — бўш майдон учун тушунарли изоҳ, сервер коди эмас.
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/theme/ava_tokens.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_farmers_admin_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('adminWeb: тепа қатор оқ, матн тўқ, пастида чизиқ; таб — тўқ сариқ матн ва чизиқ', () {
    final t = AppTheme.adminWeb;
    expect(t.appBarTheme.backgroundColor, AvaColors.light.surface);
    expect(t.appBarTheme.foregroundColor, AvaColors.light.ink);
    expect(t.appBarTheme.titleTextStyle?.color, AvaColors.light.ink);
    expect(t.appBarTheme.shape, isA<Border>());
    expect(t.tabBarTheme.labelColor, AvaColors.light.brandText);
    expect(t.tabBarTheme.indicatorColor, AvaColors.light.brand);
    // Тугмалар (урғу) тўқ сариқлигича қолади.
    expect(t.colorScheme.primary, AvaColors.light.brand);
  });

  // Эга 2026-12-13: фойдаланувчи иловасининг тепа қатори — оч крем #FFF3DF (аввал тўқ сариқ); админ оқлигича қолади.
  test('фойдаланувчи иловаси мавзуси админдан алоҳида (тепа қатор #FFF3DF)', () {
    expect(AppTheme.light.appBarTheme.backgroundColor, AvaColors.light.appBar);
    expect(AppTheme.light.appBarTheme.backgroundColor, isNot(AppTheme.adminWeb.appBarTheme.backgroundColor));
  });

  testWidgets('админ экранидаги оддий AppBar — оқ', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.adminWeb,
      home: Scaffold(appBar: AppBar(title: const Text('Модерация'))),
    ));
    final m = t.widget<Material>(find.descendant(of: find.byType(AppBar), matching: find.byType(Material)).first);
    expect(m.color, AvaColors.light.surface);
  });

  group('smFarmerSettingsErrors (сервер чегаралари билан бир хил)', () {
    test('бўш майдонлар — ҳар бирига тушунарли изоҳ (сервер коди йўқ)', () {
      final e = smFarmerSettingsErrors(fee: '', grace: '', prep: '', groups: const []);
      expect(e.keys, unorderedEquals(['fee', 'grace', 'prep', 'groups']));
      expect(e.values.any((v) => v.contains('INVALID')), isFalse);
    });
    test('тўғри қийматлар — хато йўқ (10 %, 30 дақиқа, 24 соат, rice)', () {
      expect(smFarmerSettingsErrors(fee: '10', grace: '30', prep: '24', groups: const ['rice']), isEmpty);
      expect(smFarmerSettingsErrors(fee: '10,5', grace: '30', prep: '24', groups: const ['rice']), isEmpty, reason: 'вергул ҳам');
    });
    test('чегаралар: хизмат ҳақи 0..50, кафолат 0..240, муддат 1..168', () {
      expect(smFarmerSettingsErrors(fee: '0', grace: '0', prep: '1', groups: const ['rice']), isEmpty);
      expect(smFarmerSettingsErrors(fee: '50', grace: '240', prep: '168', groups: const ['rice']), isEmpty);
      final over = smFarmerSettingsErrors(fee: '50.1', grace: '241', prep: '169', groups: const ['rice']);
      expect(over.keys, unorderedEquals(['fee', 'grace', 'prep']));
      expect(smFarmerSettingsErrors(fee: '10', grace: '30', prep: '0', groups: const ['rice']).keys, ['prep']);
      expect(smFarmerSettingsErrors(fee: '10', grace: '2.5', prep: '24', groups: const ['rice']).keys, ['grace'], reason: 'бутун дақиқа');
    });
  });
}
