// Эга 2026-11-30: «Бош экранда АВА Супермаркет ва Саватча карточкалари кечикиб чиқишини ҳам тузат».
// Symptom: иловани ҳар очганда иккала карточка 1–3 сониядан кейин пайдо бўлади.
// Root cause: Супермаркет — getSupermarketAccess (0,4–1,4 с) жавобигача яширин; саватча — рухсат + каталог КЕТМА-КЕТ;
// натижа сақланмасди. Fix: охирги ҳолат телефонда (туман бўйича) — дарҳол; сервер жавоби келгач янгиланади; рухсат
// ва каталог параллел.
import 'dart:io';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/features/ad_center/home_banner_paid.dart';
import 'package:ava_gurlan/features/home/controllers/home_card_hints.dart';
import 'package:ava_gurlan/features/home/widgets/home_ad_carousel.dart';
import 'package:ava_gurlan/features/supermarket/data/holiday_repository.dart';
import 'package:ava_gurlan/features/home/controllers/home_holiday_cards.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const gurlan = GeoArea(regionId: 'xorazm', districtId: 'gurlan', regionLabel: 'Хоразм', districtLabel: 'Гурлан');
const chilonzor = GeoArea(regionId: 'toshkent_shahri', districtId: 'chilonzor', regionLabel: 'Тошкент', districtLabel: 'Чилонзор');

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeoContext.resetForTest();
    HomeCardHints.resetForTest();
  });

  test('белги йўқ — карточка сервер жавобини кутади (аввалги хатти-ҳаракат)', () async {
    await HomeCardHints.load();
    expect(HomeCardHints.smAllowed, isFalse);
    expect(HomeCardHints.basket, isNull);
  });

  test('сақланган ҳолат кейинги очилишда дарҳол (шу туманда); бошқа туманда — ишлатилмайди', () async {
    await GeoContext.setActive(gurlan, GeoAreaSource.manual);
    await HomeCardHints.saveSm(true);
    await HomeCardHints.saveBasket(const HomeHolidayState(holiday: true, birthdays: 2, bonusActive: true));
    HomeCardHints.resetForTest(); // «илова қайта очилди»
    await HomeCardHints.load();
    expect(HomeCardHints.smAllowed, isTrue);
    final b = HomeCardHints.basket!;
    expect([b.holiday, b.birthdays, b.bonusActive], [true, 2, true]);
    await GeoContext.setActive(chilonzor, GeoAreaSource.manual);
    expect(HomeCardHints.smAllowed, isFalse, reason: 'бошқа туман — сервер жавобини кутади');
    expect(HomeCardHints.basket, isNull);
  });

  test('сервер «рухсат йўқ» деса — белги ҳам ўчади (карточка кейинги очилишда чиқмайди)', () async {
    await GeoContext.setActive(gurlan, GeoAreaSource.manual);
    await HomeCardHints.saveSm(true);
    await HomeCardHints.saveSm(false);
    HomeCardHints.resetForTest();
    await HomeCardHints.load();
    expect(HomeCardHints.smAllowed, isFalse);
  });

  test('суғурта карточкаси белгиси (шу туманда), бошқа туманда — йўқ', () async {
    await GeoContext.setActive(gurlan, GeoAreaSource.manual);
    await HomeCardHints.saveInsurance(true);
    HomeCardHints.resetForTest();
    await HomeCardHints.load();
    expect(HomeCardHints.insurance, isTrue);
    await GeoContext.setActive(chilonzor, GeoAreaSource.manual);
    expect(HomeCardHints.insurance, isFalse);
  });

  test('бош экран: суғурта белгидан бошлайди, рақам бўш бўлса сўрамайди ва белгини бузмайди; кафе — модул очиқ бўлса биринчи кадрдан', () {
    final home = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(home.contains('bool _insuranceVisible = HomeCardHints.insurance;'), isTrue);
    final i = home.indexOf('Future<void> _resolveInsuranceCard');
    final body = home.substring(i, home.indexOf('List<HomeLiteCardData> _adsServicesCards', i));
    expect(body.indexOf('if (phone.isEmpty) return;'), lessThan(body.indexOf('homeInsuranceVisible(phone')));
    expect(body.contains('HomeCardHints.saveInsurance(ok)'), isTrue);
    expect(home.contains('bool _restaurantsAllowed = ServiceConfigHolder.isOpenable(kRestaurantsModuleId);'), isTrue);
  });

  test('реклама рўйхати: сақланади ва кейинги очилишда карусел скелетсиз (шу туманда, муддати ўтган — чиқмайди)', () async {
    await GeoContext.setActive(gurlan, GeoAreaSource.manual);
    final now = DateTime.now();
    final live = HomeBannerPaidAd(id: 'a', imageUrl: 'https://x/a.jpg', weight: 3, startAt: now.subtract(const Duration(days: 1)), endAt: now.add(const Duration(days: 1)));
    final ended = HomeBannerPaidAd(id: 'b', imageUrl: 'https://x/b.jpg', startAt: now.subtract(const Duration(days: 3)), endAt: now.subtract(const Duration(days: 1)));
    await HomeCardHints.saveAds(HomeCardHints.adsBanner, [live, ended]);
    HomeCardHints.resetForTest();
    await HomeCardHints.load();
    final back = HomeCardHints.ads(HomeCardHints.adsBanner)!;
    expect([for (final x in back) x.id], ['a', 'b']);
    expect(back.first.weight, 3);
    final feed = HomeAdCarouselFeed();
    expect(feed.loaded.value, isTrue, reason: 'скелет йўқ');
    expect([for (final x in feed.ads.value) x.id], ['a'], reason: 'муддати ўтгани чиқмайди');
    feed.dispose();
    await GeoContext.setActive(chilonzor, GeoAreaSource.manual);
    final other = HomeAdCarouselFeed();
    expect(other.loaded.value, isFalse, reason: 'бошқа туман — сервер жавобини кутади');
    other.dispose();
  });

  test('байрам каталоги телефонда сақланади ва илова очилганда тикланади', () async {
    await HolidayCatalogCache.persistRaw(const {'occasions': []});
    await HolidayCatalogCache.restore();
    expect(HolidayCatalogCache.cached, isNotNull);
    expect(holidayMarketCached(), isNull, reason: 'бозор мақсадли байрам йўқ');
  });

  test('уланишлар: main юклайди, бозорлар блоки ва бош экран белгидан бошлайди ва сақлайди; рухсат+каталог параллел', () {
    final main = File('lib/main.dart').readAsStringSync();
    // Эга 2026-12-14: кешлар `_bootstrap`да параллел (Future.wait), MyApp'дан олдин кутилади.
    expect(main.contains('HomeCardHints.load(),'), isTrue);
    final block = File('lib/features/home/widgets/home_markets_block.dart').readAsStringSync();
    expect(block.contains('?? HomeCardHints.smAllowed'), isTrue);
    expect(block.contains('HomeCardHints.saveSm(ok)'), isTrue);
    final home = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(home.contains('HomeCardHints.basket ?? HomeHolidayState.none'), isTrue);
    expect(home.contains('HomeCardHints.saveBasket(s)'), isTrue);
    expect(home.contains('.withMarket(holidayMarketCached())'), isTrue);
    expect(home.contains('HomeCardHints.ads(HomeCardHints.adsTicker)'), isTrue);
    final i2 = home.indexOf('void _onHomeControllerChanged()');
    final b2 = home.substring(i2, home.indexOf('Future<void> _resolveInsuranceCard', i2));
    expect(b2.contains('_refreshDriverRoles()') && b2.contains('_refreshShopPresence()'), isTrue);
    expect(main.contains('HolidayCatalogCache.restore(),'), isTrue);
    final repo = File('lib/features/supermarket/data/holiday_repository.dart').readAsStringSync();
    final i = repo.indexOf('Future<bool> holidayAvailable');
    final body = repo.substring(i, repo.indexOf(RegExp(r'\r?\n\}\r?\n'), i));
    expect(body.indexOf('HolidayCatalogCache.get'), lessThan(body.indexOf('SupermarketAccessCache.get')), reason: 'каталог аввал бошланади');
  });
}
