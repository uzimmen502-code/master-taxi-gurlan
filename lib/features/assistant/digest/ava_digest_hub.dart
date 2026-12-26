import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../favorites/favorites_controller.dart';
import '../../home/controllers/home_search_history.dart';
import '../../supermarket/data/supermarket_repository.dart' show smTaxonomyCachedOrLoad;
import '../../supermarket/domain/sm_price_index.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../agent/ava_agent_runtime.dart';
import '../agent/ava_ai_contract.dart' show AvaTarget;
import '../floating/ava_price_tools.dart' show AvaPriceNamesCache, avaPriceGroupLabel;
import '../floating/ava_quick_sheet.dart' show avaRegionNamesLoad;
import '../tour/ava_tour_model.dart';
import 'ava_digest_model.dart';
import 'ava_digest_repository.dart';
import 'ava_digest_view.dart';

/// Кўрувчи (бош саҳифа беради — [AvaDigestHub.viewer]): телефон (рақамлар; меҳмон — ''), исм, профил; онлайн дўкони
/// борми ва ҳайдовчими (2–7-кун «Кун имконияти» тартиби, [avaDayTipSequence]; илова биладиган ҳолатдан, янги ўқишсиз).
/// [driverKinds] — ҳайдовчилик турлари (`DriverRoles.types`: `intercity` / `local` / `marshrut`) — робот хабарлари
/// аудиторияси (эга 2026-12-26); `null` — НОМАЪЛУМ (роллар ҳали юкланмаган ёки ўқилмаган): ундан «ҳайдовчи эмас»
/// деган хулоса чиқарилмайди.
@immutable
class AvaDigestViewer {
  const AvaDigestViewer({
    this.phone = '',
    this.firstName = '',
    this.profile = const AvaDigestProfile(),
    this.hasShop = false,
    this.isDriver = false,
    this.driverKinds,
  });
  static const guest = AvaDigestViewer();

  final String phone;
  final String firstName;
  final AvaDigestProfile profile;
  final bool hasShop;
  final bool isDriver;
  final Set<String>? driverKinds;

  bool get registered => phone.length >= 9;
}

/// «Бугун AVA'да» уланиш нуқталари. Бош саҳифа ([HomeScreen]) ўз мавжуд оқимларини шу ерга улайди («＋»
/// бандлари, Иш панели, экранлар) — дайжест улардан нусха олмайди (4-банд). Уланмаган бўлса (масалан, тестда) —
/// фақат [AvaNavigator] нишонлари ишлайди.
abstract final class AvaDigestHub {
  /// Кўрувчи; йўқ — меҳмон.
  static AvaDigestViewer Function()? viewer;

  /// `create` / `work` / `screen` амаллари — бош саҳифанинг мавжуд йўллари.
  static Future<void> Function(BuildContext context, AvaDigestAction action)? homeRunner;

  /// Таклиф шу ҳудудда очиладими (модул яширин / вебда ишламайди — йўқ). Йўқ — ҳаммаси.
  static bool Function(AvaDigestAction action)? available;

  /// Аккаунт яратилган пайт (рўйхатдан ўтган); сукут — Firebase Auth метамаълумоти (рағбат оқими билан бир манба).
  static DateTime? Function() accountCreatedAt = _authCreatedAt;

  /// Шу очилишда (сессияда) карточка кўрсатилдими.
  static bool shownThisSession = false;

  /// Маълумот манбаси (тестда алмаштирилади).
  static AvaDigestRepository Function() repository = AvaDigestRepository.new;
  static AvaDigestStore Function() store = AvaDigestStore.new;
  static Future<SmTaxonomy?> Function() taxonomy = () => AvaPriceNamesCache.taxonomy(smTaxonomyCachedOrLoad);
  static Future<Map<String, String>> Function(String lang) regionNames =
      (lang) => AvaPriceNamesCache.regionNames(lang, avaRegionNamesLoad);
  static Future<AvaTourPersona?> Function() persona = () => const AvaTourStore().persona();
  static Future<List<String>> Function() recentSearches = () => HomeSearchHistory().load();

  @visibleForTesting
  static void resetForTest() {
    viewer = null;
    homeRunner = null;
    available = null;
    accountCreatedAt = _authCreatedAt;
    shownThisSession = false;
    repository = AvaDigestRepository.new;
    store = AvaDigestStore.new;
    taxonomy = () => AvaPriceNamesCache.taxonomy(smTaxonomyCachedOrLoad);
    regionNames = (lang) => AvaPriceNamesCache.regionNames(lang, avaRegionNamesLoad);
    persona = () => const AvaTourStore().persona();
    recentSearches = () => HomeSearchHistory().load();
  }

