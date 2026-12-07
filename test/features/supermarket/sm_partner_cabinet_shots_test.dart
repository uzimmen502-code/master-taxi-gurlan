// Эга 2026-12-07: ҳамкор кабинети қайта дизайни («маъқул») — ҲАҚИҚИЙ виджетлар, сохта маълумот билан суратлар.
//   $env:AVA_SCREENS='1'; flutter test test/features/supermarket/sm_partner_cabinet_shots_test.dart
// Натижа: build/screens/real_*.png (375×812 dp, pixelRatio 2). Ҳар testWidgets алоҳида ишга туширилади (--plain-name).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart' show SmImportPreview;
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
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

class _ShotPartner extends FakeSmPartnerService {
  _ShotPartner() : super(state: 'active');

  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async => SmPartnerRegInfo.fromMap({
        'offerVersion': 'partner-offer-v1',
        'state': 'active',
        'partner': {
          'partnerId': '998913000001', 'legalStatus': 'farm', 'companyName': 'Олтин Шоли ф/х', 'stir': '123456789',
          'directions': ['food'], 'status': 'active', 'state': 'active',
        },
        'supermarketOpen': true,
        'rates': {'partnerBps': null, 'defaultBps': 1000, 'departments': {'food': 800}},
      });

  @override
  Future<List<SmPartnerOffer>> myOffers() async => [
        for (final m in [
          {'sku': 'm1024', 'name': 'Гуруч Лазер, 5 кг қоп', 'price': 95000, 'stock': 40, 'unit': 'pack', 'packKind': 'bag', 'smModeration': 'approved', 'smStatus': 'active'},
          {'sku': 'm1025', 'name': 'Гуруч Кенжа', 'price': 18000, 'stock': 120, 'unit': 'kg', 'smModeration': 'pending', 'smStatus': 'hidden'},
          {'sku': 'm1026', 'name': 'Мош', 'price': 22000, 'stock': 0, 'unit': 'kg', 'smModeration': 'approved', 'smStatus': 'out_of_stock', 'smWaitCount': 3},
          {'sku': 'm1027', 'name': 'Гуруч Аланга', 'price': 21000, 'stock': 60, 'unit': 'kg', 'smModeration': 'approved', 'smStatus': 'active'},
          {'sku': 'm1028', 'name': 'Нўхат', 'price': 16000, 'stock': 25, 'unit': 'kg', 'smModeration': 'approved', 'smStatus': 'active'},
        ])
          SmPartnerOffer.fromMap({...m, 'productId': 'ps_k_${m['sku']}', 'smGroupId': 'rice', 'smPartnerStatus': 'active'}),
      ];

  @override
  Future<SmImportPreview> importPreview({required String fileName, required Uint8List bytes, required String clientRequestId}) async =>
      SmImportPreview.fromMap({
        'batchId': 'smi_x',
        'counts': {'total': 28, 'ready': 27, 'errors': 1, 'create': 24, 'update': 3},
        'rows': [
          {'row': 7, 'sku': 'm1031', 'action': 'error', 'errors': ['PRICE_REQUIRED']},
        ],
      });
}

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

const _locales = {
  'uz_Cyrl': Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
  'uz_Latn': Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Latn'),
  'ru': Locale('ru'),
};

/// Бир экран — бир неча сурат: [steps] ҳар бири (ном, олдинги амал, сурилиш).
Future<void> _shootSteps(WidgetTester t, Widget screen, List<(String, Future<void> Function(WidgetTester t)?, double?)> steps,
    {String lang = 'uz_Cyrl'}) async {
  final key = GlobalKey();
  await t.binding.setSurfaceSize(const Size(375, 812));
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      locale: _locales[lang],
      supportedLocales: _locales.values.toList(),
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
      final st = t.stateList<ScrollableState>(find.byType(Scrollable)).lastWhere((s) => s.position.axis == Axis.vertical);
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

Widget _cabinet() => SmPartnerScreen(
      service: _ShotPartner(),
      loadTaxonomy: () async => kSmprTaxonomy,
      pickFile: () async => (name: 'mahsulotlar.xlsx', bytes: Uint8List.fromList([1, 2, 3])),
    );

Future<void> _openBulk(WidgetTester t) async {
  final st = t.stateList<ScrollableState>(find.byType(Scrollable)).lastWhere((s) => s.position.axis == Axis.vertical);
  st.position.jumpTo(st.position.maxScrollExtent);
  await t.pump(const Duration(milliseconds: 300));
  await t.tap(find.byKey(const ValueKey('smp_bulk_row')));
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() async {
    if (!_enabled) return;
    SharedPreferences.setMockInitialValues({'user_phone': '+998901234567'});
    smDiskImageCache = false;
    await _loadFonts();
  });
  // Тил JSON Future'и олдинги тест зонасида кешланмасин (sm_partner_add_shots_test изоҳи).
  setUp(() => rootBundle.clear());

  testWidgets('real_cabinet', (t) async {
    await _shootSteps(t, _cabinet(), [
      ('real_cabinet_1_top', null, null),
      ('real_cabinet_2_bottom', null, 100000),
    ]);
  }, skip: !_enabled);

  testWidgets('real_cabinet_ru', (t) async {
    await _shootSteps(t, _cabinet(), [('real_cabinet_ru', null, null)], lang: 'ru');
  }, skip: !_enabled);

  testWidgets('real_excel', (t) async {
    await _shootSteps(t, _cabinet(), [
      ('real_excel_1_steps', _openBulk, null),
      ('real_excel_2_preview', (t) async {
        await t.tap(find.byKey(const ValueKey('smp_pick')));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
      }, null),
      ('real_excel_3_bottom', null, 100000),
    ]);
  }, skip: !_enabled);
}
