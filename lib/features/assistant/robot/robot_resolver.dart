import 'dart:math' as math;

import '../../../core/utils/uz_script.dart';
import '../agent/ava_ai_contract.dart' show AvaTarget;
import 'robot_dictionary.dart';
import 'robot_sm_index.dart';

export 'robot_sm_index.dart' show RobotSmIndex;

// «AVA ёрдамчиси» ният+нарса аниқловчиси (эга 2026-12-23) — СОФ функция: луғат ([RobotDictionary]) + матн + танланган
// тугма (контекст) → экран очиш / битта савол / тушунмадим. Ҳеч нарса ЯРАТМАЙДИ ва нашр қилмайди — фақат нишон.
// Қарор тартиби (луғат Е бўлими): аввал узун ибора, кейин ният, кейин нарса; икки маъноли сўз — битта савол.
// Эга 2026-12-23 (2-қарор): робот мақсадни ТАХМИН ҚИЛМАЙДИ. Ниятсиз маҳсулот («Сигир») — «сотмоқчимисиз ёки сотиб
// олмоқчимисиз?»; ниятсиз касб («Сантехник») — «керакми ёки хизматингизни эълон қиласизми?»; ниятлар зид бўлса ёки
// хато ёзилган сўз иккита сўзга бир хил яқин бўлса — битта савол. Ният ва нарса гапнинг исталган жойида.

/// Варақдаги катта тугмалар — суҳбат контексти. [job] (эга 2026-12-23) — «Менга иш керак»: иш қидирувчи ўз
/// хизматини / касбини эълон қилади (хизмат эълони шакли).
enum RobotMode { sell, buy, announce, service, job }

const kRobotModeLabelKeys = <RobotMode, String>{
  RobotMode.sell: 'robot_mode_sell',
  RobotMode.buy: 'robot_mode_buy',
  RobotMode.announce: 'robot_mode_announce',
  RobotMode.service: 'robot_mode_service',
  RobotMode.job: 'robot_mode_job',
};

sealed class RobotResult {
  const RobotResult();
}

/// Экран дарҳол очилади. [title] — шаклга ёзилган ном (хабар «номни ёзиб қўйдим»), [query] — хизматлар қидируви сўзи;
/// [reportText] — луғатда топилмаган сўз (шакл барибир очилади, сўз серверга юборилади).
final class RobotOpen extends RobotResult {
  const RobotOpen(this.target, {required this.placeKey, this.title, this.query, this.reportText});

  final AvaTarget target;
  final String placeKey;
  final String? title;
  final String? query;
  final String? reportText;
}

/// Савол танлови (тугма): [open] — экран; [retext] — шу матн қайта ёзилгандек (хато ёзувни тузатиш).
final class RobotChoice {
  const RobotChoice(this.labelKey, RobotOpen this.open, [this.intent, this.labelParams = const {}])
      : label = null,
        retext = null;

  /// «Шуни назарда тутдингизми?» тугмаси: [label] — луғатдаги сўз, [retext] — тузатилган матн.
  const RobotChoice.retry(String this.label, String this.retext)
      : labelKey = '',
        open = null,
        intent = null,
        labelParams = const {};

  /// Жавоб кейинги қадамга ўтади: шу [retext] шу ният контекстида қайта (масалан [Сотиб оламан] → «бозорданми ёки
  /// Супермаркетданми?»).
  const RobotChoice.follow(this.labelKey, String this.retext, RobotIntent this.intent)
      : label = null,
        open = null,
        labelParams = const {};

  final String labelKey;
  final Map<String, String> labelParams;
  final String? label;
  final RobotOpen? open;
  final String? retext;
  final RobotIntent? intent;
}

/// Битта қисқа савол. [text] — саволга сабаб бўлган матн (кейинги жавоб билан бирлаштириш учун); [params] — савол
/// матнидаги `{word}`.
final class RobotAsk extends RobotResult {
  const RobotAsk(this.questionKey, this.choices, this.text, {this.params = const {}, this.paramKeys = const {}});

  final String questionKey;
  final List<RobotChoice> choices;
  final String text;
  final Map<String, String> params;

  /// Савол матнидаги тил калити билан бериладиган қисм (масалан `{market}` → «Деҳқон бозори»).
  final Map<String, String> paramKeys;
}

/// Фақат ният («сотаман», «керак») — шу тугма контекстига ўтилади.
final class RobotPrompt extends RobotResult {
  const RobotPrompt(this.mode);

  final RobotMode mode;
}

/// Луғатда йўқ. [text] — серверга юбориладиган сўз (фақат сўзнинг ўзи).
final class RobotUnknown extends RobotResult {
  const RobotUnknown(this.text);

  final String text;
}

const _marketPlaces = <String, String>{
  'livestock': 'home_module_livestock_market',
  'auto': 'home_module_auto_market',
  'meat': 'home_module_meat_market',
  'farm': 'home_module_farm_market',
  'electronics': 'home_module_electronics_market',
  'appliances': 'home_module_appliances_market',
  'gold': 'home_module_gold_market',
};

