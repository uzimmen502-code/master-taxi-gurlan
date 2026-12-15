// Proposal §7 тешиги (эга 2026-12-15): гилам буюртмаси ҳар чақирувда ЯНГИ идемпотентлик калити олар эди — жавоб
// йўқолиб қайта босилса иккинчи буюртма. Энди калит форма биринчи юборилганда БИР МАРТА ясалади ва қайта уринишда
// ўша калит кетади (сервер `wallet_idempotency/carpet_<калит>` бўйича ўша буюртмани қайтаради — сервер ўзгармади).
import 'package:ava_gurlan/features/carpet_wash/screens/carpet_wash_screen.dart';
import 'package:ava_gurlan/models/user_model.dart';
import 'package:ava_gurlan/repositories/settings_repository.dart';
import 'package:ava_gurlan/repositories/user_repository.dart';
import 'package:ava_gurlan/services/carpet_wash_service.dart';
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

class _Carpet extends Fake implements CarpetWashService {
  final keys = <String?>[];
  Object? error = FirebaseFunctionsException(code: 'unavailable', message: 'network');

  @override
  Future<String> placeOrder({
    required int carpetCount,
    required String pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String note = '',
    String? idempotencyKey,
  }) async {
    keys.add(idempotencyKey);
    final e = error;
    if (e != null) throw e;
    return 'cw1';
  }
}

Future<void> _open(WidgetTester t, _Carpet svc, {Key? key}) async {
  await t.pumpWidget(MultiProvider(
    providers: [
      Provider<UserRepository>.value(value: _Users()),
      Provider<SettingsRepository>.value(value: _Settings()),
    ],
    child: MaterialApp(home: CarpetWashScreen(key: key, service: svc)),
  ));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField).at(1), 'Гурлан, Мустақиллик кўчаси 5');
  await t.pump();
}

Future<void> _submit(WidgetTester t) async {
  await t.tap(find.text('carpet_submit'));
  await t.pumpAndSettle();
  // Хато SnackBar'и пастдаги тугмани ёпмасин.
  ScaffoldMessenger.of(t.element(find.byType(Scaffold).first)).removeCurrentSnackBar();
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '+998901234567', 'user_name': 'Али'}));

  testWidgets('тармоқ хатосидан кейин қайта юбориш — ЎША калит (иккинчи буюртма йўқ)', (t) async {
    final svc = _Carpet();
    await _open(t, svc);
    await _submit(t);
    await _submit(t);
    expect(svc.keys.length, 2);
    expect(svc.keys[0], isNotNull);
    expect(svc.keys[0], matches(RegExp(r'^[0-9a-f]{32}$')), reason: 'newRequestId — сервер қолипига мос');
    expect(svc.keys[1], svc.keys[0]);
  });

  testWidgets('сервер рад этгандан кейин (аниқ натижа) ҳам ўша калит — идем ҳужжати ёзилмаган, дубль йўқ', (t) async {
    final svc = _Carpet()..error = FirebaseFunctionsException(code: 'invalid-argument', message: 'carpetCount 1..20');
    await _open(t, svc);
    await _submit(t);
    svc.error = null;
    await t.tap(find.text('carpet_submit'));
    await t.pump();
    expect(svc.keys.length, 2);
    expect(svc.keys[1], svc.keys[0]);
  });

  testWidgets('янги форма (экран қайта очилди) — янги калит', (t) async {
    final a = _Carpet();
    await _open(t, a, key: const ValueKey('first'));
    await _submit(t);
    final b = _Carpet();
    await _open(t, b, key: const ValueKey('second'));
    await _submit(t);
    expect(a.keys.single, isNot(b.keys.single));
  });
}
