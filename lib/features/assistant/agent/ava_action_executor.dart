import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/intercity_bookings_repository.dart';
import '../../../repositories/realty_repository.dart';
import '../../demand_offer/data/demand_repository.dart';
import '../../home/home_module_gate.dart';
import '../../realty/widgets/realty_feedback.dart' show realtyErrorText;
import '../../restaurants/data/restaurants_repository.dart';
import '../../restaurants/domain/restaurant_models.dart';
import '../../restaurants/domain/restaurants_access.dart' show kRestaurantsModuleId;
import '../../restaurants/widgets/restaurant_cart_actions.dart';
import '../../restaurants/widgets/restaurant_checkout_sheet.dart' show restaurantsErrorText;
import '../../supermarket/data/supermarket_repository.dart';
import '../../supermarket/domain/sm_access.dart' show smServerMessage;
import '../../supermarket/domain/sm_cart.dart';
import '../../supermarket/domain/sm_holiday.dart';
import '../../supermarket/domain/sm_list.dart';
import '../../supermarket/domain/sm_qty.dart' show smToMilli;
import '../../supermarket/supermarket_controller.dart';
import '../../wholesale/models/wholesale_product.dart';
import 'ava_action_backend.dart';
import 'ava_action_payload.dart';
import 'ava_agent_runtime.dart';
import 'ava_ai_contract.dart';

export 'ava_action_backend.dart' show AvaExecBackend, AvaExecProfile, AvaPrefillHooks, FirebaseAvaExecBackend;

/// `price_changed`дан кейин янги нарх билан қайта тасдиқлаш сони (нарх яна ўзгарса — шунча; кейин хато).
const int kAvaMaxPriceReconfirms = 2;

final RegExp _refIdRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// `assistantCardResult.refId` қолипи (шартнома §1) — мос келмаса юборилмайди.
String? _ref(String? id) => id != null && _refIdRe.hasMatch(id) ? id : null;

/// Карточка амалларини бажарувчи (шартнома v1 §4, эга 2026-12-15).
///
/// * prefill (L3) — мавжуд сават/шакл тўлдирилади ва МАВЖУД checkout очилади; манзил, вақт, тўлов ва нарх ҳимояси
///   ўша экранда (янги пул интерфейси йўқ). Натижа: буюртма берилди — `ok` (ID маълум бўлса `refId` + `order.*`),
///   фойдаланувчи қайтди — [AvaActionResult.cancelled].
/// * call (L4) — карточкадаги «Тасдиқлайман» босилиши ТАСДИҚНИНГ ЎЗИ: мавжуд репозиторий методи (ўша callable, ўша
///   регион) карточка `idemKey`и билан чақирилади. Юклама — фақат [avaSanitizePayload] оқ рўйхати; шахс майдонлари
///   фойдаланувчи профилидан.
///
/// Бир карточка бир вақтда бир марта: такрор босиш ўша жараённинг натижасини кутади ([run]).
/// Хато: фойдаланувчига мавжуд хабар жадвалидан матн (SnackBar), натижада — ички `errorCode` (25-банд).
class AvaActionExecutor implements AvaActionExecutorApi {
  AvaActionExecutor({AvaExecBackend? backend, AvaPrefillHooks? prefill, DateTime Function()? clock})
      : _backendArg = backend,
        _prefillArg = prefill,
        _clock = clock ?? DateTime.now;

  final AvaExecBackend? _backendArg;
  final AvaPrefillHooks? _prefillArg;
  final DateTime Function() _clock;

  // Ленивый: конструктор Firebase'га тегмайди ([AvaAgentRuntime.executor] — статик майдон).
  late final AvaExecBackend _backend = _backendArg ?? FirebaseAvaExecBackend();
  late final AvaPrefillHooks _prefill = _prefillArg ?? AvaPrefillHooks();

  /// Бажарилаётган амаллар (калит — карточка `idemKey`и). Статик: бир нечта нусха бўлса ҳам икки марта бажарилмайди.
  static final Map<String, Future<AvaActionResult>> _inFlight = {};

  @visibleForTesting
  static int get inFlightCount => _inFlight.length;

