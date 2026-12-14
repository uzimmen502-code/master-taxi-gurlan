import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/payment_provider_launcher.dart';
import '../home_module_gate.dart';

/// «Поезд чипталари» карточкаси расми — «O'zbekiston temir yo'llari» баннери (эга расми 2026-12-14, кечқурун; 720×405
/// webp; аввал — логотипнинг вектор нусхаси `assets/images/services/service_railway_uty.svg`, генератор
/// `tools/make_railway_uty_logo_svg.py`). Карточкада бутунлай кўринади ([HomeLiteImageFit.cover]).
const kHomeRailwayTicketsCardImage = 'assets/images/home/card_railway_uty_v1.webp';

/// «Авиа билетлар» карточкаси расми — «AVA Авиачипталар» баннери (эга расми 2026-12-14; 720×405 webp). Карточкада
/// бутунлай кўринади ([HomeLiteImageFit.cover] — contain + четлари ўша расм билан).
const kHomeAirTicketsCardImage = 'assets/images/home/card_air_tickets_v1.webp';

/// «Поезд чипталари» (эга 2026-12-14): «Ўзбекистон темир йўллари»нинг расмий чипта иловаси ([kUzRailwayTicketsApp]) —
/// Click / Payme / Paynet тугмаларининг ўша механизми ([openExternalApp]: илова бўлса — илова, бўлмаса — дўкон / расмий
/// сайт). Ҳеч нарса очилмаса — «Иловани очиб бўлмади». Матн ва [ScaffoldMessenger] биринчи кутишдан ОЛДИН олинади;
/// [openExternalApp] шу босиш ичида СИНХРОН чақирилади (вебда попап блокер). [openApp] — тест учун.
Future<void> openRailwayTickets(BuildContext context, {Future<bool> Function(ExternalApp app)? openApp}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final failedText = context.tr('railway_open_failed');
  final opened = await (openApp ?? openExternalApp)(kUzRailwayTicketsApp);
  if (!opened && context.mounted) {
    messenger?.showSnackBar(SnackBar(content: Text(failedText)));
  }
}

/// «Поезд чипталари» / «Авиа билетлар» карточкаларининг босиш амаллари (эга 2026-12-14; review F1): модул дарвозаси ва
/// босиш қулфи ([HomeGatedOpener]) ШУ ерда — бош саҳифа фақат [railway] / [air] ни чақиради, боғланиш тестланади.
/// Дарвоза — ягона назорат: «Ҳамкорлик» / «Тез кунда» ҳолатидаги карточка КЎРИНАДИ, лекин очилмайди. Нусха `State`да
/// яшайди (қулф ҳолати). [openRailway], [openAir] — тест учун (сукут: [openRailwayTickets], [showAirTicketsSheet]).
class HomeTravelTicketsOpeners {
  HomeTravelTicketsOpeners({
    Future<void> Function(BuildContext context)? openRailway,
    Future<void> Function(BuildContext context)? openAir,
  })  : _openRailway = openRailway ?? openRailwayTickets,
        _openAir = openAir ?? showAirTicketsSheet;

  final Future<void> Function(BuildContext context) _openRailway;
  final Future<void> Function(BuildContext context) _openAir;

  /// Модул `railway_tickets` — расмий илова.
  final railwayOpener = HomeGatedOpener('railway_tickets');

  /// Модул `air_tickets` — авиакомпаниялар варағи (қулф варақ ёпилгунча).
  final airOpener = HomeGatedOpener('air_tickets');

  /// «Поезд чипталари» карточкаси босилди: дарвоза + қулф; илова шу босиш ичида очилади (кутишсиз).
  Future<void> railway(BuildContext context) => railwayOpener.tap(context, () => _openRailway(context));

  /// «Авиа билетлар» карточкаси босилди: дарвоза + қулф (варақ ёпилгунча иккинчи варақ очилмайди).
  Future<void> air(BuildContext context) => airOpener.tap(context, () => _openAir(context));
}

/// «Авиа билетлар» рўйхатидаги авиакомпания — расмий сайти билан (эга 2026-12-14).
@immutable
class AirlineSite {
  const AirlineSite({
    required this.id,
    required this.name,
    required this.url,
    required this.image,
    this.checkCarrier = false,
  });

  /// Калит (`air_option_<id>`) ва лог учун.
  final String id;

  /// Бренд номи — таржима қилинмайди.
  final String name;

  /// Авиакомпаниянинг ўз расмий сайти (воситачи эмас).
  final String url;

  /// Варақдаги расм (эга расми 2026-12-14; 960×540 webp, 16:9).
  final String image;

  /// Изоҳ ўрнида «брон пайтида рейсни қайси компания бажаришини текширинг» (эга 2026-12-14, Fly Khiva: давлат
  /// реестрида «Fly Khiva Group» гувоҳномаси юк ташиш учун кўрсатилган — йўловчи рейсининг ташувчиси брон саҳифасида
  /// текширилади).
  final bool checkCarrier;
}

