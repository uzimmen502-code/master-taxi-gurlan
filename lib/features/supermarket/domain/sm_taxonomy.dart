/// «AVA Супермаркет» таксономияси — `taxonomy/supermarket` ҳужжатининг клиент модели
/// (1-босқич, эга 2026-11-20). Клиент фақат ўқийди; ёзувчи — `adminSetSupermarketTaxonomy` (сервер).
///
/// Шакл (сервер шартномаси): `{version, categories:[{id, order, icon, names{uz_Cyrl,uz_Latn,ru},
/// groups:[{id, order, names, unit kg|l|piece|pack|bunch, step, weighed, synonyms[]}]}]}`.
/// Бузилган/номаълум ёзув ташланади (crash эмас).
library;

import '../../markets/domain/market_taxonomy.dart' show localizedName;
import 'sm_qty.dart';
import 'sm_units.dart';

export '../../markets/domain/market_taxonomy.dart' show localizedName;
// Шартномадаги бирликлар — sm_units.dart (ягона манба: functions/supermarket_units.json). Номаълум бирлик — гуруҳ ташланади.
export 'sm_units.dart' show kSmUnits, kSmUnitIds, kSmUnitLabels, smKnownUnit, smUnitText;

Map<String, String> smNames(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, String>{};
  raw.forEach((k, v) {
    if (k is String && v is String && v.trim().isNotEmpty) out[k] = v.trim();
  });
  return out;
}

String _str(Object? v) => v is String ? v.trim() : '';
int _int(Object? v, [int d = 0]) => v is num ? v.toInt() : d;

/// Гуруҳ хусусияти таърифи (эга 2026-12-01, 4-қадам; сервер `attrs`): ҳамкор формаси ва таклиф саҳифаси шундан.
class SmGroupAttr {
  const SmGroupAttr({
    required this.key,
    required this.names,
    required this.type,
    this.required = false,
    this.options = const [],
    this.unit = '',
  });

  final String key;
  final Map<String, String> names;

  /// `text` | `select` | `number` | `date`.
  final String type;
  final bool required;
  final List<({String id, Map<String, String> names})> options;
  final String unit;

  String name(String lang) => localizedName(names, lang, fallback: key);

  static const types = ['text', 'select', 'number', 'date'];

  static SmGroupAttr? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final key = _str(raw['key']);
    final type = _str(raw['type']);
    if (key.isEmpty || !types.contains(type)) return null;
    final opts = <({String id, Map<String, String> names})>[
      if (raw['options'] is List)
        for (final o in raw['options'] as List)
          if (o is Map && _str(o['id']).isNotEmpty) (id: _str(o['id']), names: smNames(o['names'])),
    ];
    if (type == 'select' && opts.length < 2) return null;
    return SmGroupAttr(key: key, names: smNames(raw['names']), type: type, required: raw['required'] == true, options: opts, unit: _str(raw['unit']));
  }

  /// Харидорга кўрсатиладиган қиймат: select — вариант номи, сон — бирлиги билан, сана — `dd.MM.yyyy`; бўш — ''.
  String display(Object? value, String lang) {
    if (value == null || (value is String && value.trim().isEmpty)) return '';
    switch (type) {
      case 'select':
        for (final o in options) {
          if (o.id == value) return localizedName(o.names, lang, fallback: o.id);
        }
        return '';
      case 'number':
        final n = value is num ? value : num.tryParse('$value'.replaceAll(',', '.'));
        if (n == null) return '';
        final t = n == n.roundToDouble() ? '${n.toInt()}' : '$n'.replaceAll('.', ',');
        return unit.isEmpty ? t : '$t $unit';
      case 'date':
        final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch('$value');
        return m == null ? '' : '${m[3]}.${m[2]}.${m[1]}';
      default:
        return '$value'.trim();
    }
  }
}

class SmGroup {
  const SmGroup({
    required this.id,
    required this.categoryId,
    required this.order,
    required this.names,
    required this.unit,
    required this.stepMilli,
    required this.weighed,
    this.synonyms = const [],
    this.pairs = const [],
    this.imageUrl = '',
    this.imageV = 0,
    this.attrs = const [],
    this.varieties = const [],
  });