  static DateTime? _authCreatedAt() {
    try {
      return FirebaseAuth.instance.currentUser?.metadata.creationTime;
    } catch (_) {
      return null;
    }
  }
}

/// Нечанчи кун: рўйхатдан ўтган — аккаунт яратилгандан; меҳмон (ёки вақт номаълум) — қурилмада биринчи очилишдан.
Future<int> avaDigestDayOf(AvaDigestViewer v, DateTime now, {bool preview = false}) async {
  final created = v.registered ? AvaDigestHub.accountCreatedAt() : null;
  final start = created ?? (preview ? now : await AvaDigestHub.store().firstOpen(now));
  return avaDigestDayNumber(start, now);
}

/// Амални бажариш: `nav` — [AvaNavigator] (дарвоза ва телефон ўша ерда); қолгани — бош саҳифа йўллари.
Future<void> runAvaDigestAction(BuildContext context, AvaDigestAction a) async {
  debugPrint('[AvaDigest] action=$a');
  if (a.kind == 'nav') {
    await AvaAgentRuntime.navigator.open(context, AvaTarget(a.id, a.params));
    return;
  }
  final run = AvaDigestHub.homeRunner;
  if (run == null) {
    debugPrint('[AvaDigest] DIGEST_ACTION_UNAVAILABLE $a');
    return;
  }
  await run(context, a);
}

/// Маълумотни йиғиб кўриниш тайёрлаш. [preview] — вебдаги намуна (`?ava_preview=digest&day=N`): тармоқ ва ёзув йўқ.
Future<AvaDigestView> buildAvaDigestView(BuildContext context, {DateTime? now, bool preview = false, int? previewDay}) async {
  final at = now ?? DateTime.now();
  final viewer = AvaDigestHub.viewer?.call() ?? AvaDigestViewer.guest;
  final lang = context.contentLang;
  final area = GeoContext.active;
  final day = previewDay ?? await avaDigestDayOf(viewer, at, preview: preview);
  final persona = await AvaDigestHub.persona();
  final offers = avaDigestOffersFor(viewer.profile, available: (o) => AvaDigestHub.available?.call(o.action) ?? true);
  // 2–7-кун — эга хабари (тур якунидаги танлов биринчи); бошқа кунлар — аввалгидек таклиф.
  final dayTip = avaDayTipFor(
    day,
    avaDayTipSequence(
      interest: persona,
      hasShop: viewer.hasShop,
      isDriver: viewer.isDriver,
      available: (t) => AvaDigestHub.available?.call(kAvaDayTips[t]!.action) ?? true,
    ),
  );
  final featured = dayTip == null ? avaDigestFeaturedOffer(offers, day) : null;
  if (preview) {
    return avaDigestFixtureView(
        now: at, day: day, viewer: viewer, area: area, persona: persona, offers: offers, dayTip: dayTip);
  }
  final repo = AvaDigestHub.repository();
  final terms = viewer.registered ? (await AvaDigestHub.recentSearches()).take(3).toList() : const <String>[];
  final data = await repo.load(districtId: area.districtId, regionId: area.regionId, phone: viewer.phone, terms: terms);
  final names = <String, String>{};
  var prices = const <AvaDigestPrice>[];
  final region = data.region;
  if (region != null && region.rows.isNotEmpty) {
    final tx = await _safe(AvaDigestHub.taxonomy, null);
    if (tx != null) {
      prices = avaDigestRegionPrices(region, viewerDistrict: area.districtId, named: (r) {
        final l = avaPriceGroupLabel(tx, r.groupId, lang);
        if (l != null) names[r.groupId] = l;
        return l != null;
      });
    }
  }
  Map<String, String> regionNames = const {};
  if (data.personal.parcels.isNotEmpty) regionNames = await _safe(() => AvaDigestHub.regionNames(lang), const {});
  final favs = FavoritesController.instance.items;
  final waiting = avaDigestWaitingRows(
    data.personal,
    favoriteTitle: (c, id) {
      for (final f in favs) {
        if (f.collection == c && f.itemId == id) return f.title;
      }
      return '';
    },
    placeName: (r, d) {
      if (d.isNotEmpty && d == area.districtId && area.districtLabel.isNotEmpty) return area.districtLabel;
      if (r.isNotEmpty && r == area.regionId && area.regionLabel.isNotEmpty) return area.regionLabel;
      return regionNames[r] ?? '';
    },
  );
  return AvaDigestView(
    now: at,
    day: day,
    firstName: viewer.firstName,
    districtLabel: area.districtLabel,
    regionLabel: area.regionLabel,
    waiting: waiting,
    news: avaDigestNewsRows(data.district),
    prices: prices,
    groupNames: names,
    opportunities: avaDigestOpportunityRows(data.district, data.national, persona),
    offers: offers,
    featured: featured,
    dayTip: dayTip,
    loadOther: prices.isEmpty ? null : () => _loadOther(repo, area.regionId, prices, lang),
  );
}

