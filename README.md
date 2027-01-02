# Foxtrot
**Simple Navidrome Player — AntorsLAB**

A desktop and browser client for your own Navidrome server. Foxtrot provides
album and artist grids, track lists, favourites, playlists, a shared listening
queue, playback counts and media controls. Your music stays on your server.

## Version 1.0.20 (source preview)

- macOS and Windows desktop: native playback.
- Web/NAS: a static browser client served by Nginx, including ALAC playback
  through supported Navidrome transcoding.
- Account-level shared layout: Home and Favourites tabs, cover sizes, grid/table modes, sorting, column widths and panel sizes.
- Synchronization uses one private, empty technical playlist named `Foxtrot · Impostazioni [sync-7e42-v1]` on Navidrome. It is hidden in Foxtrot and visible to the owner or administrators in other clients. Do not edit or delete it. No passwords, audio data or device-specific volume settings are stored there. The first upgraded device seeds the settings; later devices restore them on connection. Concurrent changes to different fields are merged where possible; Subsonic has no atomic comparison-and-swap, so simultaneous writes can conflict. Local settings remain available if the server is offline.
- The release checker uses this repository as its official channel.

| Platform | Source/build instructions |
| --- | --- |
| macOS | [macOS full project](macos-app/README.md) · [existing installation update](macos-update/README.txt) |
| Windows x64 | [Windows source](windows/README.txt) |
| Synology / other Docker NAS | [Web source](web/README.txt) |
| Release maintenance | [Signed update kit](release-kit/README.md) |

This repository is being prepared for the first public release. The v1.0.20
compiled installers have not yet been published or validated on each target.
The desktop app can discover new versions but automatic in-place installation
is not active yet. The optional NAS updater prototype verifies signed static
bundles and retains the previous site. iOS and CarPlay are future projects.

## Automated previews
GitHub Actions builds and tests all three platforms. When all succeed it prepares a release draft for review; unsigned packages are not automatically published. Each draft includes SHA-256 checksums. If the maintainer configures the dedicated release-signing secret `FOXTROT_RELEASE_SIGNING_KEY`, CI also signs the update manifest. This is separate from required operating-system code signing and notarization.

## Downloads
Compiled releases, once tested and published, will appear under
[Releases](https://github.com/AntorsLAB/Foxtrot/releases).

Do not post Navidrome credentials, private server addresses or authentication
tokens in Issues.

Copyright AntorsLAB. No open-source license has been selected yet.

## Sostieni Foxtrot / Support Foxtrot

Foxtrot è gratuito e senza pubblicità. Se ti piace, puoi sostenere volontariamente il suo sviluppo. Nessun obbligo e nessuna funzione riservata ai donatori.

Foxtrot is free and ad-free. If you enjoy it, donations are optional and do not unlock any features.

**[Fai una donazione con PayPal / Donate via PayPal](https://www.paypal.com/cgi-bin/webscr?cmd=_donations&business=antors68%40gmail.com&item_name=Support+Foxtrot+-+AntorsLAB)**

Destinatario / Recipient: `antors68@gmail.com` · Grazie per il tuo supporto / Thank you for your support · AntorsLAB.
