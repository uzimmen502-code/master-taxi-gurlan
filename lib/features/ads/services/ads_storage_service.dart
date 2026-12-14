import 'dart:io';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/utils/photo_upload_queue.dart' show kImmutableMediaCacheControl;

/// Upload / delete images under `ads/{ownerId}/`.
class AdsStorageService {
  AdsStorageService({FirebaseStorage? storage})
      : _storage = storage ?? FirebaseStorage.instance;

  final FirebaseStorage _storage;
  final _uuid = const Uuid();

  /// Бир нечта расм, кетма-кет (эски чақирувчилар: эълон яратиш/таҳрири, splash). Ярим йўлда узилса —
  /// юкланганлари ўчирилади, чунки бу чақирувчилар URL'ларни фақат тўлиқ муваффақиятда олади. Қайта уринишда
  /// юкланганини сақлайдиган формалар (Кўчмас мулк) [uploadImage] + [PhotoUploadQueue] ишлатади.
  Future<List<String>> uploadImages({
    required String ownerId,
    required List<XFile> images,
  }) async {
    if (ownerId.isEmpty) {
      throw ArgumentError('ownerId is required');
    }
    final urls = <String>[];
    try {
      for (final file in images) {
        urls.add(await uploadImage(ownerId: ownerId, image: file));
      }
    } catch (_) {
      // Ярим йўлда узилди (масалан 3-расмда тармоқ кетди) — аввалги
      // расмлар Storage'да эгасиз қолиб кетмасин. Чақирувчи хатони
      // барибир кўради, шунинг учун уни ютмаймиз — фақат ортидан
      // тозалаб, қайта отамиз.
      await deleteAdImages(ownerId: ownerId, imageUrls: urls);
      rethrow;
    }
    return urls;
  }

  /// Битта расм: сиқиш → `ads/{ownerId}/` → URL. Файл номи ҳар сафар янги — узоқ кэш хавфсиз
  /// (тезлик аудити 2026-12-15).
  Future<String> uploadImage({
    required String ownerId,
    required XFile image,
  }) async {
    if (ownerId.isEmpty) {
      throw ArgumentError('ownerId is required');
    }
    final bytes = await _compress(image);
    final name =
        '${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}.jpg';
    final ref = _storage.ref().child('ads').child(ownerId).child(name);
    await ref.putData(
      bytes,
      SettableMetadata(contentType: 'image/jpeg', cacheControl: kImmutableMediaCacheControl),
    );
    return ref.getDownloadURL();
  }

  Future<void> deleteAdImages({
    required String ownerId,
    required List<String> imageUrls,
  }) async {
    for (final url in imageUrls) {
      try {
        await _storage.refFromURL(url).delete();
      } catch (_) {
        // Best-effort cleanup.
      }
    }
  }

  Future<Uint8List> _compress(XFile file) async {
    if (kIsWeb) {
      return file.readAsBytes();
    }
    final path = file.path;
    if (path.isEmpty) {
      return file.readAsBytes();
    }
    final outPath = p.join(
      p.dirname(path),
      'compressed_${_uuid.v4()}.jpg',
    );
    final result = await FlutterImageCompress.compressAndGetFile(
      path,
      outPath,
      minWidth: 1080,
      minHeight: 1080,
      quality: 75,
      format: CompressFormat.jpeg,
    );
    if (result == null) {
      return File(path).readAsBytesSync();
    }
    final bytes = await File(result.path).readAsBytes();
    try {
      await File(result.path).delete();
    } catch (_) {}
    return bytes;
  }
}
