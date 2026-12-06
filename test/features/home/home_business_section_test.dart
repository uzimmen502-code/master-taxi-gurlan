import 'dart:async';

import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/widgets/home_business_section.dart';
import 'package:ava_gurlan/l10n/app_localizations.dart';
import 'package:ava_gurlan/services/location_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// «Яқиндаги бизнеслар» (эга 2026-12-06): бош саҳифада жонли харита ЙЎҚ — енгил карта «Яқинингизда N та бизнес»,
/// сон битта `count()` сўровидан (аввалги белгилар сўрови катаклари); жой/сон йўқ — фақат изоҳ.
const _gurlan = LocationCoords(lat: 41.84, lng: 60.39);

class _Calls {
  final countRequests = <List<String>>[];
}

Future<(List<String>, _Calls)> _pump(
  WidgetTester t, {
  LocationCoords? gps,
  bool gpsThrows = false,
  int count = 7,
  bool countThrows = false,
}) async {
  final opened = <String>[];
  final calls = _Calls();
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      body: ListView(children: [
        HomeBusinessSection(
          onOpenMap: () => opened.add('map'),
          onAddMine: () => opened.add('add'),
          locate: () async {
            if (gpsThrows) throw StateError('gps');
            return gps;
          },
          countInCells: (cells) async {
            calls.countRequests.add(cells);
            if (countThrows) throw StateError('offline');
            return count;
          },
        ),
      ]),
    ),
  ));
  await t.pumpAndSettle();
  return (opened, calls);
}

void main() {
  testWidgets('GPS бор — БИТТА count() сўрови (аввалги катаклар), сон изоҳ устида кўринади', (t) async {
    final (_, calls) = await _pump(t, gps: _gurlan);
    expect(calls.countRequests, hasLength(1));
    final cells = calls.countRequests.single;
    expect(cells, HomeBusinessSection.cellsAround(_gurlan));
    expect(cells, isNotEmpty);
    expect(cells.length, lessThanOrEqualTo(4));
    expect(find.byKey(const ValueKey('home_business_count')), findsOneWidget);
    expect(find.text('bizmap_home_count'), findsOneWidget);
    expect(find.text('bizmap_home_sub'), findsOneWidget);
    expect(
      t.getRect(find.text('bizmap_home_count')).bottom,
      lessThanOrEqualTo(t.getRect(find.text('bizmap_home_sub')).top),
    );
  });

  testWidgets('сон матни — ҳақиқий таржима: «Яқинингизда 7 та бизнес»', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      locale: const Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl'),
      supportedLocales: const [Locale.fromSubtags(languageCode: 'uz', scriptCode: 'Cyrl')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(
        body: HomeBusinessSection(
          onOpenMap: () {},
          onAddMine: () {},
          locate: () async => _gurlan,
          countInCells: (_) async => 7,
        ),
      ),
    ));
    // Тил файли (rootBundle) ҳақиқий async талаб қилади.
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.text('Яқинингизда 7 та бизнес'), findsOneWidget);
    expect(find.text('Дўконлар, кафе, хизматлар — битта харитада'), findsOneWidget);
  });

  testWidgets('сон сўрови хато/офлайн — сон ЙЎҚ (сохта сон йўқ), фақат изоҳ, crash йўқ', (t) async {
    final (_, calls) = await _pump(t, gps: _gurlan, countThrows: true);
    expect(calls.countRequests, hasLength(1));
    expect(find.byKey(const ValueKey('home_business_count')), findsNothing);
    expect(find.text('bizmap_home_count'), findsNothing);
    expect(find.text('bizmap_home_sub'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('жой йўқ ёки GPS хато — «яқинингизда» йўқ ва сўров ҳам юборилмайди', (t) async {
    final (_, calls) = await _pump(t);
    expect(calls.countRequests, isEmpty);
    expect(find.text('bizmap_home_count'), findsNothing);
    expect(find.text('bizmap_home_sub'), findsOneWidget);

    final (_, calls2) = await _pump(t, gpsThrows: true);
    expect(calls2.countRequests, isEmpty);
    expect(find.text('bizmap_home_count'), findsNothing);
    expect(find.text('bizmap_home_sub'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('сон 0 — «0 та» ёзилмайди, фақат изоҳ', (t) async {
    final (_, calls) = await _pump(t, gps: _gurlan, count: 0);
    expect(calls.countRequests, hasLength(1));
    expect(find.text('bizmap_home_count'), findsNothing);
    expect(find.text('bizmap_home_sub'), findsOneWidget);
  });

  testWidgets('бош саҳифада GoogleMap ЙЎҚ (тест илгаклари бўлмаса ҳам), crash йўқ', (t) async {
    await _pump(t, gps: _gurlan);
    expect(find.byType(GoogleMap), findsNothing);
    // Илгаксиз (ишлаб чиқаришдаги каби): тестда GPS плагини йўқ — жой номаълум, сон йўқ, харита йўқ.
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: HomeBusinessSection(onOpenMap: () {}, onAddMine: () {})),
    ));
    await t.pumpAndSettle();
    expect(find.byType(GoogleMap), findsNothing);
    expect(find.text('bizmap_home_count'), findsNothing);
    expect(find.text('bizmap_open_map'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('карта босилса — тўлиқ бизнес харитаси; тугмалар аввалгидек', (t) async {
    final (opened, _) = await _pump(t, gps: _gurlan);
    await t.tap(find.text('bizmap_home_sub')); // карта ичидаги тугма бўлмаган жой
    await t.tap(find.text('bizmap_home_count'));
    await t.tap(find.text('bizmap_open_map'));
    await t.tap(find.text('bizmap_add_mine'));
    expect(opened, ['map', 'map', 'map', 'add']);
  });

  testWidgets('бўлим ёпилгандан кейин келган сон — setState йўқ, хато йўқ', (t) async {
    final pending = Completer<int>();
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: HomeBusinessSection(
          onOpenMap: () {},
          onAddMine: () {},
          locate: () async => _gurlan,
          countInCells: (_) => pending.future,
        ),
      ),
    ));
    await t.pump();
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    pending.complete(5);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('тор экранда сон билан ҳам оверфлоу йўқ', (t) async {
    t.view.physicalSize = const Size(320 * 2, 640 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await _pump(t, gps: _gurlan, count: 1234);
    expect(find.text('bizmap_home_count'), findsOneWidget);
    expect(t.takeException(), isNull, reason: 'RenderFlex overflow бўлмаслиги керак');
  });
}
