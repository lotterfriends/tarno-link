import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'app_state.dart';
import 'models.dart';
import 'passkeys.dart';
import 'permissions.dart';
import 'sync/account_client.dart';
import 'sync/sync_crypto.dart';
import 'sync/sync_records.dart';
import 'sync/sync_service.dart';

const minPasswordLength = 10;

/// Server, an dem sich jemand anmeldet.
typedef ServerAccess = ({String url, String? key});

/// Mitglied, wie es der Server kennt.
typedef ServerMember = ({String id, String user, Role role});

/// Zugang für Home Assistant. [parents]: auch Listen nur für Eltern, [creator]:
/// Konto, das ihn eingerichtet hat.
typedef DeviceAccess = ({
  String id,
  bool parents,
  String creator,
  DateTime createdAt
});

/// Zweiter Faktor und Passkeys des eigenen Kontos.
typedef Security = ({
  bool totp,
  int recovery,
  List<({String id, String name, DateTime createdAt})> passkeys,
});

/// Einladung zum Weitergeben: im Browser ein Link, der die Webapp gleich mit
/// dem Code öffnet. Der Code steht hinter dem `#` und wird deshalb nie an den
/// Server übertragen.
String inviteLink(String url, String code) =>
    webLink(url, '$_inviteFragment${SyncCrypto.formatCode(code)}');

/// Adresse der Webapp, die der Server [url] ausliefert, mit [fragment] hinter
/// dem `#`.
String webLink(String url, String fragment) {
  final u = SyncService.wsUri(url);
  return Uri(
    scheme: u.scheme == 'ws' ? 'http' : 'https',
    host: u.host,
    port: u.hasPort ? u.port : null,
    path: u.path.substring(0, u.path.length - 'sync'.length),
    fragment: fragment,
  ).toString();
}

const _inviteFragment = 'einladung=';

/// Was Home Assistant zum Verbinden braucht, als ein Text zum Kopieren. Dort
/// liest ihn `custom_components/tarno_link/link.py`.
String accessLink(String url, String code, {String? serverKey}) => webLink(
    url,
    'zugang=${SyncCrypto.formatCode(code)}'
    '${serverKey == null ? '' : '&server=${ServerKey.format(serverKey)}'}');

/// Liest einen Einladungslink oder nur den Code; `null` = ungültig.
({String? url, String code})? parseInvite(String text) {
  final s = text.trim();
  final at = s.indexOf('#$_inviteFragment');
  if (at < 0) {
    final code = SyncCrypto.normalizeCode(s);
    return code == null ? null : (url: null, code: code);
  }
  final code =
      SyncCrypto.normalizeCode(s.substring(at + 1 + _inviteFragment.length));
  return code == null ? null : (url: s.substring(0, at), code: code);
}

/// Fragt, ob Listen, die das neue Konto nicht sehen darf, von diesem Gerät
/// entfernt werden dürfen.
typedef ConfirmDiscard = Future<bool> Function();

/// `null`, wenn [user] als Benutzername taugt (siehe server/src/accounts.ts).
String? userError(String user) =>
    RegExp(r'^[a-z0-9._@+-]{3,64}$').hasMatch(user)
        ? null
        : 'Mindestens 3 Zeichen: Buchstaben ohne Umlaute, Ziffern, . _ - + @';

/// Konto dieses Geräts: gründen, beitreten, anmelden, verwalten.
///
/// Alle Methoden werfen [AccountException] mit einem Text für die Anzeige.
class Accounts {
  Accounts(this._state);

  final AppState _state;

  SyncService get _sync => _state.sync;

  AccountClient get _client => AccountClient(_sync.url!,
      serverKey: _sync.serverKey, token: _sync.account!.token);

  static SyncAccount _account(Map<String, dynamic> r, String user) =>
      SyncAccount(
        id: r['id'] as String,
        user: user,
        token: r['token'] as String,
        since: DateTime.now().millisecondsSinceEpoch,
        role: Role.of(r['role']),
      );

