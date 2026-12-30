import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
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

/// Speicher ohne Platz.
class BrokenImages extends MemoryImages {
  @override
  Future<void> write(Map<String, String> contents) async =>
      throw StateError('voll');
}

/// Dateiauswahl, die immer [bytes] liefert.
class FakePicker extends FilePickerPlatform {
  FakePicker(this.bytes);
  final Uint8List bytes;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async =>
      [_PickedFile(bytes)];
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this._bytes);
  final Uint8List _bytes;

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