const _placeKeys = <String, String>{
  'gold.add': 'home_module_gold_market',
  'realty.add': 'home_module_realty',
  'realty.home': 'home_module_realty',
  'realty.my': 'robot_place_realty_my',
  'services.search': 'home_module_jobs_services',
  'vacancy.add': 'robot_place_vacancies',
  'vacancies.home': 'robot_place_vacancies',
  'yuk_local.driver_add': 'robot_place_yuk_driver',
  'tutors.join': 'tutor_cabinet_title',
  'tutors.home': 'robot_place_tutors',
  'aralash.home': 'robot_place_aralash',
  'local_taxi.home': 'robot_place_local_taxi',
  'intercity.search': 'home_module_intercity',
  'marshrut.home': 'robot_place_marshrut',
  'yuk_local.home': 'robot_place_yuk_local',
  'yuk_intercity.home': 'robot_place_yuk_intercity',
  'logistics.home': 'robot_place_logistics',
  'courier.home': 'home_module_courier',
  'supermarket.home': 'robot_place_supermarket',
  'supermarket.basket': 'robot_place_basket',
  'food_city.home': 'robot_place_food_city',
  'holiday.basket': 'robot_place_holiday',
  'restaurants.list': 'home_module_restaurants',
  'bread.home': 'robot_place_bread',
  'milk.home': 'robot_place_milk',
  'carpet.home': 'home_module_carpet',
  'oil_change.home': 'home_module_oil_change',
  'car_insurance.home': 'robot_place_insurance',
  'ev.map': 'robot_place_ev',
  'wallet.home': 'robot_place_wallet',
  'orders.all': 'robot_btn_orders',
  'price.where': 'robot_btn_where',
  'wholesale.home': 'home_module_wholesale',
  'demand.composer': 'robot_place_demand',
  'relatives.home': 'home_module_relatives',
  'china.home': 'home_module_china',
  'factories.home': 'robot_place_factories',
  'car_wash.home': 'home_module_car_wash',
  'tire.home': 'auto_hub_title',
  'pay.click': 'home_module_click',
  'pay.payme': 'home_module_payme',
  'pay.paynet': 'home_module_paynet',
  'dating.home': 'robot_place_dating',
  'tv_market.home': 'robot_place_tv_market',
};

/// Нишоннинг фойдаланувчига кўринадиган номи (хабар ва тугмалар учун тил калити).
String robotPlaceKey(String id, Map<String, String> args) => switch (id) {
      'market.add' || 'market.home' || 'market.search' =>
        _marketPlaces[args['marketId'] ?? ''] ?? 'robot_place_aralash',
      'gold.view' => 'home_module_gold_market',
      'sm.group' => 'robot_place_supermarket',
      'jobs.add' || 'jobs.home' => args['kind'] == 'service' ? 'home_module_jobs_services' : 'home_module_jobs_ads',
      _ => _placeKeys[id] ?? 'robot_nav_brand',
    };

RobotOpen _open(String id, [Map<String, String> args = const {}, String? title, String? query, String? reportText]) =>
    RobotOpen(AvaTarget(id, args), placeKey: robotPlaceKey(id, args), title: title, query: query, reportText: reportText);

/// Тушунмаганда кўрсатиладиган бозор ва бўлимлар (эга, намуна 6).
final List<RobotOpen> kRobotUnknownChoices = [
  for (final m in const ['livestock', 'auto', 'meat', 'farm', 'electronics', 'appliances', 'gold'])
    _open('market.home', {'marketId': m}),
  _open('aralash.home'),
  _open('supermarket.home'),
  _open('jobs.home', {'kind': 'service'}),
  _open('jobs.home', {'kind': 'ad'}),
  _open('realty.home'),
  _open('local_taxi.home'),
  _open('yuk_local.home'),
];

/// «Эълон бермоқчиман» — 4 та тез танлов (намуна 6).
final List<RobotChoice> kRobotAnnounceChoices = [
  RobotChoice('robot_ann_service', _open('jobs.add', {'kind': 'service'}), RobotIntent.offer),
  RobotChoice('robot_ann_hire', _open('vacancy.add'), RobotIntent.hire),
  RobotChoice('robot_ann_rent', _open('realty.add'), RobotIntent.rentOut),
  RobotChoice('robot_ann_other', _open('jobs.add', {'kind': 'ad'})),
];

/// Тугма контекстидаги тайёр сўзлар (чиплар, тил калитлари): босилса шу тилдаги матн ёзилгандек.
const kRobotModeChips = <RobotMode, List<String>>{
  RobotMode.sell: [
    'robot_chip_sigir',
    'robot_chip_telefon',
    'robot_chip_kartoshka',
    'robot_chip_muzlatgich',
    'robot_chip_mashina',
    'robot_chip_tilla_uzuk',
    'robot_chip_uy',
  ],
  RobotMode.buy: [
    'robot_chip_non',
    'robot_chip_gosht',
    'robot_chip_kartoshka',
    'robot_chip_telefon',
    'robot_chip_mashina',
    'robot_chip_uy',
  ],
  RobotMode.service: [
    'robot_chip_santexnik',
    'robot_chip_elektrik',
    'robot_chip_svarka',
    'robot_chip_sartarosh',
    'robot_chip_fotograf',
    'robot_chip_tozalash',
  ],
  // «Менга иш керак» (эга 2026-12-23): кўп учрайдиган касблар (луғат лавозим/хизмат рўйхатидан; «қурилишчи» — эга
  // рўйхатидан, луғатда йўқ) + «Бошқа». Чип босилса — хизмат эълони шакли, сарлавҳа шу касб ([kRobotJobOtherChip] —
  // сарлавҳасиз).
  RobotMode.job: [
    'robot_job_haydovchi',
    'robot_job_sotuvchi',
    'robot_job_kuryer',
    'robot_job_qurilishchi',
    'robot_chip_elektrik',
    'robot_chip_santexnik',
    'robot_job_oshpaz',
    'robot_job_tikuvchi',
    'robot_job_oqituvchi',
    'robot_job_farrosh',
    'robot_job_hamshira',
    'robot_job_qorovul',
    kRobotJobOtherChip,
  ],
};

