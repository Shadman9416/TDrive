package file

import (
	"bytes"
	"errors"
	"image"
	"image/color"
	"image/gif"
	"image/jpeg"
	"testing"
)

func TestSniffImageFormat(t *testing.T) {
	cases := map[string][]byte{
		"jpeg":      {0xFF, 0xD8, 0xFF, 0xE0, 0, 0},
		"png":       []byte("\x89PNG\r\n\x1a\n...."),
		"gif":       []byte("GIF89a...."),
		"bmp":       []byte("BM......"),
		"webp":      []byte("RIFF\x00\x00\x00\x00WEBPVP8 "),
		"tiff":      []byte("II*\x00...."),
		"heic":      []byte("\x00\x00\x00\x18ftypheic\x00\x00\x00\x00"),
		"avif":      []byte("\x00\x00\x00\x18ftypavif\x00\x00\x00\x00"),
		"iso-media": []byte("\x00\x00\x00\x18ftypisom\x00\x00\x00\x00"),
		"unknown":   []byte("hello world"),
	}
	for want, raw := range cases {
		if got := sniffImageFormat(raw); got != want {
			t.Errorf("sniff %q = %q, want %q", want, got, want)
		}
	}
}

func TestCheckedRenditionNamesTheRefusedFormat(t *testing.T) {
	// A ".jpg" that is really HEIC: undecodable, named by its header.
	_, err := checkedRendition([]byte("\x00\x00\x00\x18ftypheic\x00\x00\x00\x00junk"), "original", false)
	code, status := RenditionError(err)
	if code != "unsupported" || status != 415 || RenditionFormat(err) != "heic" {
		t.Fatalf("code %q status %d format %q err %v", code, status, RenditionFormat(err), err)
	}
	if !errors.Is(err, errPreviewNotSupported) {
		t.Fatal("must still match errPreviewNotSupported")
	}

	// A real GIF decodes but is not served as an original.
	var buf bytes.Buffer
	pal := image.NewPaletted(image.Rect(0, 0, 2, 2), color.Palette{color.Black, color.White})
	if err := gif.Encode(&buf, pal, nil); err != nil {
		t.Fatal(err)
	}
	_, err = checkedRendition(buf.Bytes(), "original", false)
	if _, status := RenditionError(err); status != 415 || RenditionFormat(err) != "gif" {
		t.Fatalf("gif: status %d format %q", status, RenditionFormat(err))
	}

	// A normal JPEG still passes.
	buf.Reset()
	if err := jpeg.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 4, 4)), nil); err != nil {
		t.Fatal(err)
	}
	if _, err := checkedRendition(buf.Bytes(), "original", false); err != nil {
		t.Fatalf("jpeg rejected: %v", err)
	}
	if RenditionFormat(errPreviewTooLarge) != "" {
		t.Fatal("no format expected for other errors")
	}
}
