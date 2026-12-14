import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/service_config_holder.dart';
import '../../models/service_module_config.dart';

/// Home grid / promo uchun modul holati.
class HomeModuleGate {
  HomeModuleGate._();

  /// Hali implement qilinmagan modullar — hamkorlik taklifi.
  /// 'tire' 2026-11-02 дан «Менинг машинам» (AutoHubScreen) — очилиши админ «Хизматлар созламаси»да.
  static const placeholderModuleIds = {'car_wash'};

  static bool showInGrid(String moduleId) =>
      ServiceConfigHolder.isVisible(moduleId);

  static bool canOpen(String moduleId) {
    if (placeholderModuleIds.contains(moduleId)) return false;
    return ServiceConfigHolder.isOpenable(moduleId);
  }

  static void onTapBlocked(BuildContext context, String moduleId) {
    final status = placeholderModuleIds.contains(moduleId)
        ? ModuleStatus.comingSoon
        : ServiceConfigHolder.statusOf(moduleId);
    // «Ҳамкорлик» — ҳамкор излаймиз; «Тез кунда» — ўзимиз тайёрламоқдамиз.
    // Иккаласи ҳам очилмайди, фақат хабари бошқа.
    final msg = switch (status) {
      ModuleStatus.comingSoon => context.tr('home_coming_soon'),
      ModuleStatus.soon => context.tr('home_soon'),
      _ => context.tr('home_not_available'),
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  static VoidCallback gatedTap(
    BuildContext context,
    String moduleId,
    VoidCallback onOpen,
  ) {
    return () {
      if (!canOpen(moduleId)) {
        onTapBlocked(context, moduleId);
        return;
      }
      onOpen();
    };
  }
}

/// [HomeGatedOpener] очилиш тугагандан кейин ҳам иккинчи босишни шунча вақт эътиборсиз қолдиради (review F2, 2026-12-14:
/// илова пакет бўйича ~10 мс да очилади — 150 мс оралиқдаги одатий «икки босиш» иккинчи Play саҳифа / вкладка очарди).
const kHomeGatedOpenerCooldown = Duration(seconds: 1);

/// Ташқи илова/сайт очадиган карточка (эга 2026-12-14: «Поезд чипталари», «Авиа билетлар»): [HomeModuleGate] дарвозаси +
/// босиш қулфи. Модул ёпиқ бўлса — сабаби айтилади ([HomeModuleGate.onTapBlocked]), очилмайди; очилиш тугагунча ВА
/// ундан кейин [cooldown] давомида иккинчи босиш эътиборсиз (илова/сайт икки марта очилмасин). `open` хато ташласа —
/// қулф дарҳол очилади (ҳеч нарса очилмаган, қайта уриниш мумкин). [tap] даги `open` ШУ босиш ичида, ҳеч нарса
/// кутилмасдан чақирилади — вебда `window.open` попап блокерга тушмасин. Нусха ҳолат эгасида (`State`) яшайди.
class HomeGatedOpener {
  HomeGatedOpener(this.moduleId, {this.cooldown = kHomeGatedOpenerCooldown});

  final String moduleId;

  /// Очилиш тугагач қулф яна шунча сақланади.
  final Duration cooldown;

  bool _busy = false;

  /// Очилиш давом этяпти ёки танаффус тугамаган (иккинчи босиш эътиборсиз).
  bool get busy => _busy;

  Future<void> tap(BuildContext context, Future<void> Function() open) async {
    if (_busy) return;
    if (!HomeModuleGate.canOpen(moduleId)) {
      HomeModuleGate.onTapBlocked(context, moduleId);
      return;
    }
    _busy = true;
    try {
      await open();
    } catch (_) {
      _busy = false;
      rethrow;
    }
    if (cooldown <= Duration.zero) {
      _busy = false;
    } else {
      Timer(cooldown, () => _busy = false);
    }
  }
}
