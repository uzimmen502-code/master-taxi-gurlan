import '../../features/ads/utils/ad_search_text.dart';
import '../../models/platform_product.dart';
import 'uz_script.dart';

/// Платформа дўкони / онлайн бозор / эълонлар / глобал қидирув.
///
/// Фильтр: AND токенлар + кирилл ↔ лотин.
/// Жойлаштириш (каттароқ = юқорироқ):
/// 1 exact title · 2 whole word · 3 prefix (+ morph) · 4 morph stem ·
/// 5 compound · 6 extra fields.
///
/// Stem-only / умумий ҳарфлар (такси↔таклиф) — натижа эмас.
class CatalogSearch {
  CatalogSearch._();

  static const wExact = 1000;
  static const wWholeWord = 800;
  static const wPrefix = 600;
  static const wStem = 400;
  static const wCompound = 250;
  static const wExtra = 100;

  /// Кучли мослик пасти (prefix ва ундан юқори) — gate учун.
  static const strongMatchMin = wPrefix;

  static const _wExact = wExact;
  static const _wWholeWord = wWholeWord;
  static const _wPrefix = wPrefix;
  static const _wStem = wStem;
  static const _wCompound = wCompound;
  static const _wExtra = wExtra;

  /// Қисқа morph / дериват суффикслари (кирилл + лотин).
  static const _morphSuffixes = <String>{
    'чи',
    'ли',
    'лик',
    'лар',
    'га',
    'да',
    'ни',
    'дан',
    'нинг',
    'хона',
    'вой',
    'вор',
    'каш',
    'кор',
    'чилар',
    'ликлар',
    'chi',
    'li',
    'lik',
    'lar',
    'ga',
    'da',
    'ni',
    'dan',
    'ning',
    'xona',
    'voy',
    'vor',
    'kash',
    'kor',
    'chilar',
    'liklar',
  };

  static final _wordSplit =
      RegExp(r"[^0-9a-zA-Zа-яёўқғҳА-ЯЁЎҚҒҲʻʼ']+", unicode: true);

  /// Янги лотин ҳарфлари (ö ğ ş ç) эски шаклга (o' g' sh ch) — иккала алифбода ёзилган сўров ва матн бир-бирини
  /// топади, сақланган токенлар ўзгармайди (эга 2026-11-19).
  static String normalize(String s) => UzScript.foldLatin(s.trim().toLowerCase()).replaceAll(
        RegExp(r'\s+'),
        ' ',
      );

  static List<String> _words(String text) {
    return normalize(text)
        .split(_wordSplit)
        .map((w) => w.trim())
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
  }

  static Set<String> _scriptForms(String token) {
    final t = token.trim().toLowerCase();
    if (t.isEmpty) return const {};
    return {
      t,
      AdSearchText.toLatin(t),
      AdSearchText.toCyrillic(t),
    }.where((x) => x.isNotEmpty).toSet();
  }