/// «Менга иш керак» → «Бошқа» чипи.
const kRobotJobOtherChip = 'robot_ann_other';

/// «Менга иш керак»: хизмат эълони шакли, сарлавҳа — касб ([title] бўш — сарлавҳасиз). Ҳеч нарса нашр қилинмайди.
RobotOpen robotJobAd(String title, {String? reportText}) {
  final t = title.trim();
  final cut = t.length > 80 ? t.substring(0, 80).trim() : t;
  final titled = cut.isEmpty ? null : cut[0].toUpperCase() + cut.substring(1);
  return _open('jobs.add', {'kind': 'service', if (titled != null) 'title': titled}, titled, null, reportText);
}

// ── Сўз ўзаги ─────────────────────────────────────────────────────────

/// Ўзбек қўшимчалари (канон шакл: апострофсиз лотин). Узунлари олдин.
const _suffixes = [
  'larni', 'larga', 'lardan', 'larda', 'lari', 'ingiz', 'imiz', 'ning', //
  'lar', 'dan', 'dir', 'ni', 'ga', 'ka', 'qa', 'da', 'ing', 'im', 'si', 'mi', 'i',
];

/// Икки ҳарфли сўзлар («уй», «ер», «ун») учун фақат шулар — «унда» ун (ғалла) бўлиб қолмасин.
const _shortSuffixes = {'ni', 'im', 'ga', 'lar', 'larni', 'ing', 'mi'};

/// [t] нинг қўшимчасиз шакллари: ўзбек қўшимчалари ва рус келишик охирлари («корову» → «корова»).
List<String> robotStems(String t) {
  final out = <String>[];
  for (final s in _suffixes) {
    if (!t.endsWith(s)) continue;
    final stem = t.substring(0, t.length - s.length);
    if (stem.length >= 3 || (stem.length == 2 && _shortSuffixes.contains(s))) out.add(stem);
  }
  if (t.length >= 4) {
    if (t.endsWith('yu')) {
      out.add('${t.substring(0, t.length - 2)}ya');
    } else if (t.endsWith('u') || t.endsWith('i') || t.endsWith('e')) {
      out.add('${t.substring(0, t.length - 1)}a');
    }
  }
  return out;
}

bool _tokMatch(String input, String phrase) => input == phrase || robotStems(input).contains(phrase);

// ── Хато ёзув (луғат сўзларига яқинлик) ────────────────────────────────

/// Левенштейн масофаси, [max] дан ошса — `max + 1` (тез тўхтайди).
int robotEditDistance(String a, String b, int max) {
  if ((a.length - b.length).abs() > max) return max + 1;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0);
    cur[0] = i;
    var rowMin = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
      if (cur[j] < rowMin) rowMin = cur[j];
    }
    if (rowMin > max) return max + 1;
    prev = cur;
  }
  return prev[b.length];
}

/// Рухсат этилган хато: 4–7 ҳарф — 1 та, 8 ва ундан узун — 2 та; қисқа сўзлар фақат аниқ.
int robotTypoBudget(int length) => length >= 8 ? 2 : (length >= 4 ? 1 : 0);

// ── Топилмалар ────────────────────────────────────────────────────────

class _Tok {
  const _Tok(this.key, this.word, {this.fixed});
  final String key;
  final int word;

  /// Хато ёзилган сўз тузатилган бўлса — луғатдаги ёзилиши.
  final String? fixed;
}

class _Hit {
  _Hit(this.phrase, this.start, this.len, {required this.exact, required this.offerSuffix});

  final RobotPhrase phrase;
  final int start;
  final int len;
  final bool exact;

  /// «сантехникман» — «-ман» қўшимчаси (ўзим шу касбдаман).
  final bool offerSuffix;

  int get end => start + len;
  bool overlaps(_Hit o) => start < o.end && o.start < end;
  bool within(_Hit o) => start >= o.start && end <= o.end;
  RobotEntry? get entry => phrase.entry;

  int get _priority => switch (phrase.entry?.group) {
        RobotGroup.amb => 3,
        RobotGroup.go => 2,
        _ => 1,
      };

