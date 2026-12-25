import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:cloud_functions/cloud_functions.dart' show FirebaseFunctionsException;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, listEquals;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../chat/screens/chat_screen.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart' show canonicalPhoneId, formatMoney, phoneDigits;
import '../../tv_market/repositories/tv_shop_repository.dart';
import '../../tv_market/services/tv_clip_link.dart';
import '../../wholesale/models/wholesale_product.dart';
import '../../wholesale/repositories/wholesale_products_repository.dart';
import '../../wholesale/services/wholesale_storage_service.dart';
import '../../../repositories/service_config_repository.dart';
import 'sm_grant_setup_screen.dart';
import 'sm_partner_cabinet.dart';
import 'sm_partner_import_screen.dart';
import 'sm_partner_offer_video_tile.dart';
import 'sm_partner_orders_screen.dart';
import 'sm_partner_registration.dart';
import '../data/supermarket_repository.dart';
import '../domain/sm_access.dart' show kSmPartnerSetupHint;
import '../domain/sm_offer.dart';
import '../domain/sm_taxonomy.dart';
import '../domain/sm_variety.dart';
import '../widgets/sm_showcase_widgets.dart' show SmShowcaseOfferCard;
import 'sm_partner_service.dart';

/// «Супермаркетга чиқариш» (эга 2026-11-28, а-вариант) — тасдиқланган Улгуржи сотувчиси ЎЗ таклифларини AVA
/// Супермаркетга қўяди: қўлда (гуруҳ/нав/сифат/қадоқ/нарх/қолдиқ/ҳолат) ёки Excel. Харидор «AVA Супермаркет»ни
/// кўради; модерациядан ўтгач сотувга чиқади. Тўлов кейинга қолдирилган (матнда айтилади).
class SmPartnerScreen extends StatefulWidget {
  const SmPartnerScreen(
      {super.key,
      this.service,
      this.loadTaxonomy,
      this.pickFile,
      this.bulkImagesScreen,
      this.addPhotos,
      this.loadCatalog,
      this.loadFarmerGroups,
      this.offerPrefill,
      this.loadMarketProducts,
      this.partnerStateHint,
      this.initialRegistration,
      this.geoRepository});

  /// Тест учун: қисқа созлаш экранидаги вилоят/туман рўйхати (эга 2026-12-25); сукут — Firestore `geo_*`.
  final ServiceConfigRepository? geoRepository;

  /// Ҳозиргина сервердан олинган ҳамкор ҳолати (2-тўлқин, эга 2026-12-15): тез йўлдан ([SmPartnerQuickAddScreen])
  /// кабинетга ўтилганда биринчи юклашда `partnerGetSmRegistration` қайта чақирилмайди. Кейинги юклашлар — сервердан.
  final SmPartnerRegInfo? initialRegistration;

  /// Тест учун: «Бозордаги маҳсулотларимдан олиш» рўйхати; сукут — `tv_shop_items` (ownerPhone) + `wholesale_products`
  /// (sellerId), мавжуд репозиторийлар орқали.
  final Future<List<SmMarketPick>> Function()? loadMarketProducts;

  /// Олдиндан маълум ҳамкор ҳолати (`getSupermarketAccess.partnerState`; эга 2026-12-07 «кеч очилади»): `active` бўлса
  /// маҳсулотлар рўйхати ҳолат жавобини КУТМАЙ параллел сўралади. Фақат тезлик учун — кабинет барибир сервер ҳолатига
  /// қараб чизилади. Сукут — [SupermarketAccessCache] даги охирги қиймат.
  final String? partnerStateHint;

  /// Бозор/Улгуржи маҳсулотидан «ҳамкорлик орқали кўчириш» (эга 2026-12-03): кабинет юклангач — шу маҳсулот шакли
  /// (ном, расм, нарх, тавсиф тўлдирилган) ўзи очилади; ҳамкор фаол бўлмаса — очилмайди.
  final SmOfferPrefill? offerPrefill;

  /// Тест учун: деҳқон гуруҳлари; сукут — `getSupermarketAccess` кеши.
  final Future<Set<String>> Function()? loadFarmerGroups;

  /// Тест учун: каталог таклифлари (навлар тугмалари учун); сукут — [FirebaseSupermarketApi.loadOffers].
  final Future<List<SmOffer>> Function(SmTaxonomy tx)? loadCatalog;

  /// Тест учун: расм танлаш+юклаш (сукут — галерея → Storage). Юкланган ҳаволалар қайтади.
  final Future<List<String>> Function()? addPhotos;

  final SmPartnerService? service;

  /// Тест учун: «Расмларни оммавий юклаш» экрани (сукут — [BulkImagesScreen] smPartner).
  final Widget Function()? bulkImagesScreen;

  /// Тест учун; сукут — `taxonomy/supermarket`.
  final Future<SmTaxonomy> Function()? loadTaxonomy;
  final Future<({String name, Uint8List bytes})?> Function()? pickFile;

  @override
  State<SmPartnerScreen> createState() => _SmPartnerScreenState();
}

class _SmPartnerScreenState extends State<SmPartnerScreen> {
  late final SmPartnerService _svc = widget.service ?? SmPartnerService();
  SmTaxonomy _tx = SmTaxonomy.empty;
  List<SmPartnerOffer> _offers = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  /// Рўйхат фильтри (эга 2026-12-07 кабинет дизайни); `null` — барчаси.
  SmpOfferState? _filter;

  // «Гуруч — деҳқондан тўғридан-тўғри: оммавий оферта» карточкаси кабинетдан олиб ташланди (эга 2026-12-07);
  // офертани юклаш ҳам йўқ. Деҳқон шартномаси — админ «Деҳқонлар (гуруч)» табида (adminUpsertSmFarmerContract).

  /// «AVA ҳамкори» ҳолати (эга 2026-12-03); фаол бўлмаса — рўйхатдан ўтиш карточкаси (таклифлар юкланмайди).
  SmPartnerRegInfo? _reg;

  /// Шу экранда охирги марта сервердан келган ҳолат — қайта юклашда (таҳрир, ўчириш, пастга тортиш) маҳсулотлар
  /// ҳолатни кутмай параллел сўралиши учун.
  String? _lastState;

  /// «Тайёр» кутаётган буюртмалар (эга 2026-12-03).
  int _pendingOrders = 0;

  /// Фаол бўлмаган ҳамкорнинг буюртмалари сони (аудит «тузат»): бўлса — кабинетда «Буюртмалар» қатори қолади.
  int _ordersTotal = 0;

  /// Буюртмалар ҳали келмаган (2-тўлқин, эга 2026-12-15): карточкада кичик лоадер, рўйхат уни кутмайди.
  bool _ordersLoading = false;

  /// Ҳолат жавоби ҳали келмаган, лекин «active» белгиси бўйича маҳсулотлар аллақачон чизилган.
  bool _regPending = false;

  /// Охирги [_load] рақами: кечиккан (эски) юклашнинг натижаси янгисининг устидан ёзилмасин.
  int _loadGen = 0;

  /// «Маҳсулот қўшиш» шакли очилмоқда/очиқ (2-тўлқин): икки марта босилса — битта шакл.
  bool _opening = false;

