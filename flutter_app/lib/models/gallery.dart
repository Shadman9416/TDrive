class GalleryBucket {
  final String key;
  final int startIndex;
  final int count;
  final int uploadTime;

  const GalleryBucket({
    required this.key,
    required this.startIndex,
    required this.count,
    required this.uploadTime,
  });

  factory GalleryBucket.fromJson(Map<String, dynamic> j) {
    return GalleryBucket(
      key: j['key'] as String,
      startIndex: j['start_index'] as int,
      count: j['count'] as int,
      uploadTime: j['upload_time'] as int,
    );
  }
}

class GalleryAnchor {
  final int startIndex;
  final String cursor;

  const GalleryAnchor({required this.startIndex, required this.cursor});

  factory GalleryAnchor.fromJson(Map<String, dynamic> j) {
    return GalleryAnchor(
      startIndex: j['start_index'] as int,
      cursor: j['cursor'] as String,
    );
  }
}

class GalleryTimeline {
  final int channelId;
  final String generation;
  final int totalCount;
  final int pageSize;
  final List<GalleryBucket> buckets;
  final List<GalleryAnchor> anchors;

  const GalleryTimeline({
    required this.channelId,
    required this.generation,
    required this.totalCount,
    required this.pageSize,
    required this.buckets,
    required this.anchors,
  });

  factory GalleryTimeline.fromJson(Map<String, dynamic> j) {
    final rawBuckets = j['buckets'] as List<dynamic>?;
    final rawAnchors = j['anchors'] as List<dynamic>?;
    return GalleryTimeline(
      channelId: j['channel_id'] as int,
      generation: j['generation'] as String,
      totalCount: j['total_count'] as int,
      pageSize: j['page_size'] as int,
      buckets: rawBuckets == null
          ? const []
          : rawBuckets
                .map((e) => GalleryBucket.fromJson(e as Map<String, dynamic>))
                .toList(),
      anchors: rawAnchors == null
          ? const []
          : rawAnchors
                .map((e) => GalleryAnchor.fromJson(e as Map<String, dynamic>))
                .toList(),
    );
  }
}

class GalleryItem {
  static const _videoExtensions = [
    '.mp4',
    '.mov',
    '.mkv',
    '.webm',
    '.m4v',
    '.avi',
    '.3gp',
  ];

  final String name;
  final int size;
  final int msgId;
  final String parentId;
  final int uploadTime;
  final int uploaderId;
  final bool encrypted;
  final int plaintextSize;
  final int contentMsgId;
  final String contentHash;
  final int revision;

  const GalleryItem({
    required this.name,
    required this.size,
    required this.msgId,
    required this.parentId,
    required this.uploadTime,
    required this.uploaderId,
    this.encrypted = false,
    this.plaintextSize = 0,
    required this.contentMsgId,
    required this.contentHash,
    required this.revision,
  });

  bool get isVideo {
    final lower = name.toLowerCase();
    return _videoExtensions.any(lower.endsWith);
  }

  factory GalleryItem.fromJson(Map<String, dynamic> j) {
    return GalleryItem(
      name: j['name'] as String,
      size: j['size'] as int,
      msgId: j['msg_id'] as int,
      parentId: j['parent_id'] as String,
      uploadTime: j['upload_time'] as int,
      uploaderId: j['uploader_id'] as int,
      encrypted: (j['encrypted'] as bool?) ?? false,
      plaintextSize: (j['plaintext_size'] as int?) ?? 0,
      contentMsgId: j['content_msg_id'] as int,
      contentHash: j['content_hash'] as String,
      revision: j['revision'] as int,
    );
  }
}

class GalleryPage {
  final String generation;
  final int startIndex;
  final int anchorOffset;
  final List<GalleryItem> items;
  final String nextCursor;

  const GalleryPage({
    required this.generation,
    required this.startIndex,
    required this.anchorOffset,
    required this.items,
    required this.nextCursor,
  });

  factory GalleryPage.fromJson(Map<String, dynamic> j) {
    final rawItems = j['items'] as List<dynamic>?;
    return GalleryPage(
      generation: j['generation'] as String,
      startIndex: j['start_index'] as int,
      anchorOffset: j['anchor_offset'] as int,
      items: rawItems == null
          ? const []
          : rawItems
                .map((e) => GalleryItem.fromJson(e as Map<String, dynamic>))
                .toList(),
      nextCursor: j['next_cursor'] as String,
    );
  }
}

class GalleryFolder {
  final String folderId;
  final String name;
  final int itemCount;
  final int latestUploadTime;
  final int coverMsgId;
  final int coverRevision;
  final String coverName;

  const GalleryFolder({
    required this.folderId,
    required this.name,
    required this.itemCount,
    required this.latestUploadTime,
    required this.coverMsgId,
    required this.coverRevision,
    required this.coverName,
  });

  factory GalleryFolder.fromJson(Map<String, dynamic> j) {
    return GalleryFolder(
      folderId: j['folder_id'] as String,
      name: j['name'] as String,
      itemCount: j['item_count'] as int,
      latestUploadTime: j['latest_upload_time'] as int,
      coverMsgId: j['cover_msg_id'] as int,
      coverRevision: j['cover_revision'] as int,
      coverName: j['cover_name'] as String,
    );
  }
}

class GalleryLocation {
  final String generation;
  final int index;
  final String cursor;

  const GalleryLocation({
    required this.generation,
    required this.index,
    required this.cursor,
  });

  factory GalleryLocation.fromJson(Map<String, dynamic> j) {
    return GalleryLocation(
      generation: j['generation'] as String,
      index: j['index'] as int,
      cursor: j['cursor'] as String,
    );
  }
}