Future<T> _safe<T>(Future<T> Function() f, T fallback) async {
  try {
    return await f();
  } catch (e) {
    debugPrint('[AvaDigest] DIGEST_NAMES_FAILED: $e');
    return fallback;
  }
}

/// 4-бўлим: биринчи [kAvaDigestPricesCard] гуруҳ ҳужжатлари (ҳар бирига 1 get, сессияда кэш).
Future<List<({AvaDigestOtherRegion row, String regionName})>> _loadOther(
  AvaDigestRepository repo,
  String regionId,
  List<AvaDigestPrice> prices,
  String lang,
) async {
  final top = prices.take(kAvaDigestPricesCard).toList();
  final groups = await Future.wait([for (final p in top) repo.loadGroup(p.row.groupId)]);
  final names = await _safe(() => AvaDigestHub.regionNames(lang), const <String, String>{});
  final out = <({AvaDigestOtherRegion row, String regionName})>[];
  for (var i = 0; i < top.length; i++) {
    final g = groups[i];
    if (g == null) continue;
    final o = avaDigestOtherRegion(g, ownRegion: regionId, own: top[i].row);
    final n = o == null ? null : names[o.other.regionId];
    if (o != null && n != null && n.isNotEmpty) out.add((row: o, regionName: n));
  }
  return out;
}

/// Веб намунаси учун сохта маълумот (`?ava_preview=digest&day=N`) — ҳақиқий сон эмас, фақат кўриниш.
AvaDigestView avaDigestFixtureView({
  required DateTime now,
  required int day,
  required AvaDigestViewer viewer,
  required GeoArea area,
  AvaTourPersona? persona,
  List<AvaDigestOffer> offers = const [],
  AvaDayTip? dayTip,
}) {
  final personal = AvaDigestPersonal.fromMap({
    'ok': true,
    'enabled': true,
    'waiting': {
      'favoriteDrops': [
        {'collection': 'tv_shop_items', 'itemId': 'preview1', 'oldPrice': 14000, 'newPrice': 12500},
      ],
      'searches': [
        {'term': 'Cobalt', 'count': 3},
      ],
      'views': {
        'today': {'shop': 10, 'product': 14},
        'total': {'shop': 50, 'product': 78},
      },
      'parcels': [
        {'orderId': 'preview', 'role': 'sent', 'status': 'in_transit', 'from': {}, 'to': {}},
      ],
      'birthdays': [
        {'personId': 'p1', 'daysLeft': 3},
      ],
    },
  });
  final district = AvaDigestCounts.fromMap({
    'news': {'ads': 22, 'jobs': 8, 'businesses': 3, 'products': 17, 'priceDrops': 9, 'services': 5},
    'opportunities': {'jobs': 8},
  });
  final national = AvaDigestCounts.fromMap({
    'opportunities': {'factories': 12, 'wholesale': 40, 'suppliers': 6, 'transport': 15},
  });
  final index = SmPriceIndex(id: area.regionId, day: avaDigestDayKey(now), rows: [
    SmPriceRow(groupId: 'preview_rice', unit: 'kg', price: 13500, count: 9, prevPrice: 14000, districtId: area.districtId),
    const SmPriceRow(groupId: 'preview_sugar', unit: 'kg', price: 12500, count: 7, prevPrice: 13000),
    const SmPriceRow(groupId: 'preview_flour', unit: 'kg', price: 6000, count: 6, prevPrice: 6000),
  ]);
  return AvaDigestView(
    now: now,
    day: day,
    firstName: viewer.firstName,
    districtLabel: area.districtLabel,
    regionLabel: area.regionLabel,
    waiting: avaDigestWaitingRows(personal, favoriteTitle: (_, __) => 'Шакар 1 кг'),
    news: avaDigestNewsRows(district),
    prices: avaDigestRegionPrices(index, viewerDistrict: area.districtId),
    groupNames: const {'preview_rice': 'Гуруч', 'preview_sugar': 'Шакар', 'preview_flour': 'Ун'},
    opportunities: avaDigestOpportunityRows(district, national, persona),
    offers: offers,
    featured: dayTip == null ? avaDigestFeaturedOffer(offers, day) : null,
    dayTip: dayTip,
  );
}

