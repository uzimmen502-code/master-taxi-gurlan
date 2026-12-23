import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_selector.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/navigation/app_route_observer.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../data/sm_lists_repository.dart';
import '../domain/sm_offer.dart';
import '../partner/sm_partner_registration.dart' show SmBecomePartnerBanner;
import '../domain/sm_search.dart';
import '../domain/sm_showcase.dart';
import '../domain/sm_taxonomy.dart';
import '../supermarket_controller.dart';
import '../widgets/sm_showcase_widgets.dart';
import '../widgets/sm_widgets.dart';
import 'sm_cart_screen.dart';
import 'sm_department_screen.dart';
import 'sm_group_compare_screen.dart';
import 'sm_group_screen.dart';
import 'sm_mixed_category_screen.dart';
import 'sm_offer_detail_screen.dart';
import 'sm_order_history_screen.dart';
import 'sm_basket_screen.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope, AvaBubbleModules;
import '../../assistant/guide/ava_guide.dart';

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
/// [initialFromBubble] — [initialGroupId] AI пуфакча нарх воситасидан ([SupermarketHomeScreen.initialFromBubble]);
/// фақат пуфакча йўли `true` беради (эга 2026-12-14, қарор 1 = B).
/// [initialOfferId] — [initialGroupId] гуруҳи очилгач шу таклифнинг тафсилоти ([SmOfferDetailScreen]; «Қаердан олсам
/// арзон?» натижасидан, эга 2026-12-18); каталогда йўқ бўлса — фақат гуруҳ.
/// [initialGroupBazaar] — гуруҳ «Бозор» кўринишида, шу гуруҳ йўналишининг бозори устида (орқага — Супермаркет
/// йўналиши, кейин бош саҳифа; эга 2026-12-23: «AVA ёрдамчиси» → «Сотиб оламан» → [Супермаркет]).
Future<void> openSupermarketWith(
  NavigatorState nav, {
  SupermarketController? controller,
  String? initialGroupId,
  String? initialOfferId,
  String? initialWeeklyListId,
  bool initialFromBubble = false,
  bool initialGroupBazaar = false,
}) {
  return nav.push(MaterialPageRoute<void>(
    settings: const RouteSettings(name: kSmHomeRouteName),
    builder: (_) => SupermarketHomeScreen(
      controller: controller,
      initialGroupId: initialGroupId,
      initialOfferId: initialOfferId,
      initialWeeklyListId: initialWeeklyListId,
      initialFromBubble: initialFromBubble,
      initialGroupBazaar: initialGroupBazaar,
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
    this.initialOfferId,
    this.initialWeeklyListId,
    this.initialFromBubble = false,
    this.initialGroupBazaar = false,
    this.listsStore,
    this.ordersLoader,
    this.loadOnStart = false,
  });

  final String? initialGroupId;

  /// [initialGroupId] «Бозор» кўринишида, йўналиш бозори устида ([openSupermarketWith]).
  final bool initialGroupBazaar;

  /// [initialGroupId] очилгач — шу таклиф тафсилоти ([openSupermarketWith]).
  final String? initialOfferId;

  /// [initialGroupId] AI пуфакча нарх воситасидан (стекда Супермаркет йўқ эди — [openSupermarketWith]). Эга 2026-12-14
  /// (қарор 1 = B): каталог юкланаётганда фойдаланувчи бош саҳифа устида бошқа экран очса (чат, сават, диалог — ҳар
  /// қандай маршрут), гуруҳ юклангач ОЧИЛМАЙДИ (лог SM_INITIAL_OPEN_SKIPPED reason=not_current). `false` (сукут) —
  /// эслатма/янгиликлар ва бошқа бошланғич гуруҳ: аввалгидек ([_SupermarketHomeScreenState._openInitialGroup]).
  final bool initialFromBubble;

  /// Ҳафталик эслатма push'идан: юклангач шу рўйхат очилади.
  final String? initialWeeklyListId;

  /// Тест учун (Ҳафталик сават / Буюртмаларим); бўлмаса — Firebase.
  final SmListsStore? listsStore;
  final SmOrdersLoader? ordersLoader;

  /// Тест учун; бўлмаса — янги контроллер (Firebase).
  final SupermarketController? controller;

  /// Тест учун: берилган [controller] билан ҳам экран каталогни ўзи юклайди ва юклангач бошланғич гуруҳ/рўйхатни
  /// очади — контроллер берилмагандаги (ишлаб чиқариш) йўл.
  final bool loadOnStart;

  /// Тест учун; бўлмаса — мавжуд [GeoAreaPickScreen].
  final Future<GeoArea?> Function(BuildContext context)? pickArea;

  @override
  State<SupermarketHomeScreen> createState() => _SupermarketHomeScreenState();
}

class _SupermarketHomeScreenState extends State<SupermarketHomeScreen> {
  late final SupermarketController _c = widget.controller ?? SupermarketController();
  final _search = TextEditingController();
  String _query = '';

  /// Пуфакчадан гуруҳ сўровларининг тартиб рақами: кутиш пайтида янги сўров келса — эскиси бекор ([_openGroupFromBubble]).
  /// Нолдан катта бўлса бошланғич гуруҳ/рўйхат ҳам очилмайди ([_openInitialGroup]).
  int _bubbleReq = 0;

  /// Маршрут ҳолати ([ModalRoute.isCurrentOf]/[ModalRoute.isActiveOf]) шу енгил ўрам орқали ўқилади: боғлиқлик бош
  /// саҳифа элементига эмас, ўрамга ёзилади — у ўша болани қайтаради, устида экран очилиб-ёпилганда бутун бош саҳифа
  /// қайта қурилмайди (review iscurrentof-dependency-extra-rebuilds; аввал ҳар push/pop'да 2 марта).
  final _routeProbe = GlobalKey(debugLabel: 'sm_home_route');

  BuildContext get _routeContext => _routeProbe.currentContext ?? context;

  /// Эга 2026-12-14 (F3, «маъқул»): навигатордаги ҳар янги маршрут (чат, сават, диалог…) шу ҳисобни оширади. Пуфакча
  /// гуруҳи каталог юкланишини кутаётганда ҳисоб ўзгарса — фойдаланувчи бошқа экран очган (кейин ёпган бўлса ҳам):
  /// гуруҳ ОЧИЛМАЙДИ (reason=pushed_during_wait). Аввал фақат юклаш тугаган пайтдаги ҳолат текширилар эди — чатни
  /// очиб ёпган фойдаланувчига гуруҳ кутилмаганда очиларди. [appRouteObserver] илова навигаторида рўйхатда (main.dart).
  int _pushSeq = 0;
  void _onRoutePushed(Route<dynamic> _) => _pushSeq++;

  @override
  void initState() {
    super.initState();
    appRouteObserver.addPushListener(_onRoutePushed);
    // Бўлим йўриқномаси (эга 2026-12-20, G1): биринчи киришда таништирув таклифи; ② тугмаси — таққослаш экрани,
    // ③ тугмаси — мавжуд ҳафталик саватча.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(AvaGuideHub.instance.enter(context, AvaGuideSections.supermarket, actions: _guideActions()));
    });
    if (widget.controller == null || widget.loadOnStart) {
      _c.load().then((_) {
        // Каталог юклангач — таққослаш гуруҳи пайдо бўлди (② тугмаси).
        if (mounted) AvaGuideHub.instance.bind(AvaGuideSections.supermarket, _guideActions());
        _openInitialGroup();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openInitialGroup());
    }
  }

  /// Йўриқнома тугмалари (эга 2026-12-20: «кўриб қидириш» — маҳсулотни кўрсатиш): ② — «Бугунги нархлар»даги ≥ 2
  /// таклифли биринчи гуруҳнинг мавжуд таққослаш экрани (бундай гуруҳ йўқ — тугма йўқ); ③ — ҳафталик саватча.
  Map<String, VoidCallback> _guideActions() {
    final g = smGuideCompareGroup(_c.taxonomy, _c.offersByGroup);
    return {
      AvaGuideActions.weekly: () => _push(SmBasketScreen(controller: _c, store: widget.listsStore)),
      if (g != null) AvaGuideActions.compare: () => _push(SmGroupCompareScreen(controller: _c, group: g)),
    };
  }

  /// Бошланғич гуруҳ/рўйхат (пуфакча ёки ҳафталик эслатмадан очилганда) — каталог юклангач. Бу орада эскирган бўлса
  /// очилмайди (review initial-group-wins-over-newer-bubble-request; лог SM_INITIAL_OPEN_SKIPPED):
  /// * пуфакчадан гуруҳ сўралди — у кейинги танлов (аввал бошланғичи очилиб, янгиси «экран юқорида эмас» деб ташланарди);
  /// * Супермаркет ёпиляпти — ёпилган экран контроллери билан илова бош саҳифаси устига очилмасин;
  /// * гуруҳ ПУФАКЧАДАН ([SupermarketHomeScreen.initialFromBubble]) ва бош саҳифа устида бошқа экран (чат, сават,
  ///   диалог — ҳар қандай маршрут) очилган — фойдаланувчи бошқа ишга ўтди, гуруҳ унинг устига чиқмасин (эга
  ///   2026-12-14, қарор 1 = B; пуфакчанинг ўз кутиш йўли [_openGroupFromBubble] даги not_current билан бир хил).
  /// Эслатма/янгиликлар (ҳафталик рўйхат) ва бошқа бошланғич гуруҳда устида экран бўлса — аввалгидек очилади: бу
  /// мақсадни фойдаланувчи экранни кўрмасдан олдин берган, диалог эса ўзи ҳам чиқиши мумкин (эслатмадан совуқ ишга тушиш).
  void _openInitialGroup() {
    final listId = widget.initialWeeklyListId;
    final id = widget.initialGroupId;
    if (!mounted || (listId == null && id == null)) return;
    final fromBubble = widget.initialFromBubble && listId == null;
    final stale = _bubbleReq != 0
        ? 'superseded'
        : ModalRoute.isActiveOf(_routeContext) == false
            ? 'closing'
            : (fromBubble && ModalRoute.isCurrentOf(_routeContext) == false
                ? 'not_current'
                // Эга 2026-12-14 (F3): кутиш пайтида устида экран очилиб ЁПИЛГАН — ҳам очилмайди ([_pushSeq]; initState'да
                // 0 — бош саҳифанинг ўз маршрути ундан олдин қўшилган).
                : (fromBubble && _pushSeq != 0 ? 'pushed_during_wait' : null));
    if (stale != null) {
      debugPrint('[Supermarket] SM_INITIAL_OPEN_SKIPPED target=${listId != null ? 'weekly_list' : 'group'} reason=$stale');
      return;
    }
    // Ҳафталик эслатма (эга 2026-11-28): ягона саватча; id бошқа рўйхатники бўлса — саватча ўша рўйхатни очади.
    if (listId != null) {
      _push(SmBasketScreen(controller: _c, store: widget.listsStore, openListId: listId));
      return;
    }
    final g = id == null ? null : _c.taxonomy.group(id);
    if (g == null) return;
    final nav = Navigator.of(context);
    if (widget.initialGroupBazaar) {
      // Эга 2026-12-23: гуруҳ таклифлари «Бозор»да; остида шу гуруҳ йўналишининг бозори (орқага — Супермаркет).
      final dept = _c.taxonomy.departments.where((d) => d.categoryIds.contains(g.categoryId)).firstOrNull;
      if (dept != null) {
        nav.push(MaterialPageRoute<void>(
          builder: (_) => SmDepartmentScreen(controller: _c, department: dept, bazaar: true, ordersLoader: widget.ordersLoader),
        ));
      }
      nav.push(MaterialPageRoute<void>(
        builder: (_) => SmGroupScreen(controller: _c, group: g, bazaar: true, ordersLoader: widget.ordersLoader),
      ));
      return;
    }
    nav.push(MaterialPageRoute<void>(builder: (_) => SmGroupScreen(controller: _c, group: g)));
    // «Қаердан олсам арзон?» натижаси (эга 2026-12-18): гуруҳ устида шу таклиф тафсилоти — саватга ўша ердан. Таклиф
    // каталогда йўқ (сотилиб кетди / бошқа вилоят) — гуруҳ экрани қолади.
    final offerId = widget.initialOfferId;
    if (offerId == null) return;
    final o = _c.offers[offerId];
    if (o == null || o.groupId != g.id) {
      debugPrint('[Supermarket] SM_INITIAL_OFFER_MISSING group=${g.id}');
      return;
    }
    nav.push(MaterialPageRoute<void>(builder: (_) => SmOfferDetailScreen(controller: _c, offer: o)));
  }

  @override
  void dispose() {
    appRouteObserver.removePushListener(_onRoutePushed);
    _search.dispose();
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  void _openDepartment(SmDepartment d) {
    if (d.isOpen) {
      // Эга 2026-12-23: ҲАММА йўналишлар (Супермаркет ичидаги «Озиқ-овқат» ҳам — эга «ҳа») — сукут «Бозор»
      // (FOOD City билан бир экран), «Каталог» — аввалги кўриниш (категориялар / аралаш рўйхат).
      _push(SmDepartmentScreen(controller: _c, department: d, bazaar: true, ordersLoader: widget.ordersLoader));
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(key: const ValueKey('sm_dept_soon_snack'), content: Text(context.tr('sm_soon'))));
  }

  /// Ички экрандан қайтганда (эга 2026-12-03 «тузат»): маълумот эскирган бўлса — жимгина янгиланади.
  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted && widget.controller == null) unawaited(_c.refreshIfStale());
  }

  /// AI пуфакча воситасидан (масалан, «Бугун арзонлашди» қатори) гуруҳ — ШУ контроллер билан (ягона сават). Аввал
  /// устига иккинчи Супермаркет ўз контроллери ва саватининг нусхаси билан очиларди — қайтгач бири иккинчисининг
  /// саватини ўчирарди (review app-logic-1).
  /// Гуруҳ ҳали каталогда йўқ (review bubble-nav-1; аввал жимгина ҳеч нарса бўлмасди):
  /// * каталог юкланяпти — тугашини кутади ([_loadSettled]);
  /// * аввалги юклаш хато — бир марта қайта юклайди (фойдаланувчи гуруҳни ўзи сўради);
  /// * барибир йўқ — қисқа хабар: юклаш хатоси матни ёки «ҳозир Супермаркетда йўқ».
  /// Кутишдан кейин сўров эскирган бўлиши мумкин (review bubble-wait-stale-push / bubble-wait-push-after-close): бу орада
  /// пуфакчадан янги сўров келди — фақат охиргиси; фойдаланувчи бошқа экранга ўтди (сават, чат) ёки Супермаркетни
  /// ёпди — ҳеч нарса очилмайди, хабар ҳам йўқ (унинг устига кутилмаган экран чиқмасин; ёпилган экран контроллери билан
  /// гуруҳ очилмасин). Лог SM_BUBBLE_GROUP_SKIPPED: superseded / closing / not_current.
  Future<void> _openGroupFromBubble(String id) async {
    if (!mounted) return;
    final req = ++_bubbleReq;
    var g = _c.taxonomy.group(id);
    if (g == null) {
      // Сўров пайтидаги энг юқори экран (пуфакча варақаси ёпилган — у ҳисобда йўқ): шу бош саҳифа ёки унинг устидаги
      // экран (масалан, «Бозорлар»; натижа кутишсиз йўлдаги каби унинг устига). Кутиш пайтида у юқоридан кетса —
      // фойдаланувчи бошқа экранга ўтди (review bubble-from-above-moved-on-stale-push: аввал фақат бош саҳифа юқорида
      // бўлгандагина текширилар, устидаги экрандан келган сўров кейин очилган чат/сават устига чиқарди).
      final top = _topRoute();
      final pushes = _pushSeq;
      if (_c.loading) {
        await _loadSettled();
      } else if (_c.loadErrorKey != null) {
        await _c.load();
      }
      if (!mounted) return;
      // Ёпилиш — сўров қаердан келганидан қатъи назар (устидаги экран қолиб, Супермаркет пастдан олиб ташланса ҳам;
      // review bubble-path-closing-when-not-current). Эга 2026-12-14 (F3): кутиш пайтида бирор экран очилиб ёпилган
      // бўлса ҳам — очилмайди ([_pushSeq]).
      final stale = req != _bubbleReq
          ? 'superseded'
          : ModalRoute.isActiveOf(_routeContext) == false
              ? 'closing'
              : (top != null && !top.isCurrent
                  ? 'not_current'
                  : (_pushSeq != pushes ? 'pushed_during_wait' : null));
      if (stale != null) {
        debugPrint('[Supermarket] SM_BUBBLE_GROUP_SKIPPED group=$id reason=$stale');
        return;
      }
      g = _c.taxonomy.group(id);
    }
    if (g == null) {
      debugPrint('[Supermarket] SM_BUBBLE_GROUP_NOT_FOUND group=$id loading=${_c.loading} error=${_c.loadErrorKey}');
      // Юклаш [_loadSettled] чегарасидан ҳам узоқ — экран ўзи юкланиш ҳолатида; «йўқ» деб айтиш нотўғри бўларди.
      if (_c.loading) return;
      smShowBubbleGroupMissing(context, errorKey: _c.loadErrorKey);
      return;
    }
    await _push(SmGroupScreen(controller: _c, group: g));
  }

  /// Навигатордаги энг юқори (ёпилмаётган) экран — фақат ўқиш: [NavigatorState.popUntil] предикати биринчи (энг юқори)
  /// экрандаёқ `true` қайтаради, ҳеч нарса ёпилмайди. [Route.isCurrent] жонли ўқилади — бош саҳифага боғлиқлик ёзилмайди
  /// (қайта қурилиш йўқ, review iscurrentof-dependency-extra-rebuilds).
  Route<dynamic>? _topRoute() {
    Route<dynamic>? top;
    Navigator.of(context).popUntil((r) {
      top = r;
      return true;
    });
    return top;
  }

  /// Контроллердаги жорий юклаш тугагунча (энг кўпи 30 с; осилиб қолган тармоқ пуфакча чақириғини ушлаб турмасин).
  Future<void> _loadSettled() {
    final done = Completer<void>();
    void check() {
      if (!_c.loading && !done.isCompleted) done.complete();
    }

    _c.addListener(check);
    check();
    return done.future
        .timeout(const Duration(seconds: 30), onTimeout: () {})
        .whenComplete(() => _c.removeListener(check));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return KeyedSubtree(
      key: _routeProbe,
      child: AvaBubbleScope(module: AvaBubbleModules.supermarket, openSubject: _openGroupFromBubble, child: Scaffold(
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
            // Скелет (эга 2026-12-03, 7-банд): экран шакли дарров кўринади, бўш оқ жой ва айланувчи белги эмас.
            return const _HomeSkeleton();
          }
          if (_c.loadErrorKey != null && _c.taxonomy.categories.isEmpty) {
            return _ErrorView(textKey: _c.loadErrorKey!, onRetry: _c.load);
          }
          final lang = context.contentLang;
          // Пастга тортиб янгилаш (эга 2026-12-03): нарх, қолдиқ ва рухсат қайта ўқилади.
          return RefreshIndicator(
            key: const ValueKey('sm_home_refresh'),
            onRefresh: _c.refresh,
            child: ListView(
            key: const PageStorageKey('sm_home_list'),
            physics: const AlwaysScrollableScrollPhysics(),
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
                // Эга 2026-12-03 (UI/UX таклиф 1, 2, 3, 4→ҳамкор, 5, 7 маъқул): 1) «Озиқ-овқат» — катта карточка,
                // қолган йўналишлар 2×2; 2) озиқ-овқат категориялари қатори; 3) «Бугунги нархлар»; 4) «AVA ҳамкори
                // бўлинг!» (ҳамкор — ягона «Ҳамкор кабинети»); деҳқон карусели; 5) «Қайта харид» + «Ҳафталик сават».
                // Кичик ёзувлар тизим шрифти 130 % да сўз ўртасида бўлинмасин (эга телефонида кўрилди) — 1.15 гача.
                AvaGuideSpot(
                  id: AvaGuideSpots.smDepartments,
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.15,
                    child: _DepartmentsBlock(controller: _c, lang: lang, onOpen: _openDepartment),
                  ),
                ),
                // Эга 2026-12-07: «Бугунги нархлар» ва «Категориялар» ўрни алмаштирилди — аввал нархлар, кейин категориялар.
                ..._todayPrices(context, lang),
                ..._foodCategoriesRow(context, lang),
                SmBecomePartnerBanner(state: _c.access.partnerState),
                const SizedBox(height: 12),
                // Эга 2026-12-01: «Гуруч — деҳқондан тўғридан-тўғри» карусели (деҳқон гуруҳлари — админ «Деҳқонлар» табида;
                // бўлим ёпиқ бўлса кўринмайди). Эга 2026-12-07: гуруч оддий маҳсулот ҳам — карусел фақат шартномали
                // деҳқон таклифи бор гуруҳга («Шартнома тузган деҳқонлардан» ёзуви ёлғон бўлмасин).
                _FarmerCarousel(
                  groups: [
                    if (_c.access.farmerDirect.enabled)
                      for (final id in _c.access.farmerDirect.groupIds)
                        if (_c.taxonomy.group(id) != null && _c.hasFarmerOffers(id)) _c.taxonomy.group(id)!,
                  ],
                  lang: lang,
                  onOpen: (g) => _push(SmGroupScreen(controller: _c, group: g)),
                ),
                Row(children: [
                  Expanded(
                    child: _ShortcutTile(
                      key: const ValueKey('sm_reorder_tile'),
                      icon: Icons.replay_rounded,
                      label: context.tr('sm_reorder_tile'),
                      onTap: () => _push(SmOrderHistoryScreen(controller: _c, loader: widget.ordersLoader)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AvaGuideSpot(
                      id: AvaGuideSpots.smWeekly,
                      child: _ShortcutTile(
                        key: const ValueKey('sm_weekly_tile'),
                        icon: Icons.event_repeat_rounded,
                        label: context.tr('sm_weekly_title'),
                        onTap: () => _push(SmBasketScreen(controller: _c, store: widget.listsStore)),
                      ),
                    ),
                  ),
                ]),
              ],
            ],
            ),
          );
        },
      ),
    )));
  }

  /// 2) «Озиқ-овқат» категориялари: юмалоқ расм + ном, ёнга сурилади; «Барчаси ›» — йўналиш экрани.
  List<Widget> _foodCategoriesRow(BuildContext context, String lang) {
    final food = _c.taxonomy.departments.where((d) => d.id == kSmFoodDepartmentId && d.isOpen).firstOrNull;
    if (food == null) return const [];
    final cats = _c.taxonomy.categoriesOf(food);
    if (cats.isEmpty) return const [];
    final t = context.ava;
    return [
      _SectionHeader(
        title: context.tr('sm_home_categories'),
        action: context.tr('all_categories'),
        onAction: () => _push(SmDepartmentScreen(controller: _c, department: food)),
      ),
      MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.15,
        child: SizedBox(
        key: const ValueKey('sm_home_categories'),
        // Расм 58 + 4 + ном 2 қатор (катта шрифтда ҳам сиғсин).
        height: 66 + MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15).scale(11.5) * 1.15 * 2 + 4,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: cats.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (context, i) {
            final cat = cats[i];
            return InkWell(
              key: ValueKey('sm_home_cat_${cat.id}'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _push(SmMixedCategoryScreen(controller: _c, category: cat)),
              child: SizedBox(
                width: 86,
                child: Column(children: [
                  ClipOval(
                    child: SizedBox(
                      width: 58,
                      height: 58,
                      child: cat.imageUrl.isNotEmpty
                          ? SmCoverImage(url: cat.imageUrl, cacheWidth: 180)
                          : ColoredBox(color: t.brandSoft, child: Icon(smCategoryIcon(cat.icon), color: t.brandText)),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(cat.name(lang),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, height: 1.15, color: t.ink)),
                ]),
              ),
            );
          },
        ),
      ),
      ),
      const SizedBox(height: 6),
    ];
  }

  /// 3) «Бугунги нархлар»: ҳар гуруҳнинг энг арзон сотиладиган таклифи (намуна эмас); йўқ бўлса — бўлим йўқ.
  List<Widget> _todayPrices(BuildContext context, String lang) {
    final items = smTodayPrices(_c.taxonomy, _c.offersByGroup);
    if (items.isEmpty) return const [];
    return [
      _SectionHeader(title: context.tr('sm_home_today_prices')),
      // Йўриқнома ② (G1): таклифлар ва нархлар — таққослаш шу ердан бошланади.
      AvaGuideSpot(
        id: AvaGuideSpots.smOffers,
        child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.15,
        child: SizedBox(
        key: const ValueKey('sm_home_today'),
        height: 176,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final (:group, :offer) = items[i];
            final gName = group.name(lang);
            return _PriceCard(
              offer: offer,
              groupName: gName,
              lang: lang,
              inCartMilli: _c.cart.qtyOf(offer.id),
              onOpen: () => _push(SmOfferDetailScreen(controller: _c, offer: offer)),
              onAdd: (qty) => smAddToCartWithSnack(context, _c, offer, qty, groupName: gName, lang: lang),
              onChange: () => smChangeCartQty(context, _c, offer, groupName: gName, lang: lang),
            );
          },
        ),
      ),
      ),
      ),
      const SizedBox(height: 4),
    ];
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
                    if (controller.access.farmerDirect.enabled &&
                        controller.access.farmerDirect.isFarmerGroup(group.id) &&
                        controller.hasFarmerOffers(group.id))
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

