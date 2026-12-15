import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../../core/utils/formatters.dart' show phonesMatch;
import '../services/tv_social.dart';
import 'tv_clip_stats.dart';

/// Юкланадиган клипнинг максимал давомийлиги. Бу — клиент томондаги
/// нусха: ҳақиқий, авторитетли кесиш серверда (`TV_CLIP_MAX_SECONDS`,
/// functions/index.js) ffmpeg `-t` орқали бажарилади. Бу ердагиси фақат
/// фойдаланувчи узун видеони бекорга юклаб, кейин у кесилганини
/// билмаслиги учун. Икки қиймат мос туриши шарт.
const tvClipMaxUploadSeconds = 600;

/// ТАОМ видеосининг (`restaurant_item`) максимал давомийлиги — 60 сония (эга, 2026-10-19). Серверда
/// жуфти: `TV_CLIP_ITEM_MAX_SECONDS` (functions/tv_clip_limits.js) — иккиси мос туриши шарт.
const tvClipItemMaxUploadSeconds = 60;

/// КЎЧМАС МУЛК эълони видеосининг (`realty_listing`) максимал давомийлиги — 60 сония, сотиш ҳам,
/// ижара ҳам (эга, 2026-10-19). Серверда жуфти: `TV_CLIP_REALTY_MAX_SECONDS`
/// (functions/tv_clip_limits.js) — иккиси мос туриши шарт.
const tvClipRealtyMaxUploadSeconds = 60;

/// МАҲСУЛОТ видеосининг (`productVideo == true` ёки `linkKind == 'sm_offer'`) максимал давомийлиги —
/// 10 сония (эга 2026-12-07, Б варианти: барча маҳсулот бозорлари). Серверда жуфти:
/// `TV_CLIP_PRODUCT_MAX_SECONDS` (functions/tv_clip_limits.js) — иккиси мос туриши шарт (паритет тести).
const tvClipProductMaxUploadSeconds = 10;

/// Маҳсулот видеоси давомийлигига йўл қўйиладиган ортиқча, мс (контейнер/кодек яхлитлаши: 10.2 с
/// ҳам ўтсин). Серверда жуфти: `TV_CLIP_PRODUCT_TOLERANCE_MS`.
const tvClipProductToleranceMs = 250;

/// Супермаркет ҳамкор таклифига боғланган клип тури (`linkId` = `platform_products` id).
const tvClipLinkKindSmOffer = 'sm_offer';

/// Янги клип ҳолати (соф): СМ таклифи маҳсулот видеоси — доим `active` (эга 2026-12-08, rules `tvClipSmOfferVideo`);
/// қолганлари — `settings/app.tvAutoApprove` бўйича.
String tvClipCreateStatus({required String linkKind, required bool productVideo, required bool autoApprove}) =>
    (linkKind == tvClipLinkKindSmOffer && productVideo) || autoApprove ? 'active' : 'pending';

/// Маҳсулот видеоси давомийлиги чегарада: 0 дан катта ва ≤ 10 с + [tvClipProductToleranceMs].
bool productVideoDurationOk(Duration d) =>
    d > Duration.zero &&
    d.inMilliseconds <= tvClipProductMaxUploadSeconds * 1000 + tvClipProductToleranceMs;

/// Шу боғлаш турига (`linkKind`) тегишли клипнинг максимал давомийлиги, сония. Маҳсулот видеоси
/// ([productVideo] ёки `sm_offer`) — 10, таом ва кўчмас мулк видеоси — 60, қолгани — умумий
/// [tvClipMaxUploadSeconds] (ресторан видеоси ҳам).
int tvClipMaxSecondsFor(String linkKind, {bool productVideo = false}) {
  if (productVideo || linkKind == tvClipLinkKindSmOffer) return tvClipProductMaxUploadSeconds;
  switch (linkKind) {
    case 'restaurant_item':
      return tvClipItemMaxUploadSeconds;
    case 'realty_listing':
      return tvClipRealtyMaxUploadSeconds;
    default:
      return tvClipMaxUploadSeconds;
  }
}

/// Жойлаштирувчининг профил исми (тўлиқ). @nick / телефон / UI fallback — бўш.
String tvOwnerDisplayName(String raw) {
  final s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty || s.startsWith('@')) return '';
  final compact = s.replaceAll(RegExp(r'[\s+\-()]'), '');
  if (RegExp(r'^\d{7,}$').hasMatch(compact)) return '';
  const fake = {
    'фойдаланувчи',
    'foydalanuvchi',
    'foydalanuvçi', // янги лотин алифбоси (эга 2026-11-19)
    'пользователь',
    'user',
  };
  if (fake.contains(s.toLowerCase())) return '';
  final first = s.split(' ').first.toLowerCase();
  if (fake.contains(first)) return '';
  return s;
}

