# Muuzy Companion for Windows

1. Open **Muuzy-Companion.exe**. It includes Python and spotDL. The first server start downloads FFmpeg if it is missing.
2. Open **Pairing**, choose your Wi-Fi address, and click **Start Server**. If Windows asks, allow access on private networks.
3. Connect your iPhone to the same network. In Muuzy open **Search → Offline Downloader V2**, enter the address and six-digit pairing code shown on the PC, and tap **Pair**. You can also choose **Show Code on This iPhone**, then open **Pair from iPhone** on Windows and enter that code.
4. Search for a song or paste a Spotify track, album, or playlist link. Select tracks and tap **Download**. Keep the companion running until the transfers finish.

To run from source, install [Python 3.12](https://www.python.org/downloads/windows/) and open **Start Muuzy Companion.cmd** to install the dependencies and launch the app.

The **Commit** page shows a card for every transfer. An installed card means Muuzy confirmed that it saved the song on your iPhone. When a file has left the PC and the phone has not confirmed the save yet, its card shows **Awaiting iPhone**. Sending progress is based on the bytes sent by the companion. Completed transfer history remains on the PC between launches.

Use the matching iPhone update to send installation confirmations. An earlier iPhone build can still transfer songs, but its cards stay at **Awaiting iPhone** after the transfer.

Pairing lasts until the companion is stopped, restarted, or unpaired. The code is valid for one pairing and expires after ten minutes. The connection uses local HTTP, so use a private network you trust. Audio transferred to Muuzy is available in **Library → Downloads**.

Muuzy Companion is a separate app that uses the Web API of [spotDL v4.6.0](https://github.com/spotDL/spotify-downloader/tree/v4.6.0). spotDL is an MIT-licensed dependency. Its [license and copyright notice](https://github.com/spotDL/spotify-downloader/blob/v4.6.0/LICENSE) are included with the dependency. Spotify supplies track metadata and the companion uses spotDL’s configured audio source. Availability depends on those services.
