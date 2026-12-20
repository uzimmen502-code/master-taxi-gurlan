import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/relative_location.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../services/location_service.dart';
import '../../deal_chat/open_deal_chat.dart';
import '../../supermarket/data/sm_price_index_repository.dart';
import '../../supermarket/data/supermarket_repository.dart' show SupermarketAccessCache, smTaxonomyCachedOrLoad;
import '../../supermarket/domain/sm_price_index.dart';
import '../../supermarket/domain/sm_qty.dart' show smFormatQty;
import '../../supermarket/screens/sm_food_city_screen.dart' show openFoodCity;
import '../../supermarket/screens/supermarket_home_screen.dart' show openSupermarketWith;
import '../../supermarket/supermarket_controller.dart' show smBuyerRegionOf;
import '../../tv_market/domain/price_unit.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/screens/tv_shop_item_detail_screen.dart';
import '../../wholesale/models/wholesale_product.dart';
import '../../wholesale/screens/wholesale_product_detail_screen.dart';
import '../models/price_offer.dart';
import '../services/assistant_service.dart';
import '../floating/ava_bubble_controller.dart' show AvaBubbleScope;
import '../floating/ava_price_tools.dart' show AvaPriceNamesCache;

/// Сервердан келган хато коди → фойдаланувчи матни калити (ички кодлар кўрсатилмайди, 25-қоида).
String priceSearchErrorKey(String code) => switch (code) {
      'price_search_limit' => 'ps_err_limit',
      'location_required' => 'ps_err_location',
      'query_too_short' => 'ps_err_query',
      'price_search_off' => 'ps_err_off',
      _ => 'ps_err_generic',
    };

/// «Охирги қидирувлар» сони (эга 2026-12-18).
const kPriceSearchRecentMax = 6;

/// «Кўп қидириладиганлар» сони.
const kPriceSearchPopularMax = 6;

/// Янги сўров рўйхат бошига (энг янгиси биринчи), такрори (ҳарф катталигидан қатъи назар) олиб ташланади, энг кўпи
/// [kPriceSearchRecentMax] та. Бўш ва 2 белгидан қисқа сўров қўшилмайди (соф — тест учун).
List<String> priceSearchRecentAdd(List<String> list, String query) {
  final t = query.trim();
  final clean = [for (final x in list) if (x.trim().isNotEmpty) x.trim()];
  if (t.length < 2) return clean.take(kPriceSearchRecentMax).toList();
  final k = t.toLowerCase();
  return [t, for (final x in clean) if (x.toLowerCase() != k) x].take(kPriceSearchRecentMax).toList();
}

/// «Охирги қидирувлар» — ФАҚАТ шу қурилмада (SharedPreferences), серверга юборилмайди (эга 2026-12-18). Ҳар ўқиш/ёзиш
/// try/catch: хотира ишламаса — бўш рўйхат, экран ишлайверади.
class PriceSearchRecentStore {
  PriceSearchRecentStore({Future<SharedPreferences> Function()? prefs}) : _prefs = prefs ?? SharedPreferences.getInstance;

  static const key = 'ps_recent_queries_v1';
  final Future<SharedPreferences> Function() _prefs;

  Future<List<String>> load() async {
    try {
      return priceSearchRecentAdd((await _prefs()).getStringList(key) ?? const [], '');
    } catch (e) {
      debugPrint('[PriceSearch] RECENT_READ_FAILED: $e');
      return const [];
    }
  }

  /// Сўровни қўшади ва янги рўйхатни қайтаради.
  Future<List<String>> add(String query) async {
    try {
      final p = await _prefs();
      final next = priceSearchRecentAdd(p.getStringList(key) ?? const [], query);
      await p.setStringList(key, next);
      return next;
    } catch (e) {
      debugPrint('[PriceSearch] RECENT_WRITE_FAILED: $e');
      return load();
    }
  }
}

/// «Кўп қидириладиганлар» (эга 2026-12-18) — маълумотга асосланган, ўйлаб топилмаган: харидор вилояти нарх
/// индексида (`sm_price_index/{region}`, барча навлар қатори `v == ''`) таклифлари энг кўп [limit] та Супермаркет гуруҳи.
/// Бир гуруҳнинг бир нечта бирлик қатори — сонлари қўшилади; тенгда гуруҳ id (барқарор). [named] — номи бор гуруҳлар
/// (номсизи лимитдан ОЛДИН ташланади). Соф — тест учун.
List<String> priceSearchPopularGroups(SmPriceIndex? index,
    {int limit = kPriceSearchPopularMax, bool Function(String groupId)? named}) {
  if (index == null) return const [];
  final counts = <String, int>{};
  for (final r in index.rows) {
    if (r.varietyId.isNotEmpty) continue;
    if (named != null && !named(r.groupId)) continue;
    counts[r.groupId] = (counts[r.groupId] ?? 0) + r.count;
  }
  final ids = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
  return ids.take(limit).toList();
}