/// Қидирув токени учун биринчи сўз.
String tvOwnerGivenName(String raw) {
  final d = tvOwnerDisplayName(raw);
  if (d.isEmpty) return '';
  return d.split(' ').first;
}

/// Сервер CDN лентасига қўйган эга визиткаси (эга 2026-12-15, `functions/tv_feed.js` → `feedOwnerCard`):
/// builder ҳар эганинг `tv_public_profiles` (ва исм бўш бўлса `tv_shops`) ҳужжатини БИР марта ўқиб,
/// клипга хом қийматларни қўяди — илова шу эгалар профилини ўқимайди.
/// Фақат [TvFeedOwner.fromFeedJson] (CDN JSON) ясайди — Firestore ҳужжатидан ОЛИНМАЙДИ (клиент ёзган
/// қиймат «сервер ўқиди» бўлиб кўринмасин). Кўрсатиш қоидаси — [tvOwnerDisplayName] (ягона жой).
class TvFeedOwner {
  const TvFeedOwner({required this.publicName, this.shopName, this.photoUrl = ''});

  /// `tv_public_profiles.name` (хом; профил йўқ ёки исм бўш — '').
  final String publicName;

  /// `tv_shops.name` — сервер фақат профил исми бўш бўлганда ўқийди; `null` — ўқимаган.
  final String? shopName;

  /// `tv_public_profiles.photoUrl` ('' — расм йўқ).
  final String photoUrl;

  /// Кўрсатиладиган исм — `TvPublicProfilesRepository.fetchCards` қоидаси билан бир хил: профил исми,
  /// у яроқсиз бўлса дўкон номи. `null` — визитка тўлиқ эмас (профил исми бор, лекин яроқсиз, дўкон
  /// ўқилмаган): илова эгани аввалгидек ўзи ўқийди.
  String? get displayName {
    final n = tvOwnerDisplayName(publicName);
    if (n.isNotEmpty) return n;
    final shop = shopName;
    return shop == null ? null : tvOwnerDisplayName(shop);
  }

  /// CDN лентасидаги клип объектидан; `ownerPublicName` йўқ бўлса (эски сервер ёки эга ўқилмаган) — `null`.
  static TvFeedOwner? fromFeedJson(Map<String, dynamic> m) {
    final name = m['ownerPublicName'];
    if (name is! String) return null;
    final shop = m['ownerShopName'];
    final photo = m['ownerPhotoUrl'];
    return TvFeedOwner(
      publicName: name,
      shopName: shop is String ? shop : null,
      photoUrl: photo is String ? photo.trim() : '',
    );
  }
}

/// Bug fix (social-publish audit, 2026-09): ilgari faqat 3 ta t
/// (instagram/facebook/tiktok) tan olinardi — YouTube/Telegram tanlovi
/// Firestore'dan qayta o'qilganda jimgina o'chib qolardi, garchi yozish
/// tomoni (`tv_publish_screen.dart`, server) 5 tasini ham qo'llab-
/// quvvatlasa ham. Endi `TvSocial.ordered` — yagona manba.
List<String> _parseSocialNetworks(dynamic raw) {
  if (raw is! List) return const [];
  final out = <String>[];
  for (final e in raw) {
    final id = '$e'.trim().toLowerCase();
    if (TvSocial.known.contains(id) && !out.contains(id)) out.add(id);
  }
  return out;
}

class TvClip {
  const TvClip({
    required this.id,
    required this.videoUrl,
    required this.posterUrl,
    required this.title,
    required this.price,
    required this.districtId,
    required this.districtLabel,
    required this.ownerPhone,
    required this.ownerName,
    required this.category,
    this.ownerPhotoUrl = '',
    this.lat,
    this.lng,
    this.mfy,
    this.description = '',
    this.likeCount = 0,
    this.commentCount = 0,
    this.viewCount = 0,
    this.status = 'active',
    this.createdAt,
    this.activatedAt,
    this.shopItemId = '',
    this.wholesaleProductId = '',
    this.linkKind = '',
    this.linkId = '',
    this.linkItemId = '',
    this.socialConsent = false,
    this.socialNetworks = const [],
    this.socialPostedAt,
    this.socialPost = const {},
    this.searchTokens = const [],
    this.videoVariants = const {},
    this.hlsUrl = '',
    this.duration = 0,
    this.processingStatus = 'ready',
    this.expiresAt,
    this.adDurationDays = 0,
    this.adTier = '',
    this.adScope = 'district',
    this.regionId = '',
    this.showPhone = true,
    this.rejectReason = '',
    this.statsMerged = false,
    this.productVideo = false,
    this.productVideoSeconds = 0,
    this.feedApproval = '',
    this.feedOwner,
    this.ownerUid = '',
  });

