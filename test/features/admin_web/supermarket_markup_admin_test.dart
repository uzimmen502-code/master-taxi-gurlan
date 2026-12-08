// «AVA устамаси» (эга 2026-12-07) — админ экрани: фоиз ↔ bps, превью яхлитлаш, сақлаш фақат ўзгарганларни юборади.
// Суратлар (эга кўриб тасдиқлаши учун): $env:AVA_SCREENS='1'; flutter test test/features/admin_web/supermarket_markup_admin_test.dart
//   → D:\tmp\sm_mockups\markup_*.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_markup_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart' show SmOffer, smDisplayPrice;
import 'package:ava_gurlan/models/platform_product.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _shots = Platform.environment['AVA_SCREENS'] == '1';

class _Fake extends AdminSupermarketService {
  final List<(int, List<Map<String, dynamic>>)> sets = [];
  int recomputes = 0;

  Map<String, String> n(String c, String l, String r) => {'uz_Cyrl': c, 'uz_Latn': l, 'ru': r};

  @override
  Future<Map<String, dynamic>> getSmMarkup() async => {
        'ok': true,
        'markup': {'version': 3, 'products': {'ps_k_rice1': 500}, 'groups': {'potato': 1500}, 'categories': {'groats': 1000}},
        'maxBps': 10000,
        'roundTo': 100,
        'truncated': false,
        'categories': [
          {'id': 'vegetables', 'names': n('Сабзавотлар', 'Sabzavotlar', 'Овощи'), 'groups': [
            {'id': 'potato', 'names': n('Картошка', 'Kartoshka', 'Картофель')},
            {'id': 'carrot', 'names': n('Сабзи', 'Sabzi', 'Морковь')},
            {'id': 'onion', 'names': n('Пиёз', 'Piyoz', 'Лук')}, // маҳсулотсиз гуруҳ
          ]},
          {'id': 'groats', 'names': n('Ёрма ва гуруч', 'Yorma va guruch', 'Крупы и рис'), 'groups': [
            {'id': 'rice', 'names': n('Гуруч', 'Guruch', 'Рис')},
          ]},
          {'id': 'dairy', 'names': n('Сут маҳсулотлари', 'Sut mahsulotlari', 'Молочные'), 'groups': [ // маҳсулотсиз категория
            {'id': 'milk', 'names': n('Сут', 'Sut', 'Молоко')},
          ]},
        ],
        'products': [
          _row('ps_k_pot1', 'Картошка Гурлан, 1-нав', 'potato', 'vegetables', 10050, 1500, 'group', 11600, weighed: true),
          _row('ps_k_pot2', 'Картошка ширин, ювилган', 'potato', 'vegetables', 10000, 1500, 'group', 11500, weighed: true),
          // Номсиз таклиф (сервер name: '') — гуруҳ + нав + қадоқдан; номи id бўлган эски ҳужжат — гуруҳ номидан.
          {..._row('ps_k_pot3', '', 'potato', 'vegetables', 8000, 1500, 'group', 9200, weighed: true),
            'varietyNames': n('Қизил', 'Qizil', 'Красный'), 'packLabel': '5 кг тўр'},
          _row('ps_k_rice3', 'ps_k_rice3', 'rice', 'groats', 30000, 1000, 'category', 33000),
          _row('ps_k_car1', 'Сабзи сариқ', 'carrot', 'vegetables', 6000, 0, 'none', 6000, weighed: true),
          _row('ps_k_rice1', 'Гуруч Лазер, 5 кг қоп', 'rice', 'groats', 95000, 500, 'product', 99800),
          _row('ps_k_rice2', 'Гуруч Аланга', 'rice', 'groats', 21000, 1000, 'category', 23100, weighed: true),
        ],
      };

  static Map<String, dynamic> _row(String id, String name, String g, String c, int p, int bps, String lvl, int fin, {bool weighed = false}) => {
        'productId': id, 'name': name, 'groupId': g, 'categoryId': c, 'unit': weighed ? 'kg' : 'piece', 'weighed': weighed,
        'smStatus': 'active', 'partner': true, 'partnerPrice': p, 'markupBps': bps, 'markupLevel': lvl, 'markupAmount': fin - p,
        'finalPrice': fin, 'stale': false,
      };

