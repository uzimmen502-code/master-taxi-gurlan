import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/service_config_holder.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/opening_indicator.dart';
import '../business_map/domain/business.dart';
import '../business_map/domain/business_type_profile.dart';
import '../business_map/screens/business_product_form_screen.dart';
import '../gold_market/domain/gold_market.dart' show isGoldMarket;
import '../gold_market/open_gold_market.dart' show openGoldListingForm;
import '../supermarket/data/supermarket_repository.dart' show FirebaseSupermarketApi, SupermarketAccessCache;
import '../supermarket/domain/sm_access.dart' show kSmPartnerSetupHint;
import '../supermarket/domain/sm_taxonomy.dart' show kSmMarketDirections;
import '../supermarket/partner/sm_partner_registration.dart' show SmPartnerRegInfo;
import '../supermarket/partner/sm_partner_screen.dart' show SmPartnerQuickAddScreen;
import '../supermarket/partner/sm_partner_service.dart'
    show SmOfferPrefill, SmPartnerRegCache, SmPartnerRegDisk, SmPartnerService;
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
    // Эга 2026-12-25: админ рухсат берган, қисқа созлашни тугатмаган ҳамкор — [kSmPartnerSetupHint] («фаол» эмас).
    if (stale != null) return stale.partnerHint;
    return (await SupermarketAccessCache.get(FirebaseSupermarketApi())).partnerHint;
  } catch (e) {
    debugPrint('[OpenNewProduct] SM_PARTNER_STATE_HINT_FAILED: $e');
    return 'none';
  }
}

/// «+» босилгандан шакл очилгунча (2-тўлқин, эга 2026-12-15): иккинчи босиш эътиборсиз (иккита шакл очилмасин).
bool _newProductOpening = false;

