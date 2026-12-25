// S5 «AVA оилавий тармоғи» — оилавий хабарлар, альбом, робот (илова). Сохта [FamilyMessagesApi] (чақирувлар ёзилади),
// ҳақиқий uz_Cyrl матнлари. Қоидалар (олувчилар, чегара, push) СЕРВЕРДА — бу ерда фақат илова шартномаси:
// қайси callable қандай аргумент билан чақирилади, нима кўрсатилади, нима кўрсатилмайди.

import 'dart:typed_data';

import 'package:ava_gurlan/features/assistant/digest/ava_digest_model.dart';
import 'package:ava_gurlan/features/assistant/floating/ava_bubble_messages.dart';
import 'package:ava_gurlan/features/relatives/data/family_api.dart';
import 'package:ava_gurlan/features/relatives/data/family_messages_api.dart';
import 'package:ava_gurlan/features/relatives/screens/family_message_compose_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_message_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_messages_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/family_robot_settings_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/relatives_screen.dart';
import 'package:ava_gurlan/models/relative_event.dart';
import 'package:ava_gurlan/models/relative_person.dart';
import 'package:ava_gurlan/models/tree_link_invite.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_network_test_support.dart';

const _me = '998901234567';
Finder _k(String k) => find.byKey(ValueKey(k));

class FakeMessagesApi implements FamilyMessagesApi {
  final calls = <(String, Map<String, dynamic>)>[];
  FamilySettingsState settings = const FamilySettingsState(
    features: {'messages': true, 'albums': true, 'robotBirthdays': true, 'robotCeremonies': true},
  );
  List<FamilyMessageItem> items = const [];
  final messages = <String, FamilyMessage>{};
  final photoList = <String, List<FamilyPhoto>>{};
  Map<String, dynamic> previewResult = const {'ok': true, 'withAccount': 3, 'withoutAccount': 2, 'total': 5};
  Map<String, dynamic> confirmationsResult = const {'confirmed': []};
  int unread = 0;

  Iterable<Map<String, dynamic>> callsOf(String n) => calls.where((c) => c.$1 == n).map((c) => c.$2);

  Future<Map<String, dynamic>> _do(String n, Map<String, dynamic> a, [Map<String, dynamic> r = const {'ok': true}]) async {
    calls.add((n, a));
    return r;
  }

  @override
  Future<Map<String, dynamic>> preview(Map<String, dynamic> args) => _do('preview', args, previewResult);
  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> args) async {
    final e = sendError;
    if (e != null) {
      calls.add(('send', args));
      throw e;
    }
    return _do('send', args, {'ok': true, 'messageId': 'm9'});
  }

  /// Сервер хатоси (масалан, §17в FAMILY_MSG_DAILY_LIMIT) — `send` шуни отади.
  Object? sendError;
  @override
  Future<Map<String, dynamic>> update(Map<String, dynamic> args) => _do('update', args);
  @override
  Future<Map<String, dynamic>> cancel(Map<String, dynamic> args) => _do('cancel', args);
  @override
  Future<Map<String, dynamic>> confirm(String messageId) => _do('confirm', {'messageId': messageId});
  @override
  Future<Map<String, dynamic>> confirmations(String messageId) => _do('confirmations', {'messageId': messageId}, confirmationsResult);
  @override
  Future<Map<String, dynamic>> addPhotos(Map<String, dynamic> args) =>
      _do('addPhotos', args, {'ok': true, 'added': (args['files'] as List).length});
  @override
  Future<Map<String, dynamic>> removePhoto(Map<String, dynamic> args) => _do('removePhoto', args);
  @override
  Future<FamilySettingsState> getSettings() async {
    calls.add(('getSettings', const {}));
    return settings;
  }

  @override
  Future<FamilyRobotSettings> setSettings(Map<String, dynamic> patch) async {
    calls.add(('setSettings', patch));
    final s = settings.settings;
    final next = FamilyRobotSettings(
      bdMode: patch['bdMode'] as String? ?? s.bdMode,
      bdDayOf: patch['bdDayOf'] as bool? ?? s.bdDayOf,
      ceremonyMode: patch['ceremonyMode'] as String? ?? s.ceremonyMode,
      msgPush: patch['msgPush'] as bool? ?? s.msgPush,
    );
    settings = FamilySettingsState(settings: next, features: settings.features);
    return next;
  }

  @override
  Future<List<FamilyMessageItem>> myMessages(String uid, {int limit = 30}) async => items;
  @override
  Future<int> unreadCount(String uid, {int limit = 5}) async => unread;
  @override
  Future<FamilyMessage?> message(String messageId) async => messages[messageId];
  @override
  Future<List<FamilyMessageEvent>> history(String messageId, {int limit = 30}) async => const [];
  @override
  Future<List<FamilyPhoto>> photos(String messageId, {int limit = 60}) async => photoList[messageId] ?? const [];
  @override
  Future<void> markRead(String messageId, String uid) async => calls.add(('markRead', {'messageId': messageId, 'uid': uid}));
  @override
  Future<String> uploadPhoto({required String messageId, required String uid, required String name, required Uint8List bytes}) async {
    calls.add(('upload', {'messageId': messageId, 'uid': uid, 'name': name, 'bytes': bytes.length}));
    return 'family_albums/$messageId/${familyUploaderKey(uid)}/$name';
  }

  @override
  Future<String> photoUrl(String path) async => '';
}

