import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../data/gold_publish_mode.dart';
import '../gold_theme.dart';
import 'gold_widgets.dart' show GoldPillButton;

/// «Эълон жойланди. Яна маҳсулот қўшасизми?» (эга 2026-12-18, 2-тур) — ЯНГИ тилла эълони нашр қилингач (ихтиёрий
/// 10 с видео қадамидан кейин) чиқадиган пастки ойна, тилла (қора/олтин) мавзусида. Натижа: `true` — «Яна қўшиш»
/// (шу бўлим билан янги форма), `false` — «Тайёр» ёки ойна ёпилди (бозорга қайтиш). Таҳрирда чиқмайди.
///
/// Ойна қайси экрандан чақирилса ҳам (тилла бозори, «＋» → дўкон → «Тилла» чипи) бир хил кўринади: фон ва мавзу
/// шу ерда берилади (чақирувчи экран мавзусига боғлиқ эмас).
Future<bool> showGoldAddMoreSheet(BuildContext context) async {
  // Форма очилганда олдиндан ўқилган ([GoldPublishMode.isAuto]) — ойна кутмасдан очилади.
  final auto = GoldPublishMode.cached;
  final r = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: GoldDark.surface,
    // Паст экран / катта шрифт: ойна мазмунига қараб ўсади, сиғмаса — айланади (9/16 чегарасида қирқилмайди).
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (_) => GoldMarketTheme(child: GoldAddMoreSheet(autoApprove: auto)),
  );
  return r == true;
}

/// [showGoldAddMoreSheet] мазмуни (тест ва кўрик учун алоҳида).
class GoldAddMoreSheet extends StatelessWidget {
  const GoldAddMoreSheet({super.key, this.autoApprove = false});

  /// `settings/app.shopItemAutoApprove` ([GoldPublishMode]) — изоҳ матнини танлайди.
  final bool autoApprove;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('gold-add-more-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: GoldDark.line, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 18),
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(gradient: GoldDark.goldGradient, shape: BoxShape.circle),
              child: const Icon(Icons.check_rounded, color: GoldDark.goldInk, size: 34),
            ),
            const SizedBox(height: 14),
            Text(
              context.tr('gold_added_title'),
              key: const ValueKey('gold-add-more-title'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: GoldDark.gold, fontSize: 20, fontWeight: FontWeight.w800, height: 1.2),
            ),
            const SizedBox(height: 6),
            // Авто тасдиқ ёқиқ — «бир неча сониядан кейин бозорда кўринади», қўлда — «текширувдан кейин чиқади».
            Text(
              context.tr(GoldPublishMode.hintKey(autoApprove)),
              key: const ValueKey('gold-add-more-hint'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: GoldDark.muted, fontSize: 13, height: 1.3),
            ),
            const SizedBox(height: 14),
            Text(
              context.tr('gold_added_question'),
              key: const ValueKey('gold-add-more-question'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: GoldDark.ink, fontSize: 17, fontWeight: FontWeight.w700, height: 1.25),
            ),
            const SizedBox(height: 18),
            GoldPillButton(
              key: const ValueKey('gold-add-more-yes'),
              label: context.tr('gold_add_more'),
              icon: Icons.add_rounded,
              onTap: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 10),
            GoldPillButton(
              key: const ValueKey('gold-add-more-done'),
              label: context.tr('gold_add_more_done'),
              icon: null,
              primary: false,
              onTap: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
  }
}
