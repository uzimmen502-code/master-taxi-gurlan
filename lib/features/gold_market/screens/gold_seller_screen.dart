import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/geo_names.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../core/utils/telegram_link_code.dart' show launchExternalUrl;
import '../../../services/contact_reveal_service.dart';
import '../../deal_chat/open_deal_chat.dart';
import '../../intercity_taxi/intercity_driver_alert_text.dart' show formatPhoneForCallHint;
import '../../markets/domain/market_taxonomy.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/services/tv_clip_owner.dart' show tvMyAuthUid;
import '../data/gold_deps.dart';
import '../domain/gold_market.dart';
import '../gold_labels.dart';
import '../gold_nav.dart';
import '../gold_theme.dart';
import '../widgets/gold_widgets.dart';

/// «Тилла бозори» 5-экран — «Маҳсулот эгаси» (эга 2026-12-18 тасдиқлаган А вариант, `gold_market_screen5.md`).
///
/// Маҳсулот: расм (320), ном, «3,24 г · 585 · Циркон», нарх, «Эълон № XXXXXXXX» (D16). Сотувчи: исм, рақам
/// «+998 •• ••• •• ••» (очилгунча), вилоят ва туман (фақат эълондаги ID/ёрлиқ — манзил ЎЙЛАБ ТОПИЛМАЙДИ), мўлжал
/// (бўлса). «Қўнғироқ қилиш» ва «Рақамни нусхалаш» — иккаласи мавжуд `revealContact` (кунлик чеклов, аудит);
/// очилгач рақам ниқоб ўрнида шу экранда кўринади (фақат хотирада: сақланмайди, логга тушмайди). «Ёзиш» — мавжуд
/// чат оқими. «Манзилни кўриш» — фақат мўлжал бўлса (PROPOSED: харита иловасида «<туман>, <мўлжал>» қидируви;
/// координата сақланмайди). Розилик варианти (Б) ЙЎҚ — эга 2026-12-18. Сотилган/архив/ўчирилган эълон —
/// «Бу маҳсулот энди сотувда эмас», рақам тугмалари яширилади, «Ёзиш» қолади (мавжуд чат оқими ҳал қилади).
class GoldSellerScreen extends StatefulWidget {
  const GoldSellerScreen({super.key, required this.item, this.deps = GoldDeps.live});

  final TvShopItem item;
  final GoldDeps deps;

  @override
  State<GoldSellerScreen> createState() => _GoldSellerScreenState();
}

class _GoldSellerScreenState extends State<GoldSellerScreen> {
  late TvShopItem _item = widget.item;
  late bool _available = widget.item.isActive;
  late final MarketTaxonomy? _taxonomy = widget.deps.cachedTaxonomy;

  /// Очилган рақам (12 рақам) — ФАҚАТ шу экран хотирасида.
  String? _phone;
  bool _revealing = false;
  bool _writeBusy = false;
  String _myUid = '';

  @override
  void initState() {
    super.initState();
    _refresh();
    _loadMe();
  }

  Future<void> _refresh() async {
    try {
      final fresh = await widget.deps.item(widget.item.id);
      if (!mounted) return;
      setState(() {
        if (fresh == null) {
          _available = false;
        } else {
          _item = fresh;
          _available = fresh.isActive;
        }
      });
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_SELLER_REFRESH_FAILED item=${widget.item.id} error=${e.runtimeType}');
    }
  }

