// «Нарх воситалари» 1-босқич (эга 2026-12-13): сервер ҳар кеча ёзадиган энг арзон нарх индексини
// (functions/sm_price_index.js) ўқиш ва танлаш — илова ҳисобламайди, фақат кўрсатади.
//
//   flutter test test/features/supermarket/sm_price_index_test.dart
//
// Паритет: қадоқнинг бирлик нархи — сервер basisOf (functions/test/sm_price_index_pure.test.js, PACK_VECTORS) ва
// илова SmOffer.unitPriceOfPack АЙНАН шу векторлар билан текширилади (бири ўзгарса — иккинчиси ҳам).
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:flutter_test/flutter_test.dart';

SmPriceRow _row(String g, int p, {int? p1, String v = '', String u = 'kg', int n = 3, String r = ''}) =>
    SmPriceRow(groupId: g, varietyId: v, unit: u, price: p, count: n, prevPrice: p1, regionId: r);

SmPriceIndex _idx(List<SmPriceRow> rows, {String day = '2026-12-13', int low = 2}) =>
    SmPriceIndex(id: 'xorazm', day: day, rows: rows, lowDataBelow: low);

/// [price, packQty, packUnit, кутилган бирлик нархи] — сервер тестидаги PACK_VECTORS билан бир хил.
const _packVectors = <(int, num, String, int)>[
  (47999, 5, 'kg', 9600),
  (10000, 0.75, 'l', 13333),
  (9000, 0.5, 'kg', 18000),
  (12500, 10, 'piece', 1250),
  (1, 3, 'kg', 0),
  (5000, 2.5, 'kg', 2000),
  (7, 0.002, 'kg', 3500),
];

