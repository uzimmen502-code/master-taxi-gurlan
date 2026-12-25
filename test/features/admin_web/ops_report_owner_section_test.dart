import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// «Харажатлар ҳисоботи» админ панел бўлими — admin/superadmin ЁКИ эга рақами (эга 2026-12-25 «ҳа»; шу куни
/// эрталабки «фақат шу рақамга» бекор). Бўлим рухсати (grant) очмайди. `admin_shell.dart` `dart:html`ни импорт
/// қилади — VM тестида юкланмайди, манба матни текширилади (dispatcher_scope_sections_test.dart намунаси).
void main() {
  final src = File('lib/features/admin_web/screens/admin_shell.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  final start = src.indexOf('static const _sections = [');
  final end = src.indexOf('\n  ];', start);
  final sectionsSrc = src.substring(start, end);

  String sectionBlock(String label) {
    final i = sectionsSrc.indexOf("label: '$label',");
    expect(i, greaterThan(0), reason: 'бўлим топилмади: $label');
    final from = sectionsSrc.lastIndexOf('_AdminSection(', i);
    final to = sectionsSrc.indexOf('\n    ),', i);
    return sectionsSrc.substring(from, to);
  }

  test('«Харажатлар ҳисоботи» бўлими — access ownerPhoneOrAdmin', () {
    final block = sectionBlock('Харажатлар ҳисоботи');
    expect(block, contains('access: _SectionAccess.ownerPhoneOrAdmin,'));
    expect(block, isNot(contains('_SectionAccess.users')));
    expect(block, isNot(contains('grantSection:')), reason: 'бўлим рухсати (grant) билан очилмасин');
  });

  test('ownerPhoneOrAdmin фақат шу бўлимда — бошқа бўлимлар ўзгармаган', () {
    expect('_SectionAccess.ownerPhoneOrAdmin'.allMatches(sectionsSrc).length, 1);
  });

  test('`_roleAllows`: ownerPhoneOrAdmin — фақат admin/superadmin (dispatcher/finance эмас)', () {
    final i = src.indexOf('case _SectionAccess.ownerPhoneOrAdmin:');
    expect(i, greaterThan(0));
    final j = src.indexOf('case _SectionAccess.', i + 1);
    final body = src.substring(i, j < 0 ? src.indexOf('\n    }', i) : j);
    expect(body, contains("r == 'admin' || r == 'superadmin'"));
    expect(body, isNot(contains('dispatcher')));
    expect(body, isNot(contains('finance')));
  });

  test('`visibleFor`: ownerPhoneOrAdmin — роль + рақам `opsCostReportVisibleFor` билан, grant текширувидан ОЛДИН', () {
    final i = src.indexOf('bool visibleFor(');
    expect(i, greaterThan(0));
    final own = src.indexOf('_SectionAccess.ownerPhoneOrAdmin', i);
    final grant = src.indexOf('final gs = grantSection;', i);
    expect(own, greaterThan(0));
    expect(grant, greaterThan(own), reason: 'ownerPhoneOrAdmin текшируви grant текширувидан олдин қайтади');
    expect(src.substring(own, grant), contains('opsCostReportVisibleFor(role: role, phone:'));
    expect(src, contains("import '../../ops_report/ops_cost_report_entry.dart';"));
    // Рақам auth'дан (токен телефони), клиент киритган қиймат эмас.
    expect(src, contains('s.visibleFor(role, _grants.has, auth.phoneDigits)'));
  });
}