/// 1) Йўналишлар (эга 2026-12-03): «Озиқ-овқат» — расмли катта карточка («N та маҳсулот»), қолганлари 2 устунли
/// ихчам плиткалар (расм + ном). Ёпиқ йўналиш — хира, «Тез орада».
class _DepartmentsBlock extends StatelessWidget {
  const _DepartmentsBlock({required this.controller, required this.lang, required this.onOpen});

  final SupermarketController controller;
  final String lang;
  final ValueChanged<SmDepartment> onOpen;

  @override
  Widget build(BuildContext context) {
    final depts = controller.taxonomy.departments;
    final food = depts.where((d) => d.id == kSmFoodDepartmentId).firstOrNull;
    final rest = [for (final d in depts) if (d.id != kSmFoodDepartmentId) d];
    return Column(
      key: const ValueKey('sm_departments'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (food != null) _FoodCard(controller: controller, department: food, lang: lang, onTap: () => onOpen(food)),
        if (food != null && rest.isNotEmpty) const SizedBox(height: 8),
        if (rest.isNotEmpty)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              // Ном 2 қатор + «Тез орада» (катта шрифтда ҳам сиғсин), камида 60.
              mainAxisExtent: [
                60.0,
                MediaQuery.textScalerOf(context).scale(12.5) * 1.15 * 2 + MediaQuery.textScalerOf(context).scale(11) * 1.2 + 10,
              ].reduce((a, b) => a > b ? a : b),
            ),
            itemCount: rest.length,
            itemBuilder: (context, i) => _DeptTile(department: rest[i], lang: lang, onTap: () => onOpen(rest[i])),
          ),
        const SizedBox(height: 6),
      ],
    );
  }
}

