// «Тилла бозори» (эга 2026-12-18): field contract, вазн/нарх/расм сони чегаралари, attrs, ёзув шакли (rules P1 eefe6f97
// шартномаси), расм рўйхати амаллари ва 3 ўлчамли юклаш навбати.
import 'package:ava_gurlan/core/geo/module_geo_policy.dart';
import 'package:ava_gurlan/features/gold_market/domain/gold_listing_write.dart';
import 'package:ava_gurlan/features/gold_market/domain/gold_market.dart';
import 'package:ava_gurlan/features/gold_market/domain/gold_photos.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_storage_service.dart' show ShopPhotoSet;
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:flutter_test/flutter_test.dart';

/// rules `tvShopGoldOwnerKeys()` (feat/gold-rules eefe6f97) — клиент ёзадиган калитлар шу рўйхатдан чиқмаслиги шарт.
const _rulesGoldOwnerKeys = {
  'ownerPhone', 'ownerUid', 'ownerName', 'sellerName', 'title', 'price', 'priceUnit', 'photoUrl', 'photoUrls',
  'photoThumbs', 'photoZoom', 'kind', 'market', 'category', 'attrs', 'regionId', 'taxonomyVersion', 'districtId',
  'districtLabel', 'landmark', 'description', 'clipIds', 'viewCount', 'socialConsent', 'status', 'createdAt',
  'businessId', 'unitWeightG', 'promoRequest',
};

GoldDetailsInput _ok({
  String category = 'rings',
  String title = 'Олтин узук',
  String weight = '3,24',
  String price = '4860000',
  String ringSize = '',
  String chain = '',
  String setKind = '',
  String seller = 'Дилноза',
  String district = 'gurlan',
  String landmark = '',
  String purity = '585',
  String stone = 'cubic_zirconia',
}) =>
    GoldDetailsInput(
      category: category,
      title: title,
      weightText: weight,
      priceText: price,
      purity: purity,
      stone: stone,
      goldColor: 'yellow',
      condition: 'new',
      ringSize: ringSize,
      chainLenText: chain,
      setKind: setKind,
      bargain: 'yes',
      hasDocs: 'no',
      sellerName: seller,
      districtId: district,
      landmark: landmark,
    );

ShopPhotoSet _set(String n) => ShopPhotoSet(thumb: 'https://s/${n}_t.jpg', card: 'https://s/${n}_m.jpg', zoom: 'https://s/${n}_z.jpg');

