/// «Таклиф бонуси» (эга 2026-12-26) — админ формаси учун соф модел ва текширув.
///
/// Ҳақиқат манбаи — СЕРВЕР (`adminSetInviteBonusConfig` → `validateInviteBonusConfig`, functions/invite_bonus.js).
/// Бу ердаги текширув фақат админга сақлашдан олдин хатони кўрсатиш учун (сервер барибир текширади). Чегаралар
/// сервер константалари билан бир хил. Пул — бутун сўм (`int`), float йўқ (§8). Сумма, таклифлар чегараси ва
/// бюджетларнинг сукут қиймати ЙЎҚ — уларни админ киритади (эга қарори).
library;

/// Босқичлар — сервер `STAGES` (incentives.js) билан бир хил.
const kInviteBonusStages = ['off', 'internal', 'pilot', 'public'];

/// Сервер чегаралари (invite_bonus.js: MAX_AMOUNT, MAX_PER_INVITER, MAX_BUDGET, MAX_WINDOW_HOURS, LIST_MAX).
const kInviteBonusMaxAmount = 10000000;
const kInviteBonusMaxPerInviter = 1000000;
const kInviteBonusMaxBudget = 100000000000;
const kInviteBonusMaxValidityDays = 3650;
const kInviteBonusMaxSharePct = 100;
const kInviteBonusMaxWindowHours = 8760;
const kInviteBonusListMax = 50;
const kInviteBonusReasonMin = 3;
const kInviteBonusReasonMax = 300;

/// Сервер `DISTRICT_RE`.
final _districtRe = RegExp(r'^[A-Za-z0-9_-]{2,60}$');

int? _intOrNull(Object? v) => (v is num && v.isFinite && v == v.truncateToDouble()) ? v.toInt() : null;
List<String> _strings(Object? v) =>
    v is List ? [for (final x in v) if (x != null && '$x'.trim().isNotEmpty) '$x'.trim()] : const [];

/// Синовчи рақами → сервер калити (`personKeyOf`): 9 рақам → `998…`, 12 рақам `998…` — ўзи; бошқаси — `null`.
String? inviteBonusTesterKey(String raw) {
  final d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.length == 9) return '998$d';
  if (d.length == 12 && d.startsWith('998')) return d;
  return null;
}

/// Матн майдони → рўйхат. Рақамлар: вергул / нуқта-вергул / янги қатор билан (рақам ичидаги бўшлиқ сақланади —
/// `+998 90 123 45 67`). Туман ID'лари: бўшлиқ ҳам ажратувчи.
List<String> inviteBonusSplitList(String text, {bool splitOnSpace = false}) => [
      for (final x in text.split(RegExp(splitOnSpace ? r'[,;\s]+' : r'[,;\n\r]+')))
        if (x.trim().isNotEmpty) x.trim(),
    ];

/// Конфиг (сервер шартномаси). `null` пул майдони — «ҳали киритилмаган». [toMap] — фақат сервер билган калитлар.
class InviteBonusConfig {
  const InviteBonusConfig({
    this.stage = 'off',
    this.amount,
    this.maxPerInviter,
    this.budgetTotal,
    this.budgetDaily,
    this.validityDays,
    this.maxOrderSharePct,
    this.newUserWindowHours,
    this.testerIds = const [],
    this.pilotDistrictIds = const [],
    this.paused = false,
  });

  factory InviteBonusConfig.fromMap(Object? raw) {
    final m = raw is Map ? raw : const {};
    final stage = '${m['stage'] ?? ''}';
    return InviteBonusConfig(
      stage: kInviteBonusStages.contains(stage) ? stage : 'off',
      amount: _intOrNull(m['amount']),
      maxPerInviter: _intOrNull(m['maxPerInviter']),
      budgetTotal: _intOrNull(m['budgetTotal']),
      budgetDaily: _intOrNull(m['budgetDaily']),
      validityDays: _intOrNull(m['validityDays']),
      maxOrderSharePct: _intOrNull(m['maxOrderSharePct']),
      newUserWindowHours: _intOrNull(m['newUserWindowHours']),
      testerIds: _strings(m['testerIds']),
      pilotDistrictIds: _strings(m['pilotDistrictIds']),
      paused: m['paused'] == true,
    );
  }

