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
      // 216 (тасдиқланган қоралама) + 1 «менга иш керак» (эга 2026-12-23, иш излаш — «Менга иш керак» контексти).
      // + 2 «ҳисоб китоб», «ҳисобни тўлдириш» (эга 2026-12-25: «Ҳамён» → «Ҳисоб-китоб»; эски «ҳамён» сўзлари сақланган).
      expect(b + (pay['words'] as List).length, 219, reason: 'тўлов умумий иборалари В бўлимидаги саволга кўчди');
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
          'aralash.home', 'market.search', 'gold.view']);
      for (final t in targets) {
        expect(avaNavSpecOf(t), isNotNull, reason: t);
        keys.add(robotPlaceKey(t, const {}));
      }
      for (final o in kRobotUnknownChoices) {
        keys.add(o.placeKey);
      }
      keys.addAll([
        'robot_q_uy', 'robot_q_need_offer', 'robot_q_sell_buy', 'robot_q_vacancy_kind', 'robot_q_tutor_kind',
        'robot_q_did_you_mean', 'robot_q_intent', 'robot_opt_need_word', 'robot_opt_offer_ad', 'robot_opt_find_job',
        'robot_toast_title', 'robot_toast_open', 'robot_toast_services', 'robot_toast_search',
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

  // Эга 2026-12-23 (2-қарор) қарор жадвали — ҳар қатор алоҳида тест. Робот мақсадни ТАХМИН ҚИЛМАЙДИ.
  group('қарор жадвали', () {
    test('«Сигир» → савол: «Сигир сотмоқчимисиз ёки сотиб олмоқчимисиз?» [Сотаман] [Сотиб оламан]', () {
      final a = _ask('Сигир');
      expect(a.questionKey, 'robot_q_sell_buy');
      expect(a.params, {'word': 'Сигир'});
      expect(a.choices.map((c) => c.labelKey), ['robot_opt_sell', 'robot_opt_buy']);
      _target(a.choices.first.open!, 'market.add', {'marketId': 'livestock', 'category': 'cattle', 'title': 'Сигир'});
      _target(a.choices.last.open!, 'market.search', {'marketId': 'livestock', 'category': 'cattle', 'query': 'сигир'});
    });

    test('ҲАММА маҳсулот учун: ниятсиз — савол (бозорлар, тилла, аралаш)', () {
      for (final w in ['Телевизор', 'Картошка', 'Нексия', 'Сирға', 'Диван', 'Қўй гўшти', 'Музлаткич']) {
        expect(_ask(w).questionKey, 'robot_q_sell_buy', reason: w);
      }
      final g = _ask('сирға');
      _target(g.choices.first.open!, 'gold.add', {'category': 'earrings'});
      _target(g.choices.last.open!, 'gold.view', {'category': 'earrings'});
      final ar = _ask('диван');
      _target(ar.choices.first.open!, 'market.add', {'title': 'Диван'});
      _target(ar.choices.last.open!, 'aralash.home', {'query': 'диван'});
    });

    test('«Сигир сотаман» → эълон шакли (ном ёзилган)', () {
      _target(_open('Сигир сотаман'), 'market.add', {'marketId': 'livestock', 'title': 'Сигир'});
    });

    test('«Сигир оламан» → Мол бозори «сигир» бўйича', () {
      final o = _open('Сигир оламан');
      _target(o, 'market.search', {'marketId': 'livestock', 'query': 'сигир'});
      expect(o.query, 'Сигир');
    });

    test('«Сантехник» → савол: «Сантехник керакми ёки ўз хизматингизни эълон қилмоқчимисиз?»', () {
      final a = _ask('Сантехник');
      expect(a.questionKey, 'robot_q_need_offer');
      expect(a.params, {'word': 'Сантехник'});
      expect(a.choices.first.labelKey, 'robot_opt_need_word');
      expect(a.choices.first.labelParams, {'word': 'Сантехник'});
      _target(a.choices.first.open!, 'services.search', {'query': 'сантехник'});
      expect(a.choices.last.labelKey, 'robot_opt_offer_ad');
      _target(a.choices.last.open!, 'jobs.add', {'kind': 'service', 'title': 'Сантехник'});
    });

    test('ҲАММА касб учун: ниятсиз — савол', () {
      for (final w in ['Электрик', 'Сварка', 'Фотограф', 'Тикувчи', 'Сартарош']) {
        expect(_ask(w).questionKey, 'robot_q_need_offer', reason: w);
      }
    });

    test('«Сантехник керак» → хизматлар рўйхати фильтр билан', () {
      _target(_open('Сантехник керак'), 'services.search', {'query': 'сантехник'});
    });

    // Эга 2026-12-23 «бу очилмасин»: вакансиялар рўйхати эмас — «Менга иш керак» контексти (ўз хизматини таклиф).
    test('«Иш керак» → иш контексти («Қандай иш қила оласиз?»); «вакансиялар» — рўйхат', () {
      expect((_r.resolve('Иш керак') as RobotPrompt).mode, RobotMode.job);
      expect((_r.resolve('ищу работу') as RobotPrompt).mode, RobotMode.job);
      _target(_open('вакансиялар'), 'vacancies.home');
    });

    test('«Ходим керак» → вакансия ҚЎШИШ шакли', () => _target(_open('Ходим керак'), 'vacancy.add'));

    // Эга 2026-12-25: «Ҳамён» → «Ҳисоб-китоб». Янги сўзлар ҳам, эски «ҳамён» ҳам шу экранни очади.
    test('«Ҳисоб-китоб» / «ҳисоб китоб» / эски «ҳамён» → wallet.home', () {
      for (final q in ['Ҳисоб-китоб', 'ҳисоб китоб', 'hisob kitob', 'расчёты', 'Ҳисобни тўлдириш', 'пополнить баланс', 'ҳамён', 'кошелёк']) {
        final r = _r.resolve(q);
        expect(r, isA<RobotOpen>(), reason: '«$q» → ${r.runtimeType}');
        expect((r as RobotOpen).target.id, 'wallet.home', reason: q);
      }
    });

    test('«Такси» → транспорт тури саволи', () {
      expect(_ask('Такси').choices.map((c) => c.open!.target.id), ['local_taxi.home', 'intercity.search', 'marshrut.home']);
    });

    test('«Нон» → савол (сотаман / сотиб оламан)', () {
      final a = _ask('Нон');
      expect(a.choices.map((c) => c.labelKey), ['robot_opt_sell', 'robot_opt_buy']);
    });

    test('«Нон сотаман» → нон сотувчи йўли (аввалгидек: бозорсиз шакл, ном «Нон»)', () {
      final o = _open('Нон сотаман');
      _target(o, 'market.add', {'title': 'Нон'});
      expect(o.target.param('marketId'), isNull);
    });

    test('«Нон буюртма» / «нон оламан» → нон буюртма', () {
      _target(_open('Нон буюртма'), 'bread.home');
      _target(_open('нон оламан'), 'bread.home');
    });

    test('«сантехникман» → хизмат эълони; номаълум сўз → unknown', () {
      _target(_open('сантехникман'), 'jobs.add', {'kind': 'service'});
      final r = _r.resolve('Фывапролдж');
      expect(r, isA<RobotUnknown>());
      expect((r as RobotUnknown).text, 'Фывапролдж');
    });
  });

  group('ёзувлар, қўшимчалар, тартиб, хато ёзув — ҳаммаси «сигир сотиш»', () {
    for (final t in [
      'Сигир сотаман',
      'Sigir sotaman',
      'Продам корову',
      'Сигирим бор, сотмоқчиман',
      'sotaman sigir',
      'сигр сотаман',
      'сигирни сотаман',
      'sigirlarni sotaman',
      'Продаю коровы',
      'sigir продаю',
      'сигир сотмокчиман',
    ]) {
      test('«$t»', () {
        final o = _open(t);
        _target(o, 'market.add', {'marketId': 'livestock', 'category': 'cattle'});
        expect(o.title!.toLowerCase(), anyOf('сигир', 'sigir', 'корова'), reason: 'ном — луғатдаги шакл ($t)');
      });
    }

    test('лотин ва рус: асосий қаторлар', () {
      expect(_ask('sigir').questionKey, 'robot_q_sell_buy');
      expect(_ask('non').questionKey, 'robot_q_non');
      _target(_open('non buyurtma'), 'bread.home');
      expect(_ask('taksi').questionKey, 'robot_q_taksi');
      _target(_open('santexnikman'), 'jobs.add', {'kind': 'service'});
      _target(_open('santexnik kerak'), 'services.search', {'query': 'сантехник'});
      _target(_open('xodim kerak'), 'vacancy.add');
      expect((_r.resolve('ish kerak') as RobotPrompt).mode, RobotMode.job);
      _target(_open('qöy sotaman'), 'market.add', {'marketId': 'livestock', 'category': 'sheep_goat'});
      _target(_open("qo'y sotaman"), 'market.add', {'marketId': 'livestock', 'category': 'sheep_goat'});
      _target(_open('нужен сантехник'), 'services.search', {'query': 'сантехник'});
      _target(_open('заказ хлеба'), 'bread.home');
      expect(_ask('курица').questionKey, 'robot_q_tovuq');
      _target(_open('требуется сотрудник'), 'vacancy.add');
      _target(_open('куплю корову'), 'market.search', {'marketId': 'livestock', 'query': 'сигир'});
    });

    test('хато ёзув чегараси: 4–7 ҳарф — 1 хато, 8+ — 2 хато; қисқа сўз тузатилмайди', () {
      expect(robotTypoBudget(3), 0);
      expect(robotTypoBudget(4), 1);
      expect(robotTypoBudget(7), 1);
      expect(robotTypoBudget(8), 2);
      expect(robotEditDistance('sigr', 'sigir', 1), 1);
      expect(robotEditDistance('abc', 'xyz', 1), 2);
      _target(_open('сантехнк керак'), 'services.search', {'query': 'сантехник'});
      _target(_open('музлаткчни сотаман'), 'market.add', {'marketId': 'appliances', 'category': 'fridges'});
      expect(_r.resolve('сгр сотаман'), isA<RobotPrompt>(), reason: '3 ҳарф — тузатилмайди, фақат ният');
      expect(_r.resolve('абвгдежз'), isA<RobotUnknown>());
    });
  });

  group('салбий: ноаниқ — тахмин эмас, битта савол', () {
    test('икки ният зид: «сигир сотаман ёки оламан» → нима қилмоқчисиз?', () {
      final a = _ask('сигир сотаман ёки оламан');
      expect(a.questionKey, 'robot_q_intent');
      expect(a.choices.map((c) => c.open!.target.id), ['market.add', 'market.search']);
    });

    test('ниятсиз икки маъноли сўзлар — савол', () {
      for (final w in ['уй', 'машина', 'гўшт', 'телефон', 'товуқ', 'юк', 'ошпаз', 'уста', 'сут']) {
        expect(_r.resolve(w), isA<RobotAsk>(), reason: w);
      }
    });

    test('лавозим ва фан ниятсиз — савол; «Маҳсулот сотмоқчиман» + касб — тахмин эмас', () {
      expect(_ask('сотувчи').questionKey, 'robot_q_vacancy_kind');
      expect(_ask('математика').questionKey, 'robot_q_tutor_kind');
      expect(_ask('сантехник', mode: RobotMode.sell).questionKey, 'robot_q_need_offer');
    });

    test('хато сўз иккита сўзга бир хил яқин — «Қайси бирини назарда тутдингиз?» (экран очилмайди)', () {
      final d = RobotDictionary.parse({
        'go': [
          {'id': 'a', 't': 'bread.home', 'a': {}, 'words': ['нонка|nonka|-']},
          {'id': 'b', 't': 'milk.home', 'a': {}, 'words': ['нонта|nonta|-']},
        ],
      });
      final r = RobotResolver(d).resolve('нонпа');
      expect(r, isA<RobotAsk>());
      final a = r as RobotAsk;
      expect(a.questionKey, 'robot_q_did_you_mean');
      expect(a.choices.map((c) => c.label), unorderedEquals(['Нонка', 'Нонта']));
      expect(a.choices.every((c) => c.open == null && c.retext != null), isTrue);
      expect(RobotResolver(d).resolve(a.choices.first.retext!), isA<RobotOpen>());
    });

    test('фақат ният — контекст саволи (тахмин эмас)', () {
      expect((_r.resolve('сотаман') as RobotPrompt).mode, RobotMode.sell);
      expect((_r.resolve('керак') as RobotPrompt).mode, RobotMode.buy);
    });
  });

  group('контекст (танланган тугма ва олдинги жавоб)', () {
    test('«Сотиб олмоқчиман» → «нон» — савол йўқ; «сигир» — бозор фильтр билан', () {
      _target(_open('нон', mode: RobotMode.buy), 'bread.home');
      _target(_open('сигир', mode: RobotMode.buy), 'market.search', {'marketId': 'livestock', 'query': 'сигир'});
    });

    test('«Маҳсулот сотмоқчиман» → «нон», «Машина», «сигир» — эълон шакли', () {
      _target(_open('нон', mode: RobotMode.sell), 'market.add', {'title': 'Нон'});
      _target(_open('Машина', mode: RobotMode.sell), 'market.add', {'marketId': 'auto', 'category': 'cars'});
      _target(_open('сигир', mode: RobotMode.sell), 'market.add', {'marketId': 'livestock', 'title': 'Сигир'});
    });

    test('«Хизмат керак» → «сантехник» — рўйхат; «Эълон бермоқчиман» → «сантехник» — хизмат эълони', () {
      _target(_open('сантехник', mode: RobotMode.service), 'services.search', {'query': 'сантехник'});
      _target(_open('сантехник', mode: RobotMode.announce), 'jobs.add', {'kind': 'service'});
    });

    test('матндаги ният тугмадан устун', () {
      _target(_open('сигир сотаман', mode: RobotMode.buy), 'market.add', {'marketId': 'livestock'});
    });

    test('тугма номи ёзилса — шу контекст', () {
      final r = _r.resolve('Маҳсулот сотмоқчиман', modeLabels: {'Маҳсулот сотмоқчиман': RobotMode.sell});
      expect((r as RobotPrompt).mode, RobotMode.sell);
    });

    test('саволдан кейин «сотаман» / «оламан» — олдинги сўз билан', () {
      final a = _ask('нон');
      _target(_r.resolveFollowUp(a, 'сотаман') as RobotOpen, 'market.add', {'title': 'Нон'});
      final s = _ask('сигир');
      _target(_r.resolveFollowUp(s, 'оламан') as RobotOpen, 'market.search', {'marketId': 'livestock'});
    });
  });

  group('бошқа қоидалар', () {
    test('узун ибора битта сўздан устун: «кир ювиш машинаси сотаман» — Маиший техника', () {
      _target(_open('кир ювиш машинаси сотаман'), 'market.add', {'marketId': 'appliances', 'category': 'washers'});
    });

    test('бир бозорнинг икки сўзи: «тилла узук сотаман» — тилла, узук бўлими', () {
      _target(_open('тилла узук сотаман'), 'gold.add', {'category': 'rings'});
      _target(_open('тилла узук оламан'), 'gold.view', {'category': 'rings'});
    });

    test('«уйни ижарага бераман» → уй-жой эълони; «ун» «унда» сўзидан чиқмайди', () {
      _target(_open('уйни ижарага бераман'), 'realty.add');
      expect(_r.resolve('унда'), isA<RobotUnknown>());
    });

    test('«оламан» (PROPOSED) — сотиб олиш; узун тасдиқланган иборалар устун', () {
      _target(_open('сабзи оламан'), 'market.search', {'marketId': 'farm', 'category': 'vegetables', 'query': 'сабзи'});
      _target(_open('ишга оламан'), 'vacancy.add');
      _target(_open('квартирант оламан'), 'realty.add');
    });

    test('Б бўлими (экран) — тўғридан-тўғри', () {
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
      _target(_open('телефон олмоқчиман'), 'market.search', {'marketId': 'electronics', 'query': 'телефон'});
      _target(_open('мол бозори'), 'market.home', {'marketId': 'livestock'});
    });

    test('эълон ҳеч қачон нашр қилинмайди: фақат шакл / рўйхат нишонлари', () {
      for (final t in ['сигир сотаман', 'нон сотаман', 'сантехникман', 'ходим керак', 'уй ижарага бераман', 'машинам бор']) {
        final o = _open(t);
        expect(o.target.id, isNot(contains('publish')));
        expect(o.target.id, isNot(contains('submit')));
      }
    });
  });
}