  /// Деҳқон гуруҳлари — биринчи шакл очилганда бир марта (шакл уни кутмайди: [SmPartnerOfferDialog.farmerGroupIdsLater]).
  late final Future<Set<String>> _farmerF = _loadFarmerGroups();

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      // Бозор маҳсулотидан кўчириш (эга 2026-12-03): фаол ҳамкорга — тўлдирилган шакл бир марта очилади.
      if (mounted && widget.offerPrefill != null && _reg != null && _reg!.isActive) _edit(null, widget.offerPrefill);
    });
  }

  /// Ҳолат (биринчи юклашда — тез йўлдан берилгани, бир марта).
  Future<SmPartnerRegInfo> _registration() {
    final given = _givenReg;
    if (given != null) {
      _givenReg = null;
      return Future.value(given);
    }
    return _svc.registration();
  }

  late SmPartnerRegInfo? _givenReg = widget.initialRegistration;

  Future<void> _load() async {
    final gen = ++_loadGen;
    bool current() => mounted && gen == _loadGen;
    setState(() {
      _loading = true;
      _error = null;
      _ordersLoading = true;
    });
    try {
      // ЯГОНА параллел босқич (эга 2026-12-07 «ҳамкор экрани жуда кеч очилади»): аввал ҳолат, КЕЙИН маҳсулотлар+буюртмалар
      // кетма-кет сўраларди — 2 та callable вақти қўшиларди (лог 12-07 16:46: 6.1 с + 7.4 с). Энди ҳаммаси бирданига;
      // таксономия — супермаркет каталоги кешидан (158 KB қайта ўқилмайди).
      final txF = (widget.loadTaxonomy ?? smTaxonomyCachedOrLoad)();
      final regF = _registration();
      // Буюртмалар ҳар икки ҳолатда керак: фаол — «Тайёр» кутаётганлар, фаол эмас — бажарилаётганлари (аудит «тузат»);
      // рўйхатдан ўтмаган — хато → 0 (кабинет ишлайверади). 2-тўлқин (эга 2026-12-15; аудит 12-14: кабинет 6 с бўш
      // спиннер): буюртмалар рўйхатни УШЛАБ ТУРМАЙДИ — келганда фақат карточка янгиланади.
      unawaited(_svc.myOrders().then<({int pending, int total})>((r) => (pending: r.pending, total: r.orders.length),
          onError: (Object e) {
        debugPrint('[SmPartner] orders: $e');
        return (pending: 0, total: 0);
      }).then((o) {
        if (!current()) return;
        setState(() {
          _pendingOrders = o.pending;
          _ordersTotal = o.total;
          _ordersLoading = false;
        });
      }));
      // Маҳсулотлар — ҳолат олдиндан «active» маълум бўлса шу заҳоти (ҳолат жавоби кутилмайди); хато бўлса ва сервер
      // ҳолати ҳам фаол бўлса — пастда хато кўрсатилади. Ҳолат маълум эмас — аввалгидек ҳолатдан кейин.
      // Эга 2026-12-25: қисқа созлаш кутилаётган ҳамкор «active» белгиси бермайди ([SmAccess.partnerHint]).
      final hint = _lastState ?? widget.partnerStateHint ?? SupermarketAccessCache.peekStale()?.partnerHint;
      final Future<({List<SmPartnerOffer>? offers, Object? error})>? earlyOffersF = hint == 'active'
          ? _svc.myOffers().then((o) => (offers: o, error: null), onError: (Object e) => (offers: null, error: e))
          : null;
      if (earlyOffersF != null) {
        // 2-тўлқин: «active» белгиси бор — маҳсулотлар келиши билан рўйхат чизилади, ҳолат жавоби (partnerGetSmRegistration,
        // аудитда 1–10 с) кейин келади. Сервер ҳолати фаол бўлмаса — пастда рўйхатдан ўтиш картаси (аввалгидек).
        regF.ignore();
        final early = await Future.wait<Object?>([txF, earlyOffersF]);
        final r = early[1]! as ({List<SmPartnerOffer>? offers, Object? error});
        final offers = r.offers;
        if (offers != null && current() && (_reg == null || _reg!.isActive)) {
          setState(() {
            _tx = early[0]! as SmTaxonomy;
            _offers = offers;
            _loading = false;
            _regPending = _reg == null;
          });
        }
      }
      // Future.wait — бири хато бўлса ҳам иккинчисининг хатоси «ушланмаган» бўлиб қолмасин (асл хато қайтади).
      final first = await Future.wait<Object>([txF, regF]);
      final tx = first[0] as SmTaxonomy;
      final reg = first[1] as SmPartnerRegInfo;
      if (gen != _loadGen) return;
      _lastState = reg.needsSetup ? kSmPartnerSetupHint : reg.state;
      if (!reg.isActive) {
        if (mounted) {
          setState(() {
            _tx = tx;
            _reg = reg;
            _offers = const [];
          });
        }
        return;
      }
      final List<SmPartnerOffer> offers;
      if (earlyOffersF != null) {
        final r = await earlyOffersF;
        if (r.error != null) throw r.error!;
        offers = r.offers!;
      } else {
        offers = await _svc.myOffers();
      }
      if (!current()) return;
      setState(() {
        _tx = tx;
        _reg = reg;
        _offers = offers;
      });
    } catch (e) {
      if (current()) setState(() => _error = _err(e));
    } finally {
      if (current()) {
        setState(() {
          _loading = false;
          _regPending = false;
        });
      }
    }
  }

  String _err(Object e) => smpErrorText(context, e);

  /// Қисқа созлаш тугади (эга 2026-12-25, «кейин дарҳол маҳсулот қўшади»): кабинет сервердан қайта юкланади ва
  /// ҳамкор фаол бўлса — маҳсулот қўшиш шакли бир марта очилади (кўчириш бўлса — тўлдирилган ҳолда).
  Future<void> _afterGrantSetup() async {
    await _load();
    if (mounted && _reg != null && _reg!.isActive) unawaited(_edit(null, widget.offerPrefill));
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Ҳамкор маълумотини таҳрирлаш (мақом, манзил, йўналишлар) — ўша рўйхатдан ўтиш саҳифаси.
  Future<void> _editProfile() async {
    final reg = _reg;
    final saved = await Navigator.push<bool>(
      context,
      // Кабинет ҳозиргина юклаган ҳолат ва таксономия берилади (эга 2026-12-07 «кеч очилади»): шакл дарҳол очилади.
      // Эга 2026-12-25: админ рухсат берган ҳамкор — қисқа экран (СТИР ва мақом сўралмайди, йўналишлар фақат кўрсатилади).
      MaterialPageRoute(
          builder: (_) => reg != null && reg.isAdminGranted
              ? SmGrantSetupScreen(info: reg, service: _svc, geoRepository: widget.geoRepository, taxonomy: _tx)
              : SmPartnerRegisterScreen(
              service: _svc,
              loadTaxonomy: widget.loadTaxonomy ?? (_tx.departments.isEmpty ? null : () async => _tx),
              initialInfo: _reg,
              openCabinet: false)),
    );
    if (saved == true) await _load();
  }

  /// Бошқа сотувчилар ёзган навлар (эга 2026-12-02) — каталогдан, бир марта; хато бўлса — бўш (форма ишлайверади).
  List<(String, SmVarietyRef)>? _catalogVarieties;

  Future<List<(String, SmVarietyRef)>> _loadCatalogVarieties() async {
    final cached = _catalogVarieties;
    if (cached != null) return cached;
    try {
      // Умумий каталог кеши (эга 2026-12-04 «тезроқ очилсин»): супермаркетда юкланган бўлса — 2000 таклиф қайта ўқилмайди.
      final offers = await (widget.loadCatalog ??
          (SmTaxonomy tx) async => (await SmCatalogCache.get(FirebaseSupermarketApi.shared)).data.offers)(_tx);
      return _catalogVarieties = smUsedVarieties(offers).toList();
    } catch (e) {
      debugPrint('[SmPartner] catalog varieties: $e');
      return const [];
    }
  }

  /// Деҳқон гуруҳлари (сервер `getSupermarketAccess.farmerDirect`, кешдан); хато — бўш (деҳқон майдонлари кўринмайди).
  Future<Set<String>> _loadFarmerGroups() async {
    final hook = widget.loadFarmerGroups;
    if (hook != null) return hook();
    try {
      return (await SupermarketAccessCache.get(FirebaseSupermarketApi())).farmerDirect.groupIds;
    } catch (e) {
      debugPrint('[SmPartner] farmer groups: $e');
      return const {};
    }
  }

  /// Шакл ёпилганда: сақландими. [reload] `false` — навбатли кўчиришда рўйхат охирида бир марта янгиланади.
  /// 2-тўлқин (эга 2026-12-15; аудит 12.2): шакл ДАРҲОЛ очилади — каталог навлари (≤ 2000 таклиф) ва деҳқон гуруҳлари
  /// шакл ичида кейин келади (тез йўлдаги каби); икки марта босилса — битта шакл ([_opening]).
  Future<bool> _edit([SmPartnerOffer? o, SmOfferPrefill? prefill, bool reload = true]) async {
    if (_opening) return false;
    _opening = true;
    try {
      final p = _reg?.partner;
      final dirs = p != null && p['directions'] is List ? [for (final x in p['directions'] as List) '$x'] : null;
      final own = [
        for (final x in _offers)
          if (x.varietyNames.isNotEmpty) (x.groupId, (id: x.varietyId, names: x.varietyNames)),
      ];
      // Навлар аввал юкланган бўлса — аввалгидек дарҳол (каталог навлари олдин, кейин ўзиники).
      final catalog = _catalogVarieties;
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => SmPartnerOfferDialog(
            service: _svc,
            taxonomy: _tx,
            initial: o,
            addPhotos: widget.addPhotos,
            usedVarieties: catalog == null ? own : [...catalog, ...own],
            usedVarietiesLater: catalog == null ? _loadCatalogVarieties() : null,
            directions: dirs,
            farmerGroupIdsLater: _farmerF,
            prefill: prefill),
      );
      if (saved == true && reload) await _load();
      return saved == true;
    } finally {
      _opening = false;
    }
  }

  /// Сотувчининг Бозор (`tv_shop_items`, Супермаркетга мос бозорлар — [kSmPartnerOfferMarkets]) ва Улгуржи (Хитойсиз)
  /// маҳсулотлари; ўчирилган/нофаоллар чиқарилмайди. Мавжуд сўровлар (индекслари бор), фильтр клиентда.
  Future<List<SmMarketPick>> _defaultMarketProducts() async {
    var phone = FirebaseAuth.instance.currentUser?.phoneNumber ?? '';
    if (phone.isEmpty) phone = (await SharedPreferences.getInstance()).getString('user_phone') ?? '';
    if (phoneDigits(phone).length < 9) return const [];
    final shopF = TvShopRepository().fetchByOwner(phone, limit: 200);
    final wsF = WholesaleProductsRepository().watchBySeller(phone).first;
    final shop = await shopF;
    final ws = await wsF;
    return [
      for (final i in shop)
        if (i.status == 'active' && kSmPartnerOfferMarkets.contains(i.market) && i.price > 0)
          SmMarketPick(id: i.id, source: 'market', title: i.title, price: i.price, description: i.description, imageUrls: i.displayPhotos),
      for (final p in ws)
        if (!p.isChina && p.status == WholesaleProduct.statusActive && p.basePrice > 0)
          SmMarketPick(id: p.id, source: 'wholesale', title: p.title, price: p.basePrice, description: p.description, imageUrls: p.imageUrls),
    ];
  }

  /// «Бозордаги маҳсулотларимдан олиш» (эга 2026-12-08): белгиланганлар учун мавжуд кўчириш шакли навбат билан очилади;
  /// шакл бекор қилинса — навбат тўхтайди. Бирданига кўп яратиш — сервер API йўқ (ҳисоботда).
  Future<void> _fromMarket() async {
    final picked = await Navigator.push<List<SmMarketPick>>(
      context,
      MaterialPageRoute(builder: (_) => SmpFromMarketScreen(load: widget.loadMarketProducts ?? _defaultMarketProducts)),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    var savedAny = false;
    for (final p in picked) {
      if (!mounted) return;
      final ok = await _edit(null, p.prefill, false);
      savedAny = savedAny || ok;
      if (!ok) break;
    }
    if (savedAny && mounted) await _load();
  }

  /// «Кўп маҳсулот қўшиш» (эга 2026-12-07): Excel шаблон → файл + текширув → расмлар — алоҳида 3 қадамли экран.
  /// Маҳсулотлар ўзгарса — кабинет рўйхати шу заҳоти янгиланади.
  Future<void> _openImport() => Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => SmPartnerImportScreen(
            service: _svc,
            pickFile: widget.pickFile,
            bulkImagesScreen: widget.bulkImagesScreen,
            onChanged: _load,
          ),
        ),
      );

  Widget _offerMenu(SmPartnerOffer o) => PopupMenuButton<String>(
        key: ValueKey('smp_offer_menu_${o.sku}'),
        enabled: !_busy,
        onSelected: (v) => switch (v) {
          'delete' => _delete(o),
          'hide' => _setHidden(o, true),
          'show' => _setHidden(o, false),
          _ => _edit(o),
        },
        itemBuilder: (ctx) => [
          PopupMenuItem(value: 'edit', child: Text(ctx.tr('smp_edit'))),
          // Эга 2026-12-03: «Ҳолат» майдони ўрнига — яшириш/қайтариш шу менюда.
          PopupMenuItem(
            key: ValueKey('smp_offer_hide_${o.sku}'),
            value: o.partnerStatus == 'hidden' ? 'show' : 'hide',
            child: Text(ctx.tr(o.partnerStatus == 'hidden' ? 'smp_show' : 'smp_hide')),
          ),
          PopupMenuItem(
            key: ValueKey('smp_offer_delete_${o.sku}'),
            value: 'delete',
            child: Text(ctx.tr('smp_delete'), style: TextStyle(color: ctx.ava.danger)),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final active = _reg == null || _reg!.isActive;
    final shown = _filter == null ? _offers : [for (final o in _offers) if (smpSellerState(o) == _filter) o];
    // Шакл ҳамкор йўналишларини билиши керак — ҳолат келгунча «қўшиш»/таҳрир кутади (рўйхат эса аллақачон кўринади).
    final canEdit = !_busy && !_regPending;
    return Scaffold(
      backgroundColor: context.ava.bg,
      appBar: AppBar(title: Text(context.tr((_reg != null && _reg!.isActive) || _regPending ? 'smpr_cabinet' : 'smp_title'))),
      floatingActionButton: !active
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('smp_add'),
              onPressed: !canEdit || _loading ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: Text(context.tr('smp_add'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !active
              // Эга 2026-12-25: админ рухсат берган ҳамкор — рўйхатдан ўтиш картаси ўрнида қисқа созлаш.
              ? _reg!.needsSetup
                  ? ListView(
                      key: const ValueKey('smp_grant_setup'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                      children: [
                        if (_ordersTotal > 0) _ordersRow(context),
                        SmGrantSetupForm(
                          info: _reg!,
                          service: _svc,
                          geoRepository: widget.geoRepository,
                          taxonomy: _tx,
                          onDone: _afterGrantSetup,
                        ),
                      ],
                    )
                  : (_ordersTotal > 0
                  ? ListView(padding: const EdgeInsets.all(12), children: [_ordersRow(context), _JoinCard(info: _reg!, onDone: _load, service: _svc, taxonomy: _tx, geoRepository: widget.geoRepository)])
                  : _JoinCard(info: _reg!, onDone: _load, service: _svc, taxonomy: _tx, geoRepository: widget.geoRepository))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 104),
                    children: [
                      // Эга 2026-12-03: кириш матни олиб ташланди (тўлов «кейинроқ» деган эски ва нотўғри гап эди).
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(_error!, key: const ValueKey('smp_error'), style: TextStyle(color: context.ava.danger)),
                        ),
                      if (_reg != null) _PartnerHeader(info: _reg!, taxonomy: _tx, onEdit: _editProfile),
                      // Эга 2026-12-07 (кабинет дизайни): Сотувда / Текширувда / Тугаган — босилса фильтр.
                      SmpStatsRow(offers: _offers, filter: _filter, onFilter: (f) => setState(() => _filter = f)),
                      // Буюртмалар (эга 2026-12-03, 2-босқич): тайёрлаш ва «Тайёр» — ҳаммаси тайёр бўлса курьерга авто чиқади.
                      if (_reg != null || _regPending) _ordersRow(context),
                      SmpListHeader(total: _offers.length, filter: _filter, onFilter: (f) => setState(() => _filter = f)),
                      if (_offers.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(context.tr('smp_empty'), key: const ValueKey('smp_empty'), textAlign: TextAlign.center),
                        )
                      else if (shown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(context.tr('smp_filter_empty'), key: const ValueKey('smp_filter_empty'), textAlign: TextAlign.center),
                        ),
                      // Эга 2026-12-03 «ўчириш қўш»: таҳрирлаш + ўчириш (менюда).
                      for (final o in shown)
                        SmpOfferTile(offer: o, taxonomy: _tx, menu: _offerMenu(o), onTap: canEdit ? () => _edit(o) : null),
                      const SizedBox(height: 6),
                      // «Кўп маҳсулот (20+)» (эга 2026-12-08): Excel + «Бозордаги маҳсулотларимдан олиш» — рўйхат остида.
                      SmpBulkSection(onExcel: _busy ? null : _openImport, onFromMarket: _busy ? null : _fromMarket),
                      // Ҳамкорликни тугатиш (эга 2026-12-03, оферта 9-банд): бажарилмаган буюртма бўлса — сервер рад этади.
                      if (_reg != null) ...[
                        const SizedBox(height: 24),
                        Center(
                          child: TextButton.icon(
                            key: const ValueKey('smp_leave'),
                            onPressed: _busy ? null : _leave,
                            icon: Icon(Icons.logout, color: context.ava.danger),
                            label: Text(context.tr('smpr_leave'), style: TextStyle(color: context.ava.danger)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
    );
  }

  // Эга 2026-12-03 аудит «тузат»: фаол бўлмаган ҳамкор кабинетида ҳам шу қатор.
  // Эга 2026-12-07 (кабинет дизайни): алоҳида карточка — белги, сарлавҳа, ҳолат, нишон.
  Widget _ordersRow(BuildContext context) {
    final c = context.ava;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      // Босилганда белги кўринсин: рангли қути устида ўз шаффоф Material'и (Flutter: ListTile ink).
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          key: const ValueKey('smp_orders_row'),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          contentPadding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
          leading: Icon(Icons.receipt_long_outlined, color: c.ink2, size: 28),
          title: Text(context.tr('smpo_title'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
          // Буюртмалар ҳали келмаган (2-тўлқин): «буюртма йўқ» деб ёзилмайди — кичик лоадер.
          subtitle: _ordersLoading
              ? null
              : Text(context.tr(_pendingOrders > 0 ? 'smpo_row_pending' : 'smpo_row_none').replaceAll('{n}', '$_pendingOrders'),
                  style: TextStyle(fontSize: 14, color: c.ink2)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_ordersLoading)
              const Padding(
                key: ValueKey('smp_orders_loading'),
                padding: EdgeInsets.only(right: 6),
                child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_pendingOrders > 0)
              Container(
                key: const ValueKey('smp_orders_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: Colors.orange.shade700, borderRadius: BorderRadius.circular(12)),
                child: Text('$_pendingOrders', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
              ),
            Icon(Icons.chevron_right, color: c.ink3),
          ]),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => SmPartnerOrdersScreen(service: _svc)));
            if (mounted) await _load();
          },
        ),
      ),
    );
  }

  Future<bool> _confirm2(String titleKey, String bodyKey, String okKey) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr(titleKey)),
          content: Text(ctx.tr(bodyKey)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
            FilledButton(
              key: const ValueKey('smp_confirm_yes'),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.tr(okKey)),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _delete(SmPartnerOffer o) async {
    if (!await _confirm2('smp_delete_title', 'smp_delete_body', 'smp_delete')) return;
    await _run(() async {
      await _svc.deleteOffer(o.sku);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smp_deleted'))));
      await _load();
    });
  }

  /// Сотувдан яшириш / қайтариш (эга 2026-12-03): таклиф ўзгармайди, фақат ҳолат; қайтарилганда — миқдорга қараб.
  Future<void> _setHidden(SmPartnerOffer o, bool hidden) => _run(() async {
        await _svc.upsert(o.sku, smPartnerOfferWithStatus(o, hidden ? 'hidden' : ((o.stock ?? 0) > 0 ? 'active' : 'out_of_stock')),
            stockSeen: o.stock);
        await _load();
      });

  Future<void> _leave() async {
    if (!await _confirm2('smpr_leave_title', 'smpr_leave_body', 'smpr_leave')) return;
    await _run(() async {
      await _svc.leave();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('smpr_left_done'))));
      await _load();
    });
  }
}