  /// Узунроқ > аниқ (қўшимчасиз) > асосий шакл > бўлим (савол > экран > сотиш) > олдинроқ.
  static int compare(_Hit a, _Hit b) {
    if (a.len != b.len) return b.len - a.len;
    if (a.exact != b.exact) return a.exact ? -1 : 1;
    if (a.phrase.strong != b.phrase.strong) return a.phrase.strong ? -1 : 1;
    if (a._priority != b._priority) return b._priority - a._priority;
    return a.start - b.start;
  }
}

final _rawWordRe = RegExp("[\\p{L}\\p{N}'`ʻʼ‘’´]+", unicode: true);
final _digitsRe = RegExp(r'^\d+$');

const _intentOrder = [RobotIntent.hire, RobotIntent.rentOut, RobotIntent.offer, RobotIntent.sell, RobotIntent.need];

const _announceIntents = {RobotIntent.sell, RobotIntent.rentOut, RobotIntent.offer, RobotIntent.hire};

/// Зид ниятлар саволидаги тугма номи.
const _intentLabels = <RobotIntent, String>{
  RobotIntent.sell: 'robot_opt_sell',
  RobotIntent.need: 'robot_opt_buy',
  RobotIntent.rentOut: 'robot_opt_rent_out',
  RobotIntent.offer: 'robot_opt_offer_ad',
  RobotIntent.hire: 'robot_opt_hire',
};

class RobotResolver {
  const RobotResolver(this.dictionary, {this.sm});

  final RobotDictionary dictionary;

  /// Супермаркет гуруҳлари (қурилмадаги таксономия); `null` — фақат бозорлар (аввалгидек).
  final RobotSmIndex? sm;

  List<RobotPhrase> _startingWith(String t) {
    final s = sm;
    final d = dictionary.startingWith(t);
    return s == null ? d : [...d, ...s.startingWith(t)];
  }

  Iterable<String> get _vocabKeys => sm == null ? dictionary.vocabulary.keys : {...dictionary.vocabulary.keys, ...sm!.vocabulary.keys};

  String? _vocabWord(String t) => dictionary.vocabulary[t] ?? sm?.vocabulary[t];

  /// [mode] — танланган тугма; [modeLabels] — тугма номлари (жорий тилда): матн шу номнинг ўзи бўлса — шу контекст.
  /// [preferSm] — суҳбатда аввал FOOD City / Супермаркет танланган (қайта сўралмайди).
  RobotResult resolve(String text, {RobotMode? mode, Map<String, RobotMode> modeLabels = const {}, bool preferSm = false}) {
    final raw = text.trim();
    final words = [for (final m in _rawWordRe.allMatches(raw)) m.group(0)!];
    final toks = <_Tok>[
      for (final (i, w) in words.indexed)
        for (final k in robotTokens(w)) _Tok(k, i),
    ];
    if (toks.isEmpty) return RobotUnknown(raw);
    final joined = toks.map((t) => t.key).join(' ');
    for (final e in modeLabels.entries) {
      if (robotTokens(e.key).join(' ') == joined) return RobotPrompt(e.value);
    }

    // Хато ёзилган сўз: ФАҚАТ луғат сўзларига; битта энг яқини бўлса — тузатилади, иккитаси тенг бўлса — тахмин
    // қилинмайди (кейин савол).
    final ties = <int, List<String>>{};
    for (var i = 0; i < toks.length; i++) {
      final t = toks[i].key;
      if (_known(t) || _digitsRe.hasMatch(t)) continue;
      final c = _typoCandidates(t);
      if (c.length == 1) {
        toks[i] = _Tok(c.single, toks[i].word, fixed: _vocabWord(c.single) ?? c.single);
      } else if (c.length > 1) {
        ties[i] = c;
      }
    }

    if (mode == RobotMode.job) return _resolveJob(raw, words, toks);
    final r = _resolveTokens(raw, words, toks, mode, preferSm);
    if (ties.isNotEmpty && (r is RobotUnknown || r is RobotPrompt)) {
      final i = ties.keys.first;
      final w = toks[i].word;
      return RobotAsk('robot_q_did_you_mean', [
        for (final c in ties[i]!.take(3))
          RobotChoice.retry(
            _cap(_vocabWord(c) ?? c),
            [for (final (j, x) in words.indexed) j == w ? (_vocabWord(c) ?? c) : x].join(' '),
          ),
      ], raw);
    }
    return r;
  }

  /// Саволдан кейинги жавоб: ўзи тушунарсиз ёки фақат ният бўлса («сотаман») — олдинги матн билан бирга.
  RobotResult resolveFollowUp(RobotAsk? pending, String text,
      {RobotMode? mode, Map<String, RobotMode> modeLabels = const {}, bool preferSm = false}) {
    final r = resolve(text, mode: mode, modeLabels: modeLabels, preferSm: preferSm);
    if (pending != null && (r is RobotPrompt || r is RobotUnknown)) {
      final c = resolve('${pending.text} $text', mode: mode, preferSm: preferSm);
      if (c is RobotOpen || c is RobotAsk) return c;
    }
    return r;
  }

