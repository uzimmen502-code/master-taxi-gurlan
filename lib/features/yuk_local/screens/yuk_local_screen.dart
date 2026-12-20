import 'package:flutter/material.dart';

import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../home/home_screen.dart' show needPhoneForAction;
import '../../yuk_shared/yuk_module_scaffold.dart';
import 'yuk_local_nearby_panel.dart';

/// «Туман ичида юк» модули — кириш экрани (moduleId `yuk_local`).
/// GPS асосида яқин юк машиналари каталоги + «Юким бор» эълонлари.
class YukLocalScreen extends StatelessWidget {
  const YukLocalScreen({
    super.key,
    this.openPublish = false,
    this.highlightListingId,
  });

  /// «＋» → «Юк ташувчи»: очилиши билан янги эълон варағини кўрсатади.
  final bool openPublish;

  /// Пуш («муддати тугамоқда») ёки бош саҳифа қатори: шу эълон деталини очади.
  final String? highlightListingId;

  @override
  Widget build(BuildContext context) {
    // «Бу экран ҳақида» (эга 2026-12-20, G2) — экран тури.
    return AvaBubbleScope(module: AvaBubbleModules.yukLocal, child: YukModuleScaffold(
      // Сарлавҳа оддий ҳарфда (эга 2026-12-20); бош саҳифа плиткаси ўз калитида қолади.
      titleKey: 'yuk_lc_title',
      light: true,
      builder: (context, owner, name) => YukLocalNearbyPanel(
        ownerId: owner.id,
        // Эълонга ХОМ исм ёзилади: `name` — экран учун «Сиз» fallback'и,
        // у бошқаларга эълон эгаси номи бўлиб кўринарди.
        ownerName: owner.name,
        ownerPhone: owner.phone,
        openPublishOnStart: openPublish,
        highlightListingId: highlightListingId,
        // Меҳмон: рақам/эълон — мавжуд «телефон керак» оқими (хабар + профил).
        onRegister: () => needPhoneForAction(context),
      ),
    ));
  }
}
