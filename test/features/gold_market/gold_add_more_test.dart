// «Тилла бозори» 2-тур A (эга 2026-12-18): ЯНГИ эълон жойлангач «Эълон жойланди. Яна маҳсулот қўшасизми?» ойнаси —
// «Яна қўшиш» → ШУ бўлим танланган янги форма (тафсилотлар қадамидан), «Тайёр» / ёпиш → чақирган экранга; таҳрирда
// ва сақланмаган формада ойна йўқ; ойна форма ёпилгач (ихтиёрий видео қадамидан кейин) чиқади.
// Форма сохта `push` билан (Firebase'сиз); ойна — ҳақиқий [showGoldAddMoreSheet] (матнлар — калитлар).
import 'dart:async';

import 'package:ava_gurlan/features/gold_market/open_gold_market.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_listing_form_screen.dart';
import 'package:ava_gurlan/features/gold_market/widgets/gold_add_more_sheet.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Сохта форма: [results] навбати — ҳар очилишда биттаси (`created` — `onCreated` чақирилади; `wait` — шу Future
/// тугагунча форма «ёпилмайди», масалан видео қадами).
class _FakeForms {
  _FakeForms(this.results);

  final List<({bool? saved, String? created, Future<void>? wait})> results;
  final opened = <GoldListingFormScreen>[];

  Future<bool?> push(Widget screen) async {
    final form = screen as GoldListingFormScreen;
    opened.add(form);
    final r = results.isEmpty ? (saved: null, created: null, wait: null) : results.removeAt(0);
    if (r.created != null) form.onCreated?.call(r.created!);
    if (r.wait != null) await r.wait;
    return r.saved;
  }
}

