import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Эга 2026-12-01: «AVA Супермаркет» + саватча устидаги одамчалар анимацияси.
// Эга 2026-12-06: ~30 % пастки (FOOD City) карточка қаторига тушади, ўша қатордан қайтади, қайтаётганларнинг
// ~15 % и тепага чиқиб олади.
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
                child: Column(mainAxisSize: MainAxisSize.min, children: [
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
    // Югуриш, тушиш, қайтиш (сумкалар), тепага чиқиш, гаплар — ҳар бирида кадр чизилади.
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
    for (final offset in [0.0, 4.0, 6.0, 8.0, 10.0, 13.5, 19.5, 24.5, 27.0, 35.0, 45.0, 70.0, 300.0]) {
      await pumpAt(t, offset);
      expect(paint, findsOneWidget, reason: '$offset');
    }
    await pumpAt(t, 24.5, width: 280);
    await t.pumpWidget(const SizedBox());
  });

  // Пиксел текшируви: [lowerHeight] — Супермаркет остидаги майдон (76 — FOOD City карточкаси, кичик — карточка йўқ).
  Future<({int top, int below})> inkAt(WidgetTester t, double offset, {required double lowerHeight}) async {
    const capture = ValueKey('crowd_capture');
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Center(
          child: RepaintBoundary(
            key: capture,
            child: SizedBox(
              width: 360,
              child: HomeCardsCrowdOverlay(
                key: ValueKey('$offset/$lowerHeight'), // ҳар ҳолат — янги вақт
                phrases: phrases,
                debugTimeOffset: offset,
                // min — иловадаги каби контент баландлиги (скролл ичида); max бўлса қатлам 800 px бўлиб қоларди.
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [const SizedBox(height: 76), const SizedBox(height: 10), SizedBox(height: lowerHeight)],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump(); // биринчи tick — вақт = offset
    await t.pump();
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

    final r = (top: inked(0, 76), below: inked(80, image.height));
    image.dispose();
    return r;
  }

  // Модел бўйича: 0-гуруҳда пастки қаторда (ўртада) кимдир турган вақтлар.
  List<double> lowRowTimes() {
    final pr = HomeCrowdProbe(0, width: 360);
    final out = <double>[];
    for (var t = 0.0; t < 60 && out.length < 4; t += 0.25) {
      for (var i = 0; i < pr.count; i++) {
        final s = pr.at(i, t);
        if (s != null && s.row == 'low' && s.x > 40 && s.x < 320) {
          out.add(t - 0.5); // painter: t = time + 0.5
          t += 6;
          break;
        }
      }
    }
    return out;
  }

  testWidgets('эга 2026-12-06: пастки карточка бўлса — одамчалар иккала карточкада чизилади', (t) async {
    final times = lowRowTimes();
    expect(times, hasLength(4));
    for (final offset in times) {
      final ink = await inkAt(t, offset, lowerHeight: 76);
      expect(ink.below, greaterThan(0), reason: '$offset: пастки (FOOD City) карточкада одамчалар бор');
    }
    final ink = await inkAt(t, 13.5, lowerHeight: 76);
    expect(ink.top, greaterThan(0), reason: 'Супермаркет карточкасида ҳам');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('пастки карточка йўқ (Супермаркет остида карточка сиғмайдиган майдон) — ҳеч ким тушмайди', (t) async {
    for (final offset in [...lowRowTimes(), 13.5, 24.5]) {
      final ink = await inkAt(t, offset, lowerHeight: 20);
      expect(ink.below, 0, reason: '$offset: Супермаркет остида ҳеч нарса чизилмайди');
    }
    final ink = await inkAt(t, 13.5, lowerHeight: 20);
    expect(ink.top, greaterThan(0));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«ҳаракатни камайтириш» — қатлам йўқ, фақат карточкалар', (t) async {
    await pumpAt(t, 10, reduceMotion: true);
    expect(paint, findsNothing);
    expect(find.text('sm'), findsOneWidget);
  });

  group('модел (эга 2026-12-06)', () {
    const w = 375.0, top = 73.0, low = 159.0;

    test('тушувчилар — ҳар гуруҳда round(n×0.3) (~30 %), чиқувчилар — пастдан қайтаётганларнинг ~15 %', () {
      var people = 0, down = 0, climbs = 0;
      var lastClimb = 0, maxGap = 0;
      for (var k = 0; k < 2000; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        var d = 0, c = 0;
        for (var i = 0; i < pr.count; i++) {
          if (pr.down(i)) d++;
          if (pr.climbs(i)) {
            c++;
            expect(pr.down(i), isTrue, reason: 'фақат пастдан қайтаётган тепага чиқади');
          }
        }
        expect(d, (pr.count * 0.3).round(), reason: 'гуруҳ $k');
        expect(c, lessThanOrEqualTo(1));
        if (c > 0) {
          maxGap = k - lastClimb > maxGap ? k - lastClimb : maxGap;
          lastClimb = k;
        }
        people += pr.count;
        down += d;
        climbs += c;
      }
      expect(down / people, inInclusiveRange(0.28, 0.34), reason: '$down / $people');
      expect(climbs / down, inInclusiveRange(0.14, 0.16), reason: '$climbs / $down');
      expect(maxGap, lessThanOrEqualTo(6), reason: 'чиқиш узоқ кутдирмайди (гуруҳ ҳар 22 с)');
      // Бошқа экран энида ҳам улушлар ўзгармайди.
      var d2 = 0, n2 = 0;
      for (var k = 0; k < 500; k++) {
        final pr = HomeCrowdProbe(k, width: 320);
        n2 += pr.count;
        for (var i = 0; i < pr.count; i++) {
          if (pr.down(i)) d2++;
        }
      }
      expect(d2 / n2, inInclusiveRange(0.28, 0.34));
    });

    test('тушиш жойлари турлича, усуллар турлича (осилиб / сирпаниб / сакраб)', () {
      final seen = <String>{};
      for (var k = 0; k < 300; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        final xs = <double>[], styles = <String>{};
        for (var i = 0; i < pr.count; i++) {
          if (!pr.down(i)) continue;
          xs.add(pr.dropX(i));
          styles.add(pr.descent(i)!);
          expect(pr.dropX(i), inInclusiveRange(w * 0.12 - 12, w - 30 - 64 + 12), reason: 'гуруҳ $k');
        }
        xs.sort();
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i] - xs[i - 1], greaterThan(12), reason: 'гуруҳ $k: $xs');
        }
        expect(styles.length, xs.length, reason: 'гуруҳ $k: ҳар бири ўз усулида');
        seen.addAll(styles);
      }
      expect(seen, {'hang', 'slide', 'jump'});
    });

    test('ҳар тушувчи пастки қатор чизиғига қўнади ва ўша қатордан қайтади; чиқувчи тепада тугатади', () {
      var checkedClimb = 0;
      for (var k = 0; k < 120; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        for (var i = 0; i < pr.count; i++) {
          if (!pr.down(i)) continue;
          final before = pr.at(i, pr.dropAt(i) - 0.02)!;
          expect((before.act, before.row), ('run', 'top'));
          expect(before.x, closeTo(pr.dropX(i), 3));
          final landing = pr.at(i, pr.landAt(i) - 0.001)!;
          expect(landing.act, 'descend');
          expect(landing.yBottom, closeTo(low, 1.5), reason: 'гуруҳ $k/$i: оёқлар пастки қатор чизиғида');
          final after = pr.at(i, pr.landAt(i) + 0.02)!;
          expect((after.act, after.row), ('run', 'low'));
          final back = pr.at(i, pr.returnAt(i) + 0.05)!;
          expect((back.act, back.row), ('walk', 'low'), reason: 'пастки қатордан қайтади');
          // Қўнгандан кейин — то тепага чиқмагунча — фақат пастки қаторда.
          final until = pr.climbs(i) ? pr.climbAt(i) : pr.doneAt(i);
          for (var t = pr.landAt(i) + 0.01; t < until - 0.01; t += 0.1) {
            final s = pr.at(i, t);
            if (s != null) expect(s.row, 'low', reason: 'гуруҳ $k/$i t=$t');
          }
          if (pr.climbs(i)) {
            checkedClimb++;
            expect(pr.at(i, pr.climbAt(i) + 1)!.act, 'climb');
            final end = pr.at(i, pr.climbEndAt(i) - 0.001)!;
            expect(end.yBottom, closeTo(top, 1.5), reason: 'чиқиш охирида оёқлар Супермаркет қаторида');
            for (var t = pr.climbEndAt(i) + 0.01; t < pr.doneAt(i) - 0.01; t += 0.1) {
              final s = pr.at(i, t)!;
              expect((s.act, s.row), ('walk', 'top'), reason: 'гуруҳ $k/$i t=$t: қайтишни тепада тугатади');
            }
            expect(pr.at(i, pr.doneAt(i) + 0.01), isNull);
          } else {
            expect(pr.at(i, pr.doneAt(i) - 0.05)!.row, 'low');
            expect(pr.at(i, pr.doneAt(i) + 0.01), isNull);
          }
        }
      }
      expect(checkedClimb, greaterThan(10));
    });

    test('70 % — аввалгидек: пастки карточка бўлса ҳам тушмайдиганларнинг ҳаракати ўзгармайди', () {
      for (var k = 0; k < 40; k++) {
        final now = HomeCrowdProbe(k, width: w), old = HomeCrowdProbe(k, width: w, lowerCard: false);
        expect(now.count, old.count);
        for (var i = 0; i < now.count; i++) {
          if (now.down(i)) continue;
          for (var t = 0.0; t < 66; t += 0.2) {
            expect(now.at(i, t), old.at(i, t), reason: 'гуруҳ $k/$i t=$t');
          }
        }
      }
    });

    test('пастки карточка йўқ — ҳеч ким тушмайди, ҳамма Супермаркет қаторида', () {
      for (var k = 0; k < 200; k++) {
        final pr = HomeCrowdProbe(k, width: w, low: top, lowerCard: false);
        for (var i = 0; i < pr.count; i++) {
          expect(pr.down(i), isFalse);
          expect(pr.climbs(i), isFalse);
          for (var t = 0.0; t < 66; t += 0.5) {
            final s = pr.at(i, t);
            if (s != null) expect(s.row, 'top');
          }
        }
      }
    });

    test('ҳеч ким карточкалардан ташқарига чиқмайди, ҳаракат силлиқ (кадрда сакраш йўқ), 66 с ичида тугайди', () {
      for (final width in [320.0, 375.0, 411.0]) {
        for (var k = 0; k < 40; k++) {
          final pr = HomeCrowdProbe(k, width: width);
          for (var i = 0; i < pr.count; i++) {
            expect(pr.doneAt(i), lessThan(3 * 22), reason: 'painter 3 гуруҳни чизади — йўлда йўқолмайди');
            HomeCrowdState? prev;
            for (var t = 0.0; t < pr.doneAt(i) + 0.5; t += 1 / 60) {
              final s = pr.at(i, t);
              if (s != null) {
                final where = '$width гуруҳ $k/$i t=${t.toStringAsFixed(2)} ${s.act}';
                expect(s.yTop, greaterThanOrEqualTo(0), reason: where);
                expect(s.yBottom, lessThanOrEqualTo(low + 3), reason: where);
                expect(s.x, inInclusiveRange(-30, width + 30), reason: where);
                if (s.act == 'descend' || s.act == 'climb') {
                  expect(s.xMin, greaterThanOrEqualTo(0), reason: where);
                  expect(s.xMax, lessThanOrEqualTo(width), reason: where);
                }
                if (prev != null) {
                  expect((s.x - prev.x).abs(), lessThan(10), reason: where);
                  expect((s.yTop - prev.yTop).abs(), lessThan(10), reason: where);
                  expect((s.yBottom - prev.yBottom).abs(), lessThan(10), reason: where);
                }
              }
              prev = s;
            }
          }
        }
      }
    });
  });
}