  final String id;
  final String videoUrl;
  final String posterUrl;
  final String title;
  final int price;
  final String districtId;
  final String districtLabel;
  final String ownerPhone;
  final String ownerName;
  final String ownerPhotoUrl;

  /// `product` | `service` | `news` | `ad`
  final String category;

  /// `news` (24 соат, эга 2026-11-19; эски илова 48 ёзади — сервер барибир 24 соатда тугатади) ва `ad` (танланган муддат) учун тугаш вақти.
  /// `product`/`service` — доимий, бу майдон `null`.
  final DateTime? expiresAt;

  /// `category == 'ad'` бўлса — танланган муддат (7|15|30 кун). Бошқаларда 0.
  final int adDurationDays;

  /// `category == 'ad'` бўлса — тариф (`basic|visibility|home|premium|pro_max`).
  final String adTier;

  /// `category == 'ad'` бўлса — қамров: `district` (ўз тумани) | `region`
  /// (вилоят бўйлаб) | `national` (республика бўйлаб). Эски эълонларда
  /// майдон йўқ — default `district` (ҳозирги хатти-ҳаракат).
  final String adScope;

  /// Жойлаштирувчи вилояти (`ServiceConfigHolder.regionId` дан денормал.).
  /// `adScope == 'region'` эълонларини феддда бирлаштириш учун керак.
  final String regionId;

  /// Эгаси телефон рақамини кўрсатишни хоҳлайдими — `false` бўлса
  /// «Боғланиш» тугмаси клип остида умуман кўринмайди. Эски клипларда
  /// майдон йўқ — шунинг учун default `true` (ҳозирги хатти-ҳаракат).
  final bool showPhone;

  final double? lat;
  final double? lng;
  final String? mfy;
  final String description;
  final int likeCount;
  final int commentCount;
  final int viewCount;

  /// `pending` | `active` | `blocked`
  final String status;
  final DateTime? createdAt;

  /// Клип `active` бўлган СЕРВЕР вақти (модерация тасдиғи ёки авто-тасдиқ; эга 2026-11-19).
  /// Фақат сервер ёзади (`onTvClipSocialPublish`), қоида клиентга тақиқлайди — [toMap]да йўқ.
  /// Эски ҳужжатларда `null` — «эски» ҳисобланади (`tv_news_window.dart`).
  final DateTime? activatedAt;

  /// Боғланган витрина товар/хизмати. Бўш = фақат ролик.
  final String shopItemId;

  /// Боғланган улгуржи маҳсулот (`wholesale_products/{id}`) — видеообзор
  /// ёки пуллик реклама. Бўш = улгуржига алоқасиз.
  final String wholesaleProductId;

  /// Умумий боғлаш (эгаси ЎЗ эълонига қўшган видео): `linkKind` — `ad` |
  /// `service` | `market_ad` | `restaurant` | `wholesale_product`, `linkId` — шу
  /// ҳужжат ID'си. Улгуржида `wholesaleProductId` ҳам ёзилади (AVAGram
  /// лентасидаги «Улгуржи» тугмаси шуни ўқийди). Бўш = боғланмаган.
  /// Қоида: клип эгаси ўз клипида ёза олади, эълон ҳужжатига тегилмайди;
  /// кўрсатишда клип эгаси = эълон эгаси текширилади (бегона боғлаш йўқ).
  final String linkKind;
  final String linkId;

  /// Ресторан ТАОМига боғланган видео (`linkKind == 'restaurant_item'`): `linkId` — ресторан id
  /// (шу тарзда `linkKind + linkId + status` тенгликлари билан индекссиз битта сўров), `linkItemId` —
  /// `restaurants/{linkId}/menu_items/{id}`. Қоида: фақат шу рестораннинг а'зоси ва таом мавжуд бўлса
  /// (`firestore.rules` `tvClipRestaurantLinkOk`). Бошқа турларда бўш.
  final String linkItemId;
  final bool socialConsent;
  /// `instagram` | `facebook` | `youtube` | `telegram`
  final List<String> socialNetworks;
  final DateTime? socialPostedAt;
  /// CF жойлаш ҳолати: status posting|posted|partial|error + networks.{ig,fb,tt}.
  final Map<String, dynamic> socialPost;
  final List<String> searchTokens;

  /// Server-tomon transcode natijasi: `{'720p': url, '480p': url, '360p': url}`.
  /// Bo'sh = faqat `videoUrl` (eski klip yoki hali processing tugamagan).
  final Map<String, String> videoVariants;

  /// HLS master playlist (`master.m3u8`) URL'и — сервер уни MP4
  /// вариантларидан пакетлайди. Бўш бўлса клип HLS'сиз: эски клип,
  /// ёки пакетлаш йиқилган. Бундай ҳолда [urlForQuality] MP4'га
  /// қайтади, шунинг учун бўш қиймат ҳеч нарсани бузмайди.
  final String hlsUrl;

