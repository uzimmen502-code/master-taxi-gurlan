import 'package:ava_gurlan/features/gold_market/data/gold_publish_mode.dart';
import 'package:ava_gurlan/features/gold_market/widgets/gold_add_more_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-18: тилла ҳам умумий авто тасдиқда («а» вариант) — нашрдан кейинги изоҳ авто бўлса «бир неча сониядан
/// кейин бозорда кўринади», қўлда ёки ўқиб бўлмаса — «текширувдан кейин чиқади» (матнлар — калитлар, таржимасиз).
void main() {
  tearDown(GoldPublishMode.debugReset);

  test('hintKey: авто — gold_review_auto, қўлда — gold_review_moderation', () {
    expect(GoldPublishMode.hintKey(true), 'gold_review_auto');
    expect(GoldPublishMode.hintKey(false), 'gold_review_moderation');
  });

  test('isAuto сеансда бир марта ўқилади', () async {
    var calls = 0;
    GoldPublishMode.debugLoader = () async {
      calls++;
      return true;
    };
    expect(await GoldPublishMode.isAuto(), isTrue);
    expect(await GoldPublishMode.isAuto(), isTrue);
    expect(calls, 1);
  });

  for (final auto in [true, false]) {
    testWidgets('«Яна қўшиш» ойнаси: авто=$auto — тўғри изоҳ', (t) async {
      GoldPublishMode.debugLoader = () async => auto;
      await GoldPublishMode.isAuto(); // форма очилганда шундай олдиндан ўқилади
      expect(GoldPublishMode.cached, auto);
      bool? answer;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => answer = await showGoldAddMoreSheet(ctx),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      final hint = t.widget<Text>(find.byKey(const ValueKey('gold-add-more-hint')));
      expect(hint.data, auto ? 'gold_review_auto' : 'gold_review_moderation');
      await t.tap(find.byKey(const ValueKey('gold-add-more-done')));
      await t.pumpAndSettle();
      expect(answer, isFalse);
    });
  }
}
