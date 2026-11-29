// Эга 2026-11-28: бош саҳифа реклама каруселлари — 0 / 1 / N реклама, ўнгдан чапга айланиш,
// тегинилганда тўхташ, жойлашув бўйича бошланғич слайд, манба фильтри (пуллик Home тарифи).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/home/widgets/home_ad_carousel.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

HomeAdSlide _s(String id) =>
    HomeAdSlide(id: id, title: 'T$id', subtitle: 'S$id');

TvClip _clip(String id,
        {String category = 'ad',
        String tier = 'home',
        String processing = 'ready'}) =>
    TvClip(
      id: id,
      videoUrl: '',
      posterUrl: '',
      title: id,
      price: 0,
      districtId: '',
      districtLabel: '',
      ownerPhone: '',
      ownerName: '',
      category: category,
      adTier: tier,
      processingStatus: processing,
    );

Finder _slide(String id) => find.byKey(ValueKey('home_ad_slide_$id'));

/// Марказдаги слайд (800 px тест экрани; ён карталар чети ҳам чизилади).
String? _visible(WidgetTester t) {
  for (final id in ['a', 'b', 'c']) {
    final f = _slide(id);
    if (f.evaluate().isEmpty) continue;
    if ((t.getCenter(f).dx - 400).abs() < 1) return id;
  }
  return null;
}

