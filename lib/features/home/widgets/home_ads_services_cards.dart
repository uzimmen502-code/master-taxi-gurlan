import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../assistant/guide/ava_guide.dart' show AvaGuideSections, AvaGuideTriggers, avaGuideTip;
import 'home_lite_cards.dart';
import 'home_travel_tickets.dart';

/// «Эълон ва хизматлар» карточкалари бажарадиган амаллар — `home_screen.dart` беради ([HomeServiceActions] намунаси:
/// амаллар параметр, карточкалар экранга боғланиб қолмайди ва алоҳида тестланади).
class HomeAdsServicesActions {
  const HomeAdsServicesActions({
    required this.openUserInfo,
    required this.openVacancies,
    required this.openTutors,
    required this.openRelativesAdd,
    required this.openDating,
    required this.openAds,
    required this.openLogistics,
    required this.openPayTransfers,
    required this.openRestaurants,
    required this.openRailwayTickets,
    required this.openAirTickets,
    this.insuranceCard,
    this.relativesProgress,
    this.inviteBonusAmount,
    this.openInviteShare,
  });

  /// Профилдаги мавжуд таҳрир экрани (туғилган кун санаси): `birth_date` ва `dating_birth`.
  final VoidCallback openUserInfo;
  final VoidCallback openVacancies;
  final VoidCallback openTutors;
  final VoidCallback openRelativesAdd;
  final VoidCallback openDating;
  final VoidCallback openAds;
  final VoidCallback openLogistics;
  final VoidCallback openPayTransfers;
  final VoidCallback openRestaurants;
  final VoidCallback openRailwayTickets;

  /// «Авиа билетлар» варағи ([showAirTicketsSheet]).
  final VoidCallback openAirTickets;

  /// «Суғурта» карточкаси ([homeInsuranceCard]); `null` — карточка йўқ.
  final HomeLiteCardData? insuranceCard;

  /// «Яқинларингиз…» изоҳидаги бонус ҳисоби (`relativesBonusProgress`); `null` — оддий изоҳ.
  final ({int n, int goal, int left})? relativesProgress;

  /// «Дўстларни таклиф қилинг» карточкасидаги бонус суммаси (сервердан, бутун сон); `null` — карточка йўқ.
  final int? inviteBonusAmount;

  /// «Telegram'да улашиш» варағи; `null` — карточка йўқ.
  final VoidCallback? openInviteShare;
}

/// [homeAdsServicesCardIds] тартибидаги карточкалар. Ҳар ID ЎЗ карточкасини қуради (ID бир хил); номаълум ID ёки маълумоти
/// йўқ карточка (`car_insurance` [HomeAdsServicesActions.insuranceCard]сиз) — карточка ЙЎҚ (эга 2026-12-14: аввал
/// номаълум ID «Кафе-ресторанлар» бўлиб чиқарди; тест қулфлайди).
List<HomeLiteCardData> buildHomeAdsServicesCards(
  BuildContext context, {
  required List<String> ids,
  required HomeAdsServicesActions a,
}) =>
    [
      for (final id in ids)
        if (_card(context, id, a) case final card?) card,
    ];

