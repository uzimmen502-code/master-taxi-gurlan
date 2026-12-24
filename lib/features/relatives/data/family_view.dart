/// `getFamilyView` жавоби (S1 §7, tree_family.js `viewRow`/`genRow`): ego нигоҳидан оила. Қариндошлик КОДИ серверда
/// ҳисобланади (tree_kinship.js) — клиент фақат кўрсатади (CLAUDE.md §44). Телефон, `claimedBy`, `ownerUid` жавобда ЙЎҚ.
/// Даража рақами (`degree`) мижозга КЎРСАТИЛМАЙДИ (§22б, §45) — фақат сақланади.
library;

/// Йўналишлар тартиби (tree_kinship_codes.json `sides`). `other` — Q3 «Бошқа қариндошлар» (одами бўлса кўринади).
const kFamilySides = ['close', 'father', 'mother', 'spouse', 'other'];

/// Гуруҳлар тартиби (tree_kinship_codes.json `groups`, §6).
const kFamilyGroupOrder = <String, List<String>>{
  'close': ['self', 'parents', 'spouse', 'children', 'brothers', 'sisters', 'siblings', 'grandchildren', 'nephews',
    'children_in_law'],
  'father': ['grandparents', 'amaki', 'amma', 'amakivachcha', 'ammavachcha', 'parent_siblings', 'far'],
  'mother': ['grandparents', 'toga', 'xola', 'togavachcha', 'xolavachcha', 'parent_siblings', 'far'],
  'spouse': ['parents_in_law', 'spouse_siblings', 'spouse_sibling_children', 'far'],
  'other': ['kuda', 'other', 'unlinked'],
};

/// Бонус фақат шу қариндошликда (family_links.js `INVITE_RELATIONS`: spouse/father/mother/brother/sister/son/daughter;
/// S1 §22-12) — бошқа кодда бонус ёзуви кўрсатилмайди.
const kFamilyBonusCodes = {
  'father', 'mother', 'parent', 'husband', 'wife', 'spouse', 'son', 'daughter', 'child',
  'elder_brother', 'younger_brother', 'brother', 'elder_sister', 'younger_sister', 'sister', 'sibling',
};

/// Ҳозирги турмуш ўртоғи кодлари (собиқ — `ex_*` эмас).
const kFamilySpouseCodes = {'husband', 'wife', 'spouse'};

