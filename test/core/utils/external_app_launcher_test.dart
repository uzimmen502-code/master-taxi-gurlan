// Эга 2026-12-14: Click / Payme / Paynet тугмаларининг механизми (`payment_provider_launcher.dart`) умумлаштирилди —
// «Поезд чипталари» ҳам ШУ ердан очилади. Тўлов провайдерлари хулқи ўзгармаган; темир йўл учун — Play бор-йўқлиги ва
// расмий сайт; вебда сайт ДАРҲОЛ янги вкладкада (попап блокер). Канал — сохта жавоб, URL очувчи — сохта.
import 'package:ava_gurlan/core/utils/payment_provider_launcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

const _channel = MethodChannel('uz.ava.gurlan/external_app');

/// Сохта қурилма: қайси пакетлар ўрнатилган, канал хатоси, URL очилиши.
class _Device {
  _Device({this.installed = const {}, this.channelThrows = false, Set<String>? openable, this.universal = const {}})
      : openable = openable ?? {'*'};

  final Set<String> installed;
  final bool channelThrows;

  /// iOS: Universal Link орқали ўрнатилган иловада очиладиган URL'лар (`externalNonBrowserApplication`).
  final Set<String> universal;

  /// Очиладиган URL'лар (`*` — ҳаммаси); қолгани `false`.
  final Set<String> openable;

  /// URL очувчи шу калитдаги URL учун хато ташлайди.
  String? throwOn;

  final channelCalls = <String>[];
  final launches = <(String, LaunchMode, String?)>[];

  Future<Object?> handle(MethodCall call) async {
    final pkg = (call.arguments as Map)['package'] as String;
    channelCalls.add('${call.method}:$pkg');
    if (channelThrows) throw PlatformException(code: 'ERR');
    return installed.contains(pkg);
  }

  Future<bool> launch(Uri url, {LaunchMode mode = LaunchMode.platformDefault, String? webOnlyWindowName}) async {
    launches.add(('$url', mode, webOnlyWindowName));
    if (throwOn == '$url') throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
    if (mode == LaunchMode.externalNonBrowserApplication) return universal.contains('$url');
    return openable.contains('*') || openable.contains('$url');
  }
}

