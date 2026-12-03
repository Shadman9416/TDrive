import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/media_types.dart';

GalleryItem _g(String name) => GalleryItem(
  name: name,
  size: 1,
  msgId: 1,
  parentId: '',
  uploadTime: 0,
  uploaderId: 0,
  contentMsgId: 1,
  contentHash: '',
  revision: 1,
);

void main() {
  test('gallery and file manager share one media list', () {
    for (final e in videoExtensions) {
      expect(_g('a.$e').isVideo, isTrue, reason: e);
      expect(isVideoName('A.${e.toUpperCase()}'), isTrue);
    }
    expect(_g('a.jpg').isVideo, isFalse);
    expect(isPhotoName('x.JPG'), isTrue);
    expect(isPhotoName('x.heic'), isFalse);
    expect(isPhotoName('noext'), isFalse);
    expect(photoExtensions.intersection(videoExtensions), isEmpty);
  });
}
