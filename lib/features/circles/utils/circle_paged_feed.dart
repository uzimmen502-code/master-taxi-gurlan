/// Давра лентаси/альбом/учрашувлар учун саҳифали рўйхат (эга 2026-12-07: ҳеч бир ёзув йўқолмасин).
///
/// Энг янги бет — real-time listener ([onLive]); «Аввалгиларини кўрсатиш» — курсор бўйича бир марталик бетлар
/// ([addOlder]). Янги ёзув келиб, live ойнадан энг эскиси чиқиб кетса — у [older] бошига ўтади (ойна чегарасидан
/// эскироқ бўлгани учун); ойна ичида йўқолгани — ўчирилган ҳисобланади. Шу тариқа «бўшлиқ» пайдо бўлмайди.
///
/// [olderFirst] — эскилари рўйхат БОШИДА (учрашувлар: сана ўсиш тартибида); акс ҳолда охирида (лента, альбом).
class CirclePagedFeed<T> {
  CirclePagedFeed({required this.idOf, required this.keyOf, this.olderFirst = false});

  final String Function(T item) idOf;

  /// Тартиб калити (миллисекунд): кичиги — эскироқ.
  final int Function(T item) keyOf;
  final bool olderFirst;

  List<T> _live = const [];
  List<T> _older = const [];
  bool _liveFull = false;
  bool _olderExhausted = false;

  /// Кўрсатиш тартибида.
  List<T> get items => olderFirst ? [..._older, ..._live] : [..._live, ..._older];

  List<T> get older => _older;

  /// Энг эски кўрсатилган ёзув — кейинги «аввалгилари» бети шундан бошланади.
  T? get oldest {
    final all = items;
    if (all.isEmpty) return null;
    return olderFirst ? all.first : all.last;
  }

  /// Яна аввалгилари бўлиши мумкинми (live бет тўла ёки охирги эски бет тўла келган).
  bool get canLoadOlder => !_olderExhausted && (_older.isNotEmpty || _liveFull);

  /// Live бет янгиланди. [full] — бет чегарага тўлган (аввалгилари бўлиши мумкин).
  void onLive(List<T> next, {required bool full}) {
    final nextIds = {for (final x in next) idOf(x)};
    if (next.isNotEmpty && _live.isNotEmpty) {
      final boundary = keyOf(olderFirst ? next.first : next.last);
      final shifted = [
        for (final x in _live)
          if (!nextIds.contains(idOf(x)) && keyOf(x) < boundary) x,
      ];
      if (shifted.isNotEmpty) {
        final shiftedIds = {for (final x in shifted) idOf(x)};
        final rest = [for (final x in _older) if (!shiftedIds.contains(idOf(x))) x];
        _older = olderFirst ? [...rest, ...shifted] : [...shifted, ...rest];
      }
    }
    // Live'га қайтиб келганлари (масалан, эски ёзув ўчирилгач ойна кенгайди) эскиларда такрорланмасин.
    _older = [for (final x in _older) if (!nextIds.contains(idOf(x))) x];
    _live = next;
    _liveFull = full;
  }

  /// «Аввалгиларини кўрсатиш» бети. [page] — сервер тартибида (энг эскиси — [olderFirst] да бошида).
  void addOlder(List<T> page, {required bool full}) {
    final known = {for (final x in items) idOf(x)};
    final fresh = [for (final x in page) if (!known.contains(idOf(x))) x];
    _older = olderFirst ? [...fresh, ..._older] : [..._older, ...fresh];
    _olderExhausted = !full;
  }

  /// Иловада ўчирилган ёзув (эски бетлардагиси listener'да йўқ — қўлда олиб ташланади).
  void remove(String id) {
    _older = [for (final x in _older) if (idOf(x) != id) x];
  }
}
