import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:image_picker/image_picker.dart';

import '../ads/services/ads_storage_service.dart';

/// Ягона жойдаги давр (Тошкент кунлари `YYYY-MM-DD`, иккаласи ҳам киради).
typedef SplashSlotRange = ({String startDay, String endDay});

SplashSlotRange? _rangeOf(Object? v) => v is Map && v['startDay'] is String && v['endDay'] is String
    ? (startDay: v['startDay'] as String, endDay: v['endDay'] as String)
    : null;

/// Пуллик splash реклама — мижоз хизмати (эга 2026-11-28). Нарх, тўлов, ҳолат — ФАҚАТ сервер
/// (`functions/splash_ads.js`): клиент нарх ҳисобламайди, фақат кўрсатади.
class SplashAdPurchaseInfo {
  const SplashAdPurchaseInfo({
    required this.available,
    this.durations = const [1, 3, 5, 7],
    this.perDay = const {},
    this.tariffVersion = 0,
    this.balance = 0,
    this.maxDistricts = 10,
    this.maxStartAheadDays = 60,
    this.today = '',
    this.exclusive = false,
    this.areaLevels = const ['district', 'region', 'republic'],
    this.busyDays = const [],
    this.suggestions = const {},
  });

  final bool available;

  /// Ягона жой (эга 2026-12-01: «фақат битта реклама», «фақат бутун республикага»): бир кунга битта реклама.
  final bool exclusive;

  /// Сотиладиган ҳудуд даражалари (ягона жойда — фақат `republic`).
  final List<String> areaLevels;

  /// Банд кунлар (саралган, бугундан) — календарда танлаб бўлмайди.
  final List<String> busyDays;

  /// Ҳар муддат (кун) учун энг яқин бўш давр; бўш давр йўқ — `null`.
  final Map<int, SplashSlotRange?> suggestions;

  /// [startDay] дан [days] кун — банд кунга тушмайдими (фақат кўрсатиш учун; сервер барибир текширади).
  bool rangeFree(String startDay, int days) {
    if (!exclusive || busyDays.isEmpty) return true;
    final s = DateTime.tryParse(startDay);
    if (s == null) return false;
    final busy = busyDays.toSet();
    for (var i = 0; i < days; i++) {
      final d = DateTime(s.year, s.month, s.day + i);
      final k = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      if (busy.contains(k)) return false;
    }
    return true;
  }
  final List<int> durations;

  /// Кунлик нарх даража бўйича: `district` (бир туман), `region`, `republic` — бутун сўм.
  final Map<String, int> perDay;
  final int tariffVersion;
  final int balance;
  final int maxDistricts;
  final int maxStartAheadDays;

  /// Сервер куни (Тошкент) `YYYY-MM-DD`.
  final String today;

  factory SplashAdPurchaseInfo.fromMap(Map m) => SplashAdPurchaseInfo(
        available: m['available'] == true,
        durations: [if (m['durations'] is List) for (final x in m['durations'] as List) if (x is num) x.toInt()],
        perDay: {
          if (m['perDay'] is Map)
            for (final e in (m['perDay'] as Map).entries)
              if (e.value is num) '${e.key}': (e.value as num).toInt(),
        },
        tariffVersion: (m['tariffVersion'] as num?)?.toInt() ?? 0,
        balance: (m['balance'] as num?)?.toInt() ?? 0,
        maxDistricts: (m['maxDistricts'] as num?)?.toInt() ?? 10,
        maxStartAheadDays: (m['maxStartAheadDays'] as num?)?.toInt() ?? 60,
        today: '${m['today'] ?? ''}',
        exclusive: m['exclusive'] == true,
        areaLevels: m['areaLevels'] is List && (m['areaLevels'] as List).isNotEmpty
            ? [for (final x in m['areaLevels'] as List) '$x']
            : const ['district', 'region', 'republic'],
        busyDays: [if (m['busyDays'] is List) for (final x in m['busyDays'] as List) if (x is String) x],
        suggestions: {
          if (m['suggestions'] is Map)
            for (final e in (m['suggestions'] as Map).entries)
              if (int.tryParse('${e.key}') != null) int.parse('${e.key}'): _rangeOf(e.value),
        },
      );
}

