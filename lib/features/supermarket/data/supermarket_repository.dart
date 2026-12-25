import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/firebase_functions_client.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_access.dart';
import '../domain/sm_cart.dart';
import '../domain/sm_holiday.dart' show SmGift;
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_shortage.dart';
import '../domain/sm_taxonomy.dart';
import 'sm_catalog_disk.dart';

export '../domain/sm_taxonomy.dart' show smNames;
export 'sm_catalog_disk.dart' show SmCatalogDiskStore, SmRawCatalog, SmRawCatalogApi;

/// Гуруҳ расми ҳаволаси учун Storage bucket ([SmGroup.imageSrc], эга 2026-12-22) — админ ва харидор учун ягона манба.
/// Firebase ишга туширилмаган (тест) — ''.
String smStorageBucket() {
  try {
    return Firebase.app().options.storageBucket ?? '';
  } catch (_) {
    return '';
  }
}

/// Супермаркет сервер чақирувлари учун хато (UI калити + ички код, 25-банд).
class SmCallError implements Exception {
  const SmCallError(this.key, this.code, {this.messages = const {}, this.details = const {}});

  /// lang калити (`sm_err_*`) — захира матн.
  final String key;

  /// Ички диагностика коди (логга).
  final String code;

  /// Сервер берган дўстона матн (`details.messages`, 3 тил) — бўлса шу кўрсатилади.
  final Map<String, String> messages;

  /// Хом `details` (масалан INSUFFICIENT_FUNDS: `required`, `balance`; QTY_STEP_INVALID: `step`, `maxQty`).
  final Map<String, dynamic> details;

  @override
  String toString() => 'SmCallError($code)';
}

/// Супермаркет маълумот манбаи. Тестда [SupermarketApi] алмаштирилади (сохта, тармоқсиз).
abstract class SupermarketApi {
  Future<SmTaxonomy> loadTaxonomy();
  Future<List<SmOffer>> loadOffers(SmTaxonomy taxonomy);

  /// Таксономия ва таклифлар БИРГА — иккала сўров параллел (эга 2026-12-04 «экранлар тезроқ очилсин»; аввал кетма-кет).
  Future<SmCatalogData> loadCatalog();

  /// Каталог «ўзгариш белгиси» (эга 2026-12-07, вариант A): `settings/sm_catalog_version.version` — битта ҳужжат.
  /// Ҳужжат йўқ ёки рақам нотўғри — `null` (чақирувчи вақт қоидасига қайтади). Тармоқ хатоси — ташланади.
  Future<int?> loadCatalogVersion();

  /// Фақат шу таклифлар (саватни расмийлаштиришдан олдин жорий нарх/қолдиқ, эга 2026-12-03) — бутун каталог эмас.
  Future<List<SmOffer>> loadOffersByIds(List<String> ids, SmTaxonomy taxonomy);
  /// [districtId] берилса — шу туман учун (расмийлаштириш); йўқ — профиль тумани (бош саҳифа).
  /// [withDates] — байрам/совға: бугундан +14 кунгача `dateSlots` ҳам (сервер 5eb77906).
  Future<SmAccess> getAccess({String? districtId, bool withDates = false});
  Future<SmPlaceResult> placeOrder(Map<String, dynamic> payload);

  /// `previewSupermarketIncentive` → шу товар суммасига буюртмада ҚЎЛЛАНАДИГАН бонус (сўм). Ҳисоб серверда, буюртмадаги
  /// билан бир йўл (буюртманинг ≤50%, энг кам буюртма, сарфни тўхтатиш — эга 2026-12-25 «тўлов экранини тузат»):
  /// қоида иловада такрорланмайди. Хато — [SmCallError].
  Future<int> previewIncentive(int goodsTotal);

  /// `respondSupermarketShortage` → `{ok, refund, debit, total, duplicate?}`. Хато — [SmCallError].
  Future<SmShortageResult> respondShortage(Map<String, dynamic> payload);
}

class FirebaseSupermarketApi implements SupermarketApi, SmRawCatalogApi {
  FirebaseSupermarketApi({FirebaseFirestore? db, FirebaseFunctions? functions})
      : _db = db ?? FirebaseFirestore.instance,
        _injectedFns = functions,
        _fns = functions ?? FirebaseFunctions.instance;

  /// Иловадаги ягона нусха: [SmCatalogCache] API нусхаси бўйича ажратилади — экранлар шу нусха орқали кешни бўлишади.
  static final shared = FirebaseSupermarketApi();

