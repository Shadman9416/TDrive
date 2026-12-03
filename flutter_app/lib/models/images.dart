import 'gallery.dart';

/// Loopback address (with a secret capability in the path) for fetching
/// thumbnails and previews of the active drive. Never log or persist it.
class ImageSession {
  final String baseUrl;
  final String token;
  final int channelId;

  const ImageSession({
    required this.baseUrl,
    required this.token,
    required this.channelId,
  });

  factory ImageSession.fromJson(Map<String, dynamic> j) => ImageSession(
    baseUrl: j['base_url'] as String,
    token: j['token'] as String,
    channelId: j['channel_id'] as int,
  );

  String _url(int msgId, int revision, String kind) =>
      '$baseUrl/$msgId/$kind?revision=$revision';

  String thumbnailUrl(GalleryItem i) => _url(i.msgId, i.revision, 'thumbnail');
  String thumbnailUrlFor(int msgId, int revision) =>
      _url(msgId, revision, 'thumbnail');
  String previewUrl(GalleryItem i) => _url(i.msgId, i.revision, 'preview');
  String originalUrl(GalleryItem i) => _url(i.msgId, i.revision, 'original');

  /// Cover thumbnail for an album card.
  String coverUrl(GalleryFolder f) =>
      _url(f.coverMsgId, f.coverRevision, 'thumbnail');
}