class SplashAdQuote {
  const SplashAdQuote({
    required this.amount,
    required this.pricePerDay,
    required this.balance,
    required this.sufficient,
    this.tariffVersion = 0,
    this.slotFree,
    this.proposal,
  });

  final int amount;

  /// Ягона жой: танланган кунлар бўшми (`null` — бошқа жой); банд бўлса [proposal] — навбатдаги бўш давр.
  final bool? slotFree;
  final SplashSlotRange? proposal;
  final int pricePerDay;
  final int balance;
  final bool sufficient;
  final int tariffVersion;

  factory SplashAdQuote.fromMap(Map m) => SplashAdQuote(
        amount: (m['amount'] as num?)?.toInt() ?? 0,
        pricePerDay: (m['pricePerDay'] as num?)?.toInt() ?? 0,
        balance: (m['balance'] as num?)?.toInt() ?? 0,
        sufficient: m['sufficient'] == true,
        tariffVersion: (m['tariffVersion'] as num?)?.toInt() ?? 0,
        slotFree: m['slotFree'] is bool ? m['slotFree'] as bool : null,
        proposal: _rangeOf(m['proposal']),
      );
}

/// Пуллик реклама жойлари (сервер `splash_ads.js` PLACEMENTS; эга 2026-11-29). Бир харид механизми.
abstract final class AdPlacementIds {
  /// Илова очилишидаги splash (эски сўровларда майдон йўқ = шу).
  static const splash = 'splash';

  /// Бош экран тепа банери (ҳамён/баннер жойи).
  static const homeTopTicker = 'home_top_ticker';

  /// Бош экран реклама каруселлари банери (эга 2026-11-29): расм 1120×400 мажбурий, дўкон/бизнес ёки ҳавола,
  /// ихтиёрий видео.
  static const homeBanner = 'home_banner';
}

/// Бош экран банери чегаралари (сервер `HOME_BANNER_LIMITS` билан бир хил).
abstract final class HomeBannerAdLimits {
  static const videoTitle = 80;
}

/// Банер видеоси (ихтиёрий; AVAGram'да оддий реклама клипи бўлади — банер нархига киради, эга 2026-11-29 «а»).
class HomeBannerVideo {
  const HomeBannerVideo({
    required this.videoUrl,
    this.posterUrl = '',
    required this.title,
    this.ownerName = '',
    this.socialConsent = false,
  });

  final String videoUrl;
  final String posterUrl;
  final String title;
  final String ownerName;

  /// Эга 2026-11-29: AVA'нинг расмий ижтимоий тармоқларига — фақат рекламачи розилиги билан (сукут — йўқ).
  final bool socialConsent;

  Map<String, Object?> toMap() => {
        'videoUrl': videoUrl,
        'posterUrl': posterUrl,
        'title': title,
        'ownerName': ownerName,
        'socialConsent': socialConsent,
      };
}

/// Тепа банер креативи чегаралари (сервер `TICKER_LIMITS` билан бир хил). CONFIRMED — эга 2026-11-29 «ҳа»:
/// сарлавҳа 40, изоҳ 35 (2026-11-29; аввал 80), логотип 256×256, муддат 1/3/5/7 кун, ҳудуд туман/вилоят/республика; нархни админ қўяди
/// (тариф қўйилмагунча харид ёпиқ, эга «ок»).
/// Изоҳ 80 → 35 (эга 2026-11-29 «маъқул»): банерда изоҳ 1 қатор — 80 белгининг кўпи кўринмас эди.
abstract final class TickerAdLimits {
  static const title = 40;
  static const caption = 35;
}

/// Харид сўрови (сервер шакли).
class SplashAdPurchaseRequest {
  const SplashAdPurchaseRequest({
    required this.clientRequestId,
    required this.days,
    required this.startDay,
    required this.areaLevel,
    this.districts = const [],
    this.regionId = '',
    this.imageUrl = '',
    this.text = '',
    this.linkUrl = '',
    this.placement = AdPlacementIds.splash,
    this.title = '',
    this.caption = '',
    this.publicId = '',
    this.video,
  });

