import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../core/geo/geo_context.dart';
import '../../core/service_config_holder.dart';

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

/// Харидор вилояти (ягона қоида, эга 2026-12-03 аудит): сервер рухсатидаги вилоят; рухсат келмаган/эски сервер —
/// илова ҳудуди вилояти. Супермаркет ва AI пуфакчанинг нарх воситалари шуни ишлатади.
String smBuyerRegionOf(SmAccess? access) {
  final r = access?.regionId ?? '';
  return r.isNotEmpty ? r : ServiceConfigHolder.regionId;
}

class SupermarketController extends ChangeNotifier {
  SupermarketController({SupermarketApi? api, SmCartStore? cartStore})
      : api = api ?? FirebaseSupermarketApi.shared,
        _store = cartStore ?? SmCartStore() {
    // Устма-уст очилган бошқа Супермаркет экрани (ўз контроллери) саватни ўзгартирса — шу нусха ҳам (2026-12-14).
    SmCartStore.revision.addListener(_onSharedCartChanged);
  }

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

  /// Охирги муваффақиятли юклаш вақти (эга 2026-12-03 «тузат»: нарх ва қолдиқ эскирмасин).
  DateTime? loadedAt;

  /// Белгисиз (захира) режимда: экранга қайтганда шундан эски бўлса — САВАТ таклифлари (нарх/қолдиқ) қайта ўқилади;
  /// бутун каталог эса [SmCatalogCache.freshFor] дан эски бўлгандагина (аудит H2, 2026-12-07; 37-банд, ўқишлар сони).
  /// Белги бор бўлса (эга 2026-12-07, вариант A) — каталог (сават таклифлари ҳам) белги ўзгарганда қайта юкланади.
  static const staleAfter = Duration(minutes: 2);

  /// Экрандаги каталог нусхаси (кешдаги билан бир хил бўлса — қайта чизилмайди).
  SmCatalogData? _shown;

  /// Охирги сават янгиланиши (сават таклифлари [staleAfter] да бир марта).
  DateTime? _cartRefreshedAt;

  Future<void> load({bool forceAccess = false}) async {
    loading = true;
    loadErrorKey = null;
    _notify();
    // Бошқа экран юклаган каталог (эга 2026-12-04 «экранлар тезроқ очилсин») — тармоқсиз, дарҳол; эскирган бўлса —
    // кўрсатилгач орқа фонда янгиланади. Пастга тортиб янгилаш ([forceAccess]) — кешсиз.
    final hit = forceAccess ? null : SmCatalogCache.peek(api);
    // Аудит M1 (2026-12-07): рухсат — callable (`getSupermarketAccess`, совуқ ишга тушишда 3–5 с). Аввал каталог
    // тайёр бўлса ҳам экран шу жавобни кутарди (кеш 5 дақ). Энди шу сессиядаги охирги қиймат (≤ 30 дақ) бўлса — экран
    // у билан дарҳол чизилади, янги рухсат орқа фонда келгач қўлланади. Рухсат фақат кўриниш учун: расмийлаштиришда
    // `refreshAccessFor` қайта сўрайди, сервер буюртмада барибир текширади.
    final staleAccess = forceAccess || SupermarketAccessCache.isFresh ? null : SupermarketAccessCache.peekStale();
    var refreshAfter = false;
    Future<SmAccess>? accessLater;
    try {
      // Параллел (эга 2026-12-03 «кечикиш»): сават, каталог ва рухсат бир вақтда; таксономия ва таклифлар ҳам параллел.
      final cartF = _store.load();
      final accessF = SupermarketAccessCache.get(api, force: forceAccess);
      final c = hit ?? await SmCatalogCache.get(api, force: forceAccess);
      if (hit == null) _warmCatalogImages(c.data.taxonomy);
      final stored = await cartF;
      // Юклаш (тармоқ) давомида бошқа экран саватни ўзгартирган бўлиши мумкин — энг охиргиси (ягона манба).
      cart = _store.peek() ?? stored;
      if (staleAccess != null) {
        access = staleAccess;
        accessLater = accessF;
      } else {
        access = await accessF;
      }
      _setCatalog(c.data.taxonomy, c.data.offers);
      _shown = c.data;
      loadedAt = c.at;
      // Кешдан чизилди — белги (1 ўқиш) орқа фонда текширилади (эга 2026-12-07, вариант A).
      refreshAfter = hit != null;
    } catch (e) {
      debugPrint('[Supermarket] SUPERMARKET_LOAD_FAILED: $e');
      loadErrorKey = e is SmCallError ? e.key : 'sm_err_load';
    } finally {
      loading = false;
      _notify();
    }
    // Кутилмайди: `load()`ни кутаётган экран (масалан, кейинги экранга ўтиш) орқа фондаги янгиланишни кутиб қолмасин.
    if (refreshAfter) unawaited(_revalidateQuietly());
    if (accessLater != null && staleAccess != null) unawaited(_applyAccessLater(accessLater, painted: staleAccess));
  }

