// Эга 2026-12-26: «Яқин қариндошлари йўналишнинг ўзи кўринмаяпти … талабим барчага доимий кўринсин» →
// бош экран «Эълон ва хизматлар» бўлимида доимий «Яқинларим — Оила шажараси» карточкаси (`family`, модул `circles`).
// Аввал: шартли «Яқинларингиз туғилган кунини қўшинг» (байрам саватчаси очиқ ВА туғилган кунли яқинлар < 5) — кўп
// фойдаланувчида умуман чиқмасди; оила экранига бош экрандан бошқа кириш йўқ эди (160 дан кейин 40 соатда 0 очилиш).
// Сарлавҳа ҳамма жойда битта: «Яқинларим — Оила шажараси» (плитка, админ рўйхати, оила экрани).
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/features/home/home_directions.dart';
import 'package:ava_gurlan/features/home/widgets/home_ads_services_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/relatives/widgets/family_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _titles = {
  'uz_Cyrl': 'Яқинларим — Оила шажараси',
  'uz_Latn': 'Yaqinlarim — Oila şajarasi',
  'ru': 'Мои близкие — Семейное древо',
};

Map<String, dynamic> _lang(String l) =>
    jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;

HomeAdsServicesActions _actions(List<String> calls) => HomeAdsServicesActions(
      openUserInfo: () => calls.add('user_info'),
      openVacancies: () => calls.add('vacancies'),
      openTutors: () => calls.add('tutors'),
      openFamily: () => calls.add('family'),
      openDating: () => calls.add('dating'),
      openAds: () => calls.add('ads'),
      openLogistics: () => calls.add('logistics'),
      openPayTransfers: () => calls.add('pay'),
      openRestaurants: () => calls.add('restaurants'),
      openRailwayTickets: () => calls.add('railway'),
      openAirTickets: () => calls.add('air'),
    );

void main() {
  group('кўриниш қоидаси: ягона шарт — админдаги circles', () {
    List<String> ids(bool Function(String) v, {String birth = '', bool rest = false, bool bd = false}) =>
        homeAdsServicesCardIds(
            isVisible: v, viewerBirthDate: birth, restaurantsAllowed: rest, birthDatePromptVisible: bd);

    test('ижобий: фақат circles очиқ — карточка бор; ҳаммаси очиқ — бўлимнинг биринчиси', () {
      expect(ids((id) => id == 'circles'), ['family']);
      expect(ids((_) => true).first, 'family');
    });

    test('салбий: circles ёпиқ — карточка йўқ (бошқа модуллар очиқ бўлса ҳам)', () {
      expect(ids((id) => id != 'circles').contains('family'), isFalse);
      expect(ids((_) => false), isEmpty);
    });

    test('чегара: ёш, туғилган сана, ресторан рухсати ва сана таклифи таъсир қилмайди', () {
      bool only(String id) => id == 'circles';
      for (final birth in ['', '2015-01-01', '${DateTime.now().year - 30}-01-01', '1950-01-01']) {
        for (final rest in [false, true]) {
          expect(ids(only, birth: birth, rest: rest).first, 'family', reason: '$birth $rest');
        }
      }
      expect(ids(only, bd: true), ['family', 'birth_date']);
    });

    test('эски шартли карточка ва унинг параметрлари қолмаган', () {
      final src = File('lib/features/home/widgets/home_lite_cards.dart').readAsStringSync();
      expect(src.contains("'relatives_bday',"), isFalse);
      expect(src.contains('relativesPromptVisible'), isFalse);
      expect(src.contains('holidayVisible'), isFalse);
    });
  });

  group('карточка', () {
    testWidgets('сарлавҳа — бўлим номи калити, расм — оила сурати, босилса оила экрани амали', (t) async {
      final calls = <String>[];
      late List<HomeLiteCardData> cards;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        // AppLocalizations йўқ — `context.tr` калитнинг ўзини қайтаради.
        cards = buildHomeAdsServicesCards(c, ids: const ['family'], a: _actions(calls));
        return const SizedBox();
      })));
      expect(cards, hasLength(1));
      final card = cards.single;
      expect([card.id, card.title, card.caption], ['family', 'home_module_relatives', 'home_lite_family_caption']);
      expect(card.imagePath, kHomeRelativesCardImage);
      expect(card.fit, HomeLiteImageFit.cover);
      card.onTap();
      expect(calls, ['family']);
    });

    test('админ «Ҳудудлар ва хизматлар»: «Эълон ва хизматлар» гуруҳининг биринчи қатори — circles', () {
      final face = homeDirectionSections().firstWhere((s) => s.id == 'ads_services').faces.first;
      expect([face.moduleId, face.labelKey], ['circles', 'home_module_relatives']);
    });
  });

  group('сарлавҳа ҳамма жойда битта (3 тил)', () {
    for (final e in _titles.entries) {
      test(e.key, () {
        final j = _lang(e.key);
        expect(j['home_module_relatives'], e.value, reason: 'плитка, карточка, админ қатори');
        expect(j['rel_title'], e.value, reason: 'оила экрани сарлавҳаси');
        expect((j['home_lite_family_caption'] as String).trim(), isNotEmpty);
        for (final k in ['tour_ai_2_3', 'famn_claim_explain']) {
          expect(j[k] as String, contains('«${e.value}»'), reason: '$k — бўлим янги ном билан аталади');
        }
      });
    }

    test('эски номлар матнларда қолмаган', () {
      const old = {
        'uz_Cyrl': ['«Қариндошларим»', 'Менинг яқинларим"'],
        'uz_Latn': ['«Qarindoşlarim»', 'Mening yaqinlarim"'],
        'ru': ['«Мои родственники»', '"Мои близкие"'],
      };
      for (final e in old.entries) {
        final raw = File('assets/lang/${e.key}.json').readAsStringSync();
        for (final s in e.value) {
          expect(raw.contains(s), isFalse, reason: '${e.key}: $s');
        }
      }
    });
  });

  group('оила экрани AppBar: узун сарлавҳа кесилмайди', () {
    for (final width in [320.0, 360.0]) {
      testWidgets('$width px, шрифт 1.3× — тўлиқ матн, overflow йўқ', (t) async {
        t.view.physicalSize = Size(width, 640);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        const title = 'Яқинларим — Оила шажараси';
        await t.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: Size(width, 640), textScaler: const TextScaler.linear(1.3)),
            child: Builder(
              builder: (c) => Scaffold(
                appBar: familyAppBar(c, title, actions: [
                  IconButton(onPressed: () {}, icon: const Icon(Icons.history_rounded)),
                ]),
              ),
            ),
          ),
        ));
        expect(t.takeException(), isNull);
        final p = t.renderObject<RenderParagraph>(find.text(title));
        expect(p.didExceedMaxLines, isFalse, reason: 'матн «…» билан кесилмаган');
        // Экрандаги ҳақиқий эни (масштабдан кейин) AppBar ичига сиғади.
        final box = t.getRect(find.byType(FittedBox));
        expect(box.right, lessThanOrEqualTo(width - 48), reason: 'амал тугмаси устига чиқмайди');
        expect(box.left, greaterThanOrEqualTo(0));
      });
    }
  });
}
