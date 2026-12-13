// UI/UX аудит 2026-11-28 (эга: «барча янги реклама банерлари UI/UX профессионал даражада» + «расм 100×64 қатъий»
// + «ёзув телефон шрифтидан қатъи назар бир хил»): реклама каруселлари ва бош саҳифа карточкалари.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/widgets/ava_section.dart';
import 'package:ava_gurlan/features/home/widgets/home_ad_carousel.dart';
import 'package:ava_gurlan/features/home/widgets/home_info_ticker.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/ad_center/home_banner_paid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _loadInter(WidgetTester t) async {
  final loader = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
  // Flutter 3.50: шрифт юклангач «шрифт ўзгарди» (flutter/system fontsChange) хабари тестнинг сохта вақтидан ташқарида
  // келади ва тест охирида келиб қолса, ёпилмаган кадр қолдиради («An animation is still running…»). Ҳақиқий вақтда бир
  // лаҳза кутилади — хабар экран қурилмасдан ишланади.
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
}

Map<String, dynamic> _lang(String l) =>
    jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

HomeAdSlide _s(String id) => HomeAdSlide(id: id);

/// Lang калити ўрнига ҳақиқий матн (тестда AppLocalizations йўқ — `tr` калитни қайтаради).
Future<void> _pump(WidgetTester t, Widget child, {double width = 360, double scale = 1.0}) async {
  await t.binding.setSurfaceSize(Size(width, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(_app(child, width: width, scale: scale));
}

Widget _app(Widget child, {double width = 360, double scale = 1.0}) => MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
        child: Scaffold(body: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: child)),
      ),
    );