  final FirebaseFirestore _db;
  final FirebaseFunctions _fns;

  /// Тестда берилган нусха (бош экран callable'и учун ҳам шу; `null` — [AvaFunctions.callHome] Европа нусхаси).
  final FirebaseFunctions? _injectedFns;

  DocumentReference<Map<String, dynamic>> get _taxonomyDoc => _db.collection('taxonomy').doc('supermarket');

  /// Фақат супермаркет таклифлари (`smGroupId` бор): битта майдон сўрови — автоматик индекс,
  /// бутун каталог ўқилмайди (36/37-банд).
  Query<Map<String, dynamic>> get _offersQuery =>
      _db.collection('platform_products').where('smGroupId', isGreaterThan: '').limit(2000);

  static List<SmOffer> _offersOf(QuerySnapshot<Map<String, dynamic>> snap, SmTaxonomy taxonomy) {
    final out = <SmOffer>[];
    for (final d in snap.docs) {
      final m = d.data();
      out.add(SmOffer.fromMap(d.id, m, group: taxonomy.group((m['smGroupId'] as String?) ?? ''), buyer: true)); // харидор нархи (AVA устамаси)
    }
    return out;
  }

  // Бир вақтдаги ўқишлар битта сўровга (эга 2026-12-22, «таксономия икки марта юкланмасин»): бозор «+» тез йўлида
  // таксономия кеши ва каталог кеши параллел бошланади — белги ва 158 KB таксономия ҳужжати бир марта ўқилади.
  // Фақат жавоб келгунча бўлишилади (кеш эмас — кешлар ўз қоидаси билан).
  Future<Map<String, dynamic>?>? _taxonomyWireInflight;
  Future<int?>? _versionInflight;

  Future<Map<String, dynamic>?> _taxonomyWire() => _taxonomyWireInflight ??=
      _taxonomyDoc.get().then((s) => smTaxonomyWire(s.data())).whenComplete(() => _taxonomyWireInflight = null);

  /// 158 KB ҳужжат парси — isolate'да (2-тўлқин, эга 2026-12-15).
  @override
  Future<SmTaxonomy> loadTaxonomy() async => smOffThread(smTaxonomyFromWire, await _taxonomyWire(), 'sm_taxonomy_parse');

  @override
  Future<List<SmOffer>> loadOffers(SmTaxonomy taxonomy) async => _offersOf(await _offersQuery.get(), taxonomy);

  @override
  Future<int?> loadCatalogVersion() => _versionInflight ??= _db
      .collection('settings')
      .doc('sm_catalog_version')
      .get()
      .then((s) => smCatalogVersionOf(s.data()))
      .whenComplete(() => _versionInflight = null);

  /// Таксономия ва таклифлар параллел; UI thread'да фақат керакли майдонлар саёз нусхаланади, парс — [SmCatalogCache]
  /// ёки [loadCatalog] да isolate'да (2-тўлқин, эга 2026-12-15).
  @override
  Future<SmRawCatalog> loadRawCatalog() async {
    final r = await Future.wait<Object?>([_taxonomyWire(), _offersQuery.get()]);
    return (
      taxonomy: r[0] as Map<String, dynamic>?,
      offers: [for (final d in (r[1] as QuerySnapshot<Map<String, dynamic>>).docs) (d.id, smOfferWire(d.data()))],
    );
  }

  @override
  Future<SmCatalogData> loadCatalog() async {
    final p = await smOffThread(smDecodeRawCatalog, (raw: await loadRawCatalog(), version: null, fetchedMs: 0), 'sm_catalog_parse');
    return (taxonomy: p.taxonomy, offers: p.offers);
  }

  /// 30 тадан (Firestore `whereIn` чегараси) — сават ≤ 60 қатор → ≤ 2 сўров.
  @override
  Future<List<SmOffer>> loadOffersByIds(List<String> ids, SmTaxonomy taxonomy) async {
    final out = <SmOffer>[];
    final uniq = ids.toSet().toList();
    for (var i = 0; i < uniq.length; i += 30) {
      final chunk = uniq.sublist(i, i + 30 > uniq.length ? uniq.length : i + 30);
      final snap = await _db.collection('platform_products').where(FieldPath.documentId, whereIn: chunk).get();
      for (final d in snap.docs) {
        out.add(SmOffer.fromMap(d.id, d.data(), group: taxonomy.group((d.data()['smGroupId'] as String?) ?? ''), buyer: true));
      }
    }
    return out;
  }

