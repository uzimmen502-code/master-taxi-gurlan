// Proposal §7 тешиги (эга 2026-12-15): сут буюртмаси ҳар чақирувда ЯНГИ идемпотентлик калити олар эди — жавоб
// йўқолиб қайта босилса иккинчи буюртма. Энди калит форма биринчи юборилганда БИР МАРТА ясалади ва қайта уринишда
// ўша калит кетади (сервер `wallet_idempotency/agro_<калит>` бўйича ўша буюртмани қайтаради — сервер ўзгармади).
import 'package:ava_gurlan/features/agro_pickup/screens/milk_pickup_screen.dart';
import 'package:ava_gurlan/models/user_model.dart';
import 'package:ava_gurlan/repositories/settings_repository.dart';
import 'package:ava_gurlan/repositories/user_repository.dart';
import 'package:ava_gurlan/services/agro_pickup_service.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Users extends Fake implements UserRepository {
  @override
  Future<UserModel?> getById(String uid) async => null;
}

class _Settings extends Fake implements SettingsRepository {}

class _Milk extends Fake implements AgroPickupService {
  final keys = <String?>[];
  Object? error = FirebaseFunctionsException(code: 'deadline-exceeded', message: 'timeout');

  @override
  Future<String> placeMilkOrder({
    required double literCount,
    required String pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String note = '',
    String? idempotencyKey,
  }) async {
    keys.add(idempotencyKey);
    final e = error;
    if (e != null) throw e;
    return 'mk1';
  }
}

Future<void> _open(WidgetTester t, _Milk svc, {Key? key}) async {
  await t.binding.setSurfaceSize(const Size(420, 1600));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MultiProvider(
    providers: [
      Provider<UserRepository>.value(value: _Users()),
      Provider<SettingsRepository>.value(value: _Settings()),
    ],
    child: MaterialApp(home: MilkPickupScreen(key: key, service: svc)),
  ));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField).at(1), 'Гурлан, Мустақиллик кўчаси 5');
  await t.pump();
}

Future<void> _submit(WidgetTester t) async {
  await t.tap(find.text('milk_submit'));
  await t.pumpAndSettle();
  ScaffoldMessenger.of(t.element(find.byType(Scaffold).first)).removeCurrentSnackBar();
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '+998901234567', 'user_name': 'Али'}));

  testWidgets('таймаутдан кейин қайта юбориш — ЎША калит (иккинчи буюртма йўқ)', (t) async {
    final svc = _Milk();
    await _open(t, svc);
    await _submit(t);
    await _submit(t);
    await _submit(t);
    expect(svc.keys.length, 3);
    expect(svc.keys.toSet().length, 1);
    expect(svc.keys.first, matches(RegExp(r'^[0-9a-f]{32}$')));
  });

  testWidgets('янги форма — янги калит', (t) async {
    final a = _Milk();
    await _open(t, a, key: const ValueKey('first'));
    await _submit(t);
    final b = _Milk();
    await _open(t, b, key: const ValueKey('second'));
    await _submit(t);
    expect(a.keys.single, isNot(b.keys.single));
  });
}
