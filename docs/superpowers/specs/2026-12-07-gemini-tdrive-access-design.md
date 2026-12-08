# Gemini access to TDrive (project "tdrive") - Design

Date: 2026-12-07. Status: awaiting approval.

## Goal
Add TDrive as a third project on the existing Gemini MCP connector (mcp.shadmanrafid.pro.bd). Scope (approved by Shadman): the whole repo, including Go backend and Svelte frontend, not just flutter_app/.

## Facts
- Repo: /root/src/TDrive. Working branch: custom/flutter-gallery. Remotes: `fork` = Shadman9416/TDrive (ours), `origin` = jeetrex17/TDrive (upstream, never push).
- Areas: flutter_app/ (Flutter), Go (main.go, cmd/, internal/, backend/, mobilebridge/), frontend/ (Svelte 5/TS, vitest).
- No Telegram session on the VPS: live behaviour cannot be verified here; on-phone checks stay with Shadman.

## Decisions
1. New project `tdrive` in the PROJECTS map. Same 20 tools, same login; `project="tdrive"`.
2. Git is per-project: branch + remote come from config. tdrive pushes ONLY `custom/flutter-gallery` to remote `fork` (fast-forward, never force). Upstream `origin` and `master` are unreachable from the tool. app/api keep main/origin.
3. Jail: blocked read+write: .git, node_modules, keystores (*.jks, *.keystore, *.p12, key.properties), .env*, secret-looking names, built outputs (flutter_app/build, frontend/dist, bin/). Write-protected: .github/, AGENTS.md, build/android/ (signing/applicationId), flutter_app/pubspec.yaml, go.mod/go.sum, frontend/package*.json, Taskfile.yml, LICENSE.
4. Gate is per area, chosen by `run_gate(scope)`: flutter = `flutter analyze --no-fatal-infos` + `flutter test` in flutter_app/; go = `go build ./...`, `go vet ./...`, `go test ./...`; web = `npm run lint`, `npm test`, `npm run build` in frontend/ (no `npm install`: dependencies are not changeable by Gemini); all = every area. Default scope = areas touched by commits since the last push (falls back to all).
5. git_push requires a passing gate, on the exact HEAD, for every area touched by Gemini-authored commits being pushed; plus clean tree, fast-forward only, blocked-path guard on Gemini-authored commits, 5 pushes/hour.
6. ci_status / list_releases point at Shadman9416/TDrive. publish_release is NOT available for tdrive (its releases are built by a manual workflow with a changelog; Cody does those after Shadman's ok). Gemini may write flutter_app/changelogs/<N>.md.
7. Service sandbox: add /root/src/TDrive, /root/go, /root/.cache/go-build to ReadWritePaths; add go and node to the gate PATH. Gate environment stays free of secrets.

## Risks
- Go and npm gates run Gemini-written code on the VPS (same exposure as the Flutter gate today, with network access).
- Whole-repo write access includes the Go engine that talks to Telegram; a bad change can only be found on a phone, not here.
- A stray untracked file blocks pushes (tree must be clean): two briefs/ files exist today and will be dealt with first.

## Out of scope
Building or releasing APKs, touching upstream, changing dependencies or CI, restart/deploy (none exists for TDrive).
