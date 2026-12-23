// «AVA ёрдамчиси» луғати ва аниқловчиси (эга 2026-12-23, SPEC §Тестлар): ҳақиқий актив луғати билан — кирилл, лотин
// ва рус ёзувлари, контекст (танланган тугма), «AI» сўзи йўқлиги, тасдиқланган сўзлар сони.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/assistant/agent/ava_navigator.dart' show avaNavSpecOf;
import 'package:ava_gurlan/features/assistant/robot/robot_dictionary.dart';
import 'package:ava_gurlan/features/assistant/robot/robot_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../restaurants/restaurants_l10n_harness.dart' show loadLang;

late Map<String, dynamic> _json;
late RobotResolver _r;

RobotOpen _open(String text, {RobotMode? mode}) {
  final r = _r.resolve(text, mode: mode);
  expect(r, isA<RobotOpen>(), reason: '«$text» → ${r.runtimeType}');
  return r as RobotOpen;
}

RobotAsk _ask(String text, {RobotMode? mode}) {
  final r = _r.resolve(text, mode: mode);
  expect(r, isA<RobotAsk>(), reason: '«$text» → ${r.runtimeType}');
  return r as RobotAsk;
}

void _target(RobotOpen o, String id, [Map<String, String>? args]) {
  expect(o.target.id, id);
  if (args != null) {
    for (final e in args.entries) {
      expect(o.target.param(e.key), e.value, reason: '${o.target.id}.${e.key}');
    }
  }
}

