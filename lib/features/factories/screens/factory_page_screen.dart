import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/geo/geo_names.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../supermarket/partner/sm_partner_registration.dart' show SmPartnerOfferTile;
import '../../../core/utils/formatters.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../models/job_ad.dart';
import '../../../repositories/jobs_repository.dart';
import '../../business_map/domain/business.dart';
import '../../business_map/domain/business_subtypes.dart';
import '../../business_map/screens/business_products_screen.dart';
import '../../deal_chat/open_deal_chat.dart';
import '../../tv_market/domain/listing_status_view.dart';
import '../../tv_market/models/tv_clip.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/repositories/tv_clips_repository.dart';
import '../../tv_market/repositories/tv_shop_repository.dart';
import '../../tv_market/screens/product_clip_player_screen.dart' show openProductClip;
import '../../tv_market/screens/tv_shop_item_detail_screen.dart';
import '../../vacancies/domain/job_vacancy.dart';
import '../../vacancies/screens/vacancies_screen.dart';
import '../../vacancies/screens/vacancy_detail_screen.dart';
import '../../wholesale/models/wholesale_product.dart';
import '../../wholesale/models/wholesale_seller.dart';
import '../../wholesale/open_wholesale_seller.dart';
import '../../wholesale/repositories/wholesale_products_repository.dart';
import '../../wholesale/repositories/wholesale_sellers_repository.dart';
import '../../wholesale/screens/wholesale_product_detail_screen.dart';
import '../../wholesale/screens/wholesale_seller_products_screen.dart';
import '../../wholesale/utils/wholesale_labels.dart';
import '../domain/factory_profile.dart';
import 'factory_manage_screen.dart';

/// Завод саҳифаси (эга 2026-11-28; 2026-11-29 «барчасини тузат»): ҳақида, жойлашув, телефон, маҳсулотлар, видеолар,
/// вакансиялар, Улгуржи.
///
/// * Маҳсулотлар — ФАҚАТ заводнинг ЎЗИНИКИ: шу объект каталоги (`tv_shop_items.businessId`) + эга тасдиқланган
///   Улгуржи сотувчиси бўлса — унинг ЎЗ Улгуржи маҳсулотлари ДАРРОВ (калитсиз, эга 2026-11-29; AVA `pp_*` нусхаларисиз).
///   «Улгуржида сотиш» калити фақат «Улгуржи дўконини очиш» блокини бошқаради.
///   Нарх ҳар плиткада. Эгага — текширувдаги/рад этилганлари ҳам (ҳолат белгиси билан) ва «Маҳсулот қўшиш».
/// * Видеолар — фақат шу заводнинг маҳсулотларига БИРИКТИРИЛГАН клиплар (юклашда боғланади); бошқаси кўрсатилмайди.
/// * Телефон кўринади (эга 2026-11-29: «тузат кўриниб турсин»), «Ёзиш» чати ҳам қолади.
class FactoryPageScreen extends StatefulWidget {
  const FactoryPageScreen({
    super.key,
    required this.business,
    this.myUid,
    this.loadProducts,
    this.loadWholesale,
    this.loadClips,
    this.loadVacancies,
    this.loadSeller,
    this.openProducts,
  });

  final Business business;

  @visibleForTesting
  final String? myUid;

  /// Тест учун: каталог ([ownerView] — эга: ҳамма ҳолатлар).
  @visibleForTesting
  final Future<List<TvShopItem>> Function(Business b, bool ownerView)? loadProducts;

  /// Тест учун: эганинг Улгуржи маҳсулотлари.
  @visibleForTesting
  final Future<List<WholesaleProduct>> Function(Business b)? loadWholesale;

  /// Тест учун: бириктирилган клиплар (ID'лар бўйича).
  @visibleForTesting
  final Future<List<TvClip>> Function(Business b, List<String> clipIds)? loadClips;
  @visibleForTesting
  final Future<List<JobAd>> Function(Business b)? loadVacancies;
  @visibleForTesting
  final Future<WholesaleSeller?> Function(Business b)? loadSeller;

  /// Тест учун: эга «Маҳсулот қўшиш» ([BusinessProductsScreen] ўрнига).
  @visibleForTesting
  final Future<void> Function(BuildContext context, Business b, bool openForm)? openProducts;

  @override
  State<FactoryPageScreen> createState() => _FactoryPageScreenState();
}

/// Плитка: каталог маҳсулоти ёки Улгуржи маҳсулоти — битта рўйхатда.
class _Tile {
  const _Tile({required this.key, required this.title, required this.image, required this.price, this.badgeKey, required this.open});
  final String key;
  final String title;
  final String image;
  final String price;
  final String? badgeKey;
  final void Function(BuildContext context) open;
}

