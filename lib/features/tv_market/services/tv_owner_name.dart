import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/formatters.dart';
import '../../../repositories/user_repository.dart';
import '../models/tv_clip.dart';
import '../repositories/tv_public_profiles_repository.dart';
import 'tv_clip_geo.dart';
import 'tv_clip_owner.dart' show tvClipIsMine;

/// Телефон, бўш, @nick ва UI fallback матнларини чиқариб ташлайди.
bool tvOwnerNameLooksFake(String raw) => tvOwnerDisplayName(raw).isEmpty;

/// Ролик устидаги исм: клипдаги жойлаштирувчи → оммавий профил →
/// фақат ўз роликингиз бўлса локал профил. «Фойдаланувчи» қайтарилмайди.
String tvPublisherOverlayName({
  required TvClip clip,
  required String viewerPhone,
  required String viewerDisplayName,
  Map<String, String> publicNames = const {},
  String viewerUid = '',
}) {
  final stored = tvOwnerDisplayName(clip.ownerName);
  if (stored.isNotEmpty) return stored;
  // [publicNames] калити — эга uid'и (махфийлик 2-қисм) ёки эски клипда телефон.
  final pub = publicNames[_ownerKey(clip)] ?? '';
  if (pub.isNotEmpty) return pub;
  if (tvClipIsMine(clip, mePhone: viewerPhone, meUid: viewerUid)) {
    return tvOwnerDisplayName(viewerDisplayName);
  }
  return '';
}

/// Визитка калити: `ownerUid` (махфийлик 2-қисм, эга 2026-12-15); эски клипда uid ҳали йўқ — каноник телефон.
String _ownerKey(TvClip c) => c.ownerUid.isNotEmpty ? c.ownerUid : canonicalPhoneId(c.ownerPhone);

/// `ownerName` бўш/@nick/телефон бўлган клипларга оммавий исм қўяди.
Future<List<TvClip>> applyPublicPublisherNames(List<TvClip> clips) async {
  final hydrated = await hydrateTvPublisherNames(clips);
  return hydrated.clips;
}

class TvPublisherHydrate {
  const TvPublisherHydrate({
    required this.clips,
    required this.publicNames,
  });
  final List<TvClip> clips;
  final Map<String, String> publicNames;
}

/// CDN лентасидаги сервер визиткалари (эга 2026-12-15): каноник эга id → визитка. Тўлиқ бўлмаган
/// визитка ([TvFeedOwner.displayName] `null`) киритилмайди — у эга аввалгидек ўқилади.
Map<String, TvPublicCard> tvFeedOwnerCards(Iterable<TvClip> clips) {
  final out = <String, TvPublicCard>{};
  for (final c in clips) {
    final owner = c.feedOwner;
    final name = owner?.displayName;
    final id = _ownerKey(c);
    if (owner == null || name == null || id.isEmpty) continue;
    out[id] = TvPublicCard(name: name, photoUrl: owner.photoUrl);
  }
  return out;
}

/// Барча жойлаштирувчилар учун `tv_public_profiles` / дўкон номи.
///
/// T2 (эга 2026-12-07): ҳар эга учун БИТТА профиль ўқиши (исм + расм бирга; аввал икки марта) ва
/// сеанс кеши — лента «яна юклаш»да фақат ЯНГИ эгалар ўқилади (аввал барча клиплар учун қайтадан).
/// Эга тумани ҳам кешланади ([TvClipGeo.resolveForOwners]).
/// Эга 2026-12-15: CDN клипида сервер визиткаси бўлса ([TvClip.feedOwner]) — шу эга профили ЎҚИЛМАЙДИ.
/// Махфийлик 2-қисм (эга 2026-12-15, шартнома §3): `ownerUid`ли клип эгаси — телефонсиз кўзгудан
/// (`tv_public_profiles_u/{uid}`; туман — клипнинг ўзидан). Фақат uid'и ҳали йўқ эски клип — аввалгидек телефон
/// ҳужжатидан (ўтиш даври fallback'и, backfill'дан кейин ишлатилмайди).
Future<TvPublisherHydrate> hydrateTvPublisherNames(List<TvClip> clips) async {
  if (clips.isEmpty) {
    return const TvPublisherHydrate(clips: [], publicNames: {});
  }
  final legacy = clips.where((c) => c.ownerUid.isEmpty);
  final phones = legacy.map((c) => c.ownerPhone);
  final uids = clips.where((c) => c.ownerUid.isNotEmpty).map((c) => c.ownerUid);
  final known = tvFeedOwnerCards(clips);
  final repo = TvPublicProfilesRepository();
  final results = await Future.wait([
    repo.fetchCards(phones, known: known),
    TvClipGeo.resolveForOwners(phones),
    repo.fetchCardsByUid(uids, known: known),
  ]);
  final cards = {...results[0] as Map<String, TvPublicCard>, ...results[2] as Map<String, TvPublicCard>};
  final geos = results[1] as Map<String, ({String id, String label})>;
  final names = <String, String>{
    for (final e in cards.entries)
      if (e.value.name.isNotEmpty) e.key: e.value.name,
  };
  return TvPublisherHydrate(
    publicNames: names,
    clips: [
      for (final c in clips)
        // Клипнинг ўз тўлиқ сервер визиткаси бўлса — шу (аввалгидек); бўлмаса — uid кўзгусидан ўқилгани.
        if (c.ownerUid.isNotEmpty)
          _withCard(c, c.feedOwner?.displayName != null ? null : cards[c.ownerUid])
        // Эгаси номаълум клип (uid ҳам, телефон ҳам йўқ) — визитка клипнинг ўзидан.
        else if (c.ownerPhone.isEmpty)
          _withOwnCard(c)
        else
          c.copyWith(
          ownerName: tvOwnerDisplayName(c.ownerName).isNotEmpty
              ? c.ownerName
              : (names[canonicalPhoneId(c.ownerPhone)] ?? c.ownerName),
          ownerPhotoUrl: (cards[canonicalPhoneId(c.ownerPhone)]?.photoUrl ?? '').isNotEmpty
              ? cards[canonicalPhoneId(c.ownerPhone)]!.photoUrl
              : c.ownerPhotoUrl,
          districtId: geos[canonicalPhoneId(c.ownerPhone)]?.id,
          districtLabel: geos[canonicalPhoneId(c.ownerPhone)]?.label,
        ),
    ],
  );
}

