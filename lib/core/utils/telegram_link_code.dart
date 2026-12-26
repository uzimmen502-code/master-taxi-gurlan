import 'package:cloud_functions/cloud_functions.dart';
import 'package:url_launcher/url_launcher.dart';

/// `createTelegramLinkCode` javobi (functions/telegram_wallet_bot.js): bir martalik kod va bot havolasi
/// (`https://t.me/<bot>?start=link_<code>`).
///
/// Umumiy: hamyon to'ldirish paneli va raqamni Telegram orqali tasdiqlash oynasi (ega 2026-12-06)
/// bir xil chaqiruv va ochish yo'lidan foydalanadi.
class TelegramLinkCode {
  const TelegramLinkCode({this.code, this.deepLink, this.botUsername});

  factory TelegramLinkCode.fromMap(Map<dynamic, dynamic> m) => TelegramLinkCode(
        code: m['code'] as String?,
        deepLink: m['deepLink'] as String?,
        botUsername: m['botUsername'] as String?,
      );

  final String? code;
  final String? deepLink;
  final String? botUsername;

  /// Bot sahifasi — [deepLink] ochilmasa zaxira.
  String? get botUrl {
    final u = botUsername;
    return (u != null && u.isNotEmpty) ? 'https://t.me/$u' : null;
  }
}

/// `createTelegramLinkCode` server xabari → l10n kaliti (`userErrorMessage(byServerMessage: …)` uchun).
const telegramLinkErrorByServerMessage = {
  'Avval ilovada ro\'yxatdan o\'ting': 'prof_err_register_first',
};

/// `createTelegramLinkCode`. [purpose] — `null`: hamyon (avvalgi xatti-harakat, maydon yuborilmaydi);
/// `'phone_verify'`: raqamni tasdiqlash (ega 2026-12-06). [phone] berilmasa server token raqamini oladi.
Future<TelegramLinkCode> requestTelegramLinkCode({
  String? phone,
  int? amount,
  String? purpose,
  FirebaseFunctions? functions,
}) async {
  final res = await (functions ?? FirebaseFunctions.instance)
      .httpsCallable('createTelegramLinkCode')
      .call({
    if (phone != null) 'phone': phone,
    if (amount != null) 'amount': amount,
    if (purpose != null) 'purpose': purpose,
  });
  final data = res.data;
  return TelegramLinkCode.fromMap(data is Map ? data : const {});
}

/// Havolani tashqi ilovada (Telegram) ochadi. Bo'sh / noto'g'ri / ochilmadi — `false`.
Future<bool> launchExternalUrl(String? url) async {
  if (url == null || url.isEmpty) return false;
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Telegram «улашиш» ойнаси ҳаволаси: `https://t.me/share/url?url=<ҳавола>&text=<матн>` (иккаласи URL-кодланади).
/// Умумий: шажара таклифи (`familyTelegramShareUrl`) ва «Telegram'да улашиш» (таклиф ҳаволаси, эга 2026-12-26).
String telegramShareUrl(String url, String text) =>
    'https://t.me/share/url?url=${Uri.encodeComponent(url)}&text=${Uri.encodeComponent(text)}';

/// Avval [TelegramLinkCode.deepLink], ochilmasa bot sahifasi. [openUrl] — test uchun.
Future<bool> openTelegramLink(
  TelegramLinkCode link, {
  Future<bool> Function(String? url)? openUrl,
}) async {
  final open = openUrl ?? launchExternalUrl;
  return await open(link.deepLink) || await open(link.botUrl);
}
