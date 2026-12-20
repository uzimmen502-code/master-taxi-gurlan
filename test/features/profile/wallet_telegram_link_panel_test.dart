// Батч 153, 6-банд (эга 2026-12-20): ҳамён тўлдиришда БИТТА тугма «Ҳамённи тўлдириш» — ҲАР босишда янги код билан
// қайта боғлаш (сумма кодга бириктирилади), бот қайси Telegram аккаунтдан очилса ҳам ишлайди. Бот томони —
// `fix/wallet-bot-state` (код сумма деб ўқилмайди, такрор идемпотент). «Қайта боғлаш» тугмаси ва калити йўқ.
//
//   flutter test test/features/profile/wallet_telegram_link_panel_test.dart
//
// Локализация делегати атайлаб йўқ: `context.tr(key)` калитнинг ўзини қайтаради.

import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/utils/telegram_link_code.dart';
import 'package:ava_gurlan/features/profile/widgets/wallet_telegram_link_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const phone = '901234567';
  late List<String> log;

  Future<void> pump(WidgetTester t, {String telegramId = '', int? amount = 50000}) async {
    log = [];
    var n = 0;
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
          requestLink: (a) async {
            n++;
            log.add('link:$a');
            final code = '12345$n';
            return TelegramLinkCode(code: code, deepLink: 'https://t.me/AvaBot?start=link_$code', botUsername: 'AvaBot');
          },
        ),
      ),
    ));
  }

  testWidgets('боғланган — битта тугма; ҲАР босишда янги код (сумма билан) ва link_ ҳаволаси', (t) async {
    await pump(t, telegramId: '777');
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byType(TextButton), findsNothing, reason: '«Қайта боғлаш» тугмаси йўқ');
    await t.tap(find.byKey(const ValueKey('wallet-open-bot')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('wallet-open-bot')));
    await t.pumpAndSettle();
    expect(log, [
      'link:50000',
      'open:https://t.me/AvaBot?start=link_123451',
      'link:50000',
      'open:https://t.me/AvaBot?start=link_123452',
    ]);
    expect(log.where((x) => x.contains('deposit_')), isEmpty, reason: 'эски «тўғридан-тўғри депозит» йўли йўқ');
    expect(find.byType(SelectableText), findsOneWidget, reason: 'код (қўлда /link учун) кўринади');
  });

  testWidgets('боғланмаган — ўша йўл: код ва бот', (t) async {
    await pump(t);
    expect(find.byType(FilledButton), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('wallet-link-bot')));
    await t.pumpAndSettle();
    expect(log, ['link:50000', 'open:https://t.me/AvaBot?start=link_123451']);
  });

  testWidgets('сумма танланмади — ҳеч нарса (код сўралмайди)', (t) async {
    await pump(t, telegramId: '777', amount: null);
    await t.tap(find.byKey(const ValueKey('wallet-open-bot')));
    await t.pumpAndSettle();
    expect(log, isEmpty);
  });

  test('«Қайта боғлаш» калити учала тилдан олиб ташланган', () {
    for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
      final m = jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
      expect(m.containsKey('wlt_tg_relink'), isFalse, reason: l);
      expect((m['wlt_topup_btn'] as String).trim(), isNotEmpty, reason: l);
    }
  });
}
