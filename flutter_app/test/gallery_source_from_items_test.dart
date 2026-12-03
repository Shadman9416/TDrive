import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/state/gallery_source.dart';

GalleryItem _item(int i) => GalleryItem(
  name: 'photo_$i.jpg',
  size: 100 + i,
  msgId: 1000 + i,
  parentId: 'folder-1',
  uploadTime: 1700000000 + i,
  uploaderId: 0,
  contentMsgId: 1000 + i,
  contentHash: '',
  revision: 1,
);

void main() {
  group('GallerySource.fromItems', () {
    test('holds all items in a single preloaded page', () {
      final items = [_item(0), _item(1), _item(2)];
      final source = GallerySource.fromItems(items);
      addTearDown(source.dispose);

      expect(source.totalCount, 3);
      expect(source.loadedPages, 1);

      for (var i = 0; i < items.length; i++) {
        expect(source.peek(i)?.msgId, items[i].msgId);
        expect(source.peek(i)?.name, items[i].name);
      }
    });

    test('peek returns null when index is out of range', () {
      final source = GallerySource.fromItems([_item(0), _item(1)]);
      addTearDown(source.dispose);

      expect(source.peek(-1), isNull);
      expect(source.peek(2), isNull);
      expect(source.peek(100), isNull);
    });

    test('request is a no-op that does not throw', () async {
      final source = GallerySource.fromItems([_item(0), _item(1)]);
      addTearDown(source.dispose);

      expect(() => source.request(0), returnsNormally);
      expect(() => source.request(1), returnsNormally);
      expect(() => source.request(5), returnsNormally);
      expect(() => source.request(-1), returnsNormally);

      await Future<void>.delayed(Duration.zero);
      expect(source.loadedPages, 1);
      expect(source.error, isNull);
      expect(source.stale, isFalse);
    });

    test('empty list produces totalCount 0 and handles peek/request', () {
      final source = GallerySource.fromItems(const []);
      addTearDown(source.dispose);

      expect(source.totalCount, 0);
      expect(source.peek(0), isNull);
      expect(source.peek(-1), isNull);
      expect(() => source.request(0), returnsNormally);
    });
  });
}
