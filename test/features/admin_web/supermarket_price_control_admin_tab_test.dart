// «Нарх назорати» (эга 2026-12-14, макет тасдиқланган): шубҳали арзон нархлар рўйхати (кўриниш/сонлар, қатор матни,
// белгилар, «Нарх тўғри» / «Таклифни яшириш» тасдиқ → сервер → янгилаш, хато кодлари, тарих) ва созламалар (юклаш,
// чегара текшируви, фақат ўзгарган калитлар, changed:false, INVALID_SETTINGS). Сервер — фейк (AdminSupermarketService).
//
// Экран суратлари (ихтиёрий): `$env:AVA_SCREENS='1'; flutter test test/features/admin_web/supermarket_price_control_admin_tab_test.dart`
// → build/screens_price_control/*.png (бошқа папка — `AVA_SCREENS_DIR`). Оддий прогонда ўтказиб юборилади.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/formatters.dart' show formatMoney;
import 'package:ava_gurlan/features/admin_web/screens/supermarket_price_control_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _shots = Platform.environment['AVA_SCREENS'] == '1';
final _shotsDir = Platform.environment['AVA_SCREENS_DIR'] ?? 'build/screens_price_control';

Finder _k(String k) => find.byKey(ValueKey(k));

Map<String, String> _n3(String s) => {'uz_Cyrl': s, 'uz_Latn': '$s-lat', 'ru': '$s-ru'};

