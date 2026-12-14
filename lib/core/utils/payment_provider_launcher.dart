import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

const _externalAppChannel = MethodChannel('uz.ava.gurlan/external_app');

/// Google Play дўкони пакети. Илова ўрнатилмаган бўлса, Play саҳифасидан олдин Play бор-йўқлиги текширилади: Play'сиз
/// қурилмада https Play саҳифаси фойда бермайди — расмий сайт очилади. `AndroidManifest.xml` `<queries>` да.
const kGooglePlayPackage = 'com.android.vending';

/// Ташқи расмий илова — қурилмада мавжуд бўлса очилади, акс ҳолда Play Store / App Store саҳифаси (охирги чора —
/// [officialSiteUrl]).
///
/// Эга 2026-12-14: Click / Payme / Paynet тугмаларининг механизми (илова бўлса — очади, бўлмаса — дўкон)
/// умумлаштирилди; «Поезд чипталари» ва кейинги йўналишлар ҳам ШУ ердан очилади — янги параллел тизим йўқ.
class ExternalApp {
  const ExternalApp({
    required this.id,
    required this.label,
    required this.androidPackage,
    required this.appStoreId,
    required this.universalWebUrl,
    this.officialSiteUrl,
  });

  /// `kKnownModuleIds` даги модул ID (admin ёқиш/ўчириш учун); логда ҳам шу.
  final String id;
  final String label;
  final String androidPackage;
  final String appStoreId;

  /// iOS'да Universal Links орқали иловани очиш учун расмий сайт.
  final String universalWebUrl;

  /// Расмий сайт — вебда дарҳол шу; Android'да илова йўқ ва Play йўқ (ёки очилмади); iOS'да App Store ҳам очилмади.
  /// `null` — йўқ: тўлов провайдерлари ҲАММА ЕРДА аввалгидек (Android'да илова бўлмаса — Play саҳифаси, Play
  /// текширувисиз; вебда ҳам аввалги йўл).
  final String? officialSiteUrl;

  /// `market://` ишлатилмайди: Transsion (TECNO) қурилмаларида уни Google
  /// Play эмас, бошқа магазин тутиб олиши мумкин.
  String get playUrl =>
      'https://play.google.com/store/apps/details?id=$androidPackage';

  String get appStoreUrl => 'https://apps.apple.com/app/id$appStoreId';
}

/// Click / Payme / Paynet каби маҳаллий тўлов иловалари — [ExternalApp] нинг аввалги номи (импортлар,
/// `HomeServiceActions.openPayment` ва тестлар ўзгармасин).
typedef PaymentProviderApp = ExternalApp;

const kClickApp = PaymentProviderApp(
  id: 'pay_click',
  label: 'Click',
  androidPackage: 'air.com.ssdsoftwaresolutions.clickuz',
  appStoreId: '768132591',
  universalWebUrl: 'https://click.uz/',
);

const kPaymeApp = PaymentProviderApp(
  id: 'pay_payme',
  label: 'Payme',
  androidPackage: 'uz.dida.payme',
  appStoreId: '1093525667',
  universalWebUrl: 'https://payme.uz/',
);

const kPaynetApp = PaymentProviderApp(
  id: 'pay_paynet',
  label: 'Paynet',
  androidPackage: 'uz.paynet.app',
  appStoreId: '1307888692',
  universalWebUrl: 'https://paynet.uz/',
);

/// «Поезд чипталари» (эга 2026-12-14): «Ўзбекистон темир йўллари»нинг расмий чипта иловаси. AVA фақат йўналтиради —
/// чиптани темир йўл ўзи сотади. Пакет, App Store id ва расмий сайт — railway.uz янгиликлар саҳифаларидан (CONFIRMED).
const kUzRailwayTicketsApp = ExternalApp(
  id: 'railway_tickets',
  label: 'Uzrailway tickets',
  androidPackage: 'com.axonlogic.uzrailway',
  appStoreId: '1497456207',
  universalWebUrl: 'https://eticket.railway.uz/',
  officialSiteUrl: 'https://eticket.railway.uz/',
);

/// URL очувчи — сукут `url_launcher` [launchUrl]; тестда сохта.
typedef ExternalUrlLauncher = Future<bool> Function(Uri url, {LaunchMode mode, String? webOnlyWindowName});

/// Провайдер иловасини очади: ўрнатилган бўлса — илова,
/// акс ҳолда — Play Store / App Store саҳифаси ([openExternalApp]).
Future<bool> openPaymentProviderApp(PaymentProviderApp app) => openExternalApp(app);

