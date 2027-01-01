# Signed updates — staging kit

Repository: AntorsLAB/Foxtrot. This kit is **not yet an active release channel**.
No signing keys are included. Generate a dedicated key locally, keep the private
key offline, and publish only the public key for the verifier to pin.

```sh
umask 077
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out foxtrot-release-private.pem
openssl pkey -in foxtrot-release-private.pem -pubout -out release-public.pem
python3 sign-release.py 1.0.19 /path/to/compiled/assets --key /secure/path/foxtrot-release-private.pem
```

Upload the compiled artifacts plus release-manifest.json and release-manifest.sig
to the GitHub release v1.0.19. Do not upload private keys, NAS configuration, or
personal music. Do not publish a release as stable until platform builds and
smoke tests pass. The desktop app currently checks for releases and opens the
official release page; native in-place installation (Sparkle on macOS and a
signed Windows installer/portable updater) is not active in this version.

## Optional NAS static update (requires NAS administrator, one-time migration)

The updater only replaces Foxtrot static assets, not the Navidrome container,
credentials or other services. It checks every six hours, verifies a pinned
public key and SHA-256, rejects downgrades, and atomically switches a symlink.
Old builds remain available; plan disk cleanup manually after validation.
The browser may require a reload after an update: do so after playback.

In the existing Foxtrot project directory, after manually testing the 1.0.19
site and making a backup, stop **only** Foxtrot-Web. Copy this directory as
`release-kit`. Copy the override compose/config files from it into the project
directory, preserve the existing .env, and install the verified public key.
Create the versioned content directory but retain the original site for rollback:

```sh
mkdir -p content/versions keys
cp -R site content/versions/1.0.19
ln -s versions/1.0.19 content/current
# Copy your trusted release-public.pem into keys/ before starting.
sudo docker compose -f compose.yaml -f compose.updater.yaml config
sudo docker compose -f compose.yaml -f compose.updater.yaml up -d --build
```

Check the merged volumes: only one mount per destination, no Docker socket.
Test the new site and updater logs. Rollback: stop the updater and point
content/current back to the previous version, or remove the override and
start the original compose with the retained original site.
This migration is optional and has not been tested on the user's actual NAS.
