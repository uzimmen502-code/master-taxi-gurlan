import 'package:cloud_functions/cloud_functions.dart';

import '../utils/family_bonus_config.dart';

/// «AVA оилавий бонус» — админ callable'лари (эга 2026-12-24, SPEC §2/§9; сервер `feat/family-bonus-srv`).
/// Ёзиш фақат сервер орқали (транзакция, версия, тарих, `admin_audit`); таҳрирлаш — фақат superadmin (`canEdit`).
/// Минтақа — бошқа рағбат callable'лари каби сукут (`FirebaseFunctions.instance`, [AdminIncentivesService] билан бир хил).
class AdminFamilyBonusService {
  AdminFamilyBonusService({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> data) async {
    final res = await _fns.httpsCallable(name).call<Object?>(data);
    final d = res.data;
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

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

  /// Версиялар тарихи (янгиси биринчи). [limit] ≤ 100.
  Future<List<FamilyBonusVersion>> listVersions({int limit = 50}) async {
    final d = await _call('adminListFamilyBonusVersions', {'limit': limit.clamp(1, 100)});
    final list = d['versions'] is List ? d['versions'] as List : const [];
    final out = [for (final v in list) if (v is Map) FamilyBonusVersion.fromMap(v)];
    out.sort((a, b) => b.version.compareTo(a.version));
    return out;
  }
}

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
  });

  factory FamilyBonusVersion.fromMap(Map d) => FamilyBonusVersion(
        version: _int(d['version'], 0),
        atMs: _int(d['atMs'], 0),
        by: '${d['by'] ?? ''}',
        reason: '${d['reason'] ?? ''}',
        changedKeys: d['changedKeys'] is List ? [for (final k in d['changedKeys'] as List) '$k'] : const [],
        kind: d['kind'] == 'pause' ? 'pause' : 'config',
        stage: '${d['stage'] ?? ''}',
        grantsPaused: d['grantsPaused'] == true,
      );

  final int version;
  final int atMs;
  final String by;
  final String reason;
  final List<String> changedKeys;

  /// 'config' | 'pause'.
  final String kind;
  final String stage;
  final bool grantsPaused;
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
