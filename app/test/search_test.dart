import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/app_state.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/main.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/repository.dart';
import 'package:tarno_link/search.dart';
import 'package:tarno_link/wall_time.dart';

AppData _data() {
  final d = AppData();
  [
    const Child(id: 'mia', sort: 1, name: 'Mia'),
    const Child(id: 'tom', sort: 2, name: 'Tom'),
    const ListCategory(id: 'g', sort: 1, name: 'Einkaufen'),
    const PlannerList(id: 'l', sort: 1, name: 'Supermarkt', categoryId: 'g'),
    const PlannerList(id: 'm', sort: 2, name: 'Schule', personId: 'mia'),
    const ListItem(id: 'a', sort: 1, listId: 'l', text: 'Hafermilch'),
    const ListItem(
        id: 'b', sort: 2, listId: 'l', text: 'Brot', note: 'ohne Milch'),
    const ListItem(id: 'c', sort: 3, listId: 'l', text: 'Eier'),
    const ListItem(id: 'x', sort: 4, listId: 'weg', text: 'Milch'),
    const ListItem(id: 't', sort: 5, listId: 'm', text: 'Turnbeutel'),
    const Note(id: 'n', sort: 1, title: 'WLAN', text: 'Turnbeutel im Keller'),
    const Note(id: 'o', sort: 2, personId: 'mia', text: 'Allergisch: Milch'),
    const Recipe(
        id: 'r', sort: 1, name: 'Pfannkuchen', ingredients: ['300 ml Milch']),
    Meal(
        id: 'w',
        sort: 1,
        day: DateTime.utc(2026, 12, 30),
        name: 'Alter Name',
        recipeId: 'r'),
    const Meal(id: 'v', sort: 1, name: 'Vorratssuppe', stocked: true),
    const Diary(
        id: 'd',
        sort: 1,
        personId: 'mia',
        name: 'Bauchschmerzen',
        fields: [DiaryField(id: 'f', name: 'Fieber', type: FieldType.yesNo)]),
    DiaryEntry(
        id: 'e1',
        sort: 1,
        diaryId: 'd',
        at: DateTime.utc(2026, 12, 1),
        note: 'nach Milch',
        values: const {'f': true}),
    DiaryEntry(
        id: 'e2',
        sort: 2,
        diaryId: 'd',
        at: DateTime.utc(2026, 12, 2),
        values: const {'f': false}),
  ].forEach(d.put);
  return d;
}

