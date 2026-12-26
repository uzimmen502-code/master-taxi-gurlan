// «Telegram'да улашиш» варағи ва профил қатори (эга 2026-12-26). Бонус ёзуви ФАҚАТ сервер шу фойдаланувчи учун
// «ёқилган» деганда; ўчиқда — оддий «дўстларингизга юборинг» матни, ўша икки тугма. Матнлар — ҳақиқий uz_Cyrl файли.
import 'dart:async';
import 'dart:io';

import 'package:ava_gurlan/features/invite_bonus/data/invite_bonus_api.dart';
import 'package:ava_gurlan/features/invite_bonus/data/invite_link_cache.dart';
import 'package:ava_gurlan/features/invite_bonus/widgets/invite_share_row.dart';
import 'package:ava_gurlan/features/invite_bonus/widgets/invite_share_sheet.dart';
import 'package:ava_gurlan/features/profile/widgets/cabinet_ui.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../relatives/family_network_test_support.dart';

const _phone = '998901234567';
const _url = 'https://master-taxi-gurlan.web.app/r/abcdefghjk';
const _shareText = 'AVA иловасини юклаб олинг';

InviteLinkState _state({bool enabled = true, int? amount = 5000, int? max = 20, int rewarded = 3}) => InviteLinkState(
      code: 'abcdefghjk',
      url: _url,
      enabled: enabled,
      amount: enabled ? amount : null,
      maxPerInviter: enabled ? max : null,
      rewardedCount: rewarded,
    );

class _Api implements InviteBonusApi {
  _Api([InviteLinkState? state]) : state = state ?? _state();

  int calls = 0;
  Object? error;
  InviteLinkState state;
  Completer<void>? gate;

  @override
  Future<InviteLinkState> getMyInviteLink() async {
    calls++;
    final g = gate;
    if (g != null) await g.future;
    final e = error;
    if (e != null) throw e;
    return state;
  }

  @override
  Future<Object?> claimInvite(String code) => throw UnimplementedError();
}

/// Қурилма кешига тайёр ҳолат ([age] — қанча аввал олинган).
void _cache(InviteLinkState state, {String owner = _phone, Duration age = Duration.zero}) {
  InviteLinkCache.current.value = InviteLinkSnapshot(
    owner: owner,
    atMs: DateTime.now().subtract(age).millisecondsSinceEpoch,
    state: state,
  );
}

