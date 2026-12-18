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
import 'shop_photo_pipeline.dart';

export 'shop_photo_pipeline.dart' show ShopPhotoProcessException, ShopPhotoSizes;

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

/// Бир товар расмининг 3 ўлчамли нусхаси — юкланган URL'лар («Тилла бозори», эга 2026-12-18): [thumb] 320 px
/// (`photoThumbs`), [card] 960 px (`photoUrls`), [zoom] 1600 px (`photoZoom`).
class ShopPhotoSet {
  const ShopPhotoSet({required this.thumb, required this.card, required this.zoom});

  final String thumb;
  final String card;
  final String zoom;

  List<String> get urls => [thumb, card, zoom];
}

/// TV Market видеолари учун Storage upload.
class TvStorageService {
  TvStorageService({
    FirebaseStorage? storage,
    String? Function()? authPhone,
    String? Function()? authUid,
    Future<bool> Function()? uidPathsEnabled,
    Future<List<int>> Function(Uint8List bytes)? compressor,
    Future<Uint8List> Function(String path)? readBytes,
    Future<String> Function(String name, Uint8List bytes)? putShopBytes,
    Future<ShopPhotoSizes> Function(Uint8List bytes)? buildSizes,
  })  : _storageOverride = storage,
        _authPhone = authPhone ?? _currentAuthPhone,
        _authUid = authUid ?? _currentAuthUid,
        _uidPathsEnabled = uidPathsEnabled ?? _readUidPathsFlag,
        _compressor = compressor ?? _defaultCompress,
        _readBytes = readBytes ?? readPickedPhotoBytes,
        _putShopBytes = putShopBytes,
        _buildSizes = buildSizes ?? buildShopPhotoSizesAsync;

  // Storage — биринчи ишлатилганда (тестда Firebase'сиз қурилади: сиқиш/юклаш тартиби текширилади).
  final FirebaseStorage? _storageOverride;
  FirebaseStorage get _storage => _storageOverride ?? FirebaseStorage.instance;

  /// Тест учун алмаштириладиган қисмлар: сиқувчи (сукут — `flutter_image_compress`), файл ўқиш, `tv_shop/`
  /// га байт ёзиш (сукут — Storage `putData` + download URL), 3 ўлчам қувури ([buildShopPhotoSizesAsync]).
  final Future<List<int>> Function(Uint8List bytes) _compressor;
  final Future<Uint8List> Function(String path) _readBytes;
  final Future<String> Function(String name, Uint8List bytes)? _putShopBytes;
  final Future<ShopPhotoSizes> Function(Uint8List bytes) _buildSizes;

  static Future<List<int>> _defaultCompress(Uint8List bytes) => FlutterImageCompress.compressWithList(
        bytes,
        quality: 78,
        minWidth: 1080,
        minHeight: 1080,
      );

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

  /// `tv_shop/{папка}/{name}` га JPEG ёзиш → download URL (тестда — [_putShopBytes]).
  Future<String> _putShop(String ownerPhone, String name, Uint8List bytes) async {
    final put = _putShopBytes;
    if (put != null) return put(name, bytes);
    final ref = _storage.ref().child('tv_shop').child(_folder(ownerPhone)).child(name);
    // Товар расми ҳам ўзгармайди (янги ном) — видео каби узоқ кэшланади (тезлик аудити 2026-12-15).
    await ref.putData(
      bytes,
      SettableMetadata(contentType: 'image/jpeg', cacheControl: _tvMediaCacheControl),
    );
    return ref.getDownloadURL();
  }

  String _newItemPhotoBase() => 'item_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}';

  /// Витрина товар расми — `tv_shop/{ownerPhone}/`.
  Future<String> uploadShopPhoto({
    required String ownerPhone,
    required Uint8List bytes,
  }) =>
      _putShop(ownerPhone, '${_newItemPhotoBase()}.jpg', bytes);

  /// Формадан ташлаб кетилган (ҳеч бир ҳужжатга ёзилмаган) товар расмини ўчириш — [PhotoUploadQueue.close].
  Future<void> deleteShopPhoto(String url) async {
    if (url.isEmpty) return;
    await _storage.refFromURL(url).delete();
  }