/// Янги маҳсулот формаси (эганинг ўз дўкони). Телефон йўқ бўлса — содда хабар.
/// «Бозорлар» (эга 2026-11-15): [market] берилса (бозор ичидаги қизил «+») — бозор ва [category] олдиндан
/// танланган; бўлмаса (Аралаш «+») форма «Қаерда сотасиз?» чиплари билан, Аралаш танланган ҳолда очилади.
/// Эга 2026-12-13 (2b): Деҳқон, Гўшт, Маиший техника «+»ида шу йўналишдаги фаол Супермаркет ҳамкори Супермаркет
/// шаклини олади ([kSmMarketDirections], [SmPartnerQuickAddScreen]); Аралаш «+» — ўз шаклида (эга: «қолсин»).
/// 2-тўлқин (эга 2026-12-15; аудит 12.2: 0,6–1,45 с, ҳаммаси кетма-кет): дўкон номи ва ҳамкор ҳолати ПАРАЛЛЕЛ;
/// «фаол» белгиси бўлса `partnerGetSmRegistration` ҳам шу заҳоти (30 с кеш, [SmPartnerRegCache]) бошланиб, тез йўлга
/// узатилади (иккинчи марта чақирилмайди); босилиши билан белги; қайта босишдан ҳимоя.
/// Эга 2026-12-22 («маҳсулот қўшиш секин очилади»): дўкон номи КУТИЛМАЙДИ — шакл «Менинг дўконим» номи билан очилади,
/// ном эса сақлашда олинади ([BusinessProductFormScreen.shopNameLater]); дискдаги ҳолат ([SmPartnerRegDisk]) «фаол»
/// бўлса `partnerGetSmRegistration` белги билан ПАРАЛЛЕЛ бошланади (ҳамкор бўлмаганга ортиқча чақирув йўқ — аввалгидек).
/// `ownPhone`, `loadName`, `push`, `smPartnerState`, `smRegistration`, `smCachedRegistration` — тест учун.
/// [title] (эга 2026-12-23, «AVA ёрдамчиси»): маҳсулот номи олдиндан ёзилади — бозор шаклида
/// [BusinessProductFormScreen.initialOffer], Супермаркет ҳамкори шаклида [SmOfferPrefill.name]. Тилла шаклида ном майдони
/// йўқ (эътиборсиз). Шакл ҲЕЧ НАРСА нашр қилмайди — «Жойлаштириш»ни фойдаланувчи ўзи босади.
Future<void> openNewProduct(
  BuildContext context, {
  String? market,
  String? category,
  String? title,
  Future<String> Function()? ownPhone,
  Future<String> Function(String phone)? loadName,
  MyShopPush? push,
  Future<String> Function()? smPartnerState,
  Future<SmPartnerRegInfo> Function(String phone)? smRegistration,
  Future<SmPartnerRegInfo?> Function(String phone)? smCachedRegistration,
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
  var indicator = showOpeningIndicator(context);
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
    // Ном ҳамроҳ маълумот ва КУТИЛМАЙДИ (эга 2026-12-22): сақлашда олинади; ўқилмаса — «Менинг дўконим».
    final nameF = () async {
      try {
        return await (loadName ?? loadMainShopName)(phone);
      } catch (e) {
        debugPrint('[OpenNewProduct] shop name unavailable: $e');
        return '';
      }
    }();
    Future<SmPartnerRegInfo>? regF;
    void startReg() => regF ??= (smRegistration ?? _smRegistrationCached)(phone)..ignore();
    final cachedF = smDirection ? (smCachedRegistration ?? SmPartnerRegDisk.read)(phone) : Future<SmPartnerRegInfo?>.value();
    final stateF = !smDirection
        ? Future.value('none')
        : (smPartnerState ?? _smPartnerStateHint)().then((s) {
            // «Фаол» белгиси — сервер ҳолати шу заҳоти; қарор барибир сервердан.
            if (s == 'active' || s == kSmPartnerSetupHint) startReg();
            return s;
          });
    // Дискдаги ҳолат «фаол» — сервер ҳолати белгини кутмай (эга 2026-12-22).
    final cached = await cachedF.catchError((Object _) => null);
    if (cached != null && cached.isActive) startReg();
    final state = await stateF;
    if (!context.mounted) return;
    final business = Business.ownShop(
      ownerId: phone,
      name: context.tr('my_shop_title'),
      districtId: ServiceConfigHolder.districtId.trim(),
    );
    // [title] — Супермаркет шаклида ёзилган ном (ўша ердан «Бозор шаклида қўшиш»); бирлик — дўкон бошланғичи.
    Widget form([String title = '']) => BusinessProductFormScreen(
          business: business,
          shopNameLater: nameF,
          initialMarket: market,
          initialCategory: category,
          initialOffer: title.isEmpty
              ? null
              : (title: title, kind: 'product', priceUnitWire: BusinessTypeProfile.forBusiness(business).defaultPriceUnit.wire),
        );
    final preTitle = (title ?? '').trim();
    // Эга 2026-12-25: админ рухсат берган ҳамкор созлашни тугатмаган бўлса ҳам тез йўл очилади — у сервер ҳолатига
    // қараб шакл ўрнида ҚИСҚА созлаш экранини кўрсатади (шу бозор йўналиши берилмаган бўлса — бозор шакли).
    screen = smDirection && (state == 'active' || state == kSmPartnerSetupHint)
        ? SmPartnerQuickAddScreen(
            market: m,
            prefill: preTitle.isEmpty ? null : SmOfferPrefill(name: preTitle),
            marketForm: form,
            // 2c (эга 2026-12-13): Супермаркетга сақлангач «Бозорга ҳам эълон бериш» — шу бозор шакли тўлдирилган ҳолда.
            marketCopyForm: (copy) => BusinessProductFormScreen(
              business: business,
              shopNameLater: nameF,
              initialMarket: market,
              initialCategory: category,
              copyFrom: copy,
            ),
            registration: regF,
            // Шу ерда ўқилган диск ҳолати — қайта ўқилмайди.
            loadCachedRegistration: () async => cached,
          )
        : form(preTitle);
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
