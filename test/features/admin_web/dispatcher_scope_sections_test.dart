import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Диспетчер доираси «A» (эга 2026-12-07): dispatcher админ панелда ФАҚАТ буюртма ва курьер бўлимларини
/// кўради. `admin_shell.dart` `dart:html`ни импорт қилади — VM тестида юкланмайди, манба матни текширилади.
void main() {
  final src = File('lib/features/admin_web/screens/admin_shell.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  final start = src.indexOf('static const _sections = [');
  final end = src.indexOf('\n  ];', start);
  final sectionsSrc = src.substring(start, end);

  List<String> sectionLabels() =>
      RegExp(r"^\s+label: '([^']+)',", multiLine: true)
          .allMatches(sectionsSrc)
          .map((m) => m.group(1)!)
          .toList();

  String sectionBlock(String label) {
    final i = sectionsSrc.indexOf("label: '$label',");
    final from = sectionsSrc.lastIndexOf('_AdminSection(', i);
    final to = sectionsSrc.indexOf('\n    ),', i);
    return sectionsSrc.substring(from, to);
  }

  /// `_roleAllows` ичидаги битта `case` танаси.
  String caseBody(String access) {
    final i = src.indexOf('case _SectionAccess.$access:');
    final j = src.indexOf('case _SectionAccess.', i + 1);
    return src.substring(i, j < 0 ? src.indexOf('\n    }', i) : j);
  }

  const dispatchSections = [
    'Буюртмалар',
    'Курьер',
    'Курьерлар',
    'Gilam yuvish',
    'Sut qabul',
  ];

  test('dispatcher кўрадиган бўлимлар — фақат буюртма ва курьер (5 та)', () {
    final withDispatch = sectionLabels()
        .where((l) => sectionBlock(l).contains('_SectionAccess.dispatch'))
        .toList();
    expect(withDispatch, dispatchSections);
  });

  test('`dispatch` — admin/superadmin/dispatcher; бошқа даражаларда dispatcher йўқ', () {
    expect(caseBody('dispatch'), contains("'dispatcher'"));
    for (final a in ['ops', 'finance', 'opsAndFinance', 'users', 'superOnly']) {
      expect(caseBody(a), isNot(contains("'dispatcher'")), reason: a);
    }
    expect(caseBody('ops'), contains("r == 'admin'"));
    expect(caseBody('ops'), contains("r == 'superadmin'"));
  });

  test('сукут (access берилмаган) — `ops`, яъни dispatcher учун ёпиқ', () {
    expect(src, contains('this.access = _SectionAccess.ops,'));
    for (final l in ['Monitoring Center', 'Маҳсулoтлaр', 'Чат қўллaб-қуввaтлaш', 'Birthday bonus', 'AVAGram']) {
      expect(sectionBlock(l), isNot(contains('_SectionAccess.dispatch')), reason: l);
    }
  });
}
