import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/geo/geo_name_text.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/geo/geo_context.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/search_index_entry.dart';
import '../../assistant/guide/ava_guide.dart';
import '../../demand_offer/intent/intent_router.dart';
import '../../demand_offer/presentation/service_intent_card/service_intent_card.dart';
import '../../demand_offer/ui_adapters/demand_ui_adapter.dart';
import '../../supermarket/domain/sm_taxonomy.dart' show SmGroup;
import '../../supermarket/widgets/sm_widgets.dart' show smPricePerUnit;
import '../../tv_market/models/tv_clip.dart';
import '../controllers/home_search_engine.dart';
import '../controllers/home_search_history.dart';
import 'ava_chip.dart';
import 'home_search_kind.dart';

/// Қидирув натижаси — индекс ёзуви, видео клип ёки Супермаркет гуруҳи.
///
/// Видео `search_index` да ЙЎҚ (уни у ерга ёзадиган Cloud Function
/// йўқ), шунинг учун клиплар `tv_clips` дан бевосита қидирилади ва шу
/// ерда бирлаштирилади. Сервер ўзгариши талаб қилинмайди.
/// Супермаркет гуруҳлари — Супермаркет каталоги кешидан ([HomeSearchEngine], эга 2026-12-15).
class HomeSearchHit {
  const HomeSearchHit.entry(this.entry)
      : clip = null,
        sm = null,
        kind = null;

  HomeSearchHit.video(TvClip this.clip)
      : entry = null,
        sm = null,
        kind = HomeSearchKind.video;

  const HomeSearchHit.supermarket(HomeSmHit this.sm)
      : entry = null,
        clip = null,
        kind = HomeSearchKind.supermarket;

  final SearchIndexEntry? entry;
  final TvClip? clip;
  final HomeSmHit? sm;
  final HomeSearchKind? kind;

  HomeSearchKind get type => kind ?? homeSearchKindOf(entry!);

  /// Супермаркет гуруҳи номи фойдаланувчи тилида ([lang] — `context.contentLang`).
  String titleIn(String lang) => sm?.group.name(lang) ?? title;

  String subtitleIn(String lang) => sm != null ? (sm!.category?.name(lang) ?? '') : subtitle;

  String get title => entry?.title ?? clip?.title ?? '';

  String get subtitle => entry?.subtitle ?? clip?.districtLabel ?? '';

  int? get price {
    if (entry != null) return entry!.price;
    if (clip != null) return clip!.hasPrice ? clip!.price : null;
    return null;
  }

  String get imageUrl => entry?.imageUrl ?? clip?.posterUrl ?? sm?.imageUrl ?? '';
}

/// 0-бўлим: «AVA'дан қидириш».
///
/// Натижаларда тур белгиси бор: Эълон · Хизмат · Маҳсулот · Видео.
class HomeGlobalSearchBar extends StatefulWidget {
  const HomeGlobalSearchBar({
    super.key,
    required this.onOpenEntry,
    required this.onOpenClip,
    this.onOpenSupermarket,
    this.onIntent,
    this.history,
    this.resultsOpen,
    this.engine,
    this.focusNode,
  });

  /// Майдон фокуси (бош саҳифа «Бугун AVA'да» → «Қидириш» дан фокус беради, эга 2026-12-19); `null` — ўзиники.
  /// Ташқаридан берилгани бу виджетда ёпилмайди (эгаси ёпади).
  final FocusNode? focusNode;

  final Future<void> Function(SearchIndexEntry entry) onOpenEntry;
  final Future<void> Function(TvClip clip) onOpenClip;

  /// Супермаркет гуруҳи натижаси босилганда (дарвоза — чақирувчида, Супермаркет карточкаси каби). `null` —
  /// Супермаркет натижалари умуман қидирилмайди ва кўрсатилмайди.
  final Future<void> Function(SmGroup group)? onOpenSupermarket;

  /// Натижалар панели очиқми (сўров ≥ 2 ҳарф) — бош экран одамчалар анимацияси шу пайтда тўхтайди
  /// (тезлик аудити P2 UX, эга 2026-12-15). `null` — ҳеч ким кузатмайди.
  final ValueNotifier<bool>? resultsOpen;

  /// Тест учун; сукут — [HomeSearchEngine.instance] (кеш ва калитлар илова бўйича битта).
  final HomeSearchEngine? engine;

  /// Қурилмадаги қидирув тарихи (AI пуфакча хабари учун; тестда алмаштирилади). Сўров юборилганда ёки натижа
  /// очилганда ёзилади — ҳар ҳарфда эмас.
  final HomeSearchHistory? history;

