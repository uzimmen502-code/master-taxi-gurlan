import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/sm_offer.dart';
import '../domain/sm_taxonomy.dart';

/// Супермаркет каталогининг диск нусхаси ва isolate'даги парс (2-тўлқин, эга 2026-12-15 «2-тўлқинни бошла»; тезлик
/// аудити 12-14, 8-бўлим P0 7-банд). Аввал: совуқ очилишда `platform_products` (≤ 2000 ҳужжат) + 158 KB таксономия
/// ҳар сессияда сервердан ўқиларди ва UI thread'да парс қилинарди; кеш фақат хотирада эди.
///
/// Қоида: диск нусхаси фақат «ўзгариш белгиси» (`settings/sm_catalog_version`) билан ёзилади ва ўқилади — белги
/// ўқилмаса ёки бошқача бўлса диск ишлатилмайди (белги ҳал қилади). [SmCatalogCache] нинг хотирадаги қоидалари
/// (maxAge — сервердан ўқилганидан бери) дискка ҳам тегишли: эскилик чегараси аввалгидан ошмайди.

/// Каталогнинг ҳом шакли (Firestore ҳужжатлари): таксономия ва таклифлар `(id, майдонлар)` — фақат
/// [SmTaxonomy.fields] / [SmOffer.fields] (ортиқча майдон дискка тушмайди).
typedef SmRawCatalog = ({Map<String, dynamic>? taxonomy, List<(String, Map<String, dynamic>)> offers});

/// Каталогни ҲОМ шаклда бера оладиган манба ([FirebaseSupermarketApi]): кеш парсни isolate'да қилади ва диск нусхасини
/// белги билан сақлайди. Сохта тест API'лари бу интерфейссиз — диск ишлатилмайди (аввалги хатти-ҳаракат).
abstract class SmRawCatalogApi {
  Future<SmRawCatalog> loadRawCatalog();
}

/// Таксономия ҳужжатидан фақат [SmTaxonomy.fields].
Map<String, dynamic>? smTaxonomyWire(Map<String, dynamic>? d) =>
    d == null ? null : {for (final k in SmTaxonomy.fields) if (d.containsKey(k)) k: d[k]};

/// Таклиф ҳужжатидан фақат [SmOffer.fields] (UI thread'да — саёз нусха, чуқур юриш йўқ).
Map<String, dynamic> smOfferWire(Map<String, dynamic> d) => {for (final k in SmOffer.fields) if (d.containsKey(k)) k: d[k]};

/// Ҳом таклифлар → модел (харидор нархи, [SmOffer.fromMap] — [FirebaseSupermarketApi] даги аввалги қоида билан бир хил).
List<SmOffer> _offersOf(List<(String, Map<String, dynamic>)> raw, SmTaxonomy taxonomy) => [
      for (final (id, m) in raw) SmOffer.fromMap(id, m, group: taxonomy.group((m['smGroupId'] as String?) ?? ''), buyer: true),
    ];

/// Диск файли шакли (ўзгарса — рақам оширилади; эски файл ўқилмайди).
const _kFormat = 1;

/// Timestamp JSON'да: `{"__ts": [сония, наносония]}` — аниқ қайтарилади (парс натижаси тармоқдагидек).
Object? _toJson(Object? o) => o is Timestamp ? {'__ts': [o.seconds, o.nanoseconds]} : null;

Object? _revive(Object? key, Object? v) {
  if (v is Map && v.length == 1) {
    final t = v['__ts'];
    if (t is List && t.length == 2 && t[0] is int && t[1] is int) return Timestamp(t[0] as int, t[1] as int);
  }
  return v;
}

/// Isolate хабари: ҳом каталог; [version] бор бўлса — диск учун JSON байтлари ҳам ясалади ([fetchedMs] — сервердан
/// ўқилган вақт).
typedef SmRawDecodeJob = ({SmRawCatalog raw, int? version, int fetchedMs});

