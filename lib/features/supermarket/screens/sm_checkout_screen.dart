import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_selector.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/idempotency_keys.dart';
import '../../../repositories/user_repository.dart';
import '../../../shared/widgets/wallet_topup_ui.dart';
import '../../logistics/domain/logistics_models.dart' show RecipientPin;
import '../../logistics/widgets/recipient_location_field.dart';
import '../data/sm_address_book.dart';
import '../data/supermarket_repository.dart';
import '../domain/sm_access.dart';
import '../domain/sm_holiday.dart';
import '../domain/sm_qty.dart' show smPercentText, smFormatQty, smLineTotal;
import '../supermarket_controller.dart';
import '../widgets/sm_gift_form.dart';
import '../widgets/sm_widgets.dart';
import 'sm_order_placed_screen.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';

/// Харитадаги нуқта мажбурийми: иловада — ҳа, вебда — йўқ (эга 2026-12-03 «веб версияда керакмас»).
const bool kSmPinRequired = !kIsWeb;

/// Супермаркет манзили нуқтаси — мавжуд харита танлагичи, ўз матнлари (эга 2026-12-03: нуқта МАЖБУРИЙ).
const smPinTexts = PinFieldTexts(
  keyPrefix: 'sm-pin',
  addKey: 'sm_addr_pin_add',
  hintKey: 'sm_addr_pin_hint',
  setKey: 'logistics_recipient_pin_set',
  changeKey: 'logistics_recipient_pin_change',
  removeKey: 'logistics_recipient_pin_remove',
);

Future<RecipientPin?> smPickPinOnMap(BuildContext context, RecipientPin? current) =>
    pickLogisticsPinOnMap(context, current, titleKey: 'sm_addr_pin_title');

/// 5-экран: расмийлаштириш — манзил, кун + вақт (сервердан), ҳамён тўлови.
///
/// Иккиламчи буюртма бўлмаслиги учун (21-банд): `clientRequestId` бир уриниш учун БИР марта
/// ясалади ([IdempotencyKeys]); тармоқ хатосида «Қайта уриниш» ўша калит билан кетади, аниқ
/// натижадан (муваффақият / сервер рад этди) кейин янгиланади. Юбориш пайтида тугма ўчиқ.
class SmCheckoutScreen extends StatefulWidget {
  const SmCheckoutScreen({
    super.key,
    required this.controller,
    @visibleForTesting this.balance,
    @visibleForTesting this.keys,
    @visibleForTesting this.pickArea,
    @visibleForTesting this.openTopUp,
    this.holiday,
    @visibleForTesting this.today,
    @visibleForTesting this.incentive,
    @visibleForTesting this.addressBook,
    @visibleForTesting this.pinPicker,
    @visibleForTesting this.initialPin,
  });

  /// Тест учун: харитадаги нуқта олдиндан танланган.
  final RecipientPin? initialPin;

  /// Тест учун; бўлмаса — `users/{id}.smAddresses` ([SmAddressBook]).
  final SmAddressBook? addressBook;

  /// Тест учун; бўлмаса — мавжуд харита танлагичи ([smPickPinOnMap]).
  final RecipientPinPicker? pinPicker;

  /// Тест учун; бўлмаса — `users/{uid}.incentiveBalance` (AVA бонуси). Қанча қўлланиши — СЕРВЕР қарори
  /// (эга 2026-11-27: бонус ҳамма супермаркет буюртмасида).
  final Stream<int>? incentive;

  final SupermarketController controller;

  /// «Байрам саватчаси» оқими (эга 2026-11-26): бўлса — совға блоки ва 14 кунлик сана танлови кўрсатилади.
  /// `null` — расмийлаштириш аввалгидек (бугун/эртага).
  final SmHolidayCheckout? holiday;

  /// Тест учун; бўлмаса — Тошкент санаси.
  final DateTime? today;

  /// Тест учун; бўлмаса — мавжуд [walletBalanceStream].
  final Stream<int>? balance;
  final IdempotencyKeys? keys;
  final Future<GeoArea?> Function(BuildContext context)? pickArea;
  final void Function(BuildContext context, int shortfall)? openTopUp;

  @override
  State<SmCheckoutScreen> createState() => _SmCheckoutScreenState();
}

class _SmCheckoutScreenState extends State<SmCheckoutScreen> {
  static const _scope = 'sm_order';

  late final IdempotencyKeys _keys = widget.keys ?? IdempotencyKeys();
  late final Stream<int> _balance = widget.balance ?? walletBalanceStream();
  final _mahalla = TextEditingController();
  final _street = TextEditingController();
  final _house = TextEditingController();
  final _landmark = TextEditingController();
  final _phone = TextEditingController();
  bool _submitting = false;
  String? _errorKey;

