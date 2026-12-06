import 'dart:async';

import 'package:ava_gurlan/core/navigation/app_route_observer.dart';
import 'package:ava_gurlan/core/navigation/tab_visibility.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_screen_playback.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Аудит H9 (2026-12-07): AVAGram таби тирик сақланади — яширилганда плеерлар бўшатилади (видео/овоз яширинда
/// ўйнамайди), қайта танланганда ижро давом этади.
class _Player extends StatefulWidget {
  const _Player(this.log);
  final List<String> log;

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> with WidgetsBindingObserver, RouteAware, TvScreenPlayback {
  @override
  void initState() {
    super.initState();
    tvBindPlayback();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    tvSubscribeRoute();
  }

  @override
  void dispose() {
    tvUnbindPlayback();
    super.dispose();
  }

  @override
  void tvOnPlaybackBlocked() => widget.log.add('blocked');

  @override
  void tvOnPlaybackAllowed() => widget.log.add('allowed canPlay=$tvCanPlay');

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('таб яширилди — ижро тўхтайди; қайтди — давом этади; ўзгаришсиз — ҳеч нарса', (tester) async {
    final log = <String>[];
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [appRouteObserver],
      home: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, v, __) => TabVisibility(visible: v, child: _Player(log)),
      ),
    ));
    expect(log, isEmpty, reason: 'кўринадиган табда биринчи қуришда ҳеч нарса');

    visible.value = false;
    await tester.pump();
    expect(log, ['blocked']);

    visible.value = true;
    await tester.pump(); // қуриш
    await tester.pump(); // кейинги кадр (post-frame) — ижро
    expect(log, ['blocked', 'allowed canPlay=true']);

    visible.value = true;
    await tester.pump();
    await tester.pump();
    expect(log, hasLength(2), reason: 'чегара: ўша қиймат — қайта ижро йўқ');
  });

  testWidgets('таб ташқарисида (оддий route) — доим кўринади деб ҳисобланади', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(MaterialApp(navigatorObservers: [appRouteObserver], home: _Player(log)));
    final state = tester.state<_PlayerState>(find.byType(_Player));
    expect(state.tvTabVisible, isTrue);
    expect(state.tvCanPlay, isTrue);
    expect(log, isEmpty);
  });

  testWidgets('яширин табда устидаги саҳифа ёпилса ҳам ижро бошланмайди', (tester) async {
    final log = <String>[];
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [appRouteObserver],
      home: TabVisibility(visible: false, child: _Player(log)),
    ));
    // Яширин ҳолатда яратилди — плеерлар бўшатилган, ижро мумкин эмас.
    final state = tester.state<_PlayerState>(find.byType(_Player));
    expect(log, ['blocked']);
    expect(state.tvCanPlay, isFalse);
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('top')))));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(log.where((e) => e.startsWith('allowed')), isEmpty, reason: 'didPopNext — таб яширин, ижро йўқ');
  });
}
