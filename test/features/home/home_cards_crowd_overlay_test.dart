import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ava_gurlan/features/home/widgets/home_cards_crowd_overlay.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Эга 2026-12-06: ёзув ўлчами гапирувчини танлайди (ёзув экран энидан чиқмаслиги керак) — тестлар иловадаги шрифт
// (Inter) билан.
Future<void> _loadInter() async {
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    inter.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await inter.load();
}

// Эга 2026-12-01: «AVA Супермаркет» + саватча устидаги одамчалар анимацияси.
// Эга 2026-12-06: ~30 % пастки (FOOD City) карточка қаторига тушади, ўша қатордан қайтади, қайтаётганларнинг
// ~15 % и тепага чиқиб олади.
void main() {
  setUpAll(_loadInter);
  const phrases = ['p1', 'p2', 'p3', 'p4', 'p5', 'p6 узун гап икки қаторга бўлиниши мумкин', 'p7'];
  final paint = find.byKey(const ValueKey('home_crowd_overlay_paint'));

  // [offset] `null` — иловадагидек (саҳна [HomeCrowdCallProbe.origin] дан); [name] бўлса — исм билан чақириш.
  Future<void> pumpAt(WidgetTester t, double? offset,
      {bool reduceMotion = false, double width = 360, String name = '', String gender = ''}) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: HomeCardsCrowdOverlay(
                key: ValueKey('$offset/$width/$name'),
                phrases: phrases,
                viewerName: name,
                viewerGender: gender,
                callTexts: (male1: '{name}, ака!', female1: '{name}, опа!', male2: 'Ҳой, {name} ака!', female2: 'Ҳой, {name} опа!', third: 'Сиз ҳам!'),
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
    // Иловадагидек (саҳна бошланиши эни бўйича) — исм билан ва исмсиз, тор ва кенг экран.
    for (final width in [280.0, 343.0, 400.0]) {
      await pumpAt(t, null, width: width);
      await pumpAt(t, null, width: width, name: 'Алишер', gender: 'male');
    }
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

  // Модел бўйича: пастки қаторда (ўртада) кимдир турган вақтлар (эга 2026-12-15: гуруҳда энг кўпи битта тушади —
  // биринчи гуруҳлар бўйлаб; аввал фақат 0-гуруҳ).
  List<double> lowRowTimes() {
    final out = <double>[];
    for (var k = 0; k < 8 && out.length < 4; k++) {
      final pr = HomeCrowdProbe(k, width: 360);
      for (var t = 0.0; t < 40 && out.length < 4; t += 0.25) {
        for (var i = 0; i < pr.count; i++) {
          final s = pr.at(i, t);
          if (s != null && s.row == 'low' && s.x > 40 && s.x < 320) {
            out.add(pr.start + t - 0.5); // painter: t = time + 0.5
            t += 40;
            break;
          }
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

    // Эга 2026-12-15 (B вариант): гуруҳ 2–3 киши — энг кўпи битта тушади (~30 %); тепага чиқиш «камаймасин» — пастдан
    // қайтаётганларнинг 25 % и (аввал 15 %): дақиқасига аввалгидан кам эмас, энг узун оралиқ аввалги 99 с дан ошмайди.
    // Аввал: гуруҳ ҳар 16,5 с, тушувчи 3 / 2, чиқиш эҳтимоли 0,15 × тушувчилар → 0,375 / гуруҳ → 1,36 мин⁻¹.
    test('тушувчилар — гуруҳда энг кўпи 1, ўртача ~30 %; чиқувчилар — 25 %, дақиқасига ≥ 1,36, оралиқ ≤ 99 с', () {
      var people = 0, down = 0, climbs = 0, groupsWithDown = 0;
      var lastClimb = 0, maxGap = 0, lastDown = 0, maxDownGap = 0;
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
        expect(d, lessThanOrEqualTo(1), reason: 'гуруҳ $k: энг кўпи битта тушади');
        expect(c, lessThanOrEqualTo(1));
        if (c > 0) {
          maxGap = k - lastClimb > maxGap ? k - lastClimb : maxGap;
          lastClimb = k;
        }
        if (d > 0) {
          groupsWithDown++;
          maxDownGap = k - lastDown > maxDownGap ? k - lastDown : maxDownGap;
          lastDown = k;
        }
        people += pr.count;
        down += d;
        climbs += c;
      }
      // ignore: avoid_print
      print('crowd shares: down ${(100 * down / people).toStringAsFixed(1)}% of people '
          '(${(100 * groupsWithDown / 2000).toStringAsFixed(1)}% of groups, longest run without $maxDownGap groups), '
          'climb ${(100 * climbs / down).toStringAsFixed(1)}% of down, longest gap between climbs $maxGap groups '
          '(${(maxGap * HomeCrowdCallProbe.groupPeriod).toStringAsFixed(0)} s)');
      final climbsPerMin = climbs / (2000 * HomeCrowdCallProbe.groupPeriod) * 60;
      // ignore: avoid_print
      print('crowd climbs: ${climbsPerMin.toStringAsFixed(2)} per minute (before 1.36)');
      expect(down / people, inInclusiveRange(0.28, 0.32), reason: '$down / $people');
      expect(HomeCrowdCallProbe.climbShare, 0.25);
      expect(climbs / down, inInclusiveRange(0.24, 0.26), reason: '$climbs / $down');
      expect(climbsPerMin, greaterThanOrEqualTo(1.36), reason: 'тепага чиқиш аввалгидан кам эмас');
      expect(maxDownGap, lessThanOrEqualTo(3), reason: 'тушиш узоқ кутдирмайди (гуруҳлар бўйлаб)');
      // Аввал энг узун оралиқ 6 гуруҳ × 16,5 с = 99 с эди — ундан ошмайди.
      expect(maxGap * HomeCrowdCallProbe.groupPeriod, lessThanOrEqualTo(99), reason: 'чиқиш узоқ кутдирмайди');
      // Бошқа экран энида ҳам улушлар ўзгармайди.
      var d2 = 0, n2 = 0;
      for (var k = 0; k < 500; k++) {
        final pr = HomeCrowdProbe(k, width: 320);
        n2 += pr.count;
        for (var i = 0; i < pr.count; i++) {
          if (pr.down(i)) d2++;
        }
      }
      expect(d2 / n2, inInclusiveRange(0.28, 0.32));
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

    test('ҳеч ким карточкалардан ташқарига чиқмайди, ҳаракат силлиқ (кадрда сакраш йўқ), чизиладиган гуруҳлар ичида тугайди', () {
      for (final width in [320.0, 375.0, 411.0]) {
        for (var k = 0; k < 40; k++) {
          final pr = HomeCrowdProbe(k, width: width);
          for (var i = 0; i < pr.count; i++) {
            expect(pr.doneAt(i), lessThan((HomeCrowdCallProbe.groupsBack + 1) * HomeCrowdCallProbe.groupPeriod),
                reason: 'painter шунча гуруҳни чизади — йўлда йўқолмайди');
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

    // Эга 2026-12-15 (B вариант, «одамлар жуда зич»): гуруҳ ҳар 7 с, 2–3 киши, бирга югуради, гуруҳ бўлиб қайтади.
    test('B вариант: гуруҳ ҳар 7 с, 2–3 киши (навбат билан 3 / 2)', () {
      expect(HomeCrowdCallProbe.groupPeriod, 7.0);
      for (var k = 0; k < 500; k++) {
        final pr = HomeCrowdProbe(k, width: w);
        expect(pr.start, closeTo(k * 7.0, 1e-9));
        expect(pr.count, inInclusiveRange(2, 3), reason: 'гуруҳ $k');
        expect(pr.count, k.isEven ? 3 : 2, reason: 'гуруҳ $k');
      }
    });

    test('B вариант: гуруҳ бирга (яқин) югуради — бир-бирини қувиб ўтмайди', () {
      for (final width in [296.0, 343.0, 379.0]) {
        for (var k = 0; k < 300; k++) {
          final pr = HomeCrowdProbe(k, width: width, lowerCard: false);
          for (var t = 0.0; t < 12; t += 0.05) {
            final xs = [for (var i = 0; i < pr.count; i++) pr.at(i, t)];
            for (var i = 1; i < pr.count; i++) {
              final a = xs[i - 1], b = xs[i];
              if (a == null || b == null || a.act != 'run' || b.act != 'run') continue;
              final gap = a.x - b.x; // олдиндаги — олдинги индекс
              expect(gap, greaterThan(0), reason: '$width гуруҳ $k t=$t: қувиб ўтмайди');
              expect(gap, lessThan(60), reason: '$width гуруҳ $k t=$t: бирга, яқин (аввал ҳар ким ўз тезлигида тарқаларди)');
            }
          }
        }
      }
    });

    test('B вариант: гуруҳ ўтиб бўлгач бирга қайтади — 0,6 с оралиқ, тезроғи олдин, тезлик аввалгидан 2 баравар', () {
      // Аввалги қайтиш тезлиги (px/с): кичик сумка 27–33, ўрта 19–24, катта 13–17.
      const old = [(27.0, 33.0), (19.0, 24.0), (13.0, 17.0)];
      for (final width in [296.0, 343.0, 379.0]) {
        for (var k = 0; k < 300; k++) {
          final pr = HomeCrowdProbe(k, width: width, lowerCard: false);
          var crossed = 0.0;
          for (var i = 0; i < pr.count; i++) {
            // Югуриб ўтиб бўлган пайт (ўнг четдан чиқди) — шу пайтгача ҳеч ким қайтмайди.
            var t = 0.0, ran = false;
            for (;; t += 0.01) {
              final run = pr.at(i, t)?.act == 'run';
              if (ran && !run) break;
              ran = ran || run;
            }
            crossed = math.max(crossed, t);
          }
          final rets = [for (var i = 0; i < pr.count; i++) pr.returnAt(i)]..sort();
          expect(rets.first, greaterThanOrEqualTo(crossed - 0.02), reason: '$width гуруҳ $k: ҳамма ўтиб бўлгач');
          expect(rets.first - crossed, lessThan(1.0), reason: '$width гуруҳ $k: кўп кутмайди');
          for (var j = 1; j < rets.length; j++) {
            expect(rets[j] - rets[j - 1], closeTo(HomeCrowdCallProbe.retGap, 1e-9), reason: '$width гуруҳ $k');
          }
          double speed(int i) {
            final t0 = pr.returnAt(i) + 1;
            return pr.at(i, t0)!.x - pr.at(i, t0 + 1)!.x;
          }

          final order = [for (var i = 0; i < pr.count; i++) i]..sort((a, b) => pr.returnAt(a).compareTo(pr.returnAt(b)));
          for (var j = 0; j < order.length; j++) {
            final i = order[j], v = speed(i);
            final (lo, hi) = old[pr.bag(i)];
            expect(v, inInclusiveRange(2 * lo - 1e-6, 2 * hi + 1e-6), reason: '$width гуруҳ $k/$i: сумкага боғлиқ × 2');
            if (j > 0) expect(v, lessThanOrEqualTo(speed(order[j - 1]) + 1e-9), reason: 'тезроғи олдин — қувиб ўтмайди');
          }
        }
      }
    });

    // Эга 2026-12-15 (B вариант; топшириқда «экранда энг кўпи ~5 киши»). Қатлам (иккала карточка) ичида кўринадиган
    // одамлар — 2 соат, 10 кадр/с. Аввал (гуруҳ ҳар 16,5 с, 9–10 / 6–7 киши, секин қайтиш): 29 киши/дақ, экранда 8–12.
    // Ўлчанган: ўртача 3,97 / 4,58 / 5,04; энг кўпи 8 / 8 / 10 (> 6 — кадрларнинг 3,3 / 9,3 / 17,1 % ида): 7 с, 2–3 киши
    // ва 2 × тезликда катта сумкали қайтувчи 343 энида ~13 с кўринади — 3 гуруҳ устма-уст тушади; «энг кўпи 5» шу
    // параметрлар билан бўлмайди (ҳисобот — эга қарори керак). Регрессия чегаралари — ўлчанган қийматлар.
    test('B вариант: дақиқасига 21,4 киши; экрандаги одамлар сони (2 соат, 10 кадр/с)', () {
      const period = HomeCrowdCallProbe.groupPeriod, back = HomeCrowdCallProbe.groupsBack;
      for (final (width, maxOnScreen, avgOnScreen) in [(296.0, 8, 4.0), (343.0, 8, 4.6), (379.0, 10, 5.1)]) {
        final probes = <int, HomeCrowdProbe>{};
        HomeCrowdProbe probe(int k) => probes.putIfAbsent(k, () => HomeCrowdProbe(k, width: width));
        var people = 0;
        for (var k = 0; k < 400; k++) {
          people += probe(k).count;
        }
        final hist = List.filled(20, 0);
        var frames = 0, sum = 0, most = 0;
        for (var f = 0; f < 2 * 3600 * 10; f++) {
          final t = (back + 2) * period + f / 10;
          final kNow = (t / period).floor();
          var n = 0;
          for (var k = kNow - back; k <= kNow; k++) {
            final pr = probe(k);
            for (var i = 0; i < pr.count; i++) {
              final s = pr.at(i, t - pr.start);
              if (s != null && s.x > 0 && s.x < width) n++;
            }
          }
          // Чизиладиган гуруҳлардан олдингилари карточкада йўқ (painter уларни чизмайди).
          final old = probe(kNow - back - 1);
          for (var i = 0; i < old.count; i++) {
            expect(old.at(i, t - old.start), isNull, reason: '$width t=$t');
          }
          frames++;
          sum += n;
          hist[n]++;
          most = math.max(most, n);
        }
        final perMin = people / (400 * period) * 60;
        String pct(int from) => (100 * hist.skip(from).fold(0, (a, b) => a + b) / frames).toStringAsFixed(2);
        // ignore: avoid_print
        print('crowd on screen w=$width: ${perMin.toStringAsFixed(1)} people/min (before 29.1), '
            'avg ${(sum / frames).toStringAsFixed(2)}, max $most, >5 in ${pct(6)}% of frames, >6 in ${pct(7)}%, '
            '>7 in ${pct(8)}%; histogram ${[for (var n = 0; n <= most; n++) '$n:${(100 * hist[n] / frames).toStringAsFixed(1)}%'].join(' ')}');
        expect(perMin, closeTo(2.5 / 7 * 60, 0.05), reason: '21,4 киши/дақ');
        expect(sum / frames, lessThanOrEqualTo(avgOnScreen), reason: 'ўртача');
        expect(most, lessThanOrEqualTo(maxOnScreen), reason: 'энг кўпи');
      }
    });
  });

  // Эга 2026-12-06: уч киши кетма-кет (0,0 / 0,5 / 1,0 с) фойдаланувчини исми билан чақиради; гаплар оддий гапдек
  // (пуфаксиз) ўз одамининг тепасидан чиқиб кўтарилади, катталашади ва у билан бирга юради; гапирувчи ёзуви энг катта
  // ўлчамида ҳам экран энидан чиқмайдиган пайтда танланади (оддий гапларда ҳам).
  group('исм билан чақириш (эга 2026-12-06)', () {
    Map<String, dynamic> lang(String l) =>
        jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    HomeCrowdCallTexts texts(String l) {
      final m = lang(l);
      return (
        male1: m['home_crowd_call_1m'] as String,
        female1: m['home_crowd_call_1f'] as String,
        male2: m['home_crowd_call_2m'] as String,
        female2: m['home_crowd_call_2f'] as String,
        third: m['home_crowd_call_3'] as String,
      );
    }

    List<String> phrasesOf(String l) => [for (var i = 1; i <= 7; i++) lang(l)['home_crowd_p$i'] as String];

    test('исм — биринчи сўз, 14 белгидан узуни «…» билан', () {
      expect(homeCrowdFirstName('  Алишер  Каримов '), 'Алишер');
      expect(homeCrowdFirstName('Малика'), 'Малика');
      expect(homeCrowdFirstName(''), '');
      expect(homeCrowdFirstName('   '), '');
      expect(homeCrowdFirstName('Абдураҳмонбекжон Ака'), 'Абдураҳмонбек…');
      expect(homeCrowdFirstName('Абдураҳмонбекжон').characters.length, 14);
      expect(homeCrowdFirstName('Абдураҳмонбек'), 'Абдураҳмонбек', reason: '13 белги — қисқартирилмайди');
    });

    test('эркак / аёл матнлари — 3 тилда (эга жадвали)', () {
      final want = {
        'uz_Cyrl': (
          m: ['Алишер, ака!', 'Ҳой, Алишер ака!', 'Сиз ҳам буюртма беринг!'],
          f: ['Малика, опа!', 'Ҳой, Малика опа!', 'Сиз ҳам буюртма беринг!'],
        ),
        'uz_Latn': (
          m: ['Алишер, aka!', 'Hoy, Алишер aka!', 'Siz ham buyurtma bering!'],
          f: ['Малика, opa!', 'Hoy, Малика opa!', 'Siz ham buyurtma bering!'],
        ),
        'ru': (
          m: ['Алишер-ака!', 'Эй, Алишер-ака!', 'Закажите и вы!'],
          f: ['Малика-опа!', 'Эй, Малика-опа!', 'Закажите и вы!'],
        ),
      };
      for (final e in want.entries) {
        final t = texts(e.key);
        expect(homeCrowdCallLines(name: 'Алишер Каримов', gender: 'male', texts: t), e.value.m, reason: e.key);
        expect(homeCrowdCallLines(name: 'Малика', gender: 'female', texts: t), e.value.f, reason: e.key);
        expect(homeCrowdCallLines(name: 'Малика', gender: ' Female ', texts: t), e.value.f, reason: e.key);
      }
    });

    test('исм бўш ёки жинс номаълум — кетма-кетлик йўқ', () {
      final t = texts('uz_Cyrl');
      expect(homeCrowdCallLines(name: '', gender: 'male', texts: t), isNull);
      expect(homeCrowdCallLines(name: '   ', gender: 'female', texts: t), isNull);
      expect(homeCrowdCallLines(name: 'Алишер', gender: '', texts: t), isNull);
      expect(homeCrowdCallLines(name: 'Алишер', gender: 'unknown', texts: t), isNull);
      expect(homeCrowdCallLines(name: 'Алишер', gender: 'male', texts: null), isNull);
    });

    // Иловадагидек: карточкалар эни 343 (375 dp − 2 × 16) ва бошқа экранлар; uz_Cyrl матнлари, Inter шрифти,
    // «Алишер» (эркак); пастки (FOOD City) карточка бор. Зондлар шрифт юклангандан кейин (биринчи ишлатилганда) қурилади.
    // Эга 2026-12-07 («барча гаплар ўқиладиган даражада катта», 20 px, энг ками 0,85; чақириш гаплари 1,5 с оралиқда):
    // ёзув катталашгани учун тор экранда гапирувчи камроқ. Дақиқасига чақиришлар, энг узун оралиқ ва 2,5 с улуши —
    // ўлчангандан (1,88 / 2,65 / 2,76 / 2,95 мин⁻¹; 7,95 / 6,75 / 3,10 / 2,50 с; 85,8 / 99,0 / 99,4 / 100 %) бир оз
    // ёмон (регрессия чегараси; 296 — 328 dp экран, 328 — 360 dp экран).
    // Эга 2026-12-08: чақириш гаплари 2,75 с оралиқда (2,5–3 с) — кетма-кетлик узайди, дақиқасига чақириш табиий
    // камаяди. Қайта ўлчанган: 1,35 / 1,98 / 2,15 / 2,45 мин⁻¹; 8,95 / 3,70 / 2,55 / 2,55 с; 90,3 / 98,7 / 99,8 / 99,9 % (исм йўқ режа ўзгармаган — чегаралар иккаласига умумий).
    // Эга 2026-12-08 («одамлар сони 40 та бўлсин», гуруҳ ҳар 16,5 с): одам камайди — гапирувчи ва мос уч киши камроқ,
    // тор экранда оралиқлар узаяди. Қайта ўлчанган (исм бор / йўқ): 0,63 / 1,15 / 1,40 / 1,68 мин⁻¹;
    // 10,85 / 6,10 / 5,50 / 2,60 с; 75,8 / 94,5 / 97,6 / 99,8 %.
    // Эга 2026-12-14 («матнлар кўпроқ бўлсин»): оддий гап ёзуви одам четга яқин бўлса чет олдида тўхтаб туради
    // ([_fitFollow]) — карточкадаги ҳар қайтаётган гапира олади. Қайта ўлчанган: 0,76 / 1,23 / 1,50 / 1,71 мин⁻¹;
    // энг узун оралиқ ҳамма энда 2,50 с; ≤ 2,5 с — 100 %.
    // Эга 2026-12-15 (B вариант: гуруҳ ҳар 7 с, 2–3 киши, 2 × тезликда қайтиш; кўриб чиқиб: «ёзувлар исталган
    // одамчадан чиқсин», оралиқ аввалгидек ~2 с; чақиришни исталган одам(лар) айтсин, кетма-кетлик ва оралиқ
    // сақланган ҳолда, дақиқасига аввалгидан кам эмас). Қайтиш 2 × тез — гапирувчи гапнинг ярмида карточкада бўлса етарли
    // (_sayStay), қайтаётганлардан ҳеч ким бўлмаса — югураётган айтади. Қайта ўлчанган (2 соат; исм бор / йўқ):
    // чақириш 1,07 / 1,52 / 1,69 / 2,16 мин⁻¹ (аввал 0,76 / 1,23 / 1,50 / 1,71); оралиқ ўртачаси 2,00 с; энг узуни
    // 6,70 / 6,75 / 6,75 / 5,70 с; ≤ 2,5 с — 82,4 / 87,0 / 91,0 / 94,7 %. Регрессия чегаралари бир оз ёмонроқ.
    for (final (w, minCallsPerMin, maxGapLimit, share25) in [
      (296.0, 1.0, 7.0, 0.80),
      (328.0, 1.45, 7.0, 0.85),
      (343.0, 1.6, 7.0, 0.89),
      (379.0, 2.05, 6.0, 0.93),
    ]) {
      late final real = phrasesOf('uz_Cyrl');
      late final lines = homeCrowdCallLines(name: 'Алишер', gender: 'male', texts: texts('uz_Cyrl'));
      late final pr = HomeCrowdCallProbe(width: w, phrases: real, callLines: lines, fontFamily: 'Inter');
      late final nn = HomeCrowdCallProbe(width: w, phrases: real, fontFamily: 'Inter'); // исм йўқ
      late final o = pr.origin;
      late final talk2 = pr.talk(o + 120); // кўрингандан 2 дақиқа
      late final talkLong = pr.talk(o + 2 * 3600); // 2 соат
      late final calls = pr.calls(o + 2 * 3600);
      final probes = <int, HomeCrowdProbe>{};
      HomeCrowdProbe probe(int k) => probes.putIfAbsent(k, () => HomeCrowdProbe(k, width: w));
      HomeCrowdState? stateOf(int k, int i, double t) => probe(k).at(i, t - probe(k).start);

      test('$w: биринчи навбат кўрингандан 1,0 с да (343 / 379 — чақириш, сумка билан қайтаётганлар); саҳна давом '
          'этаётган', () {
        expect(pr.firstCallFrom - o, closeTo(HomeCrowdCallProbe.first, 1e-9));
        final first = talk2.first;
        if (w >= 343) expect(first.kind, 'call', reason: 'биринчи чақириш 1 с да');
        if (first.kind == 'call') {
          expect(first.at - o, inInclusiveRange(1.0, 1.5));
          expect(first.dir, -1, reason: 'энг кўп кўриладиган биринчи чақириш — секин юрадиганлардан');
        } else {
          // Тор экранда чақира оладиган етакчи кам: 0,5 с ичида йўқ — шу навбатда оддий гап.
          for (var j = 0; j * HomeCrowdCallProbe.scan <= HomeCrowdCallProbe.slack + 1e-9; j++) {
            expect(pr.callAt(pr.firstCallFrom + j * HomeCrowdCallProbe.scan), isFalse);
          }
        }
        // Кўринган пайтда Супермаркет қаторида югураётганлар ҳам, сумка билан қайтаётганлар ҳам бор.
        var run = 0, ret = 0;
        final kNow = (o / HomeCrowdCallProbe.groupPeriod).floor();
        for (var k = kNow - HomeCrowdCallProbe.groupsBack; k <= kNow; k++) {
          for (var i = 0; i < probe(k).count; i++) {
            final s = stateOf(k, i, o);
            if (s == null || s.row != 'top' || s.x < 0 || s.x > w) continue;
            if (s.act == 'run') run++;
            if (s.act == 'walk') ret++;
          }
        }
        expect(run, greaterThan(0), reason: 'югураётганлар');
        // Эга 2026-12-15: гуруҳ 2–3 киши — камида бир қайтаётган гуруҳ (аввал 3 киши).
        expect(ret, greaterThanOrEqualTo(2), reason: 'сумка билан қайтаётганлар');
      });

      // Эга 2026-12-07 (етакчи қарори). Ҳар воқеа қоида бўйича (тестда мустақил текширилади): навбат [s] — олдингиси
      // тугагач 2 с; воқеа навбатдан кейин. Чақириш — фақат чақириш навбатида (олдинги воқеа оддий гап) ва шу пайтда
      // мос уч киши бор, ёзувлари 0,6 дан кичраймайди. Оддий гап — қатъий тартиб (p1..p7), ёзув улуши — шу пайтдаги
      // энг яхши гапирувчиники, 0,6 дан кичик эмас. Навбатдан 1 с дан кейин бошланса — ундан олдин (1 с дан кейин) гапни
      // айта оладиган одам ҳам, (чақириш навбатида) мос уч киши ҳам йўқ эди.
      ({
        int calls,
        int slots,
        int fallback,
        int silent,
        int phrases,
        int full,
        double minF,
        double maxGap,
        List<double> gaps,
        Set<int> said
      }) check(HomeCrowdCallProbe cp, List<HomeCrowdTalk> ev) {
        const scan = HomeCrowdCallProbe.scan, gap = HomeCrowdCallProbe.gap, floor = HomeCrowdCallProbe.fitFloor;
        const look = 20; // 1 с
        var n = 0, calls = 0, slots = 0, fallback = 0, silent = 0, phrases = 0, full = 0;
        var maxGap = 0.0, minF = 1.0;
        final said = <int>{}, gaps = <double>[];
        bool canPhrase(double t) => (cp.bestFactor(t, n) ?? 0) >= floor;
        for (var i = 0; i < ev.length; i++) {
          final e = ev[i];
          final s = i == 0 ? cp.firstCallFrom : ev[i - 1].end + gap;
          final callSlot = i == 0 || ev[i - 1].kind != 'call';
          double at(int j) => s + j * scan;
          if (callSlot) slots++;
          if (e.kind == 'silent') {
            silent++;
            continue;
          }
          final j = ((e.at - s) / scan).round();
          expect(e.at, closeTo(at(j), 1e-9), reason: '$i');
          expect(j, greaterThanOrEqualTo(0), reason: '$i');
          if (i > 0) {
            final g = e.at - ev[i - 1].end;
            gaps.add(g);
            maxGap = math.max(maxGap, g);
          }
          for (var q = look + 1; q < j; q++) {
            if (callSlot) expect(cp.callAt(at(q)), isFalse, reason: '$i/$q: чақира оладиганлар бор эди');
            expect(canPhrase(at(q)), isFalse, reason: '$i/$q: гапирувчи бор эди');
          }
          if (e.kind == 'call') {
            expect(callSlot, isTrue, reason: '$i: чақиришдан кейин оддий гап');
            expect(cp.callAt(e.at), isTrue);
            for (final f in e.scales) {
              expect(f, inInclusiveRange(floor - 1e-12, 1.0), reason: '$i');
              minF = math.min(minF, f);
            }
            calls++;
            continue;
          }
          if (callSlot) fallback++;
          expect(e.phrase, n, reason: '$i: қатъий тартиб');
          final f = e.scales.single;
          expect(f, closeTo(cp.bestFactor(e.at, n)!, 1e-9), reason: '$i: энг яхши гапирувчи');
          expect(f, inInclusiveRange(floor - 1e-12, 1.0), reason: '$i');
          if (f > 1 - 1e-9) full++;
          minF = math.min(minF, f);
          phrases++;
          said.add(e.phrase);
          n = (n + 1) % 7;
        }
        return (
          calls: calls,
          slots: slots,
          fallback: fallback,
          silent: silent,
          phrases: phrases,
          full: full,
          minF: minF,
          maxGap: maxGap,
          gaps: gaps,
          said: said,
        );
      }
      // Эга 2026-12-07: исм бор режа ва исм йўқ режа (фақат оддий гаплар) — иккаласи ҳам шу қоида билан. Мақсад
      // (эга): энг узун оралиқ ≤ 3 с, оралиқларнинг ≥ 95 % и ≤ 2,5 с, гапларнинг 100 % и айтилади.
      for (final named in [true, false]) {
        final label = named ? 'name' : 'no-name';
        test('$w $label: 2 дақиқа ва 2 соат — навбатма-навбат, p1..p7 қатъий тартиб, 100 % айтилади, ёзув ≥ 0,85; '
            'оралиқлар кўпи ≤ 2,5 с, ўртачаси 2–3 с, энг узуни чегарада', () {
          final cp = named ? pr : nn;
          final e2 = named ? talk2 : nn.talk(nn.origin + 120), el = named ? talkLong : nn.talk(nn.origin + 2 * 3600);
          final r2 = check(cp, e2), rl = check(cp, el);
          String pct(List<double> g, double lim) =>
              (100 * g.where((x) => x <= lim + 1e-9).length / g.length).toStringAsFixed(1);
          for (final (name, r, minutes, items) in [('2 min', r2, 2.0, e2.length), ('2 h', rl, 120.0, el.length)]) {
            final sorted = [...r.gaps]..sort();
            // ignore: avoid_print
            print('crowd talk w=$w $label $name: items=$items calls=${r.calls} '
                '(${(r.calls / minutes).toStringAsFixed(2)}/min) silent=${r.silent} phrases=${r.phrases} '
                'full-size=${(100 * r.full / math.max(1, r.phrases)).toStringAsFixed(0)}% '
                'minScale=${r.minF.toStringAsFixed(2)} gaps<=2.5s=${pct(r.gaps, 2.5)}% <=3s=${pct(r.gaps, 3)}% '
                '<=5s=${pct(r.gaps, 5)}% (${(items / minutes).toStringAsFixed(2)} texts/min) '
                'median=${sorted[sorted.length ~/ 2].toStringAsFixed(2)} max=${r.maxGap.toStringAsFixed(2)} s '
                'said=${(r.said.toList()..sort()).map((p) => p + 1).join(',')}');
          }
          for (final r in [r2, rl]) {
            expect(r.silent, 0, reason: 'жим навбат йўқ — ҳар гап айтилади');
            expect(r.gaps.every((g) => g >= HomeCrowdCallProbe.gap - 1e-9), isTrue, reason: 'устма-уст эмас');
            expect(r.maxGap, lessThanOrEqualTo(maxGapLimit + 1e-9), reason: 'энг узун оралиқ');
          }
          expect(rl.said, hasLength(7), reason: '7 гапнинг ҳаммаси айтилади');
          expect(rl.gaps.where((g) => g <= 2.5 + 1e-9).length / rl.gaps.length, greaterThanOrEqualTo(share25),
              reason: 'оралиқларнинг кўпи ≤ 2,5 с');
          final sorted = [...rl.gaps]..sort();
          expect(sorted[sorted.length ~/ 2], inInclusiveRange(2.0, 3.0), reason: 'оралиқ ўртачаси 2–3 с');
          if (named) {
            expect(rl.calls / 120, greaterThanOrEqualTo(minCallsPerMin), reason: 'дақиқасига чақириш');
            // Эга 2026-12-15: аввалгидан (16,5 с, 9–10 / 6–7 киши) кам эмас.
            final before = {296.0: 0.76, 328.0: 1.23, 343.0: 1.50, 379.0: 1.71}[w]!;
            expect(rl.calls / 120, greaterThanOrEqualTo(before), reason: 'аввалгидан кам эмас');
            expect(calls.where((c) => c.dir > 0), isEmpty,
                reason: 'югурувчи 4,4 с да карточка энидан узоқ югуради — учинчи гап сиғмайди');
          } else {
            expect(rl.calls, 0);
          }
        });
      }

      // Эга 2026-12-08: ҳар гап кейингиси чиққунча (2,75 с; аввал 1,5) тўлиқ кўринади, алмашишда 0,25 с хиралашади.
      // Эга 2026-12-15: чақиришни исталган одам(лар) айтади — кетма-кетлик ва оралиқ сақланган ҳолда.
      test('$w: чақириш гаплари оддий гапдек — 0,0 / 2,75 / 5,5 с да гапирувчининг тепасидан чиқиб кўтарилади ва '
          'катталашади, кейингиси чиққунча тўлиқ; исталган одам(лар) айтади', () {
        expect(calls.length, greaterThan(20));
        const fade = HomeCrowdCallProbe.fade, life = HomeCrowdCallProbe.phraseLife, step = HomeCrowdCallProbe.step;
        expect(step, 2.75);
        for (final c in calls.take(25)) {
          List<HomeCrowdLine> at(double u) => pr.lines(c.at + u);
          HomeCrowdLine? line(double u, int j) {
            for (final l in at(u)) {
              if (l.line == j) return l;
            }
            return null;
          }

          double? alpha(double u, int j) => line(u, j)?.alpha;

          expect(alpha(-0.01, 0), isNull, reason: '${c.at}');
          expect(alpha(0.01, 0), greaterThan(0));
          expect(alpha(0.36, 0), 1.0, reason: 'оддий гапдек — 0,35 с да тўлиқ');
          expect(alpha(step - 0.01, 0), 1.0, reason: '1-гап 2-гап чиққунча тўлиқ');
          expect(alpha(step - 0.01, 1), isNull, reason: '2-гап 1,5 с да');
          expect(alpha(step + 0.01, 1), greaterThan(0));
          // Эга 2026-12-08: 1–2-гап ҳам эрта хиралашмайди — 3-гапдек охиригача катталашиб шифт остида эрийди.
          expect(alpha(step + 0.05, 0), 1.0, reason: '2-гап чиқди — 1-гап тўлиқ кўтарилишда давом этади');
          expect(alpha(3.55, 0), 1.0, reason: '1-гап шифт остигача тўлиқ');
          expect(alpha(4.2, 0)!, lessThan(0.5), reason: '1-гап шифт остида эрияпти');
          expect(alpha(life + 0.01, 0), isNull, reason: '1-гап тугади');
          expect(alpha(step + 0.37, 1), 1.0);
          expect(alpha(2 * step - 0.01, 1), 1.0, reason: '2-гап 3-гап чиққунча тўлиқ');
          expect(alpha(2 * step - 0.01, 2), isNull, reason: '3-гап 5,5 с да');
          expect(alpha(2 * step + 0.01, 2), greaterThan(0));
          expect(alpha(2 * step + 0.05, 1), 1.0, reason: '3-гап чиқди — 2-гап тўлиқ кўтарилишда давом этади');
          expect(alpha(step + 4.2, 1)!, lessThan(0.5), reason: '2-гап шифт остида эрияпти');
          expect(alpha(step + life + 0.01, 1), isNull);
          expect(alpha(2 * step + 0.37, 2), 1.0);
          expect(alpha(2 * step + 3.55, 2), 1.0, reason: '3-гап шифт остигача тўлиқ');
          expect(alpha(2 * step + 4.2, 2)!, lessThan(0.5), reason: 'шифт остида эрияпти');
          expect(at(HomeCrowdCallProbe.length + 0.01), isEmpty, reason: 'кетма-кетлик тугади');

          // Оддий гап эгри чизиғи: катталик 0,42 → 1,10 (гап бошидан чизиқли), тинмай кўтарилади — хиралашаётганда ҳам.
          for (var j = 0; j < 3; j++) {
            HomeCrowdLine? prev;
            var seen = 0;
            for (var u = step * j + 0.01; u < step * j + life; u += 1 / 30) {
              final l = line(u, j);
              if (l == null) continue;
              seen++;
              final p = (u - step * j) / life;
              expect(l.progress, closeTo(p, 1e-9));
              expect(l.factor, inInclusiveRange(HomeCrowdCallProbe.fitFloor, 1.0));
              expect(l.scale, closeTo(l.factor * (0.42 + 0.68 * p), 1e-9), reason: 'оддий гап катталиги');
              if (prev != null) {
                expect(l.scale, greaterThan(prev.scale));
                expect(l.y, lessThan(prev.y), reason: 'кўтарилади');
              }
              prev = l;
            }
            expect(seen, greaterThan(120), reason: '$j');
          }

          // Ҳар кадрда: ўз гапирувчиси (Супермаркет қаторида, сумка билан қайтаётган, карточка ичида) устида, у билан
          // юради; одам четга яқинлашса ёзув чет олдида тўхтаб туради (эга 2026-12-15 дан чақиришда ҳам — оддий
          // гапдек); ёзув экранда; гапираётган фойдаланувчига юзланган (3-гапда — 1,6 с).
          expect(c.dir, -1, reason: 'сумка билан қайтаётганлар');
          // Гапни тугатган одам яна гапирмайди (А, Б, А — йўқ).
          expect(c.speakers[0] == c.speakers[2] && c.speakers[0] != c.speakers[1], isFalse, reason: '${c.speakers}');
          for (var u = 0.0; u < HomeCrowdCallProbe.length; u += 1 / 30) {
            for (final l in at(u)) {
              final (k, i) = c.speakers[l.line];
              expect((l.group, l.person), (k, i));
              final s = stateOf(k, i, c.at + u);
              // Эга 2026-12-15: гапирувчи гапнинг [sayStay] қисмида карточка ичида; кейин чиқиб кетиши мумкин.
              if (l.progress <= HomeCrowdCallProbe.sayStay) {
                expect((s!.act, s.row), ('walk', 'top'), reason: 'Супермаркет қаторида, сумка билан қайтаётган');
                expect(s.x, inInclusiveRange(HomeCrowdCallProbe.sayEdge - 1e-6, w - HomeCrowdCallProbe.sayEdge + 1e-6),
                    reason: 'гапирувчи карточка ичида');
              }
              if (s != null) expect(l.speakerX, closeTo(s.x, 1e-6), reason: 'гап ўз одами билан юради');
              // Эга 2026-12-07: ёзув ҳар кадрда (шу пайтдаги ўлчамида; охирида — энг каттасида) экранда.
              final room = math.min(l.x - l.half, w - l.x - l.half);
              expect(room, greaterThanOrEqualTo(-1e-9), reason: 'ёзув экранда');
              if ((l.x - l.speakerX).abs() > 1e-9) expect(room, closeTo(0, 1e-6), reason: 'фақат чет олдида сурилади');
              expect(l.front, u - step * l.line < (l.line < 2 ? step + fade / 2 : 1.725), reason: '${l.line} $u');
            }
          }

          // Кетма-кет гапни бошқа одам айтса — аввалги уч киши қоидаси: кейингиси орқада, гап ўтаётганда оралиқ
          // 10–90 px, ўша пайтда ораларида Супермаркет қаторида бошқа ҳеч ким йўқ, охиригача қувиб ўтмайди.
          for (var j = 0; j < 2; j++) {
            if (c.speakers[j] == c.speakers[j + 1]) continue;
            double x(int line, double u) => stateOf(c.speakers[line].$1, c.speakers[line].$2, c.at + u)?.x ?? double.nan;
            for (final u in [(j + 1) * step, (j + 1) * step + fade]) {
              final d = x(j + 1, u) - x(j, u);
              if (d.isNaN) continue; // олдингиси карточкадан чиқиб кетган (гапнинг [sayStay] қисмидан кейин)
              expect(d, inInclusiveRange(HomeCrowdCallProbe.minGap - 1e-9, HomeCrowdCallProbe.maxGap + 1e-9),
                  reason: '${c.at} $j/$u');
            }
            final u0 = (j + 1) * step, lo = x(j, u0), hi = x(j + 1, u0);
            if (lo.isNaN) continue;
            final kNow = ((c.at + u0) / HomeCrowdCallProbe.groupPeriod).floor();
            final between = [
              for (var k = kNow - HomeCrowdCallProbe.groupsBack; k <= kNow; k++)
                for (var i = 0; i < probe(k).count; i++)
                  if (!c.speakers.contains((k, i)))
                    if (stateOf(k, i, c.at + u0) case final s? when s.row == 'top' || s.act == 'descend' || s.act == 'climb')
                      if (s.x > lo && s.x < hi) s.x,
            ];
            expect(between, isEmpty, reason: '${c.at} $j: ёнма-ён');
            final a = stateOf(c.speakers[j].$1, c.speakers[j].$2, c.at + HomeCrowdCallProbe.length);
            final b = stateOf(c.speakers[j + 1].$1, c.speakers[j + 1].$2, c.at + HomeCrowdCallProbe.length);
            if (a != null && b != null && a.act == 'walk' && b.act == 'walk' && a.row == 'top' && b.row == 'top') {
              expect(b.x - a.x, greaterThan(0), reason: '${c.at}: қувиб ўтмайди');
            }
          }
        }
      });

      // Эга 2026-12-15 («битта одамча айтиши шарт ва қоида бўлмасин, истаган одамча айтсин»): 2 соатда чақиришлар
      // турли сондаги одамлар билан (бир, икки, уч киши) — битта одамга боғланмаган; оралиқ ва кетма-кетлик ўша.
      test('$w: чақириш битта одамга боғланмаган — 2 соатда 2–3 киши айтганлари бор; вақтлари 0 / 2,75 / 5,5 с', () {
        const step = HomeCrowdCallProbe.step;
        expect(step, 2.75);
        expect(HomeCrowdCallProbe.length, closeTo(2 * 2.75 + 4.4, 1e-9));
        final bySize = <int, int>{};
        for (final c in calls) {
          final n = c.speakers.toSet().length;
          bySize[n] = (bySize[n] ?? 0) + 1;
          // Гаплар айнан 0 / 2,75 / 5,5 с да бошланади.
          final ls = [for (final u in [0.01, step + 0.01, 2 * step + 0.01]) pr.lines(c.at + u)];
          expect(ls[0].map((l) => l.line), [0]);
          expect(ls[1].map((l) => l.line).toSet(), {0, 1});
          expect(ls[2].map((l) => l.line).toSet(), {1, 2});
          expect(pr.lines(c.at + step - 0.01).map((l) => l.line), [0]);
          expect(pr.lines(c.at + 2 * step - 0.01).map((l) => l.line), [1]); // 1-гап 4,4 с да шифт остида эриди
        }
        // ignore: avoid_print
        print('crowd calls w=$w: ${calls.length} in 2 h by 1 / 2 / 3 people: '
            '${bySize[1] ?? 0} / ${bySize[2] ?? 0} / ${bySize[3] ?? 0}');
        expect((bySize[2] ?? 0) + (bySize[3] ?? 0), greaterThan(0), reason: 'бир нечта одам ҳам айтади');
      });

      // Эга 2026-12-07: исм бор ва исм йўқ режа — 2 соат, ҳар кадр (30/с).
      for (final named in [true, false]) {
        final label = named ? 'name' : 'no-name';
        test('$w $label: 2 соат, ҳар кадр (30/с) — ҳар ёзув ўз одами устида (Супермаркет ёки пастки қатор), у билан '
            'юради ва ҳар кадрда (охирида — энг катта ўлчамида) карточка энидан чиқмайди (сиғмаса — кичрайтирилган, ≥ 0,85)', () {
          final cp = named ? pr : nn;
          final bad = <String>[];
          var shown = 0, fullFrames = 0, lowFrames = 0, badCount = 0;
          var closest = double.infinity, minFactor = 1.0;
          var phraseFrames = 0, shiftedFrames = 0, farFrames = 0, maxShift = 0.0;
          var multi = 0, twoSpeakers = 0, starting = 0, goneFrames = 0;
          for (var f = 0; f < 2 * 3600 * 30; f++) {
            final t = cp.origin + f / 30;
            final ls = cp.lines(t);
            // Эга 2026-12-15: бир вақтда битта воқеа (битта оддий гап ёки битта чақириш); чақириш ичида гаплар навбат
            // билан бошланади — янги бошланган (кейингиси ҳали чиқмаган) гап энг кўпи битта: бир пайтда бир киши гапиради.
            // (Эга 2026-12-08 қоидаси — олдинги гап шифтгача кўтарилади — шунинг учун чақиришда 1,65 с икки ёзув кўринади.)
            final phrases = ls.where((l) => l.kind == 'phrase').length, callLines = ls.where((l) => l.kind == 'call');
            if (phrases > 1 || (phrases == 1 && callLines.isNotEmpty) || callLines.map((l) => l.line).toSet().length < callLines.length) {
              multi++;
            }
            if (ls.where((l) => l.progress < HomeCrowdCallProbe.step / HomeCrowdCallProbe.phraseLife - 1e-6).length > 1) {
              starting++;
            }
            if (ls.map((l) => (l.group, l.person)).toSet().length > 1) twoSpeakers++;
            for (final l in ls) {
              shown++;
              final s = stateOf(l.group, l.person, t);
              // Эга 2026-12-07: шу пайтдаги ўлчамида (ёзув ва одам чизиқли ўзгаради; охирида энг каттаси).
              final room = math.min(l.x - l.half, w - l.x - l.half);
              if (room < closest) closest = room;
              if (l.factor < minFactor) minFactor = l.factor;
              if (l.factor > 1 - 1e-9) fullFrames++;
              if (l.row == 'low') lowFrames++;
              // Эга 2026-12-14 («матнлар кўпроқ бўлсин»): оддий гап ёзуви одам устида, одам четга яқин бўлса — чет олдида
              // тўхтаб туради (карточка ичида, [room] ≥ 0); эга 2026-12-15 дан чақириш гаплари ҳам. Эга 2026-12-15:
              // гапирувчи гапнинг [sayStay] қисмида карточка ичида, кейин чиқиб кетиши мумкин (ёзув чет олдида).
              final shift = (l.x - l.speakerX).abs();
              phraseFrames++;
              if (shift > 1e-9) shiftedFrames++;
              if (shift > 40) farFrames++;
              if (s == null || s.x < 0 || s.x > w) goneFrames++;
              maxShift = math.max(maxShift, shift);
              final early = l.progress <= HomeCrowdCallProbe.sayStay;
              if ((early && s == null) ||
                  (early &&
                      (s!.x < HomeCrowdCallProbe.sayEdge - 1e-6 || s.x > w - HomeCrowdCallProbe.sayEdge + 1e-6)) ||
                  (s != null && s.row != l.row) ||
                  (s != null && (s.x - l.speakerX).abs() > 1e-6) ||
                  (shift > 1e-9 && room > 1e-6) ||
                  room < -1e-9 ||
                  l.half > l.maxHalf + 1e-9 ||
                  l.factor < HomeCrowdCallProbe.fitFloor - 1e-12 ||
                  l.factor > 1) {
                badCount++;
                if (bad.length < 5) {
                  bad.add('t=${t.toStringAsFixed(2)} ${l.kind}${l.line} x=${l.x} speaker=${s?.x} room=$room');
                }
              }
            }
          }
          // ignore: avoid_print
          print('crowd frames w=$w $label: $shown text frames, off-speaker/outside=$badCount, closest to an edge '
              'now ${closest.toStringAsFixed(1)} px, full size ${(100 * fullFrames / shown).toStringAsFixed(0)}% of '
              'frames, min scale factor ${minFactor.toStringAsFixed(2)}, from the lower row $lowFrames frames, phrase text '
              'held at the edge ${(100 * shiftedFrames / math.max(1, phraseFrames)).toStringAsFixed(1)}% of frames '
              '(>40 px ${(100 * farFrames / math.max(1, phraseFrames)).toStringAsFixed(1)}%, max '
              '${maxShift.toStringAsFixed(0)} px off the speaker), frames with 2+ events $multi, with 2+ newly '
              'started lines $starting, with texts over 2 different heads $twoSpeakers (call line overlap), speaker '
              'already off the card ${(100 * goneFrames / math.max(1, shown)).toStringAsFixed(1)}% of text frames');
          expect(bad, isEmpty);
          expect(multi, 0, reason: 'бир вақтда битта воқеа');
          expect(starting, 0, reason: 'бир пайтда бир киши гапиради');
          expect(shown, greaterThan(50000));
          expect(lowFrames, greaterThan(0), reason: 'пастки қатордагилар ҳам гапиради (эга 2026-12-07)');
        });
      }

      test('$w: исм кечроқ келса — ўшангача бошланган оддий гап охиригача, у тугаб 2 с ўтгунча чақириш бошланмайди', () {
        for (final after in [0.3, 3.0, 7.5, 12.0, 20.0, 41.7]) {
          final late =
              HomeCrowdCallProbe(width: w, phrases: real, callLines: lines, fontFamily: 'Inter', nameAfter: after);
          final lo = late.origin;
          final ev = late.talk(lo + after + 600);
          final first = ev.first;
          expect(first.at, greaterThanOrEqualTo(lo + after - 1e-9), reason: '$after: исм келгандан олдин эмас');
          expect(first.at, greaterThanOrEqualTo(lo + HomeCrowdCallProbe.first - 1e-9));
          for (final q in late.talk(lo + after, quiet: true)) {
            if (q.at >= lo + after || q.kind != 'phrase') continue;
            expect(first.at, greaterThanOrEqualTo(q.end + HomeCrowdCallProbe.gap - 1e-9),
                reason: '$after: оддий гап ${q.phrase} (${q.at}) билан устма-уст эмас');
          }
          expect(ev.where((e) => e.kind == 'call'), isNotEmpty, reason: '$after: чақириш бўлади');
          // Ҳар кадрда энг кўпи битта гап (ёки бир чақириш) — устма-уст эмас.
          for (var f = 0; f < (after + 30) * 30; f++) {
            final ls = late.lines(lo + f / 30);
            expect(ls.map((l) => l.kind).toSet().length, lessThanOrEqualTo(1), reason: '$after ${f / 30}');
            expect(ls.where((l) => l.kind == 'phrase').length, lessThanOrEqualTo(1));
          }
        }
      });
    }

    // Пиксел: одамлар боши ~49 px дан пастда — юқори қаторларга (0..40) фақат кўтарилган ёзувлар тушади. Қатлам
    // иловадагидек (саҳна бошланиши — зонддагидек, шрифт — Inter), [at] — кўринган вақт (ўсиш тартибида).
    const capture = ValueKey('call_capture');
    // `top` — 0..30 қаторлардаги, `ink` — 0..40 қаторлардаги бўялган пиксел; `cx` — уларнинг ўртача x и; `outside` —
    // [box] дан ташқаридагилари (0..40).
    Future<({int top, int ink, double cx, int outside})> inkNow(WidgetTester t, [Rect? box]) async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      final image = (await t.runAsync(() => boundary.toImage()))!;
      final bytes = (await t.runAsync(() => image.toByteData()))!;
      var top = 0, ink = 0, outside = 0;
      var sx = 0.0;
      for (var y = 0; y < 41; y++) {
        for (var x = 0; x < image.width; x++) {
          if (bytes.getUint8((y * image.width + x) * 4 + 3) == 0) continue;
          ink++;
          sx += x + 0.5;
          if (y < 31) top++;
          if (box != null && !box.contains(Offset(x + 0.5, y + 0.5))) outside++;
        }
      }
      image.dispose();
      return (top: top, ink: ink, cx: ink == 0 ? double.nan : sx / ink, outside: outside);
    }

    Widget overlay(
            {String name = 'Алишер', String gender = 'male', List<String> lines = const [], bool reduceMotion = false}) =>
        MediaQuery(
          data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion),
          child: RepaintBoundary(
            key: capture,
            child: SizedBox(
              width: 360,
              child: DefaultTextStyle(
                style: const TextStyle(fontFamily: 'Inter'), // иловадагидек (зонд ҳам Inter билан ўлчайди)
                child: HomeCardsCrowdOverlay(
                  key: UniqueKey(), // ҳар чақирувда — янги қатлам (вақт бошидан)
                  phrases: lines,
                  viewerName: name,
                  viewerGender: gender,
                  callTexts: texts('uz_Cyrl'),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [SizedBox(height: 76), SizedBox(height: 10), SizedBox(height: 76)],
                  ),
                ),
              ),
            ),
          ),
        );

    Future<void> advance(WidgetTester t, double seconds) =>
        t.pump(Duration(microseconds: (seconds * 1e6).round()));

    Future<List<({int top, int ink, double cx, int outside})>> inkAbove(WidgetTester t, List<double> at,
        {String name = 'Алишер',
        String gender = 'male',
        List<String> lines = const [],
        bool reduceMotion = false,
        List<Rect?>? boxes}) async {
      await t.pumpWidget(MaterialApp(
          home: Center(child: overlay(name: name, gender: gender, lines: lines, reduceMotion: reduceMotion))));
      await t.pump(); // биринчи tick — кўринган вақт 0
      final out = <({int top, int ink, double cx, int outside})>[];
      var now = 0.0;
      for (var i = 0; i < at.length; i++) {
        await advance(t, at[i] - now);
        now = at[i];
        out.add(await inkNow(t, boxes?[i]));
      }
      expect(t.takeException(), isNull);
      return out;
    }

    // Зонд — шу виджет билан бир хил (360 px, Inter, ўша гаплар ва исм).
    final probes360 = <String, HomeCrowdCallProbe>{};
    HomeCrowdCallProbe probe360(String name, String gender, List<String> lines) =>
        probes360.putIfAbsent('$name/$gender/${lines.length}', () {
          return HomeCrowdCallProbe(
              width: 360,
              phrases: lines,
              callLines: homeCrowdCallLines(name: name, gender: gender, texts: texts('uz_Cyrl')),
              fontFamily: 'Inter');
        });
    Rect boxOf(HomeCrowdLine l) => Rect.fromCenter(center: Offset(l.x, l.y), width: l.width + 6, height: l.height + 6);

    testWidgets('биринчи чақириш кўрингандан 1,0–1,5 с да — пуфаксиз: гаплар одамлар бошидан чиқиб кўтарилади, ўз одами '
        'билан юради; исм бўш / жинс номаълум / «ҳаракатни камайтириш» — йўқ', (t) async {
      late List<double> times;
      for (final (name, gender) in [('Алишер', 'male'), ('Малика', 'female')]) {
        final pr = probe360(name, gender, const []);
        final c = pr.talk(pr.origin + 60).first;
        expect(c.kind, 'call', reason: name);
        final d = c.at - pr.origin;
        expect(d, inInclusiveRange(1.0, 1.5));
        // 3-гап кўтарилган икки пайт — ёзув кутилган жойда, атрофида ҳеч нарса (пуфак, соя, дум) йўқ.
        const s2 = 2 * HomeCrowdCallProbe.step; // 3-гап бошланиши (эга 2026-12-07: 3,0 с)
        final l3a = pr.lines(c.at + s2 + 2.0).singleWhere((l) => l.line == 2);
        final l3b = pr.lines(c.at + s2 + 2.9).singleWhere((l) => l.line == 2);
        // 1–3-гап чиққандан 0,25–0,3 с кейин (олдингиси хиралашиб бўлган).
        times = [d - 0.1, d + 0.25, d + s2 / 2 + 0.3, d + s2 + 0.3, d + s2 + 2.0, d + s2 + 2.9];
        final ink = await inkAbove(t, times,
            name: name, gender: gender, boxes: [null, null, null, null, boxOf(l3a), boxOf(l3b)]);
        expect(ink[0].ink, 0, reason: '$name: чақиригача ҳеч нарса');
        // Эга 2026-12-08: 1–2-гап эрта хиралашмайди — 3-гап чиққанда (times[3]) 2-гап ҳали юқорида кўтарилмоқда,
        // шунинг учун «тепа бўш» текшируви фақат 1-гап бошланган пайтда (кейин олдинги гап юқорида бўлади).
        for (var i = 1; i < 2; i++) {
          // Аввалги пуфак шу қаторларда (24..46 px) эди; энди гап одамнинг бошидан чиқади.
          expect(ink[i].top, 0, reason: '$name ${times[i]}: 1-гап ҳали бош олдида');
        }
        for (final (i, l) in [(4, l3a), (5, l3b)]) {
          expect(ink[i].ink, greaterThan(100), reason: '$name ${times[i]}: 3-гап кўтарилган');
          expect(ink[i].outside, 0, reason: '$name ${times[i]}: ёзувдан бошқа ҳеч нарса йўқ');
          expect(ink[i].cx, closeTo(l.x, 6), reason: '$name ${times[i]}: ўз одами устида');
        }
        // Одам юрди — ёзув ҳам шунча сурилди (эга 2026-12-15: чет олдида тўхтаб турса — зонддаги ёзув жойи бўйича).
        expect(ink[5].cx - ink[4].cx, closeTo(l3b.x - l3a.x, 2.5), reason: '$name: одам билан юради');
        expect((l3b.speakerX - l3a.speakerX).abs(), greaterThan(8));
      }
      expect([for (final r in await inkAbove(t, times, name: '')) r.ink], everyElement(0), reason: 'исм йўқ');
      expect([for (final r in await inkAbove(t, times, gender: '')) r.ink], everyElement(0), reason: 'жинс номаълум');
      expect([for (final r in await inkAbove(t, times, reduceMotion: true)) r.ink], everyElement(0));
      expect(find.byKey(const ValueKey('home_crowd_overlay_paint')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('исм бор: ҳар бири олдингисидан кейин, оралиқларда ҳеч нарса; мос уч киши бўлмаса — оддий гап (у ҳам ўз '
        'одами устида, у билан юради)', (t) async {
      final pr = probe360('Алишер', 'male', phrases);
      double since(double at) => at - pr.origin; // кўринган вақт
      final long = pr.talk(pr.origin + 1800).where((e) => e.kind != 'silent').toList();
      expect((long[0].kind, long[1].kind), ('call', 'phrase'));
      final fallback = [
        for (var i = 1; i < long.length; i++)
          if (long[i].kind == 'phrase' && long[i - 1].kind == 'phrase') long[i],
      ].first;
      // Оддий гап — икки пайтда: ўз одами устида, одам юрган сари ёзув ҳам сурилади (Супермаркет қаторидаги одам гапи —
      // 2,2 с да ёзув 0..40 px қаторларда; пастки қатордагиники у ерга 3,4 с дан кейин етади).
      bool onSpeaker(HomeCrowdLine l) => (l.x - l.speakerX).abs() < 1e-9; // чет олдида тўхтаб турмаган
      final ph = long.firstWhere((e) =>
          e.kind == 'phrase' &&
          pr.lines(e.at + 2.2).single.row == 'top' &&
          onSpeaker(pr.lines(e.at + 2.2).single) &&
          onSpeaker(pr.lines(e.at + 3.0).single));
      final pa = pr.lines(ph.at + 2.2).single, pb = pr.lines(ph.at + 3.0).single;
      expect((pa.kind, pa.line), ('phrase', ph.phrase));
      // (кўринган вақт, кутилган: 0 — ҳеч нарса, 1 — ёзув, 2 — ёзув шу ерда)
      final checks = <(double, int, HomeCrowdLine?)>{
        for (final e in long.take(4)) ...[
          (since(e.end + 1.0), 0, null), // оралиқ — гуруҳ жадвалидаги оддий гаплар ҳам чиқмайди
          e.kind == 'call' ? (since(e.at + 2 * HomeCrowdCallProbe.step + 2.0), 1, null) : (since(e.at + 3.6), 1, null),
        ],
        (since(fallback.at + 3.6), 1, null),
        (since(fallback.end + 1.0), 0, null),
        (since(ph.at + 2.2), 2, pa),
        (since(ph.at + 3.0), 2, pb),
      }.toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
      final at = <double>[], boxes = <Rect?>[];
      for (final c in checks) {
        if (at.isNotEmpty && (c.$1 - at.last).abs() < 1e-9) continue; // бир пайт икки марта бўлса
        at.add(c.$1);
        boxes.add(c.$3 == null ? null : boxOf(c.$3!));
      }
      final ink = await inkAbove(t, at, lines: phrases, boxes: boxes);
      double? cxA, cxB;
      for (final c in checks) {
        final r = ink[at.indexWhere((a) => (a - c.$1).abs() < 1e-9)];
        expect(r.ink, c.$2 == 0 ? 0 : greaterThan(0), reason: '${c.$1} → ${c.$2}');
        if (c.$3 case final l?) {
          expect(r.outside, 0, reason: '${c.$1}: фақат шу ёзув');
          expect(r.cx, closeTo(l.x, 4), reason: '${c.$1}: ўз одами устида');
          if (identical(l, pa)) cxA = r.cx;
          if (identical(l, pb)) cxB = r.cx;
        }
      }
      expect(cxB! - cxA!, closeTo(pb.speakerX - pa.speakerX, 2.5), reason: 'ёзув одам билан юради');
      // Исм йўқ — оддий гаплар ўша режа билан (эга 2026-12-07): биринчиси кўрингандан 1 с дан, оралиқда ҳеч нарса.
      final nn = HomeCrowdCallProbe(width: 360, phrases: phrases, fontFamily: 'Inter');
      final q = nn.talk(nn.origin + 60).where((e) => e.kind == 'phrase').toList();
      final plain = await inkAbove(t, [q[0].at - nn.origin + 3.6, q[0].end - nn.origin + 1.0, q[1].at - nn.origin + 3.6],
          name: '', lines: phrases);
      expect([for (final r in plain) r.ink > 0], [true, false, true]);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('TickerMode ўчса — тўхтайди, ёқилганда ўша жойидан давом этади; янги қатлам — яна бошидан', (t) async {
      final pr = probe360('Алишер', 'male', const []);
      final d = pr.talk(pr.origin + 60).first.at - pr.origin;
      final enabled = ValueNotifier(true);
      await t.pumpWidget(MaterialApp(
        home: Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, on, child) => TickerMode(enabled: on, child: child!),
            child: overlay(),
          ),
        ),
      ));
      await t.pump();
      await advance(t, d - 0.5);
      expect((await inkNow(t)).ink, 0);
      enabled.value = false; // бошқа таб / устида бошқа саҳифа
      await t.pump();
      await advance(t, 10);
      expect((await inkNow(t)).ink, 0, reason: 'тўхтаган');
      enabled.value = true;
      await t.pump();
      await t.pump(); // тикер қайта ёқилди — кўринган вақт d − 0,5 дан давом этади
      await advance(t, 0.4);
      expect((await inkNow(t)).ink, 0, reason: 'кўринган вақт d − 0,1');
      await advance(t, 2 * HomeCrowdCallProbe.step + 2.1);
      expect((await inkNow(t)).ink, greaterThan(50), reason: 'кўринган вақт d + 5,0 — биринчи чақиришнинг 3-гапи');
      // Янги қатлам — яна 1 с да.
      final again = await inkAbove(t, [d - 0.1, d + 2 * HomeCrowdCallProbe.step + 2.0]);
      expect(again[0].ink, 0);
      expect(again[1].ink, greaterThan(50));
      await t.pumpWidget(const SizedBox());
    });

    // Тезлик аудити P2 UX (эга 2026-12-15): қидирув натижалари очиқ бўлса гаплар натижалар устидан ўтарди.
    testWidgets('paused (қидирув натижалари очиқ) — тўхтайди, ёзув карточкадан юқорига чизилмайди; ёпилса ўша жойидан '
        'давом этади', (t) async {
      final pr = probe360('Алишер', 'male', const []);
      final d = pr.talk(pr.origin + 60).first.at - pr.origin;
      const s2 = 2 * HomeCrowdCallProbe.step; // 3-гап (шифтгача кўтарилади)
      final paused = ValueNotifier(false);
      addTearDown(paused.dispose);
      final ceiling = GlobalKey();
      const cap = ValueKey('pause_capture');
      await t.pumpWidget(MaterialApp(
        home: Center(
          child: MediaQuery(
            data: const MediaQueryData(size: Size(400, 800)),
            child: RepaintBoundary(
              key: cap,
              child: SizedBox(
                width: 360,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(key: ceiling, height: 120), // қидирув майдончаси ва натижалар ўрни
                  DefaultTextStyle(
                    style: const TextStyle(fontFamily: 'Inter'),
                    child: HomeCardsCrowdOverlay(
                      phrases: const [],
                      viewerName: 'Алишер',
                      viewerGender: 'male',
                      callTexts: texts('uz_Cyrl'),
                      ceilingKey: ceiling,
                      paused: paused,
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [SizedBox(height: 76), SizedBox(height: 10), SizedBox(height: 76)],
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ));
      // Карточкадан юқоридаги (натижалар ўрни) бўялган пиксел.
      Future<int> inkAboveCards() async {
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(cap));
        final image = (await t.runAsync(() => boundary.toImage()))!;
        final bytes = (await t.runAsync(() => image.toByteData()))!;
        var n = 0;
        for (var y = 0; y < 120; y++) {
          for (var x = 0; x < image.width; x++) {
            if (bytes.getUint8((y * image.width + x) * 4 + 3) > 0) n++;
          }
        }
        image.dispose();
        return n;
      }

      await t.pump();
      await advance(t, d + s2);
      // 3-гап шифт томон кўтарилади — карточкадан юқорига чиққан пайтгача (кўпи билан 4 с).
      var before = 0;
      for (var i = 0; i < 16 && before <= 50; i++) {
        await advance(t, 0.25);
        before = await inkAboveCards();
      }
      expect(before, greaterThan(50), reason: 'очиқ эмас — гап шифтгача кўтарилади');
      paused.value = true;
      await t.pump();
      expect(await inkAboveCards(), 0, reason: 'натижалар устидан ўтмайди');
      await advance(t, 10);
      expect(await inkAboveCards(), 0);
      paused.value = false;
      await t.pump();
      await t.pump(); // тикер қайта ёқилди — шифт қайта ўлчанади, вақт ўша жойидан
      expect(await inkAboveCards(), greaterThan(50), reason: 'ўша гап ўша жойидан давом этади (10 с ўтмаган)');
      await t.pumpWidget(const SizedBox());
    });

    // 2026-12-17 веб текшируви: тур ② қадамида тўхтаган одамчалар ва гап ёритилган Супермаркет карточкаси устида қоларди.
    testWidgets('hidden (тур очиқ) — қатлам умуман чизилмайди, тикер тўхтайди; ёпилса қатлам қайтади', (t) async {
      final hidden = ValueNotifier(false);
      addTearDown(hidden.dispose);
      await t.pumpWidget(MaterialApp(
        home: Center(
          child: SizedBox(
            width: 360,
            child: HomeCardsCrowdOverlay(
              phrases: phrases,
              hidden: hidden,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [SizedBox(height: 76), SizedBox(height: 10), SizedBox(height: 76)],
              ),
            ),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      expect(paint, findsOneWidget);
      expect(t.binding.hasScheduledFrame, isTrue, reason: 'анимация юради');
      hidden.value = true;
      await t.pump();
      expect(paint, findsNothing, reason: 'тур пайтида одамчалар ва гаплар йўқ');
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'тикер тўхтади — кадр чизилмайди');
      hidden.value = false;
      await t.pump();
      expect(paint, findsOneWidget);
      expect(t.binding.hasScheduledFrame, isTrue, reason: 'ўша жойидан давом этади');
      await t.pumpWidget(const SizedBox());
    });

    // (Лениво қуриладиган рўйхатда узоқ скролл қилинса қатлам ўчирилади — қайтганда янги қатлам, яна 1 с дан.)
    testWidgets('скролл билан экрандан чиқса — тўхтайди, қайтганда ўша жойидан давом этади', (t) async {
      final pr = probe360('Алишер', 'male', const []);
      final d = pr.talk(pr.origin + 60).first.at - pr.origin;
      final scroll = ScrollController();
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: SingleChildScrollView(
            controller: scroll,
            child: Column(children: [overlay(), const SizedBox(height: 3000)]),
          ),
        ),
      ));
      await t.pump();
      await advance(t, d - 0.5);
      // Иккинчи сакраш — биринчисидан кейинги layout бўйича кўринмаслиги аниқланади.
      scroll.jumpTo(2000);
      await t.pump();
      scroll.jumpTo(2001);
      await t.pump();
      await advance(t, 10);
      scroll.jumpTo(1);
      await t.pump();
      scroll.jumpTo(0);
      await t.pump();
      await t.pump(); // тикер қайта ёқилди
      await advance(t, 0.4);
      expect((await inkNow(t)).ink, 0, reason: 'кўринган вақт d − 0,1');
      await advance(t, 2 * HomeCrowdCallProbe.step + 2.1);
      expect((await inkNow(t)).ink, greaterThan(50), reason: 'кўринган вақт d + 5,0 — биринчи чақириш');
      await t.pumpWidget(const SizedBox());
      scroll.dispose();
    });
  });

  // Эга 2026-12-17: ҳар совуқ ишга тушишда одамчалар юради ва ~1 с да эрийди. Эга 2026-12-18 (12-17 даги «кейинги
  // совуқ ишга тушишгача чиқмайди» ўрнига): кейин доим дам → эриб кириб кўринади → эрийди → дам → …;
  // эга 2026-12-26 «янги тартиб»: биринчи юриш 5 с (аввал 30), дам 10 с (аввал 30), кўриниш 5 с (аввал 10);
  // соат фақат кўриниб турганда юради (бошқа таб, фон, тур, экрандан чиққан — тўхтайди); саҳна тўхтаган жойидан
  // давом этади. Таб алмашиш, бош экран қайта қурилиши, фондан қайтиш даврни бошидан бошламайди.
  group('совуқ ишга тушишда 5 с, кейин 10 с дам / 5 с кўриниш (эга 2026-12-26; давра — 2026-12-17/18)', () {
    setUp(debugResetHomeCrowdColdStart);
    tearDown(debugResetHomeCrowdColdStart);
    final fade = find.byKey(const ValueKey('home_crowd_overlay_fade'));
    double opacity(WidgetTester t) => t.widget<Opacity>(fade).opacity;

    /// Саҳна вақти (painter шуни чизади; с) — қайта кўринганда бошидан эмас, тўхтаган жойидан.
    double scene(WidgetTester t) => ((t.widget<CustomPaint>(paint).painter as dynamic).time as ValueListenable<double>).value;

    // Бош экрандагидек ([HomeMarketsBlock]): runLimit — [kHomeCrowdColdStartRun].
    Widget home({Key? key, ValueNotifier<bool>? hidden, Duration? runLimit = kHomeCrowdColdStartRun}) => Center(
          child: SizedBox(
            width: 360,
            child: HomeCardsCrowdOverlay(
              key: key,
              phrases: phrases,
              hidden: hidden,
              runLimit: runLimit,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [SizedBox(height: 76, child: Text('sm')), SizedBox(height: 10), SizedBox(height: 76)],
              ),
            ),
          ),
        );

    // Ҳар кадр 0,25 с — ҳақиқий кадрлардек (сакрашсиз).
    Future<void> walk(WidgetTester t, double seconds) async {
      for (var i = 0; i < (seconds / 0.25).round(); i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
    }

    void lifecycle(WidgetTester t, AppLifecycleState s) => t.binding.handleAppLifecycleStateChanged(s);

    test('давра жадвали: 0–5 кўринади, 6–15 йўқ, 16–20 кўринади, 21–30 йўқ, 31–35 кўринади', () {
      ({double opacity, bool resting, double restLeft}) at(double c) => homeCrowdCycleAt(c, run: 5);
      for (final c in [0.0, 2.0, 4.99]) {
        expect(at(c).opacity, 1, reason: '$c');
        expect(at(c).resting, isFalse, reason: '$c');
      }
      expect(at(5.5).opacity, closeTo(0.5, 1e-9), reason: 'эрияпти');
      expect(at(5.5).resting, isFalse);
      for (final c in [6.0, 10.0, 14.99, 21.0, 25.0, 29.99, 36.0, 44.99]) {
        expect(at(c).opacity, 0, reason: '$c');
        expect(at(c).resting, isTrue, reason: '$c — дам');
      }
      expect(at(6).restLeft, closeTo(9, 1e-9));
      expect(at(10).restLeft, closeTo(5, 1e-9));
      expect(at(15.5).opacity, closeTo(0.5, 1e-9), reason: 'эриб киряпти');
      expect(at(15.5).resting, isFalse);
      for (final c in [16.0, 18.0, 19.99, 31.0, 34.99, 46.0, 49.99]) {
        expect(at(c).opacity, 1, reason: '$c — кўринади');
        expect(at(c).resting, isFalse, reason: '$c');
      }
      expect(at(20.5).opacity, closeTo(0.5, 1e-9), reason: '5 с дан кейин эрийди');
      expect(at(30.5).opacity, closeTo(0.5, 1e-9), reason: 'яна эриб киряпти');
      expect(at(35.5).opacity, closeTo(0.5, 1e-9));
    });

    testWidgets('5 с юради → эрийди → 10 с дам (тикер ва кадр йўқ) → 5 с кўринади → … доим', (t) async {
      await t.pumpWidget(MaterialApp(home: home()));
      await t.pump();
      expect(paint, findsOneWidget, reason: 'ишга тушганда одамчалар бор');
      expect(opacity(t), 1);
      await walk(t, 4.5);
      expect(paint, findsOneWidget);
      expect(opacity(t), 1, reason: '4,5 с — ҳали тўлиқ');
      expect(t.binding.hasScheduledFrame, isTrue, reason: 'юраяпти');
      await walk(t, 1.0); // 5,5 с
      expect(opacity(t), closeTo(0.5, 0.01), reason: 'эрияпти (5 → 6 с)');
      await walk(t, 0.75); // 6,25 с
      expect(paint, findsNothing, reason: '6 с дан кейин — дам, қатлам йўқ');
      expect(fade, findsNothing);
      expect(find.text('sm'), findsOneWidget, reason: 'карточкалар жойида');
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'дамда тикер тўхтаган — кадр чизилмайди');
      final frozen = debugHomeCrowdColdStartShown;
      expect(frozen, closeTo(6.25, 0.01), reason: 'дам вақти ҳам соатга киради');
      await walk(t, 8.5); // 14,75 с
      expect(paint, findsNothing, reason: '6–15 с — йўқ');
      expect(t.binding.hasScheduledFrame, isFalse);
      await walk(t, 0.75); // 15,5 с
      expect(paint, findsOneWidget, reason: '15 с — эриб киради');
      expect(opacity(t), closeTo(0.5, 0.01));
      await walk(t, 0.75); // 16,25 с
      expect(opacity(t), 1, reason: '16–20 с — кўринади');
      expect(t.binding.hasScheduledFrame, isTrue, reason: 'юраяпти');
      await walk(t, 3.5); // 19,75 с
      expect(opacity(t), 1);
      await walk(t, 0.75); // 20,5 с
      expect(opacity(t), closeTo(0.5, 0.01), reason: '5 с дан кейин эрийди');
      await walk(t, 0.75); // 21,25 с
      expect(paint, findsNothing, reason: '21–30 с — дам');
      expect(t.binding.hasScheduledFrame, isFalse);
      await walk(t, 8.5); // 29,75 с
      expect(paint, findsNothing);
      await walk(t, 1.5); // 31,25 с
      expect(paint, findsOneWidget, reason: '31–35 с — кўринади');
      expect(opacity(t), 1);
      await walk(t, 3.5); // 34,75 с
      expect(opacity(t), 1);
      await walk(t, 1.5); // 36,25 с
      expect(paint, findsNothing, reason: 'яна дам');
      expect(debugHomeCrowdColdStartShown, closeTo(36.25, 0.01));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('қайта кўринганда саҳна тўхтаган жойидан давом этади (бошидан эмас)', (t) async {
      await t.pumpWidget(MaterialApp(home: home()));
      await t.pump();
      await walk(t, 5.75);
      final melted = scene(t);
      expect(melted, closeTo(5.75, 0.01), reason: 'эриш пайтида ҳам юради');
      await walk(t, 9.75); // 15,5 с — эриб киряпти
      expect(paint, findsOneWidget);
      expect(scene(t), closeTo(6.5, 0.01), reason: 'дамда саҳна турди: 6 с + 0,5 с');
      await walk(t, 3); // 18,5 с
      expect(scene(t), closeTo(9.5, 0.01));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('reduce-motion — одамчалар йўқ, соат юрмайди (аввалгидек)', (t) async {
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(data: const MediaQueryData(size: Size(400, 800), disableAnimations: true), child: home()),
      ));
      await t.pump();
      expect(paint, findsNothing);
      for (final step in [8.0, 10.0]) {
        await walk(t, step); // 8 с (дам), 18 с (кўриниш пайти)
        expect(paint, findsNothing, reason: '$step');
        expect(t.binding.hasScheduledFrame, isFalse);
      }
      expect(debugHomeCrowdColdStartShown, 0);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('бошқа таб (TickerMode): юришда ҳам, дамда ҳам соат турди; бош экран қайта қурилиши даврни давом эттиради',
        (t) async {
      final enabled = ValueNotifier(true);
      addTearDown(enabled.dispose);
      var gen = 0;
      late StateSetter rebuild;
      await t.pumpWidget(MaterialApp(
        home: StatefulBuilder(builder: (_, set) {
          rebuild = set;
          return ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, on, __) => TickerMode(enabled: on, child: home(key: ValueKey(gen))),
          );
        }),
      ));
      await t.pump();
      // Таб алмашиш юриш пайтида — вақт ҳисобланмайди, қайтганда давом этади (яна бошидан эмас).
      await walk(t, 2);
      enabled.value = false;
      await t.pump();
      await walk(t, 60);
      expect(debugHomeCrowdColdStartShown, closeTo(2, 0.01), reason: 'бошқа табда вақт ҳисобланмайди');
      enabled.value = true;
      await t.pump();
      expect(paint, findsOneWidget);
      // Бош экран қайта қурилди (янги қатлам) — ҳисоб давом этади, яна 5 с эмас.
      rebuild(() => gen++);
      await t.pump();
      expect(paint, findsOneWidget);
      await walk(t, 4.25); // соат 6,25 с
      expect(paint, findsNothing, reason: 'соат 6 с — дам');
      await walk(t, 3); // соат 9,25 с
      enabled.value = false; // дам пайтида бошқа таб
      await t.pump();
      await walk(t, 60);
      expect(debugHomeCrowdColdStartShown, closeTo(9.25, 0.01), reason: 'бошқа табда дам вақти ҳам ҳисобланмайди');
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'бошқа табда тикер ҳам, соат ҳам йўқ');
      enabled.value = true; // бош экранга қайтди
      await t.pump();
      expect(paint, findsNothing, reason: 'дам давом этмоқда (бошидан бошланмайди)');
      rebuild(() => gen++); // бош экран қайта қурилди — янги қатлам ҳам дамда
      await t.pump();
      await walk(t, 5.5); // соат 14,75 с
      expect(paint, findsNothing);
      await walk(t, 1.5); // соат 16,25 с
      expect(paint, findsOneWidget, reason: 'дам тугади — кўринади');
      expect(opacity(t), 1);
      await walk(t, 2); // соат 18,25 с
      enabled.value = false; // кўриниш пайтида бошқа таб
      await t.pump();
      await walk(t, 30);
      enabled.value = true;
      await t.pump();
      expect(paint, findsOneWidget, reason: 'кўриниш ҳали тугамаган');
      expect(debugHomeCrowdColdStartShown, closeTo(18.25, 0.01));
      await walk(t, 3); // соат 21,25 с
      expect(paint, findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('скролл билан экрандан чиққан — дам соати ҳам турди', (t) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: ListView(controller: scroll, children: [home(), const SizedBox(height: 3000)]),
        ),
      ));
      await t.pump();
      await walk(t, 10); // соат 10 с — дам
      expect(paint, findsNothing);
      scroll.jumpTo(2000);
      await t.pump();
      await walk(t, 60);
      expect(debugHomeCrowdColdStartShown, closeTo(10, 0.01), reason: 'экрандан чиққанда ҳисобланмайди');
      scroll.jumpTo(0);
      await t.pump();
      await walk(t, 4.75); // соат 14,75 с
      expect(paint, findsNothing);
      await walk(t, 1.5); // соат 16,25 с
      expect(paint, findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('фон → олдинги план: даврни бошидан бошламайди; фондаги вақт ҳисобланмайди (юришда ҳам, дамда ҳам)',
        (t) async {
      addTearDown(() => lifecycle(t, AppLifecycleState.resumed));
      Future<void> background() async {
        lifecycle(t, AppLifecycleState.inactive);
        lifecycle(t, AppLifecycleState.hidden);
        lifecycle(t, AppLifecycleState.paused);
        await t.pump(const Duration(minutes: 5)); // фонда 5 дақиқа
        lifecycle(t, AppLifecycleState.hidden);
        lifecycle(t, AppLifecycleState.inactive);
        lifecycle(t, AppLifecycleState.resumed);
        await t.pump();
      }

      await t.pumpWidget(MaterialApp(home: home()));
      await t.pump();
      await walk(t, 2);
      await background();
      expect(debugHomeCrowdColdStartShown, closeTo(2, 0.01), reason: 'фондаги 5 дақиқа ҳисобланмади');
      expect(paint, findsOneWidget, reason: 'ҳали 3 с қолган — давом этади');
      await walk(t, 4.25);
      expect(paint, findsNothing, reason: 'дам');
      // Дамда фонга кетиб қайтди — қайта бошланмайди (бу совуқ ишга тушиш эмас), фондаги вақт дамга кирмайди.
      await background();
      expect(debugHomeCrowdColdStartShown, closeTo(6.25, 0.01));
      await walk(t, 2);
      expect(paint, findsNothing, reason: 'фондан қайтиш қатламни қайтармайди');
      expect(t.binding.hasScheduledFrame, isFalse);
      await walk(t, 7.5); // соат 15,75 с
      expect(paint, findsOneWidget, reason: 'дам тугади');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('тур пайтида яширин (аввалгидек) — ўша вақт давра соатига кирмайди', (t) async {
      final hidden = ValueNotifier(false);
      addTearDown(hidden.dispose);
      await t.pumpWidget(MaterialApp(home: home(hidden: hidden)));
      await t.pump();
      await walk(t, 2);
      hidden.value = true; // тур очилди
      await t.pump();
      expect(paint, findsNothing, reason: 'тур пайтида одамчалар йўқ');
      await walk(t, 60);
      hidden.value = false; // тур ёпилди
      await t.pump();
      expect(paint, findsOneWidget, reason: 'тур ёпилгач қайтади (2 с юрган)');
      expect(debugHomeCrowdColdStartShown, closeTo(2, 0.01));
      await walk(t, 4.25);
      expect(paint, findsNothing, reason: 'жами 6,25 с — дам');
      hidden.value = true; // дам пайтида тур
      await t.pump();
      await walk(t, 60);
      hidden.value = false;
      await t.pump();
      expect(debugHomeCrowdColdStartShown, closeTo(6.25, 0.01), reason: 'тур пайти дамга кирмайди');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('runLimit йўқ (намуна, тестлар) — чекланмаган, доим кўринади; ҳисобга қўшилмайди', (t) async {
      await t.pumpWidget(MaterialApp(home: home(runLimit: null)));
      await t.pump();
      await walk(t, 75);
      expect(paint, findsOneWidget);
      expect(opacity(t), 1);
      expect(debugHomeCrowdColdStartShown, 0);
      await t.pumpWidget(const SizedBox());
    });

    test('бош экран: биринчи юриш 5 с, эриш 1 с, дам 10 с, кўриниш 5 с (эга 2026-12-26; аввал 30 / 30 / 10)', () {
      expect(kHomeCrowdColdStartRun, const Duration(seconds: 5));
      expect(kHomeCrowdFade, const Duration(seconds: 1));
      expect(kHomeCrowdRest, const Duration(seconds: 10));
      expect(kHomeCrowdShow, const Duration(seconds: 5));
      final block = File('lib/features/home/widgets/home_markets_block.dart').readAsStringSync();
      expect(block.contains('runLimit: kHomeCrowdColdStartRun'), isTrue);
    });
  });
}
