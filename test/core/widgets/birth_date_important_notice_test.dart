// Эга 2026-12-25: «рўйхатдан ўтишларида, туғилган санасини киритишдан олдин катта ойнада оқ фонда чиройли шрифтларда
// қуйидагича эслатма кўрсатилсин, барчага, бир марта: "Муҳим эслатма! …"».
//
// Қулф:
//   N1 матн уч тилда бор; uz_Cyrl — эганинг сўзлари ҳарфма-ҳарф
//   N2 ойна: оқ фон, сарлавҳа + матн + илтимос + «Тушунарли»; ташқарига босиш ёпмайди
//   N3 бир марта: ёпилгунча «кўрилди» деб белгиланмайди; ёпилгач — қайта кўрсатилмайди
//   N4 бир вақтда икки чақирув — битта ойна
//   N5 сана майдони (рўйхатдан ўтиш): биринчи фокусда ойна, клавиатура ўрнига; ёпилгач фокус майдонга қайтади;
//      кейинги фокусларда ойна йўқ; аввал кўрилган қурилмада фокусга тегилмайди
//   N6 кичик экран (320×480) — ойна сиғади, тошиш хатоси йўқ
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/widgets/birth_date_important_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _lang(String l) =>
    jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

/// Сана майдони — рўйхатдан ўтиш экранидаги каби уланган (`_onBirthFocus`).
class _BirthField extends StatefulWidget {
  const _BirthField();

  @override
  State<_BirthField> createState() => _BirthFieldState();
}

