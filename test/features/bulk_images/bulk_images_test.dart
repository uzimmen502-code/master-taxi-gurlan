import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ava_gurlan/features/admin_web/screens/supermarket_import_admin_tab.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_supermarket_service.dart';
import 'package:ava_gurlan/features/bulk_images/bulk_images_screen.dart';
import 'package:ava_gurlan/features/bulk_images/bulk_images_service.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_registration.dart' show SmPartnerRegInfo;
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_screen.dart';
import 'package:ava_gurlan/features/supermarket/partner/sm_partner_service.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// «Расмларни оммавий юклаш» (эга 2026-11-29): файл тайёрлаш (ZIP мижозда), моделлар, экран оқими, 3 тил калитлари.
/// Тестда `tr` калитнинг ўзини қайтаради.
class _FakeService extends BulkImagesService {
  _FakeService({this.previewError}) : super(phone: () async => '998901112233');

  final Object? previewError;
  final uploaded = <String>[];
  final progress = <String>[];
  String? previewScopeFn;
  String? previewMarket;
  String? previewRequestId;
  int confirms = 0;
  String? previewBusinessId;
  String? confirmBusinessId;

  @override
  Future<void> upload({required String requestId, required List<BulkImageFile> files, void Function(int, int)? onProgress}) async {
    for (final f in files) {
      uploaded.add('import_staging/998901112233/$requestId/${f.name}|${f.contentType}');
      onProgress?.call(uploaded.length, files.length);
    }
  }

  @override
  Future<BulkImagesPreview> preview(BulkImagesScope scope, {required String requestId, String? market, String? businessId}) async {
    previewScopeFn = scope.previewFn;
    previewBusinessId = businessId;
    previewMarket = market;
    previewRequestId = requestId;
    if (previewError != null) throw previewError!;
    return BulkImagesPreview.fromMap(_previewMap);
  }

  @override
  Future<BulkImagesResult> confirm(BulkImagesScope scope, String batchId, {String? businessId}) async {
    confirms++;
    confirmBusinessId = businessId;
    return BulkImagesResult.fromMap({
      'batchId': batchId,
      'status': confirms == 1 ? 'partial' : 'done',
      'counts': {'total': 3, 'replaced': 1, 'added': confirms == 1 ? 0 : 1, 'unchanged': 0, 'error': 1, 'pending': confirms == 1 ? 1 : 0},
      'rows': [
        {'file': 'ZZ.jpg', 'sku': 'ZZ', 'slot': 1, 'status': 'error', 'errors': ['SKU_NOT_FOUND']},
      ],
    });
  }
}

class _FakePartnerList extends SmPartnerService {
  int loads = 0;

  // Кабинет фақат фаол «AVA ҳамкори»га (эга 2026-12-03) — сохта сервис ҳам фаол ҳолат беради (аввал тармоққа борарди).
  @override
  Future<SmPartnerRegInfo> registration({String? districtId, String? businessId}) async =>
      SmPartnerRegInfo.fromMap({'offerVersion': 'partner-offer-v1', 'state': 'active', 'partner': {'companyName': 'Ферма', 'directions': <String>[]}});

  @override
  Future<({List<SmPartnerOrder> orders, int pending})> myOrders() async => (orders: const <SmPartnerOrder>[], pending: 0);

  @override
  Future<SmFarmerOfferInfo> farmerOffer() async => throw Exception('no farmer');

  @override
  Future<List<SmPartnerOffer>> myOffers() async {
    loads++;
    return const [];
  }
}

const _previewMap = <String, dynamic>{
  'batchId': 'bim_abc',
  'counts': {'total': 3, 'ready': 2, 'errors': 1, 'replace': 1, 'add': 1, 'products': 1},
  'rows': [
    {'i': 0, 'file': 'A-1.jpg', 'sku': 'A-1', 'slot': 1, 'title': 'Un', 'action': 'replace', 'position': 1, 'errors': []},
    {'i': 1, 'file': 'A-1_3.png', 'sku': 'A-1', 'slot': 3, 'title': 'Un', 'action': 'add', 'position': 2, 'errors': []},
    {'i': 2, 'file': 'ZZ.jpg', 'sku': 'ZZ', 'slot': 1, 'title': '', 'action': 'error', 'position': 0, 'errors': ['SKU_NOT_FOUND']},
  ],
  'quota': {'used': 2, 'max': 10},
};

