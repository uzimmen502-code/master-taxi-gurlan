import '../agent/ava_ai_contract.dart' show AvaTarget;
import 'robot_dictionary.dart';

// «AVA ёрдамчиси» ният+нарса аниқловчиси (эга 2026-12-23) — СОФ функция: луғат ([RobotDictionary]) + матн + танланган
// тугма (контекст) → экран очиш / битта савол / тушунмадим. Ҳеч нарса ЯРАТМАЙДИ ва нашр қилмайди — фақат нишон.
// Қарор тартиби (луғат Е бўлими): аввал узун ибора, кейин ният, кейин нарса; икки маъноли сўз — битта савол.

/// Варақдаги 4 катта тугма — суҳбат контексти.
enum RobotMode { sell, buy, announce, service }

const kRobotModeLabelKeys = <RobotMode, String>{
  RobotMode.sell: 'robot_mode_sell',
  RobotMode.buy: 'robot_mode_buy',
  RobotMode.announce: 'robot_mode_announce',
  RobotMode.service: 'robot_mode_service',
};

sealed class RobotResult {
  const RobotResult();
}

/// Экран дарҳол очилади. [title] — шаклга ёзилган ном (хабар «номни ёзиб қўйдим»), [query] — хизматлар қидируви сўзи.
final class RobotOpen extends RobotResult {
  const RobotOpen(this.target, {required this.placeKey, this.title, this.query});

  final AvaTarget target;
  final String placeKey;
  final String? title;
  final String? query;
}

/// Савол танлови (тугма).
final class RobotChoice {
  const RobotChoice(this.labelKey, this.open, [this.intent]);

  final String labelKey;
  final RobotOpen open;
  final RobotIntent? intent;
}

/// Битта қисқа савол. [text] — саволга сабаб бўлган матн (кейинги жавоб билан бирлаштириш учун).
final class RobotAsk extends RobotResult {
  const RobotAsk(this.questionKey, this.choices, this.text);

  final String questionKey;
  final List<RobotChoice> choices;
  final String text;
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
      'market.add' || 'market.home' => _marketPlaces[args['marketId'] ?? ''] ?? 'robot_place_aralash',
      'jobs.add' || 'jobs.home' => args['kind'] == 'service' ? 'home_module_jobs_services' : 'home_module_jobs_ads',
      _ => _placeKeys[id] ?? 'robot_nav_brand',
    };

RobotOpen _open(String id, [Map<String, String> args = const {}, String? title, String? query]) =>
    RobotOpen(AvaTarget(id, args), placeKey: robotPlaceKey(id, args), title: title, query: query);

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
};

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

// ── Топилмалар ────────────────────────────────────────────────────────

class _Tok {
  const _Tok(this.key, this.word);
  final String key;
  final int word;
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

const _intentOrder = [RobotIntent.hire, RobotIntent.rentOut, RobotIntent.offer, RobotIntent.sell, RobotIntent.need];

const _announceIntents = {RobotIntent.sell, RobotIntent.rentOut, RobotIntent.offer, RobotIntent.hire};

class RobotResolver {
  const RobotResolver(this.dictionary);

  final RobotDictionary dictionary;

  /// [mode] — танланган тугма; [modeLabels] — тугма номлари (жорий тилда): матн шу номнинг ўзи бўлса — шу контекст.
  RobotResult resolve(String text, {RobotMode? mode, Map<String, RobotMode> modeLabels = const {}}) {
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

    final hits = _findHits([for (final t in toks) t.key]);
    final entityHits = hits.where((h) => h.entry != null).toList()..sort(_Hit.compare);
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

    RobotIntent? intent;
    for (final i in _intentOrder) {
      if (intents.any((h) => h.phrase.intent == i)) {
        intent = i;
        break;
      }
    }
    // «-ман» билан тугаган касб/ибора («сантехникман», «мебель ясайман») — ўзим таклиф қиламан.
    intent ??= entities.any((h) => h.offerSuffix || (h.phrase.tokens.last.endsWith('man') && h.len == h.phrase.tokens.length))
        ? RobotIntent.offer
        : null;
    final announce = intent == null && mode == RobotMode.announce;
    intent ??= switch (mode) {
      RobotMode.sell => RobotIntent.sell,
      RobotMode.buy || RobotMode.service => RobotIntent.need,
      _ => null,
    };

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
    ];
    final start = same.map((e) => e.start).reduce((a, b) => a < b ? a : b);
    final end = same.map((e) => e.end).reduce((a, b) => a > b ? a : b);
    final category = same.map((e) => e.entry!.category).firstWhere((c) => c.isNotEmpty, orElse: () => '');
    final title = _title(words.sublist(toks[start].word, toks[end - 1].word + 1));
    final ctx = _Ctx(raw: raw, title: title, word: primary.phrase.primary, intent: intent, announce: announce);