/// Шаклда қўшиладиган расмлар чегараси (сервер `LIMITS.images` = 10 дан кам — шакл ихчам).
const kSmOfferMaxPhotos = 5;

/// Расмларни [concurrency] тадан параллел юклаш (2-тўлқин, эга 2026-12-15; аудит 12.3 «3 тадан параллел»): тартиб
/// сақланади; бири хато бўлса ҳам қолганлари юкланади. → муваффақиятли URL'лар (танланган тартибда) ва хатолар сони.
Future<({List<String> urls, int failed})> smUploadPhotos<T>(List<T> files, Future<String> Function(T file) upload,
    {int concurrency = 3, void Function(int done, int total)? onProgress}) async {
  final out = List<String?>.filled(files.length, null);
  var next = 0;
  var done = 0;
  var failed = 0;
  Future<void> worker() async {
    while (next < files.length) {
      final i = next++;
      try {
        out[i] = await upload(files[i]);
      } catch (e) {
        failed++;
        debugPrint('[SmPartnerOffer] SMP_PHOTO_UPLOAD_FAILED index=$i: $e');
      }
      onProgress?.call(++done, files.length);
    }
  }

  await Future.wait([for (var w = 0; w < concurrency && w < files.length; w++) worker()]);
  return (urls: [for (final u in out) if (u != null && u.isNotEmpty) u], failed: failed);
}

/// Қайта уринилган «янги маҳсулот»га SKU_EXISTS (2-тўлқин, эга 2026-12-15; аудит 12.4 C) — шу шаклнинг ўз аввалги
/// уриниши серверда сақланганми. Шартлар: (1) сервер коди SKU_EXISTS; (2) жавобдаги `productId` шу артикулники
/// (`…_<sku>`; артикулни шакл ўзи яратади — вақт + тасодифий, бошқа жойда йўқ); (3) шу шакл аввал юборган ҲАР бир
/// маълумот ([sentBefore], JSON) ҳозиргиси ([sent]) билан айнан бир хил — сақлангани ҳозиргиси. Шунда — сақланган
/// `productId`; акс ҳолда `null` (аввалгидек хато кўрсатилади).
String? smpSkuExistsRetryProductId(Object error,
    {required String sku, required String sent, required List<String> sentBefore}) {
  if (sku.isEmpty || sentBefore.isEmpty || sentBefore.any((s) => s != sent)) return null;
  if (error is! FirebaseFunctionsException) return null;
  final d = error.details;
  if (d is! Map || d['code'] != 'SKU_EXISTS') return null;
  final pid = d['productId'];
  return pid is String && pid.endsWith('_$sku') ? pid : null;
}

/// Таклиф шакли (яратиш/таҳрирлаш). Эга 2026-12-03 («сотувчини кўп толиқтирма»): категория → гуруҳ → нав → сурат →
/// нарх (1 бирлик / 1 қадоқ) → миқдор → гуруҳ маълумотлари; сифат, тавсиф, деҳқон майдонлари — «Қўшимча (ихтиёрий)».
/// Артикул, бирлик, ҳолат — тизим ўзи (ҳолат: миқдор 0 → «Тугади», яшириш — рўйхат менюсида).
class SmPartnerOfferDialog extends StatefulWidget {
  const SmPartnerOfferDialog(
      {super.key,
      required this.service,
      required this.taxonomy,
      this.initial,
      this.addPhotos,
      this.usedVarieties = const [],
      this.usedVarietiesLater,
      this.directions,
      this.farmerGroupIds = const {},
      this.farmerGroupIdsLater,
      this.prefill,
      this.addVideo,
      this.onMarketForm,
      this.afterSave,
      this.pickPhotos,
      this.uploadPhoto,
      this.deletePhotos});

  /// Тест учун: галерея/камерадан танлаш (сукут — манба ойнаси + ImagePicker, 1600 px, [max] тагача).
  final Future<List<XFile>> Function(int max)? pickPhotos;

  /// Тест учун: битта расмни юклаш → URL (сукут — [WholesaleStorageService], `wholesale_products/{сотувчи}/`).
  final Future<String> Function(XFile file)? uploadPhoto;

  /// Тест учун: шу шаклда юкланиб, сақланмаган расмларни ўчириш (сукут — [WholesaleStorageService.deleteImages]).
  final Future<void> Function(List<String> urls)? deletePhotos;

  /// Деҳқон гуруҳлари шакл очилгандан КЕЙИН (2-тўлқин, эга 2026-12-15): шакл уларни кутмайди; келгач деҳқон майдонлари
  /// кўринади. Хато — эътиборсиз ([farmerGroupIds] билан ишлайверади).
  final Future<Set<String>>? farmerGroupIdsLater;

  /// Янги таклиф сақлангач (видеодан кейин, эга 2026-12-13 2c «Бозорга ҳам эълон бериш»): сақланган маълумот (ном,
  /// нарх ва бирлиги, тавсиф, расмлар). `true` — чақирувчи ўзи бошқа саҳифага ўтди, шакл ёпилмайди; `false` — `true`
  /// билан ёпилади (аввалгидек).
  final Future<bool> Function(BuildContext context, SmOfferPrefill saved)? afterSave;

  /// Бозор «+»идан очилганда (эга 2026-12-13, 2b): «Рўйхатда йўқми? Бозор шаклида қўшиш» — бозорнинг ўз шакли
  /// (аргумент — ёзилган ном). `null` — ҳавола йўқ.
  final void Function(String title)? onMarketForm;

  /// Бозор/Улгуржи маҳсулотидан кўчириш (эга 2026-12-03): ном («Бошқа нав»), расм, нарх, тавсиф тўлдирилади.
  final SmOfferPrefill? prefill;

  /// Сотувчилар аллақачон ёзган навлар (гуруҳ id, нав) — тайёр тугмалар учун ([smVarietySuggestions]).
  final List<(String, SmVarietyRef)> usedVarieties;

  /// Шакл очилгандан КЕЙИН келадиган навлар (каталог; эга 2026-12-13 «узоқ жараён бўлмасин» — шакл каталогни
  /// кутмайди). Хато бўлса — эътиборсиз ([usedVarieties] билан ишлайверади).
  final Future<List<(String, SmVarietyRef)>>? usedVarietiesLater;

  /// Ҳамкор танлаган йўналишлар (эга 2026-12-03): фақат шуларнинг категориялари; `null` — чекланмайди.
  final List<String>? directions;

  /// Деҳқон гуруҳлари (сервер `farmerDirect.groupIds`): ҳосил йили, қадоқлар, энг кам буюртма фақат шуларда.
  final Set<String> farmerGroupIds;

  /// Тест учун (сукут — галерея → Storage).
  final Future<List<String>> Function()? addPhotos;

  /// Тест учун (сукут — видео жойлаш экрани, [TvClipLink.publish]): янги таклиф видео белгиси билан сақлангач.
  final Future<void> Function(BuildContext context, String productId)? addVideo;
  final SmPartnerService service;
  final SmTaxonomy taxonomy;
  final SmPartnerOffer? initial;

  @override
  State<SmPartnerOfferDialog> createState() => _SmPartnerOfferDialogState();
}

class _SmPartnerOfferDialogState extends State<SmPartnerOfferDialog> {
  late final SmPartnerOffer? _o = widget.initial;
  // Эга 2026-12-03 («сотувчи кодни қаердан олади?»): қўлда қўшишда артикулни ТИЗИМ ўзи яратади (майдон кўрсатилмайди);
  // ўз коди фақат Excel импортида (сотувчининг ҳисоб тизими билан мослаштириш). Таҳрирда — мавжуд код.
  late final _sku = TextEditingController(text: _o?.sku ?? smNewPartnerSku());
  late String _group = _o?.groupId ?? '';
  // Эга 2026-12-01: аввал категория, кейин гуруҳ (173 гуруҳни битта рўйхатда эмас). Гуруҳ танланса — категория ўзи.
  late String _cat = widget.taxonomy.group(_group)?.categoryId ?? '';
  // Нав (эга 2026-12-02): битта «Нави» — тайёр нав тугмаси ёки «Бошқа нав» (эркин ном → id, иккинчи ёзув автомат).
  late String _varId = _o?.varietyId ?? '';
  late Map<String, String> _varNames = {...?_o?.varietyNames};
  late final _varOther = TextEditingController(text: widget.prefill?.name ?? '');
  late bool _varOtherMode = (widget.prefill?.name ?? '').trim().isNotEmpty;

  // Сифат — битта майдон (эга 2026-12-03): қолган ёзувларни тизим ўзи ясайди ([smVarietyFromText]).
  final _quality = TextEditingController();
  String _qualityInitial = '';
  bool _didInit = false;

  // «Нарх нимага?» (эга 2026-12-03): 1 бирлик (гуруҳники) ёки 1 қадоқ.
  // Эски «қадоқ» (миқдорсиз) ҳам қадоқ бўлиб қолади — нарх маъноси жимгина «1 кг»га ўзгармасин (миқдорни сўрайди).
  late bool _byPack = _o?.unit == 'pack';
  late String _packKind = _o?.packKind ?? '';
  late final _packQty = TextEditingController(text: _o?.packQty == null ? '' : smFormatNum(_o!.packQty!));
  // Эски шаклда танланган бошқа бирлик (масалан «г») — сақланади (нарх маъноси ўзгармасин).
  late String _legacyUnit = () {
    final u = smKnownUnit(_o?.unit);
    final gu = widget.taxonomy.group(_group)?.unit ?? '';
    return u == gu || (u == 'pack' && kSmPackUnits.contains(gu)) ? '' : u;
  }();
  late final bool _hidden = _o?.partnerStatus == 'hidden';

  late final _price = TextEditingController(
      text: _o != null ? '${_o.price}' : ((widget.prefill?.price ?? 0) > 0 ? '${widget.prefill!.price}' : ''));
  late final _stock = TextEditingController(text: _o?.stock == null ? '' : smFormatNum(_o!.stock!));
  late final _desc = TextEditingController(text: _o?.description ?? widget.prefill?.description ?? '');
  late final _harvest = TextEditingController(text: _o?.harvestYear == null ? '' : '${_o!.harvestYear}');
  late final _packs = TextEditingController(text: (_o?.packs ?? const []).map((v) => smFormatNum(v)).join(', '));
  late final _minQty = TextEditingController(text: _o?.minQty == null ? '' : smFormatNum(_o!.minQty!));
  late final Map<String, String> _attrs = {...?_o?.attrs};
  final Map<String, TextEditingController> _attrCtl = {};
  late final List<String> _images = [...?(_o?.imageUrls ?? widget.prefill?.imageUrls)];
  // Эга 2026-12-13: «Нарх нимага» ва қадоқдаги миқдор 3-қадамда (нарх остида) — «Қўшимча»да эмас.
  late bool _moreOpen = _o != null &&
      (_o.qualityNames.isNotEmpty || _o.description.isNotEmpty || _hasFarmerData || _o.attrs.isNotEmpty);

  // «Бу нима?» (эга 2026-12-08): битта қидирув майдони; танланса — категория+гуруҳ+нав+бирлик ўзи. Бозор маҳсулотидан
  // кўчиришда — маҳсулот номи билан тўлдирилади (тайёр таклифлар кўринади). [_manual] — «Рўйхатдан танлаш / Бошқа нав»:
  // аввалги категория → гуруҳ → нав танлови (эркин ном шу ерда).
  late final _what = TextEditingController(text: widget.prefill?.name ?? '');
  bool _manual = false;
  // Эга 2026-12-13: навсиз таклиф (масалан «Ун · кг») танланса — яшил карточка, нав танлови шу остида (рўйхат режимига
  // ўтмайди). Эски таклифда гуруҳ бор-у нав йўқ бўлса ҳам шундай.
  late bool _needVariety = _o != null && _o.groupId.isNotEmpty && _o.varietyId.isEmpty;
  // Янги таклифга видео (эга 2026-12-13): белгиланса — «Жойлаштириш»дан кейин видео экрани ўзи очилади.
  bool _wantVideo = false;
  bool _uploading = false;
  int _uploadDone = 0;
  int _uploadTotal = 0;