  final String stage;

  /// Ҳар бир янги фойдаланувчи учун бонус, сўм.
  final int? amount;

  /// Бир одам энг кўпи нечта таклиф учун бонус олади.
  final int? maxPerInviter;

  /// Умумий бюджет, сўм.
  final int? budgetTotal;

  /// Кунлик бюджет, сўм; `0` — кунлик чекловсиз.
  final int? budgetDaily;

  /// Ихтиёрий (бўш — сервер сукути): бонус амал қилиш муддати, кун.
  final int? validityDays;

  /// Ихтиёрий: буюртманинг энг кўпи неча фоизи бонус билан тўланади.
  final int? maxOrderSharePct;

  /// Ихтиёрий: «янги фойдаланувчи» ойнаси, соат (рўйхатдан ўтгандан кейин шунча вақт ичида).
  final int? newUserWindowHours;

  /// Ички синовчилар рақамлари (киритилгандек; [toMap] `998…` шаклига келтиради).
  final List<String> testerIds;
  final List<String> pilotDistrictIds;

  /// «Тўхтатиш»: янги бонус берилмайди, иловада бонус ёзуви кўринмайди.
  final bool paused;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'stage': stage,
        if (amount != null) 'amount': amount,
        if (maxPerInviter != null) 'maxPerInviter': maxPerInviter,
        if (budgetTotal != null) 'budgetTotal': budgetTotal,
        if (budgetDaily != null) 'budgetDaily': budgetDaily,
        if (validityDays != null) 'validityDays': validityDays,
        if (maxOrderSharePct != null) 'maxOrderSharePct': maxOrderSharePct,
        if (newUserWindowHours != null) 'newUserWindowHours': newUserWindowHours,
        'testerIds': <String>{for (final x in testerIds) inviteBonusTesterKey(x) ?? x}.toList()..sort(),
        'pilotDistrictIds': pilotDistrictIds.toSet().toList()..sort(),
        'paused': paused,
      };
}

bool _in(int? v, int min, int max) => v != null && v >= min && v <= max;

/// Форма хатолари — сервер кодлари билан бир хил (`VALIDATION_<майдон>`); бўш рўйхат — сақлаш мумкин.
List<String> inviteBonusConfigErrors(InviteBonusConfig c) {
  final e = <String>[];
  void add(String field) => e.add('VALIDATION_$field');
  if (!kInviteBonusStages.contains(c.stage)) add('stage');
  final amountOk = _in(c.amount, 1, kInviteBonusMaxAmount);
  if (!amountOk) add('amount');
  if (!_in(c.maxPerInviter, 1, kInviteBonusMaxPerInviter)) add('maxPerInviter');
  // Умумий бюджет камида битта бонусга етсин (сумма нотўғри бўлса — 1 дан).
  final totalOk = _in(c.budgetTotal, amountOk ? c.amount! : 1, kInviteBonusMaxBudget);
  if (!totalOk) add('budgetTotal');
  // Кунлик: 0 — чекловсиз; акс ҳолда сумма … умумий бюджет оралиғида.
  final daily = c.budgetDaily;
  if (!_in(daily, 0, kInviteBonusMaxBudget) ||
      (daily != 0 && ((amountOk && daily! < c.amount!) || (totalOk && daily! > c.budgetTotal!)))) {
    add('budgetDaily');
  }
  if (c.validityDays != null && !_in(c.validityDays, 1, kInviteBonusMaxValidityDays)) add('validityDays');
  if (c.maxOrderSharePct != null && !_in(c.maxOrderSharePct, 1, kInviteBonusMaxSharePct)) add('maxOrderSharePct');
  if (c.newUserWindowHours != null && !_in(c.newUserWindowHours, 1, kInviteBonusMaxWindowHours)) {
    add('newUserWindowHours');
  }
  if (c.testerIds.length > kInviteBonusListMax || c.testerIds.any((x) => inviteBonusTesterKey(x) == null)) {
    add('testerIds');
  }
  if (c.pilotDistrictIds.length > kInviteBonusListMax || c.pilotDistrictIds.any((x) => !_districtRe.hasMatch(x))) {
    add('pilotDistrictIds');
  }
  return e;
}