/// Ташқи иловани очади: ўрнатилган бўлса — илова, акс ҳолда — дўкон ёки расмий сайт. Ҳеч нарса очилмаса — `false`
/// (чақирувчи фойдаланувчига хабар кўрсатади). Ҳар муваффақиятсиз қадам логда (шахсий маълумотсиз):
/// `[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=<id> step=<қадам>`.
///
/// * Веб ([ExternalApp.officialSiteUrl] бўлса): расмий сайт ДАРҲОЛ янги вкладкада ([openExternalUrl]) — олдин ҳеч нарса
///   кутилмайди: попап блокер фойдаланувчи босишидан кейинги кутишни блоклайди. Сайтсиз (тўлов провайдерлари) — вебда ҳам
///   аввалги йўл (қуйидаги платформа қадамлари).
/// * Android: пакет бўйича (native `openApp` — ChatGPT launcher'дагидек). Илова йўқ: [ExternalApp.officialSiteUrl] йўқ
///   бўлса — Play саҳифаси (аввалгидек); бор бўлса — Google Play ([kGooglePlayPackage], native `isAppInstalled`) ўрнатилган
///   бўлса Play саҳифаси, акс ҳолда (ёки Play очилмаса) расмий сайт.
/// * iOS ва бошқалар: Universal Links (`externalNonBrowserApplication`) → App Store → расмий сайт (бўлса).
///
/// [isWeb], [platform], [launch] — тест учун.
Future<bool> openExternalApp(
  ExternalApp app, {
  bool? isWeb,
  TargetPlatform? platform,
  ExternalUrlLauncher? launch,
}) async {
  final open = launch ?? launchUrl;
  final site = app.officialSiteUrl;
  if (site != null && (isWeb ?? kIsWeb)) {
    // Биринчи await'дан ОЛДИН — window.open фойдаланувчи босиши ичида қолади.
    return openExternalUrl(site, id: app.id, isWeb: true, launch: open, step: 'web');
  }
  if ((platform ?? defaultTargetPlatform) == TargetPlatform.android) {
    try {
      final opened = await _externalAppChannel.invokeMethod<bool>(
        'openApp',
        <String, String>{'package': app.androidPackage},
      );
      if (opened ?? false) return true;
    } catch (_) {
      // Платформа хатоси (manifest queries'да йўқ илова — хато эмас, `false` қайтаради).
      _logOpenFailed(app.id, 'open_app');
    }
    if (site == null) return _launchExternal(app.id, app.playUrl, 'play', open);
    if (await _isInstalled(app.id, kGooglePlayPackage) && await _launchExternal(app.id, app.playUrl, 'play', open)) {
      return true;
    }
    return _launchExternal(app.id, site, 'site', open);
  }

  try {
    if (await open(
      Uri.parse(app.universalWebUrl),
      mode: LaunchMode.externalNonBrowserApplication,
    )) {
      return true;
    }
  } catch (_) {
    // Илова йўқ (баъзи iOS версиялари `false` ўрнига хато беради) — App Store'га ўтамиз.
    _logOpenFailed(app.id, 'universal_link');
  }
  if (await _launchExternal(app.id, app.appStoreUrl, 'app_store', open)) return true;
  return site != null && await _launchExternal(app.id, site, 'site', open);
}

/// Расмий сайтни ташқарида очади (эга 2026-12-14: «Авиа билетлар» — авиакомпаниялар сайтлари; [openExternalApp] нинг
/// веб ва охирги қадами). Веб: ДАРҲОЛ янги вкладка (`_blank`) — [launch] чақириғидан олдин ҳеч нарса кутилмайди (попап
/// блокер). Мобил: ташқи браузер/илова. Очилмаса — `false` ва лог `EXTERNAL_APP_OPEN_FAILED app=[id] step=[step]`.
///
/// Эслатма: вебда `url_launcher_web` вкладкани `noopener` билан очади ва ДОИМ `true` қайтаради — попап блоклангани
/// иловага билинмайди. [isWeb], [launch] — тест учун.
Future<bool> openExternalUrl(
  String url, {
  required String id,
  bool? isWeb,
  ExternalUrlLauncher? launch,
  String step = 'site',
}) async {
  final open = launch ?? launchUrl;
  try {
    final uri = Uri.parse(url);
    // `await` ифодаси ОЛДИН ҳисобланади — [open] шу босиш ичида, синхрон чақирилади.
    if (await ((isWeb ?? kIsWeb)
        ? open(uri, webOnlyWindowName: '_blank')
        : open(uri, mode: LaunchMode.externalApplication))) {
      return true;
    }
  } catch (_) {
    // Пастда логланади.
  }
  _logOpenFailed(id, step);
  return false;
}

/// Android: пакет ўрнатилганми (native `isAppInstalled`). Хато — `false` (дўкон ўрнига сайт).
Future<bool> _isInstalled(String appId, String package) async {
  try {
    return await _externalAppChannel.invokeMethod<bool>(
          'isAppInstalled',
          <String, String>{'package': package},
        ) ??
        false;
  } catch (_) {
    _logOpenFailed(appId, 'play_check');
    return false;
  }
}

Future<bool> _launchExternal(String appId, String url, String step, ExternalUrlLauncher open) async {
  try {
    if (await open(Uri.parse(url), mode: LaunchMode.externalApplication)) return true;
  } catch (_) {
    // Пастда логланади.
  }
  _logOpenFailed(appId, step);
  return false;
}

void _logOpenFailed(String appId, String step) =>
    debugPrint('[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=$appId step=$step');