  /// Video davomiyligi (soniya). 0 = noma'lum (eski klip).
  final int duration;

  /// `uploading` | `processing` | `ready` | `error`. Eski kliplar uchun
  /// maydon Firestore'da yo'q — shuning uchun default `ready` (allaqachon
  /// playable, transcode pipeline'idan o'tmagan).
  final String processingStatus;

  /// Модерация рад этилганда admin ёзган сабаб. Фақат `status == 'blocked'`
  /// ва category `ad` бўлмаган клипларда маъноли (реклама модерациядан
  /// умуман ўтмайди — 🔴1/3 қарори).
  final String rejectReason;

  /// Ҳисоблагичлар `tv_clip_stats` дельтаси билан АЛЛАҚАЧОН жамланганми (K1, эга 2026-12-07).
  /// CDN лентасида сервер жамлайди (`statsMerged: true`), бошқа ўқувчилар [withStats] орқали.
  /// `true` бўлса дельта иккинчи марта қўшилмайди. Firestore'га ёзилмайди ([toMap]да йўқ).
  final bool statsMerged;

  /// Маҳсулот видеоси (≤10 с, эга 2026-12-07) — фақат ЯРАТИШда маҳсулот шакллари ёзади, кейин
  /// ўзгармайди (rules). Сервер шу байроқ бўйича 10 с да кесади.
  final bool productVideo;

  /// Сервер ўлчаган чиқиш давомийлиги, сония (1 хона аниқликда). Фақат сервер ёзади — [toMap]да йўқ.
  /// 0 = номаълум (эски клип ёки ҳали ишланмоқда).
  final double productVideoSeconds;

  /// Сонларга `tv_clip_stats` дельтасини қўшади ([statsMerged] бўлса — ўзгаришсиз).
  TvClip withStats(TvClipStats? stats) {
    if (statsMerged) return this;
    final m = (stats ?? const TvClipStats()).mergeInto(
      viewCount: viewCount,
      likeCount: likeCount,
      commentCount: commentCount,
    );
    return copyWith(
      viewCount: m.viewCount,
      likeCount: m.likeCount,
      commentCount: m.commentCount,
      statsMerged: true,
    );
  }

  /// AVAGram лентасига рухсат (эга 2026-12-08): фақат сервер ёзади (`adminSetTvClipFeedApproval`), [toMap]да ЙЎҚ.
  /// pending | approved | rejected; эски/бошқа клипда — бўш.
  final String feedApproval;

  /// Сервер CDN лентасига қўйган эга визиткаси (эга 2026-12-15) — фақат `TvFeedCdn` ўқиган клипларда;
  /// Firestore'дан келганда `null`. [toMap]да ЙЎҚ.
  final TvFeedOwner? feedOwner;

  /// Эганинг Firebase Auth uid'и — оммавий эга калити (махфийлик 2-қисм, эга 2026-12-15, шартнома §1–2):
  /// CDN `feed/v2`дан ва Firestore ҳужжатидан ўқилади. Ишончли: rules яратишда `ownerUid == request.auth.uid`ни
  /// талаб қилади ва кейин ўзгартиришни тақиқлайди, эски клипларга сервер ёзади (trigger + backfill). Янги илова
  /// яратишда ёзади ([toMap], бўш бўлса — ёзилмайди). Эски ҳужжатда ҳали йўқ бўлиши мумкин — '' (телефон fallback'и,
  /// `tvSameOwner`). Телефон керак бўлса — фақат `revealContact`.
  final String ownerUid;

  /// СМ таклифи видеоси админ рухсатисиз лентага (ва эганинг очиқ рўйхатларига) чиқмайди; маҳсулот саҳифасида
  /// ижро — бунга боғлиқ эмас.
  bool get feedHeld => linkKind == tvClipLinkKindSmOffer && feedApproval != 'approved';

  bool get isActive => status == 'active';
  bool get isExpired => status == 'expired';
  bool get isBlocked => status == 'blocked';
  bool get hasPrice => price > 0;
  bool get hasShopItem => shopItemId.trim().isNotEmpty;

  /// Клип кафе-рестораннинг ўзига (`restaurant`) ёки унинг ТАОМига (`restaurant_item`) боғланган —
  /// АВАГрам лентасида «Кафе» тугмаси шу рестораннинг менюсини очади (эга, 2026-10-19).
  bool get isRestaurantLinked => (linkKind == 'restaurant' || linkKind == 'restaurant_item') && linkId.isNotEmpty;
  bool get socialPosted => socialPostedAt != null;

