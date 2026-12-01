import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A model file published on GitHub Releases.
final class ModelFile {
  /// Release asset name, also the local file name.
  final String name;
  final int size;
  final String sha256;

  /// Subdirectory of the model directory the file goes to, if any.
  final String? dir;

  const ModelFile(this.name, this.size, this.sha256, {this.dir});

  /// Path of the file inside [modelDir].
  String localPath(String modelDir) => p.joinAll([modelDir, ?dir, name]);
}

/// Downloads the model files of a super-resolution engine into a directory.
///
/// Each file is downloaded to `<name>.part` (resumed with an HTTP Range
/// request if a previous attempt was interrupted), checked against its
/// SHA-256 and only then renamed, so a file under its final name is always
/// complete.
class ModelDownloader {
  final String modelDir;
  final String baseUrl;
  final List<ModelFile> files;
  HttpClient? _client;
  bool _cancelled = false;

  /// Completes on [cancel]. Every network wait races against it, because
  /// closing the client does not end a connection that has stalled.
  Completer<void> _cancelSignal = Completer();

  ModelDownloader(this.modelDir, {required this.baseUrl, required this.files});

  int get totalBytes => files.fold(0, (n, f) => n + f.size);

  /// Downloads the missing files. [onProgress] receives the fraction (0..1)
  /// of [totalBytes] present so far. Throws on network errors, a hash
  /// mismatch, or [cancel].
  Future<void> download({void Function(double fraction)? onProgress}) async {
    _cancelled = false;
    _cancelSignal = Completer();
    await Directory(modelDir).create(recursive: true);
    final client = _client = HttpClient()
      ..findProxy = HttpClient.findProxyFromEnvironment;
    try {
      var done = 0;
      void report(int fileBytes) =>
          onProgress?.call((done + fileBytes) / totalBytes);
      for (final file in files) {
        final target = File(file.localPath(modelDir));
        if (!await target.exists()) {
          await target.parent.create(recursive: true);
          await _downloadFile(client, file, target, report);
        }
        done += file.size;
        report(0);
      }
    } catch (_) {
      // Closing the client to cancel surfaces as a connection error.
      if (_cancelled) throw const ModelDownloadCancelled();
      rethrow;
    } finally {
      client.close(force: true);
      _client = null;
    }
  }

  Future<void> _downloadFile(
    HttpClient client,
    ModelFile file,
    File target,
    void Function(int) report,
  ) async {
    final partial = File('${target.path}.part');
    var offset = await partial.exists() ? await partial.length() : 0;
    if (offset > file.size) {
      await partial.delete();
      offset = 0;
    }

    if (offset < file.size) {
      final request = await _orCancel(
        client.getUrl(Uri.parse('$baseUrl/${file.name}')),
      );
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      final response = await _orCancel(request.close());
      if (response.statusCode == HttpStatus.ok) {
        offset = 0; // Server ignored the range: start over.
      } else if (response.statusCode != HttpStatus.partialContent) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}', uri: request.uri);
      }
      final sink = partial.openWrite(
        mode: offset == 0 ? FileMode.write : FileMode.append,
      );
      final done = Completer<void>();
      var received = offset;
      final subscription = response.listen(
        (chunk) {
          sink.add(chunk);
          received += chunk.length;
          report(received);
        },
        onError: (Object e, StackTrace s) {
          if (!done.isCompleted) done.completeError(e, s);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      try {
        await _orCancel(done.future);
      } finally {
        await subscription.cancel();
        await sink.close();
      }
    }

    final digest = await sha256.bind(partial.openRead()).first;
    if (digest.toString() != file.sha256) {
      await partial.delete();
      throw StateError('SHA-256 mismatch for ${file.name}');
    }
    await partial.rename(target.path);
  }

  /// Stops [download]. The partial file is kept and resumed next time.
  /// [future], or [ModelDownloadCancelled] as soon as [cancel] is called.
  Future<T> _orCancel<T>(Future<T> future) => Future.any([
    future,
    _cancelSignal.future.then<T>((_) => throw const ModelDownloadCancelled()),
  ]);

  void cancel() {
    _cancelled = true;
    if (!_cancelSignal.isCompleted) _cancelSignal.complete();
    _client?.close(force: true);
  }
}

/// Thrown by [ModelDownloader.download] after [ModelDownloader.cancel].
final class ModelDownloadCancelled implements Exception {
  const ModelDownloadCancelled();
}
