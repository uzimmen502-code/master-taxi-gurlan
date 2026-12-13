// Навни эркин қўшиш (эга 2026-12-02): тайёр навлар (гуруҳ `varieties` + сотувчилар ёзганлари) ва «Бошқа нав».
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_variety.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

Map<String, String> _n(String c, String l) => {'uz_Cyrl': c, 'uz_Latn': l, 'ru': c};

final _tx = SmTaxonomy.fromMap({
  'categories': [
    {'id': 'grain_flour', 'order': 1, 'icon': 'grain', 'names': _n('Дон ва ун', 'Don va un'), 'groups': [
      {'id': 'rice', 'order': 1, 'names': _n('Гуруч', 'Гуруч'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': [],
       'varieties': [
         {'id': 'kenja', 'names': _n('Кенжа', 'Kenja')},
         {'id': 'nukus', 'names': _n('Нукус', 'Nukus')},
         {'id': 'bad'}, // номсиз — ташланади
       ]},
      {'id': 'flour', 'order': 2, 'names': _n('Ун', 'Un'), 'unit': 'kg', 'step': 1, 'weighed': false, 'synonyms': []},
    ]},
    // Озиқ-овқат эмас (сукут йўналиш: «Тозалаш ва ювиш») — «нав» эмас, «тур».
    {'id': 'laundry_care', 'order': 2, 'icon': 'laundry', 'mixed': true, 'names': _n('Кир ювиш', 'Kir yuviş'), 'groups': [
      {'id': 'laundry_gel', 'order': 1, 'names': _n('Кир ювиш геллари', 'Кир ювиш геллари'), 'unit': 'piece', 'step': 1, 'weighed': false, 'synonyms': []},
    ]},
  ],
});

class _Svc extends SmPartnerService {
  final upserts = <Map<String, dynamic>>[];
  @override
  Future<String> upsert(String sku, Map<String, dynamic> offer, {bool createOnly = false, num? stockSeen}) async {
    upserts.add(offer);
    return 'ps_$sku';
  }
}

void main() {
  group('соф', () {
    test('SmGroup.varieties: сервер майдони, номсизи ташланади; йўқ бўлса бўш', () {
      expect(_tx.group('rice')!.varieties.map((v) => v.id), ['kenja', 'nukus']);
      expect(_tx.group('flour')!.varieties, isEmpty);
    });

    test('калит: ёзув, эски/янги лотин, катта-кичик ҳарф фарқсиз', () {
      expect(smVarietyKey('Кенжа'), 'kenja');
      expect(smVarietyKey(' KENJA '), 'kenja');
      expect(smVarietyKey('Шоли'), smVarietyKey('Sholi'));
      expect(smVarietyKey('Şoli'), smVarietyKey('Sholi'));
      expect(smVarietyKey('Лазер'), isNot(smVarietyKey('Кенжа')));
    });

    test('эркин номдан нав: кирилл → лотин ва аксинча, рус = кирилл; id сервер қоидасида', () {
      final d = smVarietyFromText('  Девзира  ')!;
      expect([d.id, d.names], ['devzira', {'uz_Cyrl': 'Девзира', 'uz_Latn': 'Devzira', 'ru': 'Девзира'}]);
      final n = smVarietyFromText('Nukus')!;
      expect([n.id, n.names], ['nukus', {'uz_Cyrl': 'Нукус', 'uz_Latn': 'Nukus', 'ru': 'Нукус'}]);
      expect(smVarietyFromText('Шоли гуручи')!.id, 'sholi_guruchi');
      expect(smVarietyFromText('Лазер-2')!.id, 'lazer_2');
      expect(smVarietyFromText('2026')!.id, 'v_2026', reason: 'id ҳарф билан бошланади');
      expect(smVarietyFromText('   '), isNull);
      expect(smVarietyFromText('--'), isNull);
      final long = smVarietyFromText('а' * 60)!.id;
      expect(long.length <= 40 && RegExp(r'^[a-z][a-z0-9_]{1,39}$').hasMatch(long), isTrue);
    });

    test('тайёр навлар: аввал гуруҳ рўйхати, кейин сотувчилар ёзгани; id ва ном бўйича такрорсиз; бошқа гуруҳ йўқ', () {
      final used = <(String, SmVarietyRef)>[
        ('rice', (id: 'kenja_2', names: _n('кенжа', 'kenja'))), // номи «Кенжа» билан бир — ташланади
        ('rice', (id: 'lazer', names: _n('Лазер', 'Lazer'))),
        ('rice', (id: 'lazer', names: _n('Лазер', 'Lazer'))),
        ('flour', (id: 'oliy', names: _n('Олий', 'Oliy'))),
      ];
      expect(smVarietySuggestions(_tx.group('rice'), used).map((v) => v.id), ['kenja', 'nukus', 'lazer']);
      expect(smVarietySuggestions(null, used), isEmpty);
    });

    test('эркин ёзилгани тайёр навга тенг бўлса — ўша нав (id сақланади)', () {
      final list = smVarietySuggestions(_tx.group('rice'), const []);
      expect(smMatchVariety('КЕНЖА', list)?.id, 'kenja');
      expect(smMatchVariety('nukus', list)?.id, 'nukus');
      expect(smMatchVariety('Девзира', list), isNull);
    });
  });

  group('форма', () {
    Future<_Svc> open(WidgetTester t, {List<(String, SmVarietyRef)> used = const []}) async {
      await t.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final svc = _Svc();
      await t.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate(),
        home: Scaffold(
            body: SmPartnerOfferDialog(service: svc, taxonomy: _tx, addPhotos: () async => ['https://x/p.jpg'], usedVarieties: used)),
      ));
      await t.pumpAndSettle();
      // Эга 2026-12-08: рўйхат ва нав тугмалари — «Рўйхатдан танлаш / Бошқа нав» ичида.
      await t.tap(find.byKey(const ValueKey('smp_what_manual')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('smp_f_group')));
      await t.pumpAndSettle();
      // Эга 2026-12-07: категория танланмаган текис рўйхат — «Категория → Гуруҳ».
      await t.tap(find.text('Don va un → Гуруч').last);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('smp_f_price')), '24000');
      await t.enterText(find.byKey(const ValueKey('smp_f_stock')), '10');
      await t.ensureVisible(find.byKey(const ValueKey('smp_f_photos')));
      await t.tap(find.byKey(const ValueKey('smp_f_photos')));
      await t.pumpAndSettle();
      return svc;
    }

    Future<void> save(WidgetTester t) async {
      await t.ensureVisible(find.byKey(const ValueKey('smp_f_save')));
      await t.tap(find.byKey(const ValueKey('smp_f_save')));
      await t.pumpAndSettle();
    }

    testWidgets('нав танланмаса — сақланмайди, хабар; «Кенжа» тугмаси → shu нав', (t) async {
      final svc = await open(t, used: [('rice', (id: 'lazer', names: _n('Лазер', 'Lazer')))]);
      expect(find.byKey(const ValueKey('smp_variety_kenja')), findsOneWidget);
      expect(find.byKey(const ValueKey('smp_variety_nukus')), findsOneWidget);
      expect(find.byKey(const ValueKey('smp_variety_lazer')), findsOneWidget, reason: 'бошқа сотувчи ёзгани');
      await save(t);
      expect(svc.upserts, isEmpty);
      await t.ensureVisible(find.byKey(const ValueKey('smp_variety_kenja')));
      await t.tap(find.byKey(const ValueKey('smp_variety_kenja')));
      await t.pumpAndSettle();
      await save(t);
      expect(svc.upserts.single['smVariety'], {'id': 'kenja', 'names': _n('Кенжа', 'Kenja')});
    });

    Future<void> other(WidgetTester t, String text) async {
      await t.ensureVisible(find.byKey(const ValueKey('smp_variety_other')));
      await t.tap(find.byKey(const ValueKey('smp_variety_other')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('smp_f_variety_other')), text);
      await t.pump();
    }

    testWidgets('«Бошқа нав»: мавжудга тенг («кенжа») — мавжуд нав (id сақланади), «мавжуд нав» изоҳи', (t) async {
      final svc = await open(t);
      await other(t, 'кенжа');
      expect(find.textContaining(RegExp('«(Кенжа|Kenja)»')), findsOneWidget, reason: '«мавжуд нав танланади» изоҳи');
      await save(t);
      expect(svc.upserts.single['smVariety']['id'], 'kenja');
    });

    testWidgets('озиқ-овқат бўлмаган гуруҳ — «Тури» / «Бошқа тур» (нав эмас)', (t) async {
      await t.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final d = JsonL10nDelegate();
      await t.pumpWidget(l10nApp(delegate: d, home: Scaffold(body: SmPartnerOfferDialog(service: _Svc(), taxonomy: _tx))));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('smp_what_manual')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('smp_f_group')));
      await t.pumpAndSettle();
      await t.tap(find.text('Kir yuviş → Кир ювиш геллари').last);
      await t.pumpAndSettle();
      expect(find.text(d.tr('smp_variety_title_type')), findsOneWidget);
      // Эга 2026-12-13: тайёр тур йўқ — «Бошқа тур» тугмаси эмас, ёзиш майдони дарров (изоҳи ҳам «тур» ҳақида).
      expect(find.byKey(const ValueKey('smp_variety_other')), findsNothing);
      expect(find.text(d.tr('smp_variety_other_hint_type')), findsOneWidget);
      expect(find.text(d.tr('smp_variety_other_hint')), findsNothing);
      expect(find.text(d.tr('smp_variety_title')), findsNothing);
    });

    testWidgets('«Бошқа нав»: янги ном — янги id, лотин ёзуви автомат', (t) async {
      final svc = await open(t);
      await other(t, 'Девзира');
      // Регрессия (2026-12-13): ёзилган янги ном ўзига «мавжуд нав танланади» деб кўрсатилмасин.
      final matchTail = JsonL10nDelegate().tr('smp_variety_match').split('{name}').last;
      expect(find.textContaining(matchTail), findsNothing);
      await save(t);
      expect(svc.upserts.single['smVariety'], {'id': 'devzira', 'names': _n('Девзира', 'Devzira')});
    });
  });
}
