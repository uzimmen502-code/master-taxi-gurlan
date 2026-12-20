// «＋» → «Уй ошпази бўлиш» / «Кафе-ресторан очиш» (эга қарори, 2026-10-16).
//
// Аввал бу мантиқ Кабинетдаги `RestaurantProfileEntry` да эди. Энди «＋»
// менюсидан чақирилади. Икки банд БИР рўйхатдан фойдаланади (`restaurants`),
// фарқи — `legalType`: `individual` = уй ошпази ([Restaurant.isHomeCook]),
// `yatt`/`llc` = кафе-ресторан.
//
//   тури бўйича ресторани йўқ → рўйхатдан ўтиш (турга мос олдиндан танланган)
//   бор (битта ёки бир нечта) → танлов варағи (ҳар бирининг ҳолати билан) + «яна очиш»
//                              — бир эга ЧЕКСИЗ кафе очади (D-REST-15)
// Ҳозирча фақат ЭГА (`ownerUid == мен`); ходимлар — Б2.7.
// Кафе-ресторанлар экранидаги қизил «+» — [openRestaurantPlus] (батч 153).

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../data/restaurants_repository.dart';
import '../domain/restaurant_models.dart';
import 'restaurant_panel_screen.dart';
import 'restaurant_register_screen.dart';

/// Эганинг шу турдаги (уй ошпази ёки кафе) заведениялари — битта сўров.
List<Restaurant> restaurantsOfKind(List<Restaurant> mine, {required bool homeCook}) =>
    mine.where((r) => r.isHomeCook == homeCook).toList(growable: false);

/// Кафе-ресторанлар экранидаги қизил «+» (эга 2026-12-20, батч 153 3-банд):
///   меҳмон (телефон йўқ)       → [onNeedPhone] (мавжуд `needPhoneForAction`);
///   кафе/уй ошпази бизнеси бор → мавжуд таом қўшиш оқими: панелнинг «Меню» таби ([RestaurantPanelScreen.menuTab]);
///                                 бир нечта бўлса — аввал танлов;
///   йўқ                        → танлов «Кафе-ресторан очиш» / «Уй ошпази бўлиш» → [openRestaurantBusiness].
/// Янги ёзув йўқ: фақат мавжуд оқимлар очилади (ресторан яратиш/таом қўшиш — ўша экранларнинг ўз текшируви билан).
Future<void> openRestaurantPlus(
  BuildContext context, {
  required String? ownerUid,
  required VoidCallback onNeedPhone,
  RestaurantsRepository? repository,
  Future<void> Function(BuildContext context, {required bool homeCook})? openBusiness,
  Future<void> Function(BuildContext context, Restaurant restaurant)? openMenu,
}) async {
  final uid = (ownerUid ?? '').replaceAll(RegExp(r'\D'), '');
  // Меҳмон шарти бош экран билан бир хил (`phoneDigits(phone).length < 9`).
  if (uid.length < 9) {
    onNeedPhone();
    return;
  }
  final repo = repository ?? RestaurantsRepository();
  List<Restaurant> mine;
  try {
    mine = await repo.watchMine(uid).first.timeout(const Duration(seconds: 8));
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('restaurants_err_generic'))));
    }
    return;
  }
  if (!context.mounted) return;
  final menu = openMenu ??
      (BuildContext ctx, Restaurant r) => Navigator.push(
            ctx,
            MaterialPageRoute<void>(
              builder: (_) => RestaurantPanelScreen(
                restaurantId: r.id,
                repository: repo,
                initialTab: RestaurantPanelScreen.menuTab,
              ),
            ),
          );
  if (mine.length == 1) {
    await menu(context, mine.single);
    return;
  }
  if (mine.isNotEmpty) {
    final picked = await showModalBottomSheet<Restaurant>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(ctx.tr('restaurants_m_choose_cafe'),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            for (final r in mine)
              ListTile(
                key: ValueKey('rest-plus-pick-${r.id}'),
                leading: Icon(r.isHomeCook ? Icons.soup_kitchen_rounded : Icons.restaurant_rounded),
                title: Text(r.name),
                subtitle: Text(ctx.tr('restaurants_m_status_${r.status}')),
                onTap: () => Navigator.pop(ctx, r),
              ),
          ],
        ),
      ),
    );
    if (picked != null && context.mounted) await menu(context, picked);
    return;
  }
  final homeCook = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('rest-plus-cafe'),
            leading: const Icon(Icons.restaurant_rounded),
            title: Text(ctx.tr('restaurants_m_open_cafe')),
            subtitle: Text(ctx.tr('home_create_cafe_sub')),
            onTap: () => Navigator.pop(ctx, false),
          ),
          ListTile(
            key: const ValueKey('rest-plus-home-cook'),
            leading: const Icon(Icons.soup_kitchen_rounded),
            title: Text(ctx.tr('home_create_home_cook')),
            subtitle: Text(ctx.tr('home_create_home_cook_sub')),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    ),
  );
  if (homeCook == null || !context.mounted) return;
  await (openBusiness ??
      (BuildContext ctx, {required bool homeCook}) =>
          openRestaurantBusiness(ctx, ownerUid: uid, homeCook: homeCook, repository: repo))(context, homeCook: homeCook);
}

Future<void> openRestaurantBusiness(
  BuildContext context, {
  required String ownerUid,
  required bool homeCook,
  RestaurantsRepository? repository,
}) async {
  final repo = repository ?? RestaurantsRepository();
  List<Restaurant> mine;
  try {
    mine = restaurantsOfKind(
      await repo.watchMine(ownerUid).first.timeout(const Duration(seconds: 8)),
      homeCook: homeCook,
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('restaurants_err_generic'))),
      );
    }
    return;
  }
  if (!context.mounted) return;

  Future<void> register() => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RestaurantRegisterScreen(repository: repo, homeCook: homeCook),
        ),
      );
  Future<void> panel(Restaurant r) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RestaurantPanelScreen(restaurantId: r.id, repository: repo),
        ),
      );

  if (mine.isEmpty) {
    await register();
    return;
  }
  // Битта бўлса ҳам варақ: эга кейинги кафесини ҳам шу ердан очади (эга,
  // 2026-10-17: «бир фойдаланувчи бир нечта кафе-ресторан очиши мумкин»).
  // Аввал битта кафеда тўғридан-тўғри панелга тушарди ва иккинчисини очиш
  // йўли йўқ эди. Сервер сон чегарасини қўймайди (D-REST-15).
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              ctx.tr(homeCook ? 'restaurants_m_choose_home_cook' : 'restaurants_m_choose_cafe'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          for (final r in mine)
            ListTile(
              leading: Icon(homeCook ? Icons.soup_kitchen_rounded : Icons.restaurant_rounded),
              title: Text(r.name),
              subtitle: Text(ctx.tr('restaurants_m_status_${r.status}')),
              onTap: () {
                Navigator.pop(ctx);
                panel(r);
              },
            ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: Text(ctx.tr(homeCook ? 'home_create_home_cook' : 'restaurants_m_open_cafe')),
            onTap: () {
              Navigator.pop(ctx);
              register();
            },
          ),
        ],
      ),
    ),
  );
}
