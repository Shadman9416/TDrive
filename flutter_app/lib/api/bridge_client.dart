import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/auth.dart';
import '../models/cache.dart';
import '../models/downloads.dart';
import '../models/drives.dart';
import '../models/files.dart';
import '../models/gallery.dart';
import '../models/images.dart';
import '../models/media.dart';
import '../models/trash.dart';
import '../models/uploads.dart';

class BridgeException implements Exception {
  final String code;
  final String message;

  const BridgeException(this.code, this.message);

  @override
  String toString() => message;
}

abstract class GalleryApi {
  Future<GalleryTimeline> timeline();
  Future<GalleryPage> page({String? cursor, int limit = 100});
  Future<List<GalleryFolder>> folders();
  Future<GalleryTimeline> folderTimeline(String folderId);
  Future<GalleryPage> folderPage(
    String folderId, {
    String? cursor,
    int limit = 100,
  });
  Future<ImageSession> openImages();
}

abstract class AuthApi {
  Future<AuthState> authStatus();
  Future<void> saveSetup(int apiId, String apiHash);
  Future<void> submitPhone(String phone);
  Future<void> submitCode(String code);
  Future<void> submitPassword(String password);
  Future<void> logout();
}

abstract class CacheApi {
  Future<CacheUsage> cacheUsage();
  Future<void> clearCache();
}

abstract class SyncApi {
  /// Starts background syncing and pulls new items from Telegram now.
  Future<void> syncNow();

  /// Stops background syncing (app in the background).
  Future<void> pauseSync();
}

abstract class DriveApi {
  Future<DriveState> prepareDrive();
  Future<List<DriveCandidate>> candidates();
  Future<void> selectDrive(int id);
  Future<void> createDrive();
  Future<SetupStatus> setupStatus();
}

abstract class MediaApi {
  Future<MediaStream> openMedia(int msgId);
  Future<void> closeMedia(String token);
}

/// Folder listing and storage usage endpoints.
abstract class FilesApi {
  /// Lists folders and files directly under [parentId] (empty string for root).
  Future<DriveContents> folderContents(String parentId);

  /// Returns total storage used in bytes.
  Future<int> storageUsed();
}

/// File download endpoints.
abstract class DownloadsApi {
  /// Starts a download for [msgId] and returns the download identifier.
  Future<String> startDownload(int msgId);

  /// Returns the current status for download [id].
  Future<DownloadStatus> downloadStatus(String id);

  /// Cancels download [id].
  Future<void> cancelDownload(String id);
}

/// Trash and delete endpoints.
abstract class TrashApi {
  /// Lists all restorable items in Trash for the active drive.
  Future<List<TrashEntry>> listTrash();

  /// Moves one or more files and/or folders to Trash.
  Future<int> moveToTrash({
    List<int> fileIds = const [],
    List<String> folderIds = const [],
  });

  /// Restores a single trashed object.
  Future<void> restoreFromTrash(String objectId);

  /// Permanently deletes a single trashed object and its Telegram bodies.
  Future<void> purgeFromTrash(String objectId);

  /// Permanently deletes every item in Trash, stopping at the first error.
  Future<int> emptyTrash();
}

/// File and folder upload endpoints.
abstract class UploadsApi {
  /// Scans a local folder path without mutating anything.
  Future<UploadPlan> planFolderUpload(String path, {bool encrypt = false});

  /// Starts uploading one or more local file paths into [parentId].
  Future<String> startFilesUpload(
    List<String> paths, {
    String parentId = '',
    bool encrypt = false,
  });

  /// Starts importing a local folder path into [parentId].
  Future<String> startFolderUpload(
    String path, {
    String parentId = '',
    bool encrypt = false,
    String conflict = '',
  });

  /// Returns current status for upload [id].
  Future<UploadStatus> uploadStatus(String id);

  /// Cancels upload [id].
  Future<void> cancelUpload(String id);
}

