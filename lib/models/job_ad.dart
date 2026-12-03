import 'package:cloud_firestore/cloud_firestore.dart';

import '../features/vacancies/domain/job_vacancy.dart';

/// Эълон тури — иш, хизмат, оддий эълон (Иш топ doskasi).
enum AdKind { work, service, ad }

extension AdKindX on AdKind {
  String get key {
    switch (this) {
      case AdKind.work:
        return 'work';
      case AdKind.service:
        return 'service';
      case AdKind.ad:
        return 'ad';
    }
  }

  String get emoji {
    switch (this) {
      case AdKind.work:
        return '🔨';
      case AdKind.service:
        return '🛠️';
      case AdKind.ad:
        return '📢';
    }
  }

  String get label {
    switch (this) {
      case AdKind.work:
        return 'Иш бор';
      case AdKind.service:
        return 'Хизмат';
      case AdKind.ad:
        return 'Эълон';
    }
  }

  /// Шошилинч эълонлар учун кўриниш муддати (кун).
  static const int urgentExpiryDays = 2;

  /// Кўриниш муддати — кунда.
  int get expiresInDays {
    switch (this) {
      case AdKind.work:
        return 3;
      case AdKind.service:
        return 30;
      case AdKind.ad:
        return 14;
    }
  }

  /// Фойдаланувчи панелида яратиш mumkin bo'lgan turlar.
  static const List<AdKind> userPanelKinds = [
    AdKind.ad,
    AdKind.service,
  ];

  /// Шошилинч белгиси қўйиш мумкин бўлган турлар (эски «Иш» эълонлари учун ham).
  bool get supportsUrgent => this == AdKind.work || this == AdKind.ad;

  /// Янги эълон формасида шошилинч — фақат «Эълон» учун.
  bool get userCanMarkUrgent => this == AdKind.ad;

  static AdKind parse(String? key) {
    switch (key) {
      case 'service':
        return AdKind.service;
      case 'ad':
      case 'announcement':
        return AdKind.ad;
      case 'work':
        return AdKind.work;
      default:
        // Legacy `sell` ва noma'lum type — doskaga kirmaydi; fallback.
        return AdKind.work;
    }
  }

  /// Doskaga (va admin «Эълонлар ва хизматлар» bo'limiga) kiradigan `ads`
  /// turlari — YAGONA manba: ekran filtri, admin nishoni va admin so'rovi
  /// shundan oladi.
  static const List<String> jobsBoardTypes = ['work', 'service', 'ad'];

  /// `cheap_product`, legacy `sell` va boshqa turlar doskaga kirmaydi.
  static bool isJobsBoardType(String? type) => jobsBoardTypes.contains(type);
}

/// `ads` collection — иш / хизмат / эълон (mini-OLX).
class JobAd {
  const JobAd({
    required this.id,
    required this.type,
    required this.text,
    required this.authorName,
    required this.authorPhone,
    required this.address,
    required this.isUrgent,
    required this.status,
    this.title = '',
    this.priceText = '',
    this.expiresAt,
    this.createdAt,
    this.editedAt,
    this.moderatedAt,
    this.adminNote = '',
    this.moderatedBy = '',
    this.districtId = '',
    this.regionId = '',
    this.vacancy,
  });

  /// «Вакансиялар» (эга 2026-11-28): type `work` + сервер ёзган `vacancy`; бошқаларда `null`.
  final JobVacancy? vacancy;

  /// Тузилмали иш берувчи вакансияси (эски «Иш бор» эълонлари эмас).
  bool get isVacancy => type == 'work' && vacancy != null;

  final String id;

  /// `work` | `service` | `ad`.
  final String type;
  final String text;

  /// Қисқа сарлавҳа (ихтиёрий) — янги эълонлар учун.
  final String title;

  /// Нарх кўриниши (ихтиёрий) — "200 000 сўм", "Шартномавий".
  final String priceText;

  final String authorName;
  final String authorPhone;
  final String address;
  final bool isUrgent;

  /// `pending` | `active` | `completed` | `blocked` | `inactive` (эга ўзи яширган, эга 2026-12-03).
  final String status;

