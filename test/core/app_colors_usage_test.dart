import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Эга 2026-12-13: тепа қатор пастел (`AppColors.appBar`), асосий тугма енгил (`AppColors.buttonFill` / `c.button`).
/// Экран рангни қўлда берса, мавзу четлаб ўтилади — шу тест кодда тўқ сариқ тепа ёки тўқ сариқ асосий тугма
/// қайта пайдо бўлишини ушлайди. Админ (`admin_web`, `analytics`) — алоҳида қарор (2026-11-29 «Б»), тугмаси бренд.

/// `AppBar(` / `X.styleFrom(` дан кейинги қавс ичини (бир хил чуқурликдаги аргументларни) қайтаради.
String _args(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    final ch = s[i];
    if (ch == '(' || ch == '[' || ch == '{') depth++;
    if (ch == ')' || ch == ']' || ch == '}') {
      depth--;
      if (depth == 0) return s.substring(open + 1, i);
    }
  }
  return s.substring(open + 1);
}

/// Юқори даражадаги `backgroundColor:` қиймати (ички виджетларникини эмас).
String? _topLevelBackground(String args) {
  var depth = 0;
  for (var i = 0; i < args.length; i++) {
    final ch = args[i];
    if (ch == '(' || ch == '[' || ch == '{') depth++;
    if (ch == ')' || ch == ']' || ch == '}') depth--;
    if (depth == 0 && args.startsWith('backgroundColor:', i) && (i == 0 || !RegExp(r'\w').hasMatch(args[i - 1]))) {
      var j = i + 'backgroundColor:'.length;
      var d = 0;
      final start = j;
      while (j < args.length) {
        final c = args[j];
        if (c == '(' || c == '[' || c == '{') d++;
        if (c == ')' || c == ']' || c == '}') d--;
        if (d < 0 || (d == 0 && c == ',')) break;
        j++;
      }
      return args.substring(start, j).replaceAll(RegExp(r'\s+'), ' ').trim();
    }
  }
  return null;
}

const _brandExprs = {
  'AppColors.primary',
  'AppColors.primaryDark',
  'AppColors.button',
  'AvaLight.brand',
  'c.brand',
  'ava.brand',
  'context.ava.brand',
  'IntercityColors.primary',
  'LocalTaxiColors.primary',
  'AvaStoreColors.brand',
  'JobsColors.bar',
  'Color(0xFFFFA500)',
  'const Color(0xFFFFA500)',
};

void main() {
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('кодда тўқ сариқ фонли AppBar йўқ', () {
    final bad = <String>[];
    final re = RegExp(r'(?<![\w.])(SliverAppBar|AppBar)\(');
    for (final f in files) {
      final s = f.readAsStringSync();
      for (final m in re.allMatches(s)) {
        final bg = _topLevelBackground(_args(s, m.end - 1));
        if (bg != null && _brandExprs.contains(bg)) {
          bad.add('${f.path}:${'\n'.allMatches(s.substring(0, m.start)).length + 1} $bg');
        }
      }
    }
    expect(bad, isEmpty, reason: 'AppBar фонига AppColors.appBar беринг:\n${bad.join('\n')}');
  });

  test('асосий тугма қўлда тўқ сариққа бўялмаган (админдан ташқари)', () {
    final bad = <String>[];
    final re = RegExp(r'(ElevatedButton|FilledButton)\.styleFrom\(|(?<![\w.])FloatingActionButton(\.extended|\.small)?\(');
    for (final f in files) {
      final p = f.path.replaceAll('\\', '/');
      if (p.contains('/features/admin_web/') || p.contains('/features/analytics/')) continue;
      final s = f.readAsStringSync();
      for (final m in re.allMatches(s)) {
        final bg = _topLevelBackground(_args(s, m.end - 1));
        if (bg != null && _brandExprs.contains(bg)) {
          bad.add('$p:${'\n'.allMatches(s.substring(0, m.start)).length + 1} $bg');
        }
      }
    }
    expect(bad, isEmpty, reason: 'Тугма фонига AppColors.buttonFill (ёки c.button) беринг:\n${bad.join('\n')}');
  });

  test('текширгич ўзи ишлайди (мусбат ва манфий ҳол)', () {
    const sBad = 'AppBar(title: Text("x"), backgroundColor: AppColors.primary, actions: [IconButton(style: X(backgroundColor: c.brand))])';
    expect(_topLevelBackground(_args(sBad, sBad.indexOf('('))), 'AppColors.primary');
    const sNested = 'AppBar(actions: [Container(color: c.brand, child: Y(backgroundColor: c.brand))])';
    expect(_topLevelBackground(_args(sNested, sNested.indexOf('('))), isNull);
    const sOk = 'AppBar(backgroundColor: AppColors.appBar)';
    expect(_brandExprs.contains(_topLevelBackground(_args(sOk, sOk.indexOf('(')))), isFalse);
  });
}
