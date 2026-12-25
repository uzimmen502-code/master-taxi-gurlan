/// «AVA оилавий бонус» (эга 2026-12-24, SPEC §2, §9) — админ формаси учун соф модел, текширув ва калькулятор.
///
/// Ҳақиқат манбаи — СЕРВЕР (`adminSetFamilyBonusConfig` → `validateFamilyBonusConfig`, `tierAmount`). Бу ердаги текширув
/// фақат админга сақлашдан олдин хатони кўрсатиш учун (сервер барибир текширади); калькулятор — фақат UI превью.
/// Пул — бутун сўм (`int`), float йўқ (§8).
library;

/// Босқичлар: фақат ЎЧИҚ ёки ҲАММА УЧУН (эга 2026-12-25, H1: ички синов/пилот ойнаси йўқ — назорат «Тўхтатиш» орқали).
/// Сервер `STAGES` билан бир хил; эски `internal`/`pilot` қиймати келса — `off` деб ўқилади.
const kFamilyBonusStages = ['off', 'public'];

/// Қариндошлик турлари (эга 12-24 D2: + бобо, буви, набира). Тартиб — формада кўрсатиш тартиби.
const kFamilyBonusRelations = [
  'spouse', 'father', 'mother', 'brother', 'sister', 'son', 'daughter',
  'grandfather', 'grandmother', 'grandson', 'granddaughter',
];

/// Машина бонуси туркумлари (D5: AVA сервис — аккумулятор, мой, шина).
const kFamilyBonusCarCategories = ['battery', 'oil', 'tire'];

/// Битта бонус миқдори юқори чегараси (сервер шартномаси, сўм).
const kFamilyBonusMaxAmount = 10000000;

/// Бюджет кўрсатмаси сукут қиймати (D6: 200 млрд; фақат кўрсатиш — автоматик тўхтатмайди).
const kFamilyBonusDefaultBudget = 200000000000;

const kFamilyBonusMaxBudget = 10000000000000;
const kFamilyBonusMaxTiers = 10;
const kFamilyBonusReasonMin = 3;
const kFamilyBonusReasonMax = 300;

/// Ёш фарқи (эга 2026-12-25): ота-она боладан, бобо-буви набирадан камида шунча йил катта. Сервер юбормаса — шу сукут.
const kFamilyBonusGapParentYears = 15;
const kFamilyBonusGapGrandparentYears = 30;
const kFamilyBonusGapMin = 1;
const kFamilyBonusGapMax = 100;

/// Поғона: тартиб рақами `count` гача (КУМУЛЯТИВ юқори чегара, «N-гача») — ҳар бирига `amount` сўм.
class FamilyBonusTier {
  const FamilyBonusTier({required this.count, required this.amount});

  final int count;
  final int amount;

  Map<String, dynamic> toMap() => {'count': count, 'amount': amount};

  @override
  bool operator ==(Object other) => other is FamilyBonusTier && other.count == count && other.amount == amount;

  @override
  int get hashCode => Object.hash(count, amount);
}

int _i(Object? v, int fb) => v is num ? v.toInt() : fb;
bool _b(Object? v, bool fb) => v is bool ? v : fb;
Map _m(Object? v) => v is Map ? v : const {};
List<String> _ls(Object? v, List<String> fb) =>
    v is List ? [for (final x in v) if (x != null && '$x'.trim().isNotEmpty) '$x'.trim()] : fb;

/// Конфиг (сервер шартномаси `CFG`). [toMap] — сервер кутган калитларнинг ўзи (номаълум калит юборилмайди).
class FamilyBonusConfig {
  const FamilyBonusConfig({
    this.stage = 'off',
    this.ageMin = 17,
    this.ageMax = 58,
    this.registrationEnabled = true,
    this.registrationAmount = 50000,
    this.registeredSinceMs = 0,
    this.relativeEnabled = true,
    this.tiers = const [FamilyBonusTier(count: 5, amount: 10000)],
    this.restAmount = 5000,
    this.unlimited = true,
    this.maxCount,
    this.relations = kFamilyBonusRelations,
    this.retryDays = 30,
    this.ageGapParentYears = kFamilyBonusGapParentYears,
    this.ageGapGrandparentYears = kFamilyBonusGapGrandparentYears,
    this.carEnabled = true,
    this.carAmount = 20000,
    this.carCategories = kFamilyBonusCarCategories,
    this.carOnePerPerson = true,
    this.validityDays = 365,
    this.minOrderAmount = 0,
    this.maxOrderSharePct = 50,
    this.budgetReference = kFamilyBonusDefaultBudget,
  });

