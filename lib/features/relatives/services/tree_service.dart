import 'package:cloud_functions/cloud_functions.dart';

/// Nasab daraxti — global graf. `ensureMyTree` — komponent + "Men" tuguni + mavjud qarindoshlar migratsiyasi
/// (server-avtoritet, idempotent). Profil sinxroni shu yerdan chaqiradi. Qolgan amallar — [FamilyApi]
/// (`data/family_api.dart`, S2): eski `sendLinkInvite` / `respondLinkInvite` / `mergeTreePersons` /
/// `addRelativePerson` / `deleteRelativePerson` / `saveNode` / `undoOperation` klient chaqiruvlari olib tashlandi.
class TreeService {
  TreeService._();

  static final FirebaseFunctions _fn = FirebaseFunctions.instance;

  /// { ok, componentId, personId, migrated }
  static Future<Map<String, dynamic>> ensureMyTree() async {
    final res = await _fn.httpsCallable('ensureMyTree').call();
    return Map<String, dynamic>.from(res.data as Map);
  }
}
