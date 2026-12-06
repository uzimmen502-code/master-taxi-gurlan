import 'package:ava_gurlan/core/navigation/tab_visibility.dart';
import 'package:ava_gurlan/features/home/widgets/ava_bottom_nav.dart';
import 'package:ava_gurlan/features/home/widgets/ava_tab_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ҳолатли «Бош»: ҳисоблагич босилганда ўсади, tickers ҳолати ёзиб борилади.
class _Counter extends StatefulWidget {
  const _Counter(this.log);
  final List<String> log;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;

  @override
  Widget build(BuildContext context) {
    widget.log.add('home ticker=${TickerMode.valuesOf(context).enabled}');
    return GestureDetector(
      onTap: () => setState(() => n++),
      child: Center(child: Text('home:$n')),
    );
  }
}

/// Бошқа таб: яратилиши, ўчирилиши ва кўриниши (TickerMode / TabVisibility) ёзиб борилади.
class _Tab extends StatefulWidget {
  const _Tab(this.name, this.log, {this.fieldFocus});
  final String name;
  final List<String> log;
  final FocusNode? fieldFocus;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  @override
  void initState() {
    super.initState();
    widget.log.add('init ${widget.name}');
  }

  @override
  void dispose() {
    widget.log.add('dispose ${widget.name}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.log.add(
        'build ${widget.name} ticker=${TickerMode.valuesOf(context).enabled} visible=${TabVisibility.of(context)}');
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('tab:${widget.name}'),
        if (widget.fieldFocus != null) SizedBox(width: 200, child: TextField(focusNode: widget.fieldFocus)),
      ]),
    );
  }
}

class _Host extends StatefulWidget {
  const _Host(this.log, this.backs, {this.fieldFocus});
  final List<String> log;
  final List<int> backs;
  final FocusNode? fieldFocus;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  AvaNavTab tab = AvaNavTab.home;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AvaTabShell(
        current: tab,
        home: _Counter(widget.log),
        tabBuilder: (_, t) => _Tab(t.name, widget.log, fieldFocus: widget.fieldFocus),
        onBackToHome: () {
          widget.backs.add(1);
          setState(() => tab = AvaNavTab.home);
        },
      ),
      bottomNavigationBar: AvaBottomNav(
        current: tab,
        onTap: (t) {
          if (t == AvaNavTab.create) return;
          setState(() => tab = t);
        },
      ),
    );
  }
}

