import 'dart:async';
import '../../ads/widgets/market_grid.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/geo/geo_tier_bar.dart';
import '../../../core/geo/relative_location.dart';
import '../../../core/geo/ring_feed.dart';
import '../../../core/geo/ring_query.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../../../shared/widgets/market_add_button.dart';
import '../../../shared/widgets/market_search_field.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../../china_inquiry/widgets/china_inquiry_entry.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/fair_mix.dart';
import '../../../models/platform_product.dart';
import '../../../repositories/platform_products_repository.dart';
import '../../ads/widgets/platform_market_card.dart';
import '../data/wholesale_ring_source.dart';
import '../../../core/service_config_holder.dart';
import '../../supermarket/partner/sm_partner_registration.dart' show SmPartnerOfferTile;
import '../models/wholesale_product.dart';
import '../models/wholesale_seller.dart';
import '../open_wholesale_seller.dart';
import '../repositories/wholesale_products_repository.dart';
import '../repositories/wholesale_sellers_repository.dart';
import '../services/wholesale_storage_service.dart';
import '../services/wholesale_video_link.dart';
import '../utils/wholesale_labels.dart';
import '../widgets/ship_from_fields.dart';
import '../widgets/wholesale_empty_market.dart';
import '../widgets/wholesale_field_error.dart';
import '../widgets/wholesale_order_entries.dart';
import '../widgets/wholesale_product_card.dart';
import '../widgets/wholesale_selling_toggle.dart';
import '../widgets/wholesale_stream_builder.dart';
import '../utils/wholesale_store.dart';
import '../widgets/wholesale_sellers_list.dart';
import 'wholesale_product_detail_screen.dart';
import 'wholesale_import_screen.dart';
import '../../bulk_images/bulk_images_screen.dart';
import '../../bulk_images/bulk_images_service.dart' show BulkImagesScope;
import 'wholesale_product_form_screen.dart';
import 'wholesale_seller_products_screen.dart';
import '../wholesale_celebrations.dart';

/// Улгуржи маҳсулотининг НИСБИЙ жойи (сотувчининг жўнатиш тумани). Ҳужжатда `regionId` йўқ — вилоят
/// [GeoNames] кешидан (туман ҳужжати фонда юкланади).
String wholesaleLocationLabel(WholesaleProduct p, GeoArea user, String lang) => relativeLocationLabel(
      itemDistrictId: p.districtId,
      itemRegionId: GeoNames.regionIdOfDistrict(p.districtId),
      userDistrictId: user.districtId,
      userRegionId: user.regionId,
      lang: lang,
    );

/// Улгуржи/кичик улгуржи бозор — умумий кириш нуқтаси.
///
/// Хитой бозори ҳам ШУ экран — архитектураси бир хил (эга қарори), фақат
/// [market] билан ажралади: ўша коллекция, ўша сотувчи рўйхати, ўша
/// модерация. Сотувчи иккала бозорга ҳам маҳсулот қўя олади.
///
/// «Сотувчи» таби олиб ташланди (эга, 2026-11-01): бозор экрани — фақат харидор учун. Сотувчи
/// бўлиш, ҳолат ва маҳсулот қўшиш — «＋» → «Менинг дўконим» → «Улгуржи бозор» / «Хитой бозори»
/// ([WholesaleSellerArea], [MainShopScreen]).
///
/// «Бозорлар» 7-босқич (эга, 2026-11-15): бозор кўриниши — сарлавҳада қизил «+» (тасдиқланган, жўнатиш
/// манзили бор сотувчига — шу бозор маҳсулот формаси; бошқаларга — сотувчи бўлиш оқими,
/// [openWholesaleSeller]), ҳудуд қатори (сукут — Республика ҳалқалари, яқиндан узоққа; вилоят/туман
/// танланса — фақат шу ҳудуд; танлов сақланмайди), карточкада нисбий жой («N та эълон» 2026-11-16 да олиб ташланди).
/// «Барча ҳудудларда» сотувчилар доим рўйхат бошида ([mergeAllAreas]). 11-03 даги «ҳудуд фильтри йўқ»
/// қарори шу билан АЛМАШТИРИЛДИ.
class WholesaleMarketScreen extends StatefulWidget {
  const WholesaleMarketScreen({
    super.key,
    required this.userPhone,
    this.market = WholesaleProduct.marketWholesale,
    this.source,
    this.openAdd,
    this.pageSize = 30,
  });

  /// [WholesaleProduct.marketWholesale] ёки [WholesaleProduct.marketChina].
  final String market;

  /// Жорий фойдаланувчи телефони — бош экрандан узатилади (`HomeController`
  /// фақат Home subtree'ида мавжуд, push қилинган экранда `context.read`
  /// ишламайди — ProviderNotFound, қурилмада бўш экран бўлган).
  final String userPhone;

  /// Тест учун (бўлмаса [FirestoreWholesaleListingSource]).
  final WholesaleListingSource? source;

  /// Тест учун: қизил «+» (бўлмаса [openWholesaleSeller] шу бозор билан).
  final Future<void> Function(BuildContext context, String market)? openAdd;

  final int pageSize;

  @override
  State<WholesaleMarketScreen> createState() => _WholesaleMarketScreenState();
}

class _WholesaleMarketScreenState extends State<WholesaleMarketScreen> {
  final _searchCtrl = TextEditingController();
  late final WholesaleListingSource _source = widget.source ?? FirestoreWholesaleListingSource();
  late final _feed = RingFeed<WholesaleProduct>(pageSize: widget.pageSize, tag: 'WholesaleFeed')
    ..addListener(_changed);
  String _query = '';

  /// Ҳудуд (GeoMode.rings): сукут — Республика ҳалқалари; танлов фақат экран очиқ турганда.
  late GeoScope _scope = GeoContext.scopeFor(_geoModule);

