import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show protected;

import '../utils/family_bonus_config.dart';

/// «AVA оилавий бонус» — админ callable'лари (эга 2026-12-24, SPEC §2/§9; сервер `feat/family-bonus-srv`).
/// Ёзиш фақат сервер орқали (транзакция, версия, тарих, `admin_audit`); таҳрирлаш — фақат superadmin (`canEdit`).
/// Минтақа — бошқа рағбат callable'лари каби сукут (`FirebaseFunctions.instance`, [AdminIncentivesService] билан бир хил).
class AdminFamilyBonusService {
  AdminFamilyBonusService({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  /// Callable чақируви — ягона жой (тестда алмаштирилади: юборилган ном ва шакл текширилади).
  @protected
  Future<Map<String, dynamic>> invoke(String name, Map<String, dynamic> data) async {
    final res = await _fns.httpsCallable(name).call<Object?>(data);
    final d = res.data;
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> data) => invoke(name, data);

  Future<FamilyBonusState> getConfig() async => FamilyBonusState.fromMap(await _call('adminGetFamilyBonusConfig', const {}));

  /// → (changed, version). Хато: `PERMISSION_DENIED`, `VALIDATION_<path>`, `CONFIG_VERSION_CONFLICT`.
  Future<({bool changed, int version})> setConfig(FamilyBonusConfig config, {required String reason, required int baseVersion}) async {
    final d = await _call('adminSetFamilyBonusConfig', {'config': config.toMap(), 'reason': reason, 'baseVersion': baseVersion});
    return (changed: d['changed'] == true, version: _int(d['version'], baseVersion));
  }

  /// «Тўхтатиш / Ёқиш»: фақат ЯНГИ бонус бериш тўхтайди, сарф давом этади (D6).
  Future<({bool changed, int version})> setPaused(bool paused, {required String reason, required int baseVersion}) async {
    final d = await _call('adminSetFamilyBonusPaused', {'paused': paused, 'reason': reason, 'baseVersion': baseVersion});
    return (changed: d['changed'] == true, version: _int(d['version'], baseVersion));
  }

  /// «Сарфлашни тўхтатиш / давом эттириш» (эга 2026-12-25): берилган бонус буюртмаларга қўлланмайди; тўхтатилган кунлар
  /// муддатга қайтариб қўшилади (ҳисоб серверда). Фақат superadmin. Хато: `PERMISSION_DENIED`, `VALIDATION_paused`,
  /// `VALIDATION_reason`, `CONFIG_NOT_FOUND`, `CONFIG_VERSION_CONFLICT`.
  Future<({bool changed, int version})> setSpendPaused(bool paused, {required String reason, required int baseVersion}) async {
    final d = await _call('adminSetFamilyBonusSpendPaused', {'paused': paused, 'reason': reason, 'baseVersion': baseVersion});
    return (changed: d['changed'] == true, version: _int(d['version'], baseVersion));
  }

  // ── Ҳисоботлар (`adminGetFamilyBonusReport`, admin + superadmin, фақат ўқиш) ──

  /// Энг кўп бонус олганлар (≤50, сумма камайиш тартибида — сервер тартиби сақланади).
  Future<List<FamilyBonusTopRow>> reportTop() async {
    final d = await _call(_kReport, const {'part': 'top'});
    final list = d['top'] is List ? d['top'] as List : const [];
    return [
      for (final r in list)
        if (r is Map && '${r['phone'] ?? ''}'.trim().isNotEmpty) FamilyBonusTopRow.fromMap(r),
    ];
  }

  /// Охирги 30 Тошкент куни, янгиси биринчи (сервер тартиби).
  Future<List<FamilyBonusDayRow>> reportDaily() async {
    final d = await _call(_kReport, const {'part': 'daily'});
    final list = d['days'] is List ? d['days'] as List : const [];
    return [
      for (final r in list)
        if (r is Map && '${r['day'] ?? ''}'.trim().isNotEmpty) FamilyBonusDayRow.fromMap(r),
    ];
  }

  /// Шубҳали ҳолатлар (фақат маълумот — грантни тўхтатмайди). [cursor] — олдинги саҳифанинг `nextCursor`и.
  Future<FamilyBonusFlagsPage> reportFlags({int limit = 50, FamilyBonusFlagCursor? cursor, String? signal}) async {
    final d = await _call(_kReport, {
      'part': 'flags',
      'limit': limit.clamp(1, 100),
      if (cursor != null) 'cursor': {'atMs': cursor.atMs, 'id': cursor.id},
      if (signal != null && signal.isNotEmpty) 'signal': signal,
    });
    final list = d['flags'] is List ? d['flags'] as List : const [];
    final next = d['nextCursor'];
    return FamilyBonusFlagsPage(
      flags: [
        for (final r in list)
          if (r is Map && '${r['id'] ?? ''}'.isNotEmpty) FamilyBonusFlag.fromMap(r),
      ],
      nextCursor: next is Map && next['atMs'] is num && '${next['id'] ?? ''}'.isNotEmpty
          ? (atMs: (next['atMs'] as num).toInt(), id: '${next['id']}')
          : null,
      signals: d['signals'] is List ? [for (final x in d['signals'] as List) '$x'] : const [],
    );
  }

  /// Битта фойдаланувчининг `ava_family_bonus` грантлари бўйича АМАЛДАГИ муддат (тўхтатилган кунлар қўшилган).
  Future<FamilyBonusExpiryReport> reportExpiry(String phone) async {
    final d = await _call(_kReport, {'part': 'expiry', 'phone': phone});
    final list = d['grants'] is List ? d['grants'] as List : const [];
    return FamilyBonusExpiryReport(
      spendPaused: d['spendPaused'] == true,
      grants: {
        for (final g in list)
          if (g is Map && '${g['grantId'] ?? ''}'.isNotEmpty) '${g['grantId']}': FamilyBonusGrantExpiry.fromMap(g),
      },
    );
  }

  /// Версиялар тарихи (янгиси биринчи). [limit] ≤ 100.
  Future<List<FamilyBonusVersion>> listVersions({int limit = 50}) async {
    final d = await _call('adminListFamilyBonusVersions', {'limit': limit.clamp(1, 100)});
    final list = d['versions'] is List ? d['versions'] as List : const [];
    final out = [for (final v in list) if (v is Map) FamilyBonusVersion.fromMap(v)];
    out.sort((a, b) => b.version.compareTo(a.version));
    return out;
  }
}

const _kReport = 'adminGetFamilyBonusReport';

/// «AVA оилавий бонус» грантларининг `programId`си (сервер `incentive_grants.programId`). Сарф тўхтатилган кунлар
/// фақат шу дастур грантлари муддатига қайтариб қўшилади.
const kAvaFamilyBonusProgramId = 'ava_family_bonus';

int _int(Object? v, int fb) => v is num ? v.toInt() : fb;

/// Тур бўйича ҳисоблагич (registration / relative / car).
class FamilyBonusKindCounter {
  const FamilyBonusKindCounter({this.grantedAmount = 0, this.grantedCount = 0, this.claimedCount = 0});

  factory FamilyBonusKindCounter.fromMap(Object? raw) {
    final m = raw is Map ? raw : const {};
    return FamilyBonusKindCounter(
      grantedAmount: _int(m['grantedAmount'], 0),
      grantedCount: _int(m['grantedCount'], 0),
      claimedCount: _int(m['claimedCount'], 0),
    );
  }

  final int grantedAmount;
  final int grantedCount;

  /// Фақат машина: даъво қилинган (ҳали фаоллашмаган бўлиши мумкин) рақамлар сони.
  final int claimedCount;
}

class FamilyBonusCounters {
  const FamilyBonusCounters({
    this.grantedAmount = 0,
    this.grantedCount = 0,
    this.spentAmount = 0,
    this.expiredAmount = 0,
    this.revokedAmount = 0,
    this.forfeitedAmount = 0,
    this.registration = const FamilyBonusKindCounter(),
    this.relative = const FamilyBonusKindCounter(),
    this.car = const FamilyBonusKindCounter(),
  });

  factory FamilyBonusCounters.fromMap(Object? raw) {
    final m = raw is Map ? raw : const {};
    return FamilyBonusCounters(
      grantedAmount: _int(m['grantedAmount'], 0),
      grantedCount: _int(m['grantedCount'], 0),
      spentAmount: _int(m['spentAmount'], 0),
      expiredAmount: _int(m['expiredAmount'], 0),
      revokedAmount: _int(m['revokedAmount'], 0),
      forfeitedAmount: _int(m['forfeitedAmount'], 0),
      registration: FamilyBonusKindCounter.fromMap(m['registration']),
      relative: FamilyBonusKindCounter.fromMap(m['relative']),
      car: FamilyBonusKindCounter.fromMap(m['car']),
    );
  }

  final int grantedAmount;
  final int grantedCount;
  final int spentAmount;
  final int expiredAmount;
  final int revokedAmount;
  final int forfeitedAmount;
  final FamilyBonusKindCounter registration;
  final FamilyBonusKindCounter relative;
  final FamilyBonusKindCounter car;
}

/// `adminGetFamilyBonusConfig` жавоби. `exists=false` — конфиг ҳали сақланмаган (config == defaults, version 0).
class FamilyBonusState {
  const FamilyBonusState({
    required this.exists,
    required this.canEdit,
    required this.version,
    required this.grantsPaused,
    required this.config,
    required this.defaults,
    required this.counters,
    required this.activeAmount,
    this.updatedAtMs,
    this.updatedBy = '',
    this.spendPaused = false,
    this.spendPausedAtMs,
    this.spendPauses = const [],
  });

  factory FamilyBonusState.fromMap(Map<String, dynamic> d) {
    final defaults = FamilyBonusConfig.fromMap(d['defaults']);
    return FamilyBonusState(
      exists: d['exists'] == true,
      canEdit: d['canEdit'] == true,
      version: _int(d['version'], 0),
      grantsPaused: d['grantsPaused'] == true,
      config: FamilyBonusConfig.fromMap(d['config'], fb: defaults),
      defaults: defaults,
      counters: FamilyBonusCounters.fromMap(d['counters']),
      activeAmount: _int(d['activeAmount'], 0),
      updatedAtMs: d['updatedAtMs'] is num ? (d['updatedAtMs'] as num).toInt() : null,
      updatedBy: '${d['updatedBy'] ?? ''}',
      spendPaused: d['spendPaused'] == true,
      spendPausedAtMs: d['spendPausedAtMs'] is num ? (d['spendPausedAtMs'] as num).toInt() : null,
      spendPauses: [
        if (d['spendPauses'] is List)
          for (final p in d['spendPauses'] as List)
            if (p is Map && p['startMs'] is num && p['endMs'] is num)
              (startMs: (p['startMs'] as num).toInt(), endMs: (p['endMs'] as num).toInt()),
      ],
    );
  }

  final bool exists;
  final bool canEdit;
  final int version;
  final bool grantsPaused;
  final FamilyBonusConfig config;
  final FamilyBonusConfig defaults;
  final FamilyBonusCounters counters;
  final int activeAmount;
  final int? updatedAtMs;
  final String updatedBy;

  /// Сарфлаш ҳозир тўхтатилганми (янги бонус бериш [grantsPaused]дан алоҳида).
  final bool spendPaused;

  /// Жорий тўхтатиш қачон бошланган (тўхтатилмаган бўлса — null).
  final int? spendPausedAtMs;

  /// Ёпилган тўхтатиш оралиқлари (эскиси биринчи, ≤200) — шу кунлар бонус муддатига қайтариб қўшилади.
  final List<({int startMs, int endMs})> spendPauses;
}

/// Тарих қатори (ўзгармас версия).
class FamilyBonusVersion {
  const FamilyBonusVersion({
    required this.version,
    required this.atMs,
    required this.by,
    required this.reason,
    required this.changedKeys,
    required this.kind,
    required this.stage,
    required this.grantsPaused,
    this.spendPaused = false,
  });

  factory FamilyBonusVersion.fromMap(Map d) => FamilyBonusVersion(
        version: _int(d['version'], 0),
        atMs: _int(d['atMs'], 0),
        by: '${d['by'] ?? ''}',
        reason: '${d['reason'] ?? ''}',
        changedKeys: d['changedKeys'] is List ? [for (final k in d['changedKeys'] as List) '$k'] : const [],
        kind: d['kind'] == 'pause' || d['kind'] == 'spend_pause' ? '${d['kind']}' : 'config',
        stage: '${d['stage'] ?? ''}',
        grantsPaused: d['grantsPaused'] == true,
        spendPaused: d['spendPaused'] == true,
      );

  final int version;
  final int atMs;
  final String by;
  final String reason;
  final List<String> changedKeys;

  /// 'config' | 'pause' (янги бонус бериш) | 'spend_pause' (сарфлаш).
  final String kind;
  final String stage;
  final bool grantsPaused;
  final bool spendPaused;
}

/// «Энг кўп олганлар» қатори.
class FamilyBonusTopRow {
  const FamilyBonusTopRow({
    required this.phone,
    this.grantedAmount = 0,
    this.grantedCount = 0,
    this.registration = const FamilyBonusKindCounter(),
    this.relative = const FamilyBonusKindCounter(),
    this.car = const FamilyBonusKindCounter(),
    this.lastGrantAtMs,
  });

  factory FamilyBonusTopRow.fromMap(Map m) => FamilyBonusTopRow(
        phone: '${m['phone'] ?? ''}'.trim(),
        grantedAmount: _int(m['grantedAmount'], 0),
        grantedCount: _int(m['grantedCount'], 0),
        registration: FamilyBonusKindCounter.fromMap(m['registration']),
        relative: FamilyBonusKindCounter.fromMap(m['relative']),
        car: FamilyBonusKindCounter.fromMap(m['car']),
        lastGrantAtMs: m['lastGrantAtMs'] is num ? (m['lastGrantAtMs'] as num).toInt() : null,
      );

  final String phone;
  final int grantedAmount;
  final int grantedCount;
  final FamilyBonusKindCounter registration;
  final FamilyBonusKindCounter relative;
  final FamilyBonusKindCounter car;
  final int? lastGrantAtMs;
}

/// Кунлик жадвал қатори ([day] — Тошкент куни `YYYYMMDD`).
class FamilyBonusDayRow {
  const FamilyBonusDayRow({
    required this.day,
    this.grantedAmount = 0,
    this.grantedCount = 0,
    this.registration = const FamilyBonusKindCounter(),
    this.relative = const FamilyBonusKindCounter(),
    this.car = const FamilyBonusKindCounter(),
    this.spentAmount = 0,
    this.refundedAmount = 0,
    this.expiredAmount = 0,
  });

  factory FamilyBonusDayRow.fromMap(Map m) => FamilyBonusDayRow(
        day: '${m['day'] ?? ''}'.trim(),
        grantedAmount: _int(m['grantedAmount'], 0),
        grantedCount: _int(m['grantedCount'], 0),
        registration: FamilyBonusKindCounter.fromMap(m['registration']),
        relative: FamilyBonusKindCounter.fromMap(m['relative']),
        car: FamilyBonusKindCounter.fromMap(m['car']),
        spentAmount: _int(m['spentAmount'], 0),
        refundedAmount: _int(m['refundedAmount'], 0),
        expiredAmount: _int(m['expiredAmount'], 0),
      );

  final String day;
  final int grantedAmount;
  final int grantedCount;
  final FamilyBonusKindCounter registration;
  final FamilyBonusKindCounter relative;
  final FamilyBonusKindCounter car;
  final int spentAmount;
  final int refundedAmount;
  final int expiredAmount;
}

typedef FamilyBonusFlagCursor = ({int atMs, String id});

/// Шубҳали ҳолат (фақат маълумот — бонусни тўхтатмайди, ҳеч кимни блокламайди).
class FamilyBonusFlag {
  const FamilyBonusFlag({
    required this.id,
    required this.signal,
    this.phone = '',
    this.otherPhone = '',
    this.plateKey = '',
    this.pairKey = '',
    this.bonusKind = '',
    this.count = 0,
    this.firstAtMs,
    this.lastAtMs,
    this.detail = const {},
  });

  factory FamilyBonusFlag.fromMap(Map m) {
    String s(Object? v) => v == null ? '' : '$v'.trim();
    int? ms(Object? v) => v is num ? v.toInt() : null;
    return FamilyBonusFlag(
      id: s(m['id']),
      signal: s(m['signal']),
      phone: s(m['phone']),
      otherPhone: s(m['otherPhone']),
      plateKey: s(m['plateKey']),
      pairKey: s(m['pairKey']),
      bonusKind: s(m['bonusKind']),
      count: _int(m['count'], 0),
      firstAtMs: ms(m['firstAtMs']),
      lastAtMs: ms(m['lastAtMs']),
      detail: m['detail'] is Map ? Map<String, dynamic>.from(m['detail'] as Map) : const {},
    );
  }

  final String id;
  final String signal;
  final String phone;
  final String otherPhone;
  final String plateKey;
  final String pairKey;
  final String bonusKind;
  final int count;
  final int? firstAtMs;
  final int? lastAtMs;
  final Map<String, dynamic> detail;
}

class FamilyBonusFlagsPage {
  const FamilyBonusFlagsPage({required this.flags, this.nextCursor, this.signals = const []});

  final List<FamilyBonusFlag> flags;

  /// null — охирги саҳифа.
  final FamilyBonusFlagCursor? nextCursor;

  /// Сервер билган сигнал турлари (фильтр чиплари учун).
  final List<String> signals;
}

/// Битта грантнинг амалдаги муддати (`part:'expiry'`).
class FamilyBonusGrantExpiry {
  const FamilyBonusGrantExpiry({
    required this.grantId,
    this.bonusKind = '',
    this.status = '',
    this.expiresAtMs,
    this.baseExpiresAtMs,
    this.extraDays = 0,
    this.frozen = false,
  });

  factory FamilyBonusGrantExpiry.fromMap(Map m) => FamilyBonusGrantExpiry(
        grantId: '${m['grantId'] ?? ''}',
        bonusKind: '${m['bonusKind'] ?? ''}',
        status: '${m['status'] ?? ''}',
        expiresAtMs: m['expiresAtMs'] is num ? (m['expiresAtMs'] as num).toInt() : null,
        baseExpiresAtMs: m['baseExpiresAtMs'] is num ? (m['baseExpiresAtMs'] as num).toInt() : null,
        extraDays: _int(m['extraDays'], 0),
        frozen: m['frozen'] == true,
      );

  final String grantId;
  final String bonusKind;
  final String status;

  /// АМАЛДАГИ муддат (тўхтатилган кунлар қўшилган).
  final int? expiresAtMs;

  /// Асл (берилгандаги) муддат.
  final int? baseExpiresAtMs;
  final int extraDays;

  /// Сарф ҳозир тўхтатилган — муддат юрмаяпти.
  final bool frozen;
}

class FamilyBonusExpiryReport {
  const FamilyBonusExpiryReport({this.spendPaused = false, this.grants = const {}});

  final bool spendPaused;

  /// grantId → амалдаги муддат.
  final Map<String, FamilyBonusGrantExpiry> grants;
}

/// Сервер хатосидан диагностик код (`details.code`; бўлмаса message/code). Матнга айлантириш — панелда (3 тил).
String familyBonusErrorCode(Object e) {
  if (e is FirebaseFunctionsException) {
    final d = e.details;
    final c = d is Map ? d['code'] : null;
    if (c != null && '$c'.trim().isNotEmpty) return '$c'.trim();
    if (e.code == 'permission-denied') return 'PERMISSION_DENIED';
    final m = (e.message ?? '').trim();
    if (m.startsWith('VALIDATION_') || m == 'CONFIG_VERSION_CONFLICT' || m == 'PERMISSION_DENIED') return m;
    return 'UNKNOWN';
  }
  return 'UNKNOWN';
}
