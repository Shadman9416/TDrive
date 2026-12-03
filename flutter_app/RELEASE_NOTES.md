# TDrive Flutter (preview 0.1)

App ID: `com.jeetraj.tdrive.flutter`. It installs next to your current TDrive and does not touch it.

## What you can do
- Sign in with your Telegram phone number, the login code, and your 2-step password if you have one.
- Pick which of your drives to open, or create one.
- See Albums as cards with a cover picture, name and item count. Pull down to refresh.
- Open an album to see its photos as a grid, newest first. Videos have a small play icon.
- Photos outside any folder are under an "All photos" card.
- Thumbnails you have seen are saved on the phone (up to 1 GB) and stay after you close the app.
- Albums menu > "Clear thumbnail cache" shows the space used and empties it. Android's Clear cache does the same.

## Not in this preview
- Opening a photo full screen (planned next).
- Playing videos.
- The file manager (browse, upload, download, rename, delete).
- No timeline view, by design: albums only.

## What to test on your phone
1. Does it install and open? (First real run of the engine on Android.)
2. Does sign-in work with your real account?
3. Do your albums and thumbnails appear, and does scrolling feel smooth?
4. Close the app and reopen: do thumbnails appear faster?
5. Clear the cache from the menu: do thumbnails come back?

## Known limits
- Never tested on a real phone or with a real Telegram account until now.
- Android may clear the app's cache itself when storage is very low, so some thumbnails may download again.
- 64-bit ARM phones only.
- Nothing here changes the current TDrive app.

## Update: first-time drive setup and Telegram rate limits

Fixes the "context deadline exceeded" error seen when choosing a big drive.

- Choosing a drive now starts the first-time history read in the background with no
  time limit. The screen shows "Setting up your drive" with progress. Reopening the
  app while it runs shows the same progress instead of starting over.
- If Telegram asks the app to slow down, the setup screen says so and counts down.
- Thumbnails: at most 6 requests at once, a tile that scrolls away before loading
  never asks Telegram, and recently seen thumbnails are kept in memory.
- If Telegram limits thumbnail downloads, the grid pauses all loading for the time
  Telegram asked for and shows "Telegram is limiting requests", then continues.
- Rate-limit pauses are written to the log (look for "tdrive: Telegram rate limit").
- Not tested on a real phone: real Telegram rate limits only show up on a real account.

## Update: photo and video viewer, settings

- Tap a thumbnail to open it full screen. Swipe for the next or previous item, pinch to
  zoom photos, tap once to show or hide the top bar.
- Videos show a poster and a play button. Nothing is downloaded until you tap play.
  Seeking works. Swiping away or closing stops the video and frees the stream.
- A video that Telegram sent without a thumbnail shows a video icon instead of a broken box.
- New Settings page (gear icon in Albums): thumbnail cache size and clear, switch drive,
  sign out, app version, and how many rate-limit pauses happened this session.
- Sign out wipes the saved Telegram session. The app then asks you to close and reopen it.
- Android: plain HTTP is now allowed to the on-device engine only (needed by the video player).

What to test: open a photo, pinch, swipe; play a video, seek, swipe away mid-play; open a
video with no thumbnail; Settings > Switch drive; (last) Sign out.

Not tested on a real phone yet: video playback and codec support (some formats such as
certain .mkv files may not play), and sign out.
