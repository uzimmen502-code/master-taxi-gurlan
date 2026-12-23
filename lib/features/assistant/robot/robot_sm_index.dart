import '../../supermarket/domain/sm_taxonomy.dart';
import 'robot_dictionary.dart';

// «AVA ёрдамчиси» → Супермаркет гуруҳлари (эга 2026-12-23 «Қил»; озиқ-овқат ҳам Супермаркетга): СОТИБ ОЛИШ маъносидаги маҳсулот сўзи
// СМ гуруҳи номлари (3 тил) ва `synonyms` бўйича топилади — луғатнинг ўша нормаллаштириши, қўшимча ва хато ёзув
// қоидалари ([RobotResolver]). Манба — қурилмада аллақачон юкланган таксономия: тармоққа чиқилмайди; йўқ бўлса —
// [RobotResolver] аввалгидек (фақат бозорлар).

/// Гуруҳ номидаги изоҳ қавслари («Картошка (маҳаллий)») — асосий ном ҳам алоҳида шакл.
final _paren = RegExp(r'\s*\([^)]*\)');

class RobotSmIndex {
  RobotSmIndex._(this._byFirst, this.vocabulary);

  final Map<String, List<RobotPhrase>> _byFirst;

  /// СМ гуруҳ номларидаги токенлар → ёзилиши (хато ёзувни тузатиш учун).
  final Map<String, String> vocabulary;

  List<RobotPhrase> startingWith(String token) => _byFirst[token] ?? const [];

  bool get isEmpty => _byFirst.isEmpty;

  /// [RobotEntry.id] — гуруҳ id. Эга 2026-12-23: озиқ-овқат ҳам, бошқаси ҳам — Супермаркет (FOOD City эмас).
  factory RobotSmIndex.fromTaxonomy(SmTaxonomy t) {
    final byFirst = <String, List<RobotPhrase>>{};
    final vocab = <String, String>{};
    for (final c in t.categories) {
      for (final g in c.groups) {
        final entry = RobotEntry(id: g.id, group: RobotGroup.sm);
        final primary = g.names['uz_Cyrl'] ?? (g.names.isEmpty ? g.id : g.names.values.first);
        final forms = <String>{
          for (final f in [...g.names.values, ...g.synonyms]) ...{f.trim(), f.replaceAll(_paren, '').trim()},
        }..removeWhere((f) => f.isEmpty);
        for (final f in forms) {
          final tokens = robotTokens(f);
          if (tokens.isEmpty) continue;
          byFirst.putIfAbsent(tokens.first, () => []).add(
                RobotPhrase(tokens: tokens, strong: true, primary: primary, form: f, entry: entry),
              );
          final words = f.split(RegExp(r'\s+'));
          for (final (i, tok) in tokens.indexed) {
            vocab.putIfAbsent(tok, () => tokens.length == words.length ? words[i].toLowerCase() : tok);
          }
        }
      }
    }
    return RobotSmIndex._(byFirst, vocab);
  }
}