  /// «Менга иш керак» контексти: ҲАР ДОИМ хизмат эълони шакли (бошқа экран тахмин қилинмайди). Касб топилса —
  /// сарлавҳа шу касб (луғатдаги шакли); топилмаса — фойдаланувчи ёзганидек ва сўз серверга юборилади.
  RobotOpen _resolveJob(String raw, List<String> words, List<_Tok> toks) {
    final hits = _findHits([for (final t in toks) t.key]).where((h) => _kJobGroups.contains(h.entry?.group)).toList()
      ..sort(_Hit.compare);
    final prof = hits.firstOrNull;
    if (prof != null) return robotJobAd(_title([prof], words, toks));
    return robotJobAd(raw, reportText: raw);
  }

  static const _kJobGroups = {
    RobotGroup.services,
    RobotGroup.vacancies,
    RobotGroup.tutors,
    RobotGroup.yukDriver,
    RobotGroup.amb,
  };

  bool _inVocab(String t) => dictionary.vocabulary.containsKey(t) || (sm?.vocabulary.containsKey(t) ?? false);

  bool _known(String t) =>
      _inVocab(t) ||
      robotStems(t).any(_inVocab) ||
      (t.length >= 6 && t.endsWith('man') && _inVocab(t.substring(0, t.length - 3)));

  /// Энг яқин луғат сўзлари (сўзнинг ўзи ва қўшимчасиз шакли бўйича).
  List<String> _typoCandidates(String t) {
    var best = 1 << 20;
    final out = <String>{};
    for (final form in {t, ...robotStems(t)}) {
      final budget = robotTypoBudget(form.length);
      if (budget == 0) continue;
      for (final v in _vocabKeys) {
        if (v.length < 3) continue;
        final d = robotEditDistance(form, v, budget);
        if (d > budget || d > best) continue;
        if (d < best) {
          best = d;
          out.clear();
        }
        out.add(v);
      }
    }
    return out.toList();
  }