  Future<Object?> _call(String name, Map<String, dynamic> data) async {
    try {
      // Бош экран callable'и (getSupermarketAccess) — Европа нусхаси + Auth тайёрлиги (эга 2026-12-15).
      final res = AvaFunctions.isHome(name)
          ? await AvaFunctions.callHome<Object?>(name, data, _injectedFns)
          : await _fns.httpsCallable(name).call<Object?>(data);
      return res.data;
    } on FirebaseFunctionsException catch (e) {
      final key = smErrorKey(grpcCode: e.code, details: e.details);
      final details = e.details is Map ? e.details as Map : const {};
      final code = (details['code'] ?? e.code).toString();
      debugPrint('[Supermarket] $name failed grpc=${e.code} code=$code');
      throw SmCallError(key, code,
          messages: smNames(details['messages']),
          details: {for (final e in details.entries) if (e.key is String) e.key as String: e.value});
    }
  }

  @override
  Future<SmAccess> getAccess({String? districtId, bool withDates = false}) async => SmAccess.fromMap(await _call(
        'getSupermarketAccess',
        {
          if (districtId != null && districtId.isNotEmpty) 'districtId': districtId,
          if (withDates) 'withDates': true,
        },
      ));

  @override
  Future<SmPlaceResult> placeOrder(Map<String, dynamic> payload) async =>
      SmPlaceResult.fromMap(await _call('placeSupermarketOrder', payload));

  @override
  Future<int> previewIncentive(int goodsTotal) async {
    final r = await _call('previewSupermarketIncentive', {'goodsTotal': goodsTotal});
    final v = r is Map ? r['incentiveTotal'] : null;
    if (v is! num || v < 0) throw const SmCallError('sm_err_generic', 'SM_BONUS_PREVIEW_BAD_RESPONSE');
    return v.toInt();
  }

  @override
  Future<SmShortageResult> respondShortage(Map<String, dynamic> payload) async =>
      SmShortageResult.fromMap(await _call('respondSupermarketShortage', payload));
}

/// Модул кўриниши учун `getSupermarketAccess` кеши (бош саҳифа ҳар қайта қурилганда чақирилмасин,
/// 37-банд). Хато — «кўрсатилмайди» (хавфсиз томон).
class SupermarketAccessCache {
  SupermarketAccessCache._();

  static const ttl = Duration(minutes: 5);

  /// Экранни дарҳол чизиш учун муддати ўтган қиймат ҳам ишлатилади (аудит M1, 2026-12-07) — шундан эскиси эмас.
  static const maxStale = Duration(minutes: 30);
  static SmAccess? _value;
  static DateTime? _at;
  static Future<SmAccess>? _inflight;

  static SmAccess? get cached => _value;

  /// Охирги МУВАФФАҚИЯТЛИ қиймат [ttl] ичидами (бўлса [get] тармоққа чиқмайди).
  static bool get isFresh {
    final at = _at;
    return _value != null && at != null && DateTime.now().difference(at) < ttl;
  }

  /// [maxStale] дан янги охирги қиймат (муддати ўтган бўлса ҳам) ёки `null`. Тармоққа чиқмайди.
  static SmAccess? peekStale({DateTime? now}) {
    final at = _at;
    if (_value == null || at == null) return null;
    return (now ?? DateTime.now()).difference(at) < maxStale ? _value : null;
  }

  static Future<SmAccess> get(SupermarketApi api, {bool force = false}) {
    final at = _at;
    if (!force && _value != null && at != null && DateTime.now().difference(at) < ttl) {
      return Future.value(_value);
    }
    return _inflight ??= () async {
      try {
        final v = await api.getAccess();
        _value = v;
        _at = DateTime.now();
        return v;
      } catch (e) {
        debugPrint('[Supermarket] SUPERMARKET_ACCESS_FAILED: $e');
        return SmAccess.denied;
      } finally {
        _inflight = null;
      }
    }();
  }

  @visibleForTesting
  static void resetForTest([SmAccess? value]) {
    _value = value;
    _at = value == null ? null : DateTime.now();
    _inflight = null;
  }

  @visibleForTesting
  static void setAtForTest(DateTime at) {
    if (_value != null) _at = at;
  }
}

/// Таксономия + таклифлар.
typedef SmCatalogData = ({SmTaxonomy taxonomy, List<SmOffer> offers});

