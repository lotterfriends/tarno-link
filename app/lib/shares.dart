import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'app_state.dart';
import 'models.dart';
import 'permissions.dart';
import 'shared_list.dart';
import 'sync/account_client.dart';
import 'sync/sync_crypto.dart';
import 'sync/sync_protocol.dart';
import 'sync/sync_service.dart';

/// Per Link freigegebene Listen.
///
/// Der Link soll nichts öffnen als die eine Liste, deshalb bekommt er nicht den
/// Schlüssel der Familie, sondern einen eigenen. Auf dem Server liegt dafür eine
/// zweite, damit verschlüsselte Kopie der Liste. Welche Listen freigegeben sind,
/// steht als [ListShare] in den Daten der Familie. Jedes Gerät mit Verbindung
/// gleicht die Kopien damit ab: Geändertes schickt es neu, und Kopien ohne
/// [ListShare] löscht es. So wirkt auch, was jemand ohne Netz getan hat.
class Shares {
  Shares(this._state) {
    for (final a in Audience.values) {
      _copies[a] = _Copies(this, a, _syncOf(a));
    }
    _state.addListener(_changed);
  }

  final AppState _state;
  final _copies = <Audience, _Copies>{};
  final _keys = <String, Future<ShareKey>>{};

  SyncService _syncOf(Audience a) => switch (a) {
        Audience.family => _state.sync,
        Audience.parents => _state.parents.sync,
        Audience.personal => _state.personal.sync,
      };

  /// Freigeben geht nur mit Konto, die Kopie liegt ja auf dem Server.
  bool get allowed =>
      _state.sync.account != null && _state.can(Permission.shareLists);

  String linkOf(ListShare share) => shareLink(_state.sync.url!, share.code);

  /// Gibt [list] frei. Wirft [AccountException] mit einem Text für die Anzeige.
  Future<void> create(PlannerList list) async {
    if (_state.data.share(list.id) != null) return;
    final share = ListShare(
        listId: list.id, sort: newSort(), code: SyncCrypto.generateCode());
    // Zuerst auf den Server: Der Link soll gleich funktionieren.
    final data = _state.data;
    final copy = await _copyOf(data, list, share);
    await _put(_syncOf(list.audience), copy);
    _copies[list.audience]!.created(copy);
    await _state.update((d) {
      // Inzwischen kann ein anderes Gerät schneller gewesen sein. Dessen Link
      // gilt dann, die eigene Kopie räumt der Abgleich weg.
      if (d.list(list.id) != null && d.share(list.id) == null) d.put(share);
    });
  }

  /// Zieht die Freigabe von [list] zurück. `false`, wenn der Server gerade nicht
  /// erreichbar ist: Dann endet sie, sobald ein Gerät wieder verbunden ist.
  Future<bool> revoke(PlannerList list) async {
    final share = _state.data.share(list.id);
    if (share == null) return true;
    await _state.delete(share);
    try {
      await _call(_syncOf(list.audience), {
        'op': 'share-remove',
        'id': await (await _key(share.code)).listedId,
      });
      return true;
    } on AccountException catch (e) {
      debugPrint('Freigabe noch nicht zurückgezogen: $e');
      return false;
    }
  }

  void _changed() {
    for (final c in _copies.values) {
      c.changed();
    }
  }

  void dispose() {
    _state.removeListener(_changed);
    for (final c in _copies.values) {
      c.dispose();
    }
  }

  Future<ShareKey> _key(String code) =>
      _keys[code] ??= ShareKey.fromCode(code);

  Future<_Copy> _copyOf(
      AppData data, PlannerList list, ListShare share) async {
    final key = await _key(share.code);
    final text = SharedList.encode(data, list);
    return (
      id: await key.listedId,
      rev: await key.rev(text),
      key: key,
      text: text,
    );
  }

  Future<void> _put(SyncService sync, _Copy copy) async => _call(sync, {
        'op': 'share-put',
        'id': base64Encode(copy.key.id),
        'rev': copy.rev,
        'box': await copy.key.seal(copy.text),
      });

  Future<Map<String, dynamic>> _call(
      SyncService sync, Map<String, Object?> request) async {
    final SyncService(:url, :code, :account) = sync;
    if (url == null || code == null || account == null) {
      throw const AccountException('Diese Liste ist noch nicht mit dem Server '
          'abgeglichen. Bitte versuch es später noch einmal.');
    }
    final vault = (await SyncCrypto.fromCode(code)).vaultId;
    return AccountClient(url, serverKey: sync.serverKey, token: account.token)
        .call({...request, 'vault': base64Encode(vault)});
  }
}

/// Kopie einer Liste; [id] wie in der Übersicht des Servers.
typedef _Copy = ({String id, String rev, ShareKey key, String text});

/// Hält die Kopien der Listen eines Bereichs auf dem Server aktuell.
class _Copies {
  _Copies(this._shares, this._audience, this._sync) {
    _sync.addListener(changed);
  }

