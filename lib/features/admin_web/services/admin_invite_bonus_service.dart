import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show protected;

import '../utils/invite_bonus_config.dart';

/// «Таклиф бонуси» — админ callable'лари (эга 2026-12-26; сервер functions/invite_bonus.js).
/// Ёзиш фақат сервер орқали (транзакция, версия, ўзгармас нусха, `admin_audit`); таҳрирлаш — фақат superadmin
/// (`canEdit`), admin — фақат кўради. Минтақа — бошқа бонус админ callable'лари каби сукут
/// (`FirebaseFunctions.instance` = us-central1; сервер `functions.https.onCall`, [AdminFamilyBonusService] билан бир хил).
class AdminInviteBonusService {
  AdminInviteBonusService({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  /// Callable чақируви — ягона жой (тестда алмаштирилади: юборилган ном ва шакл текширилади).
  @protected
  Future<Map<String, dynamic>> invoke(String name, Map<String, dynamic> data) async {
    final res = await _fns.httpsCallable(name).call<Object?>(data);
    final d = res.data;
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

  /// `adminGetInviteBonusConfig({})` — admin ва superadmin.
  Future<InviteBonusAdminState> getConfig() async =>
      InviteBonusAdminState.fromMap(await invoke('adminGetInviteBonusConfig', const <String, dynamic>{}));

  /// `adminSetInviteBonusConfig({config, reason, baseVersion})` — фақат superadmin. → (changed, version).
  /// Хато (`details.code`): `PERMISSION_DENIED`, `VALIDATION_<майдон>`, `VALIDATION_reason`,
  /// `CONFIG_VERSION_CONFLICT` (орада бошқа админ сақлаган), `CONFIG_NOT_FOUND`.
  Future<({bool changed, int version})> setConfig(
    InviteBonusConfig config, {
    required String reason,
    required int baseVersion,
  }) async {
    final d = await invoke('adminSetInviteBonusConfig', <String, dynamic>{
      'config': config.toMap(),
      'reason': reason,
      'baseVersion': baseVersion,
    });
    final v = d['version'];
    return (changed: d['changed'] == true, version: v is num ? v.toInt() : baseVersion);
  }
}
