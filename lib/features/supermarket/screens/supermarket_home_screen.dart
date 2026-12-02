import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_selector.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../data/sm_lists_repository.dart';
import '../domain/sm_offer.dart';
import '../partner/sm_partner_registration.dart' show SmBecomePartnerBanner;
import '../domain/sm_search.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_cart_screen.dart';
import 'sm_department_screen.dart';
import 'sm_group_screen.dart';
import 'sm_mixed_category_screen.dart';
import 'sm_order_history_screen.dart';
import 'sm_basket_screen.dart';

/// Категория иконкаси: сервер `icon` калити (seed `supermarket_taxonomy_v1.json`: meat, grain, vegetable,
/// fruit, oil, dairy, egg, drink, household; v3 — holiday) → Material иконка; номаълум — умумий.
IconData smCategoryIcon(String key) => switch (key) {
      'meat' => Icons.kebab_dining_outlined,
      'grain' => Icons.rice_bowl_outlined,
      'vegetable' => Icons.eco_outlined,
      'fruit' => Icons.apple_outlined,
      'oil' => Icons.water_drop_outlined,
      'dairy' => Icons.local_drink_outlined,
      'egg' => Icons.egg_outlined,
      'drink' => Icons.local_cafe_outlined,
      'household' => Icons.cleaning_services_outlined,
      'holiday' => Icons.celebration_outlined,
      _ => Icons.local_grocery_store_outlined,
    };

/// Супермаркетни очиш (илдиз маршрут номи билан — «Каталог» шу ергача қайтаради).
/// [initialGroupId] — юклангач шу гуруҳ экрани очилади (Аралашдаги AVA маҳсулотидан келганда).
Future<void> openSupermarket(BuildContext context, {SupermarketController? controller, String? initialGroupId}) =>
    openSupermarketWith(Navigator.of(context), controller: controller, initialGroupId: initialGroupId);

/// [NavigatorState] орқали (push навигацияси учун). [initialWeeklyListId] — юклангач «Ҳафталик сават» ва шу рўйхат.
Future<void> openSupermarketWith(
  NavigatorState nav, {
  SupermarketController? controller,
  String? initialGroupId,
  String? initialWeeklyListId,
}) {
  return nav.push(MaterialPageRoute<void>(
    settings: const RouteSettings(name: kSmHomeRouteName),
    builder: (_) => SupermarketHomeScreen(
      controller: controller,
      initialGroupId: initialGroupId,
      initialWeeklyListId: initialWeeklyListId,
    ),
  ));
}

void smOpenCart(BuildContext context, SupermarketController controller) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SmCartScreen(controller: controller)));
}

/// 1-экран: Супермаркет бош саҳифаси (эга 2026-11-20).
class SupermarketHomeScreen extends StatefulWidget {
  const SupermarketHomeScreen({
    super.key,
    this.controller,
    this.pickArea,
    this.initialGroupId,
    this.initialWeeklyListId,
    this.listsStore,
    this.ordersLoader,
  });

  final String? initialGroupId;

  /// Ҳафталик эслатма push'идан: юклангач шу рўйхат очилади.
  final String? initialWeeklyListId;

  /// Тест учун (Ҳафталик сават / Буюртмаларим); бўлмаса — Firebase.
  final SmListsStore? listsStore;
  final SmOrdersLoader? ordersLoader;

  /// Тест учун; бўлмаса — янги контроллер (Firebase).
  final SupermarketController? controller;

  /// Тест учун; бўлмаса — мавжуд [GeoAreaPickScreen].
  final Future<GeoArea?> Function(BuildContext context)? pickArea;

  @override
  State<SupermarketHomeScreen> createState() => _SupermarketHomeScreenState();
}

