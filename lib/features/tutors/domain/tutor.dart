import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../tutor_catalog.dart';

/// «Ўқув марказлари ва репетиторлар» (эга 2026-11-28) — моделлар ва тоза мантиқ (тестланади).
/// Маълумот: оммавий `tutor_cards_v2/{tc_…}` (эга 2026-12-15, махфийлик S4; эски `tutor_cards/{phone}` — эски
/// APK'лар учун), эгасининг `tutor_profiles/{phone}`, `tutor_stats/{phone}` (сервер `functions/tutors.js` ёзади;
/// илова фақат ўқийди).

int _i(Object? v) => v is num ? v.toInt() : 0;
String _s(Object? v) => v == null ? '' : '$v';
List<String> _list(Object? v) => [for (final x in (v is List ? v : const [])) '$x'];
DateTime? _date(Object? v) => v is Timestamp ? v.toDate() : null;

@immutable
class TutorTelegram {
  const TutorTelegram({required this.kind, required this.username, required this.url});

  /// `public` (@username: канал/гуруҳ/шахсий профил) | `private` (таклиф ҳаволаси).
  final String kind;
  final String username;
  final String url;

  static TutorTelegram? fromMap(Object? m) {
    if (m is! Map) return null;
    final url = _s(m['url']);
    if (!url.startsWith('https://t.me/')) return null;
    return TutorTelegram(kind: _s(m['kind']), username: _s(m['username']), url: url);
  }
}

/// Бир соатлик дарс нархлари (бутун сўм; 0 — кўрсатилмаган).
@immutable
class TutorPrices {
  const TutorPrices({
    this.individualOnline = 0,
    this.individualOffline = 0,
    this.groupOnline = 0,
    this.groupOffline = 0,
  });

  final int individualOnline;
  final int individualOffline;
  final int groupOnline;
  final int groupOffline;

  factory TutorPrices.fromMap(Object? m) {
    final d = m is Map ? m : const {};
    return TutorPrices(
      individualOnline: _i(d['individualOnline']),
      individualOffline: _i(d['individualOffline']),
      groupOnline: _i(d['groupOnline']),
      groupOffline: _i(d['groupOffline']),
    );
  }

  int valueOf(String key) => switch (key) {
        'individualOnline' => individualOnline,
        'individualOffline' => individualOffline,
        'groupOnline' => groupOnline,
        _ => groupOffline,
      };

  Map<String, int> toMap() => {for (final k in kTutorPriceKeys) k: valueOf(k)};

  int get min {
    final v = [for (final k in kTutorPriceKeys) valueOf(k)].where((x) => x > 0);
    return v.isEmpty ? 0 : v.reduce((a, b) => a < b ? a : b);
  }
}

/// Карточкада кўрсатиладиган нарх қаторлари (эга: якка/гуруҳ ва онлайн/офлайн фарқ қилса — алоҳида;
/// бир хил бўлса — битта қатор). Натижа: (lessonKind: individual|group, format: online|offline|any, price).
List<({String lesson, String format, int price})> tutorPriceRows(TutorPrices p) {
  final out = <({String lesson, String format, int price})>[];
  for (final lesson in const ['individual', 'group']) {
    final on = p.valueOf('${lesson}Online');
    final off = p.valueOf('${lesson}Offline');
    if (on > 0 && on == off) {
      out.add((lesson: lesson, format: 'any', price: on));
    } else {
      if (off > 0) out.add((lesson: lesson, format: 'offline', price: off));
      if (on > 0) out.add((lesson: lesson, format: 'online', price: on));
    }
  }
  return out;
}

@immutable
class TutorCertificate {
  const TutorCertificate({required this.subject, required this.type, required this.level});
  final String subject;
  final String type;
  final String level;

  Map<String, String> toMap() => {'subject': subject, 'type': type, 'level': level};

  /// Бузуқ/номаълум ёзувлар ташланади (сервер каталоги — [kTutorCerts]).
  static List<TutorCertificate> listFrom(Object? v) => [
        for (final m in (v is List ? v : const []))
          if (m is Map && (kTutorCerts['${m['subject']}']?['${m['type']}']?.contains('${m['level']}') ?? false))
            TutorCertificate(subject: '${m['subject']}', type: '${m['type']}', level: '${m['level']}'),
      ];

  @override
  bool operator ==(Object other) =>
      other is TutorCertificate && other.subject == subject && other.type == type && other.level == level;
  @override
  int get hashCode => Object.hash(subject, type, level);
}

@immutable
class TutorCard {
  const TutorCard({
    required this.id,
    required this.fullName,
    this.photoUrl = '',
    this.subjects = const [],
    this.titles = const [],
    this.certificates = const [],
    this.centerKind = 'independent',
    this.centerName = '',
    this.scope = 'district',
    this.districtId = '',
    this.regionId = '',
    this.lessonMode = 'offline',
    this.prices = const TutorPrices(),
    this.telegram,
    this.subscribers,
    this.subscribersCheckedAt,
    this.hasPhone = false,
  });

