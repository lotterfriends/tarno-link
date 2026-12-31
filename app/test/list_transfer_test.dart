import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/item_images.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/item_step.dart';
import 'package:tarno_link/list_transfer/dates.dart';
import 'package:tarno_link/list_transfer/read_lists.dart';
import 'package:tarno_link/list_transfer/transfer.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/sync/sync_service.dart';
import 'package:tarno_link/wall_time.dart';

/// Kurzform zum Vergleichen: erledigt mit „x “ davor, Tag mit „#“ dahinter.
List<String> texts(TransferList l) => [
      for (final i in l.items)
        '${i.done ? 'x ' : ''}${i.text}${i.tags.map((t) => ' #$t').join()}',
    ];

List<String> steps(TransferItem i) =>
    [for (final s in i.steps) '${s.done ? 'x ' : ''}${s.text}'];

void main() {
  Uint8List bytes(String s) => utf8.encode(s);

  group('Text', () {
    test('Microsoft To Do', () {
      final s = readListsText('🎁Ideen für Oma\n\n'
          '\u2002\u2002❏ Warme Socken\n'
          '\u2002\u2002❏ Tee (Link) ✭\n'
          '\u2002\u2002✔ Kalender ✭\n\n'
          'Baumarkt\n\n'
          '\u2002\u2002❏ Schrauben\n');
      expect(s.format, 'Microsoft To Do');
      expect(s.skipped, 0);
      expect(s.lists.map((l) => l.name), ['Ideen für Oma', 'Baumarkt']);
      expect(s.lists.first.icon, '🎁');
      expect(s.lists.first.tags, {'Wichtig': 'star'});
      expect(texts(s.lists.first),
          ['Warme Socken', 'Tee (Link) #Wichtig', 'x Kalender #Wichtig']);
      expect(texts(s.lists.last), ['Schrauben']);
      expect(s.lists.last.tagged, isFalse);
    });

    test('Markdown mit Unterpunkten, Links und Abschnitten', () {
      final s = readListsText('# Einkaufen\n\nFür Samstag.\n\n'
          '- [ ] **Milch** 📅 2027-01-05\n'
          '- [x] [Brot](https://example.org/brot)\n'
          '## Drogerie\n'
          '* Seife\n'
          '    * [x] flüssig\n'
          '    * [ ] fest\n'
          '      für die Gäste\n'
          '1. Zahnpasta\n'
          '---\n'
          '# Garten\n+ Erde\n');
      expect(s.format, 'Markdown');
      expect(s.skipped, 1);
      final [shop, garden] = s.lists;
      expect(texts(shop), [
        'Milch', 'x Brot', 'Seife #Drogerie', 'fest', 'Zahnpasta #Drogerie', //
      ]);
      expect(shop.items[0].due, DateTime.utc(2027, 1, 5));
      expect(shop.items[1].links, ['https://example.org/brot']);
      expect(steps(shop.items[2]), ['x flüssig']);
      expect(shop.items[3].note, 'für die Gäste');
      expect(texts(garden), ['Erde']);
    });

    test('Einfacher Text', () {
      final s = readListsText('Milch\nEier\n\nBrot');
      expect(s.format, 'Text');
      expect(texts(s.lists.single), ['Milch', 'Eier', 'Brot']);
      expect(readListsText('Einkauf:\nMilch').lists.single.name, 'Einkauf');
      expect(texts(readListsText('[Milch\n[ ] Eier').lists.first), ['Eier']);
      expect(() => readListsText(' \n '), throwsA(isA<ImportException>()));
    });
  });

  group('Sonderfälle', () {
    List<String> read(String text) => texts(readListsText(text).lists.single);

    test('Text bleibt, wie er ist', () {
      expect(read('Brett 20*30*2 cm\nEier'), ['Brett 20*30*2 cm', 'Eier']);
      expect(read('❏ Schrauben 4*40*2'), ['Schrauben 4*40*2']);
      expect(read('- Brett 20*30*2 und *schnell*'),
          ['Brett 20*30*2 und schnell']);
      expect(read('Milch\nEier\n2. Januar Zahnarzt\nBrot'),
          ['Milch', 'Eier', '2. Januar Zahnarzt', 'Brot']);
      expect(read('Milch\nEier\n- Käse\nBrot\nSalz'),
          ['Milch', 'Eier', 'Käse', 'Brot', 'Salz']);
      expect(read('1. Milch\n2. Maiskolben'), ['Milch', 'Maiskolben']);
      expect(read('---\n- Milch\n---\n- Brot'), ['Milch', 'Brot']);
      expect(read('---\ntitle: x\n---\n- Brot'), ['Brot']);
    });

    test('Links', () {
      final i = readListsText('- [Band](https://example.org/B_(Band))')
          .lists.single.items.single;
      expect((i.text, i.links.single), ('Band', 'https://example.org/B_(Band)'));
      final s = readListsText(jsonEncode({
        'title': 'A', 'kind': 'tasks#tasks', //
        'items': [
          {'title': 'Post', 'links': [{'link': 'message:abc'}]},
        ],
      }));
      expect(s.lists.single.items.single.note, 'message:abc');
    });

    test('Wiederholungen und Daten anderer Apps', () {
      final due = DateTime.utc(2027, 1, 5);
      expect(repeatFromRule('FREQ=DAILY;TT_SKIP=WEEKEND', due), isNull);
      final s = readListsText('Name,Due Date,Completed At\n'
          'A,13/02/2027,\nB,05/02/2027,\nC,,"Jan 2, 2027"');
      expect([for (final i in s.lists.single.items) i.due],
          [DateTime.utc(2027, 2, 13), DateTime.utc(2027, 2, 5), null]);
      expect(texts(s.lists.single).last, 'x C');
      expect(s.lists.single.items.last.note, 'Erledigt: Jan 2, 2027');

      TransferItem graph(Map<String, dynamic> pattern) =>
          readListsText(jsonEncode([
            {
              'title': 'T', 'status': 'notStarted', 'importance': 'low', //
              'dueDateTime': {'dateTime': '2027-01-05T00:00:00'},
              'recurrence': {'pattern': pattern},
            },
          ])).lists.single.items.single;
      expect(
          graph({'type': 'weekly', 'interval': 2, 'daysOfWeek': ['tuesday']})
              .repeat?.label,
          'Alle 2 Wochen');
      final other = graph({
        'type': 'relativeMonthly', 'interval': 1, 'index': 'second', //
        'daysOfWeek': ['tuesday'],
      });
      expect(other.repeat, isNull);
      expect(other.note, 'Wiederholung: FREQ=MONTHLY;BYDAY=2TU');
    });

    test('Beifang in ZIP-Dateien', () {
      final zip = Archive();
      for (final (name, text) in [
        ('Labels.txt', 'Haus\nGarten'), ('x.csv', 'a,b\n1,2'),
        ('Liste.md', '- Milch'),
      ]) {
        zip.addFile(ArchiveFile.bytes(name, bytes(text)));
      }
      final s = readListsFile('a.zip', ZipEncoder().encodeBytes(zip));
      expect(s.lists.map((l) => l.name), ['Liste']);
    });
  });

  test('Datum und Uhrzeit', () {
    final day = DateTime.utc(2027, 1, 5);
    final time = DateTime.utc(2027, 1, 5, 15, 30);
    for (final s in ['2027-01-05', '20270105', '5.1.2027', '05.01.27', '1/5/2027']) {
      expect(looseDate(s), (day, false), reason: s);
    }
    for (final s in [
      '2027-01-05T15:30', '2027-01-05 15:30:00', '20270105T153000', //
      '5.1.2027 15:30', '1/5/2027 3:30 PM',
    ]) {
      expect(looseDate(s), (time, true), reason: s);
    }
    final local = toWall(DateTime.utc(2027, 1, 5, 15, 30).toLocal());
    expect(looseDate('2027-01-05T15:30:00.000Z'), (local, true));
    expect(looseDate('2027-01-05T16:30:00+0100'), (local, true));
    for (final s in ['', '2027-02-30', '32.1.2027', 'every day', '2027-01-05T25:00']) {
      expect(looseDate(s), isNull, reason: s);
    }
  });

  test('Wiederholung aus RRULE', () {
    final due = DateTime.utc(2027, 1, 5);
    String? label(String r) => repeatFromRule(r, due)?.label;
    expect(label('FREQ=DAILY'), 'Täglich');
    expect(label('RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;WKST=SU'),
        'Alle 2 Wochen: Mo, Mi');
    expect(label('FREQ=MONTHLY;BYMONTHDAY=5'), 'Monatlich');
    expect(label('FREQ=YEARLY;BYMONTH=1;BYMONTHDAY=5'), 'Jährlich');
    for (final r in [
      'FREQ=MONTHLY;BYDAY=2TU', 'FREQ=DAILY;COUNT=3', 'FREQ=HOURLY', 'x', //
    ]) {
      expect(label(r), isNull, reason: r);
    }
  });

  group('CSV', () {
    test('Todoist', () {
      final s = readListsFile(
          'Umzug [2203306141].csv',
          bytes('\uFEFFTYPE,CONTENT,DESCRIPTION,PRIORITY,INDENT,AUTHOR,'
              'RESPONSIBLE,DATE,DATE_LANG,TIMEZONE\r\n'
              'task,"Kartons, groß",,1,1,,,2027-01-05,de,\r\n'
              'note,20 Stück,,,,,,,,\r\n'
              'task,Klebeband,,4,2,,,,,\r\n'
              ',,,,,,,,,\r\n'
              'section,Küche,,,,,,,,\r\n'
              'task,Geschirr,"zwei\nZeilen",4,1,,,jeden Montag,de,\r\n'));
      expect(s.format, 'Todoist');
      final l = s.lists.single;
      expect(l.name, 'Umzug');
      expect(texts(l), ['Kartons, groß #Wichtig', 'Geschirr #Küche']);
      expect(l.items[0].note, '20 Stück');
      expect(steps(l.items[0]), ['Klebeband']);
      expect(l.items[0].due, DateTime.utc(2027, 1, 5));
      expect(l.items[1].note, 'zwei\nZeilen\nTermin: jeden Montag');
    });

    test('TickTick', () {
      final s = readListsText('"Date: 2027-01-01+0000"\n"Version: 7.1"\n'
          '"Status: \n0 Normal\n1 Completed\n2 Archived"\n'
          '"Folder Name","List Name","Title","Kind","Tags","Content",'
          '"Is Check list","Start Date","Due Date","Reminder","Repeat",'
          '"Priority","Status","Created Time","Completed Time","Order",'
          '"Timezone","Is All Day","taskId","parentId"\n'
          '"Haus","Garten","Rasen","TEXT","Sommer, Draußen","","N","",'
          '"2027-01-05T12:00:00+0000","","FREQ=WEEKLY","5","0","","","1","UTC",'
          '"true","1",""\n'
          '"Haus","Garten","Rand","TEXT","","","N","","","","","0","2","",'
          '"2027-01-02T10:00:00+0000","2","UTC","","2","1"\n'
          '"","Eingang","Packen","CHECKLIST","","▫Hose\r▪Hemd","Y","","","",'
          '"","0","0","","","3","UTC","","3",""\n');
      expect(s.format, 'TickTick');
      final [garden, inbox] = s.lists;
      expect((garden.name, garden.category), ('Garten', 'Haus'));
      final lawn = garden.items.single;
      expect(lawn.due, DateTime.utc(2027, 1, 5));
      expect(lawn.dueHasTime, isFalse);
      expect(lawn.repeat?.unit, RepeatUnit.week);
      expect(lawn.tags, ['Sommer']);
      expect(lawn.note, 'Tags: Draußen, Wichtig');
      expect(steps(lawn), ['x Rand']);
      expect(inbox.category, isNull);
      expect(steps(inbox.items.single), ['Hose', 'x Hemd']);
      expect(inbox.items.single.note, isEmpty);
    });

    test('Asana und andere Tabellen', () {
      final asana = readListsText('Task ID,Created At,Completed At,Name,'
          'Section/Column,Assignee,Due Date,Tags,Notes,Projects,Parent task\n'
          '1,2027-01-01,,Zelt,Ausrüstung,,2027-01-05,,,Urlaub,\n'
          '2,2027-01-01,2027-01-02,Heringe,,,,,,,Zelt\n');
      expect(asana.format, 'Asana');
      expect(asana.lists.single.name, 'Urlaub');
      expect(texts(asana.lists.single), ['Zelt #Ausrüstung']);
      expect(steps(asana.lists.single.items.single), ['x Heringe']);

      final outlook = readListsFile(
          'Aufgaben.csv',
          Uint8List.fromList(latin1.encode('Betreff;Fällig am;Status;Notizen\n'
              'Müll;5.1.2027;Erledigt;\nPost;;Offen;Brief\n')));
      expect(outlook.lists.single.name, 'Aufgaben');
      expect(texts(outlook.lists.single), ['x Müll', 'Post']);
    });
  });

  test('iCalendar', () {
    final s = readListsFile(
        'export.ics',
        bytes('BEGIN:VCALENDAR\r\nX-WR-CALNAME:Zuhause\r\n'
            'BEGIN:VTODO\r\nUID:a\r\nSUMMARY:Blumen\\, drinnen\r\n  gießen\r\n'
            'DUE;VALUE=DATE:20270105\r\nRRULE:FREQ=WEEKLY\r\nCATEGORIES:Haus\\, Hof,Grün\r\n'
            'BEGIN:VALARM\r\nSUMMARY:Nein\r\nEND:VALARM\r\nEND:VTODO\r\n'
            'BEGIN:VTODO\r\nUID:b\r\nSUMMARY:Kaktus\r\nSTATUS:COMPLETED\r\n'
            'RELATED-TO:a\r\nEND:VTODO\r\nEND:VCALENDAR\r\n'));
    final l = s.lists.single;
    expect(l.name, 'Zuhause');
    expect(texts(l), ['Blumen, drinnen gießen #Haus, Hof']);
    expect(l.items.single.due, DateTime.utc(2027, 1, 5));
    expect(l.items.single.repeat, isNotNull);
    expect(l.items.single.note, 'Tags: Grün');
    expect(steps(l.items.single), ['x Kaktus']);
    expect(
        () => readListsText('BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:x\n'
            'END:VEVENT\nEND:VCALENDAR'),
        throwsA(isA<ImportException>()));
  });

  group('JSON', () {
    const tasks = {
      'kind': 'tasks#taskLists',
      'items': [
        {
          'kind': 'tasks#tasks',
          'title': 'Meine Aufgaben',
          'items': [
            {
              'id': '1', 'title': 'Steuer', 'status': 'needsAction', //
              'due': '2027-01-05T00:00:00.000Z', 'notes': 'Ordner',
            },
            {
              'id': '2', 'parent': '1', 'title': 'Belege', //
              'status': 'completed', 'completed': '2027-01-02T10:00:00.000Z',
            },
            {'id': '3', 'title': 'Weg', 'deleted': true},
          ],
        },
      ],
    };
    const keep = {
      'title': 'Packliste',
      'isTrashed': false,
      'listContent': [
        {'text': 'Zahnbürste', 'isChecked': true},
        {'text': 'Buch', 'isChecked': false},
      ],
    };

    test('Google Tasks und Google Notizen, zusammen als ZIP', () {
      final zip = Archive();
      for (final (name, json) in [
        ('Takeout/Tasks/Tasks.json', tasks),
        ('Takeout/Keep/Packliste.json', keep),
        ('Takeout/Keep/Notiz.json', {'title': 'Notiz', 'textContent': 'x'}),
      ]) {
        zip.addFile(ArchiveFile.bytes(name, utf8.encode(jsonEncode(json))));
      }
      final s = readListsFile('takeout.zip', ZipEncoder().encodeBytes(zip));
      expect(s.format, 'Google Tasks, Google Notizen');
      final [todo, pack] = s.lists;
      expect(texts(todo), ['Steuer']);
      expect(todo.items.single.due, DateTime.utc(2027, 1, 5));
      expect(todo.items.single.dueHasTime, isFalse);
      expect(todo.items.single.note, 'Ordner');
      expect(steps(todo.items.single), ['x Belege']);
      expect(pack.name, 'Packliste');
      expect(texts(pack), ['x Zahnbürste', 'Buch']);
    });

    test('Trello', () {
      final s = readListsText(jsonEncode({
        'name': 'Renovieren',
        'lists': [
          {'id': 'b', 'name': 'Später', 'pos': 2, 'closed': false},
          {'id': 'a', 'name': 'Jetzt', 'pos': 1, 'closed': false},
        ],
        'cards': [
          {
            'id': '1', 'idList': 'a', 'name': 'Streichen', 'pos': 2, //
            'desc': 'weiß', 'labels': [{'name': 'Flur', 'color': 'red'}],
          },
          {'id': '2', 'idList': 'a', 'name': 'Abkleben', 'pos': 1},
          {'id': '3', 'idList': 'b', 'name': 'Alt', 'closed': true},
          {'id': '4', 'idList': 'b', 'name': 'Boden', 'dueComplete': true},
        ],
        'checklists': [
          {
            'idCard': '1',
            'checkItems': [{'name': 'Farbe', 'state': 'complete'}],
          },
        ],
      }));
      expect(s.lists.map((l) => (l.name, l.category)),
          [('Jetzt', 'Renovieren'), ('Später', 'Renovieren')]);
      expect(texts(s.lists.first), ['Abkleben', 'Streichen #Flur']);
      expect(s.lists.first.items.last.note, 'weiß');
      expect(steps(s.lists.first.items.last), ['x Farbe']);
      expect(texts(s.lists.last), ['x Boden']);
    });

    test('Microsoft Graph', () {
      final s = readListsText(jsonEncode([
        {
          'displayName': 'Arbeit',
          'tasks': [
            {
              'title': 'Bericht', 'status': 'notStarted', //
              'importance': 'high',
              'body': {'content': '<p>A &amp; B</p>', 'contentType': 'html'},
              'checklistItems': [{'displayName': 'Teil 1', 'isChecked': true}],
            },
          ],
        },
      ]));
      expect(texts(s.lists.single), ['Bericht #Wichtig']);
      expect(s.lists.single.items.single.note, 'A & B');
      expect(steps(s.lists.single.items.single), ['x Teil 1']);
    });

    test('Unbekanntes und Beschädigtes', () {
      for (final (name, text) in [
        ('a.json', '{"foo": 1}'),
        ('a.json', '{"foo": '),
        ('a.json', '{"format": "tarno-link/lists", "version": 2, "lists": []}'),
        ('a.txt', ''),
      ]) {
        expect(() => readListsFile(name, bytes(text)),
            throwsA(isA<ImportException>()),
            reason: text);
      }
      // Falsche Typen kosten nur das Feld.
      final s = readListsText(jsonEncode({
        'format': formatName, 'version': 1, //
        'lists': [
          {
            'name': 'A', 'icon': 7, 'tags': 'x', //
            'items': [
              {'text': 'Eins', 'due': 'bald', 'repeat': {'unit': 1}, 'price': 'x'},
              {'text': 5}, 'kaputt',
            ],
          },
        ],
      }));
      expect(texts(s.lists.single), ['Eins']);
    });
  });

  group('Eigenes Format', () {
    AppData family() => AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia', color: 0))
      ..put(const ListCategory(id: 'c', sort: 1, name: 'Kaufen', icon: 'cart'));

    AppData full() => family()
      ..put(const PlannerList(
          id: 'l', sort: 1, name: 'Markt', icon: 'basket', categoryId: 'c',
          personId: 'mia', tagged: true, showImages: true))
      ..addTag('l', 'Obst')
      ..setTagIcon('l', 'Obst', '🍎')
      ..addTag('l', 'Leer')
      ..put(ListItem(
          id: 's', sort: 1, listId: 'l', text: 'Äpfel', done: true,
          doneAt: DateTime.utc(2027, 1, 5, 9).millisecondsSinceEpoch,
          due: DateTime.utc(2027, 1, 5), next: 's~1'))
      ..put(ListItem(
          id: 's~1', sort: 2, listId: 'l', text: 'Äpfel', tag: 'Obst',
          due: DateTime.utc(2027, 1, 12, 8), dueHasTime: true,
          repeat: ItemRepeat(RepeatUnit.week, weekdays: [2]),
          pause: ItemPause(from: DateTime.utc(2027, 1, 12)),
          note: 'rote', links: const ['https://example.org/'],
          personIds: const ['mia']))
      ..put(ListItem(
          id: 'o', sort: 3, listId: 'l', text: 'Butter', store: 'REWE',
          price: 199, validUntil: DateTime.utc(2027, 1, 9),
          steps: const [
            ItemStep(id: 'x', text: 'gesalzen', done: true),
            ItemStep(id: 'y', text: 'weich'),
          ]));

    test('Hin und zurück bleibt alles erhalten', () async {
      final d = full();
      var loads = 0;
      final json = await exportLists(d, ['l'],
          now: DateTime.utc(2027), loadImages: (i) async {
        loads++;
        return i.series == 's' ? ['abcd'] : [];
      });
      expect(loads, 2);
      final s = readListsText(json);
      expect(s.format, 'Tarno Link');
      final to = family();
      final images = {
        for (final i in s.lists.single.items)
          if (i.images.isNotEmpty) i: NewItemImage.all(i.images),
      };
      final result = addLists(to, s.lists, images: images);
      final list = result.lists.single;
      Map<String, dynamic> plain(Entity e) => e.toJson()
        ..removeWhere((k, _) => const {'id', 'sort', 'list', 'next'}.contains(k))
        ..update('steps',
            (v) => [for (final s in v as List) {...s as Map}..remove('id')],
            ifAbsent: () => null);
      expect(plain(list), plain(d.list('l')!));
      expect(to.itemsOf(list.id).map(plain), d.itemsOf('l').map(plain));
      expect(to.tagsOf(list.id), ['Leer', 'Obst']);
      expect(to.tagIcon(list.id, 'Obst'), '🍎');
      expect(to.categories, hasLength(1));

      final [old, next, _] = to.itemsOf(list.id);
      expect(next.id, '${old.id}~1');
      expect(to.imagesOf(next), hasLength(1));
      to.resume(next.id, DateTime.utc(2027, 1, 12));
      to.setDone(next.id, true, at: DateTime.utc(2027, 1, 12));
      expect(to.itemsOf(list.id), hasLength(4));

      result.undo(to);
      // Der beim Abhaken entstandene Eintrag geht mit der Liste.
      expect(to.items, isEmpty);
      expect(to.lists, isEmpty);
      expect(to.imageParts, isEmpty);
      expect(to.categories, hasLength(1));
    });

    test('Sichtbarkeit, fremde Kategorie und unbekannte Personen', () async {
      final d = full()
        ..put(const PlannerList(id: 'p-1', sort: 2, name: 'Geheim'))
        ..put(const ListItem(id: 'g', sort: 1, listId: 'p-1', text: 'Ring'));
      final s = readListsText(
          await exportLists(d, ['l', 'p-1'], now: DateTime.utc(2027)));
      expect(s.lists.map((l) => l.audience), [null, Audience.personal]);
      final to = AppData();
      final result = addLists(to, s.lists, audience: Audience.personal);
      expect(to.lists.every((l) => l.audience == Audience.personal), isTrue);
      expect(to.lists.first.personId, isNull);
      expect(to.itemsOf(to.lists.first.id)[1].personIds, isEmpty);
      expect(to.categories.single.icon, 'cart');
      result.undo(to);
      expect(to.categories, isEmpty);
    });

    test('Unbekannte Person einer Liste wird gemeldet', () {
      final lists = [
        TransferList('Neu', person: 'Lea')..items.add(TransferItem('Hefte')),
      ];
      expect(addLists(AppData(), lists).unknownPeople, {'Lea'});
    });

    test('In eine bestehende Liste, ohne Erledigtes', () {
      final d = full();
      final before = d.itemsOf('l').length;
      final s = readListsText('- [ ] Kiwi\n- [x] Alt\n- [ ] Birne');
      final result = addLists(d, s.lists, into: 'l', withDone: false);
      expect(result.items.map((i) => i.text), ['Kiwi', 'Birne']);
      expect(d.itemsOf('l').reversed.take(2).map((i) => i.text),
          ['Birne', 'Kiwi']);
      result.undo(d);
      expect(d.itemsOf('l'), hasLength(before));
    });

    test('Leere Listen und ausgeschaltete Tags bleiben so', () async {
      final d = AppData()
        ..put(const PlannerList(id: 'a', sort: 1, name: 'Leer'))
        ..put(const PlannerList(id: 'b', sort: 2, name: 'Ohne'))
        ..addTag('b', 'Obst')
        ..put(const ListItem(
            id: 'i', sort: 1, listId: 'b', text: 'Kiwi', tag: 'Obst'));
      final s = readListsText(
          await exportLists(d, ['a', 'b'], now: DateTime.utc(2027)));
      expect(s.lists.map((l) => (l.name, l.tagged)),
          [('Leer', false), ('Ohne', false)]);
    });

    test('Tags in einer Liste, die bisher keine zeigt', () {
      final d = AppData()
        ..put(const PlannerList(id: 'a', sort: 1, name: 'A'))
        ..put(const PlannerList(id: 'o', sort: 2, name: 'O', offers: true));
      final lists = readListsText('❏ Tee ✭').lists;
      final result = addLists(d, lists, into: 'a');
      expect(d.tagOf(d.itemsOf('a').single), 'Wichtig');
      result.undo(d);
      expect(d.list('a')!.tagged, isFalse);
      expect(d.tagsOf('a'), isEmpty);
      addLists(d, lists, into: 'o');
      expect(d.itemsOf('o').single.note, 'Tag: Wichtig');
    });

    test('Bilder wandern zum offenen Eintrag, Zurücknehmen trifft auch Folgende',
        () async {
      final d = full();
      final l = readListsText(await exportLists(d, ['l'],
              now: DateTime.utc(2027),
              loadImages: (i) async => i.series == 's' ? ['abcd'] : []))
          .lists.single;
      final owner = imageOwner(l, l.items.first, withDone: false)!;
      expect(owner.done, isFalse);
      final to = AppData()..put(const PlannerList(id: 'z', sort: 1, name: 'Z'));
      final result = addLists(to, [l],
          into: 'z', withDone: false, images: {owner: NewItemImage.all(['abcd'])});
      final item = to.items.firstWhere((i) => i.repeat != null);
      expect(to.imagesOf(item), hasLength(1));
      to
        ..resume(item.id, DateTime.utc(2027, 1, 12))
        ..setDone(item.id, true, at: DateTime.utc(2027, 1, 12));
      expect(to.items, hasLength(3));
      result.undo(to);
      expect(to.items, isEmpty);
      expect(to.imageParts, isEmpty);
    });

    test('Zu lange Texte passen danach in einen Datensatz', () {
      final d = AppData();
      final s = readListsText(jsonEncode({
        'format': formatName, 'version': 1, //
        'lists': [
          {'name': 'A', 'items': [
            {'text': 'ü' * 600, 'note': '€' * 40000},
            {'text': 'Viele', 'steps': [
              for (var i = 0; i < 120; i++) {'text': '$i${'€' * 490}'},
            ]},
          ]},
        ],
      }));
      final result = addLists(d, s.lists);
      expect(result.shortened, 2);
      expect(d.items.every(SyncService.fits), isTrue);
      expect(d.items.last.steps, isNotEmpty);
      expect(d.items.first.text.length, lessThanOrEqualTo(500));
      expect(d.items.first.note, startsWith('ü' * 600));
    });
  });
}
