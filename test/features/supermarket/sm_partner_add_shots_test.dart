// Эга 2026-12-03: «сотувчининг маҳсулот қўшиш экранини ҳар босқичини расмини кўрсат» — ҲАҚИҚИЙ виджетлар, сохта маълумот.
//   $env:AVA_SCREENS='1'; flutter test test/features/supermarket/sm_partner_add_shots_test.dart
// Натижа: build/screens/smp_add_*.png (375×812 dp, pixelRatio 2).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_widgets.dart' show smDiskImageCache;
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_partner_fakes.dart';

final _enabled = Platform.environment['AVA_SCREENS'] == '1';

Map<String, String> _n(String c, [String? l, String? r]) => {'uz_Cyrl': c, 'uz_Latn': l ?? c, 'ru': r ?? c};

final _tx = SmTaxonomy.fromMap({
  'version': 9,
  'departments': [
    {'id': 'food', 'order': 1, 'names': _n('Озиқ-овқат'), 'categoryIds': ['grains', 'vegetables']},
  ],
  'categories': [
    {
      'id': 'grains',
      'order': 1,
      'names': _n('Ёрма ва дон'),
      'groups': [
        {
          'id': 'rice',
          'order': 1,
          'names': _n('Гуруч'),
          'unit': 'kg',
          'step': 1,
          'weighed': false,
          'varieties': [
            {'id': 'lazer', 'names': _n('Лазер')},
            {'id': 'kenja', 'names': _n('Кенжа')},
            {'id': 'nukus', 'names': _n('Нукус')},
          ],
          'attrs': [
            {'key': 'grain', 'names': _n('Дон шакли'), 'type': 'select', 'required': true, 'options': [
              {'id': 'long', 'names': _n('Узун')},
              {'id': 'round', 'names': _n('Юмалоқ')},
            ]},
            {'key': 'grown_area', 'names': _n('Етиштирилган жойи'), 'type': 'text'},
          ],
        },
        {'id': 'flour', 'order': 2, 'names': _n('Ун'), 'unit': 'kg', 'step': 1},
      ],
    },
    {
      'id': 'vegetables',
      'order': 2,
      'names': _n('Сабзавотлар'),
      'groups': [
        {'id': 'potato', 'order': 1, 'names': _n('Картошка'), 'unit': 'kg', 'step': 1, 'weighed': true},
      ],
    },
  ],
});

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    inter.addFont(Future.value(ByteData.view(File('assets/fonts/Inter-$w.ttf').readAsBytesSync().buffer)));
  }
  await inter.load();
  final root = Platform.environment['FLUTTER_ROOT'] ?? r'C:\develop\flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

class _Host extends StatelessWidget {
  const _Host({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

/// Бир экран — бир неча сурат: [steps] ҳар бири (ном, олдинги амал, сурилиш).
Future<void> _shootSteps(WidgetTester t, Widget screen, List<(String, Future<void> Function(WidgetTester t)?, double?)> steps) async {
  final key = GlobalKey();
  await t.binding.setSurfaceSize(const Size(375, 812));
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      locale: const Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
      supportedLocales: const [
        Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
        Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Latn'),
        Locale('ru'),
      ],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24)), child: child!),
      home: _Host(child: screen),
    ),
  ));
  for (var i = 0; i < 40 && find.byType(_Host).evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await t.pump(const Duration(milliseconds: 200));
  }
  Directory('build/screens').createSync(recursive: true);
  for (final (name, before, scroll) in steps) {
    if (before != null) await before(t);
    await t.pump(const Duration(milliseconds: 400));
    if (scroll != null) {
      final sc = find.byType(Scrollable);
      final st = t.stateList<ScrollableState>(sc).lastWhere((s) => s.position.axis == Axis.vertical);
      st.position.jumpTo(scroll.clamp(0.0, st.position.maxScrollExtent));
      await t.pump(const Duration(milliseconds: 300));
    }
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('build/screens/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  await t.pumpWidget(const SizedBox());
  await t.binding.setSurfaceSize(null);
}

Future<void> _pick(WidgetTester t, String fieldKey, String item) async {
  await t.ensureVisible(find.byKey(ValueKey(fieldKey)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey(fieldKey)));
  await t.pumpAndSettle();
  await t.tap(find.text(item).last);
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String key, String text) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.enterText(f, text);
  await t.pump();
}