  /// Neues Konto. Mit [invite] tritt es der Familie bei, sonst gründet es
  /// eine; die Daten dieses Geräts kommen in beiden Fällen dazu.
  Future<void> register({
    required ServerAccess server,
    required String user,
    required String password,
    required String name,
    String? invite,
    ConfirmDiscard? confirmDiscard,
  }) async {
    final client = AccountClient(server.url, serverKey: server.key);
    final key = await SecretBoxKey.ofPassword(user, password);
    String code;
    String? inviteId;
    String? childId;
    var role = Role.parent;
    if (invite == null) {
      // Ein Sync von vor den Konten wird übernommen.
      code = _sync.code ?? SyncCrypto.generateCode();
    } else {
      final inviteKey = await SecretBoxKey.ofInvite(invite);
      inviteId = base64Encode(inviteKey.public);
      final r = await client.call({'op': 'invitation', 'invite': inviteId});
      role = Role.of(r['role']);
      final content = jsonDecode(await _open(inviteKey, r['box'] as String))
          as Map<String, dynamic>;
      code = content['code'] as String;
      childId = content['child'] as String?;
    }
    // Ein neues Konto ist nie das bisherige, auch bei derselben Person.
    await _checkDiscard(confirmDiscard,
        role: role, sameFamily: invite == null || _sync.code == code);
    final crypto = await SyncCrypto.fromCode(code);
    final account = _account(
        await client.call({
          'op': 'register',
          'user': user,
          'auth': base64Encode(key.public),
          'vault': base64Encode(crypto.vaultId),
          'box': await key.seal(code),
          'invite': ?inviteId,
        }),
        user);
    final accent = _state.localAccent;
    await _enter(server, code, account, founding: invite == null);
    await _state.put(Member(
        id: account.id,
        sort: newSort(),
        name: name,
        accent: accent,
        childId: childId,
        childRole: account.role == Role.child));
  }

  Future<void> login({
    required ServerAccess server,
    required String user,
    required String password,
    String? totp,
    ConfirmDiscard? confirmDiscard,
  }) async {
    final key = await SecretBoxKey.ofPassword(user, password);
    final r = await AccountClient(server.url, serverKey: server.key).call({
      'op': 'login',
      'user': user,
      'auth': base64Encode(key.public),
      'code': ?totp,
    });
    final code = await _open(key, r['box'] as String);
    final account = _account(r, user);
    await _checkDiscard(confirmDiscard,
        accountId: account.id,
        role: account.role,
        sameFamily: _sync.code == code);
    // Es gilt die Farbe des Kontos, nicht die dieses Geräts.
    await _state.dropLocalAccent();
    await _enter(server, code, account);
  }

  Future<void> loginWithPasskey(ServerAccess server,
      {ConfirmDiscard? confirmDiscard}) async {
    final client = AccountClient(server.url, serverKey: server.key);
    final p =
        await usePasskey(await client.call({'op': 'passkey-login-options'}));
    final r =
        await client.call({'op': 'passkey-login', 'response': p.response});
    final key = await SecretBoxKey.ofPasskey(p.secret);
    final code = await _open(key, r['box'] as String);
    final account = _account(r, r['user'] as String);
    await _checkDiscard(confirmDiscard,
        accountId: account.id,
        role: account.role,
        sameFamily: _sync.code == code);
    // Es gilt die Farbe des Kontos, nicht die dieses Geräts.
    await _state.dropLocalAccent();
    await _enter(server, code, account);
  }

  /// Bricht ab, wenn die Anmeldung als [accountId] (`null` = neu) Listen
  /// verlieren würde, die es nicht sehen darf, und [confirm] das nicht erlaubt.
  Future<void> _checkDiscard(ConfirmDiscard? confirm,
      {String? accountId, required Role role, required bool sameFamily}) async {
    if (confirm == null ||
        !await _state.wouldDiscard(accountId,
            keepsParents: role == Role.parent && sameFamily)) {
      return;
    }
    if (!await confirm()) {
      throw const AccountException('Anmeldung abgebrochen, auf diesem Gerät '
          'hat sich nichts geändert.');
    }
  }

  static Future<String> _open(SecretBoxKey key, String box) async {
    try {
      return await key.open(box);
    } catch (e) {
      debugPrint('Schlüssel der Familie nicht lesbar: $e');
      throw const AccountException(
          'Der Schlüssel der Familie lässt sich nicht öffnen.');
    }
  }

  Future<void> _enter(
      ServerAccess server, String code, SyncAccount account,
      {bool founding = false}) async {
    if (_sync.code == code && _sync.url == server.url) {
      return _setAccess(account, server.key);
    }
    // Angemeldet bei einer anderen Familie: deren Daten nicht vermischen.
    if (_sync.enabled && _sync.code != code) await _state.clear();
    // Ohne Anmeldung können hier noch Elternlisten einer gelöschten Familie
    // liegen. Nur wer selbst eine neue gründet, nimmt sie mit.
    if (account.role == Role.child || !(founding || _sync.code == code)) {
      await _state.clearParents();
    }
    await _state.claimPersonal(account.id);
    // Sonst schaltete, wer mit eigenen Daten dazukommt, der Familie etwas ab.
    // Ebenso gelten die Level der Familie, nicht die eigenen.
    const settings = [Kind.module, Kind.choreLevels];
    if (!founding &&
        _sync.code != code &&
        settings.any((k) => _state.data.table(k).isNotEmpty)) {
      await _state.update((d) {
        for (final k in settings) {
          d.table(k).clear();
        }
      });
    }
    // Unter der neuen Adresse öffnen sich die Bereiche neu, die Listen
    // bleiben solange auf dem Gerät.
    for (final area in _state.areas) {
      await area.sync.disable();
    }
    await _sync.enable(
        url: server.url,
        code: code,
        join: true,
        serverKey: server.key,
        account: account);
  }

