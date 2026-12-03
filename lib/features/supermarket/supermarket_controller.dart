import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../core/geo/geo_context.dart';

import 'data/supermarket_repository.dart';
import 'domain/sm_access.dart';
import 'domain/sm_cart.dart';
import 'domain/sm_cross_sell.dart';
import 'domain/sm_offer.dart';
import 'domain/sm_taxonomy.dart';

/// Супермаркет экранлари учун ягона ҳолат: таксономия, таклифлар, сават, рухсат.
/// Экранлар уни конструктор орқали олади (Provider шарт эмас — модул ичида).
/// Ҳақ бўлаги (битта буюртма ичида): [key] '' — оддий қаторлар; 'farmer' — барча деҳқон қаторлари.
class SmCartPart {
  const SmCartPart({required this.key, required this.cart, required this.feePercent, this.farmers = const []});

  final String key;
  final SmCart cart;
  final num feePercent;

  /// Деҳқон бўлагида — ҳар деҳқоннинг биринчи таклифи (хўжалик номлари учун).
  final List<SmOffer> farmers;

  bool get isFarmer => key.isNotEmpty;
}

/// Вилоят сузгичи (соф, эга 2026-12-03): вилояти ёзилмаган таклиф (намуна, эски) ёки харидор вилояти номаълум — кўринади;
/// акс ҳолда фақат харидор вилоятидаги ҳамкор таклифи.
bool smOfferInBuyerRegion(SmOffer o, String buyerRegionId) =>
    o.regionId.isEmpty || buyerRegionId.isEmpty || o.regionId == buyerRegionId;

class SupermarketController extends ChangeNotifier {
  SupermarketController({SupermarketApi? api, SmCartStore? cartStore})
      : api = api ?? FirebaseSupermarketApi(),
        _store = cartStore ?? SmCartStore();

  final SupermarketApi api;
  final SmCartStore _store;

  SmTaxonomy taxonomy = SmTaxonomy.empty;
  Map<String, SmOffer> offers = const {};
  Map<String, List<SmOffer>> offersByGroup = const {};
  SmCart cart = SmCart.empty;
  SmAccess access = SmAccess.denied;

  /// Етказиш ҳудуди: сукут — профиль тумани; фойдаланувчи ўзгартира олади (профилга ёзилмайди).
  GeoArea? _deliveryArea;
  GeoArea get deliveryArea => _deliveryArea ?? GeoContext.home;
  set deliveryArea(GeoArea a) {
    _deliveryArea = a;
    notifyListeners();
  }

  bool loading = false;
  String? loadErrorKey;