void main() {
  group('реклама каруселлари', () {
    testWidgets('матн масштаби 1.0 га қисилган (1.3 да ҳам) ва баландлик экран энидан (2,8:1)', (t) async {
      for (final slides in [const <HomeAdSlide>[], [_s('a')], [_s('a'), _s('b')]]) {
        await _pump(t, 
          HomeAdCarousel(placement: HomeAdPlacement.markets, slides: slides, onOpen: (_) {}, onAdvertise: () {}),
          scale: 1.3,
        );
        expect(t.takeException(), isNull);
        final text = find.byType(Text).first;
        expect(MediaQuery.textScalerOf(t.element(text)).scale(10), 10);
        final box = t.getSize(find.byKey(const ValueKey('home_ad_carousel_markets')));
        expect(box.height, closeTo(homeAdCardHeight(360) + kHomeSectionGap, 0.01), reason: 'юқори чет 12 (эга 2026-11-29) + карта');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('N реклама — индикатор нуқталари (N та), жорийси алмашади; 1 реклама — индикатор йўқ', (t) async {
      await _pump(t, HomeAdCarousel(
          placement: HomeAdPlacement.markets, slides: [_s('a'), _s('b'), _s('c')], onOpen: (_) {}, onAdvertise: () {}));
      expect(find.byKey(const ValueKey('home_ad_dots')), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        expect(find.byKey(ValueKey('home_ad_dot_$i')), findsOneWidget);
      }
      double w(int i) => t.getSize(find.byKey(ValueKey('home_ad_dot_$i'))).width;
      expect(w(0), greaterThan(w(1)), reason: 'жорийси кенгроқ');
      await t.pump(HomeAdCarousel.defaultInterval);
      await t.pumpAndSettle();
      expect(w(1), greaterThan(w(0)));
      await t.pumpWidget(const SizedBox());
      await _pump(t, HomeAdCarousel(
          placement: HomeAdPlacement.markets, slides: [_s('a')], onOpen: (_) {}, onAdvertise: () {}));
      expect(find.byKey(const ValueKey('home_ad_dots')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('10 та реклама (чегара) — нуқталар постер энига сиғади, тошиш йўқ', (t) async {
      await _pump(t, HomeAdCarousel(
          placement: HomeAdPlacement.markets,
          slides: [for (var i = 0; i < kHomeAdMaxDots; i++) _s('$i')],
          onOpen: (_) {},
          onAdvertise: () {}));
      expect(t.takeException(), isNull);
      expect(t.getSize(find.byKey(const ValueKey('home_ad_dots'))).width, lessThanOrEqualTo(120));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('кўп реклама (чекловсиз, 11+) — нуқталар ўрнида «1 / N» ҳисоблагич, постерга сиғади', (t) async {
      await _pump(t, HomeAdCarousel(
          placement: HomeAdPlacement.markets,
          slides: [for (var i = 0; i < kHomeAdMaxDots + 15; i++) _s('$i')],
          onOpen: (_) {},
          onAdvertise: () {}));
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('home_ad_dots_counter')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_ad_dot_0')), findsNothing);
      expect(t.getSize(find.byKey(const ValueKey('home_ad_dots'))).width, lessThanOrEqualTo(120));
      await t.pumpWidget(const SizedBox());
    });

    test('автоматик айланиш жойлашув бўйича кечикиш билан (учаласи бир лаҳзада алмашмайди)', () {
      expect(homeAdCarouselStagger(HomeAdPlacement.markets), 0);
      // Эга 2026-11-29: 4-карусел (beforeServices) ҳам — 0 / ¼ / ½ / ¾.
      expect(homeAdCarouselStagger(HomeAdPlacement.services), closeTo(1 / 4, 1e-9));
      expect(homeAdCarouselStagger(HomeAdPlacement.transport), closeTo(2 / 4, 1e-9));
      expect(homeAdCarouselStagger(HomeAdPlacement.beforeServices), closeTo(3 / 4, 1e-9));
    });

    testWidgets('services карусели ¼ интервалдан кейин биринчи марта ўтади', (t) async {
      await _pump(t, HomeAdCarousel(
          placement: HomeAdPlacement.services, slides: [_s('a'), _s('b'), _s('c')], onOpen: (_) {}, onAdvertise: () {}));
      Finder slide(String id) => find.byKey(ValueKey('home_ad_slide_$id'));
      bool visible(String id) => slide(id).evaluate().isNotEmpty && (t.getCenter(slide(id)).dx - 180).abs() < 1;
      expect(visible('b'), isTrue);
      await t.pump(const Duration(milliseconds: 900));
      expect(visible('b'), isTrue, reason: '¼ × 4 с = 1 с ҳали ўтмади (эга 2026-11-29: 4 карусел)');
      await t.pump(const Duration(milliseconds: 100));
      await t.pumpAndSettle();
      expect(visible('c'), isTrue);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('loading — скелет («Реклама бериш» ҳам, слайд ҳам йўқ)', (t) async {
      await _pump(t, HomeAdCarousel(
          placement: HomeAdPlacement.markets, slides: const [], loading: true, onOpen: (_) {}, onAdvertise: () {}));
      expect(find.byKey(const ValueKey('home_ad_skeleton')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_ad_placeholder')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    test('HomeAdCarouselFeed.loaded: муваффақият ва хатода true', () async {
      final ok = HomeAdCarouselFeed(load: () async => <HomeBannerPaidAd>[]);
      expect(ok.loaded.value, isFalse);
      await ok.refresh();
      expect(ok.loaded.value, isTrue);
      ok.dispose();
      final bad = HomeAdCarouselFeed(load: () async => throw StateError('offline'));
      await bad.refresh();
      expect(bad.loaded.value, isTrue, reason: 'хато — «Реклама бериш» ўрни кўринсин');
      bad.dispose();
    });

    testWidgets('тармоқ осилса — loadedTimeout дан кейин скелет ёпилади', (t) async {
      final never = HomeAdCarouselFeed(load: () => Future<List<HomeBannerPaidAd>>.delayed(const Duration(hours: 1), () => []));
      never.refresh();
      await t.pump(HomeAdCarouselFeed.loadedTimeout - const Duration(milliseconds: 1));
      expect(never.loaded.value, isFalse);
      await t.pump(const Duration(milliseconds: 2));
      expect(never.loaded.value, isTrue);
      await t.pump(const Duration(hours: 1));
      never.dispose();
    });

    for (final width in [360.0, 412.0]) {
      testWidgets('намуна баннер матни 3 тилда 2 қаторда КЕСИЛМАЙДИ ($width px, Inter)', (t) async {
        await _loadInter(t);
        for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
          final title = _lang(l)['home_ad_slot_title'] as String;
          // Карусел калитни чизади — ўлчаш учун ҳақиқий матнни шу стилда, шу энда ўлчаймиз.
          await _pump(t, 
              HomeAdCarousel(placement: HomeAdPlacement.markets, slides: const [], onOpen: (_) {}, onAdvertise: () {}),
              width: width);
          final w = t.getSize(find.byKey(const ValueKey('home_ad_sample_title_0'))).width;
          final style = t.widget<Text>(find.byKey(const ValueKey('home_ad_sample_title_0'))).style!;
          final tp = TextPainter(
            text: TextSpan(text: title, style: style.copyWith(fontFamily: 'Inter')),
            textDirection: TextDirection.ltr,
            maxLines: 2,
          )..layout(maxWidth: w);
          expect(tp.didExceedMaxLines, isFalse, reason: '$l: «$title» $w px да 2 қаторга сиғиши керак');
          tp.dispose();
          await t.pumpWidget(const SizedBox());
        }
      });
    }
  });

  group('«Барча хизматлар ›» — «Бозорлар» сарлавҳаси қаторининг ўнг четида (эга 2026-11-28)', () {
    const link = SizedBox.expand(key: ValueKey('trail'));
    HomeLiteCardData d(String id) => HomeLiteCardData(id: id, title: id, caption: '', icon: Icons.add, onTap: () {});

    testWidgets('сарлавҳа билан бир қаторда, ўнг четда; босиш майдони 48; сарлавҳа ↔ карточка 1 px (эга 2026-11-29)',
        (t) async {
      await _pump(t, HomeLiteSection(title: 'Бозорлар', cards: [d('a')], titleTrailing: link, titleTrailingLabel: 'Барча хизматлар'));
      final title = t.getRect(find.byKey(const ValueKey('home_lite_section_title')));
      final trail = t.getRect(find.byKey(const ValueKey('trail')));
      final card = t.getRect(find.byKey(const ValueKey('home_lite_card_a')));
      expect(trail.right, 360 - 16, reason: 'контент ўнг четида');
      expect(trail.top, title.top - (kHomeSectionHeaderBand - title.height) / 2, reason: 'сарлавҳа қатори билан бир хил тепада');
      expect(trail.height, kHomeSectionLinkTap);
      expect(trail.width, greaterThanOrEqualTo(48));
      expect(trail.right - trail.width, greaterThan(title.left + 80), reason: 'сарлавҳага жой қолади');
      final section = t.getTopLeft(find.byType(HomeLiteSection));
      expect(card.top - section.dy, kHomeSectionGap + kHomeSectionHeaderBand + kHomeSectionTitleGap);
    });

    // Эга 2026-12-01: Супермаркет карточкаси доимий — бошқа бозорлар ёпиқ бўлса ҳам блок сарлавҳа билан чиқади.
    // Эга 2026-12-03: Супермаркет ҳам дарвоза бўйича — бу ерда фақат у очиқ.
    testWidgets('бошқа бозорлар ёпиқ — Супермаркет билан, ҳавола барибир ўнг четда қолади', (t) async {
      await _pump(
          t,
          HomeMarketsBlock(
            onOpen: (_) {},
            isVisible: (id) => id == 'supermarket',
            loadTaxonomy: () async => MarketTaxonomy.fromMap(const {'version': 1, 'markets': {}}),
            titleTrailing: link,
            titleTrailingLabel: 'Барча хизматлар',
          ));
      expect(find.byKey(const ValueKey('home_lite_section_title')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_lite_card_market_supermarket')), findsOneWidget);
      expect(t.getRect(find.byKey(const ValueKey('trail'))).right, 360 - 16);
      expect(t.getRect(find.byKey(const ValueKey('trail'))).height, kHomeSectionLinkTap);
    });

    testWidgets('трейлинг йўқ — сарлавҳа ↔ карточка 1 px, бўлимлар орасида 12', (t) async {
      await _pump(t, HomeLiteSection(title: 'X', cards: [d('a')]));
      final section = t.getTopLeft(find.byType(HomeLiteSection));
      final card = t.getRect(find.byKey(const ValueKey('home_lite_card_a')));
      expect(card.top - section.dy, kHomeSectionGap + kHomeSectionHeaderBand + kHomeSectionTitleGap);
      expect(kHomeSectionGap, 12, reason: 'эга 2026-11-29 «12рх»');
      expect(kHomeSectionTitleGap, 1, reason: 'эга 2026-11-29 «1 px бўлсин»');
    });
  });
  group('бош саҳифа карточкаси: изоҳ қаторлари', () {
    const style = TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.25);
    testWidgets('сарлавҳа 1 қатор — изоҳ 2; сарлавҳа 2 қатор — изоҳ 1 (чегара: айнан сиғадиган эн)', (t) async {
      expect(homeLiteCaptionMaxLines(title: 'Такси', titleStyle: style, maxWidth: 200), 2);
      expect(homeLiteCaptionMaxLines(title: 'Юк ташиш — шаҳарлараро / халқаро', titleStyle: style, maxWidth: 150), 1);
      final tp = TextPainter(
          text: const TextSpan(text: 'Гўшт бозори', style: style), textDirection: TextDirection.ltr)
        ..layout();
      final exact = tp.width;
      tp.dispose();
      expect(homeLiteCaptionMaxLines(title: 'Гўшт бозори', titleStyle: style, maxWidth: exact + 0.5), 2);
      expect(homeLiteCaptionMaxLines(title: 'Гўшт бозори', titleStyle: style, maxWidth: exact - 4), 1);
    });

    testWidgets('360 px, 1.3: ҳамма карточка бир хил 76, тошиш йўқ, расм 100×64', (t) async {
      await _loadInter(t);
      HomeLiteCardData d(String id, String title, String cap) =>
          HomeLiteCardData(id: id, title: title, caption: cap, icon: Icons.add, onTap: () {});
      await _pump(t, 
        HomeLiteSection(title: 'Транспорт', cards: [
          d('a', 'Такси', 'Шаҳар ва туман ичида тез такси, арзон нархларда, кечаю кундуз'),
          d('b', 'Юк ташиш — шаҳарлараро / халқаро', 'Вилоятлар ва чет элга юк жўнатиш'),
          d('c', 'Мол', ''),
        ]),
        scale: 1.3,
      );
      expect(t.takeException(), isNull);
      for (final id in ['a', 'b', 'c']) {
        expect(t.getSize(find.byKey(ValueKey('home_lite_card_$id'))).height, kHomeLiteCardHeight);
        expect(t.getSize(find.byKey(ValueKey('home_lite_image_$id'))), const Size(100, 64));
      }
      expect(t.widget<Text>(find.byKey(const ValueKey('home_lite_caption_a'))).maxLines, 2);
      expect(t.widget<Text>(find.byKey(const ValueKey('home_lite_caption_b'))).maxLines, 1);
    });
  });

  group('баннер матни кичраймайди ва сарлавҳа кесилмайди (эга 2026-11-29)', () {
    test('42 px: сарлавҳа 2 қатор сўраса — 2 қатор тўлиқ, изоҳга жой йўқ; 1 қатор — изоҳ ҳам', () {
      expect(homeBannerTextLines(maxHeight: 42, hasCaption: true, titleNeedsLines: 2), (titleLines: 2, showCaption: false));
      expect(homeBannerTextLines(maxHeight: 42, hasCaption: true, titleNeedsLines: 1), (titleLines: 1, showCaption: true));
      expect(homeBannerTextLines(maxHeight: 42, hasCaption: false), (titleLines: 2, showCaption: false));
    });
    test('чегара: 2 сарлавҳа + изоҳ айнан сиғса — 2 + 1, 1 px кам — изоҳ йўқ', () {
      const h = 16 * 1.2 * 2 + 13 * 1.2;
      expect(homeBannerTextLines(maxHeight: h, hasCaption: true), (titleLines: 2, showCaption: true));
      expect(homeBannerTextLines(maxHeight: h - 1, hasCaption: true), (titleLines: 2, showCaption: false));
    });
    test('1.3 шрифтда фақат 1 қатор сиғади — сарлавҳа 1 қатор «…», шрифт кичраймайди', () {
      expect(homeBannerTextLines(maxHeight: 42, hasCaption: true, textScaler: const TextScaler.linear(1.3)),
          (titleLines: 1, showCaption: false));
      expect(HomeInfoTicker.titleFontSize, 16);
      expect(HomeInfoTicker.captionFontSize, 13);
    });
    testWidgets('«Мижозлар сизни AVAдан топсин» 360 px да 2 қаторда ТЎЛИҚ (Inter)', (t) async {
      await _loadInter(t);
      await _pump(t, SizedBox(height: HomeInfoTicker.height, child: HomeInfoTicker(ads: const [], onCta: () {})));
      // Тестда таржима йўқ (калит чизилади) — ҳақиқий матн шу эн ва шрифтда ўлчанади.
      final w = t.getSize(find.byKey(const ValueKey('home_banner_title'))).width;
      final tp = TextPainter(
        text: const TextSpan(text: 'Мижозлар сизни AVAдан топсин', style: TextStyle(fontFamily: 'Inter', fontSize: 16, fontWeight: FontWeight.w600, height: 1.2)),
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: w);
      final needs = tp.computeLineMetrics().length;
      expect(tp.didExceedMaxLines, isFalse);
      tp.dispose();
      expect(homeBannerTextLines(maxHeight: 42, hasCaption: true, titleNeedsLines: needs).titleLines, needs, reason: 'сарлавҳа тўлиқ');
      final rp = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('home_banner_title')));
      expect(rp.didExceedMaxLines, isFalse);
      expect(t.takeException(), isNull);
    });
  });

  for (final width in [360.0, 412.0]) {
    testWidgets('«Вакансиялар: Бўш иш ўринлари» (узун, 3 тил, $width px): 2 қатор сарлавҳа → изоҳ 1 қатор, ҳеч қатор кесилмайди',
        (t) async {
      await _loadInter(t);
      const titles = ['Вакансиялар: Бўш иш ўринлари', 'Vakansiyalar: Böş iş örinlari', 'Вакансии: свободные рабочие места'];
      const caps = ['Иш берувчилардан янги иш ўринлари', 'Iş beruvçilardan yangi iş örinlari', 'Новые места от работодателей'];
      for (var i = 0; i < 3; i++) {
        await _pump(
            t,
            HomeLiteSection(title: 'T', cards: [
              HomeLiteCardData(id: 'v', title: titles[i], caption: caps[i], icon: Icons.work, onTap: () {}),
            ]),
            width: width);
        final titleR = t.getRect(find.byKey(const ValueKey('home_lite_title_v')));
        final capR = t.getRect(find.byKey(const ValueKey('home_lite_caption_v')));
        final card = t.getRect(find.byKey(const ValueKey('home_lite_card_v')));
        final titleP = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('home_lite_title_v')));
        final lines = titleP.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: titles[i].length)).map((b) => b.top).toSet().length;
        final capText = t.widget<Text>(find.byKey(const ValueKey('home_lite_caption_v')));
        expect(capText.maxLines, lines >= 2 ? 1 : 2, reason: '${titles[i]}: $lines қатор');
        expect(capR.bottom, lessThanOrEqualTo(card.bottom - 1), reason: 'изоҳ вертикал кесилмайди');
        expect(titleR.top, greaterThanOrEqualTo(card.top + 1));
        expect(t.takeException(), isNull);
      }
    });
  }
  testWidgets('карточка расми БУТУНЛАЙ кўринади: contain (ён бўшлиқ ўша расм cover билан тўлади)', (t) async {
    await _pump(
        t,
        HomeLiteSection(title: 'Т', cards: [
          HomeLiteCardData(id: 'm', title: 'Мол бозори', caption: '', imagePath: 'assets/images/markets/market_livestock_v3.webp', onTap: () {}),
        ]));
    final img = t.widget<Image>(find.byKey(const ValueKey('home_lite_img_contain_m')));
    expect(img.fit, BoxFit.contain);
    final imgs = t.widgetList<Image>(find.descendant(of: find.byKey(const ValueKey('home_lite_image_m')), matching: find.byType(Image)));
    expect(imgs.map((e) => e.fit), [BoxFit.cover, BoxFit.contain]);
    expect(t.getSize(find.byKey(const ValueKey('home_lite_image_m'))), const Size(100, 64));
  });
}