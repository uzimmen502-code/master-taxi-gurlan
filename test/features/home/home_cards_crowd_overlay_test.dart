import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  // Эга 2026-12-04 (А вариант): югуриш, сумка билан қайтиш ва гаплар — фақат Супермаркет карточкасида.
  testWidgets('ҳаммаси Супермаркет карточкасида чизилади, саватча карточкаси тоза', (t) async {
    const capture = ValueKey('crowd_capture');
    // 13.5 — фақат қайтаётганлар ва гаплар; 19.5/24.5 — янги гуруҳ югуради, олдингиси қайтади; 70 — бир неча гуруҳ.
    for (final offset in [13.5, 19.5, 24.5, 70.0]) {
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Center(
            child: RepaintBoundary(
              key: capture,
              child: SizedBox(
                width: 360,
                child: HomeCardsCrowdOverlay(
                  key: ValueKey(offset), // ҳар offset — янги ҳолат (вақт шу ердан бошланади)
                  phrases: phrases,
                  debugTimeOffset: offset,
                  child: const Column(children: [SizedBox(height: 76), SizedBox(height: 10), SizedBox(height: 76)]),
                ),
              ),
            ),
          ),
        ),
      ));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 400));
      }
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      final image = (await t.runAsync(() => boundary.toImage()))!;
      final bytes = (await t.runAsync(() => image.toByteData()))!;
      int inked(int fromRow, int toRow) {
        var n = 0;
        for (var y = fromRow; y < toRow; y++) {
          for (var x = 0; x < image.width; x++) {
            if (bytes.getUint8((y * image.width + x) * 4 + 3) > 0) n++;
          }
        }
        return n;
      }

      expect(inked(0, 76), greaterThan(0), reason: '$offset: Супермаркет карточкасида одамчалар бор');
      expect(inked(86, image.height), 0, reason: '$offset: саватча карточкаси устида ҳеч нарса йўқ');
      image.dispose();
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«ҳаракатни камайтириш» — қатлам йўқ, фақат карточкалар', (t) async {
    await pumpAt(t, 10, reduceMotion: true);
    expect(paint, findsNothing);
    expect(find.text('sm'), findsOneWidget);
  });
}
