import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../home_directions.dart' show kHomeAllServicesTitleKey;
import '../home_module_gate.dart';
import 'ava_section.dart' show HomeSectionLink, kHomeSectionLinkStyle;
import 'service_spotlight_item.dart';

/// Бош саҳифадаги «Барча хизматлар ›» (эга, 2026-11-16; 2026-11-27 — қидирув тагига кўчирилди;
/// 2026-11-28 — алоҳида қатор эмас, «Бозорлар» сарлавҳаси қаторининг ўнг четидаги матн-ҳавола,
/// [HomeLiteSection.titleTrailing]).
///
/// Аввал бу ерда OLX услубидаги 2 қаторли доира плиткалар қатори (`HomeServicesOlxRow`)
/// турарди; эга қарори билан плиткалар бош саҳифадан олиб ташланди — хизматларга фақат
/// шу сарлавҳа орқали «Барча хизматлар» экранида ([AllServicesScreen]) кирилади.
/// Плиткалар у экранда сақланган.
///
/// Дарвоза: аввалгидек — [items] ичида [HomeModuleGate.showInGrid] бўйича биронта ҳам
/// кўринадиган хизмат бўлмаса, сарлавҳа ҳам чиқмайди. Админ модулни ёқиб/ўчирганда
/// ўзи янгиланади.
class HomeAllServicesHeader extends StatefulWidget {
  const HomeAllServicesHeader({
    super.key,
    required this.items,
    this.onTap,
  });

  final List<ServiceSpotlightItem> items;

  /// Босилса — «Барча хизматлар» экрани.
  final VoidCallback? onTap;

  /// Ёзув услуби — ҳавола 14/600 (бўлим сарлавҳаси 18/600 дан иккинчи даража), ранги randText`r
  /// (эга 2026-11-28: «интерфейс ёзуви»; аввал 2026-11-27 да алоҳида қатор 16/600 эди).
  static const TextStyle titleStyle = kHomeSectionLinkStyle;

  /// Қатор баландлиги (камида) — бармоқ билан босишга қулай.
  static const double minHeight = 48;

  @override
  State<HomeAllServicesHeader> createState() => _HomeAllServicesHeaderState();
}

class _HomeAllServicesHeaderState extends State<HomeAllServicesHeader> {
  VoidCallback? _configListener;

  @override
  void initState() {
    super.initState();
    _configListener = () {
      if (mounted) setState(() {});
    };
    ServiceConfigHolder.revision.addListener(_configListener!);
  }

  @override
  void dispose() {
    if (_configListener != null) {
      ServiceConfigHolder.revision.removeListener(_configListener!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anyVisible =
        widget.items.any((e) => HomeModuleGate.showInGrid(e.gate));
    if (!anyVisible) return const SizedBox.shrink();

    // Эга 2026-11-28: «интерфейс ёзувига айлантир ва Бозорлар сарлавҳаси қаторига ўнг томонига чеккага
    // жойлаштир» — тугма кўриниши йўқ; эга 2026-11-29: ягона ҳавола услуби ([HomeSectionLink] — «Барчаси ›» билан
    // бир хил: 14/600 brandText + қалин стрелка, босиш ≥ 48). Ўлчамни ота-она беради ([HomeSectionFrame]).
    return HomeSectionLink(
      label: context.tr(kHomeAllServicesTitleKey),
      onTap: widget.onTap,
      inkKey: const ValueKey('home_all_services_header'),
      labelKey: const ValueKey('home_all_services_title'),
      arrowKey: const ValueKey('home_all_services_chevron'),
    );
  }
}
