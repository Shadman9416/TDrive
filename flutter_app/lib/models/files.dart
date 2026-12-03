import 'gallery.dart';

/// A folder in the user's TDrive file tree.
class DriveFolder {
  /// Unique folder identifier.
  final String id;

  /// Display name of the folder.
  final String name;

  /// Identifier of the parent folder, or empty string for root.
  final String parentId;

  /// Creates a [DriveFolder].
  const DriveFolder({required this.id, required this.name, this.parentId = ''});

  /// Parses a [DriveFolder] from a bridge JSON object.
  factory DriveFolder.fromJson(Map<String, dynamic> j) => DriveFolder(
    id: (j['id'] as String?) ?? '',
    name: (j['name'] as String?) ?? '',
    parentId: (j['parent_id'] as String?) ?? '',
  );
}

/// A file entry in the user's TDrive file tree.
class DriveFile {
  static const _photoExtensions = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'heic',
    'heif',
    'bmp',
  };

  static const _videoExtensions = {
    'mp4',
    'mov',
    'mkv',
    'webm',
    'm4v',
    '3gp',
    'avi',
  };

  /// Telegram message identifier for this file.
  final int msgId;

  /// File name including extension.
  final String name;

  /// Stored byte size on Telegram (including encryption overhead if encrypted).
  final int size;

  /// Identifier of the parent folder, or empty string for root.
  final String parentId;

  /// Upload timestamp in UTC.
  final DateTime uploadTime;

  /// Whether the file content is client-side encrypted.
  final bool encrypted;

  /// Original unencrypted byte size when [encrypted] is true.
  final int plaintextSize;

  /// Monotonic revision number for cache busting.
  final int revision;

  /// Creates a [DriveFile].
  const DriveFile({
    required this.msgId,
    required this.name,
    required this.size,
    this.parentId = '',
    required this.uploadTime,
    this.encrypted = false,
    this.plaintextSize = 0,
    this.revision = 0,
  });

  /// Parses a [DriveFile] from a bridge JSON object.
  factory DriveFile.fromJson(Map<String, dynamic> j) {
    final unixSec = (j['upload_time'] as num?)?.toInt() ?? 0;
    return DriveFile(
      msgId: (j['msg_id'] as num?)?.toInt() ?? 0,
      name: (j['name'] as String?) ?? '',
      size: (j['size'] as num?)?.toInt() ?? 0,
      parentId: (j['parent_id'] as String?) ?? '',
      uploadTime: DateTime.fromMillisecondsSinceEpoch(
        unixSec * 1000,
        isUtc: true,
      ),
      encrypted: (j['encrypted'] as bool?) ?? false,
      plaintextSize: (j['plaintext_size'] as num?)?.toInt() ?? 0,
      revision: (j['revision'] as num?)?.toInt() ?? 0,
    );
  }

  /// Lower-case file extension after the last '.', or empty string if none.
  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// Whether this file has a recognized image extension.
  bool get isPhoto => _photoExtensions.contains(extension);

  /// Whether this file has a recognized video extension.
  bool get isVideo => _videoExtensions.contains(extension);

  /// Size to show in the UI: [plaintextSize] when encrypted and known, else [size].
  int get displaySize => encrypted && plaintextSize > 0 ? plaintextSize : size;

  /// Converts this file entry to a [GalleryItem] for use in the media viewer.
  GalleryItem toGalleryItem() => GalleryItem(
    name: name,
    size: size,
    msgId: msgId,
    parentId: parentId,
    uploadTime: uploadTime.millisecondsSinceEpoch ~/ 1000,
    uploaderId: 0,
    encrypted: encrypted,
    plaintextSize: plaintextSize,
    contentMsgId: msgId,
    contentHash: '',
    revision: revision,
  );
}

/// Combined folder and file listing for a single directory.
class DriveContents {
  /// Child folders in this directory.
  final List<DriveFolder> folders;

  /// Child files in this directory.
  final List<DriveFile> files;

  /// Creates a [DriveContents].
  const DriveContents({this.folders = const [], this.files = const []});

  /// Parses a [DriveContents] from a bridge JSON object.
  factory DriveContents.fromJson(Map<String, dynamic> j) {
    final rawFolders = j['folders'] as List<dynamic>?;
    final rawFiles = j['files'] as List<dynamic>?;
    return DriveContents(
      folders: rawFolders == null
          ? const []
          : rawFolders
                .whereType<Map<String, dynamic>>()
                .map(DriveFolder.fromJson)
                .toList(),
      files: rawFiles == null
          ? const []
          : rawFiles
                .whereType<Map<String, dynamic>>()
                .map(DriveFile.fromJson)
                .toList(),
    );
  }
}
