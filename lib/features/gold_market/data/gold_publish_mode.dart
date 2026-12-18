import 'package:cloud_firestore/cloud_firestore.dart';

/// Тилла эълони нашрдан кейин қачон кўринади — изоҳ матни `settings/app.shopItemAutoApprove` га қараб (эга 2026-12-18:
/// тилла ҳам умумий авто тасдиқда, «а» вариант): авто — «бир неча сониядан кейин бозорда кўринади», қўлда ёки ўқиб
/// бўлмаса — «текширувдан кейин чиқади» (сервер ҳам шу майдонни ишлатади: йўқ = қўлда). Сеансда бир марта ўқилади.
class GoldPublishMode {
  GoldPublishMode._();

  static Future<bool>? _auto;
  static bool? _value;

  /// Тест учун: ўқиш манбаи ([debugReset] билан тозаланади).
  static Future<bool> Function()? debugLoader;

  /// Форма очилганда бошланади (олдиндан ўқиш) — нашрдан кейинги ойна [cached] ни кутмасдан олади.
  static Future<bool> isAuto() => _auto ??= (debugLoader ?? _load)().then((v) => _value = v);

  /// Ўқилган қиймат; ҳали ўқилмаган бўлса — `false` («текширувдан кейин чиқади»).
  static bool get cached => _value ?? false;

  static String hintKey(bool auto) => auto ? 'gold_review_auto' : 'gold_review_moderation';

  static void debugReset() {
    _auto = null;
    _value = null;
    debugLoader = null;
  }

  static Future<bool> _load() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('settings')
          .doc('app')
          .get()
          .timeout(const Duration(seconds: 3));
      return snap.data()?['shopItemAutoApprove'] == true;
    } catch (_) {
      return false;
    }
  }
}