String _text(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;

/// Варақдаги ҳамма матн (бонус сўзи йўқлигини текшириш учун).
String _sheetTexts(WidgetTester t) => t
    .widgetList<Text>(find.descendant(of: find.byKey(const ValueKey('invb_sheet')), matching: find.byType(Text)))
    .map((w) => w.data ?? '')
    .join(' | ');

Widget _opener({
  required _Api api,
  String phone = _phone,
  Future<bool> Function(String url)? openUrl,
  Future<bool> Function(String text)? shareText,
  Future<void> Function(String text)? copyText,
  VoidCallback? onNeedPhone,
}) =>
    famApp(Scaffold(
      body: Builder(
        builder: (c) => Center(
          child: TextButton(
            key: const ValueKey('open'),
            onPressed: () => showInviteShareSheet(
              c,
              phone: phone,
              api: api,
              openUrl: openUrl,
              shareText: shareText,
              copyText: copyText,
              onNeedPhone: onNeedPhone,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));

Future<void> _open(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('open')));
  await t.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    InviteLinkCache.resetForTest();
  });
  tearDown(InviteLinkCache.resetForTest);

  group('варақ: бонус ёқилган', () {
    testWidgets('сарлавҳа, сумма, шартлар (чегара билан), «Сиз таклиф қилганлар», икки тугма', (t) async {
      final api = _Api();
      await t.pumpWidget(_opener(api: api));
      await _open(t);
      expect(api.calls, 1, reason: 'варақ ҳар очилганда сервердан янгилайди');
      expect(_text(t, 'invb_sheet_title'), 'Дўстларни таклиф қилинг — бонус олинг');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('invb_sheet_bonus')),
          matching: find.text('Ҳаволангиз орқали келган ҳар бир янги фойдаланувчи учун 5 000 сўм бонус'),
        ),
        findsOneWidget,
      );
      final conditions = _text(t, 'invb_sheet_conditions');
      expect(conditions, contains(tr('invb_conditions')));
      expect(conditions, contains('Энг кўпи 20 та таклиф учун.'));
      expect(conditions, contains(tr('invb_conditions_self')));
      // Эга 2026-12-26: таклиф бонуси фақат Супермаркетда сарфланади — шартлар ичида айтилади.
      expect(conditions, contains('Бонус Супермаркетда сарфланади.'));
      expect(_text(t, 'invb_sheet_count'), 'Сиз таклиф қилганлар: 3');
      expect(find.descendant(of: find.byKey(const ValueKey('invb_sheet_tg')), matching: find.text("Telegram'да улашиш")),
          findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('invb_sheet_copy')), matching: find.text('Ҳаволани нусхалаш')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('invb_sheet_body_off')), findsNothing);
    });

    testWidgets('чегара номаълум — «Энг кўпи…» жумласи йўқ; ҳали ҳеч ким келмаган — сон кўрсатилмайди', (t) async {
      await t.pumpWidget(_opener(api: _Api(_state(max: null, rewarded: 0))));
      await _open(t);
      final conditions = _text(t, 'invb_sheet_conditions');
      expect(conditions, contains(tr('invb_conditions')));
      expect(conditions, isNot(contains('Энг кўпи')));
      expect(conditions, isNot(contains('{max}')));
      expect(find.byKey(const ValueKey('invb_sheet_count')), findsNothing);
    });

    testWidgets('Telegram тугмаси: t.me/share ҳаволаси тўғри кодланган (ҳавола бир марта), варақ ёпилади', (t) async {
      final opened = <String>[];
      final shared = <String>[];
      await t.pumpWidget(_opener(
        api: _Api(),
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
        shareText: (s) async {
          shared.add(s);
          return true;
        },
      ));
      await _open(t);
      await t.tap(find.byKey(const ValueKey('invb_sheet_tg')));
      await t.pumpAndSettle();
      expect(opened.single,
          'https://t.me/share/url?url=${Uri.encodeComponent(_url)}&text=${Uri.encodeComponent(_shareText)}');
      expect(opened.single,
          startsWith('https://t.me/share/url?url=https%3A%2F%2Fmaster-taxi-gurlan.web.app%2Fr%2Fabcdefghjk&text='));
      final q = Uri.parse(opened.single).queryParameters;
      expect(q['url'], _url);
      expect(q['text'], _shareText);
      expect(q['text'], isNot(contains('http')), reason: 'ҳавола матнда такрорланмайди');
      expect(shared, isEmpty, reason: 'Telegram очилди — заҳира йўл ишлатилмайди');
      expect(find.byKey(const ValueKey('invb_sheet')), findsNothing);
    });

    testWidgets('Telegram очилмади → тизим улашиш ойнаси (матн + ҳавола); у ҳам бўлмаса — варақда хабар', (t) async {
      final shared = <String>[];
      var shareOk = true;
      await t.pumpWidget(_opener(
        api: _Api(),
        openUrl: (_) async => false,
        shareText: (s) async {
          shared.add(s);
          return shareOk;
        },
      ));
      await _open(t);
      await t.tap(find.byKey(const ValueKey('invb_sheet_tg')));
      await t.pumpAndSettle();
      expect(shared.single, '$_shareText:\n$_url');
      expect(find.byKey(const ValueKey('invb_sheet')), findsNothing);

      shareOk = false;
      await _open(t);
      await t.tap(find.byKey(const ValueKey('invb_sheet_tg')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('invb_sheet')), findsOneWidget, reason: 'улашилмади — варақ очиқ қолади');
      expect(_text(t, 'invb_sheet_share_failed'), tr('app_share_failed'));
    });

    testWidgets('«Ҳаволани нусхалаш»: фақат ҳавола нусхаланади, тугма «Ҳавола нусхаланди» бўлади', (t) async {
      final copied = <String>[];
      await t.pumpWidget(_opener(api: _Api(), copyText: (s) async => copied.add(s)));
      await _open(t);
      await t.tap(find.byKey(const ValueKey('invb_sheet_copy')));
      await t.pumpAndSettle();
      expect(copied, [_url]);
      expect(find.descendant(of: find.byKey(const ValueKey('invb_sheet_copy')), matching: find.text('Ҳавола нусхаланди')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('invb_sheet')), findsOneWidget);
    });
  });

  group('варақ: бонус ўчиқ', () {
    testWidgets('бонус ҳақида ҲЕЧ НАРСА йўқ (сон ҳам), оддий матн ва ўша икки тугма', (t) async {
      final opened = <String>[];
      await t.pumpWidget(_opener(
        api: _Api(_state(enabled: false, rewarded: 7)),
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
      ));
      await _open(t);
      expect(_text(t, 'invb_sheet_title'), "AVA'ни дўстларингизга юборинг");
      expect(_text(t, 'invb_sheet_body_off'), tr('invb_sheet_body_off'));
      for (final key in ['invb_sheet_bonus', 'invb_sheet_conditions', 'invb_sheet_count']) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
      }
      final all = _sheetTexts(t).toLowerCase();
      expect(all, isNot(contains('бонус')));
      expect(all, isNot(contains('сўм')));
      expect(find.byKey(const ValueKey('invb_sheet_tg')), findsOneWidget);
      expect(find.byKey(const ValueKey('invb_sheet_copy')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('invb_sheet_tg')));
      await t.pumpAndSettle();
      expect(Uri.parse(opened.single).queryParameters['url'], _url);
    });

    testWidgets('ёқилган деб келди, лекин сумма йўқ — бонус ёзуви кўрсатилмайди', (t) async {
      await t.pumpWidget(_opener(api: _Api(_state(amount: null))));
      await _open(t);
      expect(_text(t, 'invb_sheet_title'), tr('invb_sheet_title_off'));
      expect(_sheetTexts(t).toLowerCase(), isNot(contains('бонус')));
    });

    testWidgets('кешда «ёқилган» эди, сервер энди «ўчиқ» деди — варақ ва кеш дарҳол бонуссиз', (t) async {
      _cache(_state());
      final api = _Api(_state(enabled: false))..gate = Completer<void>();
      await t.pumpWidget(_opener(api: api));
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      // Жавоб келгунча — кешдаги ҳолат дарҳол (юклаш белгиси йўқ).
      expect(find.byKey(const ValueKey('invb_sheet_loading')), findsNothing);
      expect(_text(t, 'invb_sheet_title'), tr('invb_sheet_title_on'));
      api.gate!.complete();
      await t.pumpAndSettle();
      expect(_text(t, 'invb_sheet_title'), tr('invb_sheet_title_off'));
      expect(find.byKey(const ValueKey('invb_sheet_bonus')), findsNothing);
      expect(InviteLinkCache.visibleFor(_phone)!.bonusOn, isFalse);
    });
  });

  group('варақ: юклаш ва хато', () {
    testWidgets('кеш йўқ — юклаш белгиси; хато — матн ва «Қайта уриниш»; қайта уринишда очилади', (t) async {
      final api = _Api()
        ..error = Exception('socket')
        ..gate = Completer<void>();
      await t.pumpWidget(_opener(api: api));
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('invb_sheet_loading')), findsOneWidget);
      expect(find.byKey(const ValueKey('invb_sheet_tg')), findsNothing);

      api.gate!.complete();
      await t.pumpAndSettle();
      expect(_text(t, 'invb_sheet_error'), tr('invb_load_error'));
      expect(find.byKey(const ValueKey('invb_sheet_tg')), findsNothing);

      api
        ..error = null
        ..gate = null;
      await t.tap(find.byKey(const ValueKey('invb_sheet_retry')));
      await t.pumpAndSettle();
      expect(api.calls, 2);
      expect(find.byKey(const ValueKey('invb_sheet_error')), findsNothing);
      expect(find.byKey(const ValueKey('invb_sheet_tg')), findsOneWidget);
    });

    testWidgets('сервер PHONE_REQUIRED деди — илованинг «аввал телефон» матни, қайта уриниш тугмаси йўқ', (t) async {
      final api = _Api()
        ..error = FirebaseFunctionsException(
          code: 'unauthenticated',
          message: 'x',
          details: const <String, dynamic>{'code': 'PHONE_REQUIRED'},
        );
      await t.pumpWidget(_opener(api: api));
      await _open(t);
      expect(_text(t, 'invb_sheet_error'), tr('need_phone_profile'));
      expect(find.byKey(const ValueKey('invb_sheet_retry')), findsNothing);
    });

    testWidgets('хато, лекин кешда ҳавола бор (эскирган) — варақ ишлайди, бонуссиз', (t) async {
      _cache(_state(), age: const Duration(hours: 25));
      final opened = <String>[];
      final api = _Api()..error = Exception('socket');
      await t.pumpWidget(_opener(
        api: api,
        openUrl: (u) async {
          opened.add(u);
          return true;
        },
      ));
      await _open(t);
      expect(find.byKey(const ValueKey('invb_sheet_error')), findsNothing);
      expect(_text(t, 'invb_sheet_title'), tr('invb_sheet_title_off'));
      expect(_sheetTexts(t).toLowerCase(), isNot(contains('бонус')));
      await t.tap(find.byKey(const ValueKey('invb_sheet_tg')));
      await t.pumpAndSettle();
      expect(Uri.parse(opened.single).queryParameters['url'], _url);
    });

    testWidgets('меҳмон: варақ очилмайди, сервер чақирилмайди — «аввал телефон»', (t) async {
      final api = _Api();
      var asked = 0;
      await t.pumpWidget(_opener(api: api, phone: '', onNeedPhone: () => asked++));
      await _open(t);
      expect(asked, 1);
      expect(find.byKey(const ValueKey('invb_sheet')), findsNothing);
      expect(api.calls, 0);

      // Амал берилмаган — илованинг мавжуд хабари.
      await t.pumpWidget(_opener(api: api, phone: '12345'));
      await _open(t);
      expect(find.text(tr('need_phone_profile')), findsOneWidget);
      expect(find.byKey(const ValueKey('invb_sheet')), findsNothing);
      expect(api.calls, 0);
    });
  });

  group('профил қатори', () {
    Widget host({String phone = _phone, _Api? api}) => famApp(Scaffold(
          body: SingleChildScrollView(
            child: CabinetSection(title: 'Илова', children: [
              CabinetRow(icon: Icons.ios_share_rounded, title: tr('app_share_title'), onTap: () {}),
              InviteShareRow(phone: phone, api: api ?? _Api()),
            ]),
          ),
        ));

    testWidgets('«Иловани улашиш»дан КЕЙИН; кеш йўқ — бонуссиз изоҳ', (t) async {
      await t.pumpWidget(host());
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey('invb_profile_row'));
      expect(row, findsOneWidget);
      expect(t.getTopLeft(find.text(tr('app_share_title'))).dy, lessThan(t.getTopLeft(row).dy));
      expect(find.descendant(of: row, matching: find.text("Telegram'да улашиш")), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text("AVA'ни дўстларингиз ва гуруҳларингизга юборинг")), findsOneWidget);
      expect(find.textContaining('бонус'), findsNothing);
    });

    testWidgets('кеш «ёқилган» ва янги — сумма билан; кеш ўзгарса қатор янгиланади', (t) async {
      _cache(_state(amount: 12000));
      await t.pumpWidget(host());
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey('invb_profile_row'));
      expect(
        find.descendant(
          of: row,
          matching: find.text('Ҳаволангиз орқали келган ҳар бир янги фойдаланувчи учун 12 000 сўм бонус'),
        ),
        findsOneWidget,
      );
      _cache(_state(enabled: false));
      await t.pump();
      expect(find.descendant(of: row, matching: find.text(tr('invb_row_sub_off'))), findsOneWidget);
      expect(find.textContaining('бонус'), findsNothing);
    });

    testWidgets('эскирган кеш (24 соатдан ортиқ), бошқа рақам кеши, меҳмон — бонус ёзуви йўқ', (t) async {
      _cache(_state(), age: const Duration(hours: 24, minutes: 1));
      await t.pumpWidget(host());
      await t.pumpAndSettle();
      expect(find.text(tr('invb_row_sub_off')), findsOneWidget);
      expect(find.textContaining('бонус'), findsNothing);

      _cache(_state(), owner: '998911111111');
      await t.pump();
      expect(find.textContaining('бонус'), findsNothing);

      _cache(_state());
      await t.pumpWidget(host(phone: ''));
      await t.pumpAndSettle();
      expect(find.text(tr('invb_row_sub_off')), findsOneWidget);
      expect(find.textContaining('бонус'), findsNothing);
    });

    testWidgets('босилса — улашиш варағи; сервер «ёқилган» деса қатор изоҳи ҳам янгиланади', (t) async {
      final api = _Api(_state(amount: 7000));
      await t.pumpWidget(host(api: api));
      await t.pumpAndSettle();
      expect(api.calls, 0, reason: 'қатор чизилишида тармоқ чақируви йўқ');
      await t.tap(find.byKey(const ValueKey('invb_profile_row')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('invb_sheet')), findsOneWidget);
      expect(api.calls, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('invb_profile_row')),
          matching: find.text('Ҳаволангиз орқали келган ҳар бир янги фойдаланувчи учун 7 000 сўм бонус'),
        ),
        findsOneWidget,
      );
    });

    test('profile_screen: «Илова» бўлимида «Иловани улашиш»дан кейин, эслатмалар тугмасидан олдин — бир марта', () {
      final src = File('lib/features/profile/screens/profile_screen.dart').readAsStringSync();
      final section = src.indexOf("title: context.tr('cab_sec_app')");
      final share = src.indexOf("title: context.tr('app_share_title')", section);
      final row = src.indexOf('InviteShareRow(phone: c.phone)', share);
      final next = src.indexOf('const HolidayRemindersToggle()', section);
      expect(section, greaterThan(0));
      expect(share, greaterThan(section));
      expect(row, greaterThan(share));
      expect(next, greaterThan(row));
      expect('InviteShareRow('.allMatches(src).length, 1);
      // Орада бошқа қатор йўқ: «Иловани улашиш» қатори ёпилгач дарҳол (изоҳлардан кейин) шу қатор.
      final between = src.substring(share, row);
      expect('CabinetRow('.allMatches(between).length, 0);
    });
  });
}
