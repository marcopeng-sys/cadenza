<h1 align="center">Cadenza</h1>

## Marco Preview 1 · iPod touch 2G

**[Download the ARMv6 DEB](https://github.com/marcopeng-sys/cadenza/releases/download/v1.7.2-marco-preview.1/Cadenza-Marco-Preview-1-armv6.deb)** · [Release & SHA-256](https://github.com/marcopeng-sys/cadenza/releases/tag/v1.7.2-marco-preview.1) · [Installation guide](https://github.com/marcopeng-sys/cadenza/blob/v1.7.2-marco-preview.1/PREVIEW.md)

An **unofficial standalone preview** based on [Cadenza 1.7.2 by georgewoodall82](https://github.com/georgewoodall82/cadenza/tree/v1.7.2). This build targets **jailbroken iPod touch (2nd generation), ARMv6, iOS 4.2.1**. It includes its own background playback service and does not require the original Cadenza app.

- **Better playback controls:** optional on-screen volume slider, audio format details, per-song resume, and repeated 15-second seeks by holding Previous or Next.
- **Easier library browsing:** favorites, playlists, recent playback history, and shuffle that pushes some recently played tracks later in the queue.
- **Safer song cleanup:** move songs to Trash and restore them later. Single-song albums have heart and bin buttons; multi-song albums let you select individual tracks.
- **Same music folder:** keeps using `/var/mobile/Media/Music`, so you don’t have to re-upload your files.

### Development update · December 23, 2026

**Human-in-the-loop AI music tagging** is now working on a real iPod touch 2G in Marco Preview 1.8. Tap `AI?` in Now Playing to flag a track you suspect is AI-generated, then review your selections under **Songs → AI Marked**. Tap again or choose Unmark to undo. Marking is local and reversible: no automatic detection, cloud analysis, or audio file deletion. This is a personal listening-library label, not a claim about a track's actual origin.

**Availability:** Preview 1.8 has passed the author's initial real-device feature test; broader persistence and playback regression testing are pending. The public download above remains Preview 1. The new feature is not yet in that downloadable DEB.

An old iPod with a very modern problem: curate the music you love, by ear, on the device you already own.

[Follow development and report feedback](https://github.com/marcopeng-sys/cadenza/issues).

Lock-screen next-track and Bluetooth headset buttons are **not supported in this preview**.

### Preview on a real iPod

<p align="center">
  <a href="docs/screenshots/marco/preview-on-device.webp"><img src="docs/screenshots/marco/preview-on-device.webp" width="780" alt="Now Playing with the optional volume slider below the playback buttons, Selected Songs with batch actions, and the Trash restore screen on an iPod touch"></a>
</p>

*Left to right: Now Playing with the optional volume slider below the playback buttons, batch actions for selected songs, and the recoverable Trash.*

Turn the slider on under **Settings → Interface → Show Volume Slider**.

<p align="center">
  <a href="docs/screenshots/marco/preview-album-actions.webp"><img src="docs/screenshots/marco/preview-album-actions.webp" width="280" alt="Single-song album screen with heart and Trash buttons at the top right"></a>
</p>

*On a single-song album page, the heart and bin act on that one song. Photos are lightly retouched for clarity.*

---

## About the original Cadenza

<p align="center"><b>A fast, beautiful, gapless music player for iPhone and iPod touch, on every iOS from 4.2.1 to 17.</b><br>
Apple-Music-style UI &middot; MP3, AAC / ALAC (M4A), Opus and FLAC &middot; keeps playing in the background &middot; under 2 MB</p>

<p align="center">
  <img src="docs/screenshots/albums.png" width="300" alt="Cadenza: the Albums page with Recently Played and Recently Added shelves">
</p>

An old iPhone or iPod touch makes a great pocket music player, but the stock Music app is slow on old iOS and has no idea
what Opus or FLAC is. Cadenza is a from-scratch player for these devices. It was designed on the slowest device that
runs it, an iPod touch 2G (a 532 MHz ARM11 with 128 MB of RAM), so on anything newer it just flies.

It needs either a **jailbreak** or **[TrollStore](https://github.com/opa334/TrollStore)** (which installs apps without a
jailbreak on some iOS versions, see [Option 4](#option-4-no-jailbreak-the-ipa-with-trollstore)).

## Highlights

* **iOS 4.2.1 up to iOS 17.0, on iPhone and iPod touch.** One download covers both the 32-bit devices (iOS 4.2.1 to
  10.3.3) and the 64-bit ones (iOS 7.0 to 17.0). Every screen size is supported, from the 3.5-inch iPhone 4 to the
  6.7-inch iPhones with the Dynamic Island, including the notch and the home indicator.
* **Extremely smooth.** Every list row is a single flat view that draws itself, covers are decoded once off the main
  thread and cached as tiny thumbnails, and nothing blurs or casts a shadow while you scroll. Scrolling a big album
  grid stays smooth even on a 2G.
* **Gapless playback** for Opus and FLAC albums played in order. The next track is opened ahead of time and joined with
  sample accuracy, so live albums and DJ mixes are seamless.
* **Equalizer** (Settings -> Equalizer): 5 or 10 bands (5 by default), off by default, presets (Rock, Bass Boost, Vocal, ...)
  and your own saved presets. Cheap enough for a 2G: a flat or switched-off equalizer costs nothing, and boosts lower the
  volume a little so loud songs do not clip.
* **Plays what you actually have.** **MP3**, **AAC and Apple Lossless** (`.m4a` / `.m4b`, decoded by the OS's own codecs, so
  they cost no extra code), **Opus** (`.opus`, with a bundled libopus: CD-like quality at a fraction of the size, which
  matters on a small device) and **FLAC** (`.flac`, up to 24 bit / any sample rate).
* **Finds your iTunes music.** Songs synced with iTunes (`/var/mobile/Media/iTunes_Control/Music`) show up in the library
  too. Settings > Include iTunes Music turns that off.
* **Beautiful.** An Apple-Music-inspired interface with big artwork, a colour-tinted Now Playing sheet,
  a scrubber, shuffle / repeat and an Up Next queue. Tap the cover on the Now Playing sheet to open the album, or the
  artist name to open the artist.
* **Themes.** *Apple Music Dark*, *Apple Music Light* and a glossy *Frutiger Aero* (Windows 7 style glass buttons, bars
  and progress tubes). Pick one in Settings > Appearance > Theme. Themes cost nothing at run time, so they are as
  smooth as the default on the slowest device, and more are easy to add (see DEVELOPMENT.md).
* **An Albums page made for big libraries.** Shelves of covers on top (*Recently Played*, *Recently Added*, *Discover*,
  *Heavy Rotation*, a throwback like *From the 90s*), a **Random** button that plays a random album, then your whole
  library as a cover grid or an indexed list with sticky letter headers, an A-Z / decade index, sorting, and a global search (tap any search bar) that groups matches under Artists, Albums and Songs.
* **An artist page with Top Songs.** A picture and name, a **Shuffle** that favours the artist's most popular songs (or
  plays everything evenly, your choice in Settings > Playback), and Home / Songs / Albums tabs. Top Songs follow Deezer's
  ranking (matched to the files you own) and fall back to your most played tracks offline. Songs sort by popularity,
  plays or A-Z; albums show their year, as a list or a grid (Settings > Interface). Artist pictures and rankings come from
  Deezer's public API, are cached on the device, and Settings > Other > Download Metadata turns that off. If it picks the
  wrong artist, choose the right one by hand from the picture menu.
* **Synchronised lyrics**, Apple-Music style: tap the speech-bubble button on the Now Playing sheet and the cover gives way to big
  bold lyrics that follow the song, the current line bright and the others dim, in the colours of your theme. Tap a line
  to jump to it, drag to read ahead (it follows the song again after a moment). Cadenza looks for a `.lrc` file with the
  same name as the song (`Song.mp3` -> `Song.lrc`, any letter case), then for lyrics inside the file (MP3, Opus, FLAC and M4A tags), then for a
  `.txt` file. With Settings > Other > Download Metadata on, songs with none are looked up on [lrclib.net](https://lrclib.net)
  (synchronised lyrics when they have them, plain text otherwise) and kept on the device. Downloading needs TLS 1.2, so it
  works on iOS 5 and later; your own `.lrc` files work everywhere.
* **Settings in tabs.** Overview, Playback, Interface and Other.
* **Keeps playing when you press Home**, on every iOS version. Anything that multitasks uses iOS multitasking; the few
  old devices that cannot (an iPod touch 2G on iOS 4.2.1) get a tiny background service installed automatically.
* **Lock-screen and Control Center info** with cover art (iOS 5+), headphone-remote controls, pause on unplug,
  call / alarm interruption handling. It remembers your queue and position.
* **Reads your tags properly.** ID3v1 / v2.2 / v2.3 / v2.4 (MP3), Vorbis comments (Opus, FLAC) and MP4 atoms (M4A), embedded cover art or
  a `cover.jpg` / `folder.jpg` in the folder, multi-disc albums with "Disc N" headers.
* **Tiny.** 450 KB to 600 KB depending on the build (1.6 MB for the one file that fits everything). It fits on the
  cramped system partition of an old iOS 4 install.
* **Free and open source (MIT).**

## Which iOS versions

| iOS version | What runs | Background playback | Install with |
|-------------|-----------|---------------------|--------------|
| 4.2.1 - 6.1.6 | 32-bit build (ARMv6 / ARMv7): iPod touch 2G - 4G, iPhone 3GS - 4S | iOS 4.2.1 on a device that cannot multitask uses the background service (installed automatically), everything else multitasks | jailbreak, `.deb` |
| 7.0 - 10.3.3 | the 32-bit build on iPod touch 5G, iPhone 4 - 5c; the 64-bit build on iPhone 5s and later | built into iOS | jailbreak, `.deb` |
| 11.0 - 17.0 | 64-bit build (arm64): iPhone 5s and later, iPod touch 6G / 7G. Apple dropped 32-bit devices in iOS 11. | built into iOS | jailbreak (`.deb`, or rootless `.deb`) **or TrollStore (`.ipa`)** |

Screens: 320x480 up to 430x932 points, all portrait.

> **Honest status:** Cadenza was built and tested on an iPod touch 2G (iOS 4.2.1) and an iPod touch 5G (iOS 9.3.5). The
> 64-bit build has been run on an iPhone SE (1st generation); the other iPhone screen sizes (iPhone 6 and later, the
> notch, the Dynamic Island) are handled in code and have not been seen on a real device yet. The 3G / 4G and the other
> iOS versions run the same code and should work, but nobody has tried them. The 64-bit build needs a jailbreak that
> allows ad-hoc signed apps (checkra1n, palera1n, Dopamine, ...) or TrollStore. Please [open an issue](../../issues) if
> something is off, with your device and iOS version. The equalizer, M4A playback and the iTunes folder are the newest features and have had the least real-device time.

## Install

Pick a route. **Jailbroken:** options 1 - 3. **Not jailbroken:** [option 4](#option-4-no-jailbreak-the-ipa-with-trollstore).

### Option 1: Cydia / Sileo / Zebra source (no computer needed)

Add this source, then search for **Cadenza** and install it:

```
https://georgewoodall82.github.io/cadenza/
```

In Cydia: *Sources > Edit > Add*. This needs the device to be able to open modern HTTPS sites, which iOS 4 - 6 sometimes
cannot, so if Cydia complains about the source on an older device, use option 2 or 3. The source carries the universal
package for ordinary (rootful) jailbreaks; on a rootless jailbreak (Dopamine) use `Cadenza-rootless.deb` from option 2.

### Option 2: install the .deb with a file manager (no computer SSH needed)

1. Download the right file from the [latest release](../../releases/latest):
   * `Cadenza.deb`: works on **every** device and iOS version above, 32-bit and 64-bit (1.6 MB). If in doubt, take this one.
   * `Cadenza-iPod2G.deb`: iPod touch 2G only, smaller (about 580 KB), best if Cydia says the system partition is full.
   * `Cadenza-iPod3G-5G.deb`: iPod touch 3G, 4G, 5G only (about 450 KB).
   * `Cadenza-arm64.deb`: 64-bit devices only (iPhone 5s and later, iPod touch 6G / 7G, about 470 KB), for rootful jailbreaks
     (checkra1n, palera1n `-f`, ...).
   * `Cadenza-rootless.deb`: the same 64-bit build for **rootless** jailbreaks (Dopamine, palera1n's default mode).
   * `Cadenza.ipa`: the 64-bit build for **TrollStore**, see option 4.
2. Get it onto the device (copy it over from a computer with SFTP, or download it in Safari on the device), open it in
   **Filza** or **iFile** and tap *Install*.

### Option 3: one command from your computer (macOS / Linux / WSL)

Install **OpenSSH** from Cydia on the device, find its IP address (*Settings > Wi-Fi > (i)*), then:

```sh
git clone https://github.com/georgewoodall82/cadenza && cd cadenza
./install.sh 192.168.1.50          # use your device's address, password is "alpine" unless you changed it
```

The script asks the device which model it is, downloads the matching build, copies it over and installs it. Nothing else
is needed. (It uses the 32-bit / universal builds; for a rootless jailbreak install `Cadenza-rootless.deb` as in option 2.)

<details>
<summary>Doing it by hand, and fixing "no matching host key type found"</summary>

```sh
scp -O Cadenza.deb root@<device-ip>:/tmp/cadenza.deb
ssh root@<device-ip> "dpkg -i /tmp/cadenza.deb && rm /tmp/cadenza.deb"
```

The iPod touch 2G / 3G only speak old SSH algorithms. A current OpenSSH client refuses them unless you add
`-oHostKeyAlgorithms=+ssh-rsa -oPubkeyAcceptedAlgorithms=+ssh-rsa` to `ssh` and `scp`. On Fedora/RHEL you may also need
`sudo update-crypto-policies --set DEFAULT:SHA1` first (undo with `--set DEFAULT`).
Remove it again with `dpkg -r com.ios4music.tempo`.
</details>

If the icon does not show up after installing, respring.

### Option 4: no jailbreak, the .ipa with TrollStore

If your iPhone or iPod touch is **not jailbroken** but can run [TrollStore](https://github.com/opa334/TrollStore), you can
install Cadenza from the `.ipa`. TrollStore is a one-time install that lets you sideload apps permanently (no 7-day
expiry, no Apple ID, no computer afterwards).

1. **Install TrollStore** if you do not have it yet. It works on iOS 14.0 to 16.6.1 and on iOS 17.0 (a few exact builds
   in between are excluded; the TrollStore site has the list and the install guide for your iOS version).
   If your iOS version is not supported you need a jailbreak instead (options 1 - 3).
2. On the device, open the [latest release](../../releases/latest) in Safari and download **`Cadenza.ipa`**.
3. Open the downloaded file and share it to **TrollStore** (Share button > TrollStore), then tap *Install*.
   Or: in TrollStore tap *+* > *Install IPA File* and pick it.
4. Cadenza appears on the home screen. Put your music on the device (next section).

The `.ipa` is the 64-bit build (iPhone 5s and later, iPod touch 6G / 7G). TrollStore keeps the app's special
permissions, which is what lets Cadenza read the music folder, and the player needs no background service, so nothing
else is installed. To update, install the new `.ipa` over the old one; to remove it, delete the app like any other.

## Put your music on the device

* **Jailbroken:** copy your files (any folder structure) to **`/var/mobile/Media/Music`** with SFTP (Filza, WinSCP,
  Cyberduck, `scp`...).
* **Not jailbroken (TrollStore):** use **File Sharing**. Plug the device into a computer, open Finder (macOS) or iTunes
  (Windows), select the device, open *Files* (Finder) or *File Sharing* (iTunes), pick **Cadenza** and drag your music in.
  A tool that can browse the device's media folder over USB (iMazing, 3uTools, `ifuse`, ...) should also work: put the
  files in a folder called `Music`. (Cadenza reads both places; the Files app on the device cannot see either folder.)

`~/Documents` inside the app is scanned too, so File Sharing works on a jailbroken device as well. Open Cadenza and it
scans in the background, with a progress bar, and remembers the result, so later launches are instant.
**Settings > Rescan Library** picks up new files.

Supported: `.mp3`, `.m4a` / `.m4b` (AAC and Apple Lossless), `.opus`, `.flac`. (Ogg Vorbis and copy-protected `.m4p` files are not supported.)
Songs synced to the device by iTunes are found automatically (turn it off in Settings > Include iTunes Music).

**Tag your files first (highly recommended).** Cadenza builds its albums, artists and covers from the tags inside your
files, so untagged or badly tagged music ends up in the wrong place or shows up as "Unknown". Before you copy anything over,
run your library through a tagger such as [beets](https://beets.io/) (or MusicBrainz Picard) so every file has a proper
title, artist, album artist, album, track and disc number, year and embedded cover art. With beets that is
`beet import ~/Music`, and if some albums have no cover, enable the `fetchart` and `embedart` plugins and run
`beet fetchart` and `beet embedart`. Clean tags
also mean multi-disc albums group correctly and the Albums shelves look their best.

## Things worth knowing

* Gapless works between two Opus tracks or two FLAC tracks of the same album, played in order, shuffle off.
  Mixed formats, MP3 and M4A fall back to a normal track change.
* M4A: mono and stereo only (no 5.1 files); DRM-protected iTunes Store purchases (`.m4p`) cannot be played.
* FLAC: mono and stereo, anything above 16 bit is reduced to 16 bit. ReplayGain tags are not used yet.
* Everything is designed to run on 128 MB of RAM and a 532 MHz CPU. 24-bit / 96 kHz FLAC plays but uses a fair bit of
  CPU on the slowest devices; CD-quality is comfortable.
* The background service `tempod` is only installed on devices that cannot multitask (an iPod touch 2G, an original
  iPhone / iPhone 3G). Troubleshooting: `launchctl list | grep tempod`, `cat /var/tmp/tempod.log`.
* Album art on a car's Bluetooth screen (AVRCP cover art) is not something iOS 9 supports for third-party players.
* The interface is portrait only.

## Building from source

See [DEVELOPMENT.md](DEVELOPMENT.md). The short version: it uses Theos with the iOS 4.3 SDK, and the repo carries its own
ARMv6/ARMv7 Mach-O linker and code signer (`tools/ios4ld.py`) because no iOS toolchain is needed. The arm64 slice is built
with a modern SDK (theos/sdks `iPhoneOS15.6.sdk`), LLVM's `ld64.lld` and Procursus `ldid`.

```sh
export THEOS=~/theos
tools/package.sh             # universal .deb (32-bit + 64-bit) in packages/
tools/package.sh armv6       # iPod touch 2G only
tools/package.sh armv7       # iPod touch 3G / 4G / 5G only
tools/package.sh arm64       # 64-bit devices only (rootful jailbreaks)
tools/package.sh rootless    # the same, for rootless jailbreaks (Dopamine)
tools/package.sh ipa         # the same, as an .ipa for TrollStore (no jailbreak needed)
```

## Credits and licenses

Cadenza is released under the [MIT License](LICENSE). It bundles [libopus](https://opus-codec.org/) (BSD, in
`third_party/opus`) and [dr_flac](https://github.com/mackron/dr_libs) (public domain / MIT-0, in
`third_party/dr_flac`). Cadenza is an independent project and is not affiliated with Apple.