  /// Шу шаклда юкланган расмлар (2-тўлқин): олиб ташланса ёки шакл сақланмай ёпилса — Storage'дан ўчирилади.
  final Set<String> _sessionUploads = {};

  /// Бирор сақлаш уринишида серверга юборилган расмлар — натижа номаълум бўлса ҳам таклифга тегишли бўлиши мумкин,
  /// шунинг учун ҳеч қачон ўчирилмайди.
  final Set<String> _sentUrls = {};

  /// Шу шаклдан юборилган «янги маҳсулот» маълумотлари (JSON): қайта уринишда SKU_EXISTS келса, артикул шу шаклники
  /// ва маълумот айнан бир хил бўлгандагина — «сақланди» ([smpSkuExistsRetryProductId]).
  final List<String> _sentCreates = [];

  String? _error;
  bool _busy = false;

  // Хато майдон ёнида (эга 2026-12-03): майдон → lang калити; биринчисига айлантирилади.
  Map<String, String> _fieldErr = const {};
  final Map<String, GlobalKey> _keys = {};
  GlobalKey _k(String field) => _keys.putIfAbsent(field, GlobalKey.new);
  static const _order = [
    'photos', 'group', 'variety', 'price', 'pack_kind', 'pack_qty', 'stock', 'attrs', 'quality', 'description', 'harvest', 'packs', 'min_qty',
  ];
  static const _moreFields = {'attrs', 'quality', 'description', 'harvest', 'packs', 'min_qty'};
  static const _problemField = {
    'smp_err_group': 'group',
    'smp_err_variety_id': 'variety',
    'smp_err_variety_name': 'variety',
    'smp_err_variety_pick': 'variety',
    'smp_err_variety_pick_type': 'variety',
    'smp_err_photo_required': 'photos',
    'smp_err_pack_qty': 'pack_qty',
    'smp_err_pack_kind': 'pack_kind',
    'smp_err_price': 'price',
    'smp_err_stock': 'stock',
    'smp_err_attr_required': 'attrs',
    'smp_err_quality': 'quality',
    'smp_err_description': 'description',
    'smp_err_harvest_year': 'harvest',
    'smp_err_packs': 'packs',
    'smp_err_min_qty': 'min_qty',
  };

  String? _errText(String field) => _fieldErr[field] == null ? null : context.tr(_fieldErr[field]!);

  void _clearErr(String field) {
    if (_fieldErr.containsKey(field)) setState(() => _fieldErr = {..._fieldErr}..remove(field));
  }

  List<(String, SmVarietyRef)> _lateUsed = const [];
  // Кейин келган (каталог) навлари олдин — кабинетдаги аввалги тартиб «каталог, кейин ўзиники» сақланади.
  List<(String, SmVarietyRef)> get _used => _lateUsed.isEmpty ? widget.usedVarieties : [..._lateUsed, ...widget.usedVarieties];

  late Set<String> _farmerGroups = widget.farmerGroupIds;

  @override
  void initState() {
    super.initState();
    widget.usedVarietiesLater?.then((v) {
      if (mounted && v.isNotEmpty) setState(() => _lateUsed = v);
    }, onError: (Object e) => debugPrint('[SmPartnerOffer] SMP_VARIETIES_LATE_FAILED: $e'));
    widget.farmerGroupIdsLater?.then((g) {
      if (mounted && g.isNotEmpty) setState(() => _farmerGroups = {..._farmerGroups, ...g});
    }, onError: (Object e) => debugPrint('[SmPartnerOffer] SMP_FARMER_GROUPS_LATE_FAILED: $e'));
  }

