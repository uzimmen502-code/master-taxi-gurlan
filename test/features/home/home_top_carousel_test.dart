// Эга 2026-11-30: «Энг тепадаги каруселли банерни пастдаги банерларга тенглаштир»; «ҳамён ҳам шу каруселнинг ичидаги
// битта слайд»; «битта расм битта матн алмашиб турсин» (ҳамён → расм → матн → … → ҳамён, «тўғри»);
// «ҳамён ҳам 113 px га баландлашсин, алмашганда пастдагилар сурилмаслиги учун»; 12 с ҳамён, кейин ҳар 4 с («маъқул»).
import 'dart:io';
import 'dart:math' as math;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/ad_center/home_banner_paid.dart';
import 'package:ava_gurlan/features/home/widgets/home_ad_carousel.dart';
import 'package:ava_gurlan/features/home/widgets/home_info_ticker.dart';
import 'package:ava_gurlan/features/home/widgets/home_top_carousel.dart';
import 'package:ava_gurlan/features/home/widgets/wallet_card.dart';
import 'package:ava_gurlan/models/home_ticker_ad.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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

const _wallet = WalletCard(
  key: ValueKey('wallet'),
  fillHeight: true,
  balanceAmount: '19 562', balanceCurrency: 'сўм', lastTxAmount: '—',
  displayName: 'Азиз Каримов', dateText: 'Бугун: 30.11.2026', locationText: 'Гурлан',
);

HomeTickerAd _ad(String id, {int priority = 0}) => HomeTickerAd(
      id: id, text: 'Такси керакми? Илова орқали чақиринг $id.', audience: 'all', durationSec: 6, scrollSpeed: 45,
      animationStyle: 'auto', fontSize: 13, priority: priority, active: true,
    );

final _t0 = DateTime(2026, 11, 30, 10);
HomeBannerPaidAd _paid(String id, {int weight = 1, DateTime? end}) => HomeBannerPaidAd(
      id: id,
      imageUrl: 'https://example.invalid/$id.jpg',
      linkUrl: 'https://ava.uz',
      weight: weight,
      startAt: _t0.subtract(const Duration(days: 1)),
      endAt: end ?? _t0.add(const Duration(days: 1)),
    );

List<String> _ids(List<HomeTopSlide> s) => [for (final x in s) x.id];

class _Probe {
  final opened = <String>[];
  var advertise = 0;
}

Widget _screen({
  List<HomeTickerAd> texts = const [],
  List<HomeBannerPaidAd> paid = const [],
  int reveal = 0,
  _Probe? probe,
  bool Function(HomeBannerPaidAd, DateTime)? eligible,
  double width = 360,
  ValueListenable<bool>? showAdvertise,
}) =>
    MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), disableAnimations: true),
        // Сирт эни ҳам [width] — [_pump].
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              HomeTopCarousel(
                wallet: _wallet,
                texts: texts,
                paid: paid,
                walletReveal: reveal,
                showAdvertise: showAdvertise,
                random: math.Random(1),
                paidEligible: eligible,
                onOpenPaid: (a) => probe?.opened.add(a.id),
                onAdvertise: () => probe?.advertise++,
              ),
              const Text('Қидирув', key: ValueKey('below')),
            ]),
          ),
        ),
      ),
    );

/// Тест сирти эни = экран эни (сукут 800 px — кенг экран чегараси 560 px га тушиб қолади).
Future<void> _pump(WidgetTester t, Widget w, {double width = 360}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(w);
}

double _belowY(WidgetTester t) => t.getTopLeft(find.byKey(const ValueKey('below'))).dy;

/// Марказдаги (жорий) слайд — экран марказига энг яқини.
bool _centered(WidgetTester t, Finder f, {double width = 360}) {
  if (f.evaluate().isEmpty) return false;
  return f.evaluate().any((e) {
    final box = e.renderObject! as RenderBox;
    final c = box.localToGlobal(box.size.center(Offset.zero)).dx;
    return (c - width / 2).abs() < 2;
  });
}

