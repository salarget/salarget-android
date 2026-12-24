# Salarget — Android Flutter source

Premium English-only Android downloader UI using the approved Salarget logo and purple / electric-blue / cyan palette.

## Included
- Premium dark home, downloads and settings screens.
- Smart clipboard detection while the app is foregrounded or resumed, plus a manual Paste button.
- Direct downloadable media/file URLs (MP4, audio, images and downloadable attachments).
- Google Drive shared-file URL normalization for files whose owners permit downloading.
- Download progress, cancellation, unique filenames, local history, open/share/delete actions.
- GitHub Actions workflow at `.github/workflows/android-apk.yml` to build an APK in the cloud.

## Important source limitation
A social post/reel/story URL is normally a webpage, not a direct media file. This source does **not** claim that Facebook, Instagram, TikTok, WhatsApp Status or Threads URLs can all be downloaded. Each service requires its own permitted official API or user-authorized workflow, and some do not expose a public download API. The app downloads only when a source exposes an actual downloadable file and permits access. It does not bypass private accounts, logins, DRM, paywalls or platform controls. For Google Drive, the file owner must enable downloading.

## Build an APK using GitHub Actions
1. Create a GitHub repository (for example `salarget-android`).
2. Extract this ZIP on your computer.
3. Upload the **contents inside the `Salarget` folder** to the repository root (not the outer folder itself).
4. Commit the upload to the `main` branch.
5. Open the repository's **Actions** tab. Select **Build Salarget Android APK** and, if needed, click **Run workflow**.
6. Wait for the workflow to finish successfully. Open the completed run and download the `salarget-android-apk` artifact.
7. Extract the downloaded artifact ZIP; it contains `app-release.apk`.

The first cloud build downloads Flutter and Android build dependencies on GitHub's servers, not your PC. You still need to download the final APK artifact to install it on your phone.