  Future<void> _setAccess(SyncAccount account, String? serverKey) async {
    if (account.role == Role.child && account.id != _sync.account?.id) {
      await _state.clearParents();
    }
    await _sync.setAccess(account, serverKey);
    // Erst jetzt: Ein gerade noch laufendes [openArea] für das vorige
    // Konto merkt so, dass es zu spät kommt.
    await _state.claimPersonal(account.id);
    for (final area in _state.areas) {
      await area.sync.setAccess(account, serverKey);
    }
  }

  /// Fragt den Server nach der Rolle dieses Kontos und übernimmt sie.
  Future<Role?> refreshRole() async {
    final token = _sync.account!.token;
    final r = await AccountClient(_sync.url!, serverKey: _sync.serverKey)
        .call({'op': 'session', 'token': token});
    // Inzwischen anders angemeldet?
    if (_sync.account?.token != token) return null;
    final role = Role.of(r['role']);
    await _sync.setRole(role);
    return role;
  }

  /// Sync-Code des Bereichs [audience], den der Server nur berechtigten Konten
  /// gibt. Gibt es den Bereich noch nicht, entsteht er dabei.
  Future<String> _areaCode(String family, Audience audience) async {
    final key = await SecretBoxKey.ofFamily(family, audience.name);
    // Gilt nur, wenn das Konto noch keinen hat.
    final offer = SyncCrypto.generateCode();
    final r = await _client.call({
      'op': audience.name,
      'vault': base64Encode((await SyncCrypto.fromCode(offer)).vaultId),
      'box': await key.seal(offer),
    });
    return _open(key, r['box'] as String);
  }

  /// Schaltet den Abgleich von [area] ein.
  Future<void> openArea(PrivateArea area) async {
    final account = _sync.account!;
    final family = _sync.code!;
    final url = _sync.url!;
    final serverKey = _sync.serverKey;
    final code = await _areaCode(family, area.audience);
    // Inzwischen abgemeldet oder anders angemeldet?
    bool current() =>
        _sync.account?.token == account.token &&
        _sync.code == family &&
        _state.canUse(area.audience);
    if (!current()) return;
    await area.sync.enable(
        url: url,
        code: code,
        join: true,
        serverKey: serverKey,
        account: account);
    if (!current()) await area.sync.disable();
  }

  /// Meldet ab und entfernt die Daten von diesem Gerät.
  Future<void> logout() async {
    try {
      await _client.call({'op': 'logout', 'token': _sync.account!.token});
    } on AccountException catch (e) {
      // Ohne Netz bleibt die Sitzung auf dem Server übrig, kennt aber
      // niemand mehr.
      debugPrint('Abmelden am Server: $e');
    }
    await _state.clear();
  }

  Future<void> changePassword(String current, String next) async {
    final old = _sync.account!;
    final oldKey = await SecretBoxKey.ofPassword(old.user, current);
    final newKey = await SecretBoxKey.ofPassword(old.user, next);
    final r = await _client.call({
      'op': 'password',
      'auth': base64Encode(oldKey.public),
      'newAuth': base64Encode(newKey.public),
      'box': await newKey.seal(_sync.code!),
    });
    await _setAccess(_account(r, old.user), _sync.serverKey);
  }

  Future<List<ServerMember>> members() async {
    // Vor der Anfrage merken: Wer erst danach dazukommt, fehlt in der Antwort.
    final known = _state.data.members.map((m) => m.id).toSet();
    final r = await _client.call({'op': 'members'});
    final members = <ServerMember>[
      for (final m in (r['members'] as List).cast<Map<String, dynamic>>())
        (
          id: m['id'] as String,
          user: m['user'] as String,
          role: Role.of(m['role']),
        ),
    ];
    if (_state.can(Permission.manageFamily)) {
      await _adopt(known, {for (final m in members) m.id: m.role});
    }
    return members;
  }

