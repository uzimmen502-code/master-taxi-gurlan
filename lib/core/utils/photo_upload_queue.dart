import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../l10n/l10n_extension.dart';

/// Маҳсулот/эълон формаларидаги расм юклаш (тезлик аудити 2026-12-15, B-гуруҳ) — битта умумий ёрдамчи:
/// Бозор/Аралаш маҳсулоти, Кўчмас мулк, Улгуржи, АВАГрам товари, товар расмлари ва ресторан таоми.
///
/// Аввал расмлар фақат «Сақлаш» босилганда, БИТТАДАН кетма-кет юкланарди (7 расм = 7 × тармоқ кутиши) ва
/// бир расм йиқилса қайта уриниш ҳаммасини қайтадан юкларди (Кўчмас мулкда юкланганлари ўчириб юбориларди).
/// Энди: расм танлангач дарров орқа фонда юкланади (бир вақтда 3 та), сақлаш фақат тугамаганларини кутади,
/// йиқилгани қайта уринишда ЁЛҒИЗ ўзи юкланади.

/// Расм танлаганда катта томони (px): камеранинг 4000 px расми сиқиш ва юклашдан олдин кичраяди.
const double kPhotoPickMaxSide = 1600;

/// Бир вақтда юкланадиган расмлар сони.
const int kPhotoUploadParallel = 3;

/// Юкланадиган расм ва видео учун Storage `Cache-Control`: файл номи ҳар юклашда янги (вақт + uuid), шунинг
/// учун `immutable` хавфсиз; Storage стандарти `private, max-age=0` — ҳар кўришда қайта юкланарди.
const kImmutableMediaCacheControl = 'public, max-age=31536000, immutable';

/// `pickMultiImage(limit:)` 2 дан кичик қийматни рад этади (ArgumentError) — 1 та жой қолганда чекловсиз
/// танланади, ортиғини чақирувчи `take(room)` билан кесади.
int? photoPickLimit(int room) => room >= 2 ? room : null;

/// `ImagePicker().pickMultiImage` шакли (тестда алмаштириш учун).
typedef MultiImagePick = Future<List<XFile>> Function({
  double? maxWidth,
  double? maxHeight,
  int? imageQuality,
  int? limit,
});

/// Галереядан [room] тагача расм: катта томони [kPhotoPickMaxSide], чеклов [photoPickLimit].
Future<List<XFile>> pickGalleryPhotos({
  required int room,
  required int imageQuality,
  MultiImagePick? pick,
}) async {
  if (room <= 0) return const [];
  final picked = await (pick ?? ImagePicker().pickMultiImage)(
    maxWidth: kPhotoPickMaxSide,
    maxHeight: kPhotoPickMaxSide,
    imageQuality: imageQuality,
    limit: photoPickLimit(room),
  );
  return picked.take(room).toList();
}

/// Кичик превью учун декод кенглиги (px): мантиқий ўлчам × экран зичлиги (72 × 3 = 216). Тўлиқ ўлчамли
/// расмни ҳар превьюда декод қилиш хотира ва кадр вақтини ерди.
int thumbCacheWidth(BuildContext context, double logical) =>
    (logical * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 3)).ceil();

typedef PhotoUploadFn = Future<String> Function(String path);
typedef PhotoDeleteFn = Future<void> Function(String url);

/// Бир форма сеансининг расм юклаш навбати: маҳаллий йўл → юкланган URL.
///
/// * [start] — танлангач орқа фонда юклаш (бир вақтда [maxParallel] та).
/// * [urlsFor] — сақлашда: тайёрлари дарров, юкланаётганлари кутилади, йиқилганлари ҚАЙТА юкланади; бирортаси
///   яна йиқилса — хато отилади, юкланганлари кешда қолади (кейинги уриниш уларни қайта юкламайди).
/// * [commit] — ҳужжат ёзувига юборилган URL'лар: улар ҲЕЧ ҚАЧОН ўчирилмайди (ёзув натижаси номаълум бўлса ҳам
///   ҳужжат сақланган бўлиши мумкин).
/// * [close] — форма ёпилди: ёзувга юборилмаган юкланган расмлар Storage'дан ўчирилади (эгасиз қолмасин);
///   ҳали юкланаётганлари тугагач ўчади.
class PhotoUploadQueue {
  PhotoUploadQueue({
    required PhotoUploadFn upload,
    PhotoDeleteFn? delete,
    this.maxParallel = kPhotoUploadParallel,
    VoidCallback? onChanged,
  })  : _upload = upload,
        _delete = delete,
        _onChanged = onChanged;

  final PhotoUploadFn _upload;
  final PhotoDeleteFn? _delete;
  final int maxParallel;
  VoidCallback? _onChanged;

  final Map<String, String> _urls = {};
  final Map<String, Completer<String>> _jobs = {};
  final List<String> _waiting = [];
  final Set<String> _committed = {};
  int _running = 0;
  bool _closed = false;

