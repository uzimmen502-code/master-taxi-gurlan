// «Бош экран банери» харид оқими (эга 2026-11-29): расм мажбурий (1120×400 га кесилади), босилганда — AVA ичидаги
// дўкон/бизнес ёки ташқи ҳавола, ихтиёрий видео (сарлавҳа шарт, бир марта юкланади), нарх — сервер.
import 'dart:io';
import 'dart:typed_data';

import 'package:ava_gurlan/features/splash_ad/home_banner_image.dart';
import 'package:ava_gurlan/features/splash_ad/home_banner_sources.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_purchase_screen.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_purchase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

final _bytes = Uint8List.fromList(List<int>.filled(64, 7));
const _phone = '998901234567';

class _FakeBuy extends SplashAdPurchaseService {
  final quotes = <SplashAdPurchaseRequest>[];
  final purchases = <(SplashAdPurchaseRequest, int)>[];
  final byteUploads = <int>[];
  final infoPlacements = <String>[];

  @override
  Future<SplashAdPurchaseInfo> getInfo({String placement = AdPlacementIds.splash}) async {
    infoPlacements.add(placement);
    return const SplashAdPurchaseInfo(
      available: true,
      perDay: {'district': 20000, 'region': 60000, 'republic': 150000},
      tariffVersion: 1,
      balance: 500000,
      today: '2026-11-29',
    );
  }

  @override
  Future<SplashAdQuote> quote(SplashAdPurchaseRequest r) async {
    quotes.add(r);
    final a = 20000 * r.districts.length * r.days;
    return SplashAdQuote(amount: a, pricePerDay: a ~/ r.days, balance: 500000, sufficient: true, tariffVersion: 1);
  }

  @override
  Future<String> purchase(SplashAdPurchaseRequest r, {required int expectedAmount}) async {
    purchases.add((r, expectedAmount));
    return 'sa_order';
  }

  @override
  Future<List<SplashAdOrderView>> myOrders() async => const [];

  @override
  Future<String> uploadImageBytes({required String ownerPhone, required Uint8List bytes}) async {
    byteUploads.add(bytes.length);
    return 'https://firebasestorage.googleapis.com/v0/b/x/o/ads%2F$ownerPhone%2Fbanner.jpg';
  }
}

class _FakeAreas implements SplashAreaSource {
  @override
  Future<List<({String id, String name})>> regions(String lang) async => const [(id: 'xorazm', name: 'Хоразм')];

  @override
  Future<List<({String id, String name})>> districts(String regionId, String lang) async =>
      const [(id: 'gurlan', name: 'Гурлан'), (id: 'urganch', name: 'Урганч')];
}

class _FakeTargets implements HomeBannerTargets {
  _FakeTargets(this.list);
  final List<HomeBannerTarget> list;
  final asked = <String>[];

  @override
  Future<List<HomeBannerTarget>> mine(String phone) async => list;

  @override
  Future<String> publicIdFor(HomeBannerTarget t) async {
    asked.add(t.key);
    return t.isShop ? 'Abcdefgh23' : 'Bizzzzzz45';
  }
}

class _FakeVideo implements HomeBannerVideoSource {
  _FakeVideo({this.supported = true});
  int uploads = 0;

  @override
  final bool supported;

  @override
  Future<PickedBannerVideo?> pick() async => const PickedBannerVideo(path: '/tmp/v.mp4', name: 'v.mp4');

  @override
  Future<({String videoUrl, String posterUrl, String ownerName})> upload(String phone, PickedBannerVideo video,
      {void Function(double progress)? onProgress}) async {
    uploads++;
    onProgress?.call(1);
    return (
      videoUrl: 'https://firebasestorage.googleapis.com/v0/b/x/o/tv_clips%2F$phone%2Fv.mp4',
      posterUrl: 'https://firebasestorage.googleapis.com/v0/b/x/o/tv_clips%2F$phone%2Fp.jpg',
      ownerName: 'Али',
    );
  }
}

String _t(String k, {Object? n}) => SplashBuyTexts.of(k, 'uz_Cyrl', n: n);

