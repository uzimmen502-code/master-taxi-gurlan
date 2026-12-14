import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../models/search_index_entry.dart';

/// Универсал қидирув натижасининг тури — тавсифдаги тўртта тоифа + Супермаркет гуруҳи (тезлик аудити 2026-12-14:
/// бош қидирув Супермаркет каталогини ҳам қамрайди, эга 2026-12-15).
enum HomeSearchKind { ad, service, product, video, supermarket }

extension HomeSearchKindX on HomeSearchKind {
  String get l10nKey => switch (this) {
        HomeSearchKind.ad => 'home_search_kind_ad',
        HomeSearchKind.service => 'home_search_kind_service',
        HomeSearchKind.product => 'home_search_kind_product',
        HomeSearchKind.video => 'home_search_kind_video',
        // Модул номи («AVA Супермаркет») — мавжуд калит, 3 тилда.
        HomeSearchKind.supermarket => 'sm_title',
      };

  String label(BuildContext context) => context.tr(l10nKey);

  IconData get icon => switch (this) {
        HomeSearchKind.ad => Icons.campaign_outlined,
        HomeSearchKind.service => Icons.handyman_outlined,
        HomeSearchKind.product => Icons.shopping_bag_outlined,
        HomeSearchKind.video => Icons.play_circle_outline_rounded,
        HomeSearchKind.supermarket => Icons.local_grocery_store_outlined,
      };
}

/// `search_index` даги ички турни тавсифдаги тўртта тоифага келтиради.
///
/// Индексда 9 та тур бор, тавсиф эса фойдаланувчига тўрттасини кўрсатишни
/// сўрайди — шунинг учун харита шу ерда, битта жойда.
HomeSearchKind homeSearchKindOf(SearchIndexEntry e) {
  switch (e.type) {
    case SearchIndexEntry.typeMarketAd:
    case SearchIndexEntry.typeJob:
    case SearchIndexEntry.typeYukListing:
      return HomeSearchKind.ad;

    case SearchIndexEntry.typeService:
    case SearchIndexEntry.typeIntercityRoute:
    case SearchIndexEntry.typeLocalPlace:
      return HomeSearchKind.service;

    case SearchIndexEntry.typePlatformProduct:
    case SearchIndexEntry.typeBreadProduct:
    case SearchIndexEntry.typeFoodProduct:
    // Онлайн дўкон маҳсулоти ва дўконнинг ўзи (2026-10-25) — «Маҳсулот» тоифаси (дўкон маҳсулот сотади).
    case SearchIndexEntry.typeShopItem:
    case SearchIndexEntry.typeShop:
    // Кафе-ресторан (2026-10-25) — дўкон каби «Маҳсулот» тоифаси (таом сотади).
    case SearchIndexEntry.typeRestaurant:
      return HomeSearchKind.product;
  }
  // Номаълум тур (индекс янгиланса) — «Эълон» энг нейтрал тоифа.
  return HomeSearchKind.ad;
}
