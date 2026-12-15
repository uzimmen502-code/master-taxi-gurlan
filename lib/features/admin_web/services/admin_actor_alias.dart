import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

/// Админнинг ноаниқ «актёр» тахаллуси (махфийлик 2-қисм S2, эга 2026-12-15; шартнома
/// `docs/privacy2_contract.md` §4.5/§5): мижоз ёзадиган оммавий/рўйхатли ҳужжатлардаги `moderatedBy`,
/// `approvedBy`, `updatedBy` майдонларига админ ТЕЛЕФОНИ эмас, сервер берган `adm_<12 hex>` ёзилади.
/// Ҳақиқий телефон фақат сервернинг `admin_audit`ида (админ ўқийди).
///
/// Олиб бўлмаса (сервер ҳали янгиланмаган, тармоқ) — '' қайтади ва чақирувчи актёр майдонини ЁЗМАЙДИ:
/// телефон ҳеч қачон ёзилмайди (ўтиш даври fallback'и).
class AdminActorAlias {
  AdminActorAlias._();

  static final _re = RegExp(r'^adm_[0-9a-f]{12}$');
  static String? _cached;

  /// Тест учун: `getMyActorAlias` жавоби (callable ўрнига).
  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? callOverride;

  @visibleForTesting
  static void reset() => _cached = null;

  /// Сеанс давомида бир марта олинади (сервер ҳам бир марта яратади). Нотўғри шакл — '' (телефонга ўхшаш қиймат
  /// ҳеч қачон ёзилмасин).
  static Future<String> current() async {
    final c = _cached;
    if (c != null) return c;
    try {
      final o = callOverride;
      Map<String, dynamic> data;
      if (o != null) {
        data = await o();
      } else {
        final res = await FirebaseFunctions.instance.httpsCallable('getMyActorAlias').call<Object?>(const {});
        data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : const {};
      }
      final alias = '${data['alias'] ?? ''}'.trim();
      if (data['ok'] == true && _re.hasMatch(alias)) {
        _cached = alias;
        return alias;
      }
      debugPrint('[AdminActorAlias] ADMIN_ACTOR_ALIAS_INVALID');
    } catch (e) {
      debugPrint('[AdminActorAlias] ADMIN_ACTOR_ALIAS_UNAVAILABLE: $e');
    }
    return '';
  }
}