  /// AVA тармоқларига жойлаш розилиги асоси (7-босқич, 2026-10-25) — сервер биринчи жойлашда
  /// `socialPost.consent`га бир марта ёзади: `explicit` («Рухсат бераман»), `legacy` (эски илова,
  /// фақат чип), `ad_terms` (пуллик реклама). Ҳали жойланмаган бўлса — бўш.
  String get socialConsentBasis {
    final c = socialPost['consent'];
    return c is Map ? '${c['basis'] ?? ''}'.trim() : '';
  }

  bool get hasVariants => videoVariants.isNotEmpty;
  bool get isNews => category == 'news';
  bool get isAd => category == 'ad';

  /// Transcode йиқилган клип (`processingStatus == 'error'`) — варианти
  /// йўқ, шунинг учун [urlForQuality] кесилмаган, сиқилмаган асл файлга
  /// қайтади. Бундай клип томошабин лентасига чиқарилмайди; эгасининг ўз
  /// рўйхатида ва админ модерациясида эса кўринади.
  bool get isPlayable => processingStatus != 'error';

  /// Player'нинг қатъий шарти — фақат transcode тўлиқ тугаган клип учун
  /// `true`. [isPlayable]дан фарқли: `processing` ҳолати лентада кўринади
  /// ([isPlayable] = true), лекин ҳали ХОМ файлга эга бўлгани учун реал
  /// ижро бошланмаслиги керак ([canStartPlayback] = false). Иккиси ҳам
  /// шу битта [processingStatus]дан ҳисобланади — мустақил байроқ эмас.
  bool get canStartPlayback => processingStatus == 'ready';

  static const _adTierWeight = {
    'basic': 0,
    'visibility': 1,
    'home': 2,
    'premium': 3,
    'pro_max': 4,
  };

  /// AVA TV тариф жадвали — «Кўриниш устуворлиги» устуни: тариф қанча
  /// юқори бўлса, feed'да шунча олдинроқ (`tv_clip_shuffle.dart`
  /// `tvApplyAdTierPriority`). Ad бўлмаса — 0.
  int get adBoostWeight => isAd ? (_adTierWeight[adTier] ?? 0) : 0;

  /// Тариф жадвали «Реклама жойлашуви» устуни: `home`/`premium`/`pro_max`
  /// Home экранида ҳам кўринади; `basic`/`visibility` — фақат AVAGram /
  /// Реклама лентасида. Ad бўлмаган клипларга тегишли эмас (ҳар доим true).
  bool get showsOnHome => !isAd || homeAdTiers.contains(adTier);

  /// Бош экран реклама каруселларига тушадиган тарифлар («Бош экран банери»; ягона манба —
  /// «Реклама бериш» маркази ва `TvPublishScreen` ҳам шуни ишлатади).
  static const homeAdTiers = {'home', 'premium', 'pro_max'};

  /// Ижро учун URL. Тартиб: HLS → сўралган MP4 варианти → асл файл.
  ///
  /// HLS бор бўлса [quality] эътиборга олинмайди — сифатни плеернинг
  /// ўзи, ҳақиқий тармоқ тезлигига қараб танлайди (ABR). Бу
  /// [TvNetworkQualityService]нинг «Wi-Fi → 720p» тахминидан аниқроқ.
  ///
  /// Web'да HLS ишлатилмайди: Chrome m3u8'ни нативда ўқимайди
  /// (қаранг: [mp4Url]).
  String urlForQuality(String quality) {
    if (!kIsWeb && hlsUrl.isNotEmpty) return hlsUrl;
    return videoVariants[quality] ?? videoUrl;
  }

  /// Ҳар доим оддий, прогрессив MP4 — ҳеч қачон HLS playlist эмас.
  ///
  /// HLS'ни ўзи қўллаб-қувватламайдиган контекстлар учун: Flutter web
  /// админ панели (Chrome нативда m3u8 ўқимайди) ва ижтимоий тармоқларга
  /// кросс-постинг (`tv_social_publish.js` — Instagram/YouTube
  /// playlist эмас, файл кутади). Лента HLS'га ўтганда ҳам бу контекстлар
  /// шу ерда ишлашда давом этади.
  ///
  /// Кичикроқ вариант афзал: модерацияда сифат эмас, очилиш тезлиги муҳим.
  String get mp4Url =>
      videoVariants['360p'] ??
      videoVariants['480p'] ??
      videoVariants['720p'] ??
      videoUrl;

  /// УЛАШИШ учун файл — устида AVA сув белгиси бор нусха
  /// (`tv_clip_variants/{id}/share.mp4`, transcode'да ясалади).
  ///
  /// Илова ичидаги ижрода ҲЕЧ ҚАЧОН ишлатилмайди — белги фақат
  /// ташқарига чиқадиган видеода бўлиши керак (эга қарори, 2026-09-24).
  /// Эски клипларда `share` йўқ — ўшанда одатдаги [mp4Url]га қайтамиз.
  String get shareMp4Url => videoVariants['share'] ?? mp4Url;