String _s(Object? v) => v is String ? v : (v == null ? '' : '$v');
int? _i(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
bool _b(Object? v) => v == true;
List<String> _ls(Object? v) => v is List ? [for (final x in v) if (x is String && x.isNotEmpty) x] : const [];

/// Одамнинг кўриниш майдонлари (§7 Row ва GenRow умумий қисми).
class FamilyPersonInfo {
  const FamilyPersonInfo({
    required this.id,
    this.name = '',
    this.photoUrl = '',
    this.gender = '',
    this.birthMs,
    this.birthYear,
    this.isDeceased = false,
    this.deathMs,
    this.deathYear,
    this.isPlaceholder = false,
    this.hidden = false,
    this.claimed = false,
    this.updatedAtMs = 0,
  });

  final String id;
  final String name;
  final String photoUrl;
  final String gender;
  final int? birthMs;
  final int? birthYear;
  final bool isDeceased;
  final int? deathMs;
  final int? deathYear;

  /// Номаълум ота/она — тузилма учун; одам сифатида КЎРСАТИЛМАЙДИ (§22б «маълумот бўлмаса яширилсин»).
  final bool isPlaceholder;
  final bool hidden;

  /// AVA ҳисобига уланган (исм/санасини фақат ўзи ўзгартиради — S0 қулфи).
  final bool claimed;
  final int updatedAtMs;

  /// Рўйхатда кўрсатиладими (placeholder/hidden — йўқ).
  bool get visible => !hidden && !isPlaceholder;

  bool get hasName => name.trim().isNotEmpty;

  /// Биринчи исм (карточка сарлавҳаси, таклиф матни).
  String get firstName {
    final p = name.trim().split(RegExp(r'\s+'));
    return p.isEmpty ? '' : p.first;
  }

  /// Туғилган сана (Тошкент кун аниқлиги; сервер Тошкент ярим тунини сақлайди).
  DateTime? get birthDate => birthMs == null ? null : _tashkentDay(birthMs!);
  DateTime? get deathDate => deathMs == null ? null : _tashkentDay(deathMs!);

  int? get bornYear => birthDate?.year ?? birthYear;
  int? get diedYear => deathDate?.year ?? deathYear;

  /// Ёши (тирик ва туғилган йили маълум бўлса). Фақат йил маълум — тахминий (йил фарқи).
  int? ageAt(DateTime now) {
    if (isDeceased) return null;
    final b = birthDate;
    if (b != null) {
      var a = now.year - b.year;
      if (now.month < b.month || (now.month == b.month && now.day < b.day)) a--;
      return a < 0 ? null : a;
    }
    final y = birthYear;
    if (y == null) return null;
    final a = now.year - y;
    return a < 0 ? null : a;
  }

  static DateTime _tashkentDay(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 5));
    return DateTime(t.year, t.month, t.day);
  }

  static FamilyPersonInfo infoFromMap(Map m) => FamilyPersonInfo(
        id: _s(m['id']),
        name: _s(m['name']),
        photoUrl: _s(m['photoUrl']),
        gender: _s(m['gender']),
        birthMs: _i(m['birthMs']),
        birthYear: _i(m['birthYear']),
        isDeceased: _b(m['isDeceased']),
        deathMs: _i(m['deathMs']),
        deathYear: _i(m['deathYear']),
        isPlaceholder: _b(m['isPlaceholder']),
        hidden: _b(m['hidden']),
        claimed: _b(m['claimed']),
        updatedAtMs: _i(m['updatedAtMs']) ?? 0,
      );

  Map<String, dynamic> infoToMap() => {
        'id': id,
        'name': name,
        'photoUrl': photoUrl,
        'gender': gender,
        if (birthMs != null) 'birthMs': birthMs,
        if (birthYear != null) 'birthYear': birthYear,
        'isDeceased': isDeceased,
        if (deathMs != null) 'deathMs': deathMs,
        if (deathYear != null) 'deathYear': deathYear,
        'isPlaceholder': isPlaceholder,
        if (hidden) 'hidden': true,
        'claimed': claimed,
        'updatedAtMs': updatedAtMs,
      };
}

/// `Row` (§7): одам + унинг ego'га нисбатан қариндошлиги.
class FamilyRow extends FamilyPersonInfo {
  const FamilyRow({
    required super.id,
    required this.code,
    required this.side,
    required this.group,
    this.degree = 0,
    this.alt = const [],
    this.half = '',
    this.order = '',
    this.pairId = '',
    this.alsoMother = false,
    this.isSelf = false,
    this.fatherId = '',
    this.motherId = '',
    this.spouseId = '',
    this.pairIds = const [],
    super.name,
    super.photoUrl,
    super.gender,
    super.birthMs,
    super.birthYear,
    super.isDeceased,
    super.deathMs,
    super.deathYear,
    super.isPlaceholder,
    super.hidden,
    super.claimed,
    super.updatedAtMs,
  });

  final String code;
  final String side;
  final String group;

  /// Ички (эслатма/хабар учун) — UI'да КЎРСАТИЛМАЙДИ.
  final int degree;
  final List<String> alt;

  /// `paternal` (ота бир) | `maternal` (она бир) | ''.
  final String half;
  final String order;
  final String pairId;
  final bool alsoMother;
  final bool isSelf;

  /// Боғланишлар (tree_family.js `linksOf`, эга 12-24 Add v2): фақат тугун id'лари — uid/телефон ЭМАС. Ота/она
  /// placeholder бўлиши мумкин (қатори `hidden`). `spouseId` — ҳозирги жуфт; `pairIds` — ажрашган/бева ҳам.
  /// Эски кеш нусхада бўлмайди ('' / бўш).
  final String fatherId;
  final String motherId;
  final String spouseId;
  final List<String> pairIds;

  bool get isCurrentSpouse => kFamilySpouseCodes.contains(code);

  /// Таклиф юбориш мумкинми (§22-12; сервер ҳам текширади): исми бор, тирик, ҳисобга уланмаган, ўзи эмас.
  bool get canInvite => visible && hasName && !isDeceased && !claimed && !isSelf;