  Future<void> load() async {
    loading = true;
    loadErrorKey = null;
    notifyListeners();
    try {
      // Параллел (эга 2026-12-03 «кечикиш»): сават, каталог ва рухсат бир вақтда; таклифлар — каталогдан кейин.
      final cartF = _store.load();
      final txF = api.loadTaxonomy();
      final accessF = SupermarketAccessCache.get(api);
      final tx = await txF;
      _warmCatalogImages(tx);
      final list = await api.loadOffers(tx);
      cart = await cartF;
      access = await accessF;
      _setCatalog(tx, list);
    } catch (e) {
      debugPrint('[Supermarket] SUPERMARKET_LOAD_FAILED: $e');
      loadErrorKey = e is SmCallError ? e.key : 'sm_err_load';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Йўналиш ва категория расмлари таклифлар юкланаётганда диск кешига олдиндан тушади — экран
  /// чизилганда тайёр бўлади (CachedNetworkImage ўша DefaultCacheManager'дан ўқийди). Web — йўқ.
  void _warmCatalogImages(SmTaxonomy tx) {
    if (kIsWeb || !warmImages) return;
    final urls = <String>{
      for (final d in tx.departments) if (d.imageUrl.isNotEmpty) d.imageUrl,
      for (final c in tx.categories) if (c.imageUrl.isNotEmpty) c.imageUrl,
    };
    try {
      final cm = DefaultCacheManager();
      for (final u in urls) {
        unawaited(cm.downloadFile(u).then((_) {}, onError: (Object e) {
          debugPrint('[Supermarket] image warm: $e');
        }));
      }
    } catch (e) {
      debugPrint('[Supermarket] image warm: $e');
    }
  }

  /// Тестларда (плагинсиз муҳит) ўчирилади.
  @visibleForTesting
  static bool warmImages = true;

  @visibleForTesting
  void setCatalogForTest(SmTaxonomy tx, List<SmOffer> list, {SmAccess? access, SmCart? cart}) {
    if (access != null) this.access = access;
    if (cart != null) this.cart = cart;
    _setCatalog(tx, list);
    notifyListeners();
  }

  void _setCatalog(SmTaxonomy tx, List<SmOffer> list) {
    taxonomy = tx;
    offers = {for (final o in list) o.id: o};
    final by = <String, List<SmOffer>>{};
    for (final o in list) {
      // «Гуруч — деҳқондан» (эга 2026-11-29): деҳқон гуруҳидаги ҳамкор таклифи — фақат сервер очган бўлса
      // (stage internal → админ/тестер; public → ҳамма). Ёпиқ бўлса каталогда кўринмайди.
      if (o.partnerKey.isNotEmpty && access.farmerDirect.isFarmerGroup(o.groupId) && !access.farmerDirect.enabled) continue;
      // Вилоят бўйича (эга 2026-12-03): бошқа вилоят ҳамкорининг таклифи кўринмайди (сервер буюртмада ҳам рад этади).
      if (!smOfferInBuyerRegion(o, access.regionId)) continue;
      if (o.visible) (by[o.groupId] ??= []).add(o);
    }
    offersByGroup = by;
  }

  /// Деҳқон буюртмасига тушадиган таклифми (сервер planFarmerOrder билан бир хил белги).
  bool isFarmerOffer(SmOffer? o) =>
      o != null && o.partnerKey.isNotEmpty && access.farmerDirect.isFarmerGroup(o.groupId);

  /// Ҳақ БЎЛАКЛАРИ (эга 2026-11-29: сават бўлинмайди — битта буюртма, битта тўлов). Фақат ҳисоб учун — сервер
  /// computeCharge кўзгуси: оддий қаторлар (мавжуд %) ва БАРЧА деҳқон қаторлари бирга (AVA хизмат ҳақи %), ҳар бўлак
  /// алоҳида яхлитланади. Сотувчилар бўйича тўлов тақсимоти — кейин (сервер ҳар қаторда сотувчини сақлайди).
  List<SmCartPart> get cartParts {
    final regular = <SmCartLine>[];
    final farmer = <SmCartLine>[];
    final farmers = <String, SmOffer>{};
    for (final l in cart.lines) {
      final o = offers[l.productId];
      if (isFarmerOffer(o)) {
        farmer.add(l);
        farmers.putIfAbsent(o!.partnerKey, () => o);
      } else {
        regular.add(l);
      }
    }
    return [
      if (regular.isNotEmpty) SmCartPart(key: '', cart: SmCart(regular), feePercent: access.feePercent),
      if (farmer.isNotEmpty)
        SmCartPart(key: 'farmer', cart: SmCart(farmer), feePercent: access.farmerDirect.feePercent, farmers: farmers.values.toList()),
    ];
  }

  /// Гуруҳда кўринадиган таклифлари борлар («Тезкор харид», «Ҳафталик сават» — фақат сотиладиганлар).
  List<SmGroup> visibleGroups(SmCategory c) =>
      [for (final g in c.groups) if ((offersByGroup[g.id] ?? const []).isNotEmpty) g];

  /// Каталог (бош экран, категория экрани): эга 2026-11-29 — БАРЧА тоифа ва гуруҳ кўринади, бўш гуруҳ
  /// «Ҳозирча таклиф йўқ — тез орада» билан (таклифи йўқ тоифа яширилмайди).
  List<SmGroup> catalogGroups(SmCategory c) => c.groups;

  /// Гуруҳда кўринадиган таклиф борми.
  bool groupHasOffers(String groupId) => (offersByGroup[groupId] ?? const []).isNotEmpty;

  /// Бўлак учун тахминий ҳисоб (ҳар бўлакнинг ўз ҳақи %).
  SmCartTotals partTotals(SmCartPart p) =>
      smCartTotals(p.cart, offers, feePercent: p.feePercent, weighHoldPercent: access.weighHoldPercent);

  /// Жами = бўлаклар йиғиндиси (ҳақ ҳар бўлакда алоҳида яхлитланади — сервер ҳам ҳар буюртмада алоҳида).
  SmCartTotals get totals {
    final parts = cartParts;
    if (parts.length <= 1) {
      return smCartTotals(cart, offers,
          feePercent: parts.isEmpty ? access.feePercent : parts.first.feePercent, weighHoldPercent: access.weighHoldPercent);
    }
    var goods = 0, weighed = 0, hold = 0, fee = 0;
    final bad = <String>[];
    for (final p in parts) {
      final t = partTotals(p);
      goods += t.goodsTotal;
      weighed += t.weighedTotal;
      hold += t.weighedHold;
      fee += t.feeEstimate;
      bad.addAll(t.unavailableIds);
    }
    return SmCartTotals(goodsTotal: goods, weighedTotal: weighed, weighedHold: hold, feeEstimate: fee, unavailableIds: bad);
  }

  void _setCart(SmCart next) {
    cart = next;
    if (next.isEmpty) _cartOrigin = smOriginCatalog;
    notifyListeners();
    _store.save(next);
  }

  /// Буюртма манбаи (аналитика, `placeSupermarketOrder.origin`): 'catalog' | 'quick' | 'weekly' | 'reorder'.
  /// Бўш саватга биринчи қўшилган манба; каталог саватига тезкор/ҳафталик/қайта буюртма қўшилса — шу манба
  /// (PROPOSED). Сават бўшаса — 'catalog'. Фақат сессияда (қурилмага ёзилмайди).
  String _cartOrigin = smOriginCatalog;
  String get cartOrigin => _cartOrigin;

  void _noteOrigin(String origin) {
    if (!smOrigins.contains(origin)) return;
    if (cart.isEmpty || (_cartOrigin == smOriginCatalog && origin != smOriginCatalog)) _cartOrigin = origin;
  }

  void addToCart(String productId, int qtyMilli, {String origin = smOriginCatalog}) {
    _noteOrigin(origin);
    _setCart(cart.add(productId, qtyMilli));
  }

  void setQty(String productId, int qtyMilli) => _setCart(cart.setQty(productId, qtyMilli));
  void removeLine(String productId) => _setCart(cart.remove(productId));
  void replaceOffer(String oldId, String newId, int qtyMilli) => _setCart(cart.replaceOffer(oldId, newId, qtyMilli));
  void clearCart() => _setCart(SmCart.empty);

  /// Бир неча қаторни БИТТА ёзувда саватга қўшиш (ҳафталик сават / қайта буюртма). ФАҚАТ сават —
  /// буюртма бермайди, сервер чақирилмайди.
  void addLines(Iterable<SmCartLine> lines, {String origin = smOriginCatalog}) {
    var next = cart;
    for (final l in lines) {
      next = next.add(l.productId, l.qtyMilli);
    }
    if (!identical(next, cart)) {
      _noteOrigin(origin);
      _setCart(next);
    }
  }

  /// Саватчадан расмийлаштириш (эга 2026-11-28): ҳар таклиф миқдори саватчадагига ТЕНГ қилиб қўйилади
  /// (қўшилмайди) — «Расмийлаштириш» қайта босилса ҳам икки баробар бўлмайди. Бошқа сават қаторлари қолади.
  void putLines(Iterable<SmCartLine> lines, {String origin = smOriginCatalog}) {
    var next = cart;
    for (final l in lines) {
      next = next.qtyOf(l.productId) > 0 ? next.setQty(l.productId, l.qtyMilli) : next.add(l.productId, l.qtyMilli);
    }
    if (!identical(next, cart)) {
      _noteOrigin(origin);
      _setCart(next);
    }
  }

  /// «Тезкор харид»: гуруҳ → охирги танланган таклиф (шу сессияда, қурилмага ёзилмайди).
  final Map<String, String> quickPicks = {};

  SmOffer? quickSelected(String groupId) => smQuickSelected(groupId,
      picks: quickPicks, cart: cart, offers: offers, offersByGroup: offersByGroup);

  /// Танланган таклифни бир қадам қўшади ва уни гуруҳ учун эслаб қолади.
  void quickAdd(SmOffer o, int qtyMilli) {
    quickPicks[o.groupId] = o.id;
    addToCart(o.id, qtyMilli, origin: smOriginQuick);
  }

  List<SmOffer> get crossSell =>
      smCrossSell(cart, taxonomy: taxonomy, offers: offers, offersByGroup: offersByGroup);

  /// Танланган туман учун рухсат ва вақтлар (расмийлаштириш). Хато — рад (хавфсиз томон).
  /// [withDates] — байрам/совға расмийлаштириши (14 кунлик `dateSlots`).
  Future<SmAccess> refreshAccessFor(String districtId, {bool withDates = false}) async {
    try {
      access = await api.getAccess(districtId: districtId, withDates: withDates);
    } on SmCallError catch (e) {
      access = SmAccess(allowed: false, reason: e.code, messages: e.messages);
    } catch (e) {
      debugPrint('[Supermarket] SUPERMARKET_ACCESS_FAILED: $e');
      access = SmAccess.denied;
    }
    notifyListeners();
    return access;
  }
}