  /// Сават таклифлари охирги янгиланишдан (сават ёки бутун каталог) [staleAfter] ўтган бўлса — фақат улар
  /// қайта ўқилади ([refreshCartOffers]). Сават бўш — ҳеч нарса.
  Future<void> _refreshCartIfDue({DateTime? now}) async {
    if (_disposed || cart.isEmpty) return;
    final t = now ?? DateTime.now();
    final a = _cartRefreshedAt;
    final b = loadedAt;
    final last = a == null ? b : (b == null || a.isAfter(b) ? a : b);
    if (last != null && t.difference(last) < staleAfter) return;
    _cartRefreshedAt = t;
    await refreshCartOffers();
  }

  /// Эски рухсат билан чизилгач — янгиси келганда каталог сузгичлари (деҳқон гуруҳи, вилоят) қайта қўлланади.
  /// Тармоқ хатоси ([SupermarketAccessCache] `SmAccess.denied` қайтаради) — кўрсатилгани қолади (сервер қарори эмас).
  /// Орада рухсат бошқа йўл билан алмашган бўлса (расмийлаштиришдаги туман рухсати — [refreshAccessFor]) — тегилмайди.
  Future<void> _applyAccessLater(Future<SmAccess> next, {required SmAccess painted}) async {
    final fresh = await next;
    if (_disposed || identical(fresh, SmAccess.denied) || !identical(access, painted)) return;
    access = fresh;
    _setCatalog(taxonomy, offers.values.toList());
    _notify();
  }