  /// Товар расмини сиқиш (барча бозорлар, ўлчами аввалгидек: JPEG q78, кичик томони ≥ 1080).
  ///
  /// Аудит 2026-12-18 (1-хавф, эга «тавсия бўйича»): аввал сиқиш хатосида АСЛ файл (EXIF/GPS билан) қайтарилиб
  /// юкланарди. Энди хато ёки бўш натижа — [ShopPhotoProcessException] (`PHOTO_COMPRESS_FAILED`): расм ЮКЛАНМАЙДИ,
  /// форма фойдаланувчига хато кўрсатади (`photo_process_failed` — `userErrorMessage` ўзи танийди).
  Future<Uint8List> compressShopPhoto(Uint8List photoBytes) async {
    List<int> compressed;
    try {
      compressed = await _compressor(photoBytes);
    } catch (e) {
      debugPrint('[TvStorage] PHOTO_COMPRESS_FAILED: ${e.runtimeType}');
      throw const ShopPhotoProcessException('PHOTO_COMPRESS_FAILED');
    }
    if (compressed.isEmpty) {
      debugPrint('[TvStorage] PHOTO_COMPRESS_FAILED: empty');
      throw const ShopPhotoProcessException('PHOTO_COMPRESS_FAILED');
    }
    return Uint8List.fromList(compressed);
  }

  /// «Тилла бозори» (эга 2026-12-18): битта танланган расм → 3 ўлчам ([buildShopPhotoSizes]: ориентация, EXIF'сиз)
  /// → `tv_shop/{папка}/item_<вақт>_<uuid>_t|m|z.jpg` (параллел). Қувур хатоси — ҲЕЧ НАРСА юкланмайди
  /// ([ShopPhotoProcessException]); бир ўлчам юкланмаса — юкланганлари ўчирилади (эгасиз қолмасин) ва хато отилади.
  /// Бошқа бозорлар бу функцияни ишлатмайди — уларнинг ўлчами ўзгармайди.
  Future<ShopPhotoSet> uploadShopPhotoSetFromPath({
    required String ownerPhone,
    required String path,
  }) async {
    final sizes = await _buildSizes(await _readBytes(path));
    final base = _newItemPhotoBase();
    final results = await Future.wait<String?>([
      for (final (suffix, bytes) in [('t', sizes.thumb), ('m', sizes.card), ('z', sizes.zoom)])
        _putShop(ownerPhone, '${base}_$suffix.jpg', bytes).then<String?>((u) => u, onError: (Object e) {
          debugPrint('[TvStorage] PHOTO_SET_UPLOAD_FAILED: ${e.runtimeType}');
          return null;
        }),
    ]);
    if (results.any((u) => u == null || u.isEmpty)) {
      await deleteShopPhotoSet([for (final u in results) if (u != null) u]);
      throw StateError('PHOTO_SET_UPLOAD_FAILED');
    }
    return ShopPhotoSet(thumb: results[0]!, card: results[1]!, zoom: results[2]!);
  }

  /// 3 ўлчамли расм нусхаларини ўчириш (ташлаб кетилган форма / қисман юкланган тўплам); хато ютилади (лог).
  Future<void> deleteShopPhotoSet(Iterable<String> urls) async {
    await Future.wait([
      for (final u in urls)
        if (u.isNotEmpty)
          deleteShopPhoto(u).catchError((Object e) => debugPrint('[TvStorage] PHOTO_DELETE_FAILED: ${e.runtimeType}')),
    ]);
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

  /// Битта танланган расм: ўқиш → сиқиш → юклаш ([PhotoUploadQueue] шуни параллел чақиради). Сиқиш хатоси —
  /// юкланмайди ([compressShopPhoto] отади).
  Future<String> uploadShopPhotoFromPath({
    required String ownerPhone,
    required String path,
  }) async {
    var bytes = await _readBytes(path);
    bytes = await compressShopPhoto(bytes);
    return uploadShopPhoto(ownerPhone: ownerPhone, bytes: bytes);
  }
}
