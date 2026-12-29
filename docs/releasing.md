# Releasing

macOS ties the permission to read text in other apps to an app's signature. Every release is therefore signed with the same
self-signed certificate, so an update keeps the permission. Apple has not checked this certificate, and macOS lists it as not trusted.
That is expected: do not add it to the trusted certificates.

## Create the keys, once

```sh
./scripts/release-keys.sh create ~/proofly-release-keys
```

This makes the signing certificate, valid for 20 years, and the key that signs updates (Sparkle). It asks for a new password and writes:

- `proofly-release-keys.backup`: both private keys, encrypted with that password (AES-256, PBKDF2 with 600,000 rounds).
- `public.txt`: the certificate's fingerprint and the public update key. These are not secret.

Copy the backup to at least two other places, and keep the password somewhere else, in a password manager.
**There is no other copy.** Losing the certificate costs every user one new permission grant. Losing the update key means that
installed copies can no longer update themselves. Anyone with both the backup and the password can publish an app that takes
over the permission.

Then check that the backup works by restoring it.

## Restore the keys

```sh
./scripts/release-keys.sh restore ~/proofly-release-keys/proofly-release-keys.backup ~/proofly-release.keychain-db
```

This puts the certificate into a keychain file of its own, with the password of the backup. Compare what it prints with `public.txt`.
Delete the file when you no longer need it.

`release-keys.sh update-key <backup>` writes the update key to a pipe, for Sparkle's `sign_update --ed-key-file -`. It refuses to show it in a terminal.

If the script is ever lost, this opens the backup:
`openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -in proofly-release-keys.backup`. It shows the private keys.

## Build a release

Raise `VERSION` and `BUILD` in `version.env`. Then, before adding the new tag:

```sh
RELEASE_KEYCHAIN=~/proofly-release.keychain-db ./build.sh --release
```

The public update key is committed in `update.env`, and a release uses no other. Copy it there from `public.txt`, once.
Never put the private one there: it would be readable in every copy of the app.

The build stops if:

- `VERSION` or `BUILD` is not higher than in every release so far, that is, in every `v*` tag on `origin`;
- `origin` cannot be reached, or does not answer within a minute;
- `update.env` has no public update key, because a release without updates could never be repaired;
- the certificate is missing. It never falls back to an ad-hoc signature, and ignores `SIGN_IDENTITY`.

The keychain locks itself after five minutes without use. If macOS asks for a password, it is the password of the backup.
`security unlock-keychain ~/proofly-release.keychain-db` unlocks it beforehand.

All programs run with the hardened runtime. Only Proofly and `llama-server` may load libraries from other developers
(`com.apple.security.cs.disable-library-validation`), because a self-signed certificate has no Apple team that would link them to
their own libraries. macOS therefore does not check who signed the libraries they load.

## Make the update feed

Put only the update file, a disk image or a zip with Proofly inside, into a new folder. Then sign it and write `appcast.xml` next to it:

```sh
export RELEASE_CERTIFICATE=<fingerprint of the certificate from public.txt>
./scripts/release-keys.sh update-key <backup> |
    ./scripts/make-feed.sh <folder> https://github.com/ayudovin/proofly/releases/download/v<version>
```

The script first opens the update file. It stops if the app inside has another bundle ID, certificate or public update key, is a test build,
or looks for updates at another address than the one in `update.env`.

Installed copies refuse an update file that was changed after this, and a feed with any change before its signature block at the end.
Text after that block is ignored. To change the feed, make it again. They also refuse a feed without Proofly's bundle ID, and never fall back to a weaker check, so a lost update key cannot
be replaced through an update. The feed gives the oldest macOS that the app runs on, so older Macs are not offered the update.

An older feed that was signed for an earlier release stays valid. If someone serves it again, installed copies say "You're up to date!"
and do not learn about the newer version. They never go back to an older version. After publishing, check that the public address
serves the new feed.

## Try an update

`./scripts/update-test.sh <model.gguf>` builds two versions with throwaway keys and a made-up bundle ID, and updates one to the other from
a server on this Mac. It checks consent, focus, changed files, a paused download and an update while the model is loaded.
`IDLE_SECONDS=120` makes it wait until nobody uses the Mac, because its windows take the focus. `WORK=<new folder>` keeps the two versions,
and `PARTS="refuse paused"` then runs only some of the parts again.

To rehearse with the real keys, build versions A and B with `./build.sh --release --test-feed <address>`, so that A looks there for B, and make the
feed with `make-feed.sh --test-feed <address>`. Do not publish these builds: they never look at the public feed. They are marked as test
builds, and `make-feed.sh` refuses them without `--test-feed`.

## Keychain settings of this Mac

The scripts never change the default keychain, the keychain search list or the trust settings. On macOS 15 and 26, `codesign` finds
a certificate only if its keychain is in a search list. The scripts therefore write a list with only that keychain into a temporary
home folder, and use this folder for the calls that need it. They stop if macOS does not use it, or if the real settings change meanwhile.

## What stays exposed

The scripts never print the private keys or the password, pass them as arguments, or write them unencrypted to disk. What remains:

- While a script runs, they are in the memory of its shell and of `openssl`, `swift` or `security`. Programs with administrator rights could read them there.
- While restoring, the certificate's key is for a moment in a temporary file with weak encryption, because macOS imports nothing stronger.
  Its password is random, used once and never saved.
- While the keychain is unlocked, programs running as you can ask `codesign` to sign with the certificate.
