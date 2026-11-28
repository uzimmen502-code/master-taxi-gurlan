import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/theme/ava_tokens.dart';
import '../../car_insurance/widgets/car_insurance_home_section.dart' show carInsuranceHomeCard, carInsuranceHomeVisible;
import 'home_dating_section.dart' show datingSectionVisibleFor;

/// Бош саҳифа «енгил дизайн» (эга 2026-11-20): катта горизонтал карточкалар.
///
/// Ҳар карточка: чапда бир хил 100×64 расм ўрни, сарлавҳа (16/600) + қисқа изоҳ
/// (14, `ink2`), ўнгда кулранг стрелка. Фон оқ, ингичка чегара, радиус 16.
/// Катта тизим шрифтида карточка баландлиги ўсади (матн кесилмайди), расм ўрни 100×64 қолади.
const double kHomeLiteImageWidth = 100;
const double kHomeLiteImageHeight = 64;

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
class HomeLiteSection extends StatelessWidget {
  const HomeLiteSection({
    super.key,
    required this.title,
    required this.cards,
  });

  final String title;
  final List<HomeLiteCardData> cards;

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) return const SizedBox.shrink();
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.only(top: AvaSpace.homeSection),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              key: const ValueKey('home_lite_section_title'),
              style: AvaText.homeSectionTitle.copyWith(color: c.ink),
            ),
          ),
          const SizedBox(height: AvaSpace.cardGap),
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(height: AvaSpace.cardGap),
            HomeLiteCard(data: cards[i]),
          ],
        ],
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kHomeLiteImageHeight),
          // Расм ўрни эни доим 100; баландлиги — карточка баландлиги (камида 64): 2 қаторли
          // изоҳ ёки катта шрифтда ҳам расм четгача тўлади (оқ бўшлиқ қолмайди).
          child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: ValueKey('home_lite_image_${data.id}'),
                width: kHomeLiteImageWidth,
                // Ички баландлик 64 деб ҳисобланади (расм ўлчами карточкани чўзмасин);
                // жойлашувда Row (stretch) уни карточка баландлигига тортади.
                height: kHomeLiteImageHeight,
                child: _CardImage(data: data),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        data.title,
                        key: ValueKey('home_lite_title_${data.id}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AvaText.homeCardTitle.copyWith(color: c.ink),
                      ),
                      if (data.caption.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          data.caption,
                          key: ValueKey('home_lite_caption_${data.id}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AvaText.homeCardCaption.copyWith(color: c.ink2),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 8),
                child: Center(child: Icon(Icons.chevron_right_rounded, size: 24, color: c.ink3)),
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
    final Widget img = path.toLowerCase().endsWith('.svg')
        ? SvgPicture.asset(path, fit: contain ? BoxFit.contain : BoxFit.cover)
        : Image.asset(
            path,
            fit: contain ? BoxFit.contain : BoxFit.cover,
            cacheWidth: 300,
            errorBuilder: (_, __, ___) => placeholder,
          );
    if (!contain) return img;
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

/// «Эълон ва хизматлар» бўлими карточкалари — эга тартиби (2026-11-28), шу ТАРТИБДА:
/// Танишув (`dating` + ёш 18..50; сана йўқ — `dating_birth` изоҳи) · Янги эълонлар (`jobs`) · Кафе-ресторанлар (ўз дарвозаси, [restaurantsAllowed]) ·
/// Вакансиялар (`vacancies`, [homeVacanciesCardVisible]; аввал алоҳида бўлим эди) · Ўқув марказлари ва
/// репетиторлар (`tutors`, эга 2026-11-28) · Суғурта (`car_insurance`,
/// [insuranceAvailable] — [homeInsuranceVisible] / [homeInsuranceCard] ҳуклари) · Почта жўнатиш (`logistics`) · Пул ўтказмалари (камида битта
/// `pay_*`) · «Туғилган кунингизни киритинг» (`birth_date`, [birthDatePromptVisible] — [birthDatePromptVisibleFor]) ·
/// «Яқинларингиз туғилган кунини қўшинг» (`relatives_bday`, [holidayVisible] ВА [relativesPromptVisible] —
/// `relativesPromptVisible`: ≥ `kRelativesPromptHideAt` (5) туғилган кун бўлса яширин).
///
/// «Байрам / ҳафталик харид саватчаси» бу бўлимда ЙЎҚ — «Бозорлар»га кўчди ([HomeMarketsBlock.basketCard]).
List<String> homeAdsServicesCardIds({
  required bool Function(String moduleId) isVisible,
  required String viewerBirthDate,
  required bool restaurantsAllowed,
  bool holidayVisible = false,
  bool relativesPromptVisible = false,
  bool birthDatePromptVisible = false,
  bool insuranceAvailable = false,
  bool datingBirthHintVisible = false,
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
      if (insuranceAvailable) 'car_insurance',
      if (isVisible('logistics')) 'logistics',
      if (visiblePayModules(isVisible).isNotEmpty) 'pay',
      if (birthDatePromptVisible) 'birth_date',
      if (holidayVisible && relativesPromptVisible) 'relatives_bday',
    ];

/// «Суғурта» карточкаси ҳуки (эга 2026-11-28) → `car_insurance_home_section.dart` ([carInsuranceHomeCard]).
HomeLiteCardData? homeInsuranceCard(BuildContext context, {required String phone, VoidCallback? onReturn}) =>
    carInsuranceHomeCard(context, phone: phone, onReturn: onReturn);

/// Суғурта карточкаси дарвозаси: сервер босқичи (`insuranceGetMyState.available`, сессия кешли; хато → `false`).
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

/// `yuk_intercity` карточкаси расми (эга расми, 2026-11-27; 400×276 webp). Алмашса — янги ном (`_v2`), hosting кэши туфайли.
const kHomeYukIntercityCardImage = 'assets/images/home/card_yuk_intercity_v1.webp';

/// «Яқинларингиз туғилган кунини қўшинг» (`relatives_bday`) карточкаси расми — эга расми (2026-11-27;
/// 400×267 webp). «Барча хизматлар»даги «Менинг яқинларим» (`circles`) доираси ҳам шу сурат.
const kHomeRelativesCardImage = 'assets/images/services/service_relatives_v2.webp';

List<String> homeTransportCardIds(bool Function(String moduleId) isVisible) => [
      for (final id in kHomeTransportModuleIds)
        if (isVisible(id)) id,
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