void main() {
  setUpAll(() async {
    if (!_enabled) return;
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    smDiskImageCache = false;
    await _loadFonts();
  });
  // Кеш тозаланмаса иккинчи тест бўш расм беради (эга 2026-12-04): `rootBundle` тил JSON'и Future'ини кешлайди, у
  // олдинги тестнинг FakeAsync зонасида яратилган — давоми ўша (ўлик) зонага навбатга қўйилади, локализация юкланмайди.
  setUp(() => rootBundle.clear());

  testWidgets('smp_add_cabinet', (t) async {
    await _shootSteps(t, SmPartnerScreen(service: FakeSmPartnerService(state: 'active'), loadTaxonomy: () async => _tx), [
      ('smp_add_1_cabinet', null, null),
    ]);
  }, skip: !_enabled);

  testWidgets('smp_add_form', (t) async {
    await _shootSteps(
      t,
      Scaffold(
        backgroundColor: Colors.black54,
        body: Center(child: SmPartnerOfferDialog(service: FakeSmPartnerService(state: 'active'), taxonomy: _tx)),
      ),
      [
        ('smp_add_2_empty', null, null),
        ('smp_add_3_category_group', (t) async {
          await _pick(t, 'smp_f_category', 'Ёрма ва дон');
          await _pick(t, 'smp_f_group_grains', 'Гуруч');
        }, 0),
        ('smp_add_4_variety', (t) async {
          await t.ensureVisible(find.byKey(const ValueKey('smp_variety_lazer')));
          await t.tap(find.byKey(const ValueKey('smp_variety_lazer')));
          await t.pumpAndSettle();
        }, 120),
        ('smp_add_5_quality_price', (t) async {
          await t.ensureVisible(find.byKey(const ValueKey('smp_price_bag')));
          await t.tap(find.byKey(const ValueKey('smp_price_bag')));
          await t.pumpAndSettle();
          await _type(t, 'smp_f_pack_qty', '5');
          await _type(t, 'smp_f_price', '95000');
          await _type(t, 'smp_f_stock', '40');
          FocusManager.instance.primaryFocus?.unfocus();
          await t.pumpAndSettle();
        }, 230),
        ('smp_add_6_attrs_bottom', (t) async {
          await _pick(t, 'smp_attr_grain', 'Узун');
          await _type(t, 'smp_attr_grown_area', 'Гурлан');
          await t.ensureVisible(find.byKey(const ValueKey('smp_more')));
          await t.tap(find.byKey(const ValueKey('smp_more')));
          await t.pumpAndSettle();
          await _type(t, 'smp_f_quality', 'Олий нав');
          FocusManager.instance.primaryFocus?.unfocus();
          await t.pumpAndSettle();
        }, 100000),
        ('smp_add_7_preview', (t) async {
          await t.ensureVisible(find.byKey(const ValueKey('smp_preview_btn')));
          await t.tap(find.byKey(const ValueKey('smp_preview_btn')));
          await t.pumpAndSettle();
          await t.pump(const Duration(milliseconds: 300));
        }, null),
        ('smp_add_7b_close', (t) async {
          await t.tap(find.text('ОК').last);
          await t.pumpAndSettle();
        }, null),
        ('smp_add_8_save_errors', (t) async {
          await t.tap(find.byKey(const ValueKey('smp_f_save')));
          await t.pumpAndSettle();
          await t.pump(const Duration(milliseconds: 300));
        }, 100000),
      ],
    );
  }, skip: !_enabled);
}