  bool get _hasFarmerData => _o != null && (_o.harvestYear != null || _o.packs.isNotEmpty || _o.minQty != null);
  bool get _showFarmer => _farmerGroups.contains(_group) || _hasFarmerData;
  String get _groupUnit => widget.taxonomy.group(_group)?.unit ?? '';
  bool get _packAllowed => kSmPackUnits.contains(_groupUnit) && _legacyUnit.isEmpty;
  bool get _packMode => _byPack && _packAllowed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInit) return;
    _didInit = true;
    final q = _o?.qualityNames ?? const <String, String>{};
    _qualityInitial = q[context.contentLang] ?? q['uz_Cyrl'] ?? (q.isEmpty ? '' : q.values.first);
    _quality.text = _qualityInitial;
  }

  @override
  void dispose() {
    // Сақланмай ёпилди (✕, орқага) — шу шаклда юкланиб, серверга юборилмаган расмлар етим бўлиб қолмасин.
    _deleteUnsaved(_sessionUploads);
    for (final c in [_sku, _what, _varOther, _quality, _packQty, _price, _stock, _desc, _harvest, _packs, _minQty, ..._attrCtl.values]) {
      c.dispose();
    }
    super.dispose();
  }

  List<SmVarietyRef> get _varSuggestions {
    final list = smVarietySuggestions(widget.taxonomy.group(_group), _used);
    // Таҳрирланаётган таклифнинг (сақланган) нави рўйхатда бўлмаса ҳам тугма бўлиб турсин. Фақат сақлангани — ҳозир
    // ёзилаётган ном рўйхатга тушмайди (2026-12-13 тузатиш: аввал ўзи билан солиштирилиб, янги номга «мавжуд нав
    // танланади» деб чиқарди, тайёр нави йўқ гуруҳда ёзиш майдони тугмага алмашарди).
    final o = _o;
    if (o != null && o.groupId == _group && o.varietyId.isNotEmpty && o.varietyNames.isNotEmpty &&
        !list.any((v) => v.id == o.varietyId)) {
      return [...list, (id: o.varietyId, names: o.varietyNames)];
    }
    return list;
  }

  void _pickVariety(SmVarietyRef v) => setState(() {
        _varOtherMode = false;
        _varId = v.id;
        _varNames = {...v.names};
        _fieldErr = {..._fieldErr}..remove('variety');
      });

  void _onVarOther(String text) => setState(() {
        final v = smMatchVariety(text, _varSuggestions) ?? smVarietyFromText(text);
        _varId = v?.id ?? '';
        _varNames = v == null ? {} : {...v.names};
        _fieldErr = {..._fieldErr}..remove('variety');
      });

  /// Озиқ-овқатда «нав», бошқа йўналишларда «тур» (эга 2026-12-02): калит охирига `_type`.
  String _vk(String key) => widget.taxonomy.isFoodGroup(_group) ? key : '${key}_type';

  Widget _errLine(String field) {
    final t = _errText(field);
    if (t == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(t, key: ValueKey('smp_err_at_$field'), style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
    );
  }

  Widget _varietyPicker(BuildContext context, String lang) {
    final list = _varSuggestions;
    // Эга 2026-12-13: тайёр нав йўқ — ёзиш майдони дарров (битта «Бошқа нав» тугмасини босдирмасдан).
    final direct = list.isEmpty;
    final typing = _varOtherMode || direct;
    final matched = typing ? smMatchVariety(_varOther.text, list) : null;
    return Padding(
      key: _k('variety'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr(_vk('smp_variety_title')), style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        if (!direct)
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final v in list)
              ChoiceChip(
                key: ValueKey('smp_variety_${v.id}'),
                label: Text(localizedName(v.names, lang, fallback: v.id)),
                selected: !_varOtherMode && v.id == _varId,
                onSelected: (_) => _pickVariety(v),
              ),
            ChoiceChip(
              key: const ValueKey('smp_variety_other'),
              label: Text(context.tr(_vk('smp_variety_other'))),
              selected: _varOtherMode,
              onSelected: (_) => setState(() {
                _varOtherMode = true;
                _varOther.clear();
                _varId = '';
                _varNames = {};
              }),
            ),
          ]),
        if (typing) ...[
          if (!direct) const SizedBox(height: 8),
          TextField(
            key: const ValueKey('smp_f_variety_other'),
            controller: _varOther,
            // Тугма босиб очилганда — клавиатура дарров; ўзи кўрсатилганда экран сакраб кетмасин.
            autofocus: !direct,
            onChanged: _onVarOther,
            // Сарлавҳа («Нави») устида турибди — майдон ичида такрорланмайди (эга 2026-12-13).
            decoration: InputDecoration(
              hintText: context.tr(_vk('smp_variety_other_hint')),
              border: const OutlineInputBorder(),
              isDense: true,
              helperText: matched != null
                  ? context.tr('smp_variety_match').replaceAll('{name}', localizedName(matched.names, lang, fallback: matched.id))
                  : null,
            ),
          ),
        ],
        _errLine('variety'),
      ]),
    );
  }

  TextEditingController _attrController(String key) =>
      _attrCtl.putIfAbsent(key, () => TextEditingController(text: _attrs[key] ?? ''));

  List<Widget> _attrFields(BuildContext context, String lang) {
    final defs = widget.taxonomy.group(_group)?.attrs ?? const <SmGroupAttr>[];
    if (defs.isEmpty) return const [];
    return [
      Padding(
        key: _k('attrs'),
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(context.tr('smp_attrs_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ),
      for (final a in defs)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _attrField(context, a, lang),
        ),
    ];
  }

  Widget _attrField(BuildContext context, SmGroupAttr a, String lang) {
    final label = '${a.name(lang)}${a.unit.isNotEmpty ? ' (${a.unit})' : ''}${a.required ? ' *' : ''}';
    final missing = _fieldErr.containsKey('attrs') && a.required && (_attrs[a.key] ?? '').trim().isEmpty;
    final deco = InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
      errorText: missing ? context.tr('smp_err_attr_required') : null,
    );
    void changed(String v) {
      _attrs[a.key] = v;
      if (missing && v.trim().isNotEmpty) setState(() {});
    }

    switch (a.type) {
      case 'select':
        return DropdownButtonFormField<String>(
          key: ValueKey('smp_attr_${a.key}'),
          initialValue: a.options.any((o) => o.id == _attrs[a.key]) ? _attrs[a.key] : null,
          isExpanded: true,
          decoration: deco,
          items: [for (final o in a.options) DropdownMenuItem(value: o.id, child: Text(localizedName(o.names, lang, fallback: o.id)))],
          onChanged: (v) => setState(() => _attrs[a.key] = v ?? ''),
        );
      case 'date':
        return TextField(
          key: ValueKey('smp_attr_${a.key}'),
          controller: _attrController(a.key),
          readOnly: true,
          decoration: deco.copyWith(hintText: context.tr('smp_date_pick'), suffixIcon: const Icon(Icons.event_outlined)),
          onTap: () async {
            final now = DateTime.now();
            final cur = DateTime.tryParse(_attrs[a.key] ?? '');
            final d = await showDatePicker(
                context: context, initialDate: cur ?? now, firstDate: DateTime(now.year - 3), lastDate: DateTime(now.year + 5));
            if (d == null || !mounted) return;
            final iso = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
            setState(() {
              _attrs[a.key] = iso;
              _attrController(a.key).text = iso;
            });
          },
        );
      default:
        return TextField(
          key: ValueKey('smp_attr_${a.key}'),
          controller: _attrController(a.key),
          keyboardType: a.type == 'number' ? const TextInputType.numberWithOptions(decimal: true) : null,
          decoration: deco,
          onChanged: changed,
        );
    }
  }

  /// Сифат 3 ёзувда: ўзгармаган — аввалгиси (рус таржимаси бўлса сақланади); янги — кирилл/лотин автомат, рус = кирилл.
  Map<String, String> _qualityNames() {
    final t = _quality.text.trim();
    if (t.isEmpty) return const {};
    final initial = _o?.qualityNames ?? const <String, String>{};
    if (t == _qualityInitial && initial.length == 3) return initial;
    return smVarietyFromText(t)?.names ?? {for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) l: t};
  }

  String _unitLabel(String u) => u.isEmpty ? '' : context.tr('sm_unit_$u');

  /// Қадоқ ёзуви (харидорга «5 кг»): ўзгармаган қадоқда — аввалгиси; бирлик нархида — эски ёзув (агар қадоқ бўлмаган бўлса).
  String _packLabel() {
    final o = _o;
    if (!_packMode) return o == null || o.unit == 'pack' ? '' : o.packLabel;
    final q = num.tryParse(_packQty.text.trim().replaceAll(',', '.'));
    if (q == null) return '';
    if (o != null && o.unit == 'pack' && o.packQty == q && o.packLabel.isNotEmpty) return o.packLabel;
    return '${smFormatNum(q)} ${_unitLabel(_groupUnit)}';
  }

  String _status() {
    if (_hidden) return 'hidden';
    final st = num.tryParse(_stock.text.trim().replaceAll(',', '.'));
    return st != null && st > 0 ? 'active' : 'out_of_stock';
  }

  ({Map<String, dynamic> offer, List<String> problems}) _form() => smPartnerOfferFromForm(
        sku: _sku.text,
        groupId: _group,
        varietyId: _varId,
        varietyNames: _varNames,
        qualityNames: _qualityNames(),
        packLabel: _packLabel(),
        price: _price.text,
        stock: _stock.text,
        status: _status(),
        unit: _packMode ? '' : _legacyUnit,
        description: _desc.text,
        imageUrls: _images,
        harvestYear: _showFarmer ? _harvest.text : '',
        packs: _showFarmer ? _packs.text : '',
        minQty: _minQty.text,
        attrs: _attrs,
        groupAttrs: widget.taxonomy.group(_group)?.attrs ?? const [],
        packQty: _packMode ? _packQty.text : '',
        packUnit: _packMode ? _groupUnit : '',
        packKind: _packMode ? _packKind : '',
      );

  void _showProblems(List<String> problems) {
    final errs = <String, String>{};
    final general = <String>[];
    for (final p in problems) {
      final f = _problemField[p];
      if (f == null) {
        general.add(context.tr(p));
      } else {
        errs.putIfAbsent(f, () => p);
      }
    }
    setState(() {
      _fieldErr = errs;
      _error = general.isEmpty ? null : general.join('\n');
      if (errs.keys.any(_moreFields.contains)) _moreOpen = true;
    });
    final first = _order.firstWhere(errs.containsKey, orElse: () => '');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[first]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), alignment: 0.1);
      }
    });
  }

  Future<void> _save() async {
    // Бир кадрда икки марта босилса — битта сақлаш (2-тўлқин, аудит 12.4 C).
    if (_busy || _uploading) return;
    final r = _form();
    final problems = [
      if (_group.isNotEmpty && _varId.isEmpty) _vk('smp_err_variety_pick'),
      ...r.problems.where((p) => !(_group.isNotEmpty && _varId.isEmpty && p.startsWith('smp_err_variety'))),
    ];
    if (problems.isNotEmpty) return _showProblems(problems);
    setState(() {
      _busy = true;
      _fieldErr = const {};
      _error = null;
    });
    try {
      // Эга 2026-12-03 аудит: янги маҳсулот мавжуд артикулни устидан ёзмайди; таҳрирда кўрилган миқдор (ўзгармаса —
      // орада сотилгани сақланади).
      final sku = _sku.text.trim();
      final createOnly = widget.initial == null;
      final sent = jsonEncode(r.offer);
      final sentBefore = List<String>.of(_sentCreates);
      if (createOnly) _sentCreates.add(sent);
      _sentUrls.addAll(_images);
      String productId;
      try {
        productId = await widget.service.upsert(sku, r.offer, createOnly: createOnly, stockSeen: widget.initial?.stock);
      } catch (e) {
        // Тармоқ узилиб қайта уринилди: аввалги уриниш серверда сақланган бўлса — SKU_EXISTS. Артикул шу шаклда
        // яратилган ва юборилган маълумот айнан бир хил бўлсагина «сақланди» (бошқа ҳолат — аввалгидек хато).
        final existing = createOnly ? smpSkuExistsRetryProductId(e, sku: sku, sent: sent, sentBefore: sentBefore) : null;
        if (existing == null) rethrow;
        debugPrint('[SmPartnerOffer] SMP_CREATE_RETRY_ALREADY_SAVED productId=$existing');
        productId = existing;
      }
      if (!mounted) return;
      if (widget.initial == null && _wantVideo) await _openVideo(productId);
      if (!mounted) return;
      final after = widget.afterSave;
      if (widget.initial == null && after != null && await after(context, _savedCopy(r.offer))) return;
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final lang = context.contentLang;
      var msg = context.tr('smp_err_generic');
      if (e is FirebaseFunctionsException && e.details is Map && (e.details as Map)['messages'] is Map) {
        msg = '${((e.details as Map)['messages'] as Map)[lang] ?? msg}';
      }
      if (mounted) setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Сақланган таклиф → бозор шакли учун (2c): ном — гуруҳ ва нав жорий тилда («Картошка Санте»); бирлик — таклифники
  /// (қадоқ — `pack`) ёки гуруҳники.
  SmOfferPrefill _savedCopy(Map<String, dynamic> offer) {
    final lang = context.contentLang;
    final group = widget.taxonomy.group(_group)?.name(lang) ?? '';
    final variety = localizedName(_varNames, lang, fallback: '').trim();
    final unit = '${offer['unit'] ?? ''}'.trim();
    return SmOfferPrefill(
      name: [group, if (variety.isNotEmpty && variety != group) variety].join(' ').trim(),
      description: '${offer['description'] ?? ''}',
      price: offer['price'] is int ? offer['price'] as int : 0,
      imageUrls: [for (final u in (offer['imageUrls'] as List? ?? const [])) '$u'],
      unit: unit.isNotEmpty ? unit : _groupUnit,
    );
  }

  /// Таклиф сақлангач видео жойлаш экрани (тармоқлар, «Рухсат бераман» — ўша ерда). Таклиф аллақачон сақланган:
  /// экран очилмаса ҳам шакл «сақланди» бўлиб ёпилади (видеони кейин карточкадаги катакдан қўшиш мумкин).
  Future<void> _openVideo(String productId) async {
    if (productId.isEmpty) {
      debugPrint('[SmPartnerOffer] SMP_VIDEO_NO_PRODUCT_ID');
      return;
    }
    try {
      final hook = widget.addVideo;
      if (hook != null) {
        await hook(context, productId);
      } else {
        await TvClipLink.publish(Navigator.of(context), kind: TvClipLink.kindSmOffer, linkId: productId, productVideo: true);
      }
    } catch (e) {
      debugPrint('[SmPartnerOffer] SMP_VIDEO_OPEN_FAILED productId=$productId: $e');
    }
  }

  /// «Харидорга қандай кўринади» (эга 2026-12-03 «майли кўрсин»): каталогдаги карточканинг ўзи.
  Future<void> _preview() async {
    final group = widget.taxonomy.group(_group);
    final lang = context.contentLang;
    final offer = SmOffer.fromMap('preview', {..._form().offer, 'smStatus': 'active'}, group: group);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('smp_preview_dialog'),
        contentPadding: const EdgeInsets.all(16),
        content: SizedBox(
          // Каталог тўрининг битта катаги ўлчамида.
          width: 190,
          height: 380,
          child: SmShowcaseOfferCard(
            offer: offer,
            groupName: group?.name(lang) ?? '',
            lang: lang,
            now: DateTime.now(),
            onOpen: () {},
            onQuickAdd: (_) {},
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('ok')))],
      ),
    );
  }

  Widget _tf(String field, String label, TextEditingController c,
          {TextInputType? kb, int maxLines = 1, String? hint, int? maxLength, ValueChanged<String>? onChanged}) =>
      Padding(
        key: _k(field),
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: ValueKey('smp_f_$field'),
          controller: c,
          keyboardType: kb,
          maxLines: maxLines,
          maxLength: maxLength,
          onChanged: (v) {
            _clearErr(field);
            onChanged?.call(v);
          },
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
            isDense: true,
            counterText: '',
            errorText: _errText(field),
          ),
        ),
      );

  /// Ҳақиқий суратлар (≤5) — мавжуд `wholesale_products/{sellerId}/` Storage йўли (ҳамкор = Улгуржи сотувчиси).
  /// 2-тўлқин (эга 2026-12-15; аудит 12.3): танлашда 1600 px ва бўш жой сони чеклови, 3 тадан параллел юклаш
  /// («2/5» белгиси), бири хато бўлса ҳам қолганлари қолади.
  Future<void> _addPhotos() async {
    if (_uploading) return;
    _clearErr('photos');
    final hook = widget.addPhotos;
    if (hook != null) {
      final urls = await hook();
      if (mounted) setState(() => _images.addAll(urls.take(kSmOfferMaxPhotos - _images.length)));
      return;
    }
    final room = kSmOfferMaxPhotos - _images.length;
    if (room <= 0) return;
    final upload = widget.uploadPhoto ?? _defaultUploader();
    if (upload == null) return;
    final picked = await (widget.pickPhotos ?? _pickDefault)(room);
    if (picked.isEmpty || !mounted) return;
    final files = picked.take(room).toList();
    setState(() {
      _uploading = true;
      _uploadDone = 0;
      _uploadTotal = files.length;
    });
    final r = await smUploadPhotos(files, upload, onProgress: (done, _) {
      if (mounted) setState(() => _uploadDone = done);
    });
    if (!mounted) {
      // Шакл юклаш пайтида ёпилди — бу расмлар ҳеч қаерга юборилмаган (етим бўлмасин).
      _deleteUnsaved(r.urls);
      return;
    }
    setState(() {
      _sessionUploads.addAll(r.urls);
      _images.addAll(r.urls);
      _uploading = false;
      if (r.failed > 0) _error = context.tr('smp_err_photo');
    });
  }

  /// Сукут юкловчи: битта расм → URL (мавжуд [WholesaleStorageService]: сиқиш + Storage). Телефонсиз — `null`.
  Future<String> Function(XFile)? _defaultUploader() {
    final phone = (FirebaseAuth.instance.currentUser?.phoneNumber ?? '').replaceAll('+', '');
    if (phone.isEmpty) return null;
    final storage = WholesaleStorageService();
    return (f) async => (await storage.uploadImages(sellerId: phone, images: [f])).first;
  }

  /// Шу шаклда юкланган, лекин ҳеч бир сақлашда серверга юборилмаган расмлар — Storage'дан ўчирилади (кутилмайди).
  /// Сақланган таклиф, бозор маҳсулоти ёки аввалги таклиф расмлари бу рўйхатга ҳеч қачон тушмайди.
  void _deleteUnsaved(Iterable<String> urls) {
    final list = [for (final u in urls) if (!_sentUrls.contains(u)) u];
    if (list.isEmpty) return;
    try {
      unawaited((widget.deletePhotos ?? WholesaleStorageService().deleteImages)(list).catchError(
          (Object e) => debugPrint('[SmPartnerOffer] SMP_PHOTO_CLEANUP_FAILED n=${list.length}: $e')));
    } catch (e) {
      debugPrint('[SmPartnerOffer] SMP_PHOTO_CLEANUP_FAILED n=${list.length}: $e');
    }
  }

  void _removePhoto(int i) {
    if (_busy || _uploading) return;
    final url = _images[i];
    setState(() => _images.removeAt(i));
    if (_sessionUploads.remove(url)) _deleteUnsaved([url]);
  }

  /// Камера ёки галерея (эга 2026-12-08); [max] — шаклда қолган жой.
  Future<List<XFile>> _pickDefault(int max) async {
    // Эга 2026-12-08: камера ёки галерея.
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const ValueKey('smp_photo_camera'),
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(ctx.tr('tv_publish_camera')),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            key: const ValueKey('smp_photo_gallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(ctx.tr('tv_publish_gallery')),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null || !mounted) return const [];
    final picker = ImagePicker();
    // 12–50 МП расм тўлиқ хотирага ўқилмасин (аудит 12.3): танлашда 1600 px гача; галереяда — бўш жойча.
    if (source == ImageSource.camera || max < 2) {
      final one = await picker.pickImage(source: source, imageQuality: 85, maxWidth: 1600, maxHeight: 1600);
      return one == null ? const [] : [one];
    }
    return picker.pickMultiImage(imageQuality: 85, maxWidth: 1600, maxHeight: 1600, limit: max);
  }

  Widget _photos(BuildContext context) => Padding(
        key: _k('photos'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < _images.length; i++)
                Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    // Превью катак ўлчамида декод (аудит 12.3: тўлиқ ўлчамда декод — хотира ва қотиш).
                    child: Image.network(_images[i], width: 72, height: 72, fit: BoxFit.cover,
                        cacheWidth: (72 * MediaQuery.devicePixelRatioOf(context)).round(),
                        errorBuilder: (_, __, ___) => const SizedBox(width: 72, height: 72)),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: InkWell(
                      key: ValueKey('smp_photo_remove_$i'),
                      onTap: () => _removePhoto(i),
                      child: const CircleAvatar(radius: 11, child: Icon(Icons.close, size: 14)),
                    ),
                  ),
                ]),
              if (_images.length < kSmOfferMaxPhotos) _addPhotoTile(context),
              // Видео ≤10 с — расмлар билан бир қаторда (эга 2026-12-13); байроқ ўчиқ бўлса кўринмайди.
              SmPartnerOfferVideoTile(
                productId: _o?.productId ?? '',
                wantVideo: _wantVideo,
                onWantVideo: () {
                  if (!_busy) setState(() => _wantVideo = !_wantVideo);
                },
              ),
            ],
          ),
          if (_o == null && _wantVideo)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.tr('bizprod_video_after_save'),
                key: const ValueKey('smp_video_after_save'),
                style: TextStyle(fontSize: 12, color: context.ava.ink2),
              ),
            ),
          _errLine('photos'),
        ]),
      );

  /// «＋ Расм» — 72 px катак (бозор шаклидагидек; эга 2026-12-13).
  Widget _addPhotoTile(BuildContext context) {
    final c = context.ava;
    return Semantics(
      button: true,
      label: context.tr('smp_f_photos'),
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: c.line)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('smp_f_photos'),
            onTap: _uploading ? null : _addPhotos,
            child: SizedBox(
              width: SmPartnerOfferVideoTile.tileSize,
              height: SmPartnerOfferVideoTile.tileSize,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (_uploading)
                    const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    Icon(Icons.add_a_photo_outlined, size: 22, color: c.ink2),
                  const SizedBox(height: 2),
                  // Юклаш пайтида — «2/5» (фақат рақамлар).
                  Text(_uploading && _uploadTotal > 0 ? '$_uploadDone/$_uploadTotal' : context.tr('bizprod_add_photos'),
                      key: const ValueKey('smp_photos_label'),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.ink)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Эга 2026-12-03 («қадоқни ҳаммаям тушунмайди»): битта қатор — 1 кг · 1 қоп · 1 пачка · 1 шиша · 1 қути · 1 банка.
  Widget _priceFor(BuildContext context) => Padding(
        key: _k('pack_kind'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('smp_price_for'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ChoiceChip(
              key: const ValueKey('smp_price_unit'),
              label: Text('1 ${_unitLabel(_groupUnit)}'),
              selected: !_byPack,
              onSelected: (_) => setState(() {
                _byPack = false;
                _fieldErr = {..._fieldErr}
                  ..remove('pack_qty')
                  ..remove('pack_kind');
              }),
            ),
            for (final k in kSmPackKinds)
              ChoiceChip(
                key: ValueKey('smp_price_$k'),
                label: Text('1 ${context.tr('sm_pack_kind_$k')}'),
                selected: _byPack && _packKind == k,
                onSelected: (_) => setState(() {
                  _byPack = true;
                  _packKind = k;
                  _fieldErr = {..._fieldErr}..remove('pack_kind');
                }),
              ),
          ]),
          _errLine('pack_kind'),
        ]),
      );

  String get _kindLabel => _packKind.isEmpty ? _unitLabel('pack') : context.tr('sm_pack_kind_$_packKind');

  /// Нарх остида харидор кўрадигани: «50 000 сўм — 1 кг учун» (эга 2026-12-13). Нарх ўқилмаса — ҳеч нарса.
  /// Нарх ўша [smPartnerOfferFromForm] билан ўқилади (сақланадиган қиймат билан бир хил).
  Widget _pricePreview(BuildContext context, String unit) {
    final p = _form().offer['price'];
    if (p is! int || p <= 0) return const SizedBox.shrink();
    final money = formatMoney(p);
    final text = unit.isEmpty ? money : context.tr('smp_price_preview').replaceAll('{price}', money).replaceAll('{unit}', unit);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(text,
          key: const ValueKey('smp_price_preview'),
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: context.ava.ok)),
    );
  }

  /// Қадам сарлавҳаси: рақамли доира + ном (эга 2026-12-08: 3 қадам).
  Widget _stepTitle(BuildContext context, int n, String key) {
    final c = context.ava;
    return Padding(
      padding: EdgeInsets.only(top: n == 1 ? 0 : 12, bottom: 8),
      child: Row(children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: c.brandSoft,
          child: Text('$n', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: c.brandText)),
        ),
        const SizedBox(width: 8),
        Text(context.tr(key), key: ValueKey('smp_step_$n'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: c.ink)),
      ]),
    );
  }

  /// «Гуруч › Лазер · кг» (нав йўқ — «Гуруч · кг»).
  String _hitLabel(SmGroup g, SmVarietyRef? v, String lang) {
    final unit = _unitLabel(g.unit);
    final name = v == null ? g.name(lang) : '${g.name(lang)} › ${localizedName(v.names, lang, fallback: v.id)}';
    return unit.isEmpty ? name : '$name · $unit';
  }

  /// Таклиф танланди: гуруҳ (→ категория, бирлик) ва нав ўзи; навсиз гуруҳ — яшил карточка, нав танлови остида
  /// (эга 2026-12-13; аввал рўйхат режимига ўтарди).
  void _pickHit(SmWhatHit h) => setState(() {
        final changed = h.group.id != _group;
        _group = h.group.id;
        _cat = h.group.categoryId;
        if (changed) _legacyUnit = '';
        final v = h.variety;
        _varOtherMode = false;
        _varId = v?.id ?? '';
        _varNames = v == null ? {} : {...v.names};
        _needVariety = v == null;
        // Нав майдонида эски ёзув қолмасин (майдон бўш — нав ҳам бўш).
        if (v == null) _varOther.clear();
        _manual = false;
        _fieldErr = {..._fieldErr}
          ..remove('group')
          ..remove('variety');
        FocusManager.instance.primaryFocus?.unfocus();
      });

  /// Танловни бекор қилиш — қайта қидириш.
  void _clearPick() => setState(() {
        _group = '';
        _cat = '';
        _varId = '';
        _varNames = {};
        _varOtherMode = false;
        _needVariety = false;
        _what.clear();
      });

  Widget _whatSection(BuildContext context, List<SmGroup> groups, String lang) {
    final c = context.ava;
    final err = _errText('group') ?? _errText('variety');
    if (_group.isNotEmpty && (_varId.isNotEmpty || _needVariety)) {
      final g = widget.taxonomy.group(_group);
      // Навсиз танловда карточкада фақат гуруҳ; нав — остидаги танловда.
      final label = g == null ? _group : _hitLabel(g, _needVariety ? null : (id: _varId, names: _varNames), lang);
      final card = Container(
        key: _k('group'),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(color: c.okSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.ok)),
        child: Row(children: [
          Icon(Icons.check_circle_rounded, color: c.ok, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label, key: const ValueKey('smp_what_picked'), style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: c.ink)),
          ),
          TextButton(key: const ValueKey('smp_what_change'), onPressed: _clearPick, child: Text(context.tr('smp_what_change'))),
        ]),
      );
      if (!_needVariety) return card;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [card, _varietyPicker(context, lang)]);
    }
    final q = _what.text.trim();
    final hits = q.isEmpty ? const <SmWhatHit>[] : smWhatSuggestions(q, groups, _used);
    // Бошқа маҳсулотдан кўчиришда (эга 2026-12-13): номдан топилган биринчи мос таклиф ажратиб кўрсатилади — битта босиш.
    final best = hits.isNotEmpty && q == (widget.prefill?.name ?? '').trim();
    return Column(key: _k('group'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const ValueKey('smp_f_what'),
        controller: _what,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: context.tr('smp_what_hint'),
          prefixIcon: const Icon(Icons.search),
          border: const OutlineInputBorder(),
          isDense: true,
          errorText: err,
        ),
      ),
      if (hits.isNotEmpty)
        Container(
          key: const ValueKey('smp_what_hits'),
          margin: const EdgeInsets.only(top: 6),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.line)),
          // Босилганда белги кўринсин: рангли қути устида ўз шаффоф Material'и (Flutter: ListTile ink).
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (var i = 0; i < hits.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.line),
                ListTile(
                  key: ValueKey('smp_what_hit_${hits[i].group.id}_${hits[i].variety?.id ?? ''}'),
                  dense: true,
                  selected: best && i == 0,
                  selectedTileColor: c.okSoft,
                  selectedColor: c.ink,
                  leading: best && i == 0
                      ? Icon(Icons.check_circle_outline_rounded, size: 20, color: c.ok)
                      : Icon(Icons.north_west_rounded, size: 18, color: c.ink3),
                  title: Text(_hitLabel(hits[i].group, hits[i].variety, lang), style: TextStyle(fontSize: 15, color: c.ink)),
                  onTap: () => _pickHit(hits[i]),
                ),
              ],
            ]),
          ),
        )
      else if (q.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(context.tr('smp_what_none'), key: const ValueKey('smp_what_none'), style: TextStyle(fontSize: 13.5, color: c.ink2)),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('smp_what_manual'),
          onPressed: () => setState(() {
            _manual = true;
            // Топилмади — ёзилган ном «Бошқа нав»га ўтади (гуруҳни рўйхатдан танлайди).
            if (q.isNotEmpty && hits.isEmpty) {
              final v = smVarietyFromText(q);
              _varOtherMode = true;
              _varOther.text = q;
              _varId = v?.id ?? '';
              _varNames = v == null ? {} : {...v.names};
            }
          }),
          icon: const Icon(Icons.list_alt_rounded, size: 18),
          label: Text(context.tr('smp_what_manual')),
        ),
      ),
      if (widget.onMarketForm != null && _o == null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('smp_market_form'),
            onPressed: _busy ? null : () => widget.onMarketForm!(_what.text),
            icon: const Icon(Icons.storefront_outlined, size: 18),
            label: Text(context.tr('smp_market_form')),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.contentLang;
    final tx = widget.taxonomy;
    // Эга 2026-12-03: фақат ҳамкор танлаган йўналишлар категориялари (сервер ҳам DIRECTION_NOT_SELECTED билан рад этади).
    final cats = [
      for (final c in tx.categories)
        if (c.groups.isNotEmpty && (c.id == _cat || tx.partnerCategoryAllowed(c.id, widget.directions))) c,
    ];
    if (_cat.isEmpty && cats.length == 1) _cat = cats.first.id;
    final groups = [for (final c in cats) if (_cat.isEmpty || c.id == _cat) ...c.groups];
    final pack = _packMode;
    final qtyUnit = pack ? _kindLabel :_unitLabel(_legacyUnit.isNotEmpty ? _legacyUnit : _groupUnit);
    // Эга 2026-12-08: асосий экранда фақат 3 қадам; гуруҳ хусусиятлари, сифат, тавсиф, деҳқон майдонлари —
    // «Қўшимча (ихтиёрий)» ичида (хато бўлса ўзи очилади). «Нарх нимага» — 3-қадамда (эга 2026-12-13).
    final more = [
      ..._attrFields(context, lang),
      _tf('quality', context.tr('smp_f_quality_one'), _quality, maxLength: 30),
      _tf('description', context.tr('smp_f_description'), _desc, maxLines: 3, hint: context.tr('smp_f_description_hint')),
      // Энг кам буюртма — барча ҳамкорларга (эга 2026-12-03 «тузат»: заводлар учун ҳам); ҳосил йили, қадоқлар — деҳқонга.
      _tf('min_qty', context.tr('smp_f_min_qty'), _minQty, kb: const TextInputType.numberWithOptions(decimal: true)),
      if (_showFarmer) ...[
        _tf('harvest', context.tr('smp_f_harvest'), _harvest, kb: TextInputType.number),
        _tf('packs', context.tr('smp_f_packs'), _packs, hint: '1, 2, 3, 5, 10'),
      ],
    ];
    // Эга 2026-12-04: шакл телефонда бутун экранни эгаллайди (кичик ойна эмас); кенг экранда — 600 px устун.
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const ValueKey('smp_f_close'),
            icon: const Icon(Icons.close),
            tooltip: context.tr('smp_cancel'),
            onPressed: () => Navigator.of(context).pop(false),
          ),
          title: Text(context.tr(_o == null ? 'smp_add' : 'smp_edit')),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, key: const ValueKey('smp_f_error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            // 1) Расм (камера/галерея) + ихтиёрий видео ≤10 с (эга 2026-12-08: тепада).
            _stepTitle(context, 1, 'smp_step_photos'),
            _photos(context),
            // 2) «Бу нима?» — битта қидирув (эга 2026-12-08).
            _stepTitle(context, 2, 'smp_what_title'),
            if (!_manual) _whatSection(context, [for (final c in cats) ...c.groups], lang),
            if (_manual) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('smp_f_category'),
                initialValue: cats.any((x) => x.id == _cat) ? _cat : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('smp_f_category'), border: const OutlineInputBorder(), isDense: true),
                items: [for (final x in cats) DropdownMenuItem(value: x.id, child: Text(x.name(lang)))],
                onChanged: (v) => setState(() {
                  _cat = v ?? '';
                  if (tx.group(_group)?.categoryId != _cat) _group = '';
                }),
              ),
            ),
            Padding(
              key: _k('group'),
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                // Категория ўзгарса — рўйхат янгидан қурилади (initialValue фақат биринчи марта ўқилади).
                key: ValueKey(_cat.isEmpty ? 'smp_f_group' : 'smp_f_group_$_cat'),
                initialValue: groups.any((g) => g.id == _group) ? _group : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.tr('smp_f_group'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: _errText('group'),
                ),
                // Эга 2026-12-07: категория танланмаган текис рўйхатда «Категория → Гуруҳ» (ҳар категорияда «Бошқалар» бор).
                items: [
                  for (final c in cats)
                    if (_cat.isEmpty || c.id == _cat)
                      for (final g in c.groups)
                        DropdownMenuItem(
                          value: g.id,
                          child: Text(_cat.isEmpty ? '${c.name(lang)} → ${g.name(lang)}' : g.name(lang),
                              overflow: TextOverflow.ellipsis),
                        ),
                ],
                onChanged: (v) => setState(() {
                  _group = v ?? '';
                  _cat = tx.group(_group)?.categoryId ?? _cat;
                  _legacyUnit = '';
                  _fieldErr = {..._fieldErr}..remove('group');
                  // Бошқа гуруҳнинг нави қолиб кетмасин (эркин ёзилгани сақланади).
                  if (!_varOtherMode) {
                    _varId = '';
                    _varNames = {};
                  }
                }),
              ),
            ),
            if (_group.isNotEmpty) _varietyPicker(context, lang),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('smp_what_back'),
                onPressed: () => setState(() => _manual = false),
                icon: const Icon(Icons.search, size: 18),
                label: Text(context.tr('smp_what_back')),
              ),
            ),
            ],
            // 3) Нарх + миқдор (бирлик — гуруҳдан).
            _stepTitle(context, 3, 'smp_step_price'),
            _tf(
                'price',
                qtyUnit.isEmpty ? context.tr('smp_f_price') : context.tr('smp_f_price_per').replaceAll('{unit}', qtyUnit),
                _price,
                kb: TextInputType.number,
                onChanged: (_) => setState(() {})),
            _pricePreview(context, qtyUnit),
            // «Нарх нимага:» 1 кг · 1 қоп … — нарх остида (эга 2026-12-13; аввал «Қўшимча»да эди).
            if (_group.isNotEmpty && _packAllowed) _priceFor(context),
            if (pack)
              _tf('pack_qty', context.tr('smp_pack_qty').replaceAll('{kind}', _kindLabel).replaceAll('{unit}', _unitLabel(_groupUnit)),
                  _packQty,
                  kb: const TextInputType.numberWithOptions(decimal: true)),
            // Эга 2026-12-03: миқдор 0 — «Тугади»; ҳар буюртмада тизим ўзи камайтиради.
            _tf('stock', qtyUnit.isEmpty ? context.tr('smp_f_stock') : context.tr('smp_f_stock_in').replaceAll('{unit}', qtyUnit),
                _stock,
                kb: const TextInputType.numberWithOptions(decimal: true), hint: context.tr('smp_f_stock_hint')),
            if (_group.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('smp_preview_btn'),
                  onPressed: _preview,
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(context.tr('smp_preview')),
                ),
              ),
            const Divider(height: 16),
            InkWell(
              key: const ValueKey('smp_more'),
              onTap: () => setState(() => _moreOpen = !_moreOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Expanded(child: Text(context.tr('smp_more_optional'), style: const TextStyle(fontWeight: FontWeight.w600))),
                  Icon(_moreOpen ? Icons.expand_less : Icons.expand_more),
                ]),
              ),
            ),
            if (_moreOpen) ...more,
              ]),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            // Эга 2026-12-08: битта тугма «Жойлаштириш» (бекор — тепадаги ✕).
            child: FilledButton(
              key: const ValueKey('smp_f_save'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _busy ? null : _save,
              child: Text(context.tr(_o == null ? 'smp_publish' : 'smp_save'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
  }
}

/// «Супермаркетга ҳам қўшиш» — тез йўл (эга 2026-12-13: «маҳсулот қўшиш мураккаб ва узоқ жараён бўлмасин»): бозор,
/// Улгуржи ёки завод маҳсулотидан фаол ҳамкор босганда кабинет (маҳсулотлар рўйхати, буюртмалар) ЮКЛАНМАЙДИ — фақат
/// ҳамкор ҳолати (сервердан, кешдан эмас), категориялар ва деҳқон гуруҳлари, параллел; кейин шакл шу саҳифанинг ўзида.
/// Каталог навлари шакл очилгандан КЕЙИН келади ([SmPartnerOfferDialog.usedVarietiesLater]). Сервер ҳолати фаол
/// бўлмаса (тўхтатилган, янги оферта) — кабинет (сабабни ўша ерда кўради). Сақланса — `true` билан ёпилади.
///
/// Бозор «+»и (эга 2026-12-13, 2b): [market] ва [marketForm] берилса — ҳамкор шу бозорда Супермаркет шаклини олмаса
/// ([SmPartnerRegInfo.usesSmFormFor]: фаол эмас, йўналиш танланмаган, тумани ёпиқ) кабинет эмас, бозорнинг ўз шакли
/// очилади; Супермаркет шаклида ҳам «Бозор шаклида қўшиш» йўли бор (катта техника Супермаркетда йўқ).
///
/// Stale-while-revalidate (эга 2026-12-22, «маҳсулот қўшиш секин очилади»): дискдаги охирги ҳолат ([SmPartnerRegDisk])
/// «фаол» ва шу бозорда Супермаркет шакли бўлса — шакл сервер жавобини КУТМАЙ очилади; сервер ҳолати фонда текширилади
/// ва қарор ўзгарса (фаол эмас — кабинет, йўналиш/туман мос эмас — бозор шакли) саҳифа аввалгидек алмаштирилади.
/// Кеш йўқ — аввалгидек тўлиқ кутилади (спиннер). Деҳқон гуруҳлари шаклни тўсмайди (кабинетдаги каби, кейин келади).
class SmPartnerQuickAddScreen extends StatefulWidget {
  const SmPartnerQuickAddScreen(
      {super.key,
      this.prefill,
      this.market,
      this.marketForm,
      this.marketCopyForm,
      this.service,
      this.loadTaxonomy,
      this.loadFarmerGroups,
      this.loadCatalog,
      this.addPhotos,
      this.addVideo,
      this.registration,
      this.loadCachedRegistration,
      this.saveCachedRegistration,
      this.geoRepository});

  /// Тест учун: қисқа созлаш экранидаги вилоят/туман рўйхати (эга 2026-12-25); сукут — Firestore `geo_*`.
  final ServiceConfigRepository? geoRepository;

  /// Бозор «+»и аллақачон бошлаган ҳолат сўрови (2-тўлқин, эга 2026-12-15): биринчи юклашда шу кутилади —
  /// `partnerGetSmRegistration` иккинчи марта чақирилмайди. «Қайта уриниш» — сервердан янгиси.
  final Future<SmPartnerRegInfo>? registration;

  /// Охирги маълум ҳолат (эга 2026-12-22; сукут — [SmPartnerRegDisk], профиль телефони бўйича). `null` — кеш йўқ.
  final Future<SmPartnerRegInfo?> Function()? loadCachedRegistration;

  /// Сервер жавобини кешга ёзиш (сукут — [SmPartnerRegDisk]).
  final Future<void> Function(SmPartnerRegInfo reg)? saveCachedRegistration;

  final SmOfferPrefill? prefill;

  /// Бозор id (`farm`, `meat`, `appliances`) — бозор «+»идан очилганда.
  final String? market;

  /// Бозорнинг ўз шакли; аргумент — Супермаркет шаклида ёзилган ном (бўш бўлиши мумкин).
  final Widget Function(String title)? marketForm;

  /// «Бозорга ҳам эълон бериш» (эга 2026-12-13, 2c): Супермаркетга сақлангач таклиф; рози бўлса — шу бозор шакли
  /// сақланган ном, расм, нарх билан (шу саҳифа ўрнида). `null` — таклиф йўқ.
  final Widget Function(SmOfferPrefill copy)? marketCopyForm;

  /// Тест учун (сукутлари — кабинетдагидек).
  final SmPartnerService? service;
  final Future<SmTaxonomy> Function()? loadTaxonomy;
  final Future<Set<String>> Function()? loadFarmerGroups;
  final Future<List<SmOffer>> Function()? loadCatalog;
  final Future<List<String>> Function()? addPhotos;
  final Future<void> Function(BuildContext context, String productId)? addVideo;

  @override
  State<SmPartnerQuickAddScreen> createState() => _SmPartnerQuickAddScreenState();
}

class _SmPartnerQuickAddScreenState extends State<SmPartnerQuickAddScreen> {
  late final SmPartnerService _svc = widget.service ?? SmPartnerService();
  ({SmTaxonomy tx, List<String>? dirs})? _ready;
  String? _error;

  /// Админ рухсат берган ҳамкор қисқа созлашни тугатмаган (эга 2026-12-25): шакл ўрнида созлаш экрани; тугагач —
  /// ҳолат сервердан қайта олинади ва шу саҳифада маҳсулот шакли очилади.
  ({SmPartnerRegInfo reg, SmTaxonomy tx})? _setup;
  // Каталог (навлар) шакл билан параллел бошланади, лекин шакл уни кутмайди.
  late final Future<List<(String, SmVarietyRef)>> _usedF = _loadUsed();

  /// Деҳқон гуруҳлари — шаклни тўсмайди (эга 2026-12-22; кабинетдаги [SmPartnerOfferDialog.farmerGroupIdsLater] каби).
  late final Future<Set<String>> _farmerF = _farmer();

  @override
  void initState() {
    super.initState();
    _usedF;
    _farmerF;
    _load();
  }

  static Future<String> _ownPhone() async =>
      canonicalPhoneId((await SharedPreferences.getInstance()).getString('user_phone') ?? '');

  /// Охирги маълум ҳолат (диск) — хато бўлса `null` (аввалгидек сервер кутилади).
  Future<SmPartnerRegInfo?> _cachedRegistration() async {
    try {
      final hook = widget.loadCachedRegistration;
      return hook != null ? await hook() : await SmPartnerRegDisk.read(await _ownPhone());
    } catch (e) {
      debugPrint('[SmPartnerQuickAdd] SMP_REG_CACHE_READ_FAILED: $e');
      return null;
    }
  }

  void _saveCached(SmPartnerRegInfo reg) {
    final hook = widget.saveCachedRegistration;
    unawaited((hook != null ? hook(reg) : _ownPhone().then((p) => SmPartnerRegDisk.write(p, reg))).catchError(
        (Object e) => debugPrint('[SmPartnerQuickAdd] SMP_REG_CACHE_WRITE_FAILED: $e')));
  }

  /// Шу ҳолат билан Супермаркет шакли очиладими (бозор «+»и — шу бозорда; бошқа йўллар — фаол ҳамкор).
  bool _usesSmForm(SmPartnerRegInfo reg, SmTaxonomy tx) {
    final market = widget.market;
    return market != null && widget.marketForm != null ? reg.usesSmFormFor(market, tx) : reg.isActive;
  }

  /// Қисқа созлаш ШУ ЕРДА кўрсатиладими (эга 2026-12-25): созлаш тугамаган; бозор «+»ида — фақат шу бозор йўналиши
  /// берилган бўлса (акс ҳолда аввалгидек бозорнинг ўз шакли).
  bool _setupHere(SmPartnerRegInfo reg, SmTaxonomy tx) {
    if (!reg.needsSetup) return false;
    final market = widget.market;
    return market == null || widget.marketForm == null || reg.inSmDirection(market, tx);
  }

  /// Созлаш сақланди — ҳолат сервердан янгидан (кеш тозаланган), кейин маҳсулот шакли.
  Future<void> _afterSetup() async {
    if (!mounted) return;
    setState(() => _setup = null);
    await _load();
  }

  /// Сервер ҳолати Супермаркет шаклини бермаса — саҳифа алмаштирилади (`true`): бозор шакли ёки кабинет.
  bool _routeAway(SmPartnerRegInfo reg, SmTaxonomy tx) {
    final market = widget.market, marketForm = widget.marketForm;
    if (market != null && marketForm != null && !reg.usesSmFormFor(market, tx)) {
      debugPrint('[SmPartnerQuickAdd] market=$market → market form (state=${reg.state} open=${reg.supermarketOpen})');
      _openMarketForm('');
      return true;
    }
    if (!reg.isActive) {
      // Кеш «фаол» деган, сервер эмас — кабинет (ҳолат ва сабаб ўша ерда); таксономия ва ҳолат қайта юкланмайди.
      unawaited(Navigator.pushReplacement(
          context,
          MaterialPageRoute<void>(
              builder: (_) => SmPartnerScreen(
                  service: _svc, loadTaxonomy: () async => tx, partnerStateHint: reg.state, initialRegistration: reg))));
      return true;
    }
    return false;
  }

  Future<List<(String, SmVarietyRef)>> _loadUsed() async {
    try {
      final offers = await (widget.loadCatalog ?? () async => (await SmCatalogCache.get(FirebaseSupermarketApi.shared)).data.offers)();
      return smUsedVarieties(offers).toList();
    } catch (e) {
      debugPrint('[SmPartnerQuickAdd] catalog varieties: $e');
      return const [];
    }
  }

  Future<Set<String>> _farmer() async {
    try {
      return await (widget.loadFarmerGroups ??
          () async => (await SupermarketAccessCache.get(FirebaseSupermarketApi())).farmerDirect.groupIds)();
    } catch (e) {
      debugPrint('[SmPartnerQuickAdd] farmer groups: $e');
      return const {};
    }
  }

  late Future<SmPartnerRegInfo>? _givenReg = widget.registration;

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    final sw = Stopwatch()..start();
    final regF = _givenReg ?? _svc.registration();
    _givenReg = null;
    // Тез йўл хатога чиқса ҳам сервер жавоби «ушланмаган» бўлиб қолмасин (пастда барибир кутилади).
    regF.ignore();
    try {
      final txF = (widget.loadTaxonomy ?? smTaxonomyCachedOrLoad)()..ignore();
      // Кешдаги ҳолат «фаол» ва шу бозорда Супермаркет шакли — шакл ДАРҲОЛ, сервер фонда (эга 2026-12-22).
      final cached = await _cachedRegistration();
      if (cached != null && cached.isActive) {
        final tx = await txF;
        if (!mounted) return;
        if (_usesSmForm(cached, tx)) {
          debugPrint('[SmPartnerQuickAdd] ready from cache state=${cached.state} ms=${sw.elapsedMilliseconds}');
          setState(() => _ready = (tx: tx, dirs: cached.directions));
          unawaited(_check(regF, tx, sw));
          return;
        }
      }
      final r = await Future.wait<Object>([txF, regF]);
      if (!mounted) return;
      final reg = r[1] as SmPartnerRegInfo;
      _saveCached(reg);
      debugPrint('[SmPartnerQuickAdd] ready state=${reg.state} ms=${sw.elapsedMilliseconds}');
      final tx = r[0] as SmTaxonomy;
      if (_setupHere(reg, tx)) {
        debugPrint('[SmPartnerQuickAdd] grant setup needed state=${reg.state} market=${widget.market}');
        setState(() => _setup = (reg: reg, tx: tx));
        return;
      }
      if (_routeAway(reg, tx)) return;
      setState(() => _ready = (tx: tx, dirs: reg.directions));
    } catch (e) {
      debugPrint('[SmPartnerQuickAdd] SMP_QUICK_ADD_LOAD_FAILED ms=${sw.elapsedMilliseconds}: $e');
      if (mounted) setState(() => _error = smpErrorText(context, e));
    }
  }

  /// Кешдан очилган шакл учун сервер ҳолати (фонда): қарор ўзгарса — саҳифа алмаштирилади (аввалги каби); йўналишлар
  /// ўзгарса — шакл янгиланади. Сервер жавоб бермаса — шакл қолади (сақлашни сервер барибир текширади: `requirePartner`).
  /// Устида бошқа ойна очиқ бўлса (расм танлаш ва ҳ.к.) саҳифа алмаштирилмайди — ўша ойна ёпиқ саҳифага боғланиб
  /// қолмасин; бу ҳолда ҳам сақлашни сервер ҳал қилади.
  Future<void> _check(Future<SmPartnerRegInfo> regF, SmTaxonomy tx, Stopwatch sw) async {
    try {
      final reg = await regF;
      _saveCached(reg);
      if (!mounted) return;
      debugPrint('[SmPartnerQuickAdd] checked state=${reg.state} ms=${sw.elapsedMilliseconds}');
      if (!_usesSmForm(reg, tx) || !reg.isActive) {
        if (ModalRoute.of(context)?.isCurrent == false) {
          debugPrint('[SmPartnerQuickAdd] SMP_QUICK_ADD_SWAP_SKIPPED state=${reg.state} (route not current)');
          return;
        }
        if (_setupHere(reg, tx)) {
          setState(() {
            _ready = null;
            _setup = (reg: reg, tx: tx);
          });
          return;
        }
        if (_routeAway(reg, tx)) return;
      }
      if (!listEquals(reg.directions, _ready?.dirs)) setState(() => _ready = (tx: tx, dirs: reg.directions));
    } catch (e) {
      debugPrint('[SmPartnerQuickAdd] SMP_QUICK_ADD_CHECK_FAILED ms=${sw.elapsedMilliseconds}: $e');
    }
  }

  /// Супермаркетга сақланди — «Бозорга ҳам эълон бериш»; рози бўлса бозор шакли шу саҳифа ўрнида очилади.
  Future<bool> _offerMarketCopy(BuildContext context, SmOfferPrefill saved) async {
    final f = widget.marketCopyForm;
    if (f == null || !await smAskMarketCopy(context) || !context.mounted) return false;
    debugPrint('[SmPartnerQuickAdd] market copy market=${widget.market} unit=${saved.unit} photos=${saved.imageUrls.length}');
    unawaited(Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => f(saved))));
    return true;
  }

  /// Бозорнинг ўз шакли шу саҳифа ўрнида (орқага — бозорга қайтади).
  void _openMarketForm(String title) {
    final f = widget.marketForm;
    if (f == null) return;
    Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => f(title.trim())));
  }

  @override
  Widget build(BuildContext context) {
    final setup = _setup;
    if (setup != null) {
      return SmGrantSetupScreen(
        key: const ValueKey('smp_quick_setup'),
        info: setup.reg,
        service: _svc,
        geoRepository: widget.geoRepository,
        taxonomy: setup.tx,
        onDone: _afterSetup,
        // Бозор «+»и: созламасдан ҳам бозорга эълон бериш тўсилмасин.
        onMarketForm: widget.marketForm == null ? null : () => _openMarketForm(widget.prefill?.name ?? ''),
      );
    }
    final ready = _ready;
    if (ready != null) {
      return SmPartnerOfferDialog(
        service: _svc,
        taxonomy: ready.tx,
        addPhotos: widget.addPhotos,
        addVideo: widget.addVideo,
        usedVarietiesLater: _usedF,
        directions: ready.dirs,
        farmerGroupIdsLater: _farmerF,
        prefill: widget.prefill,
        onMarketForm: widget.marketForm == null ? null : _openMarketForm,
        afterSave: widget.marketCopyForm == null ? null : _offerMarketCopy,
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const ValueKey('smp_quick_close'),
          icon: const Icon(Icons.close),
          tooltip: context.tr('smp_cancel'),
          onPressed: () => Navigator.of(context).pop(false),
        ),
        title: Text(context.tr('smp_add')),
      ),
      body: Center(
        child: _error == null
            ? const CircularProgressIndicator(key: ValueKey('smp_quick_loading'))
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, key: const ValueKey('smp_quick_error'), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(key: const ValueKey('smp_quick_retry'), onPressed: _load, child: Text(context.tr('wholesale_retry'))),
                  // Бозор «+»и: ҳолат ўқилмаса ҳам бозорга эълон бериш тўсилмасин.
                  if (widget.marketForm != null)
                    TextButton(
                      key: const ValueKey('smp_quick_market_form'),
                      onPressed: () => _openMarketForm(''),
                      child: Text(context.tr('smp_market_form')),
                    ),
                ]),
              ),
      ),
    );
  }
}

