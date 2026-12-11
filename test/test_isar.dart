import 'dart:convert';
import 'dart:io';

import 'package:isar_plus/isar_plus.dart';
import 'package:fiscora/core/sync/isar_database.dart';

/// Opens [IsarDatabase] on a fresh temporary directory for a test. Loads the
/// native Isar library shipped with isar_plus_flutter_libs for this platform.
Future<Directory> openTestIsar() async {
  await Isar.initialize(_isarLibraryPath());
  final dir = await Directory.systemTemp.createTemp('fiscora_isar_test');
  await IsarDatabase.init(directory: dir.path, name: 'test');
  return dir;
}

Future<void> closeTestIsar(Directory dir) async {
  await IsarDatabase.close();
  try {
    await dir.delete(recursive: true);
  } catch (_) {
    // Windows can hold the file briefly after close; the temp dir is disposable.
  }
}

String _isarLibraryPath() {
  final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
  final pkg = (config['packages'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((p) => p['name'] == 'isar_plus_flutter_libs');
  var root = Uri.parse(pkg['rootUri'] as String);
  if (!root.isAbsolute) root = Directory.current.uri.resolve('.dart_tool/').resolveUri(root);
  final dir = root.toFilePath();
  if (Platform.isWindows) return '$dir/windows/isar.dll';
  if (Platform.isMacOS) return '$dir/macos/libisar.dylib';
  return '$dir/linux/libisar.so';
}
