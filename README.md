# Muuzy

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Muuzy-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="./Muuzy-light.png">
  <img alt="Muuzy logo" src="./Muuzy-light.png" width="240">
</picture>

Muuzy is an iPhone music player with customizable controls and themes. Its interface uses native Liquid Glass on iOS 26 and translucent materials on earlier supported versions. Time Machine takes you through music from the 1970s onward and gives the player a look inspired by each decade.

## Run on iPhone

Open `Muuzy.xcodeproj` in Xcode 16 or later. Select the **Muuzy** scheme and an iPhone simulator running iOS 17 or later, then choose **Run**. To run on a physical iPhone, select your development team under **Signing & Capabilities**.

- In **Home → Now Playing**, press play to hear the bundled original demo track, *Midnight Loop*.
- In **Library**, use **Import Audio** to add tracks from Files. Muuzy keeps a local copy.
- In **Search**, browse the free music catalog or look up a local song, artist, release, or genre.
- In **Profile and Settings → Customize Player**, pick a theme or accent and drag to reorder the playback controls.
- In **Home → Time Machine**, choose a decade or year. Tap a curated pick to search inside Muuzy.

## Edit the player

Tap the sliders button to open the full-screen editor. Select and drag elements on the canvas or use the inspector for precise placement, style, photos, and actions. Use **Preview** to try actions such as skipping or jumping ten seconds. Tap **Save** to apply, or hold it for **Save as Draft** and **Discard Changes**. Drafts and saved layouts are under **My Themes**.

Tap the Now Playing pill or swipe up on it to open the full player from Home, Library, or Search. Swipe down to dismiss it without interrupting playback. Home shows recent listening, popular releases, and Time Machine.

## Mix a playlist

Open **Library → Playlist Mix**, create a playlist, and add songs from your local library. Use **Edit** to reorder the tracks. Each track pair has its own transition settings.

- **Auto Crossfade** makes an equal-power blend of up to six seconds. Short clips use a shorter blend.
- Turn Auto Crossfade off to choose an equal-power or linear blend, a dip, or a cut. Choose a bass swap or filter rise for an overlap. Adjust how much of the first song to skip and where the second song enters.
- Check the cue markers on the waveforms. Enable **Match Tempo** and enter BPMs manually or use the estimates when available.
- Use **Preview Transition** to hear the handoff before playing the full mix.

## Playback without a subscription

Muuzy plays full tracks from the Internet Archive’s Free Music Archive and Netlabels collections without an account. Open **Search**, choose a release, then play a track or use the download button to keep it offline in **Library**. Saved tracks can also be used in Playlist Mix. Release and track details show the artist and license.

This catalog focuses on independent and openly licensed releases. It does not include Spotify’s or Apple Music’s subscription catalogs. The demo and imported files are also available offline.

## Build from Windows

Once the project and workflow are on GitHub, open **Actions → iOS Build** to see the result of the latest build. The workflow runs on a GitHub-hosted Mac for pull requests and pushes to `main`. You can also run it manually from the Actions tab after the workflow is on the default branch.

This check compiles Muuzy for the iPhone Simulator. To install on a physical iPhone from Windows, a hosted Mac build can produce a signed release for TestFlight using an Apple Developer Program membership.

## Sideload from Windows

1. On GitHub, open an **iOS Build** run from a pull request in this repository. When the workflow is on the default branch, you can also choose **Run workflow** and leave **Build an unsigned IPA for a physical iPhone** enabled.
2. Open the completed run and download **Muuzy-unsigned-IPA** under **Artifacts**. Extract `Muuzy-unsigned.ipa` from the downloaded ZIP.
3. On Windows, use AltStore Classic to sign and install the IPA with your Apple Account. Follow the [AltStore Windows setup guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-classic/windows) and enable Developer Mode if your iPhone prompts for it. Muuzy requires iOS 17 or later.

A free Apple Account can sign the app for personal testing. Refresh the app through AltStore every seven days to keep that signing active.