class BridgeClient
    implements
        GalleryApi,
        AuthApi,
        DriveApi,
        CacheApi,
        MediaApi,
        FilesApi,
        SyncApi,
        DownloadsApi,
        TrashApi,
        UploadsApi {
  final Dio _dio;
  final String _baseUrl;
  final String _token;

  BridgeClient(Dio dio, {required String baseUrl, required this._token})
    : _dio = dio,
      _baseUrl = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl;

  @override
  Future<GalleryTimeline> timeline() async {
    final json = await _getJson('/v1/gallery/timeline');
    return GalleryTimeline.fromJson(json);
  }

  @override
  Future<GalleryPage> page({String? cursor, int limit = 100}) async {
    final query = <String, dynamic>{'limit': limit};
    if (cursor != null) {
      query['cursor'] = cursor;
    }
    final json = await _getJson('/v1/gallery/page', queryParameters: query);
    return GalleryPage.fromJson(json);
  }

  // The root folder has an empty id; the bridge spells it "root" in the path.
  static String _folderPath(String id) =>
      Uri.encodeComponent(id.isEmpty ? 'root' : id);

  @override
  Future<List<GalleryFolder>> folders() async {
    final d = await _send('/v1/gallery/folders');
    if (d is! List) {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }
    return d
        .whereType<Map<String, dynamic>>()
        .map(GalleryFolder.fromJson)
        .toList();
  }

  @override
  Future<GalleryTimeline> folderTimeline(String folderId) async =>
      GalleryTimeline.fromJson(
        await _getJson('/v1/gallery/folder/${_folderPath(folderId)}/timeline'),
      );

  @override
  Future<GalleryPage> folderPage(
    String folderId, {
    String? cursor,
    int limit = 100,
  }) async => GalleryPage.fromJson(
    await _getJson(
      '/v1/gallery/folder/${_folderPath(folderId)}/page',
      queryParameters: {'limit': limit, 'cursor': ?cursor},
    ),
  );

  @override
  Future<ImageSession> openImages() async => ImageSession.fromJson(
    await _getJson(
      '/v1/gallery/images/open',
      method: 'POST',
      payload: const {},
    ),
  );

  @override
  Future<AuthState> authStatus() async =>
      AuthState.fromJson(await _getJson('/v1/auth/status'));

  @override
  Future<CacheUsage> cacheUsage() async =>
      CacheUsage.fromJson(await _getJson('/v1/cache'));

  @override
  Future<void> syncNow() => _post('/v1/sync', const {});

  @override
  Future<void> pauseSync() => _post('/v1/sync/pause', const {});

  @override
  Future<void> clearCache() => _post('/v1/cache/clear', const {});

  @override
  Future<void> saveSetup(int apiId, String apiHash) =>
      _post('/v1/auth/setup', {'api_id': apiId, 'api_hash': apiHash});

  @override
  Future<void> submitPhone(String phone) =>
      _post('/v1/auth/phone', {'phone': phone});

  @override
  Future<void> submitCode(String code) =>
      _post('/v1/auth/code', {'code': code});

  @override
  Future<void> submitPassword(String password) =>
      _post('/v1/auth/password', {'password': password});

  @override
  Future<void> logout() => _post('/v1/auth/logout', {'mode': 'full'});

  @override
  Future<DriveState> prepareDrive() async =>
      DriveState.fromJson(await _getJson('/v1/drives/personal'));

  @override
  Future<List<DriveCandidate>> candidates() async {
    final j = await _getJson('/v1/drives/candidates');
    return ((j['candidates'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(DriveCandidate.fromJson)
        .toList();
  }

  @override
  Future<void> selectDrive(int id) =>
      _post('/v1/drives/personal/select', {'channel_id': id});

  @override
  Future<SetupStatus> setupStatus() async =>
      SetupStatus.fromJson(await _getJson('/v1/drives/personal/setup'));

  @override
  Future<void> createDrive() => _post('/v1/drives/personal/create', {});

  @override
  Future<MediaStream> openMedia(int msgId) async => MediaStream.fromJson(
    await _getJson(
      '/v1/media/open',
      method: 'POST',
      payload: {'msg_id': msgId},
    ),
  );

  @override
  Future<void> closeMedia(String token) =>
      _post('/v1/media/close', {'token': token});

  @override
  Future<DriveContents> folderContents(String parentId) async =>
      DriveContents.fromJson(
        await _getJson(
          '/v1/files/folder',
          queryParameters: parentId.isEmpty ? null : {'parent': parentId},
        ),
      );

  @override
  Future<int> storageUsed() async {
    final json = await _getJson('/v1/files/storage');
    return (json['used_bytes'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<String> startDownload(int msgId) async {
    final json = await _getJson(
      '/v1/downloads',
      method: 'POST',
      payload: {'msg_id': msgId},
    );
    final id = json['id'] as String?;
    if (id == null || id.isEmpty) {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }
    return id;
  }

  @override
  Future<DownloadStatus> downloadStatus(String id) async =>
      DownloadStatus.fromJson(
        await _getJson('/v1/downloads/${Uri.encodeComponent(id)}'),
      );

  @override
  Future<void> cancelDownload(String id) =>
      _post('/v1/downloads/${Uri.encodeComponent(id)}/cancel', const {});

  @override
  Future<List<TrashEntry>> listTrash() async {
    final json = await _getJson('/v1/trash');
    return ((json['items'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(TrashEntry.fromJson)
        .toList();
  }

  @override
  Future<int> moveToTrash({
    List<int> fileIds = const [],
    List<String> folderIds = const [],
  }) async {
    final json = await _getJson(
      '/v1/trash/move',
      method: 'POST',
      payload: {'file_ids': fileIds, 'folder_ids': folderIds},
    );
    return (json['trashed'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> restoreFromTrash(String objectId) =>
      _post('/v1/trash/restore', {'object_id': objectId});

  @override
  Future<void> purgeFromTrash(String objectId) =>
      _post('/v1/trash/purge', {'object_id': objectId});

  @override
  Future<int> emptyTrash() async {
    final json = await _getJson(
      '/v1/trash/empty',
      method: 'POST',
      payload: const {},
    );
    return (json['purged'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<UploadPlan> planFolderUpload(String path, {bool encrypt = false}) async {
    final json = await _getJson(
      '/v1/uploads/plan',
      method: 'POST',
      payload: {'path': path, 'encrypt': encrypt},
    );
    return UploadPlan.fromJson(json);
  }

  @override
  Future<String> startFilesUpload(
    List<String> paths, {
    String parentId = '',
    bool encrypt = false,
  }) async {
    final json = await _getJson(
      '/v1/uploads/files',
      method: 'POST',
      payload: {
        'paths': paths,
        'parent_id': parentId,
        'encrypt': encrypt,
      },
    );
    final id = json['id'] as String?;
    if (id == null || id.isEmpty) {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }
    return id;
  }

  @override
  Future<String> startFolderUpload(
    String path, {
    String parentId = '',
    bool encrypt = false,
    String conflict = '',
  }) async {
    final json = await _getJson(
      '/v1/uploads/folder',
      method: 'POST',
      payload: {
        'path': path,
        'parent_id': parentId,
        'encrypt': encrypt,
        if (conflict.isNotEmpty) 'conflict': conflict,
      },
    );
    final id = json['id'] as String?;
    if (id == null || id.isEmpty) {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }
    return id;
  }

  @override
  Future<UploadStatus> uploadStatus(String id) async => UploadStatus.fromJson(
    await _getJson('/v1/uploads/${Uri.encodeComponent(id)}'),
  );

  @override
  Future<void> cancelUpload(String id) =>
      _post('/v1/uploads/${Uri.encodeComponent(id)}/cancel', const {});

  Future<void> _post(String path, Map<String, dynamic> body) =>
      _getJson(path, method: 'POST', payload: body);

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, dynamic>? queryParameters,
    String method = 'GET',
    Map<String, dynamic>? payload,
  }) async {
    final decoded = await _send(
      path,
      queryParameters: queryParameters,
      method: method,
      payload: payload,
    );
    if (decoded is! Map<String, dynamic>) {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }
    return decoded;
  }

  Future<dynamic> _send(
    String path, {
    Map<String, dynamic>? queryParameters,
    String method = 'GET',
    Map<String, dynamic>? payload,
  }) async {
    final Response<String> response;
    try {
      response = await _dio.request<String>(
        '$_baseUrl$path',
        queryParameters: queryParameters,
        data: payload == null ? null : jsonEncode(payload),
        options: Options(
          method: method,
          headers: {
            'Authorization': 'Bearer $_token',
            if (payload != null) 'Content-Type': 'application/json',
          },
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
    } on DioException {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }

    final body = response.data ?? '';
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }

    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      if (decoded is! Map<String, dynamic>) {
        throw const BridgeException(
          'network',
          'Cannot reach the TDrive engine',
        );
      }
      final code = decoded['code'] as String? ?? 'unknown';
      final error = decoded['error'] as String? ?? 'Unknown error';
      throw BridgeException(code, error);
    }

    return decoded;
  }
}

final galleryApiProvider = Provider<GalleryApi>(
  (ref) => throw UnimplementedError('override in main'),
);

// No automatic retries: the local bridge answers instantly, so a failure is
// shown at once and the user retries explicitly.
final timelineProvider = FutureProvider.autoDispose<GalleryTimeline>(
  (ref) => ref.watch(galleryApiProvider).timeline(),
  retry: (retryCount, error) => null,
);

final cacheApiProvider = Provider<CacheApi>(
  (ref) => throw UnimplementedError('override in main'),
);
