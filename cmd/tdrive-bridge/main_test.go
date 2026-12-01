package main

import (
	"bytes"
	"context"
	"encoding/json"
	"testing"

	"TDrive/backend/mobilebridge"
)

type fakeEngine struct{ mobilebridge.GalleryReader }

func (fakeEngine) ActiveChannelID() int64 { return 0 }
func (fakeEngine) Close()                 {}

func TestRefusesWithoutDataDir(t *testing.T) {
	for _, args := range [][]string{nil, {"--data-dir", "x"}, {"--cache-dir", "x"}, {"--bogus"}} {
		if err := run(args, &bytes.Buffer{}, nil, func() {}); err == nil {
			t.Fatalf("args %v: want error", args)
		}
	}
}

func TestPrintsInfoLine(t *testing.T) {
	var out bytes.Buffer
	f := func(context.Context, string, string) (mobilebridge.Engine, error) { return fakeEngine{}, nil }
	if err := run([]string{"--data-dir", "d", "--cache-dir", "c"}, &out, f, func() {}); err != nil {
		t.Fatal(err)
	}
	var info mobilebridge.Info
	if err := json.Unmarshal(out.Bytes(), &info); err != nil || info.Port == 0 || len(info.Token) != 64 {
		t.Fatalf("bad info line %q: %v", out.String(), err)
	}
}
