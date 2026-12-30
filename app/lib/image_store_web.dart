import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'image_store.dart';

ImageStore openImageStore() => _IndexedDbStore();

class _IndexedDbStore implements ImageStore {
  static const _table = 'images';

  Future<web.IDBDatabase>? _db;

  Future<web.IDBDatabase> _open() async {
    final opening = _db ??= () {
      final request = web.window.indexedDB.open('tarno-link-images', 1);
      request.onupgradeneeded = ((web.Event _) {
        (request.result as web.IDBDatabase).createObjectStore(_table);
      }).toJS;
      return _result<web.IDBDatabase>(request);
    }();
    try {
      final db = await opening;
      // Der Browser kann die Verbindung schließen, etwa im Hintergrund.
      db.onclose = ((web.Event _) => _db = null).toJS;
      return db;
    } catch (_) {
      _db = null;
      rethrow;
    }
  }

  Future<web.IDBTransaction> _begin(String mode) async {
    final db = await _open();
    try {
      return db.transaction(_table.toJS, mode);
    } catch (_) {
      // Geschlossen, ohne dass es gemeldet wurde: einmal neu öffnen.
      _db = null;
      return (await _open()).transaction(_table.toJS, mode);
    }
  }

  static Future<T> _result<T extends JSAny?>(web.IDBRequest request) {
    final done = Completer<T>();
    request.onsuccess =
        ((web.Event _) => done.complete(request.result as T)).toJS;
    request.onerror = ((web.Event _) => done.completeError(
        StateError('IndexedDB: ${request.error?.message}'))).toJS;
    return done.future;
  }

  /// Führt [action] in einer Transaktion aus und wartet, bis sie gespeichert
  /// ist.
  Future<void> _change(void Function(web.IDBObjectStore table) action) async {
    final tx = await _begin('readwrite');
    final done = Completer<void>();
    tx.oncomplete = ((web.Event _) => done.complete()).toJS;
    tx.onabort = ((web.Event _) => done.completeError(
        StateError('IndexedDB: ${tx.error?.message}'))).toJS;
    action(tx.objectStore(_table));
    await done.future;
  }

  Future<web.IDBObjectStore> _readable() async =>
      (await _begin('readonly')).objectStore(_table);

  @override
  Future<String?> read(String file) async =>
      (await _result<JSString?>((await _readable()).get(file.toJS)))?.toDart;

  @override
  Future<void> write(Map<String, String> contents) => _change((table) {
        contents.forEach((file, data) => table.put(data.toJS, file.toJS));
      });

  @override
  Future<Set<String>> files() async => {
        for (final k in (await _result<JSArray<JSString>>(
                (await _readable()).getAllKeys()))
            .toDart)
          k.toDart,
      };

  @override
  Future<void> delete(Set<String> files) => _change((table) {
        for (final f in files) {
          table.delete(f.toJS);
        }
      });
}