  /// Гуруҳ расми қисқа шаклда (эга 2026-12-22, сервер `imageV`, ихтиёрий): юклаш вақти (ms); 0 — йўқ.
  /// Файл — [smGroupImagePath]; URL — [imageSrc]. Тўлиқ [imageUrl] (эски шакл) бўлса — у устун.
  final int imageV;

  /// Плитка расми ҳаволаси: [imageUrl] ёки [imageV] дан ([bucket] — Firebase Storage bucket); йўқ — ''.
  String imageSrc(String bucket) => smGroupImageUrl(groupId: id, imageUrl: imageUrl, imageV: imageV, bucket: bucket);

  /// Сотувчи формасидаги тайёр навлар (эга 2026-12-02, сервер `varieties`, ихтиёрий; масалан гуруч: Кенжа, Нукус).
  /// Админ бошқармайди; харидорга фақат таклифлардаги навлар кўринади.
  final List<SmVarietyRef> varieties;

  /// Гуруҳ хусусиятлари таърифи (эга 2026-12-01; бўш — хусусиятсиз гуруҳ).
  final List<SmGroupAttr> attrs;

  /// Плитка расми (эга 2026-12-01, сервер `imageUrl`, ихтиёрий); бўш — таклиф расми.
  final String imageUrl;

  /// «Буни ҳам қўшасизми?» учун жуфт гуруҳлар (2-босқич шартномаси, ихтиёрий; эски ҳужжатда йўқ).
  final List<String> pairs;

  final String id;
  final String categoryId;
  final int order;
  final Map<String, String> names;
  final String unit;

  /// Қадам минг улушда (0.5 кг → 500). Пул эмас — фақат миқдор.
  final int stepMilli;
  final bool weighed;
  final List<String> synonyms;

  String name(String lang) => localizedName(names, lang, fallback: id);

  static SmGroup? fromMap(Object? raw, String categoryId) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    final unit = _str(raw['unit']);
    if (id.isEmpty || !kSmUnits.contains(unit)) return null;
    final step = raw['step'] is num ? smToMilli(raw['step'] as num) : 1000;
    return SmGroup(
      id: id,
      categoryId: categoryId,
      order: _int(raw['order']),
      names: smNames(raw['names']),
      unit: unit,
      stepMilli: step > 0 ? step : 1000,
      weighed: raw['weighed'] == true,
      synonyms: [
        if (raw['synonyms'] is List)
          for (final s in raw['synonyms'] as List)
            if (s is String && s.trim().isNotEmpty) s.trim(),
      ],
      pairs: [
        if (raw['pairs'] is List)
          for (final p in (raw['pairs'] as List).toSet())
            if (p is String && p.trim().isNotEmpty && p.trim() != id) p.trim(),
      ],
      imageUrl: _str(raw['imageUrl']),
      imageV: raw['imageV'] is num && (raw['imageV'] as num) > 0 ? (raw['imageV'] as num).toInt() : 0,
      attrs: [
        if (raw['attrs'] is List) ...(raw['attrs'] as List).map(SmGroupAttr.fromMap).whereType<SmGroupAttr>(),
      ],
      varieties: [
        if (raw['varieties'] is List)
          for (final v in raw['varieties'] as List)
            if (v is Map && _str(v['id']).isNotEmpty && smNames(v['names']).isNotEmpty) (id: _str(v['id']), names: smNames(v['names'])),
      ],
    );
  }
}

/// Гуруҳ расми файли номи (эга 2026-12-22) — `platform_images/` ичида; сервер `GROUP_KEYS` `imageV` изоҳи билан бир хил.
String smGroupImageDocId(String groupId, int v) => 'sm_grp_${groupId}_$v';

/// Гуруҳ расми Storage йўли: `platform_images/sm_grp_{groupId}_{imageV}.jpg` (доим JPEG).
String smGroupImagePath(String groupId, int v) => 'platform_images/${smGroupImageDocId(groupId, v)}.jpg';

