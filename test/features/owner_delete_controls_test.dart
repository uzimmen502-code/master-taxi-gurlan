// Эга ўз объектини яшириши/ёпиши/ўчириши (эга 2026-12-03) — клиент қисмлари: соф қоидалар ва виджетлар.
// Делегатсиз `context.tr(key)` калитнинг ўзини қайтаради.

import 'package:ava_gurlan/features/business_map/data/business_repository.dart';
import 'package:ava_gurlan/features/jobs/jobs_sections.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurant_models.dart';
import 'package:ava_gurlan/features/restaurants/merchant/merchant_menu_tab.dart';
import 'package:ava_gurlan/features/tutors/data/tutors_repository.dart';
import 'package:ava_gurlan/features/tutors/domain/tutor.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_cabinet_screen.dart';
import 'package:ava_gurlan/features/wholesale/models/wholesale_seller.dart';
import 'package:ava_gurlan/features/wholesale/widgets/wholesale_selling_toggle.dart';
import 'package:ava_gurlan/models/job_ad.dart';
import 'package:ava_gurlan/models/oil_vehicle.dart';
import 'package:ava_gurlan/repositories/oil_change_repository.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _rid = 'rst_abc';
String _url(String path, {String bucket = 'ava.firebasestorage.app', String host = 'firebasestorage.googleapis.com'}) =>
    'https://$host/v0/b/$bucket/o/${Uri.encodeComponent(path)}?alt=media&token=t';

MenuItem _dish(String id, String photo) => MenuItem(id: id, name: 'Osh', price: 30000, photoUrl: photo);

FirebaseFunctionsException _fx(String code) =>
    FirebaseFunctionsException(code: 'failed-precondition', message: code, details: {'code': code});

Map<String, dynamic> _tutorMap({String? ownerState}) => {
      'fullName': 'Алиев Вали',
      'subjects': ['math'],
      'centerKind': 'independent',
      'scope': 'district',
      'districtId': 'gurlan',
      'lessonMode': 'offline',
      'prices': {'individualOffline': 50000},
      'listed': ownerState == null,
      if (ownerState != null) 'ownerState': ownerState,
    };

class _FakeTutors extends TutorsRepository {
  _FakeTutors(this.profile);
  TutorProfile? profile;
  final calls = <String>[];

  @override
  Future<TutorProfile?> fetchMine(String phone) async => profile;

  @override
  Future<TutorStats> fetchMyStats(String phone) async => const TutorStats();

  @override
  Future<bool> setMyVisibility({required bool visible}) async {
    calls.add(visible ? 'show' : 'hide');
    profile = TutorProfile.tryFromMap('998901112233', _tutorMap(ownerState: visible ? null : 'hidden'));
    return visible;
  }

  @override
  Future<void> deleteMine() async {
    calls.add('delete');
    profile = null;
  }
}

