/// `assistantChat.context` (шартнома v1 §1, эга 2026-12-15): фойдаланувчи қайси экрандан келди. Шахсий маълумот
/// ЙЎҚ — фақат модул ID, экран мавзуси (масалан, Супермаркет гуруҳи id) ва тепадаги фаол туман ID. Сервер ҳаммасини
/// қайта текширади (модул гейти), иловага ишонмайди.
class AssistantChatContext {
  const AssistantChatContext({this.module, this.subject, this.activeDistrictId});

  /// `kKnownModuleIds` даги модул ID; йўқ — юборилмайди.
  final String? module;

  /// Экран мавзуси (≤ [maxSubjectLength] белги).
  final String? subject;

  /// Тепадаги фаол туман (`GeoContext.active.districtId`).
  final String? activeDistrictId;

  static const maxSubjectLength = 80;

  /// Бўш майдонлар юборилмайди; ҳаммаси бўш бўлса — `null` (`context` майдони умуман юборилмайди).
  Map<String, String>? toPayload() {
    String? clean(String? v, [int? max]) {
      final s = v?.trim() ?? '';
      if (s.isEmpty) return null;
      return max != null && s.length > max ? s.substring(0, max) : s;
    }

    final m = <String, String>{
      if (clean(module) case final v?) 'module': v,
      if (clean(subject, maxSubjectLength) case final v?) 'subject': v,
      if (clean(activeDistrictId) case final v?) 'activeDistrictId': v,
    };
    return m.isEmpty ? null : m;
  }

  AssistantChatContext withDistrict(String? districtId) =>
      AssistantChatContext(module: module, subject: subject, activeDistrictId: districtId);
}