  final String id;
  final String fullName;
  final String photoUrl;
  final List<String> subjects;
  final List<String> titles;

  /// Фан бўйича сертификат/даража (ўқитувчи маълумоти, эга 2026-11-29).
  final List<TutorCertificate> certificates;
  final String centerKind;
  final String centerName;
  final String scope;
  final String districtId;
  final String regionId;
  final String lessonMode;
  final TutorPrices prices;
  final TutorTelegram? telegram;

  /// Telegram обуначилари — сервер олган сон; `null` = ҳали аниқланмаган (эга: «0» кўрсатилмайди).
  final int? subscribers;
  final DateTime? subscribersCheckedAt;
  final bool hasPhone;

  bool get isCenter => centerKind == 'center' && centerName.isNotEmpty;

  /// [id] — ҳужжат ID'си. v2 карточкада (`tutor_cards_v2/{cardId}`, эга 2026-12-15) `tutorId` майдони = ноаниқ
  /// `tc_…` ID — алоқа (`tutor_contacts_v2/{tutorId}`) ва `tutorTrack` шу билан; майдон бўлмаса — ҳужжат ID'си.
  static TutorCard? tryFromMap(String id, Map<String, dynamic> d) {
    final name = _s(d['fullName']).trim();
    if (name.isEmpty) return null;
    final tg = d['tg'] is Map ? d['tg'] as Map : const {};
    final subs = tg['subscribers'];
    final tutorId = d['tutorId'] is String ? (d['tutorId'] as String).trim() : '';
    return TutorCard(
      id: tutorId.isNotEmpty ? tutorId : id,
      fullName: name,
      photoUrl: _s(d['photoUrl']),
      subjects: _list(d['subjects']),
      titles: _list(d['titles']),
      certificates: TutorCertificate.listFrom(d['certificates']),
      centerKind: _s(d['centerKind']),
      centerName: _s(d['centerName']),
      scope: _s(d['scope']),
      districtId: _s(d['districtId']),
      regionId: _s(d['regionId']),
      lessonMode: _s(d['lessonMode']),
      prices: TutorPrices.fromMap(d['prices']),
      telegram: TutorTelegram.fromMap(d['telegram']),
      subscribers: subs is num ? subs.toInt() : null,
      subscribersCheckedAt: _date(tg['checkedAt']),
      hasPhone: d['hasPhone'] == true,
    );
  }
}

/// Эгасининг тўлиқ профили (`tutor_profiles/{phone}`): форма ва кабинет учун.
@immutable
class TutorProfile {
  const TutorProfile({
    required this.card,
    this.phone = '',
    this.telegramRaw = '',
    this.adminHidden = false,
    this.ownerHidden = false,
    this.ownerDeleted = false,
    this.listed = true,
    this.freeUntil,
    this.paidUntil,
    this.tgStatus = '',
  });

  final TutorCard card;
  final String phone;
  final String telegramRaw;
  final bool adminHidden;

  /// Эганинг ўз танлови (`ownerState`, эга 2026-12-03): вақтинча яширган / ўчирган. Майдон йўқ (эски) — фаол.
  final bool ownerHidden;
  final bool ownerDeleted;
  final bool listed;
  final DateTime? freeUntil;
  final DateTime? paidUntil;
  final String tgStatus;

  static TutorProfile? tryFromMap(String id, Map<String, dynamic> d) {
    final card = TutorCard.tryFromMap(id, d);
    if (card == null) return null;
    final tg = d['tg'] is Map ? d['tg'] as Map : const {};
    return TutorProfile(
      card: TutorCard(
        id: card.id,
        fullName: card.fullName,
        photoUrl: card.photoUrl,
        subjects: card.subjects,
        titles: card.titles,
        certificates: card.certificates,
        centerKind: card.centerKind,
        centerName: card.centerName,
        scope: card.scope,
        districtId: card.districtId,
        regionId: card.regionId,
        lessonMode: card.lessonMode,
        prices: card.prices,
        telegram: card.telegram,
        subscribers: card.subscribers,
        subscribersCheckedAt: card.subscribersCheckedAt,
        hasPhone: _s(d['phone']).isNotEmpty,
      ),
      phone: _s(d['phone']),
      telegramRaw: card.telegram?.url ?? '',
      adminHidden: d['adminState'] == 'hidden',
      ownerHidden: d['ownerState'] == 'hidden',
      ownerDeleted: d['ownerState'] == 'deleted',
      listed: d['listed'] != false,
      freeUntil: _date(d['freeUntil']),
      paidUntil: _date(d['paidUntil']),
      tgStatus: _s(tg['status']),
    );
  }
}

@immutable
class TutorStats {
  const TutorStats({this.views = 0, this.tgClicks = 0, this.phoneClicks = 0});
  final int views;
  final int tgClicks;
  final int phoneClicks;