  /// Эга яширган эълон ҳолати (rules `adOwnerPatchOk`: эга фақат `active` ↔ `inactive`).
  static const statusHidden = 'inactive';

  /// Эга яшириш/кўрсатиш тугмасини кўрадими — фақат фаол ёки ўзи яширган эълонда.
  static bool ownerCanToggleHidden(String status) => status == 'active' || status == statusHidden;

  bool get isHiddenByOwner => status == statusHidden;
  final DateTime? expiresAt;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final DateTime? moderatedAt;
  final String adminNote;
  final String moderatedBy;

  /// Эълон эгасининг ҳудуди — бош саҳифадаги 2/3-бўлимларни филтрлаш
  /// учун. `submitJobAd` (CF) серверда ёзади; эски ёзувларда бўш.
  final String districtId;
  final String regionId;

  static bool isJobsBoardType(String? type) => AdKindX.isJobsBoardType(type);

  /// Қаранг: [AdKindX.jobsBoardTypes].
  static const List<String> jobsBoardTypes = AdKindX.jobsBoardTypes;

  AdKind get kind => AdKindX.parse(type);

  bool get isWork => kind == AdKind.work;
  bool get isService => kind == AdKind.service;
  bool get isAnnouncement => kind == AdKind.ad;

  bool get supportsUrgent => kind.supportsUrgent;

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) return false;
    return exp.isBefore(DateTime.now());
  }

  String get titleOrText =>
      title.trim().isEmpty ? text : title.trim();

  /// Эълон joylangan sana — `кун/ой/йил`.
  String get postedDateLabel {
    final ts = createdAt;
    if (ts == null) return '';
    final d = ts.day.toString().padLeft(2, '0');
    final m = ts.month.toString().padLeft(2, '0');
    return '$d/$m/${ts.year}';
  }

  String get displayText => text;

  /// "5 дақ. олдин" / "2 соат олдин" / "3 кун олдин".
  String get timeAgo {
    final ts = createdAt;
    if (ts == null) return '';
    final diff = DateTime.now().difference(ts);
    if (diff.inMinutes < 1) return 'ҳозиргина';
    if (diff.inMinutes < 60) return '${diff.inMinutes} дақ.';
    if (diff.inHours < 24) return '${diff.inHours} соат';
    return '${diff.inDays} кун';
  }

  /// Admin kartochka: muddat qoldi.
  String get expiresLabel {
    final exp = expiresAt;
    if (exp == null) return 'Муддатсiz';
    if (isExpired) return 'Муддати tugagan';
    final days = exp.difference(DateTime.now()).inDays;
    if (days <= 0) {
      final hours = exp.difference(DateTime.now()).inHours;
      return hours <= 0 ? 'Бугун tugaydi' : '$hours soat qoldi';
    }
    return '$days kun qoldi';
  }

  factory JobAd.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const <String, dynamic>{};
    return JobAd(
      id: doc.id,
      type: (d['type'] ?? 'work') as String,
      text: (d['text'] ?? '') as String,
      title: (d['title'] ?? '') as String,
      priceText: (d['priceText'] ?? '') as String,
      authorName: (d['authorName'] ?? '') as String,
      authorPhone: (d['authorPhone'] ?? '') as String,
      address: (d['address'] ?? '') as String,
      isUrgent: d['isUrgent'] == true,
      status: (d['status'] ?? 'active') as String,
      expiresAt: (d['expiresAt'] as Timestamp?)?.toDate(),
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
      editedAt: (d['editedAt'] as Timestamp?)?.toDate(),
      moderatedAt: (d['moderatedAt'] as Timestamp?)?.toDate(),
      adminNote: (d['adminNote'] ?? '') as String,
      moderatedBy: (d['moderatedBy'] ?? '') as String,
      districtId: ((d['districtId'] ?? '') as String).trim(),
      regionId: ((d['regionId'] ?? '') as String).trim(),
      vacancy: d['type'] == 'work' ? JobVacancy.tryParse(d['vacancy']) : null,
    );
  }
}
