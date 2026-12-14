import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint;

/// «Расмларни оммавий юклаш» (эга 2026-11-29): маҳсулот расмлари SKU файл номи бўйича.
/// Сервер — `functions/bulk_images.js` (*BulkImagesPreview / *BulkImagesConfirm). Мижоз фақат файлларни
/// тайёрлайди (ZIP шу ерда очилади — серверга архив юборилмайди), staging'га юклайди ва натижани кўрсатади:
/// мослаштириш, эгалик, расм қайта кодлаш — ҳаммаси серверда (CLAUDE.md 18/44).

/// Қаерда ишлатилади: Улгуржи/Хитой сотувчиси, супермаркет админи, супермаркет ҳамкори.
enum BulkImagesScope {
  wholesale('wholesaleBulkImagesPreview', 'wholesaleBulkImagesConfirm', 7),
  smAdmin('adminSupermarketBulkImagesPreview', 'adminSupermarketBulkImagesConfirm', 1),
  smPartner('partnerSupermarketBulkImagesPreview', 'partnerSupermarketBulkImagesConfirm', 1),

  /// «Менинг бизнесим» каталоги (эга 2026-11-29; заводлар ва ҳар бир харита объекти) — usinessId шарт.
  business('businessBulkImagesPreview', 'businessBulkImagesConfirm', 7);

  const BulkImagesScope(this.previewFn, this.confirmFn, this.maxSlots);
  final String previewFn;
  final String confirmFn;

  /// Сервер `bulk_images_rules.LIMITS.maxSlots` билан бир хил (фақат ёрдам матни учун; текширув — серверда).
  final int maxSlots;
}

/// Чегаралар — сервер (`bulk_images_rules.LIMITS`) ва storage.rules (`import_staging`) билан бир хил.
/// ZIP чегаралари — фақат мижозда (PROPOSED): архив серверга бормайди.
class BulkImagesLimits {
  static const maxFileBytes = 10 * 1024 * 1024;
  static const maxFiles = 500;
  static const fileNameMax = 120;
  static const maxZipBytes = 100 * 1024 * 1024;
  static const maxZipTotalBytes = 300 * 1024 * 1024;
  static const extensions = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp'};
}

/// Танланган файл (ёки ZIP).
typedef BulkPickedFile = ({String name, Uint8List bytes});

/// Юкланадиган расм.
class BulkImageFile {
  const BulkImageFile({required this.name, required this.bytes, required this.contentType});
  final String name;
  final Uint8List bytes;
  final String contentType;
}

/// Мижозда ўтказиб юборилган файл (юкланмайди): ном + сабаб коди.
typedef BulkSkipped = ({String name, String code});

String _baseName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.isEmpty ? path : parts.last.trim();
}

String _ext(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? '' : name.substring(i + 1).toLowerCase();
}

