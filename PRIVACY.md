# Consolation App - Privacy Policy

**Last updated:** November 16, 2026 (Consolation 2.0)

## Summary

Consolation does not collect, transmit, or share any personal data. Everything stays on your device.

The one exception you can reach is a YouTube link: it plays in YouTube's own embedded player, which connects to Google under Google's terms (see [YouTube links](#youtube-links)).

## Data Collection

**We collect nothing.** Consolation does not:

- Collect personal information
- Make network calls to anywhere you don't explicitly configure
- Use analytics, crash reporting services or tracking
- Communicate with any servers you don't add as a source or play as a URL

## What Consolation Reads

Consolation only reads its own settings, the video and audio from a capture card you connect, and the video and metadata from the sources you add.

## Capture Cards

Video and audio from a capture card stay on your device and are transient: Consolation never records, saves, streams or analyzes them. It uses the camera and microphone permissions only to show and play the capture card you choose.

## Network Connections

Consolation makes no network connections until you add a source or play a stream URL, and then it connects only to the tuners, servers and stream URLs you add or play. It searches your local network for tuners only when you ask. A YouTube link is the one exception: its player also connects to Google's hosts, listed below. If you use only a capture card, Consolation makes no network connections at all.

### The over-the-air guide

Broadcasters send a program guide (titles, times and descriptions for about twelve hours) along with their signal. When a tuner you added delivers a station group's whole signal, Consolation reads that guide on your device to fill the Live TV grid. With Settings › Live TV › "Read the guide over the air" on (the default), it also tunes each station group for about 20 seconds to read it, while Consolation is open and nothing plays, when what it knows about a channel runs out within eight hours, and only when enough tuners are free; channels a library server or XMLTV guide already covers are skipped. This connects only to your own tuner. The guide is kept on your device (in Consolation's caches, which the system may clear) so the grid has titles at the next launch, and is never sent anywhere.

### An XMLTV guide address

If you give Settings › Live TV the address of an XMLTV guide, Consolation fetches that document while the Live TV pane shows, at most every twelve hours, and only from that address. It sends nothing but the request itself; once it has a copy, the request asks only whether the document changed (ETag, Last-Modified). The document (plain or gzipped, up to 512 MB) and the programs it lists for your channels are kept on your device, in Consolation's caches, so a relaunch needs no request. Changing or clearing the address deletes them.

### Library servers (Bullpen)

When you add a Bullpen server, Consolation reads its catalog, library, channels (with what is on them now and next) and recordings (including the commercial breaks it found in a recording you play), and plays its streams, only from the address you added. While the Live TV pane shows, it also reads that server's guide (about twelve hours of programs for its channels) to fill the grid. "Find Servers on This Network" browses your local network for Bullpen servers (Bonjour) only when you choose it. A server's catalog can link artwork or media on other hosts; Consolation doesn't load artwork from any host but the server's own, so a card without it shows a generated picture instead. Consolation sends a server nothing about you beyond the requests themselves. The only changes it asks a server to make are the ones you choose in the player's Record menu or in a program's details in the Live TV guide: recording a program, recording a series, stopping or cancelling a recording, or recording more of it. Each sends that server the channel and the program, and only that server. While Consolation is in front, it keeps one connection open to each Bullpen server you added, over which the server says when a recording starts or ends or its library changes; it only listens, and the connection closes when Consolation leaves the foreground.

A Bullpen server may ask you to sign in. Its owner chooses the sign-in provider (an OpenID Connect server, often the Bullpen server itself or another one on the same network), and Consolation connects to that provider only when you choose Sign In, and afterwards to renew the sign-in. You sign in on the provider's own page: in a private browser sheet on Mac, iPad and iPhone, or on another device with a code on Apple TV. Consolation never sees your password. It keeps the sign-in (a refresh token) in the Keychain on this device and removes it when you sign out or remove the server; the access token goes only to that Bullpen server. A bookmark to a YouTube video plays as described under [YouTube links](#youtube-links).

### YouTube links

On Mac, iPad and iPhone, a YouTube link you play in Quick Play, from Home's Quick Play History shelf, or from a Bullpen bookmark plays in YouTube's own embedded player (the YouTube IFrame Player API, through the open-source YouTubePlayerKit library). Consolation never downloads or extracts the video itself, and connects to YouTube only when you play a YouTube link.

While the player is open, it connects to Google, not to anything you added:

- `www.youtube.com` (the player and its script)
- YouTube's video servers (`*.googlevideo.com`) and image hosts (`i.ytimg.com`, `*.ggpht.com`)
- Google's script, font, ad and measurement hosts that YouTube's player loads (for example `www.gstatic.com`, `fonts.googleapis.com`, `googleads.g.doubleclick.net`, `static.doubleclick.net`, `www.google.com`)

What YouTube and Google collect there is governed by [Google's Privacy Policy](https://policies.google.com/privacy) and [YouTube's Terms of Service](https://www.youtube.com/t/terms), not by Consolation. To limit it, Consolation gives each video its own temporary website data that is never saved, so no YouTube cookies or storage outlive the player, and you aren't signed in to YouTube. Consolation gives YouTube only the video's ID, its start time and the app's identifier as the player's origin (YouTube requires embeds to identify themselves), and shows nothing over YouTube's player. Videos stop when you leave Now Playing; there is no background or audio-only playback. A YouTube link you click inside the player (the video's title, the YouTube logo, a channel) opens in your browser; other addresses the player tries to open are dropped.

On Apple TV, which can't show the embedded player, Consolation asks the YouTube app to open the video, if it's installed, and makes no connection itself.

### Plex Media Server

When you add a Plex server, Consolation connects only to the address you added, on your own network: it never contacts plex.tv, Plex's relays or any other Plex service, and it plays files directly rather than through Plex's transcoder. If you enter a Plex token, it is kept in your device's Keychain and sent only to that server, in a request header, never in a web address. Each request names the app and a random identifier made for this install, as Plex servers expect. "Find Plex Servers on This Network" browses your local network (Bonjour) only when you choose it. Consolation doesn't change anything on the server.

## Data Storage

Consolation stores its settings, including the sources and other settings you configure. No data leaves your device except for standard video transmission protocols that you initiate.

Quick Play history stays on your device and can be cleared in Settings. For a local file you chose, the history also keeps a bookmark, the system's permission for Consolation to open that file again; clearing the history removes it.

Where you stopped in videos that aren't live (for Home's Continue Watching) also stays on your device, never for live channels. Positions of Quick Play videos are kept only while Quick Play history is on, and clearing the history removes them. Home keeps a copy of its shelves in your device's caches so it can show them at once. It holds channel and video names and the names of the servers they come from, never full stream addresses or passwords. A Quick Play video's name is the last part of its address; Consolation shows the server's name instead when that part looks like a token, but it can't recognize every token, which is one reason the Quick Play History shelf is off by default.

Logo Watch (the player's "Auto-detect Logos for Muting" and "Mark a Logo by Hand") analyzes the picture on your device to find logos and to decide when to mute. It saves only where each logo it found or you marked sits and the outline of its edges, never a picture, under the channel or, for a stream address, a hash of the address without its query. "Remove Logo Watch" in the same menu deletes what was saved for the channel. Nothing about it leaves your device.

## Changes

We may update this policy occasionally, but will never snoop on you or collect analytics. The "Last updated" date at the top reflects the latest version.

## Contact

Questions? Open an issue at [github.com/centennial-oss/consolation-apple/issues](https://github.com/centennial-oss/consolation-apple/issues).

For more info, see [centennialoss.org/privacy](https://centennialoss.org/privacy/).
