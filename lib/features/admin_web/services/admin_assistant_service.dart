// Админ — «AVA AI» созламалари callable'лари (default codebase, us-central1; эга 2026-12-15, С7):
// `assistantAdminGetSettings` (ўқиш) ва `assistantAdminUpdateSettings` (фақат ўзгарган майдонлар).
// `settings/assistant` клиентга ёпиқ — ўқиш/ёзиш, рухсат ва audit СЕРВЕРДА (44-банд).

import 'package:cloud_functions/cloud_functions.dart';

import 'admin_callable.dart';

class AdminAssistantService {
  AdminAssistantService({AdminCallable? callable})
      : _call = callable ?? AdminCallable(FirebaseFunctions.instance);

  final AdminCallable _call;

  static const getName = 'assistantAdminGetSettings';
  static const updateName = 'assistantAdminUpdateSettings';

  /// Жорий (сукутлар қўшилган) қийматлар. Жавоб `{settings: {...}}` ёки майдонлар тўғридан-тўғри.
  Future<Map<String, dynamic>> load() async => settingsOf(await _call.call(getName, const {}));

  /// Фақат ўзгарган майдонлар: `{settings: {...}}`. Жавобда `settings` бўлса — янги қийматлар, бўлмаса `null`
  /// (чақирувчи қайта ўқийди).
  Future<Map<String, dynamic>?> update(Map<String, dynamic> changes) async {
    final res = await _call.call(updateName, {'settings': changes});
    final s = res['settings'];
    return s is Map ? s.map((k, v) => MapEntry(k.toString(), v)) : null;
  }

  static Map<String, dynamic> settingsOf(Map<String, dynamic> res) {
    final s = res['settings'];
    return s is Map ? s.map((k, v) => MapEntry(k.toString(), v)) : res;
  }
}
