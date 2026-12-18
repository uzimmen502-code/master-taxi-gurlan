/// Ilovadagi barcha mumkin bo'lgan modul ID'lari (fallback va admin ro'yxati uchun).
/// Home xizmatlar grididagi xizmatlar bilan sinxron.
const List<String> kKnownModuleIds = [
  'local_taxi',
  'intercity',
  'marshrut',
  // Yuk birjasi — 2026-09 dan ikki alohida modul (eski yagona `yuk_birja`
  // migratsiyasi yakunlangan, config'da alohida sozlanadi).
  'yuk_local',
  'yuk_intercity',
  'courier',
  // «Овқат» (`food`) ва эски «AVA дўкони» (`platform_store`) калитлари ЎЧИРИЛДИ (эга, 2026-10-20): модуллар
  // олиб ташланган. Ўрнатилган эски APK'лар бу калитни серверда ўқиса — рўйхатда йўқ калит «яширин» ҳисобланади
  // (`ServiceConfigHolder.statusOf`: enforce=true да fallback hidden, enforce=false да созланмаган = hidden).
  'jobs',
  'cheap_products_home',
  'bread',
  'carpet_wash',
  'circles',
  'dating',
  'milk',
  'tire',
  'car_wash',
  'oil_change',
  'tv_market',
  'chatgpt',
  'ev_charging',
  'pay_click',
  'pay_payme',
  'pay_paynet',
  'wholesale_market',
  // Хитой бозори — улгуржи билан битта коллекция, лекин алоҳида
  // бўлим. Аввал `wholesale_market` дарвозасига боғланган эди, шунинг
  // учун админ панелда уни мустақил ёқиб/ўчириб бўлмасди.
  'china_market',
  // «Кўчмас мулк Кластери» — 1-босқич (лента + харита + бепул ОДДИЙ эълон).
  'realty',
  // AVA Logistics (Relay) — посилка жўнатиш: ORDER → SHIPMENT → LEG.
  // Admin «Ҳудудлар ва хизматлар»да ёқилмагунча яширин (runtime gate).
  'logistics',
  // «Кафе-Ресторан» (D-REST-6, 2026-10-08): кўп ресторанли таом буюртмаси.
  // Эски `food` (AVA'нинг ўз менюси) ўрнига — у §13 тартибида ўчирилади;
  // янги ID — эски туман конфиглари (`food: enabled`) билан аралашмаслик учун.
  'restaurants',
  // «Уста чақириш» — бош саҳифа қидирувидан хизмат талаби (intent карточкаси
  // → сўров формаси). Плитка ЭМАС, фақат дарвоза: admin «Ҳудудлар ва
  // хизматлар»да ёқилмагунча яширин (OFF), туман бўйича пилот мумкин
  // (эга қарори 2026-10-03; ёқиш — 42-банд: OFF → PILOT → PUBLIC).
  'demand_intent',
  // «Бизнес харитаси» (2026-10-23, ega): тадбиркорлик объектларининг умумий харитаси. Плитка ЭМАС —
  // бош саҳифа бўлими ва «＋ Менинг бизнесим» кирувчи нуқтаси; admin «Ҳудудлар ва хизматлар»да
  // ёқилмагунча яширин (42-банд: OFF → пилот туман → ҳамма).
  'business_map',
  // «Бозорлар» (эга, 2026-11-15): 4 та алоҳида бозор модули — маълумот
  // `tv_shop_items` (`market` = livestock/auto/meat/farm; `taxonomy/markets`
  // даги `moduleId` билан бир хил), admin «Ҳудудлар ва хизматлар»да туман бўйича
  // ёқилади. Бош саҳифа плиткаси ҲОЗИРЧА ЙЎҚ (кейинги босқич), фақат дарвоза.
  'livestock_market',
  'auto_market',
  'meat_market',
  'farm_market',
  // Эга 2026-11-16: яна 2 та алоҳида бозор (таксономия v2: electronics/appliances).
  'electronics_market',
  'appliances_market',
  // «Тилла бозори» (эга 2026-12-18): тилла тақинчоқлар — маълумот `tv_shop_items` (`market` = gold). admin
  // «Ҳудудлар ва хизматлар»да ёқилмагунча ЯШИРИН ([kModulesOpenWhenUnset]да ЙЎҚ; 42-банд: OFF → пилот → ҳамма).
  'gold_market',
  // «AVA Супермаркет» (эга 2026-11-20): AVA товарлари (platform_products) — категория/гуруҳ/таклиф,
  // ҳамён тўлови. Бош саҳифа «Бозорлар» блоки тепасида; модул ёқилган ВА getSupermarketAccess
  // allowed бўлса кўринади (сервер: туман, босқич, синовчилар).
  'supermarket',
  // «Ўқув марказлари ва репетиторлар» (эга 2026-11-28): бош саҳифа «Эълон ва хизматлар» карточкаси,
  // «＋» ва Кабинет. Ёқиш/ўчириш — админ «Ҳудудлар ва хизматлар» (эга: дарҳол PUBLIC).
  'tutors',
  // «Автомобил суғуртаси» (эга 2026-12-06: «Суғурта»ни ҳам шу рўйхатдан бошқариш): бош саҳифа «Эълон ва хизматлар»
  // карточкаси. Кўриниш = сервер босқичи (`insurance_config/main.stage`, rollout) ВА шу модул ҳудудда очиқ.
  // Созлама йўқ бўлса — ОЧИҚ ([kModulesOpenWhenUnset]): бугунги ҳолат (фақат босқич) ўзгармайди.
  // Сервер ID'си: functions/car_insurance.js `MODULE`.
  'car_insurance',
  // «AI пуфакча» (эга 2026-12-13): илова устидаги робот-ёрдамчи. Плитка ЭМАС, фақат дарвоза: admin «Ҳудудлар ва
  // хизматлар»да ёқилмагунча ЯШИРИН (42-банд: OFF → пилот туман → ҳамма). Сервер ўзгармайди — фақат кириш нуқтаси.
  'ai_bubble',
  // «Поезд чипталари» (эга 2026-12-14): бош саҳифа «Эълон ва хизматлар» карточкаси — «Ўзбекистон темир йўллари»нинг
  // расмий чипта иловасини очади (бўлмаса — Play / App Store / расмий сайт). AVA чипта сотмайди, фақат йўналтиради.
  // admin «Ҳудудлар ва хизматлар»да ёқилмагунча ЯШИРИН ([kModulesOpenWhenUnset]да ЙЎҚ). Сервер ўзгармайди.
  'railway_tickets',
  // «Авиа билетлар» (эга 2026-12-14): «Поезд чипталари»дан кейинги карточка — авиакомпаниялар рўйхати, ҳар бири ўз
  // РАСМИЙ сайтига (воситачиларсиз). AVA чипта сотмайди. admin ёқмагунча ЯШИРИН ([kModulesOpenWhenUnset]да ЙЎҚ).
  'air_tickets',
];

