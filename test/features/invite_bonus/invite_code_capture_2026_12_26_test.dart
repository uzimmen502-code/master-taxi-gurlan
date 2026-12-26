// «Таклиф бонуси» (эга 2026-12-26): таклиф кодининг иловага келиши — Install Referrer `ava_ref=<code>` ва App Link
// `https://master-taxi-gurlan.web.app/r/<code>`; код қурилмада сақланади (илова қайта очилса ҳам). Сервер қолипи:
// functions/invite_bonus.js `CODE_RE` (10 белги, Crockford base32, `normCode` — trim + кичик ҳарф).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/invite_bonus/data/pending_invite_code.dart';
import 'package:ava_gurlan/features/my_shop/install_referrer_link.dart';
import 'package:ava_gurlan/features/my_shop/pending_shop_link.dart';
import 'package:ava_gurlan/features/relatives/data/pending_tree_invite.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _base = 'https://master-taxi-gurlan.web.app';
const _code = 'abcdefghjk';
const _other = 'zyxwvtsrqp';

Future<SharedPreferences> _prefs([Map<String, Object> init = const {}]) async {
  SharedPreferences.setMockInitialValues(init);
  PendingInviteCode.resetForTest();
  return SharedPreferences.getInstance();
}

void main() {
  group('код қолипи (сервер normCode билан бир хил)', () {
    test('тўғри: 10 белги; четдаги бўшлиқ ва катта ҳарф — кичик ҳарфга келтирилади', () {
      expect(PendingInviteCode.normalize(_code), _code);
      expect(PendingInviteCode.normalize('0123456789'), '0123456789');
      expect(PendingInviteCode.normalize(_other), _other);
      expect(PendingInviteCode.normalize('  ABCDefghJK '), _code);
    });

    test('нотўғри: узунлик 9/11, тақиқланган ҳарфлар (i l o u), белгилар, бўш, null', () {
      for (final raw in <String?>[
        null,
        '',
        'abcdefghj',
        'abcdefghjkm',
        'abcdefghji',
        'abcdefghjl',
        'abcdefghjo',
        'abcdefghju',
        'abcdefgh-k',
        'abcde fghjk',
        'абвгдежзик',
      ]) {
        expect(PendingInviteCode.normalize(raw), isNull, reason: '$raw');
      }
    });
  });

  group('App Link /r/<code>', () {
    test('тўғри ҳавола (охирги «/», сўров қаторлари, аралаш ҳарф ҳам) → код', () {
      expect(PendingInviteCode.codeFromUri(Uri.parse('$_base/r/$_code')), _code);
      expect(PendingInviteCode.codeFromUri(Uri.parse('$_base/r/$_code/')), _code);
      expect(PendingInviteCode.codeFromUri(Uri.parse('$_base/r/$_code?utm_source=tg')), _code);
      expect(PendingInviteCode.codeFromUri(Uri.parse('$_base/r/ABCDefghJK')), _code);
    });

    test('бошқа хост, http, бошқа йўл, ортиқча бўлак, нотўғри узунлик/ҳарф — null', () {
      for (final url in [
        'https://evil.example/r/$_code',
        'https://master-taxi-gurlan.web.app.evil.example/r/$_code',
        'https://xmaster-taxi-gurlan.web.app/r/$_code',
        'http://master-taxi-gurlan.web.app/r/$_code',
        '$_base/i/$_code',
        '$_base/s/$_code',
        '$_base/R/$_code',
        '$_base/r',
        '$_base/r/',
        '$_base/r/$_code/extra',
        '$_base/x/r/$_code',
        '$_base/r/abcdefghj',
        '$_base/r/abcdefghjkm',
        '$_base/r/abcdefghji',
        '$_base/r/abc%2Fdefghj',
        '$_base/?r=$_code',
      ]) {
        expect(PendingInviteCode.codeFromUri(Uri.parse(url)), isNull, reason: url);
      }
    });
  });

  group('Install Referrer ava_ref=<code>', () {
    test('тўғри: ёлғиз, бошқа параметрлар орасида, тўлиқ кодланган, аралаш ҳарф', () {
      expect(PendingInviteCode.codeFromReferrer('ava_ref=$_code'), _code);
      expect(PendingInviteCode.codeFromReferrer('utm_source=x&ava_ref=$_code&utm_medium=y'), _code);
      expect(PendingInviteCode.codeFromReferrer('ava_ref%3D$_code'), _code, reason: 'Play декод қилмаган ҳолат');
      expect(PendingInviteCode.codeFromReferrer('  ava_ref=ABCDEFGHJK '), _code);
    });

    test('органик / бўш / бошқа калит / нотўғри узунлик / ахлат — null', () {
      for (final r in <String?>[
        null,
        '',
        'utm_source=google-play&utm_medium=organic',
        'ava_ref=',
        'ava_ref=abcdefghj',
        'ava_ref=abcdefghjkm',
        'ava_ref=abcdefghji',
        'ava_inv=$_code',
        'ava_shop=$_code',
        'ref=$_code',
        'ava_ref=%zz',
        '%%%',
        'ava_ref=$_code${'a' * 600}',
        '$_base/r/$_code',
      ]) {
        expect(PendingInviteCode.codeFromReferrer(r), isNull, reason: '$r');
      }
    });
  });

  group('сақлаш (қурилмада, қайта очилишда ҳам қолади)', () {
    final t0 = DateTime.utc(2026, 12, 26, 10);

    test('App Link → prefs га код ва вақт; arrivals ошади; бизники эмас — ҳеч нарса', () async {
      final prefs = await _prefs();
      final before = PendingInviteCode.arrivals.value;
      expect(await PendingInviteCode.captureAppLink(Uri.parse('$_base/s/AbCdEfGh23'), now: () => t0), isFalse);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
      expect(PendingInviteCode.arrivals.value, before);

      expect(await PendingInviteCode.captureAppLink(Uri.parse('$_base/r/$_code'), now: () => t0), isTrue);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
      expect(prefs.getInt(PendingInviteCode.prefsAtKey), t0.millisecondsSinceEpoch);
      expect(PendingInviteCode.arrivals.value, before + 1);

      // «Қайта очилиш»: хотира ҳолати йўқ — фақат prefs дан ўқилади.
      PendingInviteCode.resetForTest();
      final stored = await PendingInviteCode.read();
      expect(stored?.code, _code);
      expect(stored?.atMs, t0.millisecondsSinceEpoch);
    });

    test('биринчи сақланган код устувор: кейин келган бошқа код алмаштирмайди (муддати ўтмагунча)', () async {
      final prefs = await _prefs();
      await PendingInviteCode.captureInstallReferrer('ava_ref=$_code', now: () => t0);
      final before = PendingInviteCode.arrivals.value;
      final later = t0.add(const Duration(days: 13, hours: 23));
      expect(await PendingInviteCode.captureAppLink(Uri.parse('$_base/r/$_other'), now: () => later), isTrue);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
      expect(prefs.getInt(PendingInviteCode.prefsAtKey), t0.millisecondsSinceEpoch, reason: 'вақт янгиланмайди');
      expect(PendingInviteCode.arrivals.value, before);
    });

    test('эски код муддати ўтган (14 кун) — янгиси сақланади', () async {
      final prefs = await _prefs();
      await PendingInviteCode.captureInstallReferrer('ava_ref=$_code', now: () => t0);
      final later = t0.add(PendingInviteCode.maxAge);
      expect(await PendingInviteCode.captureAppLink(Uri.parse('$_base/r/$_other'), now: () => later), isTrue);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _other);
      expect(prefs.getInt(PendingInviteCode.prefsAtKey), later.millisecondsSinceEpoch);
    });

    test('муддат чегараси: 14 кундан 1 мс кам — амалда; роппа-роса 14 кун — ўтган', () {
      const at = 1000;
      final max = PendingInviteCode.maxAge.inMilliseconds;
      expect(PendingInviteCode.maxAge, const Duration(days: 14));
      expect(PendingInviteCode.isExpired(at, at + max - 1), isFalse);
      expect(PendingInviteCode.isExpired(at, at + max), isTrue);
      expect(PendingInviteCode.isExpired(at, at), isFalse);
    });

    test('drop: фақат ШУ код турган бўлса ўчади', () async {
      final prefs = await _prefs();
      await PendingInviteCode.captureAppLink(Uri.parse('$_base/r/$_code'), now: () => t0);
      await PendingInviteCode.drop(code: _other, reason: 'test');
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
      await PendingInviteCode.drop(code: _code, reason: 'test');
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), isNull);
      expect(prefs.getInt(PendingInviteCode.prefsAtKey), isNull);
      expect(await PendingInviteCode.read(), isNull);
    });

    test('prefs да бузуқ код — йўқ деб ўқилади', () async {
      await _prefs({PendingInviteCode.prefsCodeKey: 'not-a-code', PendingInviteCode.prefsAtKey: 5});
      expect(await PendingInviteCode.read(), isNull);
    });

    test('listenAppLinks: оқимдан келган /r/ ҳаволаси сақланади, бошқаси — йўқ', () async {
      final prefs = await _prefs();
      final links = StreamController<Uri>();
      final sub = PendingInviteCode.listenAppLinks(links.stream);
      addTearDown(sub.cancel);
      addTearDown(links.close);
      links.add(Uri.parse('$_base/i/${'A' * 32}'));
      links.add(Uri.parse('$_base/r/$_code'));
      await Future<void>.delayed(Duration.zero);
      expect((await PendingInviteCode.read())?.code, _code);
      expect(prefs.getString(PendingInviteCode.prefsCodeKey), _code);
    });
  });

  group('InstallReferrerLink.checkOnce — ўша бир марталик ўқиш', () {
    setUp(() {
      PendingShopLink.resetForTest();
      PendingTreeInvite.resetForTest();
    });
    tearDown(() {
      PendingShopLink.resetForTest();
      PendingTreeInvite.resetForTest();
    });

    test('ava_ref → код сақланади; иккинчи чақирув Play\'ни қайта ўқимайди', () async {
      final prefs = await _prefs();
      var reads = 0;
      Future<String?> read(String value) async {
        reads++;
        return value;
      }

      await InstallReferrerLink.checkOnce(prefs: prefs, freshInstall: true, read: () => read('ava_ref=$_code'));
      expect(reads, 1);
      expect(prefs.getBool(InstallReferrerLink.prefsKey), isTrue);
      expect((await PendingInviteCode.read(prefs: prefs))?.code, _code);
      expect(PendingShopLink.take(), isNull, reason: 'таклиф коди ҳеч қандай экран очмайди');
      expect(PendingTreeInvite.hasPending, isFalse);

      await InstallReferrerLink.checkOnce(prefs: prefs, freshInstall: true, read: () => read('ava_ref=$_other'));
      expect(reads, 1);
      expect((await PendingInviteCode.read(prefs: prefs))?.code, _code);
    });

    test('янги ўрнатиш эмас (илова янгиланди) — referrer ўқилмайди, код йўқ', () async {
      final prefs = await _prefs();
      var reads = 0;
      await InstallReferrerLink.checkOnce(
        prefs: prefs,
        freshInstall: false,
        read: () async {
          reads++;
          return 'ava_ref=$_code';
        },
      );
      expect(reads, 0);
      expect(await PendingInviteCode.read(prefs: prefs), isNull);
    });

    test('дўкон referrer\'и аввалгидек ишлайди, таклиф коди сақланмайди; органик — ҳеч нарса', () async {
      final prefs = await _prefs();
      await InstallReferrerLink.checkOnce(
          prefs: prefs, freshInstall: true, read: () async => 'ava_shop=AbCdEfGh23&src=qr');
      expect(PendingShopLink.take(), 'AbCdEfGh23');
      expect(await PendingInviteCode.read(prefs: prefs), isNull);

      final prefs2 = await _prefs();
      await InstallReferrerLink.checkOnce(
          prefs: prefs2, freshInstall: true, read: () async => 'utm_source=google-play&utm_medium=organic');
      expect(await PendingInviteCode.read(prefs: prefs2), isNull);
      await InstallReferrerLink.checkOnce(prefs: await _prefs(), freshInstall: true, read: () async => null);
      expect(await PendingInviteCode.read(), isNull);
    });
  });

  group('манифест ва hosting', () {
    test('AndroidManifest: autoVerify intent-filter ичида /r/ (шу хост), /s/ ва /i/ жойида', () {
      final xml = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final m = RegExp(r'<intent-filter android:autoVerify="true">([\s\S]*?)</intent-filter>').firstMatch(xml);
      expect(m, isNotNull);
      final body = m!.group(1)!;
      expect(body, contains('android:pathPrefix="/r/"'));
      expect(body, contains('android:pathPrefix="/i/"'));
      expect(body, contains('android:pathPrefix="/s/"'));
      final entry = RegExp(r'<data\s+android:scheme="https"\s+android:host="([^"]+)"\s+android:pathPrefix="/r/"\s*/>')
          .firstMatch(body);
      expect(entry, isNotNull);
      expect(entry!.group(1), PendingInviteCode.host);
    });

    test('firebase.json: /r/** → inviteBonusPage, /i/** → treeInvitePage дан кейин дарҳол, умумий «**» дан олдин', () {
      final json = jsonDecode(File('firebase.json').readAsStringSync()) as Map<String, dynamic>;
      final hosting = json['hosting'];
      final site = (hosting is List ? hosting.first : hosting) as Map<String, dynamic>;
      final rewrites = [for (final r in site['rewrites'] as List) Map<String, dynamic>.from(r as Map)];
      final sources = [for (final r in rewrites) r['source']];
      final i = sources.indexOf('/i/**');
      expect(i, greaterThanOrEqualTo(0));
      expect(rewrites[i], {'source': '/i/**', 'function': 'treeInvitePage'}, reason: 'шажара ҳаволаси ўзгармаган');
      expect(rewrites[i + 1], {'source': '/r/**', 'function': 'inviteBonusPage'});
      expect(sources.where((s) => s == '/r/**'), hasLength(1));
      expect(rewrites.last, {'source': '**', 'destination': '/index.html'}, reason: 'умумий қоида охирида қолади');
      expect(rewrites.firstWhere((r) => r['source'] == '/s/**')['function'], 'shopPage');
    });
  });
}
