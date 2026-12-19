// Тур карточкалари катта шрифтда ва паст экранда (2026-12-18, эга телефони, APK 149 — тизим шрифти катта):
// саломлашиш карточкасида «… ёрдам бераман.» қатори ярмидан кесилиб турарди. Илдизи: матн карточка ичида айланарди,
// лекин карточка баландлиги пастки меню чегараси (150 px) билан чекланган, кўриниш чегараси қаторни ярмидан кесарди,
// айлантириш чизиғи ҳам, сўниш ҳам йўқ эди — матн давоми борлиги билинмасди. Паст экранда (640) савол карточкаси
// тугмалари ва ③–⑤ қадам «Кейинги» тугмаси карточкадан чиқиб босилмасди (RenderFlex тошиши).
// Текширув ҳақиқий Inter шрифти ва ҳақиқий uz_Cyrl матнлари билан. Тур v2 (эга 2026-12-19): узун матн бетларга
// бўлинган, карточка катта, лекин экранга мос — ҳар бетда (19 бет), якун танловида ва танлов варағида тошиш йўқ.
import 'dart:io';
import 'dart:ui' show BoxHeightStyle;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart' show avaBubbleBand, kAvaBubbleSize;
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_overlay.dart';
import 'package:ava_gurlan/features/home/widgets/ava_bottom_nav.dart';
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


  group('тур v2 виджети: катта шрифт ва паст экран (ҳақиқий Inter шрифти, uz_Cyrl)', () {
    late ScrollController scroll;
    late Map<AvaTourTarget, GlobalKey> keys;

    /// [realNav] — пастда ҳақиқий [AvaBottomNav] (тур «＋» дан очилади; «＋» жойи — бош экрандагидек `ava_nav_create`
    /// калити бўйича); [bottomInset] — пастки тизим чизиғи.
    Future<void> pumpTour(WidgetTester t,
        {required Size screen,
        required double scale,
        bool registered = true,
        bool realNav = false,
        double bottomInset = _pad}) async {
      await _loadInter(t);
      t.view.physicalSize = screen * 3;
      t.view.devicePixelRatio = 3;
      t.view.padding = FakeViewPadding(top: _pad * 3, bottom: bottomInset * 3);
      addTearDown(t.view.reset);
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      keys = {for (final id in AvaTourTarget.values) id: GlobalKey(debugLabel: id.name)};
      BuildContext? home;
      Rect? rectOf(AvaTourTarget id) => realNav && id == AvaTourTarget.plus
          ? avaTourRectOfKey(home, const ValueKey('ava_nav_create'))
          : avaTourRectOf((id == AvaTourTarget.ad ? keys[AvaTourTarget.wallet]! : keys[id]!).currentContext);
      Future<void> scrollTo(AvaTourTarget id) async {
        if (id == AvaTourTarget.plus) return;
        final r = rectOf(id);
        if (r == null || !scroll.hasClients) return;
        final p = scroll.position;
        scroll.jumpTo((p.pixels + r.top - 90).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
      }

      final config = AvaTourConfig(
        steps: buildAvaTourSteps({...AvaTourTarget.values}),
        registered: registered,
        firstName: 'Алишер',
        rectOf: rectOf,
        scrollTo: scrollTo,
        robotRect: (size, padding) =>
            Rect.fromLTWH(size.width - 12 - kAvaBubbleSize, size.height - 260, kAvaBubbleSize, kAvaBubbleSize),
        adTariff: () async => const [
          (level: 'district', price: '1 000 сўм'),
          (level: 'region', price: '1 000 сўм'),
          (level: 'republic', price: '5 000 сўм'),
        ],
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
        home: Builder(builder: (context) {
          home = context;
          return Scaffold(
            // Бош экрандагидек — ҳамма бўлим бир устунда.
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(key: keys[AvaTourTarget.wallet], height: 120),
                const SizedBox(height: 12),
                SizedBox(key: keys[AvaTourTarget.search], height: 48),
                SizedBox(key: keys[AvaTourTarget.supermarket], height: 76),
                SizedBox(key: keys[AvaTourTarget.markets], height: 900),
                SizedBox(key: keys[AvaTourTarget.wholesale], height: 76),
                SizedBox(key: keys[AvaTourTarget.services], height: 300),
                SizedBox(
                  key: keys[AvaTourTarget.transport],
                  height: 200,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(key: keys[AvaTourTarget.ride], width: 160, height: 120),
                  ),
                ),
                const SizedBox(height: 900),
              ]),
            ),
            bottomNavigationBar: realNav
                ? AvaBottomNav(
                    current: AvaNavTab.home,
                    onTap: (tab) {
                      if (tab == AvaNavTab.create) showAvaTour(context, config);
                    },
                    messagesBadge: 3,
                  )
                : SizedBox(
                    height: 60,
                    child: Center(
                      child: TextButton(
                        key: const ValueKey('start_tour'),
                        onPressed: () => showAvaTour(context, config),
                        child: SizedBox(key: keys[AvaTourTarget.plus], width: 48, height: 40),
                      ),
                    ),
                  ),
          );
        }),
      ));
      await t.tap(find.byKey(ValueKey(realNav ? 'ava_nav_create' : 'start_tour')));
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

    void expectButton(WidgetTester t, Key k, String why, {bool inCard = true}) {
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final b = t.getRect(find.byKey(k));
      if (inCard) expect(_inside(b, card(t)), isTrue, reason: '$why: тугма $k ($b) карточка (${card(t)}) ичида');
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
          final c = card(t);
          expect(c.top, greaterThanOrEqualTo(_pad), reason: why);
          expect(c.bottom, lessThanOrEqualTo(640 - _pad - kAvaTourCardSide + 0.5), reason: '$why: экранда');
          expectButton(t, AvaTourView.startKey, why);
          expectButton(t, AvaTourView.laterKey, why);
          final p = body(t);
          if (p.maxScrollExtent > 0) {
            // Айланади — бу кўриниб туради: чизиқ доим кўринади, пастда сўниш.
            expect(t.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility, isTrue, reason: why);
            expect(fade(t, AvaTourView.fadeBottomKey), 1, reason: '$why: давоми бор — пастда сўниш');
            expect(fade(t, AvaTourView.fadeTopKey), 0, reason: '$why: тепа — сўнишсиз');
          }
          final p6 = cyr['tour_greet_p6']!;
          await reveal(t, p6);
          expectReadable(t, lastLine(t, p6), '$why p6');
          // Матн охиригача бармоқ билан айлантирилади — охирги жумла ҳам тўлиқ ўқилади.
          await t.drag(find.byKey(AvaTourView.bodyKey), const Offset(0, -3000));
          await t.pumpAndSettle();
          expect(body(t).pixels, closeTo(body(t).maxScrollExtent, 0.5), reason: '$why: охиригача айланади');
          expect(fade(t, AvaTourView.fadeBottomKey), 0, reason: '$why: охирида пастки сўниш йўқ');
          expectReadable(t, lastLine(t, cyr['tour_greet_sub']!), '$why sub');
          expectButton(t, AvaTourView.startKey, '$why (айлантирилгач)');
          await t.tap(find.byKey(AvaTourView.startKey));
          await t.pumpAndSettle();
          expect(find.text(cyr['tour_buy_title']!), findsOneWidget, reason: why);
          expect(t.takeException(), isNull);
        });
      }
    }

    for (final width in [320.0, 412.0]) {
      testWidgets('меҳмон саломлашиши: шрифт 2.0, эни $width, 640 — учала тугма кўринади ва босилади', (t) async {
        await pumpTour(t, screen: Size(width, 640), scale: 2.0, registered: false);
        expect(t.takeException(), isNull);
        expectButton(t, AvaTourView.startKey, 'guest');
        expectButton(t, AvaTourView.registerKey, 'guest');
        expectButton(t, AvaTourView.laterKey, 'guest');
        await t.drag(find.byKey(AvaTourView.bodyKey), const Offset(0, -3000));
        await t.pumpAndSettle();
        expectReadable(t, lastLine(t, cyr['tour_greet_sub']!), 'guest sub (охирида)');
      });
    }

    // Катта карточка (эга 2026-12-19): ⤢ билан бутун тур — 640 баландликда ҳар ёритиладиган бетда (⑦ ҳам) матндан
    // камида ≈3 қатор кўринади (ихчамдаги ⑦ «≈1 қатор» чеклови йўқолади), тошиш йўқ, тугмалар босилади; ⤡ — ихчамга.
    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      for (final width in [320.0, 360.0, 412.0]) {
        testWidgets('катта карточка: шрифт $scale, эни $width, баландлиги 640 — тошиш йўқ, матн ≥ 3 қатор', (t) async {
          await pumpTour(t, screen: Size(width, 640), scale: scale);
          final why = 'big s$scale w$width';
          final big = avaTourBigCard(Size(width, 640), const EdgeInsets.only(top: _pad, bottom: _pad),
              navTop: t.getRect(find.byKey(keys[AvaTourTarget.plus]!)).top);
          await t.tap(find.byKey(AvaTourView.startKey));
          await t.pumpAndSettle();
          expectButton(t, AvaTourView.expandKey, '$why ⤢');
          await t.tap(find.byKey(AvaTourView.expandKey));
          await t.pumpAndSettle();
          var pages = 0;
          for (; find.byKey(AvaTourView.beginKey).evaluate().isEmpty; pages++) {
            expect(pages, lessThan(25), reason: why);
            final step = '$why бет ${pages + 1}';
            expect(t.takeException(), isNull, reason: step);
            if (find.byKey(AvaTourView.expandKey).evaluate().isNotEmpty) {
              final c = card(t);
              expect(c.top, closeTo(big.top, 0.5), reason: '$step: катта');
              expect(c.height, closeTo(big.height, 0.5), reason: '$step: катта');
              expectButton(t, AvaTourView.expandKey, step);
              expectButton(t, AvaTourView.gripKey, step);
              expect(body(t).viewportDimension, greaterThanOrEqualTo(kAvaTourCardMinBody - 0.5),
                  reason: '$step: матндан камида ≈3 қатор');
            }
            expectButton(t, AvaTourView.nextKey, step);
            expectButton(t, AvaTourView.skipKey, step);
            if (find.byKey(AvaTourView.ctaKey).evaluate().isNotEmpty) expectButton(t, AvaTourView.ctaKey, step);
            if (find.byKey(AvaTourView.backKey).evaluate().isNotEmpty) expectButton(t, AvaTourView.backKey, step);
            // ⑦ охирги бети: ⤡ — ихчамга қайтади, тошиш йўқ.
            if (t.widget<Text>(find.byKey(AvaTourView.titleKey)).data == cyr['tour_ai_title'] &&
                find.byKey(AvaTourView.ctaKey).evaluate().isNotEmpty) {
              await t.tap(find.byKey(AvaTourView.expandKey));
              await t.pumpAndSettle();
              expect(t.takeException(), isNull, reason: '$step ⤡');
              expectButton(t, AvaTourView.nextKey, '$step ⤡');
              expect(card(t).height, lessThan(big.height - 1), reason: '$step: ихчам');
            }
            await t.tap(find.byKey(AvaTourView.nextKey));
            await t.pumpAndSettle();
          }
          expect(pages, 19, reason: why);
          expect(t.takeException(), isNull, reason: '$why якун');
        });
      }
    }

    // Катта карточка ҳақиқий пастки меню устида (координатор 2026-12-19): [AvaBottomNav] баландлиги доимий эмас — шрифт
    // ва пастки тизим чизиғи билан ўсади. Карточка пасти меню (ва юқорига чиқиб турган «＋» квадрати) тепасидан пастга
    // тушмайди ва ўлчанган менюгача етади (захира 64 px эмас) — ҳар ёритиладиган бетда, «＋» бетида ҳам.
    for (final scale in [1.0, 1.5, 2.0]) {
      for (final inset in [0.0, 48.0]) {
        testWidgets('катта карточка ҳақиқий пастки меню устида: шрифт $scale, пастки чизиқ $inset, 360×740', (t) async {
          await pumpTour(t, screen: const Size(360, 740), scale: scale, realNav: true, bottomInset: inset);
          final why = 'nav s$scale i$inset';
          final nav = t.getRect(find.byType(AvaBottomNav));
          final square = t.getRect(find
              .ancestor(
                  of: find.descendant(of: find.byType(AvaBottomNav), matching: find.byIcon(Icons.add_rounded)),
                  matching: find.byType(Container))
              .first);
          final navTop = nav.top < square.top ? nav.top : square.top;
          await t.tap(find.byKey(AvaTourView.startKey));
          await t.pumpAndSettle();
          await t.tap(find.byKey(AvaTourView.expandKey));
          await t.pumpAndSettle();
          var pages = 0;
          var plusPage = false;
          for (; find.byKey(AvaTourView.beginKey).evaluate().isEmpty; pages++) {
            expect(pages, lessThan(25), reason: why);
            final step = '$why бет ${pages + 1}';
            expect(t.takeException(), isNull, reason: step);
            if (find.byKey(AvaTourView.expandKey).evaluate().isNotEmpty) {
              final c = card(t);
              expect(c.bottom, lessThanOrEqualTo(navTop), reason: '$step: карточка $c меню $nav («＋» $square) устида');
              expect(c.bottom, greaterThan(navTop - kAvaTourNavGap - 4), reason: '$step: ўлчанган менюгача (захира эмас)');
              expectButton(t, AvaTourView.nextKey, step);
              expectButton(t, AvaTourView.gripKey, step);
              plusPage |= t.widget<Text>(find.byKey(AvaTourView.titleKey)).data == cyr['tour_business_title'];
            }
            await t.tap(find.byKey(AvaTourView.nextKey));
            await t.pumpAndSettle();
          }
          expect(pages, 19, reason: why);
          expect(plusPage, isTrue, reason: '$why: «＋» бети текширилди');
          expect(t.takeException(), isNull, reason: '$why якун');
        });
      }
    }

    // ②…⑦ ҳамма бетлари (19), якун танлови ва танлов варағи: 640 баландликда тошиш йўқ, тугмалар карточка ичида
    // ва босилади, матндан камида ≈3 қатор кўринади.
    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      for (final width in [320.0, 360.0, 412.0]) {
        testWidgets('бутун тур: шрифт $scale, эни $width, баландлиги 640 — тошиш йўқ, ҳар бетда тугмалар босилади',
            (t) async {
          await pumpTour(t, screen: Size(width, 640), scale: scale);
          final why = 's$scale w$width';
          expect(t.takeException(), isNull, reason: '$why салом');
          await t.tap(find.byKey(AvaTourView.startKey));
          await t.pumpAndSettle();
          var pages = 0;
          for (; find.byKey(AvaTourView.beginKey).evaluate().isEmpty; pages++) {
            expect(pages, lessThan(25), reason: why);
            final step = '$why бет ${pages + 1}';
            expect(t.takeException(), isNull, reason: step);
            expectButton(t, AvaTourView.nextKey, step);
            expectButton(t, AvaTourView.skipKey, step);
            expectButton(t, AvaTourView.closeKey, step);
            if (find.byKey(AvaTourView.backKey).evaluate().isNotEmpty) expectButton(t, AvaTourView.backKey, step);
            if (find.byKey(AvaTourView.ctaKey).evaluate().isNotEmpty) expectButton(t, AvaTourView.ctaKey, step);
            final b = body(t);
            if (b.maxScrollExtent > 0) {
              expect(fade(t, AvaTourView.fadeBottomKey), 1, reason: '$step: давоми бор — сўниш');
              // ⑦ — ихчам карточка робот (ёритилган жой) тепасида ва шу жой билан чекланган: 640 экранда энг тор эн ва
              // катта шрифтда (320–360 px, 1.3+) матн ойнаси жуда паст — шунда ⤢ бор ва катта ҳолатда ≥ 3 қатор (юқоридаги
              // «катта карточка» тести); қолган бетларда ихчамда ҳам ≈3 қатор.
              final robotPage = t.widget<Text>(find.byKey(AvaTourView.titleKey)).data == cyr['tour_ai_title'];
              if (robotPage) {
                expectButton(t, AvaTourView.expandKey, '$step: ⤢ бор');
              } else {
                expect(b.viewportDimension, greaterThanOrEqualTo(kAvaTourCardMinBody - 0.5),
                    reason: '$step: матндан камида 3 қатор кўринади');
              }
            }
            await t.tap(find.byKey(AvaTourView.nextKey));
            await t.pumpAndSettle();
          }
          expect(pages, 19, reason: '$why: ②…⑦ — 19 бет');
          expect(t.takeException(), isNull, reason: '$why якун');
          expectButton(t, AvaTourView.beginKey, '$why якун');
          expectButton(t, AvaTourView.laterKey, '$why якун');
          // Танловлар матн ичида — айлантириб топилади ва танланади; «Бошлаш» ёқилади.
          for (final p in AvaTourPersona.values) {
            await t.ensureVisible(find.byKey(AvaTourView.choiceKey(p)));
            await t.pumpAndSettle();
            expect(find.byKey(AvaTourView.choiceKey(p)).hitTestable(), findsOneWidget, reason: '$why ${p.name}');
          }
          await t.ensureVisible(find.byKey(AvaTourView.choiceKey(AvaTourPersona.job)));
          await t.pumpAndSettle();
          await t.tap(find.byKey(AvaTourView.choiceKey(AvaTourPersona.job)));
          await t.pumpAndSettle();
          expect(t.widget<FilledButton>(find.byKey(AvaTourView.beginKey)).onPressed, isNotNull, reason: why);
          // «Иш ва даромад топиш» → ④ варағи (тур ичида): бандлар ва «Бекор қилиш» босилади.
          await t.tap(find.byKey(AvaTourView.beginKey));
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: '$why варақ');
          for (final i in kAvaTourSheets[AvaTourCtaTarget.skillsSheet]!) {
            await t.ensureVisible(find.byKey(AvaTourView.sheetItemKey(i)));
            await t.pumpAndSettle();
            expectButton(t, AvaTourView.sheetItemKey(i), '$why варақ ${i.name}', inCard: false);
          }
          await t.ensureVisible(find.byKey(AvaTourView.sheetCancelKey));
          await t.pumpAndSettle();
          expectButton(t, AvaTourView.sheetCancelKey, '$why варақ', inCard: false);
        });
      }
    }
  });
}
