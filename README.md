# SwipeClean

An Android app that makes cleaning your phone quick:

1. **Swipe through your gallery.** Oldest photos first, in batches (100 by default).
   Swipe right to keep, left to trash, up to skip; tap to zoom. Undo the last swipes.
   Your batch is saved, so **Continue** picks up where you stopped. Photos you swipe
   left wait on a **Review** screen until you send them to Android's own Trash
   (Android 11+), where they stay restorable for 30 days.
2. **Events and look-alikes.** Photos taken or received close together (a wedding, a
   party) are grouped into events. Inside an event, similar shots are stacked. Tap the
   keepers, or use "Keep best", then trash the rest at once. "Received only" shows just
   the photos that came from WhatsApp, Telegram, Downloads and similar apps.
3. **Deep storage clean.** Scans every folder and sorts what it finds into piles,
   biggest first: large files, WhatsApp videos, images, voice notes, documents and
   statuses, Telegram files, old downloads, APKs, screen recordings, screenshots, old
   documents, archives, exact duplicates (checked by MD5) and empty folders.
4. **Files bin.** Files removed from the scan are moved to a hidden folder
   (`.SwipeCleanBin`) and kept for 30 days, so you can restore them. The space is freed
   when the bin is emptied.

Everything runs on the phone. Nothing is uploaded.

## Build the APK with GitHub Actions

Every push to `main` builds the app (about 7 minutes, see the **Actions** tab) and
publishes it under **Releases** on the repo page. Open the latest release on your
phone, download `SwipeClean.apk` and open it to install or update.

Every build is signed with the same key (kept in the Actions cache, or in the
`SIGNING_KEYSTORE_B64` secret if you add one), so new versions install over old ones.
A scheduled run every 3 days keeps the cached key from expiring.

The workflow runs `flutter create` first to generate the standard Android files
(Gradle, icons, styles); it never overwrites the files in this repo.

## Build locally

```bash
flutter create --org com.swipeclean --project-name swipe_clean --platforms android .
flutter pub get
flutter run            # or: flutter build apk --release
```

## Permissions

- **Photos and videos**: to show and trash gallery items.
- **All files access**: only for Deep storage clean, to read every folder. Google Play
  restricts this permission, which is fine for a personal APK.

## Limits

- Since Android 11, apps can't read other apps' private folders (`Android/data`).
  Clear those from *Settings › Apps › [app] › Storage*.
- Photos in Android's Trash still use space until the Trash is emptied (from your
  Gallery app, or automatically after 30 days).