/// Кешдаги каталог: [at] — охирги марта сервер билан тасдиқланган вақт (юклаш ёки белги мос келди);
/// [fetched] — каталог серверда ҲАҚИҚАТАН ўқилган вақт ([SmCatalogCache.maxAge] захираси учун);
/// [version] — шу каталог юкланишидан ОЛДИН ўқилган белги (`null` — белгисиз, вақт қоидаси).
typedef SmCatalogEntry = ({SmCatalogData data, DateTime at, DateTime fetched, int? version});

/// `settings/sm_catalog_version` маълумотидан белги: мусбат бутун сон, акс ҳолда `null` (эга 2026-12-07).
int? smCatalogVersionOf(Map<String, dynamic>? m) {
  final v = m?['version'];
  if (v is num && v > 0 && v == v.truncateToDouble()) return v.toInt();
  return null;
}

/// Каталог кеши экранлар орасида (эга 2026-12-04 «супермаркет экранлари тезроқ очилсин»): аввал ҳар экран ўз
/// контроллери билан 2000 тагача таклифни қайта ўқирди. Кеш API нусхаси бўйича (иловада [FirebaseSupermarketApi.shared];
/// тестда ҳар сохта API — ўз кеши). Нарх/қолдиқ расмийлаштиришдан олдин барибир қайта ўқилади (refreshCartOffers) ва
/// сервер буюртмада текширади — эскироқ каталог кўрсатилиши пулга таъсир қилмайди.
///
/// «Ўзгариш белгиси» (эга 2026-12-07, вариант A): ҳар [get] аввал битта ҳужжатни ўқийди
/// (`settings/sm_catalog_version`, сервер trigger'и ҳамкор/админ ўзгаришида оширади). Белги кешдагиси билан бир хил —
/// каталог қайта ЎҚИЛМАЙДИ (очилишда 1 ўқиш); фарқ қилса — қайта юкланади. Белги АВВАЛ, каталог КЕЙИН ўқилади: орада
/// ўзгариш бўлса, кейинги текширувда рақам албатта фарқ қилади (сервер шарти, functions/sm_catalog_version.js).
/// Белги йўқ / ўқилмади — аввалги вақт қоидаси ([freshFor]). Эски APK бу ҳужжатни ўқимайди — улар учун ўзгариш йўқ.
///
/// Диск нусхаси (2-тўлқин, эга 2026-12-15): ҳом каталог берадиган API ([SmRawCatalogApi]) учун хотирада мос нусха
/// бўлмаса — белги билан ёзилган диск нусхаси (белги АЙНАН бир хил ва [maxAge] ичида; парс isolate'да) — илова қайта
/// очилганда ҳам 2000 таклиф қайта ўқилмайди. Белги ўқилмаса — диск ишлатилмайди. Сервердан юкланган каталог белги
/// билан дискка ёзилади (кутилмайди).
class SmCatalogCache {
  SmCatalogCache._();

  static SmCatalogDiskStore? _disk = SmCatalogDiskStore.platform();

  /// Тест учун: вақтинча папкадаги диск (ёки `null` — дисксиз).
  @visibleForTesting
  static set diskForTest(SmCatalogDiskStore? d) => _disk = d;

  /// ЗАХИРА (белги йўқ ёки ўқилмаганда): шундан янги — БУТУН каталог (2000 тагача ҳужжат) қайта ўқилмайди.
  /// Аудит H2 (2026-12-07): аввал 2 дақиқа эди. Оралиқда ([SupermarketController.staleAfter] дан кейин) фақат САВАТ
  /// таклифлари янгиланади ([SupermarketController.refreshCartOffers], ≤ 60 ҳужжат), расмийлаштиришдан олдин ҳам.
  static const freshFor = Duration(minutes: 10);

  /// Шундан эски (охирги тасдиқдан) каталог экранни дарҳол очиш учун ҳам ишлатилмайди (скелет + тўлиқ юклаш).
  static const maxStale = Duration(minutes: 30);

  /// Охирги захира (PROPOSED, 2026-12-07): белги бир хил бўлса ҳам каталог шундан эски бўлса (сервердан ўқилганидан
  /// бери) — қайта юкланади. Сабаб: белгини ошириш хато билан тугаса (trigger log'и SM_CATALOG_VERSION_BUMP_FAILED),
  /// узоқ очиқ турган сессия (веб вкладка) эски каталогда абадий қолмасин. Аввалги 10 дақиқа қоидасидан 6 баравар кам.
  static const maxAge = Duration(minutes: 60);