  static int _commonPrefixLen(String a, String b) {
    final n = a.length < b.length ? a.length : b.length;
    var i = 0;
    while (i < n && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    return i;
  }

  /// [wf] сўров [qf] дан morph/prefix даражада ўсадими?
  static bool isMorphExtension(String queryForm, String wordForm) {
    final qf = queryForm.trim().toLowerCase();
    final wf = wordForm.trim().toLowerCase();
    if (qf.isEmpty || wf.isEmpty) return false;
    if (qf == wf) return true;
    if (!wf.startsWith(qf) || wf.length <= qf.length) return false;
    final rest = wf.substring(qf.length);
    if (_morphSuffixes.contains(rest)) return true;
    for (final s in _morphSuffixes) {
      if (rest.startsWith(s)) return true;
    }
    return false;
  }

  /// Умумий илдиз фақат morph/prefix билан ва мин. 4 ҳарф.
  static bool isValidatedStem(String queryForm, String wordForm) {
    final qf = queryForm.trim().toLowerCase();
    final wf = wordForm.trim().toLowerCase();
    if (qf.length < 2 || wf.length < 2) return false;
    if (qf == wf) return true;
    if (isMorphExtension(qf, wf)) return true;
    // Умумий илдиз: мин 4 + morph қолдиқ (ёлғон такси/таклиф ёпилади)
    final rootLen = _commonPrefixLen(qf, wf);
    if (rootLen < 4) return false;
    if (rootLen < (qf.length * 0.6).ceil()) return false;
    final root = qf.substring(0, rootLen);
    return isMorphExtension(root, wf);
  }

  /// [fields] ичида барча сўров сўзлари кучли мос келса true.
  /// Substring-contains эмас — whole / prefix / morph.
  static bool matches(String query, Iterable<String> fields) {
    final q = normalize(query);
    if (q.isEmpty) return true;
    final tokens = q.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return true;

    final fieldWords = <String>[];
    for (final f in fields) {
      final n = normalize(f.trim());
      if (n.isEmpty) continue;
      fieldWords.addAll(_words(n));
      fieldWords.addAll(_words(AdSearchText.toLatin(n)));
      fieldWords.addAll(_words(AdSearchText.toCyrillic(n)));
    }
    if (fieldWords.isEmpty) return false;

    for (final t in tokens) {
      final forms = _scriptForms(t);
      var ok = false;
      for (final qf in forms) {
        for (final word in fieldWords) {
          final wForms = _scriptForms(word);
          for (final wf in wForms) {
            if (qf == wf || isValidatedStem(qf, wf) || isMorphExtension(qf, wf)) {
              ok = true;
              break;
            }
          }
          if (ok) break;
        }
        if (ok) break;
      }
      if (!ok) return false;
    }
    return true;
  }

  static bool matchesProduct(PlatformProduct p, String query) {
    return matches(query, [
      p.name,
      p.description,
      p.unit,
      '${p.price}',
      p.id,
    ]);
  }

  /// Бир токеннинг ном сўзларига энг яхши мослиги (0 = йўқ).
  static int _bestTitleTokenScore(String token, List<String> titleWords) {
    final qForms = _scriptForms(token);
    if (qForms.isEmpty) return 0;

    var best = 0;
    for (final word in titleWords) {
      final wForms = _scriptForms(word);
      for (final qf in qForms) {
        for (final wf in wForms) {
          if (qf.isEmpty || wf.isEmpty) continue;
          if (qf == wf) {
            best = best < _wWholeWord ? _wWholeWord : best;
            continue;
          }
          // Фақат morph/дериват префикс (нон→нонвой, такси→таксичи).
          // Оддий startsWith йўқ — иш→ишонч (ish…) ёлғонларини ёпади.
          if (isMorphExtension(qf, wf)) {
            best = best < _wPrefix ? _wPrefix : best;
            continue;
          }
          if (isValidatedStem(qf, wf)) {
            best = best < _wStem ? _wStem : best;
            continue;
          }
          if (qf.length >= 4 && wf.contains(qf) && !wf.startsWith(qf)) {
            best = best < _wCompound ? _wCompound : best;
          }
        }
      }
    }
    return best;
  }

  static bool _hayHasStrong(String hayWordsJoined, Set<String> forms) {
    final words = _words(hayWordsJoined);
    for (final qf in forms) {
      for (final w in words) {
        for (final wf in _scriptForms(w)) {
          if (qf == wf || isMorphExtension(qf, wf) || isValidatedStem(qf, wf)) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Каттароқ = яхшироқ. Мос келмаса 0 (stem-only / weak йўқ).
  /// Барча сўров токенлари мос келиши шарт (AND).
  static int score(
    String query, {
    required String title,
    Iterable<String> extra = const [],
  }) {
    final q = normalize(query);
    if (q.isEmpty) return 0;

    final titleN = normalize(title);
    final titleWords = _words(titleN);
    final titleForms = _scriptForms(titleN);
    final qForms = _scriptForms(q);

    var s = 0;

    if (qForms.any(titleForms.contains)) {
      s += _wExact;
    }

    final extraJoined = normalize(
      extra.map((e) => e.trim()).where((e) => e.isNotEmpty).join(' '),
    );
    final titleHay =
        '$titleN ${AdSearchText.toLatin(titleN)} ${AdSearchText.toCyrillic(titleN)}';
    final extraHay =
        '$extraJoined ${AdSearchText.toLatin(extraJoined)} ${AdSearchText.toCyrillic(extraJoined)}';

    final tokens = q.split(' ').where((t) => t.isNotEmpty).toList();
    var titleTokenHits = 0;

    for (final t in tokens) {
      final forms = _scriptForms(t);
      final titleHit = _bestTitleTokenScore(t, titleWords);
      if (titleHit > 0) {
        s += titleHit;
        titleTokenHits++;
        continue;
      }
      if (_hayHasStrong(titleHay, forms)) {
        s += _wCompound;
        titleTokenHits++;
        continue;
      }
      if (_hayHasStrong(extraHay, forms)) {
        s += _wExtra;
        continue;
      }
      // Бирор токен мос келмаса — бутун сўров номос (AND)
      return 0;
    }

    if (s <= 0) return 0;

    s += titleTokenHits * 10;
    s += (200 - titleN.length.clamp(0, 200));
    return s;
  }

  static int scoreProduct(PlatformProduct p, String query) {
    return score(
      query,
      title: p.name,
      extra: [p.description, p.unit, '${p.price}'],
    );
  }

  static int compare(
    String query, {
    required String titleA,
    required String titleB,
    Iterable<String> extraA = const [],
    Iterable<String> extraB = const [],
    int Function()? tieBreak,
  }) {
    final byScore = score(query, title: titleB, extra: extraB)
        .compareTo(score(query, title: titleA, extra: extraA));
    if (byScore != 0) return byScore;
    return tieBreak?.call() ?? 0;
  }

  // ───── Олдиндан ҳисобланган калитлар (тезлик аудити 2026-12-14, P0 «Бош экран қидируви», эга 2026-12-15) ─────
  // Аввал ҳар сўровда ҳар ҳужжатнинг ҲАР сўзи учун кирилл/лотин шакллари UI оқимида қайта ҳисобланарди (1500 та
  // ҳужжатда ~1,4–2,0 с). Энди шакллар ҳужжат бўйича БИР МАРТА ([prepare]), сўров эса фақат солиштиради. Натижа
  // [matches] / [score] билан АЙНАН бир хил (тест: test/core/catalog_search_keys_test.dart).

  /// [fields] — [matches] майдонлари; [title] / [extra] — [score] аргументлари. [memo] — бир нечта ҳужжат бирга
  /// ҳисобланганда такрорланадиган сўз/майдон шакллари бир марта ([catalogSearchPrepareAll]); натижага таъсир қилмайди.
  static CatalogSearchKeys prepare({
    Iterable<String> fields = const [],
    String title = '',
    Iterable<String> extra = const [],
    CatalogSearchMemo? memo,
  }) {
    final m = memo ?? CatalogSearchMemo();
    final fieldForms = <String>{};
    for (final f in fields) {
      fieldForms.addAll(m._fieldForms.putIfAbsent(f, () {
        final n = normalize(f.trim());
        if (n.isEmpty) return const <String>{};
        return {
          for (final w in [..._words(n), ..._words(AdSearchText.toLatin(n)), ..._words(AdSearchText.toCyrillic(n))])
            ...m.forms(w),
        };
      }));
    }
    final titleN = normalize(title);
    final titleWordForms = <String>{for (final w in _words(titleN)) ...m.forms(w)};
    final extraJoined = normalize(extra.map((e) => e.trim()).where((e) => e.isNotEmpty).join(' '));
    Set<String> hayForms(String n) => {
          for (final w in _words('$n ${AdSearchText.toLatin(n)} ${AdSearchText.toCyrillic(n)}')) ...m.forms(w),
        };
    return CatalogSearchKeys._(
      fieldForms: _sorted(fieldForms),
      titleLength: titleN.length,
      titleForms: _scriptForms(titleN),
      titleWordForms: titleWordForms.toList(growable: false),
      titleHayForms: _sorted(hayForms(titleN)),
      extraHayForms: _sorted(hayForms(extraJoined)),
    );
  }

  static List<String> _sorted(Set<String> s) => s.toList(growable: false)..sort();

  /// Тартибланган [forms] ичида [qf] га кучли мос (тенг / morph / илдиз) шакл борми — [matches] / [_hayHasStrong]
  /// шарти. Кучли мос шакл [qf] нинг дастлабки min(4, узунлик) ҳарфи билан бошланади (тенг ва morph — бутун [qf]
  /// билан; илдиз — камида 4 умумий ҳарф), шунинг учун фақат шу префикс оралиғи (иккилик қидирув) текширилади.
  static bool _strongIn(String qf, List<String> forms) {
    if (qf.isEmpty || forms.isEmpty) return false;
    final p = qf.length < 4 ? qf : qf.substring(0, 4);
    var lo = 0, hi = forms.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (forms[mid].compareTo(p) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < forms.length; i++) {
      final wf = forms[i];
      if (!wf.startsWith(p)) break;
      if (qf == wf || isValidatedStem(qf, wf) || isMorphExtension(qf, wf)) return true;
    }
    return false;
  }

  /// [matches] — олдиндан ҳисобланган калитлар билан.
  static bool matchesKeys(CatalogSearchQuery q, CatalogSearchKeys k) {
    if (q.normalized.isEmpty || q.tokenForms.isEmpty) return true;
    if (k.fieldForms.isEmpty) return false;
    for (final forms in q.tokenForms) {
      if (!forms.any((qf) => _strongIn(qf, k.fieldForms))) return false;
    }
    return true;
  }

  /// [_bestTitleTokenScore] — калитлар билан (ном сўзлари оз: ҳамма жуфтлик текширилади).
  static int _bestTitleTokenScoreKeys(Set<String> qForms, List<String> titleWordForms) {
    var best = 0;
    for (final wf in titleWordForms) {
      for (final qf in qForms) {
        // Биринчи ҳарф фарқ қилса тенг / morph / илдиз бўлолмайди (шакллар бўш эмас, кичик ҳарфли) — фақат compound.
        if (wf.codeUnitAt(0) != qf.codeUnitAt(0)) {
          if (qf.length >= 4 && wf.contains(qf)) best = best < _wCompound ? _wCompound : best;
          continue;
        }
        if (qf == wf) {
          best = best < _wWholeWord ? _wWholeWord : best;
          continue;
        }
        if (isMorphExtension(qf, wf)) {
          best = best < _wPrefix ? _wPrefix : best;
          continue;
        }
        if (isValidatedStem(qf, wf)) {
          best = best < _wStem ? _wStem : best;
          continue;
        }
        if (qf.length >= 4 && wf.contains(qf) && !wf.startsWith(qf)) {
          best = best < _wCompound ? _wCompound : best;
        }
      }
    }
    return best;
  }

  /// [score] — олдиндан ҳисобланган калитлар билан.
  static int scoreKeys(CatalogSearchQuery q, CatalogSearchKeys k) {
    if (q.normalized.isEmpty) return 0;
    var s = 0;
    if (q.wholeForms.any(k.titleForms.contains)) s += _wExact;
    var titleTokenHits = 0;
    for (final forms in q.tokenForms) {
      final titleHit = forms.isEmpty ? 0 : _bestTitleTokenScoreKeys(forms, k.titleWordForms);
      if (titleHit > 0) {
        s += titleHit;
        titleTokenHits++;
        continue;
      }
      if (forms.any((qf) => _strongIn(qf, k.titleHayForms))) {
        s += _wCompound;
        titleTokenHits++;
        continue;
      }
      if (forms.any((qf) => _strongIn(qf, k.extraHayForms))) {
        s += _wExtra;
        continue;
      }
      return 0;
    }
    if (s <= 0) return 0;
    s += titleTokenHits * 10;
    s += (200 - k.titleLength.clamp(0, 200));
    return s;
  }
}

/// Бир ҳужжатнинг қидирув калитлари ([CatalogSearch.prepare]). Фақат сатрлар — isolate'лар орасида юборилади.
class CatalogSearchKeys {
  const CatalogSearchKeys._({
    required this.fieldForms,
    required this.titleLength,
    required this.titleForms,
    required this.titleWordForms,
    required this.titleHayForms,
    required this.extraHayForms,
  });

  /// [CatalogSearch.matches] майдонларидаги барча сўзларнинг шакллари — тартибланган, такрорсиз.
  final List<String> fieldForms;
  final int titleLength;
  final Set<String> titleForms;
  final List<String> titleWordForms;
  final List<String> titleHayForms;
  final List<String> extraHayForms;
}

/// Сўров — бир марта нормаллаштирилади ва ҳар сўзининг шакллари ҳисобланади ([CatalogSearch.matches] /
/// [CatalogSearch.score] даги каби).
class CatalogSearchQuery {
  CatalogSearchQuery._(this.normalized, this.tokenForms, this.wholeForms);

  factory CatalogSearchQuery.of(String query) {
    final q = CatalogSearch.normalize(query);
    return CatalogSearchQuery._(
      q,
      [for (final t in q.split(' ')) if (t.isNotEmpty) CatalogSearch._scriptForms(t)],
      CatalogSearch._scriptForms(q),
    );
  }

  final String normalized;
  final List<Set<String>> tokenForms;
  final Set<String> wholeForms;
}

/// [CatalogSearch.prepare] аргументлари (isolate'га юбориш учун).
typedef CatalogSearchInput = ({List<String> fields, String title, List<String> extra});

/// Бир тўплам ичида такрорланадиган ҳисоблар (калит сўзлар, токенлар ҳар ҳужжатда такрорланади): сўз → шакллари,
/// майдон → сўз шакллари. Соф функцияларнинг натижаси — фақат тезлик учун.
class CatalogSearchMemo {
  final _forms = <String, Set<String>>{};
  final _fieldForms = <String, Set<String>>{};

  Set<String> forms(String word) => _forms.putIfAbsent(word, () => CatalogSearch._scriptForms(word));
}

/// Кўп ҳужжатнинг калитлари — `compute` учун (юқори даражадаги функция).
List<CatalogSearchKeys> catalogSearchPrepareAll(List<CatalogSearchInput> inputs) {
  final memo = CatalogSearchMemo();
  return [
    for (final i in inputs) CatalogSearch.prepare(fields: i.fields, title: i.title, extra: i.extra, memo: memo),
  ];
}
