// Тур карточкалари катта шрифтда ва паст экранда (2026-12-18, эга телефони, APK 149 — тизим шрифти катта):
// саломлашиш карточкасида «… ёрдам бераман.» қатори ярмидан кесилиб турарди. Илдизи: матн карточка ичида айланарди,
// лекин карточка баландлиги пастки меню чегараси (150 px) билан чекланган, кўриниш чегараси қаторни ярмидан кесарди,
// айлантириш чизиғи ҳам, сўниш ҳам йўқ эди — матн давоми борлиги билинмасди. Паст экранда (640) савол карточкаси
// тугмалари ва ③–⑤ қадам «Кейинги» тугмаси карточкадан чиқиб босилмасди (RenderFlex тошиши).
// Текширув ҳақиқий Inter шрифти ва ҳақиқий uz_Cyrl матнлари билан.
import 'dart:io';
import 'dart:ui' show BoxHeightStyle;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart' show avaBubbleBand, kAvaBubbleSize;
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

Future<void> _loadInter(WidgetTester t) async {
  final loader = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
  // Шрифт юклангач «шрифт ўзгарди» хабари тестнинг сохта вақтидан ташқарида келади — ҳақиқий вақтда бир лаҳза кутилади.
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
}

/// Телефондагидек: тепада ҳолат қатори, пастда имо-ишора чизиғи.
const _pad = 24.0;

bool _inside(Rect inner, Rect outer) =>
    inner.left >= outer.left - 0.5 &&
    inner.top >= outer.top - 0.5 &&
    inner.right <= outer.right + 0.5 &&
    inner.bottom <= outer.bottom + 0.5;