/// Танланган файллар → юкланадиган расмлар + ўтказиб юборилганлар (соф; тест учун).
/// ZIP очилади (папкалар ташланади, `__MACOSX`/яширин файллар эътиборсиз); ҳар расм ≤ 10 МБ; бир хил ном — иккинчиси
/// ўтказилади (staging'да устма-уст тушмасин). Жами ≤ [BulkImagesLimits.maxFiles] — ортиғи `TOO_MANY_FILES`.
({List<BulkImageFile> files, List<BulkSkipped> skipped}) prepareBulkImageFiles(List<BulkPickedFile> picked) {
  final files = <BulkImageFile>[];
  final skipped = <BulkSkipped>[];
  final seen = <String>{};

  void addImage(String rawName, Uint8List Function() read, int declaredSize) {
    final name = _baseName(rawName);
    if (name.isEmpty || name.startsWith('.')) return; // яширин/тизим файллари
    final ct = BulkImagesLimits.extensions[_ext(name)];
    if (ct == null) {
      skipped.add((name: name, code: 'FILE_TYPE_INVALID'));
      return;
    }
    if (name.length > BulkImagesLimits.fileNameMax) {
      skipped.add((name: name, code: 'FILE_NAME_INVALID'));
      return;
    }
    if (declaredSize > BulkImagesLimits.maxFileBytes) {
      skipped.add((name: name, code: 'FILE_TOO_LARGE'));
      return;
    }
    if (!seen.add(name.toLowerCase())) {
      skipped.add((name: name, code: 'NAME_DUPLICATE'));
      return;
    }
    if (files.length >= BulkImagesLimits.maxFiles) {
      skipped.add((name: name, code: 'TOO_MANY_FILES'));
      return;
    }
    final Uint8List bytes;
    try {
      bytes = read();
    } catch (_) {
      skipped.add((name: name, code: 'ZIP_INVALID'));
      return;
    }
    if (bytes.isEmpty) {
      skipped.add((name: name, code: 'FILE_EMPTY'));
    } else if (bytes.length > BulkImagesLimits.maxFileBytes) {
      skipped.add((name: name, code: 'FILE_TOO_LARGE'));
    } else {
      files.add(BulkImageFile(name: name, bytes: bytes, contentType: ct));
    }
  }

  for (final p in picked) {
    if (_ext(p.name) != 'zip') {
      addImage(p.name, () => p.bytes, p.bytes.length);
      continue;
    }
    if (p.bytes.length > BulkImagesLimits.maxZipBytes) {
      skipped.add((name: _baseName(p.name), code: 'ZIP_TOO_LARGE'));
      continue;
    }
    Archive? archive;
    try {
      archive = ZipDecoder().decodeBytes(p.bytes);
    } catch (_) {
      archive = null;
    }
    // Бузилган архивни декодер баъзан бўш рўйхат қилиб қайтаради — иккаласи ҳам ZIP_INVALID.
    if (archive == null || archive.files.isEmpty) {
      skipped.add((name: _baseName(p.name), code: 'ZIP_INVALID'));
      continue;
    }
    // ZIP-бомба ҳимояси: сарлавҳадаги ҳажмлар йиғиндиси чегарадан ошса — архив бутунлай рад.
    var total = 0;
    for (final f in archive.files) {
      if (f.isFile) total += f.size;
    }
    if (total > BulkImagesLimits.maxZipTotalBytes) {
      skipped.add((name: _baseName(p.name), code: 'ZIP_TOO_LARGE'));
      continue;
    }
    for (final f in archive.files) {
      if (!f.isFile || f.name.contains('__MACOSX/')) continue;
      addImage(f.name, () => f.readBytes() ?? Uint8List(0), f.size);
    }
  }
  return (files: files, skipped: skipped);
}

/// [prepareBulkImageFiles] UI thread'дан ташқарида (2-тўлқин, эга 2026-12-15; тезлик аудити 12.2): 100 МБ гача ZIP
/// очилганда экран қотмасин. [compute] (мобилда — алоҳида isolate; веб'да — шу thread'нинг ўзида, `Isolate.run`
/// вебда ишламайди). ZIP йўқ — оғир иш йўқ (расмлар очилмайди), шу ерда. Isolate ишламаса — шу ерда (натижа бир хил).
Future<({List<BulkImageFile> files, List<BulkSkipped> skipped})> prepareBulkImageFilesAsync(List<BulkPickedFile> picked) async {
  if (!picked.any((p) => _ext(p.name) == 'zip')) return prepareBulkImageFiles(picked);
  try {
    return await compute(prepareBulkImageFiles, picked, debugLabel: 'bulk_images_zip');
  } catch (e) {
    debugPrint('[BulkImages] BULK_PREPARE_ISOLATE_FAILED: $e');
    return prepareBulkImageFiles(picked);
  }
}

int _int(Object? v) => v is num ? v.toInt() : 0;
List<String> _strs(Object? v) => v is List ? v.map((e) => '$e').toList(growable: false) : const [];

/// Битта файл қатори (preview: `replace|add|error`; confirm: `replaced|added|unchanged|error|pending`).
class BulkImageRow {
  const BulkImageRow({
    required this.file,
    required this.sku,
    required this.slot,
    required this.status,
    this.title = '',
    this.position = 0,
    this.errors = const [],
  });

  final String file;
  final String sku;
  final int slot;
  final String title;
  final String status;
  final int position;
  final List<String> errors;

  bool get isError => status == 'error' || errors.isNotEmpty;

  factory BulkImageRow.fromMap(Map<String, dynamic> m) => BulkImageRow(
        file: (m['file'] as String?) ?? '',
        sku: (m['sku'] as String?) ?? '',
        slot: _int(m['slot']),
        title: (m['title'] as String?) ?? '',
        status: (m['action'] as String?) ?? (m['status'] as String?) ?? '',
        position: _int(m['position']),
        errors: _strs(m['errors']),
      );
}