/// Модул ID олгунча ЎЗ дарвозаси (сервер босқичи) билан ишлаб келган йўналишлар (эга 2026-12-06: «Суғурта»).
/// Созлама ҲЕЧ ҚАЙСИ қатламда (Global / туман / МФЙ) бўлмаса — `enabled` (бугунги ҳолат сақланади), бошқа модуллардаги
/// «янги APK модули default OFF» қоидаси ўрнига. Созлама қўйилгач — оддий модул каби. Сервер нусхаси:
/// `functions/module_gate.js` `openWhenUnset` (functions/car_insurance.js чақиради).
const Set<String> kModulesOpenWhenUnset = {'car_insurance'};

/// Модул ҳеч қайси қатламда йўқ бўлгандаги ҳолат: [kModulesOpenWhenUnset] — `enabled`, қолгани — `hidden`.
ModuleStatus unsetModuleStatus(String moduleId) =>
    kModulesOpenWhenUnset.contains(moduleId) ? ModuleStatus.enabled : ModuleStatus.hidden;

/// Modul mavjudlik holati — Home ekran dinamik qurishi uchun.
enum ModuleStatus {
  /// Ko'rinadi va ochiladi. Admin panelda — «Очиқ».
  enabled,

  /// Ko'rinadi, bosilmaydi. Admin panelda — «Ҳамкорлик»: bu yo'nalishda
  /// hamkor qidiryapmiz (xabar: `home_coming_soon`).
  comingSoon,

  /// Ko'rinadi, bosilmaydi. Admin panelda — «Тез кунда»: xizmat
  /// tayyorlanmoqda, tez orada ochiladi (xabar: `home_soon`).
  ///
  /// [comingSoon] dan MAQSADI bilan farq qiladi: u hamkor izlaydi, bu esa
  /// "ishlayapmiz, kuting" deydi. Ikkalasi ham grid'da ko'rinadi va
  /// ochilmaydi — farq faqat foydalanuvchiga chiqadigan xabarda.
  soon,

