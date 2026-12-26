import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../floating/ava_bubble_controller.dart' show AvaBubbleModules;
import '../tips/ava_usage.dart';

/// Бўлим ичидаги робот йўриқномаси (эга 2026-12-20, батч 153 G1): «Асосий экрандаги барча бўлимлар ва йўналишлар
/// бўйича ички таништирув сценарийси бўлиши керак. Робот барча маълумотни бирданига айтмасдан, фойдаланувчининг
/// ҳаракатига қараб маслаҳат бериши керак.»
///
/// Ягона маълумотга асосланган механизм — янги бўлим фақат [kAvaGuideSections] га матн/триггер билан қўшилади:
/// * таништирув — бўлимга БИРИНЧИ киришда бир марта таклиф ([Танишамиз] [Кейинроқ]); «Кейинроқ» — кейинги киришда
///   яна, кўпи билан [kAvaGuideIntroMaxOffers] марта; робот варағидаги «Бу экран ҳақида» — истаган пайт қайта;
/// * ҳаракат-маслаҳати — ҳар trigger бир марта, кунига кўпи билан [kAvaGuideTipsPerDay] та, бир вақтда битта балон;
///   тур, таништирув, салом балони, диалог/варақ очиқ бўлса — кутади ([AvaGuideHub.ttl] ичида), [×] — ёпиш.
/// Балонни робот қатлами кўрсатади (`ava_bubble_overlay.dart`, мавжуд [AvaBubbleBalloon]); робот кўринмаса — пастки
/// бурчакда, робот услубида. Маълумот фақат қурилмада ([AvaGuideStore], SharedPreferences) — Firestore ЙЎҚ.

/// Ёритиладиган элемент калитлари ([AvaGuideSpot.id]).
abstract final class AvaGuideSpots {
  static const smDepartments = 'sm.departments';
  static const smOffers = 'sm.offers';
  static const smWeekly = 'sm.weekly';
  static const smNotify = 'sm.notify';
  static const smCartSave = 'sm.cart_save';
  static const smPayment = 'sm.payment';
  static const smCode = 'sm.code';

  // G2 (эга 2026-12-20): қолган бўлимлар.
  static const mkGeo = 'mk.geo';
  static const mkAdd = 'mk.add';
  static const gdCategories = 'gd.categories';
  static const gdFavorites = 'gd.favorites';
  static const gdAdd = 'gd.add';
  static const rlFilters = 'rl.filters';
  static const rlGeo = 'rl.geo';
  static const rlAlerts = 'rl.alerts';
  static const wsGeo = 'ws.geo';
  static const wsTabs = 'ws.tabs';
  static const wsAdd = 'ws.add';
  static const fcKinds = 'fc.kinds';
  static const fcAdd = 'fc.add';
  static const mxGeo = 'mx.geo';
  static const mxShop = 'mx.shop';
  static const jbSearch = 'jb.search';
  static const jbGeo = 'jb.geo';
  static const jbAdd = 'jb.add';
  static const vcGeo = 'vc.geo';
  static const vcCard = 'vc.card';
  static const vcAdd = 'vc.add';
  static const ttSubjects = 'tt.subjects';
  static const ttFilters = 'tt.filters';
  static const ttJoin = 'tt.join';
  static const rsChips = 'rs.chips';
  static const rsAdd = 'rs.add';
  static const icRoute = 'ic.route';
  static const icDays = 'ic.days';
  static const icSearch = 'ic.search';
  static const ltHero = 'lt.hero';
  static const ltSaved = 'lt.saved';
  static const ltSearch = 'lt.search';
  static const mrPanel = 'mr.panel';
  static const mrHeader = 'mr.header';
  static const ylIntro = 'yl.intro';
  static const ylSearch = 'yl.search';
  static const ylAdd = 'yl.add';
  static const yiActions = 'yi.actions';
  static const yiSearch = 'yi.search';
  static const yiTabs = 'yi.tabs';
  static const yiEmpty = 'yi.empty';
  static const inCar = 'in.car';
  static const inExpiry = 'in.expiry';
  static const inRequest = 'in.request';
  static const wlTopUp = 'wl.topup';
  static const wlRequests = 'wl.requests';
  static const wlWithdraw = 'wl.withdraw';
  static const adcTile = 'adc.tile';
  static const adcContinue = 'adc.continue';
  static const allFirst = 'all.first';
  static const evTrip = 'ev.trip';
  static const bmSearch = 'bm.search';
  static const bmChips = 'bm.chips';
  static const bmAdd = 'bm.add';
  static const relTabs = 'rel.tabs';
  static const relAdd = 'rel.add';
  static const relEvent = 'rel.event';
  static const tvTabs = 'tv.tabs';
  static const tvPublish = 'tv.publish';
}

/// Ёрдамчи тугма амаллари — экран ўзи беради ([AvaGuideHub.enter] / [AvaGuideHub.tip] `actions`); [show] — ички:
/// ёритилган элементга айлантириш.
abstract final class AvaGuideActions {
  static const weekly = 'weekly';
  static const compare = 'compare';
  static const notify = 'notify';
  static const saveWeekly = 'save_weekly';
  static const show = 'show';

  // G2: экран мавжуд оқимини беради (эълон қўшиш, хабарнома, сотувчи, танланганлар, кейинги бўлим…).
  static const add = 'add';
  static const alerts = 'alerts';
  static const contact = 'contact';
  static const favorites = 'favorites';
  static const next = 'next_category';
  static const myAds = 'my_ads';
  static const register = 'register';
  static const republic = 'republic';
  static const nextDay = 'next_day';
  static const remind = 'remind';
  static const birthday = 'birthday';
  static const addRelative = 'add_relative';
  static const publish = 'publish';
}

abstract final class AvaGuideSections {
  static const supermarket = 'supermarket';

  // G2 · бозорлар (R3 1-тўплам, эга «тасдиқлайман» 2026-12-20).
  static const markets = 'markets';
  static const gold = 'gold';
  static const realty = 'realty';
  static const wholesale = 'wholesale';
  static const china = 'china';
  static const factories = 'factories';
  static const mixed = 'mixed';

  // G2 · эълон ва хизматлар (R3 2-тўплам).
  static const services = 'services';
  static const ads = 'ads';
  static const vacancies = 'vacancies';
  static const tutors = 'tutors';
  static const restaurants = 'restaurants';

  // G2 · транспорт ва логистика (R3 3-тўплам).
  static const intercity = 'intercity';
  static const localTaxi = 'local_taxi';
  static const marshrut = 'marshrut';
  static const yukLocal = 'yuk_local';
  static const yukIntercity = 'yuk_intercity';
  static const insurance = 'insurance';

  // G2 · бош экраннинг қолган бўлимлари (R3 4-тўплам).
  static const wallet = 'wallet';
  static const adCenter = 'ad_center';
  static const homeSearch = 'home_search'; // фақат ҳаракат-маслаҳатлари
  static const allServices = 'all_services';
  static const ev = 'ev';
  static const businessMap = 'business_map';
  static const relatives = 'relatives';
  static const birthday = 'birthday'; // фақат ҳаракат-маслаҳати
  static const avagram = 'avagram';
}

/// 6 тоифали бозор (умумий `market_screen.dart`) модуллари.
const kAvaGuideMarketModules = <String>[
  'electronics_market',
  'appliances_market',
  'farm_market',
  'meat_market',
  'livestock_market',
  'auto_market',
];

/// Ҳаракат-маслаҳати триггерлари.
abstract final class AvaGuideTriggers {
  /// Маҳсулот/таклиф кўриляпти (таклиф саҳифаси, гуруҳда ≥ 2 таклиф).
  static const smOfferView = 'sm_offer_view';

  /// Маҳсулот сотувда йўқ (таклиф саҳифасида «Келганда хабар беринг» кўринди).
  static const smOutOfStock = 'sm_out_of_stock';

  /// Сават тўлдирилди (≥ [kAvaGuideCartFilledMin] Супермаркет маҳсулоти — «Ҳафталик саватчамга қўшиш» шуларни олади).
  static const smCartFilled = 'sm_cart_filled';

  /// Ҳафталик эслатма ёқилди.
  static const smRemindOn = 'sm_remind_on';

  /// Буюртма расмийлаштирилмоқда (расмийлаштириш экрани).
  static const smCheckout = 'sm_checkout';

  /// Кодли буюртма етказилмоқда (топшириш коди кўринди).
  static const smCodeDelivery = 'sm_code_delivery';