class _Host {
  bool? result;
  bool done = false;
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<_Host> _run(WidgetTester t, _FakeForms forms, {TvShopItem? existing, String? category, bool startAtDetails = false}) async {
  final host = _Host();
  await t.pumpWidget(MaterialApp(
    home: Builder(
      builder: (ctx) => Scaffold(
        body: TextButton(
          onPressed: () async {
            host.result = await openGoldListingForm(
              ctx,
              existing: existing,
              category: category,
              startAtDetails: startAtDetails,
              ownPhone: () async => '998901234567',
              push: forms.push,
            );
            host.done = true;
          },
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return host;
}

TvShopItem _existing() => TvShopItem.fromMap('g1', {
      'ownerPhone': '998901234567',
      'title': 'Олтин узук',
      'price': 4860000,
      'market': 'gold',
      'category': 'rings',
      'status': 'active',
    });

void main() {
  testWidgets('янги эълон → ойна (сарлавҳа, савол, 2 тугма); «Яна қўшиш» → шу бўлим, тафсилотлардан', (t) async {
    final forms = _FakeForms([
      (saved: true, created: 'earrings', wait: null),
      (saved: null, created: null, wait: null), // иккинчи форма — сақланмай ёпилди
    ]);
    final host = await _run(t, forms);
    expect(forms.opened.first.initialCategory, isNull);
    expect(forms.opened.first.startAtDetails, isFalse);
    expect(_k('gold-add-more-sheet'), findsOneWidget);
    expect(find.text('gold_added_title'), findsOneWidget);
    expect(find.text('gold_added_question'), findsOneWidget);
    expect(_k('gold-add-more-yes'), findsOneWidget);
    expect(_k('gold-add-more-done'), findsOneWidget);
    expect(host.done, isFalse);

    await t.tap(_k('gold-add-more-yes'));
    await t.pumpAndSettle();
    expect(forms.opened, hasLength(2));
    expect(forms.opened[1].initialCategory, 'earrings');
    expect(forms.opened[1].startAtDetails, isTrue);
    expect(forms.opened[1].existing, isNull);
    expect(_k('gold-add-more-sheet'), findsNothing, reason: 'иккинчи форма сақланмади — ойна йўқ');
    expect(host.done, isTrue);
    expect(host.result, isTrue, reason: 'биринчи эълон сақланган');
  });

  testWidgets('«Тайёр» — ойна ёпилади, янги форма очилмайди (бозорга қайтиш)', (t) async {
    final forms = _FakeForms([(saved: true, created: 'rings', wait: null)]);
    final host = await _run(t, forms, category: 'rings', startAtDetails: true);
    expect(forms.opened.single.startAtDetails, isTrue);
    await t.tap(_k('gold-add-more-done'));
    await t.pumpAndSettle();
    expect(forms.opened, hasLength(1));
    expect(_k('gold-add-more-sheet'), findsNothing);
    expect((host.done, host.result), (true, true));
  });

  testWidgets('ойна ташқарисига босилса — «Тайёр» каби', (t) async {
    final forms = _FakeForms([(saved: true, created: 'rings', wait: null)]);
    final host = await _run(t, forms);
    await t.tapAt(const Offset(20, 20));
    await t.pumpAndSettle();
    expect(forms.opened, hasLength(1));
    expect((host.done, host.result), (true, true));
  });

  testWidgets('кетма-кет: 2-эълон ҳам жойланса — яна ойна; бўлим — охирги эълонники', (t) async {
    final forms = _FakeForms([
      (saved: true, created: 'earrings', wait: null),
      (saved: true, created: 'rings', wait: null), // фойдаланувчи формада бўлимни алмаштирган
      (saved: null, created: null, wait: null),
    ]);
    final host = await _run(t, forms);
    await t.tap(_k('gold-add-more-yes'));
    await t.pumpAndSettle();
    expect(_k('gold-add-more-sheet'), findsOneWidget);
    await t.tap(_k('gold-add-more-yes'));
    await t.pumpAndSettle();
    expect(forms.opened.map((f) => f.initialCategory), [null, 'earrings', 'rings']);
    expect(host.result, isTrue);
  });

  testWidgets('ойна форма ЁПИЛГАЧ чиқади (видео қадами тугагунча — йўқ)', (t) async {
    final video = Completer<void>();
    final forms = _FakeForms([(saved: true, created: 'sets', wait: video.future)]);
    await _run(t, forms);
    expect(_k('gold-add-more-sheet'), findsNothing, reason: 'видео ҳали тугамаган');
    video.complete();
    await t.pumpAndSettle();
    expect(_k('gold-add-more-sheet'), findsOneWidget);
  });

  testWidgets('таҳрир — сақланса ҳам ойна йўқ (аввалгидек), onCreated берилмайди', (t) async {
    final forms = _FakeForms([(saved: true, created: null, wait: null)]);
    final host = await _run(t, forms, existing: _existing());
    expect(forms.opened.single.existing?.id, 'g1');
    expect(forms.opened.single.onCreated, isNull);
    expect(_k('gold-add-more-sheet'), findsNothing);
    expect((host.done, host.result), (true, true));
  });

  testWidgets('форма сақланмай ёпилди — ойна йўқ, натижа false', (t) async {
    final forms = _FakeForms([(saved: null, created: null, wait: null)]);
    final host = await _run(t, forms);
    expect(_k('gold-add-more-sheet'), findsNothing);
    expect((host.done, host.result), (true, false));
  });

  testWidgets('ойна виджети: кичик экран ва катта шрифтда тугмалар кўринади (айланади, тошмайди)', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => t.binding.setSurfaceSize(null));
    bool? answer;
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 480), textScaler: TextScaler.linear(1.6)),
        child: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async => answer = await showGoldAddMoreSheet(ctx),
              child: const Text('sheet'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('sheet'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.ensureVisible(_k('gold-add-more-done'));
    await t.pumpAndSettle();
    await t.tap(_k('gold-add-more-done'));
    await t.pumpAndSettle();
    expect(answer, isFalse);
  });
}
