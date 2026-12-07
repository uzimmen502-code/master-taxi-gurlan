import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

/// Ўз давра суратларим — барча давраларда, даврадан чиққанларида ҳам (эга 2026-12-07: «ўчира олсин»).
///
/// Сервер: `listMyCircleAlbumPhotos` / `deleteMyCircleAlbumPhoto` (`functions/circle_album.js`). Эгалик ва Storage
/// файлини ўчиришни сервер бажаради (storage.rules ўчиришни фақат аъзога беради — чиққан фойдаланувчи файлни
/// ўзи ўчира олмайди); давра аъзолиги талаб қилинмайди.
class MyCirclePhoto {
  const MyCirclePhoto({
    required this.circleId,
    required this.photoId,
    required this.url,
    this.caption = '',
    this.circleTitle = '',
    this.member = true,
    this.createdAt,
  });

  final String circleId;
  final String photoId;
  final String url;
  final String caption;
  final String circleTitle;

  /// `false` — фойдаланувчи бу даврадан чиққан.
  final bool member;
  final DateTime? createdAt;

  factory MyCirclePhoto.fromMap(Map<Object?, Object?> m) {
    final ms = m['createdAtMs'];
    return MyCirclePhoto(
      circleId: '${m['circleId'] ?? ''}',
      photoId: '${m['photoId'] ?? ''}',
      url: '${m['url'] ?? ''}',
      caption: '${m['caption'] ?? ''}',
      circleTitle: '${m['circleTitle'] ?? ''}',
      member: m['member'] != false,
      createdAt: ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null,
    );
  }
}

class MyCirclePhotosService {
  MyCirclePhotosService({FirebaseFunctions? functions, this.invoke}) : _functions = functions;

  final FirebaseFunctions? _functions;

  /// Тест учун: callable ўрнига.
  final Future<Object?> Function(String name, Map<String, dynamic> payload)? invoke;

  static const listCallable = 'listMyCircleAlbumPhotos';
  static const deleteCallable = 'deleteMyCircleAlbumPhoto';

  Future<Object?> _call(String name, Map<String, dynamic> payload) async {
    final custom = invoke;
    if (custom != null) return custom(name, payload);
    final r = await (_functions ?? FirebaseFunctions.instance).httpsCallable(name).call<Object?>(payload);
    return r.data;
  }

  Future<List<MyCirclePhoto>> list() async {
    final data = await _call(listCallable, const {});
    final items = data is Map ? data['items'] : null;
    if (items is! List) return const [];
    return items
        .whereType<Map<Object?, Object?>>()
        .map(MyCirclePhoto.fromMap)
        .where((p) => p.circleId.isNotEmpty && p.photoId.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> delete(MyCirclePhoto photo) async {
    final started = DateTime.now();
    try {
      await _call(deleteCallable, {'circleId': photo.circleId, 'photoId': photo.photoId});
      _log('ok', null, started);
    } catch (e) {
      _log('error', myCirclePhotoErrorCode(e), started);
      rethrow;
    }
  }

  static void _log(String result, String? code, DateTime started) {
    // Структурали лог (24-банд); телефон/давра ID ёзилмайди.
    debugPrint(jsonEncode({
      'module': 'my_circle_photos',
      'action': deleteCallable,
      'result': result,
      if (code != null) 'errorCode': code,
      'duration': DateTime.now().difference(started).inMilliseconds,
    }));
  }
}

/// Диагностик код (фақат лог, 25-банд): сервер `details.code`, бўлмаса Firebase коди.
String myCirclePhotoErrorCode(Object e) {
  if (e is FirebaseFunctionsException) {
    final d = e.details;
    final c = d is Map ? d['code'] : null;
    if (c is String && c.isNotEmpty) return c;
    return e.code;
  }
  return 'CLIENT_ERROR';
}

/// Фойдаланувчига кўрсатиладиган матн калити (stack trace эмас).
String myCirclePhotoErrorKey(Object e) {
  switch (myCirclePhotoErrorCode(e)) {
    case 'unavailable':
    case 'deadline-exceeded':
      return 'err_network';
    default:
      return 'circ_my_photos_delete_failed';
  }
}
