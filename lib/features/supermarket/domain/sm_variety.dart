import '../../../core/utils/uz_script.dart';
import 'sm_offer.dart';
import 'sm_taxonomy.dart';

/// Навни эркин қўшиш (эга 2026-12-02): сотувчи формасида битта «Нави» майдони — тайёр навлар (гуруҳ `varieties` +
/// шу гуруҳда сотувчилар аллақачон ёзганлари) ва «Бошқа нав» (эркин ном → id ва иккинчи ёзув автомат). Админ йўқ.
/// Соф ҳисоб (UI'сиз).

/// Солиштириш калити: ёзув (кирилл/лотин), эски/янги лотин, катта-кичик ҳарф ва белгилар фарқсиз — «Кенжа»,
/// «kenja», «KENJA» битта нав.
String smVarietyKey(String name) =>
    UzScript.foldLatin(UzScript.toLatin(name.trim())).toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// Эркин ёзилган номдан нав: кирилл ёки лотин бўлиши мумкин — иккинчиси автомат; рус номи = кирилл.
/// id — лотиндан (сервер `^[a-z][a-z0-9_]{1,39}$`). Бўш ёки ҳарфсиз ном — `null`.
SmVarietyRef? smVarietyFromText(String text) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (smVarietyKey(t).isEmpty) return null;
  final cyr = UzScript.hasCyrillic(t) ? t : UzScript.toCyrillic(t);
  final lat = UzScript.hasCyrillic(t) ? UzScript.toLatin(t) : t;
  var id = UzScript.foldLatin(lat)
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '_')
      .replaceAll(RegExp('^_+|_+\$'), '');
  if (id.isEmpty || !RegExp('^[a-z]').hasMatch(id)) id = 'v_$id';
  if (id.length < 2) id = '${id}_v';
  if (id.length > 40) id = id.substring(0, 40).replaceAll(RegExp(r'_+$'), '');
  return (id: id, names: {'uz_Cyrl': cyr, 'uz_Latn': lat, 'ru': cyr});
}

/// Таклифлардаги навлар (гуруҳ id, нав) — каталог ва сотувчининг ўз таклифлари учун.
Iterable<(String, SmVarietyRef)> smUsedVarieties(Iterable<SmOffer> offers) sync* {
  for (final o in offers) {
    if (o.varietyNames.isNotEmpty) yield (o.groupId, (id: o.varietyId, names: o.varietyNames));
  }
}

/// Тайёр навлар: аввал гуруҳ рўйхати (таксономия), кейин [used] даги шу гуруҳ навлари (сотувчилар ёзганлари);
/// id ёки ном калити бўйича такрорсиз, номсиз навлар ташланади.
List<SmVarietyRef> smVarietySuggestions(SmGroup? group, Iterable<(String, SmVarietyRef)> used) {
  if (group == null) return const [];
  final out = <SmVarietyRef>[];
  final ids = <String>{};
  final keys = <String>{};
  void add(SmVarietyRef v) {
    final k = smVarietyKey(v.names['uz_Latn'] ?? v.names.values.first);
    if (v.id.isEmpty || ids.contains(v.id) || k.isEmpty || keys.contains(k)) return;
    ids.add(v.id);
    keys.add(k);
    out.add(v);
  }

  group.varieties.forEach(add);
  for (final (gid, v) in used) {
    if (gid == group.id) add(v);
  }
  return out;
}

/// Эркин ёзилган ном тайёр навлардан бирига тенгми («кенжа» → «Кенжа»): тенг бўлса шу нав (id сақланади).
SmVarietyRef? smMatchVariety(String text, List<SmVarietyRef> list) {
  final k = smVarietyKey(text);
  if (k.isEmpty) return null;
  for (final v in list) {
    if (v.names.values.any((n) => smVarietyKey(n) == k)) return v;
  }
  return null;
}