    // Шу ўриндаги бошқа маънолар (масалан «сартарош» — хизмат ҳам, лавозим ҳам).
    final alts = [
      for (final h in entityHits)
        if (h.start == primary.start && h.len == primary.len && !identical(h, primary)) h,
    ];
    if (intent == RobotIntent.hire) {
      final vac = alts.where((h) => h.entry!.group == RobotGroup.vacancies).firstOrNull;
      if (vac != null && primary.entry!.group != RobotGroup.amb) return _entity(vac.entry!, category, ctx)!;
    }
    final r = _entity(primary.entry!, category, ctx);
    if (r != null) return r;
    for (final a in alts) {
      final x = _entity(a.entry!, a.entry!.category, ctx);
      if (x != null) return x;
    }
    return _askAll(primary.entry!, ctx);
  }

  /// Саволдан кейинги жавоб: ўзи тушунарсиз ёки фақат ният бўлса («сотаман») — олдинги матн билан бирга.
  RobotResult resolveFollowUp(RobotAsk? pending, String text, {RobotMode? mode, Map<String, RobotMode> modeLabels = const {}}) {
    final r = resolve(text, mode: mode, modeLabels: modeLabels);
    if (pending != null && (r is RobotPrompt || r is RobotUnknown)) {
      final c = resolve('${pending.text} $text', mode: mode);
      if (c is RobotOpen || c is RobotAsk) return c;
    }
    return r;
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
        for (final p in dictionary.startingWith(f.key)) {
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

  static String _title(List<String> words) {
    final s = words.join(' ').trim();
    if (s.isEmpty) return '';
    final t = s.length > 80 ? s.substring(0, 80).trim() : s;
    return t[0].toUpperCase() + t.substring(1);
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

  /// Бўлим қоидаси: ният → нишон; `null` — бу маънода нишон йўқ (бошқа маъно синалади).
  RobotResult? _entity(RobotEntry e, String category, _Ctx c) {
    final i = c.intent;
    String? cat() => category.isEmpty ? null : category;
    switch (e.group) {
      case RobotGroup.market:
        final args = {'marketId': e.marketId, if (cat() != null) 'category': category};
        if (i == RobotIntent.need) return _open('market.home', args);
        return _open('market.add', {...args, if (c.title.isNotEmpty) 'title': c.title}, c.title.isEmpty ? null : c.title);
      case RobotGroup.gold:
        if (i == RobotIntent.need) return _open('market.home', {'marketId': e.marketId});
        return _open('gold.add', {if (cat() != null) 'category': category});
      case RobotGroup.aralash:
        if (i == RobotIntent.need) return _open('aralash.home', {'query': c.word});
        return _open('market.add', {if (c.title.isNotEmpty) 'title': c.title}, c.title.isEmpty ? null : c.title);
      case RobotGroup.realty:
        if (i == RobotIntent.need) return _open('realty.home');
        if (i != null || e.rent) return _open('realty.add');
        return RobotAsk('robot_q_uy', [
          RobotChoice('robot_opt_sell', _open('realty.add'), RobotIntent.sell),
          RobotChoice('robot_opt_rent_out', _open('realty.add'), RobotIntent.rentOut),
          if (!c.announce) RobotChoice('robot_opt_search', _open('realty.home'), RobotIntent.need),
        ], c.raw);
      case RobotGroup.services:
        final search = _open('services.search', {'query': c.word}, null, c.title);
        if (i == RobotIntent.need) return search;
        if (i == RobotIntent.hire) return _open('vacancy.add');
        if (i != null || c.announce) return _open('jobs.add', {'kind': 'service'});
        return RobotAsk('robot_q_service_kind', [
          RobotChoice('robot_opt_need_service', search, RobotIntent.need),
          RobotChoice('robot_opt_offer_service', _open('jobs.add', {'kind': 'service'}), RobotIntent.offer),
        ], c.raw);
      case RobotGroup.ads:
        if (i == RobotIntent.need) return _open('jobs.home', {'kind': 'ad'});
        return _open('jobs.add', {'kind': 'ad'});
      case RobotGroup.vacancies:
        if (i == RobotIntent.offer) return _open('vacancies.home');
        if (i != null || c.announce) return _open('vacancy.add');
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
        if (i != null || c.announce) return _open('tutors.join');
        return RobotAsk('robot_q_tutor_kind', [
          RobotChoice('robot_opt_teach', _open('tutors.join'), RobotIntent.offer),
          RobotChoice('robot_opt_need_tutor', _open('tutors.home'), RobotIntent.need),
        ], c.raw);
      case RobotGroup.go:
        return _target(e.target!, c);
      case RobotGroup.amb:
        final want = i != null ? {i} : (c.announce ? _announceIntents : null);
        if (want == null) return _askAll(e, c);
        final choices = <RobotChoice>[];
        for (final o in e.options) {
          final hit = o.targets.entries.where((t) => want.contains(t.key)).firstOrNull;
          if (hit != null) choices.add(RobotChoice(o.labelKey, _target(hit.value, c, category: category), hit.key));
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
  const _Ctx({required this.raw, required this.title, required this.word, required this.intent, required this.announce});

  /// Фойдаланувчи матни (бутун).
  final String raw;

  /// Топилган ибора — фойдаланувчи ёзганидек, бош ҳарфи катта (шакл номи).
  final String title;

  /// Луғатдаги асосий (ўзбек кирилл) шакли — қидирув сўзи.
  final String word;
  final RobotIntent? intent;

  /// «Эълон бермоқчиман» контекстида ниятсиз сўз.
  final bool announce;
}
