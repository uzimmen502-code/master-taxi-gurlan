/// «Нарх қидириш» (AVA AI Plus, эга 2026-11-17) — `assistantPriceSearch` жавоби.
///
/// Нарх ва етказиш ФАҚАТ серверда ҳисобланади (`functions/price_search.js`); бу класс фақат кўрсатади.
/// Якуний нарх буюртма пайтида серверда (мавжуд буюртма занжирлари).
library;

/// Сабаб кодлари — сервер `price_search.REASONS` билан бир хил.
abstract final class PriceDeliveryReason {
  static const tariffNotActive = 'tariff_not_active';
  static const deliveryQuoteRequired = 'delivery_quote_required';
  static const deliveryTooFar = 'delivery_too_far';
  static const buyerLocationMissing = 'buyer_location_missing';
}

class PriceOfferDelivery {
  const PriceOfferDelivery({
    required this.fee,
    required this.fromPrice,
    required this.reason,
    this.tariffVersion,
  });

  /// `null` — нарх ҳали йўқ (тариф йўқ / фаол эмас / маршрут йўқ …) — ўйлаб топилмайди.
  final int? fee;

  /// Вазн номаълум — энг кичик поғона: «≈ X сўмдан», «вазнга қараб ўзгаради».
  final bool fromPrice;
  final String? reason;
  final int? tariffVersion;

  factory PriceOfferDelivery.fromMap(Map<String, dynamic> m) => PriceOfferDelivery(
        fee: (m['fee'] as num?)?.toInt(),
        fromPrice: m['fromPrice'] == true,
        reason: m['reason'] as String?,
        tariffVersion: (m['tariffVersion'] as num?)?.toInt(),
      );
}

/// Супермаркет таклифининг солиштириш нархи (сервер `unitPrice`: 1 кг / 1 л / 1 дона нархи, бутун сўм).
class PriceOfferUnitPrice {
  const PriceOfferUnitPrice({required this.unit, required this.price});

  final String unit;
  final int price;

  static PriceOfferUnitPrice? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final u = raw['unit'];
    final p = raw['price'];
    if (u is! String || u.isEmpty || p is! num || p <= 0) return null;
    return PriceOfferUnitPrice(unit: u, price: p.toInt());
  }
}

class PriceOffer {
  const PriceOffer({
    required this.id,
    required this.source,
    required this.wholesale,
    required this.title,
    required this.photoUrl,
    required this.sellerName,
    required this.ownerPhone,
    required this.sellerDistrictId,
    required this.sellerRegionId,
    required this.price,
    required this.priceUnit,
    required this.priceFrom,
    required this.unit,
    required this.qty,
    required this.moq,
    required this.packLabel,
    required this.goodsTotal,
    required this.delivery,
    required this.total,
    required this.totalFrom,
    required this.listedAt,
    required this.sponsored,
    this.supermarket = false,
    this.smGroupId = '',
    this.qtyMilli,
    this.unitPrice,
    this.weighed = false,
  });

  static const sourceShopItems = 'tv_shop_items';
  static const sourceWholesale = 'wholesale_products';

  /// AVA Супермаркет (эга 2026-12-18; сервер `kind: 'supermarket'`, `includeSupermarket: true` юборилганда).
  static const sourceSupermarket = 'platform_products';
  static const kindSupermarket = 'supermarket';

  final String id;
  final String source;

  /// «улгуржи» (wholesale_products) / «чакана» (tv_shop_items).
  final bool wholesale;

  /// AVA Супермаркет таклифи: ҳамкор исми ва телефони ЙЎҚ (оферта 10-банди), ёзиш тугмаси йўқ, Супермаркетда очилади.
  final bool supermarket;

  /// Супермаркет гуруҳи (таклиф тафсилоти шу гуруҳ ичида очилади).
  final String smGroupId;

  /// Энг кам буюртма миқдори (миллибирлик: 500 = 0,5 кг). `qty` эмас — у бутун сонга айланиб 0,5 → 0 бўларди.
  final int? qtyMilli;

