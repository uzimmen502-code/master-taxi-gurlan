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
          ]},
          {'id': 'groats', 'names': n('Ёрма ва гуруч', 'Yorma va guruch', 'Крупы и рис'), 'groups': [
            {'id': 'rice', 'names': n('Гуруч', 'Guruch', 'Рис')},
          ]},
        ],
        'products': [
          _row('ps_k_pot1', 'Картошка Гурлан, 1-нав', 'potato', 'vegetables', 10050, 1500, 'group', 11600, weighed: true),
          _row('ps_k_pot2', 'Картошка ширин, ювилган', 'potato', 'vegetables', 10000, 1500, 'group', 11500, weighed: true),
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
    expect(smMarkupPercentToBps('100,01'), -1);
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
    expect(f.sets.single.$1, 3);
    expect(f.sets.single.$2, [{'level': 'groups', 'id': 'potato', 'bps': 2000}]);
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
      }
      await t.pumpWidget(const SizedBox());
    }
    await t.binding.setSurfaceSize(null);
  }, skip: !_shots);
}
