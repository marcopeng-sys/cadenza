# Cadenza for iPod touch 2G — Marco Preview 1

An unofficial ARMv6 preview based on [Cadenza 1.7.2](https://github.com/georgewoodall82/cadenza/tree/v1.7.2) by georgewoodall82. The preview is a companion app, not the original release or a standalone player.

## Requirements and installation

- iPod touch (2nd generation), ARMv6, iOS 4.2.1 with an existing jailbroken setup and a package manager that can install local DEBs. No other device or iOS combination is claimed.
- Keep the original Cadenza installed with its working ARMv6 `tempod` playback service. The preview has its own app and preferences, but shares the playback service, queue and music files. Do not run both interfaces concurrently when making queue changes.
- Back up music first. Verify the DEB against the SHA-256 published on this release, then install it with your existing local DEB installer or `dpkg -i`. Open **Cadenza Preview**. Package ID: `com.ios4music.tempo.test`; this upgrades an earlier TempoTest installation, not the original Cadenza package.
- To remove the preview, uninstall only `com.ios4music.tempo.test`. Restore wanted items from Trash before uninstalling. Do not remove the original Cadenza package if you want to continue using it or the preview.

## Highlights

- Optional Now Playing volume slider and compact audio format details.
- Song position remembers where you left off. Hold Previous or Next to skip in repeated 15-second steps.
- Favorites, playlists, approximate upload-time collections and recent History. Starting ordinary Shuffle de-prioritizes a few recently played songs, but repeats can still occur.
- Move songs from Cadenza's own music folder to Trash. The bin in Now Playing can move the current song when another playable track is available. Restore items, or explicitly confirm permanent removal. Auto-delete is off by default. The preview does not delete iTunes-synced music.

## Limits

Bluetooth media controls on the lock screen, playback-rate changes, and newer-device builds are not included. History is recorded while the preview observes playback; there is no backfill. Import groupings are time-based estimates. Trash operations move shared files: these changes are visible to the original Cadenza too.

## Source and credits

This tree keeps the original MIT license, upstream history, and third-party notices. The DEB includes the notices for Cadenza, Opus, and dr_flac. Build the preview with the upstream ARMv6 setup described in DEVELOPMENT.md, using `tools/package.sh armv6-test`. Supply your own SDK; none is redistributed here.
