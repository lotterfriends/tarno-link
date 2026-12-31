import 'dart:convert';

import 'package:http/http.dart' as http;

import 'accounts.dart';
import 'models.dart';
import 'sync/sync_crypto.dart';
import 'wall_time.dart';

const _fragment = 'liste=';

/// Link, der eine Liste ohne Anmeldung zeigt. Der Code steht hinter dem `#` und
/// wird deshalb nie an den Server übertragen.
String shareLink(String url, String code) =>
    webLink(url, '$_fragment${SyncCrypto.formatCode(code)}');

/// Ist [link] einer zu einer freigegebenen Liste?
bool isShareLink(String link) => link.contains('#$_fragment');

/// Code aus einem Freigabelink; `null` = ungültig, etwa unvollständig kopiert.
String? shareCode(String link) {
  final at = link.indexOf('#$_fragment');
  return at < 0
      ? null
      : SyncCrypto.normalizeCode(link.substring(at + 1 + _fragment.length));
}

/// Was der Link von einer Liste zeigt.
///
/// Nur, was für die Ansicht nötig ist: nicht, wer aus der Familie wann abgehakt
/// hat, zu wem die Liste und ihre Einträge gehören und was früher darin stand. Neue Felder
/// erscheinen erst, wenn sie hier stehen.
class SharedList {
  SharedList(this.list, this.items,
      {this.check = false, this.tagIcons = const {}});

  final PlannerList list;
  final List<ListItem> items;

  /// Dürfen Besucher abhaken?
  final bool check;

  /// Icon je Tag, soweit eins gewählt ist.
  final Map<String, String> tagIcons;

  static const _itemFields = {
    'id', 'sort', 'text', 'done', 'due', //
    'repeat', 'pause', 'note', 'store', 'price', 'until', 'steps',
  };

  /// Inhalt der Freigabe von [list]; gleicher Stand ergibt gleichen Text.
  /// In einer Merkliste lässt sich auch hier nichts abhaken.
  static String encode(AppData data, PlannerList list, {bool check = false}) {
    check = check && !list.memo;
    return jsonEncode({
      'name': list.name,
      'icon': list.icon,
      if (list.offers) 'offers': true,
      if (list.memo) 'memo': true,
      if (check) 'check': true,
      if (list.hasTags) 'tagged': true,
      if (list.hasTags)
        'tagIcons': {
          for (final t in {
            for (final i in data.itemsOf(list.id)) ?data.tagOf(i),
          })
            t: ?data.tagIcon(list.id, t),
        },
      'items': [
        for (final i in data.itemsOf(list.id))
          {
            for (final MapEntry(:key, :value)
                in (list.memo ? i.asPoint : i).toJson().entries)
              if (_itemFields.contains(key) || (check && key == 'guest'))
                key: value,
            // Nur, wenn er hier gilt, nicht von einer anderen Liste.
            'tag': ?data.tagOf(i),
          },
      ],
    });
  }

  factory SharedList.decode(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    const id = 'shared';
    return SharedList(
        PlannerList.fromJson({...j, 'id': id}), [
      for (final i in (j['items'] as List).cast<Map<String, dynamic>>())
        ListItem.fromJson({...i, 'list': id}),
    ],
        check: j['check'] == true,
        tagIcons: {...?(j['tagIcons'] as Map?)?.cast<String, String>()});
  }

  /// Mit [c], noch bevor ein Gerät der Familie es übernommen hat; dort gelten
  /// dieselben Regeln, siehe [AppData.applyGuestCheck].
  SharedList withCheck(GuestCheck c) => SharedList(list, [
        for (final i in items)
          i.id == c.itemId &&
                  i.done != c.done &&
                  (c.done ? !i.pausedOn(today()) : i.guest != null)
              ? i.withDone(c.done, guest: c.name)
              : i,
      ], check: check, tagIcons: tagIcons);
}

/// Die Freigabe wurde zurückgezogen, oder der Link stimmt nicht.
class ShareGone implements Exception {
  const ShareGone();
}

/// Abhaken ist in dieser Freigabe nicht (mehr) erlaubt.
class CheckForbidden implements Exception {
  const CheckForbidden();
}

/// Vermerk eines Besuchers; `null` = unbrauchbar. Jeder mit dem Link kann
/// beliebigen Inhalt schicken.
Future<GuestCheck?> openCheck(ShareKey key, String box) async {
  try {
    return GuestCheck.fromJson(
        jsonDecode(await key.open(box)) as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

/// Holt eine freigegebene Liste vom Server [url], ganz ohne Konto.
class SharedListClient {
  SharedListClient(this.url, this.code, {http.Client? client})
      : _http = client ?? http.Client();

  final String url;
  final String code;
  final http.Client _http;
  late final _key = ShareKey.fromCode(code);
  String? _etag;

  static const _timeout = Duration(seconds: 15);

  late final _uri = _key.then((key) {
    final id = [
      for (final b in key.id) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    return Uri.parse(webLink(url, '')).resolve('share/$id');
  });

  /// Hakt einen Eintrag ab oder nimmt es zurück. Wirft [ShareGone] und
  /// [CheckForbidden].
  Future<void> check(GuestCheck check) async {
    final box = await (await _key).seal(jsonEncode(check.toJson()));
    final r = await _http.post(await _uri, body: box).timeout(_timeout);
    switch (r.statusCode) {
      case 200:
        return;
      case 403:
        throw const CheckForbidden();
      case 404:
        throw const ShareGone();
    }
    throw http.ClientException('Fehler ${r.statusCode}');
  }

  /// `null` = unverändert seit dem letzten Abruf. Wirft [ShareGone], wenn es die
  /// Freigabe nicht gibt.
  Future<SharedList?> fetch() async {
    final key = await _key;
    final r = await _http.get(await _uri,
        headers: {'if-none-match': ?_etag}).timeout(_timeout);
    switch (r.statusCode) {
      case 304:
        return null;
      case 404:
        // Kommt sie wieder, dann ganz: Die Ansicht hat sie schon verworfen.
        _etag = null;
        throw const ShareGone();
      case 200:
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        var list = SharedList.decode(await key.open(j['box'] as String));
        for (final box in (j['checks'] as List).cast<String>()) {
          if (await openCheck(key, box) case final c?) list = list.withCheck(c);
        }
        _etag = r.headers['etag'];
        return list;
    }
    throw http.ClientException('Fehler ${r.statusCode}');
  }

  void close() => _http.close();
}
