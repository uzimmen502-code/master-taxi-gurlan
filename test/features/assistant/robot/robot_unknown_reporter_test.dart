// Топилмаган сўз (эга 2026-12-23): фақат сўзнинг ўзи, ≤ 60 белги; рақам (> 7), @ ёки ҳавола — юборилмайди;
// сеансда бир сўз бир марта; callable номи — `robotReportUnknown`.
import 'package:ava_gurlan/features/assistant/robot/robot_unknown_reporter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(RobotUnknownReporter.resetForTest);

  test('callable номи ўзгармас', () => expect(RobotUnknownReporter.callableName, 'robotReportUnknown'));

  test('тозалаш: кичик ҳарф, бўшлиқ, 60 белги; PII бўлиши мумкин — null', () {
    expect(RobotUnknownReporter.sanitize('  Тандир   НОН '), 'тандир нон');
    expect(RobotUnknownReporter.sanitize('а' * 80)!.length, 60);
    expect(RobotUnknownReporter.sanitize('998901234567'), isNull);
    expect(RobotUnknownReporter.sanitize('тел 90 123 45 67'), isNull);
    expect(RobotUnknownReporter.sanitize('ali@mail.uz'), isNull);
    expect(RobotUnknownReporter.sanitize('https://x.uz/a'), isNull);
    expect(RobotUnknownReporter.sanitize('t.me/kanal'), isNull);
    expect(RobotUnknownReporter.sanitize('585 проба'), '585 проба');
    expect(RobotUnknownReporter.sanitize('   '), isNull);
  });

  test('юбориш: фақат матн, бир сўз — бир марта, хато ютилади', () async {
    final sent = <String>[];
    RobotUnknownReporter.sink = (w) async {
      sent.add(w);
      if (w == 'хато') throw StateError('unavailable');
    };
    RobotUnknownReporter.report('Тандир');
    RobotUnknownReporter.report('тандир');
    RobotUnknownReporter.report('хато');
    RobotUnknownReporter.report('998901234567');
    await Future<void>.delayed(Duration.zero);
    expect(sent, ['тандир', 'хато']);
  });
}