  /// Белги жавоби шундан кечикса — «ўқилмади» (вақт қоидаси), экран кутиб қолмасин.
  static const markTimeout = Duration(seconds: 5);

  static SupermarketApi? _owner;
  static SmCatalogEntry? _value;
  static SupermarketApi? _inflightOwner;
  static Future<SmCatalogEntry>? _inflight;
  static bool _inflightForce = false;

  /// [api] учун [maxStale] дан янги каталог (бўлмаса — null). Тармоққа чиқмайди.
  static SmCatalogEntry? peek(SupermarketApi api, {DateTime? now}) {
    final v = _value;
    if (v == null || !identical(_owner, api)) return null;
    return (now ?? DateTime.now()).difference(v.at) < maxStale ? v : null;
  }

  static bool isFresh(DateTime at, {DateTime? now}) => (now ?? DateTime.now()).difference(at) < freshFor;

  /// Белги (1 ҳужжат). Йўқ / хато / [markTimeout] — `null`.
  static Future<int?> _readMark(SupermarketApi api) async {
    try {
      return await api.loadCatalogVersion().timeout(markTimeout);
    } catch (e) {
      debugPrint('[Supermarket] SM_CATALOG_VERSION_READ_FAILED: $e');
      return null;
    }
  }

  /// Аввал белги; кеш бор ва белги кешдагиси билан бир хил (ёки белгисиз, лекин [freshFor] ичида) — кешдан;
  /// акс ҳолда (ёки [force] — пастга тортиб янгилаш) — каталог серверда. Бир вақтдаги чақирувлар битта сўровга
  /// бирлашади. Каталог хатоси — ташланади (чақирувчи эски маълумотни сақлайди).
  static Future<SmCatalogEntry> get(SupermarketApi api, {bool force = false}) {
    final running = _inflight;
    if (running != null && identical(_inflightOwner, api)) {
      // Пастга тортиб янгилаш кешдан жавоб берадиган текширувга қўшилиб кетмасин — у тугагач, тўлиқ юклаш.
      if (!force || _inflightForce) return running;
      return running.then((_) => get(api, force: true), onError: (Object _) => get(api, force: true));
    }
    _inflightOwner = api;
    _inflightForce = force;
    final f = _inflight = () async {
      try {
        final v = _value;
        final cached = v != null && identical(_owner, api) ? v : null;
        final mark = await _readMark(api);
        final now = DateTime.now();
        if (!force && cached != null && now.difference(cached.fetched) < maxAge) {
          final known = cached.version;
          if (mark != null && known != null) {
            if (mark == known) {
              final out = (data: cached.data, at: now, fetched: cached.fetched, version: known);
              _value = out;
              return out;
            }
          } else if (mark == null && isFresh(cached.at, now: now)) {
            return cached;
          }
        }
        final raw = api is SmRawCatalogApi ? api as SmRawCatalogApi : null;
        final disk = raw == null ? null : _disk;
        // Диск: фақат ўқилган белги билан АЙНАН бир хил нусха (ва [maxAge] ичида) — тармоқсиз.
        if (!force && mark != null && disk != null && cached?.version != mark) {
          final d = await disk.read(mark, now: now, maxAge: maxAge);
          if (d != null) {
            debugPrint('[Supermarket] SM_CATALOG_DISK_HIT version=$mark offers=${d.data.offers.length} '
                'ms=${DateTime.now().difference(now).inMilliseconds}');
            final out = (data: d.data, at: now, fetched: d.fetched, version: mark);
            _owner = api;
            _value = out;
            return out;
          }
        }
        final SmCatalogData data;
        final DateTime at;
        if (raw != null) {
          final r = await raw.loadRawCatalog();
          at = DateTime.now();
          final p = await smOffThread(
              smDecodeRawCatalog, (raw: r, version: disk == null ? null : mark, fetchedMs: at.millisecondsSinceEpoch), 'sm_catalog_parse');
          data = (taxonomy: p.taxonomy, offers: p.offers);
          final bytes = p.bytes;
          if (disk != null && mark != null && bytes != null) unawaited(disk.write(mark, bytes));
        } else {
          data = await api.loadCatalog();
          at = DateTime.now();
        }
        final out = (data: data, at: at, fetched: at, version: mark);
        _owner = api;
        _value = out;
        return out;
      } finally {
        if (identical(_inflightOwner, api)) {
          _inflight = null;
          _inflightOwner = null;
        }
      }
    }();
    return f;
  }