class _FoodCard extends StatelessWidget {
  const _FoodCard({required this.controller, required this.department, required this.lang, required this.onTap});

  final SupermarketController controller;
  final SmDepartment department;
  final String lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final open = department.isOpen;
    final n = smDepartmentOfferCount(controller.taxonomy, department, controller.offersByGroup);
    return Material(
      key: ValueKey('sm_dept_${department.id}'),
      color: t.brandSoft,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: t.line)),
      child: InkWell(
        onTap: onTap,
        child: AspectRatio(
          aspectRatio: 2.5,
          child: Stack(fit: StackFit.expand, children: [
            if (department.imageUrl.isNotEmpty)
              Opacity(opacity: open ? 1 : 0.5, child: SmCoverImage(url: department.imageUrl, cacheWidth: 900))
            else
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: Icon(smDepartmentIcon(department.id), size: 56, color: t.brandText),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 18, 12, 10),
                decoration: BoxDecoration(
                  gradient: department.imageUrl.isEmpty
                      ? null
                      : LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.6)],
                        ),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(smDepartmentName(context, department, lang),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: department.imageUrl.isEmpty ? t.ink : Colors.white)),
                  if (n > 0)
                    Text(context.tr('sm_weekly_items_count').replaceAll('{n}', '$n'),
                        key: const ValueKey('sm_dept_food_count'),
                        style: TextStyle(
                            fontSize: 12.5, color: department.imageUrl.isEmpty ? t.ink2 : Colors.white.withValues(alpha: 0.92))),
                ]),
              ),
            ),
            if (!open)
              Positioned(left: 8, top: 8, child: _SoonPill(key: ValueKey('sm_dept_soon_${department.id}'))),
          ]),
        ),
      ),
    );
  }
}