  String get socialPostStatus => '${socialPost['status'] ?? ''}'.trim();

  String socialPostSummary() {
    if (socialPosted) return 'Чоп этилган';
    switch (socialPostStatus) {
      case 'posting':
        return 'Жойланмоқда';
      case 'partial':
        return 'Қисман';
      case 'error':
        return 'Хато';
      default:
        if (socialConsent || socialNetworks.isNotEmpty) return 'Навбатда';
        return '—';
    }
  }

  String displayOwnerName(String fallback) {
    final n = tvOwnerDisplayName(ownerName);
    return n.isEmpty ? fallback : n;
  }

  TvClip copyWith({
    int? likeCount,
    int? commentCount,
    int? viewCount,
    String? shopItemId,
    String? wholesaleProductId,
    String? linkKind,
    String? linkId,
    String? linkItemId,
    bool? socialConsent,
    List<String>? socialNetworks,
    DateTime? socialPostedAt,
    Map<String, dynamic>? socialPost,
    String? ownerName,
    String? ownerPhotoUrl,
    String? districtId,
    String? districtLabel,
    String? title,
    int? price,
    String? description,
    String? category,
    String? videoUrl,
    String? posterUrl,
    List<String>? searchTokens,
    Map<String, String>? videoVariants,
    String? hlsUrl,
    int? duration,
    String? processingStatus,
    DateTime? expiresAt,
    int? adDurationDays,
    String? adTier,
    String? adScope,
    String? regionId,
    bool? showPhone,
    String? rejectReason,
    bool? statsMerged,
    bool? productVideo,
    TvFeedOwner? feedOwner,
    String? ownerPhone,
    String? ownerUid,
  }) {
    return TvClip(
      id: id,
      videoUrl: videoUrl ?? this.videoUrl,
      posterUrl: posterUrl ?? this.posterUrl,
      title: title ?? this.title,
      price: price ?? this.price,
      districtId: districtId ?? this.districtId,
      districtLabel: districtLabel ?? this.districtLabel,
      ownerPhone: ownerPhone ?? this.ownerPhone,
      ownerName: ownerName ?? this.ownerName,
      ownerPhotoUrl: ownerPhotoUrl ?? this.ownerPhotoUrl,
      category: category ?? this.category,
      lat: lat,
      lng: lng,
      mfy: mfy,
      description: description ?? this.description,
      likeCount: likeCount ?? this.likeCount,
      commentCount: commentCount ?? this.commentCount,
      viewCount: viewCount ?? this.viewCount,
      status: status,
      createdAt: createdAt,
      activatedAt: activatedAt,
      shopItemId: shopItemId ?? this.shopItemId,
      wholesaleProductId: wholesaleProductId ?? this.wholesaleProductId,
      linkKind: linkKind ?? this.linkKind,
      linkId: linkId ?? this.linkId,
      linkItemId: linkItemId ?? this.linkItemId,
      socialConsent: socialConsent ?? this.socialConsent,
      socialNetworks: socialNetworks ?? this.socialNetworks,
      socialPostedAt: socialPostedAt ?? this.socialPostedAt,
      socialPost: socialPost ?? this.socialPost,
      searchTokens: searchTokens ?? this.searchTokens,
      videoVariants: videoVariants ?? this.videoVariants,
      hlsUrl: hlsUrl ?? this.hlsUrl,
      duration: duration ?? this.duration,
      processingStatus: processingStatus ?? this.processingStatus,
      expiresAt: expiresAt ?? this.expiresAt,
      adDurationDays: adDurationDays ?? this.adDurationDays,
      adTier: adTier ?? this.adTier,
      adScope: adScope ?? this.adScope,
      regionId: regionId ?? this.regionId,
      showPhone: showPhone ?? this.showPhone,
      rejectReason: rejectReason ?? this.rejectReason,
      statsMerged: statsMerged ?? this.statsMerged,
      productVideo: productVideo ?? this.productVideo,
      productVideoSeconds: productVideoSeconds,
      feedApproval: feedApproval,
      feedOwner: feedOwner ?? this.feedOwner,
      ownerUid: ownerUid ?? this.ownerUid,
    );
  }

  factory TvClip.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
      TvClip.fromMap(doc.id, doc.data()!);

