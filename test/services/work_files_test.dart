import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/core/constants/path_constants.dart';
import 'package:psxvoice2mpq/services/work_files.dart';

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('work_'));
  tearDown(() => dir.delete(recursive: true));

  File file(String path, [String content = '']) => File(p.join(dir.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  File zip(String path, {Object? manifest}) {
    final full = p.join(dir.path, path);
    Directory(p.dirname(full)).createSync(recursive: true);
    final encoder = ZipFileEncoder()..create(full);
    if (manifest != null) {
      encoder.addArchiveFile(
        ArchiveFile.string('manifest.json', jsonEncode(manifest)),
      );
    }
    encoder.closeSync();
    return File(full);
  }

  test('deletes every intermediate file and keeps the models', () async {
    final results = file('cache/sr/flashsr-v1/a.wav');
    final work = file('tmp/${PathConstants.workDirPrefix}1/x.wav');
    final otherTemp = file('tmp/other/x');
    final model = file('models/flashsr-v1/unet.onnx');
    final partial = file('models/flashsr-v1/vocoder.onnx.part');
    final input = zip('out/sr_input.zip', manifest: {'modelId': 'a'});
    final output = zip('dl/sr_output (1).zip', manifest: {'modelId': 'b'});
    final unrelated = zip('dl/sr_output_mine.zip');
    final mpq = file('out/stream1.mpq');

    await clearWorkFiles(
      cacheDir: p.join(dir.path, 'cache'),
      modelsDir: p.join(dir.path, 'models'),
      tempDir: p.join(dir.path, 'tmp'),
      colabDirs: [p.join(dir.path, 'out'), p.join(dir.path, 'dl'), '/no/dir'],
    );

    for (final f in [results, work, partial, input, output]) {
      expect(f.existsSync(), isFalse, reason: f.path);
    }
    for (final f in [otherTemp, model, unrelated, mpq]) {
      expect(f.existsSync(), isTrue, reason: f.path);
    }
  });
}
