import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/files.dart';

void main() {
  test('DriveContents.fromJson parses full payload', () {
    final c = DriveContents.fromJson({
      'folders': [
        {'id': 'f-1', 'name': 'Docs', 'parent_id': ''},
      ],
      'files': [
        {
          'msg_id': 123,
          'name': 'a.pdf',
          'size': 1024,
          'parent_id': 'f-1',
          'upload_time': 1700000000,
          'encrypted': false,
          'plaintext_size': 0,
          'revision': 2,
        },
      ],
    });

    expect(c.folders, hasLength(1));
    expect(c.folders.first.id, 'f-1');
    expect(c.folders.first.name, 'Docs');
    expect(c.folders.first.parentId, '');

    expect(c.files, hasLength(1));
    final f = c.files.first;
    expect(f.msgId, 123);
    expect(f.name, 'a.pdf');
    expect(f.size, 1024);
    expect(f.parentId, 'f-1');
    expect(
      f.uploadTime,
      DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000, isUtc: true),
    );
    expect(f.uploadTime.isUtc, isTrue);
    expect(f.encrypted, isFalse);
    expect(f.plaintextSize, 0);
    expect(f.revision, 2);
  });

  test('fromJson handles missing fields and null arrays defensively', () {
    final empty = DriveContents.fromJson({});
    expect(empty.folders, isEmpty);
    expect(empty.files, isEmpty);

    final nulls = DriveContents.fromJson({'folders': null, 'files': null});
    expect(nulls.folders, isEmpty);
    expect(nulls.files, isEmpty);

    final partialFolder = DriveFolder.fromJson({});
    expect(partialFolder.id, '');
    expect(partialFolder.name, '');
    expect(partialFolder.parentId, '');

    final partialFile = DriveFile.fromJson({});
    expect(partialFile.msgId, 0);
    expect(partialFile.name, '');
    expect(partialFile.size, 0);
    expect(partialFile.parentId, '');
    expect(
      partialFile.uploadTime,
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
    expect(partialFile.uploadTime.isUtc, isTrue);
    expect(partialFile.encrypted, isFalse);
    expect(partialFile.plaintextSize, 0);
    expect(partialFile.revision, 0);
  });

  test('extension, isPhoto, and isVideo handle casing and edge cases', () {
    DriveFile file(String name) => DriveFile(
      msgId: 1,
      name: name,
      size: 10,
      uploadTime: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );

    final upperJpg = file('IMG.JPG');
    expect(upperJpg.extension, 'jpg');
    expect(upperJpg.isPhoto, isTrue);
    expect(upperJpg.isVideo, isFalse);

    final noExt = file('README');
    expect(noExt.extension, '');
    expect(noExt.isPhoto, isFalse);
    expect(noExt.isVideo, isFalse);

    final multiDot = file('a.tar.gz');
    expect(multiDot.extension, 'gz');
    expect(multiDot.isPhoto, isFalse);
    expect(multiDot.isVideo, isFalse);

    final trailingDot = file('weird.');
    expect(trailingDot.extension, '');

    for (final ext in ['jpg', 'jpeg', 'png', 'webp']) {
      final p = file('photo.$ext');
      expect(p.isPhoto, isTrue, reason: 'expected $ext to be photo');
      expect(p.isVideo, isFalse);
    }

    // The engine serves only jpeg/png/webp originals (GIF/BMP give 415) and
    // cannot render HEIC/HEIF, so none of these may open the viewer.
    expect(file('a.gif').isPhoto, isFalse);
    expect(file('a.BMP').isPhoto, isFalse);
    expect(file('IMG_1.heic').isPhoto, isFalse);
    expect(file('IMG_1.HEIF').isPhoto, isFalse);

    for (final ext in ['mp4', 'mov', 'mkv', 'webm', 'm4v', '3gp', 'avi']) {
      final v = file('clip.$ext');
      expect(v.isVideo, isTrue, reason: 'expected $ext to be video');
      expect(v.isPhoto, isFalse);
    }
  });

  test('displaySize prefers plaintextSize when encrypted and > 0', () {
    final t0 = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    final plain = DriveFile(
      msgId: 1,
      name: 'a.txt',
      size: 100,
      uploadTime: t0,
      encrypted: false,
      plaintextSize: 80,
    );
    expect(plain.displaySize, 100);

    final encWithPlaintext = DriveFile(
      msgId: 2,
      name: 'b.txt',
      size: 128,
      uploadTime: t0,
      encrypted: true,
      plaintextSize: 96,
    );
    expect(encWithPlaintext.displaySize, 96);

    final encZeroPlaintext = DriveFile(
      msgId: 3,
      name: 'c.txt',
      size: 128,
      uploadTime: t0,
      encrypted: true,
      plaintextSize: 0,
    );
    expect(encZeroPlaintext.displaySize, 128);
  });

  test('toGalleryItem converts fields, seconds timestamp, and isVideo', () {
    final photo = DriveFile(
      msgId: 42,
      name: 'sunset.jpg',
      size: 2048,
      parentId: 'album-1',
      uploadTime: DateTime.fromMillisecondsSinceEpoch(
        1700000123456,
        isUtc: true,
      ),
      encrypted: true,
      plaintextSize: 1900,
      revision: 3,
    ).toGalleryItem();

    expect(photo.msgId, 42);
    expect(photo.contentMsgId, 42);
    expect(photo.name, 'sunset.jpg');
    expect(photo.size, 2048);
    expect(photo.parentId, 'album-1');
    expect(photo.uploadTime, 1700000123);
    expect(photo.uploaderId, 0);
    expect(photo.encrypted, isTrue);
    expect(photo.plaintextSize, 1900);
    expect(photo.contentHash, '');
    expect(photo.revision, 3);
    expect(photo.isVideo, isFalse);

    final video = DriveFile(
      msgId: 99,
      name: 'clip.MP4',
      size: 4096,
      uploadTime: DateTime.fromMillisecondsSinceEpoch(
        1700000000000,
        isUtc: true,
      ),
      revision: 1,
    ).toGalleryItem();

    expect(video.msgId, 99);
    expect(video.isVideo, isTrue);
  });
}
