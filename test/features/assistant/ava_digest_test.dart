// «Бугун AVA'да» (эга 2026-12-15 / 2026-12-17): кун қоидаси (1–7 катта, 8-кундан ихчам кунига бир марта),
// бўш бўлим/қатор яширин, имкониятлар персона тартибида (≤ 3), кун таклифлари жинс/ёш/машина бўйича (18 дан кичикка
// йўқ), нарх қаторидаги «<Туман>дан» белгиси (`d`), маълумот қатлами (2 get + нарх индекси, 1 соат кэш, getMyDigest
// соатига 1), 3 тилда калитлар.
import 'package:ava_gurlan/features/assistant/digest/ava_digest_model.dart';
import 'package:ava_gurlan/features/assistant/digest/ava_digest_repository.dart';
import 'package:ava_gurlan/features/assistant/digest/ava_digest_view.dart';
import 'package:ava_gurlan/features/assistant/tour/ava_tour_model.dart' show AvaTourPersona;
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

List<String> _ids(List<AvaDigestOffer> l) => [for (final o in l) o.id];

/// Калитли виджет матни (калит `Text`да ёки унинг ичидаги биринчи `Text`).
String _textOf(WidgetTester t, String key) {
  final f = find.byKey(ValueKey(key));
  final w = t.widget(f);
  return w is Text ? w.data! : t.widget<Text>(find.descendant(of: f, matching: find.byType(Text)).first).data!;
}

class _FakeApi implements AvaDigestApi {
  _FakeApi({this.docs = const {}, this.personal = const {}, this.failPersonal = false, this.failDocs = false});

  final Map<String, Map<String, dynamic>> docs;
  final Map<String, dynamic> personal;
  final bool failPersonal;
  final bool failDocs;
  final gets = <String>[];
  final digestCalls = <List<String>>[];

  @override
  Future<Map<String, dynamic>?> getDoc(String collection, String id) async {
    gets.add('$collection/$id');
    if (failDocs) throw Exception('offline');
    return docs['$collection/$id'];
  }

  @override
  Future<Map<String, dynamic>> myDigest(List<String> terms) async {
    digestCalls.add(terms);
    if (failPersonal) throw Exception('unavailable');
    return personal;
  }
}

