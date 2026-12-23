import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../demand_offer/intent/intent_router.dart' show IntentRouter;

// «AVA ёрдамчиси» луғати (эга 2026-12-23 «маъқул»): ЯГОНА манба — [kRobotDictionaryAsset] (тасдиқланган қоралама
// `preview/robot_dictionary_draft.html` A–D бўлимлари, ҳар сўзи сақланган). Робот AI эмас — фақат шу луғат.

const kRobotDictionaryAsset = 'assets/robot/robot_dictionary.json';

/// Матндаги ният (луғат Г бўлими).
enum RobotIntent { sell, offer, hire, rentOut, need }

const _intentIds = <String, RobotIntent>{
  'sell': RobotIntent.sell,
  'offer': RobotIntent.offer,
  'hire': RobotIntent.hire,
  'rent_out': RobotIntent.rentOut,
  'need': RobotIntent.need,
};

/// Икки маъноли сўз танлови калитлари (луғатда `s` `o` `h` `r` `n`).
const _optionIntents = <String, RobotIntent>{
  's': RobotIntent.sell,
  'o': RobotIntent.offer,
  'h': RobotIntent.hire,
  'r': RobotIntent.rentOut,
  'n': RobotIntent.need,
};

/// Луғат бўлими: А (сотиш шакллари), Б (`go` — экранга ўтиш), В (`amb` — битта савол); `sm` — Супермаркет / FOOD City
/// гуруҳи (луғатда эмас — қурилмадаги СМ таксономиясидан, [RobotSmIndex]).
enum RobotGroup { market, gold, aralash, realty, services, ads, vacancies, yukDriver, tutors, go, amb, sm }

const _groupIds = <String, RobotGroup>{
  'market': RobotGroup.market,
  'gold': RobotGroup.gold,
  'aralash': RobotGroup.aralash,
  'realty': RobotGroup.realty,
  'services': RobotGroup.services,
  'ads': RobotGroup.ads,
  'vacancies': RobotGroup.vacancies,
  'yuk_driver': RobotGroup.yukDriver,
  'tutors': RobotGroup.tutors,
};

/// Луғатдаги нишон: навигатор id си, параметрлар (`$text` — фойдаланувчи матни, `$word` — топилган сўз), [title] —
/// ном шаклга ёзилсинми.
class RobotTarget {
  const RobotTarget(this.id, [this.args = const {}, this.title = false]);

  final String id;
  final Map<String, String> args;
  final bool title;

  static RobotTarget? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['t'];
    if (id is! String || id.isEmpty) return null;
    final a = raw['a'];
    return RobotTarget(
      id,
      a is Map ? {for (final e in a.entries) '${e.key}': '${e.value}'} : const {},
      raw['title'] == true,
    );
  }
}

/// Икки маъноли сўз танлови: тугма матни калити ва ҳар ният учун нишон.
class RobotAmbOption {
  const RobotAmbOption(this.labelKey, this.targets);

  final String labelKey;
  final Map<RobotIntent, RobotTarget> targets;

  /// Ниятсиз танланганда — биринчи мавжуд нишон (тартиб: сотиш, ижара, таклиф, ходим, керак).
  MapEntry<RobotIntent, RobotTarget> get primary {
    for (final i in const [RobotIntent.sell, RobotIntent.rentOut, RobotIntent.offer, RobotIntent.hire, RobotIntent.need]) {
      final t = targets[i];
      if (t != null) return MapEntry(i, t);
    }
    return targets.entries.first;
  }
}

/// Луғат ёзуви (бозор бўлими, экран ёки икки маъноли сўз).
class RobotEntry {
  const RobotEntry({
    required this.id,
    required this.group,
    this.marketId = '',
    this.category = '',
    this.rent = false,
    this.target,
    this.questionKey = '',
    this.options = const [],
  });

  final String id;
  final RobotGroup group;
  final String marketId;
  final String category;

  /// Кўчмас мулк «ижарага бериш» тоифаси.
  final bool rent;