  // G2 · бозорлар. Ҳар бири — экрандаги мавжуд ҳолат/амал (янги ўқиш йўқ).
  static const mkItem = 'mk_item'; // эълон очилди
  static const mkEmpty = 'mk_empty'; // рўйхат бўш
  static const mkAdd = 'mk_add'; // «+» босилди
  static const gdItem = 'gd_item'; // буюм очилди (сотувда)
  static const gdHeart = 'gd_heart'; // биринчи ❤
  static const gdEmpty = 'gd_empty'; // бўлим бўш
  static const gdSold = 'gd_sold'; // сотувдан чиққан
  static const rlEmpty = 'rl_empty';
  static const rlDetail = 'rl_detail';
  static const rlTab = 'rl_tab';
  static const rlMap = 'rl_map';
  static const rlAdd = 'rl_add';
  static const wsProduct = 'ws_product';
  static const wsOrder = 'ws_order'; // «Буюртма бериш» фаол (сервер рухсати)
  static const wsSellers = 'ws_sellers';
  static const wsSent = 'ws_sent';
  static const cnProduct = 'cn_product';
  static const cnJoin = 'cn_join'; // «+» → рўйхатдан ўтиш шакли (сотувчи эмас)
  static const fcPage = 'fc_page';
  static const fcEmpty = 'fc_empty';
  static const fcFilterEmpty = 'fc_filter_empty';
  static const fcVerified = 'fc_verified';
  static const mxPinned = 'mx_pinned'; // бош экран тасмасидан эълон босиб келди
  static const mxNone = 'mx_none'; // қидирув натижасиз
  static const mxShop = 'mx_shop'; // «Менинг дўконим» очилди

  // G2 · эълон ва хизматлар.
  static const svNone = 'sv_none'; // қидирув натижасиз
  static const svEmpty = 'sv_empty'; // рўйхат бўш (қидирувсиз)
  static const svReview = 'sv_review'; // хизмат текширувга кетди
  static const svVideo = 'sv_video'; // видеоли карточка рўйхатда
  static const adHighlight = 'ad_highlight'; // тасмадан босилган эълон тепада
  static const adPosted = 'ad_posted';
  static const adFew = 'ad_few'; // < 5 эълон
  static const vcDetail = 'vc_detail';
  static const vcEmpty = 'vc_empty';
  static const vcForm = 'vc_form';
  static const ttEmpty = 'tt_empty';
  static const ttSort = 'tt_sort'; // биринчи марта рўйхат очилди
  static const ttForm = 'tt_form';
  static const rsPage = 'rs_page';
  static const rsMin = 'rs_min';
  static const rsBook = 'rs_book';
  static const rsBooked = 'rs_booked';

  // G2 · транспорт.
  static const icRides = 'ic_rides'; // рейслар топилди
  static const icNoRides = 'ic_no_rides';
  static const icLastRoute = 'ic_last_route'; // олдинги йўналиш чипи чиқди
  static const ltMapPicked = 'lt_map_picked'; // манзил харитадан танланди
  static const ltSaved = 'lt_saved'; // сақланган манзиллар бор
  static const ltGps = 'lt_gps'; // жойлашув аниқланмади
  static const mrNoDrivers = 'mr_no_drivers';
  static const mrScheduled = 'mr_scheduled'; // эслатма ўрнатилди
  static const ylGps = 'yl_gps';
  static const ylDemo = 'yl_demo';
  static const ylExpiring = 'yl_expiring'; // ўз эълони — «Узайтириш» кўринди
  static const yiEmpty = 'yi_empty';
  static const yiCall = 'yi_call';
  static const yiMine = 'yi_mine';
  static const inNoCar = 'in_no_car';
  static const inNoExpiry = 'in_no_expiry';

  // G2 · қолган бўлимлар.
  static const wlBirth = 'wl_birth'; // туғилган кун йўқ — изоҳ чиқди
  static const wlTelegram = 'wl_telegram'; // Telegram боғланган
  static const adcSelected = 'adc_selected';
  static const hsFocus = 'hs_focus'; // бош экран қидирувига биринчи марта босди
  static const hsNone = 'hs_none';
  static const evGuest = 'ev_guest';
  static const evCard = 'ev_card';
  static const evNoGps = 'ev_no_gps';
  static const evAdd = 'ev_add';
  static const bmEmpty = 'bm_empty';
  static const bmGps = 'bm_gps';
  static const relEmpty = 'rel_empty';
  static const relDatesEmpty = 'rel_dates_empty';
  static const relTree = 'rel_tree';
  static const bdCard = 'bd_card';
  static const tvLike = 'tv_like'; // биринчи ёқтириш
  static const tvEmpty = 'tv_empty';
}

const kAvaGuideIntroMaxOffers = 3;
const kAvaGuideTipsPerDay = 2;
const kAvaGuideCartFilledMin = 3;

/// Кўриниш вақти: таклиф — 15 с, маслаҳат — 12 с (ўқиб, танлашга улгуриш учун); қадам — тугма босилгунча.
Duration? avaGuideShowFor(AvaGuideKind kind) => switch (kind) {
      AvaGuideKind.offer => const Duration(seconds: 15),
      AvaGuideKind.tip => const Duration(seconds: 12),
      AvaGuideKind.step => null,
    };

@immutable
class AvaGuideStep {
  const AvaGuideStep({required this.textKey, this.spot, this.actionKey, this.action});

  final String textKey;
  final String? spot;
  final String? actionKey;
  final String? action;
}

@immutable
class AvaGuideTip {
  const AvaGuideTip({required this.textKey, this.spot, this.actionKey, this.action});

  final String textKey;
  final String? spot;
  final String? actionKey;
  final String? action;
}

@immutable
class AvaGuideSection {
  const AvaGuideSection({
    required this.id,
    required this.moduleId,
    required this.bubbleModule,
    required this.titleKey,
    required this.bodyKey,
    required this.steps,
    required this.tips,
    this.anyOf = const [],
  });

  final String id;

  /// Модул ID (админ «Ҳудудлар ва хизматлар»): ёпиқ бўлса — таништирув ҳам, маслаҳат ҳам йўқ. Бўш — модулсиз экран
  /// (ҳамён, реклама маркази, бош экран қидируви).
  final String moduleId;

  /// Бир экран бир нечта модулга хизмат қилса (6 тоифали бозор): экран ўз модулини [AvaGuideHub.enter] /
  /// [AvaGuideHub.tip] `moduleId` да беради; берилмаса — шулардан бири очиқ бўлса етарли.
  final List<String> anyOf;

  /// Пуфакча экран тури ([AvaBubbleModules]) — «Бу экран ҳақида» шу турдаги экранда; бўш — таништируви йўқ
  /// (фақат ҳаракат-маслаҳатлари).
  final String bubbleModule;
  final String titleKey;
  final String bodyKey;
  final List<AvaGuideStep> steps;
  final Map<String, AvaGuideTip> tips;
}

