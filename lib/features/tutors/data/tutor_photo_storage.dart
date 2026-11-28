import 'dart:io';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Ўқитувчи сурати — мавжуд `profiles/{phone}/` йўли (storage.rules: эгаси ёзади, 8 МБ, image/*; янги
/// Storage қоидаси керак эмас). Сервер (`tutors.js` `isOwnProfilePhoto`) фақат шу папкадаги суратни қабул қилади.
class TutorPhotoStorage {
  TutorPhotoStorage({FirebaseStorage? storage}) : _storage = storage ?? FirebaseStorage.instance;

  final FirebaseStorage _storage;
  final _uuid = const Uuid();

  Future<String> upload({required String phone, required XFile image}) async {
    final bytes = await _compress(image);
    final path = 'profiles/$phone/tutor_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}.jpg';
    final ref = _storage.ref().child(path);
    await ref.putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return ref.getDownloadURL();
  }

  Future<Uint8List> _compress(XFile file) async {
    if (kIsWeb) return file.readAsBytes();
    final path = file.path;
    if (path.isEmpty) return file.readAsBytes();
    final outPath = p.join(p.dirname(path), 'tutor_${_uuid.v4()}.jpg');
    final result = await FlutterImageCompress.compressAndGetFile(
      path,
      outPath,
      minWidth: 720,
      minHeight: 720,
      quality: 75,
      format: CompressFormat.jpeg,
    );
    if (result == null) return File(path).readAsBytesSync();
    final bytes = await File(result.path).readAsBytes();
    try {
      await File(result.path).delete();
    } catch (_) {}
    return bytes;
  }
}