  /// Б бўлими нишони.
  final RobotTarget? target;

  /// В бўлими: савол ва танловлар.
  final String questionKey;
  final List<RobotAmbOption> options;
}

/// Луғатдаги битта ибора шакли (токенлар — [robotTokens]).
class RobotPhrase {
  const RobotPhrase({
    required this.tokens,
    required this.strong,
    required this.primary,
    this.form = '',
    this.entry,
    this.intent,
  });

  final List<String> tokens;

  /// Асосий (кирилл / рус) шакл — `true`; қоралама лотин шакли — `false` (тенг бўлса кучсиз ютқазади).
  final bool strong;

  /// Ўзбек кирилл асосий шакли (қидирув сўзи учун).
  final String primary;

  /// Шу ибора шаклининг ўзи (масалан рус «корова») — қўшимча ёки хато ёзилганда шакл номи учун.
  final String form;
  final RobotEntry? entry;
  final RobotIntent? intent;
}

/// Нормаллаштириш: мавжуд канон ([IntentRouter.canonText] — кирилл/лотин/рус → лотин, кичик ҳарф, апостроф ва тиниш
/// белгиларисиз; серверники билан бир хил) + ёзувдаги одатий фарқлар: сўз бошидаги «ye» = «е», «ҳ/х» бир хил.
List<String> robotTokens(String text) {
  final canon = IntentRouter.canonText(text);
  if (canon.isEmpty) return const [];
  return [for (final t in canon.split(' ')) if (t.isNotEmpty) _fold(t)];
}

final _hRe = RegExp(r'(?<![sc])h');

String _fold(String t) {
  var s = t.startsWith('ye') ? t.substring(1) : t;
  s = s.replaceAll(_hRe, 'x');
  return s;
}

/// «/» — муқобил шакллар (иккала томони камида 2 ҳарф бўлса; «б/у» бўлинмайди).
List<String> _alternatives(String part) {
  final pieces = part.split('/').map((p) => p.trim()).toList();
  if (pieces.length > 1 && pieces.every((p) => p.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length >= 2)) {
    return pieces;
  }
  return [part];
}

class RobotDictionary {
  RobotDictionary._(this.phrases, this.version) {
    for (final p in phrases) {
      _byFirst.putIfAbsent(p.tokens.first, () => []).add(p);
      final words = [for (final m in _wordRe.allMatches(p.form)) m.group(0)!];
      for (final (i, t) in p.tokens.indexed) {
        // Луғатдаги сўз (хато ёзувни тузатиш ва «Шуни назарда тутдингизми?» тугмаси учун).
        _vocab.putIfAbsent(t, () => p.tokens.length == words.length ? words[i].toLowerCase() : t);
      }
    }
  }

  static final _wordRe = RegExp("[\\p{L}\\p{N}'`ʻʼ‘’´]+", unicode: true);

  final List<RobotPhrase> phrases;
  final int version;
  final _byFirst = <String, List<RobotPhrase>>{};
  final _vocab = <String, String>{};

  /// Биринчи токени [token] бўлган иборалар.
  List<RobotPhrase> startingWith(String token) => _byFirst[token] ?? const [];

  /// Луғатдаги барча токенлар → ёзилиши (кирилл ёки луғатдаги шакл).
  Map<String, String> get vocabulary => _vocab;

  /// Луғатдаги барча сўз шакллари сони (тест: ҳеч бир тасдиқланган сўз йўқолмасин).
  int get size => phrases.length;

