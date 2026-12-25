// Админ entry — faqat `main_admin.dart` (web) орқали compile бўлади.
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/same_origin_nav.dart';
import '../../analytics/screens/admin_orders_screen.dart';
import '../../analytics/screens/monitoring_center_screen.dart';
import '../../wholesale/models/wholesale_product.dart';
import '../../wholesale/repositories/wholesale_products_repository.dart';
import '../services/admin_all_orders_service.dart';
import '../services/admin_auth_service.dart';
import '../services/admin_news_read_service.dart';
import '../services/support_chat_archive.dart';
import '../utils/count_stream_sum.dart';
import '../utils/grouped_rows.dart';
import '../widgets/change_pin_dialog.dart';
import '../../../models/job_ad.dart';
import '../../../repositories/news_repository.dart';
import 'admin_all_orders_screen.dart';
import 'home_ads_admin_screen.dart';
import 'admin_news_list_screen.dart';
import 'admin_order_news_list_screen.dart';
import 'birthday_bonus_screen.dart';
import 'identity_approvals_screen.dart';
import 'pending_codes_screen.dart';
import 'intercity_admin_screen.dart';
import 'ev_station_moderation_screen.dart';
import 'realty_moderation_screen.dart';
import 'jobs_moderation_screen.dart';
import 'logistics_admin_screen.dart';
import 'restaurants_admin_screen.dart';
import 'business_orders_admin_screen.dart';
import 'listing_moderation_screen.dart';
import 'promo_moderation_screen.dart';
import 'delivery_quotes_admin_screen.dart';
import 'market_moderation_screen.dart';
import 'wholesale_moderation_screen.dart';
import 'wholesale_orders_admin_screen.dart';
import 'china_inquiries_admin_screen.dart';
import 'business_admin_screen.dart';
import 'producer_verification_admin_screen.dart';
import 'shop_admin_screen.dart';
import 'marshrut_admin_screen.dart';
import 'marshrut_dispatch_history_screen.dart';
import 'chat_support_screen.dart';
import 'dating_moderation_screen.dart';
import 'tv_clips_moderation_screen.dart';
import 'tv_ad_pricing_admin_screen.dart';
import 'carpet_wash_admin_screen.dart';
import 'agro_pickup_admin_screen.dart';
import 'courier_admin_screen.dart';
import 'courier_tasks_admin_screen.dart';
import 'customer_confirm_admin_screen.dart';
import 'delivery_failed_admin_screen.dart';
import 'courier_management_screen.dart';
import 'taxi_verification_screen.dart';
import 'driver_applications_screen.dart';
import 'finance_center_screen.dart';
import 'payout_management_screen.dart';
import 'platform_products_admin_screen.dart';
import 'supermarket_admin_screen.dart';
import 'holiday_admin_screen.dart';
import 'products_manager_screen.dart';
import 'procurement_prices_screen.dart';
import 'oil_catalog_admin_screen.dart';
import 'taxi_price_screen.dart';
import 'warehouse_stock_screen.dart';
import 'sell_submissions_admin_screen.dart';
import 'risk_review_screen.dart';
import 'anomaly_settings_screen.dart';
import 'demand_core_admin_screen.dart';
import 'ava_service_centers_admin_screen.dart';
import 'car_insurance_admin_screen.dart';
import 'tutors_admin_screen.dart';
import 'ava_bonus_admin_screen.dart';
import 'ava_ai_admin_screen.dart';
import 'robot_unknown_words_admin_screen.dart';
import 'family_network_limits_admin_screen.dart';
import 'service_config_admin_screen.dart';
import 'splash_taglines_screen.dart';
import 'users_devices_screen.dart';
import 'device_approvals_screen.dart';
import '../../ops_report/ops_cost_report_admin_section.dart';
import '../../ops_report/ops_cost_report_entry.dart';