/// Сукут юкловчи: Супермаркет очиқ бўлса — харидорнинг хизмат вилояти (Супермаркет рухсатидаги, бўлмаса илова
/// ҳудуди — [smBuyerRegionOf]) индексидан гуруҳ номлари (илова тилида). 1 ҳужжат ўқиш + кешдаги таксономия; эски
/// индекс ([SmPriceIndex.isFreshAt]) ёки хато — бўш (қатор яширилади).
Future<List<String>> priceSearchPopularLoad(String lang) async {
  try {
    if (!ServiceConfigHolder.isOpenable('supermarket')) return const [];
    final region = smBuyerRegionOf(SupermarketAccessCache.peekStale());
    if (region.isEmpty) return const [];
    final idx = await smPriceIndexOrNull(() => FirebaseSmPriceIndexApi.shared.loadRegion(region), 'region');
    if (idx == null || !idx.isFreshAt(DateTime.now())) return const [];
    final tax = await AvaPriceNamesCache.taxonomy(smTaxonomyCachedOrLoad);
    if (tax == null) return const [];
    String nameOf(String g) => tax.group(g)?.name(lang).trim() ?? '';
    return [for (final g in priceSearchPopularGroups(idx, named: (g) => nameOf(g).isNotEmpty)) nameOf(g)];
  } catch (e) {
    debugPrint('[PriceSearch] POPULAR_LOAD_FAILED: $e');
    return const [];
  }
}

/// «Қаердан олсам арзон?» (эга 2026-11-17, номи 2026-12-18). Матн → AVA бозорларидаги таклифлар (чакана + улгуржи)
/// ва AVA Супермаркет (эга 2026-12-18), жами (маҳсулот + етказиш) бўйича тартибланган — ҳисоб ФАҚАТ серверда. Ички
/// тушунчалар (зона, LEG) кўрсатилмайди (45-қоида). Буюртма — таклиф тафсилотидаги мавжуд оқим орқали (Супермаркет —
/// Супермаркетнинг ўз таклиф саҳифаси ва саватидан). Очилганда қидирув майдони фокусда (клавиатура чиқади); остида
/// «Охирги қидирувлар» ва «Кўп қидириладиганлар» тугмачалари.
class PriceSearchScreen extends StatefulWidget {
  const PriceSearchScreen({
    super.key,
    required this.phone,
    this.service,
    this.onPlusRequired,
    this.coords,
    this.area,
    this.initialQuery,
    this.recent,
    this.popular,
    this.openSupermarketOffer,
    this.supermarketOpen,
    this.openSupermarket,
    this.openFoodCityFn,
  });

  /// Тест учун: `supermarket` модул дарвозаси (сукут — [ServiceConfigHolder.isOpenable]); ёпиқ бўлса тепадаги
  /// Супермаркет изоҳи ва тугмаси кўрсатилмайди.
  final bool Function()? supermarketOpen;

  /// Тест учун: [Супермаркетга ўтиш] (сукут — [openSupermarketWith], мавжуд очиш оқими).
  final Future<void> Function(NavigatorState nav)? openSupermarket;

  /// Тест учун: [FOOD City'га ўтиш] (сукут — [openFoodCity], бош саҳифа FOOD City карточкасининг ўша оқими; дарвоза —
  /// ўша `supermarket` модули).
  final Future<void> Function(NavigatorState nav)? openFoodCityFn;

  /// Тест учун: охирги қидирувлар хотираси (сукут — SharedPreferences).
  final PriceSearchRecentStore? recent;

  /// Тест учун: «Кўп қидириладиганлар» номлари (сукут — [priceSearchPopularLoad]).
  final Future<List<String>> Function(String lang)? popular;

  /// Тест учун: Супермаркет таклифини очиш (сукут — [openSupermarketWith] гуруҳ + таклиф тафсилоти).
  final Future<void> Function(NavigatorState nav, PriceOffer offer)? openSupermarketOffer;

