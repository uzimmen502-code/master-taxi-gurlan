// Батч 153, 6-банд (эга 2026-12-20): ҳамён тўлдиришда БИТТА тугма «Ҳамённи тўлдириш». Боғланиш фаол — тўғридан-тўғри
// бот тўлдириш ҳаволаси; боғланмаган / бекор қилинган / текшириб бўлмади — аввал ўзи қайта боғлайди. «Қайта боғлаш»
// тугмаси ва калити олиб ташланган. Пул оқими ва сервер ўзгармаган.
//
//   flutter test test/features/profile/wallet_telegram_link_panel_test.dart
//
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/utils/telegram_link_code.dart';
import 'package:ava_gurlan/features/profile/widgets/wallet_amount_sheet.dart';
import 'package:ava_gurlan/features/profile/widgets/wallet_telegram_link_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const phone = '901234567';

  group('telegramLinkDocActive (соф)', () {
    test('фаол ва шу телефонники — true; бекор/бошқа ҳамён/йўқ — false', () {
      expect(telegramLinkDocActive({'status': 'active', 'uid': '998901234567'}, phone: phone), isTrue);
      expect(telegramLinkDocActive({'status': 'revoked', 'uid': '998901234567'}, phone: phone), isFalse);
      expect(telegramLinkDocActive({'status': 'active', 'uid': '998907777777'}, phone: phone), isFalse);
      expect(telegramLinkDocActive({'uid': '998901234567'}, phone: phone), isFalse);
      expect(telegramLinkDocActive(null, phone: phone), isFalse);
      expect(telegramLinkDocActive({'status': 'active', 'uid': ''}, phone: ''), isFalse);
    });

    test('telegramId бўш — Firestore ўқилмайди, false', () async {
      expect(await telegramLinkActive('  ', phone: phone), isFalse);
    });
  });

  group('панел', () {
    late List<String> log;

    Future<void> pump(WidgetTester t, {String telegramId = '', bool active = true, int? amount = 50000}) async {
      log = [];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WalletTelegramLinkPanel(
            phone: phone,
            userData: {if (telegramId.isNotEmpty) 'telegramId': telegramId, 'telegramUsername': 'ali'},
            pickAmount: (_, __, ___) async => amount,
            openUrl: (url) async {
              log.add('open:$url');
              return true;
            },
            linkActive: (id) async {
              log.add('check:$id');
              return active;
            },
            requestLink: (a) async {
              log.add('link:$a');
              return const TelegramLinkCode(
                code: '123456',
                deepLink: 'https://t.me/AvaBot?start=link_123456',
                botUsername: 'AvaBot',
              );
            },
          ),
        ),
      ));
    }

    testWidgets('боғланган ва фаол — битта тугма; бот тўлдириш ҳаволаси, қайта боғланмайди', (t) async {
      await pump(t, telegramId: '777');
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.byType(TextButton), findsNothing, reason: '«Қайта боғлаш» тугмаси йўқ');
      expect(find.text('wlt_tg_relink'), findsNothing);
      await t.tap(find.byKey(const ValueKey('wallet-open-bot')));
      await t.pumpAndSettle();
      expect(log, ['check:777', 'open:${walletBotDepositUrl('AvaZonaWalletBot', 50000)}']);
    });

    testWidgets('боғланган, лекин фаол эмас — ўзи қайта боғлайди (сумма билан) ва бот очилади; код кўринади', (t) async {
      await pump(t, telegramId: '777', active: false);
      await t.tap(find.byKey(const ValueKey('wallet-open-bot')));
      await t.pumpAndSettle();
      expect(log, ['check:777', 'link:50000', 'open:https://t.me/AvaBot?start=link_123456']);
      expect(find.byType(SelectableText), findsOneWidget, reason: 'код (қўлда /link учун) боғланган ҳолатда ҳам');
    });

    testWidgets('боғланмаган — текширувсиз дарҳол боғлаш ва бот', (t) async {
      await pump(t);
      expect(find.byType(FilledButton), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wallet-link-bot')));
      await t.pumpAndSettle();
      expect(log, ['link:50000', 'open:https://t.me/AvaBot?start=link_123456']);
    });

    testWidgets('сумма танланмади — ҳеч нарса (текширув ҳам, боғлаш ҳам йўқ)', (t) async {
      await pump(t, telegramId: '777', amount: null);
      await t.tap(find.byKey(const ValueKey('wallet-open-bot')));
      await t.pumpAndSettle();
      expect(log, isEmpty);
    });
  });

  test('«Қайта боғлаш» калити учала тилдан олиб ташланган', () {
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
      expect(m.containsKey('wlt_tg_relink'), isFalse, reason: l);
      expect((m['wlt_topup_btn'] as String).trim(), isNotEmpty, reason: l);
    }
  });
}
