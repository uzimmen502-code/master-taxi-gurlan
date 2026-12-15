import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/formatters.dart';
import '../../../core/utils/photo_upload_queue.dart' show kImmutableMediaCacheControl;
import '../models/tv_shop.dart';

/// Storage'нинг стандарти `private, max-age=0` — ҳеч бир CDN/оралиқ кэш
/// сақламайди, клиент ҳам ҳар сафар қайта сўрайди. Бу файллар эса
/// ўзгармайди: ҳар юклашда янги ном (timestamp + uuid) берилади, шунинг
/// учун `immutable` хавфсиз. Сервер томондаги жуфти:
/// `TV_CLIP_CACHE_CONTROL` (functions/index.js).
const _tvMediaCacheControl = kImmutableMediaCacheControl;

/// Юклаш папкаси (аудит 2026-12-07): storage.rules `tv_clips/`, `tv_profile/`, `tv_shop/` га фақат
/// ТОКЕНДАГИ телефон папкасига ёзишга рухсат беради. Чақирувчилар папкани қурилмада сақланган
/// `user_phone` дан ҳам оларди — рақам алмашгандан кейин у эски бўлиб, юклаш рад этиларди.
/// Шунинг учун токендаги рақам (canonical) устун; у йўқ бўлса — аввалгидек [ownerPhone].
@visibleForTesting
String tvStorageFolder({required String ownerPhone, String? authPhone}) {
  final fromToken = canonicalPhoneId(authPhone ?? '');
  return fromToken.isNotEmpty ? fromToken : ownerPhone;
}

/// Телефонсиз юклаш папкалари (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон бўлмасин).
/// `tv_clips/<телефон>/…` URL'и рақамни ошкор қилади; [uidPaths] ёқилган бўлса (`settings/app.tvMediaUidPaths`)
/// папка — эганинг Firebase Auth uid'и: `tv_clips_u/<uid>/`, аватар — `tv_profile_u/<uid>/`. Сукут — ЎЧИҚ:
/// аввал storage.rules / firestore.rules патчи ва сервер (`functions/tv_clip_media_path.js`) деплой қилинади,
/// кейин эга ёқади. uid ёки токендаги телефон бўлмаса (аноним сессия) — аввалгидек телефон папкаси.
const kTvClipUidRoot = 'tv_clips_u';
const kTvProfileUidRoot = 'tv_profile_u';

@visibleForTesting
({String root, String folder}) tvMediaUploadTarget({
  required String legacyRoot,
  required String uidRoot,
  required bool uidPaths,
  required String ownerPhone,
  String? authPhone,
  String? authUid,
}) {
  final uid = (authUid ?? '').trim();
  final hasPhoneToken = canonicalPhoneId(authPhone ?? '').isNotEmpty;
  if (uidPaths && hasPhoneToken && RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(uid)) {
    return (root: uidRoot, folder: uid);
  }
  return (root: legacyRoot, folder: tvStorageFolder(ownerPhone: ownerPhone, authPhone: authPhone));
}

/// TV Market видеолари учун Storage upload.
class TvStorageService {
  TvStorageService({
    FirebaseStorage? storage,
    String? Function()? authPhone,
    String? Function()? authUid,
    Future<bool> Function()? uidPathsEnabled,
  })  : _storage = storage ?? FirebaseStorage.instance,
        _authPhone = authPhone ?? _currentAuthPhone,
        _authUid = authUid ?? _currentAuthUid,
        _uidPathsEnabled = uidPathsEnabled ?? _readUidPathsFlag;

  final FirebaseStorage _storage;
  final String? Function() _authPhone;
  final String? Function() _authUid;
  final Future<bool> Function() _uidPathsEnabled;
  final _uuid = const Uuid();

  static String? _currentAuthPhone() => FirebaseAuth.instance.currentUser?.phoneNumber;
  static String? _currentAuthUid() => FirebaseAuth.instance.currentUser?.uid;

  /// `settings/app.tvMediaUidPaths` — 10 дақиқа кеш (ҳар юклашда ўқилмасин). Ўқиб бўлмаса — ўчиқ (эски йўл).
  static ({bool on, DateTime at})? _flagMemo;
  static Future<bool> _readUidPathsFlag() async {
    final memo = _flagMemo;
    final now = DateTime.now();
    if (memo != null && now.difference(memo.at) < const Duration(minutes: 10)) return memo.on;
    var on = false;
    try {
      final snap = await FirebaseFirestore.instance.collection('settings').doc('app').get();
      on = snap.data()?['tvMediaUidPaths'] == true;
    } catch (e) {
      debugPrint('[TvStorage] flag $e');
    }
    _flagMemo = (on: on, at: now);
    return on;
  }

  /// [allowUidFolder] `false` — сервер ҳали фақат телефон папкасини қабул қиладиган оқим (бош экран банери видеоси:
  /// `functions/splash_ads.js` `storageOwnedBy`).
  Future<Reference> _ref(String legacyRoot, String uidRoot, String ownerPhone, String name,
      {bool allowUidFolder = true}) async {
    final t = tvMediaUploadTarget(
      legacyRoot: legacyRoot,
      uidRoot: uidRoot,
      uidPaths: allowUidFolder && await _uidPathsEnabled(),
      ownerPhone: ownerPhone,
      authPhone: _authPhone(),
      authUid: _authUid(),
    );
    return _storage.ref().child(t.root).child(t.folder).child(name);
  }

