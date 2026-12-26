import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/theme/ava_tokens.dart';
import 'ava_section.dart' show HomeSectionFrame, kHomeSectionGap;
import '../../car_insurance/widgets/car_insurance_home_section.dart' show carInsuranceHomeCard, carInsuranceHomeVisible;
import 'home_dating_section.dart' show datingSectionVisibleFor;

/// Бош саҳифа «енгил дизайн» (эга 2026-11-20): катта горизонтал карточкалар.
///
/// Ҳар карточка: чапда бир хил 100×64 расм ўрни, сарлавҳа (16/600) + қисқа изоҳ
/// (14, `ink2`), ўнгда кулранг стрелка. Фон оқ, ингичка чегара, радиус 16.
///
/// Эга 2026-11-28: «расм ўлчами 100×64 қатъий бўлсин» + «карточкадаги ёзув телефон шрифти
/// катталигидан қатъи назар бир хил ўлчамда» — расм ҚАТЪИЙ 100×64 (чўзилмайди), карточка ҚАТЪИЙ
/// [kHomeLiteCardHeight] баландликда (бўлимдаги ҳамма карточка бир хил), матн масштаби 1.0 га қисилган.
/// Расм карточка ичида [kHomeLiteImageInset] ички чет билан, бурчаги карточка радиусига концентрик.
const double kHomeLiteImageWidth = 100;
const double kHomeLiteImageHeight = 64;
const double kHomeLiteImageInset = 6;
const double kHomeLiteCardHeight = kHomeLiteImageHeight + 2 * kHomeLiteImageInset;
const double kHomeLiteImageRadius = AvaRadius.card - kHomeLiteImageInset;


/// Сарлавҳа 1 қаторга сиғса — изоҳ 2 қатор; сарлавҳа 2 қатор бўлса — изоҳ 1 қатор
/// (64 px матн баландлигидан ошмайди; ҳар икки ҳолатда ҳам ellipsis).
int homeLiteCaptionMaxLines({
  required String title,
  required TextStyle titleStyle,
  required double maxWidth,
  TextDirection textDirection = TextDirection.ltr,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final tp = TextPainter(
    text: TextSpan(text: title, style: titleStyle),
    textDirection: textDirection,
    maxLines: 2,
    textScaler: textScaler,
  )..layout(maxWidth: maxWidth);
  final lines = tp.computeLineMetrics().length;
  tp.dispose();
  return lines >= 2 ? 1 : 2;
}

/// Расм ўрнида нима туради.
enum HomeLiteImageFit {
  /// Расм бутун ўринни қоплайди (бозор/баннер фотолари).
  cover,

  /// Кичик хизмат расми/иконкаси кулранг ўрин ўртасида.
  contain,
}

@immutable
class HomeLiteCardData {
  const HomeLiteCardData({
    required this.id,
    required this.title,
    required this.caption,
    required this.onTap,
    this.imagePath,
    this.icon,
    this.fit = HomeLiteImageFit.cover,
  });

  /// Калит учун: `home_lite_card_<id>`.
  final String id;
  final String title;
  final String caption;
  final VoidCallback onTap;

  /// Ассет йўли (`.svg` ҳам бўлади); `null` бўлса [icon].
  final String? imagePath;
  final IconData? icon;
  final HomeLiteImageFit fit;
}

/// Бўлим: сарлавҳа (18/600) + карточкалар (оралиқ 10). Карточка бўлмаса — ҳеч нарса.
/// Эга 2026-11-29: бўлимлар орасида [kHomeSectionGap] (12), сарлавҳа ↔ карточка 1 px, ягона [HomeSectionFrame].
class HomeLiteSection extends StatelessWidget {
  const HomeLiteSection({
    super.key,
    required this.title,
    required this.cards,
    this.titleTrailing,
    this.titleTrailingLabel = '',
    this.leadingPairWrapper,
  });

  final String title;
  final List<HomeLiteCardData> cards;

  /// Биринчи икки карточка (ораси билан) шу функция ўрамига олинади — масалан, улар устидаги анимация
  /// қатлами ([HomeCardsCrowdOverlay], эга 2026-12-01). `null` ёки карточка < 2 — ўрамсиз.
  final Widget Function(Widget pair)? leadingPairWrapper;

  /// Сарлавҳа қаторининг ўнг четида (эга 2026-11-28: «Бозорлар» ёнида «Барча хизматлар ›») — одатда
  /// [HomeSectionLink] ни ўраган виджет; эни [titleTrailingLabel] бўйича ўлчанади.
  final Widget? titleTrailing;
  final String titleTrailingLabel;

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) return const SizedBox.shrink();
    final c = context.ava;
    final wrap = cards.length >= 2 ? leadingPairWrapper : null;
    return Padding(
      padding: const EdgeInsets.only(top: kHomeSectionGap),
      child: HomeSectionFrame(
        title: Semantics(
          header: true,
          child: Text(
            title,
            key: const ValueKey('home_lite_section_title'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AvaText.homeSectionTitle.copyWith(color: c.ink),
          ),
        ),
        link: titleTrailing,
        linkLabel: titleTrailingLabel,
        // Ўрам (анимация) бўлса — унинг гаплари сарлавҳа қаторидаги ҳавола устидан ўтади (эга 2026-12-04).
        bodyAboveLink: wrap != null,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wrap != null)
              wrap(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                HomeLiteCard(data: cards[0]),
                const SizedBox(height: AvaSpace.cardGap),
                HomeLiteCard(data: cards[1]),
              ])),
            for (var i = wrap != null ? 2 : 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: AvaSpace.cardGap),
              HomeLiteCard(data: cards[i]),
            ],
          ],
        ),
      ),
    );
  }
}
class HomeLiteCard extends StatelessWidget {
  const HomeLiteCard({super.key, required this.data});

