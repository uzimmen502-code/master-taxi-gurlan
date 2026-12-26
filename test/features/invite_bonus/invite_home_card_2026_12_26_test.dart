// «Таклиф бонуси» (эга 2026-12-26): бош саҳифа карточкаси (фақат бонус шу фойдаланувчи учун ёқилган ва сумма маълум
// бўлса), бош саҳифа/main уланиши, уч тилдаги матнлар ва тақиқланган сўзлар.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/utils/telegram_link_code.dart';
import 'package:ava_gurlan/features/home/widgets/home_ads_services_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/relatives/widgets/family_invite_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../relatives/family_network_test_support.dart';

final _adult = '${DateTime.now().year - 30}-01-01';

HomeAdsServicesActions _actions(List<String> calls, {int? amount, bool withOpen = true}) => HomeAdsServicesActions(
      openUserInfo: () => calls.add('user_info'),
      openVacancies: () => calls.add('vacancies'),
      openTutors: () => calls.add('tutors'),
      openRelativesAdd: () => calls.add('relatives'),
      openDating: () => calls.add('dating'),
      openAds: () => calls.add('ads'),
      openLogistics: () => calls.add('logistics'),
      openPayTransfers: () => calls.add('pay'),
      openRestaurants: () => calls.add('restaurants'),
      openRailwayTickets: () => calls.add('railway'),
      openAirTickets: () => calls.add('air'),
      inviteBonusAmount: amount,
      openInviteShare: withOpen ? () => calls.add('invite') : null,
    );

List<String> _ids({bool invite = false}) => homeAdsServicesCardIds(
      isVisible: (_) => true,
      viewerBirthDate: _adult,
      restaurantsAllowed: true,
      holidayVisible: true,
      relativesPromptVisible: true,
      birthDatePromptVisible: true,
      inviteBonusVisible: invite,
    );

Widget _host(List<HomeLiteCardData> Function(BuildContext c) cards) => famApp(Scaffold(
      body: Builder(
        builder: (c) => SingleChildScrollView(child: HomeLiteSection(title: 'section', cards: cards(c))),
      ),
    ));

const _card = ValueKey('home_lite_card_invite_bonus');

Map<String, String> _lang(String code) {
  final raw = jsonDecode(File('assets/lang/$code.json').readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final e in raw.entries)
      if (e.key.startsWith('invb_')) e.key: e.value as String,
  };
}

Set<String> _params(String s) => RegExp(r'\{(\w+)\}').allMatches(s).map((m) => m.group(1)!).toSet();

