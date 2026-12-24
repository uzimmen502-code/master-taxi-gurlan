/// «Қариндош қўшиш» v2 чиплари (макет Add.dc.html, эга 2026-12-24 «ҳа»). Ҳар бир чип — мавжуд СЕРВЕР чипи
/// (tree_family.js `CHIPS`: ота, она, ака, ука, опа, сингил, ўғил, қиз, турмуш ўртоғи) + таянч одам (`anchorId`):
/// масалан «Бобо (ота томон)» = отангизнинг отаси, «Амаки» = отангизнинг акаси ёки укаси, «Келин» = ўғлингизнинг
/// турмуш ўртоғи. Қариндошлик номини барибир СЕРВЕР ҳисоблайди (CLAUDE.md §44) — бу ерда фақат қайси таянчга қайси
/// чип юборилиши.
///
/// Эга қоидаси (12-24): боғловчи одам шажарада бўлмаса чип ЯШИРИЛАДИ (отаси йўқ — «Амаки» ва ота томон «Бобо» йўқ).
/// Боғланишлар — `getFamilyView` қатори `fatherId/motherId/spouseId` (сервер c5c08e17); placeholder — «йўқ» ҳисобланади.
library;

import 'family_view.dart';

/// Таянчни танлаш тури (макетдаги «Қайси томон?», «Кимнинг отаси?» …).
enum FamilyAddPicker { none, side, fatherOf, motherOf, childOf, spouseOf }

/// Сервер чипи номлари (tree_family.js `CHIPS`). Нейтрал «ака-ука» чипи ЙЎҚ (макетда ҳам йўқ).
const kFamilyServerChips = [
  'father', 'mother', 'elder_brother', 'younger_brother', 'elder_sister', 'younger_sister', 'son', 'daughter', 'spouse',
];

class FamilyAddChip {
  const FamilyAddChip({
    required this.id,
    required this.anchors,
    this.relation = '',
    this.picker = FamilyAddPicker.none,
    this.ageOf = '',
    this.needsGender = false,
    this.newGender = '',
  });

  /// Асосий чиплар — сервер чипи номи; гуруҳ чиплари — қариндошлик коди (`kin_<id>` ёрлиғи).
  final String id;

  /// Шу чип учун мумкин бўлган таянчлар (бўш бўлса чип кўрсатилмайди).
  final List<FamilyRow> anchors;

  /// Сервер чипи (ёш/жинс танловига боғлиқ бўлса — бўш, [relationFor]).
  final String relation;
  final FamilyAddPicker picker;

  /// Амаки/амма/тоға/хола: «отангиздан (онангиздан) каттами ёки кичикми?» — `father` | `mother`; сервер ака/ука
  /// чипини сўрайди, ёшни ТАХМИН ҚИЛМАЙМИЗ (танланмагунча сақлаб бўлмайди).
  final String ageOf;

  /// Набира, жиян, …вачча: янги одам ўғилми ёки қизми (сервер `son`/`daughter`) — танланмагунча сақлаб бўлмайди.
  final bool needsGender;

  /// Келин — `female`, куёв — `male` (сервер `spouse` чипида жинс йўқ).
  final String newGender;

  bool get needsAge => ageOf.isNotEmpty;

  /// Таянч танлови кўрсатиладими (макет: бобо/буви — ҳар доим томон; одам танлови — ҳар доим).
  bool get hasPicker => picker != FamilyAddPicker.none;

  /// Серверга юбориладиган чип; танлов етишмаса — null.
  String? relationFor({bool? older, String? gender}) {
    if (relation.isNotEmpty) return relation;
    if (needsAge) {
      if (older == null) return null;
      final male = id == 'paternal_uncle' || id == 'maternal_uncle';
      return male ? (older ? 'elder_brother' : 'younger_brother') : (older ? 'elder_sister' : 'younger_sister');
    }
    if (needsGender) {
      if (gender == 'male') return 'son';
      if (gender == 'female') return 'daughter';
      return null;
    }
    return null;
  }
}

class FamilyAddGroup {
  const FamilyAddGroup(this.id, this.chips);

  /// `famn_addg_<id>` сарлавҳаси.
  final String id;
  final List<FamilyAddChip> chips;
}

class FamilyAddCatalog {
  const FamilyAddCatalog(this.main, this.groups);
  final List<FamilyAddChip> main;
  final List<FamilyAddGroup> groups;

  Iterable<FamilyAddChip> get all => [...main, for (final g in groups) ...g.chips];

  FamilyAddChip? byId(String? id) {
    for (final c in all) {
      if (c.id == id) return c;
    }
    return null;
  }
}