/// «Бозорга ҳам эълон бериш» (эга 2026-12-13, 2c): Супермаркетга сақлангач бозорда ҳам эълон қилиш таклифи; `true` —
/// сотувчи рози. Аралаш бозор таклиф қилинмайди: Супермаркет маҳсулотлари у ерда ўзи кўринади (такрор бўлмасин).
Future<bool> smAskMarketCopy(BuildContext context) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        key: const ValueKey('smp_market_copy_sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(ctx.tr('smp_market_copy_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 6),
          Text(ctx.tr('smp_market_copy_body'), style: const TextStyle(fontSize: 13.5, height: 1.3)),
          const SizedBox(height: 14),
          FilledButton(
            key: const ValueKey('smp_market_copy_yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('smp_market_copy_cta')),
          ),
          TextButton(
            key: const ValueKey('smp_market_copy_later'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('bizprod_sm_copy_later')),
          ),
        ]),
      ),
    ),
  );
  return r == true;
}

/// Админ билан боғланиш — мавжуд ёрдам чати (`support_chats/{phone}`, push'даги каби [ChatScreen]).
Future<void> _openSupport(BuildContext context) async {
  final nav = Navigator.of(context);
  final prefs = await SharedPreferences.getInstance();
  final phone = phoneDigits(prefs.getString('user_phone') ?? '');
  if (phone.length < 9) return;
  await nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(targetPhone: phone)));
}

