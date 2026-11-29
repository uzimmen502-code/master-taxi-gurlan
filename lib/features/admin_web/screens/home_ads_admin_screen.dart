import 'package:flutter/material.dart';

import 'admin_home_ticker_screen.dart';
import 'splash_ads_admin_screen.dart';

/// Админ — «Бош экран рекламаси» (эга 2026-11-30: «барчасини битта экранда таҳрирлаш, созлаш учун»).
/// Аввалги тўртта бўлим битта жойда:
///   * «Илова юкланишида» — splash реклама (эга 2026-11-30, 2-тур: «Илова юкланишдаги ҳам шу бўлим ичига жойлаштирилсин»);
///   * «Тепа банер» — тепа карусел пуллик рекламаси (`home_top_ticker`): модерация, тариф (алоҳида, қимматроқ — «шуниси»);
///   * «Пастдаги банерлар» (эга 2026-11-30, 2-тур: «Карусел банер номи - Пастдаги банерлар бўлсин») — пастдаги 4 та карусел (`home_banner`): модерация, тариф;
///   * «Админ матнлари» — тепа каруселдаги матн слайдлари (`home_ticker_ads`, аввалги «Бегущая строка»).
/// Ёзиш йўллари ўзгармади (сервер функциялари ва `home_ticker_ads` репозиторийси).
class HomeAdsAdminScreen extends StatelessWidget {
  const HomeAdsAdminScreen({super.key});

  static const splashTabKey = Key('home-ads-admin-splash');
  static const topTabKey = Key('home-ads-admin-top');
  static const carouselTabKey = Key('home-ads-admin-carousel');
  static const textsTabKey = Key('home-ads-admin-texts');

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Бош экран рекламаси'),
          bottom: const TabBar(tabs: [
            Tab(key: splashTabKey, text: 'Илова юкланишида'),
            Tab(key: topTabKey, text: 'Тепа банер'),
            Tab(key: carouselTabKey, text: 'Пастдаги банерлар'),
            Tab(key: textsTabKey, text: 'Админ матнлари'),
          ]),
        ),
        body: const TabBarView(children: [
          SplashAdsAdminScreen(embedded: true),
          SplashAdsAdminScreen(placement: 'home_top_ticker', embedded: true),
          SplashAdsAdminScreen(placement: 'home_banner', embedded: true),
          AdminHomeTickerScreen(),
        ]),
      ),
    );
  }
}
