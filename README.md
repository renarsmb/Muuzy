# Muuzy

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Muuzy-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="./Muuzy-light.png">
  <img alt="Muuzy logo" src="./Muuzy-light.png" width="240">
</picture>

Muuzy is an iPhone music player with customizable controls and themes. Its controls and tab bar use native iOS 26 Liquid Glass. Time Machine takes you through music from the 1970s onward and gives the player a look inspired by each decade.

## Run on iPhone

Open `Muuzy.xcodeproj` in Xcode 26 or later. Select the **Muuzy** scheme and an iPhone simulator running iOS 26 or later, then choose **Run**. To run on a physical iPhone, select your development team under **Signing & Capabilities**.

- In **Library**, use **Import Audio** to add tracks from Files. Muuzy keeps a local copy.
- In **Search**, browse the free music catalog or look up a local song, artist, release, or genre.
- In **Profile and Settings → Player Stage**, choose one of the three Now Playing styles.
- In **Home → Time Machine**, choose a decade or year. Tap a curated pick to search inside Muuzy.

## Choose a player stage

Tap the stack icon in **Now Playing** to switch between **Stage 1** with an inset cover, **Stage 2** with blurred artwork behind the cover, and **Stage 3** with full-bleed artwork. Muuzy remembers the selected stage.

Tap the Now Playing pill or swipe up on it to open the full player from Home, Library, or Search. Swipe down to dismiss it without interrupting playback. Home shows recent listening, popular releases, and Time Machine.

## Queue and background playback

After you start a song, iOS shows Muuzy’s playback controls on the Lock Screen and in Control Center. Playback continues when the app is in the background. From a song’s **…** menu, use **Play Next** to give it priority, **Add to Front** to put it before the regular queue, or **Add to End** to append it.

Open **Now Playing → Queue** to see what’s coming up, remove a song, turn on AutoMix, or stop playback. **Repeat Once** plays the current song one more time. **Repeat Song** repeats it until you change modes, and **Repeat Playlist** loops the playback queue. AutoMix blends consecutive imported or downloaded songs with a crossfade of up to four seconds.

## Mix a playlist

Open **Library → Playlist Mix**, create a playlist, and add songs from your local library. Use **Edit** to reorder the tracks. Each track pair has its own transition settings.

- **Transition Studio** shows both waveforms on a shared timeline. Drag the tail and cue handles or use precise trim sliders. Use a preset, set the overlap in seconds or bars, and preview the handoff before saving it.
- Shape the blend with volume curves, per-track gain and three-band EQ, and high-pass and low-pass sweeps. Estimated BPM and key are shown when available. Use **Match Tempo**, beat snapping, and **Reorder by Tempo & Key** to refine the timing and track order.
- **Make Editable Copy** saves another mix with its own order and transitions. **Render to Library** saves a separate AAC file in **Library → Downloads** with the trims, tempo, overlaps, and processing applied. Both actions keep the source audio files intact.

## Playback without a subscription

Muuzy plays full tracks from the Internet Archive’s Free Music Archive and Netlabels collections without an account. Open **Search**, choose a release, then play a track or use the download button to keep it offline in **Library**. Saved tracks can also be used in Playlist Mix. Release and track details show the artist and license.

This catalog focuses on independent and openly licensed releases. Home also features Spotify tracks through Spotify’s official player. Imported files are available offline.

### Offline listening and downloads

Turn on **Profile and Settings → Offline Mode** to play only songs already saved on your iPhone. To download a catalog track, search and tap the download arrow next to a song. Muuzy uses the system’s background download session and shows a toast when saving succeeds or fails.

For an audio file you can download from a website, open **Search → Download Browser**, visit the site, and start its download. Muuzy closes the browser when it detects a supported audio file. It uses the file’s title and artist tags when available, falls back to the filename, and attempts to save matching lyrics for offline use. Browser transfers depend on the site handing WebKit a downloadable audio file.

Find new downloads in **Library → Downloads** and **Files → On My iPhone → Muuzy → Music**.

### Manage songs and lyrics

Open **Profile and Settings → Manage Songs** to edit saved song details or swipe left to delete. Muuzy reads embedded artwork first and can look up missing covers for identified tracks while online.

Open **Edit Lyrics & Timing** from a saved song or Now Playing. Edit timestamps directly, import an LRC file, or play the song and use **Start**, **Beat**, and **End & Next** to mark timing from the playhead. **End & Next** scrolls to the next line. Tap **Save** to use the edited lyrics during playback.

### Offline Downloader V2

Start the [Windows companion](WindowsCompanion/README.md) on your PC. Pair Muuzy using the address and six-digit code. Then search or paste a Spotify link in **Offline Downloader V2**, select the tracks, and download them. Muuzy’s background transfer session queues both the companion’s conversion requests and the resulting audio files. Keep the companion running while transfers finish.

## Build from Windows

Once the project and workflow are on GitHub, open **Actions → iOS Build** to see the result of the latest build. The workflow runs on a GitHub-hosted Mac for pull requests and pushes to `main`. You can also run it manually from the Actions tab after the workflow is on the default branch.

This check compiles Muuzy for the iPhone Simulator. To install on a physical iPhone from Windows, a hosted Mac build can produce a signed release for TestFlight using an Apple Developer Program membership.

## Sideload from Windows

1. On GitHub, open an **iOS Build** run from a pull request in this repository. When the workflow is on the default branch, you can also choose **Run workflow** and leave **Build an unsigned IPA for a physical iPhone** enabled.
2. Open the completed run and download **Muuzy-unsigned-IPA** under **Artifacts**. Extract `Muuzy-unsigned.ipa` from the downloaded ZIP.
3. On Windows, use AltStore Classic to sign and install the IPA with your Apple Account. Follow the [AltStore Windows setup guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-classic/windows) and enable Developer Mode if your iPhone prompts for it. Muuzy requires iOS 26 or later.

A free Apple Account can sign the app for personal testing. Refresh the app through AltStore every seven days to keep that signing active.