  /// Бош экран банери: AVA ичидаги дўкон/бизнес доимий ҳаволаси ID си (`getMyShopLink`, телефонсиз); бўш — [linkUrl].
  final String publicId;

  /// Бош экран банери: ихтиёрий видео.
  final HomeBannerVideo? video;

  final String clientRequestId;
  final int days;
  final String startDay;
  final String areaLevel;
  final List<String> districts;
  final String regionId;

  /// Splash: расм; тепа банер: кичик логотип.
  final String imageUrl;
  final String text;
  final String linkUrl;
  final String placement;

  /// Тепа банер: сарлавҳа ва изоҳ.
  final String title;
  final String caption;

  Map<String, Object?> toMap() => {
        'clientRequestId': clientRequestId,
        // splash'да майдон юборилмайди — эски сервер ҳам тушунади.
        if (placement != AdPlacementIds.splash) 'placement': placement,
        'days': days,
        'startDay': startDay,
        'areaLevel': areaLevel,
        if (areaLevel == 'district') 'districts': districts,
        if (areaLevel == 'region') 'regionId': regionId,
        'creative': switch (placement) {
          // Эга 2026-11-30: тепа банер ҳам расмли карусел — креатив пастдаги банерники билан бир хил (сервер ҳам).
          AdPlacementIds.homeTopTicker || AdPlacementIds.homeBanner => {
              'imageUrl': imageUrl,
              if (publicId.isNotEmpty) 'publicId': publicId else 'linkUrl': linkUrl,
              if (video != null) 'video': video!.toMap(),
            },
          _ => {'imageUrl': imageUrl, 'text': text, 'linkUrl': linkUrl},
        },
      };
}

/// «Менинг рекламаларим» қатори.
class SplashAdOrderView {
  const SplashAdOrderView({
    required this.orderId,
    required this.status,
    required this.days,
    required this.startDay,
    required this.endDay,
    required this.areaLevel,
    this.districtCount = 0,
    this.amount = 0,
    this.impressions = 0,
    this.rejectReason = '',
    this.refundWallet = 0,
    this.imageUrl = '',
    this.text = '',
    this.placement = AdPlacementIds.splash,
    this.caption = '',
    this.hasVideo = false,
    this.liveOnPay = false,
  });

  /// Ягона жой (эга 2026-12-01 «б»): реклама модерацияни кутмасдан банд кунларда чиқади — `pending` бўлса ҳам
  /// ҳолати сана бўйича ([MySplashAdsScreenStatus]).
  final bool liveOnPay;

  /// Бош экран банерида видео бор (сарлавҳаси — [text]).
  final bool hasVideo;

  /// Сервер `placement` (эски жавобда йўқ = splash).
  final String placement;

  /// Тепа банер изоҳи ([text] — сарлавҳа).
  final String caption;

  final String orderId;

  /// `pending` | `approved` | `rejected`.
  final String status;
  final int days;
  final String startDay;
  final String endDay;
  final String areaLevel;
  final int districtCount;
  final int amount;
  final int impressions;
  final String rejectReason;
  final int refundWallet;
  final String imageUrl;
  final String text;

  factory SplashAdOrderView.fromMap(Map m) => SplashAdOrderView(
        orderId: '${m['orderId'] ?? ''}',
        status: '${m['status'] ?? ''}',
        days: (m['days'] as num?)?.toInt() ?? 0,
        startDay: '${m['startDay'] ?? ''}',
        endDay: '${m['endDay'] ?? ''}',
        areaLevel: '${m['areaLevel'] ?? ''}',
        districtCount: m['districts'] is List ? (m['districts'] as List).length : 0,
        amount: (m['amount'] as num?)?.toInt() ?? 0,
        impressions: (m['impressions'] as num?)?.toInt() ?? 0,
        rejectReason: '${m['rejectReason'] ?? ''}',
        refundWallet: m['refund'] is Map ? ((m['refund'] as Map)['wallet'] as num?)?.toInt() ?? 0 : 0,
        imageUrl: '${m['imageUrl'] ?? ''}',
        text: '${m['text'] ?? ''}',
        placement: '${m['placement'] ?? ''}'.isEmpty ? AdPlacementIds.splash : '${m['placement']}',
        caption: '${m['caption'] ?? ''}',
        hasVideo: m['hasVideo'] == true,
        liveOnPay: m['liveOnPay'] == true,
      );
}

