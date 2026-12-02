import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/state/gallery_source.dart';

const _ps = 10;

GalleryTimeline tl(int total, {String gen = 'g'}) => GalleryTimeline(
  channelId: 1,
  generation: gen,
  totalCount: total,
  pageSize: _ps,
  buckets: const [],
  anchors: const [],
);

GalleryItem it(int i) => GalleryItem(
  name: 'p$i.jpg',
  size: 1,
  msgId: 1000 + i,
  parentId: '',
  uploadTime: 0,
  uploaderId: 0,
  contentMsgId: 0,
  contentHash: '',
  revision: 1,
);

class Fake {
  final int total;
  final String gen;
  final List<String?> calls = [];
  Object? failOnce;
  Completer<void>? gate;
  Fake(this.total, {this.gen = 'g'});

  Future<GalleryPage> load(String? cursor, int limit) async {
    calls.add(cursor);
    if (gate != null) await gate!.future;
    if (failOnce != null) {
      final e = failOnce!;
      failOnce = null;
      throw e;
    }
    final start = cursor == null ? 0 : int.parse(cursor);
    final end = (start + limit).clamp(0, total);
    return GalleryPage(
      generation: gen,
      startIndex: start,
      anchorOffset: 0,
      items: [for (var i = start; i < end; i++) it(i)],
      nextCursor: end < total ? '$end' : '',
    );
  }
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('peek is null before load; request loads and notifies', () async {
    final f = Fake(25);
    final s = GallerySource(timeline: tl(25), loadPage: f.load);
    var n = 0;
    s.addListener(() => n++);
    expect(s.peek(3), isNull);
    s.request(3);
    await settle();
    expect(s.peek(3)!.msgId, 1003);
    expect(n, 1);
    s.dispose();
  });

  test('same page requested twice loads once', () async {
    final f = Fake(25);
    final s = GallerySource(timeline: tl(25), loadPage: f.load);
    s.request(1);
    s.request(2);
    await settle();
    expect(f.calls, [null]);
    s.dispose();
  });

  test('deep request loads pages in order', () async {
    final f = Fake(100);
    final s = GallerySource(timeline: tl(100), loadPage: f.load);
    s.request(35);
    await settle();
    await settle();
    await settle();
    await settle();
    expect(f.calls, [null, '10', '20', '30']);
    expect(s.peek(35)!.msgId, 1035);
    s.dispose();
  });

  test('keeps only the most recent pages and refetches evicted', () async {
    final f = Fake(100);
    final s = GallerySource(timeline: tl(100), loadPage: f.load, maxPages: 3);
    for (var p = 0; p < 7; p++) {
      s.request(p * _ps);
      for (var i = 0; i < 10; i++) {
        await settle();
      }
    }
    expect(s.loadedPages, lessThanOrEqualTo(3));
    expect(s.peek(0), isNull);
    expect(s.peek(65)!.msgId, 1065);
    final before = f.calls.length;
    s.request(0);
    await settle();
    expect(f.calls.length, before + 1);
    expect(f.calls.last, isNull);
    s.dispose();
  });

  test('stale generation flips stale and stops loading', () async {
    final f = Fake(25, gen: 'other');
    final s = GallerySource(timeline: tl(25), loadPage: f.load);
    var n = 0;
    s.addListener(() => n++);
    s.request(0);
    await settle();
    expect(s.stale, isTrue);
    expect(n, 1);
    s.request(15);
    await settle();
    expect(f.calls.length, 1);
    s.dispose();
  });

  test('error then retry succeeds', () async {
    final f = Fake(25)..failOnce = StateError('boom');
    final s = GallerySource(timeline: tl(25), loadPage: f.load);
    s.request(0);
    await settle();
    expect(s.error, isA<StateError>());
    expect(s.peek(0), isNull);
    s.request(0);
    await settle();
    expect(s.error, isNull);
    expect(s.peek(0), isNotNull);
    s.dispose();
  });

  test('empty timeline never calls the loader', () async {
    final f = Fake(0);
    final s = GallerySource(timeline: tl(0), loadPage: f.load);
    s.request(0);
    s.request(5);
    await settle();
    expect(f.calls, isEmpty);
    expect(s.peek(0), isNull);
    s.dispose();
  });

  test('last partial page works', () async {
    final f = Fake(25);
    final s = GallerySource(timeline: tl(25), loadPage: f.load);
    s.request(24);
    for (var i = 0; i < 5; i++) {
      await settle();
    }
    expect(s.peek(24)!.msgId, 1024);
    expect(s.peek(25), isNull);
    s.dispose();
  });

  test('exactly one full page', () async {
    final f = Fake(10);
    final s = GallerySource(timeline: tl(10), loadPage: f.load);
    s.request(9);
    await settle();
    expect(f.calls, [null]);
    expect(s.peek(9)!.msgId, 1009);
    s.request(10);
    await settle();
    expect(f.calls.length, 1);
    s.dispose();
  });

  test('dispose during a load is silent', () async {
    final f = Fake(25)..gate = Completer<void>();
    final s = GallerySource(timeline: tl(25), loadPage: f.load);
    var n = 0;
    s.addListener(() => n++);
    s.request(0);
    await settle();
    s.dispose();
    f.gate!.complete();
    await settle();
    expect(n, 0);
  });
}
