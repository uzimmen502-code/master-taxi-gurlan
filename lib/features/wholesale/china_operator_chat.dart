import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../chat/screens/chat_screen.dart';
import '../profile/screens/profile_screen.dart';
import 'models/wholesale_product.dart';

/// Хитой бозорида ёзишма — сотувчига эмас, AVA ходимига.
///
/// Эга 2026-12-26: «фойдаланувчининг ёзишмалари АВА ходимига келиб тушсин, чунки фойдаланувчи
/// инглиз хитой тилини билмаслиги мумкин». Аввал «Буюртма ёзиш» сотувчи билан тўғридан-тўғри
/// чат очарди (`deal_chats`).
///
/// Мавжуд «AVA ёрдам» чати ишлатилади (`support_chats/{телефон}` — админ вебдаги чат бўлими жавоб
/// беради; жавоб фойдаланувчига push ва «Хабарлар»да келади): янги коллекция, функция ёки rules
/// йўқ. Қайси товар ҳақида ёзилаётгани ходимга аён бўлиши учун товар номи ва ID ёзиш майдонига
/// олдиндан қўйилади — фойдаланувчи саволини қўшиб, ўзи юборади.

/// Ёзиш майдонига қўйиладиган бошланғич матн ([template] — `china_write_draft`).
String chinaOperatorDraft(String template, WholesaleProduct product) =>
    template.replaceAll('{title}', product.title.trim()).replaceAll('{id}', product.id);

/// Натижа: чат очилган бўлса (у ёпилгач) — `true`; меҳмон (рўйхатдан ўтишга чақирилди) — `false`.
///
/// [chatBuilder] — тест учун (ҳақиқийси [ChatScreen], унга Firebase керак).
Future<bool> openChinaOperatorChat(
  BuildContext context, {
  required WholesaleProduct product,
  required String myUid,
  Widget Function(String targetPhone, String draft)? chatBuilder,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  // Меҳмон (телефонсиз) — рўйхатдан ўтишга чақирилади ([openDealChatFlow] билан бир хил тартиб).
  if (myUid.length < 11) {
    messenger.showSnackBar(SnackBar(
      content: Text(context.tr('china_write_login_required')),
      action: SnackBarAction(
        label: context.tr('deal_chat_login_cta'),
        onPressed: () => navigator.push(
          MaterialPageRoute<void>(builder: (_) => const ProfileScreen()),
        ),
      ),
    ));
    return false;
  }
  final draft = chinaOperatorDraft(context.tr('china_write_draft'), product);
  await navigator.push(MaterialPageRoute<void>(
    builder: (_) => chatBuilder != null ? chatBuilder(myUid, draft) : ChatScreen(targetPhone: myUid, initialDraft: draft),
  ));
  return true;
}
