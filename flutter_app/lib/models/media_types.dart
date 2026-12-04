/// The single source of truth for which file names count as photos or videos.
///
/// [photoExtensions] are the formats the engine serves as an ORIGINAL
/// (`file.Service.Rendition`, kind "original": decoded format must be jpeg,
/// png or webp, non-animated). GIF and BMP thumbnail fine but their originals
/// come back 415, and HEIC/HEIF cannot be rendered at all, so those open the
/// details sheet (download / open with) instead of a viewer that could only
/// fail.
const photoExtensions = {'jpg', 'jpeg', 'png', 'webp'};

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
