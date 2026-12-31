import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tarno_link/accounts.dart';
import 'package:tarno_link/activity.dart';
import 'package:tarno_link/format.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/screens/security_screen.dart';
import 'package:tarno_link/wall_time.dart';

ListItem item(String id, {String? by, int at = 0}) => ListItem(
    id: id,
    sort: 1,
    listId: 'l',
    text: id,
    done: by != null,
    doneBy: by,
    doneAt: by == null ? null : at);

AppData withItems(List<ListItem> items) {
  final d = AppData()
    ..put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'))
    ..put(const Member(id: 'anna', sort: 1, name: 'Anna'))
    ..put(const Member(id: 'ben', sort: 2, name: 'Ben'));
  items.forEach(d.put);
  return d;
}

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));

  const hour = 60 * 60 * 1000;

  test('Über den Link abgehakt: Name des Besuchers', () {
    ListItem guest(String id, String name, int at) => ListItem(
        id: id,
        sort: 1,
        listId: 'l',
        text: id,
        done: true,
        guest: name,
        doneAt: at);
    final before = withItems([item('Milch'), item('Brot'), item('Eier')]);
    final after = withItems(
        [guest('Milch', 'Oma', 1001), guest('Brot', 'Oma', 1000), guest('Eier', 'Opa', 999)]);
    final checked = newlyChecked(before, after, me: 'ben', since: 500);
    expect(checkedNotices(after, checked).map((n) => '${n.title} / ${n.body}'), [
      'Oma hat per Link abgehakt: Supermarkt / Milch, Brot',
      'Opa hat per Link abgehakt: Supermarkt / Eier',
    ]);
  });

  test('Neu abgehakt: nur von anderen, nur einmal, nichts von früher', () {
    final before = withItems([item('Milch'), item('Brot', by: 'anna', at: 900)]);
    final after = withItems([
      item('Milch', by: 'anna', at: 1000),
      item('Brot', by: 'anna', at: 900),
      item('Eier', by: 'ben', at: 1000),
      item('Salz', by: 'anna', at: 1000),
      item('Alt', by: 'anna', at: 10),
    ]);
    expect(
        newlyChecked(before, after, me: 'ben', since: 500).map((i) => i.text),
        ['Milch', 'Salz']);
  });

  test('Ein Einkauf ergibt eine Benachrichtigung, die mitwächst', () {
    final d = withItems([
      item('Milch', by: 'anna', at: 5 * hour),
      item('Brot', by: 'anna', at: 5 * hour + 1),
      item('Gestern', by: 'anna', at: hour),
      item('Eier', by: 'ben', at: 5 * hour),
    ]);
    final first = checkedNotices(d, [d.items.firstWhere((i) => i.id == 'Milch')]);
    final second = checkedNotices(d, [d.items.firstWhere((i) => i.id == 'Brot')]);
    expect(second.single.title, 'Anna hat abgehakt: Supermarkt');
    expect(second.single.body, 'Brot, Milch');
    expect(first.single.id, second.single.id);
    expect(checkedNotices(d, d.items), hasLength(2));
  });

  test('Neue Termine: nur von anderen, nichts von früher, je Person gebündelt',
      () {
    CalendarEvent event(String id, String? by, int sort,
            {String start = '2031-01-07T15:00',
            String end = '2031-01-07T16:00',
            ItemRepeat? repeat,
            List<String> people = const []}) =>
        CalendarEvent(
            id: id,
            sort: sort,
            title: id,
            start: parseWall(start),
            end: parseWall(end),
            allDay: !start.contains('T'),
            repeat: repeat,
            parentIds: people,
            by: by);
    final before = withItems([])..put(event('Bekannt', 'anna', 1000));
    final after = withItems([])
      ..put(event('Bekannt', 'anna', 1000).copyWith(skip: ['2031-01-07']))
      ..put(event('Turnen', 'anna', 1000,
          repeat: ItemRepeat(RepeatUnit.week), people: ['anna', 'ben']))
      ..put(event('Urlaub', 'anna', 1001,
          start: '2031-07-01', end: '2031-07-14'))
      ..put(event('Müll', homeAssistantId, 1002,
          start: '2031-01-08', end: '2031-01-08'))
      ..put(event('Eigener', 'ben', 1000))
      ..put(event('Unbekannt', null, 1000))
      ..put(event('Alt', 'anna', 10));
    final added = newEvents(before, after, me: 'ben', since: 500);
    expect(eventNotices(after, added).map((n) => '${n.title} / ${n.body}'), [
      'Anna hat 2 Termine eingetragen / '
          'Turnen: Di. 7. Jan. 2031, 15:00 – 16:00, wöchentlich (Anna, Ben)\n'
          'Urlaub: Di. 1. Juli 2031 – Mo. 14. Juli 2031',
      'Home Assistant hat einen Termin eingetragen / Müll: Mi. 8. Jan. 2031',
    ]);
  });

  test('Eigene Abstände in der Benachrichtigung', () {
    final day = parseWall('2031-01-07');
    String text(ItemRepeat repeat) => formatEvent(
        CalendarEvent(
            id: 'e',
            sort: 1,
            title: 'Müll',
            start: day,
            end: day,
            allDay: true,
            repeat: repeat),
        AppData());
    expect(text(ItemRepeat(RepeatUnit.week, every: 5)),
        'Müll: Di. 7. Jan. 2031, alle 5 Wochen');
    expect(text(ItemRepeat(RepeatUnit.week, weekdays: ItemRepeat.workdays)),
        'Müll: Di. 7. Jan. 2031, an Wochentagen');
  });

  test('Termin von morgen steht mit Datum in der Benachrichtigung', () {
    final day = addDays(today(), 1);
    final event = CalendarEvent(
        id: 'e', sort: 1, title: 'Arzt', start: day, end: day, allDay: true);
    expect(formatEvent(event, AppData()), 'Arzt: ${formatDateShort(day)}');
  });

  test('Von Home Assistant abgehakt', () {
    expect(memberName(AppData(), homeAssistantId), 'Home Assistant');
    expect(memberName(AppData(), 'weg'), 'Jemand');
  });

  test('Einladungslink hin und zurück', () {
    const code = '0123456789ABCDEFGHJKMNPQR';
    final link = inviteLink('https://example.org/familie/', code);
    expect(link,
        'https://example.org/familie/#einladung=01234-56789-ABCDE-FGHJK-MNPQR');
    expect(parseInvite(' $link '),
        (url: 'https://example.org/familie/', code: code));
    expect(parseInvite('01234 56789 abcde fghjk mnpqr'),
        (url: null, code: code));
    expect(parseInvite('https://example.org/#einladung=kurz'), isNull);
  });

  test('Base32 nach RFC 4648', () {
    expect(base32('foobar'.codeUnits), 'MZXW6YTBOI');
    expect(base32(List.filled(20, 255)), '7' * 32);
  });
}