/// Token'сиз оммавий ҳавола — storage.rules `platform_images`: `allow read: if true`.
String smStorageMediaUrl(String bucket, String path) =>
    'https://firebasestorage.googleapis.com/v0/b/$bucket/o/${Uri.encodeComponent(path)}?alt=media';

/// Гуруҳ расми ҳаволаси: тўлиқ [imageUrl] (эски шакл) устун; акс ҳолда [imageV] > 0 ва [bucket] бор — ясалади; йўқ — ''.
String smGroupImageUrl({required String groupId, String imageUrl = '', int imageV = 0, required String bucket}) {
  if (imageUrl.trim().isNotEmpty) return imageUrl.trim();
  if (imageV <= 0 || bucket.trim().isEmpty || groupId.isEmpty) return '';
  return smStorageMediaUrl(bucket.trim(), smGroupImagePath(groupId, imageV));
}

/// Нав: id + 3 тилдаги номлар (таклиф `smVariety` шакли).
typedef SmVarietyRef = ({String id, Map<String, String> names});

class SmCategory {
  const SmCategory({
    required this.id,
    required this.order,
    required this.icon,
    required this.names,
    required this.groups,
    this.mixed = false,
    this.imageUrl = '',
  });

  /// Аралаш категория плиткаси расми (эга 2026-12-01, ихтиёрий).
  final String imageUrl;

  /// Эга 2026-12-01: харидорга категория ичидаги барча гуруҳ таклифлари битта аралаш рўйхатда (гуруҳ чиплари билан);
  /// ҳамкор барибир аниқ гуруҳни танлайди. Сервер `mixed` (ихтиёрий).
  final bool mixed;

  final String id;
  final int order;

  /// Сервердаги иконка калити (`icon`); клиент уни [smCategoryIcon] орқали чизади.
  final String icon;
  final Map<String, String> names;
  final List<SmGroup> groups;

  String name(String lang) => localizedName(names, lang, fallback: id);

  static SmCategory? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    if (id.isEmpty) return null;
    final groups = <SmGroup>[
      if (raw['groups'] is List)
        ...(raw['groups'] as List).map((g) => SmGroup.fromMap(g, id)).whereType<SmGroup>(),
    ]..sort((a, b) => a.order.compareTo(b.order));
    return SmCategory(
      id: id,
      order: _int(raw['order']),
      icon: _str(raw['icon']),
      names: smNames(raw['names']),
      groups: List.unmodifiable(groups),
      mixed: raw['mixed'] == true,
      imageUrl: _str(raw['imageUrl']),
    );
  }
}

/// Йўналиш (эга 2026-12-01): категориялардан юқори даража — бош экрандаги 6 та плитка. Сервер шакли
/// (ихтиёрий, PROPOSED): `departments:[{id, order, icon, names, imageUrl, categoryIds[]}]`. Категорияси йўқ
/// йўналиш — «Тез орада».
class SmDepartment {
  const SmDepartment({
    required this.id,
    required this.order,
    required this.categoryIds,
    this.names = const {},
    this.icon = '',
    this.imageUrl = '',
  });

  final String id;
  final int order;
  final Map<String, String> names;
  final String icon;
  final String imageUrl;
  final List<String> categoryIds;

  bool get isOpen => categoryIds.isNotEmpty;

  /// Сервер шакли (`adminSetSupermarketDepartments`): бўш icon/imageUrl юборилмайди.
  Map<String, dynamic> toMap() => {
        'id': id,
        'order': order,
        'names': names,
        if (icon.isNotEmpty) 'icon': icon,
        if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
        'categoryIds': categoryIds,
      };

  SmDepartment copyWith({int? order, Map<String, String>? names, String? imageUrl, List<String>? categoryIds}) => SmDepartment(
        id: id,
        order: order ?? this.order,
        names: names ?? this.names,
        icon: icon,
        imageUrl: imageUrl ?? this.imageUrl,
        categoryIds: categoryIds ?? this.categoryIds,
      );

