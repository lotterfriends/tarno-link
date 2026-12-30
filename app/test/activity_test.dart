import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/accounts.dart';
import 'package:tarno_link/activity.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/screens/security_screen.dart';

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