Map<String, dynamic> _txRaw() => {
      'version': 5,
      'categories': [
        {
          'id': 'grains',
          'order': 1,
          'icon': 'grains',
          'names': _n3('Ёрмалар'),
          'groups': [
            {
              'id': 'rice', 'order': 1, 'names': _n3('Гуруч'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': [],
              'varieties': [{'id': 'lazer', 'names': _n3('Лазер')}],
            },
            {'id': 'buckwheat', 'order': 2, 'names': _n3('Гречка'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': []},
          ],
        },
        {
          'id': 'vegetables',
          'order': 2,
          'icon': 'vegetables',
          'names': _n3('Сабзавотлар'),
          'groups': [
            {'id': 'onion', 'order': 1, 'names': _n3('Пиёз'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': []},
          ],
        },
      ],
    };

Map<String, dynamic> _p1() => {
      'productId': 'p1', 'groupId': 'rice', 'varietyId': 'lazer', 'regionId': 'xorazm', 'unit': 'kg', 'price': 9000,
      'offerPrice': 9000, 'medianX2': 37000, 'pct': 51, 'basis': 'variety', 'sellers': 4, 'offers': 6, 'outlierPct': 50,
      'status': 'open', 'active': true, 'firstDay': '2026-12-12', 'episodeDay': '2026-12-12', 'lastDay': '2026-12-14',
      'clearedDay': null, 'clearReason': null, 'reviewedBy': null, 'reviewedAtMs': null,
      'history': [
        {'day': '2026-12-12', 'event': 'flagged', 'price': 9000},
        {'day': '2026-12-13', 'event': 'reviewed', 'decision': 'ok', 'by': 'admin1'},
        {'day': '2026-12-14', 'event': 'price_changed', 'price': 8500, 'prevStatus': 'ok', 'prevBy': 'admin1', 'prevAt': 1},
      ],
      'name': 'Гуруч Лазер', 'partnerOffer': true, 'sellerName': 'Олтин Шоли', 'offerStatus': 'active', 'moderation': 'approved',
      'priceHold': false, 'productExists': true,
    };

Map<String, dynamic> _p2() => {
      'productId': 'p2', 'groupId': 'onion', 'varietyId': '', 'regionId': 'xorazm', 'unit': 'kg', 'offerPrice': 1500,
      'medianX2': 8001, 'pct': 62.5, 'basis': 'group', 'sellers': 2, 'status': 'open', 'active': true, 'firstDay': '2026-12-14',
      'history': [], 'name': '', 'partnerOffer': false, 'sellerName': '', 'priceHold': false, 'productExists': true,
    };

class _Fake extends AdminSupermarketService {
  final listCalls = <(String, int)>[];
  final reviews = <(String, String)>[];
  final sets = <Map<String, dynamic>>[];
  Object? reviewError;
  Object? setError;
  Map<String, dynamic> reviewResult = {'ok': true, 'changed': true, 'status': 'ok'};
  Map<String, dynamic>? setResult;
  Map<String, int> counts = {'open': 3, 'reviewed': 1, 'closed': 1};
  Map<String, List<Object?>> flags = {
    'open': [
      _p1(),
      _p2(),
      // Бузуқ майдонлар — йиқилмайди; нотўғри ёзув (Map эмас / id йўқ) ташланади.
      {'productId': 'p9', 'offerPrice': 'abc', 'medianX2': null, 'pct': 'x', 'history': 'bad', 'sellers': 2.5},
      'junk',
      {'name': 'idsiz'},
    ],
    'reviewed': [
      {
        ..._p1(), 'productId': 'p3', 'name': 'Гуруч Девзира', 'varietyId': 'devzira', 'status': 'hidden', 'priceHold': true,
        'reviewedAtMs': DateTime.utc(2026, 12, 13, 20).millisecondsSinceEpoch, // Тошкентда 14.12 01:00
      },
    ],
    'closed': [
      {
        ..._p1(), 'productId': 'p4', 'name': 'Гречка', 'groupId': 'buckwheat', 'varietyId': '', 'active': false,
        'clearedDay': '2026-12-10', 'clearReason': 'excluded',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>?> loadTaxonomyRaw() async => _txRaw();

  @override
  Future<Map<String, String>> loadRegionNames() async => {'xorazm': 'Хоразм вилояти'};

  @override
  Future<Map<String, dynamic>> listSmPriceFlags({required String view, int limit = 100}) async {
    listCalls.add((view, limit));
    return {'ok': true, 'view': view, 'counts': counts, 'flags': flags[view] ?? const []};
  }

  @override
  Future<Map<String, dynamic>> reviewSmPriceFlag(String productId, String decision) async {
    if (reviewError != null) throw reviewError!;
    reviews.add((productId, decision));
    return reviewResult;
  }

  Map<String, dynamic> settings = {
    'enabled': true, 'outlierPct': 50, 'lowDataBelow': 2, 'historyDays': 30, 'minSellers': 2, 'varietyMinOffers': 3,
    'excludeGroupIds': ['buckwheat', 'rice'],
  };

  List<Object?> problems = const [];

  @override
  Future<Map<String, dynamic>> getSmPriceIndexSettings() async => {
        'ok': true,
        'settings': settings,
        'problems': problems,
        'defaults': {'enabled': true, 'outlierPct': 50, 'lowDataBelow': 2, 'historyDays': 30, 'minSellers': 2, 'varietyMinOffers': 3, 'excludeGroupIds': []},
        'raw': true,
      };

  @override
  Future<Map<String, dynamic>> setSmPriceIndexSettings(Map<String, dynamic> s) async {
    if (setError != null) throw setError!;
    sets.add(s);
    return setResult ?? {'ok': true, 'changed': true, 'settings': {...settings, ...s}};
  }
}

Future<_Fake> _open(WidgetTester t, [_Fake? fake]) async {
  await t.binding.setSurfaceSize(const Size(1300, 2600));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final f = fake ?? _Fake();
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SmPriceControlAdminTab(service: f))));
  await t.pumpAndSettle();
  return f;
}

String _text(WidgetTester t, String key) => t.widget<Text>(_k(key)).data!;

void main() {
  group('соф ёрдамчилар', () {
    test('сана, фоиз, тарих ва ёпилиш матнлари', () {
      expect(smPriceDayText('2026-12-05'), '05.12');
      expect(smPriceDayText('2026-12-05', withYear: true), '05.12.2026');
      expect(smPriceDayText('бузуқ'), 'бузуқ');
      expect(smPricePctText(51), '51');
      expect(smPricePctText(62.5), '62', reason: 'сервер каби пастга (floor) — ошириб кўрсатмайди');
      expect(smPricePctText(40.0), '40');
      SmPriceFlagEvent e(String ev, {String reason = '', String decision = ''}) =>
          SmPriceFlagEvent(day: '2026-12-01', event: ev, reason: reason, decision: decision);
      expect(smPriceEventText(e('flagged')), 'Шубҳали деб белгиланди');
      expect(smPriceEventText(e('cleared', reason: 'normal')), 'Ёпилди: нарх меъёрга келди');
      expect(smPriceEventText(e('cleared', reason: 'gone')), 'Ёпилди: таклиф ўчирилди');
      expect(smPriceEventText(e('cleared', reason: 'excluded')), 'Ёпилди: гуруҳ рўйхатдан чиқарилди');
      expect(smPriceEventText(e('cleared')), 'Ёпилди');
      expect(smPriceEventText(e('reflagged')), 'Яна шубҳали');
      expect(smPriceEventText(e('price_changed')), 'Нарх ўзгарди');
      expect(smPriceEventText(e('reviewed', decision: 'ok')), 'Админ: нарх тўғри');
      expect(smPriceEventText(e('reviewed', decision: 'hide')), 'Админ: яширилди');
      expect(smPriceEventText(e('future_event')), 'future_event', reason: 'номаълум — хом');
    });

    // Медиана ва фоиз солиштириш бирлиги нархида (`price`; қадоқ — 1 кг/л/дона) — экранда ўртача билан ШУ ёнма-ён,
    // қадоқ нархи фарқ қилса — алоҳида; `price` йўқ эски белги — таклиф нархи (аввалги кўриниш).
    test('нарх қисми: бирлик нархи + ўртача; қадоқ нархи фарқ қилса — алоҳида; price йўқ — таклиф нархи', () {
      final same = SmPriceFlag.fromMap({'productId': 'a', 'price': 9000, 'offerPrice': 9000, 'medianX2': 37000})!;
      expect(smPriceFlagMoney(same, 'кг'), ['1 кг — ${formatMoney(9000)}', 'ўртача ${formatMoney(18500)}']);
      final pack = SmPriceFlag.fromMap({'productId': 'b', 'price': 9000, 'offerPrice': 45000, 'medianX2': 37000})!;
      expect(smPriceFlagMoney(pack, 'кг'),
          ['1 кг — ${formatMoney(9000)}', 'ўртача ${formatMoney(18500)}', 'қадоқ нархи ${formatMoney(45000)}']);
      final old = SmPriceFlag.fromMap({'productId': 'c', 'offerPrice': 9000, 'medianX2': 37000})!;
      expect(smPriceFlagMoney(old, 'кг'), ['таклиф ${formatMoney(9000)}', 'ўртача ${formatMoney(18500)}']);
    });

    test('белги: ҳимояли ўқиш (нотўғри тур йиқитмайди; medianX2 ~/ 2; хавфсиз сукутлар)', () {
      final f = SmPriceFlag.fromMap(_p1())!;
      expect([f.median, f.pct, f.sellers, f.basis, f.partnerOffer, f.active, f.history.length], [18500, 51, 4, 'variety', true, true, 3]);
      expect(SmPriceFlag.fromMap({'productId': 'x', 'medianX2': 8001})!.median, 4000);
      final bad = SmPriceFlag.fromMap({'productId': 'p9', 'offerPrice': 'abc', 'pct': 'x', 'history': 'bad', 'sellers': 2.5, 'medianX2': 1.5})!;
      expect([bad.offerPrice, bad.pct, bad.history, bad.sellers, bad.median], [null, null, isEmpty, null, null]);
      expect([bad.partnerOffer, bad.priceHold, bad.productExists, bad.active], [false, false, true, true],
          reason: 'йўқ partnerOffer — «яшириш» кўрсатилмайди; productExists йўқ — бор');
      expect(SmPriceFlag.fromMap({'productId': 'c', 'clearedDay': '2026-12-01'})!.active, isFalse, reason: 'active йўқ, clearedDay бор');
      expect(SmPriceFlag.fromMap({'productId': ''}), isNull);
      expect(SmPriceFlag.fromMap('junk'), isNull);
      expect(SmPriceFlag.fromMap({'productId': 'h', 'history': [{'event': 'flagged'}, {'day': 'x'}, 5]})!.history.length, 1);
    });

    test('хато коди → матн: details.code, матн ичидаги код, номаълум', () {
      expect(smPriceReviewErrorText(const AdminSupermarketException('x', details: {'code': 'FLAG_NOT_ACTIVE'})),
          'Белги аллақачон ёпилган — рўйхат янгиланди');
      expect(smPriceReviewErrorText(Exception('Сервер рад этди (NOT_PARTNER_OFFER)')), 'Бу AVA таклифи — уни «Таклифлар»да таҳрирланг');
      expect(smPriceReviewErrorText(const AdminSupermarketException('x', details: {'code': 'INVALID_REQUEST'})),
          'Бажариб бўлмади. Қайта уриниб кўринг.');
      expect(smPriceReviewErrorText(StateError('boom')), 'Бажариб бўлмади. Қайта уриниб кўринг.');
    });

    test('созлама: чегаралар (мусбат/манфий/чегара) ва фақат ўзгарган калитлар', () {
      expect(smPriceIntFieldError('1', 1, 90), isNull);
      expect(smPriceIntFieldError('90', 1, 90), isNull);
      expect(smPriceIntFieldError('0', 1, 90), '1–90 оралиғида');
      expect(smPriceIntFieldError('91', 1, 90), '1–90 оралиғида');
      expect(smPriceIntFieldError('7', 8, 90), '8–90 оралиғида');
      expect(smPriceIntFieldError('2.5', 2, 20), 'Бутун сон киритинг');
      expect(smPriceIntFieldError(' ', 2, 20), 'Қиймат киритинг');
      final base = {'enabled': true, 'outlierPct': 50, 'excludeGroupIds': ['a', 'b']};
      expect(smPriceSettingsDiff(base, {'enabled': true, 'outlierPct': 50, 'excludeGroupIds': ['b', 'a']}), isEmpty,
          reason: 'тартиб ўзгариши — ўзгариш эмас');
      expect(smPriceSettingsDiff(base, {'enabled': false, 'outlierPct': 40, 'excludeGroupIds': ['a']}),
          {'enabled': false, 'outlierPct': 40, 'excludeGroupIds': ['a']});
      expect(smPriceSettingsDiff(base, {'enabled': true, 'outlierPct': 50, 'excludeGroupIds': ['a', 'c']}), {'excludeGroupIds': ['a', 'c']});
    });
  });

  group('шубҳали нархлар', () {
    testWidgets('рўйхат: сарлавҳа (ном · нав · бирлик), −фоиз, вилоят · таклиф · ўртача · асос, сотувчи · сана, белгилар', (t) async {
      final f = await _open(t);
      expect(f.listCalls, [('open', 100)]);
      expect(find.text('Шубҳали арзон нархлар'), findsOneWidget);
      expect(find.text('ҳар кеча 02:50'), findsOneWidget);
      expect(find.text('Кўрилмаган 3'), findsOneWidget);
      expect(find.text('Кўрилган 1'), findsOneWidget);
      expect(find.text('Ёпилган 1'), findsOneWidget);

      expect(find.text('Гуруч Лазер · Лазер · кг'), findsOneWidget);
      expect(_text(t, 'smpc_pct_p1'), '−51 %');
      expect(_text(t, 'smpc_details_p1'),
          'Хоразм вилояти · 1 кг — 9 000 сўм · ўртача 18 500 сўм · нав бўйича, 4 сотувчи · 12.12 дан · Олтин Шоли');
      expect(_k('smpc_hide_p1'), findsOneWidget, reason: 'ҳамкор таклифи, яширилмаган');
      expect(_k('smpc_ava_p1'), findsNothing);

      // AVA таклифи: ном йўқ — productId; медиана 8001 ~/ 2 = 4000 (бутун); «яшириш» йўқ.
      expect(find.text('p2 · кг'), findsOneWidget);
      expect(_text(t, 'smpc_pct_p2'), '−62 %');
      expect(_text(t, 'smpc_details_p2'), 'Хоразм вилояти · таклиф 1 500 сўм · ўртача 4 000 сўм · гуруҳ бўйича, 2 сотувчи · 14.12 дан');
      expect(find.descendant(of: _k('smpc_ava_p2'), matching: find.text('AVA таклифи')), findsOneWidget);
      expect(_k('smpc_hide_p2'), findsNothing);
      expect(_k('smpc_ok_p2'), findsOneWidget);

      // Бузуқ майдонли қатор йиқитмайди; нотўғри ёзувлар ташланади.
      expect(find.text('p9'), findsOneWidget);
      expect(_k('smpc_pct_p9'), findsNothing);
      expect(find.text('idsiz'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('кўриниш алмашиши: сонлар ва сервер сўрови; кўрилган — «Яширилган» белгиси, «яшириш» йўқ; ёпилган — сабаб; бўш ҳолат', (t) async {
      final f = await _open(t);
      f.counts = {'open': 3, 'reviewed': 1, 'closed': 1};
      await t.tap(_k('smpc_view_reviewed'));
      await t.pumpAndSettle();
      expect(f.listCalls.last, ('reviewed', 100));
      expect(find.text('Гуруч Девзира · devzira · кг'), findsOneWidget, reason: 'таксономияда йўқ нав — id');
      expect(find.descendant(of: _k('smpc_hold_p3'), matching: find.text('Яширилган — нарх сабабли')), findsOneWidget);
      expect(_k('smpc_hide_p3'), findsNothing);
      expect(_k('smpc_ok_p3'), findsOneWidget);
      expect(find.text('Кўрилган: 14.12.2026'), findsOneWidget, reason: 'Тошкент вақти');

      await t.tap(_k('smpc_view_closed'));
      await t.pumpAndSettle();
      expect(f.listCalls.last, ('closed', 100));
      expect(_text(t, 'smpc_closed_p4'), 'Ёпилди 10.12.2026: гуруҳ рўйхатдан чиқарилди');
      expect(_k('smpc_ok_p4'), findsNothing);
      expect(_k('smpc_hide_p4'), findsNothing);
      expect(_k('smpc_hist_p4'), findsOneWidget);
      expect(find.text('Охирги 30 кун'), findsOneWidget);

      f.flags['closed'] = [];
      f.counts = {'open': 3, 'reviewed': 1, 'closed': 0};
      await t.tap(_k('smpc_refresh'));
      await t.pumpAndSettle();
      expect(find.text('Охирги 30 кунда ёпилган белги йўқ'), findsOneWidget);
      expect(find.text('Ёпилган 0'), findsOneWidget);
      f.flags['open'] = [];
      await t.tap(_k('smpc_view_open'));
      await t.pumpAndSettle();
      expect(find.text('Кўрилмаган шубҳали нарх йўқ'), findsOneWidget);
    });

    testWidgets('«Нарх тўғри»: бекор — чақирув йўқ; тасдиқ → decision ok → рўйхат ва сонлар янгиланади', (t) async {
      final f = await _open(t);
      await t.tap(_k('smpc_ok_p1'));
      await t.pumpAndSettle();
      expect(_k('smpc_confirm'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('smpc_confirm')), matching: find.textContaining('1 кг — 9 000 сўм · ўртача 18 500 сўм')),
          findsOneWidget);
      await t.tap(find.text('Бекор'));
      await t.pumpAndSettle();
      expect(f.reviews, isEmpty);
      expect(f.listCalls.length, 1);

      f.counts = {'open': 2, 'reviewed': 2, 'closed': 1};
      f.flags['open'] = [_p2()];
      await t.tap(_k('smpc_ok_p1'));
      await t.pumpAndSettle();
      await t.tap(_k('smpc_confirm_ok'));
      await t.pumpAndSettle();
      expect(f.reviews, [('p1', 'ok')]);
      expect(f.listCalls, [('open', 100), ('open', 100)]);
      expect(find.text('Белгиланди: нарх тўғри'), findsOneWidget);
      expect(find.text('Кўрилмаган 2'), findsOneWidget);
      expect(find.text('Кўрилган 2'), findsOneWidget);
      expect(_k('smpc_flag_p1'), findsNothing);
    });

    testWidgets('«Таклифни яшириш»: огоҳлантириш матни → decision hide; changed:false — «Ўзгариш йўқ»', (t) async {
      final f = await _open(t);
      await t.tap(_k('smpc_hide_p1'));
      await t.pumpAndSettle();
      expect(
        find.text('Таклиф харидорларга кўринмай қолади ва «Таклифлар» навбатида текширувга тушади. Ҳамкорга «Нарх текширувда» хабари боради.'),
        findsOneWidget,
      );
      await t.tap(_k('smpc_confirm_ok'));
      await t.pumpAndSettle();
      expect(f.reviews, [('p1', 'hide')]);
      expect(find.text('Таклиф яширилди ва текширувга юборилди'), findsOneWidget);

      f.reviewResult = {'ok': true, 'changed': false, 'status': 'ok'};
      await t.tap(_k('smpc_ok_p2'));
      await t.pumpAndSettle();
      await t.tap(_k('smpc_confirm_ok'));
      await t.pumpAndSettle();
      expect(f.reviews.last, ('p2', 'ok'));
      expect(find.text('Ўзгариш йўқ'), findsOneWidget);
    });

    testWidgets('хато кодлари: FLAG_NOT_ACTIVE — матн + рўйхат янгиланади; NOT_PARTNER_OFFER — матн; бошқа — умумий', (t) async {
      final f = await _open(t);
      Future<void> tryOk() async {
        await t.tap(_k('smpc_ok_p1'));
        await t.pumpAndSettle();
        await t.tap(_k('smpc_confirm_ok'));
        await t.pumpAndSettle();
      }

      f.reviewError = const AdminSupermarketException('Сервер рад этди (FLAG_NOT_ACTIVE)', details: {'code': 'FLAG_NOT_ACTIVE'});
      await tryOk();
      expect(find.text('Белги аллақачон ёпилган — рўйхат янгиланди'), findsOneWidget);
      expect(f.listCalls.length, 2, reason: 'эскирган рўйхат янгиланди');
      expect(find.textContaining('FLAG_NOT_ACTIVE'), findsNothing, reason: 'ички код фойдаланувчига кўрсатилмайди');

      ScaffoldMessenger.of(t.element(_k('smpc_flag_p1'))).clearSnackBars();
      await t.pumpAndSettle();
      f.reviewError = const AdminSupermarketException('Сервер рад этди (NOT_PARTNER_OFFER)', details: {'code': 'NOT_PARTNER_OFFER'});
      await tryOk();
      expect(find.text('Бу AVA таклифи — уни «Таклифлар»да таҳрирланг'), findsOneWidget);
      expect(f.listCalls.length, 2, reason: 'бошқа хатода рўйхат ўзгармаган');

      ScaffoldMessenger.of(t.element(_k('smpc_flag_p1'))).clearSnackBars();
      await t.pumpAndSettle();
      f.reviewError = Exception('network');
      await tryOk();
      expect(find.text('Бажариб бўлмади. Қайта уриниб кўринг.'), findsOneWidget);
      expect(f.reviews, isEmpty);
    });

    testWidgets('«Тарих»: янгиси тепада, сана dd.MM.yyyy, ҳодиса матни ва нарх', (t) async {
      await _open(t);
      await t.tap(_k('smpc_hist_p1'));
      await t.pumpAndSettle();
      expect(find.text('Тарих — Гуруч Лазер · Лазер · кг'), findsOneWidget);
      expect(_text(t, 'smpc_hist_row_0'), 'Нарх ўзгарди · 8 500 сўм');
      expect(_text(t, 'smpc_hist_row_1'), 'Админ: нарх тўғри');
      expect(_text(t, 'smpc_hist_row_2'), 'Шубҳали деб белгиланди · 9 000 сўм');
      expect(find.text('14.12.2026'), findsOneWidget);
      expect(find.text('12.12.2026'), findsOneWidget);
      await t.tap(find.text('Ёпиш'));
      await t.pumpAndSettle();
      await t.tap(_k('smpc_hist_p2'));
      await t.pumpAndSettle();
      expect(find.text('Тарих йўқ'), findsOneWidget);
    });

    testWidgets('рўйхатни юклаб бўлмаса — қайта уриниш тугмаси', (t) async {
      final f = _ThrowingList();
      await _open(t, f);
      expect(_k('smpc_retry'), findsOneWidget);
      f.fail = false;
      await t.tap(_k('smpc_retry'));
      await t.pumpAndSettle();
      expect(_k('smpc_flag_p1'), findsOneWidget);
    });
  });

  group('созламалар', () {
    testWidgets('юклаш, огоҳлантириш ва ёрдам матни; клиент текшируви (чегара) — хатода «Сақлаш» ўчиқ', (t) async {
      await _open(t);
      expect(t.widget<TextField>(_k('smpc_set_outlierPct')).controller!.text, '50');
      expect(t.widget<TextField>(_k('smpc_set_historyDays')).controller!.text, '30');
      expect(t.widget<SwitchListTile>(_k('smpc_set_enabled')).value, isTrue);
      expect(find.text('Бу қийматлар ўзгарса, эртага «Бугун арзонлашди» бир кун бўш туради.'), findsOneWidget);
      expect(find.text('Гуруҳ қўшилса, унинг эски белгилари кечаси ёпилади.'), findsOneWidget);
      expect(find.text('Нархи солиштирилмайдиган гуруҳлар'), findsOneWidget);
      expect(find.descendant(of: _k('smpc_excl_buckwheat'), matching: find.text('Гречка')), findsOneWidget);
      expect(t.widget<FilledButton>(_k('smpc_set_save')).onPressed, isNull, reason: 'ўзгариш йўқ');

      Future<void> put(String key, String v) async {
        await t.enterText(_k('smpc_set_$key'), v);
        await t.pumpAndSettle();
      }

      await put('outlierPct', '91');
      expect(find.text('1–90 оралиғида'), findsOneWidget);
      expect(t.widget<FilledButton>(_k('smpc_set_save')).onPressed, isNull);
      await put('outlierPct', '0');
      expect(find.text('1–90 оралиғида'), findsOneWidget);
      await put('outlierPct', 'abc');
      expect(find.text('Бутун сон киритинг'), findsOneWidget);
      await put('outlierPct', '90');
      expect(find.text('1–90 оралиғида'), findsNothing, reason: 'чегара — тўғри');
      expect(t.widget<FilledButton>(_k('smpc_set_save')).onPressed, isNotNull);
      await put('minSellers', '1');
      expect(find.text('2–20 оралиғида'), findsOneWidget);
      expect(t.widget<FilledButton>(_k('smpc_set_save')).onPressed, isNull);
      await put('minSellers', '');
      expect(find.text('Қиймат киритинг'), findsOneWidget);
      await put('minSellers', '2');
      await put('varietyMinOffers', '51');
      expect(find.text('2–50 оралиғида'), findsOneWidget);
      await put('varietyMinOffers', '3');
      await put('lowDataBelow', '21');
      expect(find.text('1–20 оралиғида'), findsOneWidget);
      await put('lowDataBelow', '2');
      await put('historyDays', '7');
      expect(find.text('8–90 оралиғида'), findsOneWidget);
    });

    testWidgets('сақлаш: фақат ўзгарган калитлар (гуруҳ олиб ташлаш + қидирувли қўшиш), натижа ёзуви', (t) async {
      final f = await _open(t);
      await t.enterText(_k('smpc_set_outlierPct'), '40');
      await t.pump();
      await t.tap(find.descendant(of: _k('smpc_excl_buckwheat'), matching: find.byTooltip('Олиб ташлаш')));
      await t.pumpAndSettle();
      expect(_k('smpc_excl_buckwheat'), findsNothing);
      await t.tap(_k('smpc_excl_add'));
      await t.pumpAndSettle();
      expect(_k('smpc_group_pick_rice'), findsNothing, reason: 'аллақачон рўйхатда');
      await t.enterText(_k('smpc_group_search'), 'пиё');
      await t.pumpAndSettle();
      expect(_k('smpc_group_pick_buckwheat'), findsNothing);
      expect(find.text('Сабзавотлар → Пиёз'), findsOneWidget);
      await t.tap(_k('smpc_group_pick_onion'));
      await t.pumpAndSettle();
      expect(find.descendant(of: _k('smpc_excl_onion'), matching: find.text('Пиёз')), findsOneWidget);
      await t.tap(_k('smpc_set_save'));
      await t.pumpAndSettle();
      expect(f.sets, [
        {'outlierPct': 40, 'excludeGroupIds': ['rice', 'onion']},
      ]);
      expect(find.text('Созламалар сақланди'), findsOneWidget);
      expect(t.widget<FilledButton>(_k('smpc_set_save')).onPressed, isNull, reason: 'жавобдаги созлама — янги бошланғич');
    });

    testWidgets('changed:false — «Ўзгариш йўқ»; ёқиш/ўчириш — фақат enabled', (t) async {
      final f = await _open(t);
      f.setResult = {'ok': true, 'changed': false};
      await t.tap(_k('smpc_set_enabled'));
      await t.pump();
      await t.tap(_k('smpc_set_save'));
      await t.pumpAndSettle();
      expect(f.sets, [
        {'enabled': false},
      ]);
      expect(find.text('Ўзгариш йўқ'), findsOneWidget);
      expect(t.widget<FilledButton>(_k('smpc_set_save')).onPressed, isNull);
    });

    testWidgets('INVALID_SETTINGS: майдон хатоси (таҳрирда кетади); номаълум гуруҳлар рўйхати', (t) async {
      final f = await _open(t);
      f.setError = const AdminSupermarketException('Сервер рад этди (INVALID_SETTINGS)', details: {'code': 'INVALID_SETTINGS', 'field': 'historyDays'});
      await t.enterText(_k('smpc_set_historyDays'), '45');
      await t.pump();
      await t.tap(_k('smpc_set_save'));
      await t.pumpAndSettle();
      expect(find.text('Сервер рад этди: 8–90 оралиғида бутун сон'), findsOneWidget);
      expect(find.text('Сақланмади — белгиланган майдонни текширинг.'), findsOneWidget);
      await t.enterText(_k('smpc_set_historyDays'), '46');
      await t.pumpAndSettle(); // хато матни сўниш анимацияси
      expect(t.widget<TextField>(_k('smpc_set_historyDays')).decoration!.errorText, isNull);
      expect(find.text('Сервер рад этди: 8–90 оралиғида бутун сон'), findsNothing);

      f.setError = const AdminSupermarketException('x', details: {'code': 'INVALID_SETTINGS', 'field': 'excludeGroupIds', 'unknown': ['ghost']});
      await t.tap(_k('smpc_set_save'));
      await t.pumpAndSettle();
      expect(_text(t, 'smpc_excl_error'), 'Таксономияда йўқ гуруҳлар: ghost');

      f.setError = Exception('unavailable');
      await t.tap(_k('smpc_set_save'));
      await t.pumpAndSettle();
      expect(find.text('Сақлаб бўлмади. Қайта уриниб кўринг.'), findsOneWidget);
      expect(f.sets, isEmpty);
    });

    testWidgets('сервер созламасида ўтказиб юборилган калит — сукутдан; problems кўрсатилади', (t) async {
      final f = _Fake()
        ..settings = {'enabled': true, 'outlierPct': 'bad', 'excludeGroupIds': ['ghost', 5]}
        ..problems = ['outlierPct: invalid'];
      await _open(t, f);
      expect(find.textContaining('outlierPct: invalid'), findsOneWidget);
      // Калит бор, тури нотўғри — бўш қолади ва текширув кўрсатади (тахмин қилинмайди).
      expect(t.widget<TextField>(_k('smpc_set_outlierPct')).controller!.text, '');
      expect(find.text('Қиймат киритинг'), findsOneWidget);
      expect(t.widget<TextField>(_k('smpc_set_historyDays')).controller!.text, '30', reason: 'йўқ калит — сукут');
      expect(find.descendant(of: _k('smpc_excl_ghost'), matching: find.text('⚠ ghost')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  _screensMain();
}

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    inter.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await inter.load();
  final root = Platform.environment['FLUTTER_ROOT'] ?? r'C:\develop\flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

void _screensMain() {
  testWidgets('экран суратлари: кўрилмаган + созламалар, яшириш тасдиғи, тарих, кўрилган', (t) async {
    await t.runAsync(_loadFonts);
    Directory(_shotsDir).createSync(recursive: true);
    await t.binding.setSurfaceSize(const Size(1280, 1720));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = _Fake()
      ..flags['open'] = [
        _p1(),
        {
          ..._p1(), 'productId': 'p5', 'name': 'Пиёз оқ', 'groupId': 'onion', 'varietyId': '', 'offerPrice': 2000, 'price': 2000, 'medianX2': 9000,
          'pct': 56, 'basis': 'group', 'sellers': 3, 'firstDay': '2026-12-14', 'sellerName': 'Гурлан деҳқон', 'history': const [],
        },
        _p2(),
      ];
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.adminWeb,
        home: Scaffold(body: SmPriceControlAdminTab(service: f)),
      ),
    ));
    await t.pumpAndSettle();

    Future<void> shot(String name) async {
      await t.pumpAndSettle();
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final img = await boundary.toImage(pixelRatio: 1);
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$_shotsDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      });
    }

    await shot('price_control_1_open_and_settings');
    await t.tap(_k('smpc_hide_p1'));
    await shot('price_control_2_hide_confirm');
    await t.tap(find.text('Бекор'));
    await t.pumpAndSettle();
    await t.tap(_k('smpc_hist_p1'));
    await shot('price_control_3_history');
    await t.tap(find.text('Ёпиш'));
    await t.pumpAndSettle();
    await t.tap(_k('smpc_view_reviewed'));
    await shot('price_control_4_reviewed');
    expect(t.takeException(), isNull);
  }, skip: !_shots);
}

class _ThrowingList extends _Fake {
  bool fail = true;
  @override
  Future<Map<String, dynamic>> listSmPriceFlags({required String view, int limit = 100}) async {
    if (fail) throw Exception('offline');
    return super.listSmPriceFlags(view: view, limit: limit);
  }
}