  final HomeLiteCardData data;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final radius = BorderRadius.circular(AvaRadius.card);
    return Material(
      key: ValueKey('home_lite_card_${data.id}'),
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: data.onTap,
        // Эга 2026-11-28 (б): ёзув телефон шрифти катталигидан қатъи назар бир хил (155f03dc даги каби).
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.0,
          child: SizedBox(
            height: kHomeLiteCardHeight,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: kHomeLiteImageInset),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(kHomeLiteImageRadius),
                    child: SizedBox(
                      key: ValueKey('home_lite_image_${data.id}'),
                      width: kHomeLiteImageWidth,
                      height: kHomeLiteImageHeight,
                      child: _CardImage(data: data),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: LayoutBuilder(builder: (context, box) {
                    final titleStyle = AvaText.homeCardTitle.copyWith(color: c.ink);
                    // Ўлчов ҳақиқий чизиладиган шрифт билан (тема Inter'и DefaultTextStyle орқали келади).
                    final measured = DefaultTextStyle.of(context).style.merge(titleStyle);
                    final captionLines = homeLiteCaptionMaxLines(
                      title: data.title,
                      titleStyle: measured,
                      maxWidth: box.maxWidth,
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          data.title,
                          key: ValueKey('home_lite_title_${data.id}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle,
                        ),
                        if (data.caption.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            data.caption,
                            key: ValueKey('home_lite_caption_${data.id}'),
                            maxLines: captionLines,
                            overflow: TextOverflow.ellipsis,
                            style: AvaText.homeCardCaption.copyWith(color: c.ink2),
                          ),
                        ],
                      ],
                    );
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 8),
                  child: Icon(Icons.chevron_right_rounded, size: 24, color: c.ink3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CardImage extends StatelessWidget {
  const _CardImage({required this.data});

  final HomeLiteCardData data;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final path = data.imagePath;
    final placeholder = ColoredBox(
      color: c.surface2,
      child: Center(child: Icon(data.icon ?? Icons.image_outlined, size: 30, color: c.ink2)),
    );
    if (path == null) return placeholder;
    final contain = data.fit == HomeLiteImageFit.contain;
    Widget asset(BoxFit fit, {Key? key}) => path.toLowerCase().endsWith('.svg')
        ? SvgPicture.asset(path, key: key, fit: fit)
        : Image.asset(
            path,
            key: key,
            fit: fit,
            cacheWidth: 300,
            errorBuilder: (_, __, ___) => placeholder,
          );
    if (!contain) {
      // Эга 2026-11-29: «расмлари картага сиғмаган — сиғдир». Расм БУТУНЛАЙ кўринади (contain); 100×64 (1.5625)
      // дан фарқли нисбатдаги расмларда (400×276 ≈ 1.45, 400×308 ≈ 1.30 …) ён томонда қоладиган 3–9 px
      // бўшлиқни ўша расмнинг ўзи (cover) тўлдиради — фон расмнинг ўз четлари билан бир хил, чок кўринмайди.
      return Stack(
        fit: StackFit.expand,
        children: [
          asset(BoxFit.cover),
          asset(BoxFit.contain, key: ValueKey('home_lite_img_contain_${data.id}')),
        ],
      );
    }
    final img = asset(BoxFit.contain);
    return ColoredBox(
      color: c.surface2,
      child: Padding(padding: const EdgeInsets.all(10), child: img),
    );
  }
}

// ─── Карточка тартиби ва дарвозалари (ягона манба; тестланади) ─────────────

/// Пул ўтказмалари картаси очадиган модуллар — тартиб билан.
const kHomePayModuleIds = <String>['pay_payme', 'pay_click', 'pay_paynet'];

/// Кўринадиган тўлов модуллари; бўш бўлса «Пул ўтказмалари» картаси йўқ.
List<String> visiblePayModules(bool Function(String moduleId) isVisible) => [
      for (final id in kHomePayModuleIds)
        if (isVisible(id)) id,
    ];

/// Бўлим сарлавҳалари — бош экран ва админ «Ҳудудлар ва хизматлар» гуруҳлари (эга 2026-12-06; `home_directions.dart`).
const kHomeAdsServicesSectionTitleKey = 'home_lite_section_ads_services';
const kHomeTransportSectionTitleKey = 'home_lite_section_transport';

/// «Эълон ва хизматлар» карточкаси сарлавҳаси калити — бош экран (`home_screen.dart` `_adsServicesCards`,
/// `car_insurance_home_section.dart`) ва админ «Ҳудудлар ва хизматлар» рўйхати ШУ жадвални ишлатади (эга 2026-12-06).
/// Модулга боғланмаган карточкалар (туғилган кун изоҳлари) бу ерда йўқ — улар сарлавҳасини ўзи беради.
const kHomeAdsServicesCardTitleKeys = <String, String>{
  'dating': 'dating_short_label',
  'ads': 'home_section_ads',
  'restaurants': 'home_lite_restaurants_title',
  'vacancies': 'vac_title',
  'tutors': 'tutor_section_title',
  'logistics': 'home_lite_post_title',
  'pay': 'home_lite_pay_title',
};

/// Карточка қайси админ модули(лари) дарвозасида — [homeAdsServicesCardIds] шартлари билан бир хил (тест қулфлайди).
/// `restaurants` — `resolveRestaurantsAccess` (модул очиқ ёки INTERNAL синовчи). Суғурта, поезд ва авиа — 2026-12-19 дан
/// «Транспорт ва логистика»да ([homeTransportCardIds]).
const kHomeAdsServicesCardModules = <String, List<String>>{
  'dating': ['dating'],
  'ads': ['jobs'],
  'restaurants': ['restaurants'],
  'vacancies': ['jobs'],
  'tutors': ['tutors'],
  'logistics': ['logistics'],
  'pay': kHomePayModuleIds,
};

/// «Эълон ва хизматлар» бўлими карточкалари — эга тартиби (2026-11-28), шу ТАРТИБДА:
/// Танишув (`dating` + ёш 18..50; сана йўқ — `dating_birth` изоҳи) · Янги эълонлар (`jobs`) · Кафе-ресторанлар (ўз дарвозаси, [restaurantsAllowed]) ·
/// Вакансиялар (`vacancies`, [homeVacanciesCardVisible]; аввал алоҳида бўлим эди) · Ўқув марказлари ва
/// репетиторлар (`tutors`, эга 2026-11-28) · Почта жўнатиш (`logistics`) · Пул ўтказмалари (камида битта
/// `pay_*`) · «Туғилган кунингизни киритинг» (`birth_date`, [birthDatePromptVisible] — [birthDatePromptVisibleFor]) ·
/// «Яқинларингиз туғилган кунини қўшинг» (`relatives_bday`, [holidayVisible] ВА [relativesPromptVisible] —
/// `relativesPromptVisible`: ≥ `kRelativesPromptHideAt` (5) туғилган кун бўлса яширин) ·
/// «Дўстларни таклиф қилинг» (`invite_bonus`, эга 2026-12-26; [inviteBonusVisible] — сервер шу фойдаланувчи учун
/// таклиф бонусини ёққан ва сумма маълум: `InviteLinkCache`; меҳмон ёки ўчиқ — йўқ). Бўлим охирида — бошқа
/// карточкалар ўрни ўзгармайди.
///
/// «Байрам / ҳафталик харид саватчаси» бу бўлимда ЙЎҚ — «Бозорлар»га кўчди ([HomeMarketsBlock.basketCard]).
/// «Машинангизни суғурталанг», «Поезд чипталари», «Авиа чипталари» бу бўлимда ЙЎҚ — эга 2026-12-19 (тур v2 8-банд):
/// «Транспорт ва логистика»га кўчди ([homeTransportCardIds]; модул ID'лари ўзгармаган).
List<String> homeAdsServicesCardIds({
  required bool Function(String moduleId) isVisible,
  required String viewerBirthDate,
  required bool restaurantsAllowed,
  bool holidayVisible = false,
  bool relativesPromptVisible = false,
  bool birthDatePromptVisible = false,
  bool datingBirthHintVisible = false,
  bool inviteBonusVisible = false,
}) =>
    [
      if (isVisible('dating') && datingSectionVisibleFor(viewerBirthDate)) 'dating',
      // Эга 2026-11-29: сана йўқ — танишув жимгина яширилмайди, шу ўринда «18+, санангизни киритинг» изоҳи.
      // [datingBirthHintVisible] = [birthDatePromptVisibleFor] (сана бўш) — 'dating' билан бирга чиқмайди.
      if (isVisible('dating') && datingBirthHintVisible && !datingSectionVisibleFor(viewerBirthDate)) 'dating_birth',
      if (isVisible('jobs')) 'ads',
      if (restaurantsAllowed) 'restaurants',
      if (homeVacanciesCardVisible(isVisible)) 'vacancies',
      if (isVisible('tutors')) 'tutors',
      if (isVisible('logistics')) 'logistics',
      if (visiblePayModules(isVisible).isNotEmpty) 'pay',
      if (birthDatePromptVisible) 'birth_date',
      if (holidayVisible && relativesPromptVisible) 'relatives_bday',
      if (inviteBonusVisible) 'invite_bonus',
    ];

/// «Суғурта» карточкаси ҳуки (эга 2026-11-28) → `car_insurance_home_section.dart` ([carInsuranceHomeCard]).
HomeLiteCardData? homeInsuranceCard(BuildContext context, {required String phone, VoidCallback? onReturn}) =>
    carInsuranceHomeCard(context, phone: phone, onReturn: onReturn);

/// Суғурта карточкаси дарвозаси: сервер `insuranceGetMyState.available` (босқич ВА модул, фаол туман бўйича; сессия
/// кешли; хато → `false`). Маҳаллий модул ҳолати — [homeTransportCardIds] даги `isVisible('car_insurance')`.
Future<bool> homeInsuranceVisible(String phone, {bool refresh = false}) =>
    carInsuranceHomeVisible(phone, refresh: refresh);

/// «Туғилган кунингизни киритинг» карточкаси кўринадими (эга 2026-11-27) — ЯГОНА манба.
///
/// Фойдаланувчи ҳужжати юкланган ([hasUser]), телефон билан рўйхатдан ўтган (≥ 9 рақам — меҳмон/аноним
/// санани сақлай олмайди) ва `users.birthDate` бўш ёки йўқ бўлса — кўринади; сана бўлса — йўқ.
bool birthDatePromptVisibleFor({
  required bool hasUser,
  required String phoneDigits,
  required String? birthDate,
}) =>
    hasUser && phoneDigits.length >= 9 && (birthDate ?? '').trim().isEmpty;

/// «Транспорт ва логистика» бўлими (эга 2026-11-20), шу тартибда. Халқаро такси — кейинга қолдирилган.
/// Эга 2026-11-27: «Юк ташиш — шаҳарлараро / халқаро» (мавжуд `yuk_intercity` модули) — `yuk_local`дан кейин.
const kHomeTransportModuleIds = <String>['intercity', 'local_taxi', 'marshrut', 'yuk_local', 'yuk_intercity'];

/// «Транспорт ва логистика» бўлимига «Эълон ва хизматлар»дан кўчган карточкалар (эга 2026-12-19, тур v2 8-банд) —
/// [kHomeTransportModuleIds] дан кейин, шу тартибда: Поезд чипталари · Авиа чипталари · Машинангизни суғурталанг.
/// Карточка ID = модул ID (`railway_tickets`, `air_tickets`, `car_insurance`) — ўзгармаган.
const kHomeTransportMovedCardIds = <String>['railway_tickets', 'air_tickets', 'car_insurance'];

/// «Транспорт ва логистика» бўлимининг ҳамма карточкалари — экрандаги тартибда (бош экран ва админ «Ҳудудлар ва
/// хизматлар» матрицаси — шу ягона рўйхатдан).
const kHomeTransportCardOrder = <String>[...kHomeTransportModuleIds, ...kHomeTransportMovedCardIds];

/// «Транспорт ва логистика» карточкаси сарлавҳаси калити — бош экран (`_transportCards`,
/// `car_insurance_home_section.dart`) ва админ «Ҳудудлар ва хизматлар» рўйхати ШУ жадвални ишлатади (эга 2026-12-06).
const kHomeTransportCardTitleKeys = <String, String>{
  'intercity': 'home_module_intercity',
  'local_taxi': 'home_lite_local_taxi_title',
  'marshrut': 'home_lite_marshrut_title',
  'yuk_local': 'home_lite_yuk_local_title',
  'yuk_intercity': 'home_lite_yuk_intercity_title',
  'railway_tickets': 'home_lite_railway_title',
  'air_tickets': 'home_lite_air_title',
  'car_insurance': 'ins_home_title',
};

/// `yuk_intercity` карточкаси расми (эга расми, 2026-11-27; 400×276 webp). Алмашса — янги ном (`_v2`), hosting кэши туфайли.
const kHomeYukIntercityCardImage = 'assets/images/home/card_yuk_intercity_v1.webp';

/// «Яқинларингиз туғилган кунини қўшинг» (`relatives_bday`) карточкаси расми — эга расми (2026-11-27;
/// 400×267 webp). «Барча хизматлар»даги «Менинг яқинларим» (`circles`) доираси ҳам шу сурат.
const kHomeRelativesCardImage = 'assets/images/services/service_relatives_v2.webp';

/// «Транспорт ва логистика» карточкалари ([kHomeTransportCardOrder] тартибида): модул кўринса. Суғурта — сервер
/// босқичи ([insuranceAvailable] — [homeInsuranceVisible] / [homeInsuranceCard] ҳуклари) ВА модул `car_insurance`
/// (эга 2026-12-06); поезд ва авиа — ўз дарвозаси (созлама йўқ — яширин, эга 2026-12-14).
List<String> homeTransportCardIds(bool Function(String moduleId) isVisible, {bool insuranceAvailable = false}) => [
      for (final id in kHomeTransportCardOrder)
        if (isVisible(id) && (id != 'car_insurance' || insuranceAvailable)) id,
    ];

/// «Заводлар» карточкаси (эга 2026-11-28; «Бозорлар» рўйхатида — `kHomeMarketEntries` `factories`): завод = бизнес
/// харитаси объекти, шунинг учун `business_map` дарвозаси. Расм — эга расми (30.webp → 400×230, тепадаги бўш осмон кесилган).
const kHomeFactoriesCardImage = 'assets/images/home/card_factories_v1.webp';

/// «Вакансиялар» карточкаси (эга 2026-11-28; «Эълон ва хизматлар» ичида): мавжуд `jobs` модули (`ads` type `work`).
/// Расм — эга расми (33.webp «IŞGA TAKLIF!», ўзгаришсиз).
const kHomeVacanciesCardImage = 'assets/images/home/card_vacancies_v1.webp';

bool homeVacanciesCardVisible(bool Function(String moduleId) isVisible) => isVisible('jobs');

/// «Ўқув марказлари ва репетиторлар» карточкаси расми — эга расми (2026-11-28; 1536×1024 → 400×267 webp).
/// Алмашса — янги ном (`_v2`), hosting кэши туфайли.
const kHomeTutorsCardImage = 'assets/images/home/card_tutors_v1.webp';