  factory FamilyRow.fromMap(Map m) {
    final i = FamilyPersonInfo.infoFromMap(m);
    return FamilyRow(
      id: i.id,
      code: _s(m['code']),
      side: _s(m['side']),
      group: _s(m['group']),
      degree: _i(m['degree']) ?? 0,
      alt: _ls(m['alt']),
      half: _s(m['half']),
      order: _s(m['order']),
      pairId: _s(m['pairId']),
      alsoMother: _b(m['alsoMother']),
      isSelf: _b(m['isSelf']),
      fatherId: _s(m['fatherId']),
      motherId: _s(m['motherId']),
      spouseId: _s(m['spouseId']),
      pairIds: _ls(m['pairIds']),
      name: i.name,
      photoUrl: i.photoUrl,
      gender: i.gender,
      birthMs: i.birthMs,
      birthYear: i.birthYear,
      isDeceased: i.isDeceased,
      deathMs: i.deathMs,
      deathYear: i.deathYear,
      isPlaceholder: i.isPlaceholder,
      hidden: i.hidden,
      claimed: i.claimed,
      updatedAtMs: i.updatedAtMs,
    );
  }

  Map<String, dynamic> toMap() => {
        ...infoToMap(),
        'code': code,
        'side': side,
        'group': group,
        'degree': degree,
        if (alt.isNotEmpty) 'alt': alt,
        if (half.isNotEmpty) 'half': half,
        if (order.isNotEmpty) 'order': order,
        if (pairId.isNotEmpty) 'pairId': pairId,
        if (alsoMother) 'alsoMother': true,
        'isSelf': isSelf,
        if (fatherId.isNotEmpty) 'fatherId': fatherId,
        if (motherId.isNotEmpty) 'motherId': motherId,
        if (spouseId.isNotEmpty) 'spouseId': spouseId,
        if (pairIds.isNotEmpty) 'pairIds': pairIds,
      };
}

/// `GenRow` (§5.7): авлодлар кўриниши — `gen` (root = 0), `parentIds`, `pairIds` (турмуш ўртоқлари), `isDescendant`.
class FamilyGenRow extends FamilyPersonInfo {
  const FamilyGenRow({
    required super.id,
    required this.gen,
    this.parentIds = const [],
    this.pairIds = const [],
    this.isDescendant = false,
    super.name,
    super.photoUrl,
    super.gender,
    super.birthMs,
    super.birthYear,
    super.isDeceased,
    super.deathMs,
    super.deathYear,
    super.isPlaceholder,
    super.hidden,
    super.claimed,
    super.updatedAtMs,
  });

  final int gen;
  final List<String> parentIds;
  final List<String> pairIds;
  final bool isDescendant;

  factory FamilyGenRow.fromMap(Map m) {
    final i = FamilyPersonInfo.infoFromMap(m);
    return FamilyGenRow(
      id: i.id,
      gen: _i(m['gen']) ?? 0,
      parentIds: _ls(m['parentIds']),
      pairIds: _ls(m['pairIds']),
      isDescendant: _b(m['isDescendant']),
      name: i.name,
      photoUrl: i.photoUrl,
      gender: i.gender,
      birthMs: i.birthMs,
      birthYear: i.birthYear,
      isDeceased: i.isDeceased,
      deathMs: i.deathMs,
      deathYear: i.deathYear,
      isPlaceholder: i.isPlaceholder,
      hidden: i.hidden,
      claimed: i.claimed,
      updatedAtMs: i.updatedAtMs,
    );
  }
}

/// Бир гуруҳ (йўналиш экранидаги бўлим).
class FamilyGroup {
  const FamilyGroup(this.id, this.people);
  final String id;
  final List<FamilyRow> people;
}

class FamilyView {
  const FamilyView({
    required this.fp,
    required this.componentId,
    required this.selfId,
    required this.rows,
    this.stale = false,
    this.selfMissing = false,
  });

  final String fp;
  final String componentId;
  final String selfId;
  final List<FamilyRow> rows;
  final bool stale;
  final bool selfMissing;

  static const empty = FamilyView(fp: '', componentId: '', selfId: '', rows: []);

