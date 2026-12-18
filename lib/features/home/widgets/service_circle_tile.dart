import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/theme/ava_tokens.dart';
import '../home_module_gate.dart';
import 'service_spotlight_item.dart';

/// OLX бош экранидаги «Разделы на сервисе OLX» катаги услуби.
///
/// olx.uz дан 2026-09-26 да ЖОНЛИ ўлчанган (DOM, мобил 375px):
///   • расм доираси — **88×88** (бизда 20% кичик, қаранг [circleSize]);
///   • катак баландлиги — **156** (бизда 136, доирага мос);
///   • ёрлиқ — **16px / w600 / rgb(2,40,44)**, қатор баландлиги 20, марказда;
///   • рамка ЙЎҚ, соя ЙЎҚ, градиент ЙЎҚ, бурчак радиуси ЙЎҚ.
///
/// OLX'да доиранинг ранги расмнинг ичига сингдирилган (битта PNG). Бизда
/// хизмат расмлари шаффоф фонли, шунинг учун ранг [olxTintFor] дан олинади
/// ва доира кодда чизилади — натижа бир хил кўринади.
///
/// Эски 3D «аркада тугмаси» плиткаси ва уни ишлатган карусель бош
/// саҳифадан олиб ташлангач ҳеч қаерда чақирилмагани учун ўчирилди
/// (git тарихида `services_spotlight_carousel.dart`). Бу катак бош
/// саҳифадаги қатор ва «Барча хизматлар» экрани учун.
class ServiceCircleTile extends StatefulWidget {
  const ServiceCircleTile({super.key, required this.item});

  final ServiceSpotlightItem item;

  /// OLX'даги ҳақиқий доира ўлчами — манба сифатида сақланади
  /// (ўзгартирманг: бу ўлчанган қиймат, созлама эмас).
  static const double olxReferenceCircle = 88;

  /// Бизнинг доира. Икки босқичда кичрайтирилган (эга қарори, иккиси
  /// ҳам 2026-09-27):
  ///
  ///   88 (OLX) → −20% → 70 → −15% → 59.5 ≈ **60**
  ///
  /// Сабаби: бош саҳифада хизматлар блоки 2 қатор бўлгани учун 88px
  /// доира билан ~320px жой эгаллар эди, бу эса қолган бўлимлари зич
  /// (14px қатор, 1px оралиқ) бўлган лентага мос тушмасди.
  ///
  /// 60 — яхлит қиймат (аниқ 15% 59.5 бўлар эди, фарқи 0.5px).
  static const double circleSize = 60;

  /// Доира билан ёзув ораси — 12 → **2** (эга, 2026-10-15).
  static const double labelGap = 2;

  /// Ёзув энг кўпи шунча қаторга ўралади.
  ///
  /// 3 → **2** (2026-09-27): шрифт 2 баробар кичрайгач қурилмада
  /// ТЕКШИРИЛДИ — мавжуд 13 та ёрлиқнинг ҲАММАСИ бир қаторга сиғади
  /// («Шаҳарлараро такси», «Менинг яқинларим», «ChatGPT + AVA AI»).
  /// 3-қаторга сақланган жой ҳеч қачон ишлатилмас, лекин катак остида
  /// ўлик бўшлиқ бўлиб қолар ва қаторларни бир-биридан узоқлаштирар
  /// эди. 2 қатор — келажакда узунроқ ёрлиқ қўшилса деб қолдирилган
  /// заҳира (бу ўлчамда бир қаторга ~30 белги сиғади).
  static const int labelMaxLines = 2;

  /// Ёзув қаторининг зичлиги (`TextStyle.height`).
  static const double labelLineHeight = 1.25;

  /// Ёрлиқ шрифти устун энига боғланган: OLX кенглигида керакли ўлчам
  /// чиқади, торроқ экранда эса ўзи кичраяди.
  ///
  /// Коэффициент 0.125 → **0.0625**: эга қарори, 2026-09-27 —
  /// «шрифт ўлчамини 2 баробарга кичрайтир». Чегаралар ҳам худди
  /// шундай иккига бўлинди (11.5–16 → 5.75–8).
  ///
  /// Ёндош фойда: 104px устунда ўлчам 13 → 6.5 бўлгани учун
  /// «Шаҳарлараро» каби узун ЯГОНА сўз энди бир қаторга сиғади ва
  /// олдин қурилмада кўринган сўз ўртасидан бўлиниш («Шаҳарларар /
  /// о такси») ўз-ўзидан йўқолади.
  static const double labelSizeFactor = 0.0625;
  static const double labelSizeMin = 5.75;
  static const double labelSizeMax = 8;

