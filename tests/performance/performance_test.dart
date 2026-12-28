import 'dart:io';

import 'package:test/test.dart';
import 'package:zeniq_file_management/file_management.dart';
import 'package:zeniq_local_store/local_store.dart';
import 'package:zeniq_shared_core/shared_core.dart';

/// Builds [count] synthetic entries spread over nested folders.
List<FileEntry> syntheticEntries(int count) {
  final base = DateTime.utc(2026, 6, 1);
  return List<FileEntry>.generate(count, (i) {
    final folder = 'folder_${i % 100}';
    final ext = ['txt', 'jpg', 'pdf', 'mp4', 'zip', 'dart'][i % 6];
    final name = 'file_$i.$ext';
    final path = '$folder/$name';
    return FileEntry(
      path: path,
      name: name,
      isDirectory: false,
      size: (i * 37) % 1000000,
      modified: base.add(Duration(minutes: i)),
      mimeType: FileTypes.mimeFor(name),
      extension: ext,
      kind: FileTypes.kindFor(name),
    );
  });
}

void main() {
  test('indexing 20,000 entries is fast and search stays quick', () {
    final entries = syntheticEntries(20000);
    final index = FolderIndex();

    final swIndex = Stopwatch()..start();
    index.replaceAll(entries);
    swIndex.stop();
    expect(index.length, 20000);
    expect(
      swIndex.elapsedMilliseconds,
      lessThan(2000),
      reason: 'replaceAll took ${swIndex.elapsedMilliseconds} ms',
    );

    final swList = Stopwatch()..start();
    final children = index.children('folder_7');
    swList.stop();
    expect(children, isNotEmpty);
    expect(
      swList.elapsedMilliseconds,
      lessThan(500),
      reason: 'children() took ${swList.elapsedMilliseconds} ms',
    );

    final swSearch = Stopwatch()..start();
    final results = index.search('file_1999');
    swSearch.stop();
    expect(results.entries, isNotEmpty);
    expect(
      swSearch.elapsedMilliseconds,
      lessThan(1000),
      reason: 'search() took ${swSearch.elapsedMilliseconds} ms',
    );

    final swRecent = Stopwatch()..start();
    final recent = index.recent(limit: 30);
    swRecent.stop();
    expect(recent, hasLength(30));
    expect(swRecent.elapsedMilliseconds, lessThan(500));
  });

  test('reconciliation of 5,000 entries is fast', () {
    final index = FolderIndex();
    final entries = syntheticEntries(5000);
    index.replaceAll(entries);
    final changed = [...entries];
    changed[100] = FileEntry(
      path: entries[100].path,
      name: entries[100].name,
      isDirectory: false,
      size: entries[100].size + 1,
      modified: entries[100].modified.add(const Duration(minutes: 1)),
      mimeType: entries[100].mimeType,
      extension: entries[100].extension,
      kind: entries[100].kind,
    );
    final sw = Stopwatch()..start();
    final events = index.reconcile(changed);
    sw.stop();
    expect(events, isNotEmpty);
    expect(
      sw.elapsedMilliseconds,
      lessThan(1500),
      reason: 'reconcile took ${sw.elapsedMilliseconds} ms',
    );
  });

  test('SQLite index cache stores 5,000 entries quickly', () {
    final db = ZeniqDatabase.inMemory();
    try {
      final entries = syntheticEntries(5000);
      final swWrite = Stopwatch()..start();
      db.replaceIndex(entries);
      swWrite.stop();
      expect(
        swWrite.elapsedMilliseconds,
        lessThan(5000),
        reason: 'replaceIndex took ${swWrite.elapsedMilliseconds} ms',
      );

      final swRead = Stopwatch()..start();
      final loaded = db.loadIndex();
      swRead.stop();
      expect(loaded, hasLength(5000));
      expect(
        swRead.elapsedMilliseconds,
        lessThan(3000),
        reason: 'loadIndex took ${swRead.elapsedMilliseconds} ms',
      );
    } finally {
      db.close();
    }
  });

  test('scanning a real folder with 300 files is quick', () async {
    final dir = Directory.systemTemp.createTempSync('zeniq_perf_');
    try {
      for (var i = 0; i < 300; i++) {
        File(
          '${dir.path}${Platform.pathSeparator}file_$i.txt',
        ).writeAsStringSync('content $i');
      }
      final sw = Stopwatch()..start();
      final entries = await scanFolderAsync(dir.path);
      sw.stop();
      expect(entries, hasLength(300));
      expect(
        sw.elapsedMilliseconds,
        lessThan(5000),
        reason: 'scanFolderAsync took ${sw.elapsedMilliseconds} ms',
      );
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
