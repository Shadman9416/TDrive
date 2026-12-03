/// A media (photo/video) stream opened through the bridge. The [token] is a
/// secret capability for closing the stream; never log or persist it.
class MediaStream {
  final String token;
  final String url;
  final String hlsUrl;
  final String thumbnailUrl;
  final String mimeType;
  final String name;
  final bool supportsRange;

  const MediaStream({
    required this.token,
    required this.url,
    required this.hlsUrl,
    required this.thumbnailUrl,
    required this.mimeType,
    required this.name,
    required this.supportsRange,
  });

  factory MediaStream.fromJson(Map<String, dynamic> j) => MediaStream(
    token: (j['token'] as String?) ?? '',
    url: (j['url'] as String?) ?? '',
    hlsUrl: (j['hls_url'] as String?) ?? '',
    thumbnailUrl: (j['thumbnail_url'] as String?) ?? '',
    mimeType: (j['mime_type'] as String?) ?? '',
    name: (j['name'] as String?) ?? '',
    supportsRange: (j['supports_range'] as bool?) ?? false,
  );

  /// HLS (remuxed) when available, otherwise the direct loopback URL.
  String get playUrl => hlsUrl.isNotEmpty ? hlsUrl : url;
}