  /// P0.3 — INTENT ТАСДИҚЛАНГАНДА.
  ///
  /// Эга қарори (2026-10-03): «Уста чақириш» алоҳида тугма эмас,
  /// АСОСИЙ кириш нуқтаси — айни шу қидирув майдони.
  ///
  /// `null` бўлса карточка УМУМАН кўрсатилмайди — шунда бу виджет
  /// эски ҳолида ишлашда давом этади (ядро ўчирилган бўлса ҳам).
  final Future<void> Function(IntentResult intent)? onIntent;

  @override
  State<HomeGlobalSearchBar> createState() => _HomeGlobalSearchBarState();
}

class _HomeGlobalSearchBarState extends State<HomeGlobalSearchBar> {
  HomeSearchEngine get _engine => widget.engine ?? HomeSearchEngine.instance;
  final _ctrl = TextEditingController();
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  /// Ёзиш тугагач шунча кутилади (аудит 2026-12-14: ~200 мс; ҳар ҳарфда қидирув йўқ).
  static const debounce = Duration(milliseconds: 200);

  Timer? _debounce;
  bool _loading = false;

  /// Тартиб (эга 2026-12-15 «ҳа»): Супермаркет гуруҳлари ТЕПАДА, кейин индекс ёзувлари ва видео (ўзаро тартиби
  /// аввалгидек).
  List<HomeSearchHit> _results = const [];
  String _query = '';

  /// Кечикиб келиб тепага киритилган Супермаркет гуруҳлари (гуруҳ ID) — шу қаторлар баландлиги 0 дан очилиб киради
  /// ([_ExpandIn]): остидаги натижалар сакрамай, силлиқ пастга сурилади.
  Set<String> _lateSmIds = const {};

  /// Фойдаланувчи рўйхатни пастга сурган пайтда келган Супермаркет гуруҳлари: ўқиётган қатори остидан
  /// қочиб кетмасин — у рўйхат тепасига қайтганда киритилади ([_onListScroll]).
  List<HomeSearchHit>? _pendingSm;
  final _listCtrl = ScrollController();

  /// P0.3 — қурилмадаги intent натижаси.
  IntentRouter? _intentRouter;
  IntentResult? _intent;

  bool get _withSupermarket => widget.onOpenSupermarket != null;

  @override
  void initState() {
    super.initState();
    // Аудит H1 (2026-12-07): ҳовуз (1500 та `search_index` ҳужжати) бош саҳифа ҳар очилишда ЭМАС — фойдаланувчи
    // қидирув майдонига тегинганда олдиндан юкланади (ёзиб бўлгунча тайёр), кейин илова бўйича кешда
    // ([SearchIndexRepository.cacheTtl]).
    _focus.addListener(_warmOnFocus);
    _listCtrl.addListener(_onListScroll);
    _loadIntentRouter();
  }

  /// Ҳар тегинишда (2026-12-15): ҳовузлар ва калитлар олдиндан; тармоққа фақат кеш йўқ/эскирган бўлса
  /// ([HomeSearchEngine.warm] ўзи чеклайди).
  void _warmOnFocus() {
    if (!_focus.hasFocus) return;
    // Йўриқнома (эга 2026-12-20, G2): биринчи марта қидирувга босди — натижа турлари маслаҳати (бир марта;
    // клавиатура ёпилгач кўрсатилади).
    avaGuideTip(context, AvaGuideSections.homeSearch, AvaGuideTriggers.hsFocus);
    _engine.warm(districtId: GeoContext.active.districtId, supermarket: _withSupermarket);
  }

  @override
  void didUpdateWidget(covariant HomeGlobalSearchBar old) {
    super.didUpdateWidget(old);
    // Дарвоза (`demand_intent`) конфиг юкланганидан КЕЙИН очилиши мумкин:
    // `initState`да `onIntent` ҳали `null` эди — луғат шунда юкланади.
    if (old.onIntent == null && widget.onIntent != null) _loadIntentRouter();
    // Дарвоза ёпилса — карточка ва унинг натижаси дарҳол йўқолади.
    if (old.onIntent != null && widget.onIntent == null && _intent != null) {
      setState(() => _intent = null);
    }
  }

