import '../../business_map/domain/business.dart';
import '../../business_map/domain/business_category.dart';
import '../../business_map/domain/business_subtypes.dart';
import '../../business_map/domain/business_type_profile.dart';

/// «Ишлаб чиқарувчи завод/фабрикалар» (эга 2026-11-28): завод = `businesses/{id}` (category `manufacturing`).
///
/// Сервер майдонлари (`functions/factories.js`, client-write ЁПИҚ):
/// `factory {sellWholesale, showVideos, publishVacancies, avaSupplierReady}` — эганинг ЎЗ танлови;
/// `producerVerification.status` — `pending` | `approved` | `rejected` («Тасдиқланган ишлаб чиқарувчи»).
class FactoryOptions {
  const FactoryOptions({
    this.sellWholesale = false,
    this.showVideos = false,
    this.publishVacancies = false,
    this.avaSupplierReady = false,
  });

  static const none = FactoryOptions();

  final bool sellWholesale;
  final bool showVideos;
  final bool publishVacancies;

  /// «AVA'га таъминотчи бўлишга тайёрман» — фақат белги (админ кўради), буюртма мантиғи йўқ.
  final bool avaSupplierReady;

  /// Эски/бузуқ ҳужжат — ҳаммаси ўчиқ.
  factory FactoryOptions.fromMap(Object? raw) {
    if (raw is! Map) return none;
    return FactoryOptions(
      sellWholesale: raw['sellWholesale'] == true,
      showVideos: raw['showVideos'] == true,
      publishVacancies: raw['publishVacancies'] == true,
      avaSupplierReady: raw['avaSupplierReady'] == true,
    );
  }

  /// `setMyFactoryOptions` майдонлари (4 та bool — сервер шарт қилади).
  Map<String, bool> toCallable() => {
        'sellWholesale': sellWholesale,
        'showVideos': showVideos,
        'publishVacancies': publishVacancies,
        'avaSupplierReady': avaSupplierReady,
      };

  FactoryOptions copyWith({bool? sellWholesale, bool? showVideos, bool? publishVacancies, bool? avaSupplierReady}) =>
      FactoryOptions(
        sellWholesale: sellWholesale ?? this.sellWholesale,
        showVideos: showVideos ?? this.showVideos,
        publishVacancies: publishVacancies ?? this.publishVacancies,
        avaSupplierReady: avaSupplierReady ?? this.avaSupplierReady,
      );

  @override
  bool operator ==(Object other) =>
      other is FactoryOptions &&
      other.sellWholesale == sellWholesale &&
      other.showVideos == showVideos &&
      other.publishVacancies == publishVacancies &&
      other.avaSupplierReady == avaSupplierReady;

  @override
  int get hashCode => Object.hash(sellWholesale, showVideos, publishVacancies, avaSupplierReady);
}

/// Тасдиқ ҳолатлари (сервер `VERIFY_STATUSES`).
abstract final class ProducerStatus {
  static const none = '';
  static const pending = 'pending';
  static const approved = 'approved';
  static const rejected = 'rejected';

  static String fromMap(Object? raw) {
    final s = raw is Map ? raw['status'] : null;
    return s == pending || s == approved || s == rejected ? s as String : none;
  }
}

/// Объект завод саналадими: `manufacturing` тури, блокланмаган.
bool isFactoryBusiness(Business b) => b.category == BusinessCategory.manufacturing && !b.isBlocked;

/// Рўйхат филтри чиплари (эга 2026-11-29: «завод / фабрика / цех / ҳунармандчилик»). Аниқроқ тур → гуруҳ мослиги
/// **PROPOSED** (эга тасдиқлагунча, 47-банд). Тур бўш ёки эганинг ўз матни — фақат «Ҳаммаси»да кўринади.
enum FactoryKind {
  zavod('factory_kind_zavod'),
  fabrika('factory_kind_fabrika'),
  sex('factory_kind_sex'),
  craft('factory_kind_craft');

  const FactoryKind(this.labelKey);
  final String labelKey;
}

/// `BusinessSubtypes.data[manufacturing]` даги uz_Cyrl ном → гуруҳ (PROPOSED).
const Map<String, FactoryKind> kFactoryKindBySubtype = {
  'Сутни қайта ишлаш': FactoryKind.zavod,
  'Пишлоқ ва қатиқ': FactoryKind.zavod,
  'Ёғ ишлаб чиқариш': FactoryKind.zavod,
  'Гўштни қайта ишлаш': FactoryKind.zavod,
  'Колбаса': FactoryKind.zavod,
  'Ичимликлар': FactoryKind.zavod,
  'Консерва': FactoryKind.zavod,
  'Тегирмон': FactoryKind.zavod,
  'Ун ва ем': FactoryKind.zavod,
  'Пластмасса маҳсулотлари': FactoryKind.zavod,
  'Қоғоз-қадоқ': FactoryKind.zavod,
  'Қандолатчилик': FactoryKind.fabrika,
  'Тикувчилик': FactoryKind.fabrika,
  'Трикотаж': FactoryKind.fabrika,
  'Тўқимачилик': FactoryKind.fabrika,
  'Мебель': FactoryKind.fabrika,
  'Мебель ишлаб чиқариш': FactoryKind.fabrika,
  'Нонвойхона': FactoryKind.sex,
  'Торт ва ширинлик': FactoryKind.sex,
  'Ярим тайёр озиқ-овқат': FactoryKind.sex,
  'Эшик-дераза': FactoryKind.sex,
  'Алюминий ва пластик конструкциялар': FactoryKind.sex,
  'Металл буюмлар': FactoryKind.sex,
  'Пайвандлаш': FactoryKind.sex,
  'Ёғочсозлик': FactoryKind.sex,
  'Полиграфия': FactoryKind.sex,
  'Гилам тўқиш': FactoryKind.craft,
  'Темирчилик': FactoryKind.craft,
  'Сувенирлар': FactoryKind.craft,
  'Кулолчилик': FactoryKind.craft,
  'Заргарлик': FactoryKind.craft,
  'Миллий ҳунармандчилик': FactoryKind.craft,
};

/// Объект гуруҳи (аниқроқ тур исталган тил/ёзувда); номаълум — `null`.
FactoryKind? factoryKindOf(Business b) =>
    kFactoryKindBySubtype[BusinessTypeProfile.canonicalSubtype(BusinessCategory.manufacturing, b.subtype)];

/// Рўйхат тартиби (соф): тасдиқланганлар олдинда, кейин янгилари.
int compareFactories(Business a, Business b) {
  final va = a.producerStatus == ProducerStatus.approved ? 0 : 1;
  final vb = b.producerStatus == ProducerStatus.approved ? 0 : 1;
  if (va != vb) return va - vb;
  return (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0));
}

/// Қидирув + гуруҳ филтри (соф; рўйхат экрани). [query] — ном, аниқроқ тур ёки тавсифда (регистр/ёзувдан мустақил).
List<Business> filterFactories(Iterable<Business> all, {String query = '', FactoryKind? kind}) {
  final q = BusinessSubtypes.norm(query);
  return [
    for (final b in all)
      if ((kind == null || factoryKindOf(b) == kind) &&
          (q.isEmpty ||
              BusinessSubtypes.norm(b.name).contains(q) ||
              BusinessSubtypes.norm(b.subtype).contains(q) ||
              BusinessSubtypes.norm(b.description).contains(q)))
        b,
  ];
}

/// «Тасдиқланган ишлаб чиқарувчи» нишони кўринадими.
bool showsVerifiedProducerBadge(Business b) => isFactoryBusiness(b) && b.producerStatus == ProducerStatus.approved;