  factory FamilyView.fromMap(Map m) => FamilyView(
        fp: _s(m['fp']),
        componentId: _s(m['componentId']),
        selfId: _s(m['selfId']),
        rows: [
          if (m['rows'] is List)
            for (final r in m['rows'] as List)
              if (r is Map && _s(r['id']).isNotEmpty) FamilyRow.fromMap(r),
        ],
        stale: _b(m['stale']),
        selfMissing: _b(m['selfMissing']),
      );

  Map<String, dynamic> toMap() => {
        'fp': fp,
        'componentId': componentId,
        'selfId': selfId,
        'rows': [for (final r in rows) r.toMap()],
        if (selfMissing) 'selfMissing': true,
      };

  FamilyRow? get self {
    for (final r in rows) {
      if (r.isSelf) return r;
    }
    return null;
  }

  FamilyRow? byId(String id) {
    for (final r in rows) {
      if (r.id == id) return r;
    }
    return null;
  }

  /// Кўринадиган қариндошлар («Мен»сиз, placeholder'сиз — §22б, §22-17).
  List<FamilyRow> get people => [for (final r in rows) if (r.visible && !r.isSelf) r];

  /// Йўналишдаги одамлар (`alsoMother` — ота ва она бир — «Она томон»да ҳам).
  List<FamilyRow> bySide(String side) =>
      [for (final r in people) if (r.side == side || (side == 'mother' && r.alsoMother)) r];

  /// Йўналиш гуруҳлари §6 тартибида; бўш гуруҳ ЙЎҚ (§22б). Шерик (`pairId`) қатори шеригидан кейин.
  List<FamilyGroup> groupsOf(String side) {
    final list = bySide(side);
    final order = kFamilyGroupOrder[side] ?? const <String>[];
    final ids = <String>[...order, for (final r in list) if (!order.contains(r.group)) r.group];
    final out = <FamilyGroup>[];
    for (final g in {...ids}) {
      final members = [for (final r in list) if (r.group == g) r];
      if (members.isEmpty) continue;
      out.add(FamilyGroup(g, _withPartners(members)));
    }
    return out;
  }

  static List<FamilyRow> _withPartners(List<FamilyRow> members) {
    final ids = {for (final r in members) r.id};
    final partners = <String, List<FamilyRow>>{};
    final main = <FamilyRow>[];
    for (final r in members) {
      if (r.pairId.isNotEmpty && ids.contains(r.pairId)) {
        (partners[r.pairId] ??= []).add(r);
      } else {
        main.add(r);
      }
    }
    return [for (final r in main) ...[r, ...?partners[r.id]]];
  }

  /// [code]лардан бирига тегишли кўринадиган одамлар (қўшиш экранидаги «кимнинг …?» танлови учун).
  List<FamilyRow> withCodes(Set<String> codes) => [for (final r in people) if (codes.contains(r.code)) r];

  /// Кўринадиган қатор (placeholder/hidden — null). «Мен» ҳам.
  FamilyRow? visibleById(String id) {
    if (id.isEmpty) return null;
    final r = byId(id);
    return r != null && r.visible ? r : null;
  }

  /// Ота-онаси (кўринадиганлари; ота биринчи).
  List<FamilyRow> parentsOf(FamilyRow p) =>
      [for (final id in [p.fatherId, p.motherId]) if (visibleById(id) case final r?) r];

  /// Ҳозирги турмуш ўртоғи (кўринадиган).
  FamilyRow? spouseOf(FamilyRow p) => visibleById(p.spouseId);

  /// Фарзандлари (кўринадиганлари; сервер тартибида).
  List<FamilyRow> childrenOf(FamilyRow p) => [
        for (final r in rows)
          if (r.visible && r.id != p.id && (r.fatherId == p.id || r.motherId == p.id)) r,
      ];

  /// Ака-ука/опа-сингиллари: камида битта ота ёки она умумий (placeholder ота-она ҳам — сервер шундай боғлайди).
  List<FamilyRow> siblingsOf(FamilyRow p) {
    bool shares(FamilyRow r) =>
        (p.fatherId.isNotEmpty && r.fatherId == p.fatherId) || (p.motherId.isNotEmpty && r.motherId == p.motherId);
    return [for (final r in rows) if (r.visible && r.id != p.id && shares(r)) r];
  }
}