  /// Берилган устун эни учун ёрлиқ шрифти.
  static double labelFontSize(double columnWidth) =>
      (columnWidth * labelSizeFactor)
          .clamp(labelSizeMin, labelSizeMax)
          .toDouble();

  /// Катак баландлиги: доира + оралиқ + [labelMaxLines] қатор ёзув.
  ///
  /// Шрифт 2 баробар кичрайгач бу ҳам қисқарди (136 → 102), доира 15%
  /// кичрайгач яна (102 → **92**). Акс ҳолда ёзув остида ўлик бўш жой
  /// қолар, у эса аслида ИККИ ҚАТОР ОРАСИДАГИ масофага айланиб,
  /// «қаторлар орасини максимал қисқартир» талабини бекор қилар эди.
  ///
  /// Ҳисоб: 60 доира + 2 оралиқ + 2 қатор × 6.5px × 1.25 × 1.15
  /// (шрифт масштаби чегараси) ≈ 80.7 → 82 (оралиқ 12 → 2 бўлгани учун
  /// 92 → 82: қаторлар ва доиралар ораси ҳам шунча қисқарди).
  static const double tileHeight = 82;

  @override
  State<ServiceCircleTile> createState() => _ServiceCircleTileState();
}

class _ServiceCircleTileState extends State<ServiceCircleTile> {
  bool _pressed = false;
  bool _busy = false;

  void _setPressed(bool v) {
    if (_pressed == v || !mounted) return;
    setState(() => _pressed = v);
  }

