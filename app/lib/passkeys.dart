import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'passkeys_io.dart'
    if (dart.library.js_interop) 'passkeys_web.dart' as platform;
import 'sync/account_client.dart';

/// Passkeys über den Browser bzw. den Credential Manager von Android.
///
/// Die Erweiterung PRF liefert zu jedem Passkey einen geheimen Wert, der nur
/// auf dem Gerät entsteht. Mit ihm ist der Sync-Code der Familie verschlüsselt;
/// der Server prüft den Passkey, kann die Daten aber weiter nicht lesen.
typedef PasskeyResult = ({Map<String, dynamic> response, List<int> secret});

bool get passkeysSupported => platform.passkeysSupported;

const _noSecret = AccountException(
    'Dieser Passkey kann die Daten der Familie nicht entschlüsseln. Bitte '
    'einen anderen Passwortmanager oder ein anderes Gerät verwenden.');

/// Die Person hat abgebrochen; dafür braucht es keine Meldung.
class PasskeyCancelled implements Exception {
  const PasskeyCancelled();
}

Future<Map<String, dynamic>> _withPrf(Map<String, dynamic> options) async {
  final salt = await Sha256().hash(utf8.encode('tarno-link-passkey-v1'));
  return {
    ...options,
    'extensions': {
      ...?options['extensions'] as Map<String, dynamic>?,
      'prf': {
        'eval': {'first': _b64(salt.bytes)}
      },
    },
  };
}

String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

List<int>? _secretOf(Map<String, dynamic> response) {
  final prf = (response['clientExtensionResults'] as Map?)?['prf'] as Map?;
  final first = (prf?['results'] as Map?)?['first'];
  return first is String ? base64Url.decode(base64Url.normalize(first)) : null;
}

/// Den geheimen Wert bekommt der Server nicht zu sehen.
Map<String, dynamic> _strip(Map<String, dynamic> response) =>
    {...response, 'clientExtensionResults': <String, dynamic>{}};

Future<Map<String, dynamic>> _run(
    Future<String> Function(String json) action,
    Map<String, dynamic> options) async {
  try {
    return jsonDecode(await action(jsonEncode(await _withPrf(options))))
        as Map<String, dynamic>;
  } on PasskeyCancelled {
    rethrow;
  } catch (e) {
    debugPrint('Passkey: $e');
    throw const AccountException('Der Passkey ließ sich nicht verwenden. '
        'Die Seite muss über HTTPS laufen, und das Gerät braucht eine '
        'Bildschirmsperre.');
  }
}

Future<PasskeyResult> createPasskey(Map<String, dynamic> options) async {
  final created = await _run(platform.create, options);
  var secret = _secretOf(created);
  if (secret == null) {
    // Viele Geräte liefern den Wert erst bei der ersten Verwendung.
    final rnd = Random.secure();
    secret = _secretOf(await _run(platform.get, {
      'challenge': _b64(List.generate(32, (_) => rnd.nextInt(256))),
      'rpId': (options['rp'] as Map)['id'],
      'allowCredentials': [
        {'type': 'public-key', 'id': created['id']}
      ],
      'userVerification': 'required',
    }));
  }
  if (secret == null) throw _noSecret;
  return (response: _strip(created), secret: secret);
}

Future<PasskeyResult> usePasskey(Map<String, dynamic> options) async {
  final r = await _run(platform.get, options);
  final secret = _secretOf(r);
  if (secret == null) throw _noSecret;
  return (response: _strip(r), secret: secret);
}