  /// Каталог ва таксономия ([SmTaxonomyCache]) кешлари тозаланади; диск — тестдагича қолади.
  @visibleForTesting
  static void resetForTest() {
    _owner = null;
    _value = null;
    _inflight = null;
    _inflightOwner = null;
    SmTaxonomyCache.resetForTest();
  }

  @visibleForTesting
  static void setAtForTest(DateTime at, {DateTime? fetched}) {
    final v = _value;
    if (v != null) _value = (data: v.data, at: at, fetched: fetched ?? v.fetched, version: v.version);
  }
}

/// Таксономия сессия кеши (2-тўлқин, эга 2026-12-15; аудит 12.2 «таксономия сессия кеши»): ҳамкор кабинети, бозор «+»и
/// ва рўйхатдан ўтиш шакли `taxonomy/supermarket` (~158 KB) ни ҳар очилишда қайта ўқимайди. Қоидалар каталог кеши
/// билан БИР ХИЛ ([SmCatalogCache]): аввал белги (1 ҳужжат), кейин керак бўлса таксономия; белги кешдагиси билан бир
/// хил ва [SmCatalogCache.maxAge] ичида — тармоқсиз; белги йўқ/ўқилмади — [SmCatalogCache.freshFor] вақт қоидаси.
/// Сервер trigger'и таксономия ўзгаришида ҳам белгини оширади (functions/sm_catalog_version.js, `reason: 'taxonomy'`).
///
/// Stale-while-revalidate (эга 2026-12-22, «маҳсулот қўшиш секин очилади»): хотирадаги ёки дискдаги ([SmCatalogDiskStore]
/// охирги каталог файли) нусха ДАРҲОЛ қайтарилади, белги эса ФОНДА текширилади — фарқ қилса ёки қоида талаб қилса,
/// таксономия фонда қайта юкланади (кейинги очилиш учун). Ҳеч нарса йўқ — аввалгидек (белги, кейин таксономия).
/// Таксономия бу ерда фақат номлар/йўналишлар учун; сақлашни сервер текширади.
class SmTaxonomyCache {
  SmTaxonomyCache._();

  /// Шундан эски (сервердан ўқилганидан) нусха дарҳол ишлатилмайди — PROPOSED (2026-12-22): одатда фондаги текширув уни
  /// аллақачон янгилаган бўлади; бу — узоқ ёпиқ турган илова учун чегара.
  static const staleMax = Duration(days: 7);

  static SupermarketApi? _owner;
  static ({SmTaxonomy tx, DateTime at, DateTime fetched, int? version})? _value;
  static SupermarketApi? _inflightOwner;
  static Future<SmTaxonomy>? _inflight;
  static Future<void>? _revalidating;

  /// Сессияда аллақачон ўқилган нусха ([staleMax] дан янги) ёки `null`. Тармоққа ва дискка чиқмайди (эга 2026-12-23:
  /// «AVA ёрдамчиси» маҳсулот сўзини СМ гуруҳига боғлаш учун — ортиқча сўров йўқ).
  static SmTaxonomy? peek(SupermarketApi api) {
    final v = identical(_owner, api) ? _value : null;
    return v != null && DateTime.now().difference(v.fetched) < staleMax ? v.tx : null;
  }

  static Future<SmTaxonomy> get(SupermarketApi api) {
    final v = identical(_owner, api) ? _value : null;
    if (v != null && DateTime.now().difference(v.fetched) < staleMax) {
      _revalidate(api);
      return Future.value(v.tx);
    }
    final running = _inflight;
    if (running != null && identical(_inflightOwner, api)) return running;
    _inflightOwner = api;
    final f = _inflight = () async {
      try {
        // Диск (илова қайта очилганда): каталог кешининг охирги файлидаги таксономия — белги кутилмайди.
        final disk = api is SmRawCatalogApi ? SmCatalogCache._disk : null;
        if (disk != null) {
          final d = await disk.readLatestTaxonomy(now: DateTime.now(), maxAge: staleMax);
          if (d != null) {
            debugPrint('[Supermarket] SM_TAXONOMY_DISK_HIT version=${d.version}');
            _owner = api;
            _value = (tx: d.taxonomy, at: d.fetched, fetched: d.fetched, version: d.version);
            _revalidate(api);
            return d.taxonomy;
          }
        }
        final mark = await SmCatalogCache._readMark(api);
        final tx = await api.loadTaxonomy();
        final at = DateTime.now();
        _owner = api;
        _value = (tx: tx, at: at, fetched: at, version: mark);
        return tx;
      } finally {
        if (identical(_inflightOwner, api)) {
          _inflight = null;
          _inflightOwner = null;
        }
      }
    }();
    return f;
  }

