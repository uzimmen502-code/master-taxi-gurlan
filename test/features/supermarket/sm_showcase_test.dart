// «Маҳсулотлар» витринаси ва бош экран йўналишлари (эга 2026-12-01) — соф ҳисоб.
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_showcase.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sm_fixture.dart';

SmOffer _raw(String id, Map<String, dynamic> extra) => SmOffer.fromMap(id, {
      'name': id,
      'smGroupId': 'onion',
      'unit': 'kg',
      'qtyStep': 0.5,
      'smStatus': 'active',
      'price': 3000,
      'stock': 100,
      ...extra,
    });

void main() {
  group('smGroupSummary', () {
    test('сон — кўринадиганлар (тугаган ҳам), нарх — фақат сотиладиган энг арзон', () {
      final s = smGroupSummary(smOffersFixture().where((o) => o.groupId == 'onion'));
      expect(s.count, 4, reason: 'hidden саналмайди');
      expect(s.cheapest, 4000, reason: 'тугаган 3 000 ҳисобга олинмайди');
      expect(s.samplesOnly, isFalse);
    });

    test('бўш гуруҳ; фақат намуна', () {
      expect(smGroupSummary(const []).isEmpty, isTrue);
      final s = smGroupSummary([_raw('s1', {'smSample': true})]);
      expect(s.count, 1);
      expect(s.cheapest, isNull);
      expect(s.samplesOnly, isTrue);
    });
  });

  group('smShowcaseOffers', () {
    final onion = smOffersFixture().where((o) => o.groupId == 'onion').toList();

    test('арзони аввал; тугагани охирида; яширин йўқ', () {
      expect(smShowcaseOffers(onion).map((o) => o.id), ['o_white', 'o_red_cheap', 'o_red_exp', 'o_red_oos']);
    });

    test('қиммати аввал — тугагани барибир охирида', () {
      expect(smShowcaseOffers(onion, sort: SmOfferSort.priceDesc).map((o) => o.id),
          ['o_red_exp', 'o_red_cheap', 'o_white', 'o_red_oos']);
    });

    test('нав бўйича', () {
      expect(smShowcaseOffers(onion, varietyId: 'white').map((o) => o.id), ['o_white']);
    });

    test('тенг нархда — id бўйича барқарор', () {
      final list = [_raw('b', {}), _raw('a', {})];
      expect(smShowcaseOffers(list).map((o) => o.id), ['a', 'b']);
    });
  });

  test('smPriceRange: кўринадиганлар (тугаган ҳам), яширин эмас; бўш — null', () {
    final onion = smOffersFixture().where((o) => o.groupId == 'onion');
    expect(smPriceRange(onion), (min: 3000, max: 7000));
    expect(smPriceRange(const []), isNull);
  });

  group('smPriceAge (Тошкент куни)', () {
    // 2026-12-01 10:00 Тошкент = 05:00Z.
    final now = DateTime.utc(2026, 12, 1, 5);
    test('бугун / кеча / олдинроқ / номаълум', () {
      expect(smPriceAge(DateTime.utc(2026, 12, 1, 1), now), SmPriceAge.today);
      expect(smPriceAge(DateTime.utc(2026, 11, 30, 10), now), SmPriceAge.yesterday);
      expect(smPriceAge(DateTime.utc(2026, 11, 28), now), SmPriceAge.older);
      expect(smPriceAge(null, now), SmPriceAge.unknown);
    });

    test('чегара: 18:59Z = Тошкент 23:59 (кеча), 19:00Z = Тошкент 00:00 (бугун)', () {
      expect(smPriceAge(DateTime.utc(2026, 11, 30, 18, 59), now), SmPriceAge.yesterday);
      expect(smPriceAge(DateTime.utc(2026, 11, 30, 19), now), SmPriceAge.today);
      expect(smTashkentHhMm(DateTime.utc(2026, 11, 30, 19, 5)), '00:05');
    });
  });

  // Минимум (smMinQty) сервер MIN_QTY'да фақат ҳамкор таклифида текширилади — шу ҳолатлар ҳамкор таклифи (smPartnerKey).
  // Ҳамкорсиз таклиф ва каррали бўлмаган минимум — sm_min_order_test.dart.
  group('smQuickAddQty', () {
    test('энг кичик миқдор = max(қадам, минимум)', () {
      expect(smQuickAddQty(_raw('a', {})), 500);
      expect(smQuickAddQty(_raw('b', {'smMinQty': 2, 'smPartnerKey': 'k1'})), 2000);
    });

    test('сотилмайдиган / намуна / қолдиқ минимумдан кам — null', () {
      expect(smQuickAddQty(_raw('a', {'smStatus': 'out_of_stock'})), isNull);
      expect(smQuickAddQty(_raw('b', {'smSample': true})), isNull);
      expect(smQuickAddQty(_raw('c', {'smMinQty': 5, 'stock': 3, 'smPartnerKey': 'k1'})), isNull);
      expect(smQuickAddQty(_raw('d', {'smMinQty': 3, 'stock': 3, 'smPartnerKey': 'k1'})), 3000, reason: 'чегара: тенг — мумкин');
    });
  });

  test('smLowStock: 10 та минимал миқдордан кам', () {
    expect(smLowStock(_raw('a', {'stock': 4.5})), isTrue);
    expect(smLowStock(_raw('b', {'stock': 5})), isFalse, reason: 'чегара 5 кг = 10 × 0,5');
    expect(smLowStock(_raw('c', {'stock': 0})), isFalse, reason: 'тугаган — бошқа белги');
  });

  group('йўналишлар', () {
    test('сервер бермаса — сукут 5 та: «Озиқ-овқат» = household’дан бошқалари, household → «Уй-рўзғор буюмлари»', () {
      final tx = SmTaxonomy.fromMap({
        'categories': [
          {'id': 'vegetables', 'order': 1, 'groups': []},
          {'id': 'household', 'order': 2, 'groups': []},
          {'id': 'dairy', 'order': 3, 'groups': []},
        ],
      });
      final d = {for (final x in tx.departments) x.id: x};
      expect(tx.departments.map((x) => x.id), kSmDepartmentIds);
      expect(d['food']!.categoryIds, ['vegetables', 'dairy']);
      expect(d['home_goods']!.categoryIds, ['household']);
      expect(d['perfume']!.isOpen, isFalse);
      expect(tx.categoriesOf(d['food']!).map((c) => c.id), ['vegetables', 'dairy']);
    });

    test('сервер берса — серверники; номаълум категория id ташланади; бузуқ ёзув ташланади', () {
      final tx = SmTaxonomy.fromMap({
        'categories': [
          {'id': 'vegetables', 'order': 1, 'groups': []},
        ],
        'departments': [
          {'id': 'b', 'order': 2, 'categoryIds': ['ghost']},
          {'id': 'a', 'order': 1, 'categoryIds': ['vegetables', 'ghost'], 'names': {'uz_Cyrl': 'А'}},
          {'order': 3},
          'bad',
        ],
      });
      expect(tx.departments.map((x) => x.id), ['a', 'b']);
      expect(tx.departments.first.categoryIds, ['vegetables']);
      expect(tx.departments.last.isOpen, isFalse);
    });
  });
}
