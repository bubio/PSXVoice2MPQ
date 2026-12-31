import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:psxvoice2mpq/models/stream_mapping.dart';

/// Build a small, standalone input for the unmodified desktop app.
Future<void> main(List<String> args) async {
  final source = File(args.firstOrNull ?? 'assets/test/STREAM5.DIR');
  final count = args.length < 2 ? 3 : int.tryParse(args[1]);
  if (args.length > 2 || count == null || count <= 0) {
    stderr.writeln('Usage: dart tool/sample_stream.dart [STREAM5.DIR] [count]');
    exitCode = 64;
    return;
  }
  var root = Directory(
    p.join('build', 'sample-${p.basenameWithoutExtension(source.path)}-$count'),
  );
  if (await root.exists()) {
    root = await root.parent.createTemp('${p.basename(root.path)}-');
  }
  final input = Directory(p.join(root.path, 'input'));
  final output = Directory(p.join(root.path, 'output'));
  final names = await sampleStream(source, input, count);
  await output.create(recursive: true);
  stdout.writeln('Voices: ${names.join(', ')}');
  stdout.writeln('Input:  ${input.absolute.path}');
  stdout.writeln('Output: ${output.absolute.path}');
}

Future<List<String>> sampleStream(
  File source,
  Directory input,
  int count,
) async {
  final name = p.basenameWithoutExtension(source.path).toUpperCase();
  if (!RegExp(r'^STREAM[1-5]$').hasMatch(name) ||
      p.extension(source.path).toUpperCase() != '.DIR' ||
      count < 1) {
    throw ArgumentError(
      'Expected STREAM1.DIR through STREAM5.DIR and a positive count',
    );
  }
  final dir = await source.readAsBytes();
  final data = ByteData.sublistView(dir);
  int read(int offset) => data.getUint32(offset, Endian.little);
  const entrySize = 20;
  if (dir.length < 8 ||
      read(0) != 0x5249444c ||
      8 + read(4) * entrySize > dir.length) {
    throw FormatException('Invalid STREAM directory', source.path);
  }

  final bin = File(p.setExtension(source.path, '.BIN'));
  final length = await bin.length();
  final offsets = {length};
  final entries = <String, int>{};
  for (var i = 0; i < read(4); i++) {
    final pos = 8 + i * entrySize;
    final offset = read(pos);
    if (offset >= length) continue;
    offsets.add(offset);
    final size = read(pos + 4);
    if (size == 0 || size > length - offset) continue;
    final bytes = dir
        .getRange(pos + 8, pos + entrySize)
        .takeWhile((b) => b != 0);
    entries[String.fromCharCodes(bytes).toUpperCase()] = pos;
  }

  final mappings = await StreamMapping.loadFromFile(
    'assets/maps/${name.toLowerCase()}.map',
  );
  final selected = mappings
      .map((m) => p.setExtension(m.sourceFile, '.VAG').toUpperCase())
      .where(entries.containsKey)
      .toSet()
      .take(count)
      .toList();
  if (selected.length != count) {
    throw ArgumentError('Only ${selected.length} mapped voices available');
  }

  // DIR sizes exclude VAG block headers. Copy through the next distinct
  // offset to preserve the original blocks and padding, then rebase offsets.
  final boundaries = offsets.toList()..sort();
  final index = Uint8List(8 + count * entrySize)..setRange(0, 8, dir);
  final header = ByteData.sublistView(index)
    ..setUint32(4, count, Endian.little);
  final payload = BytesBuilder();
  final file = await bin.open();
  try {
    for (final (i, voice) in selected.indexed) {
      final pos = entries[voice]!;
      final start = read(pos);
      final end = boundaries.firstWhere((offset) => offset > start);
      final dest = 8 + i * entrySize;
      index.setRange(dest, dest + entrySize, dir, pos);
      header.setUint32(dest, payload.length, Endian.little);
      await file.setPosition(start);
      final block = await file.read(end - start);
      if (block.length != end - start) {
        throw FormatException('Truncated $voice');
      }
      payload.add(block);
    }
  } finally {
    await file.close();
  }
  await input.create(recursive: true);
  final target = File(p.join(input.path, '$name.DIR'));
  final targetBin = File(p.join(input.path, '$name.BIN'));
  await target.create(exclusive: true);
  await targetBin.create(exclusive: true);
  await targetBin.writeAsBytes(payload.takeBytes());
  await target.writeAsBytes(index);
  return selected;
}