  /// Солиштириш нархи (1 кг/л/дона); йўқ — `null`.
  final PriceOfferUnitPrice? unitPrice;

  /// Тортиладиган маҳсулот (якуний нарх тортилгач).
  final bool weighed;
  final String title;
  final String photoUrl;
  final String sellerName;
  final String ownerPhone;
  final String sellerDistrictId;
  final String sellerRegionId;
  final int price;
  final String priceUnit;
  final bool priceFrom;
  final String unit;
  final int qty;
  final int? moq;
  final String packLabel;
  final int goodsTotal;
  final PriceOfferDelivery delivery;
  final int? total;
  final bool totalFrom;
  final DateTime? listedAt;
  final bool sponsored;

  factory PriceOffer.fromMap(Map<String, dynamic> m) {
    final listed = (m['listedAt'] as num?)?.toInt();
    final sm = m['kind'] == kindSupermarket;
    final qm = m['qtyMilli'];
    return PriceOffer(
      id: (m['id'] ?? '') as String,
      source: (m['source'] ?? '') as String,
      wholesale: m['kind'] == 'wholesale',
      supermarket: sm,
      smGroupId: sm && m['smGroupId'] is String ? m['smGroupId'] as String : '',
      qtyMilli: sm && qm is num && qm > 0 ? qm.toInt() : null,
      unitPrice: sm ? PriceOfferUnitPrice.fromMap(m['unitPrice']) : null,
      weighed: sm && m['weighed'] == true,
      title: (m['title'] ?? '') as String,
      photoUrl: (m['photoUrl'] ?? '') as String,
      // Супермаркет: ҳамкор исми ва телефони ҳеч қачон кўрсатилмайди (сервер бермаса ҳам — шу ерда ҳам қулф).
      sellerName: sm ? '' : (m['sellerName'] ?? '') as String,
      ownerPhone: sm ? '' : (m['ownerPhone'] ?? '') as String,
      sellerDistrictId: (m['sellerDistrictId'] ?? '') as String,
      sellerRegionId: (m['sellerRegionId'] ?? '') as String,
      price: (m['price'] as num?)?.toInt() ?? 0,
      priceUnit: (m['priceUnit'] ?? '') as String,
      priceFrom: m['priceFrom'] == true,
      unit: (m['unit'] ?? '') as String,
      qty: (m['qty'] as num?)?.toInt() ?? 1,
      moq: (m['moq'] as num?)?.toInt(),
      packLabel: (m['packLabel'] ?? '') as String,
      goodsTotal: (m['goodsTotal'] as num?)?.toInt() ?? 0,
      delivery: PriceOfferDelivery.fromMap(
          m['delivery'] is Map ? Map<String, dynamic>.from(m['delivery'] as Map) : const {}),
      total: (m['total'] as num?)?.toInt(),
      totalFrom: m['totalFrom'] == true,
      listedAt: listed == null || listed <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(listed),
      sponsored: m['sponsored'] == true,
    );
  }
}

class PriceSearchResult {
  const PriceSearchResult({required this.offers, required this.partial, this.supermarketStatus = ''});

  final List<PriceOffer> offers;

  /// Ҳамма сўз мос келган таклиф йўқ — яқинлари кўрсатилди.
  final bool partial;

  /// Супермаркет манбаи ҳолати (сервер: not_requested | ok | module_closed | tariff_not_configured); эски сервер — ''.
  final String supermarketStatus;

  factory PriceSearchResult.fromMap(Map<String, dynamic> m) {
    final raw = m['offers'];
    return PriceSearchResult(
      offers: raw is List
          ? raw.whereType<Map>().map((o) => PriceOffer.fromMap(Map<String, dynamic>.from(o))).toList()
          : const [],
      partial: m['partial'] == true,
      supermarketStatus: m['supermarketStatus'] is String ? m['supermarketStatus'] as String : '',
    );
  }
}