  @override
  bool canHandle(AvaCardAction action) {
    if (!action.isKnown) return false;
    if (kAvaIdemRequiredActions.contains(action.id) && !avaIdemKeyValid(action.idemKey)) return false;
    return avaSanitizePayload(action.id, action.payload) != null;
  }

  @override
  Future<AvaActionResult> run(BuildContext context, AvaCardRef ref, AvaCardAction action) {
    final lock = action.idemKey.isNotEmpty
        ? action.idemKey
        : '${ref.conversationId}/${ref.messageId}/${ref.cardId}/${ref.rowId ?? ''}';
    final running = _inFlight[lock];
    if (running != null) return running;
    final f = _guarded(context, ref, action);
    _inFlight[lock] = f;
    unawaited(f.whenComplete(() => _inFlight.remove(lock)));
    return f;
  }

  Future<AvaActionResult> _guarded(BuildContext context, AvaCardRef ref, AvaCardAction action) async {
    final sw = Stopwatch()..start();
    AvaActionResult r;
    try {
      final p = canHandle(action) ? avaSanitizePayload(action.id, action.payload) : null;
      r = p == null ? const AvaActionResult(ok: false, errorCode: 'INVALID_ACTION') : await _dispatch(context, action, p);
    } catch (e) {
      debugPrint('[AvaExec] ${action.id} AI_ACTION_UNEXPECTED: ${e.runtimeType}');
      r = context.mounted ? _failWith(context, 'UNEXPECTED', (c) => c.tr('error_generic')) : _codeOnly('UNEXPECTED');
    }
    _log(ref, action, r, sw.elapsedMilliseconds);
    return r;
  }

  Future<AvaActionResult> _dispatch(BuildContext context, AvaCardAction a, Map<String, dynamic> p) =>
      switch (a.id) {
        'sm.checkout' => _smCheckout(context, p),
        'holiday.checkout' => _holidayCheckout(context, p),
        'restaurant.checkout' => _restaurantCheckout(context, p),
        'wholesale.checkout' => _wholesaleCheckout(context, p),
        'intercity.book' => _intercityBook(context, a, p),
        'restaurant.book' => _restaurantBook(context, a, p),
        'demand.create' => _demandCreate(context, a, p),
        'sm.waitlist' => _smWaitlist(context, p),
        'realty.alert' => _realtyAlert(context, a, p),
        'sm.list_save' => _smListSave(context, a, p),
        'order.cancel' => _orderCancel(context, p),
        'intercity.cancel' => _intercityCancel(context, p),
        'restaurant.cancel' => _restaurantCancel(context, p),
        _ => Future.value(const AvaActionResult(ok: false, errorCode: 'INVALID_ACTION')),
      };

  // ─── Хабар ва журнал ──────────────────────────────────────────────

