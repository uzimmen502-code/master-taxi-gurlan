// Тезлик аудити 2-тўлқин (эга 2026-12-15), 2-банд — Marshrut «ҳайдовчи қабул қилди» экрани: ҳар сониялик
// setState бутун экранни қурарди ва build() ичидаги 2 та listener (safar + jadval) ҳар сонияда узилиб
// қайта уланарди. Энди оқимлар initState'да, сониялик тиқ фақат вақт матнларини қайта чизади.

import 'dart:async';

import 'package:ava_gurlan/features/marshrut/passenger/screens/marshrut_accepted_screen.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/models/schedule.dart';
import 'package:ava_gurlan/repositories/rides_repository.dart';
import 'package:ava_gurlan/repositories/schedules_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Rides extends Fake implements RidesRepository {
  int watchCalls = 0;
  final trips = StreamController<ActiveTrip>.broadcast();

  @override
  Stream<ActiveTrip> watch(String tripId) {
    watchCalls++;
    return trips.stream;
  }
}

class _Schedules extends Fake implements SchedulesRepository {
  int watchCalls = 0;

  @override
  Stream<Schedule?> watchById(String id) {
    watchCalls++;
    return Stream<Schedule?>.value(null);
  }
}

const _trip = ActiveTrip(
  id: 't1',
  status: 'accepted',
  scheduleId: 's1',
  driverName: 'Ali',
  driverPhone: '998901112233',
  userLat: 41.55,
  userLng: 60.43,
  driverLat: 41.56,
  driverLng: 60.44,
);

void main() {
  testWidgets('сониялар ўтади — listener\'лар БИР марта, экран қайта қурилмайди, вақт матни янгиланади',
      (tester) async {
    final rides = _Rides();
    final schedules = _Schedules();
    var screenBuilds = 0;
    var tickBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is MarshrutAcceptedScreen) screenBuilds++;
      if (element.widget is ValueListenableBuilder<int>) tickBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<RidesRepository>.value(value: rides),
        Provider<SchedulesRepository>.value(value: schedules),
      ],
      child: const MaterialApp(home: MarshrutAcceptedScreen(trip: _trip)),
    ));
    await tester.pump();
    final screenBuildsAfterOpen = screenBuilds;
    final tickBuildsAfterOpen = tickBuilds;

    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }

    expect(rides.watchCalls, 1, reason: 'аввал ҳар сонияда safar listener\'и қайта очиларди');
    expect(schedules.watchCalls, 1, reason: 'аввал ҳар сонияда jadval listener\'и қайта очиларди');
    expect(screenBuilds, screenBuildsAfterOpen, reason: 'сониялик тиқ бутун экранни қурмайди');
    expect(tickBuilds - tickBuildsAfterOpen, greaterThanOrEqualTo(5 * 2),
        reason: 'иккала вақт матни ҳар сонияда янгиланади');
    expect(find.byKey(const ValueKey('marshrut_eta_countdown')), findsOneWidget);

    // Safar янгиланиши — экран қайта қурилади, лекин listener'лар қайта очилмайди.
    rides.trips.add(const ActiveTrip(
      id: 't1',
      status: 'accepted',
      scheduleId: 's1',
      driverName: 'Vali',
      driverPhone: '998901112233',
      driverLat: 41.57,
      driverLng: 60.45,
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Vali'), findsOneWidget);
    expect(rides.watchCalls, 1);
    expect(schedules.watchCalls, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