void main() {
  setUpAll(() {
    _json = jsonDecode(File(kRobotDictionaryAsset).readAsStringSync()) as Map<String, dynamic>;
    _r = RobotResolver(RobotDictionary.parse(_json));
  });

  group('луғат — ягона манба', () {
    test('тасдиқланган қоралама сонлари сақланган: А 360 сўз, Б 216 ибора, В 22 савол, Г 42 ният сўзи', () {
      var a = 0;
      for (final s in _json['sell'] as List) {
        for (final c in (s as Map)['cats'] as List) {
          a += ((c as Map)['words'] as List).length;
        }
      }
      var b = 0;
      for (final g in _json['go'] as List) {
        b += ((g as Map)['words'] as List).length;
      }
      final amb = _json['amb'] as List;
      final pay = amb.firstWhere((x) => (x as Map)['id'] == 'pay') as Map;
      var d = 0;
      for (final i in _json['intents'] as List) {
        d += ((i as Map)['words'] as List).length;
      }
      expect(a, 360);
      expect(b + (pay['words'] as List).length, 216, reason: 'тўлов умумий иборалари В бўлимидаги саволга кўчди');
      expect(amb.length - 1, 22);
      expect(d, 42);
    });

    test('ҳар бир нишон навигаторда бор; ҳар бир калит 3 тилда; «AI» сўзи йўқ', () {
      final keys = <String>{};
      final targets = <String>{};
      void target(Object? t) {
        if (t is Map && t['t'] is String) targets.add(t['t'] as String);
      }

      for (final g in _json['go'] as List) {
        target(g);
      }
      for (final a in _json['amb'] as List) {
        keys.add((a as Map)['q'] as String);
        for (final o in a['o'] as List) {
          keys.add((o as Map)['l'] as String);
          for (final k in const ['s', 'o', 'h', 'r', 'n']) {
            target(o[k]);
          }
        }
      }
      targets.addAll(['market.add', 'market.home', 'gold.add', 'realty.add', 'realty.home', 'services.search', 'jobs.add',
          'jobs.home', 'vacancy.add', 'vacancies.home', 'yuk_local.driver_add', 'yuk_local.home', 'tutors.join', 'tutors.home',
          'aralash.home']);
      for (final t in targets) {
        expect(avaNavSpecOf(t), isNotNull, reason: t);
        keys.add(robotPlaceKey(t, const {}));
      }
      for (final o in kRobotUnknownChoices) {
        keys.add(o.placeKey);
      }
      keys.addAll([
        'robot_q_uy', 'robot_q_service_kind', 'robot_q_vacancy_kind', 'robot_q_tutor_kind', 'robot_opt_need_service',
        'robot_opt_offer_service', 'robot_opt_find_job', 'robot_toast_title', 'robot_toast_open', 'robot_toast_services',
        for (final c in kRobotAnnounceChoices) c.labelKey,
        ...kRobotModeLabelKeys.values,
        for (final l in kRobotModeChips.values) ...l,
      ]);
      for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(lang);
        for (final k in keys) {
          expect(m[k]?.trim().isNotEmpty, isTrue, reason: '$lang: $k');
        }
        for (final e in m.entries.where((e) => e.key.startsWith('robot_') && !e.key.startsWith('robot_btn_'))) {
          expect(RegExp(r'\bAI\b').hasMatch(e.value), isFalse, reason: '$lang: ${e.key} = ${e.value}');
        }
        // Янги лотин алифбоси: ö ğ ş ç (o' g' sh ch эмас).
        if (lang == 'uz_Latn') {
          for (final e in m.entries.where((e) => e.key.startsWith('robot_') && !e.key.startsWith('robot_btn_'))) {
            expect(RegExp(r"o'|g'|O'|G'").hasMatch(e.value), isFalse, reason: '${e.key} = ${e.value}');
          }
        }
      }
    });
  });

  group('SPEC жадвали (кирилл)', () {
    test('«сигир» → market.add: Мол бозори, ном «Сигир»', () {
      final o = _open('сигир');
      _target(o, 'market.add', {'marketId': 'livestock', 'category': 'cattle', 'title': 'Сигир'});
      expect(o.title, 'Сигир');
      expect(o.placeKey, 'home_module_livestock_market');
    });

    test('«нон» → савол: сотаман / сотиб оламан', () {
      final a = _ask('нон');
      expect(a.questionKey, 'robot_q_non');
      expect(a.choices.map((c) => c.labelKey), ['robot_opt_sell', 'robot_opt_buy']);
      expect(a.choices.last.open.target.id, 'bread.home');
    });

    test('«нон сотаман» → нон сотувчи шакли йўқ — энг яқини: бозорсиз эълон шакли, ном «Нон»', () {
      final o = _open('нон сотаман');
      _target(o, 'market.add', {'title': 'Нон'});
      expect(o.target.param('marketId'), isNull, reason: '«Қаерда сотасиз?» чиплари');
    });

    test('«нон буюртма» → нон буюртма экрани', () => _target(_open('нон буюртма'), 'bread.home'));

    test('«такси» → савол: туман ичида / шаҳарлараро / маршрут', () {
      final a = _ask('такси');
      expect(a.choices.map((c) => c.open.target.id), ['local_taxi.home', 'intercity.search', 'marshrut.home']);
    });

    test('«сантехникман» → хизмат эълони', () => _target(_open('сантехникман'), 'jobs.add', {'kind': 'service'}));

    test('«сантехник керак» → хизматлар рўйхати (шу сўз бўйича)', () {
      final o = _open('сантехник керак');
      _target(o, 'services.search', {'query': 'сантехник'});
      expect(o.query, 'Сантехник');
    });

    test('«ходим керак» → вакансия', () => _target(_open('ходим керак'), 'vacancy.add'));

    test('номаълум сўз → unknown (фақат сўзнинг ўзи)', () {
      final r = _r.resolve('Фывапролдж');
      expect(r, isA<RobotUnknown>());
      expect((r as RobotUnknown).text, 'Фывапролдж');
    });
  });

  group('лотин ва рус ёзувлари', () {
    test('лотин (эски ва янги алифбо)', () {
      _target(_open('sigir'), 'market.add', {'marketId': 'livestock', 'title': 'Sigir'});
      expect(_ask('non').questionKey, 'robot_q_non');
      _target(_open('non sotaman'), 'market.add', {'title': 'Non'});
      _target(_open('non buyurtma'), 'bread.home');
      expect(_ask('taksi').questionKey, 'robot_q_taksi');
      _target(_open('santexnikman'), 'jobs.add', {'kind': 'service'});
      _target(_open('santexnik kerak'), 'services.search', {'query': 'сантехник'});
      _target(_open('xodim kerak'), 'vacancy.add');
      _target(_open('qöy sotaman'), 'market.add', {'marketId': 'livestock', 'category': 'sheep_goat'});
      _target(_open("qo'y sotaman"), 'market.add', {'marketId': 'livestock', 'category': 'sheep_goat'});
    });

    test('рус', () {
      _target(_open('продаю корову'), 'market.add', {'marketId': 'livestock', 'category': 'cattle'});
      _target(_open('нужен сантехник'), 'services.search', {'query': 'сантехник'});
      _target(_open('заказ хлеба'), 'bread.home');
      expect(_ask('такси').questionKey, 'robot_q_taksi');
      expect(_ask('курица').questionKey, 'robot_q_tovuq');
      _target(_open('требуется сотрудник'), 'vacancy.add');
      expect(_r.resolve('абвгдежз'), isA<RobotUnknown>());
    });
  });

  group('контекст (танланган тугма)', () {
    test('«Сотиб олмоқчиман» → «нон» — савол йўқ, нон буюртма экрани', () {
      _target(_open('нон', mode: RobotMode.buy), 'bread.home');
      _target(_open('non', mode: RobotMode.buy), 'bread.home');
    });

    test('«Маҳсулот сотмоқчиман» → «нон» — сотиш шакли; «сигир» — эълон', () {
      _target(_open('нон', mode: RobotMode.sell), 'market.add', {'title': 'Нон'});
      _target(_open('Машина', mode: RobotMode.sell), 'market.add', {'marketId': 'auto', 'category': 'cars'});
    });

    test('«Хизмат керак» → «сантехник» — рўйхат; «Эълон бермоқчиман» → «сантехник» — хизмат эълони', () {
      _target(_open('сантехник', mode: RobotMode.service), 'services.search', {'query': 'сантехник'});
      _target(_open('сантехник', mode: RobotMode.announce), 'jobs.add', {'kind': 'service'});
    });

    test('«оламан» (PROPOSED) — сотиб олиш; узун тасдиқланган иборалар устун', () {
      _target(_open('сигир оламан'), 'market.home', {'marketId': 'livestock'});
      _target(_open('сабзи оламан'), 'market.home', {'marketId': 'farm', 'category': 'vegetables'});
      _target(_open('ишга оламан'), 'vacancy.add');
      _target(_open('квартирант оламан'), 'realty.add');
    });

    test('матндаги ният тугмадан устун: «Сотиб олмоқчиман» + «сигир сотаман» → эълон', () {
      _target(_open('сигир сотаман', mode: RobotMode.buy), 'market.add', {'marketId': 'livestock'});
    });

    test('тугма номи ёзилса — шу контекст; фақат ният — контекст саволи', () {
      final r = _r.resolve('Маҳсулот сотмоқчиман', modeLabels: {'Маҳсулот сотмоқчиман': RobotMode.sell});
      expect(r, isA<RobotPrompt>());
      expect((r as RobotPrompt).mode, RobotMode.sell);
      expect((_r.resolve('сотаман') as RobotPrompt).mode, RobotMode.sell);
      expect((_r.resolve('керак') as RobotPrompt).mode, RobotMode.buy);
    });

    test('саволдан кейин «сотаман» — олдинги «нон» билан', () {
      final a = _ask('нон');
      final r = _r.resolveFollowUp(a, 'сотаман');
      expect(r, isA<RobotOpen>());
      _target(r as RobotOpen, 'market.add', {'title': 'Нон'});
    });
  });

  group('бошқа қоидалар', () {
    test('узун ибора битта сўздан устун: «кир ювиш машинаси» — Маиший техника (машина саволи эмас)', () {
      _target(_open('кир ювиш машинаси сотаман'), 'market.add', {'marketId': 'appliances', 'category': 'washers'});
    });

    test('бир бозорнинг икки сўзи: «тилла узук» — тилла, узук бўлими', () {
      _target(_open('тилла узук'), 'gold.add', {'category': 'rings'});
    });

    test('қўшимча: «сигирни сотаман», «уйни ижарага бераман»', () {
      _target(_open('сигирни сотаман'), 'market.add', {'marketId': 'livestock'});
      _target(_open('уйни ижарага бераман'), 'realty.add');
    });

    test('«ун» (ғалла) «унда» сўзидан чиқмайди', () {
      expect(_r.resolve('унда'), isA<RobotUnknown>());
    });

    test('бўлимлар: Б (экран) — тўғридан-тўғри', () {
      _target(_open('такси керак'), 'local_taxi.home');
      _target(_open('Хитой бозори'), 'china.home');
      _target(_open('шиномонтаж'), 'tire.home');
      _target(_open('мойка'), 'car_wash.home');
      _target(_open('танишув'), 'dating.home');
      _target(_open('видеолар'), 'tv_market.home');
      _target(_open('заводлар'), 'factories.home');
      _target(_open('курьер керак'), 'courier.home');
      _target(_open('Click'), 'pay.click');
      _target(_open('кран оқяпти'), 'demand.composer', {'intent': 'кран оқяпти'});
      _target(_open('машинам бор'), 'yuk_local.driver_add');
      _target(_open('дарс бераман'), 'tutors.join');
      _target(_open('квартира ижарага бераман'), 'realty.add');
      _target(_open('йўқотдим'), 'jobs.add', {'kind': 'ad'});
    });

    test('эълон ҳеч қачон нашр қилинмайди: фақат шакл / рўйхат нишонлари', () {
      for (final t in ['сигир', 'нон сотаман', 'сантехникман', 'ходим керак', 'уй ижарага бераман', 'машинам бор']) {
        final o = _open(t);
        expect(o.target.id, isNot(contains('publish')));
        expect(o.target.id, isNot(contains('submit')));
      }
    });
  });
}