/// Сервер хатоси (фойдаланувчи матни 3 тилда сервердан; ички код — `code`).
class SplashAdPurchaseError implements Exception {
  const SplashAdPurchaseError(this.code, {this.messages = const {}, this.amount, this.proposal});

  final String code;
  final Map<String, String> messages;

  /// PRICE_CHANGED — янги нарх.
  final int? amount;

  /// SLOT_TAKEN (ягона жой, эга 2026-12-01) — рекламачига таклиф қилинган жадвал (навбатдаги бўш давр); пул ечилмаган.
  final SplashSlotRange? proposal;

  String messageFor(String lang, String fallback) => messages[lang] ?? messages['uz_Cyrl'] ?? fallback;
}

class SplashAdPurchaseService {
  SplashAdPurchaseService({FirebaseFunctions? functions, AdsStorageService? storage})
      : _functions = functions,
        _storage = storage;

  final FirebaseFunctions? _functions;
  final AdsStorageService? _storage;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  Future<Map> _call(String name, [Map<String, Object?> data = const {}]) async {
    try {
      final r = await _fns.httpsCallable(name).call<Object?>(data);
      return r.data is Map ? r.data as Map : const {};
    } on FirebaseFunctionsException catch (e) {
      final d = e.details;
      throw SplashAdPurchaseError(
        d is Map ? '${d['code'] ?? e.code}' : e.code,
        messages: {
          if (d is Map && d['messages'] is Map)
            for (final x in (d['messages'] as Map).entries) '${x.key}': '${x.value}',
        },
        amount: d is Map && d['amount'] is num ? (d['amount'] as num).toInt() : null,
        proposal: d is Map ? _rangeOf(d['proposal']) : null,
      );
    }
  }

  /// [placement] — [AdPlacementIds]; splash'да майдон юборилмайди (эски сервер ҳам тушунади).
  /// Эски сервер `placement` ни билмайди ва splash тарифини қайтаради — жавобда шу жой йўқ бўлса «ёпиқ».
  Future<SplashAdPurchaseInfo> getInfo({String placement = AdPlacementIds.splash}) async {
    final m = await _call('splashAdGetPurchaseInfo', {if (placement != AdPlacementIds.splash) 'placement': placement});
    if (placement != AdPlacementIds.splash && m['placement'] != placement) {
      return const SplashAdPurchaseInfo(available: false);
    }
    return SplashAdPurchaseInfo.fromMap(m);
  }

  Future<SplashAdQuote> quote(SplashAdPurchaseRequest r) async => SplashAdQuote.fromMap(await _call('splashAdQuote', r.toMap()));

  /// → orderId. Бир хил `clientRequestId` қайта юборилса — сервер қайта ечмайди.
  Future<String> purchase(SplashAdPurchaseRequest r, {required int expectedAmount}) async {
    final m = await _call('splashAdPurchase', {...r.toMap(), 'expectedAmount': expectedAmount});
    return '${m['orderId'] ?? ''}';
  }

  Future<List<SplashAdOrderView>> myOrders() async {
    final m = await _call('splashAdListMyOrders');
    return [
      if (m['orders'] is List)
        for (final o in m['orders'] as List)
          if (o is Map) SplashAdOrderView.fromMap(o),
    ];
  }

  /// Расм — мавжуд `ads/{телефон}/` папкасига (Storage rules: фақат ўз папкаси, ≤ 8 МБ, расм).
  Future<String> uploadImage({required String ownerPhone, required XFile image}) async {
    final urls = await (_storage ?? AdsStorageService()).uploadImages(ownerId: ownerPhone, images: [image]);
    return urls.first;
  }

  /// Тайёр байтлар (бош экран банери — 1120×400 га кесилган) — ўша `ads/{телефон}/` йўли.
  Future<String> uploadImageBytes({required String ownerPhone, required Uint8List bytes}) =>
      uploadImage(ownerPhone: ownerPhone, image: XFile.fromData(bytes, name: 'banner.jpg', mimeType: 'image/jpeg'));
}
