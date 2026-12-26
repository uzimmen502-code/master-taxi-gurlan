// Хитой бозори: «Буюртма ёзиш» — сотувчига эмас, AVA ходимига (эга 2026-12-26: «фойдаланувчининг
// ёзишмалари АВА ходимига келиб тушсин, чунки фойдаланувчи инглиз хитой тилини билмаслиги мумкин»).
//
// Symptom: Хитой товарида «Буюртма ёзиш» сотувчи билан тўғридан-тўғри чат очарди.
// Fix: Хитой товарида мавжуд «AVA ёрдам» чати очилади, товар номи ва ID ёзиш майдонида тайёр.
import 'dart:io';

import 'package:ava_gurlan/features/wholesale/china_operator_chat.dart';
import 'package:ava_gurlan/features/wholesale/models/wholesale_product.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

WholesaleProduct _product({String market = WholesaleProduct.marketChina}) => WholesaleProduct(
      id: 'p_cn_1',
      sellerId: '998901234567',
      sellerCompanyName: 'S',
      title: '  Mini traktor 25 ot kuçi ',
      titleLower: 'mini traktor 25 ot kuçi',
      description: 'yangi',
      priceTiers: const [PriceTier(minQty: 1, price: 3800)],
      imageUrls: const ['https://x/a.jpg'],
      market: market,
    );

void main() {
  final d = JsonL10nDelegate();

  Future<({List<(String, String)> opened, bool? result})> tapWrite(WidgetTester tester, {required String myUid}) async {
    final opened = <(String, String)>[];
    bool? result;
    await tester.pumpWidget(l10nApp(
      delegate: d,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await openChinaOperatorChat(
                context,
                product: _product(),
                myUid: myUid,
                chatBuilder: (phone, draft) {
                  opened.add((phone, draft));
                  return const Scaffold(body: Text('ava-support-chat'));
                },
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    return (opened: opened, result: result);
  }

  group('Хитой бозори — ёзишма AVA ходимига', () {
    test('бошланғич матн: товар номи (бўшлиқларсиз) ва ID қўйилади', () {
      final s = chinaOperatorDraft(d.tr('china_write_draft'), _product());
      expect(s, contains('«Mini traktor 25 ot kuçi»'));
      expect(s, contains('p_cn_1'));
      expect(s, isNot(contains('{title}')));
      expect(s, isNot(contains('{id}')));
    });

    testWidgets('ижобий: рўйхатдан ўтган — «AVA ёрдам» чати ЎЗ рақами билан, тайёр матн билан очилади', (tester) async {
      final r = await tapWrite(tester, myUid: '998911112233');
      expect(find.text('ava-support-chat'), findsOneWidget);
      expect(r.opened, hasLength(1));
      expect(r.opened.single.$1, '998911112233');
      expect(r.opened.single.$2, chinaOperatorDraft(d.tr('china_write_draft'), _product()));
    });

    testWidgets('салбий: меҳмон — чат очилмайди, рўйхатдан ўтишга чақирилади', (tester) async {
      final r = await tapWrite(tester, myUid: '');
      expect(r.opened, isEmpty);
      expect(r.result, isFalse);
      expect(find.text(d.tr('china_write_login_required')), findsOneWidget);
      expect(find.text(d.tr('deal_chat_login_cta')), findsOneWidget);
    });

    testWidgets('чегара: 9 хонали (тўлиқ бўлмаган) рақам ҳам меҳмон ҳисобланади', (tester) async {
      final r = await tapWrite(tester, myUid: '911112233');
      expect(r.opened, isEmpty);
      expect(find.text(d.tr('china_write_login_required')), findsOneWidget);
    });
  });

  group('товар экрани: Хитой → AVA ходими; оддий улгуржи → сотувчи (ўзгармаган)', () {
    final src = File('lib/features/wholesale/screens/wholesale_product_detail_screen.dart').readAsStringSync();

    test('Хитой товарида сотувчи чати (openDealChatFlow) ДАН ОЛДИН AVA ходими чати очилади', () {
      final china = src.indexOf('if (widget.product.isChina) {\r\n      await openChinaOperatorChat(');
      final chinaLf = src.indexOf('if (widget.product.isChina) {\n      await openChinaOperatorChat(');
      final at = china >= 0 ? china : chinaLf;
      expect(at, greaterThan(0), reason: 'Хитой шохи топилмади');
      expect(src.indexOf('await openDealChatFlow(context,'), greaterThan(at));
    });

    test('оддий улгуржи учун сотувчи билан чат қолган', () {
      expect(src, contains('await openDealChatFlow(context,'));
      expect(_product(market: WholesaleProduct.marketWholesale).isChina, isFalse);
    });
  });

  group('матнлар 3 тилда', () {
    for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      test('$lang: калитлар бор; қўлланмада «тўғридан-тўғри сотувчи» ваъдаси йўқ, AVA ходими айтилган', () {
        final s = loadLang(lang);
        expect(s['china_write_login_required'], isNotEmpty);
        expect(s['china_write_draft'], allOf(contains('{title}'), contains('{id}')));
        for (final k in ['guide_cn_body', 'guide_cn_tip_product', 'china_write_login_required']) {
          expect(s[k], contains('AVA'), reason: '$lang/$k');
        }
        expect(s['guide_cn_body'], isNot(anyOf(contains('тўғридан-тўғри'), contains('töğridan-töğri'), contains('напрямую'))));
        // Ҳамён сўзи ишлатилмайди (эга луғати).
        for (final k in ['china_write_draft', 'china_write_login_required', 'guide_cn_tip_product']) {
          expect(s[k]!.toLowerCase(), isNot(anyOf(contains('ҳамён'), contains('hamyon'), contains('кошел'))));
        }
      });
    }
  });
}