class _SupermarketHomeScreenState extends State<SupermarketHomeScreen> {
  late final SupermarketController _c = widget.controller ?? SupermarketController();
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _c.load().then((_) => _openInitialGroup());
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openInitialGroup());
    }
  }

  void _openInitialGroup() {
    // Ҳафталик эслатма (эга 2026-11-28): ягона саватча; id бошқа рўйхатники бўлса — саватча ўша рўйхатни очади.
    final listId = widget.initialWeeklyListId;
    if (mounted && listId != null) {
      _push(SmBasketScreen(controller: _c, store: widget.listsStore, openListId: listId));
      return;
    }
    final id = widget.initialGroupId;
    if (!mounted || id == null) return;
    final g = _c.taxonomy.group(id);
    if (g == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SmGroupScreen(controller: _c, group: g)));
  }

  @override
  void dispose() {
    _search.dispose();
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  void _openDepartment(SmDepartment d) {
    if (d.isOpen) {
      final mixed = _c.taxonomy.departmentMixed(d);
      _push(mixed != null
          ? SmMixedCategoryScreen(
              controller: _c, category: mixed, title: smDepartmentName(context, d, context.contentLang), heroImageUrl: d.imageUrl)
          : SmDepartmentScreen(controller: _c, department: d));
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(key: const ValueKey('sm_dept_soon_snack'), content: Text(context.tr('sm_soon'))));
  }

  void _push(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(context.tr('sm_title')),
        actions: [SmCartAction(controller: _c, onTap: () => smOpenCart(context, _c))],
      ),
      bottomNavigationBar: SmBottomBar(controller: _c, onCart: () => smOpenCart(context, _c)),
      body: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          if (_c.loading && _c.taxonomy.categories.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_c.loadErrorKey != null && _c.taxonomy.categories.isEmpty) {
            return _ErrorView(textKey: _c.loadErrorKey!, onRetry: _c.load);
          }
          final lang = context.contentLang;
          return ListView(
            key: const PageStorageKey('sm_home_list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              // Манзил ва туман огоҳлантириши олиб ташланди (эга 2026-12-01: ҳудуд админ орқали бошқарилади).
              TextField(
                key: const ValueKey('sm_search'),
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 16),
                decoration: InputDecoration(
                  hintText: context.tr('sm_search_hint'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: context.tr('sm_clear'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(() {
                            _search.clear();
                            _query = '';
                          }),
                        ),
                  filled: true,
                  fillColor: c.surface,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
                  enabledBorder:
                      OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
                ),
              ),
              const SizedBox(height: 14),
              if (_query.trim().isNotEmpty)
                ..._searchResults(context, lang)
              else ...[
                // Эга 2026-12-01: бош экран йўналишлар билан бошланади (сукут 5 та; «Ўғитлар ва уруғлар» олиб ташланди); «Озиқ-овқат» — маҳсулотлар витринаси.
                GridView.count(
                  key: const ValueKey('sm_departments'),
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.74,
                  children: [
                    for (final d in _c.taxonomy.departments)
                      SmDepartmentTile(department: d, lang: lang, onTap: () => _openDepartment(d)),
                  ],
                ),
                const SizedBox(height: 16),
                // Пастки қаторда фақат «Қайта харид» (эга 2026-12-01); ҳафталик/байрам саватчаси бошқа жойлардан очилади.
                // Эга 2026-12-01: «Гуруч — деҳқондан тўғридан-тўғри» карусели (деҳқон гуруҳлари — админ «Деҳқонлар» табида;
                // бўлим ёпиқ бўлса кўринмайди).
                _FarmerCarousel(
                  groups: [
                    if (_c.access.farmerDirect.enabled)
                      for (final id in _c.access.farmerDirect.groupIds)
                        if (_c.taxonomy.group(id) != null) _c.taxonomy.group(id)!,
                  ],
                  lang: lang,
                  onOpen: (g) => _push(SmGroupScreen(controller: _c, group: g)),
                ),
                _ReorderTile(onTap: () => _push(SmOrderHistoryScreen(controller: _c, loader: widget.ordersLoader))),
                // Эга 2026-12-03: бош экраннинг пастида — «AVA ҳамкори бўлинг!» (ҳамкор бўлса — «Ҳамкор кабинети»).
                SmBecomePartnerBanner(state: _c.access.partnerState),
              ],
            ],
          );
        },
      ),
    );
  }

  List<Widget> _searchResults(BuildContext context, String lang) {
    final groups = smSearchGroups(_c.taxonomy, _c.offersByGroup, _query);
    if (groups.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(context.tr('sm_search_none'),
              key: const ValueKey('sm_search_none'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
        ),
      ];
    }
    return [
      for (final g in groups) ...[
        SmGroupRow(controller: _c, group: g, lang: lang),
        const SizedBox(height: 8),
      ],
    ];
  }
}

/// Гуруҳ қатори (категория ва қидирув натижаси учун умумий): расм, ном, навлар, «… дан».
class SmGroupRow extends StatelessWidget {
  const SmGroupRow({super.key, required this.controller, required this.group, required this.lang});

