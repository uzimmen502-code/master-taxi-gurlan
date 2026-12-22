// AI пуфакча v2 (эга 2026-12-14, 4-банд): хабарлар ФАҚАТ ҳақиқий маълумотдан — ҳар манбанинг ясовчиси, ҳимоявий
// ўқиш, тартиб a → e, кирмаган/ўчиқ модулда ҳеч нарса ўқилмаслиги; қидирув тарихи (қурилмада, 10 та, такрорсиз).
//
//   flutter test test/features/assistant/ava_bubble_messages_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules;
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart' show avaGreetingKey;
import 'package:ava_gurlan/features/home/controllers/home_search_history.dart';
import 'package:ava_gurlan/features/realty/screens/realty_alerts_screen.dart';
import 'package:ava_gurlan/features/supermarket/data/sm_lists_repository.dart' show smRemindNextAtOf;
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_price_index.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/widgets/sm_waitlist.dart' show SmWaitlistService, smWaitlistRecent;
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:ava_gurlan/repositories/realty_repository.dart' show realtyUnseenCountOf;
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';
import '../supermarket/sm_fixture.dart';

final _now = DateTime.utc(2026, 12, 14, 6); // Тошкент 11:00
const _today = '2026-12-14';
const _yesterday = '2026-12-13';

SmPriceRow _row(String g, int p, {int? p1, String u = 'kg', int n = 3, int? s, String v = ''}) =>
    SmPriceRow(groupId: g, unit: u, price: p, count: n, prevPrice: p1, sellers: s, varietyId: v);

SmPriceIndex _idx(List<SmPriceRow> rows, {String day = _today}) => SmPriceIndex(id: 'xorazm', day: day, rows: rows);

const _uzCyrl = Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl');