  /// Сервер жавобидан; йўқ майдон — [fb] (одатда сервер `defaults`) қиймати.
  factory FamilyBonusConfig.fromMap(Object? raw, {FamilyBonusConfig fb = const FamilyBonusConfig()}) {
    final m = _m(raw);
    final reg = _m(m['registration']);
    final rel = _m(m['relative']);
    final car = _m(m['car']);
    final spend = _m(m['spend']);
    final gap = _m(rel['ageGap']);
    final tiersRaw = rel['tiers'];
    return FamilyBonusConfig(
      stage: kFamilyBonusStages.contains(m['stage']) ? '${m['stage']}' : fb.stage,
      ageMin: _i(m['ageMin'], fb.ageMin),
      ageMax: _i(m['ageMax'], fb.ageMax),
      registrationEnabled: _b(reg['enabled'], fb.registrationEnabled),
      registrationAmount: _i(reg['amount'], fb.registrationAmount),
      registeredSinceMs: _i(reg['registeredSinceMs'], fb.registeredSinceMs),
      relativeEnabled: _b(rel['enabled'], fb.relativeEnabled),
      tiers: tiersRaw is List
          ? [
              for (final t in tiersRaw)
                if (t is Map) FamilyBonusTier(count: _i(t['count'], 0), amount: _i(t['amount'], 0)),
            ]
          : fb.tiers,
      restAmount: _i(rel['restAmount'], fb.restAmount),
      unlimited: _b(rel['unlimited'], fb.unlimited),
      maxCount: rel.containsKey('maxCount') ? (rel['maxCount'] is num ? (rel['maxCount'] as num).toInt() : null) : fb.maxCount,
      relations: _ls(rel['relations'], fb.relations),
      retryDays: _i(rel['retryDays'], fb.retryDays),
      ageGapParentYears: _i(gap['parentYears'], fb.ageGapParentYears),
      ageGapGrandparentYears: _i(gap['grandparentYears'], fb.ageGapGrandparentYears),
      carEnabled: _b(car['enabled'], fb.carEnabled),
      carAmount: _i(car['amount'], fb.carAmount),
      carCategories: _ls(car['categories'], fb.carCategories),
      carOnePerPerson: _b(car['onePerPerson'], fb.carOnePerPerson),
      validityDays: _i(spend['validityDays'], fb.validityDays),
      minOrderAmount: _i(spend['minOrderAmount'], fb.minOrderAmount),
      maxOrderSharePct: _i(spend['maxOrderSharePct'], fb.maxOrderSharePct),
      budgetReference: _i(m['budgetReference'], fb.budgetReference),
    );
  }

  final String stage;
  final int ageMin;
  final int ageMax;
  final bool registrationEnabled;
  final int registrationAmount;
  final int registeredSinceMs;
  final bool relativeEnabled;
  final List<FamilyBonusTier> tiers;
  final int restAmount;
  final bool unlimited;
  final int? maxCount;
  final List<String> relations;
  final int retryDays;

  /// Ота-она боладан камида шунча йил катта (`relative.ageGap.parentYears`, 1…100). Шартга тўғри келмаган жуфтликка
  /// бонус берилмайди — боғланиш эса қолади (текширув серверда).
  final int ageGapParentYears;

  /// Бобо-буви набирадан камида шунча йил катта (`relative.ageGap.grandparentYears`, 1…100).
  final int ageGapGrandparentYears;
  final bool carEnabled;
  final int carAmount;
  final List<String> carCategories;

  /// `car.onePerPerson`: true — бир кишига умрда битта машина бонуси; false — ҳар тасдиқланган машинага бир мартадан.
  final bool carOnePerPerson;
  final int validityDays;
  final int minOrderAmount;
  final int maxOrderSharePct;
  final int budgetReference;

  Map<String, dynamic> toMap() => {
        'stage': stage,
        'ageMin': ageMin,
        'ageMax': ageMax,
        'registration': {'enabled': registrationEnabled, 'amount': registrationAmount, 'registeredSinceMs': registeredSinceMs},
        'relative': {
          'enabled': relativeEnabled,
          'tiers': [for (final t in tiers) t.toMap()],
          'restAmount': restAmount,
          'unlimited': unlimited,
          'maxCount': unlimited ? null : maxCount,
          // Тартиб барқарор (форма тартиби) — сервер ўзгаришни тўғри аниқласин.
          'relations': [for (final r in kFamilyBonusRelations) if (relations.contains(r)) r,
            for (final r in relations) if (!kFamilyBonusRelations.contains(r)) r],
          'retryDays': retryDays,
          'ageGap': {'parentYears': ageGapParentYears, 'grandparentYears': ageGapGrandparentYears},
        },
        'car': {
          'enabled': carEnabled,
          'amount': carAmount,
          'categories': [for (final c in kFamilyBonusCarCategories) if (carCategories.contains(c)) c,
            for (final c in carCategories) if (!kFamilyBonusCarCategories.contains(c)) c],
          'onePerPerson': carOnePerPerson,
        },
        'spend': {'validityDays': validityDays, 'minOrderAmount': minOrderAmount, 'maxOrderSharePct': maxOrderSharePct},
        'budgetReference': budgetReference,
      };
}