/// Ҳамкор эмас / тўхтатилган / янги оферта (эга 2026-12-03): таклифлар ўрнига — рўйхатдан ўтишга чақирув.
class _JoinCard extends StatelessWidget {
  const _JoinCard({required this.info, required this.onDone, this.service, this.taxonomy, this.geoRepository});

  /// Тест учун (қисқа экрандаги туман рўйхати).
  final ServiceConfigRepository? geoRepository;

  final SmPartnerRegInfo info;
  final Future<void> Function() onDone;

  /// Кабинет сервиси ва юкланган таксономия (эга 2026-12-07 «кеч очилади»): рўйхатдан ўтиш шакли қайта сўрамай очилади.
  final SmPartnerService? service;
  final SmTaxonomy? taxonomy;

  @override
  Widget build(BuildContext context) {
    final suspended = info.state == 'suspended';
    final key = switch (info.state) {
      'suspended' => 'smpr_suspended',
      'offer_update' => 'smpr_offer_update',
      'left' => 'smpr_left_note',
      _ => 'smpr_join_body',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(suspended ? Icons.block : Icons.handshake_outlined, size: 40, color: suspended ? Colors.red : Colors.orange),
          const SizedBox(height: 8),
          Text(context.tr('smpr_banner_title'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(context.tr(key), key: const ValueKey('smp_join_text'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, height: 1.3)),
          // Тўхтатиш сабаби (эга 2026-12-03 «сабабини кўрсатиш мумкинми» → ҳа) + админ билан боғланиш.
          if (suspended && info.statusReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(context.tr('smpr_suspended_reason').replaceAll('{reason}', info.statusReason),
                key: const ValueKey('smp_suspended_reason'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.red)),
          ],
          if (suspended) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('smp_contact_admin'),
              onPressed: () => _openSupport(context),
              icon: const Icon(Icons.support_agent),
              label: Text(context.tr('smpr_contact_admin')),
            ),
          ],
          if (!suspended) ...[
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('smp_join_btn'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 22)),
              onPressed: () async {
                final ok = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                      // Эга 2026-12-25: админ рухсат берган ҳамкор (масалан, янги офертани қабул қилиши керак) —
                      // тўлиқ шакл эмас, қисқа экран.
                      builder: (_) => info.isAdminGranted
                          ? SmGrantSetupScreen(info: info, service: service, geoRepository: geoRepository, taxonomy: taxonomy)
                          : SmPartnerRegisterScreen(
                          service: service,
                          initialInfo: info,
                          loadTaxonomy: taxonomy == null || taxonomy!.departments.isEmpty ? null : () async => taxonomy!,
                          openCabinet: false)),
                );
                if (ok == true) await onDone();
              },
              child: Text(context.tr(info.state == 'offer_update' ? 'smpr_offer_update_cta' : 'smpr_banner_cta')),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Кабинет боши: ном, мақом, «Фаол», йўналишлар, воситачилик ҳақи (админ белгилаган), супермаркет ёпиқ бўлса — изоҳ.
class _PartnerHeader extends StatelessWidget {
  const _PartnerHeader({required this.info, required this.taxonomy, required this.onEdit});