/// Ёрлиғи тўғридан-тўғри қариндошлик моторининг кодидан (`kin_<id>`, tree_kinship_codes.json) олинадиган гуруҳ
/// чиплари (эга 12-24 «Тузат»: почча, янга, қайноға, қайни, қайнопа, қайнсингил). Ака-уканинг хотини — мотор каби
/// (эга 12-24 «Келинни ҳам қўш», codesV 2): аканинг (ёки ёши номаълум ака-уканинг) хотини — `brother_wife` («Янга»),
/// уканинг хотини — `younger_brother_wife` («Келин (уканинг хотини)»; ўғилнинг келинидан ёрлиғи фарқли).
const kFamilyKinLabelChips = {
  'brother_wife', 'younger_brother_wife', 'sister_husband', 'spouse_elder_brother', 'spouse_younger_brother', 'spouse_elder_sister',
  'spouse_younger_sister',
};

/// «Янга» таянчи — ака ёки ёши номаълум ака-ука (мотор: ёши номаълум — brother_wife); «Келин» — ука.
const _elderOrUnknownBrotherCodes = {'elder_brother', 'brother'};
const _sisterCodes = {'elder_sister', 'younger_sister', 'sister'};
const _siblingCodes = {
  'elder_brother', 'younger_brother', 'brother', 'elder_sister', 'younger_sister', 'sister', 'sibling',
};
const _grandparentCodes = {'grandfather', 'grandmother', 'grandparent'};

bool _knownGender(FamilyRow r) => r.gender == 'male' || r.gender == 'female';