class _DeptTile extends StatelessWidget {
  const _DeptTile({required this.department, required this.lang, required this.onTap});

  final SmDepartment department;
  final String lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final open = department.isOpen;
    return Material(
      key: ValueKey('sm_dept_${department.id}'),
      color: open ? t.surface : t.surface2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line)),
      child: InkWell(
        onTap: onTap,
        child: Row(children: [
          SizedBox(
            width: 60,
            height: 60,
            child: Stack(fit: StackFit.expand, children: [
              if (department.imageUrl.isNotEmpty)
                Opacity(opacity: open ? 1 : 0.5, child: SmCoverImage(url: department.imageUrl, cacheWidth: 180))
              else
                ColoredBox(
                  color: open ? t.brandSoft : t.surface2,
                  child: Icon(smDepartmentIcon(department.icon.isEmpty ? department.id : department.icon),
                      size: 24, color: open ? t.brandText : t.ink3),
                ),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(smDepartmentName(context, department, lang),
                  maxLines: open ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, height: 1.15, fontWeight: FontWeight.w600, color: open ? t.ink : t.ink2)),
              if (!open)
                Text(context.tr('sm_group_soon_short'),
                    key: ValueKey('sm_dept_soon_${department.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, height: 1.2, color: t.ink3)),
            ]),
          ),
          const SizedBox(width: 6),
        ]),
      ),
    );
  }
}

