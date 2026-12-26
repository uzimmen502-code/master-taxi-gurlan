// Бўлим ичидаги робот йўриқномаси — қолган бўлимлар (эга 2026-12-20, батч 153 G2; матнлар R3 1–4-тўпламлар,
// эга «тасдиқлайман»): реестр (ҳар бўлим: матн калитлари уч тилда, ёритиш, тугмалар), ҳар trigger бир марта, модул
// ёпиқ — йўқ, «кўриб қидириш» (расмли бўлимларда қидирув ёритилмайди), катта шрифт тошмаслиги (намуна) ва жонли
// матн хатолари тузатилгани.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_controller.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_overlay.dart';
import 'package:ava_gurlan/features/assistant/guide/ava_guide.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

Map<String, String> _lang(String l) =>
    (json.decode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>).cast<String, String>();

final _cyr = _lang('uz_Cyrl');
final _lat = _lang('uz_Latn');
final _ru = _lang('ru');

var _clock = DateTime(2026, 12, 20, 10);

AvaGuideHub _hub({bool Function(String)? open}) =>
    AvaGuideHub(now: () => _clock, moduleOpen: open ?? (_) => true);

/// G2 бўлимлари (Супермаркет — G1, ўз тести бор).
final _g2 = {for (final e in kAvaGuideSections.entries) if (e.key != AvaGuideSections.supermarket) e.key: e.value};

Set<String> _keys(AvaGuideSection s) => {
      if (s.steps.isNotEmpty) ...[s.titleKey, s.bodyKey],
      for (final st in s.steps) ...[st.textKey, if (st.actionKey != null) st.actionKey!],
      for (final t in s.tips.values) ...[t.textKey, if (t.actionKey != null) t.actionKey!],
    };

/// Кирилл матнидаги рухсат этилган лотин сўзлар (бренд/қисқартма).
final _latinOk = RegExp(r'AVAGram|AVA|QR|GPS|Telegram|PDF|/deposit|Payme|Click|Paynet');