  String _folder(String ownerPhone) =>
      tvStorageFolder(ownerPhone: ownerPhone, authPhone: _authPhone());

  /// Видео юклаш → download URL.
  /// [onProgress] 0.0..1.0 жараён.
  Future<String> uploadVideo({
    required String ownerPhone,
    required String filePath,
    void Function(double progress)? onProgress,
    bool allowUidFolder = true,
  }) async {
    final ext = filePath.split('.').last.toLowerCase();
    final name =
        '${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}.$ext';
    final ref = await _ref('tv_clips', kTvClipUidRoot, ownerPhone, name, allowUidFolder: allowUidFolder);

    final task = ref.putFile(
      File(filePath),
      SettableMetadata(
        contentType: 'video/$ext',
        cacheControl: _tvMediaCacheControl,
      ),
    );

    if (onProgress != null) {
      task.snapshotEvents.listen((snap) {
        if (snap.totalBytes > 0) {
          onProgress(snap.bytesTransferred / snap.totalBytes);
        }
      });
    }

    await task;
    return ref.getDownloadURL();
  }

  /// Постер расм юклаш (thumbnail).
  Future<String> uploadPoster({
    required String ownerPhone,
    required Uint8List bytes,
    bool allowUidFolder = true,
  }) async {
    final name =
        'poster_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}.jpg';
    final ref = await _ref('tv_clips', kTvClipUidRoot, ownerPhone, name, allowUidFolder: allowUidFolder);
    await ref.putData(
      bytes,
      SettableMetadata(
        contentType: 'image/jpeg',
        cacheControl: _tvMediaCacheControl,
      ),
    );
    return ref.getDownloadURL();
  }

  /// Видео ва постерни Storage'дан ўчириш (йўқ файл хатосини ютади).
  Future<void> deleteClipFiles({
    required String videoUrl,
    required String posterUrl,
  }) async {
    Future<void> one(String url) async {
      if (url.isEmpty) return;
      try {
        await _storage.refFromURL(url).delete();
      } catch (e) {
        debugPrint('[TvStorage] delete $e');
      }
    }

    await one(videoUrl);
    await one(posterUrl);
  }

  /// Витрина товар расми — `tv_shop/{ownerPhone}/`.
  Future<String> uploadShopPhoto({
    required String ownerPhone,
    required Uint8List bytes,
  }) async {
    final name =
        'item_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}.jpg';
    final ref =
        _storage.ref().child('tv_shop').child(_folder(ownerPhone)).child(name);
    // Товар расми ҳам ўзгармайди (янги ном) — видео каби узоқ кэшланади (тезлик аудити 2026-12-15).
    await ref.putData(
      bytes,
      SettableMetadata(contentType: 'image/jpeg', cacheControl: _tvMediaCacheControl),
    );
    return ref.getDownloadURL();
  }

  /// Формадан ташлаб кетилган (ҳеч бир ҳужжатга ёзилмаган) товар расмини ўчириш — [PhotoUploadQueue.close].
  Future<void> deleteShopPhoto(String url) async {
    if (url.isEmpty) return;
    await _storage.refFromURL(url).delete();
  }

  Future<Uint8List> compressShopPhoto(Uint8List photoBytes) async {
    try {
      final compressed = await FlutterImageCompress.compressWithList(
        photoBytes,
        quality: 78,
        minWidth: 1080,
        minHeight: 1080,
      );
      if (compressed.isNotEmpty) return Uint8List.fromList(compressed);
    } catch (e) {
      debugPrint('[TvStorage] compress $e');
    }
    return photoBytes;
  }

  /// Профиль (жойлаштирувчи) аватар расми — `tv_profile/{ownerPhone}/` (флаг ёқилгач `tv_profile_u/{uid}/`).
  Future<String> uploadProfilePhoto({
    required String ownerPhone,
    required Uint8List bytes,
  }) async {
    final name =
        'avatar_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}.jpg';
    final ref = await _ref('tv_profile', kTvProfileUidRoot, ownerPhone, name);
    await ref.putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return ref.getDownloadURL();
  }

  /// Танланган расм байтлари — вебда ҳам (расм танлагич `blob:` манзил қайтаради) ишлайди.
  /// Аввал `File(path).readAsBytes()` эди (`dart:io`) — вебда истисно ташлар ва «Янги маҳсулот» формаси
  /// ҳар доим «Сақлаб бўлмади» берарди (эга, 2026-10-26, скриншот). Бошқа модуллар ҳам `XFile` ишлатади.
  static Future<Uint8List> readPickedPhotoBytes(String path) => XFile(path).readAsBytes();

  /// 1–7 та дўкон расми. Тартиб сақланади.
  Future<List<String>> uploadShopPhotos({
    required String ownerPhone,
    required List<String> filePaths,
  }) async {
    final urls = <String>[];
    for (final path in filePaths.take(TvShopItem.maxPhotos)) {
      urls.add(await uploadShopPhotoFromPath(ownerPhone: ownerPhone, path: path));
    }
    return urls;
  }

  /// Битта танланган расм: ўқиш → сиқиш → юклаш ([PhotoUploadQueue] шуни параллел чақиради).
  Future<String> uploadShopPhotoFromPath({
    required String ownerPhone,
    required String path,
  }) async {
    var bytes = await readPickedPhotoBytes(path);
    bytes = await compressShopPhoto(bytes);
    return uploadShopPhoto(ownerPhone: ownerPhone, bytes: bytes);
  }
}