FamilyMessageItem _item(String id, {String role = 'recipient', String type = 'wedding', String title = 'Тўйга таклиф', bool read = false,
        bool confirmed = false, String status = 'active'}) =>
    FamilyMessageItem.fromMap({
      'messageId': id,
      'role': role,
      'active': true,
      'confirmed': confirmed,
      'readAt': read ? 1 : null,
      'summary': {'type': type, 'title': title, 'status': status, 'version': 1, 'authorFirstName': 'Гулнора', 'authorNodeId': 'm'},
    })!;

FamilyMessage _msg(String id, {String type = 'wedding', String title = 'Тўйга таклиф', int confirmed = 0, int recipients = 4, String status = 'active'}) =>
    FamilyMessage.fromMap(id, {
      'type': type,
      'title': title,
      'text': 'Келинглар',
      'status': status,
      'version': 2,
      'authorNodeId': 'm',
      'authorFirstName': 'Гулнора',
      'recipientCount': recipients,
      'confirmedCount': confirmed,
      'photoCount': 0,
      'eventAt': DateTime(2027, 6, 1, 18).millisecondsSinceEpoch,
      'timeKnown': true,
      'place': {'text': 'Гурлан, «Нурафшон»'},
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RelativesScreen.resetTreeEnsuredForTest();
    RelativesScreen.resetFeaturesCacheForTest();
  });

  group('соф', () {
    test('uploaderKey = sha256(uid)[0:16] (сервер uploaderKeyOf билан бир хил вектор)', () {
      expect(familyUploaderKey(_me), '172443bcef1ac1d3');
      expect(familyUploaderKey(_me).length, 16);
    });

    test('файл номи — сервер/rules қолипи [A-Za-z0-9_-]{8,40}.jpg (узун/қисқа opId, чегара)', () {
      final re = RegExp(r'^[A-Za-z0-9_-]{8,40}\.jpg$');
      for (final op in ['app-1a2b-xyz', 'a', 'x' * 128, 'app.with:dots-and_more']) {
        for (final i in [0, 9, 19]) {
          expect(re.hasMatch(familyPhotoFileName(op, i)), isTrue, reason: '$op/$i → ${familyPhotoFileName(op, i)}');
        }
      }
      expect(familyPhotoFileName('app-1', 0) == familyPhotoFileName('app-1', 1), isFalse);
    });

    test('олувчи ёзуви: бузуқ — null; номаълум тур — other; ўқилмаган фақат муаллиф эмас', () {
      expect(FamilyMessageItem.fromMap({'summary': {}}), isNull);
      expect(_item('a', type: 'zzz').type, 'other');
      expect(_item('a').unread, isTrue);
      expect(_item('a', role: 'author').unread, isFalse);
      expect(_item('a', read: true).unread, isFalse);
    });

    test('эски «Саналар» → хабар шакли: учрашув → йиғин, бошқаси → «Бошқа»; ўтган сана бўш қолади (ёзиш экрани)', () {
      final meet = familyPrefillFromOldEvent(RelativeEvent(id: 'e', title: ' Йиғин ', date: DateTime(2011, 5, 5), repeatYearly: true, type: RelativeEventType.meeting, place: 'Уй'));
      expect([meet.type, meet.title, meet.place], ['gathering', 'Йиғин', 'Уй']);
      expect(meet.date!.isBefore(DateTime.now().subtract(const Duration(days: 1))), isFalse, reason: 'ҳар йили — навбатдаги сана');
      final mem = familyPrefillFromOldEvent(RelativeEvent(id: 'e', title: 'Т' * 200, date: DateTime(2011, 5, 5), type: RelativeEventType.memorial));
      expect(mem.type, 'other');
      expect(mem.title.length, kFamilyTitleMax);
    });

    test('«Бугун AVA\'да»: робот бандлари бор — эски туғилган кун қаторлари йўқ; бузуқ банд ташланади', () {
      final p = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'birthdays': [
            {'personId': 'x', 'daysLeft': 3},
          ],
        },
        'family': {
          'date': '2027-01-01',
          'items': [
            {'k': 'bd', 'key': 'bd_n1', 'nodeId': 'n1', 'name': 'Бобур', 'code': 'younger_brother', 'daysLeft': 0},
            {'k': 'cer', 'key': 'cer_m1', 'messageId': 'm1', 'type': 'condolence', 'title': 'Йил оши', 'daysLeft': 3, 'calm': true},
            {'k': 'bd', 'key': '', 'daysLeft': 1},
            {'k': 'cer', 'key': 'cer_x', 'daysLeft': 1},
          ],
        },
      });
      expect(p.family.length, 2);
      final rows = avaDigestWaitingRows(p);
      expect(rows.map((r) => r.id), ['fam_bd_n1', 'fam_cer_m1']);
      expect(rows.first.textKey, 'digest_w_fam_bd_today');
      expect(rows.last.action, const AvaDigestAction('screen', 'relatives_message', {'messageId': 'm1'}));
      // Эски сервер (family йўқ) — эски қатор эскидек.
      final old = AvaDigestPersonal.fromMap({
        'ok': true,
        'enabled': true,
        'waiting': {
          'birthdays': [
            {'personId': 'x', 'daysLeft': 3},
          ],
        },
      });
      expect(avaDigestWaitingRows(old).map((r) => r.id), ['bd_x']);
    });

    test('робот пуфакчаси: ўқилмаган бор — сони; йўқ — биринчи робот банди; ҳеч нарса — null', () {
      expect(avaFamilyMessage(2, const [])!.id, 'family_unread:2');
      expect(avaFamilyMessage(2, const [])!.target, AvaBubbleMessageTarget.familyMessages);
      const cer = AvaFamilyItem(kind: 'cer', key: 'cer_m1', daysLeft: 1, messageId: 'm1', title: 'Тўй');
      final m = avaFamilyMessage(0, const [cer])!;
      expect([m.kind, m.target, m.targetId], [AvaBubbleMessageKind.family, AvaBubbleMessageTarget.familyMessages, 'm1']);
      const bd = AvaFamilyItem(kind: 'bd', key: 'bd_n1', daysLeft: 0, name: 'Бобур');
      expect(avaFamilyMessage(0, const [bd])!.target, AvaBubbleMessageTarget.relatives);
      expect(avaFamilyMessage(0, const []), isNull);
    });
  });

  group('экранлар', () {
    Future<(FakeMessagesApi, FakeFamilyApi)> pumpRelatives(WidgetTester t,
        {FakeMessagesApi? msgs, Future<List<RelativeEvent>> Function()? oldEvents}) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = FakeFamilyApi();
      final store = await readyStore(api);
      addTearDown(store.dispose);
      final m = msgs ?? FakeMessagesApi();
      await t.pumpWidget(famApp(RelativesScreen(
        phone: _me,
        store: store,
        personal: Stream.value(const <RelativePerson>[]),
        incomingInvites: Stream.value(const <TreeLinkInvite>[]),
        messagesApi: m,
        oldEvents: oldEvents ?? () async => const [],
      )));
      await t.pumpAndSettle();
      return (m, api);
    }

    testWidgets('«Оилавий хабарлар» карточкаси — фақат сервер очиқ деса (features.messages)', (t) async {
      await pumpRelatives(t);
      expect(_k('fam_msg_open'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      RelativesScreen.resetFeaturesCacheForTest();
      RelativesScreen.resetTreeEnsuredForTest();
      final off = FakeMessagesApi()..settings = const FamilySettingsState(features: {'messages': false});
      await pumpRelatives(t, msgs: off);
      expect(_k('fam_msg_open'), findsNothing);
    });

    testWidgets('эски «Саналар»: хабарлар очиқ — рўйхат; танланганлар ёзиш экранида олдиндан тўлдирилган, ўзи юборилмайди', (t) async {
      final (m, _) = await pumpRelatives(t,
          oldEvents: () async => [RelativeEvent(id: 'e1', title: 'Бувимнинг йил оши', date: DateTime(2011, 5, 5), repeatYearly: true)]);
      expect(_k('famn_old_dates'), findsOneWidget);
      await t.tap(_k('famn_old_date_e1'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_old_dates_add'));
      await t.pumpAndSettle();
      expect(find.byType(FamilyMessageComposeScreen), findsOneWidget);
      expect(find.text('Бувимнинг йил оши'), findsOneWidget);
      expect(m.callsOf('send'), isEmpty, reason: 'олувчиларни одам ўзи танлайди');
    });

    testWidgets('эски «Саналар»: хабарлар ёпиқ — рўйхат кўрсатилмайди (белги ҳам қўйилмайди)', (t) async {
      final off = FakeMessagesApi()..settings = const FamilySettingsState(features: {'messages': false});
      await pumpRelatives(t,
          msgs: off, oldEvents: () async => [RelativeEvent(id: 'e1', title: 'Тўй', date: DateTime(2011, 5, 5), repeatYearly: true)]);
      expect(_k('famn_old_dates'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('family_old_dates_shown_v1_$_me'), isNull);
    });

    Future<FakeMessagesApi> pumpList(WidgetTester t, FakeMessagesApi m, {String? open}) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = await readyStore(FakeFamilyApi());
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyMessagesScreen(store: store, api: m, openMessageId: open)));
      await t.pumpAndSettle();
      return m;
    }

    testWidgets('рўйхат: бўш — матн; хабар — тур, сарлавҳа, юборувчи; бекор — белги; босилса тафсилот ва readAt', (t) async {
      await pumpList(t, FakeMessagesApi());
      expect(_k('fam_msg_empty'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      final m = FakeMessagesApi()
        ..items = [_item('m1'), _item('m2', status: 'cancelled', title: 'Йиғин', type: 'gathering', read: true)]
        ..messages['m1'] = _msg('m1');
      await pumpList(t, m);
      expect(find.text('Тўйга таклиф'), findsOneWidget);
      expect(find.text(tr('fam_msg_from').replaceAll('{name}', 'Гулнора')), findsOneWidget);
      expect(find.text('${tr('fam_msg_from').replaceAll('{name}', 'Гулнора')} · ${tr('fam_msg_cancelled')}'), findsOneWidget);
      await t.tap(_k('fam_msg_m1'));
      await t.pumpAndSettle();
      expect(find.byType(FamilyMessageScreen), findsOneWidget);
      expect(m.callsOf('markRead').single, {'messageId': 'm1', 'uid': _me});
    });

    testWidgets('олувчи: «Тасдиқлайман» → confirm (бир марта), кейин «Сиз тасдиқладингиз»; тўйда AI табрик тугмаси', (t) async {
      final m = FakeMessagesApi()
        ..items = [_item('m1')]
        ..messages['m1'] = _msg('m1');
      await pumpList(t, m, open: 'm1');
      expect(_k('fam_msg_confirm_count'), findsNothing, reason: 'N/M — фақат муаллифга');
      expect(_k('fam_msg_edit_btn'), findsNothing);
      expect(_k('fam_msg_greet_ai'), findsOneWidget);
      expect(find.textContaining('Гурлан, «Нурафшон»'), findsWidgets);
      m.items = [_item('m1', confirmed: true, read: true)];
      await t.tap(_k('fam_msg_confirm_btn'));
      await t.pumpAndSettle();
      expect(m.callsOf('confirm').single, {'messageId': 'm1'});
      expect(_k('fam_msg_confirm_btn'), findsNothing);
      expect(_k('fam_msg_confirmed'), findsOneWidget);
    });

    testWidgets('таъзия: табрик тугмаси йўқ; бекор қилинган — «Тасдиқлайман» йўқ, белги бор', (t) async {
      final m = FakeMessagesApi()
        ..items = [_item('c1', type: 'condolence'), _item('w1', status: 'cancelled')]
        ..messages['c1'] = _msg('c1', type: 'condolence', title: 'Таъзия')
        ..messages['w1'] = _msg('w1', status: 'cancelled');
      await pumpList(t, m, open: 'c1');
      expect(_k('fam_msg_greet_ai'), findsNothing);
      expect(_k('fam_msg_confirm_btn'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await pumpList(t, m, open: 'w1');
      expect(_k('fam_msg_cancelled_banner'), findsOneWidget);
      expect(_k('fam_msg_confirm_btn'), findsNothing);
      expect(_k('fam_msg_greet_ai'), findsNothing);
      expect(_k('fam_album_add'), findsNothing, reason: 'бекор қилинган хабарга расм қўшилмайди');
    });

    testWidgets('муаллиф: «Тасдиқлади: 2/4» → рўйхат (исм шажарадан); бекор қилиш — сабаб билан cancel', (t) async {
      final m = FakeMessagesApi()
        ..items = [_item('m1', role: 'author')]
        ..messages['m1'] = _msg('m1', confirmed: 2, recipients: 4)
        ..confirmationsResult = {
          'confirmed': [
            {'nodeId': 'b', 'atMs': DateTime(2027, 1, 2).millisecondsSinceEpoch},
            {'nodeId': 'gone', 'atMs': null},
          ],
        };
      await pumpList(t, m, open: 'm1');
      expect(find.text(tr('fam_msg_confirm_count').replaceAll('{n}', '2').replaceAll('{m}', '4')), findsOneWidget);
      expect(_k('fam_msg_confirm_btn'), findsNothing);
      expect(_k('fam_msg_greet_ai'), findsNothing, reason: 'ўзига табрик ёзмайди');
      await t.tap(_k('fam_msg_confirm_count'));
      await t.pumpAndSettle();
      expect(find.text('Бобур'), findsOneWidget);
      expect(find.text(tr('famn_no_name')), findsOneWidget);
      Navigator.of(t.element(_k('fam_confirm_sheet'))).pop();
      await t.pumpAndSettle();
      await t.tap(_k('fam_msg_cancel_btn'));
      await t.pumpAndSettle();
      await t.enterText(_k('fam_cancel_reason'), 'Об-ҳаво');
      await t.tap(_k('fam_cancel_yes'));
      await t.pumpAndSettle();
      final c = m.callsOf('cancel').single;
      expect([c['messageId'], c['reason']], ['m1', 'Об-ҳаво']);
      expect('${c['opId']}'.length >= 4, isTrue);
    });

    testWidgets('альбом: олувчи расм қўшади — Storage йўли ўз калити остида, addPhotos шу номлар билан; ўз расмини ўчиради', (t) async {
      final m = FakeMessagesApi()
        ..items = [_item('a1', type: 'album')]
        ..messages['a1'] = _msg('a1', type: 'album')
        ..photoList['a1'] = const [
          FamilyPhoto(id: 'p1', path: 'family_albums/a1/k/p1.jpg', uploaderNodeId: 'me'),
          FamilyPhoto(id: 'p2', path: 'family_albums/a1/k/p2.jpg', uploaderNodeId: 'b'),
        ];
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = await readyStore(FakeFamilyApi());
      addTearDown(store.dispose);
      await t.pumpWidget(famApp(FamilyMessageScreen(
        store: store,
        api: m,
        messageId: 'a1',
        pickPhotos: (max) async => [Uint8List(10), Uint8List(20)],
      )));
      await t.pumpAndSettle();
      await t.tap(_k('fam_album_add'));
      await t.pumpAndSettle();
      final ups = m.callsOf('upload').toList();
      expect(ups.length, 2);
      final add = m.callsOf('addPhotos').single;
      expect([for (final f in add['files'] as List) (f as Map)['name']], [for (final u in ups) u['name']]);
      expect(add['messageId'], 'a1');
      await t.longPress(_k('fam_photo_p2'));
      await t.pumpAndSettle();
      expect(_k('famn_confirm'), findsNothing, reason: 'бегона расм — ўчириш таклиф қилинмайди');
      await t.longPress(_k('fam_photo_p1'));
      await t.pumpAndSettle();
      await t.tap(_k('famn_confirm_yes'));
      await t.pumpAndSettle();
      expect(m.callsOf('removePhoto').single['photoId'], 'p1');
    });

    Future<(FakeMessagesApi, FamilyMessageComposeScreen)> pumpCompose(WidgetTester t,
        {FamilyMessage? edit, FamilyComposePrefill? prefill}) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = await readyStore(FakeFamilyApi());
      addTearDown(store.dispose);
      final m = FakeMessagesApi();
      final w = FamilyMessageComposeScreen(store: store, api: m, edit: edit, prefill: prefill);
      await t.pumpWidget(famApp(w));
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      return (m, w);
    }

    testWidgets('ёзиш: «Яқин оилам» сукут, олувчи сони серверда; сарлавҳасиз/санасиз — юборилмайди; бир opId', (t) async {
      final (m, _) = await pumpCompose(t);
      expect(m.callsOf('preview').single['sides'], ['close']);
      expect(find.text(tr('fam_msg_preview').replaceAll('{n}', '3')), findsOneWidget);
      expect(find.text(tr('fam_msg_preview_without').replaceAll('{n}', '2')), findsOneWidget);
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      expect(find.text(tr('fam_msg_err_title')), findsOneWidget);
      await t.enterText(_k('fam_msg_field_title'), 'Ўғлимизнинг тўйи');
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      expect(find.text(tr('fam_msg_err_date')), findsOneWidget, reason: 'тўйга сана керак');
      expect(m.callsOf('send'), isEmpty);
      // Альбомга сана керак эмас.
      await t.tap(_k('fam_type_album'));
      await t.pumpAndSettle();
      expect(_k('fam_msg_field_date'), findsNothing);
      await t.tap(_k('fam_side_father'));
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      expect(m.callsOf('preview').last['sides'], ['close', 'father']);
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      final s = m.callsOf('send').single;
      expect([s['type'], s['title'], s['sides'], s.containsKey('eventAtMs')], ['album', 'Ўғлимизнинг тўйи', ['close', 'father'], false]);
    });

    testWidgets('ёзиш олдиндан тўлдирилган (эски сана): сана бор — тўйга eventAtMs ва timeKnown:false юборилади', (t) async {
      final next = DateTime.now().add(const Duration(days: 20));
      final (m, _) = await pumpCompose(t, prefill: FamilyComposePrefill(type: 'wedding', title: 'Тўй', date: next, place: 'Уй'));
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      final s = m.callsOf('send').single;
      final at = DateTime.fromMillisecondsSinceEpoch(s['eventAtMs'] as int);
      expect([at.year, at.month, at.day, at.hour], [next.year, next.month, next.day, 12]);
      expect(s['timeKnown'], false);
      expect(s['place'], {'text': 'Уй'});
    });

    testWidgets('§17в кунлик чегара (FAMILY_MSG_DAILY_LIMIT): сервер матни фойдаланувчи тилида, экран ёпилмайди, код кўрсатилмайди',
        (t) async {
      final next = DateTime.now().add(const Duration(days: 20));
      final (m, _) = await pumpCompose(t, prefill: FamilyComposePrefill(type: 'wedding', title: 'Тўй', date: next, place: 'Уй'));
      m.sendError = FirebaseFunctionsException(code: 'resource-exhausted', message: 'x', details: {
        'code': 'FAMILY_MSG_DAILY_LIMIT',
        'limit': 50,
        'messages': {
          'uz_Cyrl': 'Бугунги оилавий хабарлар чегарасига етдингиз. Эртага қайта юборинг.',
          'uz_Latn': 'Bugungi oilaviy xabarlar çegarasiga yetdingiz. Ertaga qayta yuboring.',
          'ru': 'Достигнут дневной лимит семейных сообщений. Отправьте завтра.',
        },
      });
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      expect(m.callsOf('send').length, 1);
      expect(find.text('Бугунги оилавий хабарлар чегарасига етдингиз. Эртага қайта юборинг.'), findsOneWidget);
      expect(find.textContaining('FAMILY_MSG_DAILY_LIMIT'), findsNothing);
      expect(_k('fam_msg_submit'), findsOneWidget, reason: 'ёзиш экрани очиқ қолади');
      expect(familyErrorCode(m.sendError!), 'FAMILY_MSG_DAILY_LIMIT');
      expect(familyServerMessage(m.sendError!, 'ru'), 'Достигнут дневной лимит семейных сообщений. Отправьте завтра.');
      expect(familyServerMessage(m.sendError!, 'uz_Latn'), startsWith('Bugungi'));
    });

    testWidgets('таҳрир: фақат ўзгарган майдон + expectedVersion; ўзгариш йўқ — серверга бормайди', (t) async {
      final (m, _) = await pumpCompose(t, edit: _msg('m1'));
      expect(_k('fam_type_wedding'), findsNothing, reason: 'турни таҳрирлаб бўлмайди');
      expect(_k('fam_side_close'), findsNothing);
      await t.enterText(_k('fam_msg_field_place'), 'Урганч, «Хоразм»');
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      final u = m.callsOf('update').single;
      expect([u['messageId'], u['expectedVersion'], u['patch']], [
        'm1',
        2,
        {
          'place': {'text': 'Урганч, «Хоразм»'},
        },
      ]);
      await t.pumpWidget(const SizedBox());
      final (m2, _) = await pumpCompose(t, edit: _msg('m1'));
      await t.tap(_k('fam_msg_submit'));
      await t.pumpAndSettle();
      expect(m2.callsOf('update'), isEmpty);
    });

    testWidgets('робот созламалари: «Ўчиқ» → bdMode off ва «ўша куни» ўчади; хабар push\'и — msgPush', (t) async {
      final m = FakeMessagesApi();
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(famApp(FamilyRobotSettingsScreen(api: m)));
      await t.pumpAndSettle();
      expect(find.text(tr('fam_set_robot_time')), findsOneWidget);
      await t.tap(_k('fam_set_bd_off'));
      await t.pumpAndSettle();
      expect(m.callsOf('setSettings').single, {'bdMode': 'off'});
      final dayOf = t.widget<SwitchListTile>(_k('fam_set_bd_dayof'));
      expect(dayOf.onChanged, isNull);
      await t.tap(_k('fam_set_msg_push'));
      await t.pumpAndSettle();
      expect(m.callsOf('setSettings').last, {'msgPush': false});
    });
  });
}