class _SoonPill extends StatelessWidget {
  const _SoonPill({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(color: t.surface.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(8)),
      child: Text(context.tr('sm_group_soon_short'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: t.ink2)),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 10, 0, 6),
      child: Row(children: [
        Expanded(
          flex: 3,
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.ink)),
        ),
        if (action != null && onAction != null)
          Flexible(
            flex: 2,
            child: Align(
              alignment: Alignment.centerRight,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onAction,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text('$action ›',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.brandText)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// «Бугунги нархлар» карточкаси (ихчам): расм, нарх/бирлик, ном, «＋» (ёки «✓ N» — миқдорни ўзгартириш).
class _PriceCard extends StatelessWidget {
  const _PriceCard({
    required this.offer,
    required this.groupName,
    required this.lang,
    required this.inCartMilli,
    required this.onOpen,
    required this.onAdd,
    required this.onChange,
  });

  final SmOffer offer;
  final String groupName;
  final String lang;
  final int inCartMilli;
  final VoidCallback onOpen;
  final ValueChanged<int> onAdd;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    final o = offer;
    final unit = smOfferUnitLabel(context, o);
    final title = o.varietyNames.isNotEmpty ? '$groupName · ${o.varietyName(lang)}' : groupName;
    final quick = smQuickAddQty(o);
    return SizedBox(
      width: 132,
      child: Material(
        key: ValueKey('sm_today_${o.id}'),
        color: t.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line)),
        child: InkWell(
          onTap: onOpen,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 86,
              child: Stack(fit: StackFit.expand, children: [
                SmCoverImage(url: o.imageUrl, cacheWidth: 300),
                // Намуна / тугаган — витринадаги каби белги («＋» кўрсатилмайди).
                if (!o.available)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      key: ValueKey('sm_today_na_${o.id}'),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: t.surface.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(8)),
                      child: Text(context.tr(smUnavailableKey(o)),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.ink2)),
                    ),
                  ),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600, color: t.ink)),
                  const Spacer(),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: formatPrice(o.price),
                              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: t.ink)),
                          // Бирлик коди нотўғри бўлса (намуналарда «дона» матни) — витринадагидек фақат «сўм».
                          TextSpan(
                              text: unit.isEmpty ? ' $kCurrencySum' : ' /$unit', style: TextStyle(fontSize: 11, color: t.ink2)),
                        ]),
                        key: ValueKey('sm_today_price_${o.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (inCartMilli > 0)
                      InkWell(
                        key: ValueKey('sm_today_incart_${o.id}'),
                        borderRadius: BorderRadius.circular(16),
                        onTap: onChange,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(Icons.check_circle_rounded, size: 26, color: t.ok),
                        ),
                      )
                    else if (quick != null)
                      InkWell(
                        key: ValueKey('sm_today_add_${o.id}'),
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => onAdd(quick),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(Icons.add_circle_rounded, size: 26, color: t.brand),
                        ),
                      ),
                  ]),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// 5) «Қайта харид» / «Ҳафталик сават» — ёнма-ён ихчам тугмалар.
