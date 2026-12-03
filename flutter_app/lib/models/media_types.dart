/// The single source of truth for which file names count as photos or videos.
///
/// [photoExtensions] mirrors the engine's `thumbnail.IsImage` list
/// (backend/thumbnail/generate.go): only these can be decoded and served by
/// the image routes. HEIC/HEIF are deliberately absent: the engine cannot
/// render them, so they open in the details sheet (download / open with)
/// instead of a viewer that could only fail.
const photoExtensions = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};

/// Video containers the viewer streams.
const videoExtensions = {'mp4', 'mov', 'mkv', 'webm', 'm4v', '3gp', 'avi'};

/// Lower-case extension after the last '.', or '' if there is none.
String extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

bool isPhotoName(String name) => photoExtensions.contains(extensionOf(name));

bool isVideoName(String name) => videoExtensions.contains(extensionOf(name));
