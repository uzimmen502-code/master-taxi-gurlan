// Тезлик аудити 2026-12-14 P0 «Бош экран қидируви» (эга 2026-12-15): олдиндан ҳисобланган калитлар
// ([CatalogSearch.prepare]) натижаси аввалги [CatalogSearch.matches] / [CatalogSearch.score] ва
// [GlobalSearch.rank] билан АЙНАН бир хил бўлиши; калитлар фон isolate'да ҳам бир хил ҳисобланиши.
//   flutter test test/core/catalog_search_keys_test.dart
import 'dart:math' as math;

import 'package:ava_gurlan/core/utils/catalog_search.dart';
import 'package:ava_gurlan/core/utils/global_search.dart';
import 'package:ava_gurlan/models/search_index_entry.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _titles = <String>[
  'Гуруч Лазер 1-нав',
  'guruch devzira',
  'Нонвой керак',
  'Такси Гурлан — Урганч',
  'Савдо агентларига ҳамкорлик таклиф қилинади',
  'Ўқитувчи (математика)',
  "O'qituvchi ingliz tili",
  'oʻqituvchi kerak',
  'Мотоцикл сотилади',
  'mototsikl Honda',
  'Тошкентлик юкчи',
  'Ишхона ижарага',
  'Ишонч телефони',
  'Оқгуруч',
  'Сут 1 литр 12000',
  'Coca-Cola 1,5 л',
  'Şakar 1 kg',
  'Чой кўк',
  'Gurlan non markazi',
  '',
];

const _extras = <List<String>>[
  ['Онлайн бозор', '35000', 'бозор', 'bozor'],
  ['ИШ ЭЪЛОН', 'иш', 'ish', 'вакансия'],
  ['Нон', 'non', 'патир'],
  ['Улгуржи бозор · AVA', 'ава', 'ava', 'улгуржи', 'ulgurji'],
  [],
  ['Гурлан', 'Урганч', 'gurlan', 'urganch'],
];

const _queries = <String>[
  'гуруч',
  'guruch',
  'GURUCH',
  'гу',
  'gur',
  'нон',
  'non',
  'такси',
  'taksi',
  'такси таклиф',
  'иш',
  'ish',
  'ўқитувчи',
  "o'qituvchi",
  'oʻqituvchi',
  'öqituvchi',
  'мотоцикл',
  'mototsikl',
  'Тошкент',
  'Тошкентлик',
  'юк',
  'сут 12000',
  '35000',
  'coca',
  'шакар',
  'shakar',
  'чой кўк',
  'гурлан урганч',
  'бозор',
  '  гуруч   лазер ',
  'а',
  '',
  'x',
];

/// Тасодифий (уруғи қатъий) сўзлар — кирилл/лотин бўғинлар, morph қўшимчалари.
List<String> _fuzz(int n, int seed) {
  final r = math.Random(seed);
  const parts = [
    'гу', 'руч', 'нон', 'вой', 'так', 'си', 'чи', 'лар', 'хона', 'ли', 'лик', 'ўқ', 'и', 'тув',
    'gu', 'ruch', 'non', 'voy', 'tak', 'si', 'chi', 'lar', 'xona', "o'", 'q', 'sh', 'ch', 'ya', 'yo', 'ts', 'ng',
    'ö', 'ğ', 'ş', 'ç', 'ʻ', '1', '0', ' ', '-',
  ];
  return [
    for (var i = 0; i < n; i++) [for (var j = 0; j < 1 + r.nextInt(6); j++) parts[r.nextInt(parts.length)]].join(),
  ];
}