void main() {
  Future<void> pump(WidgetTester tester, List<String> log, List<int> backs) async {
    // `home` — pastdagi route; usti — ilova «ildizi» emas, shuning uchun
    // PopScope ishini tekshirish mumkin.
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => _Host(log, backs)),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('«Бош» бошқа табга ўтганда ҳам тирик: ҳолат сақланади, тикерлар тўхтайди',
      (tester) async {
    final log = <String>[];
    await pump(tester, log, []);

    await tester.tap(find.text('home:0'));
    await tester.pump();
    expect(find.text('home:1'), findsOneWidget);

    await tester.tap(find.text('home_nav_messages'));
    await tester.pump();
    // «Бош» кўринмайди (Offstage), лекин ўчирилмаган.
    expect(find.text('home:1'), findsNothing);
    expect(find.text('home:1', skipOffstage: false), findsOneWidget);
    expect(log.lastWhere((e) => e.startsWith('home ticker')), 'home ticker=false');

    await tester.tap(find.text('home_nav_home'));
    await tester.pump();
    expect(find.text('home:1'), findsOneWidget, reason: 'ҳолат йўқолмаган');
    expect(log.lastWhere((e) => e.startsWith('home ticker')), 'home ticker=true');
  });

  // Аудит H9 (2026-12-07): таблар биринчи ташрифда яратилади ва яширилганда ЎЧИРИЛМАЙДИ (аввал ҳар ташрифда
  // нолдан қурилиб, маълумот қайта ўқиларди). Яширин таб: Offstage, TickerMode ўчиқ, TabVisibility false.
  testWidgets('таб биринчи танланганда яратилади, чиқилганда ТИРИК қолади (қайта яратилмайди)', (tester) async {
    final log = <String>[];
    await pump(tester, log, []);
    expect(log.where((e) => e.startsWith('init')), isEmpty, reason: 'ташрифсиз таб яратилмайди');

    await tester.tap(find.text('home_nav_avagram'));
    await tester.pump();
    expect(find.text('tab:avagram'), findsOneWidget);
    expect(log.where((e) => e == 'init avagram'), hasLength(1));
    expect(log.lastWhere((e) => e.startsWith('build avagram')), 'build avagram ticker=true visible=true');

    // Табдан табга: эскиси яширилади (ўчирилмайди), янгиси яратилади.
    await tester.tap(find.text('home_nav_cabinet'));
    await tester.pump();
    expect(log, contains('init cabinet'));
    expect(log, isNot(contains('dispose avagram')));
    expect(find.text('tab:avagram'), findsNothing, reason: 'Offstage — кўринмайди');
    expect(find.text('tab:avagram', skipOffstage: false), findsOneWidget, reason: 'лекин тирик');
    expect(log.lastWhere((e) => e.startsWith('build avagram')), 'build avagram ticker=false visible=false');

    // Қайтиш: ўша элемент (init такрорланмайди), яна кўринади.
    await tester.tap(find.text('home_nav_avagram'));
    await tester.pump();
    expect(log.where((e) => e == 'init avagram'), hasLength(1), reason: 'қайта яратилмади');
    expect(log.lastWhere((e) => e.startsWith('build avagram')), 'build avagram ticker=true visible=true');

    await tester.tap(find.text('home_nav_home'));
    await tester.pump();
    expect(log, isNot(contains('dispose cabinet')));
    expect(find.text('tab:cabinet'), findsNothing);
    expect(find.text('home:0'), findsOneWidget);
  });

  testWidgets('яширин табдаги матн майдони фокусни йўқотади (клавиатура қолиб кетмайди)', (tester) async {
    final log = <String>[];
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(home: _Host(log, [], fieldFocus: focus)));
    await tester.tap(find.text('home_nav_messages'));
    await tester.pump();
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.tap(find.text('home_nav_home'));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });

  testWidgets('шелл ёпилганда тирик таблар ҳам ўчирилади', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(MaterialApp(home: _Host(log, [])));
    await tester.tap(find.text('home_nav_avagram'));
    await tester.pump();
    await tester.tap(find.text('home_nav_home'));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(log, contains('dispose avagram'));
  });

  testWidgets('орқага: «Бош»дан бошқа табда аввал «Бош»га қайтади, route ёпилмайди',
      (tester) async {
    final log = <String>[];
    final backs = <int>[];
    await pump(tester, log, backs);

    await tester.tap(find.text('home_nav_messages'));
    await tester.pump();
    expect(find.text('tab:messages'), findsOneWidget);

    await tester.binding.handlePopRoute(); // система «орқага»
    await tester.pumpAndSettle();
    expect(backs, [1]);
    expect(find.text('home:0'), findsOneWidget);
    expect(find.text('open'), findsNothing, reason: 'route ёпилмаган — ҳали «Бош» таб');

    // «Бош»да «орқага» — route ёпилади (иловадан чиқишга тенг).
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(backs, [1], reason: '«Бош»да onBackToHome чақирилмайди');
  });

  testWidgets('клавиатура очиқ — меню яширилади', (tester) async {
    late bool hidden;
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 300)),
        child: Builder(builder: (context) {
          hidden = avaNavHiddenByKeyboard(context);
          return const SizedBox();
        }),
      ),
    ));
    expect(hidden, isTrue);

    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        hidden = avaNavHiddenByKeyboard(context);
        return const SizedBox();
      }),
    ));
    expect(hidden, isFalse);
  });
}
