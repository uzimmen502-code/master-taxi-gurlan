import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/payment_provider_launcher.dart';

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
