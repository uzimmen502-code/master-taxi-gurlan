import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/crash_report.dart';
import '../../../core/utils/formatters.dart';
import '../domain/sm_access.dart';
import '../domain/sm_cart.dart';
import '../domain/sm_holiday.dart' show SmGift;
import '../domain/sm_offer.dart';
import '../domain/sm_qty.dart';
import '../domain/sm_shortage.dart';
import '../domain/sm_taxonomy.dart';

export '../domain/sm_taxonomy.dart' show smNames;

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

  /// Таксономия ва таклифлар БИРГА — сўровлар параллел (эга 2026-12-04 «экранлар тезроқ очилсин»; аввал кетма-кет).
  /// [regionId] (2026-12-14): '' — бутун республика; 'R' — фақат шу вилоят ва вилоятсиз ('') таклифлар
  /// ([smCatalogOfferScopes]). Таклифлар саҳифалаб ўқилади — 2000 дан ортиғи жимгина ташланмайди ([smFetchAllPages]).
  /// Қайси доира — [SmCatalogCache] ҳал қилади (сервер калити `regionScoped`).
  Future<SmCatalogData> loadCatalog({String regionId = ''});

  /// Каталог «ўзгариш белгиси» (эга 2026-12-07, вариант A) ва вилоят сўрови калити (2026-12-14): битта ҳужжат
  /// `settings/sm_catalog_version` ([smCatalogMarkOf]). Ҳужжат йўқ — (null, false). Тармоқ хатоси — ташланади.
  Future<SmCatalogMark> loadCatalogMark();

  /// Фақат шу таклифлар (саватни расмийлаштиришдан олдин жорий нарх/қолдиқ, эга 2026-12-03) — бутун каталог эмас.
  Future<List<SmOffer>> loadOffersByIds(List<String> ids, SmTaxonomy taxonomy);
  /// [districtId] берилса — шу туман учун (расмийлаштириш); йўқ — профиль тумани (бош саҳифа).
  /// [withDates] — байрам/совға: бугундан +14 кунгача `dateSlots` ҳам (сервер 5eb77906).
  Future<SmAccess> getAccess({String? districtId, bool withDates = false});
  Future<SmPlaceResult> placeOrder(Map<String, dynamic> payload);

  /// `respondSupermarketShortage` → `{ok, refund, debit, total, duplicate?}`. Хато — [SmCallError].
  Future<SmShortageResult> respondShortage(Map<String, dynamic> payload);
}

class FirebaseSupermarketApi implements SupermarketApi {
  FirebaseSupermarketApi({FirebaseFirestore? db, FirebaseFunctions? functions})
      : _db = db ?? FirebaseFirestore.instance,
        _fns = functions ?? FirebaseFunctions.instance;

  /// Иловадаги ягона нусха: [SmCatalogCache] API нусхаси бўйича ажратилади — экранлар шу нусха орқали кешни бўлишади.
  static final shared = FirebaseSupermarketApi();

  final FirebaseFirestore _db;
  final FirebaseFunctions _fns;

  DocumentReference<Map<String, dynamic>> get _taxonomyDoc => _db.collection('taxonomy').doc('supermarket');

  /// Фақат супермаркет таклифлари (`smGroupId` бор), бутун каталог ўқилмайди (36/37-банд). [region] (2026-12-14):
  /// `null` — бутун республика (битта майдон, автоматик индекс); 'R' / '' — шу вилоят / вилоятсиз таклифлар (композит
  /// индекс smRegionId + smGroupId, firestore.indexes.json). Аниқ `orderBy('smGroupId')` — саҳифа курсори
  /// (startAfterDocument) учун; тартиб аввалги сўров билан бир хил (smGroupId, ID).
  Query<Map<String, dynamic>> _offersQuery(String? region) {
    Query<Map<String, dynamic>> q = _db.collection('platform_products');
    if (region != null) q = q.where('smRegionId', isEqualTo: region);
    return q.where('smGroupId', isGreaterThan: '').orderBy('smGroupId');
  }

  /// Доиранинг БАРЧА таклифлари саҳифалаб (аввал `limit(2000)` ортиғини жимгина ташларди); юқори чегарага етса —
  /// SM_CATALOG_TRUNCATED ([smReportCatalogTruncated]).
  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _offerDocs(String? region) async {
    final query = _offersQuery(region);
    final r = await smFetchAllPages<QueryDocumentSnapshot<Map<String, dynamic>>>((after, limit) async {
      var q = query.limit(limit);
      if (after != null) q = q.startAfterDocument(after);
      return (await q.get()).docs;
    });
    if (r.truncated) smReportCatalogTruncated(region);
    return r.docs;
  }

