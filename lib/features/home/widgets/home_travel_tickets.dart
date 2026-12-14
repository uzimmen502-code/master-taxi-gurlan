import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/payment_provider_launcher.dart';
import '../home_module_gate.dart';

/// «Поезд чипталари» карточкаси расми — «Ўзбекистон темир йўллари» логотипининг вектор нусхаси (эга 2026-12-14;
/// генератор `tools/make_railway_uty_logo_svg.py`). Карточкада кулранг ўрин ўртасида ([HomeLiteImageFit.contain]).
const kHomeRailwayTicketsCardImage = 'assets/images/services/service_railway_uty.svg';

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
  const AirlineSite({required this.id, required this.name, required this.url, this.checkCarrier = false});

  /// Калит (`air_option_<id>`) ва лог учун.
  final String id;

  /// Бренд номи — таржима қилинмайди.
  final String name;

  /// Авиакомпаниянинг ўз расмий сайти (воситачи эмас).
  final String url;

  /// Изоҳ ўрнида «брон пайтида рейсни қайси компания бажаришини текширинг» (эга 2026-12-14, Fly Khiva: давлат
  /// реестрида «Fly Khiva Group» гувоҳномаси юк ташиш учун кўрсатилган — йўловчи рейсининг ташувчиси брон саҳифасида
  /// текширилади).
  final bool checkCarrier;
}

/// «Авиа билетлар» — ЯГОНА манба, эга жадвали ва тартиби (2026-12-14). Фақат авиакомпанияларнинг РАСМИЙ сайтлари:
/// EasyBooking ва бошқа воситачи ҳаволалари ЙЎҚ (Air Samarkand ўз брони ишламаганда сотувни EasyBooking'да кўрсатган —
/// биз барибир фақат расмий сайтга йўналтирамиз). AVA чипта сотмайди.
const kAirlineSites = <AirlineSite>[
  AirlineSite(id: 'uzairways', name: 'Uzbekistan Airways', url: 'https://www.uzairways.com/en'),
  AirlineSite(id: 'qanot_sharq', name: 'Qanot Sharq', url: 'https://qanotsharq.com/uz'),
  AirlineSite(id: 'centrum_air', name: 'Centrum Air', url: 'https://centrum-air.com/en'),
  AirlineSite(id: 'silk_avia', name: 'Silk Avia', url: 'https://silk-avia.com/en/'),
  AirlineSite(id: 'air_samarkand', name: 'Air Samarkand', url: 'https://airsamarkand.com/'),
  AirlineSite(id: 'fly_khiva', name: 'Fly Khiva', url: 'https://www.flykhiva.uz/', checkCarrier: true),
];

/// Сайт очувчи — сукут [openExternalUrl]; тест учун сохта.
typedef AirlineSiteOpener = Future<bool> Function(String url, {required String id});

/// «Авиа билетлар» варағи (эга 2026-12-14): сарлавҳа, [kAirlineSites] (номи + «Расмий сайт»; [AirlineSite.checkCarrier]
/// — ташувчини текшириш эслатмаси), остида «AVA фақат йўналтиради». Қатор босилса варақ ёпилади ва сайт ташқарида
/// ДАРҲОЛ очилади ([openExternalUrl]; вебда — янги вкладка, кутишсиз: попап блокер). Очилмаса — «Сайтни очиб бўлмади».
/// Логда фақат `app=air_tickets:<id>` (шахсий маълумотсиз). Варақ ёпилганда тугайди. [openSite] — тест учун.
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
              for (final a in kAirlineSites)
                ListTile(
                  key: ValueKey('air_option_${a.id}'),
                  leading: Icon(Icons.flight_rounded, color: c.ink2),
                  title: Text(a.name),
                  subtitle: Text(ctx.tr(a.checkCarrier ? 'air_check_carrier' : 'air_official_site')),
                  trailing: Icon(Icons.open_in_new_rounded, color: c.ink3),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    // Кутишсиз: вебда window.open шу босиш ичида чақирилади.
                    unawaited(open(a.url, id: 'air_tickets:${a.id}').then((ok) {
                      if (!ok) messenger?.showSnackBar(SnackBar(content: Text(failedText)));
                    }));
                  },
                ),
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