/// Admin Web Panel — асосий навигaция (sidebar + контент).
///
/// Sidebar'дa бўлимлaр (Dashboard, Маҳсулoтлaр, Ҳaйдовчилaр, Молия, Хабaрлaр).
/// Ҳaр бир бўлимни ўз PageView'и сифатида яратaмиз — Phase 7.2-7.7'дa.
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _selectedIndex = 0;
  List<Widget?> _pageCache = [];

  int _visibleIndexFor(int rawIndex, int visibleCount) {
    if (visibleCount <= 0) return 0;
    return rawIndex.clamp(0, visibleCount - 1);
  }

  /// Бўлим рухсатлари (D-ALL-6): роль — сукут, устига админ берган рухсат.
  final AdminSectionGrantsService _grants = AdminSectionGrantsService();
  String? _grantsBoundTo;

  List<_AdminSection> _visibleSections(AdminAuthService auth) {
    final role = (auth.role ?? '').trim().toLowerCase();
    return _sections
        .where((s) => s.visibleFor(role, _grants.has, auth.phoneDigits))
        .toList(growable: false);
  }

  void _onGrantsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _grants.removeListener(_onGrantsChanged);
    _grants.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _grants.addListener(_onGrantsChanged);
    // `PendingCodeAutoListener` бу ерда ҲАР админ саҳифасида ишга
    // тушарди: `pending_codes`ни тинглаб, rules рад этадиган ёзувларни
    // юборарди. «Код сўровлари» яширилгач (D-2) — ишга туширилмайди.
    _pageCache = List<Widget?>.filled(_sections.length, null);
    // Superadmin берган вақтинчалик PIN билан кирилган бўлса — алмаштириш
    // таклифи (D-1).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.read<AdminAuthService>().mustChangePin) {
        showChangePinDialog(context, required: true);
      }
    });
  }

  // Тартиб — ўзаро боғлиқ бўлимлар ёнма-ён (эга, 2026-10-08): буюртма ва
  // етказиш · маиший хизмат ва йиғиш · такси ва транспорт · бозорлар ва
  // эълонлар · AVAGram ва танишув · алоқа · фойдаланувчилар ва созламалар ·
  // молия. Бўлим НОМИ саҳифа ва badge калити (`_buildSection`,
  // `_badgeCountStream`) — ном ўзгарса ўша жойлар ҳам.
  static const _sections = [
    _AdminSection(
      label: 'Monitoring Center',
      icon: Icons.dashboard,
      description: 'KPI ва кенг таҳлил',
    ),

    // ── Буюртма ва етказиш ──────────────────────────────────────────
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Буюртмалар',
      icon: Icons.receipt_long,
      description: 'Барча буюртмалар ва нон/улгуржи/кафе доскаси',
      // finance/auditor кўрарди, лекин `orders` ўқиш `isStaff()` (admin/
      // superadmin/dispatcher/staff), статус CF'лари `assertAdmin` —
      // уларда доска бўш, нишон 0 эди. «Барча буюртмалар» таби эса админ
      // берган бўлим рухсати билан ҳар қандай панел ходимига (D-ALL-5/6).
      // Эга 2026-12-07 (вариант A): dispatcher — фақат буюртма ва курьер бўлимлари (`dispatch`).
      access: _SectionAccess.dispatch,
      grantSection: 'all_orders',
    ),
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Буюртма хабар',
      icon: Icons.sms_outlined,
      description: 'Буюртма бўйича автоматик хабарлар',
    ),
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Маҳсулoтлaр',
      icon: Icons.inventory_2,
      description: 'Нон, қўшимча, нархлaр',
    ),
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Курьер',
      icon: Icons.delivery_dining,
      description: 'Reyslar va kuryer boshqaruvi',
      access: _SectionAccess.dispatch,
    ),
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Курьерлар',
      icon: Icons.people_alt_outlined,
      description: 'Курьерларни бошқариш',
      access: _SectionAccess.dispatch,
    ),
    // Сервер: `adminListStaleTasks` / `adminSetCourierTaskPayoutPct` — фақат
    // admin/superadmin (dispatcher ЭМАС), шунинг учун `users` рухсати.
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Курьер вазифалари',
      icon: Icons.assignment_late_outlined,
      description: 'Қотиб қолган вазифалар, курьер ҳақи фоизи',
      access: _SectionAccess.users,
    ),
    // Сервер: `adminGetCustomerConfirmation` / `adminSetCustomerConfirmation` —
    // босқич (OFF/INTERNAL/PUBLIC) ва синовчилар; `users` (admin/superadmin).
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Мижоз тасдиғи',
      icon: Icons.verified_outlined,
      description: 'Мижоз тасдиғи: модуллар босқичи ва синовчилар',
      access: _SectionAccess.users,
    ),
    // Сервер: `listDeliveryFailedPending` / `resolveDeliveryFailed` — гилам/сут/йиғиш фақат
    // admin/superadmin (нон/бозор — сотувчи ҳам), шунинг учун `users`.
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Етказилмади — қарор',
      icon: Icons.report_problem_outlined,
      description: 'Курьер «етказиб бўлмади» деди, мижоз жавоб бермади — қарор',
      access: _SectionAccess.users,
    ),
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'AVA Logistics',
      icon: Icons.local_post_office_outlined,
      description: 'Жўнатма тарифи (версияли) ва маршрутлар',
    ),
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Кафе-ресторанлар',
      icon: Icons.restaurant_outlined,
      description: 'Аризалар, буюртмалар, етказиш тарифи (версияли), босқич',
    ),
    // «Бозорлар» STAGE 11 (эга 2026-11-16): бизнес/ўз дўкони буюртмалари босқичи. Сервер admin/superadmin — `users`.
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Бозор буюртмалари',
      icon: Icons.storefront_outlined,
      description: 'Бизнес ва ўз дўкони буюртмалари: босқич, синовчилар, пилот туманлар; етказиш тарифи',
      access: _SectionAccess.users,
    ),
    // «AVA Супермаркет» (эга 2026-11-20): таклифлар (нарх, харид нархи), таксономия, тортиш/қатор олиш,
    // босқич ва вақтлар — admin/superadmin (`users`).
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'AVA Супермаркет',
      icon: Icons.local_grocery_store_outlined,
      description: 'Таклифлар, таксономия, буюртмалар (тортиш, қатор олиш), босқич ва етказиш вақтлари',
      access: _SectionAccess.users,
    ),
    // «Байрам саватчаси» (эга 2026-11-26): байрамлар, тайёр саватчалар. Сервер рухсати — admin/superadmin (PROPOSED).
    _AdminSection(
      group: 'Буюртма ва етказиш',
      label: 'Байрам саватчаси',
      icon: Icons.celebration_outlined,
      description: 'Байрамлар (Ҳайит саналари), тайёр саватчалар (оддий / ўрта / катта), яқинлар бонуси',
      access: _SectionAccess.users,
    ),

    // ── Маиший хизмат ва йиғиш ──────────────────────────────────────
    _AdminSection(
      group: 'Маиший хизмат ва йиғиш',
      label: 'Gilam yuvish',
      icon: Icons.local_laundry_service_outlined,
      description: 'Gilam yuvish buyurtmalari',
      access: _SectionAccess.dispatch,
    ),
    _AdminSection(
      group: 'Маиший хизмат ва йиғиш',
      label: 'Sut qabul',
      icon: Icons.water_drop_outlined,
      description: 'Sut qabul buyurtmalari',
      access: _SectionAccess.dispatch,
    ),
    _AdminSection(
      group: 'Маиший хизмат ва йиғиш',
      label: 'Харид нархлари',
      icon: Icons.price_change_outlined,
      description: 'Йиғиб олиш ва тўлов нархлари',
      access: _SectionAccess.opsAndFinance,
    ),
    _AdminSection(
      group: 'Маиший хизмат ва йиғиш',
      label: 'Омбор',
      icon: Icons.warehouse_outlined,
      description: 'Йиғилган маҳсулот қолдиқлари',
      // `adminGetWarehouseStock` — `assertAdmin` (admin/superadmin; 2026-12-07
      // дан dispatcher ЭМАС), rules `warehouse_stock` — `isAdmin()`: finance/auditor
      // учун бўлим доим хато берарди.
      access: _SectionAccess.ops,
    ),

    // ── Такси ва транспорт ──────────────────────────────────────────
    // «Ҳaйдовчи aризалари» ва «Код сўровлари» ЯШИРИЛДИ (эга қарори
    // 2026-10-08, админ аудити D-2). Экранлар, CF ва маълумот жойида —
    // керак бўлса шу қаторлар қайтарилса бўлим яна очилади.
    //  • «Ҳaйдовчи aризалари»: илова `driver_requests`га янги ариза
    //    ёзмайди (фақат эски маълумотдан машина/маршрутни тўлдиради);
    //    тасдиқ/бекор `provider_capabilities`га таъсир қилмасди. Такси
    //    ҳуқуқи — «Такси верификацияси».
    //  • «Код сўровлари»: илова кириши — қурилма боғлаш
    //    (`checkDeviceBinding`); бу «fake SMS» оқими ишлатилмайди, сервер
    //    сўровларни ўзи тасдиқлайди, панелнинг тўғридан-тўғри ёзуви эса
    //    rules'да рад этиларди.
    // Учта такси бўлими иловадаги номлар билан (эга, 2026-10-08): модул
    // «Ҳудудлар ва хизматлар»да ёпиқ (`hidden`) бўлса ҳам сайдбарда туради —
    // бўлим фақат роль бўйича фильтрланади (`visibleFor`), модул ҳолатига
    // боғланмайди.
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Такси верификацияси',
      icon: Icons.verified_user_outlined,
      description: 'Starter → verification_required → verified (D-TAXI-4)',
    ),
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Маҳаллий такси',
      icon: Icons.local_taxi,
      description: 'Нарх: бошланғич, км, коэффициент',
    ),
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Маршрут такси',
      icon: Icons.directions_bus,
      description: 'Ҳайдовчилар ва сафарлар',
    ),
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Dispatch history',
      icon: Icons.timeline,
      description: 'Маршрут навбат тарихи',
    ),
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Шаҳарлараро такси',
      icon: Icons.connecting_airports,
      description: 'Intercity haydovchilar va bronlar',
    ),
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'EV зарядлаш',
      icon: Icons.ev_station_outlined,
      description: 'Report qilingan zaryadlash nuqtalari moderatsiyasi',
    ),
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Мой каталоги',
      icon: Icons.opacity,
      description: 'Мой/фильтр · нарх · расм',
      access: _SectionAccess.opsAndFinance,
    ),
    // AVA Сервис маркази — ҳар туман учун (эга 2026-11-03): «Менинг машинам» ва «Мой алмаштириш»да.
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'AVA Сервис марказлари',
      icon: Icons.build_circle,
      description: 'Ҳар туман: манзил · харитада жой · телефон',
      access: _SectionAccess.opsAndFinance,
    ),
    // Автомобил суғуртаси (эга 2026-11-28): агент аризалари, сервис ҳисоботи, нарх жадвали, созламалар.
    // Сервер рухсати: агент — admin/superadmin ёки agentPhones; ҳисобот — reporterPhones; созлама — admin.
    _AdminSection(
      group: 'Такси ва транспорт',
      label: 'Автомобил суғуртаси',
      icon: Icons.shield_outlined,
      description: 'Аризалар · полис юклаш · сервис ҳисоботи · нархлар · рағбат',
      access: _SectionAccess.opsAndFinance,
    ),

    // ── Бозорлар ва эълонлар ────────────────────────────────────────
    // «Аҳоли бозори» (аввал «Онлайн бозор», тавсифи «Арзон маҳсулот») —
    // иловадаги ном билан бир хил (`cheap_product` эълонлари); эга қарори
    // 2026-10-08: номи ўзгарди ва «Улгуржи бозор» тепасида.
    // «Бозорлар» 2b (эга 2026-11-15): олдиндан модерация — барча бозорлардаги `pending` эълонлар бир жойда.
    // Сервер `adminModerateListing` — фақат admin/superadmin, шунинг учун `users`.
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Эълонлар модерацияси',
      icon: Icons.fact_check_outlined,
      description: 'Аралаш/дўкон, Улгуржи, Хитой, Уй-жой, эски эълонлар — тасдиқлаш ёки рад этиш',
      access: _SectionAccess.users,
    ),
    // Карточка белгиси (эга 2026-11-19): «−N%» сўровлари. Сервер dminModeratePromo — admin/superadmin.
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Чегирмалар модерацияси',
      icon: Icons.local_offer_outlined,
      description: 'Сотувчи сўраган «−N%» белгиларини тасдиқлаш ёки рад этиш',
      access: _SectionAccess.users,
    ),
    // «Бозорлар» STAGE 11 (эга 2026-11-16): йирик техника — етказиш нархини админ ёки курьер белгилайди.
    // Сервер `respondDeliveryQuote` — admin/superadmin (ёки тасдиқланган курьер), шунинг учун `users`.
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Етказиш нархи сўровлари',
      icon: Icons.local_shipping_outlined,
      description: 'Йирик маиший техника: харидор сўрови → етказиш нархини юбориш',
      access: _SectionAccess.users,
    ),
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Аралаш бозор',
      icon: Icons.storefront_outlined,
      description: 'Аралаш бозор эълонлари — модерация ва шикоятлар',
    ),
    // «AVA дўкони» алоҳида бўлими ОЛИБ ТАШЛАНДИ (2026-10-07): иловада AVA
    // дўкони тўлиқ Улгуржига ўтган (эга қарори 2026-10-06), энди админда
    // ҳам AVA товарлари каталоги «Улгуржи бозор»нинг биринчи табида.
    // Хитой бозори эса — иловадаги каби алоҳида бўлим: аввал унинг
    // маҳсулотлари «Улгуржи бозор» ичида аралаш чиқарди.
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Улгуржи бозор',
      icon: Icons.warehouse_outlined,
      description: 'AVA товарлари, сотувчилар ва улгуржи маҳсулотлар',
    ),
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Хитой бозори',
      icon: Icons.local_shipping_outlined,
      description: 'Хитой бозори маҳсулотлари модерацияси',
    ),
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      // Ном — иловадаги иккита доира («Эълонлар» ва «Хизматлар», иккаласи
      // ҳам `jobs` модули) билан бир хил (эга, 2026-10-08; аввал «ИШ ЭЪЛОН»).
      label: 'Эълонлар ва хизматлар',
      icon: Icons.work_history,
      description: 'Эълонлар ва хизматлар — модерация',
    ),
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      // Ном — иловадаги модул номи билан бир хил (эга, 2026-10-08:
      // «Риэлторлик кластери» → «Кўчмас мулк кластери»; 2026-11-15: → «Уй-жой бозори»).
      label: 'Уй-жой бозори',
      icon: Icons.apartment_outlined,
      description: 'Объект эълонлари — тасдиқлаш, блоклаш, ўчириш',
    ),
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Бизнес харитаси',
      icon: Icons.add_business_outlined,
      description: 'Эгалар қўшган объектлар — таҳрирлаш ва ўчириш',
    ),
    // Эга қарори 2026-11-28: «Тасдиқланган ишлаб чиқарувчи» — АВТО/ҚЎЛДА + тасдиқ рўйхати, AVA'га таъминотчилар.
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Ишлаб чиқарувчилар',
      icon: Icons.factory_outlined,
      description: 'Заводларни тасдиқлаш (авто/қўлда), AVA\'га таъминотчи бўлишга тайёрлар',
    ),
    // Эга қарори 2026-11-28: «Ўқув марказлари ва репетиторлар» — админ ФАҚАТ фаоллаштиради/яширади (тўловга қараб).
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Репетиторлар',
      icon: Icons.co_present_outlined,
      description: 'Ўқитувчи карточкасини фаоллаштириш ёки вақтинча яшириш (хизмат ҳақи бўйича)',
    ),
    // Эга қарори 2026-10-25: битта сотувчининг онлайн дўкони, йўналишлари ва маҳсулотлари — блоклаш/очиш бир жойда.
    _AdminSection(
      group: 'Бозорлар ва эълонлар',
      label: 'Онлайн дўконлар',
      icon: Icons.store_mall_directory_outlined,
      description: 'Дўкон, йўналиш ва маҳсулотни блоклаш ёки очиш',
    ),
    // «Сотиш аризалари» ёрлиғи яширилди (1-босқич, 2026-09-24): СОТИНГ
    // модулига фойдаланувчи томонидан кириш йўли ёпилди, янги ариза
    // келмайди. Экраннинг ўзи ва CF/rules тегилмаган — эски
    // `sell_submissions` ёзувлари жойида; керак бўлса шу қатор
    // қайтарилса, панел яна очилади.

    // ── AVAGram ва танишув ──────────────────────────────────────────
    _AdminSection(
      group: 'AVAGram ва танишув',
      label: 'AVAGram',
      icon: Icons.play_circle_outline,
      description: 'Видео клиплар модерацияси',
    ),
    _AdminSection(
      group: 'AVAGram ва танишув',
      label: 'AVAGram реклама нархи',
      icon: Icons.price_change_outlined,
      description: 'Реклама ва эълонлар тарифлари (7/15/30 кун)',
    ),
    // Эга 2026-11-30: «барчасини битта экранда» — тепа банер, карусел банерлар ва админ матнлари (аввалги
    // «Тепа банер рекламаси», «Бош экран банер рекламаси», «Бегущая строка») битта бўлимда.
    _AdminSection(
      group: 'AVAGram ва танишув',
      label: 'Бош экран рекламаси',
      icon: Icons.view_carousel_outlined,
      description: 'Илова юкланишидаги, тепа ва пастдаги банерлар (модерация, тариф) ва админ матнлари',
    ),
    _AdminSection(
      group: 'AVAGram ва танишув',
      label: '❤️ Танишув',
      icon: Icons.favorite,
      description: 'Профил модерацияси ва шикоятлар',
    ),

    // ── Алоқа ───────────────────────────────────────────────────────
    _AdminSection(
      group: 'Алоқа',
      label: 'Чат қўллaб-қуввaтлaш',
      icon: Icons.support_agent,
      description: 'Support чатлaри',
    ),
    _AdminSection(
      group: 'Алоқа',
      label: 'Хабарлaр',
      icon: Icons.campaign,
      description: 'Promo va yangilik yuborish',
    ),
    _AdminSection(
      group: 'Алоқа',
      label: 'Splash soʻzlari',
      icon: Icons.branding_watermark_outlined,
      description: 'Ilova ochilish animatsiyasi matnlari',
    ),

    // ── Фойдаланувчилар ва созламалар ───────────────────────────────
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Фойдаланувчилар',
      icon: Icons.people_alt_outlined,
      description: 'Телефон, туғилган кун, қурилмалар',
      access: _SectionAccess.users,
    ),
    // Эга 2026-11-28: авто-тасдиқ ўчирилди — «Эски телефоним йўқ» сўровлари шу ерда.
    // Сервер `adminDecideDeviceApproval` — admin/superadmin (админ рақами — фақат superadmin).
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Қурилма тасдиқлари',
      icon: Icons.phonelink_lock,
      description: 'Эски телефони йўқларнинг янги қурилмасини тасдиқлаш ёки рад этиш',
      access: _SectionAccess.users,
    ),
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Туғилган кун',
      icon: Icons.cake_outlined,
      description: 'Туғилган кун бонуси ва сўровлар',
    ),
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Birthday bonus',
      icon: Icons.card_giftcard,
      description: 'Йиллик туғилган кун бонуси',
    ),
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Ҳудудлар ва хизматлар',
      icon: Icons.map_outlined,
      description: 'MFY boʻyicha modul mavjudligi (config-driven)',
    ),
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Талаб ядроси',
      icon: Icons.hub_outlined,
      description: 'Ҳудуд бўйича ёқиш (Ўчиқ / Shadow / Push) ва push чегараси',
      // Серверда ёзиш фақат admin/superadmin (`adminSetCoreConfig`): dispatcher
      // бўлимни очса, ҳар амали рад этилар эди.
      access: _SectionAccess.users,
    ),
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Risk review',
      icon: Icons.security,
      description: 'Хавфли сигналлар',
      access: _SectionAccess.superOnly,
    ),
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Аномалия созламалари',
      icon: Icons.settings,
      description: 'Чеги ва чиқим лимитлари',
      access: _SectionAccess.superOnly,
    ),
    // AVA SYSTEM GUARD 3.3 «минимал Guard» (эга 2026-12-06): кунлик ресурс сарфи ва ойлик харажат.
    // Эга 2026-12-25 «ҳа»: admin/superadmin ЁКИ эга рақами (`kOpsReportOwnerPhones`, роли қандай бўлса ҳам) —
    // сервер `getOpsCostReport` ҳам шундай; бўлим рухсати (grant) билан очилмайди.
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Харажатлар ҳисоботи',
      icon: Icons.query_stats,
      description: 'Кунлик ресурс сарфи (меъёр билан), ойлик харажат ва бюджет',
      access: _SectionAccess.ownerPhoneOrAdmin,
    ),
    // AVA AI агенти (эга 2026-12-15, С7): модел, агент босқичи, синовчилар, пилот туманлар, кунлик бюджет,
    // нарх қидириш ва лимитлар. Ёзиш — `assistantAdminUpdateSettings` callable (admin/superadmin).
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'AVA AI',
      icon: Icons.smart_toy_outlined,
      description: 'Модел, агент босқичи, синовчилар, кунлик бюджет ва лимитлар',
      access: _SectionAccess.users,
    ),
    // «AVA ёрдамчиси» (эга 2026-12-23): луғатда топилмаган сўзлар (фақат сўз). Сервер `adminListRobotUnknownWords` /
    // `adminDismissRobotUnknownWord` — фақат админ.
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Робот: топилмаган сўзлар',
      icon: Icons.manage_search,
      description: 'Ёрдамчи тушунмаган сўзлар — неча марта ва охирги марта',
      access: _SectionAccess.users,
    ),
    // Оила тармоғи (эга 2026-12-25, §17в): оилавий хабарлар кунлик чегараси ва альбом расмлари чегаралари. Фақат
    // `limits` — босқичлар бу ерда эмас. Сервер `adminGet/SetFamilyNetworkSettings` — admin + superadmin.
    _AdminSection(
      group: 'Фойдаланувчилар ва созламалар',
      label: 'Оила тармоғи: чегаралар',
      icon: Icons.family_restroom,
      description: 'Оилавий хабарлар кунлик чегараси ва альбом расмлари чегаралари',
      access: _SectionAccess.users,
    ),

    // ── Молия ───────────────────────────────────────────────────────
    _AdminSection(
      group: 'Молия',
      label: 'Молия',
      icon: Icons.account_balance_wallet,
      description: 'Payout ва тушум',
      access: _SectionAccess.finance,
    ),
    _AdminSection(
      group: 'Молия',
      label: 'Finance Center',
      icon: Icons.account_balance,
      description: 'Settlement Ledger — float, settlement, журнал',
      access: _SectionAccess.finance,
    ),
    // Рағбат дастурлари (эга 2026-11-02): аёллар / машина — AVA дўкони учун. Сервер рухсати ҳам
    // admin + superadmin (`incentives.js` ADMIN_ROLES) — шунинг учун `users` даражаси.
    _AdminSection(
      group: 'Молия',
      label: 'AVA бонус',
      icon: Icons.card_giftcard,
      description: 'Аёллар, машина эгалари, қариндошлар бонуси · вилоят бюджети (эга 2026-11-30)',
      access: _SectionAccess.users,
    ),
  ];

  Future<void> _logout() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ҳисоб'),
        content: const Text('Чиқишни тaсдиқлaйcизми?'),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(ctx, 'pin'),
            icon: const Icon(Icons.lock_reset, size: 18),
            label: const Text('PIN\'ни алмаштириш'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Бекор'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'logout'),
            child: const Text('Чиқиш', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'pin') {
      await showChangePinDialog(context);
    } else if (choice == 'logout') {
      await context.read<AdminAuthService>().logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuthService>();
    if (_grantsBoundTo != auth.phone) {
      // `bind` листенерларни чақиради — build ичида эмас, кадрдан кейин.
      _grantsBoundTo = auth.phone;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _grants.bind(auth.phone);
      });
    }
    final visible = _visibleSections(auth);
    final safeIndex = _visibleIndexFor(_selectedIndex, visible.length);
    if (safeIndex != _selectedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _selectedIndex = safeIndex);
      });
    }

    final media = MediaQuery.of(context);
    final isWide = media.size.width > 1100;
    final isMedium = media.size.width > 700;
    // Телефон drawer — тўлиқ матн; планшет rail (701–1100) — compact иконка.
    final sidebarCompact = isMedium && !isWide;

    final sidebar = _Sidebar(
      sections: visible,
      selectedIndex: safeIndex,
      onSelect: (i) {
        setState(() => _selectedIndex = i);
        if (!isMedium && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      onLogout: _logout,
      compact: sidebarCompact,
    );

    return ChangeNotifierProvider<AdminSectionGrantsService>.value(
      value: _grants,
      child: Scaffold(
      backgroundColor: AppColors.scaffold,
      drawer: isMedium ? null : Drawer(child: sidebar),
      body: Row(children: [
        if (isMedium)
          SizedBox(width: isWide ? 240 : 92, child: sidebar),
        Expanded(
          child: _body(visible, safeIndex),
        ),
      ]),
      appBar: isMedium
          ? null
          : AppBar(
              // Эга 2026-11-29 «Б»: тепа қатор мавзудан — оқ, тўқ матн.
              title: Text(
                visible[safeIndex].label,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.home_outlined),
                  tooltip: 'Foydalanuvchi ilovasiga',
                  onPressed: () {
                    html.window.location.href = '/';
                  },
                ),
              ],
            ),
      ),
    );
  }

  Widget _body(List<_AdminSection> visible, int index) {
    final section = visible[index];
    final rawIndex = _sections.indexOf(section);
    if (rawIndex < 0) {
      return const Center(child: Text('Bo\'lim topilmadi'));
    }
    final cached = _pageCache[rawIndex];
    if (cached != null) return cached;
    final built = _buildSection(section);
    _pageCache[rawIndex] = built;
    return built;
  }

  Widget _buildSection(_AdminSection section) {
    if (section.label == 'Monitoring Center') {
      return const MonitoringCenterScreen(embedded: true);
    }
    if (section.label == 'Хабарлaр') {
      return const AdminNewsListScreen();
    }
    if (section.label == 'Ҳудудлар ва хизматлар') {
      return const ServiceConfigAdminScreen();
    }
    if (section.label == 'Талаб ядроси') {
      return const DemandCoreAdminScreen();
    }
    if (section.label == 'Splash soʻzlari') {
      return const SplashTaglinesScreen();
    }
    if (section.label == 'Буюртма хабар') {
      return const AdminOrderNewsListScreen();
    }
    if (section.label == 'Эълонлар ва хизматлар') {
      return const JobsModerationScreen();
    }
    if (section.label == 'Эълонлар модерацияси') {
      return const ListingModerationScreen();
    }
    if (section.label == 'Чегирмалар модерацияси') {
      return const PromoModerationScreen();
    }
    if (section.label == 'Етказиш нархи сўровлари') {
      return const DeliveryQuotesAdminScreen();
    }
    if (section.label == 'Аралаш бозор') {
      return const MarketModerationScreen();
    }
    if (section.label == 'Улгуржи бозор') {
      return const WholesaleModerationScreen(
        leadingTab: (
          label: '🏬 AVA товарлари',
          child: PlatformProductsAdminScreen(),
        ),
        trailingTab: (
          label: '🧮 Буюртмалар',
          child: WholesaleOrdersAdminScreen(),
        ),
      );
    }
    if (section.label == 'Хитой бозори') {
      return const WholesaleModerationScreen(
        market: WholesaleProduct.marketChina,
        leadingTab: (
          label: '📨 Сўровлар',
          child: ChinaInquiriesAdminScreen(),
        ),
      );
    }
    if (section.label == 'EV зарядлаш') {
      return const EvStationModerationScreen();
    }
    if (section.label == 'Уй-жой бозори') {
      return const RealtyModerationScreen();
    }
    if (section.label == 'Бизнес харитаси') {
      return const BusinessAdminScreen();
    }
    if (section.label == 'Ишлаб чиқарувчилар') {
      return const ProducerVerificationAdminScreen();
    }
    if (section.label == 'Онлайн дўконлар') {
      return const ShopAdminScreen();
    }
    if (section.label == 'AVA Logistics') {
      return const LogisticsAdminScreen();
    }
    if (section.label == 'Курьер вазифалари') {
      return const CourierTasksAdminScreen();
    }
    if (section.label == 'Мижоз тасдиғи') {
      return const CustomerConfirmAdminScreen();
    }
    if (section.label == 'Етказилмади — қарор') {
      return const DeliveryFailedAdminScreen();
    }
    if (section.label == 'Кафе-ресторанлар') {
      return const RestaurantsAdminScreen();
    }
    if (section.label == 'Бозор буюртмалари') {
      return const BusinessOrdersAdminScreen();
    }
    if (section.label == 'AVA Супермаркет') {
      return const SupermarketAdminScreen();
    }
    if (section.label == 'Байрам саватчаси') {
      return const HolidayAdminScreen();
    }
    if (section.label == 'AVAGram') {
      return const TvClipsModerationScreen();
    }
    if (section.label == 'AVAGram реклама нархи') {
      return const TvAdPricingAdminScreen();
    }
    if (section.label == 'Бош экран рекламаси') {
      return const HomeAdsAdminScreen();
    }
    if (section.label == '❤️ Танишув') {
      return const DatingModerationScreen();
    }
    if (section.label == 'Сотиш аризалари') {
      return const SellSubmissionsAdminScreen();
    }
    if (section.label == 'Ҳaйдовчи aризалари') {
      return const DriverApplicationsScreen();
    }
    if (section.label == 'Туғилган кун') {
      return const IdentityApprovalsScreen();
    }
    if (section.label == 'Код сўровлари') {
      return const PendingCodesScreen();
    }
    if (section.label == 'Фойдаланувчилар') {
      return const UsersDevicesScreen();
    }
    if (section.label == 'Қурилма тасдиқлари') {
      return const DeviceApprovalsScreen();
    }
    if (section.label == 'Risk review') {
      return const RiskReviewScreen();
    }
    if (section.label == 'Аномалия созламалари') {
      return const AnomalySettingsScreen();
    }
    if (section.label == 'Харажатлар ҳисоботи') {
      return const OpsCostReportAdminSection();
    }
    if (section.label == 'AVA AI') {
      return const AvaAiAdminSection();
    }
    if (section.label == 'Робот: топилмаган сўзлар') {
      return const RobotUnknownWordsAdminSection();
    }
    if (section.label == 'Оила тармоғи: чегаралар') {
      return const FamilyNetworkLimitsAdminScreen();
    }
    if (section.label == 'Маҳсулoтлaр') {
      return const ProductsManagerScreen();
    }
    if (section.label == 'Мой каталоги') {
      return const OilCatalogAdminScreen();
    }
    if (section.label == 'AVA Сервис марказлари') {
      return const AvaServiceCentersAdminScreen();
    }
    if (section.label == 'Репетиторлар') {
      return const TutorsAdminScreen();
    }
    if (section.label == 'Автомобил суғуртаси') {
      return const CarInsuranceAdminScreen();
    }
    if (section.label == 'AVA бонус') {
      return const AvaBonusAdminScreen();
    }
    if (section.label == 'Харид нархлари') {
      return const ProcurementPricesScreen();
    }
    if (section.label == 'Маҳаллий такси') {
      return const TaxiPriceScreen();
    }
    if (section.label == 'Омбор') {
      return const WarehouseStockScreen();
    }
    if (section.label == 'Молия') {
      return const PayoutManagementScreen();
    }
    if (section.label == 'Finance Center') {
      if (!context.read<AdminAuthService>().isFinanceReader) {
        return const Center(
          child: Text(
            'Finance Center faqat finance/auditor/superadmin uchun.\n'
            'Oddiy admin bu bo\'limga kira olmaydi (SoD).',
            textAlign: TextAlign.center,
          ),
        );
      }
      return const FinanceCenterScreen();
    }
    if (section.label == 'Birthday bonus') {
      return const BirthdayBonusScreen();
    }
    if (section.label == 'Маршрут такси') {
      return const MarshrutAdminScreen();
    }
    if (section.label == 'Dispatch history') {
      return const MarshrutDispatchHistoryScreen();
    }
    if (section.label == 'Шаҳарлараро такси') {
      return const IntercityAdminScreen();
    }
    if (section.label == 'Курьер') {
      return const CourierAdminScreen();
    }
    if (section.label == 'Курьерлар') {
      return const CourierManagementScreen();
    }
    if (section.label == 'Такси верификацияси') {
      return const TaxiVerificationScreen();
    }
    if (section.label == 'Буюртмалар') {
      return const _OrdersSection();
    }
    if (section.label == 'Gilam yuvish') {
      return const CarpetWashAdminScreen();
    }
    if (section.label == 'Sut qabul') {
      return const AgroPickupAdminScreen();
    }
    if (section.label == 'Чат қўллaб-қуввaтлaш') {
      return const ChatSupportScreen();
    }
    return _PlaceholderTab(section: section);
  }
}

