// Эга 2026-11-30: «Бош экранда АВА Супермаркет ва Саватча карточкалари кечикиб чиқишини ҳам тузат».
// Symptom: иловани ҳар очганда иккала карточка 1–3 сониядан кейин пайдо бўлади.
// Root cause: Супермаркет — getSupermarketAccess (0,4–1,4 с) жавобигача яширин; саватча — рухсат + каталог КЕТМА-КЕТ;
// натижа сақланмасди. Fix: охирги ҳолат телефонда (туман бўйича) — дарҳол; сервер жавоби келгач янгиланади; рухсат
// ва каталог параллел.
import 'dart:io';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/features/home/controllers/home_card_hints.dart';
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

  test('уланишлар: main юклайди, бозорлар блоки ва бош экран белгидан бошлайди ва сақлайди; рухсат+каталог параллел', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main.contains('await HomeCardHints.load();'), isTrue);
    final block = File('lib/features/home/widgets/home_markets_block.dart').readAsStringSync();
    expect(block.contains('?? HomeCardHints.smAllowed'), isTrue);
    expect(block.contains('HomeCardHints.saveSm(ok)'), isTrue);
    final home = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(home.contains('HomeCardHints.basket ?? HomeHolidayState.none'), isTrue);
    expect(home.contains('HomeCardHints.saveBasket(s)'), isTrue);
    final repo = File('lib/features/supermarket/data/holiday_repository.dart').readAsStringSync();
    final i = repo.indexOf('Future<bool> holidayAvailable');
    final body = repo.substring(i, repo.indexOf(RegExp(r'\r?\n\}\r?\n'), i));
    expect(body.indexOf('HolidayCatalogCache.get'), lessThan(body.indexOf('SupermarketAccessCache.get')), reason: 'каталог аввал бошланади');
  });
}