  /// Firestore ҳужжатидан ҳам, CDN'даги лента JSON'идан ҳам ўқийди.
  ///
  /// Иккиси фақат САНА кўринишида фарқ қилади: Firestore'да `Timestamp`,
  /// JSON'да эса epoch миллисекунд (`createdAtMs`) — JSON'нинг
  /// `Timestamp` тури йўқ. Шунинг учун саналар [_asDate] орқали
  /// ўқилади ва бошқа ҳамма нарса битта жойда қолади: майдон қўшилса
  /// иккала манба ҳам уни автоматик олади.
  factory TvClip.fromMap(String id, Map<String, dynamic> d) {
    return TvClip(
      id: id,
      videoUrl: (d['videoUrl'] ?? '') as String,
      posterUrl: (d['posterUrl'] ?? '') as String,
      title: (d['title'] ?? '') as String,
      price: (d['price'] ?? 0) as int,
      districtId: (d['districtId'] ?? '') as String,
      districtLabel: (d['districtLabel'] ?? '') as String,
      ownerPhone: (d['ownerPhone'] ?? '') as String,
      ownerName: (d['ownerName'] ?? '') as String,
      ownerPhotoUrl: (d['ownerPhotoUrl'] ?? '') as String,
      category: (d['category'] ?? 'product') as String,
      lat: (d['lat'] as num?)?.toDouble(),
      lng: (d['lng'] as num?)?.toDouble(),
      mfy: d['mfy'] as String?,
      description: (d['description'] ?? '') as String,
      likeCount: (d['likeCount'] ?? 0) as int,
      commentCount: (d['commentCount'] ?? 0) as int,
      viewCount: (d['viewCount'] ?? 0) as int,
      status: (d['status'] ?? 'active') as String,
      createdAt: _asDate(d['createdAt']) ?? _asDate(d['createdAtMs']),
      activatedAt: _asDate(d['activatedAt']) ?? _asDate(d['activatedAtMs']),
      shopItemId: (d['shopItemId'] ?? '') as String,
      wholesaleProductId: (d['wholesaleProductId'] ?? '') as String,
      linkKind: (d['linkKind'] ?? '') as String,
      linkId: (d['linkId'] ?? '') as String,
      linkItemId: (d['linkItemId'] ?? '') as String,
      socialConsent: d['socialConsent'] == true,
      socialNetworks: _parseSocialNetworks(d['socialNetworks']),
      socialPostedAt: _asDate(d['socialPostedAt']),
      socialPost: d['socialPost'] is Map
          ? Map<String, dynamic>.from(d['socialPost'] as Map)
          : const {},
      searchTokens: (d['searchTokens'] is List)
          ? (d['searchTokens'] as List)
              .map((e) => '$e')
              .where((e) => e.isNotEmpty)
              .toList()
          : const [],
      videoVariants: d['videoVariants'] is Map
          ? Map<String, String>.from(
              (d['videoVariants'] as Map).map(
                (k, v) => MapEntry('$k', '$v'),
              ),
            )
          : const {},
      hlsUrl: (d['hlsUrl'] ?? '') as String,
      duration: (d['duration'] ?? 0) as int,
      processingStatus: (d['processingStatus'] ?? 'ready') as String,
      expiresAt: _asDate(d['expiresAt']),
      adDurationDays: (d['adDurationDays'] ?? 0) as int,
      adTier: (d['adTier'] ?? '') as String,
      adScope: (d['adScope'] as String?)?.trim().isNotEmpty == true
          ? d['adScope'] as String
          : 'district',
      regionId: (d['regionId'] ?? '') as String,
      showPhone: (d['showPhone'] as bool?) ?? true,
      rejectReason: (d['rejectReason'] ?? '') as String,
      // Фақат CDN лентаси JSON'ида (сервер жамлаган сонлар); Firestore ҳужжатида йўқ.
      statsMerged: d['statsMerged'] == true,
      productVideo: d['productVideo'] == true,
      productVideoSeconds: (d['productVideoSeconds'] is num) ? (d['productVideoSeconds'] as num).toDouble() : 0,
      feedApproval: d['feedApproval'] is String ? d['feedApproval'] as String : '',
      ownerUid: d['ownerUid'] is String ? (d['ownerUid'] as String).trim() : '',
    );
  }

  /// Сана — Firestore `Timestamp`, epoch мс ёки ISO сатр бўлиши мумкин.
  /// Нотаниш/бузуқ қиймат `null` беради (лента битта клип сабаб
  /// йиқилмасин).
  static DateTime? _asDate(Object? v) {
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    if (v is num) {
      final ms = v.toInt();
      return ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    }
    if (v is String) return DateTime.tryParse(v);
    return null;
  }

