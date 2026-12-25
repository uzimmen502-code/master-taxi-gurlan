// «Фойдаланувчи» қидируви (эга 2026-12-25): `ava_family_bonus` грантида АМАЛДАГИ муддат (тўхтатилган кунлар қўшилган),
// «сарф тўхтаган — муддат юрмаяпти» белгиси ва асл муддат; бошқа грантлар ва хато ҳолати — сақланган сана.
import 'package:ava_gurlan/features/admin_web/screens/incentive_programs_admin_screen.dart';
import 'package:ava_gurlan/features/admin_web/services/admin_family_bonus_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

// Кун ўртаси (UTC) — маҳаллий соат минтақасидан қатъи назар сана бир хил.
final _stored = Timestamp.fromDate(DateTime.utc(2027, 1, 1, 12));
final _storedMs = DateTime.utc(2027, 1, 1, 12).millisecondsSinceEpoch;
final _effMs = DateTime.utc(2027, 2, 1, 12).millisecondsSinceEpoch;

FamilyBonusGrantExpiry _eff({bool frozen = false, int? base, int? eff, int extra = 31}) => FamilyBonusGrantExpiry(
      grantId: 'g1',
      expiresAtMs: eff ?? _effMs,
      baseExpiresAtMs: base ?? _storedMs,
      extraDays: extra,
      frozen: frozen,
    );

void main() {
  test('оилавий бонус: амалдаги сана + асл муддат (фарқ қилса)', () {
    expect(
      incentiveGrantExpiryText(programId: kAvaFamilyBonusProgramId, storedExpiresAt: _stored, effective: _eff()),
      '01.02.2027 (асл муддат 01.01.2027, +31 кун)',
    );
  });

  test('сарф тўхтаган — «муддат юрмаяпти» белгиси', () {
    final s = incentiveGrantExpiryText(programId: kAvaFamilyBonusProgramId, storedExpiresAt: _stored, effective: _eff(frozen: true));
    expect(s, startsWith('01.02.2027'));
    expect(s, contains('сарф тўхтаган — муддат юрмаяпти'));
    expect(s, contains('асл муддат 01.01.2027'));
  });

  test('амалдаги = асл: фақат сана', () {
    expect(
      incentiveGrantExpiryText(
          programId: kAvaFamilyBonusProgramId, storedExpiresAt: _stored, effective: _eff(eff: _storedMs, extra: 0)),
      '01.01.2027',
    );
  });

  test('чақирув хато ёки жавобда грант йўқ — сақланган сана (эски хулқ)', () {
    expect(incentiveGrantExpiryText(programId: kAvaFamilyBonusProgramId, storedExpiresAt: _stored, effective: null), '01.01.2027');
    expect(
      incentiveGrantExpiryText(
          programId: kAvaFamilyBonusProgramId,
          storedExpiresAt: _stored,
          effective: const FamilyBonusGrantExpiry(grantId: 'g1')),
      '01.01.2027',
      reason: 'expiresAtMs йўқ',
    );
    expect(incentiveGrantExpiryText(programId: kAvaFamilyBonusProgramId, storedExpiresAt: null, effective: null), '—');
  });

  test('бошқа дастур гранти ўзгармайди (амалдаги берилса ҳам)', () {
    expect(incentiveGrantExpiryText(programId: 'women_2026', storedExpiresAt: _stored, effective: _eff(frozen: true)), '01.01.2027');
  });
}