void main() {
  late List<int> opened;
  late int advertise;

  setUp(() {
    opened = [];
    advertise = 0;
  });

  Future<void> pump(WidgetTester t, List<HomeAdSlide> slides,
      {HomeAdPlacement p = HomeAdPlacement.markets}) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: EdgeInsets.zero,
          child: HomeAdCarousel(
            placement: p,
            slides: slides,
            onOpen: opened.add,
            onAdvertise: () => advertise++,
            interval: const Duration(seconds: 4),
            resumeDelay: const Duration(seconds: 8),
          ),
        ),
      ),
    ));
    await t.pump();
  }

  Future<void> unmount(WidgetTester t) => t.pumpWidget(const SizedBox());

  testWidgets(
      '0 реклама (эга 2026-11-29) — 4 та намуна расм: матн + «Реклама бериш»; карта ёки тугма → onAdvertise',
      (t) async {
    await pump(t, const []);
    expect(find.byKey(const ValueKey('home_ad_placeholder')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_ad_carousel_samples')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_ad_carousel_pages')), findsNothing);
    // Марказдаги карта — markets учун 1-расм.
    final img = t.widget<Image>(find.byKey(const ValueKey('home_ad_sample_image_0')));
    expect((img.image as AssetImage).assetName,
        'assets/images/banners/home_ad_sample_markets_1.webp');
    expect(img.fit, BoxFit.cover);
    expect(find.byKey(const ValueKey('home_ad_sample_title_0')), findsOneWidget);
    // Тугма ўнг пастки бурчакда.
    final card = t.getRect(find.byKey(const ValueKey('home_ad_sample_0')));
    final cta = t.getRect(find.byKey(const ValueKey('home_ad_sample_cta_0')));
    expect(card.right - cta.right, closeTo(10, 0.5));
    expect(card.bottom - cta.bottom, closeTo(10, 0.5));
    // Эга 2026-11-29 «Б»: тўқ ярим шаффоф таблетка, баландлик 24, матн 13 px.
    expect(cta.height, kHomeAdSampleCtaHeight);
    final ctaMat = t.widget<Material>(find.byKey(const ValueKey('home_ad_sample_cta_0')));
    expect(ctaMat.color, kHomeAdSampleCtaBg);
    final ctaText = t.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('home_ad_sample_cta_0')), matching: find.text('home_ad_slot_cta')));
    expect(ctaText.style!.fontSize, 13);
    final title = t.getRect(find.byKey(const ValueKey('home_ad_sample_title_0')));
    expect(title.left - card.left, closeTo(12, 0.5));
    expect(title.bottom, lessThan(cta.top), reason: 'матн тугма билан устма-уст тушмайди');
    // Намуналар ҳам айланади.
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect((t.getCenter(find.byKey(const ValueKey('home_ad_sample_1'))).dx - 400).abs(), lessThan(1));
    await t.tap(find.byKey(const ValueKey('home_ad_sample_cta_1')));
    expect(advertise, 1);
    final c1 = t.getRect(find.byKey(const ValueKey('home_ad_sample_1')));
    await t.tapAt(c1.center);
    expect(advertise, 2, reason: 'картанинг ўзи ҳам «Реклама бериш»');
    await unmount(t);
  });

  test('homeAdSampleAssets: ҳар карусел 4 та, ҳаммаси турлича, файллар мавжуд', () {
    final all = <String>[];
    for (final p in HomeAdPlacement.values) {
      final a = homeAdSampleAssets(p);
      expect(a.length, kHomeAdSamplesPerCarousel);
      all.addAll(a);
    }
    expect(all.toSet().length, 16);
    for (final a in all) {
      expect(File(a).existsSync(), isTrue, reason: a);
    }
  });

  test('homeAdCardWidth/Height: экраннинг 88 %, 2,8:1; кенг экранда 560 чеклов (чегара)', () {
    expect(homeAdCardWidth(360), closeTo(316.8, 1e-9));
    expect(homeAdCardHeight(360), closeTo(316.8 / 2.8, 1e-9));
    expect(homeAdCardWidth(412), closeTo(362.56, 1e-9));
    expect(homeAdCardWidth(560 / 0.88), closeTo(560, 1e-9));
    expect(homeAdCardWidth(1200), 560);
  });

  testWidgets(
      'марказда, ён карталар чети кўринади (360 px, бош саҳифа 16 px ички чети ичида ҳам экран четигача)',
      (t) async {
    await t.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(360, 800)),
      child: MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: HomeAdCarousel(
              placement: HomeAdPlacement.markets,
              slides: const [],
              onOpen: (_) {},
              onAdvertise: () {}),
        ),
      ),
    )));
    await t.pump();
    expect(t.takeException(), isNull);
    final cur = t.getRect(find.byKey(const ValueKey('home_ad_sample_0')));
    expect(cur.width, closeTo(316.8, 0.5));
    expect(cur.height, closeTo(316.8 / 2.8, 0.5));
    expect(cur.center.dx, closeTo(180, 0.5), reason: 'марказда');
    final next = t.getRect(find.byKey(const ValueKey('home_ad_sample_1')));
    final prev = t.getRect(find.byKey(const ValueKey('home_ad_sample_3')));
    expect(next.left - cur.right, closeTo(kHomeAdCardGap, 0.5));
    expect(cur.left - prev.right, closeTo(kHomeAdCardGap, 0.5));
    expect(360 - next.left, closeTo(360 * 0.06 - kHomeAdCardGap, 0.5), reason: 'ўнгда ≈ 13,6 px кўринади');
    expect(prev.right, closeTo(360 * 0.06 - kHomeAdCardGap, 0.5), reason: 'чапда ≈ 13,6 px кўринади');
    await unmount(t);
  });

  testWidgets('тор экран + катта шрифт (320 px × 1.5) — тошиш йўқ', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(
          size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
      child: MaterialApp(
        home: Scaffold(
          body: HomeAdCarousel(
              placement: HomeAdPlacement.markets,
              slides: const [],
              onOpen: (_) {},
              onAdvertise: () {}),
        ),
      ),
    ));
    await t.pump();
    expect(t.takeException(), isNull, reason: 'тошиш йўқ');
    expect(find.byKey(const ValueKey('home_ad_sample_cta_0')), findsOneWidget);
    await unmount(t);
  });
  testWidgets(
      '1 реклама — статик (PageView йўқ, айланмайди); босилса onOpen(0)',
      (t) async {
    await pump(t, [_s('a')]);
    expect(find.byKey(const ValueKey('home_ad_carousel_pages')), findsNothing);
    expect(_slide('a'), findsOneWidget);
    await t.pump(const Duration(seconds: 13));
    expect(_slide('a'), findsOneWidget);
    await t.tap(_slide('a'));
    expect(opened, [0]);
    await unmount(t);
  });

  testWidgets(
      'N реклама — ўнгдан чапга, айлана (a → b → c → a); босилган слайд индекси',
      (t) async {
    await pump(t, [_s('a'), _s('b'), _s('c')]);
    expect(_visible(t), 'a');
    await t.pump(const Duration(seconds: 4));
    // Ўтиш пайтида кейинги слайд ЎНГДАН киради (dx > 0), жорийси чапга кетади.
    await t.pump(const Duration(milliseconds: 150));
    expect(t.getCenter(_slide('b')).dx, greaterThan(400));
    expect(t.getCenter(_slide('a')).dx, lessThan(400));
    await t.pumpAndSettle();
    expect(_visible(t), 'b');
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(_visible(t), 'c');
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(_visible(t), 'a',
        reason: 'охиридан кейин яна биринчиси (чексиз айлана)');
    await t.tap(_slide('a'));
    expect(opened, [0]);
    await unmount(t);
  });

  testWidgets(
      'тегиб турилганда тўхтайди; қўйиб юборилгач resumeDelay дан кейин давом этади',
      (t) async {
    await pump(t, [_s('a'), _s('b'), _s('c')]);
    final g = await t.startGesture(t.getCenter(_slide('a')));
    await t.pump(const Duration(seconds: 9));
    await t.pumpAndSettle();
    expect(_visible(t), 'a', reason: 'бармоқ тегиб турибди');
    await g.up();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(_visible(t), 'a', reason: 'resumeDelay (8 с) ҳали ўтмади');
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(_visible(t), isNot('a'));
    await unmount(t);
  });

  testWidgets(
      'жойлашув: markets → 1-слайд, services → 2-слайд, transport → 3-слайд',
      (t) async {
    final slides = [_s('a'), _s('b'), _s('c')];
    await pump(t, slides, p: HomeAdPlacement.services);
    expect(_visible(t), 'b');
    await unmount(t);
    await pump(t, slides, p: HomeAdPlacement.transport);
    expect(_visible(t), 'c');
    expect(find.byKey(const ValueKey('home_ad_carousel_transport')),
        findsOneWidget);
    await unmount(t);
  });

  test('homeAdCarouselStart: mod N, 0 → 0', () {
    expect(homeAdCarouselStart(HomeAdPlacement.markets, 3), 0);
    expect(homeAdCarouselStart(HomeAdPlacement.services, 3), 1);
    expect(homeAdCarouselStart(HomeAdPlacement.transport, 3), 2);
    expect(homeAdCarouselStart(HomeAdPlacement.transport, 2), 0);
    expect(homeAdCarouselStart(HomeAdPlacement.services, 0), 0);
  });

  test(
      'манба: фақат пуллик Home тарифидаги (home/premium/pro_max) ижро этиладиган реклама',
      () {
    final out = homeCarouselAds([
      _clip('home'),
      _clip('prem', tier: 'premium'),
      _clip('max', tier: 'pro_max'),
      _clip('basic', tier: 'basic'),
      _clip('vis', tier: 'visibility'),
      _clip('organic', category: 'product', tier: ''),
      _clip('broken', processing: 'error'),
    ]);
    expect(out.map((c) => c.id), ['home', 'prem', 'max']);
  });

  test(
      'HomeAdCarouselFeed: юклайди ва фильтрлайди; хато — аввалги рўйхат қолади',
      () async {
    var fail = false;
    final feed = HomeAdCarouselFeed(load: () async {
      if (fail) throw StateError('offline');
      return [_clip('a'), _clip('b', tier: 'basic')];
    });
    await feed.refresh();
    expect(feed.ads.value.map((c) => c.id), ['a']);
    fail = true;
    await feed.refresh();
    expect(feed.ads.value.map((c) => c.id), ['a']);
    feed.dispose();
  });

  test('lang: 3 тилда', () {
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = jsonDecode(File('assets/lang/$l.json').readAsStringSync())
          as Map<String, dynamic>;
      expect((m['home_ad_slot_title'] as String?)?.isNotEmpty, isTrue,
          reason: l);
      expect((m['home_ad_slot_cta'] as String?)?.isNotEmpty, isTrue, reason: l);
    }
    final cyr = jsonDecode(File('assets/lang/uz_Cyrl.json').readAsStringSync())
        as Map<String, dynamic>;
    expect(
        cyr['home_ad_slot_title'], 'Бу ерда сизнинг рекламангиз бўлиши мумкин');
    expect(cyr['home_ad_slot_cta'], 'Реклама бериш');
  });
}