final _navKey = GlobalKey<NavigatorState>();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AvaBubbleController.instance.debugReset();
    AvaBubbleHello.resetForTest();
    _clock = DateTime(2026, 12, 20, 10);
  });
  tearDown(ServiceConfigHolder.resetForTest);

  group('реестр (ҳар бўлим)', () {
    test('G2 бўлимлари рўйхатда', () {
      expect(_g2.keys, containsAll(<String>[
        AvaGuideSections.markets,
        AvaGuideSections.gold,
        AvaGuideSections.realty,
        AvaGuideSections.wholesale,
        AvaGuideSections.china,
        AvaGuideSections.factories,
        AvaGuideSections.mixed,
        AvaGuideSections.services,
        AvaGuideSections.ads,
        AvaGuideSections.vacancies,
        AvaGuideSections.tutors,
        AvaGuideSections.restaurants,
        AvaGuideSections.intercity,
        AvaGuideSections.localTaxi,
        AvaGuideSections.marshrut,
        AvaGuideSections.yukLocal,
        AvaGuideSections.yukIntercity,
        AvaGuideSections.insurance,
        AvaGuideSections.wallet,
        AvaGuideSections.adCenter,
        AvaGuideSections.homeSearch,
        AvaGuideSections.allServices,
        AvaGuideSections.ev,
        AvaGuideSections.businessMap,
        AvaGuideSections.relatives,
        AvaGuideSections.birthday,
        AvaGuideSections.avagram,
      ]));
      // Фақат маслаҳат (алоҳида экран эмас): таништирув ва «Бу экран ҳақида» йўқ.
      for (final id in [AvaGuideSections.homeSearch, AvaGuideSections.birthday]) {
        expect(kAvaGuideSections[id]!.steps, isEmpty, reason: id);
        expect(kAvaGuideSections[id]!.tips, isNotEmpty, reason: id);
      }
    });

    for (final s in _g2.values) {
      test('${s.id}: калитлар уч тилда; uz_Cyrl да лотин ҳарф йўқ, uz_Latn да кирилл йўқ', () {
        for (final k in _keys(s)) {
          for (final (name, m) in [('uz_Cyrl', _cyr), ('uz_Latn', _lat), ('ru', _ru)]) {
            expect(m[k]?.trim(), isNotEmpty, reason: '$name: $k');
          }
          if (k.startsWith('guide_')) {
            expect(_cyr[k]!.replaceAll(_latinOk, '').contains(RegExp('[A-Za-z]')), isFalse, reason: 'uz_Cyrl $k');
            expect(_lat[k]!.contains(RegExp(r'\p{Script=Cyrillic}', unicode: true)), isFalse, reason: 'uz_Latn $k');
          }
        }
      });

      test('${s.id}: таништирув ва маслаҳатлар тузилиши', () {
        expect(s.id, isNotEmpty);
        if (s.steps.isNotEmpty) {
          expect(s.bubbleModule, isNotEmpty, reason: '«Бу экран ҳақида» учун экран тури');
          expect(s.steps.length, inInclusiveRange(1, 3));
          expect(_cyr[s.bodyKey], contains('Келинг,'), reason: 'савол → фойда → «Келинг, … кўрсатаман!»');
        }
        for (final st in s.steps) {
          expect((st.action == null) == (st.actionKey == null), isTrue, reason: st.textKey);
        }
        for (final t in s.tips.values) {
          expect((t.action == null) == (t.actionKey == null), isTrue, reason: t.textKey);
        }
        expect(s.steps.isNotEmpty || s.tips.isNotEmpty, isTrue);
      });
    }

    test('эга 2026-12-20 «кўриб қидириш»: расмли эълон/маҳсулот бўлимларида қидирув ёритилмайди', () {
      for (final id in [
        AvaGuideSections.markets,
        AvaGuideSections.gold,
        AvaGuideSections.realty,
        AvaGuideSections.wholesale,
        AvaGuideSections.china,
        AvaGuideSections.factories,
        AvaGuideSections.mixed,
        AvaGuideSections.restaurants,
      ]) {
        final s = kAvaGuideSections[id]!;
        for (final st in s.steps) {
          expect(st.spot ?? '', isNot(contains('search')), reason: '$id ${st.textKey}');
          expect(_cyr[st.textKey], isNot(contains('ёзинг')), reason: '$id ${st.textKey}: ёзиб қидириш қадами йўқ');
        }
      }
      // Тилла: ① расмли бўлимлар.
      expect(kAvaGuideSections[AvaGuideSections.gold]!.steps.first.spot, AvaGuideSpots.gdCategories);
    });

    test('эга матни uz_Cyrl да айнан (намуналар)', () {
      expect(_cyr['guide_gd_title'], 'Тўйга ёки совғага тақинчоқ излаяпсизми?');
      expect(_cyr['guide_rl_step3'],
          'Қидирган уйингиз ҳозир йўқми? Қўнғироқча белгисида «Шундай уй чиқса, хабар бер» хабарномасини қўйинг — бепул.');
      expect(_cyr['guide_ws_body'],
          'Улгуржи бозорда ишлаб чиқарувчилар ва улгуржи сотувчилардан тўғридан-тўғри харид қилинг.\nКелинг, кўрсатаман!');
    });
  });

  group('жонли матн хатолари (R3 очиқ масалалари)', () {
    test('Хитой шиори: «буюртма» йўқ (Хитой бозорида буюртма йўқ)', () {
      expect(_cyr['home_market_china_slogan'], isNot(contains('буюртма')));
      expect(_lat['home_market_china_slogan'], isNot(contains('buyurtma')));
      expect(_ru['home_market_china_slogan']!.toLowerCase(), isNot(contains('заказ')));
    });

    test('Маршрут: «Кейинроқ эслатиш» изоҳи — ҳақиқий хатти-ҳаракат (15/30 дақиқадан кейин эслатма)', () {
      for (final m in [_cyr, _lat, _ru]) {
        expect(m['marshrut_remind_later_hint'], allOf(contains('15'), contains('30')));
      }
      expect(_cyr['marshrut_remind_later_hint'], isNot(contains('Ҳайдовчи пайдо бўлса')));
    });

    test('Қариндошлар: uz_Cyrl матнида лотин ҳарфи йўқ', () {
      for (final k in [
        'rel_tab_dates',
        'rel_tooltip_add_event',
        'rel_empty_dates',
        'rel_birthday_subtitle',
        'rel_delete_self_forbidden',
        'rel_field_degree',
      ]) {
        expect(_cyr[k]!.replaceAll(RegExp(r'\{\w+\}'), '').contains(RegExp('[A-Za-z]')), isFalse, reason: k);
      }
      expect(_cyr['rel_tab_dates'], '📅 Саналар');
    });
  });

  group('марказ', () {
    late BuildContext ctx;
    late Route<dynamic> route;

    Future<void> host(WidgetTester t) async {
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      route = ModalRoute.of(ctx)!;
    }

    testWidgets('ҳар бўлим: биринчи киришда таклиф; «Бу экран ҳақида» — шу экран турида', (t) async {
      await host(t);
      for (final s in _g2.values.where((s) => s.steps.isNotEmpty)) {
        final h = _hub();
        await h.enter(ctx, s.id);
        final r = h.take(top: route);
        expect(r?.kind, AvaGuideKind.offer, reason: s.id);
        expect(h.sectionForModule(s.bubbleModule)?.id, s.id, reason: s.id);
      }
    });

    testWidgets('ҳар trigger: бир марта (иккинчи марта — йўқ)', (t) async {
      await host(t);
      for (final s in _g2.values) {
        for (final trigger in s.tips.keys) {
          SharedPreferences.setMockInitialValues({});
          final h = _hub();
          expect(await h.tip(ctx, s.id, trigger), isTrue, reason: '${s.id}/$trigger');
          final r = h.take(top: route)!;
          expect(r.trigger, trigger);
          h.dismissed(r);
          expect(await h.tip(ctx, s.id, trigger), isFalse, reason: '${s.id}/$trigger: бир марта');
        }
      }
    });

    testWidgets('модул ёпиқ — таништирув ҳам, маслаҳат ҳам, «Бу экран ҳақида» ҳам йўқ', (t) async {
      await host(t);
      for (final s in _g2.values) {
        if (s.moduleId.isEmpty && s.anyOf.isEmpty) continue; // модулсиз экран (ҳамма учун)
        final h = _hub(open: (_) => false);
        await h.enter(ctx, s.id);
        for (final trigger in s.tips.keys) {
          expect(await h.tip(ctx, s.id, trigger), isFalse, reason: '${s.id}/$trigger');
        }
        expect(h.hasWaiting, isFalse, reason: s.id);
        if (s.bubbleModule.isNotEmpty) expect(h.sectionForModule(s.bubbleModule), isNull, reason: s.id);
      }
    });

    testWidgets('6 тоифали бозор: экран ўз модулини беради — шу модул ёпиқ бўлса йўқ', (t) async {
      await host(t);
      final h = _hub(open: (m) => m == 'farm_market');
      await h.enter(ctx, AvaGuideSections.markets, moduleId: 'auto_market');
      expect(h.hasWaiting, isFalse);
      await h.enter(ctx, AvaGuideSections.markets, moduleId: 'farm_market');
      expect(h.take(top: route)?.kind, AvaGuideKind.offer);
      expect(h.sectionForModule(AvaBubbleModules.markets)?.id, AvaGuideSections.markets);
      final closed = _hub(open: (_) => false);
      expect(closed.sectionForModule(AvaBubbleModules.markets), isNull);
    });

    testWidgets('маслаҳат: route берилса — фақат шу экранда', (t) async {
      await host(t);
      final h = _hub();
      final other = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      expect(await h.tip(ctx, AvaGuideSections.realty, AvaGuideTriggers.rlDetail, route: other), isTrue);
      expect(h.take(top: route), isNull, reason: 'бошқа экран');
    });
  });

  group('катта шрифт', () {
    for (final id in [AvaGuideSections.realty, AvaGuideSections.factories]) {
      testWidgets('$id: 2,0 шрифт, 360×640, uz_Cyrl — таклиф ва ҳар қадам экрандан чиқмайди', (t) async {
        ServiceConfigHolder.setForTest();
        final c = AvaBubbleController.instance;
        final h = _hub();
        t.view.physicalSize = const Size(360, 640) * 2;
        t.view.devicePixelRatio = 2;
        t.view.padding = const FakeViewPadding(top: 48, bottom: 32);
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          navigatorKey: _navKey,
          navigatorObservers: [c.tracker],
          locale: const Locale('uz'),
          supportedLocales: const [Locale('uz'), Locale('en', 'US')],
          localizationsDelegates: [
            JsonL10nDelegate('uz_Cyrl'),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: AvaBubbleOverlay(
              controller: c,
              guide: h,
              navigator: () => _navKey.currentState,
              animateRobot: false,
              messages: (_) async => const [],
              tips: (_) async => const [],
              onEvent: (_) {},
              open: (nav, {required module, scoped = false, subject, openGroup}) async {},
              child: child!,
            ),
          ),
          home: AvaBubbleScope(controller: c, root: true, module: AvaBubbleModules.home, child: const Scaffold()),
        ));
        await t.pump();
        final s = kAvaGuideSections[id]!;
        _navKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => AvaBubbleScope(
            controller: c,
            module: s.bubbleModule,
            child: Scaffold(
              appBar: AppBar(title: const Text('X')),
              body: Builder(builder: (context) {
                h.enter(context, id);
                return ListView(children: [
                  for (final st in s.steps)
                    if (st.spot != null) AvaGuideSpot(hub: h, id: st.spot!, child: const SizedBox(height: 80)),
                ]);
              }),
            ),
          ),
        ));
        await t.pumpAndSettle();
        await t.pump();
        void check(String what) {
          expect(t.takeException(), isNull, reason: what);
          final r = t.getRect(find.byKey(const ValueKey('ava_bubble_balloon')));
          expect(r.top, greaterThanOrEqualTo(0), reason: what);
          expect(r.bottom, lessThanOrEqualTo(640), reason: what);
          expect(r.left, greaterThanOrEqualTo(0), reason: what);
          expect(r.right, lessThanOrEqualTo(360), reason: what);
        }

        check('таклиф');
        final start = find.byKey(const ValueKey('ava_guide_btn_start'));
        await t.ensureVisible(start);
        await t.pump();
        await t.tap(start);
        await t.pump();
        for (var i = 0; i < s.steps.length; i++) {
          check('қадам ${i + 1}');
          final last = i == s.steps.length - 1;
          final b = find.byKey(ValueKey(last ? 'ava_guide_btn_done' : 'ava_guide_btn_next'));
          await t.ensureVisible(b);
          await t.pump();
          await t.tap(b);
          await t.pump();
        }
        expect(find.byKey(const ValueKey('ava_bubble_balloon')), findsNothing);
      });
    }
  });
}
