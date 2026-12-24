// S2 мантиқ: таклиф ҳаволаси (App Link / Install Referrer / қўйилган матн), қариндошлик ёрлиқлари 3 тилда,
// кўриниш модели (placeholder яширилади, бўш гуруҳ йўқ), маҳаллий нусха (fp), эски маҳаллий эслатмаларни бекор қилиш.

import 'dart:io';

import 'package:ava_gurlan/features/my_shop/install_referrer_link.dart';
import 'package:ava_gurlan/features/my_shop/pending_shop_link.dart';
import 'package:ava_gurlan/features/relatives/data/family_view.dart';
import 'package:ava_gurlan/features/relatives/data/family_view_store.dart';
import 'package:ava_gurlan/features/relatives/data/pending_tree_invite.dart';
import 'package:ava_gurlan/features/relatives/services/relative_reminder_scheduler.dart';
import 'package:ava_gurlan/features/relatives/widgets/family_invite_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import 'family_network_test_support.dart';

/// Сервер `functions/tree_kinship_codes.json` (codesV 2 — 12-24 younger_brother_wife, feat/family-network-srv) кодлари — ҳаммасининг
/// `kin_<code>` ёрлиғи 3 тилда бўлиши шарт (бўлмаса «Қариндош» чиқади).
const _serverCodes = [
  'self', 'father', 'mother', 'parent', 'stepfather', 'stepmother', 'husband', 'wife', 'spouse', 'ex_husband', 'ex_wife',
  'ex_spouse', 'son', 'daughter', 'child', 'stepson', 'stepdaughter', 'stepchild', 'elder_brother', 'younger_brother',
  'brother', 'elder_sister', 'younger_sister', 'sister', 'sibling', 'grandson', 'granddaughter', 'grandchild',
  'great_grandchild', 'great_great_grandchild', 'descendant', 'nephew', 'niece', 'sibling_child', 'grand_nephew',
  'daughter_in_law', 'son_in_law', 'child_spouse', 'brother_wife', 'younger_brother_wife', 'sister_husband', 'sibling_spouse', 'grandchild_spouse',
  'nephew_spouse', 'grandfather', 'grandmother', 'grandparent', 'great_grandfather', 'great_grandmother',
  'great_grandparent', 'ancestor', 'grandparent_spouse', 'paternal_uncle', 'paternal_aunt', 'maternal_uncle',
  'maternal_aunt', 'parent_sibling', 'parent_sibling_spouse', 'paternal_uncle_child', 'paternal_aunt_child',
  'maternal_uncle_child', 'maternal_aunt_child', 'parent_sibling_child', 'cousin_spouse', 'grandparent_sibling',
  'blood_relative', 'relative_spouse', 'father_in_law', 'mother_in_law', 'parent_in_law', 'spouse_elder_brother',
  'spouse_younger_brother', 'spouse_brother', 'spouse_elder_sister', 'spouse_younger_sister', 'spouse_sister',
  'spouse_sibling', 'spouse_sibling_spouse', 'spouse_sibling_child', 'spouse_grandparent', 'spouse_relative',
  'co_parent_in_law', 'relative', 'unlinked',
];