  /// Umuman ko'rsatilmaydi. Admin panelda — «Ёпиқ».
  hidden;

  bool get isVisible =>
      this == enabled || this == comingSoon || this == soon;
  bool get isOpenable => this == enabled;

  String get wire => switch (this) {
        ModuleStatus.enabled => 'enabled',
        ModuleStatus.comingSoon => 'coming_soon',
        ModuleStatus.soon => 'soon',
        ModuleStatus.hidden => 'hidden',
      };

  static ModuleStatus fromWire(Object? raw) {
    switch ((raw ?? '').toString().trim().toLowerCase()) {
      case 'enabled':
      case 'true':
        return ModuleStatus.enabled;
      case 'coming_soon':
      case 'comingsoon':
        return ModuleStatus.comingSoon;
      case 'soon':
        return ModuleStatus.soon;
      case 'hidden':
      case 'false':
      case 'disabled':
        return ModuleStatus.hidden;
      default:
        return ModuleStatus.hidden;
    }
  }
}

/// Modul mavjudligi konfiguratsiyasi — `moduleId → ModuleStatus`.
///
/// Uch qatlam (chapdan o‘ngga ustunlik):
///   1. `config/module_defaults` — **Global Baseline** (yangi APK moduli default OFF)
///   2. `geo_district_modules/{districtId}` — **Region Override** (Gurlan ≠ Urganch)
///   3. `service_area_modules/{areaId}` — ixtiyoriy MFY nozikligi
///
/// **Service Runtime Gate:** modul shu APK `kKnownModuleIds` da bo‘lmasa
/// config ON bo‘lsa ham yashirin. APK’da paydo bo‘lish hech qachon ON qilmaydi.
class ServiceModuleConfig {
  const ServiceModuleConfig(this.modules);

  final Map<String, ModuleStatus> modules;

  static const ServiceModuleConfig empty =
      ServiceModuleConfig(<String, ModuleStatus>{});

  /// Ma'lum moduldagi holat — topilmasa [fallback] (default: hidden).
  ModuleStatus statusOf(String moduleId,
          {ModuleStatus fallback = ModuleStatus.hidden}) =>
      modules[moduleId] ?? fallback;

  bool isVisible(String moduleId) => statusOf(moduleId).isVisible;
  bool isOpenable(String moduleId) => statusOf(moduleId).isOpenable;

  /// Firestore `modules` xaritasidan.
  /// Ikkala shakl qo'llab-quvvatlanadi:
  ///   { "intercity": { "status": "enabled" } }
  ///   { "intercity": "enabled" }
  factory ServiceModuleConfig.fromMap(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) return empty;
    final raw = data['modules'];
    final source = raw is Map ? raw : data;
    final out = <String, ModuleStatus>{};
    source.forEach((key, value) {
      final id = key.toString();
      if (value is Map) {
        out[id] = ModuleStatus.fromWire(value['status']);
      } else {
        out[id] = ModuleStatus.fromWire(value);
      }
    });
    return ServiceModuleConfig(out);
  }

  Map<String, dynamic> toMap() => {
        'modules': {
          for (final e in modules.entries) e.key: {'status': e.value.wire},
        },
      };

  /// [override] ustunlik qiladi: har bir modul kaliti bo'yicha almashtiradi.
  ServiceModuleConfig merge(ServiceModuleConfig override) {
    if (override.modules.isEmpty) return this;
    return ServiceModuleConfig({
      ...modules,
      ...override.modules,
    });
  }

  /// Barcha [ids] `enabled` bo'lgan fallback — konfig umuman yo'q bo'lsa
  /// ilova hozirgidek ishlashi uchun (buzilmaslik kafolati).
  factory ServiceModuleConfig.allEnabled(Iterable<String> ids) =>
      ServiceModuleConfig({for (final id in ids) id: ModuleStatus.enabled});

  factory ServiceModuleConfig.allHidden(Iterable<String> ids) =>
      ServiceModuleConfig({for (final id in ids) id: ModuleStatus.hidden});

  /// Keshga saqlash uchun `moduleId → wire` sodda xaritasi.
  Map<String, String> toCacheMap() =>
      {for (final e in modules.entries) e.key: e.value.wire};

  factory ServiceModuleConfig.fromCacheMap(Map<String, String>? cache) {
    if (cache == null || cache.isEmpty) return empty;
    return ServiceModuleConfig({
      for (final e in cache.entries) e.key: ModuleStatus.fromWire(e.value),
    });
  }
}