class _BirthFieldState extends State<_BirthField> {
  final focus = FocusNode();
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    focus.addListener(_onFocus);
  }

  Future<void> _onFocus() async {
    if (!focus.hasFocus || _checked) return;
    _checked = true;
    await showBirthDateNoticeBeforeTyping(context, focus);
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          const TextField(key: ValueKey('other')),
          TextField(key: const ValueKey('birth'), focusNode: focus),
        ]),
      );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final dialog = find.byKey(const ValueKey('birth_notice_dialog'));
  final okButton = find.byKey(const ValueKey('birth_notice_ok'));

  Future<BuildContext> pumpHost(WidgetTester t) async {
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.expand();
      })),
    ));
    return ctx;
  }

  test('N1 матн уч тилда; uz_Cyrl — эганинг сўзлари', () {
    final cyr = _lang('uz_Cyrl');
    expect(cyr['birth_notice_title'], 'Муҳим эслатма!');
    expect(
      cyr['birth_notice_body'],
      'Туғилган кун санасини тўғри киритиш — оила шажарасини тўғри шакллантириш, қариндошлар билан боғланиш, '
      'оилавий тадбирлардан хабардор бўлиш ҳамда Илова бонуслари ва имтиёзларидан тўлиқ фойдаланиш шартидир.',
    );
    expect(cyr['birth_notice_request'], 'Илтимос, туғилган кунингиз, ойингиз ва йилингизни аниқ кўрсатинг.');
    for (final l in ['uz_Latn', 'ru']) {
      final m = _lang(l);
      for (final k in ['birth_notice_title', 'birth_notice_body', 'birth_notice_request', 'understand']) {
        expect((m[k] as String?)?.trim().isNotEmpty, isTrue, reason: '$l.$k');
        if (k != 'understand') expect(m[k], isNot(cyr[k]), reason: '$l.$k таржима қилинган бўлиши керак');
      }
    }
  });

  testWidgets('N2 ойна: оқ фон, матнлар, тугма; ташқарига босиш ёпмайди', (t) async {
    final ctx = await pumpHost(t);
    final done = showBirthDateImportantNotice(ctx);
    await t.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(t.widget<Dialog>(dialog).backgroundColor, Colors.white);
    // Тестда Localizations йўқ — калитнинг ўзи чиқади (AppLocalizations.tr).
    for (final k in ['birth_notice_title', 'birth_notice_body', 'birth_notice_request', 'understand']) {
      expect(find.text(k), findsOneWidget, reason: k);
    }
    expect(t.widget<Text>(find.byKey(const ValueKey('birth_notice_title'))).style!.fontSize, greaterThanOrEqualTo(24));
    expect(t.widget<Text>(find.byKey(const ValueKey('birth_notice_body'))).style!.fontSize, greaterThanOrEqualTo(17));
    await t.tapAt(const Offset(5, 5)); // ойнадан ташқари
    await t.pumpAndSettle();
    expect(dialog, findsOneWidget, reason: 'фақат тугма ёпади');
    await t.tap(okButton);
    await t.pumpAndSettle();
    await done;
    expect(dialog, findsNothing);
  });

  testWidgets('N3 бир марта: ёпилгунча белгиланмайди, ёпилгач қайта кўрсатилмайди', (t) async {
    final ctx = await pumpHost(t);
    expect(await birthDateNoticePending(), isTrue);
    final done = showBirthDateImportantNotice(ctx);
    await t.pumpAndSettle();
    expect(await birthDateNoticePending(), isTrue, reason: 'ойна очиқ — ҳали «кўрилди» эмас (илова ёпилса қайта чиқади)');
    await t.tap(okButton);
    await t.pumpAndSettle();
    await done;
    expect(await birthDateNoticePending(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(birthDateNoticeSeenPrefsKey), isTrue);
  });

  testWidgets('N4 бир вақтда икки чақирув — битта ойна', (t) async {
    final ctx = await pumpHost(t);
    final a = showBirthDateImportantNotice(ctx);
    final b = showBirthDateImportantNotice(ctx);
    await t.pumpAndSettle();
    expect(dialog, findsOneWidget);
    await t.tap(okButton);
    await t.pumpAndSettle();
    await Future.wait([a, b]);
    expect(dialog, findsNothing);
  });

  testWidgets('N5 сана майдони: биринчи фокусда ойна, ёпилгач фокус қайтади, кейин йўқ', (t) async {
    await t.pumpWidget(const MaterialApp(home: _BirthField()));
    final state = t.state<_BirthFieldState>(find.byType(_BirthField));
    await t.tap(find.byKey(const ValueKey('other')));
    await t.pumpAndSettle();
    expect(dialog, findsNothing, reason: 'бошқа майдон — эслатма йўқ');

    await t.tap(find.byKey(const ValueKey('birth')));
    await t.pumpAndSettle();
    expect(dialog, findsOneWidget, reason: 'санани киритишдан ОЛДИН');
    expect(state.focus.hasFocus, isFalse, reason: 'ойна очиқ — майдон фокусда эмас');
    await t.tap(okButton);
    await t.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(state.focus.hasFocus, isTrue, reason: 'ёпилгач дарҳол ёзиш мумкин');

    await t.tap(find.byKey(const ValueKey('other')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('birth')));
    await t.pumpAndSettle();
    expect(dialog, findsNothing, reason: 'бир марта');
    expect(state.focus.hasFocus, isTrue);
  });

  testWidgets('N5б аввал кўрилган қурилма: фокусга тегилмайди, ойна йўқ', (t) async {
    SharedPreferences.setMockInitialValues({birthDateNoticeSeenPrefsKey: true});
    await t.pumpWidget(const MaterialApp(home: _BirthField()));
    final state = t.state<_BirthFieldState>(find.byType(_BirthField));
    await t.tap(find.byKey(const ValueKey('birth')));
    await t.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(state.focus.hasFocus, isTrue);
  });

  testWidgets('N6 кичик экран (320×480): ойна сиғади', (t) async {
    t.view.physicalSize = const Size(320, 480);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final ctx = await pumpHost(t);
    final done = showBirthDateImportantNotice(ctx);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final box = t.getRect(dialog);
    expect(box.width <= 320 && box.height <= 480, isTrue, reason: '$box');
    await t.ensureVisible(okButton);
    await t.tap(okButton);
    await t.pumpAndSettle();
    await done;
  });
}