  /// Луғат фонда юкланади (~35 КБ). Юкланмаса Intent Router жим
  /// туради ва қидирув эски ҳолида ишлайди.
  void _loadIntentRouter() {
    if (widget.onIntent == null || _intentRouter != null) return;
    unawaited(IntentRouter.instance().then((r) {
      if (mounted) setState(() => _intentRouter = r);
    }));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.removeListener(_warmOnFocus);
    if (widget.focusNode == null) _focus.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    setState(() {}); // тозалаш тугмаси дарҳол пайдо бўлсин
    _debounce?.cancel();
    _debounce = Timer(debounce, () {
      unawaited(_runSearch(v));
    });
  }

  /// Натижалар панели очиқлигини кузатувчига (одамчалар анимацияси) билдиради.
  void _syncPanel() {
    final n = widget.resultsOpen;
    if (n != null) n.value = _query.length >= 2;
  }

  /// Клавиатурадаги «Қидириш» — сўров тарихга ёзилади (эга 2026-12-14, пуфакча v2).
  void _onSubmitted(String v) {
    _record(v);
    _onChanged(v);
  }

  void _record(String q) => unawaited((widget.history ?? HomeSearchHistory()).record(q));

  Future<void> _runSearch(String raw, {bool afterSupermarket = false}) async {
    final q = raw.trim();
    if (q.length < 2) {
      if (!mounted) return;
      setState(() {
        _query = q;
        _results = const [];
        _lateSmIds = const {};
        _pendingSm = null;
        _intent = null;
        _loading = false;
      });
      _syncPanel();
      return;
    }

    // P0.3 — INTENT АНИҚЛАШ: қурилмада, тармоқсиз, дарҳол.
    //
    // Натижалар кутилмайди: карточка ва натижалар мустақил чиқади.
    // `onIntent` йўқ (дарвоза ёпиқ) бўлса — карточка умуман чиқмайди.
    final intent = widget.onIntent == null ? null : _intentRouter?.detect(q);

    setState(() {
      _query = q;
      _intent = (intent != null && intent.showsServiceCard) ? intent : null;
      // Супермаркет кейин қўшилганда — рўйхат спиннерга алмашмайди.
      if (!afterSupermarket) _loading = true;
    });
    _syncPanel();
    try {
      // Манбалар мустақил ([HomeSearchEngine.search]) — бири йиқилса бошқалари барибир чиқади. Ҳовузлар кешда
      // бўлса тармоқ йўқ. Тартиб (эга 2026-12-15 «ҳа»): Супермаркет гуруҳлари ТЕПАДА, кейин индекс ва видео.
      final r = await _engine.search(q, districtId: GeoContext.active.districtId, supermarket: _withSupermarket);
      if (!mounted || _ctrl.text.trim() != q) return;
      final sm = r.supermarket.map(HomeSearchHit.supermarket).toList();
      if (afterSupermarket) {
        _onLateSupermarket(sm);
        return;
      }
      setState(() {
        _results = [
          ...sm,
          ...r.entries.map(HomeSearchHit.entry),
          ...r.clips.map(HomeSearchHit.video),
        ];
        _lateSmIds = const {};
        _pendingSm = null;
        _loading = false;
      });
      // Йўриқнома (эга 2026-12-20, G2): натижа йўқ — бошқача/қисқароқ ёзиш маслаҳати (бир марта).
      if (_results.isEmpty && !r.supermarketPending) {
        avaGuideTip(context, AvaGuideSections.homeSearch, AvaGuideTriggers.hsNone);
      }
      // Супермаркет каталоги ҳали юкланмоқда — тайёр бўлгач шу сўров бир марта қайта ҳисобланади (тармоқсиз).
      if (r.supermarketPending && !afterSupermarket) {
        unawaited(_engine.supermarketReady.then((_) {
          if (mounted && _query == q && _ctrl.text.trim() == q) unawaited(_runSearch(q, afterSupermarket: true));
        }));
      }
    } catch (_) {
      // Кечиккан Супермаркет қайта ҳисоби йиқилса — кўрсатилган натижалар ўчирилмайди.
      if (!mounted || afterSupermarket) return;
      setState(() {
        _results = const [];
        _loading = false;
      });
    }
  }

  /// Супермаркет каталоги бошқа натижалардан КЕЙИН тайёр бўлди (эга 2026-12-15 «ҳа»): гуруҳлар рўйхат тепасига
  /// киритилади, қолган натижалар ўзгармайди. Рўйхат тепада бўлса — дарҳол (очилиб киради); пастга сурилган бўлса —
  /// у тепага қайтганда ([_onListScroll]).
  void _onLateSupermarket(List<HomeSearchHit> sm) {
    if (sm.isEmpty || _results.any((h) => h.sm != null)) return;
    final atTop = !_listCtrl.hasClients || _listCtrl.offset <= 0;
    if (atTop) {
      _insertLateSupermarket(sm);
    } else {
      _pendingSm = sm;
    }
  }

