import 'package:flutter/foundation.dart';

import '../../../core/utils/formatters.dart' show phonesMatch;
import '../models/tv_clip.dart';
import '../repositories/tv_clips_repository.dart';

/// Клип эгаси — телефонсиз CDN лентаси учун (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон
/// рақами бўлмасин). `feed/v2` клипида [TvClip.ownerPhone] БЎШ, ўрнига [TvClip.ownerUid] (эганинг Firebase
/// Auth uid'и). Firestore'дан ва `feed/v1`дан келган клипларда — аввалгидек телефон.

/// Шу клип ўзимникими: телефон бор бўлса — телефон бўйича (аввалгидек), йўқ бўлса — Auth uid бўйича.
bool tvClipIsMine(TvClip clip, {required String mePhone, String? meUid}) {
  if (clip.ownerPhone.isNotEmpty) {
    return mePhone.isNotEmpty && phonesMatch(clip.ownerPhone, mePhone);
  }
  final uid = (meUid ?? '').trim();
  return uid.isNotEmpty && clip.ownerUid.isNotEmpty && clip.ownerUid == uid;
}

/// Телефон керак бўлган амал (қўнғироқ, канал/дўкон, маҳсулот эгалиги) БОСИЛГАНДА эга телефонини олади.
///
/// Манба — клипнинг ўз ҳужжати `tv_clips/{id}.ownerPhone` (мавжуд йўл: rules `allow read: if true`; янги қоида
/// ёки callable очилмади). Бир сеансда клип id ва `ownerUid` бўйича кешланади — бир эганинг бошқа клиплари
/// учун қайта ўқилмайди. Ўқиб бўлмаса — клип ўзгаришсиз қайтади (чақирувчи «бажарилмади» дейди).
/// PROPOSED (кейинги қадам): `tv_clips` оммавий ўқишдан `ownerPhone` олинса — шу ерни callable'га алмаштириш.
class TvClipOwnerResolver {
  TvClipOwnerResolver._();

  static final _byClip = <String, String>{};
  static final _byUid = <String, String>{};

  /// Тест учун: клип id → телефон (Firestore ўрнига).
  @visibleForTesting
  static Future<String?> Function(String clipId)? fetchOverride;

  @visibleForTesting
  static void clearCache() {
    _byClip.clear();
    _byUid.clear();
  }

  static Future<TvClip> withPhone(TvClip clip) async {
    if (clip.ownerPhone.isNotEmpty || clip.id.isEmpty) return clip;
    final cached = _byClip[clip.id] ?? (clip.ownerUid.isEmpty ? null : _byUid[clip.ownerUid]);
    if (cached != null && cached.isNotEmpty) return clip.copyWith(ownerPhone: cached);
    var phone = '';
    try {
      phone = ((await (fetchOverride ?? _fetch)(clip.id)) ?? '').trim();
    } catch (e) {
      debugPrint('[TvClipOwner] ${clip.id}: $e');
    }
    if (phone.isEmpty) return clip;
    _byClip[clip.id] = phone;
    if (clip.ownerUid.isNotEmpty) _byUid[clip.ownerUid] = phone;
    return clip.copyWith(ownerPhone: phone);
  }

  static Future<String?> _fetch(String clipId) async {
    final list = await TvClipsRepository().fetchByIds([clipId], max: 1);
    return list.isEmpty ? null : list.first.ownerPhone;
  }
}
