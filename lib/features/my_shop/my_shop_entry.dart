import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/service_config_holder.dart';
import '../../core/utils/formatters.dart';
import '../business_map/domain/business.dart';
import '../business_map/domain/business_type_profile.dart';
import '../business_map/screens/business_product_form_screen.dart';
import '../gold_market/domain/gold_market.dart' show isGoldMarket;
import '../gold_market/open_gold_market.dart' show openGoldListingForm;
import '../supermarket/data/supermarket_repository.dart' show FirebaseSupermarketApi, SupermarketAccessCache;
import '../supermarket/domain/sm_taxonomy.dart' show kSmMarketDirections;
import '../supermarket/partner/sm_partner_registration.dart' show SmPartnerRegInfo;
import '../supermarket/partner/sm_partner_screen.dart' show SmPartnerQuickAddScreen;
import '../supermarket/partner/sm_partner_service.dart' show SmPartnerRegCache, SmPartnerService;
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

/// «+» босилгандан шакл очилгунча (2-тўлқин, эга 2026-12-15): иккинчи босиш эътиборсиз (иккита шакл очилмасин).
bool _newProductOpening = false;

/// Босилиши билан белги (2-тўлқин; аудит 12.2 «босишда белги йўқ»): шакл очилгунча экран устида кичик лоадер ва
/// тегинишни ушловчи парда. Overlay йўқ (тест) — ҳеч нарса.
OverlayEntry? _showOpeningIndicator(BuildContext context) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;
  final entry = OverlayEntry(
    builder: (_) => const Stack(children: [
      ModalBarrier(dismissible: false, color: Color(0x14000000)),
      Center(
        child: SizedBox(
          key: ValueKey('new_product_opening'),
          width: 36,
          height: 36,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
      ),
    ]),
  );
  overlay.insert(entry);
  return entry;
}

/// Янги маҳсулот формаси (эганинг ўз дўкони). Телефон йўқ бўлса — содда хабар.
/// «Бозорлар» (эга 2026-11-15): [market] берилса (бозор ичидаги қизил «+») — бозор ва [category] олдиндан
/// танланган; бўлмаса (Аралаш «+») форма «Қаерда сотасиз?» чиплари билан, Аралаш танланган ҳолда очилади.
/// Эга 2026-12-13 (2b): Деҳқон, Гўшт, Маиший техника «+»ида шу йўналишдаги фаол Супермаркет ҳамкори Супермаркет
/// шаклини олади ([kSmMarketDirections], [SmPartnerQuickAddScreen]); Аралаш «+» — ўз шаклида (эга: «қолсин»).
/// 2-тўлқин (эга 2026-12-15; аудит 12.2: 0,6–1,45 с, ҳаммаси кетма-кет): дўкон номи ва ҳамкор ҳолати ПАРАЛЛЕЛ;
/// «фаол» белгиси бўлса `partnerGetSmRegistration` ҳам шу заҳоти (30 с кеш, [SmPartnerRegCache]) бошланиб, тез йўлга
/// узатилади (иккинчи марта чақирилмайди); босилиши билан белги; қайта босишдан ҳимоя.
/// `ownPhone`, `loadName`, `push`, `smPartnerState`, `smRegistration` — тест учун.
Future<void> openNewProduct(
  BuildContext context, {
  String? market,
  String? category,
  Future<String> Function()? ownPhone,
  Future<String> Function(String phone)? loadName,
  MyShopPush? push,
  Future<String> Function()? smPartnerState,
  Future<SmPartnerRegInfo> Function(String phone)? smRegistration,
}) async {
  if (_newProductOpening) return;
  // «Тилла бозори» (эга 2026-12-18): ўз босқичли формаси (бир хил телефон текшируви, дўкон номи формада).
  if (isGoldMarket(market ?? '')) {
    _newProductOpening = true;
    try {
      await openGoldListingForm(
        context,
        category: category,
        ownPhone: ownPhone,
        push: push == null ? null : (s) async {
          await push(s);
          return null;
        },
      );
    } finally {
      _newProductOpening = false;
    }
    return;
  }
  _newProductOpening = true;
  var indicator = _showOpeningIndicator(context);
  void release() {
    indicator?.remove();
    indicator = null;
    _newProductOpening = false;
  }

  final Widget screen;
  try {
    final phone = await (ownPhone ?? _ownPhone)();
    if (!context.mounted) return;
    if (phoneDigits(phone).length < 9) {
      release();
      _needPhone(context);
      return;
    }
    final m = (market ?? '').trim();
    final smDirection = kSmMarketDirections.containsKey(m);
    // Ном ҳамроҳ маълумот: ўқилмаса форма «Менинг дўконим» номи билан очилади.
    final nameF = () async {
      try {
        return await (loadName ?? loadMainShopName)(phone);
      } catch (e) {
        debugPrint('[OpenNewProduct] shop name unavailable: $e');
        return '';
      }
    }();
    Future<SmPartnerRegInfo>? regF;
    final stateF = !smDirection
        ? Future.value('none')
        : (smPartnerState ?? _smPartnerStateHint)().then((s) {
            // «Фаол» белгиси — сервер ҳолати шу заҳоти (ном билан параллел); қарор барибир сервердан.
            if (s == 'active') {
              regF = (smRegistration ?? _smRegistrationCached)(phone)..ignore();
            }
            return s;
          });
    final r = await Future.wait<String>([nameF, stateF]);
    if (!context.mounted) return;
    final name = r[0];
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
    screen = smDirection && r[1] == 'active'
        ? SmPartnerQuickAddScreen(
            market: m,
            marketForm: form,
            // 2c (эга 2026-12-13): Супермаркетга сақлангач «Бозорга ҳам эълон бериш» — шу бозор шакли тўлдирилган ҳолда.
            marketCopyForm: (copy) => BusinessProductFormScreen(
              business: business,
              initialMarket: market,
              initialCategory: category,
              copyFrom: copy,
            ),
            registration: regF,
          )
        : form();
  } finally {
    // Шакл экранга чиқишидан олдин белги олинади (белги янги саҳифа устида қолмасин); ҳимоя — шакл очилгунча.
    release();
  }
  if (!context.mounted) return;
  await (push ?? (s) => _push(context, s))(screen);
}

/// «+» учун ҳамкор ҳолати — 30 с кеш билан ([SmPartnerRegCache], шу телефон бўйича).
Future<SmPartnerRegInfo> _smRegistrationCached(String phone) => SmPartnerRegCache.get(SmPartnerService(), userKey: phone);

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