  final String phone;
  final AssistantService? service;

  /// Сервер `plus_required` — Plus варақасини очиш (чат экрани беради).
  final Future<void> Function()? onPlusRequired;

  /// Тест учун: координата манбаи (бўлмаса — рухсат бўлса GPS, диалогсиз).
  final Future<({double lat, double lng})?> Function()? coords;

  /// Тест учун: харидор ҳудуди (бўлмаса [GeoContext.active]).
  final ({String districtId, String regionId}) Function()? area;
  final String? initialQuery;

  @override
  State<PriceSearchScreen> createState() => _PriceSearchScreenState();
}

class _PriceSearchScreenState extends State<PriceSearchScreen> {
  late final AssistantService _service = widget.service ?? AssistantService();
  late final TextEditingController _ctrl = TextEditingController(text: widget.initialQuery ?? '');
  late final PriceSearchRecentStore _recentStore = widget.recent ?? PriceSearchRecentStore();
  bool _busy = false;
  String? _errorKey;
  PriceSearchResult? _result;
  List<String> _recent = const [];
  List<String> _popular = const [];
  bool _chipsStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_chipsStarted) return;
    _chipsStarted = true;
    // Тугмачалар экран очилганда БИР марта (37-банд: 1 ҳужжат + кешдаги таксономия; ҳар чизишда эмас).
    _recentStore.load().then((v) {
      if (mounted) setState(() => _recent = v);
    });
    (widget.popular ?? priceSearchPopularLoad)(context.contentLang).then((v) {
      if (mounted) setState(() => _popular = v);
    }, onError: (Object e) => debugPrint('[PriceSearch] POPULAR_FAILED: $e'));
  }

  /// Тугмача босилди — майдонга ёзилади ва қидирилади.
  void _searchFor(String q) {
    if (_busy) return;
    _ctrl.text = q;
    _ctrl.selection = TextSelection.collapsed(offset: q.length);
    _search();
  }

  ({String districtId, String regionId}) get _area {
    if (widget.area != null) return widget.area!();
    final a = GeoContext.active;
    return (districtId: a.districtId, regionId: a.regionId);
  }

  Future<({double lat, double lng})?> _coords() async {
    if (widget.coords != null) return widget.coords!();
    final c = await const LocationService().getCoordsIfAllowed();
    return c == null ? null : (lat: c.lat, lng: c.lng);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (_busy) return;
    if (q.length < 2) return setState(() => _errorKey = 'ps_err_query');
    final area = _area;
    if (area.districtId.trim().isEmpty) return setState(() => _errorKey = 'ps_err_location');
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    // Охирги қидирувлар — фақат қурилмада (серверга юборилмайди).
    _recentStore.add(q).then((v) {
      if (mounted) setState(() => _recent = v);
    });
    try {
      final c = await _coords();
      final r = await _service.priceSearch(query: q, districtId: area.districtId, lat: c?.lat, lng: c?.lng);
      if (!mounted) return;
      setState(() => _result = r);
    } on AssistantException catch (e) {
      if (!mounted) return;
      if (e.isPlusRequired) {
        setState(() => _busy = false);
        await widget.onPlusRequired?.call();
        return;
      }
      setState(() => _errorKey = priceSearchErrorKey(e.code));
    } catch (_) {
      if (mounted) setState(() => _errorKey = 'ps_err_generic');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(PriceOffer o) async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final gone = context.tr('ps_err_gone');
    if (o.supermarket) {
      // AVA Супермаркет (эга 2026-12-18): Супермаркетнинг ЎЗ таклиф саҳифаси (гуруҳ ичида) — саватга ўша ердан;
      // нарх, қолдиқ ва вилоят қоидаси Супермаркет каталогидан (сервер буюртмада яна текширади).
      if (o.smGroupId.isEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(gone)));
        return;
      }
      await (widget.openSupermarketOffer ??
          (n, x) => openSupermarketWith(n, initialGroupId: x.smGroupId, initialOfferId: x.id))(nav, o);
      return;
    }
    try {
      final snap = await FirebaseFirestore.instance.collection(o.source).doc(o.id).get();
      final d = snap.data();
      if (d == null) {
        messenger.showSnackBar(SnackBar(content: Text(gone)));
        return;
      }
      final Widget page = o.wholesale
          ? WholesaleProductDetailScreen(product: WholesaleProduct.fromMap(o.id, d))
          : TvShopItemDetailScreen(item: TvShopItem.fromMap(o.id, d), showShopButton: true, source: 'price_search');
      await nav.push(MaterialPageRoute<void>(builder: (_) => page));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(gone)));
    }
  }

  Future<void> _write(PriceOffer o) => openDealChatFlow(
        context,
        productId: o.id,
        myUid: canonicalPhoneId(widget.phone),
        source: o.wholesale ? DealChatSource.wholesale : DealChatSource.shopItem,
      );

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final me = canonicalPhoneId(widget.phone);
    return AvaBubbleScope(hidden: true, child: Scaffold(
      appBar: AppBar(title: Text(context.tr('ps_title'))),
      body: Column(
        children: [
          // Тепада изоҳ + [Супермаркетга ўтиш] (эга 2026-12-20, батч 153 2-банд); модул ёпиқ ҳудудда — кўрсатилмайди.
          if ((widget.supermarketOpen ?? () => ServiceConfigHolder.isOpenable('supermarket'))()) _smNote(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('ps_query'),
                    controller: _ctrl,
                    // Эга 2026-12-18: экран очилганда майдон фокусда — клавиатура дарҳол чиқади.
                    autofocus: true,
                    enabled: !_busy,
                    maxLength: 100,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      hintText: context.tr('ps_hint'),
                      counterText: '',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('ps_go'),
                  onPressed: _busy ? null : _search,
                  child: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(context.tr('ps_search')),
                ),
              ],
            ),
          ),
          // Тезкор тугмачалар (эга 2026-12-18): бўш қатор кўрсатилмайди.
          if (_recent.isNotEmpty) _chips(context, 'ps_recent', _recent, const ValueKey('ps_recent_chips')),
          if (_popular.isNotEmpty) _chips(context, 'ps_popular', _popular, const ValueKey('ps_popular_chips')),
          if (_errorKey != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(context.tr(_errorKey!), key: const ValueKey('ps_error'), style: TextStyle(color: Colors.red.shade700)),
            ),
          Expanded(
            child: r == null
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(context.tr('ps_intro'), textAlign: TextAlign.center, style: TextStyle(color: context.ava.ink2)),
                  )
                : r.offers.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(context.tr('ps_empty'), key: const ValueKey('ps_empty'), textAlign: TextAlign.center),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                        itemCount: r.offers.length + (r.partial ? 1 : 0),
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          if (r.partial && i == 0) {
                            return Text(context.tr('ps_partial'), key: const ValueKey('ps_partial'), style: TextStyle(color: context.ava.ink2, fontSize: 12.5));
                          }
                          final o = r.offers[i - (r.partial ? 1 : 0)];
                          return PriceOfferTile(
                            offer: o,
                            area: _area,
                            // Супермаркет — сотувчига ёзиш йўқ (ҳамкор кўрсатилмайди, эга 2026-12-18).
                            showWrite: !o.supermarket && dealChatShowWrite(myUid: me, ownerPhone: o.ownerPhone),
                            onOpen: () => _open(o),
                            onWrite: () => _write(o),
                          );
                        },
                      ),
          ),
        ],
      ),
    ));
  }

  /// «Нега арзон?» очилганми (эга матнининг «Сабаби: …» қисми; ихчамлик учун сукут — ёпиқ).
  bool _smWhyOpen = false;

  /// Супермаркет ва FOOD City изоҳи (эга матни, 2026-12-20) ва иккита тугма — мавжуд очиш оқимлари
  /// ([openSupermarketWith], [openFoodCity]). Иккаласининг дарвозаси — `supermarket` модули (FOOD City — Супермаркет
  /// ичидаги «Озиқ-овқат» йўналиши; бош саҳифа карточкаси ҳам шу дарвоза билан). Ихчам: асосий гап доим, «Сабаби: …» —
  /// «Нега арзон?» босилса; иккала тугма бир қаторда (катта шрифтда матни тугма ичида 2 қатор); баландлиги экраннинг 40 % идан
  /// ошмайди (ичида айланади — клавиатура очиқ бўлса ҳам қидирув майдони сиғади).
  Widget _smNote(BuildContext context) {
    final c = context.ava;
    // Иккала тугма бир қаторда, тенг энда (матн катталашса — тугма ичида 2 қаторга ўтади).
    final style = TextButton.styleFrom(
      backgroundColor: c.surface,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      minimumSize: const Size(0, 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
    );
    Widget go(String key, String label, Future<void> Function(NavigatorState nav) open) => Expanded(
          child: TextButton(
            key: ValueKey(key),
            style: style,
            onPressed: () => open(Navigator.of(context)),
            child: Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        );
    final text = TextStyle(fontSize: 13, height: 1.35, color: c.ink);
    return Container(
      key: const ValueKey('ps_sm_note'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
      decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(14)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(text: context.tr('ps_sm_note')),
                if (_smWhyOpen) TextSpan(text: ' ${context.tr('ps_sm_why')}'),
              ]),
              key: const ValueKey('ps_sm_text'),
              style: text,
            ),
            if (!_smWhyOpen)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: InkWell(
                  key: const ValueKey('ps_sm_why_btn'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _smWhyOpen = true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      context.tr('ps_sm_why_btn'),
                      style: text.copyWith(fontWeight: FontWeight.w700, decoration: TextDecoration.underline),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                go('ps_sm_go', context.tr('ps_sm_go'), widget.openSupermarket ?? (n) => openSupermarketWith(n)),
                const SizedBox(width: 8),
                go('ps_fc_go', context.tr('ps_fc_go'), widget.openFoodCityFn ?? (n) => openFoodCity(n)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Сарлавҳа ва горизонтал тугмачалар қатори; босилса — шу сўз билан қидирув.
  Widget _chips(BuildContext context, String titleKey, List<String> items, Key key) => Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(16, 6, 0, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr(titleKey), style: TextStyle(fontSize: 12.5, color: context.ava.ink2)),
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 16),
              child: Row(children: [
                for (final (i, q) in items.indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      key: ValueKey('${titleKey}_$i'),
                      label: Text(q),
                      onPressed: _busy ? null : () => _searchFor(q),
                    ),
                  ),
              ]),
            ),
          ],
        ),
      );
}