  static RobotDictionary parse(Map<String, dynamic> json) {
    final out = <RobotPhrase>[];

    void addWord(String word, {RobotEntry? entry, RobotIntent? intent}) {
      final parts = word.split('|').map((p) => p.trim()).toList();
      final primary = parts.first;
      final primaryTokens = robotTokens(primary);
      void add(String form, bool strong) {
        for (final alt in _alternatives(form)) {
          final tokens = robotTokens(alt);
          if (tokens.isEmpty) continue;
          out.add(RobotPhrase(
            tokens: tokens,
            strong: strong,
            primary: primary,
            form: alt.trim(),
            entry: entry,
            intent: intent,
          ));
        }
      }

      add(primary, true);
      // Лотин шакли қораламада баъзан қисқартма («kurka» = «курка гўшти»): фақат сўз сони тенг бўлса.
      if (parts.length > 1 && parts[1].isNotEmpty) {
        final lat = robotTokens(parts[1]);
        if (lat.length == primaryTokens.length && !listEquals(lat, primaryTokens)) add(parts[1], false);
      }
      for (final ru in parts.skip(2)) {
        if (ru.isNotEmpty) add(ru, true);
      }
    }

    for (final raw in (json['intents'] as List? ?? const [])) {
      final m = raw as Map;
      final intent = _intentIds[m['id']];
      if (intent == null) continue;
      for (final w in (m['words'] as List? ?? const [])) {
        addWord('$w', intent: intent);
      }
    }
    final variants = json['intentVariants'];
    if (variants is Map) {
      for (final e in variants.entries) {
        final intent = _intentIds[e.key];
        if (intent == null || e.value is! List) continue;
        for (final w in e.value as List) {
          addWord('$w', intent: intent);
        }
      }
    }
    for (final raw in (json['sell'] as List? ?? const [])) {
      final m = raw as Map;
      final group = _groupIds[m['group']];
      if (group == null) continue;
      for (final c in (m['cats'] as List? ?? const [])) {
        final cm = c as Map;
        final entry = RobotEntry(
          id: '${m['id']}',
          group: group,
          marketId: '${m['marketId'] ?? ''}',
          category: '${cm['cat'] ?? ''}',
          rent: cm['rent'] == true,
        );
        for (final w in (cm['words'] as List? ?? const [])) {
          addWord('$w', entry: entry);
        }
      }
    }
    for (final raw in (json['go'] as List? ?? const [])) {
      final m = raw as Map;
      final target = RobotTarget.fromJson(m);
      if (target == null) continue;
      final entry = RobotEntry(id: '${m['id']}', group: RobotGroup.go, target: target);
      for (final w in (m['words'] as List? ?? const [])) {
        addWord('$w', entry: entry);
      }
    }
    for (final raw in (json['amb'] as List? ?? const [])) {
      final m = raw as Map;
      final options = <RobotAmbOption>[];
      for (final o in (m['o'] as List? ?? const [])) {
        final om = o as Map;
        final targets = <RobotIntent, RobotTarget>{
          for (final e in _optionIntents.entries)
            if (RobotTarget.fromJson(om[e.key]) case final t?) e.value: t,
        };
        if (targets.isNotEmpty) options.add(RobotAmbOption('${om['l']}', targets));
      }
      if (options.isEmpty) continue;
      final entry = RobotEntry(id: '${m['id']}', group: RobotGroup.amb, questionKey: '${m['q']}', options: options);
      for (final w in (m['words'] as List? ?? const [])) {
        addWord('$w', entry: entry);
      }
    }
    return RobotDictionary._(List.unmodifiable(out), (json['version'] as num?)?.toInt() ?? 0);
  }

  static Future<RobotDictionary>? _cached;

  /// Илова активидан бир марта (сессияда эсда).
  static Future<RobotDictionary> load() => _cached ??= () async {
        try {
          final raw = await rootBundle.loadString(kRobotDictionaryAsset);
          return parse(jsonDecode(raw) as Map<String, dynamic>);
        } catch (e) {
          // Хато эсда қолмасин — кейинги очилишда қайта ўқилади.
          _cached = null;
          debugPrint('[Robot] ROBOT_DICTIONARY_LOAD_FAILED: $e');
          rethrow;
        }
      }();

  @visibleForTesting
  static void setForTest(RobotDictionary? d) => _cached = d == null ? null : Future.value(d);
}