  // ── Манзил (эга 2026-12-03): харитадаги нуқта мажбурий, 5 тагача сақланган манзил ──
  late final SmAddressBook _book = widget.addressBook ?? SmAddressBook();
  List<SmSavedAddress> _saved = const [];
  int _savedIndex = -1;
  late RecipientPin? _pin = widget.initialPin;

  /// Сервер берган матн (`details.messages`) — бўлса калит ўрнига кўрсатилади.
  Map<String, String> _errorMessages = const {};

  /// Хато матнидаги маҳсулот номи ({name}) — ҳудуд/сотув хатосида (аудит «тузат»).
  String _errorName = '';

  SupermarketController get _c => widget.controller;

  // ── Байрам оқими ──
  bool get _holiday => widget.holiday != null;
  late final DateTime _today = widget.today ?? smTashkentDate();
  DateTime? _date;
  late bool _asGift = widget.holiday?.asGift ?? false;
  late final _giftName = TextEditingController(text: widget.holiday?.recipientName ?? '');
  late final _giftPhone = TextEditingController(text: widget.holiday?.recipientPhone ?? '');
  final _giftMsg = TextEditingController();
  bool _showGiftErrors = false;

  // Тўлов — фақат ҳамёндан, буюртма жойланганда (эга 2026-12-22: «Олиб келганда тўлаш» олиб ташланди).

  /// Расмийлаштириш 2 босишда (эга 2026-12-22): сақланган охирги манзил (сервер `users.smAddresses`, биринчиси — охирги
  /// ишлатилгани) тўлиқ бўлса — манзил ихчам қатор + «Ўзгартириш»; вақт — «имкон қадар тез» (оралиқ йўқ, эга 2026-11-28);
  /// тасдиқ тугмасида жами. Байрам/совғада — йўқ (олувчи манзили, сана).
  bool _summary = false;

  bool get _addressReady =>
      !_holiday &&
      _savedIndex >= 0 &&
      _c.deliveryArea.districtId.isNotEmpty &&
      (_pin != null || !kSmPinRequired) &&
      phoneDigits(_phone.text).length >= 9;

  SmGift get _gift => SmGift(recipientName: _giftName.text, recipientPhone: _giftPhone.text, message: _giftMsg.text);

  int get _maxDays => _c.access.maxAheadDays > 0 ? _c.access.maxAheadDays : kSmDeliveryMaxDays;

  /// Эга 2026-11-28: вақт оралиғи ЙЎҚ — совға/байрамда фақат сана (бугун..+maxDays; сервер ҳам текширади).
  List<DateTime> get _dates => smDeliveryDates(_today, maxDays: _maxDays);

  void _pickDefaultDate() {
    final ds = _dates;
    if (_date == null || !ds.any((d) => smIsoDate(d) == smIsoDate(_date!))) {
      _date = ds.isEmpty ? null : ds.first;
    }
  }