List<BulkImageRow> _rows(Object? v) => v is List
    ? v.whereType<Map>().map((m) => BulkImageRow.fromMap(Map<String, dynamic>.from(m))).toList(growable: false)
    : const [];

class BulkImagesPreview {
  const BulkImagesPreview({
    required this.batchId,
    required this.total,
    required this.ready,
    required this.errors,
    required this.replace,
    required this.add,
    required this.products,
    required this.rows,
    required this.quotaUsed,
    required this.quotaMax,
    this.duplicate = false,
  });

  final String batchId;
  final int total;
  final int ready;
  final int errors;
  final int replace;
  final int add;
  final int products;
  final List<BulkImageRow> rows;
  final int quotaUsed;
  final int quotaMax;
  final bool duplicate;

  bool get canConfirm => ready > 0;
  List<BulkImageRow> get errorRows => rows.where((r) => r.isError).toList(growable: false);
  List<BulkImageRow> get okRows => rows.where((r) => !r.isError).toList(growable: false);

  factory BulkImagesPreview.fromMap(Map<String, dynamic> d) {
    final c = Map<String, dynamic>.from((d['counts'] as Map?) ?? const {});
    final q = Map<String, dynamic>.from((d['quota'] as Map?) ?? const {});
    return BulkImagesPreview(
      batchId: (d['batchId'] as String?) ?? '',
      total: _int(c['total']),
      ready: _int(c['ready']),
      errors: _int(c['errors']),
      replace: _int(c['replace']),
      add: _int(c['add']),
      products: _int(c['products']),
      rows: _rows(d['rows']),
      quotaUsed: _int(q['used']),
      quotaMax: _int(q['max']),
      duplicate: d['duplicate'] == true,
    );
  }
}

class BulkImagesResult {
  const BulkImagesResult({
    required this.batchId,
    required this.status,
    required this.replaced,
    required this.added,
    required this.unchanged,
    required this.failed,
    required this.pending,
    required this.rows,
  });

  final String batchId;
  final String status;
  final int replaced;
  final int added;
  final int unchanged;
  final int failed;
  final int pending;
  final List<BulkImageRow> rows;

  bool get isPartial => status == 'partial';
  List<BulkImageRow> get errorRows => rows.where((r) => r.isError).toList(growable: false);

  factory BulkImagesResult.fromMap(Map<String, dynamic> d) {
    final c = Map<String, dynamic>.from((d['counts'] as Map?) ?? const {});
    return BulkImagesResult(
      batchId: (d['batchId'] as String?) ?? '',
      status: (d['status'] as String?) ?? '',
      replaced: _int(c['replaced']),
      added: _int(c['added']),
      unchanged: _int(c['unchanged']),
      failed: _int(c['error']),
      pending: _int(c['pending']),
      rows: _rows(d['rows']),
    );
  }
}

/// Staging'га юклаш: `import_staging/{phone}/{requestId}/{name}` (storage.rules шу шаклни талаб қилади).
typedef BulkUploader = Future<void> Function(String path, Uint8List bytes, String contentType);

class BulkImagesService {
  BulkImagesService({FirebaseFunctions? functions, BulkUploader? uploader, Future<String> Function()? phone})
      : _fn = functions,
        _uploader = uploader,
        _phone = phone;

  final FirebaseFunctions? _fn;
  final BulkUploader? _uploader;
  final Future<String> Function()? _phone;
  FirebaseFunctions get _functions => _fn ?? FirebaseFunctions.instance;

  /// Бир танлов = бир ID (staging папкаси ва сервер партия калити); қайта preview — ўша партия.
  static String newRequestId() {
    final r = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return 'bi-${List.generate(20, (_) => chars[r.nextInt(chars.length)]).join()}';
  }