  final SmPartnerRegInfo info;
  final SmTaxonomy taxonomy;
  final VoidCallback onEdit;

  String _pct(Object? bps) => bps is num ? '${smFormatNum(bps / 100)} %' : '';

  @override
  Widget build(BuildContext context) {
    final p = info.partner ?? const {};
    final lang = context.contentLang;
    final dirs = [for (final x in (p['directions'] is List ? p['directions'] as List : const [])) '$x'];
    final dirNames = [
      for (final d in taxonomy.departments)
        if (dirs.contains(d.id)) localizedName(d.names, lang, fallback: context.tr('sm_dept_${d.id}')),
    ];
    final r = info.rates ?? const {};
    // Эга 2026-12-03 аудит «тузат»: буюртмага муҳрланадиган ставка (ҳамкор > гуруҳ > категория > йўналиш > умумий).
    final ranges = smPartnerRateRanges(r, taxonomy, dirs);
    String pctRange((String, int, int) x) => x.$2 == x.$3 ? _pct(x.$2) : '${smFormatNum(x.$2 / 100)}–${_pct(x.$3)}';
    final sameAll = ranges.isNotEmpty && ranges.every((x) => x.$2 == ranges.first.$2 && x.$3 == ranges.first.$3);
    final rate = ranges.isEmpty
        ? ''
        : sameAll
            ? pctRange(ranges.first)
            : [
                for (final x in ranges)
                  '${localizedName(taxonomy.departments.firstWhere((d) => d.id == x.$1).names, lang, fallback: context.tr('sm_dept_${x.$1}'))} ${pctRange(x)}',
              ].join(', ');
    final c = context.ava;
    // Эга 2026-12-07 (кабинет дизайни): белги, ном, мақом · йўналишлар, «Таҳрир»; ставка/СТИР/ёпиқ ҳудуд — аввалгидек.
    return Container(
      key: const ValueKey('smp_partner_header'),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(radius: 24, backgroundColor: c.brandSoft, child: Icon(Icons.storefront_rounded, color: c.brandText, size: 26)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['companyName'] ?? ''}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: c.ink)),
                const SizedBox(height: 2),
                Text(
                  // Эга 2026-12-25: админ рухсат берган ҳамкорда ҳуқуқий мақом йўқ — фақат йўналишлар.
                  [if ('${p['legalStatus'] ?? ''}'.isNotEmpty) context.tr('smpr_legal_${p['legalStatus']}'), ...dirNames].join(' · '),
                  style: TextStyle(color: c.ink2, fontSize: 14),
                ),
              ]),
            ),
            TextButton(
              key: const ValueKey('smp_edit_profile'),
              onPressed: onEdit,
              child: Text(context.tr('smp_edit_short'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ]),
          if (rate.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(context.tr('smpr_rate').replaceAll('{rate}', rate),
                  key: const ValueKey('smp_rate'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          // Эга 2026-12-03: СТИР ҳамкорликда мажбурий — аввал рўйхатдан ўтганларга эслатма (профилни таҳрирлаш — ўша форма).
          // Эга 2026-12-25: админ рухсат берган ҳамкордан СТИР сўралмайди — эслатма ҳам йўқ.
          if ('${p['stir'] ?? ''}'.trim().isEmpty && !info.isAdminGranted)
            Container(
              key: const ValueKey('smp_stir_missing'),
              margin: const EdgeInsets.only(top: 6, right: 8),
              padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
              decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                Expanded(
                  child: Text(context.tr('smpr_stir_missing'),
                      style: TextStyle(color: Colors.orange.shade900, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
                TextButton(
                  key: const ValueKey('smp_stir_add'),
                  onPressed: onEdit,
                  child: Text(context.tr('smpr_stir_add')),
                ),
              ]),
            ),
          // Эга 2026-12-08: оферта кабинетда қайта кўрсатилмайди; янги таҳрир бўлса — кичик, тўсмайдиган эслатма.
          if (info.newerOfferAvailable)
            Padding(padding: const EdgeInsets.only(right: 10), child: SmNewerOfferNotice(info: info)),
          if (info.supermarketOpen == false)
            Container(
              margin: const EdgeInsets.only(top: 6, right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(color: Colors.blueGrey.shade50, borderRadius: BorderRadius.circular(8)),
              child: Text(context.tr('smpr_region_closed'), style: TextStyle(color: Colors.blueGrey.shade700, fontSize: 12, height: 1.3)),
            ),
        ]),
      ),
    );
  }
}