void main() {
  group('homeTopSlides — тартиб', () {
    test('ҳамён → расм → матн → расм → матн; жуфтлар = каттаси, камроғи айланади', () {
      final s = homeTopSlides(paid: [_paid('a'), _paid('b')], orderedTexts: [_ad('1'), _ad('2'), _ad('3')]);
      expect(_ids(s), ['wallet', 'paid_a', 'text_1', 'paid_b', 'text_2', 'paid_a', 'text_3']);
    });
    test('пуллик йўқ — 4 намуна расм; матн йўқ — сукут матн', () {
      expect(_ids(homeTopSlides(paid: const [], orderedTexts: const [])),
          ['wallet', 'sample_0', 'text_default', 'sample_1', 'text_default', 'sample_2', 'text_default', 'sample_3', 'text_default']);
    });
    test('битта расм, битта матн — 3 слайд; кетма-кет бир хил расм йўқ', () {
      expect(_ids(homeTopSlides(paid: [_paid('a')], orderedTexts: [_ad('1')])), ['wallet', 'paid_a', 'text_1']);
    });
    test('кўпроқ тўлаган кўпроқ чиқади (пастдаги банерлар улуши билан бир хил)', () {
      final s = homeTopSlides(paid: [_paid('a', weight: 2), _paid('b')], orderedTexts: const []);
      expect(_ids(s), ['wallet', 'paid_a', 'text_default', 'paid_b', 'text_default', 'paid_a', 'text_default']);
      final paidIds = [for (final x in s) if (x.kind == HomeTopSlideKind.paid) x.paid!.id];
      expect(paidIds.where((e) => e == 'a').length, greaterThan(paidIds.where((e) => e == 'b').length));
    });
    test('намуна расмлар — мавжуд 16 расмдан (тўрт хил)', () {
      final a = homeTopSampleAssets();
      expect(a.length, kHomeAdSamplesPerCarousel);
      expect(a.toSet().length, a.length);
      for (final p in a) {
        expect(File(p).existsSync(), isTrue, reason: p);
      }
    });
  });

  testWidgets('баландлик = пастдаги банер (360 px экранда ≈113 px); ҳамён шу баландликда, Inter шрифтида сиғади', (t) async {
    await _loadInter(t);
    for (final w in [320.0, 360.0, 412.0]) {
      await _pump(t, _screen(width: w), width: w);
      final h = t.getSize(find.byKey(const ValueKey('home_top_carousel'))).height;
      expect(h, closeTo(homeAdCardHeight(w), 0.01));
      expect(t.getSize(find.byKey(const ValueKey('wallet'))).height, closeTo(h, 0.01), reason: 'эни $w');
      expect(t.takeException(), isNull, reason: 'ҳамён $w да тошиб кетмасин');
    }
    expect(homeAdCardHeight(360), closeTo(113.1, 0.1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('очилганда ҳамён 12 с, кейин ҳар 4 с: расм → матн; пастдаги мазмун қимирламайди', (t) async {
    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')]));
    final y0 = _belowY(t);
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue);

    await t.pump(const Duration(seconds: 11));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue, reason: '12 с тугамаган');

    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_paid_a'))), isTrue, reason: '12 с дан кейин расм');
    expect(_belowY(t), y0);

    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_text_slide'))), isTrue, reason: '4 с дан кейин матн');
    expect(find.textContaining('Такси керакми?'), findsWidgets);
    expect(_belowY(t), y0);

    // Эга 2026-12-08: ҳамён фақат очилганда — давр тугагач яна расм, реклама орасида ҳамён йўқ.
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_paid_a'))), isTrue, reason: 'давр тугади — яна расм');
    for (var k = 0; k < 6; k++) {
      await t.pump(const Duration(seconds: 4));
      await t.pump();
      expect(_centered(t, find.byKey(const ValueKey('wallet'))), isFalse, reason: 'кейинги даврларда ҳамён йўқ ($k)');
    }
    expect(_belowY(t), y0);
    await t.pumpWidget(const SizedBox());
  });

  // Тур v2 (эга 2026-12-19) ⑥ «Бизнесингизни танитинг»: карусел «Реклама бериш» слайдида ушлаб турилади.
  testWidgets('showAdvertise: «Реклама бериш» слайдига ўтади ва шу ерда туради; ҳамёнга қайтиш — walletReveal', (t) async {
    final show = ValueNotifier<bool>(false);
    addTearDown(show.dispose);
    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')], showAdvertise: show));
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue);
    show.value = true;
    await t.pump();
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_text_slide'))), isTrue, reason: 'матн слайдида «Реклама бериш»');
    await t.pump(const Duration(seconds: 20));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_text_slide'))), isTrue, reason: 'ушлаб турилади');
    show.value = false;
    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')], showAdvertise: show, reveal: 1));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue, reason: 'ҳамён бетида — ҳамён');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ҳамёндан қайтганда (walletReveal) — ҳамён яна 12 с', (t) async {
    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')]));
    await t.pump(const Duration(seconds: 12));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_paid_a'))), isTrue);

    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')], reveal: 1));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue);
    await t.pump(const Duration(seconds: 11));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_paid_a'))), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('тегинилганда айланиш тўхтайди, қўйиб юборилгач давом этади', (t) async {
    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')]));
    final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey('wallet'))));
    await t.pump(const Duration(seconds: 20));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('wallet'))), isTrue, reason: 'босиб турилганда алмашмайди');
    await g.up();
    await t.pump(HomeAdCarousel.defaultResumeDelay);
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_paid_a'))), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('пуллик расм босилса — рекламачи; матн слайдидаги «Реклама бериш» — реклама маркази', (t) async {
    final p = _Probe();
    await _pump(t, _screen(texts: [_ad('1')], paid: [_paid('a')], probe: p));
    await t.pump(const Duration(seconds: 12));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('home_top_paid_a')).hitTestable().first);
    expect(p.opened, ['a']);
    // Тегиниш айланишни тўхтатади — қўйиб юборилгач 8 с дан кейин давом этади.
    await t.pump(HomeAdCarousel.defaultResumeDelay);
    await t.pump();
    await t.tap(find.byKey(HomeTickerTextSlide.ctaKey).hitTestable().first);
    expect(p.advertise, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('намуна расмда ҳам «Реклама бериш»', (t) async {
    final p = _Probe();
    await _pump(t, _screen(probe: p));
    await t.pump(const Duration(seconds: 12));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_ad_sample_0'))), isTrue);
    await t.tap(find.byKey(const ValueKey('home_ad_sample_cta_0')).hitTestable().first);
    expect(p.advertise, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('вақти тугаган/бошқа ҳудуд рекламаси айланишга кирмайди (paidEligible)', (t) async {
    await _pump(t, _screen(
      paid: [_paid('a'), _paid('gone')],
      texts: [_ad('1')],
      eligible: (ad, _) => ad.id != 'gone',
    ));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 12));
      await t.pump();
      expect(find.byKey(const ValueKey('home_top_paid_gone')), findsNothing);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('маълумот ҳамён турганда келса — дарров қўлланади (намуна → пуллик)', (t) async {
    await _pump(t, _screen());
    await t.pump(const Duration(seconds: 2));
    await _pump(t, _screen(paid: [_paid('a')], texts: [_ad('1')]));
    await t.pump(const Duration(seconds: 10));
    await t.pump();
    expect(_centered(t, find.byKey(const ValueKey('home_top_paid_a'))), isTrue, reason: 'жами 12 с ҳамён, кейин пуллик');
    await t.pumpWidget(const SizedBox());
  });

  // Эга 2026-11-30 (2-тур): «Админ матни тўлиқ кўрсатилсин, Мегафон матнга қараб мослаб кичрайтирилсин, "Реклама бериш"
  // майдончаси ҳам пастдаги банерларникидай кўринишда бўлсин лекин янада кичикроқ».
  group('homeTopTextLayout', () {
    // Сохта ўлчов: ҳар 10 px эн учун 1 белги, қатор 20 px × шрифт улуши; матн [n] белги.
    double Function(double, double) h(int n) => (w, s) => (n / (w / (10 * s))).ceil() * 20 * s;
    test('қисқа матн — шрифт 1.0, тугма карнай остида, карнай энг катта', () {
      final l = homeTopTextLayout(width: 300, height: 93, ctaWidth: 140, ctaBand: 24, heightAt: h(20));
      expect([l.scale, l.stacked, l.fits, l.artWidth], [1.0, false, true, 140.0]);
    });
    test('узун матн — аввал тугма пастга тушиб карнай торайди (шрифт 1.0 қолади)', () {
      final l = homeTopTextLayout(width: 300, height: 93, ctaWidth: 140, ctaBand: 24, heightAt: h(75));
      expect([l.scale, l.stacked, l.fits], [1.0, true, true]);
      expect(l.artWidth, lessThan(140));
      expect(l.artWidth, greaterThanOrEqualTo(kHomeTopTextArtMin));
    });
    test('карнай энг кичик бўлса ҳам сиғмаса — шрифт кичраяди, 0.75 дан пастга эмас', () {
      final l = homeTopTextLayout(width: 300, height: 93, ctaWidth: 140, ctaBand: 24, heightAt: h(110));
      expect(l.fits, isTrue);
      expect(l.scale, lessThan(1.0));
      expect(l.scale, greaterThanOrEqualTo(kHomeTopTextMinScale - 1e-9));
      final none = homeTopTextLayout(width: 300, height: 93, ctaWidth: 140, ctaBand: 24, heightAt: h(5000));
      expect([none.fits, none.scale, none.artWidth], [false, kHomeTopTextMinScale, kHomeTopTextArtMin]);
    });
  });

  testWidgets('прод матнлари (38…123 белги) Inter шрифтида 360 px да тўлиқ; узунида карнай кичик', (t) async {
    await _loadInter(t);
    final cw = homeAdCardWidth(360);
    Future<({bool cut, double art})> render(String text) async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light.copyWith(textTheme: AppTheme.light.textTheme.apply(fontFamily: 'Inter')),
        home: DefaultTextStyle(
          style: const TextStyle(fontFamily: 'Inter'),
          child: Center(child: SizedBox(width: cw, height: cw / kHomeAdCardAspect,
              child: HomeTickerTextSlide(text: HomeBannerText.fromAdText(text)))),
        ),
      ));
      final p = t.renderObject<RenderParagraph>(find.descendant(of: find.byKey(HomeTickerTextSlide.titleKey), matching: find.byType(RichText)));
      return (cut: p.didExceedMaxLines, art: t.getSize(find.byKey(HomeTickerTextSlide.artKey)).width);
    }
    final short = await render('Тошкентга такси?  -- Шаҳарлараро такси!');
    final long = await render('Ишга таклиф қиламиз:AVA жамоасига қўшилинг — агент бўлинг!\nЎз ҳудудингизда ишланг ва даромад топиш имкониятидан фойдаланинг');
    expect(short.cut, isFalse);
    expect(long.cut, isFalse, reason: 'тўлиқ кўрсатилсин');
    expect(t.takeException(), isNull);
    expect(long.art, lessThan(short.art), reason: 'карнай матнга қараб кичраяди');
    expect(find.byKey(HomeTickerTextSlide.ctaKey), findsOneWidget);
    expect(t.getSize(find.byKey(HomeTickerTextSlide.ctaKey)).height, kHomeTopTextCtaHeight);
    expect(t.widget<Material>(find.byKey(HomeTickerTextSlide.ctaKey)).color, kHomeAdSampleCtaBg, reason: 'пастдаги банер тугмаси кўриниши');
  });

  test('эски 86 px баннер виджети харид намунасида қолди', () {
    expect(HomeInfoTicker.height, 86);
  });
}