  RobotResult _resolveTokens(String raw, List<String> words, List<_Tok> toks, RobotMode? mode, bool preferSm) {
    final hits = _findHits([for (final t in toks) t.key]);
    // Супермаркет / FOOD City гуруҳлари — алоҳида: бозор сўзи билан рақобатлашмайди, фақат СОТИБ ОЛИШда қўшилади.
    final smHits = hits.where((h) => h.entry?.group == RobotGroup.sm).toList()..sort(_Hit.compare);
    final entityHits = hits.where((h) => h.entry != null && h.entry!.group != RobotGroup.sm).toList()
      ..sort(_Hit.compare);
    final intentHits = hits.where((h) => h.phrase.intent != null).toList()..sort(_Hit.compare);
    final entities = <_Hit>[];
    for (final h in entityHits) {
      if (!entities.any(h.overlaps)) entities.add(h);
    }
    final intents = <_Hit>[];
    for (final h in intentHits) {
      if (intents.any(h.overlaps)) continue;
      // Узун ибора ичидаги ният («нон буюртма» ичидаги «буюртма») — ибора маъноси устун.
      if (entities.any((e) => e.overlaps(h) && e.len > h.len)) continue;
      intents.add(h);
    }

    final textIntents = <RobotIntent>{for (final h in intents) h.phrase.intent!};
    // «-ман» билан тугаган касб/ибора («сантехникман», «мебель ясайман») — ўзим таклиф қиламан.
    if (textIntents.isEmpty &&
        entities.any((h) => h.offerSuffix || (h.phrase.tokens.last.endsWith('man') && h.len == h.phrase.tokens.length))) {
      textIntents.add(RobotIntent.offer);
    }
    RobotIntent? intent = _intentOrder.where(textIntents.contains).firstOrNull;
    final announce = intent == null && mode == RobotMode.announce;
    intent ??= switch (mode) {
      RobotMode.sell => RobotIntent.sell,
      RobotMode.buy || RobotMode.service => RobotIntent.need,
      _ => null,
    };

    final smHit = smHits.firstOrNull;
    final smTitle = smHit == null ? '' : _title([smHit], words, toks);
    final smOpen = smHit == null ? null : _smOpen(smHit.entry!, smTitle);
    bool smGo(_Hit e) => const {'supermarket.home', 'food_city.home'}.contains(e.entry!.target?.id);
    // «Супермаркетдан …» / «FOOD City …» деб ёзилган ёки суҳбатда аввал танланган — қайта сўралмайди.
    final viaSm = preferSm || entities.any(smGo);
    if (smHit != null && smOpen != null && !announce && entities.every((e) => !e.overlaps(smHit) && smGo(e))) {
      // Фақат СМ гуруҳи («туалет қоғози»): сотиб олиш — дарҳол гуруҳ; сотиш — СМга эмас, бозор шакли (аввалгидек).
      final add = _open('market.add', {if (smTitle.isNotEmpty) 'title': smTitle}, smTitle.isEmpty ? null : smTitle);
      if (intent == RobotIntent.need || (viaSm && intent != RobotIntent.sell)) return smOpen;
      if (intent == RobotIntent.sell) return add;
      return RobotAsk(
        'robot_q_sell_buy',
        [RobotChoice('robot_opt_sell', add, RobotIntent.sell), RobotChoice('robot_opt_buy', smOpen, RobotIntent.need)],
        raw,
        params: {'word': smTitle},
      );
    }

    if (entities.isEmpty) {
      if (intents.isEmpty) return RobotUnknown(raw);
      return switch (intent) {
        RobotIntent.hire => _open('vacancy.add'),
        RobotIntent.rentOut => _open('realty.add'),
        RobotIntent.offer => _open('jobs.add', {'kind': 'service'}),
        RobotIntent.sell => const RobotPrompt(RobotMode.sell),
        _ => const RobotPrompt(RobotMode.buy),
      };
    }

    entities.sort((a, b) => a.len != b.len ? b.len - a.len : a.start - b.start);
    final primary = entities.first;
    // Бир бозорнинг бир нечта сўзи («тилла узук») — бўлим аниқроғи, ном — бутун ибора.
    final same = [
      for (final e in entities)
        if (e.entry!.group == primary.entry!.group && e.entry!.id == primary.entry!.id) e,
    ]..sort((a, b) => a.start - b.start);
    final category = same.map((e) => e.entry!.category).firstWhere((c) => c.isNotEmpty, orElse: () => '');
    _Ctx ctx(List<_Hit> span, RobotIntent? i) => _Ctx(
          raw: raw,
          title: _title(span, words, toks),
          word: span.first.phrase.primary,
          intent: i,
          announce: announce,
          smOpen: smOpen,
          // Шу маҳсулотнинг ўзи СМ гуруҳида ҳам бор («картошка» — Деҳқон бозори ҳам, Супермаркет ҳам).
          smSame: smHit != null && span.any((h) => h.overlaps(smHit)),
          preferSm: viaSm,
        );

    // Шу ўриндаги бошқа маънолар (масалан «сартарош» — хизмат ҳам, лавозим ҳам).
    final alts = [
      for (final h in entityHits)
        if (h.start == primary.start && h.len == primary.len && !identical(h, primary)) h,
    ];

    RobotResult resolveWith(RobotIntent? i) {
      final c = ctx(same, i);
      // «сигир олмоқчиман → Мол бозори» каби ибора ичида маҳсулот бўлса — бозор шу маҳсулот бўйича.
      final pt = primary.entry!.target;
      if (primary.entry!.group == RobotGroup.go && pt != null && pt.id == 'market.home') {
        final inner = entityHits
            .where((h) =>
                h.within(primary) &&
                const {RobotGroup.market, RobotGroup.gold, RobotGroup.aralash}.contains(h.entry!.group))
            .firstOrNull;
        if (inner != null) {
          return _entity(inner.entry!, inner.entry!.category, ctx([inner], RobotIntent.need)) ?? _target(pt, c);
        }
      }
      if (i == RobotIntent.hire) {
        final vac = alts.where((h) => h.entry!.group == RobotGroup.vacancies).firstOrNull;
        if (vac != null && primary.entry!.group != RobotGroup.amb) return _entity(vac.entry!, category, c)!;
      }
      final r = _entity(primary.entry!, category, c);
      if (r != null) return r;
      for (final a in alts) {
        final x = _entity(a.entry!, a.entry!.category, c);
        if (x != null) return x;
      }
      return _askAll(primary.entry!, c);
    }

    // Матнда бир нечта ният («сотаман ҳам, оламан ҳам») ва улар турли экранга олиб борса — тахмин эмас, савол.
    if (textIntents.length > 1) {
      final choices = <RobotChoice>[];
      final seen = <String>{};
      for (final i in _intentOrder.where(textIntents.contains)) {
        final r = resolveWith(i);
        if (r is! RobotOpen) continue;
        final key = '${r.target.id}|${(r.target.params.entries.map((e) => '${e.key}=${e.value}').toList()..sort()).join('&')}';
        if (seen.add(key)) choices.add(RobotChoice(_intentLabels[i]!, r, i));
      }
      if (choices.length > 1) return RobotAsk('robot_q_intent', choices, raw);
    }
    return resolveWith(intent);
  }