  /// Кешдан чизилгандан / экранга қайтгандан кейин (эга 2026-12-07, вариант A): [SmCatalogCache.get] белгини ўқийди —
  /// ўзгарган бўлса (ёки белгисиз ва [SmCatalogCache.freshFor] ўтган) каталог жимгина қайта ўқилади (скелетсиз);
  /// ўзгармаган бўлса — ҳеч нарса (белгисиз режимда — аввалгидек фақат сават таклифлари, керак бўлса).
  /// Хато — кўрсатилгани қолади.
  Future<void> _revalidateQuietly() async {
    try {
      final c = await SmCatalogCache.get(api);
      if (_disposed) return;
      if (!identical(c.data, _shown)) {
        _setCatalog(c.data.taxonomy, c.data.offers);
        _shown = c.data;
        loadedAt = c.at;
        _notify();
        return;
      }
      if (c.version != null) loadedAt = c.at;
      await _refreshCartIfDue();
    } catch (e) {
      debugPrint('[Supermarket] SM_CATALOG_REFRESH_FAILED: $e');
    }
  }

  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    SmCartStore.revision.removeListener(_onSharedCartChanged);
    super.dispose();
  }

  /// Пастга тортиб янгилаш (эга 2026-12-03): каталог + рухсат қайта ўқилади. Хато — эски маълумот қолади.
  Future<void> refresh() => load(forceAccess: true);

  /// Экранга қайтганда (эга 2026-12-07, вариант A): белги текширилади (1 ўқиш) — ўзгарган бўлса каталог жимгина қайта
  /// юкланади, ўзгармаган бўлса ҳеч нарса. Белги йўқ/ўқилмади — аввалги қоида (аудит H2): [SmCatalogCache.freshFor] дан
  /// эски — қайта юклаш, акс ҳолда [staleAfter] дан кейин фақат сават таклифлари.
  Future<void> refreshIfStale() async {
    if (loading) return;
    if (loadedAt == null) {
      await load();
      return;
    }
    await _revalidateQuietly();
  }

  /// Расмийлаштиришдан олдин (эга 2026-12-03): сават таклифларининг ЖОРИЙ нарх/қолдиғи (фақат шу ҳужжатлар).
  /// Қайтаради: нархи ўзгарган қаторлар {productId: (old, now)}. Хато — бўш (сервер барибир текширади).
  Future<Map<String, ({int was, int now})>> refreshCartOffers() async {
    final ids = [for (final l in cart.lines) l.productId];
    if (ids.isEmpty) return const {};
    try {
      final fresh = await api.loadOffersByIds(ids, taxonomy);
      final changed = <String, ({int was, int now})>{};
      final next = Map<String, SmOffer>.of(offers);
      for (final o in fresh) {
        final old = offers[o.id];
        if (old != null && old.price != o.price) changed[o.id] = (was: old.price, now: o.price);
        next[o.id] = o;
      }
      // Ўчирилган таклиф ҳужжати сақланади (smDeleted → hidden) — «мавжуд эмас» бўлиб келади; ҳужжати йўқ бўлса —
      // эскиси қолади (сервер буюртмада барибир текширади).
      if (_disposed) return changed;
      _setCatalog(taxonomy, next.values.toList());
      _cartRefreshedAt = DateTime.now();
      _notify();
      return changed;
    } catch (e) {
      debugPrint('[Supermarket] SM_CART_REFRESH_FAILED: $e');
      return const {};
    }
  }

  /// Деҳқон нарх кафолати (эга 2026-11-29; 2026-12-03 аудит «адолатли ҳаққоний бўлсин»): деҳқон қаторида нарх ОШГАН ва
  /// ўзгариш кафолат муддати ичида — харидор кўрган (олдинги) нархда сотилади (сервер resolveSeenPrice ҳам текширади:
  /// фақат smPrevPrice ва муддат ичида). Арзонлашса — янги (арзон) нарх. → {productId: кўрилган нарх}.
  Map<String, int> honoredFarmerPrices(Map<String, ({int was, int now})> changed, {DateTime? now}) {
    final fd = access.farmerDirect;
    final out = <String, int>{};
    if (!fd.enabled || fd.priceGraceMin <= 0) return out;
    final t = now ?? DateTime.now();
    for (final e in changed.entries) {
      final o = offers[e.key];
      // Эга 2026-12-07: фақат шартномали деҳқон қатори (шартномасиз гуруч — оддий қатор, эски нарх кафолати йўқ).
      if (o == null || !isFarmerOffer(o, now: t) || e.value.now <= e.value.was) continue;
      final at = o.priceUpdatedAt;
      if (at == null || t.isBefore(at) || t.difference(at).inSeconds > fd.priceGraceMin * 60) continue;
      out[e.key] = e.value.was;
    }
    return out;
  }

  /// Харидор вилояти (эга 2026-12-03 аудит): сервер рухсати келмаса (тармоқ хатоси) — илова ҳудуди вилояти;
  /// аввал бўш қоларди ва БОШҚА вилоятлар таклифлари ҳам кўринарди.
  String get buyerRegionId => smBuyerRegionOf(access);

  /// Йўналиш ва категория расмлари таклифлар юкланаётганда диск кешига олдиндан тушади — экран
  /// чизилганда тайёр бўлади (CachedNetworkImage ўша DefaultCacheManager'дан ўқийди). Web — йўқ.
  void _warmCatalogImages(SmTaxonomy tx) {
    if (kIsWeb || !warmImages) return;
    // Сессияда бир марта; `getSingleFile` — дискда бор бўлса тармоққа чиқмайди (эга 2026-12-04: аввал `downloadFile`
    // ҳар очилишда ҳар расм учун HTTP юборарди ва кўринадиган расмлар навбатини банд қиларди).
    final urls = <String>{
      for (final d in tx.departments) if (d.imageUrl.isNotEmpty) d.imageUrl,
      for (final c in tx.categories) if (c.imageUrl.isNotEmpty) c.imageUrl,
    }..removeAll(_warmedImages);
    _warmedImages.addAll(urls);
    try {
      final cm = DefaultCacheManager();
      for (final u in urls) {
        unawaited(cm.getSingleFile(u).then((_) {}, onError: (Object e) {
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

  static final Set<String> _warmedImages = {};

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
      // «Гуруч — деҳқондан» (эга 2026-11-29): шартномали деҳқон таклифи — фақат сервер очган бўлса
      // (stage internal → админ/тестер; public → ҳамма). Ёпиқ бўлса каталогда кўринмайди. Эга 2026-12-07: шартномасиз
      // гуруч — оддий маҳсулот, ҳар доим кўринади (сервер оддий қатор деб сотади).
      if (!access.farmerDirect.enabled && isFarmerOffer(o)) continue;
      // Вилоят бўйича (эга 2026-12-03): бошқа вилоят ҳамкорининг таклифи кўринмайди (сервер буюртмада ҳам рад этади).
      if (!smOfferInBuyerRegion(o, buyerRegionId)) continue;
      if (o.visible) (by[o.groupId] ??= []).add(o);
    }
    offersByGroup = by;
  }

  /// Деҳқон буюртмасига тушадиган таклифми (сервер planFarmerOrder + contractedKeys билан бир хил белги). Эга 2026-12-07
  /// («гуруч ҳам оддий маҳсулот»): деҳқон гуруҳидаги ҳамкор таклифи ФАҚАТ кучдаги шартнома билан (smSeller нусхаси);
  /// шартномасиз — оддий таклиф (мавжуд %). Якуний қарор — серверда (шартнома ҳужжати транзакцияда ўқилади).
  bool isFarmerOffer(SmOffer? o, {DateTime? now}) =>
      o != null &&
      o.partnerKey.isNotEmpty &&
      access.farmerDirect.isFarmerGroup(o.groupId) &&
      o.isContracted(smTashkentDateKey(now ?? DateTime.now()));

  /// Гуруҳда кўринадиган шартномали деҳқон таклифи борми (деҳқон карусели, «Деҳқондан тўғридан-тўғри» ёзуви, гуруҳ
  /// экранининг деҳқон режими). Йўқ бўлса — гуруҳ оддий гуруҳ каби кўрсатилади (эга 2026-12-07).
  bool hasFarmerOffers(String groupId) => (offersByGroup[groupId] ?? const <SmOffer>[]).any((o) => isFarmerOffer(o));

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

  /// Сават ўзгариши — ягона манба орқали (2026-12-14; 7, 22-банд). Аввал бу ерда шу контроллер нусхаси БУТУНЛАЙ
  /// ёзиларди: устма-уст очилган иккинчи Супермаркет (ўз контроллери) қўшган маҳсулот ўчарди, у ерда буюртма қилинган
  /// қаторлар эса қайта тикланарди. Энди [change] энг охирги ёзувга қўлланади ([SmCartStore.update], орада `await`
  /// йўқ), бошқа очиқ контроллерлар [SmCartStore.revision] орқали янгиланади. Омбор ҳали юкланмаган ([load]гача;
  /// тестда [setCatalogForTest]) — аввалгидек шу нусхадан ва [SmCartStore.save].
  void _setCart(SmCart Function(SmCart current) change) {
    SmCart? shared;
    _writing = true;
    try {
      shared = _store.update(change);
    } finally {
      _writing = false;
    }
    final next = shared ?? change(cart);
    _showCart(next);
    if (shared == null) unawaited(_store.save(next));
  }

  /// [_setCart] ўз ёзувини ўзи кўрсатади — [SmCartStore.revision] хабари шу контроллерда иккинчи марта чизмасин.
  bool _writing = false;

  /// Саватни бошқа контроллер ўзгартирди — нусха манбадан. Омбор ҳали юкланмаган — ҳеч нарса ([load] охиргисини олади).
  void _onSharedCartChanged() {
    if (_disposed || _writing) return;
    final next = _store.peek();
    if (next != null) _showCart(next);
  }

  void _showCart(SmCart next) {
    cart = next;
    if (next.isEmpty) _cartOrigin = smOriginCatalog;
    _notify();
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
    _setCart((c) => c.add(productId, qtyMilli));
  }

  void setQty(String productId, int qtyMilli) => _setCart((c) => c.setQty(productId, qtyMilli));
  void removeLine(String productId) => _setCart((c) => c.remove(productId));
  void replaceOffer(String oldId, String newId, int qtyMilli) => _setCart((c) => c.replaceOffer(oldId, newId, qtyMilli));
  void clearCart() => _setCart((_) => SmCart.empty);

  /// Буюртма муваффақиятли — саватдан фақат юборилган миқдорлар айирилади ([SmCart.minus]; 2026-12-14). Аввал бутун
  /// сават тозаланарди: буюртма жавоби кутилаётганда устма-уст очилган бошқа Супермаркетда қўшилгани ҳам ўчарди.
  void removeOrdered(SmCart ordered) => _setCart((c) => c.minus(ordered));

  /// Бир неча қаторни БИТТА ёзувда саватга қўшиш (ҳафталик сават / қайта буюртма). ФАҚАТ сават —
  /// буюртма бермайди, сервер чақирилмайди.
  void addLines(Iterable<SmCartLine> lines, {String origin = smOriginCatalog}) {
    final list = lines.toList(growable: false);
    _setLines((c) {
      var next = c;
      for (final l in list) {
        next = next.add(l.productId, l.qtyMilli);
      }
      return next;
    }, origin);
  }

  /// Саватчадан расмийлаштириш (эга 2026-11-28): ҳар таклиф миқдори саватчадагига ТЕНГ қилиб қўйилади
  /// (қўшилмайди) — «Расмийлаштириш» қайта босилса ҳам икки баробар бўлмайди. Бошқа сават қаторлари қолади.
  void putLines(Iterable<SmCartLine> lines, {String origin = smOriginCatalog}) {
    final list = lines.toList(growable: false);
    _setLines((c) {
      var next = c;
      for (final l in list) {
        next = next.qtyOf(l.productId) > 0 ? next.setQty(l.productId, l.qtyMilli) : next.add(l.productId, l.qtyMilli);
      }
      return next;
    }, origin);
  }

  /// Ҳеч нарса ўзгармаса — ёзилмайди ва манба белгиланмайди (аввалги қоида); ўзгарса — битта ёзув ([_setCart]).
  void _setLines(SmCart Function(SmCart current) apply, String origin) {
    if (identical(apply(cart), cart)) return;
    _noteOrigin(origin);
    _setCart(apply);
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