void main() {
  Future<_FakeBuy> open(WidgetTester t,
      {List<HomeBannerTarget> targets = const [], _FakeVideo? video, int? crops, String placement = AdPlacementIds.homeBanner}) async {
    final svc = _FakeBuy();
    await t.binding.setSurfaceSize(const Size(800, 2600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: SplashAdPurchaseScreen(
        ownerPhone: _phone,
        service: svc,
        areas: _FakeAreas(),
        initialRegionId: 'xorazm',
        initialDistrictId: 'gurlan',
        placement: placement,
        pickImage: () async => XFile.fromData(_bytes, name: 'p.jpg'),
        cropBannerImage: (b) async => Uint8List.fromList([...b, 1]),
        bannerTargets: _FakeTargets(targets),
        bannerVideo: video ?? _FakeVideo(),
        myAdsBuilder: (_) => const Scaffold(body: Text('MY ADS')),
      ),
    ));
    await t.pumpAndSettle();
    return svc;
  }

  Future<void> tapQuote(WidgetTester t) async {
    await t.ensureVisible(find.byKey(SplashAdPurchaseScreen.quoteKey));
    await t.tap(find.byKey(SplashAdPurchaseScreen.quoteKey));
    await t.pumpAndSettle();
  }

  testWidgets('жой ва матнлар: «Бош экран банери», расм талаби (1120×400), splash матн/умумий ҳавола йўқ', (t) async {
    final svc = await open(t);
    expect(svc.infoPlacements, [AdPlacementIds.homeBanner]);
    expect(find.text(_t('bannerTitle')), findsOneWidget);
    expect(find.text(_t('bannerImageSpec')), findsOneWidget);
    expect(find.byKey(SplashAdPurchaseScreen.textKey), findsNothing);
    // Дўкон/бизнес йўқ — ташқи ҳавола олдиндан танланган, изоҳ кўрсатилади.
    expect(find.text(_t('targetNone')), findsOneWidget);
    expect(find.byKey(SplashAdPurchaseScreen.bannerLinkKey), findsOneWidget);
  });

  testWidgets('расмсиз — нарх сўралмайди; ҳавола https эмас — рад; кейин расм + ҳавола → сўров (кесилган байтлар)', (t) async {
    final svc = await open(t);
    await tapQuote(t);
    expect(find.text(_t('needImage')), findsOneWidget);
    expect(svc.quotes, isEmpty);
    await t.tap(find.text(_t('image')));
    await t.pumpAndSettle();
    expect(find.byKey(SplashAdPurchaseScreen.bannerPreviewKey), findsOneWidget, reason: 'намуна — бош экран картаси');
    final ratio = t.widget<AspectRatio>(find.byKey(SplashAdPurchaseScreen.bannerPreviewKey)).aspectRatio;
    expect(ratio, closeTo(kHomeBannerImageAspect, 1e-9));
    await t.enterText(find.byKey(SplashAdPurchaseScreen.bannerLinkKey), 'http://ava.uz');
    await tapQuote(t);
    expect(svc.quotes, isEmpty);
    await t.enterText(find.byKey(SplashAdPurchaseScreen.bannerLinkKey), 'https://ava.uz');
    await tapQuote(t);
    final q = svc.quotes.single;
    expect([q.placement, q.linkUrl, q.publicId, q.video], [AdPlacementIds.homeBanner, 'https://ava.uz', '', null]);
    expect(svc.byteUploads, [_bytes.length + 1], reason: 'кесилган (1120×400) байтлар юкланди');
    final creative = q.toMap()['creative'] as Map;
    expect(creative.keys, unorderedEquals(['imageUrl', 'linkUrl']));
    await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
    await t.pumpAndSettle();
    expect(svc.purchases.single.$1.placement, AdPlacementIds.homeBanner);
    expect(find.text('MY ADS'), findsOneWidget);
  });

  testWidgets('битта дўкон — олдиндан танланган; бир нечта — танлаш шарт; publicId сўровда, ҳавола юборилмайди', (t) async {
    final svc = await open(t, targets: const [HomeBannerTarget.shop('Гурлан нон'), HomeBannerTarget.business('b1', 'Нонвойхона')]);
    await t.tap(find.text(_t('image')));
    await t.pumpAndSettle();
    await tapQuote(t);
    expect(find.text(_t('needTarget')), findsOneWidget, reason: 'иккита саҳифа — танланмаган');
    expect(svc.quotes, isEmpty);
    await t.tap(find.byKey(SplashAdPurchaseScreen.targetKey('biz_b1')));
    await t.pump();
    await tapQuote(t);
    final q = svc.quotes.single;
    expect([q.publicId, q.linkUrl], ['Bizzzzzz45', '']);
    final creative = q.toMap()['creative'] as Map;
    expect(creative['publicId'], 'Bizzzzzz45');
    expect(creative.containsKey('linkUrl'), isFalse);
  });

  testWidgets('видео: сарлавҳа шарт; бир марта юкланади (нарх қайта сўралса ҳам); ижтимоий тармоқ огоҳлантириши', (t) async {
    final video = _FakeVideo();
    final svc = await open(t, targets: const [HomeBannerTarget.shop('Гурлан нон')], video: video);
    await t.tap(find.text(_t('image')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(_t('videoAdd')));
    await t.tap(find.text(_t('videoAdd')));
    await t.pumpAndSettle();
    // Эга 2026-11-29: ижтимоий тармоқлар — фақат рекламачи розилиги билан, сукут — белгиланмаган.
    expect(t.widget<CheckboxListTile>(find.byKey(SplashAdPurchaseScreen.videoConsentKey)).value, isFalse);
    expect(t.widget<TextField>(find.byKey(SplashAdPurchaseScreen.videoTitleKey)).maxLength, HomeBannerAdLimits.videoTitle);
    await tapQuote(t);
    expect(find.text(_t('needVideoTitle')), findsOneWidget);
    expect(svc.quotes, isEmpty);
    await t.enterText(find.byKey(SplashAdPurchaseScreen.videoTitleKey), 'Иссиқ нон');
    await tapQuote(t);
    final q = svc.quotes.single;
    expect(q.publicId, 'Abcdefgh23', reason: 'битта дўкон — олдиндан танланган');
    expect(q.video!.title, 'Иссиқ нон');
    expect(q.video!.socialConsent, isFalse, reason: 'белгиланмаган — розилик йўқ');
    expect(((q.toMap()['creative'] as Map)['video'] as Map)['socialConsent'], isFalse);
    expect(q.video!.videoUrl, contains('tv_clips%2F$_phone%2F'));
    expect((q.toMap()['creative'] as Map)['video'], isA<Map>());
    // Бекор қилиб, қайта сўраш — видео қайта юкланмайди.
    await t.tap(find.text(_t('cancel')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(SplashAdPurchaseScreen.videoConsentKey));
    await t.tap(find.byKey(SplashAdPurchaseScreen.videoConsentKey));
    await t.pump();
    await tapQuote(t);
    expect(svc.quotes.length, 2);
    expect(svc.quotes.last.video!.socialConsent, isTrue, reason: 'рекламачи розилик берди');
    expect(video.uploads, 1);
  });

  testWidgets('вебда видео юклаб бўлмайди — тугма ўрнида изоҳ (эга 2026-11-29)', (t) async {
    await open(t, video: _FakeVideo(supported: false));
    expect(find.byKey(SplashAdPurchaseScreen.videoWebNoteKey), findsOneWidget);
    expect(find.text(_t('videoWebOnly')), findsOneWidget);
    expect(find.text(_t('videoAdd')), findsNothing);
  });

  testWidgets('360 px: сарлавҳа «Бош экран банери» тўлиқ (кесилмайди), «Менинг рекламаларим» — белги-тугма', (t) async {
    // Ҳақиқий шрифт (Inter) — тест шрифти ҳар белгини квадрат чизади, энни ўлчаб бўлмайди.
    final loader = FontLoader('Inter');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
    // Flutter 3.50: шрифт юклангач «шрифт ўзгарди» (flutter/system fontsChange) хабари тестнинг сохта вақтидан ташқарида
    // келади ва тест охирида келиб қолса, ёпилмаган кадр қолдиради («An animation is still running…»). Ҳақиқий вақтда бир
    // лаҳза кутилади — хабар экран қурилмасдан ишланади.
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
    await t.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Inter'),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(360, 800)),
        child: SplashAdPurchaseScreen(
          ownerPhone: _phone,
          service: _FakeBuy(),
          areas: _FakeAreas(),
          placement: AdPlacementIds.homeBanner,
          bannerTargets: _FakeTargets(const []),
          bannerVideo: _FakeVideo(),
          myAdsBuilder: (_) => const Scaffold(body: Text('MY ADS')),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final title = find.descendant(of: find.byType(AppBar), matching: find.text(_t('bannerTitle')));
    expect(title, findsOneWidget);
    expect(t.renderObject<RenderParagraph>(title).didExceedMaxLines, isFalse, reason: 'сарлавҳа кесилмайди');
    expect(t.widget<IconButton>(find.byKey(SplashAdPurchaseScreen.myAdsKey)).tooltip, _t('myAds'));
    await t.tap(find.byKey(SplashAdPurchaseScreen.myAdsKey));
    await t.pumpAndSettle();
    expect(find.text('MY ADS'), findsOneWidget);
  });
  // Эга 2026-11-30: «тепадаги каруселли банерни пастдаги банерларга тенглаштир» — тепа банер ҳам шу креатив, жойи алоҳида
  // (тарифи алоҳида ва қимматроқ — «шуниси»).
  testWidgets('тепа банер: худди шу расм/дўкон/видео формаси, сарлавҳа ва жой — тепа банер; эски сарлавҳа/логотип йўқ', (t) async {
    final svc = await open(t, placement: AdPlacementIds.homeTopTicker, targets: const [HomeBannerTarget.shop('Гурлан нон')]);
    expect(svc.infoPlacements, [AdPlacementIds.homeTopTicker]);
    expect(find.text(_t('tickerTitle')), findsOneWidget);
    expect(find.text(_t('bannerImageSpec')), findsOneWidget);
    expect(find.byKey(SplashAdPurchaseScreen.textKey), findsNothing);
    expect(find.byKey(const Key('splash-buy-title')), findsNothing, reason: 'эски сарлавҳа майдони олиб ташланди');
    await tapQuote(t);
    expect(find.text(_t('needImage')), findsOneWidget, reason: 'расм мажбурий');
    expect(svc.quotes, isEmpty);
    await t.tap(find.text(_t('image')));
    await t.pumpAndSettle();
    await tapQuote(t);
    final q = svc.quotes.single;
    expect([q.placement, q.publicId, q.title, q.caption], [AdPlacementIds.homeTopTicker, 'Abcdefgh23', '', '']);
    expect(svc.byteUploads, [_bytes.length + 1], reason: 'кесилган (1120×400) байтлар');
    final m = q.toMap();
    expect(m['placement'], AdPlacementIds.homeTopTicker);
    expect((m['creative'] as Map).keys, unorderedEquals(['imageUrl', 'publicId']));
    await t.tap(find.byKey(SplashAdPurchaseScreen.payKey));
    await t.pumpAndSettle();
    expect(svc.purchases.single.$1.placement, AdPlacementIds.homeTopTicker);
  });

  test('тепа банер сўрови — банер креативи (ҳавола ёки дўкон, видео ихтиёрий)', () {
    const r = SplashAdPurchaseRequest(
        clientRequestId: 'x1234567', days: 1, startDay: '2026-11-30', areaLevel: 'republic',
        placement: AdPlacementIds.homeTopTicker, imageUrl: 'u', linkUrl: 'https://x.uz');
    expect(r.toMap()['creative'], {'imageUrl': 'u', 'linkUrl': 'https://x.uz'});
  });

  test('кесиш тўртбурчаги: кенг расм — ён томони, баланд — тепа/пасти; 2,8 : 1 (чегара: айнан шу нисбат)', () {
    final wide = homeBannerCropRect(2000, 400);
    expect(wide.width / wide.height, closeTo(2.8, 1e-9));
    expect(wide.left, closeTo((2000 - 1120) / 2, 1e-9));
    final tall = homeBannerCropRect(1080, 1920);
    expect(tall.width, 1080);
    expect(tall.width / tall.height, closeTo(2.8, 1e-9));
    expect(tall.top, closeTo((1920 - 1080 / 2.8) / 2, 1e-9));
    final exact = homeBannerCropRect(1120, 400);
    expect([exact.left, exact.top, exact.width, exact.height], [0, 0, 1120, 400]);
    expect(homeBannerCropRect(0, 10).isEmpty, isTrue);
  });

  test('сўров шакли: банер креативи — publicId ёки linkUrl (бири), видео ихтиёрий', () {
    const withShop = SplashAdPurchaseRequest(
        clientRequestId: 'x1234567', days: 1, startDay: '2026-11-29', areaLevel: 'republic',
        placement: AdPlacementIds.homeBanner, imageUrl: 'u', publicId: 'Abcdefgh23', linkUrl: 'https://x.uz');
    expect(withShop.toMap()['placement'], AdPlacementIds.homeBanner);
    expect(withShop.toMap()['creative'], {'imageUrl': 'u', 'publicId': 'Abcdefgh23'});
    expect(SplashAdOrderView.fromMap(const {'orderId': 'a', 'placement': 'home_banner', 'hasVideo': true}).hasVideo, isTrue);
  });
}
