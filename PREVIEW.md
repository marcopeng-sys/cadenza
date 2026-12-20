# Cadenza for iPod touch 2G — Marco Preview 1

An unofficial standalone ARMv6 player based on [Cadenza 1.7.2](https://github.com/georgewoodall82/cadenza/tree/v1.7.2) by georgewoodall82. No separate Cadenza installation is required.

## Installation

- Target: jailbroken iPod touch (2nd generation), ARMv6, iOS 4.2.1. No other device or OS combination is claimed.
- Back up music first. Verify the DEB against the SHA-256 published alongside it, then install with an existing local DEB installer or `dpkg -i`. Open **Cadenza Preview**.
- The DEB installs its own playback service so playback can continue when the app closes. The package ID is `com.marcopeng.cadenza-preview`. It does not replace the original app, import its settings, or require the old TempoTest companion.
- Copy music to `/var/mobile/Media/Music` using your existing file-transfer setup, then open **Settings → Rescan Library**. iTunes-synced items can be included for playback but are not eligible for Trash. The preview reuses the existing Cadenza music folder and its Trash; it does not move files on installation. Trash affects real files in the shared folder. Files uploaded to the earlier preview-only folder are left in place, not copied automatically. Restore any wanted Trash items before uninstalling; uninstall leaves imported music on disk.

## Highlights

- Optional Now Playing volume slider and audio format details.
- Per-song resume position; hold Previous or Next to repeat 15-second seeks.
- Favorites, playlists, approximate upload-time collections and recent History. Ordinary Shuffle moves some recent tracks later in its starting queue; it can still repeat songs.
- Move the current song to Trash when another track is available; restore songs individually or in bulk, or explicitly confirm permanent removal. Auto-delete is off by default.

## Limits

Bluetooth lock-screen controls, playback-rate changes, and newer-device builds are not included. History only records playback the app observes; it is not backfilled. Upload groups are estimates. Playback needs the bundled service to start; the settings page reports its connection status. If another music app is installed, do not try to play through both apps simultaneously.

## Source and credits

The original MIT license and third-party notices remain in the tree and package. Use the upstream ARMv6 build setup from DEVELOPMENT.md and run `tools/package.sh armv6-marco`. No SDK is redistributed.