  static SmDepartment? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    if (id.isEmpty) return null;
    return SmDepartment(
      id: id,
      order: _int(raw['order']),
      names: smNames(raw['names']),
      icon: _str(raw['icon']),
      imageUrl: _str(raw['imageUrl']),
      categoryIds: [
        if (raw['categoryIds'] is List)
          for (final c in (raw['categoryIds'] as List).toSet())
            if (c is String && c.trim().isNotEmpty) c.trim(),
      ],
    );
  }
}

/// Сервер `departments` бермаса — эга 2026-12-01 рўйхати (Б вариант, CONFIRMED): озиқ-овқат бўлмаган категориялар
/// [kSmDefaultNonFoodCategories] бўйича; «Озиқ-овқат» = қолган барча категориялар; категорияси йўқ йўналиш — «Тез орада».
/// Номлар — lang `sm_dept_<id>`. Админ «Йўналишлар» табида сақлагач — сервер рўйхати ишлатилади.
const kSmDepartmentIds = [kSmFoodDepartmentId, 'household_chem', 'hygiene_kids', 'home_goods', 'perfume'];
const kSmFoodDepartmentId = 'food';
const kSmHouseholdCategoryId = 'household';
const kSmDefaultNonFoodCategories = <String, List<String>>{
  'hygiene_kids': ['personal_hygiene', 'baby_care'],
  'household_chem': ['laundry_care', 'home_cleaning'],
  'home_goods': [
    kSmHouseholdCategoryId,
    'paper_disposable',
    'cookware',
    'kitchen_tools',
    'household_goods',
    'home_textile',
    'small_appliances',
  ],
};

/// Эга 2026-12-13 (2b): бозор → Супермаркет йўналиши — ЯГОНА манба. Деҳқон ва Гўшт — «Озиқ-овқат» (эга: «тўғри»).
/// Маиший техника — «Майда маиший техника» категорияси турган йўналиш (эга: «текшир аниқла» → prod таксономия v9,
/// 2026-12-07: `home_goods` «Уй-рўзғор буюмлари»); id эмас, категория орқали — админ кўчирса ҳам тўғри қолади.
/// Бозордаги катта техника (музлаткич, кир ювиш машинаси…) Супермаркетда йўқ — шаклда «Бозор шаклида қўшиш» йўли бор.
const kSmMarketDirections = <String, ({String? departmentId, String? categoryId})>{
  'farm': (departmentId: kSmFoodDepartmentId, categoryId: null),
  'meat': (departmentId: kSmFoodDepartmentId, categoryId: null),
  'appliances': (departmentId: null, categoryId: 'small_appliances'),
};

class SmTaxonomy {
  SmTaxonomy({required this.version, required List<SmCategory> categories, List<SmDepartment> departments = const []})
      : categories = List.unmodifiable(categories),
        _serverDepartments = List.unmodifiable(departments),
        _groups = {
          for (final c in categories)
            for (final g in c.groups) g.id: g,
        };

  static final empty = SmTaxonomy(version: 0, categories: const []);

  final int version;
  final List<SmCategory> categories;
  final List<SmDepartment> _serverDepartments;
  final Map<String, SmGroup> _groups;

  /// Бош экран йўналишлари: серверники (бўлса) ёки сукут рўйхат. Мавжуд бўлмаган категория id'лари ташланади.
  List<SmDepartment> get departments {
    final known = {for (final c in categories) c.id};
    if (_serverDepartments.isNotEmpty) {
      return [
        for (final d in _serverDepartments)
          SmDepartment(
            id: d.id,
            order: d.order,
            names: d.names,
            icon: d.icon,
            imageUrl: d.imageUrl,
            categoryIds: [for (final id in d.categoryIds) if (known.contains(id)) id],
          ),
      ];
    }
    final nonFood = {for (final ids in kSmDefaultNonFoodCategories.values) ...ids};
    return [
      for (final (i, id) in kSmDepartmentIds.indexed)
        SmDepartment(
          id: id,
          order: i,
          icon: id,
          categoryIds: id == 'food'
              ? [for (final c in categories) if (!nonFood.contains(c.id)) c.id]
              : [
                  for (final c in categories)
                    if ((kSmDefaultNonFoodCategories[id] ?? const <String>[]).contains(c.id)) c.id,
                ],
        ),
    ];
  }