Uint8List _bytes(int n) => Uint8List.fromList(List.filled(n, 7));
BulkPickedFile _f(String name, [int n = 10]) => (name: name, bytes: _bytes(n));

Uint8List _zip(Map<String, int> entries) {
  final a = Archive();
  entries.forEach((name, n) => a.addFile(ArchiveFile.bytes(name, _bytes(n))));
  return ZipEncoder().encodeBytes(a);
}

Widget _host(Widget child) => MaterialApp(home: child);

void main() {
  group('prepareBulkImageFiles (мижоз)', () {
    test('расмлар ўтади; тур/ҳажм/бўш/такрор ном — ўтказилади (сабаб коди билан)', () {
      final r = prepareBulkImageFiles([
        _f('A-1.jpg'),
        _f('A-1_2.PNG'),
        _f('B.webp'),
        _f('doc.pdf'),
        _f('big.jpg', BulkImagesLimits.maxFileBytes + 1),
        _f('empty.jpg', 0),
        _f('a-1.JPG'),
      ]);
      expect(r.files.map((f) => '${f.name}|${f.contentType}'), ['A-1.jpg|image/jpeg', 'A-1_2.PNG|image/png', 'B.webp|image/webp']);
      expect(r.skipped.map((s) => '${s.name}:${s.code}'),
          ['doc.pdf:FILE_TYPE_INVALID', 'big.jpg:FILE_TOO_LARGE', 'empty.jpg:FILE_EMPTY', 'a-1.JPG:NAME_DUPLICATE']);
    });

    test('ZIP мижозда очилади: папкалар ташланади, __MACOSX/яширин эътиборсиз, расм бўлмагани ўтказилади', () {
      final zip = _zip({'photos/A-1.jpg': 5, 'photos/sub/A-1_2.jpeg': 6, '__MACOSX/photos/._A-1.jpg': 3, '.DS_Store': 2, 'readme.txt': 4});
      final r = prepareBulkImageFiles([(name: 'all.zip', bytes: zip), _f('C.png')]);
      expect(r.files.map((f) => f.name), ['A-1.jpg', 'A-1_2.jpeg', 'C.png']);
      expect(r.files.first.bytes.length, 5);
      expect(r.skipped.map((s) => '${s.name}:${s.code}'), ['readme.txt:FILE_TYPE_INVALID']);
    });

    test('бузилган ZIP — ZIP_INVALID; 100 МБ дан катта ZIP — ZIP_TOO_LARGE (очилмайди)', () {
      final bad = prepareBulkImageFiles([(name: 'x.zip', bytes: Uint8List.fromList(utf8.encode('not a zip')))]);
      expect(bad.skipped.single.code, 'ZIP_INVALID');
      final big = prepareBulkImageFiles([(name: 'big.zip', bytes: Uint8List(BulkImagesLimits.maxZipBytes + 1))]);
      expect(big.skipped.single.code, 'ZIP_TOO_LARGE');
      expect(big.files, isEmpty);
    });

    test('500 дан ортиқ файл — ортиғи TOO_MANY_FILES (сервер чегараси билан бир хил)', () {
      final r = prepareBulkImageFiles([for (var i = 0; i <= BulkImagesLimits.maxFiles; i++) _f('F$i.jpg', 1)]);
      expect(r.files.length, BulkImagesLimits.maxFiles);
      expect(r.skipped.single.code, 'TOO_MANY_FILES');
    });
  });

  group('моделлар ва хато калитлари', () {
    test('preview / result парсинг', () {
      final p = BulkImagesPreview.fromMap(_previewMap);
      expect((p.batchId, p.ready, p.errors, p.replace, p.add, p.products, p.quotaMax), ('bim_abc', 2, 1, 1, 1, 1, 10));
      expect(p.canConfirm, isTrue);
      expect(p.errorRows.single.file, 'ZZ.jpg');
      expect(p.okRows.map((r) => r.position), [1, 2]);
      expect(BulkImagesPreview.fromMap(const {}).canConfirm, isFalse);
      final r = BulkImagesResult.fromMap({'status': 'partial', 'counts': {'replaced': 2, 'pending': 3}});
      expect((r.isPartial, r.replaced, r.pending), (true, 2, 3));
    });

    test('код → калит; номаълум — умумий; сервер details.code ўқилади', () {
      expect(bulkImagesErrorKey('SKU_NOT_FOUND'), 'bimg_err_sku_not_found');
      expect(bulkImagesErrorKey('STACK_TRACE_xyz'), 'bimg_err_generic');
      expect(bulkImagesExceptionCode(FirebaseFunctionsException(message: 'x', code: 'resource-exhausted', details: {'code': 'DAILY_LIMIT'})), 'DAILY_LIMIT');
      expect(bulkImagesExceptionCode(const BulkImagesException('UPLOAD_FAILED')), 'UPLOAD_FAILED');
      expect(BulkImagesService.newRequestId(), matches(RegExp(r'^bi-[a-z0-9]{20}$')));
      expect(BulkImagesScope.wholesale.maxSlots, 7);
      expect(BulkImagesScope.smPartner.previewFn, 'partnerSupermarketBulkImagesPreview');
    });

    test('3 тил: кодда ишлатилган ҳар bimg_ калити ва ҳар хато коди uz_Cyrl / uz_Latn / ru да бор', () {
      final src = [
        File('lib/features/bulk_images/bulk_images_screen.dart').readAsStringSync(),
        File('lib/features/wholesale/screens/wholesale_market_screen.dart').readAsStringSync(),
        File('lib/features/supermarket/partner/sm_partner_screen.dart').readAsStringSync(),
        File('lib/features/admin_web/screens/supermarket_import_admin_tab.dart').readAsStringSync(),
      ].join('\n');
      final used = RegExp(r"'(bimg_[a-z_]+)'").allMatches(src).map((m) => m.group(1)!).toSet()
        ..addAll(kBulkImagesErrorCodes.map(bulkImagesErrorKey))
        ..add('bimg_err_generic');
      for (final lang in ['uz_Cyrl', 'uz_Latn', 'ru']) {
        final m = jsonDecode(File('assets/lang/$lang.json').readAsStringSync()) as Map<String, dynamic>;
        final missing = used.where((k) => (m[k] as String?)?.isNotEmpty != true).toList();
        expect(missing, isEmpty, reason: lang);
      }
      final latn = jsonDecode(File('assets/lang/uz_Latn.json').readAsStringSync()) as Map<String, dynamic>;
      expect(latn['bimg_entry'], 'Rasmlarni ommaviy yuklaş', reason: 'янги лотин алифбоси (ş)');
      for (final k in latn.keys.where((k) => k.startsWith('bimg_'))) {
        expect(RegExp(r"o'|g'|sh|ch", caseSensitive: false).hasMatch('${latn[k]}'), isFalse, reason: k);
      }
    });
  });

  group('экран', () {
    testWidgets('танлаш → юклаш (staging йўли) → текширув жадвали → тасдиқлаш → partial → давом → done', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final svc = _FakeService();
      await tester.pumpWidget(_host(BulkImagesScreen(
        scope: BulkImagesScope.wholesale,
        market: 'china',
        service: svc,
        newRequestId: () => 'bi-test0000000000000001',
        pickFiles: () async => [_f('A-1.jpg'), _f('A-1_3.png'), _f('ZZ.jpg'), _f('notes.txt')],
      )));
      expect(find.text('bimg_rule_help'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bimg-pick')));
      await tester.pumpAndSettle();
      expect(svc.uploaded, [
        'import_staging/998901112233/bi-test0000000000000001/A-1.jpg|image/jpeg',
        'import_staging/998901112233/bi-test0000000000000001/A-1_3.png|image/png',
        'import_staging/998901112233/bi-test0000000000000001/ZZ.jpg|image/jpeg',
      ]);
      expect((svc.previewScopeFn, svc.previewMarket, svc.previewRequestId),
          ('wholesaleBulkImagesPreview', 'china', 'bi-test0000000000000001'));
      expect(find.text('bimg_preview_title'), findsOneWidget);
      expect(find.byKey(const ValueKey('bimg-row-A-1.jpg')), findsOneWidget);
      expect(find.text('bimg_err_sku_not_found'), findsOneWidget);
      expect(find.byKey(const ValueKey('bimg-skipped')), findsOneWidget, reason: 'notes.txt мижозда ўтказилди');
      expect(find.text('bimg_confirm_btn'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bimg-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('bimg_result_partial'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bimg-continue')));
      await tester.pumpAndSettle();
      expect(svc.confirms, 2);
      expect(find.text('bimg_result_done'), findsOneWidget);
      expect(find.text('bimg_moderation_note'), findsOneWidget);
    });

    testWidgets('бизнес каталоги (эга 2026-11-29): businessId preview ва confirm чақирувларига юборилади; 7 расм; модерация изоҳи', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final svc = _FakeService();
      await tester.pumpWidget(_host(BulkImagesScreen(
        scope: BulkImagesScope.business,
        businessId: 'fab1',
        service: svc,
        pickFiles: () async => [_f('A-1.jpg')],
      )));
      expect(find.text('bimg_rule_help'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bimg-pick')));
      await tester.pumpAndSettle();
      expect((svc.previewScopeFn, svc.previewBusinessId, svc.previewMarket), ('businessBulkImagesPreview', 'fab1', null));
      await tester.tap(find.byKey(const ValueKey('bimg-confirm')));
      await tester.pumpAndSettle();
      expect(svc.confirmBusinessId, 'fab1');
      await tester.tap(find.byKey(const ValueKey('bimg-continue')));
      await tester.pumpAndSettle();
      expect(find.text('bimg_moderation_note'), findsOneWidget);
    });

    testWidgets('сервер хатоси — фойдаланувчи матни (стек эмас); супермаркетда 1 расм ёрдами', (tester) async {
      final svc = _FakeService(
          previewError: FirebaseFunctionsException(message: 'x', code: 'resource-exhausted', details: {'code': 'DAILY_LIMIT'}));
      await tester.pumpWidget(_host(BulkImagesScreen(
        scope: BulkImagesScope.smPartner,
        service: svc,
        pickFiles: () async => [_f('kart-1.jpg')],
      )));
      expect(find.text('bimg_rule_help_single'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bimg-pick')));
      await tester.pumpAndSettle();
      expect(svc.previewMarket, isNull);
      expect(find.text('bimg_err_daily_limit'), findsOneWidget);
    });

    testWidgets('фақат яроқсиз файллар — юкланмайди, NO_FILES', (tester) async {
      final svc = _FakeService();
      await tester.pumpWidget(_host(BulkImagesScreen(scope: BulkImagesScope.smAdmin, service: svc, pickFiles: () async => [_f('a.gif')])));
      await tester.tap(find.byKey(const ValueKey('bimg-pick')));
      await tester.pumpAndSettle();
      expect(svc.uploaded, isEmpty);
      expect(svc.previewScopeFn, isNull);
      expect(find.text('bimg_err_no_files'), findsOneWidget);
    });

    testWidgets('ҳамкор экранида «Расмларни оммавий юклаш» → экран; ўзгариш бўлса таклифлар қайта юкланади', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final svc = _FakePartnerList();
      await tester.pumpWidget(_host(SmPartnerScreen(
        service: svc,
        loadTaxonomy: () async => SmTaxonomy.empty,
        bulkImagesScreen: () => Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(key: const ValueKey('fake-bulk-done'), onPressed: () => Navigator.pop(ctx, true), child: const Text('ok')),
          ),
        ),
      )));
      await tester.pumpAndSettle();
      expect(svc.loads, 1);
      // Эга 2026-12-07: «Кўп маҳсулот қўшиш» экрани (3-қадам — расмлар).
      await tester.tap(find.byKey(const ValueKey('smp_bulk_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smp_bulk_images')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fake-bulk-done')));
      await tester.pumpAndSettle();
      expect(svc.loads, 2);
    });

    testWidgets('админ Excel табида «Расмларни оммавий юклаш» тугмаси экранни очади', (tester) async {
      await tester.pumpWidget(_host(Scaffold(body: SmImportAdminTab(service: AdminSupermarketService()))));
      expect(find.byKey(const ValueKey('sm_import_bulk_images')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sm_import_bulk_images')));
      await tester.pumpAndSettle();
      expect(find.byType(BulkImagesScreen), findsOneWidget);
      expect(find.text('bimg_rule_help_single'), findsOneWidget);
    });
  });
}