  final SupermarketController controller;
  final SmGroup group;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final offers = controller.offersByGroup[group.id] ?? const <SmOffer>[];
    final cheapest = smCheapestActivePrice(offers);
    final sorted = smSortOffersAsc(offers);
    final image = sorted.map((o) => o.imageUrl).firstWhere((u) => u.isNotEmpty, orElse: () => '');
    final varieties = smVarieties(offers)
        .where((v) => v.names.isNotEmpty)
        .map((v) => localizedName(v.names, lang))
        .take(3)
        .join(', ');
    return Material(
      key: ValueKey('sm_group_${group.id}'),
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SmGroupScreen(controller: controller, group: group),
        )),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SmThumb(url: image),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.name(lang),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink)),
                    // «Гуруч — деҳқондан тўғридан-тўғри» (эга 2026-11-29): сотув манбаи, энг арзон нарх ваъдаси эмас.
                    if (controller.access.farmerDirect.enabled && controller.access.farmerDirect.isFarmerGroup(group.id))
                      Text(context.tr('sm_farmer_row_caption'),
                          key: ValueKey('sm_farmer_row_${group.id}'),
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ok)),
                    if (varieties.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(varieties,
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: c.ink2)),
                    ],
                    const SizedBox(height: 4),
                    if (offers.isEmpty)
                      Text(context.tr('sm_group_soon'),
                          key: ValueKey('sm_group_soon_${group.id}'), style: TextStyle(fontSize: 14, color: c.ink2))
                    else
                    Text(
                      cheapest == null
                          ? context.tr('sm_out_of_stock')
                          : context
                              .tr('sm_price_from')
                              .replaceAll('{price}', smPricePerUnit(context, cheapest, group.unit)),
                      key: ValueKey('sm_group_price_${group.id}'),
                      style: TextStyle(
                        fontSize: cheapest == null ? 14 : 17,
                        fontWeight: cheapest == null ? FontWeight.w400 : FontWeight.w700,
                        color: cheapest == null ? c.ink2 : c.ink,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.ink3),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Қайта харид»: аввалги буюртмалар (жорий нархлар билан солиштириб саватга қўшиш — [SmOrderHistoryScreen]).
/// Деҳқон гуруҳлари карусели: ҳар гуруҳ — битта слайд («{гуруҳ} — деҳқондан тўғридан-тўғри»), бир нечта бўлса нуқталар.
class _FarmerCarousel extends StatefulWidget {
  const _FarmerCarousel({required this.groups, required this.lang, required this.onOpen});

  final List<SmGroup> groups;
  final String lang;
  final ValueChanged<SmGroup> onOpen;

  @override
  State<_FarmerCarousel> createState() => _FarmerCarouselState();
}

class _FarmerCarouselState extends State<_FarmerCarousel> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.groups.isEmpty) return const SizedBox.shrink();
    final c = context.ava;
    return Padding(
      key: const ValueKey('sm_farmer_carousel'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(children: [
        SizedBox(
          height: 128,
          child: PageView(
            onPageChanged: (i) => setState(() => _page = i),
            children: [
              for (final g in widget.groups)
                Material(
                  key: ValueKey('sm_farmer_slide_${g.id}'),
                  color: c.brandSoft,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => widget.onOpen(g),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(context.tr('sm_farmer_group_title').replaceAll('{group}', g.name(widget.lang)),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.ink)),
                              const SizedBox(height: 4),
                              Text(context.tr('sm_home_farmer_sub'),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.ink2)),
                              const SizedBox(height: 8),
                              Text('${context.tr('sm_home_farmer_cta')} ›',
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.brandText)),
                            ],
                          ),
                        ),
                        Icon(Icons.agriculture_outlined, size: 44, color: c.brandText),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (widget.groups.length > 1) ...[
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < widget.groups.length; i++)
              Container(
                width: i == _page ? 16 : 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(color: i == _page ? c.brand : c.line, borderRadius: BorderRadius.circular(3)),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _ReorderTile extends StatelessWidget {
  const _ReorderTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Material(
      key: const ValueKey('sm_reorder_tile'),
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.replay_rounded, color: c.brandText),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(context.tr('sm_reorder_tile'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink)),
              ),
              Icon(Icons.chevron_right_rounded, color: c.ink3),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.textKey, required this.onRetry});

  final String textKey;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr(textKey), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: Text(context.tr('err_retry'))),
          ],
        ),
      ),
    );
  }
}

/// Кўрсатиш учун: «12 000 сўм» (formatMoney қайта экспорт — экранлар бир манбадан).
String smMoney(int v) => formatMoney(v);