void main() {
  group('кун рақами ва кўрсатиш қоидаси', () {
    final start = DateTime(2026, 12, 1, 23, 50);
    test('биринчи кун — 1; 7-кун — 7; 8-кун — 8 (календар кунлари бўйича)', () {
      expect(avaDigestDayNumber(start, DateTime(2026, 12, 1, 23, 59)), 1);
      expect(avaDigestDayNumber(start, DateTime(2026, 12, 2, 0, 5)), 2);
      expect(avaDigestDayNumber(start, DateTime(2026, 12, 7, 12)), 7);
      expect(avaDigestDayNumber(start, DateTime(2026, 12, 8, 1)), 8);
    });
    test('соат орқага сурилган (бошланиш келажакда) — 1-кун', () {
      expect(avaDigestDayNumber(start, DateTime(2026, 11, 30)), 1);
    });
    test('1–7 кун — ҳар очилишда катта (шу очилишда кўрсатилган бўлса — йўқ)', () {
      for (var d = 1; d <= kAvaDigestBigDays; d++) {
        expect(avaDigestShowMode(day: d, shownThisSession: false, lastCompactDay: '2026-12-17', today: '2026-12-17'),
            AvaDigestShow.big,
            reason: 'кун $d');
        expect(avaDigestShowMode(day: d, shownThisSession: true, lastCompactDay: null, today: '2026-12-17'),
            AvaDigestShow.none);
      }
    });
    test('8-кундан — ихчам кунига БИР марта; эртасига яна', () {
      expect(avaDigestShowMode(day: 8, shownThisSession: false, lastCompactDay: null, today: '2026-12-17'),
          AvaDigestShow.compact);
      expect(avaDigestShowMode(day: 30, shownThisSession: false, lastCompactDay: '2026-12-17', today: '2026-12-17'),
          AvaDigestShow.none);
      expect(avaDigestShowMode(day: 30, shownThisSession: false, lastCompactDay: '2026-12-16', today: '2026-12-17'),
          AvaDigestShow.compact);
      expect(avaDigestShowMode(day: 30, shownThisSession: true, lastCompactDay: '2026-12-16', today: '2026-12-17'),
          AvaDigestShow.none);
    });
    test('кун калити ва саломлашиш соат бўйича', () {
      expect(avaDigestDayKey(DateTime(2026, 3, 4, 5)), '2026-03-04');
      expect(avaDigestGreetingKey(DateTime(2026, 1, 1, 4)), 'digest_greet_morning');
      expect(avaDigestGreetingKey(DateTime(2026, 1, 1, 10, 59)), 'digest_greet_morning');
      expect(avaDigestGreetingKey(DateTime(2026, 1, 1, 11)), 'digest_greet_day');
      expect(avaDigestGreetingKey(DateTime(2026, 1, 1, 18)), 'digest_greet_evening');
      expect(avaDigestGreetingKey(DateTime(2026, 1, 1, 3, 59)), 'digest_greet_evening');
    });
    test('ихчам белгиси ва биринчи очилиш қурилмада сақланади', () async {
      SharedPreferences.setMockInitialValues({});
      final s = AvaDigestStore();
      final first = DateTime(2026, 12, 1, 9);
      expect(await s.firstOpen(first), first);
      expect(await s.firstOpen(DateTime(2026, 12, 5)), first, reason: 'кейинги очилиш биринчисини ўзгартирмайди');
      expect(await s.compactDay(), isNull);
      await s.markCompact('2026-12-17');
      expect(await s.compactDay(), '2026-12-17');
    });
  });

  group('бўш бўлим ва қаторлар яширин', () {
    test('туман сонлари: фақат > 0, сервер тартибида; бузуқ қиймат ташланади', () {
      final c = AvaDigestCounts.fromMap({
        'news': {'services': 5, 'ads': 22, 'jobs': 0, 'products': -3, 'priceDrops': 'x', 'businesses': 2.0},
        'opportunities': {'jobs': 4, 'unknownKey': 9},
      });
      expect(c.news, {'ads': 22, 'businesses': 2, 'services': 5});
      expect(c.opportunities, {'jobs': 4});
      expect([for (final r in avaDigestNewsRows(c)) r.id], ['news_ads', 'news_businesses', 'news_services']);
      expect(avaDigestNewsRows(AvaDigestCounts.fromMap(null)), isEmpty, reason: 'ҳужжат йўқ — янгилик йўқ');
    });
    test('getMyDigest: enabled:false — 1-бўлим йўқ; total йўқ — фақат «бугун»', () {
      expect(AvaDigestPersonal.fromMap({'ok': true, 'enabled': false, 'waiting': {}}).enabled, isFalse);
      expect(avaDigestWaitingRows(AvaDigestPersonal.fromMap({'ok': true, 'enabled': false})), isEmpty);
      final p = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'views': {
            'today': {'shop': 3, 'product': 4},
          },
          'favoriteDrops': [
            {'collection': 'tv_shop_items', 'itemId': 'a', 'oldPrice': 100, 'newPrice': 120}, // қимматлашган — йўқ
          ],
        },
      });
      final rows = avaDigestWaitingRows(p);
      expect(rows.map((r) => r.textKey), ['digest_w_views_today']);
      expect(rows.single.params, {'today': '7'});
    });
    test('кўришлар: жами бор — «бугун N · жами M»', () {
      final p = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'views': {
            'today': {'shop': 1, 'product': 1},
            'total': {'shop': 10, 'product': 5},
          },
        },
      });
      final r = avaDigestWaitingRows(p).single;
      expect(r.textKey, 'digest_w_views_total');
      expect(r.params, {'today': '2', 'total': '15'});
    });
    test('жўнатма: жой номи йўқ — жойсиз матн; туғилган кун бугун — алоҳида матн', () {
      final p = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'parcels': [
            {'orderId': 'o1', 'role': 'incoming', 'status': 'in_transit', 'from': {'regionId': 'r1'}, 'to': {}},
          ],
          'birthdays': [
            {'personId': 'p1', 'daysLeft': 0},
            {'personId': 'p2', 'daysLeft': -1},
          ],
        },
      });
      final rows = avaDigestWaitingRows(p, placeName: (r, d) => r == 'r1' ? 'Хоразм' : '');
      expect(rows.map((r) => r.textKey), ['digest_w_parcel_in_plain', 'digest_w_birthday_today']);
      expect(rows.first.action, const AvaDigestAction.nav('logistics.order', {'orderId': 'o1'}));
    });
  });

  group('5-бўлим: персона тартиби, фақат > 0, энг кўпи 3', () {
    final district = AvaDigestCounts.fromMap({
      'opportunities': {'jobs': 4},
    });
    final national = AvaDigestCounts.fromMap({
      'opportunities': {'factories': 12, 'wholesale': 40, 'suppliers': 0, 'transport': 15},
    });
    List<String> ids(AvaTourPersona? p) => [for (final r in avaDigestOpportunityRows(district, national, p)) r.id];
    test('персона йўқ ёки рўйхатда йўқ (biz, cust, ai) — эга рўйхати тартиби', () {
      expect(ids(null), ['opp_jobs', 'opp_transport', 'opp_factories']);
      for (final p in [AvaTourPersona.biz, AvaTourPersona.cust, AvaTourPersona.ai]) {
        expect(ids(p), ids(null), reason: p.name);
      }
    });
    test('тежаш — улгуржи олдин; ҳайдаш — транспорт олдин; сотиш — (таъминотчи 0 — ташланди) завод олдин', () {
      expect(ids(AvaTourPersona.save), ['opp_wholesale', 'opp_factories', 'opp_transport']);
      // Тур v2: эски «Ҳайдовчи / курьер» → «Автомобилимдан даромад олиш» (car) — ўша тартиб.
      expect(ids(AvaTourPersona.car), ['opp_transport', 'opp_jobs', 'opp_wholesale']);
      expect(ids(AvaTourPersona.sell), ['opp_factories', 'opp_wholesale', 'opp_transport']);
      expect(ids(AvaTourPersona.job), ['opp_jobs', 'opp_transport', 'opp_factories']);
    });
    test('ҳаммаси 0 — бўлим йўқ; туман `jobs` фақат туман ҳужжатидан', () {
      expect(avaDigestOpportunityRows(AvaDigestCounts.empty, AvaDigestCounts.empty, null), isEmpty);
      final onlyNationalJobs = AvaDigestCounts.fromMap({
        'opportunities': {'jobs': 99},
      });
      expect(avaDigestOpportunityRows(AvaDigestCounts.empty, onlyNationalJobs, null), isEmpty);
    });
    test('ҳар персона тартиби — бир хил 5 калит (тушиб қолган йўқ)', () {
      for (final e in kAvaDigestOpportunityOrder.entries) {
        expect(e.value.toSet(), kAvaDigestOpportunityKeys.toSet(), reason: '${e.key}');
      }
    });
  });

  group('6-бўлим: кун таклифлари (жинс / ёш / машина / 18 ёш)', () {
    test('аёл 22–55 — аёллар рўйхати; 21 ва 56 — аралаш', () {
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 22))).first, 'w1');
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 55))),
          [for (var i = 1; i <= 10; i++) 'w$i']);
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 21))).take(4), ['w1', 'm1', 'w2', 'm2']);
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 56))).take(2), ['w1', 'm1']);
    });
    test('эркак 18–55 — эркаклар рўйхати; 56 — аралаш', () {
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 18))),
          [for (var i = 1; i <= 10; i++) 'm$i']);
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 56))).take(2), ['w1', 'm1']);
    });
    test('жинс ёки ёш номаълум — аралаш (w1, m1, w2, m2 …), 20 та', () {
      final mixed = _ids(avaDigestOffersFor(const AvaDigestProfile()));
      expect(mixed.length, 20);
      expect(mixed.take(4), ['w1', 'm1', 'w2', 'm2']);
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'male'))), mixed, reason: 'ёш йўқ');
      expect(_ids(avaDigestOffersFor(const AvaDigestProfile(age: 30))), mixed, reason: 'жинс йўқ');
    });
    test('18 ёшдан кичик — даромад таклифи йўқ (машина бўлса ҳам)', () {
      expect(avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 17, hasCar: true)), isEmpty);
      expect(avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 12)), isEmpty);
      expect(avaDigestFeaturedOffer(const [], 3), isNull);
    });
    test('машина бор — эркаклар 1–3 биринчи, такрорсиз (аёлда ҳам)', () {
      final man = _ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 30, hasCar: true)));
      expect(man, [for (var i = 1; i <= 10; i++) 'm$i']);
      final woman = _ids(avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 30, hasCar: true)));
      expect(woman.take(4), ['m1', 'm2', 'm3', 'w1']);
      expect(woman.length, 13);
      final unknown = _ids(avaDigestOffersFor(const AvaDigestProfile(hasCar: true)));
      expect(unknown.take(5), ['m1', 'm2', 'm3', 'w1', 'w2']);
      expect(unknown.toSet().length, unknown.length, reason: 'такрор йўқ');
    });
    test('ёпиқ модул / нишони йўқ таклиф ташланади', () {
      final l = avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 30),
          available: (o) => o.action != const AvaDigestAction.work('local'));
      expect(_ids(l).first, 'm2');
      expect(_ids(l).contains('m1'), isFalse);
    });
    test('N-кун — N-банд; 8-кундан кунма-кун айланади', () {
      final l = avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 30));
      expect(avaDigestFeaturedOffer(l, 1)!.id, 'w1');
      expect(avaDigestFeaturedOffer(l, 7)!.id, 'w7');
      expect(avaDigestFeaturedOffer(l, 8)!.id, 'w8');
      expect(avaDigestFeaturedOffer(l, 11)!.id, 'w1');
      expect(avaDigestFeaturedOffer(l, 0)!.id, 'w1');
    });
    test('таклиф амаллари — мавжуд нишонлар (эга рўйхати)', () {
      const create = {'shopOnline', 'homeCook', 'service', 'smPartner', 'tutor', 'video', 'courier', 'cargo', 'businessMap'};
      for (final o in [...kAvaDigestWomenOffers, ...kAvaDigestMenOffers]) {
        switch (o.action.kind) {
          case 'create':
            expect(create.contains(o.action.id), isTrue, reason: o.id);
          case 'work':
            expect({'local', 'intercity'}.contains(o.action.id), isTrue, reason: o.id);
          case 'nav':
            expect({'vacancies.home', 'wholesale.home'}.contains(o.action.id), isTrue, reason: o.id);
          default:
            fail('${o.id}: ${o.action}');
        }
      }
    });
  });

  group('3-бўлим: нархлар ва «<Туман>дан» белгиси (`d`)', () {
    test('`d` ўқилади; йўқ — бўш (тахмин йўқ)', () {
      expect(SmPriceRow.fromMap({'g': 'rice', 'u': 'kg', 'p': 1, 'n': 2, 'd': 'gurlan'})!.districtId, 'gurlan');
      expect(SmPriceRow.fromMap({'g': 'rice', 'u': 'kg', 'p': 1, 'n': 2})!.districtId, '');
      expect(SmPriceRow.fromMap({'g': 'rice', 'u': 'kg', 'p': 1, 'n': 2, 'd': 7})!.districtId, '');
    });
    final index = SmPriceIndex(id: 'xorazm', day: '2026-12-17', rows: const [
      SmPriceRow(groupId: 'rice', unit: 'kg', price: 13500, count: 9, prevPrice: 14000, districtId: 'gurlan'),
      SmPriceRow(groupId: 'sugar', unit: 'kg', price: 12500, count: 7, prevPrice: 14000, districtId: 'urganch'),
      SmPriceRow(groupId: 'flour', unit: 'kg', price: 6000, count: 30),
      SmPriceRow(groupId: 'oil', unit: 'l', price: 20000, count: 1), // маълумот кам — йўқ
      SmPriceRow(groupId: 'rice', varietyId: 'lazer', unit: 'kg', price: 15000, count: 9), // нав — йўқ
      SmPriceRow(groupId: 'salt', unit: 'kg', price: 2000, count: 9, sellers: 1), // битта сотувчи — йўқ
    ]);
    test('фақат умумий, маълумоти етарли қаторлар; арзонлашгани олдин; белги фақат ўз туманида', () {
      final l = avaDigestRegionPrices(index, viewerDistrict: 'gurlan');
      expect([for (final p in l) p.row.groupId], ['sugar', 'rice', 'flour']);
      expect({for (final p in l) p.row.groupId: p.fromViewerDistrict}, {'sugar': false, 'rice': true, 'flour': false});
      expect(l.first.changePercent, -10, reason: 'кўпроқ арзонлашгани (10 %) — 3 % дан олдин');
      expect(l[1].changePercent, -3);
      expect(l.last.changePercent, isNull);
    });
    test('кўрувчи тумани номаълум — белги йўқ; номсиз гуруҳ ташланади', () {
      expect(avaDigestRegionPrices(index, viewerDistrict: '').any((p) => p.fromViewerDistrict), isFalse);
      expect([for (final p in avaDigestRegionPrices(index, viewerDistrict: 'gurlan', named: (r) => r.groupId != 'rice')) p.row.groupId],
          ['sugar', 'flour']);
    });
    test('бошқа вилоят — фақат арзонроқ бўлса, ўз бирлигида', () {
      const own = SmPriceRow(groupId: 'rice', unit: 'kg', price: 13500, count: 9);
      final g = SmPriceIndex(id: 'rice', day: '2026-12-17', rows: const [
        SmPriceRow(groupId: 'rice', regionId: 'xorazm', unit: 'kg', price: 13500, count: 9),
        SmPriceRow(groupId: 'rice', regionId: 'samarqand', unit: 'kg', price: 12000, count: 5),
        SmPriceRow(groupId: 'rice', regionId: 'buxoro', unit: 'kg', price: 11000, count: 1), // маълумот кам
        SmPriceRow(groupId: 'rice', regionId: 'navoiy', unit: 'pc', price: 100, count: 9), // бошқа бирлик
      ]);
      final o = avaDigestOtherRegion(g, ownRegion: 'xorazm', own: own)!;
      expect(o.other.regionId, 'samarqand');
      expect(avaDigestOtherRegion(g, ownRegion: 'xorazm', own: const SmPriceRow(groupId: 'rice', unit: 'kg', price: 11500, count: 9)),
          isNull);
    });
  });

  group('маълумот қатлами: 1 соат кэш, getMyDigest соатига 1', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    final docs = {
      'district_digest/gurlan': {
        'news': {'ads': 3},
      },
      'district_digest_meta/national': {
        'opportunities': {'factories': 2},
      },
    };
    const personal = {
      'ok': true,
      'enabled': true,
      'waiting': {
        'searches': [
          {'term': 'Cobalt', 'count': 2},
        ],
      },
    };
    // Совуқ очилиш саломи (эга 2026-12-19): «Сиз учун N та янгилик» — қурилмадаги БУГУНГИ кэшдан, тармоқсиз.
    test('cachedNewsTotal: кэш йўқ — 0; шу туман ва бугун — йиғинди; бошқа туман / эртаси кун — 0; ўқиш йўқ', () async {
      var now = DateTime(2026, 12, 17, 9);
      final api = _FakeApi(docs: {
        'district_digest/gurlan': {
          'news': {'ads': 3, 'jobs': 2, 'services': 0},
        },
      }, personal: personal);
      final repo = AvaDigestRepository(api: api, now: () => now);
      expect(await repo.cachedNewsTotal(districtId: 'gurlan'), 0);
      expect(api.gets, isEmpty, reason: 'тармоқ ЙЎҚ');
      await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '');
      final gets = api.gets.length;
      now = DateTime(2026, 12, 17, 23, 59);
      expect(await repo.cachedNewsTotal(districtId: 'gurlan'), 5);
      expect(await repo.cachedNewsTotal(districtId: 'urganch'), 0);
      expect(await repo.cachedNewsTotal(districtId: ''), 0);
      now = DateTime(2026, 12, 18, 0, 1);
      expect(await repo.cachedNewsTotal(districtId: 'gurlan'), 0, reason: 'кечаги сонлар — йўқ');
      expect(api.gets.length, gets);
    });

    test('биринчи очилиш — 3 get (туман, мамлакат, нарх) + 1 getMyDigest; 1 соат ичида — 0', () async {
      var now = DateTime(2026, 12, 17, 9);
      final api = _FakeApi(docs: docs, personal: personal);
      final repo = AvaDigestRepository(api: api, now: () => now);
      final a = await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '998901234567', terms: ['a', 'b', 'c', 'd']);
      expect(api.gets, ['district_digest/gurlan', 'district_digest_meta/national', 'sm_price_index/xorazm']);
      expect(api.digestCalls, [
        ['a', 'b', 'c'],
      ]);
      expect(a.district.news, {'ads': 3});
      expect(a.national.opportunities, {'factories': 2});
      expect(a.personal.searches.single.term, 'Cobalt');
      now = now.add(const Duration(minutes: 59));
      final b = await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '998901234567');
      expect(api.gets.length, 3, reason: 'кэшдан');
      expect(api.digestCalls.length, 1, reason: 'соатига бир марта');
      expect(b.district.news, {'ads': 3});
      expect(b.personal.searches.single.count, 2);
      now = now.add(const Duration(minutes: 2));
      await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '998901234567');
      expect(api.gets.length, 6);
      expect(api.digestCalls.length, 2);
    });
    test('туман ўзгарса — қайта ўқилади', () async {
      final api = _FakeApi(docs: docs);
      final repo = AvaDigestRepository(api: api, now: () => DateTime(2026, 12, 17, 9));
      await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '');
      await repo.load(districtId: 'urganch', regionId: 'xorazm', phone: '');
      expect(api.gets.length, 6);
    });
    test('меҳмон — getMyDigest чақирилмайди', () async {
      final api = _FakeApi(docs: docs, personal: personal);
      final d = await AvaDigestRepository(api: api, now: () => DateTime(2026, 12, 17)).load(
          districtId: 'gurlan', regionId: 'xorazm', phone: '');
      expect(api.digestCalls, isEmpty);
      expect(d.personal.enabled, isFalse);
    });
    test('getMyDigest хатоси ҳам ҳисобланади — соат ичида қайта чақирилмайди', () async {
      var now = DateTime(2026, 12, 17, 9);
      final api = _FakeApi(docs: docs, failPersonal: true);
      final repo = AvaDigestRepository(api: api, now: () => now);
      final a = await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '998901234567');
      expect(a.personal.enabled, isFalse);
      now = now.add(const Duration(minutes: 10));
      await repo.load(districtId: 'gurlan', regionId: 'xorazm', phone: '998901234567');
      expect(api.digestCalls.length, 1);
    });
    test('тармоқ хатоси — бўш (бўлимлар яширилади), йиқилмайди', () async {
      final api = _FakeApi(failDocs: true);
      final d = await AvaDigestRepository(api: api, now: () => DateTime(2026, 12, 17)).load(
          districtId: 'gurlan', regionId: 'xorazm', phone: '');
      expect(d.district.news, isEmpty);
      expect(d.region, isNull);
    });
    test('эски нарх индекси (кечагидан олдинги) — кўрсатилмайди', () async {
      final api = _FakeApi(docs: {
        'sm_price_index/xorazm': {
          'day': '2026-12-10',
          'rows': [
            {'g': 'rice', 'u': 'kg', 'p': 100, 'n': 5},
          ],
        },
      });
      final d = await AvaDigestRepository(api: api, now: () => DateTime(2026, 12, 17, 9)).load(
          districtId: 'gurlan', regionId: 'xorazm', phone: '');
      expect(d.region, isNull);
    });
  });

  group('кўриниш: бўш бўлим яширин, «<Туман>дан», карточка тугмалари', () {
    AvaDigestView view({bool withPrices = true, List<AvaDigestOffer> offers = const []}) => AvaDigestView(
          now: DateTime(2026, 12, 17, 9),
          day: 2,
          firstName: 'Ali',
          districtLabel: 'Gurlan',
          regionLabel: 'Xorazm',
          news: avaDigestNewsRows(AvaDigestCounts.fromMap({
            'news': {'ads': 4},
          })),
          prices: withPrices
              ? avaDigestRegionPrices(
                  SmPriceIndex(id: 'xorazm', day: '2026-12-17', rows: const [
                    SmPriceRow(groupId: 'rice', unit: 'kg', price: 13500, count: 9, districtId: 'gurlan'),
                    SmPriceRow(groupId: 'sugar', unit: 'kg', price: 12500, count: 9, districtId: 'urganch'),
                  ]),
                  viewerDistrict: 'gurlan')
              : const [],
          groupNames: const {'rice': 'Guruch', 'sugar': 'Shakar'},
          offers: offers,
          featured: avaDigestFeaturedOffer(offers, 2),
        );

    testWidgets('бўш бўлимлар йўқ; «Gurlandan» фақат ўз туманидаги қаторда', (t) async {
      final actions = <AvaDigestAction>[];
      await t.pumpWidget(l10nApp(
        home: Scaffold(
          body: SingleChildScrollView(child: AvaDigestSections(view: view(), onAction: actions.add, full: true)),
        ),
      ));
      expect(find.byKey(const ValueKey('digest_sec_waiting')), findsNothing);
      expect(find.byKey(const ValueKey('digest_sec_opps')), findsNothing);
      expect(find.byKey(const ValueKey('digest_sec_tip')), findsNothing);
      expect(find.byKey(const ValueKey('digest_sec_news')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_sec_prices')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_from_district_rice')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_from_district_sugar')), findsNothing);
      expect(find.text('Gurlandan'), findsOneWidget);
      expect(find.text('Xorazmda bugun eng arzon'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('digest_price_rice')));
      await t.tap(find.byKey(const ValueKey('digest_row_news_ads')));
      expect(actions, [
        const AvaDigestAction.nav('supermarket.group', {'groupId': 'rice'}),
        const AvaDigestAction.nav('jobs.home', {'kind': 'ad'}),
      ]);
    });

    testWidgets('сатр ичидаги нархлар қатор охирида бўлинмайди (узилмас бўшлиқ; 2026-12-17 веб текшируви)', (t) async {
      expect(avaDigestNoBreak('14 000 so\'m/kg'), '14 000 so\'m/kg');
      final personal = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'favoriteDrops': [
            {'collection': 'tv_shop_items', 'itemId': 'x1', 'oldPrice': 14000, 'newPrice': 12500},
          ],
        },
      });
      final v = AvaDigestView(
        now: DateTime(2026, 12, 17, 9),
        day: 2,
        waiting: avaDigestWaitingRows(personal, favoriteTitle: (_, __) => 'Shakar'),
        prices: view().prices,
        groupNames: const {'rice': 'Guruch', 'sugar': 'Shakar'},
        loadOther: () async => const [
          (
            row: AvaDigestOtherRegion(
              groupId: 'rice',
              unit: 'kg',
              ownPrice: 13500,
              other: SmPriceRow(groupId: 'rice', unit: 'kg', price: 12000, count: 5, regionId: 'samarqand'),
            ),
            regionName: 'Samarqand',
          ),
        ],
      );
      await t.pumpWidget(l10nApp(
        home: Scaffold(body: SingleChildScrollView(child: AvaDigestSections(view: v, onAction: (_) {}, full: true))),
      ));
      await t.pumpAndSettle();
      final texts = [for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? ''];
      final fav = texts.firstWhere((s) => s.contains('Shakar') && s.contains('→'));
      expect(fav, contains('14 000'));
      expect(fav, contains('12 500'));
      expect(fav, isNot(contains('14 000')));
      final other = texts.firstWhere((s) => s.startsWith('Guruch — '));
      expect(other, contains('13 500'));
      expect(other, contains('12 000'));
      expect(other, isNot(contains('12 000')));
    });

    testWidgets('ҳеч нарса йўқ — «янгилик йўқ» матни', (t) async {
      await t.pumpWidget(l10nApp(
        home: Scaffold(
          body: AvaDigestSections(view: AvaDigestView(now: DateTime(2026, 12, 17), day: 9), onAction: (_) {}),
        ),
      ));
      expect(find.byKey(const ValueKey('digest_empty')), findsOneWidget);
      expect(AvaDigestView(now: DateTime(2026, 12, 17), day: 9).hasAnything, isFalse);
    });

    testWidgets('карточка: катта/ихчам калити, [Барчаси], [×], тур тугамаган бўлса [Иловани таништир]', (t) async {
      var all = 0, close = 0, tour = 0;
      final offers = avaDigestOffersFor(const AvaDigestProfile(gender: 'female', age: 30));
      Future<void> pump(AvaDigestShow mode, {bool withTour = false}) => t.pumpWidget(l10nApp(
            home: Scaffold(
              body: AvaDigestCard(
                view: view(offers: offers),
                mode: mode,
                onAction: (_) {},
                onAll: () => all++,
                onClose: () => close++,
                onTour: withTour ? () => tour++ : null,
              ),
            ),
          ));
      await pump(AvaDigestShow.big, withTour: true);
      expect(find.byKey(const ValueKey('digest_card_big')), findsOneWidget);
      expect(find.text('Xayrli tong, Ali!'), findsOneWidget);
      // Кун таклифи: 2-кун — 2-банд, ихчамда бошқалари йўқ.
      expect(find.byKey(const ValueKey('digest_offer_w2')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_offer_w3')), findsNothing);
      await t.tap(find.byKey(const ValueKey('digest_tour')));
      await t.tap(find.byKey(const ValueKey('digest_all')));
      await t.tap(find.byKey(const ValueKey('digest_close')));
      expect((all, close, tour), (1, 1, 1));
      await pump(AvaDigestShow.compact);
      expect(find.byKey(const ValueKey('digest_card_compact')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_tour')), findsNothing);
    });

    // Ихчам «Г» (эга маъқуллаган намуна 2026-12-17 «Г вариантдагидек бўлиши керак!»): сарлавҳа «… · туман»,
    // кутаётганлар ≤ 2, янгиликлар БИТТА қатор, 3 нарх (↓/↑, «<Туман>дан»), имкониятлар БИТТА қатор (≤ 2 сон),
    // [Барчаси] [Эртага], «Кун имконияти» йўқ, телефон экранида айлантирмасдан.
    AvaDigestView full() {
      final personal = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'favoriteDrops': [
            {'collection': 'tv_shop_items', 'itemId': 'x1', 'oldPrice': 14000, 'newPrice': 12500},
          ],
          'searches': [
            {'term': 'Cobalt', 'count': 3},
          ],
          'views': {
            'today': {'shop': 10, 'product': 14},
          },
          'birthdays': [
            {'personId': 'p1', 'daysLeft': 3},
          ],
        },
      });
      final district = AvaDigestCounts.fromMap({
        'news': {'ads': 22, 'jobs': 8, 'businesses': 3, 'products': 17, 'priceDrops': 9, 'services': 5},
        'opportunities': {'jobs': 8},
      });
      final national = AvaDigestCounts.fromMap({
        'opportunities': {'transport': 15, 'suppliers': 6},
      });
      final offers = avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 30));
      return AvaDigestView(
        now: DateTime(2026, 12, 17, 9),
        day: 9,
        firstName: 'Ali',
        districtLabel: 'Gurlan',
        regionLabel: 'Xorazm',
        waiting: avaDigestWaitingRows(personal, favoriteTitle: (_, __) => 'Shakar'),
        news: avaDigestNewsRows(district),
        prices: avaDigestRegionPrices(
            SmPriceIndex(id: 'xorazm', day: '2026-12-17', rows: const [
              SmPriceRow(groupId: 'rice', unit: 'kg', price: 13500, count: 9, prevPrice: 14000, districtId: 'gurlan'),
              SmPriceRow(groupId: 'sugar', unit: 'kg', price: 12500, count: 8, prevPrice: 12000),
              SmPriceRow(groupId: 'flour', unit: 'kg', price: 6000, count: 7, prevPrice: 6000),
              SmPriceRow(groupId: 'oil', unit: 'l', price: 18000, count: 6),
            ]),
            viewerDistrict: 'gurlan'),
        groupNames: const {'rice': 'Guruch', 'sugar': 'Shakar', 'flour': 'Un', 'oil': 'Yog\''},
        opportunities: avaDigestOpportunityRows(district, national, null),
        offers: offers,
        featured: avaDigestFeaturedOffer(offers, 9),
      );
    }

    testWidgets('ихчам «Г»: намунадаги тартиб ва чегаралар, бўш бўлим йўқ, айлантирмасдан', (t) async {
      t.view.physicalSize = const Size(390 * 2, 844 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      var all = 0, close = 0;
      final actions = <AvaDigestAction>[];
      final v = full();
      await t.pumpWidget(l10nApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: AvaDigestCard(
                view: v,
                mode: AvaDigestShow.compact,
                onAction: actions.add,
                onAll: () => all++,
                onClose: () => close++,
              ),
            ),
          ),
        ),
      ));
      String text(String key) => _textOf(t, key);
      expect(find.byKey(const ValueKey('digest_card_compact')), findsOneWidget);
      expect(text('digest_greeting'), 'Xayrli tong, Ali · Gurlan');
      // Кутаётганлар — 4 қатордан 2 таси (♥ арзонлашди, қидирув).
      expect(v.waiting.length, 4);
      expect(find.byKey(const ValueKey('digest_row_fav_x1')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_row_search_Cobalt')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_row_views')), findsNothing);
      expect(find.byKey(const ValueKey('digest_row_bd_p1')), findsNothing);
      // Янгиликлар — битта қатор, 6 сондан 2 таси (намунадагидек), сервер тартибида; алоҳида қаторлар йўқ.
      expect(text('digest_news_line'), '22 ta e\'lon, 8 ta iş örni');
      expect(find.byKey(const ValueKey('digest_row_news_ads')), findsNothing);
      expect(find.text('Hudud yangiliklari'), findsOneWidget);
      // Нархлар — 3 та (4-си йўқ), ўз туманидаги белги, ўзгариш ўқ билан (ўзгармаган — ўқсиз).
      expect(find.text('Xorazmda bugun eng arzon'), findsOneWidget);
      for (final g in ['rice', 'sugar', 'flour']) {
        expect(find.byKey(ValueKey('digest_price_$g')), findsOneWidget, reason: g);
      }
      expect(find.byKey(const ValueKey('digest_price_oil')), findsNothing);
      expect(text('digest_from_district_rice'), 'Gurlandan');
      expect(find.byKey(const ValueKey('digest_from_district_sugar')), findsNothing);
      expect(text('digest_price_change_rice'), '↓');
      expect(text('digest_price_change_sugar'), '↑');
      expect(find.byKey(const ValueKey('digest_price_change_flour')), findsNothing);
      // Имкониятлар — битта қатор, 2 сон.
      expect(v.opportunities.length, 3);
      expect(text('digest_opps_line'), '8 ta iş · 15 ta transport taklifi');
      // «Кун имконияти» — фақат тўлиқ экранда.
      expect(v.featured, isNotNull);
      expect(find.byKey(const ValueKey('digest_sec_tip')), findsNothing);
      expect(find.byKey(ValueKey('digest_offer_${v.featured!.id}')), findsNothing);
      // Айлантирмасдан: телефонда (390×844) ҳаммаси сиғади, карточка экраннинг ярмидан бироз кўп.
      final scroll = t.state<ScrollableState>(
          find.descendant(of: find.byKey(const ValueKey('digest_card_compact')), matching: find.byType(Scrollable)));
      expect(scroll.position.maxScrollExtent, 0);
      final h = t.getSize(find.byKey(const ValueKey('digest_card_compact'))).height;
      expect(h, inInclusiveRange(844 * 0.4, 844 * 0.7), reason: 'ярим экранча: $h');
      // Тугмалар ва босиш.
      await t.tap(find.byKey(const ValueKey('digest_tomorrow')));
      await t.tap(find.byKey(const ValueKey('digest_close')));
      expect(close, 2, reason: '[Эртага] = [×] (кунига бир марта — эртагача чиқмайди)');
      await t.tap(find.byKey(const ValueKey('digest_all')));
      await t.tap(find.byKey(const ValueKey('digest_news_line')));
      await t.tap(find.byKey(const ValueKey('digest_opps_line')));
      expect(all, 3, reason: 'йиғма қаторлар — тўлиқ экран');
      await t.tap(find.byKey(const ValueKey('digest_row_fav_x1')));
      await t.tap(find.byKey(const ValueKey('digest_price_rice')));
      expect(actions, [
        const AvaDigestAction.screen('favorites'),
        const AvaDigestAction.nav('supermarket.group', {'groupId': 'rice'}),
      ]);
    });

    testWidgets('ихчам «Г»: бўш қисмлар йўқ; исм/туман йўқ — сарлавҳада ҳам йўқ', (t) async {
      final v = AvaDigestView(
        now: DateTime(2026, 12, 17, 20),
        day: 9,
        news: avaDigestNewsRows(AvaDigestCounts.fromMap({
          'news': {'businesses': 2, 'ads': 12},
        })),
      );
      await t.pumpWidget(l10nApp(
        home: Scaffold(
          body: AvaDigestCard(view: v, mode: AvaDigestShow.compact, onAction: (_) {}, onAll: () {}, onClose: () {}),
        ),
      ));
      expect(_textOf(t, 'digest_greeting'), 'Xayrli keç');
      expect(_textOf(t, 'digest_news_line'), '12 ta e\'lon, 2 ta yangi biznes');
      for (final id in ['digest_sec_waiting', 'digest_sec_prices', 'digest_sec_opps', 'digest_sec_tip', 'digest_opps_line']) {
        expect(find.byKey(ValueKey(id)), findsNothing, reason: id);
      }
    });

    test('ихчамда фақат «Кун имконияти» қолса — карточка чиқмайди (hasCompact)', () {
      final offers = avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 30));
      final onlyTip = AvaDigestView(now: DateTime(2026, 12, 17), day: 9, offers: offers, featured: offers.first);
      expect(onlyTip.hasAnything, isTrue);
      expect(onlyTip.hasCompact, isFalse);
      expect(full().hasCompact, isTrue);
    });

    test('қисқа шакл калити: янгилик — digest_cn_*, имконият — digest_co_*', () {
      final c = AvaDigestCounts.fromMap({
        'news': {'ads': 1},
        'opportunities': {'jobs': 2},
      });
      expect(avaDigestNewsRows(c).single.shortKey, 'digest_cn_ads');
      expect(avaDigestOpportunityRows(c, AvaDigestCounts.empty, null).single.shortKey, 'digest_co_jobs');
    });

    testWidgets('тўлиқ экран — бошқа таклифлар ҳам', (t) async {
      final offers = avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 30));
      await t.pumpWidget(l10nApp(home: AvaDigestScreen(view: view(offers: offers), onAction: (_) {})));
      expect(find.byKey(const ValueKey('digest_offer_m2')), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const ValueKey('digest_offer_m10')), 200);
      expect(find.byKey(const ValueKey('digest_offer_m10')), findsOneWidget);
    });

    // Батч 153 (эга 2026-12-20): робот «Ҳудудингиздаги янгиликлар» — туман янгиликлари бўлимига (нархларга эмас).
    testWidgets('scrollToNews — янгиликлар бўлими экран тепасига; сукут — экран бошидан', (t) async {
      t.view.physicalSize = const Size(400, 300);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final offers = avaDigestOffersFor(const AvaDigestProfile(gender: 'male', age: 30));
      Future<double> newsY({required bool scroll}) async {
        await t.pumpWidget(l10nApp(
            home: AvaDigestScreen(key: UniqueKey(), view: view(offers: offers), onAction: (_) {}, scrollToNews: scroll)));
        await t.pumpAndSettle();
        return t.getTopLeft(find.byKey(const ValueKey('digest_sec_news'))).dy;
      }

      final plain = await newsY(scroll: false);
      final scrolled = await newsY(scroll: true);
      expect(scrolled, lessThan(plain));
      expect(find.byKey(const ValueKey('digest_greeting')).hitTestable(), findsNothing, reason: 'сарлавҳа юқорига кетди');
    });
  });

  // Тур v2 (эга 2026-12-19, 7-банд): 2–7-кун «Кун имконияти» — эга хабарлари (намуна `MSG`, `seq()`).
  group('2–7-кун «Кун имконияти»: эга хабарлари ва тартиби', () {
    const d = AvaDayTip.values;
    List<AvaDayTip> seq({AvaTourPersona? i, bool shop = false, bool driver = false, bool Function(AvaDayTip)? av}) =>
        avaDayTipSequence(interest: i, hasShop: shop, isDriver: driver, available: av);

    test('танлов йўқ — 2…7; танланган йўналиш хабари биринчи (намуна FIRST)', () {
      expect(seq(), [d[0], d[1], d[2], d[3], d[4], d[5]]);
      expect(seq(i: AvaTourPersona.sell), [AvaDayTip.d3, AvaDayTip.d2, AvaDayTip.d4, AvaDayTip.d5, AvaDayTip.d6, AvaDayTip.d7]);
      expect(seq(i: AvaTourPersona.cust).first, AvaDayTip.d6);
      expect(seq(i: AvaTourPersona.ai).first, AvaDayTip.d7);
      expect(seq(i: AvaTourPersona.save).first, AvaDayTip.d2);
      expect(seq(i: AvaTourPersona.job).first, AvaDayTip.d4);
      expect(seq(i: AvaTourPersona.biz).first, AvaDayTip.d5);
      for (final p in AvaTourPersona.values) {
        final s = seq(i: p);
        expect(s.length, kAvaDayTipDays, reason: p.name);
        expect(s.toSet().length, s.length, reason: '${p.name}: такрорсиз');
      }
    });
    test('машина хабари — фақат «Автомобилимдан даромад олиш»да ва ҳайдовчи эмасда', () {
      expect(seq(i: AvaTourPersona.car), [AvaDayTip.car, AvaDayTip.d2, AvaDayTip.d3, AvaDayTip.d4, AvaDayTip.d5, AvaDayTip.d6]);
      expect(seq(i: AvaTourPersona.car, driver: true), isNot(contains(AvaDayTip.car)));
      for (final p in AvaTourPersona.values.where((p) => p != AvaTourPersona.car)) {
        expect(seq(i: p), isNot(contains(AvaDayTip.car)), reason: p.name);
      }
    });
    test('онлайн дўкони бор — 3 ва 5 ўтказилади, етмаса 7 билан тўлдирилади (намуна мисоли)', () {
      expect(seq(i: AvaTourPersona.sell, shop: true),
          [AvaDayTip.d2, AvaDayTip.d4, AvaDayTip.d6, AvaDayTip.d7, AvaDayTip.d7, AvaDayTip.d7]);
      expect(seq(shop: true), [AvaDayTip.d2, AvaDayTip.d4, AvaDayTip.d6, AvaDayTip.d7, AvaDayTip.d7, AvaDayTip.d7]);
    });
    test('оқими йўқ хабар ташланади (модул ёпиқ), 7 доим қолади', () {
      expect(seq(av: (t) => t != AvaDayTip.d4), [AvaDayTip.d2, AvaDayTip.d3, AvaDayTip.d5, AvaDayTip.d6, AvaDayTip.d7, AvaDayTip.d7]);
      expect(seq(av: (_) => false), List.filled(6, AvaDayTip.d7));
    });
    test('N-кун: 2–7 — тартибнинг (N−2)-банди; 1-кун ва 8-кундан — йўқ (аввалги таклиф қоидаси)', () {
      final s = seq(i: AvaTourPersona.car);
      expect(avaDayTipFor(1, s), isNull);
      expect(avaDayTipFor(2, s), AvaDayTip.car);
      expect(avaDayTipFor(7, s), s[5]);
      expect(avaDayTipFor(8, s), isNull);
      expect(avaDayTipFor(0, s), isNull);
    });
    test('тугма — мавжуд оқим (намуна MSG.b); матн — намунадан айнан', () {
      expect(kAvaDayTips.keys.toSet(), AvaDayTip.values.toSet());
      expect(kAvaDayTips[AvaDayTip.d2]!.action, const AvaDigestAction.screen('search'));
      expect(kAvaDayTips[AvaDayTip.d3]!.action, const AvaDigestAction.screen('sell'));
      expect(kAvaDayTips[AvaDayTip.d4]!.action, const AvaDigestAction.create('service'));
      expect(kAvaDayTips[AvaDayTip.d5]!.action, const AvaDigestAction.create('shopOnline'));
      expect(kAvaDayTips[AvaDayTip.d6]!.action, const AvaDigestAction.create('video'));
      expect(kAvaDayTips[AvaDayTip.d7]!.action, const AvaDigestAction.screen('tour_choice'));
      expect(kAvaDayTips[AvaDayTip.car]!.action, const AvaDigestAction.work('hub'));
      final cyr = loadLang('uz_Cyrl');
      expect(cyr['digest_tip_d2'], "Керакли маҳсулотни харид қилишдан олдин нархини AVA'да излаб кўрдингизми?");
      expect(cyr['digest_tip_car'],
          "Бугун йўлга чиқасизми? Машинангиздаги бўш ўринлар ҳақида AVA'да хабар беринг — йўловчилар сизни топсин.");
      expect([for (final s in kAvaDayTips.values) cyr[s.buttonKey]],
          ['Қидириш', 'Маҳсулотимни сотиш', 'Хизматимни жойлаш', 'Дўкон очиш', 'Видео жойлаш', 'Йўналиш танлаш', 'Иш панели']);
    });
    testWidgets('карточка ичида (янги ойна йўқ): «Кун имконияти» — эга хабари ва тугмаси; бошқа таклифлар — «Яна»да',
        (t) async {
      final actions = <AvaDigestAction>[];
      final v = AvaDigestView(
        now: DateTime(2026, 12, 17, 9),
        day: 2,
        offers: const [AvaDigestOffer('w1', AvaDigestAction.create('shopOnline'))],
        dayTip: AvaDayTip.d2,
      );
      await t.pumpWidget(l10nApp(
        home: Scaffold(body: SingleChildScrollView(child: AvaDigestSections(view: v, onAction: actions.add, full: true))),
      ));
      expect(find.byKey(const ValueKey('digest_sec_tip')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_day_tip_d2')), findsOneWidget);
      expect(find.text('${loadLang('uz_Latn')['digest_tip_d2_btn']} ›'), findsOneWidget);
      expect(find.byKey(const ValueKey('digest_offer_w1')), findsOneWidget, reason: 'тўлиқ экранда — бошқа таклифлар');
      await t.tap(find.byKey(const ValueKey('digest_day_tip_go')));
      expect(actions, [const AvaDigestAction.screen('search')]);
      expect(v.hasAnything, isTrue);
    });
  });

  group('3 тилда калитлар (uz_Cyrl / uz_Latn / ru)', () {
    final langs = {for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) l: loadLang(l)};
    final keys = <String>{
      'digest_title', 'digest_greet_morning', 'digest_greet_day', 'digest_greet_evening', 'digest_all',
      'digest_close', 'digest_empty', 'digest_s_waiting', 'digest_s_news', 'digest_s_prices', 'digest_s_prices_plain',
      'digest_prices_sub', 'digest_from_district', 'digest_s_other', 'digest_other_note', 'digest_other_sub',
      'digest_s_opps', 'digest_s_tip', 'digest_tip_more', 'digest_parcel_problem',
      'digest_w_fav_drop', 'digest_w_fav_drop_plain', 'digest_w_search', 'digest_w_views_today',
      'digest_w_views_total', 'digest_w_parcel_sent', 'digest_w_parcel_sent_plain', 'digest_w_parcel_in',
      'digest_w_parcel_in_plain', 'digest_w_birthday', 'digest_w_birthday_today',
      for (final k in kAvaDigestNewsKeys) 'digest_n_$k',
      for (final k in kAvaDigestOpportunityKeys) 'digest_o_$k',
      'digest_tomorrow', 'digest_s_news_compact',
      for (final s in kAvaDayTips.values) ...[s.textKey, s.buttonKey],
      for (final k in kAvaDigestNewsKeys) 'digest_cn_$k',
      for (final k in kAvaDigestOpportunityKeys) 'digest_co_$k',
      for (final o in [...kAvaDigestWomenOffers, ...kAvaDigestMenOffers]) o.textKey,
      'robot_btn_orders', 'robot_btn_money', 'robot_btn_today', 'robot_btn_tour',
    };
    final ph = RegExp(r'\{(\w+)\}');
    test('ҳар калит — 3 тилда, бўш эмас, ўрин белгилари бир хил', () {
      for (final k in keys) {
        final base = {for (final m in ph.allMatches(langs['uz_Cyrl']![k] ?? '')) m.group(1)};
        for (final e in langs.entries) {
          final v = e.value[k];
          expect(v != null && v.trim().isNotEmpty, isTrue, reason: '${e.key}: $k');
          expect({for (final m in ph.allMatches(v!)) m.group(1)}, base, reason: '${e.key}: $k');
        }
      }
    });
    test('номи: «Бугун AVA\'да» / «Bugun AVA\'da» / «Сегодня в AVA» (тур матни билан бир хил)', () {
      expect(langs['uz_Cyrl']!['digest_title'], "Бугун AVA'да");
      expect(langs['uz_Latn']!['digest_title'], "Bugun AVA'da");
      expect(langs['ru']!['digest_title'], 'Сегодня в AVA');
      // Батч 153: робот тугмаси номи алоҳида («AVA'да мени имкониятларим»), карточка сарлавҳаси ўзгармайди.
      expect(langs['uz_Cyrl']!['robot_btn_today'], "AVA'да мени имкониятларим");
      expect(langs['ru']!['robot_btn_today'], 'Мои возможности в AVA');
    });
    test('сон ва бирлик («— 15 та») қатор охирида бўлинмайди: оддий бўшлиқ йўқ, узилмас (U+00A0) (2026-12-17)', () {
      for (final e in langs.entries) {
        for (final k in [
          for (final k in kAvaDigestNewsKeys) ...['digest_n_$k', 'digest_cn_$k'],
          for (final k in kAvaDigestOpportunityKeys) ...['digest_o_$k', 'digest_co_$k'],
        ]) {
          final v = e.value[k]!;
          expect(v.contains(' {count}') || v.contains('{count} '), isFalse, reason: '${e.key}: $k «$v»');
          expect(v.contains(' {count}') || v.contains('{count} '), isTrue, reason: '${e.key}: $k «$v»');
        }
      }
      expect(langs['uz_Cyrl']!['digest_o_transport'], 'Янги транспорт ва логистика таклифлари — {count} та');
    });
    test('кун таклифлари — эганинг uz_Cyrl матнлари; ўзгарувчан муддат йўқ (эга 2026-12-17)', () {
      final c = langs['uz_Cyrl']!;
      expect(c['digest_offer_w7'], 'Инглиз тили, математика, мусиқадан репетитор бўлинг');
      expect(c['digest_offer_m2'], 'Урганч ёки Тошкентга қатнайсизми? Шаҳарлараро ҳайдовчи бўлинг');
      for (final e in langs.entries) {
        for (final k in ['digest_offer_w7', 'digest_offer_m2']) {
          expect(RegExp(r'\d').hasMatch(e.value[k]!), isFalse, reason: '${e.key}: $k «${e.value[k]}»');
        }
      }
      expect(c['digest_offer_m3'], 'Йўл-йўлакай посилка олинг — курьер бўлиш автоматик тасдиқланади');
      expect(c['digest_offer_w10'], 'Туманингиздаги иш эълонлари');
      expect(c['digest_offer_m10'], 'Улгуржи: ишлаб чиқарувчидан оптом олиб, туман дўконларига сотинг');
    });
  });
}
