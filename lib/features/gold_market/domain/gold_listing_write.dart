import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:flutter/foundation.dart' show listEquals, mapEquals;

import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/services/tv_storage_service.dart' show ShopPhotoSet;
import 'gold_market.dart';

/// Тилла эълони ёзувлари (соф — тестланади). Ёзишнинг ўзи мавжуд [TvShopRepository] (`createItem` — идемпотент ID,
/// `updateItem`) орқали; модерация, 30 кун, тозалаш, қидирув — мавжуд сервер (P1 тилла текширувини қўшади).

/// Жой: туман + вилоят (ҳужжатдаги `districtLabel` — фақат туман номи, бошқа бозорлар каби).
class GoldPlace {
  const GoldPlace({required this.districtId, required this.regionId, required this.districtLabel});

  final String districtId;
  final String regionId;
  final String districtLabel;
}

/// Туман танлагичи ёзуви «Гурлан тумани, Хоразм» → ҳужжат учун «Гурлан тумани».
String goldDistrictLabelOf(String pickerLabel) => pickerLabel.split(', ').first.trim();

/// Янги тилла эълони: ҳолат `pending` (олдиндан модерация, бошқа бозорлар каби), `market: gold`, расмлар 3 ўлчамда.
TvShopItem buildGoldNewItem({
  required String id,
  required String ownerPhone,
  required String shopName,
  required GoldDetailsInput input,
  required GoldPlace place,
  required List<ShopPhotoSet> photos,
  int taxonomyVersion = 0,
}) {
  final cards = [for (final p in photos) p.card];
  return TvShopItem(
    id: id,
    ownerPhone: ownerPhone,
    ownerName: shopName,
    title: input.title.trim(),
    price: parseGoldPrice(input.priceText) ?? 0,
    photoUrl: cards.isEmpty ? '' : cards.first,
    photoUrls: cards,
    photoThumbs: [for (final p in photos) p.thumb],
    photoZoom: [for (final p in photos) p.zoom],
    kind: 'product',
    districtId: place.districtId,
    districtLabel: place.districtLabel,
    regionId: place.regionId,
    description: input.description.trim(),
    status: 'pending',
    market: kGoldMarketId,
    category: input.category,
    attrs: buildGoldAttrs(input),
    taxonomyVersion: taxonomyVersion,
    sellerName: input.sellerName.trim(),
    landmark: input.landmark.trim(),
  );
}

/// Таҳрир патчи: фақат контент майдонлари (ҳолат, бозор, эга майдонлари ЮБОРИЛМАЙДИ — rules/сервер). Расмлар
/// рўйхати ўзгармаган бўлса — расм майдонлари юборилмайди. Олиб ташланган мўлжал — ўчирилади.
Map<String, dynamic> buildGoldEditPatch(
  TvShopItem old, {
  required GoldDetailsInput input,
  required GoldPlace place,
  required List<ShopPhotoSet> photos,
}) {
  final cards = [for (final p in photos) p.card];
  final thumbs = [for (final p in photos) p.thumb];
  final zoom = [for (final p in photos) p.zoom];
  final oldCards = old.displayPhotos;
  final photosChanged = !listEquals(oldCards, cards) ||
      !listEquals([for (var i = 0; i < oldCards.length; i++) old.thumbAt(i)], thumbs) ||
      !listEquals([for (var i = 0; i < oldCards.length; i++) old.zoomAt(i)], zoom);
  final landmark = input.landmark.trim();
  return {
    'title': input.title.trim(),
    'price': parseGoldPrice(input.priceText) ?? 0,
    'description': input.description.trim(),
    'category': input.category,
    'attrs': buildGoldAttrs(input),
    'sellerName': input.sellerName.trim(),
    if (landmark.isNotEmpty) 'landmark': landmark else if (old.landmark.isNotEmpty) 'landmark': FieldValue.delete(),
    if (place.districtId != old.districtId || place.regionId != old.regionId) ...{
      'districtId': place.districtId,
      'districtLabel': place.districtLabel,
      'regionId': place.regionId,
    },
    if (photosChanged) ...{
      'photoUrl': cards.first,
      'photoUrls': cards,
      'photoThumbs': thumbs,
      'photoZoom': zoom,
    },
  };
}

/// Таҳрирдан кейин эълон қайта текширувга тушадими (снекбар матни; ҳолатни сервер ўзгартиради): тилла учун ҳар
/// қандай контент ўзгариши (матн, нарх, бўлим, майдонлар, расм, исм, мўлжал, жой) — `active`/`expired`/`pending`да.
bool goldEditResubmits(TvShopItem old, Map<String, dynamic> patch) {
  if (!const {'active', 'expired', 'pending'}.contains(old.status)) return false;
  final attrs = patch['attrs'];
  return old.title != patch['title'] ||
      old.price != patch['price'] ||
      old.description != patch['description'] ||
      old.category != patch['category'] ||
      (attrs is Map && !mapEquals(old.attrs, Map<String, Object?>.from(attrs))) ||
      old.sellerName != patch['sellerName'] ||
      (patch.containsKey('landmark') && (patch['landmark'] is! String || old.landmark != patch['landmark'])) ||
      patch.containsKey('districtId') ||
      patch.containsKey('photoUrls');
}
