import 'dart:convert';

import 'package:http/http.dart' as http;

import 'accounts.dart';
import 'models.dart';
import 'sync/sync_crypto.dart';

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
/// Nur, was für die Ansicht nötig ist: nicht, wer wann abgehakt hat, zu wem die
/// Liste gehört und was früher darin stand. Neue Felder erscheinen erst, wenn sie
/// hier stehen.
class SharedList {
  SharedList(this.list, this.items);

  final PlannerList list;
  final List<ListItem> items;

  static const _itemFields = {
    'id', 'sort', 'text', 'done', 'due', //
    'repeat', 'pause', 'note', 'store', 'price', 'until',
  };

  /// Inhalt der Freigabe von [list]; gleicher Stand ergibt gleichen Text.
  static String encode(AppData data, PlannerList list) => jsonEncode({
        'name': list.name,
        'icon': list.icon,
        if (list.offers) 'offers': true,
        'items': [
          for (final i in data.itemsOf(list.id))
            {
              for (final MapEntry(:key, :value) in i.toJson().entries)
                if (_itemFields.contains(key)) key: value,
            },
        ],
      });

  factory SharedList.decode(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    const id = 'shared';
    return SharedList(
        PlannerList.fromJson({...j, 'id': id}), [
      for (final i in (j['items'] as List).cast<Map<String, dynamic>>())
        ListItem.fromJson({...i, 'list': id}),
    ]);
  }
}

/// Die Freigabe wurde zurückgezogen, oder der Link stimmt nicht.
class ShareGone implements Exception {
  const ShareGone();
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

  /// `null` = unverändert seit dem letzten Abruf. Wirft [ShareGone], wenn es die
  /// Freigabe nicht gibt.
  Future<SharedList?> fetch() async {
    final key = await _key;
    final id = [
      for (final b in key.id) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    final r = await _http.get(Uri.parse(webLink(url, '')).resolve('share/$id'),
        headers: {'if-none-match': ?_etag}).timeout(const Duration(seconds: 15));
    switch (r.statusCode) {
      case 304:
        return null;
      case 404:
        throw const ShareGone();
      case 200:
        final list = SharedList.decode(await key.open(r.body));
        _etag = r.headers['etag'];
        return list;
    }
    throw http.ClientException('Fehler ${r.statusCode}');
  }

  void close() => _http.close();
}