/// Тўлиқ экран («Барчаси», робот «AVA'да мени имкониятларим» / «Ҳудудингиздаги янгиликлар» — [scrollToNews]).
/// Маълумот тайёр бўлмаса ([view] йўқ) — экран дарҳол очилади, юкланаётганда айланувчи белги (робот тугмаси
/// «жавобсиз» қолмасин).
Future<void> openAvaDigestScreen(BuildContext context, {bool scrollToNews = false, AvaDigestView? view}) async {
  final nav = Navigator.of(context);
  final data = view != null ? Future.value(view) : buildAvaDigestView(context);
  await nav.push(MaterialPageRoute<void>(
    builder: (c) => FutureBuilder<AvaDigestView>(
      future: data,
      builder: (c, snap) {
        final v = snap.data;
        if (v != null) {
          return AvaDigestScreen(
            view: v,
            scrollToNews: scrollToNews,
            onAction: (a) => unawaited(runAvaDigestAction(c, a)),
          );
        }
        if (snap.hasError) debugPrint('[AvaDigest] DIGEST_BUILD_FAILED: ${snap.error}');
        return Scaffold(
          key: const ValueKey('digest_loading'),
          appBar: AppBar(title: Text(c.tr('digest_title'))),
          body: Center(
            child: snap.hasError ? Text(c.tr('digest_empty')) : const CircularProgressIndicator(),
          ),
        );
      },
    ),
  ));
}

/// Илова очилганда (тур тугагач / биринчи очилиш навбатидан кейин): қоида бўйича карточка. [preview] — веб намуна
/// (қурилмага ёзилмайди, ҳар сафар). [onTour] — тур тугамаган бўлса карточкада [Иловани таништир]. `true` — карточка
/// кўрсатилди (шу очилишда робот саломлашиш балони чиқмайди, эга 2026-12-19).
Future<bool> maybeShowAvaDigestCard(
  BuildContext context, {
  bool preview = false,
  int? previewDay,
  VoidCallback? onTour,
  DateTime? now,
}) async {
  final at = now ?? DateTime.now();
  final viewer = AvaDigestHub.viewer?.call() ?? AvaDigestViewer.guest;
  final store = AvaDigestHub.store();
  final day = previewDay ?? await avaDigestDayOf(viewer, at, preview: preview);
  final today = avaDigestDayKey(at);
  final mode = preview
      ? (day <= kAvaDigestBigDays ? AvaDigestShow.big : AvaDigestShow.compact)
      : avaDigestShowMode(
          day: day,
          shownThisSession: AvaDigestHub.shownThisSession,
          lastCompactDay: await store.compactDay(),
          today: today,
        );
  debugPrint('[AvaDigest] open day=$day mode=${mode.name} preview=$preview');
  if (mode == AvaDigestShow.none || !context.mounted) return false;
  // Белги кўрсатишдан ОЛДИН (илова шу пайтда ёпилса ҳам қайта чиқмайди).
  AvaDigestHub.shownThisSession = true;
  if (!preview && mode == AvaDigestShow.compact) await store.markCompact(today);
  if (!context.mounted) return false;
  final view = await buildAvaDigestView(context, now: at, preview: preview, previewDay: day);
  // Ихчам «Г»да «Кун имконияти» йўқ — фақат шу қолган бўлса, бўш карточка чиқмасин.
  if (!context.mounted || !(mode == AvaDigestShow.compact ? view.hasCompact : view.hasAnything)) return false;
  final r = await showDialog<String>(
    context: context,
    barrierDismissible: true,
    // Ихчам — фонни хиралатмайди (эга 2026-12-17: «хира қилмайдиган карточка»).
    barrierColor: mode == AvaDigestShow.big ? Colors.black54 : Colors.black12,
    builder: (c) => Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: AvaDigestCard(
          view: view,
          mode: mode,
          onAction: (a) {
            Navigator.pop(c);
            unawaited(runAvaDigestAction(context, a));
          },
          onAll: () => Navigator.pop(c, 'all'),
          onClose: () => Navigator.pop(c),
          onTour: onTour == null
              ? null
              : () {
                  Navigator.pop(c);
                  onTour();
                },
        ),
      ),
    ),
  );
  if (r == 'all' && context.mounted) await openAvaDigestScreen(context, view: view);
  return true;
}