void main() {
  group('CatalogSearch калитлари = аввалги функциялар', () {
    test('matches ва score — қўлда танланган ва тасодифий мисолларда айнан бир хил', () {
      final titles = [..._titles, ..._fuzz(120, 7)];
      final queries = [..._queries, ..._fuzz(80, 11)];
      var checked = 0, matched = 0;
      for (var i = 0; i < titles.length; i++) {
        final title = titles[i];
        final extra = [..._extras[i % _extras.length], ..._fuzz(i % 3, i)];
        final fields = [title, ...extra];
        final keys = CatalogSearch.prepare(fields: fields, title: title, extra: extra);
        for (final q in queries) {
          final cq = CatalogSearchQuery.of(q);
          final m = CatalogSearch.matches(q, fields);
          expect(CatalogSearch.matchesKeys(cq, keys), m, reason: 'matches «$q» / «$title»');
          expect(CatalogSearch.scoreKeys(cq, keys), CatalogSearch.score(q, title: title, extra: extra),
              reason: 'score «$q» / «$title»');
          checked++;
          if (m) matched++;
        }
      }
      expect(checked, greaterThan(15000));
      expect(matched, greaterThan(200), reason: 'мос келадиганлари ҳам етарли текширилди');
    });

    test('GlobalSearch.rankKeys — rank билан бир хил тартиб ва сон (intent, priorityBoost, геo)', () {
      final pool = <SearchIndexEntry>[
        for (var i = 0; i < _titles.length; i++)
          SearchIndexEntry(
            id: 'e$i',
            type: const [
              SearchIndexEntry.typeJob,
              SearchIndexEntry.typeService,
              SearchIndexEntry.typeIntercityRoute,
              SearchIndexEntry.typeBreadProduct,
              SearchIndexEntry.typeMarketAd,
              SearchIndexEntry.typePlatformProduct,
            ][i % 6],
            moduleId: const ['jobs', 'local_taxi', 'intercity', 'bread', 'cheap_products_home', 'platform'][i % 6],
            title: _titles[i],
            subtitle: _extras[i % _extras.length].isEmpty ? '' : _extras[i % _extras.length].first,
            price: i.isEven ? 1000 * i : null,
            keywords: _extras[(i + 1) % _extras.length],
            searchTokens: _fuzz(i % 4, i + 100),
            from: i % 5 == 0 ? 'Гурлан' : '',
            to: i % 5 == 0 ? 'Урганч' : '',
            priorityBoost: i % 4,
            active: i != 3,
          ),
      ];
      // Бир тўпламда (умумий memo билан) — иловадаги каби.
      final keys = catalogSearchPrepareAll([for (final e in pool) GlobalSearch.keysInput(e)]);
      for (final q in [..._queries, 'такси гурлан', 'иш нон', 'yuk', 'шаҳарлараро такси']) {
        final a = GlobalSearch.rank(pool, q, limit: 30).map((e) => e.id).toList();
        final b = GlobalSearch.rankKeys(pool, keys, q, limit: 30).map((e) => e.id).toList();
        expect(b.toSet(), a.toSet(), reason: q);
        // Тенг балл ва ном (сорт барқарор эмас) бўлмаса — тартиб ҳам бир хил.
        final scoresA = [for (final id in a) GlobalSearch.score(pool.firstWhere((e) => e.id == id), q)];
        final scoresB = [for (final id in b) GlobalSearch.score(pool.firstWhere((e) => e.id == id), q)];
        expect(scoresB, scoresA, reason: q);
      }
    });

    test('калитлар фон isolate\'да (compute) ҳисобланса ҳам — бир хил натижа', () async {
      final inputs = <CatalogSearchInput>[
        for (var i = 0; i < _titles.length; i++)
          (fields: [_titles[i], ..._extras[i % _extras.length]], title: _titles[i], extra: _extras[i % _extras.length]),
      ];
      final bg = await compute(catalogSearchPrepareAll, inputs);
      final inline = catalogSearchPrepareAll(inputs);
      expect(bg.length, inline.length);
      for (final q in _queries) {
        final cq = CatalogSearchQuery.of(q);
        for (var i = 0; i < inputs.length; i++) {
          expect(CatalogSearch.matchesKeys(cq, bg[i]), CatalogSearch.matchesKeys(cq, inline[i]));
          expect(CatalogSearch.scoreKeys(cq, bg[i]), CatalogSearch.scoreKeys(cq, inline[i]));
        }
      }
    });

    test('ўлчов (тахмин учун): 1500 та ёзувда сўров — калитлар билан ва аввалгидек', () {
      final pool = <SearchIndexEntry>[
        for (var i = 0; i < 1500; i++)
          SearchIndexEntry(
            id: 'p$i',
            type: SearchIndexEntry.typeMarketAd,
            moduleId: 'cheap_products_home',
            title: '${_titles[i % _titles.length]} ${_fuzz(2, i).join(' ')}',
            subtitle: 'Онлайн бозор',
            price: 1000 + i,
            keywords: const ['бозор', 'bozor', 'эълон', 'сотиш'],
            searchTokens: _fuzz(24, i + 5000),
          ),
      ];
      final prep = Stopwatch()..start();
      final keys = catalogSearchPrepareAll([for (final e in pool) GlobalSearch.keysInput(e)]);
      prep.stop();
      final fast = Stopwatch()..start();
      for (final q in ['g', 'gu', 'gur', 'guru', 'guruc', 'guruch']) {
        GlobalSearch.rankKeys(pool, keys, q, limit: 30);
      }
      fast.stop();
      final slow = Stopwatch()..start();
      for (final q in ['g', 'gu', 'gur', 'guru', 'guruc', 'guruch']) {
        GlobalSearch.rank(pool, q, limit: 30);
      }
      slow.stop();
      // ignore: avoid_print
      print('1500 entries (JIT, desktop): prepare once ${prep.elapsedMilliseconds} ms; '
          '6 queries with keys ${fast.elapsedMilliseconds} ms; 6 queries old way ${slow.elapsedMilliseconds} ms');
      expect(fast.elapsedMilliseconds, lessThan(slow.elapsedMilliseconds));
    });
  });
}