  /// Фондаги текширув (бир вақтда битта): аввалги блокловчи қоида билан бир хил — белги бир хил ва [SmCatalogCache.maxAge]
  /// ичида ёки белгисиз ва [SmCatalogCache.freshFor] ичида — тегилмайди; акс ҳолда таксономия қайта юкланади.
  /// Хато — жимгина (кешдаги нусха қолади).
  static void _revalidate(SupermarketApi api) {
    if (_revalidating != null) return;
    _revalidating = () async {
      try {
        final mark = await SmCatalogCache._readMark(api);
        final v = identical(_owner, api) ? _value : null;
        if (v == null) return;
        final now = DateTime.now();
        if (now.difference(v.fetched) < SmCatalogCache.maxAge) {
          if (mark != null && v.version == mark) {
            _value = (tx: v.tx, at: now, fetched: v.fetched, version: mark);
            return;
          }
          if (mark == null && SmCatalogCache.isFresh(v.at, now: now)) return;
        }
        final tx = await api.loadTaxonomy();
        final at = DateTime.now();
        if (!identical(_owner, api)) return;
        _value = (tx: tx, at: at, fetched: at, version: mark);
      } catch (e) {
        debugPrint('[Supermarket] SM_TAXONOMY_REVALIDATE_FAILED: $e');
      } finally {
        _revalidating = null;
      }
    }();
  }

  /// Тест учун: фондаги текширув тугашини кутиш.
  @visibleForTesting
  static Future<void> get idle => _revalidating ?? Future.value();

  @visibleForTesting
  static void resetForTest() {
    _owner = null;
    _value = null;
    _inflight = null;
    _inflightOwner = null;
    _revalidating = null;
  }
}

/// Таксономия — аввал умумий каталог кешидан (эга 2026-12-07 «ҳамкор экрани жуда кеч очилади»): супермаркетда
/// юкланган бўлса ([SmCatalogCache.peek], ≤ 30 дақиқа) `taxonomy/supermarket` (~158 KB) ҳар очилишда қайта ўқилмайди;
/// кеш йўқ — сессия кеши ([SmTaxonomyCache], белги бўйича; 2-тўлқин), сўнг сервердан. Таксономия бу ерда фақат
/// номлар/йўналишлар учун; текширув барибир серверда.
Future<SmTaxonomy> smTaxonomyCachedOrLoad([SupermarketApi? api]) {
  final a = api ?? FirebaseSupermarketApi.shared;
  final hit = SmCatalogCache.peek(a);
  return hit != null ? Future.value(hit.data.taxonomy) : SmTaxonomyCache.get(a);
}

/// [smTaxonomyCachedOrLoad] нинг тармоқсиз шакли: каталог кеши ([SmCatalogCache.peek]) ёки сессия кеши
/// ([SmTaxonomyCache.peek]); юкланмаган — `null`.
SmTaxonomy? smTaxonomyPeek([SupermarketApi? api]) {
  final a = api ?? FirebaseSupermarketApi.shared;
  return SmCatalogCache.peek(a)?.data.taxonomy ?? SmTaxonomyCache.peek(a);
}

/// Саватни қурилмада сақлаш (илова қайта очилганда ҳам), фойдаланувчи телефони бўйича ажратилган
/// (мавжуд `PlatformCartStore` қолипи).
class SmCartStore {
  static const _prefix = 'sm_cart_v1_';

  String keyFor(String phone) {
    final d = phoneDigits(phone);
    return '$_prefix${d.isEmpty ? 'guest' : d}';
  }

  Future<String> _key(SharedPreferences prefs) async => keyFor(prefs.getString('user_phone') ?? '');

  Future<SmCart> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(await _key(prefs));
      if (raw == null || raw.isEmpty) return SmCart.empty;
      return SmCart.fromJson(jsonDecode(raw));
    } catch (e) {
      debugPrint('[SmCartStore] load: $e');
      return SmCart.empty;
    }
  }

  Future<void> save(SmCart cart) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = await _key(prefs);
      if (cart.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, jsonEncode(cart.toJson()));
      }
    } catch (e) {
      debugPrint('[SmCartStore] save: $e');
    }
  }
}

/// Буюртма манбалари — сервер `ORDER_ORIGINS` (supermarket.js) билан бир хил рўйхат.
const smOriginCatalog = 'catalog';
const smOriginQuick = 'quick';
const smOriginWeekly = 'weekly';
const smOriginReorder = 'reorder';

