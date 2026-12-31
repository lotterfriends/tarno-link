import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/format.dart';
import 'package:tarno_link/item_images.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/photo.dart';
import 'package:tarno_link/sync/sync_records.dart';
import 'package:tarno_link/wall_time.dart';

void main() {
  test('Notiz verschieben ändert nur, was nötig ist', () {
    AppData data(List<int> sorts) {
      final d = AppData()..put(const Note(id: 'andere', sort: 3, personId: 'x'));
      for (final (i, s) in sorts.indexed) {
        d.put(Note(id: '$i', sort: s, title: 'T$i', text: 'x'));
      }
      return d;
    }

    String order(AppData d) => d.notesOf(null).map((n) => n.id).join();
    String sorts(AppData d) =>
        [for (var i = 0; i < 4; i++) d.table(Kind.place)['$i']?.sort ?? '-'].join(' ');

    final wide = [10000, 20000, 30000, 40000];
    var d = data(wide)..moveNote('3', after: '0');
    expect((order(d), sorts(d)), ('0312', '- - - 15000'));
    // Der Text ist ein eigener Datensatz: Eine Änderung daran bleibt.
    expect(d.note('3')!.toJson(), data(wide).note('3')!.toJson());

    // Der Platz zieht mit um und verschwindet mit der Notiz.
    final private = d.setNoteAudience(d.note('3')!, Audience.personal);
    expect(order(d), '0${private}12');
    expect(d.part(Audience.personal).table(Kind.place).keys, [private]);
    expect(d.part(Audience.family).table(Kind.place), isEmpty);
    d.delete(d.note(private)!);
    expect(d.table(Kind.place), isEmpty);
    d = data(wide)..moveNote('2');
    expect((order(d), sorts(d)), ('2013', '- - 9000 -'));
    d = data(wide)..moveNote('0', after: '3');
    expect((order(d), sorts(d)), ('1230', '41000 - - -'));

    // Ohne Lücke rücken nur die nach, für die es nicht mehr passt.
    d = data([5, 5, 5, 90000])..moveNote('2', after: '0');
    expect((order(d), sorts(d)), ('0213', '- 2005 1005 -'));

    // Gibt es das Ziel oder die Notiz nicht mehr, bleibt alles.
    d = data(wide)
      ..moveNote('0', after: 'weg')
      ..moveNote('weg')
      ..moveNote('0', after: 'andere');
    expect((order(d), sorts(d)), ('0123', '- - - -'));
  });

  test('Listen anordnen und in andere Gruppen verschieben', () {
    const k = (personId: null, categoryId: 'k');
    const mia = (personId: 'mia', categoryId: null);
    final d = AppData()
      ..put(const ListCategory(id: 'k', sort: 1, name: 'K'))
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const Member(id: 'konto', sort: 1, name: 'Mia', childId: 'mia'));
    for (final (i, id) in ['a', 'b', 'c'].indexed) {
      d.put(PlannerList(
          id: id, sort: i * 10000, name: id, categoryId: 'k', memo: true));
    }
    d
      ..put(const PlannerList(id: 'm', sort: 5, name: 'm', personId: 'konto'))
      ..put(const PlannerList(id: 'o', sort: 5, name: 'o', categoryId: 'weg'));
    String order(ListGroupKey g) => d.listsIn(g).map((l) => l.id).join();
    int places() => d.table(Kind.place).length;
    expect((order(k), order(mia), order(ungrouped)), ('abc', 'm', 'o'));

    // Wo sie schon steht, ändert sich nichts.
    final before = d.list('a')!.toJson();
    d
      ..moveList('a', k, before: 'b')
      ..moveList('a', k, before: 'a')
      ..moveList('c', k)
      ..moveList('m', mia);
    expect((order(k), places()), ('abc', 0));
    d.moveList('c', k, before: 'a');
    expect(order(k), 'cab');
    d.moveList('c', k, before: 'b');
    expect(order(k), 'acb');
    d.moveList('a', k);
    expect(order(k), 'cba');
    // Nur der Platz ist neu, nicht die Liste.
    expect(d.list('a')!.toJson(), before);

    d.moveList('b', mia, before: 'm');
    expect((order(k), order(mia)), ('ca', 'bm'));
    expect(d.list('b')!.memo, isTrue);
    d.moveList('b', ungrouped);
    expect((order(mia), order(ungrouped)), ('m', 'ob'));
    // Steht das Ziel inzwischen woanders, kommt sie ans Ende.
    d.moveList('o', k, before: 'm');
    expect(order(k), 'cao');

    expect(d.moveList('weg', k), isFalse);
    expect(d.moveList('a', (personId: 'weg', categoryId: null)), isFalse);
    expect(d.moveList('a', (personId: null, categoryId: 'weg')), isFalse);
    expect(order(k), 'cao');

    // Der Platz zieht mit um und verschwindet mit der Liste.
    d.moveList('o', k, before: 'c');
    final id = d.setAudience(d.list('o')!, Audience.parents);
    expect(order(k), '${id}ca');
    expect(d.part(Audience.parents).table(Kind.place).keys, [id]);
    expect(d.table(Kind.place)['o'], isNull);
    d.delete(d.list(id)!);
    expect(d.table(Kind.place)[id], isNull);
  });

  test('Kind löschen nimmt mit, was nur dazu gehört', () {
    CalendarEvent event(String id, List<String> children,
            [List<String> parents = const []]) => CalendarEvent(
        id: id,
        sort: 0,
        title: id,
        start: DateTime.utc(2027),
        end: DateTime.utc(2027),
        childIds: children,
        parentIds: parents);
    final mia = const Child(id: 'mia', sort: 1, name: 'Mia');
    final d = AppData()
      ..put(mia)
      ..put(const Child(id: 'ben', sort: 2, name: 'Ben'))
      ..put(const PlannerList(id: 'l1', sort: 1, name: 'A', personId: 'mia'))
      ..put(const PlannerList(id: 'l2', sort: 2, name: 'B'))
      ..put(const ListItem(id: 'i1', sort: 1, listId: 'l1', text: 'x'))
      ..put(const ListItem(id: 'i2', sort: 1, listId: 'l2', text: 'y'))
      ..put(const Note(id: 'n1', sort: 1, personId: 'mia'))
      ..put(event('nurMia', ['mia']))
      ..put(event('beide', ['mia', 'ben']))
      ..put(event('mitAnna', ['mia'], ['anna']))
      ..put(event('familie', []))
      ..delete(mia);
    expect(d.lists.map((l) => l.id), ['l2']);
    expect(d.items.map((i) => i.id), ['i2']);
    expect(d.notes, isEmpty);
    expect(d.events.map((e) => e.id).toSet(), {'beide', 'mitAnna', 'familie'});
    expect(d.event('beide')!.childIds, ['ben']);
    expect(d.event('mitAnna')!.childIds, isEmpty);
    expect(d.event('mitAnna')!.parentIds, ['anna']);
  });

  test('Einträge zuordnen: bleibt erhalten, gelöschte Personen fallen weg', () {
    const mia = Child(id: 'mia', sort: 1, name: 'Mia');
    ListItem item(String id, List<String> people, {DateTime? due}) => ListItem(
        id: id, sort: 1, listId: 'l', text: id, due: due, personIds: people);
    final d = AppData()
      ..put(mia)
      ..put(const Member(id: 'anna', sort: 1, name: 'Anna'))
      ..put(const Member(id: 'konto', sort: 2, name: 'Mia K.', childId: 'mia'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Aufgaben'))
      ..put(const PlannerList(id: 'z', sort: 2, name: 'Ziel'))
      ..put(item('beide', ['anna', 'mia']))
      ..put(item('konto', ['konto', 'mia', 'weg']))
      ..put(item('termin', ['mia'], due: DateTime.utc(2027)))
      ..put(item('niemand', []));
    ListItem of(String id) => d.table(Kind.item)[id] as ListItem;
    expect(ListItem.fromJson(of('beide').toJson()).personIds, ['anna', 'mia']);
    expect(of('niemand').toJson(), isNot(contains('people')));
    // Das verknüpfte Konto ist das Kind.
    expect(d.assignedTo(of('konto')), {mia});
    expect(d.undatedItemsOf('mia').map((i) => i.id), ['beide', 'konto']);
    expect(d.undatedItemsOf('anna').map((i) => i.id), ['beide']);
    final moved = d.moveItems(['beide'], 'z').single;
    expect(of(moved).personIds, ['anna', 'mia']);
    d.setDone(moved, true, at: DateTime.utc(2027));
    expect(d.undatedItemsOf('anna'), isEmpty);

    d.delete(mia);
    expect(d.items, hasLength(4));
    expect(of(moved).personIds, ['anna']);
    expect(of('konto').personIds, ['weg']);
    expect(d.assignedTo(of('konto')), isEmpty);
  });

  test('Listen und Notizen gehören auch zu Eltern und gehen nicht verloren', () {
    const anna = Member(id: 'anna', sort: 1, name: 'Anna');
    final d = AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(anna)
      ..put(const Member(id: 'ben', sort: 2, name: 'Ben'))
      ..put(const Member(id: 'm', sort: 3, name: 'Mia', childId: 'mia'))
      ..put(const PlannerList(id: 'l1', sort: 1, name: 'A', personId: 'anna'))
      ..put(const PlannerList(id: 'l2', sort: 2, name: 'B', personId: 'weg'))
      ..put(const Note(id: 'n', sort: 1, personId: 'anna'));
    expect(d.people.map((p) => p.id), ['anna', 'ben', 'mia']);
    expect(d.listsOf('anna').single.id, 'l1');
    expect(d.listsOf(null).single.id, 'l2');
    expect(d.notesOf('anna').single.id, 'n');
    d
      ..put(const Note(id: 'alle', sort: 2))
      ..put(const Note(id: 'verwaist', sort: 3, personId: 'weg'));
    expect(d.notesOf(null).single.id, 'alle');
    expect(d.orphanNotes.single.id, 'verwaist');

    // Wer kein Elternteil mehr ist, bleibt, solange noch etwas da ist.
    d
      ..put(anna.copyWith(removed: true))
      ..put(d.member('ben')!.copyWith(removed: true));
    expect(d.people.map((p) => p.id), ['mia', 'anna']);
    expect(d.listsOf('anna'), hasLength(1));
  });

  test('Kinderkonten erscheinen von selbst und gehen im verknüpften Kind auf',
      () {
    const oskar = Member(id: 'o', sort: 1, name: 'Oskar', childRole: true);
    const kid = Child(id: 'k', sort: 1, name: 'Oskar');
    final d = AppData()
      ..put(oskar)
      ..put(kid)
      ..put(const PlannerList(id: 'l', sort: 1, name: 'A', personId: 'o'))
      ..put(const Note(id: 'n', sort: 1, personId: 'o'))
      ..put(CalendarEvent(
          id: 'e',
          sort: 1,
          title: 'e',
          start: DateTime.utc(2027),
          end: DateTime.utc(2027),
          childIds: const ['k'],
          parentIds: const ['o']));
    expect(d.people.map((p) => p.id), ['k', 'o']);

    d.put(oskar.copyWith(childId: () => 'k'));
    expect(d.people.map((p) => p.id), ['k']);
    expect(d.accountsOf('k').single.id, 'o');
    expect(d.listsOf('k').single.id, 'l');
    expect(d.notesOf('k').single.id, 'n');
    final day = DateTime.utc(2027);
    expect(entriesBetween(d, day, day).single.people(d).map((p) => p.id),
        ['k']);

    // Mit dem Kind verschwindet, was bei ihm stand; das Konto bleibt.
    d.delete(kid);
    expect(d.people.map((p) => p.id), ['o']);
    expect(d.lists, isEmpty);
    expect(d.notes, isEmpty);
    expect(d.events, isEmpty);
  });

  test('Verknüpfen lässt in Ruhe, was sich inzwischen geändert hat', () {
    Member account(String id, {String? child, bool role = true}) => Member(
        id: id, sort: 1, name: id, childId: child, childRole: role);
    final d = AppData()
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(const Child(id: 'k2', sort: 2, name: 'Ben'))
      ..put(account('a', child: 'k'))
      ..put(account('b', child: 'k'))
      ..put(account('elternteil', role: false))
      ..put(account('bens', child: 'k2'))
      ..put(account('frei'));
    d.relink('k', from: 'a', to: 'elternteil');
    d.relink('k', to: 'bens');
    expect(d.member('a')!.childId, isNull);
    expect(d.member('b')!.childId, 'k');
    expect(d.member('elternteil')!.childId, isNull);
    expect(d.member('bens')!.childId, 'k2');
    d.relink('k', to: 'frei');
    expect(d.member('frei')!.childId, 'k');
  });

  test('Kategorie löschen behält die Listen', () {
    const c = ListCategory(id: 'c', sort: 1, name: 'Einkaufen');
    final d = AppData()
      ..put(c)
      ..put(const PlannerList(id: 'l', sort: 1, name: 'A', categoryId: 'c'))
      ..delete(c);
    expect(d.lists.single.id, 'l');
    expect(d.category(d.lists.single.categoryId), isNull);
  });

  test('Preise lesen und anzeigen', () {
    expect(parsePrice('1,99'), 199);
    expect(parsePrice(' 1.9 €'), 190);
    expect(parsePrice('2'), 200);
    expect(parsePrice('billig'), isNull);
    expect(parsePrice(''), isNull);
  });

  test('Preis am Ende eines Angebots abtrennen', () {
    for (final (input, text, price) in [
      ('Butter 1,99', 'Butter', 199),
      ('Butter 1.99', 'Butter', 199),
      (' Butter  1,9 € ', 'Butter', 190),
      ('Butter 1.99€', 'Butter', 199),
      ('Butter € 1,99', 'Butter', 199),
      ('Butter 2 €', 'Butter', 200),
      ('Butter 2 Euro', 'Butter', 200),
      ('Butter: 1,99', 'Butter', 199),
      ('Butter - 1,99', 'Butter', 199),
      ('Butter für 1,99', 'Butter', 199),
      ('Cola 1,5 l 0,89', 'Cola 1,5 l', 89),
      ('Eier 10', 'Eier 10', null),
      ('Cola 1,5 l', 'Cola 1,5 l', null),
      ('Käse bis 31.12', 'Käse bis 31.12', null),
      ('Käse 31.12.', 'Käse 31.12.', null),
      ('Käse bis zum 31.12', 'Käse bis zum 31.12', null),
      ('Käse bis Sa 31.12', 'Käse bis Sa 31.12', null),
      ('Käse 28.12 - 31.12', 'Käse 28.12 - 31.12', null),
      ('Käse ab 1.99', 'Käse', 199),
      ('Fernseher 1 299,00 €', 'Fernseher 1 299,00 €', null),
      ('Fernseher 299,00 €', 'Fernseher', 29900),
      ('Cola 6 x 1,5', 'Cola 6 x 1,5', null),
      ('Cola 6x 1,5', 'Cola 6x 1,5', null),
      ('Butter 1,99 statt 2,99', 'Butter 1,99 statt 2,99', null),
      ('Fernseher 1.299 €', 'Fernseher 1.299 €', null),
      ('1,99', '1,99', null),
      ('- 1,99', '- 1,99', null),
      ('Butter', 'Butter', null),
      ('', '', null),
    ]) {
      expect(splitPrice(input), (text: text, price: price), reason: input);
    }
  });

  test('Zeiten: Text und zurück, Ungültiges fällt auf', () {
    expect(formatWall(parseWall('2027-03-28T02:30')), '2027-03-28T02:30');
    expect(formatDay(parseWall('2027-03-28')), '2027-03-28');
    expect(() => parseWall('morgen'), throwsFormatException);
  });

  testWidgets('Bilder werden quadratisch verkleinert und passen in den Sync',
      (tester) => tester.runAsync(() async {
    final big = img.Image(width: 1200, height: 800);
    var x = 1;
    for (final p in big) {
      // Rauschen: der ungünstigste Fall für JPEG.
      x = (x * 1103515245 + 12345) & 0x7fffffff;
      p.setRgb(x & 255, (x >> 8) & 255, (x >> 16) & 255);
    }
    big.exif.imageIfd.make = 'Kamera';
    final photo = await preparePhoto(img.encodeJpg(big));
    final small = img.decodeJpg(base64Decode(photo!))!;
    expect((small.width, small.height), (personPhoto.width, personPhoto.height));
    expect(small.exif.imageIfd.make, isNull);
    expect(photo.length, lessThan(47 * 1024));
    final wide = (await preparePhoto(img.encodeJpg(big), recipePhoto))!;
    final wideJpg = img.decodeJpg(base64Decode(wide))!;
    expect((wideJpg.width, wideJpg.height),
        (recipePhoto.width, recipePhoto.height));
    expect(base64Decode(wide).length, lessThanOrEqualTo(recipePhoto.maxBytes));
    // An Einträgen bleibt das Bild vollständig, Kleines wird nicht vergrößert.
    final whole = base64Decode((await preparePhoto(
        img.encodeJpg(img.copyResize(big, width: 2400)), itemPhoto))!);
    final wholeJpg = img.decodeJpg(whole)!;
    expect((wholeJpg.width, wholeJpg.height), (1280, 853));
    // Rauschen lässt sich kaum kleiner speichern, echte Fotos schon.
    expect(whole.length, lessThan(itemPhoto.maxBytes * 1.1));
    final tall = img.decodeJpg(base64Decode((await preparePhoto(
        img.encodePng(img.Image(width: 50, height: 90)), itemPhoto))!))!;
    expect((tall.width, tall.height), (50, 90));
    expect(await preparePhoto(Uint8List.fromList([1, 2, 3])), isNull);
  }));

  test('Listen für Eltern und persönliche bleiben vom gemeinsamen Teil getrennt', () {
    const l = PlannerList(id: 'l', sort: 1, name: 'Ideen', icon: 'gift');
    final d = AppData()
      ..put(l)
      ..put(const ListItem(id: 'i', sort: 1, listId: 'l', text: 'Buch'))
      ..put(PastItem(sort: 1, listId: 'l', text: 'Kette', count: 2));
    final id = d.setAudience(l, Audience.personal);
    expect(d.list('l'), isNull);
    expect(d.list(id)!.icon, 'gift');
    expect(d.past(id, 'kette')!.count, 2);
    expect(d.itemsOf(id).single.id, isNot('i'));

    // Auch ohne die Liste ist ein Eintrag als persönlich erkennbar.
    d.table(Kind.list).clear();
    final shared = d.part(Audience.family);
    expect(Kind.values.expand((k) => shared.table(k).values), isEmpty);
    expect(d.part(Audience.personal).items.single.text, 'Buch');

    // Schickt der gemeinsame Abgleich etwas Persönliches, wird es verworfen.
    expect(AppData().withPart(Audience.family, d).items, isEmpty);
    expect(AppData().withPart(Audience.parents, d).items, isEmpty);
    expect(d.withPart(Audience.parents, AppData()).items, hasLength(1));
    expect(d.withPart(Audience.personal, AppData()).items, isEmpty);

    d.put(PlannerList(id: id, sort: 1, name: 'Ideen'));
    final shown = d.setAudience(d.list(id)!, Audience.parents);
    expect(d.list(shown)!.audience, Audience.parents);
    expect(d.items.single.audience, Audience.parents);
  });

  test('Einträge verschieben: Bilder kommen mit, Erledigtes bleibt', () {
    final personal = newListId(Audience.personal);
    final item = ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Tonne',
        note: 'grün',
        due: parseWall('2027-01-05'),
        repeat: ItemRepeat(RepeatUnit.day));
    final d = AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Müll'))
      ..put(PlannerList(id: personal, sort: 2, name: 'Meins'))
      ..put(item);
    NewItemImage('A' * 100000).addTo(d, item);
    d.setDone('i', true, at: DateTime(2027, 1, 5));
    final next = d.items.firstWhere((i) => !i.done);

    expect(d.moveItems(['i', next.id, 'weg'], 'fehlt'), isEmpty);
    final id = d.moveItems(['i', next.id, 'weg'], personal).single;
    final moved = d.itemsOf(personal).single;
    expect(moved.toJson(),
        {...next.toJson(), 'id': id, 'list': personal});
    expect(d.imagesOf(moved), hasLength(1));
    // Der erledigte Vorgänger behält seine.
    expect(d.itemsOf('l').single.id, 'i');
    expect(d.imagesOf(d.itemsOf('l').single), hasLength(1));
    expect(d.table(Kind.past), isEmpty);

    final back = d.moveItems([id], 'l').single;
    expect(d.itemsOf(personal), isEmpty);
    expect(d.part(Audience.personal).imageParts, isEmpty);
    expect(d.imagesOf(d.items.firstWhere((i) => i.id == back)), hasLength(1));

    // Danach lässt sich auch das Abhaken noch zurücknehmen.
    d.setDone('i', false, at: DateTime(2027, 1, 5));
    expect(d.items.single.id, 'i');
    expect(d.items.single.repeat, isNotNull);
  });

  test('Tags gelten nur in Listen, die sie kennen', () {
    const l = PlannerList(
        id: 'l', sort: 1, name: 'Markt', tagged: true);
    final d = AppData()
      ..put(l)
      ..put(const PlannerList(id: 'z', sort: 2, name: 'Haus', tagged: true))
      ..addTag('l', 'Obst')
      ..addTag('l', 'OBST')
      ..setTagIcon('l', 'obst', '🍎')
      ..setTagIcon('l', 'fehlt', '🍎')
      ..addTag('z', 'Bad')
      ..addTag('fehlt', 'Obst')
      ..put(const ListItem(
          id: 'i', sort: 1, listId: 'l', text: 'Äpfel', tag: 'obst'));
    expect(d.table(Kind.tag).length, 2);
    for (final e in [l, d.items.single, d.table(Kind.tag).values.first]) {
      expect(e.kind.fromJson(e.toJson()).toJson(), e.toJson());
    }
    // In der Schreibweise der Liste.
    expect(d.tagOf(d.items.single), 'Obst');
    d.put(const PlannerList(
        id: 'l', sort: 1, name: 'Markt', tagged: true, offers: true));
    expect(d.tagOf(d.items.single), isNull);
    d.put(l);

    // Verschieben und zurück.
    final moved = d.moveItems(['i'], 'z');
    expect(d.tagOf(d.items.single), isNull);
    expect(d.tagsOf('z'), ['Bad']);
    d.moveItems(moved, 'l');
    expect(d.tagOf(d.items.single), 'Obst');

    final id = d.setAudience(l, Audience.personal);
    expect(d.tagOf(d.items.single), 'Obst');
    expect(d.tagIcon(id, 'Obst'), '🍎');
    expect(d.tagsOf('l'), isEmpty);
    d.removeTag(id, 'obst');
    expect(d.tagOf(d.items.single), isNull);
  });

  test('Bilder: wiederholen, umziehen, löschen, zurücknehmen', () {
    const l = PlannerList(id: 'l', sort: 1, name: 'Müll');
    final item = ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Tonne',
        due: parseWall('2027-01-05'),
        repeat: ItemRepeat(RepeatUnit.day));
    final d = AppData()
      ..put(l)
      ..put(item);
    final image = NewItemImage('A' * 100000)..addTo(d, item);
    expect(image.contents.values.join(), 'A' * 100000);
    expect(d.imagesOf(item).single.parts, hasLength(3));

    // Der nächste Eintrag der Wiederholung zeigt dasselbe Bild.
    d.setDone('i', true, at: DateTime(2027, 1, 5));
    final next = d.items.firstWhere((i) => !i.done);
    expect(d.imagesOf(next), hasLength(1));
    d.delete(d.items.firstWhere((i) => i.done));
    expect(d.imagesOf(next), hasLength(1));

    // Umziehen ändert die IDs, nicht die Dateien.
    final files = d.imageParts.map((p) => p.file).toSet();
    final id = d.setAudience(l, Audience.personal);
    final moved = d.itemsOf(id).single;
    expect(d.imageParts.map((p) => p.file).toSet(), files);
    expect(d.part(Audience.family).imageParts, isEmpty);
    expect(d.imagesOf(moved), hasLength(1));

    final parts = d.imagePartsOf(moved);
    d.delete(moved);
    expect(d.imageParts, isEmpty);
    d.restore(moved, parts);
    expect(d.imagesOf(moved), hasLength(1));

    // Zusammen gewählte bleiben in der gewählten Reihenfolge.
    final more = NewItemImage.all(['B', 'C', 'D']);
    for (final i in more) {
      i.addTo(d, moved);
    }
    expect(d.imagesOf(moved).skip(1).map((i) => i.id), more.map((i) => i.id));

    // Bilder ohne Eintrag verschwinden, aber nicht sofort.
    final orphaned = AppData()..put(parts.first);
    final sort = DateTime.fromMillisecondsSinceEpoch(parts.first.sort);
    expect(orphaned.dropOrphanImages(sort), isFalse);
    expect(
        orphaned.dropOrphanImages(sort.add(const Duration(days: 1))), isTrue);
    expect(orphaned.imageParts, isEmpty);
    expect(d.dropOrphanImages(sort.add(const Duration(days: 1))), isFalse);

    // Unvollständig empfangen: noch nicht zeigen.
    d.table(Kind.image).remove(parts.first.id);
    expect(d.imagesOf(moved), hasLength(3));
    d.delete(d.list(id)!);
    expect(d.imageParts, isEmpty);
    // Die ID steht in Dateinamen.
    expect(
        () => ItemImagePart.fromJson(
            {...parts.first.toJson(), 'file': '../../sync'}),
        throwsFormatException);
  });

  test('Tagebuch: umstellen und löschen nimmt die Einträge mit', () {
    final d = AppData()
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(const Diary(id: 'd', sort: 1, personId: 'k', name: 'Bauch'))
      ..put(DiaryEntry(
          id: 'a', sort: 1, diaryId: 'd', at: parseWall('2027-01-05')))
      ..put(DiaryEntry(
          id: 'b',
          sort: 2,
          diaryId: 'd',
          at: parseWall('2027-01-05T08:00'),
          hasTime: true,
          values: const {'f': 3}));
    expect(d.diaryEntriesOf('d').map((e) => e.id), ['b', 'a']);
    final id = d.setDiaryAudience(d.diary('d')!, Audience.parents);
    expect(d.diaries.single.id, id);
    expect(d.part(Audience.family).table(Kind.diaryEntry), isEmpty);
    final moved = d.part(Audience.parents).diaryEntriesOf(id);
    expect(moved.first.values, {'f': 3});
    expect(moved, hasLength(2));
    // Persönliche Tagebücher anderer kennt nicht, wer das Kind löscht.
    d.table(Kind.child).clear();
    expect(d.orphanDiaries, hasLength(1));
    d.delete(const Child(id: 'k', sort: 1, name: 'Mia'));
    expect(d.diaries, isEmpty);
    expect(d.table(Kind.diaryEntry), isEmpty);
  });

  test('Notiz: umstellen trennt sie vom gemeinsamen Teil', () {
    const old =
        Note(id: 'n', sort: 7, personId: 'k', title: 'Arzt', text: '**Mia**');
    final d = AppData()
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(old);
    final id = d.setNoteAudience(old, Audience.parents);
    expect(d.notes.single.toJson(), {...old.toJson(), 'id': id});
    expect(d.note('n'), isNull);
    expect(d.part(Audience.family).notes, isEmpty);
    expect(d.part(Audience.parents).notesOf(null), isEmpty);
    expect(d.part(Audience.parents).note(id)!.title, 'Arzt');
    // Ältere App-Versionen dürfen den Datensatz nicht als Notiz erkennen.
    expect(recordsOf(d).keys, contains('v:$id'));
    expect(recordsOf(d).keys.where((n) => n.startsWith('n:')), isEmpty);

    final back = d.setNoteAudience(d.note(id)!, Audience.family);
    expect(recordsOf(d).keys, contains('n:$back'));
    expect(d.table(Kind.privateNote), isEmpty);

    // Wer das Kind löscht, löscht auch, was nur Eltern sehen.
    d.setNoteAudience(d.note(back)!, Audience.personal);
    d.delete(d.child('k')!);
    expect(d.notes, isEmpty);
  });

  test('Späte Einträge finden in das umgezogene Tagebuch', () {
    DiaryEntry entry(String id, String note) => DiaryEntry(
        id: id,
        sort: 1,
        diaryId: 'd',
        at: parseWall('2027-01-05'),
        note: note);
    final d = AppData()
      ..put(const Diary(id: 'd', sort: 1, personId: 'k', name: 'Bauch'))
      ..put(entry('a', 'alt'));
    final parents = d.setDiaryAudience(d.diary('d')!, Audience.parents);
    final id = d.setDiaryAudience(d.diary(parents)!, Audience.personal);
    expect(d.hasLateEntries, isFalse);
    // Ohne Netz geschrieben bzw. geändert.
    d
      ..put(entry('a', 'geändert'))
      ..put(entry('b', 'neu'));
    expect(d.hasLateEntries, isTrue);
    d.adoptLateEntries();
    expect(d.diaryEntriesOf(id).map((e) => e.note).toSet(), {'geändert', 'neu'});
    expect(d.table(Kind.diaryEntry), hasLength(2));
    expect(d.hasLateEntries, isFalse);
  });

  test('Ganze Zahlen im Tagebuch sehen auf jedem Gerät gleich aus', () {
    final e = DiaryEntry(
        id: 't',
        sort: 1,
        diaryId: 'd',
        at: parseWall('2027-01-05'),
        values: const {'f': 3.0});
    expect(e.toJson()['values'].toString(), '{f: 3}');
    expect(parseNumber('38,2'), 38.2);
    expect(parseNumber('-4'), -4);
    expect(parseNumber('viel'), isNull);
    expect(parseNumber('1.200'), 1200);
    expect(parseNumber('1.200,5'), 1200.5);
    expect(parseNumber('0.125'), 0.125);
    expect(formatFieldValue(1234.5), '1.234,5');
  });

  test('Wie lange etwas her ist', () {
    final now = parseWall('2027-01-05T09:00');
    String ago(String t) => formatAgo(parseWall(t), t.contains('T'), now: now);
    expect(ago('2027-01-05T09:00'), 'gerade eben');
    expect(ago('2027-01-05T08:15'), 'vor 45 Min.');
    expect(ago('2027-01-04T22:00'), 'vor 11 Std.');
    expect(ago('2027-01-04T08:00'), 'gestern');
    expect(ago('2027-01-02T23:00'), 'vor 3 Tagen');
    expect(ago('2027-01-05'), 'heute');
    expect(ago('2027-01-05T09:03'), 'gerade eben');
    expect(ago('2027-01-05T20:00'), 'in der Zukunft');
    expect(ago('2027-01-04'), 'gestern');
    expect(ago('2026-12-26'), 'vor 10 Tagen');
  });

  test('Tagebuch eines Kontos wandert beim Verknüpfen zum Kind', () {
    const kid = Child(id: 'k', sort: 1, name: 'Mia');
    final d = AppData()
      ..put(kid)
      ..put(const Member(
          id: 'm', sort: 1, name: 'Mia', childRole: true, childId: 'k'))
      ..put(const Diary(id: 'd', sort: 1, personId: 'm', name: 'Bauch'));
    expect(d.diariesOf('k'), hasLength(1));
    expect(d.diariesOf('m'), isEmpty);
    d.delete(kid);
    expect(d.diaries, isEmpty);
  });
}
