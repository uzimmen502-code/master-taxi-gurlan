// Админ — «Оила тармоғи» созламаси чегаралари (эга 2026-12-25, §17в: оилавий хабарлар кунлик чегараси).
//
// Callable шартномаси (сервер `functions/family_config.js`, admin + superadmin):
//   • `adminGetFamilyNetworkSettings {}` → `{ok, exists, version, settings, defaults:{limits}, bounds, updatedAtMs, updatedBy}`;
//   • `adminSetFamilyNetworkSettings {settings, expectedVersion, reason}` → `{ok, changed, version}` — БУТУН созламанинг
//     ЯГОНА ёзиш йўли (версия CAS, admin_audit серверда). Хато: `FAMILY_SETTINGS_INVALID` (details.errors),
//     `FAMILY_VERSION_CONFLICT` (details.version), `FAMILY_PERMISSION_DENIED`, `FAMILY_UNAUTHENTICATED`.
// Бу сервис `settings`ни сервер қайтаргандек АЙНАН қайта юборади — фақат `limits` алмаштирилади (босқичлар ва бошқа
// калитларга тегилмайди). Клиент Firestore'га тўғридан-тўғри ёзмайди (§18, §44).

import 'package:cloud_functions/cloud_functions.dart';

import 'admin_callable.dart';

/// Сервер `DEFAULTS.limits` / `validateSettings` кўзгуси — ФАҚАТ сервер `defaults`/`bounds` юбормаганда кўрсатиш учун.
const kFamilyNetworkLimitKeys = ['messagesPerDayMax', 'photosPerMessage', 'photosPerPerson'];
const _fallbackDefaults = {'messagesPerDayMax': 50, 'photosPerMessage': 300, 'photosPerPerson': 50};
const _fallbackBounds = {'messagesPerDayMax': (1, 1000), 'photosPerMessage': (1, 2000), 'photosPerPerson': (1, 2000)};

class FamilyNetworkLimits {
  const FamilyNetworkLimits({required this.messagesPerDayMax, required this.photosPerMessage, required this.photosPerPerson});

  /// Бир юборувчидан Тошкент кунида янги оилавий хабарлар чегараси.
  final int messagesPerDayMax;

  /// Бир альбомга (хабарга) расмлар чегараси.
  final int photosPerMessage;

  /// Бир альбомга бир кишидан расмлар чегараси.
  final int photosPerPerson;

  int operator [](String key) => switch (key) {
        'messagesPerDayMax' => messagesPerDayMax,
        'photosPerMessage' => photosPerMessage,
        _ => photosPerPerson,
      };

  Map<String, dynamic> toMap() =>
      {'photosPerMessage': photosPerMessage, 'photosPerPerson': photosPerPerson, 'messagesPerDayMax': messagesPerDayMax};
}

class FamilyNetworkSettingsState {
  const FamilyNetworkSettingsState({
    required this.exists,
    required this.version,
    required this.settings,
    required this.limits,
    required this.defaults,
    required this.bounds,
    this.updatedAtMs,
    this.updatedBy = '',
  });

  factory FamilyNetworkSettingsState.fromMap(Map<String, dynamic> d) {
    final settings = d['settings'] is Map ? Map<String, dynamic>.from(d['settings'] as Map) : <String, dynamic>{};
    final def = d['defaults'] is Map && (d['defaults'] as Map)['limits'] is Map ? (d['defaults'] as Map)['limits'] as Map : const {};
    final bnd = d['bounds'] is Map ? d['bounds'] as Map : const {};
    final lim = settings['limits'] is Map ? settings['limits'] as Map : const {};
    int defOf(String k) => adminInt(def[k]) ?? _fallbackDefaults[k]!;
    (int, int) boundOf(String k) {
      final b = bnd[k];
      if (b is List && b.length == 2 && b[0] is num && b[1] is num) return ((b[0] as num).toInt(), (b[1] as num).toInt());
      return _fallbackBounds[k]!;
    }

    FamilyNetworkLimits limitsOf(int Function(String) of) => FamilyNetworkLimits(
          messagesPerDayMax: of('messagesPerDayMax'),
          photosPerMessage: of('photosPerMessage'),
          photosPerPerson: of('photosPerPerson'),
        );
    return FamilyNetworkSettingsState(
      exists: d['exists'] == true,
      version: adminInt(d['version']) ?? 0,
      settings: settings,
      limits: limitsOf((k) => adminInt(lim[k]) ?? defOf(k)),
      defaults: limitsOf(defOf),
      bounds: {for (final k in kFamilyNetworkLimitKeys) k: boundOf(k)},
      updatedAtMs: adminInt(d['updatedAtMs']),
      updatedBy: '${d['updatedBy'] ?? ''}',
    );
  }

  final bool exists;
  final int version;

  /// Сервер қайтарган созлама (нормаллашган, `version`сиз) — ёзишда айнан қайта юборилади.
  final Map<String, dynamic> settings;
  final FamilyNetworkLimits limits;
  final FamilyNetworkLimits defaults;

  /// Калит → (энг кам, энг кўп).
  final Map<String, (int, int)> bounds;
  final int? updatedAtMs;
  final String updatedBy;
}

class AdminFamilyNetworkService {
  AdminFamilyNetworkService({AdminCallable? callable}) : _call = callable ?? AdminCallable(FirebaseFunctions.instance);

  final AdminCallable _call;

  static const getName = 'adminGetFamilyNetworkSettings';
  static const setName = 'adminSetFamilyNetworkSettings';

  Future<FamilyNetworkSettingsState> get() async => FamilyNetworkSettingsState.fromMap(await _call.call(getName, const {}));

  /// [state] — охирги юкланган ҳолат: унинг `settings`и айнан юборилади, фақат `limits` [limits] билан алмаштирилади;
  /// `expectedVersion` — [state] версияси (бошқа админ ўзгартирган бўлса сервер `FAMILY_VERSION_CONFLICT` қайтаради).
  Future<({bool changed, int version})> setLimits(
    FamilyNetworkSettingsState state,
    FamilyNetworkLimits limits, {
    required String reason,
  }) async {
    final res = await _call.call(setName, {
      'settings': {...state.settings, 'limits': limits.toMap()},
      'expectedVersion': state.version,
      'reason': reason,
    });
    return (changed: res['changed'] == true, version: adminInt(res['version']) ?? state.version);
  }
}
