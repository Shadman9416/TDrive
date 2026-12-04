/// The single source of truth for which file names count as photos or videos.
///
/// Photo types the viewer opens. The engine serves only jpeg/png/webp (not
/// animated) as an ORIGINAL (`file.Service.Rendition`); for the rest (gif, bmp,
/// heic, heif, or a mis-named file) it answers 415 and the viewer falls back
/// to downloading the file and decoding it on the phone.
const photoExtensions = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'heic',
  'heif',
};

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