  Future<void> _loadMe() async {
    try {
      final raw = widget.deps.myPhone != null
          ? await widget.deps.myPhone!()
          : (await SharedPreferences.getInstance()).getString('user_phone') ?? '';
      final uid = canonicalPhoneId(raw);
      if (mounted && uid != _myUid) setState(() => _myUid = uid);
    } catch (_) {
      // Меҳмон ҳолати — «Ёзиш» босилса рўйхатдан ўтишга чақирилади.
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Рақам: аввал очилган бўлса — шу; бўлмаса сервер (`revealContact`, маҳсулот бўйича). Хато — фойдаланувчи
  /// тилида (ички код — фақат логда, 25-банд).
  Future<String?> _reveal(String action) async {
    final known = _phone;
    if (known != null) return known;
    if (_revealing) return null;
    setState(() => _revealing = true);
    final sw = Stopwatch()..start();
    try {
      final r = await (widget.deps.revealService ?? ContactRevealService())
          .reveal(kind: ContactRevealKind.shopItem, id: _item.id);
      debugPrint('[GoldMarket] GOLD_CONTACT_REVEAL action=$action item=${_item.id} result=ok '
          'free=${r.free} own=${r.own} durationMs=${sw.elapsedMilliseconds}');
      if (mounted) setState(() => _phone = r.phone);
      return r.phone;
    } on ContactRevealException catch (e) {
      debugPrint('[GoldMarket] GOLD_CONTACT_REVEAL action=$action item=${_item.id} result=error errorCode=${e.code}');
      if (!mounted) return null;
      if (e.code == 'TARGET_INACTIVE' || e.code == 'TARGET_NOT_FOUND') setState(() => _available = false);
      var text = context.tr(contactRevealErrorKey(e.code));
      if (e.limit != null) text = text.replaceAll('{limit}', '${e.limit}');
      _snack(text);
      return null;
    } catch (e) {
      debugPrint('[GoldMarket] GOLD_CONTACT_REVEAL action=$action item=${_item.id} result=error '
          'errorCode=REVEAL_FAILED error=${e.runtimeType}');
      if (mounted) _snack(context.tr('tv_market_call_failed'));
      return null;
    } finally {
      if (mounted) setState(() => _revealing = false);
    }
  }

  Future<void> _call() async {
    final phone = await _reveal('call');
    if (phone == null || !mounted) return;
    final ok = await (widget.deps.dial ?? callPhone)(phone);
    if (!ok && mounted) _snack(context.tr('tv_market_call_failed'));
  }

  Future<void> _copy() async {
    final phone = await _reveal('copy');
    if (phone == null || !mounted) return;
    await Clipboard.setData(ClipboardData(text: phoneForCall(phone)));
    if (mounted) _snack(context.tr('gold_number_copied'));
  }

  /// «Ёзиш»: ЎЗ эълонида йўқ — эгалик uid бўйича; uid'и ҳали йўқ эски ҳужжат — телефон бўйича (мавжуд тафсилот каби).
  bool get _showWrite {
    final item = _item;
    if (item.ownerUid.isNotEmpty) return item.ownerUid != tvMyAuthUid();
    return dealChatShowWrite(myUid: _myUid, ownerPhone: item.ownerPhone);
  }

  Future<void> _write() async {
    if (_writeBusy) return;
    setState(() => _writeBusy = true);
    try {
      final custom = widget.deps.openChat;
      if (custom != null) {
        await custom(context, _item);
      } else {
        await openDealChatFlow(context, productId: _item.id, myUid: _myUid, source: DealChatSource.shopItem);
      }
    } finally {
      if (mounted) setState(() => _writeBusy = false);
    }
  }

  /// «Хоразм вилояти, Гурлан тумани» (тасдиқланган 5-экран): фақат эълондаги ID'лар бўйича ҳудуд номлари (тўлиқ);
  /// ном ҳали юкланмаган бўлса — эълондаги туман ёрлиғи. Аниқ манзил ўйлаб топилмайди.
  String _districtText() {
    final lang = context.contentLang;
    final d = GeoNames.districtFull(_item.districtId, lang, fallback: _item.districtLabel).trim();
    final r = GeoNames.region(_item.regionId, lang).trim();
    return [if (r.isNotEmpty) r, if (d.isNotEmpty) d].join(', ');
  }

  Future<void> _map() async {
    final q = [
      GeoNames.district(_item.districtId, context.contentLang, fallback: _item.districtLabel).trim(),
      _item.landmark.trim(),
    ].where((s) => s.isNotEmpty).join(', ');
    final url = 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(q)}';
    final ok = await (widget.deps.openUrl ?? launchExternalUrl)(url);
    if (!ok && mounted) _snack(context.tr('gold_map_failed'));
  }

  Widget _productCard() {
    final item = _item;
    final summary = goldSummaryLine(context, item.attrs, taxonomy: _taxonomy);
    final price = item.priceLabel(context.tr);
    return GoldFrame(
      key: const ValueKey('gold-seller-product'),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.square(dimension: 88, child: GoldNetImage(url: item.thumbAt(0), maxDecode: 320)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: GoldDark.ink, fontSize: 15.5, fontWeight: FontWeight.w700)),
                  if (summary.isNotEmpty)
                    Text(summary, style: const TextStyle(color: GoldDark.gold, fontSize: 13, fontWeight: FontWeight.w600)),
                  if (price.isNotEmpty)
                    Text(price, style: const TextStyle(color: GoldDark.ink, fontSize: 18, fontWeight: FontWeight.w800)),
                  Text(
                    context.tr('gold_listing_no').replaceAll('{no}', goldListingNumber(item.id)),
                    key: const ValueKey('gold-listing-no'),
                    style: const TextStyle(color: GoldDark.muted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(IconData icon, Widget child) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          Icon(icon, color: GoldDark.gold, size: 20),
          const SizedBox(width: 10),
          Expanded(child: child),
        ]),
      );

  Widget _sellerCard() {
    final item = _item;
    final name = item.sellerName.isNotEmpty
        ? item.sellerName
        : (item.ownerName.trim().isNotEmpty ? item.ownerName.trim() : context.tr('gold_seller_label'));
    final phone = _phone;
    return GoldFrame(
      key: const ValueKey('gold-seller-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: ListenableBuilder(
          listenable: GeoNames.revision,
          builder: (context, _) {
            final place = _districtText();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr('gold_seller_label'), style: const TextStyle(color: GoldDark.muted, fontSize: 13)),
                const SizedBox(height: 2),
                Text(name,
                    key: const ValueKey('gold-seller-name'),
                    style: const TextStyle(color: GoldDark.ink, fontSize: 20, fontWeight: FontWeight.w800)),
                if (_available)
                  _row(
                    Icons.phone_outlined,
                    Text(
                      phone == null ? kGoldMaskedPhone : formatPhoneForCallHint(phone),
                      key: const ValueKey('gold-phone'),
                      style: TextStyle(
                        color: phone == null ? GoldDark.muted : GoldDark.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: phone == null ? 1.5 : 0.3,
                      ),
                    ),
                  ),
                if (place.isNotEmpty)
                  _row(Icons.location_on_outlined,
                      Text(place, key: const ValueKey('gold-seller-place'), style: const TextStyle(color: GoldDark.ink, fontSize: 15))),
                if (item.landmark.isNotEmpty)
                  _row(
                    Icons.flag_outlined,
                    Text(context.tr('gold_landmark_value').replaceAll('{text}', item.landmark),
                        key: const ValueKey('gold-seller-landmark'),
                        style: const TextStyle(color: GoldDark.ink, fontSize: 15)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final deps = widget.deps;
    final item = _item;
    final busy = _revealing;
    final write = _showWrite;
    return GoldMarketTheme(
      child: Scaffold(
        backgroundColor: GoldDark.bg,
        appBar: GoldTopBar(
          title: context.tr('gold_seller_screen_title'),
          onFavorites: () => openGoldSelected(context, deps: deps),
          favorites: deps.favorites,
        ),
        body: ListView(
          key: const ValueKey('gold-seller-body'),
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
          children: [
            Text(context.tr('gold_contact_seller'),
                style: const TextStyle(color: GoldDark.ink, fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            _productCard(),
            if (!_available)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: GoldStatusNote(
                  key: const ValueKey('gold-seller-not-for-sale'),
                  text: context.tr('gold_not_for_sale'),
                  icon: Icons.do_not_disturb_alt_rounded,
                ),
              ),
            const SizedBox(height: 12),
            _sellerCard(),
            const SizedBox(height: 16),
            if (_available) ...[
              GoldPillButton(
                key: const ValueKey('gold-call'),
                label: context.tr('gold_call'),
                icon: Icons.call_rounded,
                onTap: busy ? null : _call,
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: GoldPillButton(
                    key: const ValueKey('gold-copy'),
                    label: context.tr('gold_copy_number'),
                    icon: Icons.copy_rounded,
                    primary: false,
                    height: 48,
                    onTap: busy ? null : _copy,
                  ),
                ),
                if (write) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: GoldPillButton(
                      key: const ValueKey('gold-write'),
                      label: context.tr('deal_chat_write'),
                      icon: Icons.chat_bubble_outline_rounded,
                      primary: false,
                      height: 48,
                      onTap: _writeBusy ? null : _write,
                    ),
                  ),
                ],
              ]),
              if (item.landmark.isNotEmpty) ...[
                const SizedBox(height: 10),
                GoldPillButton(
                  key: const ValueKey('gold-map'),
                  label: context.tr('gold_show_location'),
                  icon: Icons.map_outlined,
                  primary: false,
                  height: 48,
                  onTap: _map,
                ),
              ],
              if (_phone == null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: GoldStatusNote(key: const ValueKey('gold-reveal-hint'), text: context.tr('gold_reveal_hint')),
                ),
            ] else if (write)
              GoldPillButton(
                key: const ValueKey('gold-write'),
                label: context.tr('deal_chat_write'),
                icon: Icons.chat_bubble_outline_rounded,
                primary: false,
                height: 48,
                onTap: _writeBusy ? null : _write,
              ),
            const SizedBox(height: 14),
            GoldStatusNote(
              key: const ValueKey('gold-seller-note-full'),
              text: context.tr('gold_seller_note_full'),
              icon: Icons.verified_user_outlined,
            ),
          ],
        ),
      ),
    );
  }
}
