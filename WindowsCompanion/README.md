# Muuzy Companion for Windows

1. Install [Python 3.12](https://www.python.org/downloads/windows/) for Windows.
2. Extract this folder and open **Start Muuzy Companion.cmd**. First run installs spotDL and FFmpeg.
3. Choose your Wi-Fi address and click **Start**. If Windows asks, allow access on private networks.
4. Connect your iPhone to the same network. In Muuzy open **Search → Offline Downloader V2**, enter the address and six-digit pairing code shown on the PC, and tap **Pair**.
5. Search for a song or paste a Spotify track, album, or playlist link. Select tracks and tap **Download**. Keep the companion running until the transfers finish.

Pairing lasts until the companion is stopped, restarted, or unpaired. The code is valid for one pairing and expires after ten minutes. The connection uses local HTTP, so use a private network you trust. Audio transferred to Muuzy is available in **Library → Downloads**.

Muuzy Companion is a separate app that uses the Web API of [spotDL v4.6.0](https://github.com/spotDL/spotify-downloader/tree/v4.6.0). spotDL is a separately installed MIT-licensed dependency. Its [license and copyright notice](https://github.com/spotDL/spotify-downloader/blob/v4.6.0/LICENSE) are included with the installed package. Spotify supplies track metadata and the companion uses spotDL’s configured audio source. Availability depends on those services.