  void _insertLateSupermarket(List<HomeSearchHit> sm) {
    setState(() {
      // Бошқа натижа бўлмаса («топилмади» матни ўрнига) — оддий алмашув, очилиш анимациясисиз.
      _lateSmIds = _results.isEmpty ? const {} : {for (final h in sm) h.sm!.group.id};
      _results = [...sm, ..._results];
      _pendingSm = null;
    });
  }

  void _onListScroll() {
    final pending = _pendingSm;
    if (pending == null || !_listCtrl.hasClients || _listCtrl.offset > 0) return;
    _insertLateSupermarket(pending);
  }

  void _clear() {
    _ctrl.clear();
    setState(() {
      _query = '';
      _results = const [];
      _lateSmIds = const {};
      _pendingSm = null;
      _intent = null;
      _loading = false;
    });
    _syncPanel();
  }

  /// Категория номи — луғатдан, ФОЙДАЛАНУВЧИ ТИЛИДА (`uz_Cyrl` / `uz_Latn` /
  /// `ru`). Аввал доим кирилл олинарди (уч тил қоидасини бузарди); луғатда
  /// тил йўқ бўлса `IntentRouter.categoryName` кириллга қайтади.
  String _categoryName(String categoryId) =>
      _intentRouter?.categoryName(categoryId, context.contentLang) ??
      categoryId;

  Future<void> _openIntent(IntentResult intent) async {
    final cb = widget.onIntent;
    if (cb == null) return;
    _record(_query);
    await cb(intent);
    if (mounted) _clear();
  }

  Future<void> _open(HomeSearchHit hit) async {
    // Натижа очилди — сўров тарихга (эга 2026-12-14, пуфакча v2).
    _record(_query);
    if (hit.clip != null) {
      await widget.onOpenClip(hit.clip!);
    } else if (hit.sm != null) {
      await widget.onOpenSupermarket?.call(hit.sm!.group);
    } else {
      await widget.onOpenEntry(hit.entry!);
    }
    if (mounted) _clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final showPanel = _query.length >= 2;
    final empty = _ctrl.text.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(AvaRadius.search),
            border: Border.all(color: c.line),
          ),
          clipBehavior: Clip.antiAlias,
          // Эга 2026-11-20 «енгил дизайн»: алоҳида тўқ сариқ тугма йўқ —
          // қидирув иконкаси майдон ичида; «Қидириш» клавиатурадан.
          child: TextField(
            key: const ValueKey('home_search_field'),
            controller: _ctrl,
            focusNode: _focus,
            onChanged: _onChanged,
            onSubmitted: _onSubmitted,
            textInputAction: TextInputAction.search,
            style: AvaText.body.copyWith(color: c.ink),
            decoration: InputDecoration(
              // «Маҳсулот ёки хизмат қидиринг» (эга 2026-11-20).
              hintText: context.tr('home_search_hint_ava'),
              hintStyle: AvaText.body.copyWith(color: c.ink2),
              prefixIcon: Icon(Icons.search_rounded, size: 22, color: c.ink2),
              suffixIcon: empty
                  ? null
                  : IconButton(
                      tooltip: context.tr('home_search_clear'),
                      onPressed: _clear,
                      icon: Icon(Icons.close_rounded, size: 18, color: c.ink3),
                    ),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            ),
          ),
        ),
        if (showPanel) ...[
          const SizedBox(height: AvaSpace.gap),
          Container(
            constraints: const BoxConstraints(maxHeight: 360),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(AvaRadius.card),
              border: Border.all(color: c.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    ),
                  )
                : _results.isEmpty
                    // НАТИЖА ЙЎҚ — эга оқимининг охирги қадами:
                    // «моси топилмаса → Таклиф олиш».
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              context
                                  .tr('home_search_empty')
                                  .replaceAll('{query}', _query),
                              textAlign: TextAlign.center,
                              style: AvaText.caption.copyWith(color: c.ink2),
                            ),
                            if (_intent != null) ...[
                              const SizedBox(height: 12),
                              ServiceIntentCard(
                                intent: _intent!,
                                placement: IntentCardPlacement.noResults,
                                onContinue: _openIntent,
                                categoryNameResolver: _categoryName,
                              ),
                            ],
                          ],
                        ),
                      )
                    // НАТИЖА БОР — аввал натижалар (эга оқими:
                    // «мавжуд натижаларни кўрсатиш»), охирида камтарона
                    // «Моси топилмадими?» таклифи.
                    : ListView.separated(
                        controller: _listCtrl,
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        itemCount: _results.length + (_intent != null ? 1 : 0),
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: c.line),
                        itemBuilder: (context, i) {
                          if (i >= _results.length) {
                            return Padding(
                              padding: const EdgeInsets.all(10),
                              child: ServiceIntentCard(
                                intent: _intent!,
                                placement: IntentCardPlacement.belowResults,
                                onContinue: _openIntent,
                                categoryNameResolver: _categoryName,
                              ),
                            );
                          }
                          final hit = _results[i];
                          final row = _ResultRow(
                            hit: hit,
                            onTap: () => _open(hit),
                          );
                          final smId = hit.sm?.group.id;
                          return smId != null && _lateSmIds.contains(smId)
                              ? _ExpandIn(
                                  key: ValueKey('home_search_late_sm_$smId'),
                                  // Қайта қуришсиз (кўриниш ўзгармайди): кейинги қурилишда оддий қатор.
                                  onDone: () => _lateSmIds = {..._lateSmIds}..remove(smId),
                                  child: row,
                                )
                              : row;
                        },
                      ),
          ),
        ],
      ],
    );
  }
}

