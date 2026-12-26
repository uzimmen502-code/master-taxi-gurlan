// Эга 2026-11-29: (а) сана йўқ — танишув жимгина яширилмайди, «18+, санангизни киритинг» изоҳи;
// «Барча хизматлар» плиткаси ва `_openDating` ҳам шу қоидада (ёш 18..50). (б) Пул ечишдан ОЛДИН сана
// талаби кўринади, тугма ўчиқ. (в) Ҳамёнда бонус учун сана изоҳи.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/utils/payment_provider_launcher.dart';
import 'package:ava_gurlan/features/home/home_services_catalog.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/service_spotlight_item.dart';
import 'package:ava_gurlan/features/profile/widgets/birth_date_required_prompt.dart';
import 'package:ava_gurlan/features/profile/widgets/wallet_withdraw_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _lang(String l) =>
    jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

bool _all(String _) => true;

String _birthForAge(int age) => '${DateTime.now().year - age}-01-01';

HomeServiceActions _actions({bool? datingTileVisible}) => datingTileVisible == null
    ? HomeServiceActions(
        push: (_) async {},
        openModule: (_) async {},
        openYukModule: (_, __) async {},
        openPayment: (PaymentProviderApp _) async {},
        openDating: () async {},
        showComingSoon: () {},
      )
    : HomeServiceActions(
        push: (_) async {},
        openModule: (_) async {},
        openYukModule: (_, __) async {},
        openPayment: (PaymentProviderApp _) async {},
        openDating: () async {},
        showComingSoon: () {},
        datingTileVisible: datingTileVisible,
      );

Future<List<ServiceSpotlightItem>> _catalog(WidgetTester t, HomeServiceActions a) async {
  late List<ServiceSpotlightItem> items;
  await t.pumpWidget(MaterialApp(
    home: Builder(builder: (context) {
      items = buildHomeServices(context, a: a);
      return const SizedBox.shrink();
    }),
  ));
  return items;
}