  static List<SmOffer> _offersOf(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, SmTaxonomy taxonomy) {
    final out = <SmOffer>[];
    for (final d in docs) {
      final m = d.data();
      out.add(SmOffer.fromMap(d.id, m, group: taxonomy.group((m['smGroupId'] as String?) ?? ''), buyer: true)); // харидор нархи (AVA устамаси)
    }
    return out;
  }

  @override
  Future<SmTaxonomy> loadTaxonomy() async => SmTaxonomy.fromMap((await _taxonomyDoc.get()).data());

  @override
  Future<List<SmOffer>> loadOffers(SmTaxonomy taxonomy) async => _offersOf(await _offerDocs(null), taxonomy);

  @override
  Future<SmCatalogMark> loadCatalogMark() async =>
      smCatalogMarkOf((await _db.collection('settings').doc('sm_catalog_version').get()).data());

  @override
  Future<SmCatalogData> loadCatalog({String regionId = ''}) async {
    final scopes = smCatalogOfferScopes(regionId);
    final r = await Future.wait<Object>([_taxonomyDoc.get(), for (final s in scopes) _offerDocs(s)]);
    final taxonomy = SmTaxonomy.fromMap((r[0] as DocumentSnapshot<Map<String, dynamic>>).data());
    final parts = [
      for (final x in r.skip(1)) _offersOf(x as List<QueryDocumentSnapshot<Map<String, dynamic>>>, taxonomy),
    ];
    return (taxonomy: taxonomy, offers: parts.length == 1 ? parts.single : smMergeScopedOffers(parts));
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
      final res = await _fns.httpsCallable(name).call<Object?>(data);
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
/// [version] — шу каталог юкланишидан ОЛДИН ўқилган белги (`null` — белгисиз, вақт қоидаси);
/// [regionId] — доира (2026-12-14): '' — бутун республика, 'R' — шу вилоят + вилоятсиз таклифлар.
typedef SmCatalogEntry = ({SmCatalogData data, DateTime at, DateTime fetched, int? version, String regionId});

/// `settings/sm_catalog_version` маълумотидан белги: мусбат бутун сон, акс ҳолда `null` (эга 2026-12-07).
int? smCatalogVersionOf(Map<String, dynamic>? m) {
  final v = m?['version'];
  if (v is num && v > 0 && v == v.truncateToDouble()) return v.toInt();
  return null;
}

/// Белги ва вилоят сўрови калити — битта ҳужжат, битта ўқиш (2026-12-14).
typedef SmCatalogMark = ({int? version, bool regionScoped});

/// `settings/sm_catalog_version` маълумотидан: белги ([smCatalogVersionOf]) ва `regionScoped` (фақат аниқ `true` —
/// ёқиқ; йўқ/бошқа қиймат — ўчиқ, аввалги глобал сўров). Калитни фақат сервер ёзади
/// (functions/tools/backfill_sm_region_id.js `--enable`, барча эски таклифларга `smRegionId` ёзилгач).
SmCatalogMark smCatalogMarkOf(Map<String, dynamic>? m) =>
    (version: smCatalogVersionOf(m), regionScoped: m?['regionScoped'] == true);

/// Каталог саҳифаси (2026-12-14): аввалги ягона сўров чегараси — ≤ 1999 таклифли каталог аввалгидек битта сўров.
const smCatalogPageSize = 2000;

/// Битта сўров доираси учун юқори чегара (PROPOSED, 2026-12-14): нотўғри импорт ва ш.к. ҳар харидорни юз минглаб
/// ҳужжат ўқишга мажбурламасин (36/37-банд). Етилса — жимгина эмас: SM_CATALOG_TRUNCATED ([smReportCatalogTruncated]).
const smCatalogMaxDocs = 10000;

/// Соф саҳифалаш (2026-12-14): [fetch] — (олдинги саҳифанинг охирги ҳужжати | null, сони) → кейинги саҳифа (тартиб
/// барқарор). Саҳифа тўла бўлса — давоми сўралади. [maxDocs] га яқинлашганда биттадан ортиқ сўралади: ошса —
/// `truncated: true` (ортиқча ўқишсиз аниқ), натижа [maxDocs] та.
Future<({List<T> docs, bool truncated})> smFetchAllPages<T extends Object>(
  Future<List<T>> Function(T? after, int limit) fetch, {
  int pageSize = smCatalogPageSize,
  int maxDocs = smCatalogMaxDocs,
}) async {
  assert(pageSize > 0 && maxDocs > 0);
  final out = <T>[];
  T? after;
  while (true) {
    final room = maxDocs - out.length;
    final want = room < pageSize ? room + 1 : pageSize;
    final page = await fetch(after, want);
    if (page.length > room) {
      out.addAll(page.take(room));
      return (docs: out, truncated: true);
    }
    out.addAll(page);
    if (page.length < want) return (docs: out, truncated: false);
    after = page.last;
  }
}

/// Соф: каталог доирасидан Firestore сўровлари (2026-12-14). '' — битта глобал сўров (`null` = вилоят сузгичисиз);
/// 'R' — `smRegionId == R` ВА `smRegionId == ''` (вилоятсиз: намуна, AVA таклифи — йўқолмасин, 26-банд).
List<String?> smCatalogOfferScopes(String regionId) {
  final r = regionId.trim();
  return r.isEmpty ? const [null] : [r, ''];
}

/// Соф: вилоят ва вилоятсиз сўровлар натижаси — такрорсиз (орада вилояти ўзгарган ҳужжат), аввалги глобал сўров
/// тартибида (гуруҳ, ID) — экранлардаги таклифлар тартиби ўзгармасин.
List<SmOffer> smMergeScopedOffers(List<List<SmOffer>> parts) {
  final seen = <String>{};
  final out = [for (final p in parts) for (final o in p) if (seen.add(o.id)) o];
  out.sort((a, b) {
    final g = a.groupId.compareTo(b.groupId);
    return g != 0 ? g : a.id.compareTo(b.id);
  });
  return out;
}

final _smTruncatedReported = <String>{};

/// Юқори чегарага етди ([smCatalogMaxDocs]): debugPrint + Crashlytics non-fatal, сессияда ҳар доира учун бир марта.
/// [region]: `null` — глобал сўров, '' — вилоятсиз, 'R' — вилоят. Қайтаради: шу чақирувда юборилдими.
bool smReportCatalogTruncated(String? region, {int maxDocs = smCatalogMaxDocs}) {
  final scope = region == null ? 'all' : (region.isEmpty ? 'none' : region);
  if (!_smTruncatedReported.add(scope)) return false;
  debugPrint('[Supermarket] SM_CATALOG_TRUNCATED scope=$scope max=$maxDocs');
  unawaited(CrashReport.nonFatal(StateError('SM_CATALOG_TRUNCATED'), StackTrace.current,
      reason: 'SM_CATALOG_TRUNCATED', keys: {'sm_catalog_scope': scope, 'sm_catalog_max': maxDocs}));
  return true;
}

@visibleForTesting
void smResetCatalogTruncatedForTest() => _smTruncatedReported.clear();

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
/// Вилоят доираси (2026-12-14): ўша ҳужжатдаги `regionScoped` ёқиқ бўлса — каталог харидор вилояти бўйича ўқилади
/// (шу вилоят + вилоятсиз таклифлар), ўчиқ/номаълум — бутун республика (аввалги хулқ). Кеш доира бўйича: бошқа доира
/// сўралса (вилоят ўзгарди, калит ўзгарди) — белги бир хил бўлса ҳам қайта юкланади. Белги ўқилмаса — охирги маълум
/// калит (ҳеч маълум бўлмаса — ўчиқ: тўлиқ каталог, хавфсиз томон).
class SmCatalogCache {
  SmCatalogCache._();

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
  static String _inflightRegion = '';

  /// Охирги ўқилган сервер калити `regionScoped` (белги ўқилмаганда шу ишлатилади).
  static bool _regionScoped = false;

  /// [api] учун [maxStale] дан янги каталог (бўлмаса — null). Тармоққа чиқмайди. [regionId] берилса — шу вилоят
  /// харидорига тўлиқ каталог: глобал (ҳар вилоятни қамрайди) ёки айнан шу вилоятники; `null` — ҳар қандай
  /// (масалан, фақат таксономия керак бўлса).
  static SmCatalogEntry? peek(SupermarketApi api, {String? regionId, DateTime? now}) {
    final v = _value;
    if (v == null || !identical(_owner, api)) return null;
    if (regionId != null && v.regionId.isNotEmpty && v.regionId != regionId.trim()) return null;
    return (now ?? DateTime.now()).difference(v.at) < maxStale ? v : null;
  }

  static bool isFresh(DateTime at, {DateTime? now}) => (now ?? DateTime.now()).difference(at) < freshFor;

  /// Белги ва калит (1 ҳужжат). Хато / [markTimeout] — `null` (ўқилмади).
  static Future<SmCatalogMark?> _readMark(SupermarketApi api) async {
    try {
      return await api.loadCatalogMark().timeout(markTimeout);
    } catch (e) {
      debugPrint('[Supermarket] SM_CATALOG_VERSION_READ_FAILED: $e');
      return null;
    }
  }

  /// Аввал белги; кеш бор, доираси мос ва белги кешдагиси билан бир хил (ёки белгисиз, лекин [freshFor] ичида) —
  /// кешдан; акс ҳолда (ёки [force] — пастга тортиб янгилаш) — каталог серверда. [regionId] — харидор вилояти
  /// (калит ёқиқ бўлсагина доира бўлади). Бир вақтдаги чақирувлар битта сўровга бирлашади. Каталог хатоси — ташланади
  /// (чақирувчи эски маълумотни сақлайди).
  static Future<SmCatalogEntry> get(SupermarketApi api, {String regionId = '', bool force = false}) {
    final region = regionId.trim();
    final running = _inflight;
    if (running != null && identical(_inflightOwner, api)) {
      // Пастга тортиб янгилаш кешдан жавоб берадиган текширувга, бошқа вилоят сўрови эса бу вилоятникига қўшилиб
      // кетмасин — у тугагач, ўз сўрови билан.
      if (region == _inflightRegion && (!force || _inflightForce)) return running;
      return running.then((_) => get(api, regionId: region, force: force),
          onError: (Object _) => get(api, regionId: region, force: force));
    }
    _inflightOwner = api;
    _inflightForce = force;
    _inflightRegion = region;
    final f = _inflight = () async {
      try {
        final v = _value;
        final cached = v != null && identical(_owner, api) ? v : null;
        final mark = await _readMark(api);
        if (mark != null) _regionScoped = mark.regionScoped;
        final scope = _regionScoped ? region : '';
        final markVersion = mark?.version;
        final now = DateTime.now();
        if (!force && cached != null && cached.regionId == scope && now.difference(cached.fetched) < maxAge) {
          final known = cached.version;
          if (markVersion != null && known != null) {
            if (markVersion == known) {
              final out = (data: cached.data, at: now, fetched: cached.fetched, version: known, regionId: scope);
              _value = out;
              return out;
            }
          } else if (markVersion == null && isFresh(cached.at, now: now)) {
            return cached;
          }
        }
        final data = await api.loadCatalog(regionId: scope);
        final at = DateTime.now();
        final out = (data: data, at: at, fetched: at, version: markVersion, regionId: scope);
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

  @visibleForTesting
  static void resetForTest() {
    _owner = null;
    _value = null;
    _inflight = null;
    _inflightOwner = null;
    _inflightRegion = '';
    _regionScoped = false;
  }

  @visibleForTesting
  static void setAtForTest(DateTime at, {DateTime? fetched}) {
    final v = _value;
    if (v != null) {
      _value = (data: v.data, at: at, fetched: fetched ?? v.fetched, version: v.version, regionId: v.regionId);
    }
  }
}

/// Таксономия — аввал умумий каталог кешидан (эга 2026-12-07 «ҳамкор экрани жуда кеч очилади»): супермаркетда
/// юкланган бўлса ([SmCatalogCache.peek], ≤ 30 дақиқа) `taxonomy/supermarket` (~158 KB) ҳар очилишда қайта ўқилмайди;
/// кеш йўқ — сервердан. Таксономия бу ерда фақат номлар/йўналишлар учун; текширув барибир серверда.
Future<SmTaxonomy> smTaxonomyCachedOrLoad([SupermarketApi? api]) {
  final a = api ?? FirebaseSupermarketApi.shared;
  final hit = SmCatalogCache.peek(a);
  return hit != null ? Future.value(hit.data.taxonomy) : a.loadTaxonomy();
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
const smOrigins = [smOriginCatalog, smOriginQuick, smOriginWeekly, smOriginReorder];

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
  // «Олиб келганда тўлаш» (эга 2026-12-08): wallet (сукут) | on_delivery.
  String paymentMethod = smPayWallet,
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
      // «Олиб келганда тўлаш»да бонус қўлланмайди (сервер ҳам қўлламайди).
      'useIncentive': paymentMethod != smPayOnDelivery,
      ...smPaymentMethodField(paymentMethod),
    };

/// Тўлов усуллари (сервер `SM_PAYMENT_METHODS`).
const smPayWallet = 'wallet';
const smPayOnDelivery = 'on_delivery';

/// Payload майдони: ҳамёнда юборилмайди (йўқ = wallet; эски сервер билан мос), on_delivery — аниқ.
Map<String, dynamic> smPaymentMethodField(String method) =>
    method == smPayOnDelivery ? const {'paymentMethod': smPayOnDelivery} : const {};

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
  // Совғада — фақат ҳамён (сервер ON_DELIVERY_NOT_FOR_GIFT); экран ҳам совғада on_delivery бермайди.
  String paymentMethod = smPayWallet,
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
      'useIncentive': paymentMethod != smPayOnDelivery,
      ...smPaymentMethodField(paymentMethod),
      if (gift != null) 'gift': gift.toMap(),
      if (occasionId.isNotEmpty) 'occasionId': occasionId,
      if (basketId.isNotEmpty) 'basketId': basketId,
    };