/// Қариндош бонуси: олувчининг [n]-чи (1 дан) қариндоши учун сумма (сервер `tierAmount` кўзгуси).
/// Биринчи `n <= count` бўлган поғона → унинг `amount`; поғоналардан ошса — `unlimited` ёки `n <= maxCount` бўлса
/// `restAmount`, акс ҳолда 0 (чегарадан ошди).
int familyBonusTierAmount(int n, FamilyBonusConfig c) {
  if (n < 1) return 0;
  for (final t in c.tiers) {
    if (n <= t.count) return t.amount;
  }
  final cap = c.maxCount;
  if (c.unlimited || (cap != null && n <= cap)) return c.restAmount;
  return 0;
}

/// Жонли калькулятор (фақат UI): рўйхат + Σ tierAmount(1..N) + машина. Ўчирилган тур (enabled=false) 0 беради.
/// Эга мисоли (сукут, N=10, машина 1): 50 000 + 5×10 000 + 5×5 000 + 20 000 = 145 000.
({int registration, int relatives, int car, int total}) familyBonusPreview(
  FamilyBonusConfig c, {
  required int relatives,
  required int cars,
  required bool registration,
}) {
  final reg = registration && c.registrationEnabled ? c.registrationAmount : 0;
  var rel = 0;
  if (c.relativeEnabled) {
    for (var n = 1; n <= relatives; n++) {
      rel += familyBonusTierAmount(n, c);
    }
  }
  final car = c.carEnabled && cars > 0 ? cars * c.carAmount : 0;
  return (registration: reg, relatives: rel, car: car, total: reg + rel + car);
}

bool _money(int v, {int min = 1, int max = kFamilyBonusMaxAmount}) => v >= min && v <= max;

/// Клиент текшируви (сервер шартномаси кўзгуси). → хато кодлари `VALIDATION_<path>` (сервер билан бир хил);
/// бўш рўйхат — тўғри. Сервер барибир ўзи текширади.
List<String> familyBonusConfigErrors(FamilyBonusConfig c) {
  final e = <String>[];
  void add(String path) => e.add('VALIDATION_$path');
  if (!kFamilyBonusStages.contains(c.stage)) add('stage');
  if (c.ageMin < 0 || c.ageMin > 120) add('ageMin');
  if (c.ageMax < c.ageMin || c.ageMax > 120) add('ageMax');
  if (!_money(c.registrationAmount)) add('registration.amount');
  if (c.registeredSinceMs < 0) add('registration.registeredSinceMs');
  var tiersOk = c.tiers.isNotEmpty && c.tiers.length <= kFamilyBonusMaxTiers;
  var prev = 0;
  for (final t in c.tiers) {
    if (t.count < 1 || t.count > 1000 || t.count <= prev || !_money(t.amount)) tiersOk = false;
    prev = t.count;
  }
  if (!tiersOk) add('relative.tiers');
  if (!_money(c.restAmount, min: 0)) add('relative.restAmount');
  if (!c.unlimited) {
    final cap = c.maxCount;
    final last = c.tiers.isEmpty ? 0 : c.tiers.last.count;
    if (cap == null || cap < 1 || cap > 10000 || cap < last) add('relative.maxCount');
  }
  if (c.relations.isEmpty || c.relations.any((r) => !kFamilyBonusRelations.contains(r))) add('relative.relations');
  if (c.retryDays < 1 || c.retryDays > 365) add('relative.retryDays');
  bool gapOk(int v) => v >= kFamilyBonusGapMin && v <= kFamilyBonusGapMax;
  if (!gapOk(c.ageGapParentYears)) add('relative.ageGap.parentYears');
  if (!gapOk(c.ageGapGrandparentYears)) add('relative.ageGap.grandparentYears');
  if (!_money(c.carAmount)) add('car.amount');
  if (c.carCategories.isEmpty || c.carCategories.any((x) => !kFamilyBonusCarCategories.contains(x))) add('car.categories');
  if (c.validityDays < 1 || c.validityDays > 3650) add('spend.validityDays');
  if (c.minOrderAmount < 0 || c.minOrderAmount > 100000000) add('spend.minOrderAmount');
  if (c.maxOrderSharePct < 1 || c.maxOrderSharePct > 100) add('spend.maxOrderSharePct');
  if (c.budgetReference < 0 || c.budgetReference > kFamilyBonusMaxBudget) add('budgetReference');
  return e;
}

/// Сабаб: 3–300 белги (сервер `VALIDATION_reason`).
bool familyBonusReasonOk(String reason) {
  final n = reason.trim().length;
  return n >= kFamilyBonusReasonMin && n <= kFamilyBonusReasonMax;
}
