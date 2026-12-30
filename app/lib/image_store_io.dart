import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'image_store.dart';

ImageStore openImageStore() => _FileStore();

class _FileStore implements ImageStore {
  late final Future<Directory> _dir = () async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/images').create(recursive: true);
  }();

  Future<File> _file(String name) async => File('${(await _dir).path}/$name');

  @override
  Future<String?> read(String file) async {
    final f = await _file(file);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(Map<String, String> contents) async {
    for (final MapEntry(:key, :value) in contents.entries) {
      // Erst fertig schreiben, dann umbenennen: Bricht es ab, fehlt das Bild,
      // statt beschädigt zu sein.
      final tmp = await _file('$key.tmp');
      await tmp.writeAsString(value, flush: true);
      await tmp.rename((await _file(key)).path);
    }
  }

  @override
  Future<Set<String>> files() async => {
        await for (final f in (await _dir).list()) f.uri.pathSegments.last,
      };

  @override
  Future<void> delete(Set<String> files) async {
    for (final name in files) {
      await (await _file(name)).delete();
    }
  }
}