class _FactoryPageScreenState extends State<FactoryPageScreen> {
  late final String _me =
      widget.myUid ?? canonicalPhoneId(FirebaseAuth.instance.currentUser?.phoneNumber ?? '');
  late Business _b = widget.business;
  List<TvShopItem> _products = const [];
  List<WholesaleProduct> _wholesale = const [];
  List<TvClip> _clips = const [];
  List<JobAd> _vacancies = const [];
  WholesaleSeller? _seller;
  bool _loaded = false;

  bool get _isOwner => _me.isNotEmpty && canonicalPhoneId(_b.ownerId) == _me;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static Future<T> _safe<T>(Future<T> Function() f, T fallback, String code) async {
    try {
      return await f();
    } catch (e) {
      debugPrint('[FactoryPage] $code: $e');
      return fallback;
    }
  }

  Future<void> _load() async {
    final b = _b;
    final o = b.factoryOptions;
    final owner = _isOwner;
    final results = await Future.wait<Object?>([
      _safe(
          () => widget.loadProducts?.call(b, owner) ??
              TvShopRepository().fetchByBusiness(b.id, ownerPhone: b.ownerId, onlyActive: !owner),
          const <TvShopItem>[],
          'FACTORY_PRODUCTS_FAILED'),
      o.publishVacancies
          ? _safe(
              () => widget.loadVacancies?.call(b) ??
                  JobsRepository().fetchEmployerVacancies(JobVacancy.employerKeyOf('business', b.id)),
              const <JobAd>[],
              'FACTORY_VACANCIES_FAILED')
          : Future.value(const <JobAd>[]),
      // Сотувчи ҳолати ҲАР ДОИМ (эга 2026-11-29 «шу он»: тасдиқланган сотувчининг Улгуржи маҳсулотлари дарров кўринади).
      _safe(() => widget.loadSeller?.call(b) ?? WholesaleSellersRepository().fetchByPhone(b.ownerId), null,
          'FACTORY_SELLER_FAILED'),
    ]);
    final products = results[0] as List<TvShopItem>;
    final seller = results[2] as WholesaleSeller?;
    // «Улгуржида сотиш» калити бу ерда ТЕКШИРИЛМАЙДИ — у фақат «Улгуржи дўконини очиш» блокини бошқаради.
    final wholesale = seller != null && seller.isApproved
        ? WholesaleProduct.forAralash(await _safe(
            () => widget.loadWholesale?.call(b) ??
                WholesaleProductsRepository()
                    .watchActiveBySeller(b.ownerId, market: WholesaleProduct.marketWholesale)
                    .first,
            const <WholesaleProduct>[],
            'FACTORY_WHOLESALE_FAILED'))
        : const <WholesaleProduct>[];
    final clipIds = <String>[
      for (final p in products)
        if (p.isActive) ...p.clipIds,
      for (final w in wholesale) ...w.videoClipIds,
    ];
    final clips = o.showVideos && clipIds.isNotEmpty
        ? await _safe(
            () async => (await (widget.loadClips?.call(b, clipIds) ??
                    TvClipsRepository().fetchByIds(clipIds, ownerPhone: b.ownerId)))
                .where((c) => c.isActive && c.isPlayable)
                .take(10)
                .toList(),
            const <TvClip>[],
            'FACTORY_CLIPS_FAILED')
        : const <TvClip>[];
    if (!mounted) return;
    setState(() {
      _products = products;
      _vacancies = results[1] as List<JobAd>;
      _seller = seller;
      _wholesale = wholesale;
      _clips = clips;
      _loaded = true;
    });
  }