/// Етказиш устуни матни (соф — тестланади). Супермаркет: ҳақи сервер бермаса — «буюртмада» (саватдаги жамига қараб
/// ҳисобланади, ўйлаб топилмайди).
String priceOfferDeliveryText(String Function(String) tr, String Function(String, Map<String, String>) trMsg, PriceOffer o) {
  final fee = o.delivery.fee;
  if (fee == null) return tr(o.supermarket ? 'ps_delivery_at_order' : 'ps_delivery_none');
  if (o.delivery.fromPrice) return trMsg('ps_amount_from', {'amount': formatPrice(fee)});
  return formatMoney(fee);
}

/// Супермаркет таклифи бирлиги (`sm_unit_<id>`); номаълум — ''.
String priceOfferSmUnit(String Function(String) tr, String unit) {
  if (unit.isEmpty) return '';
  final k = 'sm_unit_$unit';
  final t = tr(k);
  return t == k ? '' : t;
}

class PriceOfferTile extends StatelessWidget {
  const PriceOfferTile({
    super.key,
    required this.offer,
    required this.area,
    required this.showWrite,
    required this.onOpen,
    required this.onWrite,
  });

  final PriceOffer offer;
  final ({String districtId, String regionId}) area;
  final bool showWrite;
  final VoidCallback onOpen;
  final VoidCallback onWrite;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final o = offer;
    String trMsg(String k, Map<String, String> p) => context.trMsg(k, params: p);
    // Супермаркет (эга 2026-12-18): ҳамкор ва унинг жойи кўрсатилмайди — фақат «AVA Супермаркет» белгиси.
    final place = o.supermarket
        ? ''
        : relativeLocationLabel(
            itemDistrictId: o.sellerDistrictId,
            itemRegionId: o.sellerRegionId,
            userDistrictId: area.districtId,
            userRegionId: area.regionId,
            lang: context.contentLang,
          );
    final smUnit = o.supermarket ? priceOfferSmUnit(context.tr, o.unit) : '';
    final unitPrice = o.unitPrice;
    final unitText = o.supermarket
        ? [
            if (smUnit.isNotEmpty) ' / $smUnit',
            // Қадоқ ва ҳ.к. — солиштириш учун 1 кг/л/дона нархи ҳам (сервер ҳисоби).
            if (unitPrice != null && unitPrice.unit != o.unit && priceOfferSmUnit(context.tr, unitPrice.unit).isNotEmpty)
              ' (≈ ${formatMoney(unitPrice.price)} / ${priceOfferSmUnit(context.tr, unitPrice.unit)})',
          ].join()
        : o.wholesale
            ? (o.unit.isEmpty ? '' : ' / ${o.unit}')
            : (PriceUnit.fromWire(o.priceUnit) == PriceUnit.fixed ? '' : ' / ${context.tr(PriceUnit.fromWire(o.priceUnit).labelKey)}');
    final qm = o.qtyMilli;
    final rows = <Widget>[
      _row(context, context.tr('ps_price'),
          '${o.priceFrom ? trMsg('ps_amount_from', {'amount': formatPrice(o.price)}) : formatMoney(o.price)}$unitText'),
      // Супермаркет: энг кам миқдор (`qtyMilli`, 0,5 кг ҳам) ва унинг маҳсулот нархи — сервер ҳисоби.
      if (o.supermarket && qm != null)
        _row(context, context.tr('ps_sm_qty'), '${smFormatQty(qm)} $smUnit · ${formatMoney(o.goodsTotal)}'.replaceAll('  ', ' '),
            key: ValueKey('ps_sm_qty_${o.id}')),
      if (o.wholesale && (o.moq ?? 1) > 1)
        _row(context, context.tr('ps_goods_for_moq'), '${formatMoney(o.goodsTotal)} · ${trMsg('ps_moq', {'qty': '${o.moq}', 'unit': o.unit})}'),
      _row(context, context.tr('delivery'), priceOfferDeliveryText(context.tr, trMsg, o), key: ValueKey('ps_delivery_${o.id}')),
      if (o.delivery.fee != null && o.delivery.fromPrice)
        Text(context.tr('ps_weight_note'), style: TextStyle(fontSize: 11.5, color: c.ink2)),
      if (o.delivery.fee == null && o.delivery.reason == PriceDeliveryReason.buyerLocationMissing)
        Text(context.tr('ps_need_location'), style: TextStyle(fontSize: 11.5, color: c.ink2)),
      const Divider(height: 10),
      _row(
        context,
        context.tr('total'),
        o.total == null
            ? '—'
            : (o.totalFrom ? trMsg('ps_amount_from', {'amount': formatPrice(o.total!)}) : formatMoney(o.total!)),
        bold: true,
        key: ValueKey('ps_total_${o.id}'),
      ),
    ];
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: ValueKey('ps_offer_${o.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: c.line)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: o.photoUrl.isEmpty
                          ? ColoredBox(color: c.chip, child: const Icon(Icons.image_outlined))
                          : CachedNetworkImage(imageUrl: o.photoUrl, fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => ColoredBox(color: c.chip, child: const Icon(Icons.broken_image_outlined))),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          _badge(
                            context,
                            context.tr(o.supermarket
                                ? 'ps_badge_supermarket'
                                : (o.wholesale ? 'ps_badge_wholesale' : 'ps_badge_retail')),
                            o.wholesale || o.supermarket ? c.brandSoft : c.chip,
                            key: ValueKey('ps_badge_${o.id}'),
                          ),
                          if (o.sponsored) _badge(context, context.tr('ps_sponsored'), c.chip),
                        ]),
                        const SizedBox(height: 4),
                        Text(o.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        if (!o.supermarket) ...[
                          const SizedBox(height: 2),
                          Text(
                            [if (o.sellerName.isNotEmpty) o.sellerName, if (place.isNotEmpty) place].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.ink2),
                          ),
                        ],
                        if (o.packLabel.isNotEmpty)
                          Text(trMsg('ps_pack', {'label': o.packLabel}), style: TextStyle(fontSize: 12, color: c.ink2)),
                        if (o.listedAt != null)
                          Text(trMsg('ps_listed', {'date': formatDateShort(o.listedAt)}), style: TextStyle(fontSize: 11.5, color: c.ink2)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...rows,
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: ValueKey('ps_open_${o.id}'),
                      onPressed: onOpen,
                      child: Text(context.tr('ps_open')),
                    ),
                  ),
                  if (showWrite) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        key: ValueKey('ps_write_${o.id}'),
                        onPressed: onWrite,
                        child: Text(context.tr('ps_write')),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value, {bool bold = false, Key? key}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Row(
          children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: context.ava.ink2))),
            Text(value, key: key, style: TextStyle(fontSize: bold ? 15 : 13, fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
          ],
        ),
      );

  Widget _badge(BuildContext context, String text, Color bg, {Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: context.ava.ink)),
      );
}
