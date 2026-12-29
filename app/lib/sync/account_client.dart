import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'sync_protocol.dart';
import 'sync_service.dart';

/// Fehler bei einem Kontobefehl, mit Text für die Anzeige.
class AccountException implements Exception {
  const AccountException(this.message, [this.code]);

  final String message;

  /// Siehe [SyncErrorCode].
  final int? code;

  @override
  String toString() => message;
}

/// Schickt Kontobefehle an den Server (Gegenstück: server/src/accounts.ts).
/// Jeder läuft über eine eigene, kurze Verbindung.
class AccountClient {
  const AccountClient(this.url, {this.serverKey, this.token});

  final String url;
  final String? serverKey;

  /// Sitzung, mit der sich die Verbindung vorher anmeldet.
  final String? token;

  static const _timeout = Duration(seconds: 15);
  static const _unreachable = AccountException(
      'Der Server ist nicht erreichbar. Bitte Adresse und Internetverbindung '
      'prüfen.');

  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    final requests = [
      if (token != null) {'op': 'session', 'token': token},
      request,
    ];
    WebSocketChannel? channel;
    StreamSubscription<dynamic>? sub;
    try {
      final ch = channel = WebSocketChannel.connect(SyncService.wsUri(url));
      await ch.ready.timeout(_timeout);
      final done = Completer<Map<String, dynamic>>();
      void fail(AccountException e) {
        if (!done.isCompleted) done.completeError(e);
      }

      final login = ServerLogin(serverKey);
      var open = requests.length;
      void send() {
        for (final r in requests) {
          ch.sink.add(encodeAccount(r));
        }
      }

      sub = ch.stream.listen(
        (msg) async {
          final ServerMessage m;
          try {
            m = decodeServerMessage(SyncService.frameBytes(msg));
          } on FormatException {
            return;
          }
          switch (m) {
            case AccountOkMessage(:final response):
              if (--open == 0 && !done.isCompleted) done.complete(response);
            case ErrorMessage(:final code, :final message):
              fail(AccountException(
                  SyncProblem.ofCode(code)?.text ?? message, code));
            default:
              try {
                final step = await login.handle(m, ch.sink.add);
                if (step == 0) {
                  send();
                } else if (step != null) {
                  fail(AccountException(SyncProblem.ofCode(step)!.text));
                }
              } catch (e) {
                debugPrint('Anmeldung am Server: $e');
                fail(_unreachable);
              }
          }
        },
        onDone: () => fail(_unreachable),
        onError: (Object _) => fail(_unreachable),
        cancelOnError: true,
      );
      final opening = login.opening;
      opening == null ? send() : ch.sink.add(opening);
      return await done.future.timeout(_timeout);
    } on AccountException {
      rethrow;
    } catch (e) {
      debugPrint('Kontobefehl fehlgeschlagen: $e');
      throw _unreachable;
    } finally {
      await sub?.cancel();
      unawaited(channel?.sink.close());
    }
  }
}
