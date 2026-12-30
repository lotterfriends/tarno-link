import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/app_state.dart';
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/chores.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/main.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/repository.dart';
import 'package:tarno_link/search.dart';
import 'package:tarno_link/wall_time.dart';

DateTime day(String s) => parseWall(s);

/// Mittags am Tag [s], wie es die Uhr des Geräts zeigt.
DateTime noon(String s) => DateTime.parse('${s}T12:00:00');

Chore chore(String due,
        {String id = 'c',
        ItemRepeat? repeat,
        bool fromDone = false,
        List<String> people = const [],
        int points = 10,
        int turn = 0}) =>
    Chore(
        id: id,
        sort: 1,
        title: 'Saugen',
        points: points,
        due: day(due),
        repeat: repeat,
        fromDone: fromDone,
        personIds: people,
        turn: turn);

AppData family([Iterable<Entity> more = const []]) {
  final d = AppData()
    ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
    ..put(const Child(id: 'tom', sort: 2, name: 'Tom'));
  more.forEach(d.put);
  return d;
}

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));

  test('Nächste Fälligkeit: ab dem Erledigen oder im festen Takt', () {
    String? next(Chore c, String doneOn) {
      final d = family([c]);
      expect(d.finishChore('c', 0, 'mia', at: noon(doneOn)), isTrue);
      final due = d.openChore('c')?.due;
      return due == null ? null : formatDay(due);
    }

    final five = ItemRepeat(RepeatUnit.day, every: 5);
    // Zwei Tage zu spät erledigt.
    expect(next(chore('2027-01-04', repeat: five, fromDone: true), '2027-01-06'),
        '2027-01-11');
    expect(next(chore('2027-01-04', repeat: five), '2027-01-06'), '2027-01-09');
    // Früher erledigt.
    expect(next(chore('2027-01-04', repeat: five), '2027-01-02'), '2027-01-09');
    // Täglich, gestern vergessen: Heute zählt nur einmal.
    expect(
        next(chore('2027-01-04', repeat: ItemRepeat(RepeatUnit.day)),
            '2027-01-05'),
        '2027-01-06');
    expect(
        next(
            chore('2027-01-04',
                repeat: ItemRepeat(RepeatUnit.week, weekdays: [1, 4])),
            '2027-01-04'),
        '2027-01-07');
    expect(next(chore('2027-01-04'), '2027-01-04'), isNull);
  });

  test('Erledigen gibt Punkte und lässt sich zurücknehmen', () {
    final d = family([
      chore('2027-01-04',
          repeat: ItemRepeat(RepeatUnit.day, every: 5), points: 60),
    ]);
    d.finishChore('c', 0, 'mia', at: noon('2027-01-04'));
    // Ein zweites Mal geht dasselbe nicht.
    expect(d.finishChore('c', 0, 'tom', at: noon('2027-01-04')), isFalse);
    var mia = d.choreScore('mia')!;
    expect((mia.points, mia.level.name, mia.number, mia.next?.name),
        (60, 'Helferlein', 2, 'Staubjäger'));
    expect(mia.progress, closeTo(.1, 1e-9));
    expect(d.choreScores.first.person.id, 'mia');

    d.reopenChore('c', 0);
    mia = d.choreScore('mia')!;
    expect((mia.points, mia.level.name), (0, 'Anfänger'));
    expect(formatDay(d.openChore('c')!.due), '2027-01-04');
  });

  test('Punkte bleiben, wenn die Aufgabe geändert oder gelöscht wird', () {
    final d = family([chore('2027-01-04', repeat: ItemRepeat(RepeatUnit.day))]);
    d.finishChore('c', 0, 'mia', at: noon('2027-01-04'));
    d.put(chore('2027-02-01', points: 99, turn: 1));
    expect(formatDay(d.openChore('c')!.due), '2027-02-01');
    expect(d.choreScore('mia')!.points, 10);
    d.claimChore('c', 1, 'tom');
    d.delete(d.chore('c')!);
    expect(d.choreScore('mia')!.points, 10);
    expect(d.table(Kind.choreTurn).keys, ['c~0']);
  });

  test('Eine Änderung ohne Netz macht das Erledigen nicht ungeschehen', () {
    final d = family([
      chore('2027-01-04', repeat: ItemRepeat(RepeatUnit.day, every: 5)),
    ]);
    d.finishChore('c', 0, 'mia', at: noon('2027-01-04'));
    // Ein Gerät, das davon nichts wusste, ändert den Wert.
    d.put(chore('2027-01-04',
        repeat: ItemRepeat(RepeatUnit.day, every: 5), points: 20));
    final open = d.openChore('c')!;
    expect((open.number, formatDay(open.due), open.points),
        (1, '2027-01-09', 20));
  });

  test('Zurücknehmen nach einer Änderung stellt die Fälligkeit wieder her', () {
    final five = ItemRepeat(RepeatUnit.day, every: 5);
    final d = family([chore('2027-01-04', repeat: five)]);
    d.finishChore('c', 0, 'mia', at: noon('2027-01-04'));
    d.put(chore('2027-01-09', repeat: five, turn: 1, points: 20));
    d.reopenChore('c', 0);
    final open = d.openChore('c')!;
    expect((open.number, formatDay(open.due), open.points),
        (0, '2027-01-04', 20));
  });

  test('Dieselbe Aufgabe bringt nicht mehrmals am Tag Punkte', () {
    final d = family([
      chore('2027-01-04', repeat: ItemRepeat(RepeatUnit.day, every: 5)),
    ]);
    d.finishChore('c', 0, 'mia', at: noon('2027-01-04'));
    expect(d.finishChore('c', 1, 'mia', at: noon('2027-01-04')), isFalse);
    expect(d.finishChore('c', 1, 'mia', at: noon('2027-01-07')), isTrue);
    expect(d.choreScore('mia')!.points, 20);
    // In der Übersicht steht sie nur einmal.
    final all = allEntries(d, day('2027-01-07'));
    expect((all.upcoming.length, all.past.length), (1, 0));
  });

  test('Pool: übernehmen, zurücklegen, nur einmal zu haben', () {
    final d = family([chore('2027-01-04')]);
    expect(d.openChore('c')!.isFree(d), isTrue);
    expect(d.claimChore('c', 0, 'mia'), isTrue);
    expect(d.claimChore('c', 0, 'tom'), isFalse);
    expect(d.openChore('c')!.people(d).single.id, 'mia');
    d.releaseChore('c', 0);
    expect(d.openChore('c')!.isFree(d), isTrue);

    // Nach dem Zurücknehmen gehört sie wieder dem, der sie übernommen hatte.
    d.claimChore('c', 0, 'mia');
    d.finishChore('c', 0, 'mia', at: noon('2027-01-04'));
    // Wer davon nichts wusste und sie übernimmt, macht es nicht ungeschehen.
    d.put(ChoreClaim(sort: 2, choreId: 'c', number: 0, personId: 'mia'));
    expect(d.choreScore('mia')!.points, 10);
    expect(d.finishedChores.single.id, 'c');
    d.reopenChore('c', 0);
    expect(d.openChore('c')!.people(d).single.id, 'mia');

    // Fest Zugeordnetes ist nicht zu haben, außer die Person gibt es nicht mehr.
    d.put(chore('2027-01-04', id: 'fest', people: ['tom']));
    expect(d.claimChore('fest', 0, 'mia'), isFalse);
    d.delete(d.child('tom')!);
    expect(d.openChore('fest')!.isFree(d), isTrue);
  });

  test('Kalender: Fälliges, Überfälliges, Filter, Modul aus', () {
    final d = family([
      chore('2027-01-04', people: ['mia']),
      chore('2027-01-06', id: 'pool'),
    ]);
    final now = day('2027-01-06');
    List<String> ids(List<CalendarEntry> all) =>
        [for (final e in all) e.sourceId];
    expect(ids(overdueEntries(d, now)), ['c']);
    expect(ids(overdueEntries(d, now, const CalendarFilter.person('tom'))),
        isEmpty);
    expect(ids(entriesBetween(d, now, now)), ['pool']);
    expect(ids(entriesBetween(d, now, now, const CalendarFilter.family())),
        ['pool']);
    expect(ids(allEntries(d, now).upcoming), ['c', 'pool']);

    d.finishChore('c', 0, 'mia', at: noon('2027-01-06'));
    expect(overdueEntries(d, now), isEmpty);
    expect(entriesBetween(d, day('2027-01-04'), day('2027-01-04')).single.done,
        isTrue);
    expect(ids(allEntries(d, now).past), ['c']);

    expect(search(d, 'saugen', now: noon('2027-01-06')).chores, hasLength(1));
    d.put(ModuleSwitch(AppModule.chores, sort: 1, on: false));
    expect(entriesBetween(d, now, now), isEmpty);
    expect(overdueEntries(d, now), isEmpty);
    expect(search(d, 'saugen', now: noon('2027-01-06')).isEmpty, isTrue);
  });

  test('Datensätze überstehen das Speichern', () {
    final d = family([
      chore('2027-01-04',
          repeat: ItemRepeat(RepeatUnit.day, every: 5),
          fromDone: true,
          people: ['mia'],
          turn: 3),
      const ChoreLevels(
          sort: 1, levels: [ChoreLevel('Neu', 0), ChoreLevel('Alt', 5)]),
    ])
      ..finishChore('c', 3, 'mia', at: noon('2027-01-04'))
      ..put(ChoreClaim(sort: 1, choreId: 'c', number: 4, personId: 'mia'));
    for (final kind in [
      Kind.chore,
      Kind.choreTurn,
      Kind.choreClaim,
      Kind.choreLevels,
    ]) {
      final e = d.table(kind).values.single;
      final back = kind.fromJson(e.toJson());
      expect(back.toJson(), e.toJson());
      expect(back.id, e.id);
    }
    expect(d.choreScore('mia')!.level.name, 'Alt');
  });

  group('Oberfläche', () {
    late AppState state;

    void init() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      state = AppState(Repository(), AppData(), localOnly: true);
    }

    Future<void> start(WidgetTester tester, [Size size = const Size(400, 850)]) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(TarnoLinkApp(state: state));
      await tester.pumpAndSettle();
    }

    testWidgets('Aufgabe anlegen, übernehmen, auf der Startseite abhaken',
        (tester) async {
      init();
      await state.put(const Child(id: 'mia', sort: 1, name: 'Mia'));
      await start(tester);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Haushalt').last);
      await tap(find.byTooltip('Neue Aufgabe'));
      await tester.enterText(
          find.widgetWithText(TextField, 'Aufgabe'), 'Haus EG saugen');
      await tester.enterText(find.widgetWithText(TextField, 'Punkte'), '50');
      await tap(find.text('Wiederholen'));
      await tap(find.text('Benutzerdefiniert'));
      await tester.enterText(find.widgetWithText(TextField, 'Anzahl'), '5');
      await tap(find.byType(DropdownButtonFormField<RepeatUnit>));
      await tap(find.text('Tage').last);
      await tap(find.text('Fertig'));
      expect(find.text('Alle 5 Tage'), findsOneWidget);
      await tap(find.text('Speichern'));
      final c = state.data.openChores.single.chore;
      expect((c.title, c.points, c.fromDone, c.due),
          ('Haus EG saugen', 50, true, today()));

      await tap(find.text('Übernehmen'));
      await tap(find.text('Mia').last);
      expect(state.data.openChores.single.people(state.data).single.id, 'mia');

      await tap(find.text('Kalender').last);
      expect(find.text('Haus EG saugen'), findsOneWidget);
      await tap(find.byType(Checkbox));
      expect(find.textContaining('50 Punkte für Mia. Neues Level: Helferlein!'),
          findsOneWidget);
      expect(state.data.openChores.single.due, addDays(today(), 5));
      // Übersteht einen Neustart.
      expect((await Repository().load()).choreScore('mia')!.points, 50);

      await tap(find.text('Haushalt').last);
      await tap(find.text('Punkte'));
      expect(find.text('Level 2: Helferlein · 50 Punkte'), findsOneWidget);
    });

    testWidgets('Erledigte einmalige Aufgabe berichtigen plant sie nicht neu',
        (tester) async {
      init();
      await state.put(const Child(id: 'mia', sort: 1, name: 'Mia'));
      await state.put(chore(formatDay(today())));
      await state.update(
          (d) => d.finishChore('c', 0, 'mia', at: DateTime.now()));
      await start(tester);
      await tester.tap(find.text('Haushalt').last);
      await tester.pumpAndSettle();
      Future<void> edit(String title) async {
        await tester.tap(find.text('Saugen'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Notiz'), title);
        await tester.tap(find.text('Speichern'));
        await tester.pumpAndSettle();
      }

      await edit('Mit Ecken');
      expect(state.data.chore('c')!.note, 'Mit Ecken');
      expect(state.data.openChores, isEmpty);
    });

    testWidgets('Wird sie beim Bearbeiten erledigt, bleibt das nächste Mal',
        (tester) async {
      init();
      await state.put(const Child(id: 'mia', sort: 1, name: 'Mia'));
      await state.put(chore(formatDay(today()),
          repeat: ItemRepeat(RepeatUnit.day, every: 5)));
      await start(tester);
      await tester.tap(find.text('Saugen'));
      await tester.pumpAndSettle();
      await state.update(
          (d) => d.finishChore('c', 0, 'mia', at: DateTime.now()));
      await tester.enterText(find.widgetWithText(TextField, 'Punkte'), '20');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final open = state.data.openChores.single;
      expect((open.number, open.due, open.points),
          (1, addDays(today(), 5), 20));
    });

    testWidgets('Level ändern', (tester) async {
      init();
      await state.put(const Child(id: 'mia', sort: 1, name: 'Mia'));
      await start(tester);
      await tester.tap(find.text('Haushalt').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Punkte'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Level bearbeiten'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Level 1'), 'Lehrling');
      final points = find.widgetWithText(TextField, 'Ab Punkten');
      await tester.enterText(points.at(1), '150');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(find.text('Zwei Level haben dieselbe Punktzahl.'), findsOneWidget);
      await tester.enterText(points.at(1), '20');
      await tester.tap(find.byTooltip('Level 3 entfernen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect([for (final l in state.data.choreLevels.take(3)) (l.name, l.points)],
          [('Lehrling', 0), ('Helferlein', 20), ('Putzprofi', 300)]);
    });

    testWidgets('Große Schrift läuft auf schmalen Bildschirmen nicht über',
        (tester) async {
      init();
      await state.put(
          const Child(id: 'mia', sort: 1, name: 'Maximiliane-Charlotte'));
      await state.put(chore(formatDay(addDays(today(), -1)), points: 9999));
      await state.put(
          chore(formatDay(today()), id: 'd', people: const ['mia']));
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(tester, const Size(360, 740));
      await tester.tap(find.text('Haushalt').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Punkte'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Level bearbeiten'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