/// Ҳом каталог → модел (+ диск байтлари). Соф функция — isolate'да ишлайди. JSON'га айланмайдиган қиймат (NaN ва ҳ.к.)
/// — байтлар `null` (дискка ёзилмайди, каталог барибир кўрсатилади).
({SmTaxonomy taxonomy, List<SmOffer> offers, Uint8List? bytes}) smDecodeRawCatalog(SmRawDecodeJob job) {
  final taxonomy = SmTaxonomy.fromMap(job.raw.taxonomy);
  final offers = _offersOf(job.raw.offers, taxonomy);
  Uint8List? bytes;
  final v = job.version;
  if (v != null) {
    try {
      bytes = utf8.encode(jsonEncode({
        'f': _kFormat,
        'version': v,
        'fetchedMs': job.fetchedMs,
        'taxonomy': job.raw.taxonomy,
        'offers': [for (final (id, m) in job.raw.offers) [id, m]],
      }, toEncodable: _toJson));
    } catch (_) {
      bytes = null;
    }
  }
  return (taxonomy: taxonomy, offers: offers, bytes: bytes);
}

/// Диск файли → модел. Соф функция — isolate'да ишлайди (файлни ҳам ўзи ўқийди). Бузилган, бошқа шакл ёки бошқа белги —
/// `null` (чақирувчи сервердан юклайди).
({SmTaxonomy taxonomy, List<SmOffer> offers, int fetchedMs})? smReadCatalogFile(({String path, int version}) job) {
  try {
    final j = jsonDecode(File(job.path).readAsStringSync(), reviver: _revive);
    if (j is! Map || j['f'] != _kFormat || j['version'] != job.version || j['fetchedMs'] is! int || j['offers'] is! List) {
      return null;
    }
    final tx = j['taxonomy'];
    final raw = <(String, Map<String, dynamic>)>[
      for (final e in j['offers'] as List)
        if (e is List && e.length == 2 && e[0] is String && e[1] is Map) (e[0] as String, Map<String, dynamic>.from(e[1] as Map)),
    ];
    final taxonomy = SmTaxonomy.fromMap(tx is Map ? Map<String, dynamic>.from(tx) : null);
    return (taxonomy: taxonomy, offers: _offersOf(raw, taxonomy), fetchedMs: j['fetchedMs'] as int);
  } catch (_) {
    return null;
  }
}

/// Диск файлидан ФАҚАТ таксономия ва белги (эга 2026-12-22, таксономия stale-while-revalidate): таклифлар моделга
/// айлантирилмайди. Соф функция — isolate'да. Бузилган ёки бошқа шакл — `null`.
({SmTaxonomy taxonomy, int version, int fetchedMs})? smReadCatalogTaxonomyFile(String path) {
  try {
    final j = jsonDecode(File(path).readAsStringSync(), reviver: _revive);
    if (j is! Map || j['f'] != _kFormat || j['version'] is! int || j['fetchedMs'] is! int) return null;
    final tx = j['taxonomy'];
    if (tx is! Map) return null;
    return (
      taxonomy: SmTaxonomy.fromMap(Map<String, dynamic>.from(tx)),
      version: j['version'] as int,
      fetchedMs: j['fetchedMs'] as int,
    );
  } catch (_) {
    return null;
  }
}

/// Таксономия ҳужжати ([smTaxonomyWire]) → модел. Соф — isolate учун.
SmTaxonomy smTaxonomyFromWire(Map<String, dynamic>? wire) => SmTaxonomy.fromMap(wire);

/// Оғир парсни UI thread'дан ташқарида ([compute]; веб'да — шу thread'нинг ўзида). Хабарни юбориб бўлмаса ёки isolate
/// ишламаса — шу ерда бажарилади (натижа бир хил), log: SM_PARSE_ISOLATE_FAILED.
Future<R> smOffThread<Q, R>(ComputeCallback<Q, R> fn, Q message, String label) async {
  try {
    return await compute(fn, message, debugLabel: label);
  } catch (e) {
    debugPrint('[Supermarket] SM_PARSE_ISOLATE_FAILED label=$label: $e');
    return await fn(message);
  }
}

/// Каталогнинг диск нусхаси: `<app support>/sm_catalog/<белги>.json` — фақат шу белги учун. Ёзиш — вақтинча файл +
/// алмаштириш (ярим ёзилган нусха ўқилмайди), эски белгилар ўчирилади; ёзувлар навбат билан. Веб'да йўқ
/// ([platform] → `null`). Хато — жимгина: диск фақат тезлик учун, ҳақиқат — сервер.
class SmCatalogDiskStore {
  SmCatalogDiskStore(this._dirOf);

