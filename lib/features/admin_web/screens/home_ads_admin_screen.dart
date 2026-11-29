import 'package:flutter/material.dart';

import 'admin_home_ticker_screen.dart';
import 'splash_ads_admin_screen.dart';

/// Админ — «Бош экран рекламаси» (эга 2026-11-30: «барчасини битта экранда таҳрирлаш, созлаш учун»).
/// Аввалги учта бўлим битта жойда:
///   * «Тепа банер» — тепа карусел пуллик рекламаси (`home_top_ticker`): модерация, тариф (алоҳида, қимматроқ — «шуниси»);
///   * «Карусел банерлар» — пастдаги 4 та карусел (`home_banner`): модерация, тариф;
///   * «Админ матнлари» — тепа каруселдаги матн слайдлари (`home_ticker_ads`, аввалги «Бегущая строка»).
/// Ёзиш йўллари ўзгармади (сервер функциялари ва `home_ticker_ads` репозиторийси).
class HomeAdsAdminScreen extends StatelessWidget {
  const HomeAdsAdminScreen({super.key});

  static const topTabKey = Key('home-ads-admin-top');
  static const carouselTabKey = Key('home-ads-admin-carousel');
  static const textsTabKey = Key('home-ads-admin-texts');

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Бош экран рекламаси'),
          bottom: const TabBar(tabs: [
            Tab(key: topTabKey, text: 'Тепа банер'),
            Tab(key: carouselTabKey, text: 'Карусел банерлар'),
            Tab(key: textsTabKey, text: 'Админ матнлари'),
          ]),
        ),
        body: const TabBarView(children: [
          SplashAdsAdminScreen(placement: 'home_top_ticker', embedded: true),
          SplashAdsAdminScreen(placement: 'home_banner', embedded: true),
          AdminHomeTickerScreen(),
        ]),
      ),
    );
  }
}