/// Чиплар каталоги. [existingId] — «Қариндошлик боғланишини таҳрирлаш» (`existingNodeId`): шу одам таянч бўлмайди
/// (сервер TREE_CYCLE) ва янги одам яратилмайди.
FamilyAddCatalog familyAddCatalog(FamilyView view, {String existingId = ''}) {
  final self = view.self ?? FamilyRow(id: view.selfId, code: 'self', side: 'close', group: 'self', isSelf: true);
  bool ok(FamilyRow r) => r.id != existingId;
  List<FamilyRow> codes(Set<String> c) => [for (final r in view.people) if (c.contains(r.code) && ok(r)) r];
  FamilyRow? one(String code) {
    final l = codes({code});
    return l.isEmpty ? null : l.first;
  }

  /// Шу одамнинг [slot] (ота/она) ўрни бўшми (placeholder — бўш, сервер уни тўлдиради).
  bool parentFree(FamilyRow r, String slot) {
    final id = slot == 'father' ? r.fatherId : r.motherId;
    if (view.visibleById(id) != null) return false;
    // Эски кеш (боғланишсиз): «Мен»нинг отаси/онаси коди бўйича.
    if (r.isSelf && one(slot) != null) return false;
    return true;
  }

  bool noSpouse(FamilyRow r) => view.spouseOf(r) == null;

  final father = one('father');
  final mother = one('mother');
  final spouse = view.people.where((r) => r.isCurrentSpouse && ok(r)).firstOrNull;

  final selfAnchor = [self];
  final main = <FamilyAddChip>[
    if (parentFree(self, 'father')) FamilyAddChip(id: 'father', relation: 'father', anchors: selfAnchor),
    if (parentFree(self, 'mother')) FamilyAddChip(id: 'mother', relation: 'mother', anchors: selfAnchor),
    for (final r in const ['elder_brother', 'younger_brother', 'elder_sister', 'younger_sister'])
      FamilyAddChip(id: r, relation: r, anchors: selfAnchor),
    if (_knownGender(self)) ...[
      FamilyAddChip(id: 'son', relation: 'son', anchors: selfAnchor),
      FamilyAddChip(id: 'daughter', relation: 'daughter', anchors: selfAnchor),
    ],
    FamilyAddChip(id: 'spouse', relation: 'spouse', anchors: selfAnchor),
  ];

  List<FamilyRow> parentsWithFree(String slot) =>
      [for (final p in [father, mother]) if (p != null && parentFree(p, slot)) p];
  final grandparents = codes(_grandparentCodes);
  List<FamilyRow> withGender(Iterable<FamilyRow> l) => [for (final r in l) if (_knownGender(r)) r];

  FamilyAddChip? chip(FamilyAddChip c) => c.anchors.isEmpty ? null : c;
  final groups = <FamilyAddGroup>[
    FamilyAddGroup('upper', [
      chip(FamilyAddChip(id: 'grandfather', relation: 'father', picker: FamilyAddPicker.side, anchors: parentsWithFree('father'))),
      chip(FamilyAddChip(id: 'grandmother', relation: 'mother', picker: FamilyAddPicker.side, anchors: parentsWithFree('mother'))),
      chip(FamilyAddChip(
          id: 'great_grandfather',
          relation: 'father',
          picker: FamilyAddPicker.fatherOf,
          anchors: [for (final g in grandparents) if (parentFree(g, 'father')) g])),
      chip(FamilyAddChip(
          id: 'great_grandmother',
          relation: 'mother',
          picker: FamilyAddPicker.motherOf,
          anchors: [for (final g in grandparents) if (parentFree(g, 'mother')) g])),
    ].nonNulls.toList()),
    FamilyAddGroup('parents', [
      if (father != null) ...[
        FamilyAddChip(id: 'paternal_uncle', ageOf: 'father', anchors: [father]),
        FamilyAddChip(id: 'paternal_aunt', ageOf: 'father', anchors: [father]),
      ],
      if (mother != null) ...[
        FamilyAddChip(id: 'maternal_uncle', ageOf: 'mother', anchors: [mother]),
        FamilyAddChip(id: 'maternal_aunt', ageOf: 'mother', anchors: [mother]),
      ],
    ]),
    FamilyAddGroup('own', [
      for (final c in const ['paternal_uncle', 'paternal_aunt', 'maternal_uncle', 'maternal_aunt'])
        chip(FamilyAddChip(
            id: '${c}_child', needsGender: true, picker: FamilyAddPicker.childOf, anchors: withGender(codes({c})))),
    ].nonNulls.toList()),
    FamilyAddGroup('lower', [
      chip(FamilyAddChip(
          id: 'grandchild',
          needsGender: true,
          picker: FamilyAddPicker.childOf,
          anchors: withGender(codes({'son', 'daughter', 'child'})))),
      chip(FamilyAddChip(
          id: 'sibling_child', needsGender: true, picker: FamilyAddPicker.childOf, anchors: withGender(codes(_siblingCodes)))),
    ].nonNulls.toList()),
    FamilyAddGroup('kuda', [
      if (spouse != null && parentFree(spouse, 'father'))
        FamilyAddChip(id: 'father_in_law', relation: 'father', anchors: [spouse]),
      if (spouse != null && parentFree(spouse, 'mother'))
        FamilyAddChip(id: 'mother_in_law', relation: 'mother', anchors: [spouse]),
      chip(FamilyAddChip(
          id: 'daughter_in_law',
          relation: 'spouse',
          newGender: 'female',
          picker: FamilyAddPicker.spouseOf,
          anchors: [for (final r in codes({'son'})) if (noSpouse(r)) r])),
      chip(FamilyAddChip(
          id: 'son_in_law',
          relation: 'spouse',
          newGender: 'male',
          picker: FamilyAddPicker.spouseOf,
          anchors: [for (final r in codes({'daughter'})) if (noSpouse(r)) r])),
      // Эга 12-24 «Тузат»: янга = аканинг турмуш ўртоғи, келин = уканинг («Келинни ҳам қўш»), почча = опа/сингилнинг;
      // қайноға/қайни/қайнопа/қайнсингил — турмуш ўртоғингизнинг ака-ука/опа-сингили (сервер чипи — ака/ука/опа/сингил,
      // таянч — турмуш ўртоғи). Шундай ака/ука бўлмаса (ёки уйланган бўлса) чип яширилади.
      chip(FamilyAddChip(
          id: 'brother_wife',
          relation: 'spouse',
          newGender: 'female',
          picker: FamilyAddPicker.spouseOf,
          anchors: [for (final r in codes(_elderOrUnknownBrotherCodes)) if (noSpouse(r)) r])),
      chip(FamilyAddChip(
          id: 'younger_brother_wife',
          relation: 'spouse',
          newGender: 'female',
          picker: FamilyAddPicker.spouseOf,
          anchors: [for (final r in codes({'younger_brother'})) if (noSpouse(r)) r])),
      chip(FamilyAddChip(
          id: 'sister_husband',
          relation: 'spouse',
          newGender: 'male',
          picker: FamilyAddPicker.spouseOf,
          anchors: [for (final r in codes(_sisterCodes)) if (noSpouse(r)) r])),
      if (spouse != null)
        for (final r in const ['elder_brother', 'younger_brother', 'elder_sister', 'younger_sister'])
          FamilyAddChip(id: 'spouse_$r', relation: r, anchors: [spouse]),
    ].nonNulls.toList()),
  ];
  return FamilyAddCatalog(main, [for (final g in groups) if (g.chips.isNotEmpty) g]);
}

/// «Исм ёки телефон рақами» майдони (макет): матн ичидаги рақам (камида 7 та рақам) — телефон, қолгани — исм.
/// Иккаласи бирга ҳам бўлади: «Ҳасан +998 90 123 45 67».
({String name, String phoneRaw}) splitFamilyNameOrPhone(String text) {
  final m = RegExp(r'\+?\d[\d\s\-()]{5,}\d').firstMatch(text);
  if (m == null || RegExp(r'\d').allMatches(m.group(0)!).length < 7) {
    return (name: text.replaceAll(RegExp(r'\s+'), ' ').trim(), phoneRaw: '');
  }
  final name = '${text.substring(0, m.start)} ${text.substring(m.end)}'.replaceAll(RegExp(r'\s+'), ' ').trim();
  return (name: name, phoneRaw: m.group(0)!.trim());
}
