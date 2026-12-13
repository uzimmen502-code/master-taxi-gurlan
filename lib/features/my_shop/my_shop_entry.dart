import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/service_config_holder.dart';
import '../../core/utils/formatters.dart';
import '../business_map/domain/business.dart';
import '../business_map/domain/business_type_profile.dart';
import '../business_map/screens/business_product_form_screen.dart';
import '../supermarket/data/supermarket_repository.dart' show FirebaseSupermarketApi, SupermarketAccessCache;
import '../supermarket/domain/sm_taxonomy.dart' show kSmMarketDirections;
import '../supermarket/partner/sm_partner_screen.dart' show SmPartnerQuickAddScreen;
import 'my_shop_presence.dart';
import 'open_my_shop.dart';
import 'screens/main_shop_screen.dart';

/// Аҳоли бозоридан («＋» ва «Менинг дўконим» тугмалари) дўконга кириш йўллари. Ягона омбор
/// (`tv_shop_items`): бозордаги «＋» ҳам, дўкондаги «Маҳсулот қўшиш» ҳам БИР ХИЛ форма.

Future<String> _ownPhone() async {
  final prefs = await SharedPreferences.getInstance();
  return canonicalPhoneId(prefs.getString('user_phone') ?? '');
}

void _needPhone(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(context.tr('need_phone_profile'))),
  );
}

/// Супермаркет ҳамкорлиги ҳолати — фақат ОЛДИНДАН саралаш учун (бош экран юклаган кеш, ≤30 дақ; йўқ бўлса — 5 дақ
/// кешли `getSupermarketAccess`). «Фаол» бўлса ҳам қарор СЕРВЕРДАН ([SmPartnerQuickAddScreen] `registration()`);
/// бошқа ҳолат ёки хато — бозор шакли дарҳол (ҳамкор бўлмаганларга ортиқча сервер чақируви ва кутиш йўқ).
Future<String> _smPartnerStateHint() async {
  try {
    if (!ServiceConfigHolder.isVisible('supermarket')) return 'none';
    final stale = SupermarketAccessCache.peekStale();
    if (stale != null) return stale.partnerState;
    return (await SupermarketAccessCache.get(FirebaseSupermarketApi())).partnerState;
  } catch (e) {
    debugPrint('[OpenNewProduct] SM_PARTNER_STATE_HINT_FAILED: $e');
    return 'none';
  }
}

/// Янги маҳсулот формаси (эганинг ўз дўкони). Телефон йўқ бўлса — содда хабар.
/// «Бозорлар» (эга 2026-11-15): [market] берилса (бозор ичидаги қизил «+») — бозор ва [category] олдиндан
/// танланган; бўлмаса (Аралаш «+») форма «Қаерда сотасиз?» чиплари билан, Аралаш танланган ҳолда очилади.
/// Эга 2026-12-13 (2b): Деҳқон, Гўшт, Маиший техника «+»ида шу йўналишдаги фаол Супермаркет ҳамкори Супермаркет
/// шаклини олади ([kSmMarketDirections], [SmPartnerQuickAddScreen]); Аралаш «+» — ўз шаклида (эга: «қолсин»).
/// `ownPhone`, `loadName`, `push`, `smPartnerState` — тест учун.
Future<void> openNewProduct(
  BuildContext context, {
  String? market,
  String? category,
  Future<String> Function()? ownPhone,
  Future<String> Function(String phone)? loadName,
  MyShopPush? push,
  Future<String> Function()? smPartnerState,
}) async {
  final phone = await (ownPhone ?? _ownPhone)();
  if (!context.mounted) return;
  if (phoneDigits(phone).length < 9) {
    _needPhone(context);
    return;
  }
  var name = '';
  try {
    name = await (loadName ?? loadMainShopName)(phone);
  } catch (e) {
    // Ном ҳамроҳ маълумот: ўқилмаса форма «Менинг дўконим» номи билан очилади.
    debugPrint('[OpenNewProduct] shop name unavailable: $e');
  }
  if (!context.mounted) return;
  final business = Business.ownShop(
    ownerId: phone,
    name: name.isNotEmpty ? name : context.tr('my_shop_title'),
    districtId: ServiceConfigHolder.districtId.trim(),
  );
  // [title] — Супермаркет шаклида ёзилган ном (ўша ердан «Бозор шаклида қўшиш»); бирлик — дўкон бошланғичи.
  Widget form([String title = '']) => BusinessProductFormScreen(
        business: business,
        initialMarket: market,
        initialCategory: category,
        initialOffer: title.isEmpty
            ? null
            : (title: title, kind: 'product', priceUnitWire: BusinessTypeProfile.forBusiness(business).defaultPriceUnit.wire),
      );
  final pushScreen = push ?? (s) => _push(context, s);
  final m = (market ?? '').trim();
  if (kSmMarketDirections.containsKey(m) && await (smPartnerState ?? _smPartnerStateHint)() == 'active') {
    if (!context.mounted) return;
    await pushScreen(SmPartnerQuickAddScreen(
      market: m,
      marketForm: form,
      // 2c (эга 2026-12-13): Супермаркетга сақлангач «Бозорга ҳам эълон бериш» — шу бозор шакли тўлдирилган ҳолда.
      marketCopyForm: (copy) => BusinessProductFormScreen(
        business: business,
        initialMarket: market,
        initialCategory: category,
        copyFrom: copy,
      ),
    ));
    return;
  }
  if (!context.mounted) return;
  await pushScreen(form());
}

/// «Менинг дўконим» (дўконлар рўйхати ёки биринчи кириш) — бозор экранидан.
Future<void> openMyShopFromMarket(
  BuildContext context, {
  Future<String> Function()? ownPhone,
  Future<MyShopPresence> Function(String phone)? loadPresence,
  MyShopPush? push,
}) async {
  final phone = await (ownPhone ?? _ownPhone)();
  if (!context.mounted) return;
  if (phoneDigits(phone).length < 9) {
    _needPhone(context);
    return;
  }
  final presence = await (loadPresence ?? MyShopPresence.load)(phone);
  if (!context.mounted) return;
  await openMyShop(
    context,
    phone: phone,
    presence: presence,
    push: push ?? (s) => _push(context, s),
  );
}

Future<void> _push(BuildContext context, Widget screen) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