  bool get isClosed => _closed;

  /// Юкланган URL (бўлмаса `null`).
  String? urlOf(String path) => _urls[path];

  /// [paths] дан ҳозир юкланаётган ёки навбатда тургани борми.
  bool isUploading(Iterable<String> paths) => paths.any(_jobs.containsKey);

  /// [paths] дан нечтаси юкланиб бўлди — «2/5».
  ({int done, int total}) progress(Iterable<String> paths) {
    var done = 0, total = 0;
    for (final p in paths) {
      total++;
      if (_urls.containsKey(p)) done++;
    }
    return (done: done, total: total);
  }

  /// Ҳали юкланмаган (ва юкланаётган бўлмаган) йўлларни навбатга қўяди; аввал йиқилганлари ҳам қайта уринилади.
  void start(Iterable<String> paths) {
    if (_closed) return;
    var added = false;
    for (final p in paths) {
      if (p.isEmpty || _urls.containsKey(p) || _jobs.containsKey(p)) continue;
      final job = Completer<String>();
      // Орқа фондаги хато ҳеч ким кутмаганда «ушланмаган хато» бўлмасин; [urlsFor] уни барибир олади.
      job.future.ignore();
      _jobs[p] = job;
      _waiting.add(p);
      added = true;
    }
    if (!added) return;
    _pump();
    _changed();
  }

  /// Сақлаш учун URL'лар — [paths] тартибида. Бирортаси юкланмаса — биринчи хато отилади (қолганлари кешда).
  Future<List<String>> urlsFor(List<String> paths) {
    if (_closed) throw StateError('PhotoUploadQueue closed');
    start(paths);
    return Future.wait<String>([
      for (final p in paths) _urls.containsKey(p) ? Future.value(_urls[p]!) : _jobs[p]!.future,
    ]);
  }

  /// [urls] ҳужжат ёзувига юборилди — энди бу навбат уларни ўчирмайди.
  void commit(Iterable<String> urls) => _committed.addAll(urls);

  /// Форма ёпилди (сақланган ёки ташлаб кетилган): ёзувга юборилмаган юкланган расмлар ўчирилади.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _onChanged = null;
    for (final p in _waiting) {
      _jobs.remove(p)?.completeError(StateError('PhotoUploadQueue closed'));
    }
    _waiting.clear();
    final orphans = [for (final u in _urls.values) if (!_committed.contains(u)) u];
    _urls.clear();
    await Future.wait(orphans.map(_deleteQuietly));
  }

  /// Сервер ёзувни АНИҚ рад этди (ҳужжат яратилмади): шу сеансда юкланган барча расмлар ўчирилади ва кеш
  /// тозаланади — кейинги уриниш қайта юклайди.
  Future<void> discardAll() async {
    final all = _urls.values.toSet();
    _urls.clear();
    _committed.clear();
    await Future.wait(all.map(_deleteQuietly));
    _changed();
  }

  void _pump() {
    while (_running < maxParallel && _waiting.isNotEmpty) {
      final p = _waiting.removeAt(0);
      _running++;
      unawaited(_run(p));
    }
  }

  Future<void> _run(String path) async {
    final job = _jobs[path]!;
    try {
      final url = await _upload(path);
      if (_closed) {
        // Форма ёпилгандан кейин тугади — ҳеч бир ёзувда йўқ, эгасиз қолмасин.
        unawaited(_deleteQuietly(url));
      } else {
        _urls[path] = url;
      }
      job.complete(url);
    } catch (e, st) {
      debugPrint('[PhotoUploadQueue] PHOTO_UPLOAD_FAILED: ${e.runtimeType}');
      job.completeError(e, st);
    } finally {
      _jobs.remove(path);
      _running--;
      _pump();
      _changed();
    }
  }

  Future<void> _deleteQuietly(String url) async {
    final del = _delete;
    if (del == null || url.isEmpty) return;
    try {
      await del(url);
    } catch (e) {
      debugPrint('[PhotoUploadQueue] PHOTO_DELETE_FAILED: ${e.runtimeType}');
    }
  }

  void _changed() => _onChanged?.call();
}

/// «Расмлар юкланмоқда: 2/5» — фақат юклаш давом этаётганда.
class PhotoUploadProgressLine extends StatelessWidget {
  const PhotoUploadProgressLine({super.key, required this.queue, required this.paths});

  final PhotoUploadQueue queue;
  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    if (!queue.isUploading(paths)) return const SizedBox.shrink();
    final p = queue.progress(paths);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
        const SizedBox(width: 6),
        Text(
          context
              .tr('photos_upload_progress')
              .replaceAll('{done}', '${p.done}')
              .replaceAll('{total}', '${p.total}'),
          key: const ValueKey('photo_upload_progress'),
          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
        ),
      ]),
    );
  }
}