  Map<String, dynamic> toMap() => {
        'videoUrl': videoUrl,
        'posterUrl': posterUrl,
        'title': title,
        'price': price,
        'districtId': districtId,
        'districtLabel': districtLabel,
        'ownerPhone': ownerPhone,
        // Эга 2026-12-15 (шартнома §2): rules `ownerUid == request.auth.uid` (эски APK ёзмайди — сервер қўяди).
        if (ownerUid.isNotEmpty) 'ownerUid': ownerUid,
        'ownerName': ownerName,
        if (ownerPhotoUrl.isNotEmpty) 'ownerPhotoUrl': ownerPhotoUrl,
        'category': category,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        if (mfy != null) 'mfy': mfy,
        'description': description,
        'likeCount': likeCount,
        'commentCount': commentCount,
        'viewCount': viewCount,
        'status': status,
        'createdAt': createdAt != null
            ? Timestamp.fromDate(createdAt!)
            : FieldValue.serverTimestamp(),
        if (shopItemId.isNotEmpty) 'shopItemId': shopItemId,
        if (wholesaleProductId.isNotEmpty)
          'wholesaleProductId': wholesaleProductId,
        if (linkKind.isNotEmpty && linkId.isNotEmpty) ...{
          'linkKind': linkKind,
          'linkId': linkId,
          if (linkItemId.isNotEmpty) 'linkItemId': linkItemId,
        },
        'socialConsent': socialConsent,
        if (socialNetworks.isNotEmpty) 'socialNetworks': socialNetworks,
        if (socialPostedAt != null)
          'socialPostedAt': Timestamp.fromDate(socialPostedAt!),
        if (socialPost.isNotEmpty) 'socialPost': socialPost,
        if (searchTokens.isNotEmpty) 'searchTokens': searchTokens,
        if (videoVariants.isNotEmpty) 'videoVariants': videoVariants,
        if (hlsUrl.isNotEmpty) 'hlsUrl': hlsUrl,
        if (duration > 0) 'duration': duration,
        'processingStatus': processingStatus,
        if (expiresAt != null) 'expiresAt': Timestamp.fromDate(expiresAt!),
        if (adDurationDays > 0) 'adDurationDays': adDurationDays,
        if (adTier.isNotEmpty) 'adTier': adTier,
        if (isAd) 'adScope': adScope,
        if (regionId.isNotEmpty) 'regionId': regionId,
        'showPhone': showPhone,
        if (rejectReason.isNotEmpty) 'rejectReason': rejectReason,
        if (productVideo) 'productVideo': true,
      };
}

/// Мижозга кўрсатиладиган клип: [candidates] (бир `linkId`даги фаол,
/// ўйнатиладиганлар) ичидан ЭНГ ЯНГИСИ.
///
/// [trustLink] + [linkKind] — боғлашнинг ўзи ишончли тур (ресторан: қоида
/// фақат шу рестораннинг а'золарига боғлашга рухсат беради,
/// `firestore.rules` `tvClipRestaurantLinkOk`): эгалик солиштирилмайди —
/// ходим юклаган видео ҳам кўринади, лекин тур албатта мос бўлиши шарт
/// ([linkKind] берилмаса ишонч ҳисобга олинмайди). Акс ҳолда клип эгаси =
/// эълон эгаси ([ownerPhone]) бўлиши керак.
TvClip? pickLinkedClip(
  Iterable<TvClip> candidates, {
  required String ownerPhone,
  bool trustLink = false,
  String linkKind = '',
}) {
  final trusted = trustLink && linkKind.isNotEmpty;
  for (final c in tvClipsNewestFirst(candidates)) {
    if (linkKind.isNotEmpty && c.linkKind != linkKind) continue;
    if (trusted || phonesMatch(c.ownerPhone, ownerPhone)) return c;
  }
  return null;
}

/// Ресторан ТАОМлари видеолари: [clips] (бир ресторанга боғланган клиплар) ичидан ҳар таом учун
/// ЭНГ ЯНГИ ФАОЛ ва ўйнатиладигани, `itemId → клип`. Боғлаш турига мос бўлмаган, таом id'сиз,
/// фаол бўлмаган ёки ўйнатилмайдиган клип ҳисобга олинмайди. Эгалик солиштирилмайди: боғлашга
/// ваколат `firestore.rules`да (фақат шу рестораннинг а'зоси ва таом мавжуд бўлса).
Map<String, TvClip> pickRestaurantItemClips(Iterable<TvClip> clips) {
  final out = <String, TvClip>{};
  for (final c in tvClipsNewestFirst(clips)) {
    if (c.linkKind != 'restaurant_item' || c.linkItemId.isEmpty) continue;
    if (!c.isActive || !c.isPlayable) continue;
    out.putIfAbsent(c.linkItemId, () => c);
  }
  return out;
}

/// Янгиси биринчи (`createdAt` йўқлари — охирида). Бир `linkId`га бир нечта
/// фаол клип боғланиб қолса, кўрсатиладигани аниқ бўлсин: Firestore ҳужжат
/// тартиби кафолатланмайди, шунинг учун аввал "биринчиси" тасодифий эди.
List<TvClip> tvClipsNewestFirst(Iterable<TvClip> clips) {
  final out = clips.toList();
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  out.sort((a, b) => (b.createdAt ?? epoch).compareTo(a.createdAt ?? epoch));
  return out;
}