const _railPlay = 'https://play.google.com/store/apps/details?id=com.axonlogic.uzrailway';
const _railStore = 'https://apps.apple.com/app/id1497456207';
const _railSite = 'https://eticket.railway.uz/';
const _ext = LaunchMode.externalApplication;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> logs;
  late DebugPrintCallback savedPrint;

  setUp(() {
    logs = [];
    savedPrint = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {
      if (m != null) logs.add(m);
    };
  });

  tearDown(() {
    debugPrint = savedPrint;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  _Device device(
      {Set<String> installed = const {},
      bool channelThrows = false,
      Set<String>? openable,
      Set<String> universal = const {}}) {
    final d = _Device(installed: installed, channelThrows: channelThrows, openable: openable, universal: universal);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, d.handle);
    return d;
  }

  Future<bool> openAndroid(ExternalApp app, _Device d) =>
      openExternalApp(app, isWeb: false, platform: TargetPlatform.android, launch: d.launch);

  Future<bool> openIos(ExternalApp app, _Device d) =>
      openExternalApp(app, isWeb: false, platform: TargetPlatform.iOS, launch: d.launch);

  group('kUzRailwayTicketsApp — расмий маълумот', () {
    test('пакет, App Store, расмий сайт; модул ID = railway_tickets', () {
      expect(kUzRailwayTicketsApp.id, 'railway_tickets');
      expect(kUzRailwayTicketsApp.androidPackage, 'com.axonlogic.uzrailway');
      expect(kUzRailwayTicketsApp.playUrl, _railPlay);
      expect(kUzRailwayTicketsApp.appStoreUrl, _railStore);
      expect(kUzRailwayTicketsApp.officialSiteUrl, _railSite);
      // Эски номлар (импортлар, HomeServiceActions.openPayment) ишлайди.
      const PaymentProviderApp click = kClickApp;
      expect(click.officialSiteUrl, isNull);
    });
  });

  group('Android — темир йўл', () {
    test('илова ўрнатилган — илова очилади, дўкон/сайт йўқ', () async {
      final d = device(installed: {'com.axonlogic.uzrailway'});
      expect(await openAndroid(kUzRailwayTicketsApp, d), isTrue);
      expect(d.channelCalls, ['openApp:com.axonlogic.uzrailway']);
      expect(d.launches, isEmpty);
      expect(logs, isEmpty);
    });

    test('илова йўқ, Google Play бор — https Play саҳифаси (market:// эмас)', () async {
      final d = device(installed: {'com.android.vending'});
      expect(await openAndroid(kUzRailwayTicketsApp, d), isTrue);
      expect(d.channelCalls, ['openApp:com.axonlogic.uzrailway', 'isAppInstalled:com.android.vending']);
      expect(d.launches, [(_railPlay, _ext, null)]);
      expect(d.launches.any((l) => l.$1.startsWith('market:')), isFalse);
      expect(logs, isEmpty);
    });

    test('илова йўқ, Play йўқ — расмий сайт', () async {
      final d = device();
      expect(await openAndroid(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches, [(_railSite, _ext, null)]);
      expect(logs, isEmpty, reason: 'илова/Play йўқлиги — хато эмас');
    });

    test('Play бор, лекин очилмади — расмий сайт; лог step=play', () async {
      final d = device(installed: {'com.android.vending'}, openable: {_railSite});
      expect(await openAndroid(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches.map((l) => l.$1), [_railPlay, _railSite]);
      expect(logs, ['[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=play']);
    });

    test('ҳеч нарса очилмади — false; ҳар хато қадам логда (шахсий маълумотсиз)', () async {
      final d = device(installed: {'com.android.vending'}, openable: {});
      expect(await openAndroid(kUzRailwayTicketsApp, d), isFalse);
      expect(logs, [
        '[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=play',
        '[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=site',
      ]);
    });

    test('канал хатоси — лог (open_app, play_check), кейин расмий сайт', () async {
      final d = device(channelThrows: true);
      expect(await openAndroid(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches, [(_railSite, _ext, null)]);
      expect(logs, [
        '[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=open_app',
        '[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=play_check',
      ]);
    });

    test('URL очувчи хато ташласа ҳам йиқилмайди — кейинги қадам', () async {
      final d = device(installed: {'com.android.vending'})..throwOn = _railPlay;
      expect(await openAndroid(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches.map((l) => l.$1), [_railPlay, _railSite]);
      expect(logs, ['[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=play']);
    });
  });

  group('Android — тўлов провайдерлари (хулқ ўзгармаган)', () {
    test('openPaymentProviderApp → openExternalApp: ўрнатилган — илова, дўкон йўқ', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final d = device(installed: {'uz.dida.payme'});
      expect(await openPaymentProviderApp(kPaymeApp), isTrue);
      expect(d.channelCalls, ['openApp:uz.dida.payme']);
      expect(logs, isEmpty);
    });

    test('ўрнатилмаган — дарҳол Play саҳифаси; Play текширилмайди, сайт йўқ', () async {
      final d = device();
      expect(await openAndroid(kClickApp, d), isTrue);
      expect(d.channelCalls, ['openApp:air.com.ssdsoftwaresolutions.clickuz']);
      expect(d.launches,
          [('https://play.google.com/store/apps/details?id=air.com.ssdsoftwaresolutions.clickuz', _ext, null)]);
    });

    test('Play саҳифаси ҳам очилмади — false (сайтга ўтилмайди) ва лог', () async {
      final d = device(openable: {});
      expect(await openAndroid(kPaynetApp, d), isFalse);
      expect(d.launches.map((l) => l.$1), ['https://play.google.com/store/apps/details?id=uz.paynet.app']);
      expect(logs, ['[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=pay_paynet step=play']);
    });
  });

  group('iOS', () {
    test('темир йўл: илова ўрнатилган (Universal Link) — илова, бошқа ҳеч нарса', () async {
      final d = device(universal: {_railSite});
      expect(await openIos(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches, [(_railSite, LaunchMode.externalNonBrowserApplication, null)]);
      expect(logs, isEmpty);
    });

    test('темир йўл: Universal Link → App Store → расмий сайт', () async {
      final d = device(openable: {_railSite});
      expect(await openIos(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches, [
        (_railSite, LaunchMode.externalNonBrowserApplication, null),
        (_railStore, _ext, null),
        (_railSite, _ext, null),
      ]);
      expect(d.channelCalls, isEmpty);
      expect(logs, ['[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=app_store']);
    });

    test('тўлов: илова йўқ — App Store; сайт йўқ', () async {
      final d = device(openable: {'https://apps.apple.com/app/id768132591'});
      expect(await openIos(kClickApp, d), isTrue);
      expect(d.launches.map((l) => l.$1), ['https://click.uz/', 'https://apps.apple.com/app/id768132591']);
      final none = device(openable: {});
      expect(await openIos(kClickApp, none), isFalse);
      expect(none.launches.map((l) => l.$1), ['https://click.uz/', 'https://apps.apple.com/app/id768132591']);
    });

    test('Universal Link хато ташласа — лог universal_link, кейин App Store', () async {
      final d = device()..throwOn = _railSite;
      expect(await openIos(kUzRailwayTicketsApp, d), isTrue);
      expect(d.launches.map((l) => l.$1), [_railSite, _railStore]);
      expect(logs, ['[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=universal_link']);
    });
  });

  group('Веб', () {
    test('расмий сайт ДАРҲОЛ (биринчи кутишдан олдин) янги вкладкада; канал чақирилмайди', () async {
      final d = device();
      final pending = openExternalApp(kUzRailwayTicketsApp, isWeb: true, launch: d.launch);
      // Future ҳали кутилмаган — очувчи шу босиш ичида синхрон чақирилган бўлиши шарт.
      expect(d.launches, [(_railSite, LaunchMode.platformDefault, '_blank')]);
      expect(await pending, isTrue);
      expect(d.channelCalls, isEmpty);
    });

    test('тўлов провайдери (расмий сайт майдони йўқ) — вебда ҳам аввалги йўл, тезкор вкладка йўқ', () async {
      final d = device(universal: {'https://payme.uz/'});
      expect(await openExternalApp(kPaymeApp, isWeb: true, platform: TargetPlatform.iOS, launch: d.launch), isTrue);
      expect(d.launches, [('https://payme.uz/', LaunchMode.externalNonBrowserApplication, null)]);
      final android = device(); // вебда канал йўқ (сохта: ўрнатилмаган) → Play саҳифаси, аввалгидек
      expect(await openExternalApp(kPaymeApp, isWeb: true, platform: TargetPlatform.android, launch: android.launch),
          isTrue);
      expect(android.launches, [('https://play.google.com/store/apps/details?id=uz.dida.payme', _ext, null)]);
    });

    test('очилмаса — false ва лог step=web', () async {
      final d = device(openable: {});
      expect(await openExternalApp(kUzRailwayTicketsApp, isWeb: true, launch: d.launch), isFalse);
      expect(logs, ['[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=railway_tickets step=web']);
    });
  });

  group('openExternalUrl', () {
    test('веб: синхрон, _blank; мобил: ташқи илова/браузер', () async {
      final d = device();
      final pending = openExternalUrl('https://qanotsharq.com/uz', id: 'air_tickets', isWeb: true, launch: d.launch);
      expect(d.launches, [('https://qanotsharq.com/uz', LaunchMode.platformDefault, '_blank')]);
      expect(await pending, isTrue);
      d.launches.clear();
      expect(await openExternalUrl('https://qanotsharq.com/uz', id: 'air_tickets', isWeb: false, launch: d.launch),
          isTrue);
      expect(d.launches, [('https://qanotsharq.com/uz', _ext, null)]);
    });

    test('хато ёки false — false ва лог (URL логга ёзилмайди)', () async {
      final d = device(openable: {})..throwOn = 'https://silk-avia.com/en/';
      expect(await openExternalUrl('https://silk-avia.com/en/', id: 'air_tickets', isWeb: false, launch: d.launch),
          isFalse);
      expect(await openExternalUrl('https://airsamarkand.com/', id: 'air_tickets', isWeb: false, launch: d.launch),
          isFalse);
      expect(logs, [
        '[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=air_tickets step=site',
        '[ExternalApp] EXTERNAL_APP_OPEN_FAILED app=air_tickets step=site',
      ]);
    });
  });
}
