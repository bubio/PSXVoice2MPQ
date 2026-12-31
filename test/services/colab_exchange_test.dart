import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/services/super_resolution/colab_exchange.dart';
import 'package:psxvoice2mpq/services/super_resolution/wav_io.dart';

Uint8List _wav(double value, int rate) =>
    encodePcm16Mono(Float32List.fromList([value, -value]), rate);

void main() {
  late Directory dir;
  late ColabExchange exchange;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('colab_');
    exchange = ColabExchange(
      cacheDir: p.join(dir.path, 'cache'),
      modelId: 'test-model',
    );
  });
  tearDown(() => dir.delete(recursive: true));

  String write(String name, Uint8List bytes) {
    final path = p.join(dir.path, name);
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  Archive readZip(String path) =>
      ZipDecoder().decodeBytes(File(path).readAsBytesSync());

  test('export sends each uncached voice once, keyed by its hash', () async {
    final a = _wav(0.1, 11025);
    final cached = _wav(0.2, 11025);
    File(p.join(exchange.cacheDir, '${sha256.convert(cached)}.wav'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(_wav(0.2, 44100));
    final paths = [
      write('A1.WAV', a),
      write('A2.WAV', a), // same audio in another stream
      write('C.WAV', cached),
      write('HI.WAV', _wav(0.3, 44100)), // not an 11kHz input
    ];

    final zipPath = p.join(dir.path, 'in.zip');
    final count = await exchange.writeInput(
      paths,
      zipPath,
      appVersion: '1.2.3',
    );

    expect(count, 1);
    expect(
      ColabExchange.notebookUrl,
      'https://colab.research.google.com/github/bubio/PSXVoice2MPQ/blob/'
      '${ColabExchange.notebookRef}/colab/super_resolution.ipynb',
    );
    expect(ColabExchange.notebookRef, isNot('v1.2.3'));
    final zip = readZip(zipPath);
    final hash = sha256.convert(a).toString();
    expect(zip.findFile('wav/$hash.wav')!.content, a);
    final manifest = jsonDecode(
      utf8.decode(zip.findFile('manifest.json')!.content),
    );
    expect(manifest, {
      'appVersion': '1.2.3',
      'codeRef': ColabExchange.notebookRef,
      'modelId': 'test-model',
      'files': [
        {'name': 'A1.WAV', 'sha256': hash},
      ],
    });
  });

  String resultZip(String modelId, Map<String, Uint8List> wavs) {
    final archive = Archive()
      ..add(
        ArchiveFile.string('manifest.json', jsonEncode({'modelId': modelId})),
      );
    wavs.forEach((name, bytes) => archive.add(ArchiveFile.bytes(name, bytes)));
    return write('out.zip', ZipEncoder().encodeBytes(archive));
  }

  test('import puts 44.1kHz results into the cache', () async {
    final hash = 'a' * 64;
    final result = _wav(0.5, 44100);
    final zipPath = resultZip('test-model', {
      'wav/$hash.wav': result,
      'wav/${'b' * 64}.wav': _wav(0.5, 11025), // not enhanced
      'wav/notahash.wav': result,
    });

    expect(await exchange.importResult(zipPath), 1);
    expect(
      File(p.join(exchange.cacheDir, '$hash.wav')).readAsBytesSync(),
      result,
    );
    expect(Directory(exchange.cacheDir).listSync(), hasLength(1));
  });

  test('import rejects results for another model', () async {
    final zipPath = resultZip('other-model', {
      'wav/${'a' * 64}.wav': _wav(0.5, 44100),
    });

    await expectLater(exchange.importResult(zipPath), throwsFormatException);
    expect(Directory(exchange.cacheDir).existsSync(), isFalse);
  });

  test('export with nothing to send writes no zip', () async {
    final cached = _wav(0.2, 11025);
    File(p.join(exchange.cacheDir, '${sha256.convert(cached)}.wav'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(_wav(0.2, 44100));
    final zipPath = write('sr_input.zip', Uint8List(1)); // an earlier export

    final count = await exchange.writeInput(
      [write('C.WAV', cached)],
      zipPath,
      appVersion: '1',
    );
    expect(count, 0);
    expect(File(zipPath).existsSync(), isFalse);
  });

  test('inspectInput counts the exported voices already imported', () async {
    final a = _wav(0.1, 11025);
    final b = _wav(0.2, 11025);
    final zipPath = p.join(dir.path, 'sr_input.zip');
    await exchange.writeInput(
      [write('A.WAV', a), write('B.WAV', b)],
      zipPath,
      appVersion: '1',
    );
    expect(await exchange.inspectInput(p.join(dir.path, 'none.zip')), isNull);

    var status = (await exchange.inspectInput(zipPath))!;
    expect((status.total, status.imported, status.complete), (2, 0, false));

    File(p.join(exchange.cacheDir, '${sha256.convert(a)}.wav'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(_wav(0.1, 44100));
    status = (await exchange.inspectInput(zipPath))!;
    expect((status.total, status.imported, status.complete), (2, 1, false));
  });

  test('inspectInput ignores an export for another model', () async {
    final zipPath = p.join(dir.path, 'sr_input.zip');
    await ColabExchange(
      cacheDir: exchange.cacheDir,
      modelId: 'other-model',
    ).writeInput([write('A.WAV', _wav(0.1, 11025))], zipPath, appVersion: '1');
    expect(await exchange.inspectInput(zipPath), isNull);
  });

  test(
    'findOutput picks the newest result for this model after the export',
    () {
      final downloads = Directory(p.join(dir.path, 'dl'))..createSync();
      final export = DateTime(2026, 1, 1, 12);
      File touch(String name, DateTime time, {String model = 'test-model'}) {
        final path = p.join(downloads.path, name);
        final encoder = ZipFileEncoder()..create(path);
        encoder.addArchiveFile(
          ArchiveFile.string('manifest.json', jsonEncode({'modelId': model})),
        );
        encoder.closeSync();
        return File(path)..setLastModifiedSync(time);
      }

      touch('sr_output.zip', export.subtract(const Duration(hours: 1)));
      expect(exchange.findOutput([downloads.path], after: export), isNull);

      touch('sr_output (1).zip', export.add(const Duration(minutes: 30)));
      final newest = touch(
        'sr_output (2).zip',
        export.add(const Duration(hours: 1)),
      );
      // Newer, but for another model, or not a result at all.
      touch(
        'sr_output (3).zip',
        export.add(const Duration(hours: 2)),
        model: 'other-model',
      );
      touch('other.zip', export.add(const Duration(hours: 2)));
      File(p.join(downloads.path, 'sr_output (4).zip'))
        ..writeAsStringSync('broken')
        ..setLastModifiedSync(export.add(const Duration(hours: 3)));
      expect(
        exchange.findOutput([downloads.path, '/no/such/dir'], after: export),
        newest.path,
      );
    },
  );
}