  @override
  void initState() {
    super.initState();
    if (_holiday) _pickDefaultDate();
    _prefillPhone();
    _loadAddresses();
    // Танланган туман учун рухсат ва вақтлар — сервердан (getSupermarketAccess({districtId})).
    _refreshAccess();
    // Битта обуна: баланс ҳам кўрсатилади, ҳам тасдиқ тугмасини бошқаради (етмаса — ўчиқ, тўлдириш тугмаси).
    _balanceSub = _balance.listen((b) {
      if (mounted) setState(() => _lastBalance = b);
    });
    _incentiveSub = (widget.incentive ?? smIncentiveBalanceStream()).listen((v) {
      if (mounted) setState(() => _incentive = v < 0 ? 0 : v);
    }, onError: (Object e) => debugPrint('[Supermarket] incentive balance: $e'));
    // Йўриқнома маслаҳати (эга 2026-12-20, G1): буюртма расмийлаштирилмоқда — мавжуд тўлов ва етказиш шартлари
    // («Кўрсатиш» — тўлов бўлимига айлантириб ёритади). Бу экранда робот яширин — балон пастки бурчакда.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(AvaGuideHub.instance.tip(context, AvaGuideSections.supermarket, AvaGuideTriggers.smCheckout));
    });
  }

  StreamSubscription<int>? _balanceSub;
  int? _lastBalance;
  StreamSubscription<int>? _incentiveSub;
  int _incentive = 0;

  /// Сервер «маблағ етмайди» деса — етишмаган сумма (`details.required - details.balance`), бўлмаса 0.
  int _serverShort = 0;

  // ── Бонус: сервер ҳисоби (эга 2026-12-25 «тўлов экранини тузат») ──
  // Аввал экран min(бонус қолдиғи, товар суммаси) кўрсатарди — сервер қоидаларини (буюртманинг ≤50%, энг кам буюртма,
  // сарфни тўхтатиш) билмасди: экранда кўп, ечилганда кам. Энди сумма сервердан (`previewSupermarketIncentive` —
  // буюртмадаги билан бир ҳисоб); қоида иловада ТАКРОРЛАНМАЙДИ. Жавоб келмаса — аввалги тахмин (харидор тўсилмайди).

  /// Сўров юборилган товар суммаси ва бонус қолдиғи (null — сўралмаган: бонус ёки товар йўқ).
  int? _pvGoods;
  int _pvIncentive = 0;

  /// Шу сўровга сервер жавоби (null — ҳали келмаган).
  int? _pvValue;

  /// Жавоб келмади (хато ёки [kSmBonusPreviewTimeout]) — аввалги тахмин ишлатилади; кечиккан жавоб келса — қабул қилинади.
  bool _pvFailed = false;
  int _pvSeq = 0;
  Timer? _pvTimer;

  /// Товар суммаси ёки бонус қолдиғи ўзгарган бўлса — серверда қайта сўрайди ([build] бошида; ўзгармаса — ҳеч нарса).
  void _syncBonusPreview() {
    final goods = _c.totals.goodsTotal;
    if (_incentive <= 0 || goods <= 0) {
      if (_pvGoods == null) return;
      _pvSeq++;
      _pvTimer?.cancel();
      _pvGoods = null;
      _pvValue = null;
      _pvFailed = false;
      return;
    }
    if (_pvGoods == goods && _pvIncentive == _incentive) return;
    final seq = ++_pvSeq;
    _pvGoods = goods;
    _pvIncentive = _incentive;
    _pvValue = null;
    _pvFailed = false;
    _pvTimer?.cancel();
    _pvTimer = Timer(kSmBonusPreviewTimeout, () {
      if (mounted && seq == _pvSeq && _pvValue == null) setState(() => _pvFailed = true);
    });
    unawaited(_c.api.previewIncentive(goods).then((v) {
      if (!mounted || seq != _pvSeq) return; // эски сўров жавоби — янги суммага қўлланмайди
      _pvTimer?.cancel();
      setState(() {
        _pvValue = v < 0 ? 0 : v;
        _pvFailed = false;
      });
    }, onError: (Object e) {
      debugPrint('[Supermarket] SM_BONUS_PREVIEW_FAILED: $e');
      if (!mounted || seq != _pvSeq) return;
      _pvTimer?.cancel();
      setState(() => _pvFailed = true);
    }));
  }

  bool get _pvCurrent => _pvGoods == _c.totals.goodsTotal && _pvIncentive == _incentive;

  /// Бонус қолдиғи бор, лекин сервер ҳисоби ҳали келмаган (қаторлар кўрсатилмайди — номаълум сумма ёзилмайди).
  bool get _bonusPending =>
      smBonusEstimate(incentive: _incentive, goodsTotal: _c.totals.goodsTotal) > 0 &&
      !(_pvCurrent && (_pvValue != null || _pvFailed));

  /// Буюртмада бонусдан қопланадиган сумма: сервер ҳисоби (бонус қолдиғи ва товар суммасидан ошмайди); жавоб кутилаётганда
  /// — 0; жавоб келмаган бўлса — аввалги тахмин ([smBonusEstimate]; етмаса сервер рад этади ва тўлдириш тугмаси чиқади).
  int get _bonusEstimate {
    final local = smBonusEstimate(incentive: _incentive, goodsTotal: _c.totals.goodsTotal);
    if (local <= 0) return 0;
    if (!_pvCurrent) return 0;
    final v = _pvValue;
    if (v != null) return v < local ? v : local;
    return _pvFailed ? local : 0;
  }

  /// Ҳамён бонуссиз етмайди ва бонус ҳисоби ҳали келмаган — тасдиқ кутади (етиш-етмаслиги номаълум). Ҳамён тўлиқ
  /// етса кутилмайди: ечиладиган сумма кўрсатилганидан ошмайди.
  bool get _waitBonus => _bonusPending && _lastBalance != null && _lastBalance! < _c.totals.holdEstimate;

  /// Ҳамёнда етишмаётган сумма (баланс маълум бўлса; бонус ҳисобга олинган, тахминий — якуний текширув серверда).
  int get _shortfall =>
      _lastBalance == null || _bonusPending ? 0 : _c.totals.holdEstimate - _bonusEstimate - _lastBalance!;

  Future<void> _refreshAccess() async {
    final d = _c.deliveryArea.districtId;
    if (d.isEmpty) return;
    await _c.refreshAccessFor(d, withDates: _holiday);
    if (!mounted) return;
    setState(() {
      if (_holiday) _pickDefaultDate();
    });
  }

  /// Сақланган манзиллар: биринчиси (охирги ишлатилгани) танланади. Йўқ бўлса — профиль манзили (фақат майдонлар,
  /// туман — харидор танлагани). Совға/байрамда олувчи манзили — олдиндан тўлдирилмайди.
  Future<void> _loadAddresses() async {
    final r = await _book.load();
    if (!mounted) return;
    setState(() => _saved = r.saved);
    if (_holiday) return;
    if (r.saved.isNotEmpty) {
      await _applySaved(0);
      // 2 босиш (эга 2026-12-22): охирги манзил тўлиқ бўлса — ихчам хулоса, «Ўзгартириш» — тўлиқ форма.
      if (mounted && _addressReady) setState(() => _summary = true);
    } else if (r.profile != null && _mahalla.text.isEmpty && _street.text.isEmpty) {
      _fillFields(SmSavedAddress.fromProfile(r.profile!, area: _c.deliveryArea));
    }
  }

  void _fillFields(SmSavedAddress a) {
    setState(() {
      _mahalla.text = a.mahalla;
      _street.text = a.street;
      _house.text = a.house;
      _landmark.text = a.landmark;
      if (a.phone.isNotEmpty) _phone.text = a.phone;
      _pin = a.hasPin ? RecipientPin(lat: a.lat!, lng: a.lng!) : null;
    });
  }

  Future<void> _applySaved(int i) async {
    final a = _saved[i];
    _fillFields(a);
    setState(() => _savedIndex = i);
    if (a.districtId.isNotEmpty && a.districtId != _c.deliveryArea.districtId) {
      _c.deliveryArea = a.area;
      await _refreshAccess();
    }
  }

  void _newAddress() {
    setState(() {
      _savedIndex = -1;
      for (final t in [_mahalla, _street, _house, _landmark]) {
        t.clear();
      }
      _pin = null;
    });
  }

  /// Ҳозирги формадаги манзил (сақлаш учун).
  SmSavedAddress get _currentAddress {
    String v(TextEditingController t) => t.text.trim();
    final a = _c.deliveryArea;
    return SmSavedAddress(
      districtId: a.districtId,
      regionId: a.regionId,
      regionLabel: a.regionLabel,
      districtLabel: a.districtLabel,
      mahalla: v(_mahalla),
      street: v(_street),
      house: v(_house),
      landmark: v(_landmark),
      phone: v(_phone),
      lat: _pin?.lat,
      lng: _pin?.lng,
    );
  }

  String _offerTitle(String productId) {
    final o = _c.offers[productId];
    if (o == null) return productId;
    if (o.name.isNotEmpty) return o.name;
    return _c.taxonomy.group(o.groupId)?.name(context.contentLang) ?? productId;
  }

  /// Тасдиқ экрани қаторлари: ном, «миқдор бирлик × нарх», сумма (жорий нарх бўйича — сервер ҳам шуни олади).
  List<SmPlacedLine> _placedLines() => [
        for (final l in _c.cart.lines)
          if (_c.offers[l.productId] case final o?)
            SmPlacedLine(
              name: _offerTitle(l.productId),
              qtyText: '${smFormatQty(l.qtyMilli)} ${smOfferUnitLabel(context, o)} × ${formatMoney(o.price)}',
              total: smLineTotal(o.price, l.qtyMilli),
              weighed: o.weighed,
            ),
      ];

  /// Нарх ўзгарган қаторлар — харидор кўриб тасдиқлайди (эга 2026-12-03). `true` — давом этиш.
  Future<bool> _confirmPrices(Map<String, ({int was, int now})> changed) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('sm_price_changed_dialog'),
        title: Text(ctx.tr('sm_price_changed_title')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final e in changed.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                ctx.tr('sm_price_changed_row')
                    .replaceAll('{name}', _offerTitle(e.key))
                    .replaceAll('{old}', formatMoney(e.value.was))
                    .replaceAll('{new}', formatMoney(e.value.now)),
                style: const TextStyle(fontSize: 15),
              ),
            ),
          const SizedBox(height: 8),
          Text(ctx.tr('sm_price_changed_body'), style: const TextStyle(fontSize: 14)),
        ]),
        actions: [
          TextButton(
              key: const ValueKey('sm_price_back'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.tr('sm_price_back_to_cart'))),
          FilledButton(
              key: const ValueKey('sm_price_continue'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ctx.tr('sm_price_continue'))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _prefillPhone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final p = prefs.getString('user_phone') ?? '';
      if (mounted && _phone.text.isEmpty) _phone.text = p;
    } catch (_) {}
  }

  @override
  void dispose() {
    _balanceSub?.cancel();
    _incentiveSub?.cancel();
    _pvTimer?.cancel();
    for (final t in [_mahalla, _street, _house, _landmark, _phone, _giftName, _giftPhone, _giftMsg]) {
      t.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _address() {
    String v(TextEditingController t) => t.text.trim();
    return {
      'districtId': _c.deliveryArea.districtId,
      if (v(_mahalla).isNotEmpty) 'mahalla': v(_mahalla),
      if (v(_street).isNotEmpty) 'street': v(_street),
      if (v(_house).isNotEmpty) 'house': v(_house),
      if (v(_landmark).isNotEmpty) 'landmark': v(_landmark),
      'phone': v(_phone),
      // Харитадаги нуқта (эга 2026-12-03) — курьер навигацияси шунга (сервер parseAddress → order.lat/lng).
      if (_pin != null) 'lat': _pin!.lat,
      if (_pin != null) 'lng': _pin!.lng,
    };
  }

  bool get _giftOk => !_holiday || !_asGift || smGiftProblems(_gift).isEmpty;

  /// Совғадан ташқари ҳамма шартлар (тугма шу билан ёқилади; совға хатоси босилганда кўрсатилади).
  bool get _baseOk =>
      _c.access.allowed &&
      _c.deliveryArea.districtId.isNotEmpty &&
      (_pin != null || !kSmPinRequired) &&
      phoneDigits(_phone.text).length >= 9 &&
      (!_holiday || (_date != null && smDeliveryDateOk(_date!, _today, maxDays: _maxDays))) &&
      !_c.cart.isEmpty;

  bool get _formOk => _baseOk && _giftOk;

  Future<void> _submit() async {
    if (_submitting) return;
    if (!_giftOk) {
      setState(() => _showGiftErrors = true);
      return;
    }
    if (!_formOk) return;
    final lang = context.contentLang;
    setState(() {
      _submitting = true;
      _errorKey = null;
      _serverShort = 0;
    });
    // Нарх ва қолдиқ ЖОРИЙми (эга 2026-12-03 «тузат»): фақат сават таклифлари қайта ўқилади; нарх ўзгарган бўлса —
    // харидор янги нархни кўриб тасдиқлайди (жимгина бошқа нарх ечилмайди; сервер ҳам seenPrice билан текширади).
    final changed = await _c.refreshCartOffers();
    if (!mounted) return;
    if (_c.totals.unavailableIds.isNotEmpty) {
      setState(() {
        _submitting = false;
        _errorKey = 'sm_cart_remove_unavailable';
        _errorMessages = const {};
      });
      return;
    }
    // Деҳқон кафолати (аудит «адолатли»): муддат ичида ошган деҳқон нархи — харидор кўрган нархда, сўралмайди.
    final honored = _c.honoredFarmerPrices(changed);
    final toConfirm = {for (final e in changed.entries) if (!honored.containsKey(e.key)) e.key: e.value};
    if (toConfirm.isNotEmpty && !await _confirmPrices(toConfirm)) {
      if (mounted) setState(() => _submitting = false);
      return;
    }
    if (!mounted) return;
    // Тасдиқ экрани учун нусха (сават муваффақиятдан кейин тозаланади).
    final placedLines = _placedLines();
    final address = _currentAddress;
    final h = widget.holiday;
    // Харидор кўрган нарх — БАРЧА қаторларда ва БАРЧА буюртма турида (байрам/ҳафталик/совға ҳам — аудит «тузат»): нарх
    // ошган бўлса сервер PRICE_CHANGED қайтаради; деҳқон қаторида — кафолат муддати (resolveSeenPrice).
    final seenPrices = {
      for (final l in _c.cart.lines)
        if (_c.offers[l.productId] != null) l.productId: honored[l.productId] ?? _c.offers[l.productId]!.price,
    };
    // Эга 2026-11-29: сават бўлинмайди — битта буюртма, битта тўлов (деҳқон + оддий маҳсулотлар аралаш).
    final payload = h != null
        ? smHolidayOrderPayload(
            clientRequestId: _keys.keyFor(_scope),
            cart: _c.cart,
            address: _address(),
            deliveryDate: smIsoDate(_date!),
            gift: _asGift ? _gift : null,
            occasionId: h.occasionId,
            basketId: h.basketId,
            origin: h.origin,
            seenPrices: seenPrices,
          )
        : smOrderPayload(
            clientRequestId: _keys.keyFor(_scope),
            cart: _c.cart,
            address: _address(),
            origin: _c.cartOrigin,
            seenPrices: seenPrices,
          );
    try {
      final res = await _c.api.placeOrder(payload);
      _keys.settled(_scope);
      _c.clearCart();
      // Манзил эслаб қолинади (5 тагача; best-effort). Совғада олувчи манзили сақланмайди.
      if (!_holiday) unawaited(_book.remember(_saved, address));
      if (!mounted) return;
      setState(() => _submitting = false);
      // 7-экран (эга 2026-12-03): тўлиқ тасдиқ экрани — маҳсулотлар нархи билан, «Буюртмани кузатиш».
      final nav = Navigator.of(context);
      await nav.push(MaterialPageRoute<void>(
        builder: (_) => SmOrderPlacedScreen(
          result: res,
          lines: placedLines,
          weighHoldPercent: _c.access.weighHoldPercent,
          onContinue: () => nav.popUntil((r) => r.settings.name == kSmHomeRouteName || r.isFirst),
        ),
      ));
    } on SmCallError catch (e) {
      // Тармоқ/вақт хатоси — натижа номаълум: калит САҚЛАНАДИ (қайта уриниш дубль ясамайди).
      if (e.key != 'sm_err_network') _keys.settled(_scope);
      // Аудит «тузат» (эга 2026-12-03): қайси маҳсулот бу ҳудудга етказилмаслиги / сотувда йўқлиги — номи билан.
      final badId = '${e.details['productId'] ?? ''}';
      final badName = _c.offers[badId]?.varietyNames.isNotEmpty == true
          ? _c.offers[badId]!.varietyName(lang)
          : (_c.offers[badId]?.name ?? '');
      final itemKey = badName.isEmpty
          ? null
          : switch (e.code) {
              'OFFER_REGION_MISMATCH' || 'REGION_NOT_SERVED' => 'sm_err_item_region',
              'PRODUCT_UNAVAILABLE' => 'sm_err_item_unavailable',
              'MIN_QTY' => 'sm_err_item_min',
              _ => null,
            };
      if (mounted) {
        setState(() {
          _errorKey = itemKey ?? e.key;
          _errorMessages = itemKey != null ? const {} : e.messages;
          _errorName = itemKey != null ? badName : '';
          _serverShort = e.key == 'sm_err_insufficient_funds' ? smServerShortfall(e.details) : 0;
          // Бонус кутилгандан кам қўлланди — олдиндан ҳисоб эскирган: кейинги чизишда қайта сўралади.
          if (e.key == 'sm_err_insufficient_funds') _pvGoods = null;
        });
      }
      // Вақт ўтиб кетган / туман ёпилган — янги вақтлар.
      if (e.code == 'SLOT_UNAVAILABLE' || e.code == 'DISTRICT_NOT_SERVED' || e.code == 'MODULE_CLOSED') await _refreshAccess();
      // Нарх/қолдиқ ўзгарди (сервер): сават таклифлари қайта ўқилади — экранда янги нарх ва «тугаган» кўринади.
      if (e.code == 'PRICE_CHANGED' || e.code == 'OUT_OF_STOCK' || e.code == 'PRODUCT_UNAVAILABLE') {
        await _c.refreshCartOffers();
        if (mounted) setState(() {});
      }
    } catch (e) {
      debugPrint('[Supermarket] SUPERMARKET_ORDER_FAILED: $e');
      if (mounted) {
        setState(() {
          _errorKey = 'sm_err_generic';
          _errorMessages = const {};
        });
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _editArea() async {
    final picked = await (widget.pickArea?.call(context) ??
        Navigator.of(context).push<GeoArea>(MaterialPageRoute(builder: (_) => const GeoAreaPickScreen())));
    if (picked != null && !picked.isEmpty) {
      setState(() => _c.deliveryArea = picked);
      await _refreshAccess();
    }
  }

  String _errorText(BuildContext context) {
    final server = smServerMessage(_errorMessages, context.contentLang);
    return server.isNotEmpty ? server : context.tr(_errorKey!).replaceAll('{name}', _errorName);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final lang = context.contentLang;
    final access = _c.access;
    final t = _c.totals;
    final hasWeighed = t.weighedTotal > 0;
    _syncBonusPreview();
    return AvaBubbleScope(hidden: true, child: Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('sm_checkout_title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (_holiday) ...[
            _Section(title: context.tr('sm_gift_title'), children: [
              SmGiftSection(
                asGift: _asGift,
                onToggle: (v) => setState(() {
                  _asGift = v;
                  _showGiftErrors = false;
                }),
                name: _giftName,
                phone: _giftPhone,
                message: _giftMsg,
                showErrors: _showGiftErrors,
                onChanged: () => setState(() {}),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          if (_summary && _savedIndex >= 0 && _savedIndex < _saved.length)
            _Section(title: context.tr('sm_address'), children: [
              ListTile(
                key: const ValueKey('sm_co_summary_address'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.place_outlined, color: c.brandText),
                title: Text(_saved[_savedIndex].title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
                subtitle: Text(_c.deliveryArea.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: TextButton(
                  key: const ValueKey('sm_co_change_address'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => setState(() => _summary = false),
                  child: Text(context.tr('sm_co_change')),
                ),
              ),
            ])
          else
          _Section(title: context.tr(_holiday && _asGift ? 'sm_gift_address' : 'sm_address'), children: [
            // Сақланган манзиллар (эга 2026-12-03, 5 тагача): чип — шу манзил, «＋ Янги манзил» — бўш форма.
            if (_saved.isNotEmpty && !(_holiday && _asGift)) ...[
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (var i = 0; i < _saved.length; i++)
                  ChoiceChip(
                    key: ValueKey('sm_saved_addr_$i'),
                    avatar: Icon(Icons.home_outlined, size: 16, color: c.brandText),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(_saved[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    selected: _savedIndex == i,
                    onSelected: (_) => _applySaved(i),
                  ),
                ActionChip(
                  key: const ValueKey('sm_saved_addr_new'),
                  avatar: Icon(Icons.add, size: 16, color: c.brandText),
                  label: Text(context.tr('sm_addr_new')),
                  onPressed: _newAddress,
                ),
              ]),
              const SizedBox(height: 4),
            ],
            // Босилганда белги кўринсин: рангли қути устида ўз шаффоф Material'и (Flutter: ListTile ink).
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                key: const ValueKey('sm_checkout_district'),
                contentPadding: EdgeInsets.zero,
                minVerticalPadding: 12,
                leading: Icon(Icons.place_outlined, color: c.brandText),
                title: Text(
                  _c.deliveryArea.label.trim().isEmpty ? context.tr('sm_address_choose') : _c.deliveryArea.label,
                  style: const TextStyle(fontSize: 16),
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _editArea,
              ),
            ),
            // Харитадаги нуқта — иловада МАЖБУРИЙ (эга 2026-12-03): курьер шу нуқтага боради. Вебда — йўқ (эга: «веб
            // версияда керакмас»); сақланган манзилда нуқта бўлса, барибир юборилади.
            if (kSmPinRequired)
            RecipientLocationField(
              key: const ValueKey('sm_pin_field'),
              value: _pin,
              texts: smPinTexts,
              picker: widget.pinPicker ?? smPickPinOnMap,
              onChanged: (p) => setState(() => _pin = p),
            ),
            _Field(controller: _mahalla, label: context.tr('sm_addr_mahalla'), fieldKey: 'mahalla'),
            _Field(controller: _street, label: context.tr('sm_addr_street'), fieldKey: 'street'),
            _Field(controller: _house, label: context.tr('sm_addr_house'), fieldKey: 'house'),
            _Field(controller: _landmark, label: context.tr('sm_addr_landmark'), fieldKey: 'landmark'),
            _Field(
              controller: _phone,
              label: context.tr('sm_addr_phone'),
              fieldKey: 'phone',
              keyboard: TextInputType.phone,
              onChanged: (_) => setState(() {}),
            ),
          ]),
          const SizedBox(height: 12),
          _Section(title: context.tr('sm_delivery_time'), children: [
            if (!access.allowed)
              Text(
                smServerMessage(access.messages, lang).isNotEmpty
                    ? smServerMessage(access.messages, lang)
                    : context.tr('sm_not_available_here'),
                key: const ValueKey('sm_access_denied'),
                style: TextStyle(fontSize: 15, color: c.danger),
              )
            else if (_holiday) ...[
              // Совға/байрам: фақат сана (вақт оралиғи йўқ, эга 2026-11-28).
              if (_dates.isNotEmpty)
                SmDeliveryDatePicker(
                  today: _today,
                  dates: _dates,
                  selected: _date ?? _dates.first,
                  onSelected: (d) => setState(() => _date = d),
                ),
            ] else
              Text(context.tr('sm_delivery_asap'), key: const ValueKey('sm_delivery_asap'), style: const TextStyle(fontSize: 15)),
          ]),
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final balance = _lastBalance;
              final hold = t.holdEstimate;
              final bonus = _bonusEstimate;
              // Сервер аниқ етишмовчилик айтган бўлса — ўша (бонус кутилгандан кам қўлланган).
              final short = _shortfall > 0 ? _shortfall : _serverShort;
              return AvaGuideSpot(id: AvaGuideSpots.smPayment, child: _Section(title: context.tr('sm_payment_title'), children: [
                if (balance != null)
                  SmSumRow(label: context.tr('sm_wallet_balance'), amount: balance, valueKey: const ValueKey('sm_balance')),
                SmSumRow(label: context.tr('sm_goods_total'), amount: t.goodsTotal),
                if (hasWeighed)
                  SmSumRow(
                      label: context.tr('sm_weighed_hold').replaceAll('{p}', smPercentText(access.weighHoldPercent)),
                      amount: t.weighedHold,
                      valueKey: const ValueKey('sm_weighed_hold')),
                // Битта буюртма, ҳақ бўлаклаб (эга 2026-11-29): деҳқон маҳсулотларига AVA хизмат ҳақи (вилоят ичида
                // етказиш билан) ва сотувчилар; оддий маҳсулотларга — етказиш ҳақи.
                for (final p in (widget.holiday != null ? const <SmCartPart>[] : _c.cartParts))
                  // Эга 2026-12-01: сотувчи номи («Сотувчи: …») кўрсатилмайди.
                  if (p.isFarmer)
                    SmSumRow(
                      label: context.tr('sm_farmer_fee').replaceAll('{p}', smPercentText(p.feePercent)),
                      amount: _c.partTotals(p).feeEstimate,
                      valueKey: const ValueKey('sm_farmer_fee'),
                    )
                  else
                    SmSumRow(
                      label: context.tr('sm_fee_estimate').replaceAll('{p}', '${p.feePercent}'),
                      amount: _c.partTotals(p).feeEstimate,
                    ),
                if (widget.holiday != null || _c.cartParts.isEmpty)
                  SmSumRow(
                    label: context.tr('sm_fee_estimate').replaceAll('{p}', '${access.feePercent}'),
                    amount: t.feeEstimate,
                  ),
                SmSumRow(label: context.tr('sm_hold_total'), amount: hold, bold: bonus <= 0, valueKey: const ValueKey('sm_hold')),
                if (bonus > 0) ...[
                  SmSumRow(
                      label: context.tr('sm_incentive_estimate'),
                      amount: bonus,
                      valueKey: const ValueKey('sm_incentive_estimate')),
                  SmSumRow(
                      label: context.tr('sm_after_bonus'),
                      amount: hold - bonus,
                      bold: true,
                      valueKey: const ValueKey('sm_after_bonus')),
                ],
                if (hasWeighed) ...[const SizedBox(height: 8), SmWeighedNote(percent: access.weighHoldPercent)],
                const SizedBox(height: 4),
                Text(context.tr('sm_fee_final_note'), style: TextStyle(fontSize: 13, color: c.ink2)),
                if (short > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    context.tr('sm_wallet_short').replaceAll('{amount}', formatMoney(short)),
                    key: const ValueKey('sm_wallet_short'),
                    style: TextStyle(fontSize: 15, color: c.danger),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    key: const ValueKey('sm_topup'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => widget.openTopUp != null
                        ? widget.openTopUp!(context, short)
                        : openWalletTopUp(Navigator.of(context), suggestedAmount: short),
                    child: Text(context.tr('sm_topup'), style: const TextStyle(fontSize: 16)),
                  ),
                ],
              ]));
            },
          ),
          if (_errorKey != null) ...[
            const SizedBox(height: 12),
            Text(_errorText(context),
                key: const ValueKey('sm_checkout_error'), style: TextStyle(fontSize: 15, color: c.danger)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('sm_confirm'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _submitting || !_baseOk || _shortfall > 0 || _waitBonus ? null : _submit,
            child: _submitting
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(
                    _summary
                        ? context.tr('sm_co_place_total').replaceAll('{amount}', formatMoney(t.holdEstimate - _bonusEstimate))
                        : context.tr('sm_confirm'),
                    key: const ValueKey('sm_confirm_label'),
                    style: const TextStyle(fontSize: 16)),
          ),
        ],
      ),
    ));
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration:
          BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink)),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.controller, required this.label, required this.fieldKey, this.keyboard, this.onChanged});

  final TextEditingController controller;
  final String label;
  final String fieldKey;
  final TextInputType? keyboard;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        key: ValueKey('sm_addr_$fieldKey'),
        controller: controller,
        keyboardType: keyboard,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 16),
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      ),
    );
  }
}

