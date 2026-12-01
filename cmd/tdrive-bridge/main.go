// Command tdrive-bridge runs the mobile bridge on a desktop for development.
// It requires explicit data and cache directories so it can never open a real
// drive by accident.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"syscall"

	"TDrive/backend/mobilebridge"
)

func main() {
	if err := run(os.Args[1:], os.Stdout, nil, waitForSignal); err != nil {
		fmt.Fprintln(os.Stderr, "tdrive-bridge:", err)
		os.Exit(1)
	}
}

func waitForSignal() {
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, os.Interrupt, syscall.SIGTERM)
	<-ch
}

func run(args []string, out io.Writer, f mobilebridge.EngineFactory, wait func()) error {
	fs := flag.NewFlagSet("tdrive-bridge", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	dataDir := fs.String("data-dir", "", "data directory (required)")
	cacheDir := fs.String("cache-dir", "", "cache directory (required)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *dataDir == "" || *cacheDir == "" {
		return errors.New("--data-dir and --cache-dir are required")
	}
	_, info, err := mobilebridge.StartEngine(*dataDir, *cacheDir, f)
	if err != nil {
		return err
	}
	defer mobilebridge.StopEngine()
	if err := json.NewEncoder(out).Encode(info); err != nil {
		return err
	}
	wait()
	return nil
}
