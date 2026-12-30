import 'dart:async';
import 'dart:convert';
import 'dart:math';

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
///
/// Haken Besucher etwas ab, liegen auf dem Server Vermerke. Die Geräte
/// übertragen sie in die Liste und melden das mit der nächsten Kopie.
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

  /// Seine persönlichen Listen sieht sonst niemand. Wer zum Kinderkonto wurde,
  /// kann ihre Links deshalb weiter ansehen und zurückziehen.
  bool allowedFor(PlannerList list) =>
      allowed ||
      _state.sync.account != null &&
          list.audience == Audience.personal &&
          _state.data.share(list.id) != null;

  /// Warum der Link von [list] gerade einen alten Stand zeigt.
  String? problemOf(PlannerList list) =>
      _copies[list.audience]!._problems[list.id];

  String linkOf(ListShare share) => shareLink(_state.sync.url!, share.code);

  /// Gibt [list] frei. Wirft [AccountException] mit einem Text für die Anzeige.
  Future<void> create(PlannerList list, {bool check = false}) async {
    if (_state.data.share(list.id) != null) return;
    final share = ListShare(
        listId: list.id,
        sort: newSort(),
        code: SyncCrypto.generateCode(),
        check: check);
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

  /// Erlaubt Besuchern das Abhaken oder nicht. Der Server erfährt es mit der
  /// nächsten Kopie.
  Future<void> setCheck(PlannerList list, bool check) => _state.update((d) {
        if (d.share(list.id) case final share?) d.put(share.withCheck(check));
      });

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

  /// Holt jetzt ab, was Besucher abgehakt haben, und wartet höchstens [timeout].
  Future<void> settle(Duration timeout) =>
      Future.wait([for (final c in _copies.values) c.settle()])
          .timeout(timeout, onTimeout: () => const []);

  bool _remote = false;

  /// [apply] übernimmt Änderungen anderer Geräte. Deren Kopie lädt das Gerät
  /// hoch, von dem sie stammen; dieses hier springt nur ein.
  void remoteChange(void Function() apply) {
    _remote = true;
    try {
      apply();
    } finally {
      _remote = false;
    }
  }

  void _changed() {
    for (final c in _copies.values) {
      c.changed(remote: _remote);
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
    if (list.memo) share = share.withCheck(false);
    final key = await _key(share.code);
    final text = SharedList.encode(data, list, check: share.check);
    return (
      id: await key.listedId,
      rev: await key.rev(text),
      key: key,
      text: text,
      share: share,
    );
  }

  /// [applied]: Vermerke, die in [copy] schon stecken.
  Future<void> _put(SyncService sync, _Copy copy,
          [List<int> applied = const []]) async =>
      _call(sync, {
        'op': 'share-put',
        'id': base64Encode(copy.key.id),
        'rev': copy.rev,
        'box': await copy.key.seal(copy.text),
        'check': copy.share.check,
        'applied': applied,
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
typedef _Copy = ({
  String id,
  String rev,
  ShareKey key,
  String text,
  ListShare share
});

/// Vermerk eines Besuchers auf dem Server, noch verschlüsselt.
typedef _Check = ({int nr, String box, DateTime at});

/// Hält die Kopien der Listen eines Bereichs auf dem Server aktuell.
class _Copies {
  _Copies(this._shares, this._audience, this._sync) {
    _sync
      ..addListener(_syncChanged)
      ..onShareChecked = () {
        // Zufällig versetzt: Meist hat es das erste Gerät dann schon erledigt.
        _stale = true;
        _schedule(Duration(milliseconds: 200 + _random.nextInt(2000)));
      };
  }

  final Shares _shares;
  final Audience _audience;
  final SyncService _sync;

  /// Mehrere Änderungen kurz hintereinander zusammenfassen.
  static const _delay = Duration(seconds: 1);
  static final _random = Random();

  /// So lange kann eine Kopie auf dem Server liegen, deren [ListShare] dieses
  /// Gerät noch nicht erreicht hat.
  static const _orphanAfter = Duration(seconds: 10);
  static const _retryAfter = Duration(seconds: 60);

  /// Stand des Servers, nach ID; `null` = noch nicht gefragt.
  Map<String, ({String rev, bool check})>? _known;

  /// [_known] ist nicht mehr aktuell.
  bool _stale = false;

  /// Vermerke von Besuchern, die noch auf dem Server liegen, nach ID.
  final _checks = <String, List<_Check>>{};

  /// Fehler beim Hochladen, nach ID der Liste.
  final _problems = <String, String>{};

  /// Seit dem letzten Abgleich hat dieses Gerät selbst etwas geändert.
  bool _local = true;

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
  Future<void>? _job;
  bool _again = false;
  bool _disposed = false;

  /// Im Browser verbindet nur ein Tab, der kümmert sich auch hierum.
  bool get _online =>
      _sync.status == SyncStatus.online && _sync.account != null;

  /// [copy] liegt schon auf dem Server.
  void created(_Copy copy) {
    _known?[copy.id] = (rev: copy.rev, check: copy.share.check);
    _seen.add(copy.id);
  }

  void _syncChanged() {
    if (_online && _known != null) return;
    changed();
  }

  void changed({bool remote = false}) {
    if (!remote) _local = true;
    if (!_online) {
      // Bis zur nächsten Verbindung kann ein anderes Gerät etwas geändert haben.
      if ((_known?.isNotEmpty ?? false) || _sharing) _known = null;
      _timer?.cancel();
      _notBefore = null;
      return;
    }
    final wait = _notBefore?.difference(DateTime.now()) ?? Duration.zero;
    final delay = _local || _stale || _known == null
        ? _delay
        : Duration(milliseconds: 4000 + _random.nextInt(4000));
    _schedule(wait > delay ? wait : delay);
  }

  bool get _sharing => _own(_shares._state.data).isNotEmpty;

  Future<void> settle() async {
    await _job;
    if (_disposed || _running || !_online || !_sharing) return;
    _timer?.cancel();
    _stale = true;
    _start();
    await _job;
    // Im Hintergrund kann die App gleich danach enden: Erst soll die Änderung
    // auch bei den anderen Geräten sein.
    while (!_disposed && _online && await _sync.hasPending()) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  void _start() => _job = _run();

  void _schedule(Duration delay) {
    if (_running) {
      _again = true;
      return;
    }
    _timer?.cancel();
    if (!_disposed) _timer = Timer(delay, _start);
  }

  Future<void> _run() async {
    _running = true;
    _again = false;
    final local = _local;
    _local = false;
    Duration? next;
    try {
      next = await _reconcile(local);
      _notBefore = null;
    } catch (e) {
      debugPrint('Freigaben nicht abgeglichen: $e');
      _known = null;
      _local = _local || local;
      next = _retryAfter;
      _notBefore = DateTime.now().add(_retryAfter);
    } finally {
      _running = false;
    }
    if (_again) {
      changed(remote: true);
    } else if (next != null) {
      _schedule(next);
    }
  }

  /// Liefert, wann es ohne neue Änderung weitergehen soll.
  Future<Duration?> _reconcile(bool local) async {
    if (!_online) return null;
    final token = _sync.account!.token;
    if (token != _token) {
      _known = null;
      _seen.clear();
      _orphans.clear();
      _checks.clear();
      _token = token;
    }
    if (_known == null || _stale) {
      await _fetch();
    } else if (!local) {
      // Hat das andere Gerät seine Kopie schon hochgeladen?
      final known = _known!;
      final wanted = await _wanted();
      if (_checks.isNotEmpty ||
          known.length != wanted.length ||
          wanted.any((c) => known[c.id]?.rev != c.rev)) {
        await _fetch();
      }
    }
    final known = _known;
    // Inzwischen getrennt: Nach dem nächsten Verbinden geht es von vorn los.
    if (known == null) return null;
    await _applyChecks();
    final wanted = await _wanted();
    final ids = {for (final c in wanted) c.id};
    _seen.addAll(ids);
    for (final c in wanted) {
      if (!_online) continue;
      final old = known[c.id];
      final checks = _checks[c.id] ?? const [];
      // Ob Besucher abhaken dürfen, stellen nur Eltern um.
      final check = _shares.allowed || old == null ? c.share.check : old.check;
      final state = (rev: c.rev, check: check);
      // Was erst nach dem Zusammenstellen der Kopie kam, steckt nicht darin.
      final applied = [
        for (final k in checks)
          if (k.at.millisecondsSinceEpoch <= c.share.seen) k.nr,
      ];
      if (old == state && applied.isEmpty) continue;
      // Kinderkonten dürfen nur aktualisieren, was es schon gibt.
      if (!known.containsKey(c.id) && !_shares.allowed) continue;
      try {
        await _shares._put(_sync, c, applied);
        _checks.remove(c.id);
        _problems.remove(c.share.listId);
      } on AccountException catch (e) {
        // Zu groß oder voll: Die anderen Listen trotzdem abgleichen.
        if (e.code != SyncErrorCode.tooLarge &&
            e.code != SyncErrorCode.quotaExceeded) {
          rethrow;
        }
        debugPrint('Freigabe nicht aktualisiert: $e');
        _problems[c.share.listId] = e.code == SyncErrorCode.tooLarge
            ? 'Die Liste ist zu groß für einen Link.'
            : e.message;
        // Ein Verbot gilt trotzdem.
        if (old != null && old.check != check) {
          await _shares._call(
              _sync, {'op': 'share-check', 'id': c.id, 'check': check});
        }
      }
      known[c.id] = state;
    }
    final now = DateTime.now();
    _orphans.removeWhere((id, _) => ids.contains(id) || !known.containsKey(id));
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

  /// Überträgt die Vermerke der Besucher in die Listen.
  Future<void> _applyChecks() async {
    if (_checks.isEmpty) return;
    final state = _shares._state;
    final found = <({String listId, GuestCheck? check, DateTime at})>[];
    for (final s in _own(state.data)) {
      final key = await _shares._key(s.code);
      for (final c in _checks[await key.listedId] ?? const <_Check>[]) {
        if (c.at.millisecondsSinceEpoch <= s.seen) continue;
        found.add((listId: s.listId, check: await openCheck(key, c.box), at: c.at));
      }
    }
    if (_disposed || found.isEmpty) return;
    await state.applyGuestChecks(found);
  }

  List<ListShare> _own(AppData data) => [
        for (final s in data.table(Kind.share).values.cast<ListShare>())
          if (s.audience == _audience) s,
      ];

  /// Die Kopien, wie sie auf dem Server liegen sollen.
  Future<List<_Copy>> _wanted() async {
    final data = _shares._state.data;
    return [
      for (final s in _own(data))
        if (data.list(s.listId) case final list?)
          await _shares._copyOf(data, list, s),
    ];
  }

  Future<void> _fetch() async {
    _stale = false;
    final r = await _shares._call(_sync, {'op': 'shares'});
    final shares = (r['shares'] as List).cast<Map<String, dynamic>>();
    _known = {
      for (final s in shares)
        s['id'] as String: (rev: s['rev'] as String, check: s['check'] == true),
    };
    _checks.clear();
    for (final s in shares) {
      final checks = [
        for (final c in (s['checks'] as List).cast<Map<String, dynamic>>())
          (
            nr: c['nr'] as int,
            box: c['box'] as String,
            at: DateTime.fromMillisecondsSinceEpoch(c['at'] as int),
          ),
      ];
      if (checks.isNotEmpty) _checks[s['id'] as String] = checks;
    }
  }

  void dispose() {
    _disposed = true;
    _sync
      ..removeListener(_syncChanged)
      ..onShareChecked = null;
    _timer?.cancel();
  }
}