class _AdminSection {
  const _AdminSection({
    required this.label,
    required this.icon,
    required this.description,
    this.access = _SectionAccess.ops,
    this.group = '',
    this.grantSection,
  });
  final String label;
  final IconData icon;
  final String description;
  final _SectionAccess access;

  /// Сайдбардаги гуруҳ сарлавҳаси (`''` — сарлавҳасиз).
  final String group;

  /// Админ берадиган бўлим рухсати (`admin_section_grants`) — роли етмаса
  /// ҳам шу рухсат билан кўринади (D-ALL-6). Фақат сервери шу рухсатни
  /// танийдиган бўлимларда қўйилади.
  final String? grantSection;

  bool visibleFor(String role, [bool Function(String section)? hasGrant, String? phoneDigits]) {
    // Эга рақами ёки admin/superadmin (эга 2026-12-25 «ҳа»); бўлим рухсати (grant) очмайди — сервер ҳам шундай.
    if (access == _SectionAccess.ownerPhoneOrAdmin) {
      return opsCostReportVisibleFor(role: role, phone: phoneDigits ?? '');
    }
    final gs = grantSection;
    if (gs != null && hasGrant != null && hasGrant(gs)) return true;
    return _roleAllows(role);
  }

  bool _roleAllows(String role) {
    final r = role.trim().toLowerCase();
    switch (access) {
      // Эга 2026-12-07 (диспетчер доираси «A»): dispatcher — ФАҚАТ `dispatch` (буюртма ва курьер)
      // бўлимларида. Сервер ҳам шундай: `assertAdmin` / rules `isAdmin()` — admin/superadmin;
      // буюртма/курьер — `assertOpsAdmin` / `isOpsAdmin()`.
      case _SectionAccess.dispatch:
        return r == 'admin' || r == 'superadmin' || r == 'dispatcher';
      case _SectionAccess.ops:
        return r == 'admin' || r == 'superadmin';
      case _SectionAccess.finance:
        return r == 'finance' || r == 'auditor' || r == 'superadmin';
      case _SectionAccess.opsAndFinance:
        return r == 'admin' ||
            r == 'superadmin' ||
            r == 'finance' ||
            r == 'auditor';
      case _SectionAccess.users:
        return r == 'admin' || r == 'superadmin';
      case _SectionAccess.superOnly:
        return r == 'superadmin';
      case _SectionAccess.ownerPhoneOrAdmin:
        return r == 'admin' || r == 'superadmin'; // рақам қисми — `visibleFor` (`opsCostReportVisibleFor`)
    }
  }
}