/// Эга матни (2026-12-20) — `assets/lang/*.json`, калитлар `guide_sm_*`.
/// Эга 2026-12-20: «Ёзиб қидириш эффектсиз бўлади, кўриб қидирса яхши самара беради» — таништирув қадамлари
/// маҳсулотни КЎРСАТАДИ (расмли бўлимлар, таклиф карточкалари, таққослаш экрани), қидирув майдонини ҳеч қачон ёритмайди.
const kAvaGuideSections = <String, AvaGuideSection>{
  AvaGuideSections.supermarket: AvaGuideSection(
    id: AvaGuideSections.supermarket,
    moduleId: 'supermarket',
    bubbleModule: AvaBubbleModules.supermarket,
    titleKey: 'guide_sm_title',
    bodyKey: 'guide_sm_body',
    steps: [
      AvaGuideStep(textKey: 'guide_sm_step1', spot: AvaGuideSpots.smDepartments),
      // ② тугмаси — мавжуд таққослаш экрани (≥ 2 таклифли гуруҳ бўлса); қайтганда ③ давом этади.
      AvaGuideStep(
        textKey: 'guide_sm_step2',
        spot: AvaGuideSpots.smOffers,
        actionKey: 'guide_sm_tip_compare_btn',
        action: AvaGuideActions.compare,
      ),
      AvaGuideStep(
        textKey: 'guide_sm_step3',
        spot: AvaGuideSpots.smWeekly,
        actionKey: 'guide_sm_step3_btn',
        action: AvaGuideActions.weekly,
      ),
    ],
    tips: {
      AvaGuideTriggers.smOfferView: AvaGuideTip(
          textKey: 'guide_sm_tip_compare', actionKey: 'guide_sm_tip_compare_btn', action: AvaGuideActions.compare),
      AvaGuideTriggers.smOutOfStock: AvaGuideTip(
          textKey: 'guide_sm_tip_notify',
          spot: AvaGuideSpots.smNotify,
          actionKey: 'sm_wait_btn',
          action: AvaGuideActions.notify),
      AvaGuideTriggers.smCartFilled: AvaGuideTip(
          textKey: 'guide_sm_tip_cart',
          spot: AvaGuideSpots.smCartSave,
          actionKey: 'sm_cart_save_weekly',
          action: AvaGuideActions.saveWeekly),
      AvaGuideTriggers.smRemindOn: AvaGuideTip(textKey: 'guide_sm_tip_remind'),
      AvaGuideTriggers.smCheckout: AvaGuideTip(
          textKey: 'guide_sm_tip_checkout',
          spot: AvaGuideSpots.smPayment,
          actionKey: 'guide_btn_show',
          action: AvaGuideActions.show),
      AvaGuideTriggers.smCodeDelivery: AvaGuideTip(textKey: 'guide_sm_tip_code', spot: AvaGuideSpots.smCode),
    },
  ),

  // ─── G2 · Бозорлар (R3 1-тўплам; эга «тасдиқлайман» 2026-12-20) ─────────────────────────────────────────────
  // Эга: «ёзиб қидириш эффектсиз, кўриб қидириш самарали» — расмли эълон/маҳсулот бўлимларида қидирув қадами
  // таништирувга киритилмади (матн тасдиқланган қадамлардан олинади, янги матн ўйлаб топилмади).
  AvaGuideSections.markets: AvaGuideSection(
    id: AvaGuideSections.markets,
    moduleId: '',
    anyOf: kAvaGuideMarketModules,
    bubbleModule: AvaBubbleModules.markets,
    titleKey: 'guide_mk_title',
    bodyKey: 'guide_mk_body',
    steps: [
      AvaGuideStep(textKey: 'guide_mk_step_geo', spot: AvaGuideSpots.mkGeo),
      AvaGuideStep(
          textKey: 'guide_mk_step_add', spot: AvaGuideSpots.mkAdd, actionKey: 'market_add', action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.mkItem: AvaGuideTip(textKey: 'guide_mk_tip_item'),
      AvaGuideTriggers.mkEmpty:
          AvaGuideTip(textKey: 'guide_mk_tip_empty', actionKey: 'market_add', action: AvaGuideActions.add),
      AvaGuideTriggers.mkAdd: AvaGuideTip(textKey: 'guide_mk_tip_add'),
    },
  ),
  AvaGuideSections.gold: AvaGuideSection(
    id: AvaGuideSections.gold,
    moduleId: 'gold_market',
    bubbleModule: AvaBubbleModules.gold,
    titleKey: 'guide_gd_title',
    bodyKey: 'guide_gd_body',
    steps: [
      AvaGuideStep(textKey: 'guide_gd_step1', spot: AvaGuideSpots.gdCategories),
      AvaGuideStep(textKey: 'guide_gd_step2', spot: AvaGuideSpots.gdFavorites),
      AvaGuideStep(
          textKey: 'guide_gd_step3', spot: AvaGuideSpots.gdAdd, actionKey: 'gold_add', action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.gdItem:
          AvaGuideTip(textKey: 'guide_gd_tip_item', actionKey: 'gold_contact_seller', action: AvaGuideActions.contact),
      AvaGuideTriggers.gdHeart:
          AvaGuideTip(textKey: 'guide_gd_tip_heart', actionKey: 'fav_title', action: AvaGuideActions.favorites),
      AvaGuideTriggers.gdEmpty:
          AvaGuideTip(textKey: 'guide_gd_tip_empty', actionKey: 'gold_next_category', action: AvaGuideActions.next),
      AvaGuideTriggers.gdSold: AvaGuideTip(textKey: 'guide_gd_tip_sold'),
    },
  ),
  AvaGuideSections.realty: AvaGuideSection(
    id: AvaGuideSections.realty,
    moduleId: 'realty',
    bubbleModule: AvaBubbleModules.realty,
    titleKey: 'guide_rl_title',
    bodyKey: 'guide_rl_body',
    steps: [
      AvaGuideStep(textKey: 'guide_rl_step1', spot: AvaGuideSpots.rlFilters),
      AvaGuideStep(textKey: 'guide_rl_step2', spot: AvaGuideSpots.rlGeo),
      AvaGuideStep(
          textKey: 'guide_rl_step3',
          spot: AvaGuideSpots.rlAlerts,
          actionKey: 'guide_rl_alerts_btn',
          action: AvaGuideActions.alerts),
    ],
    tips: {
      AvaGuideTriggers.rlEmpty:
          AvaGuideTip(textKey: 'guide_rl_tip_empty', actionKey: 'guide_rl_alerts_btn', action: AvaGuideActions.alerts),
      AvaGuideTriggers.rlDetail: AvaGuideTip(textKey: 'guide_rl_tip_detail'),
      AvaGuideTriggers.rlTab: AvaGuideTip(textKey: 'guide_rl_tip_tab'),
      AvaGuideTriggers.rlMap: AvaGuideTip(textKey: 'guide_rl_tip_map'),
      AvaGuideTriggers.rlAdd: AvaGuideTip(textKey: 'guide_rl_tip_add'),
    },
  ),
  AvaGuideSections.wholesale: AvaGuideSection(
    id: AvaGuideSections.wholesale,
    moduleId: 'wholesale_market',
    bubbleModule: AvaBubbleModules.wholesale,
    titleKey: 'guide_ws_title',
    bodyKey: 'guide_ws_body',
    steps: [
      AvaGuideStep(textKey: 'guide_ws_step_tabs', spot: AvaGuideSpots.wsTabs),
      AvaGuideStep(textKey: 'guide_ws_step_add', spot: AvaGuideSpots.wsAdd),
    ],
    tips: {
      AvaGuideTriggers.wsProduct: AvaGuideTip(textKey: 'guide_ws_tip_product'),
      AvaGuideTriggers.wsOrder: AvaGuideTip(textKey: 'guide_ws_tip_order'),
      AvaGuideTriggers.wsSellers: AvaGuideTip(textKey: 'guide_ws_tip_sellers'),
      AvaGuideTriggers.wsSent: AvaGuideTip(textKey: 'guide_ws_tip_sent'),
    },
  ),
  AvaGuideSections.china: AvaGuideSection(
    id: AvaGuideSections.china,
    moduleId: 'china_market',
    bubbleModule: AvaBubbleModules.china,
    titleKey: 'guide_cn_title',
    bodyKey: 'guide_cn_body',
    steps: [
      AvaGuideStep(textKey: 'guide_cn_step_geo', spot: AvaGuideSpots.wsGeo),
      AvaGuideStep(textKey: 'guide_cn_step_add', spot: AvaGuideSpots.wsAdd),
    ],
    tips: {
      AvaGuideTriggers.cnProduct: AvaGuideTip(textKey: 'guide_cn_tip_product'),
      AvaGuideTriggers.cnJoin: AvaGuideTip(textKey: 'guide_cn_tip_join'),
    },
  ),
  AvaGuideSections.factories: AvaGuideSection(
    id: AvaGuideSections.factories,
    moduleId: 'business_map',
    bubbleModule: AvaBubbleModules.factories,
    titleKey: 'guide_fc_title',
    bodyKey: 'guide_fc_body',
    steps: [
      AvaGuideStep(textKey: 'guide_fc_step_kinds', spot: AvaGuideSpots.fcKinds),
      AvaGuideStep(
          textKey: 'guide_fc_step_add',
          spot: AvaGuideSpots.fcAdd,
          actionKey: 'factory_add_mine',
          action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.fcPage: AvaGuideTip(textKey: 'guide_fc_tip_page'),
      AvaGuideTriggers.fcEmpty:
          AvaGuideTip(textKey: 'guide_fc_tip_empty', actionKey: 'factory_add_mine', action: AvaGuideActions.add),
      AvaGuideTriggers.fcFilterEmpty: AvaGuideTip(textKey: 'guide_fc_tip_filter_empty'),
      AvaGuideTriggers.fcVerified: AvaGuideTip(textKey: 'guide_fc_tip_verified'),
    },
  ),
  AvaGuideSections.mixed: AvaGuideSection(
    id: AvaGuideSections.mixed,
    moduleId: 'cheap_products_home',
    bubbleModule: AvaBubbleModules.mixed,
    titleKey: 'guide_mx_title',
    bodyKey: 'guide_mx_body',
    steps: [
      AvaGuideStep(textKey: 'guide_mx_step_geo', spot: AvaGuideSpots.mxGeo),
      AvaGuideStep(textKey: 'guide_mx_step_shop', spot: AvaGuideSpots.mxShop),
    ],
    tips: {
      AvaGuideTriggers.mxPinned: AvaGuideTip(textKey: 'guide_mx_tip_pinned'),
      AvaGuideTriggers.mxNone: AvaGuideTip(textKey: 'guide_mx_tip_none'),
      AvaGuideTriggers.mxShop: AvaGuideTip(textKey: 'guide_mx_tip_shop'),
    },
  ),

  // ─── G2 · Эълон ва хизматлар (R3 2-тўплам) ──────────────────────────────────────────────────────────────────
  // Хизматлар/эълонлар — матнли рўйхат: қидирув фойдали, қадам қолди (эга: «ортиқча қўллама»).
  AvaGuideSections.services: AvaGuideSection(
    id: AvaGuideSections.services,
    moduleId: 'jobs',
    bubbleModule: AvaBubbleModules.services,
    titleKey: 'guide_sv_title',
    bodyKey: 'guide_sv_body',
    steps: [
      AvaGuideStep(textKey: 'guide_sv_step1', spot: AvaGuideSpots.jbSearch),
      AvaGuideStep(textKey: 'guide_sv_step2', spot: AvaGuideSpots.jbGeo),
      AvaGuideStep(
          textKey: 'guide_sv_step3', spot: AvaGuideSpots.jbAdd, actionKey: 'jobs_add_service', action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.svNone: AvaGuideTip(textKey: 'guide_sv_tip_none'),
      AvaGuideTriggers.svEmpty:
          AvaGuideTip(textKey: 'guide_sv_tip_empty', actionKey: 'jobs_add_service', action: AvaGuideActions.add),
      AvaGuideTriggers.svReview:
          AvaGuideTip(textKey: 'guide_sv_tip_review', actionKey: 'jobs_my_ads', action: AvaGuideActions.myAds),
      AvaGuideTriggers.svVideo: AvaGuideTip(textKey: 'guide_sv_tip_video'),
    },
  ),
  AvaGuideSections.ads: AvaGuideSection(
    id: AvaGuideSections.ads,
    moduleId: 'jobs',
    bubbleModule: AvaBubbleModules.ads,
    titleKey: 'guide_ad_title',
    bodyKey: 'guide_ad_body',
    steps: [
      AvaGuideStep(textKey: 'guide_ad_step1', spot: AvaGuideSpots.jbSearch),
      AvaGuideStep(textKey: 'guide_ad_step2', spot: AvaGuideSpots.jbGeo),
      AvaGuideStep(
          textKey: 'guide_ad_step3', spot: AvaGuideSpots.jbAdd, actionKey: 'jobs_add_ad', action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.adHighlight: AvaGuideTip(textKey: 'guide_ad_tip_highlight'),
      AvaGuideTriggers.adPosted:
          AvaGuideTip(textKey: 'guide_ad_tip_posted', actionKey: 'jobs_my_ads', action: AvaGuideActions.myAds),
      AvaGuideTriggers.adFew: AvaGuideTip(textKey: 'guide_ad_tip_few'),
    },
  ),
  AvaGuideSections.vacancies: AvaGuideSection(
    id: AvaGuideSections.vacancies,
    moduleId: 'jobs',
    bubbleModule: AvaBubbleModules.vacancies,
    titleKey: 'guide_vc_title',
    bodyKey: 'guide_vc_body',
    steps: [
      AvaGuideStep(textKey: 'guide_vc_step1', spot: AvaGuideSpots.vcGeo),
      AvaGuideStep(textKey: 'guide_vc_step2', spot: AvaGuideSpots.vcCard),
      AvaGuideStep(textKey: 'guide_vc_step3', spot: AvaGuideSpots.vcAdd, actionKey: 'vac_add', action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.vcDetail: AvaGuideTip(textKey: 'guide_vc_tip_detail'),
      AvaGuideTriggers.vcEmpty: AvaGuideTip(textKey: 'guide_vc_tip_empty'),
      AvaGuideTriggers.vcForm: AvaGuideTip(textKey: 'guide_vc_tip_form'),
    },
  ),
  AvaGuideSections.tutors: AvaGuideSection(
    id: AvaGuideSections.tutors,
    moduleId: 'tutors',
    bubbleModule: AvaBubbleModules.tutors,
    titleKey: 'guide_tt_title',
    bodyKey: 'guide_tt_body',
    steps: [
      AvaGuideStep(textKey: 'guide_tt_step1', spot: AvaGuideSpots.ttSubjects),
      // ② — фан рўйхати экранидаги чиплар (у ерда «Бу экран ҳақида» дан ёритилади).
      AvaGuideStep(textKey: 'guide_tt_step2', spot: AvaGuideSpots.ttFilters),
      AvaGuideStep(
          textKey: 'guide_tt_step3',
          spot: AvaGuideSpots.ttJoin,
          actionKey: 'tour_btn_register',
          action: AvaGuideActions.register),
    ],
    tips: {
      AvaGuideTriggers.ttEmpty:
          AvaGuideTip(textKey: 'guide_tt_tip_empty', actionKey: 'tutor_area_republic', action: AvaGuideActions.republic),
      AvaGuideTriggers.ttSort: AvaGuideTip(textKey: 'guide_tt_tip_sort'),
      AvaGuideTriggers.ttForm: AvaGuideTip(textKey: 'guide_tt_tip_form'),
    },
  ),
  AvaGuideSections.restaurants: AvaGuideSection(
    id: AvaGuideSections.restaurants,
    moduleId: 'restaurants',
    bubbleModule: AvaBubbleModules.restaurants,
    titleKey: 'guide_rs_title',
    bodyKey: 'guide_rs_body',
    steps: [
      AvaGuideStep(textKey: 'guide_rs_step_chips', spot: AvaGuideSpots.rsChips),
      AvaGuideStep(textKey: 'guide_rs_step_add', spot: AvaGuideSpots.rsAdd),
    ],
    tips: {
      AvaGuideTriggers.rsPage: AvaGuideTip(textKey: 'guide_rs_tip_page'),
      AvaGuideTriggers.rsMin: AvaGuideTip(textKey: 'guide_rs_tip_min'),
      AvaGuideTriggers.rsBook: AvaGuideTip(textKey: 'guide_rs_tip_book'),
      AvaGuideTriggers.rsBooked: AvaGuideTip(textKey: 'guide_rs_tip_booked'),
    },
  ),

  // ─── G2 · Транспорт ва логистика (R3 3-тўплам) ──────────────────────────────────────────────────────────────
  AvaGuideSections.intercity: AvaGuideSection(
    id: AvaGuideSections.intercity,
    moduleId: 'intercity',
    bubbleModule: AvaBubbleModules.taxi,
    titleKey: 'guide_ic_title',
    bodyKey: 'guide_ic_body',
    steps: [
      AvaGuideStep(textKey: 'guide_ic_step1', spot: AvaGuideSpots.icRoute),
      AvaGuideStep(textKey: 'guide_ic_step2', spot: AvaGuideSpots.icDays),
      AvaGuideStep(textKey: 'guide_ic_step3', spot: AvaGuideSpots.icSearch),
    ],
    tips: {
      AvaGuideTriggers.icRides: AvaGuideTip(textKey: 'guide_ic_tip_rides'),
      AvaGuideTriggers.icNoRides: AvaGuideTip(
          textKey: 'guide_ic_tip_no_rides', actionKey: 'intercity_search_next_day', action: AvaGuideActions.nextDay),
      AvaGuideTriggers.icLastRoute: AvaGuideTip(textKey: 'guide_ic_tip_last_route'),
    },
  ),
  AvaGuideSections.localTaxi: AvaGuideSection(
    id: AvaGuideSections.localTaxi,
    moduleId: 'local_taxi',
    bubbleModule: AvaBubbleModules.localTaxi,
    titleKey: 'guide_lt_title',
    bodyKey: 'guide_lt_body',
    steps: [
      AvaGuideStep(textKey: 'guide_lt_step1', spot: AvaGuideSpots.ltHero),
      AvaGuideStep(textKey: 'guide_lt_step2', spot: AvaGuideSpots.ltSaved),
      AvaGuideStep(textKey: 'guide_lt_step3', spot: AvaGuideSpots.ltSearch),
    ],
    tips: {
      AvaGuideTriggers.ltMapPicked:
          AvaGuideTip(textKey: 'guide_lt_tip_map', actionKey: 'add', action: AvaGuideActions.add),
      AvaGuideTriggers.ltSaved: AvaGuideTip(textKey: 'guide_lt_tip_saved', spot: AvaGuideSpots.ltSaved),
      AvaGuideTriggers.ltGps: AvaGuideTip(textKey: 'guide_lt_tip_gps'),
    },
  ),
  AvaGuideSections.marshrut: AvaGuideSection(
    id: AvaGuideSections.marshrut,
    moduleId: 'marshrut',
    bubbleModule: AvaBubbleModules.marshrut,
    titleKey: 'guide_mr_title',
    bodyKey: 'guide_mr_body',
    steps: [
      AvaGuideStep(textKey: 'guide_mr_step1', spot: AvaGuideSpots.mrPanel),
      // ②③ — натижалар чиққач кўринади (сарлавҳа, «Чақириш»); биринчи киришда фақат матн.
      AvaGuideStep(textKey: 'guide_mr_step2', spot: AvaGuideSpots.mrHeader),
      AvaGuideStep(textKey: 'guide_mr_step3'),
    ],
    tips: {
      AvaGuideTriggers.mrNoDrivers: AvaGuideTip(
          textKey: 'guide_mr_tip_no_drivers', actionKey: 'marshrut_remind_later', action: AvaGuideActions.remind),
      AvaGuideTriggers.mrScheduled: AvaGuideTip(textKey: 'guide_mr_tip_scheduled'),
    },
  ),
  // Юк (туман ичида) — машина/рақам/исм бўйича қидирув ҳақиқатан фойдали: қидирув қадами қолди (эга).
  AvaGuideSections.yukLocal: AvaGuideSection(
    id: AvaGuideSections.yukLocal,
    moduleId: 'yuk_local',
    bubbleModule: AvaBubbleModules.yukLocal,
    titleKey: 'guide_yl_title',
    bodyKey: 'guide_yl_body',
    steps: [
      AvaGuideStep(textKey: 'guide_yl_step1', spot: AvaGuideSpots.ylIntro),
      AvaGuideStep(textKey: 'guide_yl_step2', spot: AvaGuideSpots.ylSearch),
      AvaGuideStep(textKey: 'guide_yl_step3', spot: AvaGuideSpots.ylAdd),
    ],
    tips: {
      AvaGuideTriggers.ylGps: AvaGuideTip(textKey: 'guide_yl_tip_gps'),
      AvaGuideTriggers.ylDemo: AvaGuideTip(textKey: 'guide_yl_tip_demo'),
      AvaGuideTriggers.ylExpiring: AvaGuideTip(textKey: 'guide_yl_tip_expiring'),
    },
  ),
  AvaGuideSections.yukIntercity: AvaGuideSection(
    id: AvaGuideSections.yukIntercity,
    moduleId: 'yuk_intercity',
    bubbleModule: AvaBubbleModules.yukIntercity,
    titleKey: 'guide_yi_title',
    bodyKey: 'guide_yi_body',
    steps: [
      AvaGuideStep(textKey: 'guide_yi_step1', spot: AvaGuideSpots.yiActions),
      AvaGuideStep(textKey: 'guide_yi_step2', spot: AvaGuideSpots.yiSearch),
      AvaGuideStep(textKey: 'guide_yi_step3', spot: AvaGuideSpots.yiTabs),
    ],
    tips: {
      // Тасдиқланган [Юк жўнатаман] [Машинам бўш] — бўш ҳолатдаги шу икки мавжуд тугма ёритилади (балонда битта
      // тугма жойи бор).
      AvaGuideTriggers.yiEmpty: AvaGuideTip(textKey: 'guide_yi_tip_empty', spot: AvaGuideSpots.yiEmpty),
      AvaGuideTriggers.yiCall: AvaGuideTip(textKey: 'guide_yi_tip_call'),
      AvaGuideTriggers.yiMine: AvaGuideTip(textKey: 'guide_yi_tip_mine'),
    },
  ),
  AvaGuideSections.insurance: AvaGuideSection(
    id: AvaGuideSections.insurance,
    moduleId: 'car_insurance',
    bubbleModule: AvaBubbleModules.insurance,
    titleKey: 'guide_in_title',
    bodyKey: 'guide_in_body',
    steps: [
      AvaGuideStep(textKey: 'guide_in_step1', spot: AvaGuideSpots.inCar),
      AvaGuideStep(textKey: 'guide_in_step2', spot: AvaGuideSpots.inExpiry),
      AvaGuideStep(textKey: 'guide_in_step3', spot: AvaGuideSpots.inRequest),
    ],
    tips: {
      AvaGuideTriggers.inNoCar: AvaGuideTip(textKey: 'guide_in_tip_no_car', spot: AvaGuideSpots.inCar),
      AvaGuideTriggers.inNoExpiry: AvaGuideTip(textKey: 'guide_in_tip_no_expiry', spot: AvaGuideSpots.inExpiry),
    },
  ),

  // ─── G2 · Бош экраннинг қолган бўлимлари (R3 4-тўплам) ──────────────────────────────────────────────────────
  AvaGuideSections.wallet: AvaGuideSection(
    id: AvaGuideSections.wallet,
    moduleId: '',
    bubbleModule: AvaBubbleModules.wallet,
    titleKey: 'guide_wl_title',
    bodyKey: 'guide_wl_body',
    steps: [
      AvaGuideStep(textKey: 'guide_wl_step1', spot: AvaGuideSpots.wlTopUp),
      AvaGuideStep(textKey: 'guide_wl_step2', spot: AvaGuideSpots.wlRequests),
      AvaGuideStep(textKey: 'guide_wl_step3', spot: AvaGuideSpots.wlWithdraw),
    ],
    tips: {
      AvaGuideTriggers.wlBirth:
          AvaGuideTip(textKey: 'guide_wl_tip_birth', actionKey: 'birth_req_enter', action: AvaGuideActions.birthday),
      AvaGuideTriggers.wlTelegram: AvaGuideTip(textKey: 'guide_wl_tip_telegram'),
    },
  ),
  AvaGuideSections.adCenter: AvaGuideSection(
    id: AvaGuideSections.adCenter,
    moduleId: '',
    bubbleModule: AvaBubbleModules.adCenter,
    titleKey: 'guide_adc_title',
    bodyKey: 'guide_adc_body',
    steps: [
      AvaGuideStep(textKey: 'guide_adc_step1', spot: AvaGuideSpots.adcTile),
      AvaGuideStep(textKey: 'guide_adc_step2', spot: AvaGuideSpots.adcContinue),
    ],
    tips: {
      AvaGuideTriggers.adcSelected: AvaGuideTip(textKey: 'guide_adc_tip_selected', spot: AvaGuideSpots.adcContinue),
    },
  ),
  // Бош экран қидируви — алоҳида экран эмас: таништирув йўқ, фақат маслаҳатлар (4.3).
  AvaGuideSections.homeSearch: AvaGuideSection(
    id: AvaGuideSections.homeSearch,
    moduleId: '',
    bubbleModule: '',
    titleKey: '',
    bodyKey: '',
    steps: [],
    tips: {
      AvaGuideTriggers.hsFocus: AvaGuideTip(textKey: 'guide_hs_tip_focus'),
      AvaGuideTriggers.hsNone: AvaGuideTip(textKey: 'guide_hs_tip_none'),
    },
  ),
  AvaGuideSections.allServices: AvaGuideSection(
    id: AvaGuideSections.allServices,
    moduleId: '',
    bubbleModule: AvaBubbleModules.allServices,
    titleKey: 'guide_all_title',
    bodyKey: 'guide_all_body',
    steps: [AvaGuideStep(textKey: 'guide_all_step1', spot: AvaGuideSpots.allFirst)],
    tips: {},
  ),
  AvaGuideSections.ev: AvaGuideSection(
    id: AvaGuideSections.ev,
    moduleId: 'ev_charging',
    bubbleModule: AvaBubbleModules.ev,
    titleKey: 'guide_ev_title',
    bodyKey: 'guide_ev_body',
    steps: [
      // ①② — харита белгиси ва станция варағи (белгилар харитада, варақ — алоҳида): фақат матн.
      AvaGuideStep(textKey: 'guide_ev_step1'),
      AvaGuideStep(textKey: 'guide_ev_step2'),
      AvaGuideStep(textKey: 'guide_ev_step3', spot: AvaGuideSpots.evTrip),
    ],
    tips: {
      AvaGuideTriggers.evGuest:
          AvaGuideTip(textKey: 'guide_ev_tip_guest', actionKey: 'tour_btn_register', action: AvaGuideActions.register),
      AvaGuideTriggers.evCard: AvaGuideTip(textKey: 'guide_ev_tip_card'),
      AvaGuideTriggers.evNoGps: AvaGuideTip(textKey: 'guide_ev_tip_no_gps'),
      AvaGuideTriggers.evAdd: AvaGuideTip(textKey: 'guide_ev_tip_add'),
    },
  ),
  // Бизнес харитаси — харита (расмли эълон тасмаси эмас): ном бўйича қидирув фойдали, қадам қолди.
  AvaGuideSections.businessMap: AvaGuideSection(
    id: AvaGuideSections.businessMap,
    moduleId: 'business_map',
    bubbleModule: AvaBubbleModules.businessMap,
    titleKey: 'guide_bm_title',
    bodyKey: 'guide_bm_body',
    steps: [
      AvaGuideStep(textKey: 'guide_bm_step1', spot: AvaGuideSpots.bmSearch),
      AvaGuideStep(textKey: 'guide_bm_step2', spot: AvaGuideSpots.bmChips),
      AvaGuideStep(
          textKey: 'guide_bm_step3', spot: AvaGuideSpots.bmAdd, actionKey: 'bizmap_add_mine', action: AvaGuideActions.add),
    ],
    tips: {
      AvaGuideTriggers.bmEmpty:
          AvaGuideTip(textKey: 'guide_bm_tip_empty', actionKey: 'bizmap_add_mine', action: AvaGuideActions.add),
      AvaGuideTriggers.bmGps: AvaGuideTip(textKey: 'guide_bm_tip_gps'),
    },
  ),
  AvaGuideSections.relatives: AvaGuideSection(
    id: AvaGuideSections.relatives,
    moduleId: 'circles',
    bubbleModule: AvaBubbleModules.relatives,
    titleKey: 'guide_rel_title',
    bodyKey: 'guide_rel_body',
    steps: [
      AvaGuideStep(textKey: 'guide_rel_step1', spot: AvaGuideSpots.relTabs),
      AvaGuideStep(
          textKey: 'guide_rel_step2',
          spot: AvaGuideSpots.relAdd,
          actionKey: 'rel_form_add_title',
          action: AvaGuideActions.addRelative),
      AvaGuideStep(textKey: 'guide_rel_step3', spot: AvaGuideSpots.relEvent),
    ],
    tips: {
      AvaGuideTriggers.relEmpty: AvaGuideTip(
          textKey: 'guide_rel_tip_empty', actionKey: 'rel_form_add_title', action: AvaGuideActions.addRelative),
      AvaGuideTriggers.relDatesEmpty: AvaGuideTip(textKey: 'guide_rel_tip_dates_empty', spot: AvaGuideSpots.relEvent),
      AvaGuideTriggers.relTree: AvaGuideTip(textKey: 'guide_rel_tip_tree'),
    },
  ),
  // «Туғилган кунингизни киритинг» карточкаси — фақат маслаҳат (4.8).
  AvaGuideSections.birthday: AvaGuideSection(
    id: AvaGuideSections.birthday,
    moduleId: '',
    bubbleModule: '',
    titleKey: '',
    bodyKey: '',
    steps: [],
    tips: {AvaGuideTriggers.bdCard: AvaGuideTip(textKey: 'guide_bd_tip_card')},
  ),
  AvaGuideSections.avagram: AvaGuideSection(
    id: AvaGuideSections.avagram,
    moduleId: 'tv_market',
    bubbleModule: AvaBubbleModules.avagram,
    titleKey: 'guide_tv_title',
    bodyKey: 'guide_tv_body',
    steps: [
      AvaGuideStep(textKey: 'guide_tv_step1', spot: AvaGuideSpots.tvTabs),
      AvaGuideStep(textKey: 'guide_tv_step2'),
      AvaGuideStep(
          textKey: 'guide_tv_step3',
          spot: AvaGuideSpots.tvPublish,
          actionKey: 'tv_publish_fab',
          action: AvaGuideActions.publish),
    ],
    tips: {
      AvaGuideTriggers.tvLike: AvaGuideTip(textKey: 'guide_tv_tip_like'),
      AvaGuideTriggers.tvEmpty:
          AvaGuideTip(textKey: 'guide_tv_tip_empty', actionKey: 'tv_publish_fab', action: AvaGuideActions.publish),
    },
  ),
};

// ─── Частота қоидалари (соф) ─────────────────────────────────────────────────

@immutable
class AvaGuideState {
  const AvaGuideState({
    this.offers = const {},
    this.introDone = const {},
    this.tipsShown = const {},
    this.tipDay = '',
    this.tipsToday = 0,
  });

  /// Бўлим → таништирув неча марта таклиф қилинди (ўзи; «Бу экран ҳақида» ҳисобланмайди).
  final Map<String, int> offers;

  /// [Танишамиз] босилган бўлимлар — қайта ўзи таклиф қилинмайди.
  final Set<String> introDone;

  /// Кўрсатилган маслаҳатлар (`бўлим/trigger`) — қайта йўқ.
  final Set<String> tipsShown;
  final String tipDay;
  final int tipsToday;
}

String avaGuideDay(DateTime d) => '${d.year}-${d.month}-${d.day}';

String avaGuideTipId(String section, String trigger) => '$section/$trigger';

bool avaGuideShouldOffer(AvaGuideState s, String section) =>
    !s.introDone.contains(section) && (s.offers[section] ?? 0) < kAvaGuideIntroMaxOffers;

bool avaGuideCanTip(AvaGuideState s, String section, String trigger, String today) =>
    !s.tipsShown.contains(avaGuideTipId(section, trigger)) &&
    (s.tipDay == today ? s.tipsToday : 0) < kAvaGuideTipsPerDay;

// ─── Қурилма хотираси ────────────────────────────────────────────────────────

/// Белгилар фақат қурилмада (ҳар бири try/catch — хусусий ойна/тозаланган маълумотда ҳам ишлайди).
class AvaGuideStore {
  const AvaGuideStore();

  static String offersKey(String section) => 'ava_guide_offers_$section';
  static String doneKey(String section) => 'ava_guide_done_$section';
  static const kTips = 'ava_guide_tips_v1';
  static const kTipDay = 'ava_guide_tip_day_v1';
  static const kTipCount = 'ava_guide_tip_count_v1';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[AvaGuide] PREFS_UNAVAILABLE: $e');
      return null;
    }
  }

  Future<AvaGuideState> load(Iterable<String> sections) async {
    try {
      final p = await _prefs();
      if (p == null) return const AvaGuideState();
      return AvaGuideState(
        offers: {for (final s in sections) s: p.getInt(offersKey(s)) ?? 0},
        introDone: {for (final s in sections) if (p.getBool(doneKey(s)) ?? false) s},
        tipsShown: (p.getStringList(kTips) ?? const <String>[]).toSet(),
        tipDay: p.getString(kTipDay) ?? '',
        tipsToday: p.getInt(kTipCount) ?? 0,
      );
    } catch (e) {
      debugPrint('[AvaGuide] PREFS_READ_FAILED: $e');
      return const AvaGuideState();
    }
  }

  Future<void> save(AvaGuideState s) async {
    try {
      final p = await _prefs();
      if (p == null) return;
      for (final id in s.introDone) {
        await p.setBool(doneKey(id), true);
      }
      // Таклиф қилинмаган бўлимлар (0) ёзилмайди — бўлимлар кўп (G2), сукут 0.
      for (final e in s.offers.entries) {
        if (e.value > 0) await p.setInt(offersKey(e.key), e.value);
      }
      await p.setStringList(kTips, s.tipsShown.toList()..sort());
      await p.setString(kTipDay, s.tipDay);
      await p.setInt(kTipCount, s.tipsToday);
    } catch (e) {
      debugPrint('[AvaGuide] PREFS_WRITE_FAILED: $e');
    }
  }
}

// ─── Сўровлар ва марказ ──────────────────────────────────────────────────────

/// Балон тури: таништирув таклифи, таништирув қадами, ҳаракат-маслаҳати.
enum AvaGuideKind { offer, step, tip }

/// Балондаги тугма: [id] — `start`, `later`, `next`, `done` ёки амал ([AvaGuideActions]).
typedef AvaGuideButton = ({String id, String labelKey, bool primary});

@immutable
class AvaGuideRequest {
  const AvaGuideRequest({
    required this.section,
    required this.kind,
    required this.at,
    this.step = 0,
    this.trigger,
    this.route,
    this.module,
    this.actions = const {},
    this.replay = false,
    this.recorded = false,
  });

  final AvaGuideSection section;
  final AvaGuideKind kind;
  final DateTime at;
  final int step;
  final String? trigger;

  /// Шу экран юқорида бўлгандагина кўрсатилади; `null` — [module] турдаги экранда ([module] ҳам `null` — исталган
  /// экранда, масалан варақадаги эслатма ёпилгач).
  final Route<dynamic>? route;
  final String? module;
  final Map<String, VoidCallback> actions;

  /// «Бу экран ҳақида» — таклифлар сонига қўшилмайди.
  final bool replay;

  /// Кўрсатилиб узилган (айлантириш, фон) ва навбатга қайтган — частота қайта ҳисобланмайди.
  final bool recorded;

  AvaGuideTip? get tip => trigger == null ? null : section.tips[trigger];

  String? get spot => switch (kind) {
        AvaGuideKind.step => section.steps[step].spot,
        AvaGuideKind.tip => tip?.spot,
        AvaGuideKind.offer => null,
      };

  /// Ҳозирги юқори экранда кўрсатса бўладими.
  bool matches(Route<dynamic>? top, String? topModule) {
    if (top == null) return false;
    final r = route;
    if (r != null) return identical(r, top);
    return module == null || module == topModule;
  }

  AvaGuideRequest copyWith({AvaGuideKind? kind, int? step, DateTime? at, bool? recorded}) => AvaGuideRequest(
        section: section,
        kind: kind ?? this.kind,
        at: at ?? this.at,
        step: step ?? this.step,
        trigger: trigger,
        route: route,
        module: module,
        actions: actions,
        replay: replay,
        recorded: recorded ?? this.recorded,
      );

  String get logId => switch (kind) {
        AvaGuideKind.offer => '${section.id}:offer',
        AvaGuideKind.step => '${section.id}:step${step + 1}',
        AvaGuideKind.tip => '${section.id}:$trigger',
      };
}

/// Балон матни калитлари: сарлавҳа (тип/қадам рақами — [AvaGuideTexts.circled]) ва матн.
typedef AvaGuideTexts = ({String? titleKey, String? circled, String? bodyKey});

AvaGuideTexts avaGuideTexts(AvaGuideRequest r) => switch (r.kind) {
      AvaGuideKind.offer => (titleKey: r.section.titleKey, circled: null, bodyKey: r.section.bodyKey),
      AvaGuideKind.step => (
          titleKey: null,
          circled: String.fromCharCode(0x2460 + r.step),
          bodyKey: r.section.steps[r.step].textKey
        ),
      AvaGuideKind.tip => (titleKey: r.tip!.textKey, circled: null, bodyKey: null),
    };

/// Балон тугмалари (соф). [hasAction] — экран шу амални берганми ([AvaGuideActions.show] — ёритиладиган элемент бўлса).
List<AvaGuideButton> avaGuideButtons(AvaGuideRequest r, {required bool Function(String action) hasAction}) {
  switch (r.kind) {
    case AvaGuideKind.offer:
      return const [
        (id: 'start', labelKey: 'guide_btn_start', primary: true),
        (id: 'later', labelKey: 'guide_btn_later', primary: false),
      ];
    case AvaGuideKind.step:
      final s = r.section.steps[r.step];
      final act = s.action != null && s.actionKey != null && hasAction(s.action!);
      final last = r.step >= r.section.steps.length - 1;
      return [
        if (act) (id: s.action!, labelKey: s.actionKey!, primary: true),
        last
            ? (id: 'done', labelKey: 'guide_btn_done', primary: !act)
            : (id: 'next', labelKey: 'guide_btn_next', primary: !act),
      ];
    case AvaGuideKind.tip:
      final t = r.tip!;
      final act = t.action != null && t.actionKey != null && hasAction(t.action!);
      return [if (act) (id: t.action!, labelKey: t.actionKey!, primary: true)];
  }
}

/// Йўриқнома маркази (илованинг ягона нусхаси [instance]). Экранлар [enter] / [tip] чақиради; робот қатлами
/// [revision] ни тинглайди, бўш пайтда [take] қилади ва тугмаларни [press] га узатади.
class AvaGuideHub {
  AvaGuideHub({
    DateTime Function()? now,
    AvaGuideStore store = const AvaGuideStore(),
    bool Function(String moduleId)? moduleOpen,
    Map<String, AvaGuideSection> sections = kAvaGuideSections,
    AvaUsageStore usage = const AvaUsageStore(),
  })  : _now = now ?? DateTime.now,
        _store = store,
        _usage = usage,
        _moduleOpen = moduleOpen ?? ServiceConfigHolder.isOpenable,
        _sections = sections;

  static final AvaGuideHub instance = AvaGuideHub();

  /// Кутаётган сўров шунча вақтда кўрсатилмаса — ташланади (фойдаланувчи бошқа ишга ўтди).
  static const ttl = Duration(seconds: 30);

  final DateTime Function() _now;
  final AvaGuideStore _store;

  /// Бўлим очилишлари ҳисоби — фақат қурилмада (эга 2026-12-26; робот имконият хабарлари шундан фойдаланади).
  final AvaUsageStore _usage;
  final bool Function(String moduleId) _moduleOpen;
  final Map<String, AvaGuideSection> _sections;

  /// Навбат ўзгарди — робот қатлами бўш бўлса кўрсатади.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Ҳозир ёритилган элемент ([AvaGuideSpot]).
  final ValueNotifier<String?> highlight = ValueNotifier<String?>(null);

  final _queue = <AvaGuideRequest>[];
  final _bound = <String, Map<String, VoidCallback>>{};
  final _spots = <String, BuildContext>{};
  AvaGuideRequest? _current;
  AvaGuideState _state = const AvaGuideState();
  Future<void>? _loading;

  AvaGuideRequest? get current => _current;
  bool get hasWaiting => _queue.isNotEmpty;
  AvaGuideState get state => _state;

  /// Модул очиқми: [moduleId] — экран аниқ билган модул (масалан, 6 бозорнинг биттаси); бўлмаса бўлимнинг
  /// [AvaGuideSection.anyOf] дан бири ёки [AvaGuideSection.moduleId]; бўш модул — ҳамма учун (ҳамён, реклама маркази).
  bool _open(AvaGuideSection s, String? moduleId) {
    if (moduleId != null && moduleId.isNotEmpty) return _moduleOpen(moduleId);
    if (s.anyOf.isNotEmpty) return s.anyOf.any(_moduleOpen);
    return s.moduleId.isEmpty || _moduleOpen(s.moduleId);
  }

  /// Бўлим (модули очиқ бўлса); ёпиқ ёки номаълум — `null`.
  AvaGuideSection? sectionFor(String id, {String? moduleId}) {
    final s = _sections[id];
    return s != null && _open(s, moduleId) ? s : null;
  }

  /// Экран турига мос, таништируви бор бўлим («Бу экран ҳақида» учун).
  AvaGuideSection? sectionForModule(String bubbleModule) {
    if (bubbleModule.isEmpty) return null;
    for (final s in _sections.values) {
      if (s.bubbleModule == bubbleModule && s.steps.isNotEmpty && _open(s, null)) return s;
    }
    return null;
  }

  Future<void> _ensureLoaded() => _loading ??= () async {
        _state = await _store.load(_sections.keys);
      }();

  void _push(AvaGuideRequest r, {bool front = false}) {
    if (front) {
      _queue.insert(0, r);
    } else {
      _queue.add(r);
    }
    revision.value++;
  }

  /// Бўлимга кирилди: таништирув таклифи (қоида бўйича) навбатга. [actions] — таништирув тугмалари амали.
  Future<void> enter(
    BuildContext context,
    String sectionId, {
    Map<String, VoidCallback> actions = const {},
    String? moduleId,
  }) async {
    // Бўлим очилди — қурилмадаги ҳисобга (таништирув таклиф қилинадими-йўқми — фарқи йўқ; номаълум бўлим — йўқ).
    // Экран аниқ модулни билса (6 тоифали бозор — битта `markets` бўлими) — шу модулнинг ЎЗ ҳисоби ҳам ([avaUsageKey];
    // 2026-12-26 тузатиш: Электроника бозорини очган одамга Деҳқон, Гўшт… бозорлари ҳақидаги хабарлар айтилаверади).
    if (_sections.containsKey(sectionId)) {
      final now = _now();
      unawaited(_usage.opened(sectionId, now));
      if (moduleId != null && moduleId.isNotEmpty) unawaited(_usage.opened(avaUsageKey(sectionId, moduleId), now));
    }
    final s = sectionFor(sectionId, moduleId: moduleId);
    if (s == null || s.steps.isEmpty) return;
    final route = ModalRoute.of(context);
    _bound[sectionId] = actions;
    await _ensureLoaded();
    if (!avaGuideShouldOffer(_state, sectionId)) return;
    final busy = _current?.section.id == sectionId && _current?.kind != AvaGuideKind.tip;
    if (busy || _queue.any((q) => q.section.id == sectionId && q.kind != AvaGuideKind.tip)) return;
    debugPrint('[AvaGuide] action=offer_queued section=$sectionId');
    _push(AvaGuideRequest(section: s, kind: AvaGuideKind.offer, at: _now(), route: route, actions: actions));
  }

  /// Экран амалларини янгилаш (маълумот юклангач амал пайдо бўлди/йўқолди — масалан, таққослаш гуруҳи).
  void bind(String sectionId, Map<String, VoidCallback> actions) => _bound[sectionId] = actions;

  /// Ҳаракат-маслаҳати. [anyScreen] — исталган экранда кўрсатилади (масалан, варақа ёпилгач); [route] — шу экранда
  /// (масалан, ҳозиргина очилган эълон саҳифаси). `true` — навбатга қўйилди.
  Future<bool> tip(
    BuildContext context,
    String sectionId,
    String trigger, {
    Map<String, VoidCallback> actions = const {},
    bool anyScreen = false,
    String? moduleId,
    Route<dynamic>? route,
  }) async {
    final s = sectionFor(sectionId, moduleId: moduleId);
    if (s == null || !s.tips.containsKey(trigger)) return false;
    final target = route ?? (anyScreen ? null : ModalRoute.of(context));
    await _ensureLoaded();
    if (!avaGuideCanTip(_state, sectionId, trigger, avaGuideDay(_now()))) return false;
    if (_current?.trigger == trigger || _queue.any((q) => q.trigger == trigger)) return false;
    debugPrint('[AvaGuide] action=tip_queued section=$sectionId trigger=$trigger');
    _push(AvaGuideRequest(
        section: s, kind: AvaGuideKind.tip, at: _now(), trigger: trigger, route: target, actions: actions));
    return true;
  }

  /// «Бу экран ҳақида» (робот варағи): таништирув қайта — шу турдаги экранда, таклифлар сонига қўшилмайди.
  void about(String sectionId) {
    final s = sectionFor(sectionId);
    if (s == null || s.steps.isEmpty) return;
    _queue.removeWhere((q) => q.section.id == sectionId && q.kind != AvaGuideKind.tip);
    debugPrint('[AvaGuide] action=about section=$sectionId');
    _push(
      AvaGuideRequest(
        section: s,
        kind: AvaGuideKind.offer,
        at: _now(),
        module: s.bubbleModule,
        actions: _bound[sectionId] ?? const {},
        replay: true,
      ),
      front: true,
    );
  }

  /// Робот қатлами бўш: [top] экранга мос биринчи сўров (таништирув — маслаҳатдан олдин). Кўрсатилгани частотага
  /// ёзилади. Бир вақтда битта ([current] бор бўлса — `null`).
  /// [exactOnly] — юқори экран роботни яширган: фақат шу экраннинг ўз сўрови (бошқа экрандан қолгани эмас).
  AvaGuideRequest? take({required Route<dynamic>? top, String? topModule, bool exactOnly = false}) {
    if (_current != null) return null;
    final now = _now();
    // Экранга боғлиқ таништирув қадами (масалан ② дан таққослаш экранига ўтилди) — экран ёпилмагунча кутади.
    _queue.removeWhere((q) =>
        (q.route != null && !q.route!.isActive) ||
        (now.difference(q.at) > ttl && !(q.kind == AvaGuideKind.step && q.route != null)));
    if (top == null || _queue.isEmpty) return null;
    final ordered = [
      ..._queue.where((q) => q.kind != AvaGuideKind.tip),
      ..._queue.where((q) => q.kind == AvaGuideKind.tip),
    ];
    for (final q in ordered) {
      if (!q.matches(top, topModule) || (exactOnly && q.route == null)) continue;
      if (q.kind == AvaGuideKind.tip && !q.recorded && !avaGuideCanTip(_state, q.section.id, q.trigger!, avaGuideDay(now))) {
        _queue.remove(q);
        continue;
      }
      _queue.remove(q);
      if (!q.recorded) _record(q, now);
      _current = q;
      highlight.value = q.spot;
      if (q.kind == AvaGuideKind.step && q.spot != null) _revealLater(q.spot!);
      debugPrint('[AvaGuide] action=shown id=${q.logId}');
      return q;
    }
    return null;
  }

  void _record(AvaGuideRequest q, DateTime now) {
    final s = _state;
    final id = q.section.id;
    switch (q.kind) {
      case AvaGuideKind.offer:
        if (q.replay) return;
        _state = AvaGuideState(
          offers: {...s.offers, id: (s.offers[id] ?? 0) + 1},
          introDone: s.introDone,
          tipsShown: s.tipsShown,
          tipDay: s.tipDay,
          tipsToday: s.tipsToday,
        );
      case AvaGuideKind.tip:
        final today = avaGuideDay(now);
        _state = AvaGuideState(
          offers: s.offers,
          introDone: s.introDone,
          tipsShown: {...s.tipsShown, avaGuideTipId(id, q.trigger!)},
          tipDay: today,
          tipsToday: (s.tipDay == today ? s.tipsToday : 0) + 1,
        );
      case AvaGuideKind.step:
        return;
    }
    unawaited(_store.save(_state));
  }

  void _markDone(String id) {
    final s = _state;
    if (s.introDone.contains(id)) return;
    _state = AvaGuideState(
      offers: s.offers,
      introDone: {...s.introDone, id},
      tipsShown: s.tipsShown,
      tipDay: s.tipDay,
      tipsToday: s.tipsToday,
    );
    unawaited(_store.save(_state));
  }

  /// Амал бор-йўқлиги ([avaGuideButtons] учун).
  bool hasAction(AvaGuideRequest r, String action) {
    if (action == AvaGuideActions.show) return r.spot != null;
    return (r.actions[action] ?? _bound[r.section.id]?[action]) != null;
  }

  /// Балон тугмаси босилди ([AvaGuideButton.id]). Кейинги қадам навбат бошига қўйилади; балонни робот қатлами
  /// ёпади ([dismissed]).
  void press(AvaGuideRequest r, String id) {
    debugPrint('[AvaGuide] action=press id=${r.logId} button=$id');
    switch (id) {
      case 'start':
        _markDone(r.section.id);
        _push(r.copyWith(kind: AvaGuideKind.step, step: 0, at: _now(), recorded: true), front: true);
      case 'next':
        _push(r.copyWith(step: r.step + 1, at: _now()), front: true);
      case 'later':
      case 'done':
      case 'close':
        break;
      case AvaGuideActions.show:
        final spot = r.spot;
        if (spot != null) reveal(spot, keep: true);
      default:
        final f = r.actions[id] ?? _bound[r.section.id]?[id];
        if (f == null) return;
        // Оралиқ қадам амали (② → таққослаш экрани): кейинги қадам шу экранга қайтганда кўрсатилади.
        if (r.kind == AvaGuideKind.step && r.step < r.section.steps.length - 1) {
          _push(r.copyWith(step: r.step + 1, at: _now()), front: true);
        }
        try {
          f();
        } catch (e) {
          debugPrint('[AvaGuide] ACTION_FAILED id=${r.logId} action=$id: $e');
        }
    }
  }

  /// Балон ёпилди (тугма, [×], вақт тугади, экран алмашди).
  void dismissed(AvaGuideRequest r, {bool requeue = false}) {
    if (!identical(_current, r)) return;
    _current = null;
    if (!_keepHighlight) highlight.value = null;
    _keepHighlight = false;
    if (requeue) _push(r.copyWith(at: _now(), recorded: true), front: true);
  }

  bool _keepHighlight = false;

  /// Ёритилган элементга айлантириш ([AvaGuideSpot] рўйхатдан ўтган бўлса). [keep] — балон ёпилгач ҳам ёритиш
  /// бир оз қолади («Кўрсатиш»).
  void reveal(String spot, {bool keep = false}) {
    if (keep) {
      _keepHighlight = true;
      highlight.value = spot;
      Timer(const Duration(seconds: 3), () {
        if (highlight.value == spot && _current?.spot != spot) highlight.value = null;
      });
    }
    final ctx = _spots[spot];
    if (ctx == null || !ctx.mounted) return;
    try {
      unawaited(Scrollable.ensureVisible(ctx, alignment: 0.2, duration: const Duration(milliseconds: 300)));
    } catch (e) {
      debugPrint('[AvaGuide] REVEAL_FAILED spot=$spot: $e');
    }
  }

  void _revealLater(String spot) =>
      WidgetsBinding.instance.addPostFrameCallback((_) => reveal(spot));

  @visibleForTesting
  void debugReset() {
    _queue.clear();
    _bound.clear();
    _current = null;
    _state = const AvaGuideState();
    _loading = null;
    _keepHighlight = false;
    highlight.value = null;
  }
}

/// Супермаркет: ҳафталик эслатма ёқилмоқда (саватча варағи ёки рўйхат муҳаррири) — исталган экранда, варақа
/// ёпилгач (бир марта).
void avaGuideRemindTip(BuildContext context) => unawaited(AvaGuideHub.instance
    .tip(context, AvaGuideSections.supermarket, AvaGuideTriggers.smRemindOn, anyScreen: true));

/// Бўлимга кириш (кейинги кадрда — `initState`/`build` ичидан чақирса бўлади): [AvaGuideHub.enter].
void avaGuideEnter(BuildContext context, String section,
        {Map<String, VoidCallback> actions = const {}, String? moduleId, AvaGuideHub? hub}) =>
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      unawaited((hub ?? AvaGuideHub.instance).enter(context, section, actions: actions, moduleId: moduleId));
    });

/// Ҳолатсиз экран учун: [child] биринчи марта қурилганда бир марта [avaGuideEnter] (қайта қурилишда — йўқ).
class AvaGuideEntry extends StatefulWidget {
  const AvaGuideEntry({super.key, required this.section, required this.child, this.actions = const {}});

  final String section;
  final Map<String, VoidCallback> actions;
  final Widget child;

  @override
  State<AvaGuideEntry> createState() => _AvaGuideEntryState();
}

class _AvaGuideEntryState extends State<AvaGuideEntry> {
  @override
  void initState() {
    super.initState();
    avaGuideEnter(context, widget.section, actions: widget.actions);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Ҳаракат-маслаҳати (кейинги кадрда — `build` ичидан ҳам хавфсиз; навбат ўзгариши қурилиш пайтида эмас):
/// [AvaGuideHub.tip]. Ҳар trigger бир марта — такрор чақириш зарарсиз.
void avaGuideTip(BuildContext context, String section, String trigger,
        {Map<String, VoidCallback> actions = const {},
        bool anyScreen = false,
        String? moduleId,
        Route<dynamic>? route,
        AvaGuideHub? hub}) =>
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      unawaited((hub ?? AvaGuideHub.instance)
          .tip(context, section, trigger, actions: actions, anyScreen: anyScreen, moduleId: moduleId, route: route));
    });

/// Таништирувда ёритиладиган элемент: [AvaGuideHub.highlight] [id] га тенг бўлса — бренд рангли чегара (дарахт
/// тузилиши ўзгармайди — ичидаги ҳолат йўқолмайди).
class AvaGuideSpot extends StatefulWidget {
  const AvaGuideSpot({super.key, required this.id, required this.child, this.hub, this.radius = 16});

  final String id;
  final Widget child;
  final AvaGuideHub? hub;
  final double radius;

  @override
  State<AvaGuideSpot> createState() => _AvaGuideSpotState();
}

class _AvaGuideSpotState extends State<AvaGuideSpot> {
  AvaGuideHub get _hub => widget.hub ?? AvaGuideHub.instance;

  @override
  void initState() {
    super.initState();
    _hub._spots[widget.id] = context;
  }

  @override
  void dispose() {
    if (identical(_hub._spots[widget.id], context)) _hub._spots.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
        valueListenable: _hub.highlight,
        builder: (context, h, child) {
          final on = h == widget.id;
          // Калит доим бир хил (калит алмашса ички элемент қайта яратилади).
          return DecoratedBox(
            key: ValueKey('ava_guide_spot_${widget.id}'),
            position: DecorationPosition.foreground,
            decoration: on
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(color: AvaLight.brand, width: 3),
                  )
                : const BoxDecoration(),
            child: child,
          );
        },
        child: widget.child,
      );
}
