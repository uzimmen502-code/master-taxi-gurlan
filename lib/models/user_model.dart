import 'package:cloud_firestore/cloud_firestore.dart';

import 'user_address.dart';

/// Firestore'dagi `users/{phoneDigits}` hujjati.
class UserModel {
  final String id;
  final String name;
  final String phone;
  final String gender;

  /// `users.gender` ҳужжатда ҳақиқатан белгиланганми ('male' / 'female'). [gender] майдони йўқ бўлса ҳам 'male'
  /// қайтаради (эски сукут) — мажбурий «ёш ва жинс» ойнаси (эга 2026-12-17) шунга қарайди. Қўлда яратилган
  /// модел — `true` (ойна чиқмайди).
  final bool genderSet;
  final String role;
  final String birthDate;

  /// Структурaланган манзил — UI ва курьер учун.
  /// Эски `address` (String) — обратной совместимости учун сақланади.
  final UserAddress address;
  final String addressLegacy;

  final int bonusBalance;

  /// AVA бонуси (рағбат) — фақат AVA дўконида, нақдга ечилмайди. Ҳамёнда `bonusBalance` билан
  /// БИРГА кўрсатилади (эга 2026-11-02), лекин тўлов текширувларида ҲИСОБГА ОЛИНМАЙДИ.
  final int incentiveBalance;

  /// Ҳамёнда кўрсатиладиган умумий сумма (шахсий пул + AVA бонуси).
  int get walletDisplayTotal => bonusBalance + incentiveBalance;

  /// Profil rasmi (Storage URL) — «Мен» qarindosh yozuvi bilan sinxron.
  final String photoUrl;

  final String photoPath;

  /// Умумий янгиликларни охирги марта ўқиган вақт.
  final DateTime? lastNewsReadAt;

  /// Буюртма хабарларини охирги марта ўқиган вақт.
  final DateTime? lastOrderNewsReadAt;

  /// «Хабарлар» таби (мурожаат + чат) охирги марта ўқилган вақт.
  final DateTime? lastMessagesReadAt;

  /// Home badge: шахсий (dialog/order/support) ўқилмаганлар сони (CF + recompute).
  final int? homeBadgePersonal;

  /// Home badge: охирги кўрилган broadcastSeq (`config/home_news_badge`).
  final int? lastSeenBroadcastSeq;

  /// Configuration-driven platforma geo ID'lari.
  /// [regionId]/[districtId] — hisobot/dashboard; [serviceAreaId] — FAQAT
  /// xizmat mavjudligini aniqlash (Home dinamik).
  final String regionId;
  final String districtId;
  final String serviceAreaId;

  const UserModel({
    required this.id,
    this.name = '',
    this.phone = '',
    this.gender = 'male',
    this.genderSet = true,
    this.role = 'user',
    this.birthDate = '',
    this.address = const UserAddress(),
    this.addressLegacy = '',
    this.bonusBalance = 0,
    this.incentiveBalance = 0,
    this.photoUrl = '',
    this.photoPath = '',
    this.lastNewsReadAt,
    this.lastOrderNewsReadAt,
    this.lastMessagesReadAt,
    this.homeBadgePersonal,
    this.lastSeenBroadcastSeq,
    this.regionId = '',
    this.districtId = '',
    this.serviceAreaId = '',
  });

  /// Манзил тўлдирилганми? (4 та мажбурий майдон).
  bool get hasCompleteAddress => address.isComplete;

  bool get hasBirthDate => birthDate.trim().isNotEmpty;

  /// UI'да кўрсатиш учун — янги ёки эски.
  String get addressDisplay {
    if (address.isComplete) return address.formatted;
    return addressLegacy;
  }

  factory UserModel.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const <String, dynamic>{};
    return UserModel(
      id: doc.id,
      name: d['name'] ?? '',
      phone: d['phone'] ?? '',
      gender: d['gender'] ?? 'male',
      genderSet: d['gender'] == 'male' || d['gender'] == 'female',
      role: d['role'] ?? 'user',
      birthDate: (d['birthDate'] ?? '') as String,
      address: UserAddress.fromMap(d['address'] as Map<String, dynamic>?),
      addressLegacy: (d['address'] is String)
          ? (d['address'] as String)
          : (d['legacyAddress'] ?? '') as String,
      bonusBalance: (d['bonusBalance'] as num?)?.toInt() ?? 0,
      incentiveBalance: (d['incentiveBalance'] as num?)?.toInt() ?? 0,
      photoUrl: (d['photoUrl'] ?? d['avatar'] ?? '') as String,
      photoPath: (d['photoPath'] ?? '') as String,
      lastNewsReadAt: (d['lastNewsReadAt'] as Timestamp?)?.toDate(),
      lastOrderNewsReadAt: (d['lastOrderNewsReadAt'] as Timestamp?)?.toDate(),
      lastMessagesReadAt: (d['lastMessagesReadAt'] as Timestamp?)?.toDate(),
      homeBadgePersonal: (d['homeBadgePersonal'] as num?)?.toInt(),
      lastSeenBroadcastSeq: (d['lastSeenBroadcastSeq'] as num?)?.toInt(),
      regionId: (d['regionId'] ?? '') as String,
      districtId: (d['districtId'] ?? '') as String,
      serviceAreaId: (d['serviceAreaId'] ?? '') as String,
    );
  }
}
