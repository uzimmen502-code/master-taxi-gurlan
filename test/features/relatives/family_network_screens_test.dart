// «Қариндошларим» S2 экранлари (эга 12-24): бош экран, йўналиш, одам карточкаси, қўшиш, таҳрир, «Ҳа, бу менман»,
// тарих, таклиф. Ҳар экран — positive / negative / boundary. Сервер — сохта [FakeFamilyApi].

import 'dart:async';

import 'package:ava_gurlan/features/relatives/data/family_view.dart';
import 'package:ava_gurlan/features/relatives/screens/family_add_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_claim_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_direction_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_edit_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_generations_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_person_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/relatives_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/tree_history_screen.dart';
import 'package:ava_gurlan/features/relatives/widgets/family_invite_sheet.dart';
import 'package:ava_gurlan/models/relative_person.dart';
import 'package:ava_gurlan/models/tree_history_entry.dart';
import 'package:ava_gurlan/models/tree_link_invite.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_network_test_support.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

Map<String, RelativePerson> _noPersonal() => const {};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RelativesScreen.resetTreeEnsuredForTest();
  });

  group('бош экран', () {
    Future<FakeFamilyApi> pumpMain(WidgetTester t, {Map<String, dynamic>? view, List<TreeLinkInvite> invites = const []}) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeFamilyApi(view: view);
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(RelativesScreen(
        phone: '998901234567',
        store: store,
        personal: Stream.value(const <RelativePerson>[]),
        incomingInvites: Stream.value(invites),
      )));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('«Мен» карточкаси, бўш бўлмаган йўналишлар; placeholder ва бўш «Бошқа» йўқ', (t) async {
      final api = await pumpMain(t);
      expect(find.text('Алишер Каримов'), findsOneWidget);
      // 6 кўринадиган қариндош (placeholder амма — ҳисобланмайди).
      expect(find.text(tr('famn_my_network').replaceAll('{count}', '6')), findsOneWidget);
      expect(_k('famn_dir_close'), findsOneWidget);
      expect(_k('famn_dir_father'), findsOneWidget);
      expect(_k('famn_dir_mother'), findsNothing, reason: 'онам томонида ҳеч ким йўқ');
      expect(_k('famn_dir_spouse'), findsNothing);
      expect(_k('famn_dir_other'), findsNothing);
      expect(_k('famn_open_tree'), findsOneWidget);
      expect(_k('famn_invites_banner'), findsNothing);
      expect(api.callsOf('ensureMyTree'), hasLength(1), reason: 'сессияда бир марта');
    });

    testWidgets('келган таклиф — баннер; бўш шажара — «қариндош қўшинг» матни, йўналиш йўқ', (t) async {
      await pumpMain(
        t,
        view: {
          'fp': 'x',
          'componentId': 'c1',
          'selfId': 'me',
          'rows': [row('me', 'self', 'close', 'self', name: 'Мен', self: true)],
        },
        invites: [const TreeLinkInvite(id: 'i1', fromUid: 'u', fromName: 'Ака', fromNodeId: 'n', nodeName: 'Сиз', toUid: 'me', status: 'pending')],
      );
      expect(_k('famn_invites_banner'), findsOneWidget);
      expect(_k('famn_empty'), findsOneWidget);
      expect(_k('famn_dir_close'), findsNothing);
      expect(_k('famn_open_tree'), findsNothing);
    });

    testWidgets('ҳаволани қўйиш: нотўғри матн — хато; тўғри токен — тасдиқлаш экрани', (t) async {
      final api = await pumpMain(t);
      api.invite = {'ok': true, 'inviteId': 'i9', 'status': 'pending', 'inviterFirstName': 'Ака', 'nodeFirstName': 'Ука'};
      await t.tap(_k('famn_paste_link'));
      await t.pumpAndSettle();
      await t.enterText(_k('famn_paste_field'), 'салом');
      await t.tap(_k('famn_paste_open'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_paste_invalid')), findsOneWidget);
      await t.enterText(_k('famn_paste_field'), 'Қара: https://master-taxi-gurlan.web.app/i/${'a' * 32}');
      await t.tap(_k('famn_paste_open'));
      await t.pumpAndSettle();
      expect(find.byType(FamilyClaimScreen), findsOneWidget);
      expect(api.callsOf('getTreeInvite').single['token'], 'a' * 32);
    });

    testWidgets('бош экран катта шрифтда (1.5×, 320 px) — overflow йўқ', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeFamilyApi();
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(
        RelativesScreen(phone: '998901234567', store: store, personal: const Stream.empty(), incomingInvites: const Stream.empty()),
        textScale: 1.5,
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });

  group('йўналиш', () {
    testWidgets('«Ҳаммаси · N» + фақат одами бор гуруҳ чиплари; чип — шу гуруҳ', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = await readyStore(FakeFamilyApi());
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyDirectionScreen(store: store, side: 'close', personal: _noPersonal)));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_all_count').replaceAll('{count}', '5')), findsOneWidget);
      for (final g in ['parents', 'spouse', 'brothers', 'children']) {
        expect(_k('famn_group_$g'), findsOneWidget, reason: g);
      }
      expect(_k('famn_group_sisters'), findsNothing, reason: 'бўш гуруҳ — чип йўқ');
      expect(_k('famn_group_self'), findsNothing, reason: '«Мен» рўйхатда йўқ');
      // Ярим ака-ука белгиси ва вафот этган ҳолати.
      expect(find.textContaining(tr('famn_half_paternal')), findsOneWidget);
      expect(find.textContaining('${tr('famn_deceased')} · 1950–2019'), findsOneWidget);
      expect(find.byKey(const ValueKey('famn_ava_badge')), findsOneWidget, reason: 'фақат она AVA\'да');
      await t.tap(_k('famn_group_children'));
      await t.pumpAndSettle();
      expect(_k('famn_person_s'), findsOneWidget);
      expect(_k('famn_person_f'), findsNothing);
    });

    testWidgets('битта гуруҳ — чиплар кўрсатилмайди; placeholder қатори йўқ', (t) async {
      final store = await readyStore(FakeFamilyApi());
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyDirectionScreen(store: store, side: 'father', personal: _noPersonal)));
      await t.pumpAndSettle();
      expect(_k('famn_group_all'), findsNothing);
      expect(_k('famn_person_u'), findsOneWidget);
      expect(_k('famn_person_ph'), findsNothing);
      expect(find.text(tr('kin_group_amma')), findsNothing);
    });
  });

  group('одам карточкаси', () {
    Future<FakeFamilyApi> pumpPerson(WidgetTester t, String id, {Map<String, RelativePerson> personal = const {}}) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeFamilyApi();
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyPersonScreen(store: store, personId: id, personal: () => personal)));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('AVA\'га уланган тирик одам: таҳрир йўқ, қулф изоҳи, таклиф йўқ', (t) async {
      await pumpPerson(t, 'm');
      expect(_k('famn_ava_badge'), findsOneWidget);
      expect(_k('famn_claimed_hint'), findsOneWidget);
      expect(_k('famn_edit_btn'), findsNothing);
      expect(_k('famn_invite_btn'), findsNothing);
      expect(_k('famn_mark_deceased_btn'), findsOneWidget, reason: 'ҳар бир аъзо белгилай олади');
    });

    testWidgets('оддий одам: таҳрир, таклиф, қўнғироқ (шахсий рақам бўлса)', (t) async {
      await pumpPerson(t, 'b', personal: {'b': const RelativePerson(id: 'b', fullName: 'Бобур', phone: '+998901112233')});
      expect(_k('famn_edit_btn'), findsOneWidget);
      expect(_k('famn_invite_btn'), findsOneWidget);
      expect(_k('famn_call_btn'), findsOneWidget);
      expect(_k('famn_album_btn'), findsOneWidget);
      expect(_k('famn_divorce_btn'), findsNothing, reason: 'турмуш ўртоғи эмас');
    });

    testWidgets('вафот этган: таклиф/қўнғироқ йўқ, «Тирик деб белгилаш» → isDeceased:false', (t) async {
      final api = await pumpPerson(t, 'f', personal: {'f': const RelativePerson(id: 'f', fullName: 'Карим', phone: '+998901112233')});
      expect(_k('famn_invite_btn'), findsNothing);
      expect(_k('famn_call_btn'), findsNothing);
      expect(_k('famn_mark_deceased_btn'), findsNothing);
      await t.tap(_k('famn_unmark_deceased_btn'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      final c = api.callsOf('setTreePersonDeceased').single;
      expect([c['nodeId'], c['isDeceased']], ['f', false]);
    });

    testWidgets('вафот этган деб белгилаш: нотўғри йил — хато (сўров йўқ); тўғри йил — deathYear', (t) async {
      final api = await pumpPerson(t, 'b');
      await t.tap(_k('famn_mark_deceased_btn'));
      await t.pumpAndSettle();
      await t.enterText(_k('famn_death_year'), '1700');
      await t.tap(_k('famn_deceased_confirm'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_err_year')), findsOneWidget);
      expect(api.callsOf('setTreePersonDeceased'), isEmpty);
      await t.enterText(_k('famn_death_year'), '${DateTime.now().year}');
      await t.tap(_k('famn_deceased_confirm'));
      await t.pumpAndSettle();
      final c = api.callsOf('setTreePersonDeceased').single;
      expect([c['nodeId'], c['isDeceased'], c['deathYear']], ['b', true, DateTime.now().year]);
      expect('${c['opId']}', startsWith('app-'));
    });

    testWidgets('турмуш ўртоғи: ажрашиш — тасдиқ билан setTreeMarriage(divorce)', (t) async {
      final api = await pumpPerson(t, 'w');
      await t.tap(_k('famn_divorce_btn'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      final c = api.callsOf('setTreeMarriage').single;
      expect([c['aId'], c['bId'], c['action']], ['me', 'w', 'divorce']);
    });

    testWidgets('сервер хатоси — серверниг 3 тилли матни (uz_Cyrl)', (t) async {
      final api = FakeFamilyApi();
      api.errors['setTreeMarriage'] = [treeErr('TREE_NOT_MEMBER', uz: 'Бу одам оилангизда эмас.')];
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyPersonScreen(store: store, personId: 'w', personal: _noPersonal)));
      await t.pumpAndSettle();
      await t.tap(_k('famn_divorce_btn'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      expect(find.text('Бу одам оилангизда эмас.'), findsOneWidget);
    });

    testWidgets('«Оиласи»: турмуш ўртоғи ва фарзанд (авлодлар жавобидан), placeholder йўқ', (t) async {
      final api = FakeFamilyApi()
        ..generationsRows = [
          {'id': 'me', 'gen': 0, 'parentIds': <String>[], 'pairIds': ['w'], 'isDescendant': true, 'name': 'Алишер'},
          {'id': 'w', 'gen': 0, 'parentIds': <String>[], 'pairIds': ['me'], 'isDescendant': false, 'name': 'Дилноза'},
          {'id': 's', 'gen': 1, 'parentIds': ['me', 'w'], 'pairIds': <String>[], 'isDescendant': true, 'name': 'Жасур'},
          {'id': 'ph', 'gen': 1, 'parentIds': ['me'], 'pairIds': <String>[], 'isDescendant': true, 'isPlaceholder': true, 'hidden': true},
        ];
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyPersonScreen(store: store, personId: 'me', personal: _noPersonal)));
      await t.pumpAndSettle();
      expect(_k('famn_person_family'), findsOneWidget);
      expect(_k('famn_person_w'), findsOneWidget);
      expect(_k('famn_person_s'), findsOneWidget);
      expect(_k('famn_person_ph'), findsNothing);
    });
  });

  group('қариндош қўшиш', () {
    Future<FakeFamilyApi> pumpAdd(WidgetTester t, {Map<String, dynamic>? view, String? initial}) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeFamilyApi(view: view);
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyAddScreen(store: store, initialRelation: initial)));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('чип яшириш: ота ва она бор — йўқ; ўғил/қиз — жинси маълум «Мен»да бор', (t) async {
      await pumpAdd(t);
      expect(_k('famn_rel_father'), findsNothing);
      expect(_k('famn_rel_mother'), findsNothing);
      for (final r in ['elder_brother', 'younger_brother', 'elder_sister', 'younger_sister', 'son', 'daughter', 'spouse']) {
        expect(_k('famn_rel_$r'), findsOneWidget, reason: r);
      }
      expect(find.text(tr('famn_add_you_son')), findsOneWidget);
    });

    testWidgets('chegara: «Мен»нинг жинси номаълум — ўғил/қиз чипи йўқ; ота-она йўқ — ота/она чипи бор', (t) async {
      await pumpAdd(t, view: {
        'fp': 'x',
        'componentId': 'c',
        'selfId': 'me',
        'rows': [row('me', 'self', 'close', 'self', name: 'Мен', self: true)],
      });
      expect(_k('famn_rel_son'), findsNothing);
      expect(_k('famn_rel_daughter'), findsNothing);
      expect(_k('famn_rel_father'), findsOneWidget);
      expect(_k('famn_add_other_anchor'), findsNothing, reason: 'бошқа одам йўқ');
    });

    testWidgets('исм ҳам, рақам ҳам йўқ — хато, сўров йўқ; ўғил — иккинчи ота-она сукути турмуш ўртоғи', (t) async {
      final api = await pumpAdd(t);
      await t.tap(_k('famn_rel_son'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_add_save'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_err_name_or_phone')), findsOneWidget);
      expect(api.callsOf('addTreeRelative'), isEmpty);
      expect(_k('famn_add_other_parent'), findsOneWidget);
      await t.enterText(_k('famn_add_name'), 'Азиз');
      await t.enterText(_k('famn_add_birth'), '01.02.2015');
      await t.tap(_k('famn_add_save'));
      await t.pumpAndSettle();
      final c = api.callsOf('addTreeRelative').single;
      expect([c['relation'], c['fullName'], c['otherParentId'], c.containsKey('anchorId')], ['son', 'Азиз', 'w', false]);
      expect(c['birthDateMs'], DateTime.utc(2015, 2, 1, 7).millisecondsSinceEpoch);
    });

    testWidgets('бошқа одамга нисбатан (амакининг ўғли): anchorId юборилади', (t) async {
      final api = await pumpAdd(t);
      await t.tap(_k('famn_add_other_anchor'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_anchor_u'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_add_of_son')), findsOneWidget);
      await t.tap(_k('famn_rel_son'));
      await t.pumpAndSettle();
      expect(_k('famn_add_other_parent'), findsNothing, reason: 'бошқанинг турмуш ўртоғи маълум эмас');
      await t.enterText(_k('famn_add_name'), 'Шерзод');
      await t.tap(_k('famn_add_save'));
      await t.pumpAndSettle();
      final c = api.callsOf('addTreeRelative').single;
      expect([c['relation'], c['anchorId']], ['son', 'u']);
    });

    testWidgets('TREE_SPOUSE_EXISTS → «ажрашган» тасдиғи → endPrevious:divorced билан ўша opId', (t) async {
      final api = FakeFamilyApi();
      api.errors['addTreeRelative'] = [treeErr('TREE_SPOUSE_EXISTS', extra: {'existingId': 'w'})];
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(famApp(FamilyAddScreen(store: store, initialRelation: 'spouse')));
      await t.pumpAndSettle();
      await t.enterText(_k('famn_add_name'), 'Нилуфар');
      await t.tap(_k('famn_add_save'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_spouse_exists_title')), findsOneWidget);
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      final calls = api.callsOf('addTreeRelative');
      expect(calls, hasLength(2));
      expect(calls[1]['endPrevious'], 'divorced');
      expect(calls[1]['opId'], calls[0]['opId'], reason: 'биринчиси муваффақиятсиз — ўша амал');
    });

    testWidgets('рақам нотўғри — хато; вафот этган + йил', (t) async {
      final api = await pumpAdd(t);
      await t.tap(_k('famn_rel_elder_sister'));
      await t.pumpAndSettle();
      await t.enterText(_k('famn_add_name'), 'Малика');
      await t.enterText(_k('famn_add_phone'), '12345');
      await t.tap(_k('famn_add_save'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_err_phone')), findsOneWidget);
      await t.enterText(_k('famn_add_phone'), '');
      await t.tap(_k('famn_add_deceased'));
      await t.pumpAndSettle();
      await t.enterText(_k('famn_add_death_year'), '2001');
      await t.tap(_k('famn_add_save'));
      await t.pumpAndSettle();
      final c = api.callsOf('addTreeRelative').single;
      expect([c['relation'], c['isDeceased'], c['deathYear'], c.containsKey('phone')], ['elder_sister', true, 2001, false]);
    });
  });

  group('таҳрир', () {
    testWidgets('фақат ўзгарган майдон + expectedUpdatedAtMs; нотўғри сана — хато', (t) async {
      final api = FakeFamilyApi();
      final store = await readyStore(api);
      addTearDown(store.dispose);
      final b = store.view!.byId('b')!;
      await t.pumpWidget(famApp(FamilyEditScreen(store: store, person: b)));
      await t.pumpAndSettle();
      expect(_k('famn_edit_phone'), findsNothing, reason: 'шахсий ёзув йўқ — рақам майдони йўқ');
      await t.enterText(_k('famn_edit_birth'), '31.02.2000');
      await t.tap(_k('famn_edit_save'));
      await t.pumpAndSettle();
      expect(find.text(tr('rel_birth_manual_invalid')), findsOneWidget);
      expect(api.callsOf('updateTreePerson'), isEmpty);
      await t.enterText(_k('famn_edit_birth'), '1995');
      await t.tap(_k('famn_edit_save'));
      await t.pumpAndSettle();
      final c = api.callsOf('updateTreePerson').single;
      expect(c['birthYear'], 1995);
      expect(c.containsKey('fullName'), isFalse);
      expect(c['expectedUpdatedAtMs'], 1000);
    });

    test('сана: кун/йил/бўш; келажак ва 1800 дан олдин — FormatException', () {
      expect(parseFamilyDate('15.03.1985').date, DateTime(1985, 3, 15));
      expect(parseFamilyDate('1985').year, 1985);
      expect(parseFamilyDate('  ').date, isNull);
      expect(() => parseFamilyDate('1799'), throwsFormatException);
      expect(() => parseFamilyDate('01.01.${DateTime.now().year + 1}'), throwsFormatException);
      // Тошкент пешини: қайта ўқилганда ўша кун.
      final ms = familyDayMs(DateTime(2000, 1, 1));
      expect(FamilyPersonInfo(id: 'x', birthMs: ms).birthDate, DateTime(2000, 1, 1));
    });
  });

  group('«Ҳа, бу менман»', () {
    Map<String, dynamic> inv({String status = 'pending', bool family = false, bool other = false}) => {
          'ok': true,
          'inviteId': 'i1',
          'status': status,
          'inviterFirstName': 'Бобур',
          'nodeFirstName': 'Алишер',
          'relationCode': 'elder_brother',
          'alreadyInFamily': family,
          'boundToOtherPhone': other,
        };

    testWidgets('рақам тасдиқланмаган — «Ҳа» ўчиқ, Telegram тугмаси; тасдиқлангач — accept', (t) async {
      final api = FakeFamilyApi()
        ..invite = inv()
        ..phoneVerified = false;
      var verifyOpened = 0;
      await t.pumpWidget(famApp(FamilyClaimScreen(
        api: api,
        token: 'a' * 32,
        verifyPhone: (_) async {
          verifyOpened++;
          api.phoneVerified = true;
        },
      )));
      await t.pumpAndSettle();
      expect(find.textContaining('Бобур'), findsOneWidget);
      expect(find.textContaining(tr('kin_elder_brother').toLowerCase()), findsOneWidget);
      expect(t.widget<FilledButton>(find.descendant(of: _k('famn_claim_yes'), matching: find.byType(FilledButton))).onPressed, isNull);
      await t.tap(_k('famn_claim_verify'));
      await t.pumpAndSettle();
      expect(verifyOpened, 1);
      await t.tap(_k('famn_claim_yes'));
      await t.pumpAndSettle();
      expect(api.callsOf('respondTreeLinkInvite').single, {'token': 'a' * 32, 'inviteId': null, 'accept': true});
      expect(_k('famn_claim_done'), findsOneWidget);
    });

    testWidgets('сервер PHONE_NOT_VERIFIED — тасдиқлаш ойнаси, «Ҳа» яна ўчади', (t) async {
      final api = FakeFamilyApi()..invite = inv();
      api.errors['respondTreeLinkInvite'] = [treeErr('PHONE_NOT_VERIFIED', uz: 'Рақамни тасдиқланг')];
      await t.pumpWidget(famApp(FamilyClaimScreen(api: api, inviteId: 'i1')));
      await t.pumpAndSettle();
      await t.tap(_k('famn_claim_yes'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'Telegram орқали тасдиқлаш ойнаси');
      expect(_k('famn_claim_done'), findsNothing);
    });

    testWidgets('«Бу мен эмасман» — тасдиқ билан accept:false', (t) async {
      final api = FakeFamilyApi()..invite = inv();
      await t.pumpWidget(famApp(FamilyClaimScreen(api: api, inviteId: 'i1')));
      await t.pumpAndSettle();
      await t.tap(_k('famn_claim_no'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      expect(api.callsOf('respondTreeLinkInvite').single['accept'], isFalse);
      expect(_k('famn_claim_declined'), findsOneWidget);
    });

    testWidgets('аллақачон шу оилада / бошқа рақамга / муддати ўтган — тугмалар йўқ', (t) async {
      for (final (i, key) in [
        (inv(family: true), 'famn_claim_already_family'),
        (inv(other: true), 'famn_claim_not_for_you'),
        (inv(status: 'expired'), 'famn_claim_expired'),
        (inv(status: 'accepted'), 'famn_claim_used'),
      ]) {
        final api = FakeFamilyApi()..invite = i;
        await t.pumpWidget(famApp(FamilyClaimScreen(key: UniqueKey(), api: api, inviteId: 'i1')));
        await t.pumpAndSettle();
        expect(find.text(tr(key)), findsOneWidget, reason: key);
        expect(_k('famn_claim_yes'), findsNothing, reason: key);
      }
    });

    testWidgets('таклиф топилмади — сервер матни ва «Қайта уриниш»', (t) async {
      final api = FakeFamilyApi();
      api.errors['getTreeInvite'] = [treeErr('TREE_INVITE_NOT_FOUND', uz: 'Таклиф топилмади ёки ўчирилган.')];
      await t.pumpWidget(famApp(FamilyClaimScreen(api: api, token: 'b' * 32)));
      await t.pumpAndSettle();
      expect(find.text('Таклиф топилмади ёки ўчирилган.'), findsOneWidget);
      expect(find.text(tr('famn_retry')), findsOneWidget);
    });
  });

  group('тарих', () {
    TreeHistoryEntry e(String id, {String kind = 'add_relative', bool undone = false, bool? undoable, String undoneBy = '', String actorNode = 'b'}) =>
        TreeHistoryEntry.fromMap(id, {
          'type': 'add',
          'v': 2,
          'kind': kind,
          'componentId': 'c1',
          'actorUid': 'other',
          'actorNodeId': actorNode,
          'summary': 'x',
          'undone': undone,
          if (undoable != null) 'undoable': undoable,
          'undoneBy': undoneBy,
          'relation': {'anchorId': 'u', 'code': 'son'},
          'changes': [
            {'nodeId': 's', 'field': 'birthDate', 'before': '2015-02-01', 'after': '2015-03-01'},
          ],
        });

    testWidgets('ким, нима, олдин → кейин; «Бекор қилиш» фақат мумкин бўлса; бекор қилинган — белги', (t) async {
      final api = FakeFamilyApi();
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(famApp(TreeHistoryScreen(
        store: store,
        entries: Stream.value([
          e('h1'),
          e('h2', kind: 'claim', undoable: false),
          e('h3', undone: true, undoneBy: '998901234567'),
          e('h4', kind: 'undo', undoable: false),
        ]),
      )));
      await t.pumpAndSettle();
      expect(find.textContaining('Бобур · ${tr('famn_hist_add_relative')}'), findsWidgets);
      expect(find.textContaining('01.02.2015 → 01.03.2015'), findsWidgets);
      expect(find.textContaining('Рустам'), findsWidgets, reason: 'кимга нисбатан');
      expect(_k('famn_undo_h1'), findsOneWidget);
      expect(_k('famn_undo_h2'), findsNothing, reason: 'undoable:false');
      expect(_k('famn_undo_h3'), findsNothing);
      expect(find.text(tr('famn_hist_undone_you')), findsOneWidget);
      expect(_k('famn_hist_h4'), findsNothing, reason: 'undo ёзуви рўйхатда кўрсатилмайди');
      await t.tap(_k('famn_undo_h1'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      expect(api.callsOf('undoTreeOperation').single['historyId'], 'h1');
    });

    test('эски (v1) ёзув: type бўйича undo; v2 undoable:false — йўқ', () {
      final legacy = TreeHistoryEntry.fromMap('x', {'type': 'link', 'summary': 's'});
      expect(legacy.canUndo, isTrue);
      expect(TreeHistoryEntry.fromMap('x', {'type': 'delete'}).canUndo, isFalse);
      expect(TreeHistoryEntry.fromMap('x', {'type': 'add', 'v': 2, 'undoable': false}).canUndo, isFalse);
      expect(TreeHistoryEntry.fromMap('x', {'type': 'add', 'v': 2}).canUndo, isTrue);
      expect(TreeHistoryEntry.fromMap('x', {'type': 'add', 'v': 2, 'undone': true}).canUndo, isFalse);
    });
  });

  group('шажара (авлодлар)', () {
    testWidgets('сукут илдиз — ота; «N-авлод»; турмуш ўртоғи ёнида; placeholder йўқ', (t) async {
      final api = FakeFamilyApi()
        ..generationsRows = [
          {'id': 'f', 'gen': 0, 'parentIds': <String>[], 'pairIds': ['m'], 'isDescendant': true, 'name': 'Карим'},
          {'id': 'm', 'gen': 0, 'parentIds': <String>[], 'pairIds': ['f'], 'isDescendant': false, 'name': 'Гулнора'},
          {'id': 'me', 'gen': 1, 'parentIds': ['f', 'm'], 'pairIds': ['w'], 'isDescendant': true, 'name': 'Алишер'},
          {'id': 'w', 'gen': 1, 'parentIds': <String>[], 'pairIds': ['me'], 'isDescendant': false, 'name': 'Дилноза'},
          {'id': 'ph', 'gen': 1, 'parentIds': ['f'], 'pairIds': <String>[], 'isDescendant': true, 'isPlaceholder': true, 'hidden': true},
        ];
      final store = await readyStore(api);
      addTearDown(store.dispose);
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(famApp(FamilyGenerationsScreen(store: store, personal: _noPersonal)));
      await t.pumpAndSettle();
      expect(api.callsOf('getFamilyView').last['generationsRootId'], 'f');
      expect(api.callsOf('getFamilyView').last['knownFp'], isNull, reason: 'notModified бўлса авлодлар келмайди');
      expect(find.text(tr('famn_generation_n').replaceAll('{n}', '1')), findsOneWidget);
      expect(find.text(tr('famn_generation_n').replaceAll('{n}', '2')), findsOneWidget);
      expect(_k('famn_gen_partner_m'), findsOneWidget);
      expect(_k('famn_gen_person_m'), findsNothing, reason: 'жуфт — алоҳида қатор эмас');
      expect(_k('famn_gen_partner_w'), findsOneWidget);
      expect(_k('famn_gen_person_ph'), findsNothing);
      await t.tap(_k('famn_root_me'));
      await t.pumpAndSettle();
      expect(api.callsOf('getFamilyView').last['generationsRootId'], 'me');
    });
  });

  group('таклиф', () {
    testWidgets('Telegram: t.me/share ҳаволаси; бонус ёзуви фақат яқин қариндошда', (t) async {
      final api = FakeFamilyApi()..sendResult = {'ok': true, 'inviteId': 'i1', 'url': 'https://master-taxi-gurlan.web.app/i/${'c' * 32}'};
      final store = await readyStore(api);
      addTearDown(store.dispose);
      String? opened;
      late BuildContext ctx;
      await t.pumpWidget(famApp(Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      unawaited(showFamilyInviteSheet(ctx, api: api, person: store.view!.byId('b')!, openUrl: (u) async {
        opened = u;
        return true;
      }));
      await t.pumpAndSettle();
      expect(_k('famn_invite_bonus'), findsOneWidget, reason: 'ука — бонус қариндошлиги');
      await t.tap(_k('famn_invite_tg'));
      await t.pumpAndSettle();
      expect(api.callsOf('sendTreeLinkInvite').single, {'nodeId': 'b', 'channel': 'telegram'});
      expect(opened, startsWith('https://t.me/share/url?url=https%3A%2F%2Fmaster-taxi-gurlan.web.app%2Fi%2F'));

      unawaited(showFamilyInviteSheet(ctx, api: api, person: store.view!.byId('u')!));
      await t.pumpAndSettle();
      expect(_k('famn_invite_bonus'), findsNothing, reason: 'амаки — бонус йўқ');
    });

    testWidgets('AVA push: нотўғри рақам — хато; тўғриси — toPhone', (t) async {
      final api = FakeFamilyApi();
      final store = await readyStore(api);
      addTearDown(store.dispose);
      late BuildContext ctx;
      await t.pumpWidget(famApp(Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      unawaited(showFamilyInviteSheet(ctx, api: api, person: store.view!.byId('b')!));
      await t.pumpAndSettle();
      await t.tap(_k('famn_invite_ava'));
      await t.pumpAndSettle();
      await t.enterText(_k('famn_invite_phone'), '123');
      await t.tap(_k('famn_invite_ava_send'));
      await t.pumpAndSettle();
      expect(find.text(tr('famn_err_phone')), findsOneWidget);
      expect(api.callsOf('sendTreeLinkInvite'), isEmpty);
      await t.enterText(_k('famn_invite_phone'), '+998 90 111 22 33');
      await t.tap(_k('famn_invite_ava_send'));
      await t.pumpAndSettle();
      expect(api.callsOf('sendTreeLinkInvite').single, {'nodeId': 'b', 'channel': 'ava', 'toPhone': '998901112233'});
    });
  });
}