/// `dispatch` — буюртма ва курьер (admin/superadmin/dispatcher); `ops` — admin/superadmin;
/// `ownerPhoneOrAdmin` — эга рақами (`kOpsReportOwnerPhones`, ҳар қандай роль) ёки admin/superadmin, grant
/// ҳисобга олинмайди (эга 2026-12-25 «ҳа»).
enum _SectionAccess { dispatch, ops, finance, opsAndFinance, users, superOnly, ownerPhoneOrAdmin }

/// «Буюртмалар» бўлими (D-ALL-1): биринчи таб — «Барча буюртмалар»
/// (superadmin ёки бўлим рухсати), иккинчи — мавжуд доска (ops роли).
class _OrdersSection extends StatelessWidget {
  const _OrdersSection();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuthService>();
    final grants = context.watch<AdminSectionGrantsService>();
    final canAll = auth.isSuperAdmin || grants.has('all_orders');
    final canBoard = auth.isOpsAdmin;
    if (canAll && !canBoard) return const AdminAllOrdersScreen();
    if (!canAll) return const AdminOrdersScreen(embedded: true);
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Material(
            color: Colors.white,
            child: TabBar(
              labelColor: AppColors.primaryText,
              indicatorColor: AppColors.primaryText,
              unselectedLabelColor: Colors.grey.shade600,
              tabs: const [
                Tab(icon: Icon(Icons.list_alt, size: 18), text: 'Барча буюртмалар'),
                Tab(icon: Icon(Icons.view_kanban_outlined, size: 18), text: 'Доска'),
              ],
            ),
          ),
          const Expanded(
            child: TabBarView(
              physics: NeverScrollableScrollPhysics(),
              children: [
                AdminAllOrdersScreen(),
                AdminOrdersScreen(embedded: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.sections,
    required this.selectedIndex,
    required this.onSelect,
    required this.onLogout,
    required this.compact,
  });

  final List<_AdminSection> sections;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onLogout;
  final bool compact;

  /// Эга 2026-11-29 «Б» («бренд ранг ўқиш жуда ёмон, кўзни толиқтиради»): оқ меню; аввал бутун меню тўқ сариқ эди.
  static const _sidebarBg = AppTheme.adminSidebarBg;
  static const _sidebarBgTop = AppTheme.adminSidebarBg;
  // Оқ фон устида матн/иконка — #171717 alpha билан (const бўлиши учун ARGB литерал).
  static const _labelIdle = Color(0xF0171717); // ~94% onPrimary
  static const _labelSelected = AppTheme.adminSidebarSelectedInk;
  static const _iconIdle = Color(0xD9171717); // ~85% onPrimary
  static const _muted = Color(0xCC171717); // ~80% onPrimary
  static const _divider = Color(0x3D171717); // ~24% onPrimary

  /// Sidebar матн — стандарт (семиз w700/w800 эмас).
  static const _labelSize = 14.0;
  static const _labelWeight = FontWeight.w400;
  static const _labelWeightSelected = FontWeight.w500;
  static const _metaSize = 12.0;
  static const _metaWeight = FontWeight.w400;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuthService>();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_sidebarBgTop, _sidebarBg],
        ),
        border: Border(right: BorderSide(color: Color(0xFFE7E1D6))),
      ),
      child: Column(children: [
        _header(compact),
        const Divider(color: _divider, height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            // Гуруҳ сарлавҳаси — роль бўйича фильтрланган рўйхатдан; индекс
            // кўринадиган рўйхатники (танлов аввалгидек).
            children: [
              for (final row in groupedRows(
                  [for (final s in sections) s.group]))
                if (row.isHeader)
                  KeyedSubtree(
                    key: ValueKey('grp_${row.group}'),
                    child: _groupHeader(row.group),
                  )
                else
                  KeyedSubtree(
                    key: ValueKey('nav_${sections[row.index].label}'),
                    child: _sidebarItem(
                      context,
                      sections[row.index],
                      row.index == selectedIndex,
                      () => onSelect(row.index),
                    ),
                  ),
            ],
          ),
        ),
        const Divider(color: _divider, height: 1),
        if (kIsWeb) _publicAppLinkTile(context, compact),
        _userTile(auth),
      ]),
    );
  }

  Widget _header(bool compact) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: Row(children: [
        const Icon(Icons.admin_panel_settings,
            color: AppColors.onPrimary, size: 28),
        if (!compact) ...[
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('AVA',
                    style: TextStyle(
                        color: AppColors.onPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500)),
                Text('Admin Panel',
                    style: TextStyle(
                        color: Color(0xB3171717), // ~70% onPrimary
                        fontSize: 11,
                        fontWeight: FontWeight.w400)),
              ],
            ),
          ),
        ],
      ]),
    );
  }

  /// Гуруҳ сарлавҳаси; тор (иконка) режимда — фақат ажратувчи чизиқ.
  Widget _groupHeader(String group) {
    if (compact) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        child: Divider(color: _divider, height: 1),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 14, 12, 4),
      child: Text(
        group.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: _muted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  static const _tabAnim = Duration(milliseconds: 280);
  static const _tabCurve = Curves.easeOutCubic;

  Widget _sidebarItem(
    BuildContext context,
    _AdminSection s,
    bool selected,
    VoidCallback onTap,
  ) {
    final badgeStream = _badgeCountStream(context, s.label);
    final iconColor = selected ? _labelSelected : _iconIdle;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: _tabAnim,
            curve: _tabCurve,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: selected
                  ? AppTheme.adminSidebarSelectedBg
                  : Colors.transparent,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  if (selected)
                    Positioned(
                      left: 0,
                      top: 6,
                      bottom: 6,
                      child: Container(
                        width: 3,
                        decoration: BoxDecoration(
                          color: AvaLight.brand,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  AnimatedContainer(
                    duration: _tabAnim,
                    curve: _tabCurve,
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? (selected ? 6 : 0) : 14,
                      vertical: selected ? 12 : 9,
                    ),
                    child: AnimatedSize(
                      duration: _tabAnim,
                      curve: _tabCurve,
                      alignment: Alignment.topCenter,
                      child: compact
                          ? _compactTabBody(
                              s, selected, iconColor, badgeStream)
                          : _expandedTabBody(
                              s, selected, iconColor, badgeStream),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _compactTabBody(
    _AdminSection s,
    bool selected,
    Color iconColor,
    Stream<int>? badgeStream,
  ) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              duration: _tabAnim,
              curve: _tabCurve,
              scale: selected ? 1.12 : 1.0,
              child: Icon(s.icon, color: iconColor, size: selected ? 24 : 22),
            ),
            if (selected) ...[
              const SizedBox(height: 6),
              Text(
                s.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _labelSelected,
                  fontSize: 11,
                  fontWeight: _labelWeightSelected,
                  height: 1.15,
                ),
              ),
            ],
          ],
        ),
        if (badgeStream != null)
          Positioned(
            right: 0,
            top: -2,
            child: _sidebarBadge(stream: badgeStream),
          ),
      ],
    );
  }

  Widget _expandedTabBody(
    _AdminSection s,
    bool selected,
    Color iconColor,
    Stream<int>? badgeStream,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: selected ? 2 : 0),
          child: AnimatedScale(
            duration: _tabAnim,
            curve: _tabCurve,
            scale: selected ? 1.08 : 1.0,
            child: Icon(s.icon, color: iconColor, size: selected ? 22 : 20),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.label,
                style: TextStyle(
                  color: selected ? _labelSelected : _labelIdle,
                  fontSize: _labelSize,
                  fontWeight:
                      selected ? _labelWeightSelected : _labelWeight,
                  height: 1.25,
                ),
              ),
              if (selected) ...[
                const SizedBox(height: 3),
                Text(
                  s.description,
                  style: const TextStyle(
                    color: _muted,
                    fontSize: _metaSize,
                    height: 1.3,
                    fontWeight: _metaWeight,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (badgeStream != null) ...[
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _sidebarBadge(stream: badgeStream),
          ),
        ],
      ],
    );
  }

  Stream<int>? _badgeCountStream(BuildContext context, String label) {
    final db = FirebaseFirestore.instance;
    switch (label) {
      // Олиб ташланган «Овқат» буюртмалари (`type:'food'`) доскада йўқ —
      // нишон ҳам уларни санамайди.
      case 'Буюртмалар':
        // Бўлим рухсати билан кирган (масалан finance) ходимда доска йўқ —
        // `orders` ўқиш `isStaff()` рад этади; нишон ҳам йўқ.
        if (!context.read<AdminAuthService>().isOpsAdmin) return null;
        return db
            .collection('orders')
            .where('status', isEqualTo: 'new')
            .snapshots()
            .map((s) => s.docs.where((d) => d.data()['type'] != 'food').length);
      case 'Gilam yuvish':
        return db
            .collection('carpet_wash_orders')
            .where('status', isEqualTo: 'new')
            .snapshots()
            .map((s) => s.docs.length);
      case 'Sut qabul':
        return db
            .collection('agro_pickup_orders')
            .where('productType', isEqualTo: 'milk')
            .where('status', isEqualTo: 'new')
            .snapshots()
            .map((s) => s.docs.length);
      case 'Курьер':
        return db
            .collection('orders')
            .where('status', isEqualTo: 'ready')
            .snapshots()
            .map((s) => s.docs.where((d) => d.data()['type'] != 'food').length);
      // Нишон экран КЎРСАТАДИГАН турларнигина санайди (`JobAd.jobsBoardTypes`
      // — экран ҳам шу рўйхат билан филтрлайди). Аввал бўш ва `announcement`
      // турлари ҳам саналарди, экранда эса улар йўқ эди: нишон ҳеч қачон
      // нолга тушмасди. Сўров ҳам чекланган (аввал ҚАНЧА кутаётган эълон
      // бўлса — бозор эълонлари ҳам — ҳаммасини ўқирди). Индекс: ads
      // (type, status) — мавжуд.
      case 'Эълонлар ва хизматлар':
        return db
            .collection('ads')
            .where('status', isEqualTo: 'pending')
            .where('type', whereIn: JobAd.jobsBoardTypes)
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      // Фақат дўкон товарлари (`tv_shop_items`): Улгуржи/Хитой/Уй-жой/эски эълонлар ўз бўлимлари нишонида
      // аллақачон саналади. Битта майдонли сўров — автоматик индекс.
      case 'Эълонлар модерацияси':
        return db
            .collection('tv_shop_items')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Аралаш бозор':
        return db
            .collection('ads')
            .where('type', isEqualTo: 'cheap_product')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      case 'EV зарядлаш':
        return db
            .collection('ev_charging_stations')
            .where('reportCount', isGreaterThan: 0)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Уй-жой бозори':
        return db
            .collection('realty_listings')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      // Сотувчилар рўйхати иккала бозорга битта — кутаётган сотувчилар
      // фақат «Улгуржи бозор» нишонида (икки марта саналмасин).
      // Маҳсулотлар эса бозори бўйича ажратилади (аввал кутаётган
      // маҳсулот нишонда умуман саналмасди).
      case 'Улгуржи бозор':
        return sumCountStreams([
          db
              .collection('wholesale_sellers')
              .where('approvalStatus', isEqualTo: 'pending')
              .snapshots()
              .map((s) => s.docs.length),
          _pendingWholesaleProducts(db, WholesaleProduct.marketWholesale),
        ]);
      case 'Хитой бозори':
        return _pendingWholesaleProducts(db, WholesaleProduct.marketChina);
      case '❤️ Танишув':
        return db
            .collection('dating_profiles')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      case 'AVAGram':
        return db
            .collection('tv_clips')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Хабарлaр':
        return context.read<NewsRepository>().watchAdminUnreadCount(
              orderOnly: false,
              readListenable: context.read<AdminNewsReadService>(),
              lastSeenAt: () =>
                  context.read<AdminNewsReadService>().lastGeneralSeen,
            );
      case 'Буюртма хабар':
        return context.read<NewsRepository>().watchAdminUnreadCount(
              orderOnly: true,
              readListenable: context.read<AdminNewsReadService>(),
              lastSeenAt: () =>
                  context.read<AdminNewsReadService>().lastOrderSeen,
            );
      case 'Сотиш аризалари':
        return db
            .collection('sell_submissions')
            .where('status', isEqualTo: 'pending')
            .snapshots()
            .map((s) => s.docs.length);
      case 'Ҳaйдовчи aризалари':
        return db
            .collection('driver_requests')
            .where('status', isEqualTo: 'pending')
            .limit(500)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Туғилган кун':
        return db
            .collection('birthdate_change_requests')
            .where('status', isEqualTo: 'pending')
            .snapshots()
            .map((s) => s.docs.length);
      case 'Код сўровлари':
        return db
            .collection('pending_codes')
            .where('status', isEqualTo: 'pending')
            .snapshots()
            .map((s) => s.docs.length);
      // Rules: `device_transfer_requests` — admin ўқийди (isAdmin()).
      case 'Қурилма тасдиқлари':
        return db
            .collection('device_transfer_requests')
            .where('channel', isEqualTo: 'admin_review')
            .where('status', isEqualTo: 'pending')
            .limit(100)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Маршрут такси':
        return db
            .collection('trips')
            .where('taxiType', isEqualTo: 'marshrut')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      // `intercity_orders` деган коллекция йўқ (ҳеч ким ёзмайди, rules'да
      // ҳам йўқ — сўров permission-denied, нишон доим 0 эди). Бронлар
      // `intercity_bookings`да; ҳайдовчи тасдиғини кутаётганлари `pending`
      // (`intercityCreateBooking`).
      case 'Шаҳарлараро такси':
        return db
            .collection('intercity_bookings')
            .where('status', isEqualTo: 'pending')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      // «Фойдаланувчилар» экрани risk маълумотини кўрсатмайди — нишон
      // йўқ. Risk ҳодисалари `status: 'open'` билан ёзилади ва
      // `resolved` бўлади (`UserRepository`, `detectAnomaly`); `reviewed`
      // майдонини ҳеч ким ёзмагани учун аввалги сўров доим 0 берарди.
      case 'Risk review':
        return db
            .collection('risk_events')
            .where('status', isEqualTo: 'open')
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Молия':
        return db
            .collection('payout_requests')
            .where('status', isEqualTo: 'pending')
            .snapshots()
            .map((s) => s.docs.length);
      case 'Dispatch history':
        return db
            .collection('trips')
            .where('taxiType', isEqualTo: 'marshrut')
            .where('status', whereIn: ['pending', 'accepted'])
            .limit(200)
            .snapshots()
            .map((s) => s.docs.length);
      case 'Чат қўллaб-қуввaтлaш':
        // Илова мижоз ўқиганда ҳам `lastFromAdmin: false` ёзади — жавоб
        // берилган чатлар ҳам саналарди. `awaitingAdmin`ни сервер ёзади
        // (сўнгги оддий хабар мижозданми); майдони йўқ эски чатлар —
        // аввалги қоида бўйича. Иккала тўплам кесишмайди (аудит O-5).
        // Админ АРХИВГА олган чат (янги фаоллик бўлмаса) badge'га кирмайди — рўйхатда ҳам кўринмайди.
        return sumCountStreams([
          db
              .collection('support_chats')
              .where('awaitingAdmin', isEqualTo: true)
              .snapshots()
              .map((s) =>
                  s.docs.where((d) => !isSupportChatArchived(d.data())).length),
          db
              .collection('support_chats')
              .where('lastFromAdmin', isEqualTo: false)
              .snapshots()
              .map((s) => s.docs
                  .where((d) => !d.data().containsKey('awaitingAdmin'))
                  .where((d) => !isSupportChatArchived(d.data()))
                  .length),
        ]);
      default:
        return null;
    }
  }

  /// [market] бозорида тасдиқ кутаётган маҳсулотлар сони. Бозор филтри
  /// клиентда: эски ёзувларда `market` майдони йўқ (улар — Улгуржи).
  Stream<int> _pendingWholesaleProducts(FirebaseFirestore db, String market) {
    return db
        .collection('wholesale_products')
        .where('status', isEqualTo: WholesaleProduct.statusPending)
        .limit(200)
        .snapshots()
        .map((s) => WholesaleProductsRepository.filterByMarket(
              s.docs.map(WholesaleProduct.fromFirestore),
              market,
            ).length);
  }

  Widget _sidebarBadge({required Stream<int> stream}) {
    return StreamBuilder<int>(
      stream: stream,
      builder: (context, snap) {
        final count = snap.data ?? 0;
        if (count <= 0) return const SizedBox.shrink();
        final text = count > 99 ? '99+' : '$count';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.red.shade600,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white24),
          ),
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      },
    );
  }

  Widget _userTile(AdminAuthService auth) {
    return InkWell(
      onTap: onLogout,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: AvaLight.brandSoft,
            child: Text(
                (auth.displayName?.isNotEmpty == true
                        ? auth.displayName!.substring(0, 1)
                        : '👤')
                    .toUpperCase(),
                style: const TextStyle(
                    color: AppColors.onPrimary, fontWeight: FontWeight.w500)),
          ),
          if (!compact) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      auth.displayName?.isNotEmpty == true
                          ? auth.displayName!
                          : 'Админ',
                      style: const TextStyle(
                          color: AppColors.onPrimary,
                          fontSize: _metaSize,
                          fontWeight: _labelWeightSelected),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${auth.roleDisplayLabel}'
                      '${auth.phone != null && auth.phone!.isNotEmpty ? ' · ${auth.phone}' : ''}',
                      style: const TextStyle(
                          color: _muted,
                          fontSize: 11,
                          fontWeight: _metaWeight),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ]),
            ),
            const Icon(Icons.logout, color: _muted, size: 18),
          ],
        ]),
      ),
    );
  }

  /// Бир хостда фойдаланувчи web (`/`)га қайтиш.
  Widget _publicAppLinkTile(BuildContext context, bool compact) {
    final tile = InkWell(
      onTap: () {
        final navigated = navigateSameOriginPath('/');
        if (!navigated && context.mounted && kDebugMode) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 12),
              backgroundColor: Colors.orange.shade900,
              content: const Text(
                'Админ ҳозир "/" да ochilgan (локал debug). Фойдаланувчи '
                'иловасини ochиш учун: \n'
                '• `flutter run ... main_admin.dart --base-href /admin/` '
                '(ёки hosting шаклида `/admin/`):\n'
                '• ёки алоҳида портада user ва '
                '`--dart-define=USER_DEV_URL=...` қўшинг.\n'
                'Тафсилот — терминалда `[navigateSameOriginPath]`.',
              ),
            ),
          );
        }
      },
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: compact ? 6 : 14, vertical: compact ? 8 : 10),
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.home_outlined,
                      color: Color(0xB3171717), size: 22), // ~70% onPrimary
                  const SizedBox(height: 4),
                  Text(
                    'Фойдалан.',
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.onPrimary.withValues(alpha: 0.85),
                      fontSize: 9,
                      fontWeight: _labelWeight,
                      height: 1.05,
                    ),
                  ),
                ],
              )
            : const Row(children: [
                Icon(Icons.home_outlined,
                    color: Color(0xB3171717), size: 20), // ~70% onPrimary
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Фойдаланувчи иловаси',
                    style: TextStyle(
                      color: Color(0xB3171717), // ~70% onPrimary
                      fontSize: _metaSize,
                      fontWeight: _labelWeight,
                    ),
                  ),
                ),
                Icon(Icons.open_in_new,
                    color: Color(0x61171717), size: 14), // ~38% onPrimary
              ]),
      ),
    );

    return Tooltip(
      message: 'Фойдаланувчи иловасига ўтиш (асосий саҳифа /)',
      preferBelow: false,
      child: Semantics(
        button: true,
        label: 'Фойдаланувчи иловасига ўтиш',
        child: tile,
      ),
    );
  }
}

class _PlaceholderTab extends StatelessWidget {
  const _PlaceholderTab({required this.section});
  final _AdminSection section;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              color: Colors.orange.shade50,
              shape: BoxShape.circle,
            ),
            child: Icon(section.icon, size: 48, color: Colors.orange.shade600),
          ),
          const SizedBox(height: 20),
          Text(section.label,
              style:
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(section.description,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 14)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.orange.shade100,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              '🚧 Кейинги Phase\'дa ясaймиз',
              style: TextStyle(
                  color: AppColors.primaryText, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
