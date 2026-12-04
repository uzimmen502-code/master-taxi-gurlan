import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/widgets/ava_card.dart';
import 'package:ava_gurlan/features/home/widgets/ava_chip.dart';
import 'package:ava_gurlan/features/home/widgets/ava_list_row.dart';
import 'package:ava_gurlan/features/home/widgets/ava_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

/// Виджетни берилган кенглик ва шрифт масштабида чизади.
///
/// [width] 320 — иловадаги энг тор реал экран; [scale] 1.3 — тавсифдаги
/// «шрифт 130% гача катталаштирилганда кесилмаслиги керак» талаби.
Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 360,
  double scale = 1.0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: Center(
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('AvaSection — тўртта ҳолат', () {
    testWidgets('ready — мазмун кўрсатилади', (tester) async {
      await _pump(
        tester,
        const AvaSection(
          title: 'Яқинингиздаги эълонлар',
          status: AvaSectionStatus.ready,
          child: Text('МАЗМУН'),
        ),
      );
      expect(find.text('Яқинингиздаги эълонлар:'), findsOneWidget, reason: 'бўлим сарлавҳасига «:» қўшилади (ягона услуб)');
      expect(find.text('МАЗМУН'), findsOneWidget);
    });

    testWidgets('бош экран бўлим сарлавҳаси 14/600 (эга, 2026-10-26: 16 → 14 px)', (tester) async {
      await _pump(
        tester,
        const AvaSection(
          title: 'Яқиндаги эълонлар',
          status: AvaSectionStatus.ready,
          child: Text('МАЗМУН'),
        ),
      );
      final title = tester.widget<Text>(find.text('Яқиндаги эълонлар:'));
      expect(title.style?.fontSize, 18); // эга 2026-11-20 (аввал 14)
      expect(title.style?.fontWeight, FontWeight.w600);
      expect(AvaText.homeSectionTitle.fontSize, 18);
      expect(AvaText.sectionTitle.fontSize, 16, reason: 'бошқа экранлар (ресторан, ҳайдовчи кабинети) ўзгармайди');
    });

    testWidgets('empty — бўлим ўз ўрнида қолади, сарлавҳа кўринади',
        (tester) async {
      await _pump(
        tester,
        const AvaSection(
          title: 'Шаҳарлараро такси',
          status: AvaSectionStatus.empty,
          emptyLabel: 'Ҳозирча таклиф йўқ',
          child: Text('МАЗМУН'),
        ),
      );
      // Тавсиф талаби: бўш бўлим йўқолиб кетмайди.
      expect(find.text('Шаҳарлараро такси:'), findsOneWidget);
      expect(find.text('Ҳозирча таклиф йўқ'), findsOneWidget);
      expect(find.text('МАЗМУН'), findsNothing);
    });

    testWidgets('loading — мазмун ҳам, бўш матн ҳам чиқмайди', (tester) async {
      await _pump(
        tester,
        const AvaSection(
          title: 'Юк машиналари',
          status: AvaSectionStatus.loading,
          emptyLabel: 'Ҳозирча таклиф йўқ',
          child: Text('МАЗМУН'),
        ),
      );
      expect(find.text('МАЗМУН'), findsNothing);
      expect(find.text('Ҳозирча таклиф йўқ'), findsNothing);
    });

    testWidgets('error — қайта уриниш чақирилади', (tester) async {
      var retried = 0;
      await _pump(
        tester,
        AvaSection(
          title: 'Аҳоли бозори',
          status: AvaSectionStatus.error,
          onRetry: () => retried++,
          child: const Text('МАЗМУН'),
        ),
      );
      expect(find.text('МАЗМУН'), findsNothing);
      await tester.tap(find.text('home_section_retry'));
      expect(retried, 1);
    });
  });

  group('«Барчаси →»', () {
    testWidgets('onSeeAll йўқ бўлса тугма ҳам йўқ', (tester) async {
      await _pump(
        tester,
        const AvaSection(
          title: 'Танишув',
          status: AvaSectionStatus.ready,
          child: SizedBox.shrink(),
        ),
      );
      expect(find.byKey(kSeeAllArrowKey), findsNothing);
    });

    testWidgets('эга 2026-11-29: босиш майдони 48, сарлавҳа қатори 24, сарлавҳа ↔ мазмун 1 px, ёрлиқ 14/600 brandText',
        (tester) async {
      // Аввал: 44 → 32 (2026-09-27) → 24 (2026-10-26 «Вариант А»). Энди кўринадиган қатор 24 қолади,
      // босиш майдони 48 ([HomeSectionFrame] устида), мазмун сарлавҳадан 1 px пастда.
      var taps = 0;
      await _pump(
        tester,
        AvaSection(
          title: 'AVAGram',
          status: AvaSectionStatus.ready,
          onSeeAll: () => taps++,
          child: const SizedBox(key: ValueKey('body'), height: 100),
        ),
      );
      final ink = find.ancestor(of: find.byKey(kSeeAllArrowKey), matching: find.byType(InkWell)).first;
      expect(tester.getSize(ink).height, kHomeSectionLinkTap);
      expect(tester.getSize(ink).width, greaterThanOrEqualTo(48));
      final body = tester.getRect(find.byKey(const ValueKey('body')));
      final title = tester.getRect(find.text('AVAGram:'));
      expect(body.top - tester.getTopLeft(find.byType(HomeSectionFrame)).dy,
          kHomeSectionHeaderBand + kHomeSectionTitleGap);
      expect(body.top, greaterThan(title.bottom));
      // Майдоннинг пастки қисми (сарлавҳа қаторидан ташқарида) ҳам босилади.
      await tester.tapAt(Offset(tester.getRect(ink).center.dx, tester.getRect(ink).bottom - 3));
      expect(taps, 1);
      final label = tester.widget<Text>(find.text('home_section_see_all'));
      expect(label.style?.fontSize, 14);
      expect(label.style?.fontWeight, FontWeight.w600);
      expect(label.style?.color, AvaLight.brandText);
    });

    // Эга 2026-12-04: «Бозорлар» одамчалари гаплари «Барча хизматлар ›» устидан ўтади — мазмун ҳаволадан
    // кейин чизилади, лекин ҳавола майдонидаги (48 px, мазмунга 24 px кириб турган) босиш ҳаволада қолади.
    testWidgets('bodyAboveLink: мазмун ҳаволадан кейин чизилади, ҳавола майдони ҳаволага, қолгани мазмунга',
        (tester) async {
      var linkTaps = 0, bodyTaps = 0;
      Widget frame({required bool above}) => HomeSectionFrame(
            title: const Text('Бозорлар'),
            linkLabel: 'Барча хизматлар',
            bodyAboveLink: above,
            link: HomeSectionLink(label: 'Барча хизматлар', onTap: () => linkTaps++, arrowKey: kSeeAllArrowKey),
            body: GestureDetector(
              key: const ValueKey('body'),
              behavior: HitTestBehavior.opaque,
              onTap: () => bodyTaps++,
              child: const SizedBox(height: 100),
            ),
          );
      for (final above in [false, true]) {
        linkTaps = 0;
        bodyTaps = 0;
        await _pump(tester, frame(above: above));
        final stack = tester.widget<Stack>(find.descendant(of: find.byType(HomeSectionFrame), matching: find.byType(Stack)).first);
        expect(stack.children.first is Positioned, above, reason: 'above=$above: ҳавола биринчи (остда) чизилади');
        final link = tester.getRect(find.ancestor(of: find.byKey(kSeeAllArrowKey), matching: find.byType(InkWell)).first);
        final body = tester.getRect(find.byKey(const ValueKey('body')));
        expect(link.bottom, greaterThan(body.top), reason: 'майдон мазмунга кириб туради');
        await tester.tapAt(Offset(link.center.dx, link.bottom - 3)); // мазмун устидаги қисм
        await tester.tapAt(Offset(link.center.dx, link.top + 3));
        expect(linkTaps, 2, reason: 'above=$above');
        expect(bodyTaps, 0, reason: 'above=$above');
        await tester.tapAt(Offset(body.left + 20, body.top + 10)); // ҳаволадан ташқарида
        await tester.tapAt(Offset(link.center.dx, link.bottom + 10)); // ҳавола остида
        expect(bodyTaps, 2, reason: 'above=$above');
      }
    });

    testWidgets('стрелка чизилган — статик иконка эмас', (tester) async {
      // `MaterialIcons` статик шрифт, `Icon(weight: …)` унга таъсир
      // қилмайди. Стрелка қалин бўлиши учун у CustomPaint билан
      // чизилади — кимдир уни яна `Icon`га қайтарса, шу тест айтади.
      await _pump(
        tester,
        AvaSection(
          title: 'AVAGram',
          status: AvaSectionStatus.ready,
          onSeeAll: () {},
          child: const SizedBox.shrink(),
        ),
      );
      expect(find.byKey(kSeeAllArrowKey), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
    });
  });

  group('AvaRowPager — қатор баландлиги матнни кесмайди', () {
    // 2026-09-27, қурилмада (TECNO LH7n, font_scale=1.3): лентадаги ҳар
    // бир қаторнинг пастки думлари («р», «у») қирқилган эди. Сабаб —
    // `rowHeight` қатъий 14px const эди, 130% шрифтда эса матн 18.2px
    // жой сўрайди.
    //
    // Эски тестлар буни ЎТКАЗИБ ЮБОРГАН: улар `takeException()` ни
    // текширарди, `SizedBox` эса тошган болани хатосиз, ЖИМГИНА
    // қирқади. Шунинг учун бу ерда баландликлар ўзаро солиштирилади.
    const sample = 'Электрик — уй симларини тортиш';

    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('матнли қатор (×$scale)', (tester) async {
        late double rowH;
        await _pump(
          tester,
          Builder(
            builder: (c) {
              rowH = AvaRowPager.textRowHeight(c);
              return const Text(
                sample,
                maxLines: 1,
                style: AvaText.feedRow,
              );
            },
          ),
          scale: scale,
        );
        final textH = tester.getSize(find.byType(Text)).height;
        expect(
          rowH,
          greaterThanOrEqualTo(textH),
          reason: 'қатор ($rowH) матндан ($textH) паст — кесилади',
        );
      });

      // Эслатма (2026-09-27): олдин бу ерда «аватарли қатор» учун
      // алоҳида тест бор эди. Эга қарори бўйича танишув бўлими ҳам
      // AYNAN `textRowHeight` ни ишлатадиган бўлди ва `avatarRow`
      // константаси олиб ташланди, шунинг учун у тест тавтологияга
      // айланиб қолди (иккала томон бир функцияни чақирар эди) —
      // сохта тест сақлагандан кўра олиб ташланди. Танишув қаторининг
      // баландлиги энди ТУЗИЛИШ жиҳатидан кафолатланган.
    }
  });

  group('130% шрифтда кесилиш йўқ', () {
    testWidgets('AvaListRow — узун сарлавҳа + нарх, 320px', (tester) async {
      await _pump(
        tester,
        const AvaListRow(
          title: 'Жуда узун эълон сарлавҳаси, ҳақиқатан ҳам узун матн',
          subtitle: 'Гурлан тумани · 2 соат олдин',
          price: '1 250 000 сўм',
          priceNote: 'ўрин',
        ),
        width: 320,
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
      // Нарх қирқилмаган — тўлиқ матн топилади.
      expect(find.text('1 250 000 сўм'), findsOneWidget);
    });

    testWidgets('AvaSection сарлавҳаси + «Барчаси», 320px', (tester) async {
      await _pump(
        tester,
        AvaSection(
          title: 'Яқинингиздаги хизмат таклифлари',
          status: AvaSectionStatus.ready,
          onSeeAll: () {},
          child: const SizedBox.shrink(),
        ),
        width: 320,
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
    });

    // Эга (2026-10-18): қурилмада «Яқиндаги эълон…», «Яқиндаги хизма…»,
    // «Кўчмас мулк кла…» бўлиб қирқилган эди. Тест шрифти (Ahem) ҳар ҳарфни
    // 1em кенгликда чизади — шунинг учун кенгликлар аниқ ҳисобланади.
    test('sectionTitleWithColon: «:» қўшилади, аллақачон бўлса такрорланмайди, бўш — ўзгармайди', () {
      expect(sectionTitleWithColon('Танишув'), 'Танишув:');
      expect(sectionTitleWithColon('Кўчмас мулк кластери:'), 'Кўчмас мулк кластери:');
      expect(sectionTitleWithColon('AVAGram '), 'AVAGram:');
      expect(sectionTitleWithColon(''), '');
    });

    test('SectionTitleText.fitFor — чегаралар', () {
      expect(SectionTitleText.fitFor(100, 120), SectionTitleFit.asIs);
      expect(SectionTitleText.fitFor(100, 100), SectionTitleFit.asIs);
      // Кичрайтириш йўқ (бир хил шрифт, эга 2026-10-19): сиғмаса — 2 қатор.
      expect(SectionTitleText.fitFor(100, 99), SectionTitleFit.wrap);
      expect(SectionTitleText.fitFor(100, 85), SectionTitleFit.wrap);
      expect(SectionTitleText.fitFor(100, 80), SectionTitleFit.wrap);
      expect(SectionTitleText.fitFor(100, 79), SectionTitleFit.wrap);
      expect(SectionTitleText.fitFor(100, double.infinity), SectionTitleFit.asIs);
    });

    Future<void> pumpTitle(WidgetTester tester, String title, double width) =>
        _pump(
          tester,
          SectionTitleText(
              title: title, style: const TextStyle(fontSize: 16)),
          width: width,
        );

    testWidgets('сиғади — ўз ҳажмида, кичрайтирилмайди', (tester) async {
      await pumpTitle(tester, 'аааа', 100); // 4 × 16 = 64px
      expect(find.byType(FittedBox), findsNothing);
      final p = tester.renderObject<RenderParagraph>(find.text('аааа'));
      expect(p.didExceedMaxLines, isFalse);
    });

    testWidgets('озгина катта — КИЧРАЙМАЙДИ (бир хил шрифт), 2 қаторга ўтади, «…» йўқ', (tester) async {
      await pumpTitle(tester, 'аааааааа', 140); // 8 × 16 = 128 ≤ 140 → сиғади
      expect(find.byType(FittedBox), findsNothing);
      await pumpTitle(tester, 'ааааааааа', 130); // 144px > 130 — аввал кичрайтирилар эди
      expect(find.byType(FittedBox), findsNothing, reason: 'шрифт кичрайтирилмайди');
      final p = tester.renderObject<RenderParagraph>(find.text('ааааааааа'));
      expect(p.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('жуда катта — 2 қатор, «…» йўқ', (tester) async {
      await pumpTitle(tester, 'ааааа ааааа', 100); // 176px, 100/176 = 0.57
      expect(find.byType(FittedBox), findsNothing);
      final p = tester.renderObject<RenderParagraph>(find.text('ааааа ааааа'));
      expect(p.didExceedMaxLines, isFalse);
      expect(p.size.height, greaterThan(16 * 1.25 * 1.5),
          reason: '2 қатор: баландлик бир қатордан катта');
    });

    testWidgets('AvaSection сарлавҳаси + «Барчаси» 360px × 1.3 — йиқилмайди',
        (tester) async {
      await _pump(
        tester,
        AvaSection(
          title: 'Яқиндаги хизматлар:',
          status: AvaSectionStatus.ready,
          onSeeAll: () {},
          child: const SizedBox.shrink(),
        ),
        width: 360,
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Яқиндаги хизматлар:'), findsOneWidget);
    });
    testWidgets('AvaTileCard — узун ном ва нарх, 148px', (tester) async {
      await _pump(
        tester,
        const AvaTileCard(
          title: 'Ўзбекистонда ишлаб чиқарилган сифатли маҳсулот номи',
          price: '89 000 сўм',
          priceNote: 'дан',
          footnote: 'Гурлан',
        ),
        width: 148,
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('89 000 сўм'), findsOneWidget);
    });

    testWidgets('AvaChip — тор жойда тошмайди', (tester) async {
      await _pump(
        tester,
        const Row(
          children: [
            Flexible(child: AvaChip(label: 'Салонда: 1 аёл')),
            Flexible(child: AvaChip(label: 'Бугун 14:30')),
          ],
        ),
        width: 160,
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Токенлардан фойдаланиш', () {
    testWidgets('AvaCard — усти ва контур токенлардан', (tester) async {
      await _pump(tester, const AvaCard(child: Text('x')));
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(AvaCard),
          matching: find.byType(Container),
        ).first,
      );
      final dec = container.decoration! as BoxDecoration;
      expect(dec.color, AvaColors.light.surface);
      expect(dec.border!.bottom.color, AvaColors.light.line);
    });

    testWidgets('AvaCard selected — контур бренд рангида', (tester) async {
      await _pump(tester, const AvaCard(selected: true, child: Text('x')));
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(AvaCard),
          matching: find.byType(Container),
        ).first,
      );
      final dec = container.decoration! as BoxDecoration;
      expect(dec.border!.bottom.color, AvaColors.light.brand);
    });

    testWidgets('AvaChip оҳанглари — ҳар бири ўз токенида', (tester) async {
      for (final (tone, bg) in <(AvaChipTone, Color)>[
        (AvaChipTone.neutral, AvaColors.light.chip),
        (AvaChipTone.brand, AvaColors.light.brandSoft),
        (AvaChipTone.ok, AvaColors.light.okSoft),
        (AvaChipTone.warn, AvaColors.light.warnSoft),
      ]) {
        await _pump(tester, AvaChip(label: 'x', tone: tone));
        final container = tester.widget<Container>(
          find.descendant(
            of: find.byType(AvaChip),
            matching: find.byType(Container),
          ).first,
        );
        final dec = container.decoration! as BoxDecoration;
        expect(dec.color, bg, reason: 'tone $tone');
      }
    });
  });

  group('AvaTileCard — 130% шрифтда тошмайди', () {
    // 2026-09-25, қурилмада: ён рўйхатнинг баландлиги қатъий 214 эди,
    // тизим шрифти 130% бўлганда нарх ва изоҳ карточкадан чиқиб,
    // кейинги бўлимнинг сарлавҳаси устига чизилган.
    for (final scale in [1.0, 1.3]) {
      testWidgets('карточка ажратилган баландликка сиғади (×$scale)',
          (tester) async {
        late double listHeight;
        await _pump(
          tester,
          Builder(
            builder: (context) {
              listHeight = avaTileListHeight(context);
              return SizedBox(
                height: listHeight,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: const [
                    AvaTileCard(
                      title: 'Жуда узун маҳсулот номи — икки қаторга сиғади',
                      // Қисқа нарх: тест шрифти (Ahem) ҳарфларни кенг чизади ва узун
                      // нархни иккинчи қаторга ўрайди — қурилмадаги Roboto да бундай эмас.
                      price: '3 800',
                      priceNote: '1+ дона',
                      footnote: 'Sunlight',
                    ),
                  ],
                ),
              );
            },
          ),
          scale: scale,
        );

        expect(tester.takeException(), isNull);
        final cardHeight = tester.getSize(find.byType(AvaTileCard)).height;
        expect(
          cardHeight,
          lessThanOrEqualTo(listHeight),
          reason: 'карточка ($cardHeight) рўйхатдан ($listHeight) баланд',
        );
      });
    }

    testWidgets('баландлик шрифт билан ўсади', (tester) async {
      double at(BuildContext c) => avaTileListHeight(c);
      late double small;
      late double big;
      await _pump(tester, Builder(builder: (c) {
        small = at(c);
        return const SizedBox.shrink();
      }));
      await _pump(tester, Builder(builder: (c) {
        big = at(c);
        return const SizedBox.shrink();
      }), scale: 1.3);
      expect(big, greaterThan(small));
    });

    // 2026-10-15 (қурилма): лента баландлиги карточка мазмунидан катта эди —
    // остида катта бўш жой. Лентада ном ҲАМИША 1 қатор (узуни кесилади),
    // энди баландлик ҳақиқий мазмун билан ЗИЧ бўлиши шарт.
    for (final scale in [1.0, 1.3]) {
      testWidgets('лента баландлиги карточкадан 8 dp дан кўп катта эмас (×$scale)',
          (tester) async {
        late double listHeight;
        await _pump(
          tester,
          Builder(
            builder: (context) {
              listHeight = avaTileListHeight(context, titleLines: 1);
              return SizedBox(
                height: 600,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: const [
                    Align(
                      alignment: Alignment.topLeft,
                      child: AvaTileCard(
                        // Узун ном 1 қаторга кесилади.
                        title: 'Жуда узун маҳсулот номи — албатта кесилади',
                        titleMaxLines: 1,
                        price: '3 800',
                        priceNote: '1+ дона',
                        footnote: 'AVA',
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        final card = tester.getSize(find.byType(AvaTileCard)).height;
        expect(listHeight, greaterThanOrEqualTo(card),
            reason: 'лента ($listHeight) карточкадан ($card) паст');
        expect(listHeight - card, lessThanOrEqualTo(8),
            reason: 'бўш жой: ${listHeight - card} dp');
      });
    }
  });
}