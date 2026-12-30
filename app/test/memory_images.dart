import 'package:tarno_link/image_store.dart';

/// Bildspeicher für Tests.
class MemoryImages implements ImageStore {
  final contents = <String, String>{};

  @override
  Future<String?> read(String file) async => contents[file];

  @override
  Future<void> write(Map<String, String> contents) async =>
      this.contents.addAll(contents);

  @override
  Future<Set<String>> files() async => contents.keys.toSet();

  @override
  Future<void> delete(Set<String> files) async =>
      files.forEach(contents.remove);
}