void main() {
  group('Иш эълони яшириш (jobs)', () {
    test('ownerCanToggleHidden: фақат active ва inactive', () {
      expect(JobAd.ownerCanToggleHidden('active'), isTrue);
      expect(JobAd.ownerCanToggleHidden('inactive'), isTrue);
      for (final s in ['pending', 'blocked', 'completed', '']) {
        expect(JobAd.ownerCanToggleHidden(s), isFalse, reason: s);
      }
    });
    test('«Менинг эълонларим» ҳолат ёрлиғи: inactive → jobs_status_hidden', () {
      expect(JobsSections.statusKeyFor('inactive', expired: false), 'jobs_status_hidden');
      expect(JobsSections.statusKeyFor('active', expired: false), 'jobs_status_active');
    });
  });

  group('Таом расми (Storage)', () {
    test('ўз ресторан папкаси ва бошқа таом ишлатмаса — ўчирилади', () {
      final d = _dish('d1', _url('restaurant_images/$_rid/item_1.jpg'));
      expect(shouldDeleteDishPhoto(d, rid: _rid, all: [d, _dish('d2', '')]), isTrue);
    });
    test('бошқа таом шу расмни ишлатса — йўқ', () {
      final url = _url('restaurant_images/$_rid/item_1.jpg');
      expect(shouldDeleteDishPhoto(_dish('d1', url), rid: _rid, all: [_dish('d1', url), _dish('d2', url)]), isFalse);
    });
    test('бошқа ресторан папкаси / бошқа йўл / ташқи хост / бўш — йўқ', () {
      expect(shouldDeleteDishPhoto(_dish('d1', _url('restaurant_images/other/item.jpg')), rid: _rid, all: const []), isFalse);
      expect(shouldDeleteDishPhoto(_dish('d1', _url('profiles/$_rid/item.jpg')), rid: _rid, all: const []), isFalse);
      expect(shouldDeleteDishPhoto(_dish('d1', _url('restaurant_images/$_rid/x.jpg', host: 'example.com')), rid: _rid, all: const []),
          isFalse);
      expect(shouldDeleteDishPhoto(_dish('d1', ''), rid: _rid, all: const []), isFalse);
    });
  });

  group('«Менинг бизнесим» ўчириш хатолари', () {
    test('deleteErrorKey: блок / ресторан фаол буюртма / брон / бошқа', () {
      expect(BusinessRepository.deleteErrorKey(_fx('BUSINESS_BLOCKED')), 'bizmap_delete_blocked');
      expect(BusinessRepository.deleteErrorKey(_fx('RESTAURANT_HAS_ACTIVE_ORDERS')), 'bizmap_delete_rest_active_orders');
      expect(BusinessRepository.deleteErrorKey(_fx('RESTAURANT_HAS_ACTIVE_BOOKINGS')), 'bizmap_delete_rest_active_bookings');
      expect(BusinessRepository.deleteErrorKey(StateError('x')), 'bizmap_err_generic');
    });
  });

  group('Мой алмаштириш брони', () {
    OilBooking b(String status) => OilBooking(
        id: 'b1', uid: '998901112233', vehicleId: 'v', packageId: 'p', servicePointId: 's',
        slotAt: DateTime(2026, 12, 4, 10), status: status);
    test('canCancel: фақат new', () {
      expect(OilChangeRepository.canCancel(b('new')), isTrue);
      for (final s in ['cancelled', 'done', 'confirmed']) {
        expect(OilChangeRepository.canCancel(b(s)), isFalse, reason: s);
      }
    });
  });

  group('Ўқитувчи кабинети', () {
    test('ownerState: hidden/deleted ўқилади; майдон йўқ — фаол', () {
      expect(TutorProfile.tryFromMap('t', _tutorMap())!.ownerHidden, isFalse);
      expect(TutorProfile.tryFromMap('t', _tutorMap(ownerState: 'hidden'))!.ownerHidden, isTrue);
      expect(TutorProfile.tryFromMap('t', _tutorMap(ownerState: 'deleted'))!.ownerDeleted, isTrue);
    });

    testWidgets('яшириш → «ўзингиз яширгансиз» ва «қайта кўрсатиш»; ўчириш (тасдиқ) → рўйхатдан ўтиш', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final repo = _FakeTutors(TutorProfile.tryFromMap('998901112233', _tutorMap()));
      await t.pumpWidget(MaterialApp(home: TutorCabinetScreen(phone: '998901112233', repository: repo)));
      await t.pumpAndSettle();
      expect(find.text('tutor_hide_card'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tutor_cabinet_visibility')));
      await t.pumpAndSettle();
      expect(repo.calls, ['hide']);
      expect(find.text('tutor_status_owner_hidden'), findsOneWidget);
      expect(find.text('tutor_show_card'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tutor_cabinet_delete')));
      await t.pumpAndSettle();
      expect(find.text('tutor_delete_body'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tutor_delete_confirm')));
      await t.pumpAndSettle();
      expect(repo.calls, ['hide', 'delete']);
      expect(find.byKey(const ValueKey('tutor_cabinet_register')), findsOneWidget);
    });
  });

  group('Улгуржи «Сотишни тўхтатиш»', () {
    const seller = WholesaleSeller(phone: '998901112233', companyName: 'Opt', approvalStatus: 'approved');
    const paused = WholesaleSeller(phone: '998901112233', companyName: 'Opt', approvalStatus: 'approved', sellingPaused: true);
    Widget app(WholesaleSeller s, Future<void> Function(bool) set) =>
        MaterialApp(home: Scaffold(body: WholesaleSellingToggleTile(seller: s, setSelling: set)));

    testWidgets('тўхтатиш — тасдиқ ойнаси, кейин setSelling(false); бекор — чақирилмайди', (t) async {
      final calls = <bool>[];
      await t.pumpWidget(app(seller, (v) async => calls.add(v)));
      expect(find.text('wholesale_selling_stop'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wholesale-selling-toggle')));
      await t.pumpAndSettle();
      await t.tap(find.text('cancel'));
      await t.pumpAndSettle();
      expect(calls, isEmpty);
      await t.tap(find.byKey(const ValueKey('wholesale-selling-toggle')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('wholesale_selling_stop_confirm')));
      await t.pumpAndSettle();
      expect(calls, [false]);
      expect(find.text('wholesale_selling_stopped'), findsOneWidget);
    });

    testWidgets('тўхтатилган — «қайта бошлаш» тасдиқсиз setSelling(true)', (t) async {
      final calls = <bool>[];
      await t.pumpWidget(app(paused, (v) async => calls.add(v)));
      expect(find.text('wholesale_selling_resume'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wholesale-selling-toggle')));
      await t.pumpAndSettle();
      expect(calls, [true]);
    });

    testWidgets('очиқ буюртма — тушунарли хато матни', (t) async {
      await t.pumpWidget(app(seller, (_) async => throw _fx('WHOLESALE_SELLER_HAS_OPEN_ORDERS')));
      await t.tap(find.byKey(const ValueKey('wholesale-selling-toggle')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('wholesale_selling_stop_confirm')));
      await t.pumpAndSettle();
      expect(find.text('wholesale_selling_err_open_orders'), findsOneWidget);
      expect(wholesaleSellingErrorKey(StateError('x')), 'wholesale_action_failed');
    });
  });
}
