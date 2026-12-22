<p align="center"><img src="docs/icon.png" width="160" alt="Rabbit Ears icon: a jellyfish on a wooden television"></p>

# Rabbit Ears

A small native Jellyfin client for the original iPad (iPad 1, armv7, iOS 5.1.1, jailbroken).
Objective-C with ARC, using only what iOS 5 has. Plain HTTP on your LAN: iOS 5 can't do modern HTTPS.
Tested against Jellyfin 12.4.0.

The app's program, folder and ID keep the project's first name, JellyOld.

## Screenshots

<table>
<tr>
<td align="center"><img src="docs/screenshots/home.png" width="260" alt="Home"><br>Home</td>
<td align="center"><img src="docs/screenshots/movies.png" width="260" alt="Movies"><br>Movies</td>
<td align="center"><img src="docs/screenshots/tv.png" width="260" alt="TV shows"><br>TV shows</td>
</tr>
<tr>
<td align="center"><img src="docs/screenshots/show.png" width="260" alt="A show’s page"><br>A show’s page</td>
<td align="center"><img src="docs/screenshots/livetv.png" width="260" alt="Live TV channels"><br>Live TV</td>
<td align="center"><img src="docs/screenshots/guide.png" width="260" alt="The Live TV guide"><br>The guide</td>
</tr>
<tr>
<td align="center"><img src="docs/screenshots/settings.png" width="260" alt="Settings"><br>Settings</td>
<td align="center"><img src="docs/screenshots/quickconnect.png" width="260" alt="Signing in with Quick Connect"><br>Quick Connect</td>
</tr>
</table>

## Features

**Browsing**
- Home, laid out like Jellyfin's: My Media, Continue Watching, Next Up, Favorites and Recently Added.
- Movies and TV as poster grids, sorted by name, date added, release date or rating, and filtered by genre,
  year or unwatched. Choices last until the app is closed.
- Movie pages with Play, Download, Watched, Favorite and Add to Playlist. Show pages list one season at a time.
- Collections (under My Media).
- Search finds movies, shows, collections and episodes. On Music it finds albums and songs; artists and
  playlists have their own tabs.
- Touch and hold for more actions. Swipe an episode to mark it watched.

**Video**
- Resume, watched status, and the next episode after a ten-second "Up Next" countdown.
- Choice of audio and subtitle tracks. Text subtitles are drawn by the app, with on/off and timing buttons;
  picture subtitles are burned in by the server.

**Music**
- Albums, artists and playlists, with a Now Playing screen, shuffle, repeat and a choice of backgrounds.
- Plays in the background, with lock-screen controls.
- MP3, AAC and CD-quality ALAC play as they are; everything else is converted to MP3.

**Live TV**
- A Live TV tab appears when the server has Live TV set up, and the same list is under My Media.
- Channels show what is on now, with a picture of it, or the channel's own logo if the server has one.
- A guide with channels down the side and the time along the top, scrolling both ways, and an Upcoming list.
- Tap a channel, or a programme that is on now, to watch.

**Playlists**
- Under Music > Playlists, or Playlists in My Media. Add from the touch-and-hold menu; swipe to remove.

**Downloads**
- Videos and music can be saved for offline use. Watch positions are sent back when the server is reachable.

**Settings**
- Video quality and audio bitrate, preferred languages, subtitle size, autoplay, storage and account.

## Install from a release

You need a jailbroken iPad 1 and a Jellyfin server on your network. Download the `.ipa` from the
[latest release](https://github.com/tranquilbigfoot/rabbit-ears/releases/latest), then use one of these.
The app is only ad-hoc signed.

**With AppSync:** install AppSync from Cydia, then install the `.ipa` with an installer such as `appinst`
or iFile. This route hasn't been tested.

**Over SSH:** this needs OpenSSH on the iPad. Change the default `alpine` password first. An `.ipa` is a zip
file, so unpack it and copy the app to `/Applications`:

    unzip RabbitEars-*.ipa -d RabbitEars
    ssh root@<ipad-ip> "rm -rf /Applications/JellyOld.app"
    scp -O -r RabbitEars/Payload/JellyOld.app root@<ipad-ip>:/Applications/
    ssh root@<ipad-ip> "chmod -R 755 /Applications/JellyOld.app && su mobile -c uicache"

Current Macs also need `-o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa` on `ssh` and `scp`.
Always remove the old copy first: iOS kills an app whose program was overwritten in place.
If the icon doesn't appear, respring or reboot.

## Build from source

This needs a Mac.

### 1. Set up the build tools

1. Install [Theos](https://theos.dev/docs/installation).
2. Put Apple's `iPhoneOS8.4.sdk` in `$THEOS/sdks`. Copy it from the Xcode 6.4 disk image
   (`Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk`).
   The 9.3 SDK from `theos/sdks` does not link for a 5.0 target.
3. Recent Xcode has no classic linker, which armv7 on iOS 5 needs. Unpack the Command Line Tools for
   Xcode 26.4.1 (`pkgutil --expand-full`), then copy `usr/bin/ld-classic` to `$THEOS/ld-classic/bin/`, and
   `usr/lib/libtapi.dylib` and `usr/lib/libswiftDemangle.dylib` to `$THEOS/ld-classic/lib/`.

### 2. Build

    export THEOS=~/theos
    make stage

The app is built at `.theos/_/Applications/JellyOld.app`. Two warnings are expected: that the toolchain
lacks `ld-classic`, and that `libroot.a` was built for a newer iOS.

### 3. Install on the iPad

Follow the **Over SSH** steps above, copying `.theos/_/Applications/JellyOld.app` in place of
`RabbitEars/Payload/JellyOld.app`. Copying the app is simpler than `make package`, because old `dpkg` on
iOS 5 may not read the .deb's compression.

## Sign in

The first time the app opens it shows a short introduction. Enter the server as `address:8096`, then your
Jellyfin username and password, or tap **Use Quick Connect** and type the code it shows into Jellyfin on a
device where you are already signed in. The user needs permission to transcode video, and ffmpeg must work
on the server.

## The code

| Files | What they do |
|---|---|
| `JFClient` | Requests to the server and stream addresses |
| `ItemListViewController` | Home, grids, lists, movie, show and collection pages, video playback |
| `JFPlayer`, `NowPlayingViewController` | Music |
| `JFDownloads`, `JFLocalServer` | Downloads, served to the player from the iPad itself |
| `JFPrefs`, `JFSettingsViewController` | Settings, including the video quality levels |
| `design` | SVG sources for the app icon; the PNG sizes are in `Resources` |
| `docs` | The pictures in this page |

## Known limits

- Live TV has no recording or reminders, and the guide covers the next twelve hours. A channel takes about
  twenty seconds to start and plays about twelve seconds behind live, because the iPad 1 can only keep up
  with a live stream if the server gets a head start. You can't pause or rewind it. Channels have no logo
  unless the server supplies one.
- Search shows at most 100 results.
- Playlists can't be renamed, reordered or deleted. After an episode in a video playlist, autoplay
  continues with the show, not the playlist.
- Music playback isn't reported to the server, so play counts don't change.
- Videos with several versions play the default one.
- The sign-in token is stored in the app's preferences: fine at home, not on a shared device.