  /// Йўналишнинг категориялари (таксономия тартибида).
  List<SmCategory> categoriesOf(SmDepartment d) {
    final ids = d.categoryIds.toSet();
    return [for (final c in categories) if (ids.contains(c.id)) c];
  }

  /// Эга 2026-12-02 («қайта бўлма, аралашиб турсин»): йўналишнинг БАРЧА категориялари аралаш бўлса — йўналиш
  /// очилганда категория плиткалари йўқ, барча гуруҳлар битта аралаш рўйхатда (виртуал категория `dept_<id>`).
  /// Аралаш бўлмаган категорияси бор йўналиш (Озиқ-овқат) — `null`.
  SmCategory? departmentMixed(SmDepartment d) {
    final cats = categoriesOf(d);
    if (cats.isEmpty || cats.any((c) => !c.mixed)) return null;
    return SmCategory(
      id: 'dept_${d.id}',
      order: d.order,
      icon: d.icon,
      names: d.names,
      imageUrl: d.imageUrl,
      mixed: true,
      groups: List.unmodifiable([for (final c in cats) ...c.groups]),
    );
  }

  /// Гуруҳ «Озиқ-овқат» йўналишидами (эга 2026-12-02): озиқ-овқатда «нав», бошқа йўналишларда «тур» (кир ювиш
  /// кукунига «нав» тўғри келмайди). Гуруҳ ёки йўналиш топилмаса — `true` (эски матн).
  bool isFoodGroup(String groupId) {
    final catId = _groups[groupId]?.categoryId;
    if (catId == null) return true;
    for (final d in departments) {
      if (d.categoryIds.contains(catId)) return d.id == kSmFoodDepartmentId;
    }
    return true;
  }

  /// Ҳамкор шу категорияга маҳсулот қўя оладими (эга 2026-12-03): сервер `directionAllowed` нусхаси — фақат СЕРВЕР
  /// йўналишлари бўйича; категорияси ҳеч бир йўналишда бўлмаса — чекланмайди. [directions] `null` — чекланмайди.
  bool partnerCategoryAllowed(String categoryId, List<String>? directions) {
    if (directions == null) return true;
    for (final d in _serverDepartments) {
      if (d.categoryIds.contains(categoryId)) return directions.contains(d.id);
    }
    return true;
  }

  /// Бозорнинг Супермаркет йўналиши ([kSmMarketDirections]) ёки `null` (бозор рўйхатда йўқ, йўналиш/категория
  /// таксономияда йўқ). Категория орқали берилганда — шу категория турган йўналиш (админ кўчирса — янгиси).
  String? departmentForMarket(String market) {
    final m = kSmMarketDirections[market];
    if (m == null) return null;
    for (final d in departments) {
      if (m.departmentId != null ? d.id == m.departmentId : d.categoryIds.contains(m.categoryId)) return d.id;
    }
    return null;
  }

  SmGroup? group(String id) => _groups[id];

  SmCategory? category(String id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// [SmTaxonomy.fromMap] ўқийдиган юқори майдонлар (2-тўлқин: диск нусхаси ва isolate'га фақат шулар).
  static const fields = <String>['version', 'categories', 'departments'];

  factory SmTaxonomy.fromMap(Map<String, dynamic>? raw) {
    if (raw == null) return empty;
    final cats = <SmCategory>[
      if (raw['categories'] is List)
        ...(raw['categories'] as List).map(SmCategory.fromMap).whereType<SmCategory>(),
    ]..sort((a, b) => a.order.compareTo(b.order));
    final deps = <SmDepartment>[
      if (raw['departments'] is List)
        ...(raw['departments'] as List).map(SmDepartment.fromMap).whereType<SmDepartment>(),
    ]..sort((a, b) => a.order.compareTo(b.order));
    return SmTaxonomy(version: _int(raw['version']), categories: cats, departments: deps);
  }
}
