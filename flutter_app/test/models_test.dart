import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/gallery.dart';

void main() {
  group('Gallery models', () {
    test('parses timeline.json with 64-bit channel_id and buckets', () {
      final raw = File('test/fixtures/timeline.json').readAsStringSync();
      final timeline = GalleryTimeline.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );

      expect(timeline.channelId, 1152921504606846976);
      expect(timeline.generation, 'gen-1');
      expect(timeline.totalCount, 3);
      expect(timeline.pageSize, 100);
      expect(timeline.buckets, hasLength(2));
      expect(timeline.buckets[0].key, '2026-11');
      expect(timeline.buckets[1].key, '2026-10');
      expect(timeline.anchors, hasLength(1));
      expect(timeline.anchors[0].cursor, 'c0');
    });

    test('parses page.json with distinct 64-bit msg_id values and isVideo', () {
      final raw = File('test/fixtures/page.json').readAsStringSync();
      final page = GalleryPage.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );

      expect(page.items, hasLength(3));
      expect(page.items[0].msgId, 9007199254740993);
      expect(page.items[1].msgId, 9007199254740992);
      expect(page.items[0].msgId, isNot(equals(page.items[1].msgId)));
      expect(page.items[0].isVideo, isFalse);
      expect(page.items[1].isVideo, isTrue);
      expect(page.items[0].encrypted, isFalse);
      expect(page.items[0].plaintextSize, 0);
    });

    test('parses folders.json', () {
      final raw = File('test/fixtures/folders.json').readAsStringSync();
      final decoded = jsonDecode(raw) as List<dynamic>;
      final folders = decoded
          .map((e) => GalleryFolder.fromJson(e as Map<String, dynamic>))
          .toList();

      expect(folders, hasLength(2));
      expect(folders[0].folderId, '');
      expect(folders[1].folderId, 'f-2');
    });

    test('parses location.json', () {
      final raw = File('test/fixtures/location.json').readAsStringSync();
      final location = GalleryLocation.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );

      expect(location.index, 1);
      expect(location.generation, 'gen-1');
      expect(location.cursor, 'c1');
    });

    test('parses error.json', () {
      final raw = File('test/fixtures/error.json').readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;

      expect(json['code'], 'unavailable');
      expect(json['error'], 'no active drive');
    });

    test('null buckets and anchors parse to empty lists', () {
      final timeline = GalleryTimeline.fromJson({
        'channel_id': 1,
        'generation': 'gen-1',
        'total_count': 0,
        'page_size': 100,
        'buckets': null,
        'anchors': null,
      });

      expect(timeline.buckets, isEmpty);
      expect(timeline.anchors, isEmpty);
    });
  });
}