void main() {
  group('(а) бош саҳифа: dating_birth изоҳ карточкаси', () {
    // Эга 2026-12-26: бўлим бошида доимий «Яқинларим — Оила шажараси» (`family`); танишув (ёки изоҳи) — ундан кейин.
    test('сана йўқ — танишув ўрнида (Яқинларимдан кейин) dating_birth, dating йўқ', () {
      final ids = homeAdsServicesCardIds(
        isVisible: _all,
        viewerBirthDate: '',
        restaurantsAllowed: false,
        birthDatePromptVisible: true,
        datingBirthHintVisible: true,
      );
      expect(ids.take(2).toList(), ['family', 'dating_birth']);
      expect(ids.contains('dating'), isFalse);
      // Умумий «Туғилган кунингизни киритинг» карточкаси ўз жойида қолади.
      expect(ids.contains('birth_date'), isTrue);
    });
    test('сана бор (18..50) — dating, изоҳ йўқ', () {
      final ids = homeAdsServicesCardIds(
        isVisible: _all,
        viewerBirthDate: _birthForAge(30),
        restaurantsAllowed: false,
      );
      expect(ids.take(2).toList(), ['family', 'dating']);
      expect(ids.contains('dating_birth'), isFalse);
    });
    test('17 ёки 51 ёш — на dating, на изоҳ (ёш ошкор этилмайди)', () {
      for (final age in [17, 51]) {
        final ids = homeAdsServicesCardIds(
          isVisible: _all,
          viewerBirthDate: _birthForAge(age),
          restaurantsAllowed: false,
        );
        expect(ids.contains('dating'), isFalse, reason: '$age');
        expect(ids.contains('dating_birth'), isFalse, reason: '$age');
      }
    });
    test('модул ёпиқ — изоҳ ҳам йўқ', () {
      final ids = homeAdsServicesCardIds(
        isVisible: (id) => id != 'dating',
        viewerBirthDate: '',
        restaurantsAllowed: false,
        datingBirthHintVisible: true,
      );
      expect(ids.contains('dating_birth'), isFalse);
    });
  });

  group('(а) «Барча хизматлар» плиткаси', () {
    testWidgets('сукут — dating бор; datingTileVisible:false — йўқ', (t) async {
      expect((await _catalog(t, _actions())).any((e) => e.moduleId == 'dating'), isTrue);
      expect((await _catalog(t, _actions(datingTileVisible: false))).any((e) => e.moduleId == 'dating'), isFalse);
      expect((await _catalog(t, _actions(datingTileVisible: true))).any((e) => e.moduleId == 'dating'), isTrue);
    });
  });

  test('(а) home_screen: _openDating дарвозаси, карточка ва плитка уланган', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();
    final i = src.indexOf('Future<void> _openDating() async {');
    expect(i, greaterThan(0));
    final body = src.substring(i, src.indexOf('await openDatingTelegramBot(context);', i));
    expect(body.contains('needPhoneForAction(context)'), isTrue);
    expect(body.contains('switch (datingViewerAccess(birthDate))'), isTrue);
    expect(body.contains("showBirthDateRequiredDialog(context, messageKey: 'dating_birth_hint')"), isTrue);
    expect(RegExp(r'case DatingViewerAccess\.hidden:\s+return;').hasMatch(body), isTrue);
    // Ботни очадиган ягона жой — _openDating (deep link/қидирув ҳам шу орқали).
    expect(RegExp(r'openDatingTelegramBot\(context\)').allMatches(src).length, 1);
    expect(src.contains('datingTileVisible: datingGridTileVisible(_user?.birthDate)'), isTrue);
    // Эга 2026-12-14: карточкалар `home_ads_services_cards.dart` да; амал (`openUserInfo`) `home_screen.dart` да уланади.
    final cards = File('lib/features/home/widgets/home_ads_services_cards.dart').readAsStringSync();
    final c = cards.indexOf("'dating_birth' => HomeLiteCardData(");
    expect(c, greaterThan(0));
    final card = cards.substring(c, cards.indexOf("'dating' => HomeLiteCardData(", c));
    expect(card.contains("context.tr('dating_birth_card_title')"), isTrue);
    expect(card.contains("context.tr('dating_birth_card_caption')"), isTrue);
    expect(card.contains('onTap: a.openUserInfo'), isTrue);
    expect(src.contains('openUserInfo: () => openUserInfoScreen(context),'), isTrue);
    expect(src.contains('datingBirthHintVisible: birthMissing,'), isTrue);
  });

  group('(б)(в) қоидалар', () {
    test('birthDateMissing — сервер hasBirthDate билан бир хил', () {
      expect(birthDateMissing(null), isTrue);
      expect(birthDateMissing(''), isTrue);
      expect(birthDateMissing('  '), isTrue);
      expect(birthDateMissing('1990-01-01'), isFalse);
      expect(birthDateMissing(DateTime(1990)), isFalse); // эски Timestamp каби сатр бўлмаган қиймат
    });
    test('withdrawBirthDateRequired — payoutKycVerified устун, ҳужжат йўқ = блок йўқ', () {
      expect(withdrawBirthDateRequired(null), isFalse);
      expect(withdrawBirthDateRequired({'name': 'Ali'}), isTrue);
      expect(withdrawBirthDateRequired({'birthDate': ''}), isTrue);
      expect(withdrawBirthDateRequired({'birthDate': '1990-01-01'}), isFalse);
      expect(withdrawBirthDateRequired({'birthDate': '', 'payoutKycVerified': true}), isFalse);
      expect(withdrawBirthDateRequired({'payoutKycVerified': 'true'}), isTrue);
    });
    test('walletBonusBirthDateHintVisible', () {
      expect(walletBonusBirthDateHintVisible(null), isFalse);
      expect(walletBonusBirthDateHintVisible({}), isTrue);
      expect(walletBonusBirthDateHintVisible({'birthDate': '01.02.1990'}), isFalse);
      // KYC белгиси бонусга таъсир қилмайди (бонус шартлари санага боғлиқ).
      expect(walletBonusBirthDateHintVisible({'payoutKycVerified': true}), isTrue);
    });
  });

  group('(б) WalletWithdrawAction', () {
    testWidgets('сана керак — изоҳ + «Киритиш», тугма ўчиқ', (t) async {
      var withdraw = 0;
      var enter = 0;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WalletWithdrawAction(
            birthDateRequired: true,
            onWithdraw: () => withdraw++,
            onEnterBirthDate: (_) async => enter++,
          ),
        ),
      ));
      final btn = t.widget<ButtonStyleButton>(find.byKey(const ValueKey('wallet_withdraw_btn')));
      expect(btn.onPressed, isNull);
      expect(find.text('wlt_wd_birth_required'), findsOneWidget); // делегатсиз — калит
      await t.tap(find.byKey(const ValueKey('wallet_withdraw_btn')));
      expect(withdraw, 0);
      await t.tap(find.byKey(const ValueKey('birth_required_enter_wlt_wd_birth_required')));
      expect(enter, 1);
    });
    testWidgets('сана бор — изоҳ йўқ, тугма ишлайди', (t) async {
      var withdraw = 0;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WalletWithdrawAction(birthDateRequired: false, onWithdraw: () => withdraw++),
        ),
      ));
      expect(find.byType(BirthDateRequiredNotice), findsNothing);
      await t.tap(find.byKey(const ValueKey('wallet_withdraw_btn')));
      expect(withdraw, 1);
    });
  });

  group('изоҳ ойнаси', () {
    Future<int> run(WidgetTester t, {required bool pressEnter}) async {
      var enter = 0;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showBirthDateRequiredDialog(
              context,
              messageKey: 'dating_birth_hint',
              onEnter: (_) async => enter++,
            ),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('birth_required_dialog')), findsOneWidget);
      expect(find.text('dating_birth_hint'), findsOneWidget);
      if (pressEnter) {
        await t.tap(find.byKey(const ValueKey('birth_required_dialog_enter')));
      } else {
        await t.tap(find.text('close'));
      }
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('birth_required_dialog')), findsNothing);
      return enter;
    }

    testWidgets('«Киритиш» — профил очилади', (t) async {
      expect(await run(t, pressEnter: true), 1);
    });
    testWidgets('«Ёпиш» — ҳеч нарса очилмайди', (t) async {
      expect(await run(t, pressEnter: false), 0);
    });
  });

  test('(б)(в) wallet_screen ва ечиш панели уланган; сервер коди тушунилади', () {
    final ws = File('lib/features/profile/screens/wallet_screen.dart').readAsStringSync();
    expect(ws.contains('if (walletBonusBirthDateHintVisible(profile))'), isTrue);
    expect(ws.contains("messageKey: 'wlt_birth_bonus_notice'"), isTrue);
    expect(ws.contains('birthDateRequired: withdrawBirthDateRequired(profile)'), isTrue);
    final wp = File('lib/features/profile/widgets/wallet_withdraw_panel.dart').readAsStringSync();
    expect(wp.contains("d['code'] == 'KYC_BIRTH_DATE_REQUIRED'"), isTrue);
    expect(wp.contains("return 'wlt_wd_birth_required';"), isTrue);
    expect(wp.contains('birthDateRequired: birthDateRequired,'), isTrue);
  });

  test('матнлар 3 тилда; uz_Latn — янги алифбо (апострофсиз)', () {
    const keys = [
      'birth_req_enter',
      'dating_birth_card_title',
      'dating_birth_card_caption',
      'dating_birth_hint',
      'wlt_wd_birth_required',
      'wlt_birth_bonus_notice',
    ];
    final cy = _lang('uz_Cyrl'), la = _lang('uz_Latn'), ru = _lang('ru');
    for (final k in keys) {
      for (final m in [cy, la, ru]) {
        expect((m[k] as String?)?.isNotEmpty, isTrue, reason: k);
      }
      expect(RegExp("[ʻʼ'‘’`]").hasMatch(la[k] as String), isFalse, reason: 'uz_Latn $k');
    }
    expect(cy['dating_birth_hint'], 'Танишув бўлими 18 ёшдан катталар учун. Кўриш учун туғилган кунингизни киритинг.');
    expect(la['dating_birth_hint'], 'Tanişuv bölimi 18 yoşdan kattalar uçun. Köriş uçun tuğilgan kuningizni kiriting.');
    expect(cy['wlt_wd_birth_required'], 'Пул ечиш учун туғилган кунингизни киритинг');
    expect(la['wlt_wd_birth_required'], 'Pul yeçiş uçun tuğilgan kuningizni kiriting');
    expect(ru['wlt_wd_birth_required'], 'Для вывода денег укажите дату рождения');
    expect(cy['birth_req_enter'], 'Киритиш');
  });
}