  final Shares _shares;
  final Audience _audience;
  final SyncService _sync;

  /// Mehrere Änderungen kurz hintereinander zusammenfassen.
  static const _delay = Duration(seconds: 1);

  /// So lange kann eine Kopie auf dem Server liegen, deren [ListShare] dieses
  /// Gerät noch nicht erreicht hat.
  static const _orphanAfter = Duration(seconds: 10);
  static const _retryAfter = Duration(seconds: 60);

  /// Stand des Servers, ID → Kennung; `null` = noch nicht gefragt.
  Map<String, String>? _known;

  /// Verbindung, für die [_known] gilt.
  String? _token;

  /// Freigaben, die dieses Gerät in den Daten gesehen hat. Fehlen sie später,
  /// wurden sie zurückgezogen.
  final _seen = <String>{};

  /// Unbekannte Kopien und seit wann.
  final _orphans = <String, DateTime>{};

  /// Nach einem Fehler nicht bei jeder Änderung gleich wieder versuchen.
  DateTime? _notBefore;
  Timer? _timer;
  bool _running = false;
  bool _again = false;
  bool _disposed = false;

  /// Im Browser verbindet nur ein Tab, der kümmert sich auch hierum.
  bool get _online =>
      _sync.status == SyncStatus.online && _sync.account != null;

  /// [copy] liegt schon auf dem Server.
  void created(_Copy copy) {
    _known?[copy.id] = copy.rev;
    _seen.add(copy.id);
  }

  void changed() {
    if (!_online) {
      // Bis zur nächsten Verbindung kann ein anderes Gerät etwas geändert haben.
      if (_known?.isNotEmpty ?? false) _known = null;
      _timer?.cancel();
      _notBefore = null;
      return;
    }
    final wait = _notBefore?.difference(DateTime.now()) ?? Duration.zero;
    _schedule(wait > _delay ? wait : _delay);
  }

  void _schedule(Duration delay) {
    if (_running) {
      _again = true;
      return;
    }
    _timer?.cancel();
    if (!_disposed) _timer = Timer(delay, _run);
  }

  Future<void> _run() async {
    _running = true;
    _again = false;
    Duration? next;
    try {
      next = await _reconcile();
      _notBefore = null;
    } catch (e) {
      debugPrint('Freigaben nicht abgeglichen: $e');
      _known = null;
      next = _retryAfter;
      _notBefore = DateTime.now().add(_retryAfter);
    } finally {
      _running = false;
    }
    if (_again) {
      changed();
    } else if (next != null) {
      _schedule(next);
    }
  }

  /// Liefert, wann es ohne neue Änderung weitergehen soll.
  Future<Duration?> _reconcile() async {
    if (!_online) return null;
    final token = _sync.account!.token;
    if (token != _token) {
      _known = null;
      _seen.clear();
      _orphans.clear();
      _token = token;
    }
    var known = _known;
    if (known == null) {
      final r = await _shares._call(_sync, {'op': 'shares'});
      known = {
        for (final s in (r['shares'] as List).cast<Map<String, dynamic>>())
          s['id'] as String: s['rev'] as String,
      };
      _known = known;
    }
    final data = _shares._state.data;
    final wanted = <_Copy>[
      for (final s
          in data.table(Kind.share).values.cast<ListShare>().toList())
        if (s.audience == _audience)
          if (data.list(s.listId) case final list?)
            await _shares._copyOf(data, list, s),
    ];
    final ids = {for (final c in wanted) c.id};
    _seen.addAll(ids);
    for (final c in wanted) {
      if (known[c.id] == c.rev || !_online) continue;
      // Kinderkonten dürfen nur aktualisieren, was es schon gibt.
      if (!known.containsKey(c.id) && !_shares.allowed) continue;
      try {
        await _shares._put(_sync, c);
      } on AccountException catch (e) {
        // Zu groß oder voll: Die anderen Listen trotzdem abgleichen.
        if (e.code != SyncErrorCode.tooLarge &&
            e.code != SyncErrorCode.quotaExceeded) {
          rethrow;
        }
        debugPrint('Freigabe nicht aktualisiert: $e');
      }
      known[c.id] = c.rev;
    }
    final now = DateTime.now();
    _orphans.removeWhere((id, _) => ids.contains(id) || !known!.containsKey(id));
    for (final id in known.keys.toList()) {
      if (ids.contains(id)) continue;
      final since = _orphans.putIfAbsent(id, () => now);
      if (!_seen.contains(id) && now.difference(since) < _orphanAfter) continue;
      if (!_online) return null;
      await _shares._call(_sync, {'op': 'share-remove', 'id': id});
      known.remove(id);
      _orphans.remove(id);
    }
    if (_orphans.isEmpty) return null;
    // Ganz neu oder verwaist? Später mit frischer Übersicht noch einmal prüfen.
    _known = null;
    return _orphanAfter;
  }

  void dispose() {
    _disposed = true;
    _sync.removeListener(changed);
    _timer?.cancel();
  }
}
