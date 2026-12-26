// Эга 2026-11-20 «енгил дизайн»: бош саҳифа карточкалари тартиби, дарвозалари, ўлчамлари,
// катта шрифт (1.3 / 1.5) ва 360 px энда тошиш йўқлиги, 3 тил.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/widgets/ava_bottom_nav.dart';
import 'package:ava_gurlan/features/home/widgets/home_info_ticker.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _birthDateForAge(int age) => '${DateTime.now().year - age}-01-01';

bool _all(String _) => true;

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

HomeLiteCardData _card(String id, {String? image, HomeLiteImageFit fit = HomeLiteImageFit.cover}) => HomeLiteCardData(
      id: id,
      title: 'Шаҳарлараро такси',
      caption: 'Усталар ва мутахассислар хизматидан фойдаланинг',
      imagePath: image,
      icon: Icons.local_taxi_rounded,
      fit: fit,
      onTap: () {},
    );

void main() {
  group('«Эълон ва хизматлар» — тартиб ва дарвозалар', () {
    // Эга тартиби 2026-11-28.
    // Эга 2026-12-19 (тур v2 8-банд): Суғурта, Поезд, Авиа — «Транспорт ва логистика»га кўчди.
    // Эга 2026-12-26: «Яқинларим — Оила шажараси» (`family`) — бўлимнинг биринчи карточкаси, доим.
    test('ҳаммаси очиқ, ёш 30 — Яқинларим · Танишув · Янги эълонлар · Кафе · Вакансиялар · Ўқув марказлари · Почта · Пул', () {
      expect(
        homeAdsServicesCardIds(isVisible: _all, viewerBirthDate: _birthDateForAge(30), restaurantsAllowed: true),
        ['family', 'dating', 'ads', 'restaurants', 'vacancies', 'tutors', 'logistics', 'pay'],
      );
    });

    test('тўлиқ тартиб (эга 2026-11-28, 2026-12-19, 2026-12-26): Яқинларим · … · Почта · Пул · Туғилган кун; саватча, суғурта, поезд, авиа йўқ', () {
      expect(
        homeAdsServicesCardIds(
          isVisible: _all,
          viewerBirthDate: _birthDateForAge(30),
          restaurantsAllowed: true,
          birthDatePromptVisible: true,
        ),
        ['family', 'dating', 'ads', 'restaurants', 'vacancies', 'tutors', 'logistics', 'pay', 'birth_date'],
      );
    });

    // Эга 2026-12-26 («барчага доимий кўринсин»): «Яқинларим» карточкасининг ЯГОНА шарти — админдаги `circles`
    // дарвозаси. Аввалги шартлар (байрам саватчаси очиқ ВА туғилган кунли яқинлар < 5) йўқ — параметрларнинг ўзи йўқ.
    test('дарвозалар: Вакансиялар — jobs; Яқинларим — фақат circles (саватча/сана шартисиз, доим биринчи); Суғурта бу бўлимда йўқ', () {
      List<String> ids({bool Function(String)? v}) =>
          homeAdsServicesCardIds(
            isVisible: v ?? _all,
            viewerBirthDate: '',
            restaurantsAllowed: false,
          );
      expect(ids(v: (id) => id != 'jobs').contains('vacancies'), isFalse);
      expect(ids().contains('vacancies'), isTrue);
      expect(ids().first, 'family', reason: 'бўлимнинг биринчи карточкаси');
      expect(ids(v: (id) => id == 'circles'), ['family'], reason: 'бошқа ҳеч нарса очиқ бўлмаса ҳам — кўринади');
      expect(ids(v: (id) => id != 'circles').contains('family'), isFalse, reason: 'админ ёпса — йўқ');
      expect(ids().contains('relatives_bday'), isFalse, reason: 'шартли карточка олиб ташланди');
      expect(kHomeAdsServicesCardModules['family'], ['circles']);
      expect(kHomeAdsServicesCardTitleKeys['family'], 'home_module_relatives');
      expect(ids().contains('holiday'), isFalse, reason: 'саватча «Бозорлар»га кўчди');
      // Эга 2026-12-19: суғурта, поезд, авиа — «Транспорт ва логистика»да (бу ерда модул очиқ бўлса ҳам йўқ).
      for (final moved in kHomeTransportMovedCardIds) {
        expect(ids().contains(moved), isFalse, reason: moved);
      }
      expect(ids(v: (id) => id != 'tutors').contains('tutors'), isFalse);
    });

    // Merge'дан кейин (2026-11-28): ҳуклар car_insurance_home_section'га уланган.
    testWidgets('суғурта ҳуклари: карточка = car_insurance; сервер ҳолатини ўқиб бўлмаса дарвоза false', (t) async {
      expect(await homeInsuranceVisible('998901234567'), isFalse);
      expect(await homeInsuranceVisible(''), isFalse);
      HomeLiteCardData? got;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        got = homeInsuranceCard(c, phone: '998901234567');
        return const SizedBox();
      })));
      expect(got, isNotNull);
      expect(got!.id, 'car_insurance');
      expect(got!.imagePath, 'assets/images/services/card_car_insurance_v1.webp');
    });

    // Эга 2026-11-29: 18..50 (аввал 18..60, ундан олдин 18..45).
    test('Танишув: 17 — йўқ, 18 — бор, 50 — бор, 51 — йўқ, туғилган сана йўқ — йўқ', () {
      List<String> ids(String bd) =>
          homeAdsServicesCardIds(isVisible: _all, viewerBirthDate: bd, restaurantsAllowed: false);
      expect(ids(_birthDateForAge(17)).contains('dating'), isFalse);
      expect(ids(_birthDateForAge(18)).contains('dating'), isTrue);
      expect(ids(_birthDateForAge(46)).contains('dating'), isTrue);
      expect(ids(_birthDateForAge(50)).contains('dating'), isTrue);
      expect(ids(_birthDateForAge(51)).contains('dating'), isFalse);
      expect(ids(_birthDateForAge(60)).contains('dating'), isFalse);
      expect(ids('').contains('dating'), isFalse);
      // ёш мос, лекин модул ёпиқ — йўқ
      expect(
        homeAdsServicesCardIds(
          isVisible: (id) => id != 'dating',
          viewerBirthDate: _birthDateForAge(30),
          restaurantsAllowed: false,
        ).contains('dating'),
        isFalse,
      );
    });

    test('Пул ўтказмалари: биронта pay_* ёқилмаган — карта йўқ; биттаси етарли', () {
      List<String> ids(Set<String> on) => homeAdsServicesCardIds(
            isVisible: (id) => on.contains(id),
            viewerBirthDate: '',
            restaurantsAllowed: false,
          );
      expect(ids({}).contains('pay'), isFalse);
      expect(ids({'pay_click'}), ['pay']);
      expect(ids({'pay_paynet', 'pay_payme'}), ['pay']);
      expect(visiblePayModules((id) => id != 'pay_click'), ['pay_payme', 'pay_paynet']);
      expect(visiblePayModules((_) => false), isEmpty);
    });

    test('Почта жўнатиш — logistics дарвозаси; Янги эълонлар — jobs; Кафе — ўз дарвозаси', () {
      final ids = homeAdsServicesCardIds(
        isVisible: (id) => id != 'logistics' && id != 'jobs',
        viewerBirthDate: '',
        restaurantsAllowed: false,
      );
      // tutors — ўз дарвозаси; поезд, авиа — 2026-12-19 дан «Транспорт»да; family — 2026-12-26 дан бўлим бошида.
      expect(ids, ['family', 'tutors', 'pay']);
    });
  });

  // Эга 2026-12-19 (тур v2 8-банд): «Поезд чипталари», «Авиа чипталари», «Машинангизни суғурталанг» — «Эълон ва
  // хизматлар»дан «Транспорт ва логистика»га; модул ID'лари ўзгармайди; бош экран ва админ матрицаси — бир манба.
  group('карточкалар кўчиши: поезд, авиа, суғурта → «Транспорт ва логистика»', () {
    test('кўчган карточкалар — транспорт охирида, шу тартибда; ID = модул ID', () {
      expect(kHomeTransportMovedCardIds, ['railway_tickets', 'air_tickets', 'car_insurance']);
      expect(kHomeTransportCardOrder, [...kHomeTransportModuleIds, ...kHomeTransportMovedCardIds]);
      for (final id in kHomeTransportMovedCardIds) {
        expect(kHomeTransportCardTitleKeys[id], isNotNull, reason: id);
        expect(kHomeAdsServicesCardTitleKeys.containsKey(id), isFalse, reason: id);
        expect(kHomeAdsServicesCardModules.containsKey(id), isFalse, reason: id);
      }
    });
    test('суғурта: модул ВА сервер босқичи — иккаласи бўлсагина; поезд/авиа — ўз дарвозаси', () {
      expect(homeTransportCardIds(_all), isNot(contains('car_insurance')), reason: 'босқич ёпиқ');
      expect(homeTransportCardIds(_all, insuranceAvailable: true), contains('car_insurance'));
      expect(homeTransportCardIds((id) => id != 'car_insurance', insuranceAvailable: true), isNot(contains('car_insurance')));
      expect(homeTransportCardIds((id) => id == 'railway_tickets'), ['railway_tickets']);
      expect(homeTransportCardIds((id) => id == 'air_tickets', insuranceAvailable: true), ['air_tickets']);
    });
    test('«Эълон ва хизматлар»да йўқ (модул очиқ, босқич очиқ бўлса ҳам)', () {
      final ads = homeAdsServicesCardIds(isVisible: _all, viewerBirthDate: _birthDateForAge(30), restaurantsAllowed: true);
      for (final id in kHomeTransportMovedCardIds) {
        expect(ads, isNot(contains(id)), reason: id);
      }
    });
  });

  group('«Транспорт ва логистика»', () {
    test('тартиб: Шаҳарлараро · Маҳаллий · Маршрут · Юк (туман ичида) · Юк (шаҳарлараро/халқаро) · Поезд · Авиа · Суғурта', () {
      expect(homeTransportCardIds(_all, insuranceAvailable: true), [
        'intercity', 'local_taxi', 'marshrut', 'yuk_local', 'yuk_intercity',
        'railway_tickets', 'air_tickets', 'car_insurance',
      ]);
      expect(homeTransportCardIds((id) => id == 'marshrut'), ['marshrut']);
    });

    test('yuk_intercity (эга 2026-11-27): yuk_local дан кейин; модул яширин бўлса — карточка йўқ', () {
      expect(homeTransportCardIds((id) => id == 'yuk_local' || id == 'yuk_intercity'), ['yuk_local', 'yuk_intercity']);
      expect(homeTransportCardIds((id) => id != 'yuk_intercity' && !kHomeTransportMovedCardIds.contains(id)),
          ['intercity', 'local_taxi', 'marshrut', 'yuk_local']);
      expect(homeTransportCardIds((id) => id == 'yuk_intercity'), ['yuk_intercity']);
      expect(homeTransportCardIds((_) => false), isEmpty);
      expect(kHomeYukIntercityCardImage, startsWith('assets/images/home/'));
      expect(File(kHomeYukIntercityCardImage).existsSync(), isTrue);
    });
  });

  group('HomeLiteSection / HomeLiteCard', () {
    Future<void> pump(WidgetTester t, List<HomeLiteCardData> cards, {double scale = 1, double width = 360}) async {
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: HomeLiteSection(title: 'Транспорт ва логистика', cards: cards),
            ),
          ),
        ),
      ));
    }

    testWidgets('ўлчамлар: сарлавҳа 18/600, карточка 16/600, изоҳ 14 ink2, радиус 16, расм 100×64, оралиқ 10', (t) async {
      await pump(t, [_card('a'), _card('b')]);
      final title = t.widget<Text>(find.byKey(const ValueKey('home_lite_section_title')));
      expect(title.style!.fontSize, 18);
      expect(title.style!.fontWeight, FontWeight.w600);
      final ct = t.widget<Text>(find.byKey(const ValueKey('home_lite_title_a')));
      expect(ct.style!.fontSize, 16);
      expect(ct.style!.fontWeight, FontWeight.w600);
      final cap = t.widget<Text>(find.byKey(const ValueKey('home_lite_caption_a')));
      expect(cap.style!.fontSize, 14);
      expect(cap.style!.color, AvaLight.ink2);
      final m = t.widget<Material>(find.byKey(const ValueKey('home_lite_card_a')));
      expect((m.shape! as RoundedRectangleBorder).borderRadius, BorderRadius.circular(16));
      expect(m.color, AvaLight.surface);
      final img = t.getSize(find.byKey(const ValueKey('home_lite_image_a')));
      // Эга 2026-11-28: расм ҚАТЪИЙ 100×64 (чўзилмайди), карточка ҚАТЪИЙ 76 (6 px ички чет), расм вертикал марказда.
      expect(img.width, 100);
      expect(img.height, 64);
      final card = t.getRect(find.byKey(const ValueKey('home_lite_card_a')));
      expect(card.height, kHomeLiteCardHeight);
      final imgRect = t.getRect(find.byKey(const ValueKey('home_lite_image_a')));
      expect(imgRect.left - card.left, kHomeLiteImageInset);
      expect(imgRect.top - card.top, kHomeLiteImageInset);
      expect(card.bottom - imgRect.bottom, kHomeLiteImageInset);
      final gap = t.getTopLeft(find.byKey(const ValueKey('home_lite_card_b'))).dy -
          t.getBottomLeft(find.byKey(const ValueKey('home_lite_card_a'))).dy;
      expect(gap, inInclusiveRange(10, 12));
    });

    testWidgets('карточка йўқ — бўлим ҳам йўқ', (t) async {
      await pump(t, const []);
      expect(find.byKey(const ValueKey('home_lite_section_title')), findsNothing);
    });

    testWidgets('босилганда onTap', (t) async {
      var taps = 0;
      await pump(t, [
        HomeLiteCardData(id: 'x', title: 't', caption: 'c', icon: Icons.add, onTap: () => taps++),
      ]);
      await t.tap(find.byKey(const ValueKey('home_lite_card_x')));
      expect(taps, 1);
    });
  });

  group('катта шрифт ва тор экран — тошиш йўқ (ҳақиқий Inter шрифти)', () {
    for (final scale in [1.0, 1.3, 1.5]) {
      for (final width in [360.0, 320.0]) {
        testWidgets('scale $scale, эни $width', (t) async {
          await _loadInter(t);
          await t.binding.setSurfaceSize(Size(width, 2400));
          addTearDown(() => t.binding.setSurfaceSize(null));
          await t.pumpWidget(MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: MediaQueryData(size: Size(width, 2400), textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                bottomNavigationBar: AvaBottomNav(current: AvaNavTab.home, onTap: (_) {}, messagesBadge: 12),
                body: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const HomeInfoTicker(ads: []),
                      const SizedBox(height: 12),
                      // HomeGlobalSearchBar — Firestore'ни дарҳол очади, тестда йўқ (бир қаторли TextField).
                      HomeMarketsBlock(
                        onOpen: (_) {},
                        isVisible: _all,
                        loadTaxonomy: () async => MarketTaxonomy.fromMap(const {'version': 1, 'markets': {}}),
                      ),
                      HomeLiteSection(title: 'Эълон ва хизматлар', cards: [
                        _card('dating'),
                        _card('ads', image: 'assets/images/services/service_jobs.png', fit: HomeLiteImageFit.contain),
                        _card('restaurants', image: 'assets/images/banners/banner_food.jpg'),
                      ]),
                    ],
                  ),
                ),
              ),
            ),
          ));
          await t.pump(const Duration(milliseconds: 100));
          expect(t.takeException(), isNull);
          // Эга 2026-11-28 (б): катта шрифтда ҳам расм 100×64, карточка 76, ёзув 1.0 масштабда (қисилган).
          final img = t.getSize(find.byKey(const ValueKey('home_lite_image_market_electronics')));
          expect(img, const Size(100, 64));
          expect(t.getSize(find.byKey(const ValueKey('home_lite_card_market_electronics'))).height,
              kHomeLiteCardHeight);
          final titleCtx = t.element(find.byKey(const ValueKey('home_lite_title_market_electronics')));
          expect(MediaQuery.textScalerOf(titleCtx).scale(16), 16, reason: 'ёзув телефон шрифтидан қатъи назар бир хил');
          expect(t.getSize(find.byType(HomeInfoTicker)).height, HomeInfoTicker.height);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  });

  test('lang: «енгил дизайн» калитлари 3 тилда, uz_Latn янги алифбода', () {
    final cyr = _lang('uz_Cyrl'), lat = _lang('uz_Latn'), ru = _lang('ru');
    const keys = [
      'home_lite_section_ads_services',
      'home_lite_section_transport',
      'home_lite_section_more',
      'home_lite_dating_caption',
      'home_lite_ads_caption',
      'home_lite_post_title',
      'home_lite_post_caption',
      'home_lite_pay_title',
      'home_lite_pay_caption',
      'home_lite_pay_sheet_title',
      'home_lite_restaurants_title',
      'home_lite_restaurants_caption',
      'home_lite_intercity_caption',
      'home_lite_local_taxi_title',
      'home_lite_local_taxi_caption',
      'home_lite_marshrut_title',
      'home_lite_marshrut_caption',
      'home_lite_yuk_local_title',
      'home_lite_yuk_local_caption',
      'home_lite_yuk_intercity_title',
      'home_lite_yuk_intercity_caption',
      'home_lite_avagram_caption',
      'home_lite_business_map_title',
      'home_lite_business_map_caption',
      'home_lite_ev_title',
      'home_lite_ev_caption',
      'home_banner_default_title',
      'home_banner_default_caption',
      'home_banner_cta',
      'home_section_ads',
      'home_nav_cabinet',
    ];
    for (final k in keys) {
      for (final m in [cyr, lat, ru]) {
        expect((m[k] as String?)?.trim().isNotEmpty, isTrue, reason: k);
      }
      final l = lat[k] as String;
      expect(RegExp("[oOgG]['ʻ‘]").hasMatch(l), isFalse, reason: '$k: $l');
      expect(RegExp(r'sh|ch|Sh|Ch').hasMatch(l), isFalse, reason: '$k: $l');
    }
    // Эга матнлари (uz_Cyrl айнан).
    expect(cyr['home_section_ads'], 'Янги эълонлар');
    expect(cyr['home_lite_section_ads_services'], 'Эълон ва хизматлар');
    expect(cyr['home_lite_section_transport'], 'Транспорт ва логистика');
    expect(cyr['home_lite_post_title'], 'Почта жўнатиш');
    expect(cyr['home_lite_pay_title'], 'Пул ўтказмалари');
    expect(cyr['home_lite_restaurants_title'], 'Кафе-ресторанлар');
    expect(cyr['home_lite_local_taxi_title'], 'Маҳаллий такси');
    expect(cyr['home_lite_marshrut_title'], 'Маршрут такси');
    expect(cyr['home_lite_yuk_local_title'], 'Юк ташиш — туман ичида');
    expect(cyr['home_lite_yuk_intercity_title'], 'Юк ташиш — шаҳарлараро / халқаро');
    expect(cyr['home_lite_yuk_intercity_caption'], 'Вилоятлар ва чет элга юк жўнатиш');
    expect(cyr['home_banner_default_title'], 'Мижозлар сизни AVAдан топсин');
    expect(cyr['home_banner_default_caption'], 'Хизматингизни эълон қилинг');
    // Эга 2026-11-29: «Реклама бериш →» (аввал «Эълон бериш →») — «Реклама бериш» марказига олиб боради.
    expect(cyr['home_banner_cta'], 'Реклама бериш →');
    expect(cyr['home_nav_cabinet'], 'Профиль');
    // Матн КАТТА ҲАРФда эмас (sentence case).
    for (final k in ['home_banner_default_title', 'home_banner_default_caption']) {
      for (final m in [cyr, lat, ru]) {
        final v = m[k] as String;
        expect(v == v.toUpperCase(), isFalse, reason: '$k: $v');
      }
    }
  });
}
