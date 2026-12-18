import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/utils/formatters.dart';
import '../home/home_module_gate.dart';
import '../tv_market/models/tv_shop.dart';
import 'domain/gold_market.dart';
import 'screens/gold_listing_form_screen.dart';
import 'screens/gold_market_entry_screen.dart';
import 'widgets/gold_add_more_sheet.dart';

/// «Тилла бозори»га кириш — ЯГОНА йўл (бош экран карточкаси). Модул дарвозаси `gold_market` (сукут ёпиқ):
/// ёпиқ бўлса — мавжуд «Тез кунда / мавжуд эмас» хабари ([HomeModuleGate.onTapBlocked]).
/// `canOpen`, `push` — тест учун.
Future<void> openGoldMarket(
  BuildContext context, {
  bool Function(String moduleId)? canOpen,
  Future<void> Function(Widget screen)? push,
}) async {
  if (!(canOpen ?? HomeModuleGate.canOpen)(kGoldModuleId)) {
    HomeModuleGate.onTapBlocked(context, kGoldModuleId);
    return;
  }
  const screen = GoldMarketEntryScreen();
  await (push ?? (s) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => s)))(screen);
}

Future<String> _ownPhone() async {
  final prefs = await SharedPreferences.getInstance();
  return canonicalPhoneId(prefs.getString('user_phone') ?? '');
}

/// Тилла эълони формаси — янги ([existing] `null`, [category] олдиндан танланиши мумкин) ёки таҳрир. Кириш нуқталари:
/// тилла бозоридаги қизил «+», бош экран «＋» → дўкон → «Қаерда сотасиз?» → «Тилла» чипи, эга рўйхатидаги тилла эълони.
/// Телефонсиз — мавжуд «профилда рақам керак» хабари. Натижа: `true` — сақланди.
/// [startAtDetails] — [category] танланган ҳолда тафсилотлар қадамидан (витрина «+», эга 2026-12-18 2-тур).
///
/// Эга 2026-12-18 (2-тур): ЯНГИ эълон жойлангач (ихтиёрий видео қадамидан кейин, форма ёпилгач) — «Эълон жойланди.
/// Яна маҳсулот қўшасизми?» ойнаси ([showGoldAddMoreSheet]): «Яна қўшиш» — ШУ бўлим танланган янги форма
/// (тафсилотлар қадамидан), «Тайёр» / ёпиш — чақирган экранга (тилла бозорига) қайтиш. Таҳрирда ойна йўқ (аввалгидек).
/// [askAddMore] — тест учун.
Future<bool> openGoldListingForm(
  BuildContext context, {
  TvShopItem? existing,
  String? category,
  bool startAtDetails = false,
  Future<String> Function()? ownPhone,
  Future<bool?> Function(Widget screen)? push,
  Future<bool> Function(BuildContext context)? askAddMore,
}) async {
  final phone = existing != null ? canonicalPhoneId(existing.ownerPhone) : await (ownPhone ?? _ownPhone)();
  if (!context.mounted) return false;
  if (phoneDigits(phone).length < 9) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('need_phone_profile'))));
    return false;
  }
  final open = push ?? (s) => Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => s));
  var cat = category;
  var atDetails = startAtDetails;
  var savedAny = false;
  while (true) {
    String? created;
    final screen = GoldListingFormScreen(
      ownerPhone: phone,
      existing: existing,
      initialCategory: cat,
      startAtDetails: atDetails,
      onCreated: existing == null ? (c) => created = c : null,
    );
    final saved = await open(screen) == true;
    savedAny = savedAny || saved;
    final nextCategory = created;
    if (!saved || existing != null || nextCategory == null || !context.mounted) return savedAny;
    final more = await (askAddMore ?? showGoldAddMoreSheet)(context);
    if (!more || !context.mounted) return savedAny;
    cat = nextCategory;
    atDetails = true;
  }
}