void main() {
  group('SmPriceRow.fromMap', () {
    test('вилоят ҳужжати қатори: майдонлар, бўшлиқлар кесилади, вилоят ҳужжат id\'сидан', () {
      final r = SmPriceRow.fromMap(
        {'g': ' onion ', 'v': '', 'u': 'kg', 'p': 3200, 'n': 4, 'id': 'o1', 'p1': 3636, 'p7': 4000},
        regionId: 'xorazm',
      )!;
      expect(r.groupId, 'onion');
      expect(r.regionId, 'xorazm');
      expect(r.varietyId, '');
      expect(r.unit, 'kg');
      expect(r.price, 3200);
      expect(r.count, 4);
      expect(r.offerId, 'o1');
      expect(r.prevPrice, 3636);
      expect(r.weekPrice, 4000);
    });

    test('гуруҳ ҳужжати қатори: гуруҳ — ҳужжат id\'си, вилоят — r', () {
      final r = SmPriceRow.fromMap({'r': 'tashkent', 'v': 'red', 'u': 'kg', 'p': 3000, 'n': 1, 'id': 'o2'}, groupId: 'onion')!;
      expect(r.groupId, 'onion');
      expect(r.regionId, 'tashkent');
      expect(r.varietyId, 'red');
      expect(r.prevPrice, isNull);
    });

    test('бузуқ қатор — null (эски/янги схема ёки қўлда ёзилган ҳужжат иловани йиқитмайди)', () {
      final bad = <Object?>[
        null,
        'x',
        5,
        const [],
        const {},
        {'u': 'kg', 'p': 100, 'n': 1}, // гуруҳ йўқ
        {'g': 'a', 'p': 100, 'n': 1}, // бирлик йўқ
        {'g': 'a', 'u': ' ', 'p': 100, 'n': 1},
        {'g': 'a', 'u': 'kg', 'p': 3200.5, 'n': 1}, // пул — фақат бутун сон (8-банд)
        {'g': 'a', 'u': 'kg', 'p': '3200', 'n': 1},
        {'g': 'a', 'u': 'kg', 'p': 0, 'n': 1},
        {'g': 'a', 'u': 'kg', 'p': -5, 'n': 1},
        {'g': 'a', 'u': 'kg', 'p': 100, 'n': 0},
        {'g': 'a', 'u': 'kg', 'p': 100},
        {'g': 7, 'u': 'kg', 'p': 100, 'n': 1},
      ];
      for (final raw in bad) {
        expect(SmPriceRow.fromMap(raw), isNull, reason: '$raw');
      }
    });

    test('p1/p7 нотўғри — «кеча йўқ» деб олинади (қатор қолади)', () {
      final r = SmPriceRow.fromMap({'g': 'a', 'u': 'kg', 'p': 100, 'n': 1, 'p1': 0, 'p7': '90'})!;
      expect(r.prevPrice, isNull);
      expect(r.weekPrice, isNull);
      expect(r.dropPercent, isNull);
    });
  });

  group('SmPriceIndex.fromMap', () {
    test('ҳужжат йўқ — null; rows рўйхат эмас — бўш; бузуқ қаторлар ташланади', () {
      expect(SmPriceIndex.fromMap('xorazm', null, region: true), isNull);
      expect(SmPriceIndex.fromMap('xorazm', {'rows': 'x', 'day': '2026-12-13'}, region: true)!.rows, isEmpty);
      final i = SmPriceIndex.fromMap('xorazm', {
        'day': '2026-12-13',
        'lowDataBelow': 3,
        'rows': [
          {'g': 'onion', 'u': 'kg', 'p': 3200, 'n': 4},
          {'g': 'onion', 'u': 'kg', 'p': 'x', 'n': 4},
          null,
        ],
      }, region: true)!;
      expect(i.id, 'xorazm');
      expect(i.day, '2026-12-13');
      expect(i.lowDataBelow, 3);
      expect(i.rows.map((r) => (r.groupId, r.regionId)), [('onion', 'xorazm')]);
      expect(() => i.rows.add(_row('a', 1)), throwsUnsupportedError, reason: 'ўзгармас');
    });

    test('lowDataBelow йўқ/нотўғри — 2; day йўқ — бўш', () {
      for (final low in [null, 0, -1, '3', 2.5]) {
        expect(SmPriceIndex.fromMap('g', {'lowDataBelow': low, 'rows': []}, region: false)!.lowDataBelow, 2, reason: '$low');
      }
      expect(SmPriceIndex.fromMap('g', {'rows': []}, region: false)!.day, '');
    });

    test('«маълумот кам» — таклифлар сони чегарадан кам', () {
      final i = _idx(const [], low: 2);
      expect(i.isLowData(_row('a', 1, n: 1)), isTrue);
      expect(i.isLowData(_row('a', 1, n: 2)), isFalse, reason: 'айнан чегарада — етарли');
    });

    // Эга 2026-12-14: битта сотувчидан келган қатор ҳам «маълумот кам» (сервер `s` ва ҳужжатдаги `minSellers`).
    test('«маълумот кам» — турли сотувчилар minSellers дан кам (s); s йўқ эски қатор — фақат таклифлар сони', () {
      final i = SmPriceIndex.fromMap('xorazm', {
        'day': '2026-12-14',
        'minSellers': 2,
        'rows': [
          {'g': 'rice', 'u': 'kg', 'p': 16000, 'n': 3, 's': 1}, // битта сотувчининг 3 таклифи — кам
          {'g': 'egg', 'u': 'piece', 'p': 1300, 'n': 3, 's': 2}, // айнан чегарада — етарли
          {'g': 'milk', 'u': 'l', 'p': 9000, 'n': 3}, // эски ҳужжат (s йўқ) — етарли
          {'g': 'oil', 'u': 'l', 'p': 20000, 'n': 2, 's': 'x'}, // бузуқ s — йўқ деб олинади
        ],
      }, region: true)!;
      expect(i.rows.map((r) => r.sellers), [1, 2, null, null]);
      expect(i.rows.map(i.isLowData), [true, false, false, false]);
      final strict = SmPriceIndex.fromMap('xorazm', {'minSellers': 3, 'rows': [
        {'g': 'egg', 'u': 'piece', 'p': 1300, 'n': 5, 's': 2},
      ]}, region: true)!;
      expect(strict.isLowData(strict.rows.single), isTrue, reason: 'сервер чегараси 3 — 2 сотувчи кам');
    });

    test('minSellers йўқ/нотўғри — 2', () {
      for (final m in [null, 1, 0, '3', 2.5]) {
        expect(SmPriceIndex.fromMap('g', {'minSellers': m, 'rows': []}, region: false)!.minSellers, 2, reason: '$m');
      }
    });

    test('«Бугун арзонлашди»: битта сотувчининг арзонлашган қатори йўқ (n етарли бўлса ҳам)', () {
      final i = SmPriceIndex.fromMap('xorazm', {
        'day': '2026-12-14',
        'rows': [
          {'g': 'carrot', 'u': 'kg', 'p': 1000, 'p1': 2000, 'n': 4, 's': 1}, // 50 %, битта сотувчи — йўқ
          {'g': 'onion', 'u': 'kg', 'p': 3200, 'p1': 3636, 'n': 4, 's': 3}, // 11 %
        ],
      }, region: true)!;
      expect(smPriceDrops(i).map((r) => r.groupId), ['onion']);
    });
  });

  group('smDropPercent (пастга яхлитланади — камайишни ошириб кўрсатмайди)', () {
    test('мисоллар ва чегаралар', () {
      expect(smDropPercent(3200, 3636), 11, reason: '11.99 % → 11');
      expect(smDropPercent(9900, 10000), 1, reason: 'айнан 1 %');
      expect(smDropPercent(9901, 10000), isNull, reason: '0.99 % — кўрсатилмайди');
      expect(smDropPercent(5000, 10000), 50);
      expect(smDropPercent(10000, 10000), isNull, reason: 'ўзгармаган');
      expect(smDropPercent(11000, 10000), isNull, reason: 'қимматлашган');
      expect(smDropPercent(100, null), isNull, reason: 'кеча йўқ');
      expect(smDropPercent(100, 0), isNull);
      expect(smDropPercent(0, 100), isNull);
    });
  });

  group('smPriceDrops — «Бугун арзонлашди»', () {
    test('фақат умумий қаторлар (нав эмас), арзонлашганлари; энг кўп арзонлашгани биринчи; тенгда гуруҳ, бирлик', () {
      final i = _idx([
        _row('potato', 4000, p1: 4100), // 2 %
        _row('onion', 3200, p1: 3636), // 11 %
        _row('onion', 3000, p1: 6000, v: 'red'), // нав қатори — йўқ
        _row('rice', 12000, p1: 12000), // ўзгармаган
        _row('milk', 9000, p1: 8000, u: 'l'), // қимматлашган
        _row('carrot', 1000, p1: 2000, n: 1), // 50 %, маълумот кам — ЙЎҚ (эга 2026-12-14, Q10)
        _row('apple', 2000, p1: 2250), // 11 % — onion билан тенг, «apple» олдин
        _row('apple', 900, p1: 1012, u: 'piece'), // 11 % — бирлик бўйича кейин
      ]);
      expect(smPriceDrops(i).map((r) => '${r.groupId}/${r.unit}/${r.dropPercent}'), [
        'apple/kg/11',
        'apple/piece/11',
        'onion/kg/11',
        'potato/kg/2',
      ]);
    });

    test('лимит; арзонлашган йўқ — бўш', () {
      final i = _idx([for (var k = 0; k < 8; k++) _row('g$k', 1000, p1: 1100 + k)]);
      expect(smPriceDrops(i, limit: 3), hasLength(3));
      expect(smPriceDrops(i), hasLength(5));
      expect(smPriceDrops(_idx([_row('a', 100, p1: 100)])), isEmpty);
    });

    test('сузгич (номли гуруҳлар) лимитдан ОЛДИН: номсиз гуруҳ юқорида бўлса ҳам 5 та номли тўлиқ (review app-logic-2)',
        () {
      final i = _idx([
        _row('old_grp', 1000, p1: 3000), // 66 % — таксономияда йўқ (номсиз)
        _row('onion', 3200, p1: 3636), // 11
        _row('potato', 4000, p1: 4400), // 9
        _row('carrot', 1000, p1: 1075), // 6
        _row('rice', 9600, p1: 10000), // 4
        _row('apple', 2000, p1: 2062), // 3
      ]);
      expect(smPriceDrops(i).map((r) => r.groupId), ['old_grp', 'onion', 'potato', 'carrot', 'rice'],
          reason: 'сузгичсиз — аввалгидек');
      expect(smPriceDrops(i, where: (r) => r.groupId != 'old_grp').map((r) => r.groupId),
          ['onion', 'potato', 'carrot', 'rice', 'apple'],
          reason: 'номсиз қатор 6-ўриндаги номли «apple»ни сиқиб чиқармасин');
      expect(smPriceDrops(i, where: (_) => false), isEmpty);
    });
  });

  // Эга 2026-12-14 (Q10 «ок»): маълумоти кам қатор (таклифлар lowDataBelow дан кам) ФАҚАТ «Бугун арзонлашди»дан чиқади;
  // «Вилоятларда нарх»да «маълумот кам» белгиси билан қолади.
  group('smPriceDrops — маълумоти кам қатор «Бугун арзонлашди»да йўқ (Q10)', () {
    test('мусбат: таклифлар чегарадан кўп — бор', () {
      final i = _idx([_row('onion', 3200, p1: 3636, n: 5)], low: 2);
      expect(smPriceDrops(i).map((r) => r.groupId), ['onion']);
    });

    test('манфий: таклифлар чегарадан кам — йўқ, энг кўп арзонлашган бўлса ҳам', () {
      final i = _idx([
        _row('carrot', 1000, p1: 2000, n: 1), // 50 %, маълумот кам
        _row('onion', 3200, p1: 3636, n: 4), // 11 %
      ], low: 2);
      expect(smPriceDrops(i).map((r) => r.groupId), ['onion']);
      expect(smPriceDrops(_idx([_row('carrot', 1000, p1: 2000, n: 1)], low: 2)), isEmpty,
          reason: 'фақат маълумоти кам арзонлашган — рўйхат бўш (чип чиқмайди)');
    });

    test('чегара: таклифлар сони айнан lowDataBelow — бор (етарли); бир кам — йўқ', () {
      final at = _idx([_row('onion', 3200, p1: 3636, n: 2)], low: 2);
      expect(at.isLowData(at.rows.single), isFalse);
      expect(smPriceDrops(at).map((r) => r.groupId), ['onion']);
      final custom = _idx([
        _row('onion', 3200, p1: 3636, n: 3), // = 3 — бор
        _row('potato', 4000, p1: 4400, n: 2), // < 3 — йўқ
      ], low: 3);
      expect(smPriceDrops(custom).map((r) => r.groupId), ['onion']);
    });

    test('маълумоти кам қаторлар лимитни эгалламайди (сузгич лимитдан ОЛДИН)', () {
      final i = _idx([
        for (var k = 0; k < 3; k++) _row('low$k', 1000, p1: 3000, n: 1), // 66 %, маълумот кам
        for (var k = 0; k < 5; k++) _row('ok$k', 1000, p1: 1100 + k), // 9 %
      ]);
      expect(smPriceDrops(i).map((r) => r.groupId), ['ok0', 'ok1', 'ok2', 'ok3', 'ok4']);
    });

    test('бошқа жойда қолади: «Вилоятларда нарх» маълумоти кам қаторни ўчирмайди', () {
      final g = SmPriceIndex(id: 'onion', day: '2026-12-13', rows: [
        _row('onion', 3000, r: 'tashkent', n: 1),
        _row('onion', 3200, r: 'samarkand', n: 5),
      ]);
      final rows = smPriceByRegion(g);
      expect(rows.map((r) => r.regionId), ['tashkent', 'samarkand']);
      expect(g.isLowData(rows.first), isTrue, reason: 'UI нарх ўрнида «маълумот кам» белгисини кўрсатади');
    });
  });

  group('smPriceByRegion — «Вилоятларда нарх»', () {
    test('умумий қаторлар, арзонидан қимматига; тенгда вилоят id', () {
      final g = SmPriceIndex(id: 'onion', day: '2026-12-13', rows: [
        _row('onion', 3500, r: 'xorazm'),
        _row('onion', 3000, r: 'tashkent', n: 1),
        _row('onion', 3200, r: 'samarkand'),
        _row('onion', 3200, r: 'andijan'),
        _row('onion', 2000, r: 'xorazm', v: 'red'), // нав — йўқ
      ]);
      expect(smPriceByRegion(g).map((r) => r.regionId), ['tashkent', 'andijan', 'samarkand', 'xorazm']);
    });

    test('бирлик: энг кўп вилоятда учрайдигани (кг ва л аралашмайди); тенгда алифбо; берилса — ўша', () {
      final g = SmPriceIndex(id: 'milk', day: '2026-12-13', rows: [
        _row('milk', 9000, u: 'l', r: 'a'),
        _row('milk', 8000, u: 'l', r: 'b'),
        _row('milk', 3000, u: 'piece', r: 'c'),
      ]);
      expect(smPriceByRegion(g).map((r) => r.unit).toSet(), {'l'});
      expect(smPriceByRegion(g, unit: 'piece').single.regionId, 'c');
      final tie = SmPriceIndex(id: 'x', day: '', rows: [_row('x', 1, u: 'l', r: 'a'), _row('x', 2, u: 'kg', r: 'b')]);
      expect(smPriceByRegion(tie).single.unit, 'kg');
      expect(smPriceByRegion(SmPriceIndex(id: 'x', day: '', rows: [_row('x', 1, v: 'only_variety')])), isEmpty);
    });

    test('харидор вилояти озчиликдаги бирликда — ўша бирлик (ўз қатори йўқолмасин; review app-logic-4)', () {
      final g = SmPriceIndex(id: 'eggs', day: '2026-12-13', rows: [
        _row('eggs', 1500, u: 'piece', r: 'tashkent'),
        _row('eggs', 1400, u: 'piece', r: 'samarkand'),
        _row('eggs', 15000, u: 'kg', r: 'xorazm'),
      ]);
      expect(smPriceByRegion(g).map((r) => r.regionId), ['samarkand', 'tashkent'], reason: 'сукут — кўпчилик бирлиги');
      expect(smPriceByRegion(g, preferRegion: 'xorazm').map((r) => r.regionId), ['xorazm']);
      expect(smPriceByRegion(g, preferRegion: 'andijan').map((r) => r.regionId), ['samarkand', 'tashkent'],
          reason: 'харидор вилоятида қатор йўқ — кўпчилик бирлиги');
      expect(smPriceByRegion(g, unit: 'piece', preferRegion: 'xorazm').map((r) => r.regionId), ['samarkand', 'tashkent'],
          reason: 'аниқ бирлик берилса — ўша');
      // Харидор вилоятида икки бирлик: улардан бошқа вилоятларда кўпроқ учрайдигани (умумий кўпчилик «l» эмас).
      final both = SmPriceIndex(id: 'x', day: '', rows: [
        _row('x', 10, u: 'kg', r: 'xorazm'),
        _row('x', 20, u: 'piece', r: 'xorazm'),
        _row('x', 30, u: 'piece', r: 'a'),
        _row('x', 40, u: 'piece', r: 'b'),
        _row('x', 50, u: 'l', r: 'c'),
        _row('x', 60, u: 'l', r: 'd'),
        _row('x', 70, u: 'l', r: 'e'),
        _row('x', 80, u: 'l', r: 'f'),
      ]);
      expect(smPriceByRegion(both, preferRegion: 'xorazm').map((r) => r.regionId), ['xorazm', 'a', 'b']);
      expect(smPriceByRegion(both).map((r) => r.unit).toSet(), {'l'});
    });
  });

  group('isFreshAt — эски индекс кўрсатилмайди', () {
    test('бугунги ва кечаги — янги; ундан эски / санасиз — йўқ', () {
      final now = DateTime.utc(2026, 12, 13, 6); // Тошкент 11:00, 13-декабр
      expect(_idx(const [], day: '2026-12-13').isFreshAt(now), isTrue);
      expect(_idx(const [], day: '2026-12-12').isFreshAt(now), isTrue, reason: 'тунги ҳисобгача кечагиси энг янгиси');
      expect(_idx(const [], day: '2026-12-11').isFreshAt(now), isFalse, reason: 'ҳисоб тўхтаган');
      expect(_idx(const [], day: '').isFreshAt(now), isFalse);
    });

    test('Тошкент ярим тунида алмашади (UTC эмас)', () {
      final before = DateTime.utc(2026, 12, 13, 18, 59, 59); // Тошкент 13-декабр 23:59:59
      final after = DateTime.utc(2026, 12, 13, 19); // Тошкент 14-декабр 00:00
      expect(_idx(const [], day: '2026-12-12').isFreshAt(before), isTrue);
      expect(_idx(const [], day: '2026-12-12').isFreshAt(after), isFalse);
      expect(_idx(const [], day: '2026-12-13').isFreshAt(after), isTrue);
    });
  });

  group('паритет: қадоқ бирлик нархи (сервер индекси = илова карточкаси)', () {
    test('PACK_VECTORS — SmOffer.unitPriceOfPack', () {
      for (final (price, packQty, packUnit, want) in _packVectors) {
        final o = SmOffer.fromMap('o', {
          'smGroupId': 'g',
          'price': price,
          'unit': 'pack',
          'packQty': packQty,
          'packUnit': packUnit,
        });
        expect(o.unitPriceOfPack, want, reason: '$price/$packQty$packUnit');
      }
    });

    test('харидор нархи (smBuyerPrice) асосида — сервер buyerPriceOf билан бир хил', () {
      final o = SmOffer.fromMap('o', {
        'smGroupId': 'g',
        'price': 9000,
        'smBuyerPrice': 10000,
        'unit': 'pack',
        'packQty': 0.75,
        'packUnit': 'l',
      }, buyer: true);
      expect(o.unitPriceOfPack, 13333);
    });

    test('packQty сон эмас — бирлик нархи йўқ (сервер ҳам солиштирмайди: B3b)', () {
      for (final q in ['2', true, null]) {
        final o = SmOffer.fromMap('o', {'smGroupId': 'g', 'price': 10000, 'unit': 'pack', 'packQty': q, 'packUnit': 'kg'});
        expect(o.unitPriceOfPack, isNull, reason: '$q');
      }
    });
  });
}