  /// Токендаги телефон (рақамлар) — сервер `callerPhone` ва Storage қоидаси билан бир хил манба.
  static Future<String> tokenPhone() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return '';
    final claims = (await u.getIdTokenResult()).claims ?? const {};
    final raw = (claims['phone_number'] as String?) ?? u.phoneNumber ?? '';
    return raw.replaceAll(RegExp(r'\D'), '');
  }

  static Future<void> _storageUpload(String path, Uint8List bytes, String contentType) async {
    await FirebaseStorage.instance.ref(path).putData(bytes, SettableMetadata(contentType: contentType));
  }

  /// Файлларни staging'га 4 тадан параллел юклайди; [onProgress] (юкланган, жами).
  Future<void> upload({
    required String requestId,
    required List<BulkImageFile> files,
    void Function(int done, int total)? onProgress,
  }) async {
    final phone = await (_phone ?? tokenPhone)();
    if (phone.isEmpty) throw const BulkImagesException('UNAUTHENTICATED');
    final up = _uploader ?? _storageUpload;
    var next = 0;
    var done = 0;
    Future<void> worker() async {
      while (next < files.length) {
        final f = files[next++];
        try {
          await up('import_staging/$phone/$requestId/${f.name}', f.bytes, f.contentType);
        } catch (_) {
          throw const BulkImagesException('UPLOAD_FAILED');
        }
        done++;
        onProgress?.call(done, files.length);
      }
    }

    await Future.wait(List.generate(min(4, files.length), (_) => worker()));
  }

  /// [businessId] — фақат [BulkImagesScope.business] (сервер эгаликни текширади).
  Future<BulkImagesPreview> preview(BulkImagesScope scope, {required String requestId, String? market, String? businessId}) async {
    final r = await _functions
        .httpsCallable(scope.previewFn, options: HttpsCallableOptions(timeout: const Duration(seconds: 130)))
        .call<Map<String, dynamic>>({
      'clientRequestId': requestId,
      if (market != null) 'market': market,
      if (businessId != null) 'businessId': businessId,
    });
    return BulkImagesPreview.fromMap(Map<String, dynamic>.from(r.data));
  }

  Future<BulkImagesResult> confirm(BulkImagesScope scope, String batchId, {String? businessId}) async {
    final r = await _functions
        .httpsCallable(scope.confirmFn, options: HttpsCallableOptions(timeout: const Duration(seconds: 545)))
        .call<Map<String, dynamic>>({'batchId': batchId, if (businessId != null) 'businessId': businessId});
    return BulkImagesResult.fromMap(Map<String, dynamic>.from(r.data));
  }
}

/// Мижоз томонидаги хато (диагностика коди).
class BulkImagesException implements Exception {
  const BulkImagesException(this.code);
  final String code;
  @override
  String toString() => 'BulkImagesException($code)';
}

/// Сервер/мижоз диагностика коди → матн калити (3 тилда). Номаълум — умумий матн (25-банд).
const kBulkImagesErrorCodes = <String>{
  'FILE_TYPE_INVALID', 'FILE_NAME_INVALID', 'FILE_TOO_LARGE', 'FILE_EMPTY', 'NAME_DUPLICATE', 'ZIP_INVALID',
  'ZIP_TOO_LARGE', 'SKU_NOT_FOUND', 'SKU_INVALID', 'SKU_AMBIGUOUS', 'SLOT_INVALID', 'SLOT_NOT_SUPPORTED',
  'SLOT_DUPLICATE', 'FILE_CHANGED', 'IMAGE_NOT_IMAGE', 'IMAGE_PROCESS_FAILED', 'CONCURRENT_CHANGE', 'WRITE_FAILED',
  'NO_FILES', 'TOO_MANY_FILES', 'DAILY_LIMIT', 'BATCH_EXPIRED', 'BATCH_BUSY', 'SELLER_NOT_APPROVED',
  'SHIP_FROM_REQUIRED', 'PARTNER_NOT_APPROVED', 'PERMISSION_DENIED', 'UPLOAD_FAILED', 'UNAUTHENTICATED',
  // Бизнес каталоги (эга 2026-11-29).
  'BUSINESS_NOT_FOUND', 'BUSINESS_BLOCKED', 'SHOP_BLOCKED',
};

String bulkImagesErrorKey(String code) =>
    kBulkImagesErrorCodes.contains(code) ? 'bimg_err_${code.toLowerCase()}' : 'bimg_err_generic';

/// Истиснодан диагностика коди: мижоз [BulkImagesException] ёки сервер `details.code`.
String bulkImagesExceptionCode(Object e) {
  if (e is BulkImagesException) return e.code;
  if (e is FirebaseFunctionsException) {
    final d = e.details;
    if (d is Map && d['code'] is String) return d['code'] as String;
  }
  return '';
}