/// uid калитли визитка (сервер CDN визиткаси ёки `tv_public_profiles_u`): клипдаги яроқли исм устун; туман —
/// клипнинг ўзидан (бегона `users` ҳужжати ўқилмайди). Визитка йўқ — клипнинг ўз визиткаси ([_withOwnCard]).
TvClip _withCard(TvClip c, TvPublicCard? card) {
  if (card == null) return _withOwnCard(c);
  return c.copyWith(
    ownerName: tvOwnerDisplayName(c.ownerName).isNotEmpty || card.name.isEmpty ? c.ownerName : card.name,
    ownerPhotoUrl: card.photoUrl.isNotEmpty ? card.photoUrl : c.ownerPhotoUrl,
  );
}

/// Телефонсиз CDN клипи (эга 2026-12-15): сервер визиткаси ([TvClip.feedOwner]) исм/расмга қўйилади — профил
/// ўқилмайди (эга id'си, яъни телефон, иловада йўқ). Визитка тўлиқ бўлмаса — клип ўзгаришсиз.
TvClip _withOwnCard(TvClip c) {
  final owner = c.feedOwner;
  final name = owner?.displayName;
  return c.copyWith(
    ownerName: tvOwnerDisplayName(c.ownerName).isNotEmpty || name == null || name.isEmpty ? c.ownerName : name,
    ownerPhotoUrl: (owner?.photoUrl ?? '').isNotEmpty ? owner!.photoUrl : c.ownerPhotoUrl,
  );
}

/// Жойлаштирувчи исми: prefs → Firestore `users.name` → Auth.
/// Топилса prefs ва `tv_public_profiles` га ёзилади (бошқалар ҳам ўқийди).
Future<String> resolveLocalTvOwnerGivenName({String phone = ''}) async {
  final prefs = await SharedPreferences.getInstance();
  final fromPrefs = tvOwnerDisplayName(prefs.getString('user_name') ?? '');
  if (fromPrefs.isNotEmpty) {
    await syncTvPublisherPublicName(fromPrefs, phone: phone);
    return fromPrefs;
  }

  final uid = canonicalPhoneId(prefs.getString('user_phone') ?? phone);
  if (uid.isNotEmpty) {
    try {
      final profile = await UserRepository().getById(uid);
      final fromFs = tvOwnerDisplayName(profile?.name ?? '');
      if (fromFs.isNotEmpty) {
        await prefs.setString('user_name', fromFs);
        await syncTvPublisherPublicName(fromFs, phone: uid);
        return fromFs;
      }
    } catch (_) {}
  }

  final authName = FirebaseAuth.instance.currentUser?.displayName ?? '';
  final fromAuth = tvOwnerDisplayName(authName);
  if (fromAuth.isNotEmpty) {
    await prefs.setString('user_name', fromAuth);
    await syncTvPublisherPublicName(fromAuth, phone: phone);
  }
  return fromAuth;
}

/// Охирги ёзилган оммавий исм (қурилмада): `uid|исм` ва вақт (мс).
const kTvPublicNameSyncedKey = 'tv_public_name_synced';
const kTvPublicNameSyncedAtKey = 'tv_public_name_synced_at';

/// Шу исм шу фойдаланувчи учун яқинда ёзилганми — у ҳолда қайта ёзилмайди (T3, эга 2026-12-07:
/// аввал `tv_public_profiles/{me}` ҲАР лента очилишида ёзиларди). [maxAge] дан эски бўлса барибир
/// ёзилади — ҳужжат серверда ўчирилган/тикланмаган бўлса ҳам исм ўз-ўзидан қайтади.
bool tvPublicNameSyncNeeded({
  required String uid,
  required String display,
  required String? syncedMarker,
  required int? syncedAtMs,
  required DateTime now,
  Duration maxAge = const Duration(days: 7),
}) {
  if (syncedMarker != '$uid|$display' || syncedAtMs == null) return true;
  return now.difference(DateTime.fromMillisecondsSinceEpoch(syncedAtMs)) >= maxAge;
}

Future<void> syncTvPublisherPublicName(String name, {String phone = ''}) async {
  final display = tvOwnerDisplayName(name);
  if (display.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  final uid = canonicalPhoneId(prefs.getString('user_phone') ?? phone);
  if (uid.isEmpty) return;
  final now = DateTime.now();
  if (!tvPublicNameSyncNeeded(
    uid: uid,
    display: display,
    syncedMarker: prefs.getString(kTvPublicNameSyncedKey),
    syncedAtMs: prefs.getInt(kTvPublicNameSyncedAtKey),
    now: now,
  )) {
    return;
  }
  try {
    await TvPublicProfilesRepository().upsert(uid: uid, name: display);
    await prefs.setString(kTvPublicNameSyncedKey, '$uid|$display');
    await prefs.setInt(kTvPublicNameSyncedAtKey, now.millisecondsSinceEpoch);
  } catch (_) {}
}