void main() {
  group('карточка тартиби', () {
    test('сукут (ўчиқ) — карточка йўқ; ёқилганда — бўлим ОХИРИДА, бошқа карточкалар ўрни ўзгармайди', () {
      final off = _ids();
      final on = _ids(invite: true);
      expect(off, isNot(contains('invite_bonus')));
      expect(on.last, 'invite_bonus');
      expect(on.sublist(0, on.length - 1), off);
      expect(on.indexOf('invite_bonus'), on.indexOf('relatives_bday') + 1);
      // Бошқа ҳеч нарса кўринмаса ҳам — фақат байроқ ҳал қилади.
      expect(
        homeAdsServicesCardIds(isVisible: (_) => false, viewerBirthDate: '', restaurantsAllowed: false, inviteBonusVisible: true),
        ['invite_bonus'],
      );
      expect(homeAdsServicesCardIds(isVisible: (_) => false, viewerBirthDate: '', restaurantsAllowed: false), isEmpty);
    });

    test('карточка админ модул жадвалларига боғланмаган (дарвоза — фақат сервернинг бонус ҳолати)', () {
      expect(kHomeAdsServicesCardModules.containsKey('invite_bonus'), isFalse);
      expect(kHomeAdsServicesCardTitleKeys.containsKey('invite_bonus'), isFalse);
    });
  });

  group('карточка', () {
    testWidgets('сумма маълум — сарлавҳа ва сумма (илова формати), босилса улашиш варағи амали', (t) async {
      final calls = <String>[];
      await t.pumpWidget(_host(
          (c) => buildHomeAdsServicesCards(c, ids: const ['invite_bonus'], a: _actions(calls, amount: 12500))));
      await t.pumpAndSettle();
      expect(find.byKey(_card), findsOneWidget);
      expect(find.descendant(of: find.byKey(_card), matching: find.text('Дўстларни таклиф қилинг')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(_card), matching: find.text('Ҳар бир янги фойдаланувчи учун 12 500 сўм бонус')),
        findsOneWidget,
      );
      await t.tap(find.byKey(_card));
      await t.pump();
      expect(calls, ['invite']);
    });

    testWidgets('сумма йўқ / ноль / манфий ёки амал йўқ — карточка ЙЎҚ (ID берилган бўлса ҳам)', (t) async {
      final calls = <String>[];
      for (final a in [
        _actions(calls),
        _actions(calls, amount: 0),
        _actions(calls, amount: -100),
        _actions(calls, amount: 5000, withOpen: false),
      ]) {
        late List<HomeLiteCardData> built;
        await t.pumpWidget(_host((c) => built = buildHomeAdsServicesCards(c, ids: const ['invite_bonus'], a: a)));
        await t.pumpAndSettle();
        expect(built, isEmpty);
        expect(find.byKey(_card), findsNothing);
        expect(find.textContaining('бонус'), findsNothing);
      }
    });

    testWidgets('ID рўйхатда йўқ — сумма бўлса ҳам карточка йўқ; бошқа карточкалар орасида охирги', (t) async {
      final calls = <String>[];
      late List<HomeLiteCardData> built;
      // Фақат рўйхат қурилади (бошқа карточкаларнинг расмлари чизилмайди).
      Widget probe(List<String> ids) => famApp(Builder(builder: (c) {
            built = buildHomeAdsServicesCards(c, ids: ids, a: _actions(calls, amount: 5000));
            return const SizedBox();
          }));
      await t.pumpWidget(probe(_ids()));
      expect(built, isNotEmpty);
      expect(built.map((c) => c.id), isNot(contains('invite_bonus')));

      await t.pumpWidget(probe(_ids(invite: true)));
      expect(built.last.id, 'invite_bonus');
      expect(built.where((c) => c.id == 'invite_bonus'), hasLength(1));
      expect(built.last.imagePath, isNull, reason: 'янги расм ассети йўқ — иконка');
      expect(built.last.icon, Icons.send_rounded);
    });
  });

  group('уланиш (манба)', () {
    final home = File('lib/features/home/home_screen.dart').readAsStringSync();
    final mainSrc = File('lib/main.dart').readAsStringSync();

    test('бош саҳифа: карточка фақат янги кешдаги «ёқилган» ҳолатдан; меҳмон/ўчиқ — null', () {
      expect(home, contains('inviteBonusVisible: _inviteBonusAmount() != null'));
      expect(home, contains('inviteBonusAmount: _inviteBonusAmount()'));
      final m = RegExp(r'int\? _inviteBonusAmount\(\) \{([\s\S]*?)\n  \}').firstMatch(home);
      expect(m, isNotNull);
      final body = m!.group(1)!;
      expect(body, contains('InviteLinkCache.visibleFor('));
      expect(body, contains('state.bonusOn'));
      expect(home, contains('onNeedPhone: () => needPhoneForAction(context)'));
    });

    test('бош саҳифа: таклиф коди ва ҳолат — кутдирмайдиган чақирувлар; тингловчилар ўчирилади', () {
      final m = RegExp(r'void _syncInviteBonus\(String phone\) \{([\s\S]*?)\n  \}').firstMatch(home);
      expect(m, isNotNull);
      final body = m!.group(1)!;
      expect(body, contains('unawaited(InviteClaimRunner.run(phone: phone));'));
      expect(body, contains('unawaited(InviteLinkCache.refreshIfStale(phone: phone));'));
      expect(body, isNot(contains('await ')), reason: 'илова ишга тушишини кутдирмайди');
      // Икки чақирув жойи: биринчи кадрдан кейин ва телефон сессияси пайдо бўлганда.
      expect('_syncInviteBonus('.allMatches(home).length, 3, reason: 'таъриф + 2 чақирув');
      for (final listener in [
        'InviteLinkCache.current.addListener(_onInviteLinkChanged)',
        'InviteLinkCache.current.removeListener(_onInviteLinkChanged)',
        'PendingInviteCode.arrivals.addListener(_onInviteCodeArrived)',
        'PendingInviteCode.arrivals.removeListener(_onInviteCodeArrived)',
      ]) {
        expect(home, contains(listener), reason: listener);
      }
    });

    test('main: App Link оқими тингланади, кеш runApp\'дан олдин тармоқсиз юкланади', () {
      expect(mainSrc, contains('PendingInviteCode.listenAppLinks(appLinks);'));
      expect(mainSrc, contains('InviteLinkCache.load(),'));
      expect(mainSrc.indexOf('PendingTreeInvite.listenAppLinks(appLinks);'),
          lessThan(mainSrc.indexOf('PendingInviteCode.listenAppLinks(appLinks);')));
    });

    test('модул: Firestore\'дан ўқиш йўқ; логларда рақам/код/ҳавола йўқ', () {
      final files = Directory('lib/features/invite_bonus')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(files.length, greaterThanOrEqualTo(6));
      for (final f in files) {
        final src = f.readAsStringSync();
        expect(src, isNot(contains('cloud_firestore')), reason: f.path);
        expect(src, isNot(contains('FirebaseFirestore')), reason: f.path);
        for (final line in src.split('\n').where((l) => l.contains('debugPrint('))) {
          expect(line, isNot(contains('phone')), reason: '${f.path}: $line');
          expect(line, isNot(contains('code}')), reason: '${f.path}: $line');
          expect(line, isNot(contains(r'$code')), reason: '${f.path}: $line');
          expect(line, isNot(contains('url')), reason: '${f.path}: $line');
        }
      }
    });

    test('Telegram улашиш ҳаволаси — битта умумий қурувчи (шажара таклифи ҳам шуни ишлатади)', () {
      const url = 'https://master-taxi-gurlan.web.app/r/abcdefghjk';
      const text = 'AVA: салом & хайр?';
      expect(telegramShareUrl(url, text),
          'https://t.me/share/url?url=${Uri.encodeComponent(url)}&text=${Uri.encodeComponent(text)}');
      expect(familyTelegramShareUrl(url, text), telegramShareUrl(url, text));
      final q = Uri.parse(telegramShareUrl(url, text)).queryParameters;
      expect([q['url'], q['text']], [url, text]);
    });
  });

  group('матнлар (уч тил)', () {
    final cyr = _lang('uz_Cyrl');
    final lat = _lang('uz_Latn');
    final ru = _lang('ru');
    const keys = {
      'invb_row_title',
      'invb_row_sub_on',
      'invb_row_sub_off',
      'invb_sheet_title_on',
      'invb_sheet_title_off',
      'invb_sheet_body_off',
      'invb_conditions',
      'invb_conditions_max',
      'invb_conditions_self',
      'invb_conditions_spend',
      'invb_invited_count',
      'invb_copy_link',
      'invb_link_copied',
      'invb_load_error',
      'invb_retry',
      'invb_home_title',
      'invb_home_caption',
    };

    test('ҳамма калит уч файлда бор, бўш эмас, {параметр}лари бир хил', () {
      expect(cyr.keys.toSet(), keys);
      expect(lat.keys.toSet(), keys);
      expect(ru.keys.toSet(), keys);
      for (final k in keys) {
        expect(cyr[k]!.trim(), isNotEmpty, reason: k);
        expect(lat[k]!.trim(), isNotEmpty, reason: k);
        expect(ru[k]!.trim(), isNotEmpty, reason: k);
        expect(_params(lat[k]!), _params(cyr[k]!), reason: k);
        expect(_params(ru[k]!), _params(cyr[k]!), reason: k);
      }
      expect(_params(cyr['invb_row_sub_on']!), {'amount'});
      expect(_params(cyr['invb_home_caption']!), {'amount'});
      expect(_params(cyr['invb_conditions_max']!), {'max'});
      expect(_params(cyr['invb_invited_count']!), {'n'});
    });

    test('сумма ва чегара матнга ёзиб қўйилмаган (рақам фақат параметрдан)', () {
      for (final lang in [cyr, lat, ru]) {
        for (final e in lang.entries) {
          expect(RegExp(r'\d').hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
        }
      }
    });

    test('тақиқланган сўзлар йўқ: «ҳамён / hamyon / кошелёк», «AI», SMS; «AVA» ва «Telegram» ўз ҳолида', () {
      final banned = RegExp(r'ҳамён|ҳамен|hamyon|кошел|sms|смс|\bAI\b|сунъий', caseSensitive: false);
      for (final lang in [cyr, lat, ru]) {
        for (final e in lang.entries) {
          expect(banned.hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
          expect(e.value, isNot(contains('АВА')), reason: e.key);
          expect(e.value.toLowerCase(), isNot(contains('телеграм')), reason: e.key);
        }
        expect(lang['invb_row_title'], contains('Telegram'));
        expect(lang['invb_conditions'], contains('Telegram'));
        expect(lang['invb_conditions'], contains('AVA'));
      }
    });

    test('ёзув: uz_Latn — кирилл ҳарфсиз ва илова имлосида (ç ş ö ğ, апострофли o\' / g\' эмас); ru — ў қ ғ ҳ сиз', () {
      for (final e in lat.entries) {
        expect(RegExp(r'[\u0400-\u04FF]').hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
        expect(RegExp(r"[og]['ʻ’]", caseSensitive: false).hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
        expect(RegExp(r'sh|ch', caseSensitive: false).hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
      }
      for (final e in ru.entries) {
        expect(RegExp(r'[ўқғҳЎҚҒҲ]').hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
      }
      for (final e in cyr.entries) {
        final withoutBrands = e.value.replaceAll('AVA', '').replaceAll('Telegram', '').replaceAll(RegExp(r'\{\w+\}'), '');
        expect(RegExp(r'[A-Za-z]').hasMatch(withoutBrands), isFalse, reason: '${e.key}: ${e.value}');
      }
    });

    test('ўчиқ ҳолат матнларида бонус/пул сўзи йўқ; пул бирлиги — мавжуд калитлардагидек', () {
      for (final lang in [cyr, lat, ru]) {
        for (final k in ['invb_row_title', 'invb_row_sub_off', 'invb_sheet_title_off', 'invb_sheet_body_off', 'invb_copy_link', 'invb_link_copied', 'invb_load_error', 'invb_retry']) {
          expect(lang[k]!.toLowerCase(), isNot(contains('бонус')), reason: k);
          expect(lang[k]!.toLowerCase(), isNot(contains('bonus')), reason: k);
          expect(lang[k]!.toLowerCase(), isNot(contains('сўм')), reason: k);
        }
      }
      expect(cyr['invb_row_sub_on'], contains('{amount} сўм'));
      expect(lat['invb_row_sub_on'], contains('{amount} söm'));
      expect(ru['invb_row_sub_on'], contains('{amount} сум'));
      expect(cyr['invb_home_caption'], contains('{amount} сўм'));
      expect(lat['invb_home_caption'], contains('{amount} söm'));
      expect(ru['invb_home_caption'], contains('{amount} сум'));
    });
  });
}