/// AI агенти карточкасидан (эга 2026-12-15, шартнома v1 §4.1 `sm.checkout`): сервер `ORDER_ORIGINS`га 'ai' ШУ
/// релиз билан қўшилади — эски сервер уни INVALID_REQUEST билан рад этади (карточкалар фақат янги серверда бор).
const smOriginAi = 'ai';
const smOrigins = [smOriginCatalog, smOriginQuick, smOriginWeekly, smOriginReorder, smOriginAi];

/// «Байрам саватчаси» буюртмаси (сервер 5eb77906 `ORDER_ORIGINS`) — фақат [smHolidayOrderPayload] орқали.
const smOriginHoliday = 'holiday';

/// Буюртма тўлови — `placeSupermarketOrder` payload (шартнома). Миқдор серверга оддий сон (1.5).
Map<String, dynamic> smOrderPayload({
  required String clientRequestId,
  required SmCart cart,
  required Map<String, dynamic> address,
  // Эга 2026-11-28: вақт оралиғи йўқ — имкон қадар тез (сервер slotId'сиз = бугун). Эски шакл учун ихтиёрий.
  String slotId = '',
  String day = '',
  String origin = smOriginCatalog,
  // «Гуруч — деҳқондан» (эга 2026-11-29): харидор кўрган нарх — деҳқон кейин оширса, кафолат муддатида шу нарх
  // (сервер resolveSeenPrice; фақат серверда сақланган олдинги нарх қабул қилинади).
  Map<String, int> seenPrices = const {},
}) =>
    {
      'clientRequestId': clientRequestId,
      'items': [
        for (final l in cart.lines)
          {
            'productId': l.productId,
            'qty': smFromMilli(l.qtyMilli),
            if ((seenPrices[l.productId] ?? 0) > 0) 'seenPrice': seenPrices[l.productId],
          },
      ],
      'address': address,
      if (slotId.isNotEmpty) 'slotId': slotId,
      if (slotId.isNotEmpty && day.isNotEmpty) 'day': day,
      'origin': smOrigins.contains(origin) ? origin : smOriginCatalog,
      // Эга 2026-11-27: бонус ҲАММА супермаркет буюртмасида — қанча қўлланишини сервер ҳал қилади.
      'useIncentive': true,
      // Тўлов — фақат ҳамёндан (эга 2026-12-22: «Олиб келганда тўлаш» олиб ташланди). `paymentMethod` юборилмайди
      // (йўқ = wallet; сервер 'on_delivery'ни ON_DELIVERY_REMOVED билан рад этади).
    };

/// Байрам/совға буюртмаси (сервер 5eb77906): `day` ўрнига `deliveryDate`, `origin: 'holiday'`, ихтиёрий `gift`,
/// `occasionId`/`basketId`, `useIncentive: true` (сервер фақат супермаркет бонусини қўллайди, ҳамёндан қолгани).
Map<String, dynamic> smHolidayOrderPayload({
  required String clientRequestId,
  required SmCart cart,
  required Map<String, dynamic> address,
  String slotId = '',
  required String deliveryDate,
  SmGift? gift,
  String occasionId = '',
  String basketId = '',
  String origin = smOriginHoliday,
  Map<String, int> seenPrices = const {},
}) =>
    {
      'clientRequestId': clientRequestId,
      // Аудит «тузат» (эга 2026-12-03): байрам/ҳафталик/совғада ҳам харидор кўрган нарх — ошса сервер тўхтатади.
      'items': [
        for (final l in cart.lines)
          {
            'productId': l.productId,
            'qty': smFromMilli(l.qtyMilli),
            if ((seenPrices[l.productId] ?? 0) > 0) 'seenPrice': seenPrices[l.productId],
          },
      ],
      'address': address,
      if (slotId.isNotEmpty) 'slotId': slotId,
      'deliveryDate': deliveryDate,
      // Эга 2026-11-28: ҳафталик саватчадан — 'weekly' (сервер deliveryDate'ни ҳар қандай манбада қабул қилади).
      'origin': origin == smOriginWeekly ? smOriginWeekly : smOriginHoliday,
      'useIncentive': true,
      if (gift != null) 'gift': gift.toMap(),
      if (occasionId.isNotEmpty) 'occasionId': occasionId,
      if (basketId.isNotEmpty) 'basketId': basketId,
    };