  Future<void> _handleTap() async {
    if (_busy) return;
    _busy = true;
    _setPressed(true);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted) return;
    HomeModuleGate.gatedTap(context, widget.item.gate, widget.item.onTap)();
    await Future<void>.delayed(const Duration(milliseconds: 70));
    if (mounted) _setPressed(false);
    _busy = false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final item = widget.item;
    final tint = olxTintFor(item.moduleId);

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final labelSize = ServiceCircleTile.labelFontSize(w);
        final circle =
            ServiceCircleTile.circleSize.clamp(56.0, w - 8).toDouble();

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _handleTap(),
          onTapCancel: () => _setPressed(false),
          child: Semantics(
            button: true,
            label: item.label,
            child: AnimatedScale(
              scale: _pressed ? 0.93 : 1.0,
              duration: const Duration(milliseconds: 90),
              curve: Curves.easeOut,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: circle,
                    height: circle,
                    decoration: BoxDecoration(
                      color: tint,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    // Эга фотоси (webp, эга 2026-11-27) — доирани тўлиқ қоплайди (ClipOval, cover).
                    // Қолганлари: расм доирадан ошиб кетмасин — OLX'да ҳам расм
                    // доиранинг ичида, четида ҳаво қолади.
                    child: isServicePhoto(item.imagePath)
                        ? ClipOval(
                            child: Image.asset(
                              item.imagePath!,
                              key: ValueKey('service_photo_${item.moduleId}'),
                              width: circle,
                              height: circle,
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.high,
                              errorBuilder: (_, __, ___) => Icon(
                                Icons.apps_rounded,
                                size: circle * 0.58,
                                color: Colors.white,
                              ),
                            ),
                          )
                        : Padding(
                            padding: EdgeInsets.all(circle * 0.14),
                            child: _Glyph(item: item, size: circle * 0.72),
                          ),
                  ),
                  const SizedBox(height: ServiceCircleTile.labelGap),
                  Flexible(
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.15,
                      child: Text(
                        item.label,
                        textAlign: TextAlign.center,
                        maxLines: ServiceCircleTile.labelMaxLines,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: labelSize,
                          fontWeight: FontWeight.w600,
                          height: ServiceCircleTile.labelLineHeight,
                          color: c.ink,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Доира ичидаги расм/иконка — манба тури бўйича.
class _Glyph extends StatelessWidget {
  const _Glyph({required this.item, required this.size});

  final ServiceSpotlightItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (item.svgPath != null) {
      return SvgPicture.asset(
        item.svgPath!,
        width: size,
        height: size,
        fit: BoxFit.contain,
      );
    }
    if (item.imagePath != null) {
      return Image.asset(
        item.imagePath!,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, __, ___) => _fallbackIcon(size),
      );
    }
    if (item.icon != null) {
      // Ранг берилмаган иконкалар доира устида оқ — доира ранги тўйинган.
      return Icon(item.icon, size: size * 0.86, color: Colors.white);
    }
    if (item.emoji != null) {
      return Text(
        item.emoji!,
        style: TextStyle(fontSize: size * 0.72, height: 1.0),
      );
    }
    return _fallbackIcon(size);
  }

  Widget _fallbackIcon(double s) =>
      Icon(Icons.apps_rounded, size: s * 0.8, color: Colors.white);
}

/// Бўлим САРЛАВҲАСИ олдидаги ихчам доира — каталог катагининг кичик
/// нусхаси (эга қарори, 2026-09-27).
///
/// Мақсад: бош саҳифадаги ҳар бўлим ўз хизматининг ранги ва расми билан
/// бошлансин — шунда фойдаланувчи сарлавҳани ўқимасдан ҳам қайси бўлим
/// экани кўзга ташланади.
class ServiceCircleBadge extends StatelessWidget {
  const ServiceCircleBadge({
    super.key,
    required this.moduleId,
    this.size = 24,
  });

  final String moduleId;

  /// Диаметр. Сарлавҳа 16px/20px қатор — 24 унга ихчам мос тушади.
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = serviceImageFor(moduleId);
    final svg = serviceSvgFor(moduleId);
    final icon = serviceIconFor(moduleId);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: olxTintFor(moduleId),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: isServicePhoto(image)
          ? ClipOval(
              child: Image.asset(
                image!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, __, ___) => Icon(Icons.apps_rounded,
                    size: size * 0.58, color: Colors.white),
              ),
            )
          : Padding(
              padding: EdgeInsets.all(size * 0.14),
              child: svg != null
                  ? SvgPicture.asset(svg, fit: BoxFit.contain)
                  : image != null
                      ? Image.asset(
                          image,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                          errorBuilder: (_, __, ___) => Icon(
                            Icons.apps_rounded,
                            size: size * 0.58,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          icon ?? Icons.apps_rounded,
                          size: size * 0.62,
                          color: Colors.white,
                        ),
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────
// moduleId → расм/иконка.
//
// ЭСЛАТМА: бу жадвал `home_services_catalog.dart` даги қийматларни
// такрорлайди. Каталог банди `label` ва `onTap` ни ҳам ташийди, шунинг
// учун у ердан тўғридан-тўғри ўқиб бўлмайди (BuildContext ва
// action'лар керак). Янги модул қўшилганда ИККАЛА жойни янгиланг —
// `service_circle_tint_test.dart` даги тест буни эслатиб туради.
// ─────────────────────────────────────────────────────────────────────

const _kServiceImages = <String, String>{
  // Эга 2026-11-28: маҳаллий ва маршрут такси — бош экрандаги «Транспорт» карточкаси расми.
  'local_taxi': 'assets/images/home/card_local_taxi_v1.webp',
  'intercity': 'assets/images/home/card_intercity_v1.webp',
  'marshrut': 'assets/images/home/card_marshrut_v1.webp',
  'yuk_local': 'assets/images/home/card_yuk_local_v1.webp',
  'yuk_intercity': 'assets/images/home/card_yuk_intercity_v1.webp',
  // Эга 2026-11-28: intercity, yuk_local, yuk_intercity, restaurants, jobs, cheap_products_home — эски кичик
  // PNG иконкалар ўрнига бош саҳифа карточкаларининг эга расмлари (webp, доирани қоплайди); модулга битта манба.
  'restaurants': 'assets/images/home/card_restaurants_v1.webp',
  'jobs': 'assets/images/home/card_new_ads_v1.webp',
  'cheap_products_home': 'assets/images/markets/market_aralash_v2.webp',
  'bread': 'assets/images/services/service_bread.webp',
  'oil_change': 'assets/images/services/service_oil_change_v2.webp',
  'circles': 'assets/images/services/service_relatives_v2.webp',
  'courier': 'assets/images/services/service_courier.webp',
  'milk': 'assets/images/services/service_milk.webp',
  'tire': 'assets/images/services/service_tire.webp',
  'car_wash': 'assets/images/services/service_car_wash.webp',
  'carpet_wash': 'assets/images/services/service_carpet_wash.webp',
  'ev_charging': 'assets/images/services/service_ev_charging.webp',
  'pay_paynet': 'assets/images/services/service_pay_paynet.png',
  // Эга 2026-11-27: расмсиз 8 хизмат — эга расмлари (webp фото, доирани қоплайди).
  'jobs_services': 'assets/images/home/card_services_market_v1.webp',
  'tv_market': 'assets/images/services/service_tv_market_v1.webp',
  'dating': 'assets/images/home/card_dating_v1.webp',
  'chatgpt': 'assets/images/services/service_chatgpt_v1.webp',
  'logistics': 'assets/images/home/card_post_v1.webp',
  'realty': 'assets/images/markets/market_realty_v2.webp',
  'wholesale_market': 'assets/images/markets/market_wholesale_v2.webp',
  'china_market': 'assets/images/markets/market_china_v2.webp',
  // «Ўқув марказлари ва репетиторлар» (эга расми 2026-11-28) — бош саҳифа карточкаси билан бир манба.
  'tutors': 'assets/images/home/card_tutors_v1.webp',
  // «Автомобил суғуртаси» (модул 2026-12-06) — бош саҳифа карточкаси расми (`kCarInsuranceCardImage`) билан бир манба.
  'car_insurance': 'assets/images/services/card_car_insurance_v1.webp',
};

const _kServiceSvgs = <String, String>{
  'pay_click': 'assets/images/services/service_pay_click.svg',
  'pay_payme': 'assets/images/services/service_pay_payme.svg',
};

const _kServiceIcons = <String, IconData>{
  // jobs_services, tv_market, dating, chatgpt, wholesale_market, china_market, realty, logistics —
  // эга 2026-11-27 дан расм билан (_kServiceImages); модулга битта манба.
  // Плитка йўқ — фақат админ рўйхати ва тест жадвали учун.
  'demand_intent': Icons.support_agent_rounded,
  'business_map': Icons.add_business_rounded,
  // «Бозорлар» (2026-11-15) — плитка ҳали йўқ, админ рўйхати учун.
  'livestock_market': Icons.pets_rounded,
  'auto_market': Icons.directions_car_rounded,
  'meat_market': Icons.kebab_dining_rounded,
  'farm_market': Icons.agriculture_rounded,
  'electronics_market': Icons.devices_rounded,
  'appliances_market': Icons.local_laundry_service_rounded,
  // «Тилла бозори» (эга 2026-12-18) — плитка йўқ, «Бозорлар» карточкаси + админ рўйхати.
  'gold_market': Icons.diamond_outlined,
  // «AVA Супермаркет» (эга 2026-11-20) — плитка йўқ, «Бозорлар» карточкаси + админ рўйхати.
  'supermarket': Icons.local_grocery_store_rounded,
  // «AI пуфакча» (эга 2026-12-13) — плитка йўқ, фақат админ рўйхати (модул дарвозаси).
  'ai_bubble': Icons.smart_toy_rounded,
  // «Поезд чипталари» (эга 2026-12-14) — плитка йўқ (бош саҳифа карточкаси логотип билан), админ рўйхати учун.
  'railway_tickets': Icons.train_rounded,
  // «Авиа билетлар» (эга 2026-12-14) — плитка йўқ (бош саҳифа карточкаси), админ рўйхати учун.
  'air_tickets': Icons.flight_takeoff_rounded,
};

/// Шаффоф БЕЛГИЛАР (фото эмас) — APK ҳажми учун 512×512 PNG'дан WebP'га ўгирилган (эга 2026-12-18, кўриниш
/// ўзгармаган): улар фото каби доирани қопламайди, аввалгидек ранг доира ичида ([_Glyph], contain).
const kServiceGlyphWebps = <String>{
  'assets/images/services/service_bread.webp',
  'assets/images/services/service_courier.webp',
  'assets/images/services/service_milk.webp',
  'assets/images/services/service_tire.webp',
  'assets/images/services/service_car_wash.webp',
  'assets/images/services/service_carpet_wash.webp',
  'assets/images/services/service_ev_charging.webp',
};

/// Эга фотоси (оқ фонли тўлиқ сурат, `.webp`, эга 2026-11-27) — доира ичида тўлиқ қоплаб
/// (cover) чизилади; шаффоф белгилар (PNG ва [kServiceGlyphWebps]) эса аввалгидек ранг доира ичида.
bool isServicePhoto(String? path) =>
    path != null && path.toLowerCase().endsWith('.webp') && !kServiceGlyphWebps.contains(path);

/// PNG расм йўли — бўлмаса `null`.
String? serviceImageFor(String moduleId) => _kServiceImages[moduleId];

/// SVG (бренд логотипи) йўли — бўлмаса `null`.
String? serviceSvgFor(String moduleId) => _kServiceSvgs[moduleId];

/// Расми йўқ модуллар учун иконка — бўлмаса `null`.
IconData? serviceIconFor(String moduleId) => _kServiceIcons[moduleId];

/// Модулнинг расми ҳам, иконкаси ҳам борми.
bool hasServiceGlyph(String moduleId) =>
    _kServiceImages.containsKey(moduleId) ||
    _kServiceSvgs.containsKey(moduleId) ||
    _kServiceIcons.containsKey(moduleId);

/// Ҳар хизматнинг доира ранги.
///
/// OLX ҳар бўлимга ўз тўйинган рангини беради (боланинг дунёси — сариқ,
/// кўчмас мулк — кўк, транспорт — феруза…). Бу ерда ҳам ранг хизматнинг
/// МАЪНОСИГА боғланган, тасодифий эмас: такси — сариқ, юк — тўқ сариқ,
/// овқат — қизил, иш — яшил ва ҳк.
///
/// Рангни ўзгартириш керак бўлса — ФАҚАТ шу жадвал таҳрирланади.
Color olxTintFor(String moduleId) {
  switch (moduleId) {
    // ── Транспорт ────────────────────────────────────────────────
    case 'local_taxi':
      return const Color(0xFFFFC93D); // такси сариғи
    case 'intercity':
      return const Color(0xFF1BD9CE); // феруза — OLX «Транспорт»и каби
    case 'marshrut':
      return const Color(0xFF5B7CF5);
    // ── Юк ───────────────────────────────────────────────────────
    case 'yuk_local':
      return const Color(0xFFFF8A3D);
    case 'yuk_intercity':
      return const Color(0xFFF4693B);
    case 'courier':
      return const Color(0xFFFFB020);
    // AVA Logistics (посилка) — тўқ индиго: «ишончли етказиш». Курьер
    // (сариқ) ва юк (тўқ сариқ) билан бир қаторда туради, уларга
    // ўхшамаслиги керак; AVA дўкони (ёрқин кўк)дан тўқлиги билан фарқ қилади.
    case 'logistics':
      return const Color(0xFF3949AB);
    // ── Овқат ва маҳсулот ───────────────────────────────────────
    // Кафе-ресторанлар — тўқ зангори-қизил (терракота): нон (сариқ) билан
    // бир қаторда туради, ундан тўқроқ.
    case 'restaurants':
      return const Color(0xFFB7410E);
    case 'bread':
      return const Color(0xFFF2C14E);
    case 'milk':
      return const Color(0xFFBFD8F0);
    // ── Бозор ва эълон ──────────────────────────────────────────
    // «Эълонлар» ва «Хизматлар» — бренд (#FFA500). Эга қарори 2026-10-18:
    // экранлар билан бир хил (аввал 2026-10-06: яшил / жигарранг). Иккита
    // плитка бир хил рангда, фарқ — расм ва сарлавҳа.
    case 'jobs':
    case 'jobs_services':
      return AvaLight.brand;
    case 'cheap_products_home':
      return const Color(0xFF8E7BF0);
    case 'wholesale_market':
      return const Color(0xFF12A594);
    // Хитой бозори — улгуржининг «қариндоши», шунинг учун ўша фируза
    // оиласидан, лекин тўқроқ туси билан ажралиб туради.
    case 'china_market':
      return const Color(0xFF0E7C72);
    case 'sell':
      return const Color(0xFF7E8CF2);
    // «Бозорлар» (2026-11-15): мол — жигарранг, мошина — пўлат кўк,
    // гўшт — тўқ қизил, деҳқон — ўт яшил.
    case 'livestock_market':
      return const Color(0xFF8B5E3C);
    case 'auto_market':
      return const Color(0xFF3D6FB6);
    case 'meat_market':
      return const Color(0xFFC0392B);
    case 'farm_market':
      return const Color(0xFF5FA829);
    // Эга 2026-11-16: электроника — индиго, маиший техника — денгиз кўк.
    case 'electronics_market':
      return const Color(0xFF5B4FCF);
    case 'appliances_market':
      return const Color(0xFF0F8FB8);
    // «Тилла бозори» (эга 2026-12-18) — олтинранг.
    case 'gold_market':
      return const Color(0xFFC9A227);
    // «AVA Супермаркет» (эга 2026-11-20) — бренд тўқ сариғи (AVA'нинг ўз дўкони).
    case 'supermarket':
      return AvaLight.brand;
    // «Ўқув марказлари ва репетиторлар» (эга 2026-11-28) — «билим» кўки.
    case 'tutors':
      return const Color(0xFF2E6FD8);
    // ── Медиа ва ижтимоий ───────────────────────────────────────
    case 'tv_market':
      return const Color(0xFFE9497F);
    case 'circles':
      return const Color(0xFFA8B8F0);
    case 'dating':
      return const Color(0xFFF2789F);
    case 'chatgpt':
      return const Color(0xFF6E5BE0);
    // «Уста чақириш» — плиткаси йўқ, лекин админ рўйхатида доира ранги керак.
    case 'demand_intent':
      return const Color(0xFF8D6E63);
    // «Бизнес харитаси» — плиткаси йўқ (бош саҳифа бўлими), админ рўйхати учун ранг.
    case 'business_map':
      return const Color(0xFFE08A2B);
    // «AI пуфакча» (эга 2026-12-13) — плиткаси йўқ, админ рўйхати учун; робот дубулғаси ранги (эга тасдиқлаган).
    case 'ai_bubble':
      return const Color(0xFFFFC75A);
    // «Поезд чипталари» (эга 2026-12-14) — плиткаси йўқ, админ рўйхати учун; «Ўзбекистон темир йўллари» логотипи яшили.
    case 'railway_tickets':
      return const Color(0xFF088F28);
    // «Авиа билетлар» (эга 2026-12-14) — плиткаси йўқ, админ рўйхати учун; «осмон» кўки (бошқа модулда йўқ).
    case 'air_tickets':
      return const Color(0xFF1E88E5);
    // ── Автохизмат ──────────────────────────────────────────────
    case 'oil_change':
      return const Color(0xFF6E7B8B);
    case 'tire':
      return const Color(0xFF55606E);
    case 'car_wash':
      return const Color(0xFF46B7F0);
    case 'carpet_wash':
      return const Color(0xFF9B6BD6);
    case 'ev_charging':
      return const Color(0xFF2FBF71);
    // Кўчмас мулк — тўқ кўк: «ишонч, келишув» маъноси, ва бўлим
    // ичидаги яшил/мандарин/қизил пинлар билан тўқнашмайди.
    case 'realty':
      return const Color(0xFF1F4E79);
    // «Автомобил суғуртаси» (модул 2026-12-06) — расм доирани қоплайди; ранг — «ҳимоя» кўки (бошқа модулда йўқ).
    case 'car_insurance':
      return const Color(0xFF2A7AB0);
    // ── Тўлов провайдерлари ─────────────────────────────────────
    // Бренд логотиплари ўз рангига эга — доира ОЧ нейтрал бўлади,
    // акс ҳолда логотип билан ранг тўқнашади.
    case 'pay_click':
    case 'pay_payme':
    case 'pay_paynet':
      return const Color(0xFFEEF1F6);
    default:
      return const Color(0xFFD9E2EC);
  }
}