void main() {
  setUp(PendingTreeInvite.resetForTest);

  group('таклиф ҳаволаси', () {
    final tok = '${'A' * 16}_-${'z9' * 7}';

    test('App Link: фақат https + бизнинг хост + /i/<32 белги>', () {
      expect(tok.length, 32);
      expect(PendingTreeInvite.tokenFromUri(Uri.parse('https://master-taxi-gurlan.web.app/i/$tok')), tok);
      expect(PendingTreeInvite.tokenFromUri(Uri.parse('http://master-taxi-gurlan.web.app/i/$tok')), isNull);
      expect(PendingTreeInvite.tokenFromUri(Uri.parse('https://evil.example/i/$tok')), isNull);
      expect(PendingTreeInvite.tokenFromUri(Uri.parse('https://master-taxi-gurlan.web.app/s/$tok')), isNull);
      // Чегара: 31 ва 33 белги.
      expect(PendingTreeInvite.tokenFromUri(Uri.parse('https://master-taxi-gurlan.web.app/i/${tok.substring(1)}')), isNull);
      expect(PendingTreeInvite.tokenFromUri(Uri.parse('https://master-taxi-gurlan.web.app/i/${tok}x')), isNull);
    });

    test('қўйилган матн: хабар ичидаги ҳавола, қуруқ токен; бегона матн — null', () {
      expect(PendingTreeInvite.tokenFromText('Салом! https://master-taxi-gurlan.web.app/i/$tok.'), tok);
      expect(PendingTreeInvite.tokenFromText('  $tok '), tok);
      expect(PendingTreeInvite.tokenFromText('https://t.me/x'), isNull);
      expect(PendingTreeInvite.tokenFromText(''), isNull);
    });

    test('Install Referrer: ava_inv; дўкон ҳаволаси аралашмайди; бир марта олинади', () {
      expect(PendingTreeInvite.tokenFromReferrer('ava_inv=$tok&utm_source=x'), tok);
      expect(PendingTreeInvite.tokenFromReferrer(Uri.encodeComponent('ava_inv=$tok')), tok);
      expect(PendingTreeInvite.tokenFromReferrer('ava_shop=ABCDEFGHIJ'), isNull);
      expect(PendingTreeInvite.captureInstallReferrer('ava_inv=$tok'), isTrue);
      expect(PendingTreeInvite.hasPending, isTrue);
      expect(PendingTreeInvite.take(), tok);
      expect(PendingTreeInvite.take(), isNull);
    });

    test('InstallReferrerLink: таклиф referrer\'и шажара навбатига (дўконга эмас)', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await InstallReferrerLink.checkOnce(prefs: prefs, freshInstall: true, read: () async => 'ava_inv=$tok');
      expect(PendingTreeInvite.take(), tok);
      expect(PendingShopLink.take(), isNull);
    });

    test('App Link оқими: /i/ — шажара навбатига, /s/ — дўконга (иккаласи битта оқимдан)', () async {
      final links = Stream<Uri>.fromIterable([Uri.parse('https://master-taxi-gurlan.web.app/i/$tok')]).asBroadcastStream();
      final a = PendingShopLink.listenAppLinks(links);
      final b = PendingTreeInvite.listenAppLinks(links);
      await Future<void>.delayed(Duration.zero);
      await a.cancel();
      await b.cancel();
      expect(PendingTreeInvite.take(), tok);
      expect(PendingShopLink.take(), isNull);
    });

    test('manifest: /i/ ҳам autoVerify App Link фильтрида', () {
      final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final body = RegExp(r'<intent-filter android:autoVerify="true">([\s\S]*?)</intent-filter>').firstMatch(m)!.group(1)!;
      expect(body, contains('android:pathPrefix="/i/"'));
      expect(body, contains('android:pathPrefix="/s/"'));
    });

    test('Telegram улашиш ҳаволаси кодланган', () {
      expect(familyTelegramShareUrl('https://a.b/i/x', 'Салом & бир'),
          'https://t.me/share/url?url=https%3A%2F%2Fa.b%2Fi%2Fx&text=${Uri.encodeComponent('Салом & бир')}');
    });
  });

  test('сервер қариндошлик кодлари, гуруҳлар ва томонлар — 3 тилда ёрлиқ бор', () {
    for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = loadLang(lang);
      for (final c in _serverCodes) {
        expect(m['kin_$c']?.trim(), isNotEmpty, reason: '$lang kin_$c');
      }
      for (final s in kFamilySides) {
        expect(m['kin_side_$s']?.trim(), isNotEmpty, reason: '$lang side $s');
      }
      for (final g in {for (final l in kFamilyGroupOrder.values) ...l, 'partner'}) {
        expect(m['kin_group_$g']?.trim(), isNotEmpty, reason: '$lang group $g');
      }
    }
  });

  group('кўриниш модели', () {
    test('placeholder ва «Мен» одамлар рўйхатида йўқ; бўш гуруҳ йўқ; ота-она тартиби', () {
      final v = FamilyView.fromMap(sampleView());
      expect(v.people.map((r) => r.id), ['f', 'm', 'w', 'b', 's', 'u']);
      expect(v.groupsOf('close').map((g) => g.id), ['parents', 'spouse', 'children', 'brothers']);
      expect(v.groupsOf('father').map((g) => g.id), ['amaki']);
      expect(v.bySide('mother'), isEmpty);
      expect(v.byId('w')!.isCurrentSpouse, isTrue);
      expect(v.byId('m')!.canInvite, isFalse, reason: 'AVA\'да');
      expect(v.byId('f')!.canInvite, isFalse, reason: 'вафот этган');
      expect(v.byId('b')!.canInvite, isTrue);
      // Round-trip (маҳаллий нусха).
      expect(FamilyView.fromMap(v.toMap()).people.length, 6);
    });

    test('ёш: туғилган куни бугун — тўлиқ; эртага — бир кам; фақат йил — тахминий', () {
      final now = DateTime(2026, 12, 24);
      FamilyPersonInfo p(DateTime d) => FamilyPersonInfo(id: 'x', birthMs: DateTime.utc(d.year, d.month, d.day, 7).millisecondsSinceEpoch);
      expect(p(DateTime(2000, 12, 24)).ageAt(now), 26);
      expect(p(DateTime(2000, 12, 25)).ageAt(now), 25);
      expect(const FamilyPersonInfo(id: 'x', birthYear: 2000).ageAt(now), isNotNull);
      expect(const FamilyPersonInfo(id: 'x').ageAt(now), isNull);
    });

    test('store: кеш fp билан; notModified — эски кўриниш қолади, хато — кўриниш сақланади', () async {
      SharedPreferences.setMockInitialValues({});
      final api = FakeFamilyApi();
      final store = FamilyViewStore(uid: '998901234567', api: api);
      await store.init();
      expect(store.view!.fp, 'fp1');
      final again = FamilyViewStore(uid: '998901234567', api: api..view = {'ok': true, 'fp': 'fp1', 'notModified': true});
      await again.init();
      expect(api.callsOf('getFamilyView').last['knownFp'], 'fp1');
      expect(again.view!.people.length, 6, reason: 'кешдан');
      api.errors['getFamilyView'] = [treeErr('TREE_NOT_MEMBER')];
      await again.refresh();
      expect(again.error, isNotNull);
      expect(again.view!.people.length, 6);
      store.dispose();
      again.dispose();
    });
  });

  test('эски «Саналар» маҳаллий эслатмалари бир марта бекор қилинади', () async {
    SharedPreferences.setMockInitialValues({RelativeReminderScheduler.prefsKey: ['12', 'x', '14']});
    final prefs = await SharedPreferences.getInstance();
    final cancelled = <int>[];
    await RelativeReminderScheduler.cancelLegacy(prefs: prefs, cancel: (id) async => cancelled.add(id));
    expect(cancelled, [12, 14]);
    expect(prefs.getStringList(RelativeReminderScheduler.prefsKey), isNull);
    await RelativeReminderScheduler.cancelLegacy(prefs: prefs, cancel: (id) async => cancelled.add(id));
    expect(cancelled, [12, 14], reason: 'иккинчи марта ҳеч нарса');
  });
}
