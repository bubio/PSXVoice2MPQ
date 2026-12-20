import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'wav_io.dart';

/// Moves voice files to and from the Google Colab notebook
/// (colab/super_resolution.ipynb) as zip files.
///
/// Both zips hold `manifest.json` and `wav/<sha256>.wav`, where the hash is
/// that of the original 11025Hz input file, i.e. the super-resolution cache
/// key. Identical voices in several streams are sent once.
class ColabExchange {
  static const inputZipName = 'sr_input.zip';

  /// Git ref of the notebook and of the code it downloads: the release tag
  /// `v<appVersion>`.
  ///
  /// `--dart-define=COLAB_NOTEBOOK_REF=<branch>` uses another revision, for
  /// trying a notebook before it is released (development builds have no
  /// tag yet).
  static String codeRef(String appVersion) {
    const ref = String.fromEnvironment('COLAB_NOTEBOOK_REF');
    return ref.isEmpty ? 'v$appVersion' : ref;
  }

  /// Notebook for this app version, opened in Colab straight from GitHub.
  static String notebookUrl(String appVersion) =>
      'https://colab.research.google.com/github/bubio/PSXVoice2MPQ/blob/'
      '${codeRef(appVersion)}/colab/super_resolution.ipynb';

  static final _entryName = RegExp(r'^wav/([0-9a-f]{64})\.wav$');

  final String cacheDir;
  final String modelId;

  ColabExchange({required this.cacheDir, required this.modelId});

  /// Writes the 11025Hz WAV files in [wavPaths] that are not cached yet to
  /// [zipPath]. Returns the number of files written.
  ///
  /// With nothing to send, no zip is written and an earlier one is deleted.
  Future<int> writeInput(
    List<String> wavPaths,
    String zipPath, {
    required String appVersion,
    String? assetsPath,
  }) async {
    final files = <String, (String, Uint8List)>{}; // sha256 -> (name, data)
    for (final path in wavPaths) {
      final bytes = await File(path).readAsBytes();
      final audio = decodePcm16Mono(bytes);
      if (audio == null || audio.sampleRate != 11025) continue;
      final hash = sha256.convert(bytes).toString();
      if (files.containsKey(hash) ||
          File(p.join(cacheDir, '$hash.wav')).existsSync()) {
        continue;
      }
      files[hash] = (p.basename(path), bytes);
    }

    final zip = File(zipPath);
    if (files.isEmpty) {
      if (await zip.exists()) await zip.delete();
      return 0;
    }
    final encoder = ZipFileEncoder()
      ..create(zipPath, level: ZipFileEncoder.store);
    try {
      for (final MapEntry(key: hash, value: (_, bytes)) in files.entries) {
        encoder.addArchiveFile(ArchiveFile.bytes('wav/$hash.wav', bytes));
      }
      encoder.addArchiveFile(
        ArchiveFile.string(
          'manifest.json',
          jsonEncode({
            'appVersion': appVersion,
            'codeRef': codeRef(appVersion),
            'modelId': modelId,
            if (assetsPath != null) 'sourceId': _sourceId(assetsPath),
            'files': [
              for (final MapEntry(key: hash, value: (name, _)) in files.entries)
                {'name': name, 'sha256': hash},
            ],
          }),
        ),
      );
    } finally {
      await encoder.close();
    }
    return files.length;
  }

  /// Reads the `sr_input.zip` at [zipPath] and counts how many of its voices
  /// are in the cache. Returns null if there is no readable zip, or if it was
  /// exported for another model or source folder. Older zips have no source
  /// ID and can still be resumed.
  Future<ColabInputStatus?> inspectInput(
    String zipPath, {
    String? assetsPath,
  }) async {
    final file = File(zipPath);
    if (!await file.exists()) return null;
    final json = _readManifest(zipPath);
    if (json == null || json['modelId'] != modelId) return null;
    if (assetsPath != null &&
        json['sourceId'] != null &&
        json['sourceId'] != _sourceId(assetsPath)) {
      return null;
    }
    try {
      final hashes = [
        for (final f in json['files'] as List) (f as Map)['sha256'] as String,
      ];
      return ColabInputStatus(
        path: zipPath,
        modified: await file.lastModified(),
        total: hashes.length,
        imported: hashes
            .where((h) => File(p.join(cacheDir, '$h.wav')).existsSync())
            .length,
      );
    } on Object {
      return null;
    }
  }

