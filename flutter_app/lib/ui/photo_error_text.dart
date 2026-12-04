/// Why the app could not try to open a refused photo on the phone itself.
enum FallbackOutcome {
  /// The phone-side fallback did not apply (the failure was not a 415).
  notTried,

  /// The file is over the size the fallback will download just to view.
  tooBig,

  /// The download did not start or did not finish (busy, offline, failed).
  downloadFailed,

  /// The file arrived but the phone cannot decode it either.
  cannotDecode,
}

/// A plain-English explanation of why a photo failed, for the viewer's error
/// screen. The raw status codes stay on a separate small line for support.
String explainPhotoFailure({
  required String fileName,
  int? originalStatus,
  String? format,
  int? previewStatus,
  FallbackOutcome fallback = FallbackOutcome.notTried,
}) {
  switch (originalStatus) {
    case 415:
      return _unsupported(fileName, format, fallback);
    case 413:
      return 'This photo is too large for the viewer. Tap the info button to '
          'download it or open it in another app.';
    case 423:
      return 'This photo is encrypted and the vault is locked. Unlock the '
          'vault, then tap Retry.';
    case 429:
      return 'Telegram is limiting requests right now. Wait a moment, then '
          'tap Retry.';
    case 409:
      return 'This photo changed after the list loaded. Go back and open it '
          'again.';
    case 404:
      return previewStatus == 404
          ? 'The server has no copy of this photo, neither the original nor a '
                'preview. It may have been deleted or not finished uploading.'
          : 'The server could not find the original photo.';
    case 503:
    case 504:
    case null:
      return "The server didn't respond. Telegram may be busy or you may be "
          'offline. Wait a moment, then tap Retry.';
    default:
      return 'The server answered with error $originalStatus. Tap Retry, or '
          'use the info button to download the file.';
  }
}

String _unsupported(String fileName, String? format, FallbackOutcome fb) {
  final ext = _extension(fileName);
  final parts = <String>[];
  final real = format?.trim().toLowerCase();
  if (real == null || real.isEmpty || real == 'unknown') {
    parts.add(
      "The server can't read this image. It may be damaged, or not really a "
      'photo.',
    );
  } else if (_sameFormat(real, ext)) {
    parts.add(
      "The server can't show ${_withArticle(real)} file in the "
      'viewer.',
    );
  } else {
    final named = ext.isEmpty
        ? 'This file'
        : 'This file is named .$ext, but it';
    parts.add(
      '$named is really ${_withArticle(real)} image, which the '
      "server can't show.",
    );
  }
  parts.add(switch (fb) {
    FallbackOutcome.tooBig =>
      "It is over 30 MB, so the app didn't try to open it on your phone.",
    FallbackOutcome.downloadFailed =>
      'The app also tried to download a copy to open on your phone, but the '
          'download failed.',
    FallbackOutcome.cannotDecode =>
      "The app downloaded a copy, but your phone can't open this format "
          'either.',
    FallbackOutcome.notTried => '',
  });
  parts.add('Tap the info button to download it or open it in another app.');
  return parts.where((p) => p.isNotEmpty).join(' ');
}

String _extension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

bool _sameFormat(String real, String ext) {
  String norm(String s) => s == 'jpg' ? 'jpeg' : s;
  return norm(real) == norm(ext);
}

/// "a HEIC", "an AVIF", "an animated WEBP". Format names come lower-case from
/// the engine; the type is shown upper-case except the word "animated".
String _withArticle(String format) {
  final shown = format.startsWith('animated ')
      ? 'animated ${format.substring(9).toUpperCase()}'
      : format.toUpperCase();
  final vowel = RegExp(r'^[AEIOUaeiou]').hasMatch(shown);
  return '${vowel ? 'an' : 'a'} $shown';
}