class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    return Material(
      color: t.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: t.brandSoft, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 19, color: t.brandText),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, height: 1.15, fontWeight: FontWeight.w600, color: t.ink)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// 7) Юкланаётганда — экран шакли (кулранг блоклар).
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final t = context.ava;
    Widget box(double h, {double? w, double r = 14}) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(r)),
        );
    return ListView(
      key: const ValueKey('sm_home_skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        box(48),
        const SizedBox(height: 14),
        AspectRatio(aspectRatio: 2.5, child: box(0, r: 16)),
        const SizedBox(height: 8),
        Row(children: [Expanded(child: box(60)), const SizedBox(width: 8), Expanded(child: box(60))]),
        const SizedBox(height: 8),
        Row(children: [Expanded(child: box(60)), const SizedBox(width: 8), Expanded(child: box(60))]),
        const SizedBox(height: 18),
        Row(children: [
          for (var i = 0; i < 5; i++) ...[
            Expanded(child: AspectRatio(aspectRatio: 1, child: box(0, r: 100))),
            if (i < 4) const SizedBox(width: 12),
          ],
        ]),
        const SizedBox(height: 18),
        Row(children: [for (var i = 0; i < 3; i++) ...[Expanded(child: box(170)), if (i < 2) const SizedBox(width: 8)]]),
      ],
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