/// Сабаб: 3…300 белги (сервер `VALIDATION_reason`).
bool inviteBonusReasonOk(String reason) {
  final n = reason.trim().length;
  return n >= kInviteBonusReasonMin && n <= kInviteBonusReasonMax;
}

/// Ҳисоблагичлар (`adminGetInviteBonusConfig.totals`) — бутун сон.
class InviteBonusTotals {
  const InviteBonusTotals({
    this.rewardedInvitees = 0,
    this.grantedAmount = 0,
    this.pendingClaims = 0,
    this.todayGrantedAmount = 0,
    this.spentAmount = 0,
    this.expiredAmount = 0,
    this.revokedAmount = 0,
    this.forfeitedAmount = 0,
  });

  factory InviteBonusTotals.fromMap(Object? raw) {
    final m = raw is Map ? raw : const {};
    int n(String k) => _intOrNull(m[k]) ?? 0;
    return InviteBonusTotals(
      rewardedInvitees: n('rewardedInvitees'),
      grantedAmount: n('grantedAmount'),
      pendingClaims: n('pendingClaims'),
      todayGrantedAmount: n('todayGrantedAmount'),
      spentAmount: n('spentAmount'),
      expiredAmount: n('expiredAmount'),
      revokedAmount: n('revokedAmount'),
      forfeitedAmount: n('forfeitedAmount'),
    );
  }

  /// Бонус берилган янги фойдаланувчилар сони.
  final int rewardedInvitees;
  final int grantedAmount;

  /// Кутаётган даъволар сони (рақам ҳали тасдиқланмаган ва ҳ.к.).
  final int pendingClaims;
  final int todayGrantedAmount;
  final int spentAmount;
  final int expiredAmount;
  final int revokedAmount;
  final int forfeitedAmount;
}

/// `adminGetInviteBonusConfig` жавоби.
class InviteBonusAdminState {
  const InviteBonusAdminState({
    required this.exists,
    required this.canEdit,
    required this.version,
    required this.config,
    required this.defaults,
    required this.totals,
    this.updatedAtMs,
    this.updatedBy = '',
  });

  factory InviteBonusAdminState.fromMap(Object? raw) {
    final m = raw is Map ? raw : const {};
    return InviteBonusAdminState(
      exists: m['exists'] == true,
      canEdit: m['canEdit'] == true,
      version: _intOrNull(m['version']) ?? 0,
      config: InviteBonusConfig.fromMap(m['config']),
      defaults: InviteBonusConfig.fromMap(m['defaults']),
      totals: InviteBonusTotals.fromMap(m['totals']),
      updatedAtMs: _intOrNull(m['updatedAtMs']),
      updatedBy: '${m['updatedBy'] ?? ''}',
    );
  }

  /// Созлама ҳужжати борми (йўқ — ҳали сақланмаган, дастур ўчиқ).
  final bool exists;

  /// Фақат superadmin таҳрирлайди; admin — фақат кўради.
  final bool canEdit;
  final int version;
  final InviteBonusConfig config;

  /// Сервер сукутлари (ихтиёрий майдонлар учун изоҳ; пул майдонларида сукут йўқ).
  final InviteBonusConfig defaults;
  final InviteBonusTotals totals;
  final int? updatedAtMs;

  /// Ким ўзгартирган — сервер фақат охирги 4 белгини беради (`***1234`).
  final String updatedBy;
}
