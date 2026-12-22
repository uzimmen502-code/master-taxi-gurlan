import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../data/sm_lists_repository.dart' show SmOrdersLoader;
import '../data/supermarket_repository.dart' show smStorageBucket;
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_bazaar_widgets.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_group_screen.dart';
import 'sm_mixed_category_screen.dart';
import 'supermarket_home_screen.dart';

/// Йўналиш → категориялар (эга 2026-12-02, Озиқ-овқат): тепада йўналиш расми, остида категориялар рўйхати
/// (категория расми + ном + «›»). Расм фақат йўналиш ва категорияда — гуруҳларда йўқ (эга). Категория босилса —
/// шу категориянинг барча таклифлари гуруҳ чиплари билан ([SmMixedCategoryScreen]).
///
/// [bazaar] (эга 2026-12-23): «Виртуал бозор» барча йўналишларда — FOOD City ва Супермаркет ичидаги бошқа йўналишлар
/// битта шу экран орқали. Сукут «Бозор» ([SmBazaarView]), сарлавҳада «Бозор | Каталог»; «Каталог» — аввалги кўриниш
/// (аралаш йўналишда — [SmTaxonomy.departmentMixed] рўйхати, бошқасида — категориялар). Сават — битта контроллер,
/// режимлар орасида сақланади; айланиш ҳолати — PageStorage (шу маршрут ичида).
class SmDepartmentScreen extends StatefulWidget {
  const SmDepartmentScreen({
    super.key,
    required this.controller,
    required this.department,
    this.title,
    this.header = const [],
    this.bazaar = false,
    this.ordersLoader,
    this.storageBucket,
    this.push,
  });

  final SupermarketController controller;
  final SmDepartment department;

  /// Сарлавҳа ўрнига (FOODCity орқали очилганда, эга 2026-12-06); `null` — йўналиш номи (Супермаркет ичидан).
  final String? title;

  /// Рўйхат тепасидаги қўшимча қаторлар (FOODCity чиплари); Супермаркет ичидан очилганда — йўқ.
  final List<Widget> header;

  /// `true` — сукут «Бозор» ва «Бозор | Каталог» алмаштиргичи; `false` — фақат каталог (Супермаркет ичидаги
  /// «Озиқ-овқат» — ўзгармаган, эга 2026-12-23).
  final bool bazaar;

  /// Тест учун («Аввал олгансиз», [SmGroupScreen.ordersLoader]); бўлмаса — Firebase.
  final SmOrdersLoader? ordersLoader;

  /// Тест учун (гуруҳ расми ҳаволаси); бўлмаса — [smStorageBucket].
  final String? storageBucket;

  /// Бозордан гуруҳ экранини очиш (FOOD City — қайтгач эскирган маълумот янгиланади); `null` — оддий push.
  final Future<void> Function(Widget screen)? push;

  @override
  State<SmDepartmentScreen> createState() => _SmDepartmentScreenState();
}

class _SmDepartmentScreenState extends State<SmDepartmentScreen> {
  late bool _bazaar = widget.bazaar;
  late final String _bucket = widget.storageBucket ?? smStorageBucket();

  void _openGroup(SmGroup g) {
    final screen = SmGroupScreen(controller: widget.controller, group: g, bazaar: true, ordersLoader: widget.ordersLoader);
    final push = widget.push;
    unawaited(push != null ? push(screen) : Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final department = widget.department;
    final t = context.ava;
    final lang = context.contentLang;
    final title = widget.title ?? smDepartmentName(context, department, lang);
    final toggle = [if (widget.bazaar) SmModeToggle(bazaar: _bazaar, onChanged: (v) => setState(() => _bazaar = v))];
    if (widget.bazaar && !_bazaar) {
      // Аралаш йўналиш «Каталог»и — аввалги кўриниш (Супермаркет бош саҳифаси шу рўйхатни тўғридан-тўғри очарди).
      final mixed = c.taxonomy.departmentMixed(department);
      if (mixed != null) {
        return SmMixedCategoryScreen(
            controller: c, category: mixed, title: title, heroImageUrl: department.imageUrl, actions: toggle);
      }
    }
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        title: Text(title, key: const ValueKey('sm_dept_screen_title')),
        actions: [...toggle, SmCartAction(controller: c, onTap: () => smOpenCart(context, c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: c, onCart: () => smOpenCart(context, c)),
      body: _bazaar
          ? SmBazaarView(
              key: const ValueKey('sm_bz_view'),
              controller: c,
              department: department,
              header: widget.header,
              bucket: _bucket,
              onOpenGroup: _openGroup,
            )
          : ListenableBuilder(
              listenable: c,
              builder: (context, _) {
                final cats = c.taxonomy.categoriesOf(department);
                return ListView(
                  key: PageStorageKey('sm_dept_screen_${department.id}'),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    ...widget.header,
                    if (department.imageUrl.isNotEmpty) ...[
                      ClipRRect(
                        key: const ValueKey('sm_dept_hero'),
                        borderRadius: BorderRadius.circular(16),
                        child: AspectRatio(aspectRatio: 2.2, child: SmCoverImage(url: department.imageUrl, cacheWidth: 900)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    for (final cat in cats) ...[
                      _CategoryRow(
                        category: cat,
                        lang: lang,
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => SmMixedCategoryScreen(controller: c, category: cat))),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category, required this.lang, required this.onTap});

  final SmCategory category;
  final String lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return Material(
      key: ValueKey('sm_dept_cat_${category.id}'),
      color: t.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 10, 6),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 84,
                height: 60,
                child: category.imageUrl.isNotEmpty
                    ? SmCoverImage(url: category.imageUrl, cacheWidth: 240)
                    : ColoredBox(color: t.brandSoft, child: Icon(smCategoryIcon(category.icon), color: t.brandText)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(category.name(lang),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: t.ink)),
            ),
            Icon(Icons.chevron_right_rounded, color: t.ink3),
          ]),
        ),
      ),
    );
  }
}