  /// «Барча ҳудудларда» сотувчилар маҳсулотлари — бир марта ўқилади (кам ўзгаради).
  List<WholesaleProduct> _allAreas = const [];
  late final WholesaleRingFilter _filter = WholesaleRingFilter(market: widget.market);

  /// AVA дўконининг улгуржи товарлари — эга қарори (2026-09-29):
  /// «АВА дўкони бундан кейин Улгуржи бозор мақомида». Лентада улар
  /// сотувчилар товари билан НАВБАТМА-НАВБАТ туради (`FairMix`), яъни
  /// AVA юқорида тўпланиб қолмайди — Аҳоли бозоридаги қоида билан бир хил.
  List<PlatformProduct> _platform = const [];

  /// Хитой бозорида AVA товари кўрсатилмайди: у ердаги товар хорижий
  /// етказиб берувчиники, валюта ва етказиш муддати ҳам бошқа.
  /// Улгуржида ҳам ЎЧИҚ (эга, 2026-11-01) — [kPlatformInWholesale].
  bool get _showPlatform => kPlatformInWholesale && !_isChina;

  @override
  void initState() {
    super.initState();
    if (_showPlatform) unawaited(_loadPlatform());
    unawaited(_loadAllAreas());
    _restart();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): Улгуржи — ① таблар ② «+»; Хитой — ① ҳудуд ② «+».
    avaGuideEnter(context, _guideSection);
  }

  String get _guideSection => _isChina ? AvaGuideSections.china : AvaGuideSections.wholesale;

  void _changed() {
    if (mounted) setState(() {});
  }

  void _restart() {
    _feed.restart(
      RingPager<WholesaleProduct>(
        plan: ringPlanFor(_scope),
        fetch: _source.fetcher(_filter),
        districtsOf: _source.districtsOf,
      ),
      visibleWhere: _matchesQuery,
    );
  }

  bool _matchesQuery(WholesaleProduct p) =>
      WholesaleProductsRepository.filterBySearch([p], _query).isNotEmpty;

  Future<void> _loadAllAreas() async {
    try {
      final list = await _source.allAreas(_filter);
      if (mounted) setState(() => _allAreas = list);
    } catch (e) {
      // Ўқилмаса — ҳалқа рўйхати ишлайверсин.
      debugPrint('[Wholesale] WHOLESALE_ALL_AREAS_FAILED market=${widget.market}: $e');
    }
  }

  Future<void> _loadPlatform() async {
    try {
      final list = await PlatformProductsRepository().fetchForWholesale();
      if (!mounted) return;
      setState(() => _platform = list);
    } catch (e) {
      // AVA товарлари юкланмаса ҳам лента сотувчилар товари билан
      // ишлайверсин.
      debugPrint('[Wholesale] loadPlatform $e');
    }
  }

  /// Қидирувга мос AVA товарлари. Қидирув бўш бўлса — ҳаммаси.
  List<PlatformProduct> _filteredPlatform() {
    final q = _query.trim().toLowerCase();
    if (!_showPlatform) return const [];
    if (q.isEmpty) return _platform;
    return _platform
        .where((p) =>
            p.name.toLowerCase().contains(q) ||
            p.description.toLowerCase().contains(q))
        .toList(growable: false);
  }

  @override
  void dispose() {
    // Кейинги сафар яна Республика ҳалқаларидан очилсин (танлов сақланмайди).
    GeoContext.clearSessionScope(_geoModule);
    _feed.removeListener(_changed);
    _feed.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  bool get _isChina => widget.market == WholesaleProduct.marketChina;

  String get _geoModule => _isChina ? 'china_market' : 'wholesale_market';

  void _setQuery(String v) {
    setState(() => _query = v);
    _feed.setVisibleWhere(_matchesQuery);
  }

  void _clearSearch() {
    _searchCtrl.clear();
    _setQuery('');
  }

  void _setScope(GeoScope s) {
    _scope = s;
    _restart();
  }

  Future<void> _openAdd() async {
    final custom = widget.openAdd;
    if (custom != null) return custom(context, widget.market);
    await openWholesaleSeller(context, phone: widget.userPhone, market: widget.market);
  }

  /// 0 — маҳсулотлар, 1 — «Сотувчилар» (эга, 2026-11-13; фақат Улгуржида).
  int _tab = 0;

  /// Маҳсулот саҳифаси; йўриқнома маслаҳати (G2) — шу саҳифада, бир марта.
  void _openProduct(WholesaleProduct p, List<WholesaleProduct> items) {
    final route = MaterialPageRoute<void>(builder: (_) => WholesaleProductDetailScreen(product: p, catalog: items));
    Navigator.push(context, route);
    avaGuideTip(context, _guideSection, _isChina ? AvaGuideTriggers.cnProduct : AvaGuideTriggers.wsProduct,
        route: route);
  }

  void _openStore(String sellerId, String sellerName) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WholesaleSellerProductsScreen(
          sellerId: sellerId,
          sellerName: sellerName,
          market: widget.market,
        ),
      ),
    );
  }

  /// Юкланган маҳсулотлар («Барча ҳудудларда» + ҳалқалар), қидирувсиз — «Сотувчилар» таби учун.
  List<WholesaleProduct> get _loaded => mergeAllAreas(_allAreas, [for (final r in _feed.items) r.item]);

  @override
  Widget build(BuildContext context) {
    return AvaBubbleScope(module: _isChina ? AvaBubbleModules.china : AvaBubbleModules.wholesale, child: Scaffold(
      appBar: AppBar(
        // Ихчам тепа (эга, 2026-11-16; аввал 48).
        toolbarHeight: kMarketAppBarHeight,
        // Сарлавҳада «бозор» сўзи йўқ (эга, 2026-11-01: «мантиқан ортиқча»): «Улгуржи» / «Хитой».
        // `wholesale_title` бошқа жойларда (буюртма карточкаси, AVA маҳсулоти, форма) ўзгармаган.
        title: Text(
          context.tr(_isChina ? 'wholesale_screen_title_china' : 'wholesale_screen_title'),
        ),
        // Харидор буюртмалари (4-босқич) — Хитой бозорида буюртма йўқ.
        actions: [
          if (!_isChina) WholesaleBuyerOrdersAction(userPhone: widget.userPhone),
          AvaGuideSpot(
            id: AvaGuideSpots.wsAdd,
            radius: 12,
            child: MarketAddButton(
              key: const ValueKey('wholesale-add-ad'),
              onTap: _openAdd,
              tooltip: context.tr('wholesale_new_product'),
            ),
          ),
        ],
      ),
      body: _marketTab(),
    ));
  }

  Widget _marketTab() {
    final loaded = _loaded;
    // «Сотувчилар» таби: Улгуржида доим; Хитойда фақат 2+ сотувчи бўлса
    // (эга, 2026-11-13 — битта сотувчи бўлса таб фойда бермайди).
    final showTabs = !_isChina ||
        distinctActiveSellers(loaded, market: widget.market) >= kChinaSellersTabMin;
    final tab = showTabs ? _tab : 0;
    // Ихчам тепа (эга, 2026-11-16): ягона қидирув майдони, ҳудуд, таблар — орасида 1 px; «N та эълон» олиб ташланди.
    return Column(children: [
      MarketSearchField(
        fieldKey: const ValueKey('wholesale_search'),
        controller: _searchCtrl,
        hintText: context.tr(_tab == 1 ? 'wholesale_sellers_search_hint' : 'wholesale_search_hint'),
        clearTooltip: context.tr('wholesale_empty_clear_search'),
        onChanged: _setQuery,
        onClear: _clearSearch,
      ),
      const SizedBox(height: kMarketTopRowGap),
      AvaGuideSpot(
        id: AvaGuideSpots.wsGeo,
        radius: 12,
        child: GeoTierBar(compact: true, moduleId: _geoModule, scope: _scope, onChanged: _setScope),
      ),
      const SizedBox(height: kMarketTopRowGap),
      if (_isChina) ChinaInquiryEntry(phone: widget.userPhone),
      if (showTabs)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, kMarketTopRowGap),
          child: SizedBox(
            width: double.infinity,
            height: kMarketTopRowHeight,
            child: AvaGuideSpot(
              id: AvaGuideSpots.wsTabs,
              radius: 20,
              child: SegmentedButton<int>(
              key: const ValueKey('wholesale-market-tabs'),
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: [
                ButtonSegment(value: 0, label: Text(context.tr('wholesale_tab_products'))),
                ButtonSegment(value: 1, label: Text(context.tr('wholesale_tab_sellers'))),
              ],
              selected: {tab},
              onSelectionChanged: (s) {
                setState(() => _tab = s.first);
                // Йўриқнома (G2): «Сотувчилар» таби — сотувчини очиш маслаҳати (бир марта, фақат Улгуржида).
                if (s.first == 1 && !_isChina) {
                  avaGuideTip(context, AvaGuideSections.wholesale, AvaGuideTriggers.wsSellers);
                }
              },
            ),
            ),
          ),
        ),
      Expanded(
        child: tab == 1
            ? WholesaleSellersList(
                products: loaded,
                market: widget.market,
                query: _query,
                onOpen: (s) => _openStore(s.phone, s.companyName),
              )
            : _productsGrid(),
      ),
    ]);
  }

  /// Маҳсулотлар лентаси (таб 0): «Барча ҳудудларда» + ҳалқалар, қидирув клиентда.
  Widget _productsGrid() {
    final items = mergeAllAreas(
      _allAreas.where(_matchesQuery).toList(growable: false),
      _feed.visible(),
    );
    final platform = _filteredPlatform();
    final busy = _feed.loading || !_feed.started || (_feed.hasMore && !_feed.needsManualMore);
    if (items.isEmpty && platform.isEmpty) {
      if (_feed.error != null) return LoadErrorView(error: _feed.error!, onRetry: _feed.loadMore);
      if (busy) {
        if (!_feed.loading && _feed.hasMore) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _feed.loadMore());
        }
        return const Center(child: CircularProgressIndicator());
      }
      if (_feed.needsManualMore) return Center(child: RingFeedFooter(feed: _feed));
      return WholesaleEmptyMarket(
        hasQuery: _query.trim().isNotEmpty,
        narrowedArea: false,
        onClearSearch: _clearSearch,
      );
    }
    // Навбатма-навбат: AVA товари лентанинг бошида тўпланиб
    // қолмасин, сотувчилар товари ҳам кўринсин.
    final entries = FairMix.roundRobin<_MarketEntry>([
      platform.map(_MarketEntry.platform).toList(growable: false),
      items.map(_MarketEntry.seller).toList(growable: false),
    ]);
    final lang = context.contentLang;
    final user = GeoContext.active;
    return Column(children: [
      Expanded(
        // Лента охирига яқинлашганда кейинги саҳифа (тўрда футер доим кўринади — у автоматик юкламайди).
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 600 && _feed.hasMore && !_feed.needsManualMore) _feed.loadMore();
            return false;
          },
          child: MarketProductGrid(
          itemCount: entries.length,
          itemBuilder: (_, i) {
            final e = entries[i];
            final avaProduct = e.platform;
            if (avaProduct != null) {
              return PlatformMarketCard(
                product: avaProduct,
                catalog: platform,
                wholesale: true,
              );
            }
            final p = e.seller!;
            return WholesaleProductCard(
              product: p,
              locationLabel: wholesaleLocationLabel(p, user, lang),
              // Сотувчи номи → магазини (эга, 2026-11-13; Улгуржи ва Хитой).
              onSellerTap: p.sellerId.trim().isEmpty
                  ? null
                  : () => _openStore(p.sellerId, p.sellerCompanyName),
              onTap: () => _openProduct(p, items),
            );
          },
          ),
        ),
      ),
      // Кейинги саҳифа: юкланмоқда / хато / «Яна кўрсатиш».
      if (_feed.hasMore || _feed.error != null) RingFeedFooter(feed: _feed, auto: false),
    ]);
  }
}

