import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../../../core/utils/formatters.dart';
import '../models/wholesale_seller.dart';

/// `wholesale_sellers/{phone}` — Cloud Function йўқ, ҳаммаси Firestore Rules
/// орқали чекланади: эга фақат `pending` ҳолатда яратади, admin эса фақат
/// `approvalStatus`/`approvedAt`/`approvedBy`/`adminNote`ни ўзгартиради
/// (`firestore.rules`даги `wholesaleSellerApprovalPatchOnly()`).
class WholesaleSellersRepository {
  WholesaleSellersRepository({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('wholesale_sellers');

  DocumentReference<Map<String, dynamic>> get _appSettings =>
      _db.collection('settings').doc('app');

  /// `settings/app.wholesaleSellerAutoApprove` — admin ёққан/ўчирган
  /// ҚЎЛДА/АВТО тасдиқ ҳолати.
  Future<bool> isAutoApproveOn() async {
    try {
      final snap = await _appSettings.get();
      return snap.data()?['wholesaleSellerAutoApprove'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Рўйхатдан ўтиш — фақат телефон + компания номи (MVP). Аллақачон
  /// мавжуд бўлса (қайта уриниш) — устидан ёзмайди, ҳозирги ҳолатни олади.
  Future<WholesaleSeller> register({
    required String phone,
    required String companyName,
    String ownerName = '',
    String sellerType = '',
    String regionId = '',
    String districtId = '',
    String address = '',
    double? lat,
    double? lng,
    String chinaSellerType = '',
  }) async {
    final id = canonicalPhoneId(phone);
    final ref = _col.doc(id);
    final existing = await ref.get();
    if (existing.exists) {
      return WholesaleSeller.fromFirestore(existing);
    }
    final autoApproved = await isAutoApproveOn();
    final seller = WholesaleSeller(
      phone: id,
      companyName: companyName.trim(),
      ownerName: ownerName.trim(),
      sellerType: sellerType,
      regionId: regionId,
      districtId: districtId,
      address: address,
      lat: lat,
      lng: lng,
      chinaSellerType: chinaSellerType,
    );
    await ref.set(seller.toFirestoreCreate(autoApproved: autoApproved));
    final saved = await ref.get();
    return WholesaleSeller.fromFirestore(saved);
  }

  /// Эга — жўнатиш манзилини киритиш/ўзгартириш (эски сотувчилар учун ҳам).
  Future<void> updateShipFrom(WholesaleSeller seller) async {
    final id = canonicalPhoneId(seller.phone);
    if (id.isEmpty) return;
    await _col.doc(id).update(seller.toFirestoreShipFromUpdate());
  }

  /// Эга — Хитой бозоридаги турини белгилайди/ўзгартиради ('' — бўшатиш).
  /// Rules `wholesaleSellerOwnerUpdateOk` + `wholesaleChinaSellerTypeOk`.
  Future<void> updateChinaSellerType(String phone, String type) async {
    final id = canonicalPhoneId(phone);
    if (id.isEmpty) return;
    final t = WholesaleSeller.chinaSellerTypes.contains(type) ? type : '';
    await _col.doc(id).update({'chinaSellerType': t, 'updatedAt': FieldValue.serverTimestamp()});
  }

  /// S4: эга — «Ўзим етказаман» созламаси. Rules `wholesaleSellerOwnerUpdateOk` +
  /// `wholesaleSelfDeliveryOk`: ФАҚАТ `selfDelivery` (уч калит) ва `updatedAt`.
  Future<void> updateSelfDelivery(String phone, WholesaleSelfDeliverySettings settings) async {
    final id = canonicalPhoneId(phone);
    if (id.isEmpty) return;
    await _col.doc(id).update(selfDeliveryPatch(settings));
  }

  /// Ёзиладиган патч (соф, тестланади).
  static Map<String, dynamic> selfDeliveryPatch(WholesaleSelfDeliverySettings settings) => {
        'selfDelivery': settings.toFirestore(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// «Сотишни тўхтатиш / қайта бошлаш» (эга 2026-12-03) — `wholesaleSellerSetSelling` (CF): сервер эгаликни
  /// ва тугалланмаган буюртмани (`WHOLESALE_SELLER_HAS_OPEN_ORDERS`) текширади, маҳсулотларни яширади/тиклайди
  /// (ўчирмайди). `sellingPaused` майдонини клиент ёза олмайди (rules). Хато — [FirebaseFunctionsException].
  Future<void> setSelling({required bool selling, FirebaseFunctions? functions}) async {
    await (functions ?? FirebaseFunctions.instance)
        .httpsCallable('wholesaleSellerSetSelling')
        .call<Object?>({'selling': selling});
  }

  /// Рад этилган сотувчи маълумотини тузатиб қайта юборади (`rejected` →
  /// `pending`). Rules фақат шу ўтишга рухсат беради; бошқа ҳолатда
  /// (масалан тасдиқланган) `permission-denied` қайтади.
  Future<void> resubmit(WholesaleSeller seller) async {
    final id = canonicalPhoneId(seller.phone);
    if (id.isEmpty) return;
    await _col.doc(id).update(seller.toFirestoreResubmit());
  }

  Future<WholesaleSeller?> fetchByPhone(String phone) async {
    final id = canonicalPhoneId(phone);
    if (id.isEmpty) return null;
    final snap = await _col.doc(id).get();
    if (!snap.exists) return null;
    return WholesaleSeller.fromFirestore(snap);
  }

  /// «Сотувчилар» таби учун (эга, 2026-11-13): бир нечта сотувчи ID бўйича,
  /// 30 тадан бўлак (`whereIn` чеклови). Калит — каноник телефон. Ўқиш
  /// ҳаммага очиқ (rules `wholesale_sellers` read: true).
  Future<Map<String, WholesaleSeller>> fetchByIds(Iterable<String> phones) async {
    final ids = phones.map(canonicalPhoneId).where((e) => e.isNotEmpty).toSet().toList();
    final out = <String, WholesaleSeller>{};
    for (var i = 0; i < ids.length; i += 30) {
      final part = ids.sublist(i, i + 30 > ids.length ? ids.length : i + 30);
      final snap = await _col.where(FieldPath.documentId, whereIn: part).get();
      for (final d in snap.docs) {
        out[canonicalPhoneId(d.id)] = WholesaleSeller.fromFirestore(d);
      }
    }
    return out;
  }

  /// Ўз ҳолатини кузатиш (рўйхатдан ўтиш экрани — pending/approved/rejected).
  Stream<WholesaleSeller?> watchByPhone(String phone) {
    final id = canonicalPhoneId(phone);
    if (id.isEmpty) return Stream.value(null);
    return _col.doc(id).snapshots().map(
          (snap) => snap.exists ? WholesaleSeller.fromFirestore(snap) : null,
        );
  }

  /// Admin — тасдиқлаш кутаётганлар рўйхати.
  Stream<List<WholesaleSeller>> watchPendingForAdmin() {
    return _col
        .where('approvalStatus', isEqualTo: WholesaleSeller.statusPending)
        .snapshots()
        .map((snap) {
      final list = snap.docs.map(WholesaleSeller.fromFirestore).toList();
      list.sort((a, b) {
        final at = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bt = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bt.compareTo(at);
      });
      return list;
    });
  }

  /// Admin — барча сотувчилар (модерация экрани учун, лимит 500).
  Stream<List<WholesaleSeller>> watchAllForAdmin({int limit = 500}) {
    return _col.limit(limit).snapshots().map((snap) {
      final list = snap.docs.map(WholesaleSeller.fromFirestore).toList();
      list.sort((a, b) {
        final at = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bt = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bt.compareTo(at);
      });
      return list;
    });
  }

  /// Admin — тасдиқлаш. [adminId] — админ тахаллуси `adm_…` (`AdminActorAlias`, эга 2026-12-15; телефон эмас);
  /// бўш бўлса `approvedBy` ёзилмайди.
  Future<void> approve(String phone, {required String adminId}) async {
    final id = canonicalPhoneId(phone);
    await _col.doc(id).update({
      'approvalStatus': WholesaleSeller.statusApproved,
      'approvedAt': FieldValue.serverTimestamp(),
      if (adminId.isNotEmpty) 'approvedBy': adminId,
    });
  }

  /// Admin — рад этиш (изоҳ билан). [adminId] — [approve] даги каби.
  Future<void> reject(
    String phone, {
    required String adminId,
    String note = '',
  }) async {
    final id = canonicalPhoneId(phone);
    await _col.doc(id).update({
      'approvalStatus': WholesaleSeller.statusRejected,
      'approvedAt': FieldValue.serverTimestamp(),
      if (adminId.isNotEmpty) 'approvedBy': adminId,
      'adminNote': note,
    });
  }
}