/// Кечикиб келган Супермаркет қатори (эга 2026-12-15 «ҳа»): баландлиги 0 дан очилиб, хиралиги кетиб киради — остидаги
/// натижалар бир кадрда сакрамай, силлиқ пастга сурилади. Тизимда анимациялар ўчирилган бўлса — дарҳол.
class _ExpandIn extends StatefulWidget {
  const _ExpandIn({super.key, required this.child, required this.onDone});

  static const duration = Duration(milliseconds: 260);

  final Widget child;

  /// Бир марта очилди: рўйхат уни айлантириб қайта қурганда (пастга суриб, қайтганда) қайта очилмасин.
  final VoidCallback onDone;

  @override
  State<_ExpandIn> createState() => _ExpandInState();
}

class _ExpandInState extends State<_ExpandIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: _ExpandIn.duration);
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
      widget.onDone();
    } else {
      _c.forward().whenCompleteOrCancel(widget.onDone);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
        sizeFactor: _a,
        axisAlignment: -1,
        child: FadeTransition(opacity: _a, child: widget.child),
      );
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.hit, required this.onTap});

  final HomeSearchHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final lang = context.contentLang;
    final price = hit.price;
    final sm = hit.sm;
    // Супермаркет гуруҳи — Супермаркет қаторидаги каби «12 000 сўм/кг дан» (бирлик билан; мавжуд таклиф бўлмаса — йўқ).
    final priceText = sm != null
        ? (sm.cheapest == null
            ? null
            : context.tr('sm_price_from').replaceAll('{price}', smPricePerUnit(context, sm.cheapest!, sm.group.unit)))
        : (price != null && price > 0 ? '${formatPrice(price)} $kCurrencySum' : null);
    final subtitle = hit.subtitleIn(lang);

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AvaTap.minSize),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              _Thumb(hit: hit),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hit.titleIn(lang),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AvaText.productName.copyWith(color: c.ink),
                    ),
                    const SizedBox(height: 4),
                    // Тур белгиси — тавсиф талаби.
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AvaChip(
                          label: hit.type.label(context),
                          icon: hit.type.icon,
                          tone: AvaChipTone.brand,
                        ),
                        if (subtitle.isNotEmpty)
                          // Видео — туман номи тилга қараб (ID бўйича).
                          GeoDistrictText(
                            hit.clip?.districtId ?? '',
                            fallback: subtitle,
                            style: AvaText.caption.copyWith(color: c.ink3),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (priceText != null) ...[
                const SizedBox(width: 8),
                Text(
                  priceText,
                  style: AvaText.price.copyWith(color: c.brand),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.hit});

  final HomeSearchHit hit;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final url = hit.imageUrl.trim();

    Widget fallback() => Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BorderRadius.circular(AvaRadius.card - 4),
          ),
          child: Icon(hit.type.icon, color: c.ink3, size: 20),
        );

    if (!url.startsWith('http')) return fallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(AvaRadius.card - 4),
      child: CachedNetworkImage(
        imageUrl: url,
        width: 42,
        height: 42,
        fit: BoxFit.cover,
        // 42 px эскиз — тўлиқ ўлчамда декодланмасин (аудит H7).
        memCacheWidth: 240,
        errorWidget: (_, __, ___) => fallback(),
      ),
    );
  }
}