  Future<void> _manage() async {
    final updated = await Navigator.of(context).push<Business>(
      MaterialPageRoute(
        builder: (_) => FactoryManageScreen(
          business: _b,
          // Завод ўчирилди — унинг саҳифаси ҳам ёпилади (эга 2026-12-03).
          onDeleted: () {
            if (mounted) Navigator.of(context).maybePop();
          },
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _b = updated);
      await _load();
    }
  }

  /// Эга: каталог (бўш бўлса — янги маҳсулот формаси дарҳол). Қайтгач рўйхат янгиланади.
  Future<void> _openProducts() async {
    final b = _b;
    final openForm = _products.isEmpty && !b.isBlocked;
    final custom = widget.openProducts;
    if (custom != null) {
      await custom(context, b, openForm);
    } else {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => BusinessProductsScreen(business: b, openFormOnStart: openForm),
      ));
    }
    if (mounted) await _load();
  }

  Future<void> _call() async {
    final ok = await callPhone(_b.phone);
    if (ok || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('tv_market_call_failed'))));
  }

  Widget _title(String key, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Row(children: [
          Expanded(child: Text(context.tr(key), style: AvaText.homeCardTitle.copyWith(color: context.ava.ink))),
          if (trailing != null) trailing,
        ]),
      );

  List<_Tile> _tiles() {
    final tr = context.tr;
    return [
      for (final p in _products)
        _Tile(
          key: 'p_${p.id}',
          title: p.title,
          image: p.coverPhotoUrl,
          price: p.priceLabel(tr),
          badgeKey: p.isActive ? null : listingStatusView(p).labelKey,
          open: (ctx) => Navigator.of(ctx).push<void>(MaterialPageRoute(
            builder: (_) => TvShopItemDetailScreen(item: p, similarPool: [for (final x in _products) if (x.isActive) x]),
          )),
        ),
      for (final w in _wholesale)
        _Tile(
          key: 'w_${w.id}',
          title: w.title,
          image: w.imageUrls.isEmpty ? '' : w.imageUrls.first,
          price: wholesalePriceLine(context, w),
          badgeKey: 'factory_badge_wholesale',
          open: (ctx) => Navigator.of(ctx).push<void>(MaterialPageRoute(
            builder: (_) => WholesaleProductDetailScreen(product: w, catalog: _wholesale),
          )),
        ),
    ];
  }

  Widget _tile(_Tile t) {
    final c = context.ava;
    return InkWell(
      key: ValueKey('factory_tile_${t.key}'),
      onTap: () => t.open(context),
      child: SizedBox(
        width: 128,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 128,
              height: 96,
              child: Stack(fit: StackFit.expand, children: [
                t.image.isEmpty
                    ? ColoredBox(color: c.surface2, child: Icon(Icons.inventory_2_outlined, color: c.ink3))
                    : Image.network(t.image, fit: BoxFit.cover, errorBuilder: (_, __, ___) => ColoredBox(color: c.surface2)),
                if (t.badgeKey != null)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                      child: Text(context.tr(t.badgeKey!), style: const TextStyle(color: Colors.white, fontSize: 10)),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 4),
          Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          if (t.price.isNotEmpty)
            Text(t.price,
                key: ValueKey('factory_price_${t.key}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final b = _b;
    final lang = context.contentLang;
    final district = GeoNames.district(b.districtId, lang);
    final seller = _seller;
    final tiles = _tiles();
    final subtype = b.subtype.isEmpty ? '' : BusinessSubtypes.display(b.subtype, lang, category: b.category);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(b.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (_isOwner)
            IconButton(
              key: const ValueKey('factory_manage'),
              tooltip: context.tr('factory_manage_title'),
              icon: const Icon(Icons.tune_rounded),
              onPressed: _manage,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(children: [
            Icon(b.category.icon, color: b.category.color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(subtype.isNotEmpty ? subtype : context.tr(b.category.labelKey),
                  key: const ValueKey('factory_subtype'), style: TextStyle(color: c.ink2)),
            ),
          ]),
          if (showsVerifiedProducerBadge(b)) ...[
            const SizedBox(height: 8),
            const VerifiedProducerBadge(),
          ],
          // Эга 2026-12-03 («ҳамкорлик таклифи»): эгасига — ҳамма жойдаги ягона Супермаркет ҳамкорлик картаси.
          if (_isOwner && !b.isBlocked && ServiceConfigHolder.isVisible('supermarket')) ...[
            const SizedBox(height: 12),
            SmPartnerOfferTile(businessId: b.id, showForPartners: true),
          ],
          // ── Ҳақида ──
          _title('factory_about'),
          Text(b.description.isNotEmpty ? b.description : context.tr('factory_no_description'),
              key: const ValueKey('factory_description')),
          if (b.openingHours.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('${context.tr('factory_hours')}: ${b.openingHours}', style: TextStyle(color: c.ink2)),
          ],
          // ── Жойлашув ва алоқа ──
          _title('factory_location'),
          Text([if (b.address.isNotEmpty) b.address, if (district.isNotEmpty) district].join(', ').ifEmpty(
              context.tr('factory_online'))),
          if (b.phone.isNotEmpty) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: _call,
              child: Row(children: [
                Icon(Icons.phone_outlined, size: 18, color: c.ink2),
                const SizedBox(width: 6),
                Text(b.phone, key: const ValueKey('factory_phone'), style: TextStyle(color: c.ink, fontWeight: FontWeight.w600)),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (b.phone.isNotEmpty && !_isOwner)
              FilledButton.icon(
                key: const ValueKey('factory_call'),
                onPressed: _call,
                icon: const Icon(Icons.call_rounded, size: 18),
                label: Text(context.tr('bizmap_call')),
              ),
            if (!_isOwner && dealChatShowWrite(myUid: _me, ownerPhone: b.ownerId))
              OutlinedButton.icon(
                key: const ValueKey('factory_write'),
                onPressed: () => openDealChatFlow(context, productId: b.id, myUid: _me, source: DealChatSource.business),
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                label: Text(context.tr('factory_write')),
              ),
          ]),
          // ── Маҳсулотлар (фақат заводнинг ўзиники) ──
          _title(
            'factory_products',
            trailing: _isOwner && !b.isBlocked
                ? TextButton.icon(
                    key: const ValueKey('factory_add_product'),
                    onPressed: _openProducts,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(context.tr(_products.isEmpty ? 'factory_add_product' : 'factory_manage_products')),
                  )
                : null,
          ),
          if (!_loaded)
            const LinearProgressIndicator()
          else if (tiles.isEmpty)
            Text(context.tr(_isOwner ? 'factory_no_products_owner' : 'factory_no_products'),
                key: const ValueKey('factory_no_products'), style: TextStyle(color: c.ink2))
          else
            SizedBox(
              height: 168,
              child: ListView.separated(
                key: const ValueKey('factory_products_list'),
                scrollDirection: Axis.horizontal,
                itemCount: tiles.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, i) => _tile(tiles[i]),
              ),
            ),
          // ── Видеолар (завод ёқса; фақат маҳсулотларга бириктирилган) ──
          if (b.factoryOptions.showVideos && _clips.isNotEmpty) ...[
            _title('factory_videos'),
            for (final clip in _clips)
              ListTile(
                key: ValueKey('factory_clip_${clip.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.play_circle_outline_rounded),
                title: Text(clip.title.isNotEmpty ? clip.title : context.tr('factory_video'),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                // Эга 2026-12-07: ФАҚАТ шу маҳсулот видеоси (битта клип режими, лента эмас).
                onTap: () => openProductClip(context, clip: clip),
              ),
          ],
          // ── Вакансиялар (завод ёқса) ──
          if (b.factoryOptions.publishVacancies) ...[
            _title('factory_vacancies'),
            if (_vacancies.isEmpty)
              Text(context.tr('factory_no_vacancies'), style: TextStyle(color: c.ink2))
            else
              for (final v in _vacancies) ...[
                VacancyCard(
                  ad: v,
                  onTap: () => Navigator.of(context)
                      .push<void>(MaterialPageRoute(builder: (_) => VacancyDetailScreen(ad: v))),
                ),
                const SizedBox(height: 8),
              ],
          ],
          // ── Улгуржи ──
          if (b.factoryOptions.sellWholesale && seller != null && seller.isApproved) ...[
            _title('factory_wholesale'),
            FilledButton.tonalIcon(
              key: const ValueKey('factory_wholesale_open'),
              onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => WholesaleSellerProductsScreen(sellerId: seller.phone, sellerName: seller.companyName),
              )),
              icon: const Icon(Icons.inventory_rounded),
              label: Text(context.tr('factory_wholesale_open')),
            ),
          ] else if (_isOwner && b.factoryOptions.sellWholesale && _loaded) ...[
            // Эга ёққан, лекин тасдиқланган Улгуржи сотувчиси эмас — тушунтириш ва йўл.
            _title('factory_wholesale'),
            Text(context.tr('factory_wholesale_need_seller'),
                key: const ValueKey('factory_wholesale_need_seller'), style: TextStyle(color: c.ink2)),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('factory_wholesale_register'),
              onPressed: () => Navigator.of(context)
                  .push<void>(MaterialPageRoute(builder: (_) => WholesaleSellerScreen(phone: b.ownerId))),
              icon: const Icon(Icons.storefront_rounded),
              label: Text(context.tr('factory_wholesale_register')),
            ),
          ],
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// «Тасдиқланган ишлаб чиқарувчи» нишони.
class VerifiedProducerBadge extends StatelessWidget {
  const VerifiedProducerBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: const ValueKey('factory_verified_badge'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: c.okSoft, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.verified_rounded, size: 16, color: c.ok),
          const SizedBox(width: 4),
          Text(context.tr('factory_verified'), style: TextStyle(color: c.ok, fontWeight: FontWeight.w600, fontSize: 12)),
        ]),
      ),
    );
  }
}