  /// Überträgt Rollen und entfernte Konten in die [Member] mit den IDs
  /// [known], damit alle Geräte wissen, wer Elternteil ist.
  Future<void> _adopt(Set<String> known, Map<String, Role> roles) async {
    Iterable<Member> changed(AppData d) => [
          for (final m in d.members)
            if (known.contains(m.id))
              m.copyWith(
                  childRole: roles.containsKey(m.id)
                      ? roles[m.id] == Role.child
                      : null,
                  removed: !roles.containsKey(m.id)),
        ].where((m) {
          final old = d.member(m.id)!;
          return old.childRole != m.childRole || old.removed != m.removed;
        });
    if (changed(_state.data).isEmpty) return;
    await _state.update((d) => changed(d).forEach(d.put));
  }

  /// Einladungslink, sieben Tage und für eine Person gültig. Das Konto gehört
  /// dann zum Kind [childId].
  Future<String> invite(Role role, {String? childId}) async {
    final code = SyncCrypto.generateCode();
    final key = await SecretBoxKey.ofInvite(code);
    await _client.call({
      'op': 'invite',
      'invite': base64Encode(key.public),
      'role': role.name,
      'box': await key.seal(
          jsonEncode({'code': _sync.code!, 'child': ?childId})),
    });
    return inviteLink(_sync.url!, code);
  }

  Future<List<DeviceAccess>> accesses() async {
    final r = await _client.call({'op': 'accesses'});
    return [
      for (final a in (r['accesses'] as List).cast<Map<String, dynamic>>())
        (
          id: a['id'] as String,
          parents: a['parents'] as bool,
          creator: a['creator'] as String,
          createdAt: DateTime.fromMillisecondsSinceEpoch(a['createdAt'] as int),
        ),
    ];
  }

  /// Neuer Zugang für Home Assistant, als Link zum Einfügen dort. Er gilt, bis
  /// ihn jemand mit [removeAccess] zurückzieht.
  Future<String> addAccess({required bool parents}) async {
    final family = _sync.code!;
    final url = _sync.url!;
    final serverKey = _sync.serverKey;
    final code = SyncCrypto.generateCode();
    final key = await SecretBoxKey.ofAccess(code);
    final parentsCode =
        parents ? await _areaCode(family, Audience.parents) : null;
    await _client.call({
      'op': 'access-add',
      'access': base64Encode(key.public),
      'parents': parents,
      'box': await key
          .seal(jsonEncode({'code': family, 'parents': ?parentsCode})),
    });
    return accessLink(url, code, serverKey: serverKey);
  }

  Future<void> removeAccess(String id) =>
      _client.call({'op': 'access-remove', 'id': id});

  /// Entfernt ein Konto. Ist es das eigene, verschwinden auch die Daten von
  /// diesem Gerät.
  Future<void> remove(String id) async {
    // Vorher merken: Der Server trennt das eigene Konto, bevor er antwortet.
    final self = id == _sync.account?.id;
    await _client.call({'op': 'remove', 'id': id});
    if (self) await _state.clear();
  }

  Future<void> setRole(String id, Role role) =>
      _client.call({'op': 'role', 'id': id, 'role': role.name});

  Future<Security> security() async {
    final r = await _client.call({'op': 'security'});
    return (
      totp: r['totp'] as bool,
      recovery: r['recovery'] as int,
      passkeys: [
        for (final k in (r['passkeys'] as List).cast<Map<String, dynamic>>())
          (
            id: k['id'] as String,
            name: k['name'] as String,
            createdAt:
                DateTime.fromMillisecondsSinceEpoch(k['createdAt'] as int),
          ),
      ],
    );
  }

  Future<String> _auth(String password) async => base64Encode(
      (await SecretBoxKey.ofPassword(_sync.account!.user, password)).public);

  /// Schaltet TOTP mit dem Schlüssel [secret] ein; [code] beweist, dass die
  /// Authenticator-App ihn hat. Liefert die Ersatzcodes.
  Future<List<String>> enableTotp(
      String password, List<int> secret, String code) async {
    final r = await _client.call({
      'op': 'totp-enable',
      'auth': await _auth(password),
      'secret': base64Encode(secret),
      'code': code,
    });
    return (r['recovery'] as List).cast<String>();
  }

  Future<void> disableTotp(String password) async =>
      _client.call({'op': 'totp-disable', 'auth': await _auth(password)});

  Future<void> addPasskey(String password, String name) async {
    // Zuerst das Passwort ableiten: Danach muss es schnell gehen, der Browser
    // verlangt einen Klick kurz vor dem Anlegen.
    final auth = await _auth(password);
    final p = await createPasskey(await _client.call({'op': 'passkey-options'}));
    final key = await SecretBoxKey.ofPasskey(p.secret);
    await _client.call({
      'op': 'passkey-add',
      'auth': auth,
      'name': name,
      'response': p.response,
      'box': await key.seal(_sync.code!),
    });
  }

  Future<void> removePasskey(String id) =>
      _client.call({'op': 'passkey-remove', 'id': id});
}