  // Identify the selected source folder without including its path in the zip.
  static String _sourceId(String assetsPath) => sha256
      .convert(utf8.encode(p.normalize(p.absolute(assetsPath))))
      .toString();

  /// Whether [path] is an `sr_input.zip` or `sr_output*.zip` written by the
  /// app or the notebook, for any model.
  static bool isExchangeZip(String path) {
    final name = p.basename(path);
    if (name != inputZipName && !_outputZipName.hasMatch(name)) return false;
    return _readManifest(path)?['modelId'] is String;
  }

  /// The `manifest.json` of the zip at [zipPath], or null if unreadable.
  static Map<Object?, Object?>? _readManifest(String zipPath) {
    InputFileStream? input;
    try {
      input = InputFileStream(zipPath);
      final manifest = ZipDecoder()
          .decodeStream(input)
          .findFile('manifest.json');
      if (manifest == null) return null;
      return jsonDecode(utf8.decode(manifest.content)) as Map;
    } on Object {
      return null;
    } finally {
      input?.closeSync();
    }
  }

  static final _outputZipName = RegExp(r'^sr_output.*\.zip$');

  /// Finds the newest `sr_output*.zip` (browsers may add " (1)") in [dirs]
  /// modified after [after] that holds results for this model. Returns its
  /// path, or null.
  String? findOutput(Iterable<String> dirs, {DateTime? after}) {
    File? newest;
    DateTime? newestTime;
    for (final dir in dirs) {
      final d = Directory(dir);
      if (!d.existsSync()) continue;
      try {
        for (final f in d.listSync().whereType<File>()) {
          if (!_outputZipName.hasMatch(p.basename(f.path))) continue;
          final stat = f.statSync();
          if (stat.type != FileSystemEntityType.file) continue;
          final time = stat.modified;
          if (after != null && !time.isAfter(after)) continue;
          if (newestTime != null && !time.isAfter(newestTime)) continue;
          if (_readManifest(f.path)?['modelId'] != modelId) continue;
          newest = f;
          newestTime = time;
        }
      } on FileSystemException {
        // The result can still be picked manually if a folder is inaccessible.
        continue;
      }
    }
    return newest?.path;
  }

  /// The user's Downloads folder, where the notebook's result usually lands.
  static String? downloadsDir() {
    final home = Platform.isWindows
        ? Platform.environment['USERPROFILE']
        : Platform.environment['HOME'];
    return home == null ? null : p.join(home, 'Downloads');
  }

  /// Copies the 44.1kHz results in the notebook's output zip into the cache.
  /// Returns the number of files imported.
  ///
  /// Throws [FormatException] if the zip is not a result for this model.
  Future<int> importResult(String zipPath) async {
    final input = InputFileStream(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final manifest = archive.findFile('manifest.json');
      if (manifest == null) {
        throw const FormatException('manifest.json not found');
      }
      final id = (jsonDecode(utf8.decode(manifest.content)) as Map)['modelId'];
      if (id != modelId) {
        throw FormatException('Model "$id" does not match "$modelId"');
      }

      await Directory(cacheDir).create(recursive: true);
      var imported = 0;
      for (final file in archive.files) {
        final hash = _entryName.firstMatch(file.name)?[1];
        if (!file.isFile || hash == null) continue;
        final bytes = file.content;
        final audio = decodePcm16Mono(bytes);
        if (audio == null || audio.sampleRate != 44100) continue;
        final target = p.join(cacheDir, '$hash.wav');
        final partial = File('$target.part');
        await partial.writeAsBytes(bytes, flush: true);
        await partial.rename(target);
        imported++;
      }
      return imported;
    } finally {
      await input.close();
    }
  }
}

/// State of an exported `sr_input.zip`.
final class ColabInputStatus {
  final String path;
  final DateTime modified;

  /// Number of voices in the zip.
  final int total;

  /// Number of those voices whose result is in the cache.
  final int imported;

  const ColabInputStatus({
    required this.path,
    required this.modified,
    required this.total,
    required this.imported,
  });

  bool get complete => imported >= total;
}
