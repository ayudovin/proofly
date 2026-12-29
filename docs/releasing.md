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
RELEASE_KEYCHAIN=~/proofly-release.keychain-db UPDATE_PUBLIC_KEY=<public update key> ./build.sh --release
```

The public update key is in `public.txt`. Never put the private one there: it would be readable in every copy of the app.
The build prints the feed address and the key that it put into the app.

The build stops if:

- `VERSION` or `BUILD` is not higher than in every release so far, that is, in every `v*` tag on `origin`;
- `origin` cannot be reached, or does not answer within a minute;
- `UPDATE_PUBLIC_KEY` is missing, because a release without updates could never be repaired;
- the certificate is missing. It never falls back to an ad-hoc signature, and ignores `SIGN_IDENTITY`.

The keychain locks itself after five minutes without use. If macOS asks for a password, it is the password of the backup.
`security unlock-keychain ~/proofly-release.keychain-db` unlocks it beforehand.

All programs run with the hardened runtime. Only Proofly and `llama-server` may load libraries from other developers
(`com.apple.security.cs.disable-library-validation`), because a self-signed certificate has no Apple team that would link them to
their own libraries. macOS therefore does not check who signed the libraries they load.

## Make the disk image

```sh
mkdir <folder>
./scripts/make-disk-image.sh <Proofly.app from the release build> <folder>/Proofly.dmg
```

It has only Proofly and a shortcut to Applications. People download this file, and updates use the same one. The script needs no key. It
refuses an app without the release certificate, and opens the finished file once to check it.

The file itself gets no certificate: macOS would not trust ours there, and Sparkle does not use it. Sparkle needs its own signature of
the finished file, which the next step makes. So do not change the file afterwards.

The first release also needs the install steps in the README to go live: replace "There is no ready-made download yet" with the link, and
add the screenshots. Go through [First launch test](first-launch-test.md) before that.

## Make the update feed

Put only the update file, the disk image from the step before, into a new folder. Then sign it and write `appcast.xml` next to it:

```sh
./scripts/release-keys.sh update-key <backup> |
    ./scripts/make-feed.sh <folder> https://github.com/ayudovin/proofly/releases/download/v<version>
```

Installed copies refuse an update file or a feed that was changed after this, also if the change only adds a space. To change the feed,
make it again. They also refuse a feed without Proofly's bundle ID, and never fall back to a weaker check, so a lost update key cannot
be replaced through an update. The feed gives the oldest macOS that the app runs on, so older Macs are not offered the update.

## Try an update

`./scripts/update-test.sh <model.gguf>` builds two versions with throwaway keys and a made-up bundle ID, and updates one to the other from
a server on this Mac. It checks the warning on the disk image, consent, focus, changed files, a paused download and an update while the model is loaded.
`IDLE_SECONDS=120` makes it wait until nobody uses the Mac, because its windows take the focus. `WORK=<new folder>` keeps the two versions,
and `PARTS="refuse paused"` then runs only some of the parts again.

To rehearse with the real keys, build versions A and B with `UPDATE_FEED=<test address>` added to the release build, so that A looks there
for B. Only the feed at that address decides what A finds. Do not publish these builds: they never look at the public feed.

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
