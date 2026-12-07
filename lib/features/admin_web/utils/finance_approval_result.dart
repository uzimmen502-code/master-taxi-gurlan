import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

/// Moliya amallari — ikkinchi tasdiq va server xato matnlari (ega 2026-12-07).
///
/// Server (functions/finance_guards.js) summa chegaradan katta bo'lsa amalni BAJARMAYDI:
/// `{ok: true, pendingApproval: true, status: 'pending_approval', approvalId, messages{uz_Cyrl,uz_Latn,ru}}`
/// qaytaradi. Bu muvaffaqiyat EMAS — panel «Иккинчи тасдиқ кутилмоқда» ko'rsatadi.
/// Xatolarda server `details.messages` (3 til) va `details.errorCode` beradi.

/// «Иккинчи тасдиқ кутилмоқда» — server javobida `messages` bo'lmasa ishlatiladi.
const Map<String, String> kFinancePendingApprovalMessages = {
  'uz_Cyrl': 'Иккинчи тасдиқ кутилмоқда: сумма чегарадан катта, бошқа молия ходими тасдиқлагандан кейин бажарилади.',
  'uz_Latn': 'Ikkinçi tasdiq kutilmoqda: summa çegaradan katta, boşqa moliya xodimi tasdiqlagandan keyin bajariladi.',
  'ru': 'Ожидается второе подтверждение: сумма выше порога, операция выполнится после подтверждения другого сотрудника финансов.',
};

/// Joriy til kaliti: `uz_Cyrl` (standart) / `uz_Latn` / `ru`.
String financeLangKey(BuildContext? context) {
  final locale = context == null ? null : Localizations.maybeLocaleOf(context);
  if (locale == null) return 'uz_Cyrl';
  if (locale.languageCode == 'ru') return 'ru';
  if (locale.languageCode == 'uz' && locale.scriptCode == 'Latn') return 'uz_Latn';
  return 'uz_Cyrl';
}

/// `{uz_Cyrl, uz_Latn, ru}` xaritasidan joriy tildagi matn (bo'lmasa uz_Cyrl).
String? pickFinanceMessage(BuildContext? context, Object? messages) {
  if (messages is! Map) return null;
  final key = financeLangKey(context);
  final v = messages[key] ?? messages['uz_Cyrl'];
  final s = v?.toString().trim() ?? '';
  return s.isEmpty ? null : s;
}

/// Callable javobi ikkinchi tasdiqqa tushganmi.
bool isFinancePendingApproval(Object? data) {
  if (data is! Map) return false;
  return data['pendingApproval'] == true || data['status'] == 'pending_approval';
}

/// Ikkinchi tasdiq matni (server matni bo'lsa — o'sha, aks holda standart 3 tilli matn).
String financePendingApprovalText(BuildContext? context, Object? data) {
  final fromServer = data is Map ? pickFinanceMessage(context, data['messages']) : null;
  return fromServer ?? pickFinanceMessage(context, kFinancePendingApprovalMessages)!;
}

/// Callable xatosi uchun foydalanuvchi matni: `details.messages` (3 til) → `message` → `code`.
String financeErrorText(BuildContext? context, Object error) {
  if (error is FirebaseFunctionsException) {
    final details = error.details;
    if (details is Map) {
      final m = pickFinanceMessage(context, details['messages']);
      if (m != null) return m;
    }
    return error.message ?? error.code;
  }
  return error.toString();
}

/// Ikkinchi tasdiq SnackBar'i (muvaffaqiyat rangida EMAS — kutish holati).
void showFinancePendingSnack(ScaffoldMessengerState messenger, BuildContext? context, Object? data) {
  messenger.showSnackBar(SnackBar(
    content: Text(financePendingApprovalText(context, data)),
    backgroundColor: Colors.orange.shade800,
    duration: const Duration(seconds: 6),
  ));
}