  final Future<Directory> Function() _dirOf;
  Future<Directory>? _dir;
  Future<void> _writes = Future.value();

  static SmCatalogDiskStore? platform() => kIsWeb
      ? null
      : SmCatalogDiskStore(() async => Directory(p.join((await getApplicationSupportDirectory()).path, 'sm_catalog')));

  Future<Directory> get _resolved => _dir ??= _dirOf();

  /// Белги [version] билан ёзилган нусха: сервердан ўқилганидан [maxAge] ўтмаган бўлса — модел ва ўша вақт; акс ҳолда
  /// (йўқ, эски, бузилган) — `null`. Тармоққа чиқмайди; парс isolate'да.
  Future<({({SmTaxonomy taxonomy, List<SmOffer> offers}) data, DateTime fetched})?> read(int version,
      {required DateTime now, required Duration maxAge}) async {
    try {
      final f = File(p.join((await _resolved).path, '$version.json'));
      if (!await f.exists()) return null;
      // Олдиндан арзон текширув: файл вақти (ёзилган пайт ≈ сервердан ўқилган пайт) эски бўлса — очилмайди.
      if (now.difference(await f.lastModified()) >= maxAge) return null;
      final r = await smOffThread(smReadCatalogFile, (path: f.path, version: version), 'sm_catalog_disk');
      if (r == null) return null;
      final fetched = DateTime.fromMillisecondsSinceEpoch(r.fetchedMs);
      final age = now.difference(fetched);
      if (age.isNegative || age >= maxAge) return null;
      return (data: (taxonomy: r.taxonomy, offers: r.offers), fetched: fetched);
    } catch (e) {
      debugPrint('[Supermarket] SM_CATALOG_DISK_READ_FAILED version=$version: $e');
      return null;
    }
  }

  /// Дискдаги охирги нусханинг ТАКСОНОМИЯСИ ва белгиси — белгини КУТМАЙ (эга 2026-12-22, stale-while-revalidate:
  /// [SmTaxonomyCache] белгини фонда текширади). Сервердан ўқилганидан [maxAge] ўтган, йўқ ёки бузилган — `null`.
  Future<({SmTaxonomy taxonomy, int version, DateTime fetched})?> readLatestTaxonomy(
      {required DateTime now, required Duration maxAge}) async {
    try {
      final dir = await _resolved;
      if (!await dir.exists()) return null;
      File? file;
      int? version;
      await for (final e in dir.list()) {
        final m = RegExp(r'^(\d{1,15})\.json$').firstMatch(p.basename(e.path));
        final v = m == null ? null : int.tryParse(m.group(1)!);
        if (e is File && v != null && (version == null || v > version)) {
          file = e;
          version = v;
        }
      }
      if (file == null || version == null) return null;
      if (now.difference(await file.lastModified()) >= maxAge) return null;
      final r = await smOffThread(smReadCatalogTaxonomyFile, file.path, 'sm_taxonomy_disk');
      if (r == null || r.version != version) return null;
      final fetched = DateTime.fromMillisecondsSinceEpoch(r.fetchedMs);
      final age = now.difference(fetched);
      if (age.isNegative || age >= maxAge) return null;
      return (taxonomy: r.taxonomy, version: r.version, fetched: fetched);
    } catch (e) {
      debugPrint('[Supermarket] SM_TAXONOMY_DISK_READ_FAILED: $e');
      return null;
    }
  }

  /// [version] белгили нусхани ёзади (аввалги ёзувлар тугагач). Кутиш шарт эмас.
  Future<void> write(int version, Uint8List bytes) => _writes = _writes.then((_) => _write(version, bytes));

  Future<void> _write(int version, Uint8List bytes) async {
    try {
      final dir = await _resolved;
      await dir.create(recursive: true);
      final target = File(p.join(dir.path, '$version.json'));
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      await for (final e in dir.list()) {
        if (e is File && e.path != target.path) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('[Supermarket] SM_CATALOG_DISK_WRITE_FAILED version=$version: $e');
    }
  }
}