/// "Мен сотувчиман" — сотувчи ҳолатига қараб: рўйхатдан ўтиш формаси,
/// кутилмоқда/рад этилган ҳолат, ёки ўз маҳсулотлари рўйхати.
///
/// Public: «Менинг дўконим» (`MyShopScreen`) ҳам шу вижетни қайта ишлатади —
/// рўйхатдан ўтиш, ҳолат ва маҳсулотлар рўйхати иккинчи марта ёзилмайди.
class WholesaleSellerArea extends StatefulWidget {
  const WholesaleSellerArea({super.key, required this.phone, required this.market});

  final String phone;

  /// Маҳсулотлар шу бозорга қўшилади ва шу бозорники кўрсатилади.
  final String market;

  @override
  State<WholesaleSellerArea> createState() => _WholesaleSellerAreaState();
}

class _WholesaleSellerAreaState extends State<WholesaleSellerArea> {
  final _sellersRepo = WholesaleSellersRepository();
  final _companyCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  String _sellerType = '';

  /// Хитой бўлимида рўйхатдан ўтганда — Хитойдаги тури (ихтиёрий; эга, «Б»).
  String _chinaType = '';
  bool _registering = false;

  /// Жўнатиш манзили (У1) — етказиш ҳақи учун мажбурий.
  ShipFromDraft _shipFrom = shipFromDraftFromCurrentArea();