  @override
  Future<Map<String, dynamic>> setSmMarkup(int expectedVersion, List<Map<String, dynamic>> changes) async {
    sets.add((expectedVersion, changes));
    return {'ok': true, 'version': expectedVersion + 1, 'changed': changes.length, 'recomputeFailed': false};
  }

  @override
  Future<Map<String, dynamic>> recomputeSmBuyerPrices() async {
    recomputes++;
    return {'ok': true, 'updated': 2};
  }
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

Future<void> _pump(WidgetTester t, Widget w, {GlobalKey? key}) async {
  await t.binding.setSurfaceSize(const Size(1280, 800));
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light, home: Scaffold(body: w)),
  ));
  await t.pumpAndSettle();
}

Future<void> _shot(WidgetTester t, GlobalKey key, String name) async {
  await t.pump(const Duration(milliseconds: 300));
  final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await b.toImage(pixelRatio: 1.5);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(r'D:\tmp\sm_mockups').createSync(recursive: true);
    File('D:\\tmp\\sm_mockups\\$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  test('фоиз ↔ bps: 15 → 1500, 2,5 → 250, бўш → null; 100 % чегара, нотўғри → -1', () {
    expect(smMarkupPercentToBps('15'), 1500);
    expect(smMarkupPercentToBps('2,5'), 250);
    expect(smMarkupPercentToBps('0'), 0);
    expect(smMarkupPercentToBps(''), isNull);
    expect(smMarkupPercentToBps('100'), 10000);
    // Эга 2026-12-08: чегара 1000 % (сервер maxBps 100000); [maxBps] берилса — шу.
    expect(smMarkupPercentToBps('1000'), 100000);
    expect(smMarkupPercentToBps('1000,01'), -1);
    expect(smMarkupPercentToBps('100,01', maxBps: 10000), -1);
    expect(smMarkupPercentToBps('-5'), -1);
    expect(smMarkupPercentToBps('abc'), -1);
    expect(smMarkupBpsText(1550), '15,5');
    expect(smMarkupBpsText(null), '');
  });

  test('превью яхлитлаш (сервер билан бир хил): 10 000 +15 % = 11 500; 10 050 +15 % → 11 600; 0 % — ўзгармайди', () {
    expect(smMarkupPreviewPrice(10000, 1500), 11500);
    expect(smMarkupPreviewPrice(10050, 1500), 11600);
    expect(smMarkupPreviewPrice(10050, 0), 10050);
  });

  test('харидор нархи: smBuyerPrice бўлса у (фақат buyer), йўқ — price; админ/ҳамкор — doim price', () {
    expect(smDisplayPrice({'price': 10050, 'smBuyerPrice': 11600}, buyer: true), 11600);
    expect(smDisplayPrice({'price': 10050, 'smBuyerPrice': 11600}), 10050);
    expect(smDisplayPrice({'price': 10050}, buyer: true), 10050);
    expect(smDisplayPrice({'price': 10050, 'smBuyerPrice': 0}, buyer: true), 10050);
    // SmOffer: харидор кўриниши — smBuyerPrice; ҳамкор/админ (buyer: false) — ҳамкор нархи.
    final raw = {'name': 'Гуруч', 'price': 10050, 'smBuyerPrice': 11600, 'smGroupId': 'rice'};
    expect(SmOffer.fromMap('p1', raw, buyer: true).price, 11600);
    expect(SmOffer.fromMap('p1', raw).price, 10050);
    expect(SmOffer.fromMap('p1', {'name': 'x', 'price': 10050, 'smGroupId': 'rice'}, buyer: true).price, 10050);
  });

  test('Аралаш картаси (PlatformProduct): СМ таклифи — smBuyerPrice, СМ эмас — price', () {
    PlatformProduct p(Map<String, dynamic> d) => PlatformProduct(
          id: 'p1', name: 'x', price: (d['price'] as int?) ?? 0,
          supermarketGroupId: (d['smGroupId'] as String?) ?? '', smBuyerPrice: (d['smBuyerPrice'] as int?) ?? 0);
    expect(p({'price': 10050, 'smBuyerPrice': 11600, 'smGroupId': 'rice'}).buyerPrice, 11600);
    expect(p({'price': 10050, 'smGroupId': 'rice'}).buyerPrice, 10050);
    expect(p({'price': 10050, 'smBuyerPrice': 11600}).buyerPrice, 10050);
    expect(p({'price': 10050, 'smBuyerPrice': 11600, 'smGroupId': 'rice'}).copyWith(name: 'y').buyerPrice, 11600);
  });

  testWidgets('экран: даражалар ва якуний нарх; гуруҳни ўзгартириш — превью; сақлаш фақат ўзгарганни юборади', (t) async {
    final f = _Fake();
    await _pump(t, SmMarkupAdminTab(service: f));
    expect(find.text('AVA устамаси  '), findsOneWidget);
    expect(find.textContaining('11 600'), findsWidgets);
    await t.enterText(find.byKey(const ValueKey('smmk_groups_potato')), '20');
    await t.pump();
    expect(find.textContaining('12 100'), findsOneWidget, reason: '10 050 × 1.2 = 12 060 → 12 100 (превью)');
    await t.tap(find.byKey(const ValueKey('smmk_save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smmk_confirm_ok')));
    await t.pumpAndSettle();
    expect(f.sets.single.$1, 3);
    expect(f.sets.single.$2, [{'level': 'groups', 'id': 'potato', 'bps': 2000}]);
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('ҳар қатор номли: номсиз — гуруҳ + нав + қадоқ, номи id — гуруҳ номи; id ҳеч қачон кўринмайди', (t) async {
    await _pump(t, SmMarkupAdminTab(service: _Fake()));
    expect(find.text('Картошка · Қизил · 5 кг тўр'), findsOneWidget);
    expect(find.text('Гуруч'), findsOneWidget);
    expect(find.text('ps_k_pot3'), findsNothing);
    expect(find.text('ps_k_rice3'), findsNothing);
    // Қидирув ҳам кўринган ном бўйича.
    await t.enterText(find.byKey(const ValueKey('smmk_search')), 'қизил');
    await t.pump();
    expect(find.byKey(const ValueKey('smmk_row_ps_k_pot3')), findsOneWidget);
    expect(find.byKey(const ValueKey('smmk_row_ps_k_pot1')), findsNothing);
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('маҳсулотсиз гуруҳ/категория — «Маҳсулот йўқ» (3 тил), киритиш майдони йўқ', (t) async {
    await _pump(t, SmMarkupAdminTab(service: _Fake()));
    await t.binding.setSurfaceSize(const Size(1280, 1600)); // бутун рўйхат экранда (ListView ялқов)
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smmk_empty_group_onion')), findsOneWidget);
    expect(find.byKey(const ValueKey('smmk_groups_onion')), findsNothing);
    expect(find.byKey(const ValueKey('smmk_empty_cat_dairy')), findsOneWidget);
    expect(find.byKey(const ValueKey('smmk_categories_dairy')), findsNothing);
    expect(find.byKey(const ValueKey('smmk_empty_group_milk')), findsOneWidget);
    expect(find.text('Маҳсулот йўқ'), findsNWidgets(3));
    expect(find.byKey(const ValueKey('smmk_groups_potato')), findsOneWidget, reason: 'маҳсулотли гуруҳда майдон бор');
    await t.tap(find.text('Lot'));
    await t.pumpAndSettle();
    expect(find.text("Mahsulot yo'q"), findsNWidgets(3));
    await t.tap(find.text('Рус'));
    await t.pumpAndSettle();
    expect(find.text('Нет товаров'), findsNWidgets(3));
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('гуруҳ устамаси: сақлашдан олдин тасдиқ — номлар, ҳамкор нархи → янги нарх; ўз устамаси борлар рўйхатда йўқ; бекор — юборилмайди', (t) async {
    final f = _Fake();
    await _pump(t, SmMarkupAdminTab(service: f));
    await t.enterText(find.byKey(const ValueKey('smmk_products_ps_k_pot2')), '5');
    await t.enterText(find.byKey(const ValueKey('smmk_groups_potato')), '20');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('smmk_save')));
    await t.pumpAndSettle();
    final dlg = find.byKey(const ValueKey('smmk_confirm'));
    expect(dlg, findsOneWidget);
    Finder inDlg(Finder f) => find.descendant(of: dlg, matching: f);
    expect(inDlg(find.byKey(const ValueKey('smmk_confirm_row_ps_k_pot1'))), findsOneWidget);
    expect(inDlg(find.byKey(const ValueKey('smmk_confirm_row_ps_k_pot3'))), findsOneWidget);
    expect(inDlg(find.byKey(const ValueKey('smmk_confirm_row_ps_k_pot2'))), findsNothing, reason: 'маҳсулот даражасида ўз устамаси');
    expect(inDlg(find.byKey(const ValueKey('smmk_confirm_row_ps_k_car1'))), findsNothing);
    expect(inDlg(find.text('Картошка Гурлан, 1-нав')), findsOneWidget);
    expect(inDlg(find.text('Картошка · Қизил · 5 кг тўр')), findsOneWidget);
    expect(inDlg(find.text('10 050 сўм/кг → ')), findsOneWidget);
    expect(inDlg(find.text('12 100 сўм/кг')), findsOneWidget, reason: '10 050 × 1,2 = 12 060 → 12 100');
    expect(inDlg(find.text('9 600 сўм/кг')), findsOneWidget, reason: '8 000 × 1,2 = 9 600');
    expect(inDlg(find.textContaining('Картошка — 20 %')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('smmk_confirm_cancel')));
    await t.pumpAndSettle();
    expect(f.sets, isEmpty, reason: 'бекор — сақланмайди');
    await t.tap(find.byKey(const ValueKey('smmk_save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('smmk_confirm_ok')));
    await t.pumpAndSettle();
    expect(f.sets.single.$2.length, 2);
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('фақат маҳсулот устамаси — тасдиқ ойнаси чиқмайди', (t) async {
    final f = _Fake();
    await _pump(t, SmMarkupAdminTab(service: f));
    await t.enterText(find.byKey(const ValueKey('smmk_products_ps_k_car1')), '10');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('smmk_save')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('smmk_confirm')), findsNothing);
    expect(f.sets.single.$2, [{'level': 'products', 'id': 'ps_k_car1', 'bps': 1000}]);
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('нотўғри фоиз — сақланмайди, хабар', (t) async {
    final f = _Fake();
    await _pump(t, SmMarkupAdminTab(service: f));
    await t.enterText(find.byKey(const ValueKey('smmk_categories_groats')), '150');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('smmk_save')));
    await t.pumpAndSettle();
    expect(f.sets, isEmpty);
    expect(find.byKey(const ValueKey('smmk_msg')), findsOneWidget);
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('суратлар (AVA_SCREENS=1): 3 тил + таҳрир превьюси', (t) async {
    await _loadFonts();
    for (final (lang, name) in [('uz_Cyrl', 'markup_uz_cyrl'), ('uz_Latn', 'markup_uz_latn'), ('ru', 'markup_ru')]) {
      final key = GlobalKey();
      await _pump(t, SmMarkupAdminTab(service: _Fake(), initialLang: lang), key: key);
      await _shot(t, key, name);
      if (lang == 'uz_Cyrl') {
        await t.enterText(find.byKey(const ValueKey('smmk_groups_potato')), '20');
        await t.enterText(find.byKey(const ValueKey('smmk_products_ps_k_car1')), '12,5');
        await t.pump();
        await _shot(t, key, 'markup_uz_cyrl_editing');
        await t.tap(find.byKey(const ValueKey('smmk_save')));
        await t.pumpAndSettle();
        await _shot(t, key, 'markup_uz_cyrl_confirm');
        await t.tap(find.byKey(const ValueKey('smmk_confirm_cancel')));
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox());
    }
    await t.binding.setSurfaceSize(null);
  }, skip: !_shots);
}
