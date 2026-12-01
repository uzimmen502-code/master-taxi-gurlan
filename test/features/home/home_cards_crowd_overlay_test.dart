import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Эга 2026-12-01: «AVA Супермаркет» + саватча устидаги одамчалар анимацияси.
void main() {
  const phrases = ['p1', 'p2', 'p3', 'p4', 'p5', 'p6 узун гап икки қаторга бўлиниши мумкин', 'p7'];
  final paint = find.byKey(const ValueKey('home_crowd_overlay_paint'));

  Future<void> pumpAt(WidgetTester t, double offset, {bool reduceMotion = false, double width = 360}) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: HomeCardsCrowdOverlay(
                phrases: phrases,
                debugTimeOffset: offset,
                child: Column(children: [
                  SizedBox(height: 76, child: ElevatedButton(onPressed: () => taps++, child: const Text('sm'))),
                  const SizedBox(height: 10),
                  const SizedBox(height: 76),
                ]),
              ),
            ),
          ),
        ),
      ),
    ));
    // Югуриш, қайтиш (сумкалар), гаплар кўтарилиши ва эриши, кейинги гуруҳ — ҳар бирида кадр чизилади.
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(t.takeException(), isNull);
    if (!reduceMotion) {
      await t.tap(find.text('sm'));
      expect(taps, 1, reason: 'қатлам IgnorePointer — карточка босилади');
    }
  }

  testWidgets('вақт чизиғининг ҳамма босқичида хатосиз чизилади (тор ва кенг экран)', (t) async {
    for (final offset in [0.0, 4.0, 10.0, 13.5, 19.5, 24.5, 27.0, 70.0, 300.0]) {
      await pumpAt(t, offset);
      expect(paint, findsOneWidget, reason: '$offset');
    }
    await pumpAt(t, 24.5, width: 280);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«ҳаракатни камайтириш» — қатлам йўқ, фақат карточкалар', (t) async {
    await pumpAt(t, 10, reduceMotion: true);
    expect(paint, findsNothing);
    expect(find.text('sm'), findsOneWidget);
  });
}
