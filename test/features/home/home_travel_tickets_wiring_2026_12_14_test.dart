// Review F1 (2026-12-14): «Поезд чипталари» / «Авиа билетлар» — бош саҳифа ҳақиқатан [HomeTravelTicketsOpeners] орқали
// очади (модул дарвозаси + босиш қулфи). Дарвоза — ягона назорат: «Ҳамкорлик» / «Тез кунда» карточкаси КЎРИНАДИ, лекин
// эга ёқмаган ҳудудда илова/варақ очилмаслиги шарт. Сукут очувчилар ҳам (сохтасиз) шу ерда ишга туширилади.
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/home/home_module_gate.dart';
import 'package:ava_gurlan/features/home/widgets/home_travel_tickets.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scaffold ичида битта тугма: босилса [onTap] (SnackBar учун).
Widget _host(void Function(BuildContext c) onTap) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (c) => Center(
            child: TextButton(key: const ValueKey('tap'), onPressed: () => onTap(c), child: const Text('tap')),
          ),
        ),
      ),
    );

const _tap = ValueKey('tap');

void _set(String moduleId, ModuleStatus? status) {
  if (status == null) {
    // Бошқа модуллар созланган, бу модул — йўқ (янги APK модули).
    ServiceConfigHolder.setForTest(defaults: const ServiceModuleConfig({'jobs': ModuleStatus.enabled}), enforce: true);
  } else {
    ServiceConfigHolder.setForTest(defaults: ServiceModuleConfig({moduleId: status}), enforce: true);
  }
}

void main() {
  tearDown(ServiceConfigHolder.resetForTest);

  test('home_screen.dart: иккала карточка ФАҚАТ HomeTravelTicketsOpeners орқали (дарвоза + қулф четлаб ўтилмайди)', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(src, contains('final _travelTickets = HomeTravelTicketsOpeners();'));
    expect(src, contains('openRailwayTickets: () => _travelTickets.railway(context),'));
    expect(src, contains('openAirTickets: () => _travelTickets.air(context),'));
    // Тўғридан-тўғри очиш (дарвозасиз) йўқ.
    expect(src, isNot(contains('openRailwayTickets(context)')));
    expect(src, isNot(contains('showAirTicketsSheet(')));
    expect(src, isNot(contains('openExternalApp(')));
  });

  for (final (moduleId, open) in <(String, Future<void> Function(HomeTravelTicketsOpeners, BuildContext))>[
    ('railway_tickets', (o, c) => o.railway(c)),
    ('air_tickets', (o, c) => o.air(c)),
  ]) {
    group(moduleId, () {
      for (final (status, msg) in <(ModuleStatus?, String)>[
        (ModuleStatus.comingSoon, 'home_coming_soon'),
        (ModuleStatus.soon, 'home_soon'),
        (ModuleStatus.hidden, 'home_not_available'),
        (null, 'home_not_available'),
      ]) {
        testWidgets('ҳолат ${status?.name ?? 'созлама йўқ'} — очилмайди, «$msg»', (t) async {
          _set(moduleId, status);
          if (status == ModuleStatus.comingSoon || status == ModuleStatus.soon) {
            expect(HomeModuleGate.showInGrid(moduleId), isTrue, reason: 'карточка кўринади — фақат дарвоза тўсади');
          }
          var railway = 0, air = 0;
          final openers = HomeTravelTicketsOpeners(openRailway: (_) async => railway++, openAir: (_) async => air++);
          await t.pumpWidget(_host((c) => open(openers, c)));
          await t.tap(find.byKey(_tap));
          await t.pump();
          expect((railway, air), (0, 0));
          expect(find.text(msg), findsOneWidget);
          await t.pump(const Duration(seconds: 3));
          await t.pumpAndSettle();
        });
      }

      testWidgets('ёқилган — ўз очувчиси БИР марта; тез иккинчи босиш эътиборсиз', (t) async {
        _set(moduleId, ModuleStatus.enabled);
        var railway = 0, air = 0;
        final openers = HomeTravelTicketsOpeners(openRailway: (_) async => railway++, openAir: (_) async => air++);
        await t.pumpWidget(_host((c) => open(openers, c)));
        await t.tap(find.byKey(_tap));
        await t.pump(const Duration(milliseconds: 150));
        await t.tap(find.byKey(_tap));
        await t.pump();
        expect((railway, air), moduleId == 'railway_tickets' ? (1, 0) : (0, 1));
        expect(find.byType(SnackBar), findsNothing);
        await t.pump(kHomeGatedOpenerCooldown);
      });
    });
  }

  group('сукут очувчилар (сохтасиз)', () {
    testWidgets('Поезд: Android — openExternalApp → native openApp(com.axonlogic.uzrailway), 150 мс дан кейинги босиш йўқ',
        (t) async {
      _set('railway_tickets', ModuleStatus.enabled);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('uz.ava.gurlan/external_app');
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add('${call.method}:${(call.arguments as Map)['package']}');
        return true;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final openers = HomeTravelTicketsOpeners();
      await t.pumpWidget(_host((c) => openers.railway(c)));
      await t.tap(find.byKey(_tap));
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.byKey(_tap));
      await t.pump();
      expect(calls, ['openApp:com.axonlogic.uzrailway']);
      expect(find.byType(SnackBar), findsNothing);
      await t.pump(kHomeGatedOpenerCooldown);
      // Тест танаси ичида қайтарилади: flutter_test инвариантни addTearDown'дан ОЛДИН текширади («foundation debug
      // variable was changed by the test»); addTearDown — тест эрта йиқилса ҳам тозалансин.
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Авиа: ҳақиқий варақ; қатор → url_launcher (ташқи) ўша расмий URL БИР марта', (t) async {
      _set('air_tickets', ModuleStatus.enabled);
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final urls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') urls.add((call.arguments as Map)['url'] as String);
        return true;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final openers = HomeTravelTicketsOpeners();
      await t.pumpWidget(_host((c) => openers.air(c)));
      await t.tap(find.byKey(_tap));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('air_tickets_sheet')), findsOneWidget);
      expect(openers.airOpener.busy, isTrue, reason: 'варақ очиқ — қулф');
      await t.tap(find.byKey(const ValueKey('air_option_centrum_air')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('air_tickets_sheet')), findsNothing);
      expect(urls, ['https://centrum-air.com/en']);
      expect(find.byType(SnackBar), findsNothing);
      await t.pump(kHomeGatedOpenerCooldown);
      expect(openers.airOpener.busy, isFalse);
    });
  });
}