/// Бонус олдиндан ҳисоби шу вақтда келмаса — аввалги тахминга қайтилади (экран осилиб қолмайди).
const Duration kSmBonusPreviewTimeout = Duration(seconds: 8);

/// ЗАХИРА тахмин (сервер ҳисоби келмаганда — эга 2026-12-25; асосий сумма: `previewSupermarketIncentive`).
/// Бонус қоплаши МУМКИН бўлган энг кўп сумма: қолдиқ, товар суммасидан ошмайди (етказиш ҳақи бонусдан эмас —
/// AVA дўкони қоидаси билан бир хил, INFERRED). Якуний қиймат серверда.
int smBonusEstimate({required int incentive, required int goodsTotal}) {
  if (incentive <= 0 || goodsTotal <= 0) return 0;
  return incentive < goodsTotal ? incentive : goodsTotal;
}

/// `INSUFFICIENT_*` хатоси `details` → етишмаган сумма (`required - balance`); номаълум — 0.
int smServerShortfall(Map<String, dynamic> details) {
  final r = details['required'];
  final b = details['balance'];
  if (r is! num || b is! num) return 0;
  final d = r.toInt() - b.toInt();
  return d > 0 ? d : 0;
}

/// AVA бонуси қолдиғи (`users/{uid}.incentiveBalance`, мавжуд [UserRepository.watchWalletBalances]).
/// Телефон йўқ — бўш оқим (бонус ҳисобга олинмайди, хавфсиз томон).
Stream<int> smIncentiveBalanceStream() async* {
  final uid = await walletPhoneId();
  if (uid.isEmpty) return;
  yield* UserRepository().watchWalletBalances(uid).map((b) => b.incentive);
}

/// Слот кўриниши учун ишлатилади (тестларда ҳам).
String smSlotText(SmSlot s, String lang) => s.label(lang);
