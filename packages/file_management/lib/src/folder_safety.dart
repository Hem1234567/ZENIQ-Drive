import 'dart:io';

import 'package:path/path.dart' as p;

enum FolderRiskLevel { safe, warning, blocked }

class FolderSafety {
  const FolderSafety(this.level, this.reason);

  final FolderRiskLevel level;
  final String reason;

  bool get isBlocked => level == FolderRiskLevel.blocked;
  bool get needsConfirmation =>
      level == FolderRiskLevel.warning || level == FolderRiskLevel.blocked;
}

/// Assesses whether a folder is safe to share. It never prevents the user
/// from sharing a personal folder, but it warns before broad or system areas.
class FolderSafetyAssessor {
  FolderSafetyAssessor._();

  static FolderSafety assess(String path) {
    final abs = p.normalize(p.absolute(path));
    if (!Directory(abs).existsSync()) {
      return const FolderSafety(
        FolderRiskLevel.blocked,
        'This folder does not exist or cannot be opened.',
      );
    }
    if (!Platform.isWindows) {
      if (p.equals(abs, p.rootPrefix(abs))) {
        return const FolderSafety(
          FolderRiskLevel.blocked,
          'Sharing an entire drive is not allowed.',
        );
      }
      return const FolderSafety(FolderRiskLevel.safe, 'Ready to share.');
    }

    final lower = abs.toLowerCase();
    final root = p.rootPrefix(abs).toLowerCase();
    if (lower == root ||
        lower == '$root\\' ||
        RegExp(r'^[a-z]:\\?$').hasMatch(lower)) {
      return const FolderSafety(
        FolderRiskLevel.blocked,
        'Sharing an entire drive is not allowed. Select a folder inside the drive.',
      );
    }

    final windows = '${root}windows';
    if (lower == windows || lower.startsWith('$windows\\')) {
      return const FolderSafety(
        FolderRiskLevel.blocked,
        'The Windows system folder must not be shared.',
      );
    }

    final userProfile = Platform.environment['USERPROFILE']?.toLowerCase();
    if (userProfile != null && lower == userProfile) {
      return const FolderSafety(
        FolderRiskLevel.blocked,
        'Select a specific folder (for example Documents or Desktop), not your whole user profile.',
      );
    }

    final programFiles = '$root\\program files';
    final programFilesX86 = '$root\\program files (x86)';
    final programData = '$root\\programdata';
    if (lower == programFiles ||
        lower == programFilesX86 ||
        lower == programData ||
        lower.startsWith('$programFiles\\') ||
        lower.startsWith('$programFilesX86\\') ||
        lower.startsWith('$programData\\')) {
      return const FolderSafety(
        FolderRiskLevel.warning,
        'This folder contains installed programs or system data. Share it only if you are sure.',
      );
    }

    if (lower == '${root}users' || lower == '${root}users\\public') {
      return const FolderSafety(
        FolderRiskLevel.warning,
        'This folder can contain files of other users on this computer.',
      );
    }

    return const FolderSafety(FolderRiskLevel.safe, 'Ready to share.');
  }
}
