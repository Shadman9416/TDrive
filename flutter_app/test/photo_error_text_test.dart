import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/ui/photo_error_text.dart';

void main() {
  test('a mis-named file says what it really is', () {
    final t = explainPhotoFailure(
      fileName: '-62_121.jpg',
      originalStatus: 415,
      format: 'heic',
      previewStatus: 404,
      fallback: FallbackOutcome.cannotDecode,
    );
    expect(t, contains('named .jpg'));
    expect(t, contains('really a HEIC image'));
    expect(t, contains("your phone can't open this format"));
    expect(t, contains('info button'));
  });

  test('articles and animated formats read naturally', () {
    String f(String fmt) => explainPhotoFailure(
      fileName: 'a.jpg',
      originalStatus: 415,
      format: fmt,
    );
    expect(f('avif'), contains('an AVIF image'));
    expect(f('animated webp'), contains('an animated WEBP image'));
    expect(f('gif'), contains('a GIF image'));
  });

  test(
    'a supported-looking name with the same format explains the refusal',
    () {
      final t = explainPhotoFailure(
        fileName: 'a.gif',
        originalStatus: 415,
        format: 'gif',
        fallback: FallbackOutcome.tooBig,
      );
      expect(t, contains("can't show a GIF file"));
      expect(t, contains('over 30 MB'));
      expect(t, isNot(contains('named')));
    },
  );

  test('unknown format and failed download', () {
    final t = explainPhotoFailure(
      fileName: 'a.jpg',
      originalStatus: 415,
      fallback: FallbackOutcome.downloadFailed,
    );
    expect(t, contains('damaged'));
    expect(t, contains('download failed'));
  });

  test('other failures get a plain reason and a next step', () {
    String f(int? s, {int? p}) => explainPhotoFailure(
      fileName: 'a.jpg',
      originalStatus: s,
      previewStatus: p,
    );
    expect(f(404, p: 404), contains('no copy of this photo'));
    expect(f(404, p: 200), contains('could not find the original'));
    expect(f(413), contains('too large'));
    expect(f(423), contains('vault is locked'));
    expect(f(429), contains('limiting'));
    expect(f(409), contains('changed'));
    expect(f(503), contains("didn't respond"));
    expect(f(null), contains("didn't respond"));
    expect(f(500), contains('error 500'));
  });
}