  factory TutorStats.fromMap(Map<String, dynamic>? d) => TutorStats(
        views: _i(d?['views']),
        tgClicks: _i(d?['tgClicks']),
        phoneClicks: _i(d?['phoneClicks']),
      );
}

// ─── Ҳудуд, филтр ва тартиб (тоза; тестланади) ─────────────────────────────

/// Ҳудуд танлови: `mine` — фойдаланувчи ҳудуди, `other` — танланган бошқа туман, `republic` — бутун Республика.
enum TutorAreaMode { mine, other, republic }

/// Дарс шакли филтри.
enum TutorModeFilter { all, online, offline }

/// Тартиб: тавсия (ҳудуд → кунлик айланиш), нарх (арзонидан), обуначилар (кўпидан).
enum TutorSort { recommended, price, subscribers }

/// Firestore сўрови калитлари (сервер `queryKeysFor` / `listKeysOf` билан бир хил шакл).
List<String> tutorQueryKeys(String subject, {String districtId = '', String regionId = '', bool republic = false}) {
  if (republic) return ['$subject|all'];
  return [
    if (districtId.isNotEmpty) '$subject|d:$districtId',
    if (regionId.isNotEmpty) '$subject|r:$regionId',
    '$subject|uz',
    '$subject|on',
  ];
}

/// Ҳудуд даражаси: 0 — шу туман, 1 — шу вилоят, 2 — Республика бўйлаб, 3 — бошқа ҳудуддан (онлайн).
int tutorTier(TutorCard c, {String districtId = '', String regionId = ''}) {
  if (districtId.isNotEmpty && c.districtId == districtId) return 0;
  if (regionId.isNotEmpty && c.regionId == regionId) return 1;
  if (c.scope == 'republic') return 2;
  return 3;
}

/// Кунлик айланиш калити (FNV-1a 32): бир кун ичида тартиб барқарор, эртасига ўзгаради — бир хил ўқитувчилар
/// доим тепада турмайди (эга 2026-11-28 таклифга розилик).
int tutorDailyRank(String id, String dayKey) {
  var h = 0x811C9DC5;
  for (final c in '$id|$dayKey'.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

String tutorDayKey(DateTime now) {
  final t = now.toUtc().add(const Duration(hours: 5)); // Тошкент
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

/// Филтрлаш + тартиблаш (сервер тартибини ўзгартирмайди — фақат шу фойдаланувчи кўриниши).
List<TutorCard> arrangeTutors(
  List<TutorCard> cards, {
  required String dayKey,
  String districtId = '',
  String regionId = '',
  String query = '',
  TutorModeFilter mode = TutorModeFilter.all,
  TutorSort sort = TutorSort.recommended,
}) {
  final q = query.trim().toLowerCase();
  final list = [
    for (final c in cards)
      if ((q.isEmpty || c.fullName.toLowerCase().contains(q) || c.centerName.toLowerCase().contains(q)) &&
          switch (mode) {
            TutorModeFilter.all => true,
            TutorModeFilter.online => tutorOffersOnline(c.lessonMode),
            TutorModeFilter.offline => tutorOffersOffline(c.lessonMode),
          })
        c,
  ];
  int byRec(TutorCard a, TutorCard b) {
    final t = tutorTier(a, districtId: districtId, regionId: regionId)
        .compareTo(tutorTier(b, districtId: districtId, regionId: regionId));
    if (t != 0) return t;
    return tutorDailyRank(a.id, dayKey).compareTo(tutorDailyRank(b.id, dayKey));
  }

  list.sort((a, b) {
    switch (sort) {
      case TutorSort.recommended:
        return byRec(a, b);
      case TutorSort.price:
        final pa = a.prices.min, pb = b.prices.min;
        if (pa != pb) {
          if (pa == 0) return 1;
          if (pb == 0) return -1;
          return pa.compareTo(pb);
        }
        return byRec(a, b);
      case TutorSort.subscribers:
        final sa = a.subscribers, sb = b.subscribers;
        if (sa != sb) {
          if (sa == null) return 1;
          if (sb == null) return -1;
          return sb.compareTo(sa);
        }
        return byRec(a, b);
    }
  });
  return list;
}

/// Telegram ҳаволаси клиент текшируви (сервер `parseTelegram` билан бир хил қоида; ЯКУНИЙ текширув — серверда).
bool tutorTelegramLooksValid(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return true;
  final bare = s.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '').replaceFirst(
        RegExp(r'^(www\.)?(t|telegram)\.me/', caseSensitive: false),
        '',
      );
  final inv = RegExp(r'^(?:\+|joinchat/)([^/?#\s]+)', caseSensitive: false).firstMatch(bare);
  if (inv != null) return RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(inv.group(1)!);
  final name = bare.replaceFirst('@', '').split(RegExp(r'[/?#]')).first;
  return RegExp(r'^[A-Za-z][A-Za-z0-9_]{3,31}$').hasMatch(name);
}