/// «Авиа билетлар» — ЯГОНА манба, эга жадвали ва тартиби (2026-12-14). Фақат авиакомпанияларнинг РАСМИЙ сайтлари:
/// EasyBooking ва бошқа воситачи ҳаволалари ЙЎҚ (эга қоидаси 2026-12-14). AVA чипта сотмайди.
const kAirlineSites = <AirlineSite>[
  AirlineSite(
      id: 'uzairways',
      name: 'Uzbekistan Airways',
      url: 'https://www.uzairways.com/en',
      image: 'assets/images/home/air_uzairways_v1.webp'),
  AirlineSite(
      id: 'qanot_sharq',
      name: 'Qanot Sharq',
      url: 'https://qanotsharq.com/uz',
      image: 'assets/images/home/air_qanot_sharq_v1.webp'),
  AirlineSite(
      id: 'centrum_air',
      name: 'Centrum Air',
      url: 'https://centrum-air.com/en',
      image: 'assets/images/home/air_centrum_air_v1.webp'),
  AirlineSite(
      id: 'silk_avia',
      name: 'Silk Avia',
      url: 'https://silk-avia.com/en/',
      image: 'assets/images/home/air_silk_avia_v1.webp'),
  AirlineSite(
      id: 'air_samarkand',
      name: 'Air Samarkand',
      url: 'https://airsamarkand.com/',
      image: 'assets/images/home/air_air_samarkand_v1.webp'),
  AirlineSite(
      id: 'fly_khiva',
      name: 'Fly Khiva',
      url: 'https://www.flykhiva.uz/',
      image: 'assets/images/home/air_fly_khiva_v1.webp',
      checkCarrier: true),
];

/// Сайт очувчи — сукут [openExternalUrl]; тест учун сохта.
typedef AirlineSiteOpener = Future<bool> Function(String url, {required String id});

/// «Авиа билетлар» варағи (эга 2026-12-14): сарлавҳа, [kAirlineSites] — эга расмлари билан карточкалар (2 устун,
/// кенг экранда 3; расм 16:9 + номи + «Расмий сайт»; [AirlineSite.checkCarrier] — ташувчини текшириш эслатмаси), остида
/// «AVA фақат йўналтиради». Карточка босилса варақ ёпилади ва сайт ташқарида ДАРҲОЛ очилади ([openExternalUrl]; вебда —
/// янги вкладка, кутишсиз: попап блокер). Очилмаса — «Сайтни очиб бўлмади». Логда фақат `app=air_tickets:<id>`
/// (шахсий маълумотсиз). Варақ ёпилганда тугайди. [openSite] — тест учун.
Future<void> showAirTicketsSheet(BuildContext context, {AirlineSiteOpener? openSite}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final failedText = context.tr('air_open_failed');
  final open = openSite ?? (String url, {required String id}) => openExternalUrl(url, id: id);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final c = ctx.ava;
      return SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('air_tickets_sheet'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(ctx.tr('air_sheet_title'), style: AvaText.homeCardTitle.copyWith(color: c.ink)),
              ),
              LayoutBuilder(builder: (context, box) {
                const gap = 12.0, pad = 16.0;
                final cols = box.maxWidth >= 600 ? 3 : 2;
                final w = (box.maxWidth - 2 * pad - (cols - 1) * gap) / cols;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: pad),
                  child: Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final a in kAirlineSites)
                        SizedBox(
                          width: w,
                          child: _AirlineCard(
                            site: a,
                            subtitle: ctx.tr(a.checkCarrier ? 'air_check_carrier' : 'air_official_site'),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              // Кутишсиз: вебда window.open шу босиш ичида чақирилади.
                              unawaited(open(a.url, id: 'air_tickets:${a.id}').then((ok) {
                                if (!ok) messenger?.showSnackBar(SnackBar(content: Text(failedText)));
                              }));
                            },
                          ),
                        ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                  ctx.tr('air_sheet_note'),
                  key: const ValueKey('air_sheet_note'),
                  style: AvaText.homeCardCaption.copyWith(color: c.ink2),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Варақдаги авиакомпания карточкаси: расм (16:9, юмалоқ четли) + номи + изоҳ ва «ташқарида очилади» белгиси.
/// Бутун карточка — битта босиш жойи (`air_option_<id>`).
class _AirlineCard extends StatelessWidget {
  const _AirlineCard({required this.site, required this.subtitle, required this.onTap});

  final AirlineSite site;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final radius = BorderRadius.circular(14);
    return Material(
      color: c.surface,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('air_option_${site.id}'),
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: c.line)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.asset(
                  site.image,
                  key: ValueKey('air_image_${site.id}'),
                  fit: BoxFit.cover,
                  cacheWidth: 640,
                  errorBuilder: (_, __, ___) => ColoredBox(
                    color: c.surface2,
                    child: Center(child: Icon(Icons.flight_rounded, color: c.ink2)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Узун ном («Uzbekistan Airways») кесилмасин — бир қаторда кичрайади.
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(site.name, maxLines: 1, style: AvaText.homeCardTitle.copyWith(color: c.ink)),
                          ),
                          const SizedBox(height: 2),
                          // Fly Khiva эслатмаси (ташувчини текшириш) тўлиқ кўринсин — 4 қаторгача.
                          Text(subtitle,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: AvaText.homeCardCaption.copyWith(color: c.ink2)),
                        ],
                      ),
                    ),
                    Icon(Icons.open_in_new_rounded, size: 18, color: c.ink3),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