  /// Хато: фойдаланувчига матн (SnackBar), натижада — ички код. Async оралиқдан кейин чақирувчи аввал
  /// `context.mounted`ни текширади (бўлмаса — [_codeOnly]).
  AvaActionResult _failWith(BuildContext context, String code, String Function(BuildContext c) message) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message(context))));
    }
    return _codeOnly(code);
  }

  /// Контекст йўқ (фойдаланувчи чатдан чиқиб кетган) — хабарсиз, фақат код. Код кўринишида бўлмаган қиймат
  /// (масалан, сервернинг эркин матни) карточкага ва журналга ёзилмайди — `SERVER_ERROR`.
  static AvaActionResult _codeOnly(String code) => AvaActionResult(
        ok: false,
        errorCode: code.isEmpty ? 'UNKNOWN' : (_errorCodeRe.hasMatch(code) ? code : 'SERVER_ERROR'),
      );

  static final RegExp _errorCodeRe = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');

  /// Тузилмали журнал (24-банд): ID'лар ва натижа; телефон/манзил/refId йўқ (refId'да телефон бўлиши мумкин).
  void _log(AvaCardRef ref, AvaCardAction a, AvaActionResult r, int ms) {
    debugPrint('[AvaExec] ${jsonEncode({
      'module': 'assistant',
      'action': 'card_action',
      'actionId': a.id,
      'cardId': ref.cardId,
      if (ref.rowId != null) 'rowId': ref.rowId,
      'result': r.ok ? 'done' : (r.cancelled ? 'cancelled' : 'failed'),
      if (r.errorCode != null) 'errorCode': r.errorCode,
      'durationMs': ms,
    })}');
  }

  /// Callable хатосининг ички коди: `details.code` → код кўринишидаги `message` → gRPC код.
  static String _fnCode(Object e) {
    if (e is FirebaseFunctionsException) {
      final d = e.details;
      if (d is Map && d['code'] is String) return d['code'] as String;
      final m = (e.message ?? '').trim();
      if (RegExp(r'^[A-Za-z_]{3,64}$').hasMatch(m)) return m;
      return e.code;
    }
    return 'UNKNOWN';
  }

  // ─── prefill (L3) ─────────────────────────────────────────────────

  /// Супермаркет: мавжуд контроллер (сават қурилмада — [SmCartStore]) → қаторлар ТЕНГ қилиб қўйилади
  /// ([SupermarketController.putLines], саватчадан расмийлаштириш билан бир хил) → мавжуд [SmCheckoutScreen].
  Future<AvaActionResult> _smCheckout(BuildContext context, Map<String, dynamic> p) async {
    final c = _prefill.smController();
    await c.load();
    if (!context.mounted) return const AvaActionResult.cancelled();
    final err = c.loadErrorKey;
    if (err != null) return _failWith(context, 'LOAD_FAILED', (x) => x.tr(err));
    c.putLines([
      for (final it in p['items'] as List) SmCartLine(it['productId'] as String, it['qtyMilli'] as int),
    ], origin: smOriginAi);
    return _openSmCheckout(context, c, null);
  }

  /// «Байрам саватчаси»: мавжуд `buildHolidayBasket` (фақат ўқиш) → тизим ўзгартирган бўлса мижоз розилиги
  /// ([HolidayBuildResult.needsApproval] қоидаси, мавжуд `hb_*` матнлари) → сават → мавжуд расмийлаштириш
  /// (байрам режими: сана ≤14 кун, совға, бонус).
  Future<AvaActionResult> _holidayCheckout(BuildContext context, Map<String, dynamic> p) async {
    final c = _prefill.smController();
    final basketId = p['basketId'] as String;
    final loading = c.load();
    final HolidayBuildResult built;
    try {
      built = await _prefill.holidayApi.build(
        basketId: basketId,
        guests: p['guests'] as int?,
        budget: p['budget'] as int?,
      );
    } on SmCallError catch (e) {
      if (!context.mounted) return _codeOnly(e.code);
      return _failWith(context, e.code, (x) => _smText(x, e));
    }
    await loading;
    if (!context.mounted) return const AvaActionResult.cancelled();
    final err = c.loadErrorKey;
    if (err != null) return _failWith(context, 'LOAD_FAILED', (x) => x.tr(err));
    if (built.lines.isEmpty) return _failWith(context, 'HOLIDAY_EMPTY', (x) => x.tr('hb_nothing'));
    if (built.needsApproval && !await _approveHolidayChanges(context, c, built)) {
      return const AvaActionResult.cancelled();
    }
    if (!context.mounted) return const AvaActionResult.cancelled();
    c.putLines([for (final l in built.lines) SmCartLine(l.productId, l.qtyMilli)], origin: smOriginAi);
    return _openSmCheckout(context, c, SmHolidayCheckout(basketId: basketId));
  }

  static String _smText(BuildContext c, SmCallError e) {
    final server = smServerMessage(e.messages, c.contentLang);
    return server.isNotEmpty ? server : c.tr(e.key);
  }

  Future<bool> _approveHolidayChanges(BuildContext context, SupermarketController c, HolidayBuildResult b) async {
    final lang = context.contentLang;
    String group(String id) => c.taxonomy.group(id)?.name(lang) ?? '';
    String offer(String id) => c.offers[id]?.varietyName(lang) ?? '';
    final rows = [
      for (final ch in b.changes)
        context
            .tr(holidayChangeKey(ch))
            .replaceAll('{group}', group(ch.groupId))
            .replaceAll('{from}', offer(ch.fromOfferId))
            .replaceAll('{to}', offer(ch.toOfferId.isNotEmpty ? ch.toOfferId : ch.offerId))
            .replaceAll('{saving}', formatMoney(ch.saving)),
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('hb_changes_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $r')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(
            key: const ValueKey('ava_exec_holiday_approve'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('hb_approve')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Расмийлаштириш экрани саватни ФАҚАТ муваффақиятли буюртмада тозалайди (`clearCart` — ягона жойи) — шу белги
  /// «бажарилди». Буюртма ID'си мавжуд экрандан қайтмайди (PROPOSED: ихтиёрий `onPlaced`) — `refId` йўқ.
  /// Контроллер `dispose` қилинмайди: обуна/таймери йўқ, экран ёпилгач ҳеч ким ушламайди (чиқиш анимациясида
  /// ишлатилаётган ChangeNotifier'ни ёпиб қўймаслик учун).
  Future<AvaActionResult> _openSmCheckout(
    BuildContext context,
    SupermarketController c,
    SmHolidayCheckout? holiday,
  ) async {
    if (c.cart.isEmpty) return _failWith(context, 'UNAVAILABLE', (x) => x.tr('ava_exec_unavailable'));
    final done = Completer<AvaActionResult>();
    void onCart() {
      if (c.cart.isEmpty && !done.isCompleted) done.complete(const AvaActionResult(ok: true));
    }

    c.addListener(onCart);
    unawaited(Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => _prefill.smCheckout(c, holiday)))
        .whenComplete(() {
      c.removeListener(onCart);
      if (!done.isCompleted) done.complete(const AvaActionResult.cancelled());
    }));
    return done.future;
  }

  /// Ресторан: дарвоза ва ресторан текшируви — [openRestaurantChecked] билан бир хил; сават — илова бўйлаб ягона
  /// [RestaurantCart] (бошқа ресторан савати бўлса — мавжуд «алмаштирамизми?» диалоги, [addToCartOrAskSwitch]);
  /// экран — мавжуд [RestaurantScreen] (`openCartOnStart`: сават варағи → «Расмийлаштириш»). Буюртма ID'си —
  /// [AvaObservedRestaurantsRepository] орқали (экранга мавжуд `repository` параметри билан берилади).
  Future<AvaActionResult> _restaurantCheckout(BuildContext context, Map<String, dynamic> p) async {
    final rid = p['restaurantId'] as String;
    final wanted = [for (final it in p['items'] as List) (it['itemId'] as String, it['qty'] as int)];
    if (!await _prefill.restaurantsGate()) {
      if (context.mounted) HomeModuleGate.onTapBlocked(context, kRestaurantsModuleId);
      return const AvaActionResult(ok: false, errorCode: 'MODULE_CLOSED');
    }
    Restaurant? r;
    final lines = <(MenuItem, int)>[];
    try {
      r = await _prefill.loadRestaurant(rid);
      if (r != null && r.isApproved) {
        final items = await Future.wait([for (final w in wanted) _prefill.loadMenuItem(rid, w.$1)]);
        for (var i = 0; i < wanted.length; i++) {
          final m = items[i];
          if (m != null && m.isAvailable) lines.add((m, wanted[i].$2));
        }
      }
    } catch (e) {
      // Тасдиқланмаган ресторанни фақат а'зоси ўқийди — рухсат хатоси ҳам «мавжуд эмас» (openRestaurantChecked).
      debugPrint('[AvaExec] restaurant.checkout load: ${e.runtimeType}');
      r = null;
    }
    if (!context.mounted) return const AvaActionResult.cancelled();
    final restaurant = r;
    if (restaurant == null || !restaurant.isApproved) {
      return _failWith(context, 'UNAVAILABLE', (x) => x.tr('tv_market_restaurant_unavailable'));
    }
    if (restaurant.isDemo) {
      return _failWith(context, 'RESTAURANT_DEMO', (x) => x.tr('restaurants_err_RESTAURANT_DEMO'));
    }
    // Бирорта таом йўқ/тўхтатилган — сават қисман тўлдирилмайди (мижоз AI таклиф қилгандан бошқасини кўрмасин).
    if (lines.length != wanted.length) {
      return _failWith(context, 'ITEM_UNAVAILABLE', (x) => x.tr('ava_exec_unavailable'));
    }
    final cart = _prefill.restaurantCart;
    if (!await addToCartOrAskSwitch(context, cart: cart, item: lines.first.$1, restaurant: restaurant)) {
      return const AvaActionResult.cancelled();
    }
    for (final (item, qty) in lines) {
      final target = qty > restaurant.maxQtyPerItem ? restaurant.maxQtyPerItem : qty;
      while (cart.qtyOf(item.id) > target) {
        cart.decrement(item.id);
      }
      for (var n = cart.qtyOf(item.id); n < target; n++) {
        cart.add(item, restaurant: restaurant);
      }
    }
    if (!context.mounted) return const AvaActionResult.cancelled();
    final done = Completer<AvaActionResult>();
    final repo = _prefill.restaurantsRepo((orderId) {
      if (done.isCompleted) return;
      done.complete(AvaActionResult(
        ok: true,
        refId: _ref(orderId),
        followUp: AvaTarget('order.restaurant', {'orderId': orderId}),
      ));
    });
    unawaited(Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => _prefill.restaurantScreen(restaurant, repo, cart)))
        .whenComplete(() {
      if (!done.isCompleted) done.complete(const AvaActionResult.cancelled());
    }));
    return done.future;
  }

  /// Улгуржи: товар саҳифасидаги «Буюртма бериш» дарвозаси билан бир хил текширув → мавжуд товар саҳифаси очилади
  /// ва устида мавжуд [showWholesaleCheckoutSheet] (қадоқ ва миқдор карточкадан; квота → жойлаш ўша варақда).
  Future<AvaActionResult> _wholesaleCheckout(BuildContext context, Map<String, dynamic> p) async {
    final uid = await _prefill.myUid();
    if (!context.mounted) return const AvaActionResult.cancelled();
    if (uid.length < 11) return _failWith(context, 'PHONE_REQUIRED', (x) => x.tr('fill_phone_in_profile'));
    WholesaleProduct? product;
    var allowed = false;
    try {
      product = await _prefill.loadWholesaleProduct(p['productId'] as String);
      allowed = product != null &&
          product.isActive &&
          !product.isChina &&
          canonicalPhoneId(product.sellerId) != uid &&
          await _prefill.wholesaleGate(uid);
    } catch (e) {
      debugPrint('[AvaExec] wholesale.checkout load: ${e.runtimeType}');
      allowed = false;
    }
    if (!context.mounted) return const AvaActionResult.cancelled();
    final pack = product?.effectivePacks.where((x) => x.id == p['packId']).firstOrNull;
    if (!allowed || product == null || pack == null) {
      return _failWith(context, 'UNAVAILABLE', (x) => x.tr('ava_exec_unavailable'));
    }
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _prefill.wholesaleDetail(product!))));
    final orderId = await _prefill.wholesaleSheet(context, product, pack, p['qty'] as int);
    if (orderId == null || orderId.isEmpty) return const AvaActionResult.cancelled();
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('wholesale_order_placed'))));
      _prefill.openWholesaleOrder(context, orderId, uid);
    }
    return AvaActionResult(
      ok: true,
      refId: _ref(orderId),
      followUp: AvaTarget('order.wholesale', {'orderId': orderId}),
    );
  }

  // ─── call (L4) ────────────────────────────────────────────────────

  /// Шаҳарлараро брон: текширувлар — [IntercityTaxiController.bookRide] билан бир хил; исм/жинс/туғилган сана —
  /// фойдаланувчи профилидан. `price_changed` — жорий нарх ўқилади, мижоз янги нархни тасдиқласа ЎША калит билан
  /// қайта юборилади (сервер калит бўйича битта брон).
  Future<AvaActionResult> _intercityBook(BuildContext context, AvaCardAction a, Map<String, dynamic> p) async {
    final dep = DateTime.fromMillisecondsSinceEpoch(p['departureTimeMs'] as int);
    if (dep.isBefore(_clock())) return _failWith(context, 'RIDE_DEPARTED', (x) => x.tr('intercity_ride_departed'));
    final profile = await _backend.profile();
    if (!context.mounted) return const AvaActionResult.cancelled();
    if (!profile.signedIn) return _failWith(context, 'AUTH_REQUIRED', (x) => x.tr('auth_required_to_order'));
    if (profile.phone.trim().isEmpty) {
      return _failWith(context, 'PHONE_REQUIRED', (x) => x.tr('fill_phone_in_profile'));
    }
    final userName = profile.name.isEmpty ? context.tr('default_passenger_name') : profile.name;
    final passengers = p['passengers'] as int;
    final driverId = p['driverId'] as String;
    var price = p['pricePerSeat'] as int;
    for (var reconfirm = 0;; reconfirm++) {
      try {
        final id = await _backend.intercityBook(
          {...p, 'pricePerSeat': price},
          profile: profile,
          userName: userName,
          idempotencyKey: a.idemKey,
        );
        return AvaActionResult(
          ok: true,
          refId: _ref(id),
          followUp: AvaTarget('order.intercity', {'bookingId': id}),
        );
      } on IntercityBookingException catch (e) {
        final priceChanged = e.message == 'ic_ux_price_changed';
        if (!priceChanged || reconfirm >= kAvaMaxPriceReconfirms) {
          final code = priceChanged
              ? 'price_changed'
              : (e.kind == IntercityBookingErrorKind.unknown ? e.message : e.kind.name);
          if (!context.mounted) return _codeOnly(code);
          return _failWith(context, code, (x) => x.tr(e.l10nKey));
        }
        final now = await _backend.intercityPrice(driverId);
        if (!context.mounted) return const AvaActionResult.cancelled();
        if (now == null || now <= 0) {
          return _failWith(context, 'ride_not_accepting', (x) => x.tr('ride_not_accepting'));
        }
        if (!await avaConfirmPriceChange(context, pricePerSeat: now, passengers: passengers)) {
          return const AvaActionResult.cancelled();
        }
        if (!context.mounted) return const AvaActionResult.cancelled();
        price = now;
      }
    }
  }

  Future<AvaActionResult> _restaurantBook(BuildContext context, AvaCardAction a, Map<String, dynamic> p) async {
    try {
      final id = await _backend.restaurantBook(p, idempotencyKey: a.idemKey);
      return AvaActionResult(ok: true, refId: _ref(id));
    } on RestaurantsException catch (e) {
      if (!context.mounted) return _codeOnly(e.reason);
      return _failWith(context, e.reason, (x) => restaurantsErrorText(x, e));
    }
  }

  Future<AvaActionResult> _demandCreate(BuildContext context, AvaCardAction a, Map<String, dynamic> p) async {
    try {
      final id = await _backend.createDemand(p, clientRequestId: a.idemKey);
      return AvaActionResult(ok: true, refId: _ref(id));
    } on DemandException catch (e) {
      // Сервер матни фойдаланувчи учун ёзилган ([DemandRepository] изоҳи); тармоқ/номаълум хато матни — кўрсатилмайди.
      final serverText = e.code != 'unknown' && e.message.trim().isNotEmpty;
      if (!context.mounted) return _codeOnly(e.code);
      return _failWith(context, e.code, (x) => serverText ? e.message : x.tr('error_generic'));
    }
  }

  Future<AvaActionResult> _smWaitlist(BuildContext context, Map<String, dynamic> p) async {
    try {
      await _backend.smWaitlist(p['productId'] as String);
      return const AvaActionResult(ok: true);
    } catch (e) {
      debugPrint('[AvaExec] SM_WAITLIST_FAILED: ${e.runtimeType}');
      if (!context.mounted) return _codeOnly(_fnCode(e));
      return _failWith(context, _fnCode(e), (x) => x.tr('sm_wait_err'));
    }
  }

  /// `refId` қайтарилмайди: хабарнома ID'си `<uid>_<калит>` — телефон карточка ҳужжатига тушмасин (40-банд).
  Future<AvaActionResult> _realtyAlert(BuildContext context, AvaCardAction a, Map<String, dynamic> p) async {
    try {
      await _backend.realtyAlert(p, idempotencyKey: a.idemKey);
      return const AvaActionResult(ok: true);
    } on RealtyException catch (e) {
      if (!context.mounted) return _codeOnly(e.code);
      return _failWith(context, e.code, (x) => realtyErrorText(x, e));
    }
  }

  /// Рўйхат ҳужжати `ai_<idemKey>` (шартнома §4.2): қайта босиш — ўша ҳужжат; ≤ [kSmMaxLists] қоидаси —
  /// «Ҳафталик сават» сақлаш экрани билан бир хил ([smListProblems], `sm_err_list_limit`).
  Future<AvaActionResult> _smListSave(BuildContext context, AvaCardAction a, Map<String, dynamic> p) async {
    final docId = 'ai_${a.idemKey}';
    final list = SmList(
      id: docId,
      name: p['name'] as String,
      items: [
        for (final m in p['items'] as List)
          SmListItem(
            groupId: m['groupId'] as String,
            qtyMilli: smToMilli(m['qty'] as num),
            varietyId: (m['varietyId'] as String?) ?? '',
            offerId: (m['offerId'] as String?) ?? '',
          ),
      ],
    );
    final problems = smListProblems(list);
    if (problems.isNotEmpty) return _failWith(context, 'LIST_INVALID', (x) => x.tr(problems.first));
    var tooMany = false;
    try {
      final existing = await _backend.smLists();
      if (existing.any((l) => l.id == docId)) return AvaActionResult(ok: true, refId: _ref(docId));
      tooMany = existing.length >= kSmMaxLists;
      if (!tooMany) {
        final id = await _backend.smListCreate(list);
        return AvaActionResult(ok: true, refId: _ref(id));
      }
    } catch (e) {
      debugPrint('[AvaExec] SM_LIST_SAVE_FAILED: ${e.runtimeType}');
    }
    final code = tooMany ? 'LIST_LIMIT' : 'LIST_SAVE_FAILED';
    if (!context.mounted) return _codeOnly(code);
    return _failWith(
      context,
      code,
      (x) => tooMany ? x.tr('sm_err_list_limit').replaceAll('{n}', '$kSmMaxLists') : x.tr('sm_err_save'),
    );
  }

  Future<AvaActionResult> _orderCancel(BuildContext context, Map<String, dynamic> p) async {
    final id = p['orderId'] as String;
    try {
      await _backend.cancelOrder(id, kAvaOrderCancelReason);
      return AvaActionResult(ok: true, refId: _ref(id));
    } catch (e) {
      if (!context.mounted) return _codeOnly(_fnCode(e));
      return _failWith(context, _fnCode(e), (x) => x.tr('order_cancel_fail'));
    }
  }

  /// Сабаб — фақат код (оқ рўйхат); бўлмаса йўловчи тугмасидаги `passenger_cancel`.
  Future<AvaActionResult> _intercityCancel(BuildContext context, Map<String, dynamic> p) async {
    final id = p['bookingId'] as String;
    try {
      await _backend.intercityCancel(id, (p['reason'] as String?) ?? 'passenger_cancel');
      return AvaActionResult(ok: true, refId: _ref(id));
    } on IntercityBookingException catch (e) {
      final code = e.kind == IntercityBookingErrorKind.unknown ? e.message : e.kind.name;
      if (!context.mounted) return _codeOnly(code);
      return _failWith(context, code, (x) => x.tr(e.l10nKey));
    }
  }

  Future<AvaActionResult> _restaurantCancel(BuildContext context, Map<String, dynamic> p) async {
    final id = p['orderId'] as String;
    try {
      await _backend.restaurantCancel(id, (p['reason'] as String?) ?? '');
      return AvaActionResult(ok: true, refId: _ref(id));
    } on RestaurantsException catch (e) {
      if (!context.mounted) return _codeOnly(e.reason);
      return _failWith(context, e.reason, (x) => restaurantsErrorText(x, e));
    }
  }
}

/// `price_changed` (intercity): янги нархни кўрсатиб қайта тасдиқ. Рад — брон қилинмайди.
Future<bool> avaConfirmPriceChange(BuildContext context, {required int pricePerSeat, required int passengers}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('ava_exec_price_changed_title')),
      content: Text(ctx
          .tr('ava_exec_price_changed_body')
          .replaceAll('{price}', formatMoney(pricePerSeat))
          .replaceAll('{total}', formatMoney(pricePerSeat * passengers))),
      actions: [
        TextButton(
          key: const ValueKey('ava_exec_price_no'),
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(ctx.tr('cancel')),
        ),
        FilledButton(
          key: const ValueKey('ava_exec_price_yes'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ctx.tr('ava_exec_price_changed_ok')),
        ),
      ],
    ),
  );
  return ok == true;
}