void main() {
  final cyr = loadLang('uz_Cyrl');

  group('жойлашув: карточка мазмунига қараб (AvaTourCardFit)', () {
    const size = Size(360, 780);
    const pad = EdgeInsets.only(top: 24, bottom: 16);
    final band = avaBubbleBand(size, pad);
    final bottomLimit = avaTourCardBottomLimit(size, pad);
    final safe = avaTourCardSafeBottom(size, pad);

    test('саломлашиш: мазмун сиғса — аввалгидек (пастки меню чегараси), сиғмаса — хавфсиз пастки четгача ўсади', () {
      final base = avaTourLayout(size: size, padding: pad, hole: null, robot: true);
      final fits = avaTourLayout(
          size: size, padding: pad, hole: null, robot: true, fit: (natural: base.cardMaxHeight - 10, floor: 120));
      expect(fits, base, reason: 'одатдаги шрифт — дизайн ўзгармайди');
      final tall = avaTourLayout(
          size: size, padding: pad, hole: null, robot: true, fit: (natural: base.cardMaxHeight + 80, floor: 200));
      expect(tall.cardTop, base.cardTop);
      expect(tall.robot, base.robot, reason: 'робот ўрни ўзгармайди');
      expect(tall.cardMaxHeight, base.cardMaxHeight + 80, reason: 'бутун матн кўринади');
      final huge = avaTourLayout(
          size: size, padding: pad, hole: null, robot: true, fit: (natural: 5000, floor: 200));
      expect(huge.cardTop! + huge.cardMaxHeight, safe, reason: 'экран четидан чиқмайди (қолгани айланади)');
      expect(safe, lessThan(size.height - pad.bottom));
    });

    test('қадам: тугмалар сиғса — пастки меню чегараси сақланади (матн айланади)', () {
      final hole = const Rect.fromLTWH(10, 90, 340, 130);
      final base = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      final l = avaTourLayout(
          size: size, padding: pad, hole: hole, robot: true, fit: (natural: 2000, floor: base.cardMaxHeight - 1));
      expect(l, base);
      expect(l.cardTop! + l.cardMaxHeight, lessThanOrEqualTo(bottomLimit));
    });

    test('қадам: тугмалар сиғмаса — карточка ўсади, керак бўлса тепага сурилади; робот чегарада', () {
      final hole = const Rect.fromLTWH(10, 90, 340, 260);
      final base = avaTourLayout(size: size, padding: pad, hole: hole, robot: true);
      final grow = avaTourLayout(
          size: size, padding: pad, hole: hole, robot: true, fit: (natural: 2000, floor: base.cardMaxHeight + 40));
      expect(grow.cardTop, base.cardTop);
      expect(grow.cardMaxHeight, base.cardMaxHeight + 40);
      final up = avaTourLayout(size: size, padding: pad, hole: hole, robot: true, fit: (natural: 2000, floor: 560));
      expect(up.cardTop! + up.cardMaxHeight, closeTo(safe, 0.01));
      expect(up.cardMaxHeight, 560);
      expect(up.robot, avaTourRobotInCard(up.cardTop!));
      expect(up.robot!.top, greaterThanOrEqualTo(band.top));
    });

    test('чет: элемент экрандан баланд, паст экран — карточка тугмалар сиғадиган баландликкача ўсади', () {
      const low = Size(412, 640);
      const p = EdgeInsets.only(top: 24, bottom: 24);
      final hole = const Rect.fromLTWH(0, 84, 412, 912);
      final base = avaTourLayout(size: low, padding: p, hole: hole, robot: true, cardHeight: 160);
      expect(base.cardBottom, isNotNull);
      final l = avaTourLayout(
          size: low, padding: p, hole: hole, robot: true, cardHeight: 240, fit: (natural: 400, floor: 240));
      expect(l.cardMaxHeight, greaterThanOrEqualTo(240));
      expect(l.cardBottom, lessThanOrEqualTo(avaTourCardSafeBottom(low, p)));
      expect(l.robot!.top, greaterThanOrEqualTo(avaBubbleBand(low, p).top));
    });
  });

  group('тур виджети: катта шрифт ва паст экран (ҳақиқий Inter шрифти, uz_Cyrl)', () {
    late ScrollController scroll;
    late Map<AvaTourStepId, GlobalKey> keys;

    Future<void> pumpTour(WidgetTester t, {required Size screen, required double scale, bool registered = true}) async {
      await _loadInter(t);
      t.view.physicalSize = screen * 3;
      t.view.devicePixelRatio = 3;
      t.view.padding = const FakeViewPadding(top: _pad * 3, bottom: _pad * 3);
      addTearDown(t.view.reset);
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      keys = {for (final id in AvaTourStepId.values) id: GlobalKey(debugLabel: id.name)};
      Rect? rectOf(AvaTourStepId id) => avaTourRectOf(keys[id]!.currentContext);
      Future<void> scrollTo(AvaTourStepId id) async {
        if (id == AvaTourStepId.plus) return;
        final r = rectOf(id);
        if (r == null || !scroll.hasClients) return;
        final p = scroll.position;
        scroll.jumpTo((p.pixels + r.top - 90).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
      }

      final config = AvaTourConfig(
        steps: buildAvaTourSteps({...AvaTourStepId.values}),
        registered: registered,
        firstName: 'Алишер',
        rectOf: rectOf,
        scrollTo: scrollTo,
        robotRect: (size, padding) =>
            Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, size.height - 260, kAvaBubbleSize, kAvaBubbleSize),
      );
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('uz'),
        supportedLocales: const [Locale('uz')],
        localizationsDelegates: [
          JsonL10nDelegate('uz_Cyrl'),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            // Бош экрандагидек — ҳамма бўлим бир устунда.
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(key: keys[AvaTourStepId.wallet], height: 120),
                const SizedBox(height: 40),
                SizedBox(key: keys[AvaTourStepId.supermarket], height: 76),
                SizedBox(key: keys[AvaTourStepId.markets], height: 900),
                SizedBox(key: keys[AvaTourStepId.services], height: 300),
                SizedBox(key: keys[AvaTourStepId.transport], height: 200),
                const SizedBox(height: 900),
              ]),
            ),
            bottomNavigationBar: SizedBox(
              height: 60,
              child: Center(
                child: TextButton(
                  key: const ValueKey('start_tour'),
                  onPressed: () => showAvaTour(context, config),
                  child: SizedBox(key: keys[AvaTourStepId.plus], width: 48, height: 40),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.byKey(const ValueKey('start_tour')));
      await t.pumpAndSettle();
    }

    Rect card(WidgetTester t) => t.getRect(find.byKey(AvaTourView.cardKey));
    Rect viewport(WidgetTester t) => t.getRect(find.byKey(AvaTourView.bodyKey));
    ScrollPosition body(WidgetTester t) => t.state<ScrollableState>(find.descendant(
        of: find.byKey(AvaTourView.bodyKey), matching: find.byType(Scrollable))).position;
    double fade(WidgetTester t, Key k) => t.widget<AnimatedOpacity>(find.byKey(k)).opacity;

    // Матннинг охирги қатори (охирги белги атрофидаги қатор қутиси), экран координаталарида.
    Rect lastLine(WidgetTester t, String text) {
      final p = t.renderObject<RenderParagraph>(find.text(text));
      final box = p
          .getBoxesForSelection(TextSelection(baseOffset: text.length - 1, extentOffset: text.length),
              boxHeightStyle: BoxHeightStyle.max)
          .last;
      return MatrixUtils.transformRect(p.getTransformTo(null), box.toRect());
    }

    // Қатор тўлиқ кўринадими: карточка ва матн ойнаси ичида, кўринаётган сўниш остида эмас.
    void expectReadable(WidgetTester t, Rect line, String why) {
      final v = viewport(t);
      expect(_inside(v, card(t)), isTrue, reason: '$why: матн ойнаси карточка ичида');
      expect(_inside(line, v), isTrue, reason: '$why: қатор $line матн ойнаси $v ичида');
      if (fade(t, AvaTourView.fadeBottomKey) > 0) {
        expect(line.bottom, lessThanOrEqualTo(v.bottom - 24 + 0.5), reason: '$why: пастки сўниш остида эмас');
      }
      if (fade(t, AvaTourView.fadeTopKey) > 0) {
        expect(line.top, greaterThanOrEqualTo(v.top + 24 - 0.5), reason: '$why: тепа сўниш остида эмас');
      }
    }

    // Фойдаланувчи айлантиргандек: қатор пастки сўнишдан юқорида тургунча матн сурилади (керак бўлса).
    Future<void> reveal(WidgetTester t, String text) async {
      final p = body(t);
      final line = lastLine(t, text);
      final want = p.pixels + line.bottom - (viewport(t).bottom - 26);
      final to = want.clamp(p.minScrollExtent, p.maxScrollExtent).toDouble();
      if ((to - p.pixels).abs() < 0.5) return;
      p.jumpTo(to);
      await t.pumpAndSettle();
    }

    void expectButton(WidgetTester t, Key k, String why) {
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final b = t.getRect(find.byKey(k));
      final c = card(t);
      expect(_inside(b, c), isTrue, reason: '$why: тугма $k ($b) карточка ($c) ичида');
      expect(b.bottom, lessThanOrEqualTo(screen.height - _pad + 0.5), reason: '$why: тугма экранда');
      expect(find.byKey(k).hitTestable(), findsOneWidget, reason: '$why: тугма босилади');
    }

    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      for (final width in [320.0, 360.0, 412.0]) {
        testWidgets('саломлашиш: шрифт $scale, эни $width, баландлиги 640 — бутун матн ўқилади, тугмалар кўринади',
            (t) async {
          await pumpTour(t, screen: Size(width, 640), scale: scale);
          expect(t.takeException(), isNull);
          final why = 's$scale w$width';
          final screen = Size(width, 640);
          final c = card(t);
          expect(c.top, greaterThanOrEqualTo(_pad), reason: why);
          expect(c.bottom, lessThanOrEqualTo(screen.height - _pad - kAvaTourCardSide + 0.5), reason: '$why: экранда');
          expectButton(t, AvaTourView.startKey, why);
          expectButton(t, AvaTourView.laterKey, why);

          // Эга кўрган қатор: tour_greet_reg_p2 нинг охирги қатори тўлиқ кўринади (жой етмаса — айлантириб).
          final p2 = cyr['tour_greet_reg_p2']!;
          expect(p2, endsWith('ёрдам бераман.'));
          final p = body(t);
          if (p.maxScrollExtent > 0) {
            // Айланади — бу кўриниб туради: чизиқ доим кўринади, пастда сўниш.
            expect(t.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility, isTrue, reason: why);
            expect(fade(t, AvaTourView.fadeBottomKey), 1, reason: '$why: давоми бор — пастда сўниш');
            expect(fade(t, AvaTourView.fadeTopKey), 0, reason: '$why: тепа — сўнишсиз');
          } else {
            expect(fade(t, AvaTourView.fadeBottomKey), 0, reason: why);
          }
          await reveal(t, p2);
          expectReadable(t, lastLine(t, p2), '$why p2');

          // Матн охиригача бармоқ билан айлантирилади — охирги қатор (sub) ҳам тўлиқ ўқилади.
          await t.drag(find.byKey(AvaTourView.bodyKey), const Offset(0, -3000));
          await t.pumpAndSettle();
          expect(body(t).pixels, closeTo(body(t).maxScrollExtent, 0.5), reason: '$why: охиригача айланади');
          expect(fade(t, AvaTourView.fadeBottomKey), 0, reason: '$why: охирида пастки сўниш йўқ');
          if (body(t).maxScrollExtent > 0) expect(fade(t, AvaTourView.fadeTopKey), 1, reason: why);
          final sub = cyr['tour_greet_reg_sub']!;
          expectReadable(t, lastLine(t, sub), '$why sub');
          expectButton(t, AvaTourView.startKey, '$why (айлантирилгач)');

          // Тугма ҳақиқатан босилади — савол карточкаси.
          await t.tap(find.byKey(AvaTourView.startKey));
          await t.pumpAndSettle();
          expect(find.text(cyr['tour_persona_title']!), findsOneWidget, reason: why);
          expect(t.takeException(), isNull);
        });
      }
    }

    testWidgets('одатдаги шрифт, 360×800 — саломлашиш карточкаси аввалгидек (пастки меню чегарасида, айланмайди)',
        (t) async {
      await pumpTour(t, screen: const Size(360, 800), scale: 1.0);
      expect(t.takeException(), isNull);
      expect(body(t).maxScrollExtent, 0);
      expect(fade(t, AvaTourView.fadeTopKey), 0);
      expect(fade(t, AvaTourView.fadeBottomKey), 0);
      expect(card(t).bottom, lessThanOrEqualTo(800 - _pad - 150 + 0.5));
    });

    testWidgets('эга ҳолати: шрифт 1.3, 360×800 — карточка ўсади, «… ёрдам бераман.» айлантирмасдан тўлиқ кўринади',
        (t) async {
      await pumpTour(t, screen: const Size(360, 800), scale: 1.3);
      expect(t.takeException(), isNull);
      expect(card(t).bottom, greaterThan(800 - _pad - 150), reason: 'карточка пастки меню чегарасидан ўтиб ўсди');
      expect(body(t).pixels, 0);
      expect(body(t).maxScrollExtent, lessThan(40), reason: 'аввал ≈123 px матн кўринмасди (ойна 275 px)');
      expectReadable(t, lastLine(t, cyr['tour_greet_reg_p2']!), 'p2 — айлантирмасдан');
      expectButton(t, AvaTourView.startKey, '1.3');
    });

    for (final width in [320.0, 412.0]) {
      testWidgets('меҳмон саломлашиши: шрифт 2.0, эни $width, 640 — учала тугма кўринади ва босилади', (t) async {
        await pumpTour(t, screen: Size(width, 640), scale: 2.0, registered: false);
        expect(t.takeException(), isNull);
        expectButton(t, AvaTourView.startKey, 'guest');
        expectButton(t, AvaTourView.registerKey, 'guest');
        expectButton(t, AvaTourView.laterKey, 'guest');
        await t.drag(find.byKey(AvaTourView.bodyKey), const Offset(0, -3000));
        await t.pumpAndSettle();
        expectReadable(t, lastLine(t, cyr['tour_greet_guest_p2']!), 'guest p2 (охирида)');
      });
    }

    // Бошқа карточкалар (савол, ①–⑦ қадам, якун): 640 баландликда аввал савол тугмалари ва ③–⑤ даги «Кейинги»
    // карточкадан чиқиб қоларди (RenderFlex тошиши, тугма босилмасди).
    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      for (final width in [320.0, 360.0, 412.0]) {
        testWidgets('бутун тур: шрифт $scale, эни $width, баландлиги 640 — тошиш йўқ, ҳар карточкада тугмалар босилади',
            (t) async {
          await pumpTour(t, screen: Size(width, 640), scale: scale);
          final why = 's$scale w$width';
          expect(t.takeException(), isNull, reason: '$why салом');
          await t.tap(find.byKey(AvaTourView.startKey));
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: '$why савол');
          for (final p in AvaTourPersona.values) {
            if (p == AvaTourPersona.all) continue;
            expectButton(t, AvaTourView.personaKey(p), '$why савол');
          }
          expectButton(t, AvaTourView.personaSkipKey, '$why савол');
          await t.tap(find.byKey(AvaTourView.personaSkipKey));
          await t.pumpAndSettle();
          for (var i = 1; i <= 7; i++) {
            final step = '$why қадам $i';
            expect(t.takeException(), isNull, reason: step);
            expect(t.widget<Text>(find.byKey(AvaTourView.counterKey)).data, '$i / 7', reason: step);
            expectButton(t, AvaTourView.nextKey, step);
            expectButton(t, AvaTourView.skipKey, step);
            expectButton(t, AvaTourView.closeKey, step);
            if (find.byKey(AvaTourView.ctaKey).evaluate().isNotEmpty) expectButton(t, AvaTourView.ctaKey, step);
            final b = body(t);
            if (b.maxScrollExtent > 0) {
              expect(fade(t, AvaTourView.fadeBottomKey), 1, reason: '$step: давоми бор — сўниш');
              expect(b.viewportDimension, greaterThanOrEqualTo(kAvaTourCardMinBody - 0.5),
                  reason: '$step: матндан камида ≈3 қатор кўринади');
            }
            await t.tap(find.byKey(AvaTourView.nextKey));
            await t.pumpAndSettle();
          }
          expect(t.takeException(), isNull, reason: '$why якун');
          expectButton(t, AvaTourView.beginKey, '$why якун');
        });
      }
    }
  });
}