HomeLiteCardData? _card(BuildContext context, String id, HomeAdsServicesActions a) => switch (id) {
      // «Туғилган кунингизни киритинг» (эга 2026-11-27): сана йўқ — профилдаги мавжуд таҳрир экрани.
      'birth_date' => HomeLiteCardData(
          id: 'birth_date',
          title: context.tr('home_lite_birth_title'),
          caption: context.tr('home_lite_birth_caption'),
          icon: Icons.cake_rounded,
          fit: HomeLiteImageFit.contain,
          onTap: () {
            // Йўриқнома (эга 2026-12-20, G2): нима очилишини айтади (бир марта; профил шаклида).
            avaGuideTip(context, AvaGuideSections.birthday, AvaGuideTriggers.bdCard, anyScreen: true);
            a.openUserInfo();
          },
        ),
      // «Вакансиялар» (эга 2026-11-28): аввалги алоҳида бўлим ўрнига шу бўлимда.
      'vacancies' => HomeLiteCardData(
          id: 'vacancies',
          title: context.tr(kHomeAdsServicesCardTitleKeys['vacancies']!),
          caption: context.tr('home_lite_vacancies_caption'),
          imagePath: kHomeVacanciesCardImage,
          onTap: a.openVacancies,
        ),
      // «Ўқув марказлари ва репетиторлар» (эга 2026-11-28): фанлар → ўқитувчилар → Telegram.
      'tutors' => HomeLiteCardData(
          id: 'tutors',
          title: context.tr(kHomeAdsServicesCardTitleKeys['tutors']!),
          caption: context.tr('home_lite_tutors_caption'),
          icon: Icons.school_rounded,
          imagePath: kHomeTutorsCardImage,
          onTap: a.openTutors,
        ),
      // «Суғурта» — [homeInsuranceCard] → `carInsuranceHomeCard`; сервер босқичи ёки модул ёпиқ бўлса [ids]да йўқ.
      'car_insurance' => a.insuranceCard,
      // «Поезд чипталари» (эга 2026-12-14; 2026-12-19 дан «Транспорт ва логистика»да): расмий илова ([openRailwayTickets]).
      'railway_tickets' => HomeLiteCardData(
          id: 'railway_tickets',
          title: context.tr(kHomeTransportCardTitleKeys['railway_tickets']!),
          caption: context.tr('home_lite_railway_caption'),
          imagePath: kHomeRailwayTicketsCardImage,
          icon: Icons.train_rounded,
          fit: HomeLiteImageFit.cover,
          onTap: a.openRailwayTickets,
        ),
      // «Авиа билетлар» (эга 2026-12-14): Поезддан кейин; авиакомпаниялар расмий сайтлари варағи. Расм — эганинг
      // «AVA Авиачипталар» баннери (бутунлай кўринади, четлари ўша расм билан).
      'air_tickets' => HomeLiteCardData(
          id: 'air_tickets',
          title: context.tr(kHomeTransportCardTitleKeys['air_tickets']!),
          caption: context.tr('home_lite_air_caption'),
          imagePath: kHomeAirTicketsCardImage,
          icon: Icons.flight_takeoff_rounded,
          fit: HomeLiteImageFit.cover,
          onTap: a.openAirTickets,
        ),
      'relatives_bday' => HomeLiteCardData(
          id: 'relatives_bday',
          title: context.tr('hb_rel_home_title'),
          caption: switch (a.relativesProgress) {
            null => context.tr('hb_rel_home_caption'),
            final p => context
                .tr('hb_rel_progress')
                .replaceAll('{n}', '${p.n}')
                .replaceAll('{goal}', '${p.goal}')
                .replaceAll('{left}', '${p.left}'),
          },
          icon: Icons.cake_rounded,
          // Эга расми (2026-11-27): оила сурати — карточка расм ўрнини тўлиқ қоплайди.
          imagePath: kHomeRelativesCardImage,
          fit: HomeLiteImageFit.cover,
          onTap: a.openRelativesAdd,
        ),
      // «Дўстларни таклиф қилинг» (эга 2026-12-26): фақат бонус шу фойдаланувчи учун ёқилган ва сумма маълум бўлса.
      'invite_bonus' => _inviteBonusCard(context, a),
      // Эга 2026-11-29: сана йўқ — танишув ўрнида «18+, кўриш учун санангизни киритинг» (→ профил).
      'dating_birth' => HomeLiteCardData(
          id: 'dating_birth',
          title: context.tr('dating_birth_card_title'),
          caption: context.tr('dating_birth_card_caption'),
          imagePath: 'assets/images/home/card_dating_v1.webp',
          onTap: a.openUserInfo,
        ),
      'dating' => HomeLiteCardData(
          id: 'dating',
          title: context.tr(kHomeAdsServicesCardTitleKeys['dating']!),
          caption: context.tr('home_lite_dating_caption'),
          imagePath: 'assets/images/home/card_dating_v1.webp',
          onTap: a.openDating,
        ),
      'ads' => HomeLiteCardData(
          id: 'ads',
          title: context.tr(kHomeAdsServicesCardTitleKeys['ads']!),
          caption: context.tr('home_lite_ads_caption'),
          imagePath: 'assets/images/home/card_new_ads_v1.webp',
          onTap: a.openAds,
        ),
      'logistics' => HomeLiteCardData(
          id: 'logistics',
          title: context.tr(kHomeAdsServicesCardTitleKeys['logistics']!),
          caption: context.tr('home_lite_post_caption'),
          imagePath: 'assets/images/home/card_post_v1.webp',
          onTap: a.openLogistics,
        ),
      'pay' => HomeLiteCardData(
          id: 'pay',
          title: context.tr(kHomeAdsServicesCardTitleKeys['pay']!),
          caption: context.tr('home_lite_pay_caption'),
          imagePath: 'assets/images/home/card_pay_v1.webp',
          onTap: a.openPayTransfers,
        ),
      'restaurants' => HomeLiteCardData(
          id: 'restaurants',
          title: context.tr(kHomeAdsServicesCardTitleKeys['restaurants']!),
          caption: context.tr('home_lite_restaurants_caption'),
          imagePath: 'assets/images/home/card_restaurants_v1.webp',
          onTap: a.openRestaurants,
        ),
      _ => null,
    };

/// Сумма ёки амал йўқ — карточка ЙЎҚ (бонус ҳақида ҳеч нарса кўрсатилмайди).
HomeLiteCardData? _inviteBonusCard(BuildContext context, HomeAdsServicesActions a) {
  final amount = a.inviteBonusAmount;
  final open = a.openInviteShare;
  if (amount == null || amount <= 0 || open == null) return null;
  return HomeLiteCardData(
    id: 'invite_bonus',
    title: context.tr('invb_home_title'),
    caption: context.tr('invb_home_caption').replaceAll('{amount}', formatPrice(amount)),
    icon: Icons.send_rounded,
    fit: HomeLiteImageFit.contain,
    onTap: open,
  );
}