/// Хабар матни ҳақиқий таржима билан (uz_Cyrl).
Future<String> _text(WidgetTester t, AvaBubbleMessage m, {String lang = 'uz_Cyrl'}) async {
  late String out;
  final locale = switch (lang) {
    'uz_Latn' => uzLatnLocale,
    'ru' => const Locale('ru'),
    _ => _uzCyrl,
  };
  await t.pumpWidget(MaterialApp(
    locale: locale,
    supportedLocales: [locale],
    localizationsDelegates: [
      JsonL10nDelegate(lang),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Builder(builder: (c) {
      out = m.text(c);
      return const SizedBox();
    }),
  ));
  return out;
}

/// Сохта манбалар: ҳар чақирув ёзилади (ўқилмаслиги текширилади).
class _Src {
  _Src({
    this.signed = true,
    this.realtyOn = true,
    this.smOn = true,
    this.unseen = 2,
    this.ids = const ['o_red_cheap'],
    List<SmOffer>? offers,
    this.index,
    this.history = const ['пиёз'],
    this.remindAt,
    this.failing = const {},
  }) : offers = offers ?? [offer('o_red_cheap', price: 5000)];

  final bool signed, realtyOn, smOn;
  final int unseen;
  final List<String> ids;
  final List<SmOffer> offers;
  final SmPriceIndex? index;
  final List<String> history;
  final DateTime? remindAt;
  final Map<String, String> names = const {'xorazm': 'Хоразм'};
  final Set<String> failing;
  final calls = <String>[];

  /// Кутиш рўйхатидан олиб ташланганлар ([AvaBubbleMessageSources.forgetWaitlistId]).
  final forgotten = <String>[];

  Future<T> _c<T>(String what, T v) async {
    calls.add(what);
    if (failing.contains(what)) throw Exception('$what offline');
    return v;
  }

  AvaBubbleMessageSources get sources => AvaBubbleMessageSources(
        signedIn: () => _c('auth', signed),
        realtyOpen: () => realtyOn,
        supermarketOpen: () => smOn,
        unseenRealty: () => _c('realty', unseen),
        waitlistIds: () => _c('waitlist_ids', ids),
        forgetWaitlistId: (id) async => forgotten.add(id),
        loadOffers: (ids, tx) => _c('offers:${ids.join(',')}', offers),
        buyerRegion: () => _c('region', 'xorazm'),
        regionIndex: (r) => _c('index:$r', index),
        taxonomy: () => _c<SmTaxonomy?>('taxonomy', smTaxonomyFixture),
        regionNames: (lang) => _c('names:$lang', names),
        searchHistory: () => _c('history', history),
        basketRemindNextAt: () => _c('basket', remindAt),
        now: () => _now,
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleSession.resetForTest();
  });

  // Тур v2 9-банд (эга 2026-12-19): совуқ очилиш саломи — Тошкент вақти бўйича, исм билан / исмсиз, 2-қатор —
  // янгиликлар сони ёки «Бугун нима арзон…».
  group('совуқ очилиш саломи (AvaBubbleHello)', () {
    // Тошкент = UTC+5: қурилма вақт зонасидан қатъи назар.
    DateTime tash(int h, int m) => DateTime.utc(2026, 12, 19, 0, 0).add(Duration(hours: h - 5, minutes: m));
    test('соат чегаралари: 03:59 тун · 04:00 тонг · 10:59 тонг · 11:00 кун · 17:59 кун · 18:00 кеч · 22:59 кеч · 23:00 тун',
        () {
      expect(avaHelloKey(tash(3, 59)), 'ava_hello_night');
      expect(avaHelloKey(tash(4, 0)), 'ava_hello_morning');
      expect(avaHelloKey(tash(10, 59)), 'ava_hello_morning');
      expect(avaHelloKey(tash(11, 0)), 'ava_hello_day');
      expect(avaHelloKey(tash(17, 59)), 'ava_hello_day');
      expect(avaHelloKey(tash(18, 0)), 'ava_hello_evening');
      expect(avaHelloKey(tash(22, 59)), 'ava_hello_evening');
      expect(avaHelloKey(tash(23, 0)), 'ava_hello_night');
      expect(avaHelloKey(tash(0, 0)), 'ava_hello_night');
      // Маҳаллий вақт зонаси аралашмайди: ўша пайт бошқа шаклда ҳам ўша калит.
      expect(avaHelloKey(tash(9, 0).toLocal()), 'ava_hello_morning');
    });
    test('матн: исм билан / меҳмонда исмсиз; янгилик бор — сони, йўқ — «Бугун нима арзон…» (ҳақиқий uz_Cyrl)', () {
      final cyr = loadLang('uz_Cyrl');
      String tr(String k) => cyr[k]!;
      final namedReq = AvaHelloRequest(firstName: 'Дилноза', news: 5, at: tash(23, 30));
      final named = avaHelloText(tr, namedReq);
      expect(named.title, 'Хайрли тун, Дилноза! Уйқунгиз келмаяптими? 🙂');
      // Эга 2026-12-23: «Туманингизда {N} та янгилик бор. Кўрасизми?» — сон урғули; тугмалар фақат N > 0.
      expect(named.line2, 'Туманингизда 5 та янгилик бор. Кўрасизми?');
      expect(named.emphasis, '5');
      expect(avaHelloHasActions(namedReq), isTrue);
      final guestReq = AvaHelloRequest(firstName: ' ', news: 0, at: tash(8, 0));
      final guest = avaHelloText(tr, guestReq);
      expect(guest.title, 'Хайрли тонг!');
      expect(guest.line2, 'Бугун нима арзонлигини кўрасизми?', reason: 'N = 0 — савол матни чиқмайди');
      expect(guest.emphasis, isEmpty);
      expect(avaHelloHasActions(guestReq), isFalse);
      // Шу куни қайта очилиш (эга 2026-12-23): битта қатор; «Сиз йўқлигингизда» — тугмали, қисқа ибора — тугмасиз.
      final since = AvaHelloRequest(firstName: 'Ali', news: 7, at: tash(12, 0), kind: AvaHelloKind.since, since: 2);
      expect(avaHelloText(tr, since).title, 'Сиз йўқлигингизда 2 та янгилик бор');
      expect(avaHelloText(tr, since).line2, isEmpty);
      expect(avaHelloHasActions(since), isTrue);
      final again = AvaHelloRequest(firstName: 'Ali', news: 7, at: tash(12, 0), kind: AvaHelloKind.again);
      expect(avaHelloText(tr, again).title, 'Яна кўришганимиздан хурсандман! 👋');
      expect(avaHelloHasActions(again), isFalse);
      expect(avaHelloText(tr, AvaHelloRequest(firstName: 'Ali', news: 0, at: tash(12, 0))).title, 'Хайрли кун, Ali!');
      expect(avaHelloText(tr, AvaHelloRequest(firstName: '', news: 1, at: tash(19, 0))).title, 'Хайрли кеч!');
      for (final l in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = loadLang(l);
        for (final k in ['morning', 'day', 'evening', 'night']) {
          expect(m['ava_hello_$k'], contains('{name}'), reason: '$l $k');
          expect(m['ava_hello_${k}_guest']?.trim(), isNotEmpty, reason: '$l $k guest');
          expect(m['ava_hello_${k}_guest'], isNot(contains('{name}')), reason: '$l $k guest');
        }
        expect(m['ava_hello_news_q'], contains('{n}'), reason: l);
        expect(m['ava_hello_view']?.trim(), isNotEmpty, reason: l);
        expect(m['ava_hello_later']?.trim(), isNotEmpty, reason: l);
        expect(m['ava_hello_since'], contains('{n}'), reason: l);
        expect(m['ava_hello_again']?.trim(), isNotEmpty, reason: l);
        expect(m['ava_hello_cheap']?.trim(), isNotEmpty, reason: l);
        expect(m.containsKey('ava_hello_help'), isFalse, reason: '$l: «Бошқа ёрдам» саломдан олинди');
      }
    });

    // Эга 2026-12-23: шу куни қайта очилганда тўлиқ салом такрорланмайди (Тошкент санаси, қурилмадаги ёзув).
    group('avaHelloPlan', () {
      test('кунинг биринчи очилиши (ёзув йўқ) — тўлиқ салом', () {
        final p = avaHelloPlan(today: '2026-12-23', newsNow: 5);
        expect(p.kind, AvaHelloKind.full);
        expect(p.since, 0);
      });
      test('шу кун, янги янгилик йўқ (тенг ёки камайган) — қисқа ибора', () {
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 5, lastDay: '2026-12-23', lastSeenNews: 5).kind,
            AvaHelloKind.again);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 3, lastDay: '2026-12-23', lastSeenNews: 5).kind,
            AvaHelloKind.again);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 0, lastDay: '2026-12-23', lastSeenNews: 0).kind,
            AvaHelloKind.again);
      });
      test('шу кун, янги янгилик бор — «Сиз йўқлигингизда {фарқ}»', () {
        final p = avaHelloPlan(today: '2026-12-23', newsNow: 7, lastDay: '2026-12-23', lastSeenNews: 5);
        expect(p.kind, AvaHelloKind.since);
        expect(p.since, 2);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 1, lastDay: '2026-12-23', lastSeenNews: 0).since, 1);
      });
      test('кун алмашди — яна тўлиқ салом', () {
        final p = avaHelloPlan(today: '2026-12-24', newsNow: 9, lastDay: '2026-12-23', lastSeenNews: 2);
        expect(p.kind, AvaHelloKind.full);
      });
      test('бузуқ ёзув: кун бузуқ — тўлиқ; кун шу, сон бузуқ/йўқ — қисқа ибора (сон ўйлаб топилмайди)', () {
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 4, lastDay: 20261223, lastSeenNews: 1).kind, AvaHelloKind.full);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 4, lastDay: 'x', lastSeenNews: 1).kind, AvaHelloKind.full);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 4, lastDay: '2026-12-23').kind, AvaHelloKind.again);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 4, lastDay: '2026-12-23', lastSeenNews: '2').kind,
            AvaHelloKind.again);
        expect(avaHelloPlan(today: '2026-12-23', newsNow: 4, lastDay: '2026-12-23', lastSeenNews: -3).kind,
            AvaHelloKind.again);
      });
      test('AvaHelloStore: биринчи — тўлиқ, қайта — қисқа, қўшилса — фарқ; эртасига — тўлиқ; бузуқ prefs — тўлиқ', () async {
        SharedPreferences.setMockInitialValues({});
        const s = AvaHelloStore();
        // Тошкент 2026-12-23 10:00 = 05:00 UTC; 23:30 Тошкент = 18:30 UTC (ўша сана).
        final d1 = DateTime.utc(2026, 12, 23, 5);
        expect((await s.planAndRecord(newsNow: 3, now: d1)).kind, AvaHelloKind.full);
        expect((await s.planAndRecord(newsNow: 3, now: d1.add(const Duration(hours: 1)))).kind, AvaHelloKind.again);
        final p = await s.planAndRecord(newsNow: 6, now: DateTime.utc(2026, 12, 23, 18, 30));
        expect((p.kind, p.since), (AvaHelloKind.since, 3));
        expect((await s.planAndRecord(newsNow: 6, now: DateTime.utc(2026, 12, 23, 18, 40))).kind, AvaHelloKind.again);
        // 19:05 UTC = Тошкент 00:05 эртаси кун.
        expect((await s.planAndRecord(newsNow: 6, now: DateTime.utc(2026, 12, 23, 19, 5))).kind, AvaHelloKind.full);
        SharedPreferences.setMockInitialValues({AvaHelloStore.kPrefDay: 7, AvaHelloStore.kPrefNews: 'bad'});
        expect((await s.planAndRecord(newsNow: 2, now: d1)).kind, AvaHelloKind.full);
        expect((await s.planAndRecord(newsNow: 2, now: d1)).kind, AvaHelloKind.again, reason: 'ёзув тикланди');
      });
    });
    test('сўров бир марта олинади; эскирган (> 60 с) — ташланади', () {
      AvaBubbleHello.resetForTest();
      final at = DateTime(2026, 12, 19, 9);
      AvaBubbleHello.request(firstName: 'A', news: 2, now: at);
      expect(AvaBubbleHello.take(at.add(const Duration(seconds: 5)))?.news, 2);
      expect(AvaBubbleHello.take(at), isNull, reason: 'бир марта');
      AvaBubbleHello.request(firstName: 'A', news: 2, now: at);
      expect(AvaBubbleHello.take(at.add(AvaBubbleHello.ttl + const Duration(seconds: 1))), isNull);
      expect(AvaBubbleHello.pending.value, isNull);
    });
  });

  group('қидирув тарихи (фақат қурилмада)', () {
    test('янгиси биринчи; такрор (катта-кичик, кирилл/лотин, oʻ/ö) — битта; 10 тагача; қисқаси ёзилмайди', () {
      var l = <String>[];
      l = HomeSearchHistory.push(l, '  Пиёз  ');
      l = HomeSearchHistory.push(l, 'картошка');
      l = HomeSearchHistory.push(l, 'PIYOZ');
      expect(l, ['PIYOZ', 'картошка'], reason: '«пиёз» = «PIYOZ» (лотин) — аввалгиси олиб ташланади');
      l = HomeSearchHistory.push(l, 'g‘alla');
      l = HomeSearchHistory.push(l, "g'alla");
      expect(l.first, "g'alla");
      expect(l.where((s) => HomeSearchHistory.normalize(s) == HomeSearchHistory.normalize('ғалла')), hasLength(1));
      l = HomeSearchHistory.push(l, 'a');
      expect(l, hasLength(3), reason: '1 белгили сўров ёзилмайди');
      for (var i = 0; i < 15; i++) {
        l = HomeSearchHistory.push(l, 'сўров $i');
      }
      expect(l, hasLength(HomeSearchHistory.kMax));
      expect(l.first, 'сўров 14');
      expect(l.last, 'сўров 5');
    });

    test('оралиқлар битта, узуни қирқилади', () {
      expect(HomeSearchHistory.clean('  гуруч    лазер  '), 'гуруч лазер');
      expect(HomeSearchHistory.clean('x' * 100), hasLength(HomeSearchHistory.kMaxLength));
    });

    test('бузуқ сақланган қиймат — тозаланади (тур, такрор, бўш)', () {
      expect(HomeSearchHistory.parse(null), isEmpty);
      expect(HomeSearchHistory.parse('пиёз'), isEmpty);
      expect(HomeSearchHistory.parse(['пиёз', 7, 'ПИЁЗ', ' ', 'сут']), ['пиёз', 'сут']);
    });

    test('ёзиш / ўқиш / тозалаш — SharedPreferences', () async {
      final h = HomeSearchHistory();
      await h.record('Пиёз');
      await h.record('сут');
      await h.record('пиёз');
      expect(await h.load(), ['пиёз', 'сут']);
      final p = await SharedPreferences.getInstance();
      expect(p.getStringList(HomeSearchHistory.kPrefKey), ['пиёз', 'сут']);
      await h.clear();
      expect(await h.load(), isEmpty);
    });
  });

  group('манба ўқувчилари (ҳимоявий)', () {
    test('realty: агрегат сони null/манфий — 0', () {
      expect(realtyUnseenCountOf(null), 0);
      expect(realtyUnseenCountOf(-3), 0);
      expect(realtyUnseenCountOf(4), 4);
    });

    test('сават: remindNextAt — фақат Timestamp', () {
      expect(smRemindNextAtOf(null), isNull);
      expect(smRemindNextAtOf({}), isNull);
      expect(smRemindNextAtOf({'remindNextAt': 1765700000000}), isNull);
      expect(smRemindNextAtOf({'remindNextAt': '2026-12-14'}), isNull);
      final at = DateTime.utc(2026, 12, 14, 5);
      expect(smRemindNextAtOf({'remindNextAt': Timestamp.fromDate(at)})!.toUtc(), at);
    });

    test('кутиш рўйхати: охирги 10 та, янгиси биринчи, бўш/такрор ташланади', () {
      expect(smWaitlistRecent(null), isEmpty);
      expect(smWaitlistRecent(['a', ' ', 'b', 'a', 'c']), ['c', 'a', 'b']);
      expect(smWaitlistRecent([for (var i = 0; i < 30; i++) 'p$i']), [for (var i = 29; i >= 20; i--) 'p$i']);
    });
  });

  group('хабар ясовчилари', () {
    testWidgets('a) уй: 0 — йўқ; бор — сони билан, «Мос эълонлар»га', (t) async {
      expect(avaRealtyMessage(0), isNull);
      expect(avaRealtyMessage(-1), isNull);
      final m = avaRealtyMessage(3)!;
      expect((m.kind, m.target), (AvaBubbleMessageKind.realty, AvaBubbleMessageTarget.realtyMatches));
      expect(await _text(t, m), 'Талабингизга мос 3 та уй топилди');
    });

    testWidgets('b) кутилган маҳсулот: фақат ҳозир сотувда, ўз вилоятида; тартиб — янгиси биринчи', (t) async {
      final offers = [
        offer('back', price: 5000),
        offer('still_out', status: 'out_of_stock'),
        offer('no_stock', stock: 0),
        SmOffer.fromMap('sample', {'smGroupId': 'onion', 'price': 100, 'smSample': true, 'stock': 10, 'smStatus': 'active'}),
        SmOffer.fromMap('other_region',
            {'smGroupId': 'onion', 'price': 100, 'stock': 10, 'smStatus': 'active', 'smRegionId': 'tashkent', 'name': 'X'}),
        SmOffer.fromMap('unknown_group', {'smGroupId': 'nope', 'price': 100, 'stock': 10, 'smStatus': 'active', 'name': 'Y'}),
        offer('back2', group: 'potato', variety: '', varietyNames: const {}, step: 1, price: 6000),
      ];
      final ids = ['back2', 'still_out', 'no_stock', 'sample', 'other_region', 'unknown_group', 'back', 'missing'];
      final list = avaWaitlistMessages(ids, offers, smTaxonomyFixture, buyerRegion: 'xorazm');
      expect(list.map((m) => m.id), ['waitlist:back2', 'waitlist:back']);
      expect(list.first.targetId, 'potato');
      expect(await _text(t, list.last), 'Сиз кутган «Қизил пиёз» яна сотувда', reason: 'нав номи (таклиф экранидагидек)');
      expect(await _text(t, list.first), 'Сиз кутган «Offer back2» яна сотувда', reason: 'навсиз — таклиф номи');
      expect(avaWaitlistMessages(ids, const [], smTaxonomyFixture), isEmpty);
    });

    testWidgets('c) арзонлашди: энг кўпи; маълумоти кам ва номсиз гуруҳ йўқ; эски индекс — йўқ; кечаги — «кеча»',
        (t) async {
      final idx = _idx([
        _row('potato', 4000, p1: 4100),
        _row('onion', 3200, p1: 3636),
        _row('empty', 800, p1: 1000, n: 1),
        _row('ghost', 100, p1: 1000),
        _row('milk', 9000, p1: 12000, s: 1),
      ]);
      final m = avaPriceDropMessage(idx, smTaxonomyFixture, _now)!;
      expect((m.id, m.targetId), ('drop:onion:$_today', 'onion'));
      expect(await _text(t, m), 'Пиёз бугун 11% арзонлашди — 3 200 сўм/кг');
      expect(await _text(t, m, lang: 'ru'), 'Пиёз-ru: сегодня дешевле на 11% — 3 200 сўм/кг');
      final y = avaPriceDropMessage(_idx(idx.rows, day: _yesterday), smTaxonomyFixture, _now)!;
      expect(await _text(t, y), 'Пиёз кеча 11% арзонлашди — 3 200 сўм/кг');
      expect(avaPriceDropMessage(_idx(idx.rows, day: '2026-12-10'), smTaxonomyFixture, _now), isNull, reason: 'эски');
      expect(avaPriceDropMessage(_idx([_row('onion', 3200, p1: 3200)]), smTaxonomyFixture, _now), isNull);
      expect(avaPriceDropMessage(idx, null, _now), isNull, reason: 'номлар йўқ — хом id чиқмайди');
      expect(avaPriceDropMessage(null, smTaxonomyFixture, _now), isNull);
    });

    test('d) сўров ва ном мослиги: тенг, бўлаги (≥3), сўровдаги бутун сўз', () {
      String n(String s) => HomeSearchHistory.normalize(s);
      expect(avaQueryMatchesName(n('Пиёз'), n('пиёз')), isTrue);
      expect(avaQueryMatchesName(n('piyoz'), n('пиёз')), isTrue, reason: 'лотин сўров — кирилл ном');
      expect(avaQueryMatchesName(n('карт'), n('Картошка')), isTrue);
      expect(avaQueryMatchesName(n('арзон пиёз'), n('Пиёз')), isTrue);
      expect(avaQueryMatchesName(n('ка'), n('Картошка')), isFalse, reason: '2 белгили бўлак — йўқ');
      expect(avaQueryMatchesName(n('пиёзли сомса'), n('Пиёз')), isFalse, reason: 'сўз бўлаги эмас');
      expect(avaQueryMatchesName(n('телефон'), n('Пиёз')), isFalse);
    });

    testWidgets('d) қидирув: янги сўров олдин, аниқ мослик, маълумоти кам — йўқ; вилоят номи йўқ — хабар йўқ',
        (t) async {
      final idx = _idx([
        _row('onion', 3200),
        _row('potato', 4000, n: 1),
        _row('milk', 9000, u: 'pack'),
      ]);
      expect(avaSearchMatch(['картош', 'телефон'], idx, smTaxonomyFixture, _now), isNull,
          reason: 'картошка — маълумот кам');
      final match = avaSearchMatch(['телефон', 'PIYOZ', 'сут'], idx, smTaxonomyFixture, _now)!;
      expect((match.query, match.row.groupId), ('PIYOZ', 'onion'));
      expect(avaSearchMatchMessage(match, regionName: ' '), isNull);
      final m = avaSearchMatchMessage(match, regionName: 'Хоразм')!;
      expect((m.target, m.targetId), (AvaBubbleMessageTarget.smGroup, 'onion'));
      expect(await _text(t, m), 'Сиз қидирган «PIYOZ» — Хоразмда энг арзони 3 200 сўм/кг');
      // Нарх — formatMoney (мавжуд, нарх воситаларидагидек: «сўм» белгиси ҳамма тилда), бирлик — тилда.
      expect(await _text(t, m, lang: 'uz_Latn'), 'Siz qidirgan «PIYOZ» — Хоразмda eng arzoni 3 200 сўм/kg');
      expect(avaSearchMatch(['пиёз'], _idx(idx.rows, day: '2026-12-01'), smTaxonomyFixture, _now), isNull);
      expect(avaSearchMatch(const [], idx, smTaxonomyFixture, _now), isNull);
    });

    testWidgets('e) сават: вақти келмаган — йўқ; келган — «Ҳафталик саватни тўлдириш вақти»', (t) async {
      expect(avaBasketMessage(null, _now), isNull);
      expect(avaBasketMessage(_now.add(const Duration(minutes: 1)), _now), isNull);
      final m = avaBasketMessage(_now.subtract(const Duration(minutes: 5)), _now)!;
      expect((m.target, m.targetId), (AvaBubbleMessageTarget.smBasket, 'weekly_basket'));
      expect(await _text(t, m), 'Ҳафталик саватни тўлдириш вақти');
    });

    test('салом: экранга мос; белгисиз — «Нима ёрдам керак?»', () {
      expect(avaGreetingKey(AvaBubbleModules.home), 'ava_greet_home');
      expect(avaGreetingKey(AvaBubbleModules.supermarket), 'ava_greet_supermarket');
      expect(avaGreetingKey(AvaBubbleModules.markets), 'ava_greet_markets');
      expect(avaGreetingKey(AvaBubbleModules.taxi), 'ava_greet_taxi');
      expect(avaGreetingKey(AvaBubbleModules.wallet), 'ava_greet_wallet');
      expect(avaGreetingKey(null), 'ava_greet_default');
    });
  });

  group('манбалар (AvaBubbleMessageSources.load)', () {
    test('тартиб a → e; ҳаммаси ҳақиқий маълумотдан', () async {
      final s = _Src(
        index: _idx([_row('onion', 3200, p1: 3636), _row('potato', 4000)]),
        history: const ['картошка'],
        remindAt: _now.subtract(const Duration(minutes: 1)),
      );
      final list = await s.sources.load('uz_Cyrl');
      expect(list.map((m) => m.kind), [
        AvaBubbleMessageKind.realty,
        AvaBubbleMessageKind.waitlist,
        AvaBubbleMessageKind.priceDrop,
        AvaBubbleMessageKind.searchMatch,
        AvaBubbleMessageKind.basket,
      ]);
      expect(s.calls.where((c) => c == 'index:xorazm'), hasLength(1), reason: 'индекс БИР марта');
      expect(s.calls.where((c) => c == 'taxonomy'), hasLength(1), reason: 'таксономия БИР марта');
    });

    test('маълумот йўқ — хабар йўқ (бўш манбалар)', () async {
      final s = _Src(unseen: 0, ids: const [], index: null, history: const [], remindAt: null);
      expect(await s.sources.load('uz_Cyrl'), isEmpty);
      expect(s.calls, isNot(contains('taxonomy')), reason: 'номлар керак эмас — ўқилмайди');
      expect(s.calls.where((c) => c.startsWith('names')), isEmpty);
    });

    test('кирмаган — ҲЕЧ НАРСА ўқилмайди', () async {
      final s = _Src(signed: false);
      expect(await s.sources.load('uz_Cyrl'), isEmpty);
      expect(s.calls, ['auth']);
    });

    test('модуллар ёпиқ — уй ва Супермаркет манбалари ўқилмайди', () async {
      final s = _Src(realtyOn: false, smOn: false, index: _idx([_row('onion', 3200, p1: 3636)]));
      expect(await s.sources.load('uz_Cyrl'), isEmpty);
      expect(s.calls, ['auth']);
    });

    test('бир манба хатоси — бошқалари чиқади (пуфакча тўхтамайди)', () async {
      final s = _Src(
        index: _idx([_row('onion', 3200, p1: 3636)]),
        history: const [],
        failing: {'realty', 'waitlist_ids', 'basket'},
      );
      final list = await s.sources.load('uz_Cyrl');
      expect(list.map((m) => m.kind), [AvaBubbleMessageKind.priceDrop]);
    });

    test('осилиб қолган манба — вақт чегараси, бошқалари чиқади', () async {
      final hang = Completer<int>();
      final base = _Src(index: _idx([_row('onion', 3200, p1: 3636)]), history: const [], ids: const []);
      final src = AvaBubbleMessageSources(
        signedIn: base.sources.signedIn,
        realtyOpen: () => true,
        supermarketOpen: () => true,
        unseenRealty: () => hang.future,
        waitlistIds: base.sources.waitlistIds,
        forgetWaitlistId: base.sources.forgetWaitlistId,
        loadOffers: base.sources.loadOffers,
        buyerRegion: base.sources.buyerRegion,
        regionIndex: base.sources.regionIndex,
        taxonomy: base.sources.taxonomy,
        regionNames: base.sources.regionNames,
        searchHistory: base.sources.searchHistory,
        basketRemindNextAt: base.sources.basketRemindNextAt,
        now: () => _now,
        timeout: const Duration(milliseconds: 50),
      );
      final list = await src.load('uz_Cyrl');
      expect(list.map((m) => m.kind), [AvaBubbleMessageKind.priceDrop]);
    });

    test('кутиш рўйхати: энг кўпи 10 та ўқилади', () async {
      final s = _Src(ids: [for (var i = 0; i < 25; i++) 'p$i'], offers: const []);
      await s.sources.load('uz_Cyrl');
      final read = s.calls.firstWhere((c) => c.startsWith('offers:'));
      expect(read.substring(7).split(','), hasLength(kAvaWaitlistMax));
    });
  });

  group('кутилган маҳсулот: босилгани қайта эълон қилинмайди (эга 2026-12-14, #3)', () {
    test('ясовчи: хабарда шу маҳсулот id си билан onActed; forget йўқ — onActed йўқ; бошқа турларда йўқ', () async {
      final forgotten = <String>[];
      final offers = [offer('back', price: 5000), offer('back2', price: 6000)];
      final list = avaWaitlistMessages(['back2', 'back'], offers, smTaxonomyFixture,
          buyerRegion: 'xorazm', forget: (id) async => forgotten.add(id));
      expect(list.map((m) => m.id), ['waitlist:back2', 'waitlist:back']);
      expect(forgotten, isEmpty, reason: 'ясашда ҳеч нарса ўчмайди — фақат босилганда');
      await list.last.onActed!();
      expect(forgotten, ['back']);
      expect(avaWaitlistMessages(['back'], offers, smTaxonomyFixture).single.onActed, isNull);
      expect(avaRealtyMessage(2)!.onActed, isNull);
      expect(avaBasketMessage(_now, _now)!.onActed, isNull);
    });

    test('манбалар: waitlist хабарининг onActed — forgetWaitlistId (шу маҳсулот)', () async {
      final s = _Src(unseen: 0, history: const []);
      final list = await s.sources.load('uz_Cyrl');
      final m = list.singleWhere((m) => m.kind == AvaBubbleMessageKind.waitlist);
      expect(s.forgotten, isEmpty);
      await m.onActed!();
      expect(s.forgotten, ['o_red_cheap']);
    });

    test('қурилмадаги рўйхат: босилган маҳсулот ўчади — кейинги очилишда йўқ; босилмагани қолади (қайта чиқади)',
        () async {
      SharedPreferences.setMockInitialValues({
        'sm_waitlist_ids': ['p_old', 'p_new'],
      });
      final svc = SmWaitlistService();
      final base = _Src(
        unseen: 0,
        realtyOn: false,
        history: const [],
        offers: [offer('p_old', price: 5000), offer('p_new', price: 6000)],
      ).sources;
      final src = AvaBubbleMessageSources(
        signedIn: base.signedIn,
        realtyOpen: base.realtyOpen,
        supermarketOpen: base.supermarketOpen,
        unseenRealty: base.unseenRealty,
        waitlistIds: () => svc.recent(limit: kAvaWaitlistMax),
        forgetWaitlistId: svc.remove,
        loadOffers: base.loadOffers,
        buyerRegion: base.buyerRegion,
        regionIndex: base.regionIndex,
        taxonomy: base.taxonomy,
        regionNames: base.regionNames,
        searchHistory: base.searchHistory,
        basketRemindNextAt: base.basketRemindNextAt,
        now: () => _now,
      );
      final first = await src.load('uz_Cyrl');
      expect(first.map((m) => m.id), ['waitlist:p_new', 'waitlist:p_old']);
      // Фақат «p_new» босилди.
      await first.first.onActed!();
      expect((await SharedPreferences.getInstance()).getStringList('sm_waitlist_ids'), ['p_old']);
      // Кейинги очилиш (янги жараён — сессия хотираси бўш): босилгани йўқ, босилмагани — бор.
      AvaBubbleSession.resetForTest();
      expect((await src.load('uz_Cyrl')).map((m) => m.id), ['waitlist:p_old']);
      AvaBubbleSession.resetForTest();
      expect((await src.load('uz_Cyrl')).map((m) => m.id), ['waitlist:p_old'], reason: 'босилмагани такрорланади');
    });
  });

  group('хабар амали (avaRunBubbleMessage)', () {
    tearDown(ServiceConfigHolder.resetForTest);

    testWidgets('Супермаркет гуруҳи — мавжуд очувчи орқали; модул ёпиқ — ҳеч нарса', (t) async {
      final key = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(navigatorKey: key, home: const SizedBox()));
      final m = avaPriceDropMessage(_idx([_row('onion', 3200, p1: 3636)]), smTaxonomyFixture, _now)!;
      final opened = <String>[];
      ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'supermarket': ModuleStatus.enabled}));
      await avaRunBubbleMessage(key.currentState!, m, openGroup: (id) async => opened.add(id));
      expect(opened, ['onion']);
      ServiceConfigHolder.setForTest(
          enforce: true, defaults: const ServiceModuleConfig({'supermarket': ModuleStatus.hidden}));
      await avaRunBubbleMessage(key.currentState!, m, openGroup: (id) async => opened.add(id));
      expect(opened, ['onion']);
      ServiceConfigHolder.setForTest(enforce: true, defaults: const ServiceModuleConfig({'realty': ModuleStatus.hidden}));
      await avaRunBubbleMessage(key.currentState!, avaRealtyMessage(1)!);
      await t.pump();
      expect(find.byType(RealtyAlertsScreen), findsNothing, reason: 'Кўчмас мулк ёпиқ — экран очилмайди');
      expect(key.currentState!.canPop(), isFalse);
    });
  });

  test('янги матнлар 3 тилда, бир хил ўринбосарлар билан', () {
    Map<String, dynamic> lang(String l) => jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final langs = {for (final l in const ['uz_Cyrl', 'uz_Latn', 'ru']) l: lang(l)};
    const keys = [
      'ava_msg_realty', 'ava_msg_waitlist', 'ava_msg_drop', 'ava_msg_drop_yesterday', 'ava_msg_search', //
      'ava_msg_basket', 'ava_msg_view', 'ava_greet_home', 'ava_greet_supermarket', 'ava_greet_markets',
      'ava_greet_taxi', 'ava_greet_wallet', 'ava_greet_default', 'ava_search_history_clear',
      'ava_search_history_clear_sub', 'ava_search_history_cleared',
    ];
    Set<String> ph(String s) => {for (final m in RegExp(r'\{(\w+)\}').allMatches(s)) m.group(1)!};
    for (final k in keys) {
      final cyrl = langs['uz_Cyrl']![k] as String?;
      expect(cyrl?.trim().isNotEmpty, isTrue, reason: 'uz_Cyrl $k');
      for (final l in const ['uz_Latn', 'ru']) {
        final v = langs[l]![k] as String?;
        expect(v?.trim().isNotEmpty, isTrue, reason: '$l $k');
        expect(ph(v!), ph(cyrl!), reason: '$l $k ўринбосарлари');
      }
      // uz_Latn — репо алифбоси (ö ğ ş ç; sm_units_test қоидаси), эски o' g' sh ch эмас.
      expect(RegExp(r"o'|g'|sh|ch", caseSensitive: false).hasMatch(langs['uz_Latn']![k] as String), isFalse, reason: k);
    }
  });
}
