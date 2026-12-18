import 'dart:async';

import '../../../core/utils/photo_upload_queue.dart';
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/services/tv_storage_service.dart' show ShopPhotoSet;

/// Тилла формасидаги бир расм: ҳали юкланмаган маҳаллий йўл ([localPath]) ёки эълонда бор 3 ўлчамли нусха
/// ([remote], таҳрирда). Биринчиси — муқова (`photoUrl`).
class GoldPhoto {
  const GoldPhoto.local(String this.localPath) : remote = null;
  const GoldPhoto.remote(ShopPhotoSet this.remote) : localPath = null;

  final String? localPath;
  final ShopPhotoSet? remote;

  bool get isLocal => localPath != null;

  /// Барқарор калит (виджет калити, такрор текшируви).
  String get id => localPath ?? remote!.card;

  @override
  bool operator ==(Object other) => other is GoldPhoto && other.localPath == localPath && other.remote?.card == remote?.card;

  @override
  int get hashCode => Object.hash(localPath, remote?.card);
}

/// Эълондаги расмлар → таҳрир рўйхати ([TvShopItem.thumbAt]/[TvShopItem.zoomAt] — йўқ бўлса 960 px'нинг ўзи).
List<GoldPhoto> goldPhotosOf(TvShopItem item) {
  final photos = item.displayPhotos;
  return [
    for (var i = 0; i < photos.length; i++)
      GoldPhoto.remote(ShopPhotoSet(thumb: item.thumbAt(i), card: photos[i], zoom: item.zoomAt(i))),
  ];
}

/// [i]-расм муқова (биринчи) бўлади; қолганлар тартиби сақланади.
List<T> movedToFront<T>(List<T> list, int i) {
  if (i <= 0 || i >= list.length) return List<T>.of(list);
  final out = List<T>.of(list);
  final x = out.removeAt(i);
  out.insert(0, x);
  return out;
}

/// `ReorderableListView.onReorder` маъноси: [newIndex] — олиб ташлашдан ОЛДИНГИ индекс (пастга сурилса 1 камаяди).
List<T> reordered<T>(List<T> list, int oldIndex, int newIndex) {
  if (oldIndex < 0 || oldIndex >= list.length) return List<T>.of(list);
  var to = newIndex > oldIndex ? newIndex - 1 : newIndex;
  final out = List<T>.of(list);
  final x = out.removeAt(oldIndex);
  to = to.clamp(0, out.length);
  out.insert(to, x);
  return out;
}

/// Тилла расм юклаш навбати — мавжуд [PhotoUploadQueue] (параллел 3 та, қайта уриниш, ёзилмаганини ўчириш) устида:
/// ҳар маҳаллий йўл учун 3 ўлчам юкланади, навбатда 960 px URL туради, қолган иккитаси шу ерда сақланади. Форма
/// ёпилганда ёзувга юборилмаган тўпламлар УЧАЛА файли билан ўчирилади.
class GoldPhotoUploads {
  GoldPhotoUploads({
    required Future<ShopPhotoSet> Function(String path) uploadSet,
    Future<void> Function(Iterable<String> urls)? deleteSet,
    void Function()? onChanged,
  })  : _uploadSet = uploadSet,
        _deleteSet = deleteSet {
    queue = PhotoUploadQueue(
      upload: _upload,
      delete: deleteSet == null ? null : _delete,
      onChanged: onChanged,
    );
  }

  final Future<ShopPhotoSet> Function(String path) _uploadSet;
  final Future<void> Function(Iterable<String> urls)? _deleteSet;
  late final PhotoUploadQueue queue;
  final Map<String, ShopPhotoSet> _sets = {};

  Future<String> _upload(String path) async {
    final set = await _uploadSet(path);
    _sets[set.card] = set;
    return set.card;
  }

  Future<void> _delete(String cardUrl) async {
    final set = _sets.remove(cardUrl);
    await _deleteSet!(set?.urls ?? [cardUrl]);
  }

  void start(Iterable<String> paths) => queue.start(paths);

  /// Сақлаш учун: [photos] тартибида тўлиқ тўпламлар (маҳаллийлари юкланади/кутилади; хато — отилади).
  Future<List<ShopPhotoSet>> setsFor(List<GoldPhoto> photos) async {
    final local = [for (final p in photos) if (p.isLocal) p.localPath!];
    final cards = local.isEmpty ? const <String>[] : await queue.urlsFor(local);
    var i = 0;
    return [
      for (final p in photos)
        if (p.isLocal) _sets[cards[i++]]! else p.remote!,
    ];
  }

  /// Ёзувга юборилди — бу тўпламлар энди ўчирилмайди.
  void commit(Iterable<ShopPhotoSet> sets) => queue.commit([for (final s in sets) s.card]);

  Future<void> close() => queue.close();
}
