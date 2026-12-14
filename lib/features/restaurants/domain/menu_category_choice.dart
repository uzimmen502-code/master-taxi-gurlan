// «Таом қўшиш» экранидаги Категория танлови — СОФ қоидалар (тестланади).
//
// Категория — эга ўзи яратадиган бўлим (`menu_categories`); мижозга меню
// шу бўлимлар бўйича кўрсатилади. `''` = категориясиз → мижозда «Бошқалар».

import 'menu_category_names.dart';
import 'restaurant_models.dart';

abstract final class MenuCategoryChoice {
  /// Категориясиз («Бошқалар»). Серверда `categoryId` бўш матн.
  static const none = '';

  /// Тизим таклиф қилган, ҲАЛИ яратилмаган бўлим: танлов қиймати `__suggest__:<калит>`.
  /// Бўлим таом САҚЛАНАЁТГАНДА яратилади (кўриб чиқиш ҳужжат яратмайди).
  static const _suggestPrefix = '__suggest__:';

  static String suggest(String presetKey) => '$_suggestPrefix$presetKey';

  /// `__suggest__:<калит>` бўлса — тайёр ном калити (рўйхатда борлиги шарт), акс ҳолда `null`.
  static String? suggestedKey(String id) {
    if (!id.startsWith(_suggestPrefix)) return null;
    final key = id.substring(_suggestPrefix.length);
    return MenuCategoryNames.presets.containsKey(key) ? key : null;
  }

  /// Шу id рўйхатда борми (бўш id — доим «категориясиз», яъни тўғри). Тизим таклифи
  /// (тайёр ном калити тўғри бўлса) ҳам тўғри танлов.
  static String known(String id, Iterable<MenuCategory> categories) {
    if (suggestedKey(id) != null) return id;
    return id.isNotEmpty && categories.any((c) => c.id == id) ? id : none;
  }

  /// Форма очилгандаги танлов.
  ///
  /// * таҳрирда — таомнинг ўз категорияси; у ўчирилган бўлса — `none`
  ///   (аввал жимгина БИРИНЧИ категорияга ўтказиларди ва сақлаганда таом
  ///   эгасидан сўрамасдан бошқа бўлимга тушарди);
  /// * янги таомда — менюда танланган фильтр бўлимига, бўлмаса `none`.
  ///   Аввал ҳамиша биринчи категория олинарди (эга эътибор бермаса таом
  ///   нотўғри бўлимга тушарди ва «категориясиз» вариант йўқ эди).
  static String initial({
    required bool isEdit,
    String? existingCategoryId,
    String? filterCategoryId,
    required Iterable<MenuCategory> categories,
  }) =>
      known(isEdit ? (existingCategoryId ?? none) : (filterCategoryId ?? none), categories);

  /// Шу номли категория бор бўлса — қайтаради (бир хил ном иккинчи марта
  /// яратилмасин: «Таомлар» / «таомлар »; шунингдек кирилл ↔ лотин ва тайёр
  /// номнинг бошқа тилдаги шакли: «Ичимликлар» = «Ichimliklar» = «Напитки»).
  static MenuCategory? findByName(Iterable<MenuCategory> categories, String name) {
    if (name.trim().isEmpty) return null;
    final id = MenuCategoryNames.identity(name);
    for (final c in categories) {
      if (MenuCategoryNames.identity(c.name) == id) return c;
    }
    return null;
  }

  /// Firestore batch чегараси (500) ичида қолиш учун бўлаклаш.
  static List<List<T>> chunks<T>(List<T> items, {int size = 400}) {
    final out = <List<T>>[];
    for (var i = 0; i < items.length; i += size) {
      out.add(items.sublist(i, i + size > items.length ? items.length : i + size));
    }
    return out;
  }
}

/// Янги категория ID'лари (эга 2026-12-15 «розиман»): ID сақлаш пайтида эмас, экранда номга боғлаб БИР МАРТА
/// ясалади. Тармоқ узилиб (таймаут) қайта уринилса — ўша ном учун ўша ID, иккинчи категория яратилмайди
/// (`RestaurantsRepository.upsertCategory` `newId`). «Бир хил ном» — [MenuCategoryChoice.findByName] даги қоида.
class NewCategoryIds {
  /// [newId] — ID ясовчи (иловада `newFirestoreAutoId`; тестда детерминистик).
  NewCategoryIds(this._newId);

  final String Function() _newId;
  final _byName = <String, String>{};

  /// Шу ном учун ҳозирги ID (йўқ бўлса ясалади).
  String forName(String name) => _byName.putIfAbsent(MenuCategoryNames.identity(name), _newId);

  /// [write] шу номнинг ID'си билан чақирилади. Хато ёки таймаутда ID сақланади — қайта уриниш ўша ҳужжатга
  /// ёзади. Муваффақиятда боғлам бўшатилади: категория энди рўйхатда (такрорни [MenuCategoryChoice.findByName]
  /// тўсади); у кейин қайта номланиб, шу номда ЯНГИ категория яратилса — янги ID (эскисининг ID'си «аллақачон бор»
  /// деб ёзувсиз қайтарилмасин).
  Future<T> create<T>(String name, Future<T> Function(String id) write) async {
    final key = MenuCategoryNames.identity(name);
    final id = _byName.putIfAbsent(key, _newId);
    final out = await write(id);
    if (_byName[key] == id) _byName.remove(key);
    return out;
  }
}