void main() {
  group('модул ва field contract', () {
    test('gold_market — kKnownModuleIds да, сукут ЁПИҚ (kModulesOpenWhenUnset да йўқ), гео — ҳалқалар', () {
      expect(kKnownModuleIds, contains(kGoldModuleId));
      expect(kModulesOpenWhenUnset.contains(kGoldModuleId), isFalse);
      expect(unsetModuleStatus(kGoldModuleId), ModuleStatus.hidden);
      expect(geoPolicyFor(kGoldModuleId).mode, GeoMode.rings);
      expect(geoPolicyFor(kGoldModuleId).defaultLevel, GeoLevel.nation);
    });

    test('10 бўлим — эга тартибида, ID барқарор; рўйхатлар D2', () {
      expect(kGoldCategoryIds, [
        'earrings', 'rings', 'neck_chains', 'sets', 'bracelet_chains', 'bangles', 'wedding_rings', 'pendants',
        'necklaces', 'other_gold', //
      ]);
      expect(kGoldPurities.last, 'unknown');
      expect(kGoldPurities, contains('585'));
      expect(kGoldStones, containsAll(['none', 'cubic_zirconia', 'unknown']));
      expect(kGoldRingSizes.first, '15');
      expect(kGoldRingSizes.last, '23');
      expect(kGoldRingSizes, hasLength(17));
      expect(kGoldRingSizes, contains('17.5'));
    });

    test('тилла — фақат ўз экранида (Аралаш/«Яқиндаги эълонлар»дан чиқарилади)', () {
      expect(isOwnScreenOnlyMarket(kGoldMarketId), isTrue);
      expect(isOwnScreenOnlyMarket(' gold '), isTrue);
      expect(isOwnScreenOnlyMarket('appliances'), isFalse);
      expect(isOwnScreenOnlyMarket(''), isFalse);
    });
  });

  group('вазн: «3,24» → 3240 мг (float йўқ)', () {
    test('вергул ва нуқта тенг; 3 хонагача каср', () {
      expect(parseGoldWeightMg('3,24'), 3240);
      expect(parseGoldWeightMg('3.24'), 3240);
      expect(parseGoldWeightMg(' 3 '), 3000);
      expect(parseGoldWeightMg('0,001'), 1);
      expect(parseGoldWeightMg('5000'), 5000000);
      expect(parseGoldWeightMg('12,5'), 12500);
    });
    test('нотўғри шакл — null', () {
      for (final s in ['', 'abc', '3,2415', '1,2,3', '-1', '3г', '.5']) {
        expect(parseGoldWeightMg(s), isNull, reason: s);
      }
    });
    test('чегара: 0 → min; 0,001 г → тўғри; 5 000 г → тўғри; 5 000,001 г → max', () {
      expect(validateGoldWeightMg(parseGoldWeightMg('0')), GoldFieldError.min);
      expect(validateGoldWeightMg(parseGoldWeightMg('0,000')), GoldFieldError.min);
      expect(validateGoldWeightMg(parseGoldWeightMg('0,001')), isNull);
      expect(validateGoldWeightMg(parseGoldWeightMg('5000')), isNull);
      expect(validateGoldWeightMg(parseGoldWeightMg('5000,001')), GoldFieldError.max);
      expect(validateGoldWeightMg(null), GoldFieldError.format);
    });
    test('кўрсатиш: охирги ноллар ташланади', () {
      expect(formatGoldWeight(3240), '3,24');
      expect(formatGoldWeight(3000), '3');
      expect(formatGoldWeight(1), '0,001');
      expect(formatGoldWeight(5000000), '5000');
      expect(formatGoldWeight(12500, decimalSep: '.'), '12.5');
    });
  });

  group('нарх (тилла — мажбурий, > 0)', () {
    test('мусбат/манфий/чегара', () {
      expect(validateGoldPrice('4 860 000'), isNull);
      expect(parseGoldPrice('4 860 000'), 4860000);
      expect(validateGoldPrice('1'), isNull);
      expect(validateGoldPrice('999999999'), isNull);
      expect(validateGoldPrice(''), GoldFieldError.required);
      expect(validateGoldPrice('0'), GoldFieldError.min);
      expect(validateGoldPrice('1000000000'), GoldFieldError.format);
      expect(validateGoldPrice('12a'), GoldFieldError.format);
    });
  });

  group('тафсилотлар текшируви', () {
    test('тўғри маълумот — хатосиз', () {
      expect(validateGoldDetails(_ok(ringSize: '17.5')), isEmpty);
    });
    test('мажбурийлар: бўлим, ном, вазн, нарх, сотувчи исми, туман', () {
      final e = validateGoldDetails(const GoldDetailsInput(category: ''));
      expect(e.keys, containsAll([GoldField.category, GoldField.title, GoldField.weight, GoldField.price, GoldField.sellerName, GoldField.district]));
      expect(e[GoldField.weight], GoldFieldError.required);
    });
    test('ном 1 белги — қисқа; 121 — узун; сотувчи 61 — узун; мўлжал 121 — узун', () {
      expect(validateGoldDetails(_ok(title: 'А'))[GoldField.title], GoldFieldError.tooShort);
      expect(validateGoldDetails(_ok(title: 'А' * 121))[GoldField.title], GoldFieldError.tooLong);
      expect(validateGoldDetails(_ok(seller: 'Б' * 61))[GoldField.sellerName], GoldFieldError.tooLong);
      expect(validateGoldDetails(_ok(seller: 'Б' * 60)), isEmpty);
      expect(validateGoldDetails(_ok(landmark: 'М' * 121))[GoldField.landmark], GoldFieldError.tooLong);
      expect(validateGoldDetails(_ok(landmark: 'М' * 120)), isEmpty);
    });
    test('вазн 0 / 5 000,001 — хато', () {
      expect(validateGoldDetails(_ok(weight: '0'))[GoldField.weight], GoldFieldError.min);
      expect(validateGoldDetails(_ok(weight: '5000,001'))[GoldField.weight], GoldFieldError.max);
      expect(validateGoldDetails(_ok(weight: '0,001')), isEmpty);
      expect(validateGoldDetails(_ok(weight: '5 000')), isEmpty);
    });
    test('занжир узунлиги — бўлимга қараб чегара', () {
      expect(validateGoldDetails(_ok(category: 'neck_chains', chain: '45')), isEmpty);
      expect(validateGoldDetails(_ok(category: 'neck_chains', chain: '29'))[GoldField.chainLen], GoldFieldError.min);
      expect(validateGoldDetails(_ok(category: 'neck_chains', chain: '121'))[GoldField.chainLen], GoldFieldError.max);
      expect(validateGoldDetails(_ok(category: 'bracelet_chains', chain: '31'))[GoldField.chainLen], GoldFieldError.max);
      expect(validateGoldDetails(_ok(category: 'bracelet_chains', chain: '14')), isEmpty);
    });
    test('рўйхатда йўқ вариант — хато', () {
      expect(validateGoldDetails(_ok(purity: '586'))[GoldField.option], GoldFieldError.format);
      expect(validateGoldDetails(_ok(ringSize: '15.25'))[GoldField.option], GoldFieldError.format);
      expect(validateGoldDetails(_ok(category: 'sets', setKind: 'bad'))[GoldField.option], GoldFieldError.format);
    });
  });

  group('attrs (field contract)', () {
    test('узук: weight_mg int, ўлчам; занжир/комплект майдонлари йўқ', () {
      final a = buildGoldAttrs(_ok(ringSize: '17.5', chain: '45', setKind: 'other'));
      expect(a, {
        'condition': 'new',
        'purity': '585',
        'gold_color': 'yellow',
        'stone': 'cubic_zirconia',
        'weight_mg': 3240,
        'ring_size': '17.5',
        'has_docs': 'no',
        'bargain': 'yes',
      });
      expect(a['weight_mg'], isA<int>());
    });
    test('бўлим алмашса — бошқа бўлим майдони ёзилмайди', () {
      final a = buildGoldAttrs(_ok(category: 'earrings', ringSize: '17'));
      expect(a.containsKey('ring_size'), isFalse);
      final n = buildGoldAttrs(_ok(category: 'neck_chains', chain: '50'));
      expect(n['chain_len_cm'], 50);
      final s = buildGoldAttrs(_ok(category: 'sets', setKind: 'chain_pendant'));
      expect(s['set_kind'], 'chain_pendant');
    });
    test('танланмаган ихтиёрийлар — ёзилмайди', () {
      final a = buildGoldAttrs(const GoldDetailsInput(category: 'rings', weightText: '1'));
      expect(a, {'weight_mg': 1000});
    });
    test('«3,24 г · 585 · Циркон» қисмлари (D13)', () {
      final p = goldSummaryParts({'weight_mg': 3240, 'purity': '585', 'stone': 'cubic_zirconia'});
      expect(p.weight, '3,24');
      expect(p.purity, '585');
      expect(p.stone, 'cubic_zirconia');
      final none = goldSummaryParts({'purity': 'unknown', 'stone': 'none'});
      expect([none.weight, none.purity, none.stone], [null, null, null]);
    });
  });

  group('расм сони 0 / 1 / 7 / 8', () {
    test('чегаралар', () {
      expect(validateGoldPhotoCount(0), GoldFieldError.required);
      expect(validateGoldPhotoCount(1), isNull);
      expect(validateGoldPhotoCount(7), isNull);
      expect(validateGoldPhotoCount(8), GoldFieldError.max);
    });
  });

  group('ёзув шакли — rules шартномаси (P1 eefe6f97)', () {
    const place = GoldPlace(districtId: 'gurlan', regionId: 'xorazm', districtLabel: 'Гурлан тумани');

    test('янги эълон: pending, market gold, калитлар ⊆ rules рўйхати, showPhone/imported ЙЎҚ, 320/1600 — photoUrls тартибида', () {
      final item = buildGoldNewItem(
        id: 'abc',
        ownerPhone: '998901234567',
        shopName: 'Дўконим',
        input: _ok(ringSize: '17', landmark: 'Бозор олди'),
        place: place,
        photos: [_set('a'), _set('b')],
        taxonomyVersion: 7,
      );
      final m = TvShopRepository.createItemData(item, authUid: 'uid1');
      expect(_rulesGoldOwnerKeys.containsAll(m.keys), isTrue, reason: '${m.keys.toSet().difference(_rulesGoldOwnerKeys)}');
      expect(m.containsKey('showPhone'), isFalse);
      expect(m.containsKey('imported'), isFalse);
      expect(m['status'], 'pending');
      expect(m['market'], 'gold');
      expect(m['category'], 'rings');
      expect(m['price'], 4860000);
      expect(m.containsKey('priceUnit'), isFalse, reason: 'белгиланган нарх — майдон йўқ (rules: \'\' ёки negotiable)');
      expect(m['photoUrl'], 'https://s/a_m.jpg');
      expect(m['photoUrls'], ['https://s/a_m.jpg', 'https://s/b_m.jpg']);
      expect(m['photoThumbs'], ['https://s/a_t.jpg', 'https://s/b_t.jpg']);
      expect(m['photoZoom'], ['https://s/a_z.jpg', 'https://s/b_z.jpg']);
      expect(m['sellerName'], 'Дилноза');
      expect(m['landmark'], 'Бозор олди');
      expect(m['ownerName'], 'Дўконим');
      expect(m['regionId'], 'xorazm');
      expect(m['taxonomyVersion'], 7);
      expect((m['attrs'] as Map)['weight_mg'], 3240);
      expect(m['ownerUid'], 'uid1');
    });

    test('мўлжалсиз — майдон йўқ; бошқа бозор товарида янги майдонлар ёзилмайди (эски шакл)', () {
      final item = buildGoldNewItem(
          id: 'x', ownerPhone: '998901234567', shopName: 'S', input: _ok(), place: place, photos: [_set('a')]);
      expect(item.toMap().containsKey('landmark'), isFalse);
      const other = TvShopItem(
          id: 'o', ownerPhone: '998', ownerName: 'S', title: 'T', price: 1, photoUrl: 'u', kind: 'product', districtId: 'd', districtLabel: '');
      final om = other.toMap();
      for (final k in ['photoThumbs', 'photoZoom', 'sellerName', 'landmark']) {
        expect(om.containsKey(k), isFalse, reason: k);
      }
    });

    TvShopItem old({String status = 'active'}) => TvShopItem.fromMap('g1', {
          'ownerPhone': '998901234567',
          'ownerName': 'S',
          'title': 'Олтин узук',
          'price': 4860000,
          'photoUrl': 'https://s/a_m.jpg',
          'photoUrls': ['https://s/a_m.jpg', 'https://s/b_m.jpg'],
          'photoThumbs': ['https://s/a_t.jpg', 'https://s/b_t.jpg'],
          'photoZoom': ['https://s/a_z.jpg', 'https://s/b_z.jpg'],
          'kind': 'product',
          'districtId': 'gurlan',
          'districtLabel': 'Гурлан тумани',
          'regionId': 'xorazm',
          'market': 'gold',
          'category': 'rings',
          'attrs': buildGoldAttrs(_ok()),
          'sellerName': 'Дилноза',
          'landmark': 'Бозор олди',
          'status': status,
        });

    test('таҳрир: ҳолат/бозор/эга майдонлари ЮБОРИЛМАЙДИ; расм ўзгармаса — расм майдонлари йўқ', () {
      final o = old();
      final p = buildGoldEditPatch(o, input: _ok(landmark: 'Бозор олди'), place: place, photos: goldPhotosOf(o).map((e) => e.remote!).toList());
      expect(_rulesGoldOwnerKeys.containsAll(p.keys), isTrue);
      for (final k in ['status', 'market', 'ownerPhone', 'ownerUid', 'createdAt']) {
        expect(p.containsKey(k), isFalse, reason: k);
      }
      for (final k in ['photoUrl', 'photoUrls', 'photoThumbs', 'photoZoom', 'districtId']) {
        expect(p.containsKey(k), isFalse, reason: k);
      }
      expect(goldEditResubmits(o, p), isFalse, reason: 'ҳеч нарса ўзгармади');
    });

    test('таҳрир: тартиб алмашса — 4 расм майдони БИРГА (rules: 320/1600 фақат photoUrls билан); қайта текширув', () {
      final o = old();
      final sets = goldPhotosOf(o).map((e) => e.remote!).toList().reversed.toList();
      final p = buildGoldEditPatch(o, input: _ok(landmark: 'Бозор олди'), place: place, photos: sets);
      expect(p['photoUrls'], ['https://s/b_m.jpg', 'https://s/a_m.jpg']);
      expect(p['photoUrl'], 'https://s/b_m.jpg');
      expect(p['photoThumbs'], ['https://s/b_t.jpg', 'https://s/a_t.jpg']);
      expect(p['photoZoom'], ['https://s/b_z.jpg', 'https://s/a_z.jpg']);
      expect(goldEditResubmits(o, p), isTrue);
    });

    test('таҳрир: мўлжал олиб ташланса — FieldValue.delete(); туман алмашса — 3 майдон', () {
      final o = old();
      const other = GoldPlace(districtId: 'urganch', regionId: 'xorazm', districtLabel: 'Урганч');
      final p = buildGoldEditPatch(o, input: _ok(landmark: ''), place: other, photos: goldPhotosOf(o).map((e) => e.remote!).toList());
      expect(p['landmark'], isA<FieldValue>());
      expect(p['districtId'], 'urganch');
      expect(p['districtLabel'], 'Урганч');
      expect(p['regionId'], 'xorazm');
      expect(goldEditResubmits(o, p), isTrue);
    });

    test('ҳолат: rejected/sold/archived — снекбар «текширувга» эмас', () {
      final o = old(status: 'sold');
      final p = buildGoldEditPatch(o, input: _ok(title: 'Янги ном'), place: place, photos: goldPhotosOf(o).map((e) => e.remote!).toList());
      expect(goldEditResubmits(o, p), isFalse);
    });

    test('туман ёзуви: «Гурлан тумани, Хоразм» → «Гурлан тумани»', () {
      expect(goldDistrictLabelOf('Гурлан тумани, Хоразм'), 'Гурлан тумани');
      expect(goldDistrictLabelOf('Гурлан'), 'Гурлан');
    });

    test('TvShopItem: янги майдонлар ўқилади; эски ҳужжатда — бўш; thumbAt/zoomAt заҳираси', () {
      final o = old();
      expect(o.sellerName, 'Дилноза');
      expect(o.landmark, 'Бозор олди');
      expect(o.thumbAt(1), 'https://s/b_t.jpg');
      expect(o.zoomAt(0), 'https://s/a_z.jpg');
      final legacy = TvShopItem.fromMap('l', {'photoUrls': ['u1', 'u2'], 'photoThumbs': ['t1']});
      expect(legacy.thumbAt(0), 'u1', reason: 'узунлик мос эмас — 960 px');
      expect(legacy.zoomAt(1), 'u2');
      expect(legacy.sellerName, '');
      expect(TvShopItem.fromMap('b', {'photoThumbs': 'not a list', 'sellerName': 5}).photoThumbs, isEmpty);
    });
  });

  group('расм рўйхати амаллари', () {
    test('movedToFront — муқова', () {
      expect(movedToFront(['a', 'b', 'c'], 2), ['c', 'a', 'b']);
      expect(movedToFront(['a', 'b'], 0), ['a', 'b']);
      expect(movedToFront(['a'], 5), ['a']);
    });
    test('reordered — ReorderableListView маъноси', () {
      expect(reordered(['a', 'b', 'c'], 0, 3), ['b', 'c', 'a']);
      expect(reordered(['a', 'b', 'c'], 2, 0), ['c', 'a', 'b']);
      expect(reordered(['a', 'b', 'c'], 0, 2), ['b', 'a', 'c']);
      expect(reordered(['a', 'b', 'c'], 9, 0), ['a', 'b', 'c']);
    });
  });

  group('GoldPhotoUploads — 3 ўлчам навбати', () {
    test('тартибда тўпламлар; ёзувга юборилмагани ёпилганда УЧАЛА файли билан ўчади', () async {
      final deleted = <String>[];
      var n = 0;
      final u = GoldPhotoUploads(
        uploadSet: (path) async => _set('${path}_${n++}'),
        deleteSet: (urls) async => deleted.addAll(urls),
      );
      u.start(['p1', 'p2']);
      final remote = GoldPhoto.remote(_set('r'));
      final sets = await u.setsFor([const GoldPhoto.local('p2'), remote, const GoldPhoto.local('p1')]);
      expect(sets.map((s) => s.card).toList(), [startsWith('https://s/p2_'), 'https://s/r_m.jpg', startsWith('https://s/p1_')]);
      u.commit([sets[0]]);
      await u.close();
      expect(deleted, hasLength(3), reason: 'p1 тўплами ёзувга юборилмади — t/m/z');
      expect(deleted.every((d) => d.contains('p1_')), isTrue);
    });

    test('юклаш хатоси — setsFor хато отади (сақлаш тўхтайди, асл файл ҳеч қаерга кетмайди)', () async {
      final u = GoldPhotoUploads(uploadSet: (path) async => throw StateError('PHOTO'));
      await expectLater(u.setsFor([const GoldPhoto.local('bad')]), throwsA(isA<StateError>()));
      await u.close();
    });
  });
}
