import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/constants/path_constants.dart';
import 'super_resolution/colab_exchange.dart';

/// Deletes everything a build leaves behind, so the next build starts over:
///
/// - [cacheDir]: super-resolution results of every engine, local or Colab.
/// - Build work directories left in [tempDir] by a build that failed.
/// - Partial model downloads (`*.part`) in [modelsDir]. Complete models are
///   kept: they are not intermediate results and are large to download.
/// - The Colab files in [colabDirs] (the output and Downloads folders):
///   `sr_input.zip` and `sr_output*.zip`, only when they hold a Colab
///   manifest, so other zips with such a name are left alone.
Future<void> clearWorkFiles({
  required String cacheDir,
  required String modelsDir,
  required String tempDir,
  required Iterable<String> colabDirs,
}) async {
  Future<void> delete(FileSystemEntity e) async {
    try {
      await e.delete(recursive: true);
    } on FileSystemException {
      // Already gone, or in use: the rest is still deleted.
    }
  }

  final cache = Directory(cacheDir);
  if (await cache.exists()) await delete(cache);

  final temp = Directory(tempDir);
  if (await temp.exists()) {
    await for (final e in temp.list()) {
      if (e is Directory &&
          p.basename(e.path).startsWith(PathConstants.workDirPrefix)) {
        await delete(e);
      }
    }
  }

  final models = Directory(modelsDir);
  if (await models.exists()) {
    await for (final e in models.list(recursive: true)) {
      if (e is File && e.path.endsWith('.part')) await delete(e);
    }
  }

  for (final dir in colabDirs) {
    final d = Directory(dir);
    if (!await d.exists()) continue;
    await for (final e in d.list()) {
      if (e is File && ColabExchange.isExchangeZip(e.path)) await delete(e);
    }
  }
}