List<String> _ids(Iterable<Entity> all) => [for (final e in all) e.id];

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));

  final now = DateTime.utc(2026, 12, 30);
  SearchResults hits(String q,
          {AppData? data, SearchScope scope = const SearchScope.all()}) =>
      search(data ?? _data(), q, scope: scope, now: now);

  test('Geburtstage finden', () {
    final d = _data()
      ..put(Child(
          id: 'mia', sort: 1, name: 'Mia', birthday: parseWall('2021-05-05')));
    List<String> find(String q, [SearchScope scope = const SearchScope.all()]) =>
        [
          for (final e in search(d, q, scope: scope, now: DateTime(2027)).events)
            if (e.birthdayOf != null) e.title,
        ];
    expect(find('geburtstag'), ['Mia wird 6']);
    expect(find('geburtstag mia'), ['Mia wird 6']);
    expect(find('mia'), isEmpty);
    expect(find('geburtstag', const SearchScope.person('tom')), isEmpty);
  });

  test('Findet überall, ohne Groß- und Kleinschreibung', () {
    final r = hits('  MILCH ');
    // Der Eintrag ohne Liste fehlt.
    expect(_ids(r.items), ['a', 'b']);
    expect(_ids(r.notes), ['o']);
    expect(_ids(r.recipes), ['r']);
    expect([for (final (_, e) in r.diaryEntries) e.id], ['e1']);
    expect(r.lists, isEmpty);
    expect(_ids(hits('mia').people), ['mia']);
    expect(_ids(hits('einkaufen').lists), ['l']);
    // Der heutige Name des Rezepts zählt, nicht der beim Planen.
    expect(_ids(hits('pfann').meals), ['w']);
    expect(_ids(hits('vorrat').meals), ['v']);
    expect(hits('alter').isEmpty, isTrue);
    expect(hits(' ').isEmpty, isTrue);
    expect(hits('gibtesnicht').isEmpty, isTrue);
  });

  test('Ausgeschaltetes Kochen wird nicht gefunden', () {
    final d = _data()
      ..put(ModuleSwitch(AppModule.cooking, sort: 1, on: false));
    expect(hits('pfann', data: d).isEmpty, isTrue);
    expect(hits('vorrat', data: d).isEmpty, isTrue);
    expect(_ids(hits('milch', data: d).items), ['a', 'b']);
    d.put(ModuleSwitch(AppModule.cooking, sort: 2, on: true));
    expect(_ids(hits('pfann', data: d).recipes), ['r']);
  });

  test('Liste und Person grenzen ein, treffen aber nicht allein', () {
    expect(_ids(hits('supermarkt milch').items), ['a', 'b']);
    expect(hits('supermarkt').items, isEmpty);
    expect(_ids(hits('mia milch').notes), ['o']);
    expect(hits('tom milch').isEmpty, isTrue);
  });

  test('Ja/Nein-Felder treffen nur bei Ja', () {
    expect([for (final (_, e) in hits('fieber').diaryEntries) e.id], ['e1']);
  });

  test('Zahlen im Tagebuch, wie sie sich eingeben lassen', () {
    final d = _data()
      ..put(const Diary(id: 'z', sort: 2, personId: 'mia', name: 'Werte', fields: [
        DiaryField(id: 'f', name: 'Wert', type: FieldType.number),
      ]))
      ..put(DiaryEntry(
          id: 'z1',
          sort: 1,
          diaryId: 'z',
          at: now,
          values: const {'f': 1200.5}));
    for (final q in ['1200', '1.200,5', '1200,5', '1200.5']) {
      expect(hits(q, data: d).diaryEntries, hasLength(1), reason: q);
    }
  });

  test('Nur bei einer Person oder in den Familiennotizen', () {
    final mia = hits('milch', scope: const SearchScope.person('mia'));
    expect(mia.items, isEmpty);
    expect(mia.recipes, isEmpty);
    expect(_ids(mia.notes), ['o']);
    expect(mia.diaryEntries, hasLength(1));
    expect(
        _ids(hits('turn', scope: const SearchScope.person('mia')).items), ['t']);
    final family = hits('turn', scope: const SearchScope.familyNotes());
    expect(_ids(family.notes), ['n']);
    expect(family.items, isEmpty);
    expect(hits('milch', scope: const SearchScope.familyNotes()).isEmpty,
        isTrue);
  });

  test('Offenes vor Erledigtem, eine Wiederholung nur einmal', () {
    final d = AppData();
    final repeat = ItemRepeat(RepeatUnit.week).startingAt(now);
    [
      const PlannerList(id: 'l', sort: 1, name: 'Haushalt'),
      const ListItem(
          id: 'alt', sort: 1, listId: 'l', text: 'Müll alt', done: true, doneAt: 5),
      const ListItem(
          id: 'neu', sort: 2, listId: 'l', text: 'Müll neu', done: true, doneAt: 9),
      ListItem(
          id: 's', sort: 3, listId: 'l', text: 'Müll', due: now, repeat: repeat),
    ].forEach(d.put);
    d.setDone('s', true, at: now);
    expect(d.items, hasLength(4));
    expect(_ids(hits('müll', data: d).items), ['s~1', 'neu', 'alt']);
  });

  test('Termine mit dem nächsten Vorkommen, Vergangenes danach', () {
    CalendarEvent event(String id, DateTime start,
            {ItemRepeat? repeat, DateTime? until}) =>
        CalendarEvent(
            id: id,
            sort: 1,
            title: 'Zahnarzt $id',
            start: start,
            end: start,
            allDay: true,
            repeat: repeat,
            repeatUntil: until);
    final d = AppData();
    [
      event('früher', DateTime.utc(2026, 3, 1)),
      event('später', DateTime.utc(2030, 1, 1)),
      event('jährlich', DateTime.utc(2020, 2, 29), repeat: ItemRepeat(RepeatUnit.year)),
      event('beendet', DateTime.utc(2026, 1, 5),
          repeat: ItemRepeat(RepeatUnit.week), until: DateTime.utc(2026, 1, 20)),
    ].forEach(d.put);
    expect([
      for (final e in hits('zahnarzt', data: d).events)
        (e.event!.id, formatDay(e.start)),
    ], [
      ('jährlich', '2027-02-28'),
      ('später', '2030-01-01'),
      ('früher', '2026-03-01'),
      ('beendet', '2026-01-19'),
    ]);
  });

  test('Zugeordnete Einträge über die Person', () {
    final d = _data()
      ..put(const ListItem(
          id: 'c', sort: 3, listId: 'l', text: 'Eier', personIds: ['tom']));
    expect(_ids(hits('tom', data: d).items), ['c']);
    const tom = SearchScope.person('tom');
    expect(_ids(hits('eier', data: d, scope: tom).items), ['c']);
    expect(hits('milch', data: d, scope: tom).items, isEmpty);
  });

  test('Tags nur, wo sie gelten', () {
    final d = AppData()
      ..put(const PlannerList(
          id: 'l', sort: 1, name: 'A', tagged: true))
      ..addTag('l', 'Obst')
      ..put(const PlannerList(id: 'm', sort: 2, name: 'B'))
      ..put(const ListItem(
          id: 'a', sort: 1, listId: 'l', text: 'Birnen', tag: 'Obst'))
      ..put(const ListItem(
          id: 'b', sort: 2, listId: 'm', text: 'Äpfel', tag: 'Obst'));
    expect(search(d, 'obst').items.map((i) => i.text), ['Birnen']);
  });

  test('Ausschnitt um den Treffer', () {
    final q = SearchQuery('ziel');
    expect(q.excerpt('Das Ziel\nist nah'), 'Das Ziel ist nah');
    expect(q.excerpt('nichts'), isNull);
    expect(q.excerpt('${'wort ' * 20}Ziel danach'),
        matches(RegExp(r'^… (wort ){5,7}Ziel danach$')));
  });

  group('Oberfläche', () {
    late AppState state;

    Future<void> start(WidgetTester tester, {double width = 400}) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      state = AppState(Repository(), AppData(), localOnly: true);
      await state.update((d) {
        for (final k in Kind.values) {
          _data().table(k).values.forEach(d.put);
        }
      });
      tester.view
        ..physicalSize = Size(width, 850)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(TarnoLinkApp(state: state));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    testWidgets('Aus jedem Reiter alles durchsuchen, abhaken, Liste öffnen',
        (tester) async {
      await start(tester);
      for (final tab in ['Listen', 'Kochen', 'Familie', 'Kalender']) {
        await tap(tester, find.text(tab).last);
        expect(find.byTooltip('Alles durchsuchen'), findsOneWidget);
      }
      await tap(tester, find.byTooltip('Alles durchsuchen'));
      await type(tester, 'hafer');
      await tap(tester, find.byType(Checkbox));
      expect(state.data.itemsOf('l').first.done, isTrue);
      await tap(tester, find.byTooltip('Liste „Supermarkt“ öffnen'));
      expect(find.text('Eier'), findsOneWidget);
    });

    testWidgets('Wiederholtes abhaken und zurücknehmen', (tester) async {
      await start(tester);
      await state.put(ListItem(
          id: 's',
          sort: 9,
          listId: 'l',
          text: 'Müll',
          due: today(),
          repeat: ItemRepeat(RepeatUnit.week).startingAt(today())));
      await tap(tester, find.byTooltip('Alles durchsuchen'));
      await type(tester, 'müll');
      await tap(tester, find.byType(Checkbox));
      expect(state.data.items.where((i) => i.text == 'Müll'), hasLength(2));
      await tap(tester, find.text('Rückgängig'));
      final left = state.data.items.where((i) => i.text == 'Müll').single;
      expect(left.done, isFalse);
      expect(left.repeat, isNotNull);
    });

    for (final width in [400.0, 1000.0]) {
      testWidgets('In der Liste suchen, Zurück schließt die Suche ($width)',
          (tester) async {
        await start(tester, width: width);
        await tap(tester, find.text('Listen').last);
        await tap(tester, find.text('Supermarkt'));
        await tap(tester, find.byTooltip('Liste durchsuchen'));
        await type(tester, 'milch');
        expect(find.text('Hafermilch'), findsOneWidget);
        expect(find.text('Brot'), findsOneWidget);
        expect(find.text('Eier'), findsNothing);
        await type(tester, 'xyz');
        expect(find.text('Nichts gefunden.'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Eier'), findsOneWidget);
        expect(find.byTooltip('Liste durchsuchen'), findsOneWidget);
      });
    }

    testWidgets('Bei einer Person und in ihrem Tagebuch suchen',
        (tester) async {
      await start(tester);
      await tap(tester, find.text('Familie').last);
      await tap(tester, find.text('Mia'));
      await tap(tester, find.byTooltip('Bei Mia suchen'));
      await type(tester, 'milch');
      expect(find.text('Allergisch: Milch'), findsOneWidget);
      expect(find.text('Hafermilch'), findsNothing);
      await type(tester, 'bauch');
      await tap(tester, find.text('Bauchschmerzen'));
      await tap(tester, find.byTooltip('Tagebuch durchsuchen'));
      await type(tester, 'milch');
      expect(find.text('nach Milch'), findsOneWidget);
      expect(find.text('Nein', findRichText: true), findsNothing);
      expect(find.byType(ListTile), findsOneWidget);
    });
  });
}
