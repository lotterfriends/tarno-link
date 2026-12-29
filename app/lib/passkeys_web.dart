import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'passkeys.dart';

/// Nur in sicheren Kontexten (HTTPS, localhost) vorhanden.
bool get passkeysSupported => globalContext.has('PublicKeyCredential');

Uint8List _bytes(Object? b64) =>
    base64Url.decode(base64Url.normalize(b64! as String));

String _text(ByteBuffer b) =>
    base64Url.encode(b.asUint8List()).replaceAll('=', '');

/// Binärfelder aus dem JSON des Servers umwandeln.
JSObject _options(Map<String, dynamic> j) {
  final salt = _bytes(j['extensions']['prf']['eval']['first']);
  final o = <String, dynamic>{
    ...j,
    'challenge': _bytes(j['challenge']),
    'extensions': {
      ...j['extensions'] as Map,
      'prf': {
        'eval': {'first': salt}
      },
    },
    if (j['user'] case final Map<String, dynamic> user)
      'user': {...user, 'id': _bytes(user['id'])},
    for (final list in ['excludeCredentials', 'allowCredentials'])
      if (j[list] case final List<dynamic> keys)
        list: [
          for (final k in keys.cast<Map<String, dynamic>>())
            {...k, 'id': _bytes(k['id'])},
        ],
  };
  return o.jsify()! as JSObject;
}

Future<String> create(String options) => _run(() => web
    .window.navigator.credentials
    .create(web.CredentialCreationOptions(
        publicKey: _options(jsonDecode(options) as Map<String, dynamic>)
            as web.PublicKeyCredentialCreationOptions))
    .toDart);

Future<String> get(String options) => _run(() => web
    .window.navigator.credentials
    .get(web.CredentialRequestOptions(
        publicKey: _options(jsonDecode(options) as Map<String, dynamic>)
            as web.PublicKeyCredentialRequestOptions))
    .toDart);

Future<String> _run(Future<web.Credential?> Function() action) async {
  final web.PublicKeyCredential c;
  try {
    c = (await action())! as web.PublicKeyCredential;
  } catch (e) {
    // Abgebrochen oder Zeit abgelaufen.
    if (e.toString().contains('NotAllowedError')) {
      throw const PasskeyCancelled();
    }
    rethrow;
  }
  final r = c.response as JSObject;
  String? field(String name) {
    final v = r[name];
    return v.isA<JSArrayBuffer>() ? _text((v! as JSArrayBuffer).toDart) : null;
  }

  final prf = (c.getClientExtensionResults() as JSObject)['prf'] as JSObject?;
  final first = (prf?['results'] as JSObject?)?['first'];
  return jsonEncode({
    'id': c.id,
    'rawId': c.id,
    'type': 'public-key',
    'response': {
      for (final name in [
        'clientDataJSON',
        'attestationObject',
        'authenticatorData',
        'signature',
        'userHandle',
      ])
        name: ?field(name),
    },
    'clientExtensionResults': {
      if (first != null)
        'prf': {
          'results': {'first': _text((first as JSArrayBuffer).toDart)}
        },
    },
  });
}