  /// Рад этилган сотувчи маълумотини тузатиб қайта юбориш формаси очиқми.
  bool _editingRejected = false;

  /// Майдон ёнидаги хато матн калитлари (`null` — хато йўқ) ва скролл учун калитлар.
  String? _typeErr;
  String? _companyErr;
  String? _shipErr;
  final _typeKey = GlobalKey();
  final _companyKey = GlobalKey();
  final _shipKey = GlobalKey();

  /// Сотувчи ҳужжати stream'и: аввал `build` ичида ҳар қайта чизишда янгидан
  /// очилар эди (янги obuna) — энди телефонга қараб бир марта.
  Stream<WholesaleSeller?>? _sellerStream;
  String _sellerStreamPhone = '';

  Stream<WholesaleSeller?> _watchSeller(String phone) {
    if (_sellerStream == null || _sellerStreamPhone != phone) {
      _sellerStreamPhone = phone;
      _sellerStream = _sellersRepo.watchByPhone(phone);
    }
    return _sellerStream!;
  }

  /// Тасдиқ табриги шу экранда бир марта текширилади (ҳар rebuild'да эмас).
  bool _approvedCelebrationChecked = false;

  /// Эга, 2026-10-31: сотувчи тасдиқланганда табрик («ҳа»). Тасдиқ шу экран
  /// очиқлигида келса ҳам (stream), кейин кирганда ҳам — қурилмада бир марта.
  void _maybeCelebrateApproved(WholesaleSeller seller) {
    if (_approvedCelebrationChecked) return;
    _approvedCelebrationChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) celebrateWholesaleSellerApprovedOnce(context, seller: seller);
    });
  }

  @override
  void dispose() {
    _companyCtrl.dispose();
    _ownerCtrl.dispose();
    super.dispose();
  }

  String get _phone => widget.phone;

  /// Рад этилган сотувчининг мавжуд маълумотини формага қўяди ва форма очади.
  void _startResubmit(WholesaleSeller s) {
    _companyCtrl.text = s.companyName;
    _ownerCtrl.text = s.ownerName;
    _sellerType = s.sellerType;
    _chinaType = s.chinaSellerType;
    _shipFrom = ShipFromDraft(
      regionId: s.regionId,
      districtId: s.districtId,
      address: s.address,
      lat: s.lat,
      lng: s.lng,
    );
    setState(() => _editingRejected = true);
  }

  Future<void> _register() async {
    final company = _companyCtrl.text.trim();
    // Хатолар майдон ёнида (SnackBar эмас) + биринчи хатога скролл.
    // Янги рўйхатдан ўтишда координата ҳам шарт (эга, 2026-10-23); сервер rules'и ҳам шуни талаб қилади.
    final typeErr = _sellerType.isEmpty ? 'wholesale_err_seller_type' : null;
    final companyErr = company.length < 2 ? 'wholesale_err_company_name' : null;
    final shipErr = _shipFrom.validate(requireCoords: true);
    if (typeErr != null || companyErr != null || shipErr != null) {
      setState(() {
        _typeErr = typeErr;
        _companyErr = companyErr;
        _shipErr = shipErr;
      });
      final first = typeErr != null
          ? _typeKey
          : (companyErr != null ? _companyKey : _shipKey);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = first.currentContext;
        if (c != null) {
          Scrollable.ensureVisible(c,
              duration: const Duration(milliseconds: 200), alignment: 0.1);
        }
      });
      return;
    }
    setState(() => _registering = true);
    try {
      if (_editingRejected) {
        // Рад этилган сотувчи: ҳужжат ўша, ҳолат rejected → pending (Rules фақат шуни беради).
        await _sellersRepo.resubmit(WholesaleSeller(
          phone: _phone,
          companyName: company,
          ownerName: _ownerCtrl.text.trim(),
          sellerType: _sellerType,
          regionId: _shipFrom.regionId,
          districtId: _shipFrom.districtId,
          address: _shipFrom.address.trim(),
          lat: _shipFrom.lat,
          lng: _shipFrom.lng,
          chinaSellerType: _chinaType,
        ));
        if (!mounted) return;
        setState(() => _editingRejected = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('wholesale_resubmit_sent'))),
        );
        return;
      }
      await _sellersRepo.register(
        phone: _phone,
        companyName: company,
        ownerName: _ownerCtrl.text.trim(),
        sellerType: _sellerType,
        regionId: _shipFrom.regionId,
        districtId: _shipFrom.districtId,
        address: _shipFrom.address.trim(),
        lat: _shipFrom.lat,
        lng: _shipFrom.lng,
        chinaSellerType: widget.market == WholesaleProduct.marketChina ? _chinaType : '',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('wholesale_register_sent'))),
      );
      // Йўриқнома (G2): ариза админга кетди — тасдиқлангач маҳсулот жойлайди (бир марта; Улгуржи).
      if (widget.market != WholesaleProduct.marketChina) {
        avaGuideTip(context, AvaGuideSections.wholesale, AvaGuideTriggers.wsSent);
      }
    } catch (e) {
      debugPrint('[Wholesale] register failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error,
          content: Text(context.tr('wholesale_action_failed')),
        ),
      );
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = _phone;
    if (phone.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            context.tr('wholesale_need_phone'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return WholesaleStreamBuilder<WholesaleSeller?>(
      stream: _watchSeller(phone),
      // Хато — «сотувчи йўқ» эмас: ўқилмаса рўйхатдан ўтиш формаси очилмасин.
      // Firestore stream хатодан кейин ёпилади: кэшни ташлаб қайта улаймиз.
      onRetry: () => setState(() => _sellerStream = null),
      builder: (context, seller) {
        if (seller == null) return _registerForm();
        if (seller.isPending) return _statusCard(seller);
        if (seller.isRejected) {
          return _editingRejected
              ? _registerForm(rejected: seller)
              : _statusCard(seller);
        }
        _maybeCelebrateApproved(seller);
        return _MyProductsView(seller: seller, market: widget.market);
      },
    );
  }

  /// [rejected] берилса — рад этилган сотувчи маълумотини тузатиб қайта юбориш.
  Widget _registerForm({WholesaleSeller? rejected}) {
    final resubmit = rejected != null;
    // Йўриқнома (G2): Хитойда «+» → рўйхатдан ўтиш (сотувчи эмас) — рўйхат Улгуржи билан умумий (бир марта).
    if (!resubmit && widget.market == WholesaleProduct.marketChina) {
      avaGuideTip(context, AvaGuideSections.china, AvaGuideTriggers.cnJoin);
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          context.tr(resubmit
              ? 'wholesale_resubmit_title'
              : 'wholesale_register_title'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        if (resubmit && rejected.adminNote.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              context
                  .tr('wholesale_reason')
                  .replaceAll('{note}', rejected.adminNote),
              style: TextStyle(color: AppColors.error),
            ),
          ),
        Text(
          // Рўйхат битта — иккала бозор ҳам `wholesale_sellers`дан
          // фойдаланади, шунинг учун Хитой бозорида буни айтиб қўямиз.
          context.tr('wholesale_register_body') +
              (widget.market == WholesaleProduct.marketChina
                  ? context.tr('wholesale_register_body_china')
                  : ''),
          style: TextStyle(color: AppColors.sectionMuted),
        ),
        const SizedBox(height: 20),
        Text(context.tr('wholesale_who_are_you'),
            key: _typeKey,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final t in WholesaleSeller.sellerTypes)
            ChoiceChip(
              label: Text(context.tr(WholesaleSeller.typeLabelKey(t))),
              selected: _sellerType == t,
              onSelected: (_) => setState(() {
                _sellerType = t;
                _typeErr = null;
              }),
            ),
        ]),
        if (_typeErr != null) WholesaleFieldError(textKey: _typeErr!),
        // Хитой бўлимида — Хитойдаги тури (ихтиёрий, алоҳида майдон; эга, 2026-11-13 «Б»).
        if (widget.market == WholesaleProduct.marketChina) ...[
          const SizedBox(height: 16),
          Text(context.tr('wholesale_china_type_title'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          WholesaleChinaTypeChips(
            value: _chinaType,
            onChanged: (t) => setState(() => _chinaType = t),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          key: _companyKey,
          controller: _companyCtrl,
          onChanged: (_) {
            if (_companyErr != null) setState(() => _companyErr = null);
          },
          decoration: InputDecoration(
            labelText: context.tr('wholesale_field_company'),
            errorText: _companyErr == null ? null : context.tr(_companyErr!),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ownerCtrl,
          decoration: InputDecoration(
            labelText: context.tr('wholesale_field_owner'),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        KeyedSubtree(
          key: _shipKey,
          child: ShipFromFields(
            value: _shipFrom,
            locationRequired: true,
            onChanged: (v) => setState(() {
              _shipFrom = v;
              _shipErr = null;
            }),
          ),
        ),
        if (_shipErr != null) WholesaleFieldError(textKey: _shipErr!),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _registering ? null : _register,
          child: _registering
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(context.tr(
                  resubmit ? 'wholesale_resubmit_cta' : 'wholesale_register_cta')),
        ),
        if (resubmit)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _registering
                  ? null
                  : () => setState(() => _editingRejected = false),
              child: Text(context.tr('cancel')),
            ),
          ),
      ],
    );
  }

  Widget _statusCard(WholesaleSeller seller) {
    final pending = seller.isPending;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              pending ? Icons.hourglass_top : Icons.block,
              size: 48,
              color: pending ? Colors.orange : Colors.red,
            ),
            const SizedBox(height: 12),
            Text(
              pending
                  ? context.tr('wholesale_status_pending_title')
                  : context.tr('wholesale_status_rejected_title'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            if (!pending && seller.adminNote.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                  context
                      .tr('wholesale_reason')
                      .replaceAll('{note}', seller.adminNote),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.sectionMuted)),
            ],
            // Рад этилганда чиқиш йўли: маълумотни тузатиб қайта юбориш.
            if (!pending) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => _startResubmit(seller),
                icon: const Icon(Icons.edit_outlined, size: 20),
                label: Text(context.tr('wholesale_resubmit_cta')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MyProductsView extends StatelessWidget {
  const _MyProductsView({required this.seller, required this.market});

  final WholesaleSeller seller;

  /// Фақат шу бозордаги маҳсулотлар кўрсатилади ва янгиси ҳам шу
  /// бозорга қўшилади.
  final String market;

  @override
  Widget build(BuildContext context) {
    final repo = WholesaleProductsRepository();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        // Жўнатиш манзили МАЖБУРИЙ (D-GEO-14): усиз товар қўшиб бўлмайди
        // (rules ҳам рад этади) — аввал манзил ойнаси.
        onPressed: () => seller.sellingPaused
            // Сотиш тўхтатилган — янги маҳсулот йўқ (rules ҳам рад этади); аввал «Сотишни қайта бошлаш».
            ? ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.tr('wholesale_selling_paused_add_hint'))))
            : seller.hasShipFrom
            ? Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      WholesaleProductFormScreen(seller: seller, market: market),
                ),
              )
            : _editShipFrom(context),
        icon: const Icon(Icons.add),
        label: Text(context.tr('wholesale_new_product')),
      ),
      body: Column(
        children: [
          // Келган буюртмалар + тўлов картаси (4-босқич; қабул/рад йўқ).
          if (market != WholesaleProduct.marketChina) WholesaleSellerOrdersPanel(
              sellerPhone: seller.phone,
              cardLast4: seller.hasPayoutCard ? seller.cardLast4 : '',
              // S4: «Ўзим етказаман» (эга, 2026-11-13/14).
              selfDelivery: seller.selfDelivery,
            ),
          // «Сотишни тўхтатиш / қайта бошлаш» (эга 2026-12-03) — тасдиқланган сотувчи.
          if (seller.isApproved) WholesaleSellingToggleTile(seller: seller),
          // Эски сотувчи (У1 дан олдин рўйхатдан ўтган) — жўнатиш манзили
          // йўқ: етказиш ҳақи ҳисобланмайди, шунинг учун эслатиб турамиз.
          if (!seller.hasShipFrom)
            Material(
              color: Colors.orange.shade50,
              child: InkWell(
                onTap: () => _editShipFrom(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [
                    Icon(Icons.place_outlined, color: Colors.orange.shade800),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.tr('wholesale_ship_from_banner'),
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600, color: Colors.orange.shade900),
                      ),
                    ),
                    Icon(Icons.chevron_right, color: Colors.orange.shade800),
                  ]),
                ),
              ),
            ),
          // Хитой бўлимида — Хитойдаги тури (эга, 2026-11-13 «Б»): магазинда кўринади.
          if (market == WholesaleProduct.marketChina)
            ListTile(
              key: const ValueKey('wholesale-china-type-row'),
              dense: true,
              leading: const Icon(Icons.flag_outlined),
              title: Text(context.tr('wholesale_china_type_title')),
              subtitle: Text(
                WholesaleSeller.chinaTypeLabelKey(seller.chinaSellerType).isEmpty
                    ? context.tr('wholesale_china_type_none')
                    : context.tr(WholesaleSeller.chinaTypeLabelKey(seller.chinaSellerType)),
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _editChinaType(context),
            ),
          // Excel орқали оммавий юклаш (эга, 2026-11-19): фақат манзили бор тасдиқланган сотувчи
          // (сервер ҳам текширади: SELLER_NOT_APPROVED / SHIP_FROM_REQUIRED).
          if (seller.hasShipFrom)
            ListTile(
              key: const ValueKey('wholesale-import-row'),
              dense: true,
              leading: const Icon(Icons.table_chart_outlined),
              title: Text(context.tr('wsimp_entry')),
              subtitle: Text(context.tr('wsimp_entry_sub')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => WholesaleImportScreen(market: market)),
              ),
            ),
          // «Расмларни оммавий юклаш» (эга 2026-11-29): Excel импорти ёнида; SKU файл номи бўйича (сервер текширади).
          if (seller.hasShipFrom)
            ListTile(
              key: const ValueKey('wholesale-bulk-images-row'),
              dense: true,
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.tr('bimg_entry')),
              subtitle: Text(context.tr('bimg_entry_sub')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => BulkImagesScreen(scope: BulkImagesScope.wholesale, market: market)),
              ),
            ),
          // «Супермаркетга чиқариш» (эга 2026-11-28, ҳамкор модели): тасдиқланган сотувчи ўз таклифларини AVA Супермаркетга.
          // Эга 2026-12-03: ҳамма жойда БИР ХИЛ ҳамкорлик таклифи (ягона карта: ҳамкор бўлмаса — «Ҳамкор бўлинг»,
          // бўлса — кабинет).
          if (market != WholesaleProduct.marketChina && seller.isApproved && ServiceConfigHolder.isVisible('supermarket'))
            const Padding(
              key: ValueKey('wholesale-supermarket-row'),
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SmPartnerOfferTile(showForPartners: true),
            ),
          Expanded(
            // StatefulBuilder: «Қайта уриниш» шу ерни қайта қуради ва янги stream олинади.
            child: StatefulBuilder(
              builder: (context, setRetry) => WholesaleStreamBuilder<List<WholesaleProduct>>(
              stream: repo.watchBySeller(seller.phone, market: market),
              onRetry: () => setRetry(() {}),
              builder: (context, data) {
                final items = data ?? const <WholesaleProduct>[];
                if (items.isEmpty) {
                  return Center(
                      child: Text(context.tr('wholesale_no_products_yet')));
                }
                // Расмлар AVA Дўкон (Сотувчи POS) каби — катта, cover, грид карта
                // (эга қарори, 2026-09-24). Аввал кичик CircleAvatarли ListTile эди.
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _myProductTile(context, repo, items[i]),
                );
              },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Хитойдаги турини танлаш варағи (сотувчи ўзи; модерациясиз — эга).
  Future<void> _editChinaType(BuildContext context) async {
    var value = seller.chinaSellerType;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(ctx.tr('wholesale_china_type_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              WholesaleChinaTypeChips(value: value, onChanged: (t) => setSheet(() => value = t)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  try {
                    await WholesaleSellersRepository().updateChinaSellerType(seller.phone, value);
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    debugPrint('[Wholesale] updateChinaSellerType failed: $e');
                    if (!ctx.mounted) return;
                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                      backgroundColor: AppColors.error,
                      content: Text(ctx.tr('wholesale_action_failed')),
                    ));
                  }
                },
                child: Text(ctx.tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('wholesale_china_type_saved'))),
      );
    }
  }

  /// Жўнатиш манзилини киритиш/ўзгартириш варағи (эски сотувчилар учун).
  Future<void> _editShipFrom(BuildContext context) async {
    var draft = ShipFromDraft(
      regionId: seller.regionId.isNotEmpty ? seller.regionId : shipFromDraftFromCurrentArea().regionId,
      districtId: seller.districtId.isNotEmpty ? seller.districtId : shipFromDraftFromCurrentArea().districtId,
      address: seller.address,
      lat: seller.lat,
      lng: seller.lng,
    );
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ShipFromFields(value: draft, onChanged: (v) => setSheet(() => draft = v)),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () async {
                    final err = draft.validate();
                    if (err != null) {
                      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(ctx.tr(err))));
                      return;
                    }
                    try {
                      await WholesaleSellersRepository().updateShipFrom(WholesaleSeller(
                        phone: seller.phone,
                        companyName: seller.companyName,
                        regionId: draft.regionId,
                        districtId: draft.districtId,
                        address: draft.address.trim(),
                        lat: draft.lat,
                        lng: draft.lng,
                      ));
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      debugPrint('[Wholesale] updateShipFrom failed: $e');
                      if (!ctx.mounted) return;
                      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                        backgroundColor: AppColors.error,
                        content: Text(ctx.tr('wholesale_action_failed')),
                      ));
                    }
                  },
                  child: Text(ctx.tr('save')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('wholesale_ship_from_saved'))),
      );
    }
  }

  /// Ўчириш — ТАСДИҚ билан (2026-09-29).
  ///
  /// Аввал меню банди босилиши биланоқ маҳсулот ўчиб кетар эди: битта
  /// нотўғри тегиш сотувчининг маҳсулотини бутунлай йўқотарди.
  /// Ҳужжат ўчгач расмлар ҳам Storage'дан тозаланади — уларга бошқа
  /// ҳеч ким мурожаат қилмайди, аввал эса улар у ерда абадий қолиб
  /// кетар эди (`WholesaleStorageService.deleteImages` ёзилган, лекин
  /// ҳеч қаердан чақирилмас эди).
  Future<void> _confirmDelete(
    BuildContext context,
    WholesaleProductsRepository repo,
    WholesaleProduct p,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final deletedText = context.tr('wholesale_deleted');
    final failedText = context.tr('wholesale_delete_failed');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(dialogCtx.tr('wholesale_delete_title')),
        content: Text(
          dialogCtx
              .tr('wholesale_delete_body')
              .replaceAll('{title}', p.title),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(dialogCtx.tr('cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(dialogCtx.tr('delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // Хато фойдаланувчига кўрсатилади (эга 2026-12-03): аввал `repo.delete` хатоси жим ютилар, сотувчи
    // маҳсулот ўчди деб ўйларди. Матн уч тилда (`wholesale_delete_failed`), ички сабаб — фақат логда.
    try {
      await repo.delete(p.id);
    } catch (e) {
      debugPrint('[Wholesale] WHOLESALE_PRODUCT_DELETE_FAILED: $e');
      messenger.showSnackBar(SnackBar(backgroundColor: AppColors.error, content: Text(failedText)));
      return;
    }
    // Расмлар ҳужжатдан КЕЙИН ўчирилади: Storage хатоси эълоннинг
    // ўчишига тўсқинлик қилмасин.
    if (p.imageUrls.isNotEmpty) {
      try {
        await WholesaleStorageService().deleteImages(p.imageUrls);
      } catch (e) {
        debugPrint('[Wholesale] WHOLESALE_IMAGE_DELETE_FAILED: $e');
      }
    }
    messenger.showSnackBar(SnackBar(content: Text(deletedText)));
  }

  Widget _myProductTile(
    BuildContext context,
    WholesaleProductsRepository repo,
    WholesaleProduct p,
  ) {
    void onMenu(String action) async {
      if (action == 'edit') {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                WholesaleProductFormScreen(seller: seller, existing: p),
          ),
        );
      } else if (action == 'hide' || action == 'republish') {
        // Натижа кўринсин: аввал ҳеч қандай жавоб йўқ эди.
        final messenger = ScaffoldMessenger.of(context);
        final okText = context.tr(action == 'hide'
            ? 'wholesale_hidden'
            : 'wholesale_republished');
        final failText = context.tr('wholesale_action_failed');
        try {
          if (action == 'hide') {
            await repo.deactivate(p.id);
          } else {
            await repo.republish(p.id);
          }
          messenger.showSnackBar(SnackBar(content: Text(okText)));
        } catch (e) {
          debugPrint('[Wholesale] $action failed: $e');
          messenger.showSnackBar(SnackBar(
              backgroundColor: AppColors.error, content: Text(failText)));
        }
      } else if (action == 'delete') {
        await _confirmDelete(context, repo, p);
      } else if (action == 'add_video') {
        await _addVideo(context, repo, p);
      } else if (action == 'view_video') {
        await _viewVideo(context, p);
      }
    }

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.cardBorderMuted),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ColoredBox(
                      color: Colors.grey.shade100,
                      child: p.imageUrls.isEmpty
                          ? const Icon(Icons.inventory_2_outlined, size: 40)
                          : CachedNetworkImage(
                              imageUrl: p.imageUrls.first,
                              width: double.infinity,
                              height: double.infinity,
                              // contain: расм четлари қирқилмайди (ега 2026-10-19).
                              fit: BoxFit.contain,
                              errorWidget: (_, __, ___) => const Icon(
                                  Icons.image_not_supported_outlined),
                            ),
                    ),
                  ),
                  if (p.videoClipIds.isNotEmpty)
                    Positioned(
                      top: 4,
                      left: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(Icons.play_circle_fill,
                            color: Colors.white, size: 16),
                      ),
                    ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Material(
                      color: Colors.black45,
                      shape: const CircleBorder(),
                      child: PopupMenuButton<String>(
                        onSelected: onMenu,
                        icon: const Icon(Icons.more_vert,
                            color: Colors.white, size: 20),
                        padding: EdgeInsets.zero,
                        iconSize: 20,
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'edit', child: Text(context.tr('edit'))),
                          // Ҳар маҳсулотга битта ихтиёрий видео (эга,
                          // 2026-10-31): бор бўлса яна қўшиш таклиф қилинмайди.
                          if (p.videoClipIds.isEmpty)
                            PopupMenuItem(
                              value: 'add_video',
                              child: Text(context.tr('wholesale_menu_add_video')),
                            ),
                          if (p.videoClipIds.isNotEmpty)
                            PopupMenuItem(
                              value: 'view_video',
                              child:
                                  Text(context.tr('wholesale_menu_view_video')),
                            ),
                          if (p.isActive)
                            PopupMenuItem(
                                value: 'hide',
                                child: Text(context.tr('wholesale_menu_hide'))),
                          // Яширилган маҳсулотни қайта текширувга юбориш
                          // (Rules: inactive → pending; ўзини active қилолмайди).
                          if (p.isInactive)
                            PopupMenuItem(
                                value: 'republish',
                                child: Text(
                                    context.tr('wholesale_menu_republish'))),
                          PopupMenuItem(
                              value: 'delete',
                              child: Text(context.tr('delete'))),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Text(
                p.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: AppText.bodyMedium,
                ),
              ),
            ),
            Text(
              wholesalePriceLine(context, p),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primaryText,
                fontSize: AppText.titleSmall,
              ),
            ),
            Text(
              '${context.tr('wholesale_moq_line').replaceAll('{qty}', '${p.moq}').replaceAll('{unit}', wholesaleUnitLabel(context, p.unit))}'
              ' · ${context.tr(_statusLabelKey(p.status))}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: AppColors.sectionMuted),
            ),
          ],
        ),
      ),
    );
  }

  /// AVAGram'да видео/реклама нашр қилиш — [WholesaleVideoLink].
  Future<void> _addVideo(
    BuildContext context,
    WholesaleProductsRepository repo,
    WholesaleProduct p,
  ) async {
    try {
      final linked = await WholesaleVideoLink.publishAndLink(
        context,
        sellerPhone: seller.phone,
        productId: p.id,
      );
      if (!context.mounted || !linked) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('wholesale_video_linked'))),
      );
    } catch (e) {
      debugPrint('[Wholesale] addVideo failed: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error,
          content: Text(context.tr('wholesale_action_failed')),
        ),
      );
    }
  }

  Future<void> _viewVideo(BuildContext context, WholesaleProduct p) {
    return WholesaleVideoLink.openLinkedClip(
      context,
      sellerPhone: seller.phone,
      clipIds: p.videoClipIds,
    );
  }

  String _statusLabelKey(String status) {
    switch (status) {
      case WholesaleProduct.statusPending:
        return 'wholesale_status_pending';
      case WholesaleProduct.statusActive:
        return 'wholesale_status_active';
      case WholesaleProduct.statusInactive:
        return 'wholesale_status_inactive';
      default:
        return status;
    }
  }
}


/// Хитойдаги сотувчи тури танлови: «Хитой фабрикаси» / «Воситачи (байер)».
/// Танланганини яна босиш — бўшатади (ихтиёрий майдон).
class WholesaleChinaTypeChips extends StatelessWidget {
  const WholesaleChinaTypeChips({super.key, required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, children: [
      for (final t in WholesaleSeller.chinaSellerTypes)
        ChoiceChip(
          key: ValueKey('wholesale-china-type-$t'),
          label: Text(context.tr(WholesaleSeller.chinaTypeLabelKey(t))),
          selected: value == t,
          onSelected: (_) => onChanged(value == t ? '' : t),
        ),
    ]);
  }
}

/// Улгуржи лентасидаги битта катак: ё сотувчи товари, ё AVA дўкони
/// товари (эга қарори, 2026-09-29).
class _MarketEntry {
  const _MarketEntry._({this.seller, this.platform});

  factory _MarketEntry.seller(WholesaleProduct p) =>
      _MarketEntry._(seller: p);
  factory _MarketEntry.platform(PlatformProduct p) =>
      _MarketEntry._(platform: p);

  final WholesaleProduct? seller;
  final PlatformProduct? platform;
}
