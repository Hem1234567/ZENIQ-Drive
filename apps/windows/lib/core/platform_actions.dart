import 'dart:io';

import 'package:file_picker/file_picker.dart';

/// Opens the folder picker and returns the selected path, or null.
Future<String?> pickFolder({String? initialDirectory}) async {
  try {
    // ignore: deprecated_member_use
    return await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose a folder to share',
      initialDirectory: initialDirectory,
    );
  } catch (_) {
    return null;
  }
}

/// Opens a file in the Windows default program.
Future<void> openInExplorer(String path) async {
  try {
    await Process.start('explorer', [path]);
  } catch (_) {
    // Explorer is not available in some sessions.
  }
}
