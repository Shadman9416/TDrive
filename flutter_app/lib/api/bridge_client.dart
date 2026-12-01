import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/gallery.dart';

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
}

class BridgeClient implements GalleryApi {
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

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final Response<String> response;
    try {
      response = await _dio.get<String>(
        '$_baseUrl$path',
        queryParameters: queryParameters,
        options: Options(
          headers: {'Authorization': 'Bearer $_token'},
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

    if (decoded is! Map<String, dynamic>) {
      throw const BridgeException('network', 'Cannot reach the TDrive engine');
    }

    if (response.statusCode != 200) {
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
