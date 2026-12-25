import 'dart:io';

import 'package:ava_gurlan/features/ops_report/ops_cost_report_entry.dart';
import 'package:flutter_test/flutter_test.dart';

/// «Харажатлар ҳисоботи» кунлик push'и (эга 2026-12-25): сервер functions/ops_cost_report.js `notifyOwners` →
/// `{type: ops_cost_report, screen: ops_cost_report}` ва admin_news `source: ops_cost_report`. Иккала йўл ҳам
/// `OpsCostReportScreen`ни очади (рухсат — серверда). `push_navigation.dart` `dart:*`/Firebase'га боғлиқ — йўналтириш
/// манба матнида текширилади (push_navigation_courier_tracking_test намунаси: предикат + манба).
void main() {
  group('opsCostReportPushOpens', () {
    test('push: type ёки screen = ops_cost_report → очилади (бўш жой кесилади)', () {
      expect(opsCostReportPushOpens(type: 'ops_cost_report', screen: ''), isTrue);
      expect(opsCostReportPushOpens(type: 'general', screen: 'ops_cost_report'), isTrue);
      expect(opsCostReportPushOpens(screen: ' ops_cost_report '), isTrue);
    });
    test('«Хабарлар»: source = ops_cost_report → очилади', () {
      expect(opsCostReportPushOpens(source: 'ops_cost_report'), isTrue);
      expect(kOpsReportNewsSource, 'ops_cost_report');
    });
    test('бошқа push/манба → йўқ (аввалги йўллар ўзгармайди)', () {
      expect(opsCostReportPushOpens(type: 'order', screen: 'news'), isFalse);
      expect(opsCostReportPushOpens(type: 'family_robot', screen: 'relatives'), isFalse);
      expect(opsCostReportPushOpens(source: 'sm_gift_received'), isFalse);
      expect(opsCostReportPushOpens(source: 'ops_cost_report_x'), isFalse);
      expect(opsCostReportPushOpens(), isFalse);
    });
  });

  group('йўналтириш (манба матни)', () {
    final pn = File('lib/services/push_navigation.dart').readAsStringSync();
    test('handleData: ops_cost_report → OpsCostReportScreen, супермаркет/байрам йўлларидан ОЛДИН', () {
      final i = pn.indexOf('opsCostReportPushOpens(type: type, screen: screen)');
      expect(i, greaterThan(0));
      expect(pn.substring(i, i + 200), contains('const OpsCostReportScreen()'));
      expect(pn.substring(i, i + 200), contains('return;'));
      expect(i, lessThan(pn.indexOf('final sm = supermarketPushTarget(data);')));
      expect(pn, contains("import '../features/ops_report/screens/ops_cost_report_screen.dart';"));
    });
    final hub = File('lib/features/profile/screens/news_hub_screen.dart').readAsStringSync();
    test('«Хабарлар» _open: source = ops_cost_report → OpsCostReportScreen (NewsDetailScreen эмас)', () {
      final i = hub.indexOf('opsCostReportPushOpens(source: fp.source)');
      expect(i, greaterThan(0));
      expect(hub.substring(i, i + 200), contains('const OpsCostReportScreen()'));
      expect(i, lessThan(hub.indexOf('final family = familyRouteOf(')));
    });
  });
}
