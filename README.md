# Foxtrot
**Simple Navidrome Player — AntorsLAB**

A desktop and browser client for your own Navidrome server. Foxtrot provides
album and artist grids, track lists, favourites, playlists, a shared listening
queue, playback counts and media controls. Your music stays on your server.

## Version 1.0.19 (source preview)

- macOS and Windows desktop: native playback.
- Web/NAS: a static browser client served by Nginx, including ALAC playback
  through supported Navidrome transcoding.
- Home view remembers Random Albums, Recently Added or Recently Played.
- The release checker uses this repository as its official channel.

| Platform | Source/build instructions |
| --- | --- |
| macOS | [macOS full project](macos-app/README.md) · [existing installation update](macos-update/README.txt) |
| Windows x64 | [Windows source](windows/README.txt) |
| Synology / other Docker NAS | [Web source](web/README.txt) |
| Release maintenance | [Signed update kit](release-kit/README.md) |

This repository is being prepared for the first public release. The v1.0.19
compiled installers have not yet been published or validated on each target.
The desktop app can discover new versions but automatic in-place installation
is not active yet. The optional NAS updater prototype verifies signed static
bundles and retains the previous site. iOS and CarPlay are future projects.

## Automated previews
GitHub Actions builds and tests all three platforms. When all succeed it prepares a release draft for review; unsigned packages are not automatically published.

## Downloads
Compiled releases, once tested and published, will appear under
[Releases](https://github.com/AntorsLAB/Foxtrot/releases).

Do not post Navidrome credentials, private server addresses or authentication
tokens in Issues.

Copyright AntorsLAB. No open-source license has been selected yet.
