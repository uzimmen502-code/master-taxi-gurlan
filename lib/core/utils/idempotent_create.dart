import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Клиент яратадиган ҳужжатлар учун такрорсиз яратиш (тезлик аудити 2026-12-15, C-гуруҳ).
///
/// Аввал формалар `collection.add()` ни таймаутсиз чақирарди: тармоқ узилса тугма «осилиб» қоларди, ёзув эса
/// SDK навбатида туриб кейин барибир кетарди. Фойдаланувчи қайта босса — `add()` ЯНГИ ID билан иккинчи ҳужжат
/// яратарди (такрорий маҳсулот/клип/таом).
///
/// Энди: ID форма очилганда БИР марта ясалади ([newFirestoreAutoId]), ёзув — шу ID билан `set` + таймаут. Қайта
/// уринишда аввал серверdan ўқилади: ҳужжат бор ва ўзиники бўлса — сақланган деб ҳисобланади, иккинчи ёзув
/// ЮБОРИЛМАЙДИ. Сабаби — rules: мавжуд ҳужжатга `set` UPDATE ҳисобланади, у эса `createdAt`, модерация ва
/// сервер майдонларини ўзгартиришни рад этади (`tv_shop_items`, `tv_clips`, `wholesale_products`).

/// Яратиш ёзуви ва қайта уринишдаги текширув учун таймаут (`err_timeout` — уч тилда мавжуд матн).
const kCreateWriteTimeout = Duration(seconds: 25);

const _autoIdChars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

/// Firestore `collection.doc().id` билан бир хил шаклдаги ID: 20 белги, 62 ҳарфли алифбо, хавфсиз тасодиф (SDK ҳам
/// уни тармоқсиз, қурилманинг ўзида ясайди). Firebase'сиз ясалгани учун формалар тестда ҳам очилади.
String newFirestoreAutoId([Random? random]) {
  final r = random ?? Random.secure();
  return String.fromCharCodes(
    List<int>.generate(20, (_) => _autoIdChars.codeUnitAt(r.nextInt(_autoIdChars.length))),
  );
}

/// Қайта уринишдаги текширув натижаси.
enum CreateCheck {
  /// Ҳужжат йўқ — ёзиш керак.
  missing,

  /// Ҳужжат бор ва шу фойдаланувчиники — аввалги уриниш ёзиб улгурган.
  mine,
}

/// Ўқилган ҳужжат ([exists], [data]) → текширув натижаси. Бор, лекин бошқаники бўлса — `CREATE_ID_TAKEN`
/// (тасодифий 20 белгили ID'да амалда бўлмайди; ёзилса ҳам rules рад этарди).
CreateCheck createCheckOf({
  required bool exists,
  Map<String, dynamic>? data,
  required bool Function(Map<String, dynamic> data) isMine,
}) {
  if (!exists) return CreateCheck.missing;
  if (isMine(data ?? const {})) return CreateCheck.mine;
  throw StateError('CREATE_ID_TAKEN');
}

/// Ўқиш рад этилди (`permission-denied`). Баъзи коллекция rules'и ЙЎҚ ҳужжатни ўқишни рад этади
/// (`wholesale_products`: `resource.data.status` `null` устида хато → PERMISSION_DENIED); эга ўз ҳужжатини доим
/// ўқий олади, демак у ерда рад — «ҳужжат йўқ». Бошқа хато (тармоқ, таймаут) бу маънода эмас.
bool createReadDenied(Object error) => error is FirebaseException && error.code == 'permission-denied';

/// Сервер ёзувни (Firestore ёки callable) АНИҚ рад этди — ҳужжат яратилмади. Таймаут, тармоқ ва `internal`/
/// `unknown`/`deadline-exceeded` каби хатоларда натижа НОМАЪЛУМ (ёзув SDK навбатида ёки серверда бажарилган
/// бўлиши мумкин) — бундай ёзувга юборилган файллар ўчирилмайди.
bool isDefiniteWriteRejection(Object error) =>
    error is FirebaseException &&
    const {
      'permission-denied',
      'invalid-argument',
      'failed-precondition',
      'unauthenticated',
      'out-of-range',
      'not-found',
    }.contains(error.code);

/// [ref] ни СЕРВЕРДАН ўқиб текширади (кешдан эмас: навбатдаги ёзилмаган ёзув «сақланди» деб кўринмасин).
/// [deniedMeansMissing] — [createReadDenied] шу коллекцияда «ҳужжат йўқ» деганими.
Future<CreateCheck> checkOwnDoc(
  DocumentReference<Map<String, dynamic>> ref, {
  required bool Function(Map<String, dynamic> data) isMine,
  bool deniedMeansMissing = false,
}) async {
  try {
    final snap = await ref.get(const GetOptions(source: Source.server));
    return createCheckOf(exists: snap.exists, data: snap.data(), isMine: isMine);
  } on FirebaseException catch (e) {
    if (deniedMeansMissing && createReadDenied(e)) return CreateCheck.missing;
    rethrow;
  }
}

/// Бир репозиторий нусхасидаги яратишлар: қайси ID учун ёзув аллақачон юборилганини эслайди. Биринчи уриниш —
/// ортиқча ўқишсиз (тезлик ва нарх); фақат қайта уринишда текширади.
class IdempotentCreator {
  IdempotentCreator({this.timeout = kCreateWriteTimeout});

  final Duration timeout;
  final Set<String> _sent = {};

  /// `true` — ҳужжат шу чақирувда ёзилди; `false` — аввалги уриниш уни яратган, иккинчи ёзув юборилмади.
  /// Таймаутда [TimeoutException] (ёзув SDK навбатида қолиши мумкин — шунинг учун ID ўзгармайди).
  Future<bool> create({
    required String id,
    required Future<void> Function() write,
    required Future<CreateCheck> Function() check,
  }) async {
    if (id.isEmpty) throw ArgumentError('id is required');
    if (_sent.contains(id)) {
      final c = await check().timeout(timeout);
      if (c == CreateCheck.mine) return false;
    }
    _sent.add(id);
    await write().timeout(timeout);
    return true;
  }
}