  List<_Hit> _findHits(List<String> toks) {
    final hits = <_Hit>[];
    for (var i = 0; i < toks.length; i++) {
      final t = toks[i];
      final firsts = <String, (bool, bool)>{t: (true, false)};
      for (final s in robotStems(t)) {
        firsts.putIfAbsent(s, () => (false, false));
      }
      if (t.length >= 6 && t.endsWith('man')) firsts.putIfAbsent(t.substring(0, t.length - 3), () => (false, true));
      for (final f in firsts.entries) {
        final (exact0, offer) = f.value;
        for (final p in _startingWith(f.key)) {
          if (i + p.tokens.length > toks.length) continue;
          if (offer && p.tokens.length > 1) continue;
          var exact = exact0;
          var ok = true;
          for (var k = 1; k < p.tokens.length; k++) {
            final it = toks[i + k];
            if (it == p.tokens[k]) continue;
            if (_tokMatch(it, p.tokens[k])) {
              exact = false;
              continue;
            }
            ok = false;
            break;
          }
          if (ok) hits.add(_Hit(p, i, p.tokens.length, exact: exact, offerSuffix: offer));
        }
      }
    }
    return hits;
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// Шакл номи: аниқ ёзилган бўлса — фойдаланувчи ёзганидек; қўшимча («сигирим») ёки хато («сигр») бўлса —
  /// луғатдаги шакли (ёзув лотин бўлса — лотинда).
  static String _title(List<_Hit> span, List<String> words, List<_Tok> toks) {
    final parts = <String>[];
    for (final h in span) {
      final fixed = toks.sublist(h.start, h.end).any((t) => t.fixed != null);
      final own = words.sublist(toks[h.start].word, toks[h.end - 1].word + 1).join(' ');
      if (h.exact && !fixed) {
        parts.add(own);
      } else {
        final form = h.phrase.form.isNotEmpty ? h.phrase.form : h.phrase.primary;
        parts.add(UzScript.hasCyrillic(own) || !UzScript.hasCyrillic(form) ? form : UzScript.toLatin(form));
      }
    }
    final s = parts.join(' ').trim();
    if (s.isEmpty) return '';
    return _cap(s.length > 80 ? s.substring(0, 80).trim() : s);
  }

  RobotOpen _target(RobotTarget t, _Ctx c, {String category = ''}) {
    final args = <String, String>{};
    for (final e in t.args.entries) {
      final v = switch (e.value) {
        r'$text' => c.raw.length > 200 ? c.raw.substring(0, 200) : c.raw,
        r'$word' => c.word,
        _ => e.value,
      };
      if (v.isNotEmpty) args[e.key] = v;
    }
    if (category.isNotEmpty && (t.id == 'market.add' || t.id == 'market.home') && !args.containsKey('category')) {
      args['category'] = category;
    }
    final withTitle = t.title && t.id == 'market.add' && c.title.isNotEmpty;
    if (withTitle) args['title'] = c.title;
    return _open(t.id, args, withTitle ? c.title : null, t.id == 'services.search' ? c.title : null);
  }

  /// Ниятсиз маҳсулот — тахмин эмас: битта савол («{Сигир} сотмоқчимисиз ёки сотиб олмоқчимисиз?»).
  RobotResult _sellOrBuy(RobotOpen add, RobotOpen view, _Ctx c) {
    final i = c.intent;
    final sm = c.smSame ? c.smOpen : null;
    if (i == RobotIntent.need) {
      if (sm == null) return view;
      if (c.preferSm) return sm;
      // Бозорда ҳам, СМда ҳам — битта савол: «{Картошка}ни Деҳқон бозоридан оласизми ёки … Супермаркетдан?».
      return RobotAsk(
        'robot_q_market_or_sm',
        [RobotChoice(view.placeKey, view, RobotIntent.need), RobotChoice(sm.placeKey, sm, RobotIntent.need)],
        c.raw,
        params: {'word': c.title},
        paramKeys: {'market': view.placeKey},
      );
    }
    if (i == RobotIntent.sell || c.announce) return add;
    return RobotAsk(
      'robot_q_sell_buy',
      [
        RobotChoice('robot_opt_sell', add, RobotIntent.sell),
        // СМда ҳам бор — [Сотиб оламан] дан кейин қаердан олиш саволи (тахмин эмас).
        if (sm != null)
          RobotChoice.follow('robot_opt_buy', c.raw, RobotIntent.need)
        else
          RobotChoice('robot_opt_buy', view, RobotIntent.need),
      ],
      c.raw,
      params: {'word': c.title},
    );
  }

  /// Супермаркет гуруҳи таклифлари, бозор кўринишида (эга 2026-12-23: озиқ-овқат ҳам Супермаркетга, FOOD City'га эмас).
  static RobotOpen _smOpen(RobotEntry e, String title) => RobotOpen(
        AvaTarget('sm.group', {'groupId': e.id}),
        placeKey: 'robot_place_supermarket',
        query: title.isEmpty ? null : title,
      );

  /// Умумий Супермаркет / FOOD City нишони — СМ гуруҳи топилган бўлса шу гуруҳ (сотиб олишда).
  RobotOpen _smSpecific(RobotOpen o, _Ctx c) =>
      (o.target.id == 'supermarket.home' || o.target.id == 'food_city.home') &&
              c.smOpen != null &&
              c.intent != RobotIntent.sell
          ? c.smOpen!
          : o;

  /// Бўлим қоидаси: ният → нишон; `null` — бу маънода нишон йўқ (бошқа маъно синалади).
  RobotResult? _entity(RobotEntry e, String category, _Ctx c) {
    final i = c.intent;
    final cat = category.isEmpty ? null : category;
    final titled = c.title.isEmpty ? null : c.title;
    switch (e.group) {
      case RobotGroup.market:
        return _sellOrBuy(
          _open('market.add', {'marketId': e.marketId, if (cat != null) 'category': cat, if (titled != null) 'title': titled},
              titled),
          _open('market.search', {'marketId': e.marketId, if (cat != null) 'category': cat, 'query': c.word}, null, titled),
          c,
        );
      case RobotGroup.gold:
        return _sellOrBuy(
          _open('gold.add', {if (cat != null) 'category': cat}),
          _open('gold.view', {if (cat != null) 'category': cat}),
          c,
        );
      case RobotGroup.aralash:
        return _sellOrBuy(
          _open('market.add', {if (titled != null) 'title': titled}, titled),
          _open('aralash.home', {'query': c.word}, null, titled),
          c,
        );
      case RobotGroup.realty:
        if (i == RobotIntent.need) return _open('realty.home');
        if (i == RobotIntent.sell || i == RobotIntent.rentOut || (i == null && e.rent)) return _open('realty.add');
        return RobotAsk('robot_q_uy', [
          RobotChoice('robot_opt_sell', _open('realty.add'), RobotIntent.sell),
          RobotChoice('robot_opt_rent_out', _open('realty.add'), RobotIntent.rentOut),
          if (!c.announce) RobotChoice('robot_opt_search', _open('realty.home'), RobotIntent.need),
        ], c.raw);
      case RobotGroup.services:
        final search = _open('services.search', {'query': c.word}, null, titled);
        final ad = _open('jobs.add', {'kind': 'service', if (titled != null) 'title': titled}, titled);
        if (i == RobotIntent.need) return search;
        if (i == RobotIntent.offer || c.announce) return ad;
        if (i == RobotIntent.hire) return _open('vacancy.add');
        // Ниятсиз касб — «{Сантехник} керакми ёки ўз хизматингизни эълон қилмоқчимисиз?».
        return RobotAsk('robot_q_need_offer', [
          RobotChoice('robot_opt_need_word', search, RobotIntent.need, {'word': c.title}),
          RobotChoice('robot_opt_offer_ad', ad, RobotIntent.offer),
        ], c.raw, params: {'word': c.title});
      case RobotGroup.ads:
        if (i == RobotIntent.need) return _open('jobs.home', {'kind': 'ad'});
        return _open('jobs.add', {'kind': 'ad'});
      case RobotGroup.vacancies:
        if (i == RobotIntent.hire || i == RobotIntent.need) return _open('vacancy.add');
        if (i == RobotIntent.offer) return _open('vacancies.home');
        return RobotAsk('robot_q_vacancy_kind', [
          RobotChoice('robot_opt_hire', _open('vacancy.add'), RobotIntent.hire),
          RobotChoice('robot_opt_find_job', _open('vacancies.home'), RobotIntent.offer),
        ], c.raw);
      case RobotGroup.yukDriver:
        if (i == RobotIntent.need) return _open('yuk_local.home');
        return _open('yuk_local.driver_add');
      case RobotGroup.tutors:
        if (i == RobotIntent.need) return _open('tutors.home');
        if (i == RobotIntent.hire) return _open('vacancy.add');
        if (i == RobotIntent.offer || c.announce) return _open('tutors.join');
        return RobotAsk('robot_q_tutor_kind', [
          RobotChoice('robot_opt_teach', _open('tutors.join'), RobotIntent.offer),
          RobotChoice('robot_opt_need_tutor', _open('tutors.home'), RobotIntent.need),
        ], c.raw);
      case RobotGroup.go:
        // Эга 2026-12-23 «бу очилмасин»: «иш керак», «иш қидиряпман», «ищу работу» — вакансиялар рўйхати ЭМАС,
        // «Менга иш керак» тугмаси билан бир хил: «Қандай иш қила оласиз?» → ўз хизматини эълон қилиш.
        if (e.id == 'job_seek') return const RobotPrompt(RobotMode.job);
        return _smSpecific(_target(e.target!, c), c);
      case RobotGroup.sm:
        return c.smOpen;
      case RobotGroup.amb:
        final want = i != null ? {i} : (c.announce ? _announceIntents : null);
        if (want == null) return _askAll(e, c);
        final choices = <RobotChoice>[];
        for (final o in e.options) {
          final hit = o.targets.entries.where((t) => want.contains(t.key)).firstOrNull;
          if (hit != null) {
            final t = _target(hit.value, c, category: category);
            choices.add(RobotChoice(o.labelKey, c.smSame ? _smSpecific(t, c) : t, hit.key));
          }
        }
        if (choices.isEmpty) return null;
        if (choices.length == 1) return choices.single.open;
        return RobotAsk(e.questionKey, choices, c.raw);
    }
  }

  RobotResult _askAll(RobotEntry e, _Ctx c) {
    if (e.group != RobotGroup.amb) return RobotUnknown(c.raw);
    return RobotAsk(e.questionKey, [
      for (final o in e.options)
        RobotChoice(o.labelKey, _target(o.primary.value, c), o.primary.key),
    ], c.raw);
  }
}

class _Ctx {
  const _Ctx({
    required this.raw,
    required this.title,
    required this.word,
    required this.intent,
    required this.announce,
    this.smOpen,
    this.smSame = false,
    this.preferSm = false,
  });

  /// Матндаги СМ гуруҳи (сотиб олиш учун); [smSame] — шу маҳсулотнинг ўзи; [preferSm] — FOOD City / Супермаркет
  /// аввал танланган ёки матнда айтилган.
  final RobotOpen? smOpen;
  final bool smSame;
  final bool preferSm;

  /// Фойдаланувчи матни (бутун).
  final String raw;

  /// Топилган ибора — фойдаланувчи ёзганидек (ёки луғатдаги шакли), бош ҳарфи катта (шакл номи).
  final String title;

  /// Луғатдаги асосий (ўзбек кирилл) шакли — қидирув сўзи.
  final String word;
  final RobotIntent? intent;

  /// «Эълон бермоқчиман» контекстида ниятсиз сўз.
  final bool announce;
}
