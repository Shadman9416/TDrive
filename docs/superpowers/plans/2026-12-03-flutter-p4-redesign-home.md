# Flutter P4: Dark glass redesign + Home screen

> Execute with superpowers:subagent-driven-development; implementer for new files = agy (flash/hydrogen), glue by orchestrator.

**Goal:** Restyle the existing screens (albums, album grid, viewer, video, settings) to the approved mockup (https://cline.shadmanrafid.pro.bd/tdrive/app/01-redesign/) and add a Home tab built only from data the app already has. One build (preview 5), includes commit fa1583a fixes.

**Scope:** restyle existing screens only. NOT in scope: multi-select, favourites, Info action, scrubber rail, new settings rows, memories, continue-watching.

## Tokens (from mockup)
bg #0A0C12, surface #141826, surface2 #1B2032, border #232940, text #F2F4FA, muted #8A92AD, accent #5A8DFF, danger #FF6B81. Card radius 20, tile radius 6, glass = rgba(20,24,38,.72) + blur 22 + 1px white 8% border.

## Global constraints
- No new pubspec deps. Dark theme only. Keep all existing widget Keys and visible texts that tests use.
- Existing 94 tests must keep passing; update only where a restyle changes a finder.
- Gates (orchestrator runs): `dart format --set-exit-if-changed lib test`, `flutter analyze`, `flutter test`.

## Review Focus
- Home with 0 items / 0 albums shows empty states, no crash.
- Home Recent strip with video items shows badge, taps open the viewer at the right index.
- Image session loading/error on Home shows retry, not blank.
- Nav bar must not cover last grid row (bottom padding).
- Back from viewer/album returns to the same tab.

## Tasks
1. **Theme + tokens** (orchestrator): `lib/ui/theme.dart` (`AppColors`, `buildTheme()`), wire in `main.dart`.
2. **Shell** (orchestrator): `lib/ui/app_shell.dart` IndexedStack + floating glass nav (Home, Photos, Albums, Settings); RootGate `ready` -> `AppShell`. Screens get `embedded` flag (hide back/settings button).
3. **Home** (agy, NEW file `lib/ui/home_screen.dart`): greeting + item count, Recent strip (first 12 items of main timeline), Videos strip (videos among loaded first page, hidden if none), Albums row, storage card (cacheUsageProvider) linking to Settings tab. Providers in `lib/state/home_providers.dart` written by orchestrator.
4. **Photos tab** (orchestrator): main timeline via GallerySource in `lib/ui/photos_screen.dart`, reuse MediaGrid.
5. **Restyle media_grid, albums_screen, album_screen** (agy, one file per run): tiles radius 6/gap 3, video badge pill with duration-less play icon, album cards radius 22 with name and count, header large title.
6. **Restyle viewer + video chrome + settings** (agy, one file per run): glass top bar and bottom bar, settings cards (cache card, account actions, red sign-out).
7. **Gate, review, commit, report.** Push/build only on Shadman's ok.
