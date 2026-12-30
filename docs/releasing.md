# Releasing

macOS ties the permission to read text in other apps to an app's signature. Every release is therefore signed with the same
self-signed certificate, so an update keeps the permission. Apple has not checked this certificate, and macOS lists it as not trusted.
That is expected: do not add it to the trusted certificates.

What this page says about how installed copies protect themselves was tested on a real Mac only with macOS 27.3.1.

## Create the keys, once

```sh
./scripts/release-keys.sh create-certificate ~/proofly-certificate
./scripts/release-keys.sh create-update-key ~/proofly-update-key
```

The first makes the signing certificate, the second the key that signs updates (Sparkle). Each asks for a new password; use a
different one for each. Each new folder gets:

- a backup, `proofly-certificate.backup` or `proofly-update-key.backup`: the private key, encrypted with that password (AES-256,
  PBKDF2 with 600,000 rounds). It is encrypted but not authenticated: nothing in the file proves that nobody changed it.
- `public.txt`: the certificate's fingerprint or the public update key. These are not secret.

Then:

1. Copy each backup to at least two other places, and keep one copy offline. Keep the passwords somewhere else, in a password
   manager. **There is no other copy.**
2. Put the fingerprint into `release-certificate.env` as `CERTIFICATE_SHA1=…` and commit it. A release is signed only with this certificate.
3. Test both backups by restoring them, as below, and compare the output with `public.txt`.

The certificate lasts about 20 years. Signed apps keep working after that, but new releases need a new certificate, which costs
every user one new permission grant.

## Restore the keys

```sh
./scripts/release-keys.sh restore ~/proofly-certificate/proofly-certificate.backup ~/proofly-release.keychain-db
```

This puts the certificate into a keychain file of its own. Compare the fingerprint it prints with `release-certificate.env`.
The keychain has a random password that is never shown. It locks after each release, after 10 minutes without use, or when the Mac sleeps.
Then nothing can open it: delete the file and restore it again, right before the next release. The key in it cannot be exported.
**While it is unlocked, the file is as sensitive as the backup with its password.** Delete it right after the release. Also delete it
if a script was killed by force (`kill -9`) or the Mac crashed, because then it may still be unlocked.

`release-keys.sh update-key <update key backup>` writes the update key to a pipe, for Sparkle's `sign_update --ed-key-file -`. It
refuses to show it in a terminal.

Neither needs the backup of the other key. If the script is ever lost, this opens a backup and shows the private key:
`openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -in <backup>`

## Build a release

Raise `VERSION` and `BUILD` in `version.env` and commit. Then, before adding the new tag:

```sh
RELEASE_KEYCHAIN=~/proofly-release.keychain-db ./build.sh --release
```

The public update key is committed in `update.env`, and a release uses no other. Copy it there from the `public.txt` of that key,
once. Never put the private one there: it would be readable in every copy of the app.

The result is `build/release/Proofly.app`. An ordinary `./build.sh` still writes `build/Proofly.app`, and neither touches the other.

A release is built in a new temporary folder that gets only the files of the last commit. The llama.cpp archive is checked and
unpacked again each time. Of the variables in your terminal, the build uses only `HOME`, `TMPDIR`, `SSH_AUTH_SOCK` and the ones for a
release. `build/release` appears only when everything is done. The build stops, and removes any earlier `build/release`, if:

- `VERSION` or `BUILD` is not higher than in every release so far, that is, in every `v*` tag on `origin`;
- `origin` cannot be reached, or does not answer within a minute;
- there are changed or new files that are not committed, or files whose changes Git was told to ignore;
- `update.env` has no public update key, because a release without updates could never be repaired;
- `release-certificate.env` names no certificate, or the keychain does not have exactly that one. It never falls back to an ad-hoc
  signature, and ignores `SIGN_IDENTITY`.

The keychain is locked at the end, also if the build fails after it found the certificate. If a later step needs it too, set
`KEEP_UNLOCKED=1`. A finished build then leaves it open, and that step must run `security lock-keychain <keychain>` at its end, also
when it fails.

If macOS asks for the password of the keychain, it has locked. Cancel, and restore it again.

All programs run with the hardened runtime. Only Proofly and `llama-server` may load libraries from other developers
(`com.apple.security.cs.disable-library-validation`), because a self-signed certificate has no Apple team that would link them to
their own libraries: Proofly needs Sparkle, `llama-server` needs those of llama.cpp. Each loads only the libraries that were signed
with it. Do not sign a library again without the program that loads it, or the program does not start.

## If a key is stolen or lost

A new key comes from the same commands, with a new folder. The other key can stay.

**Update key stolen.** Whoever can also serve an update feed, for example through the GitHub account, can install any program on the
Macs of users. Secure the GitHub account first. Then publish an update that is signed with the old key and contains a new public key.
Be quick: a Mac that installs the thief's update first cannot be repaired by yours.

**Certificate stolen.** The thief can build an app that macOS takes for Proofly, but cannot send it out as an update. A self-signed
certificate cannot be revoked, so macOS keeps accepting that app. Move to a new certificate with an update. Users then remove the old
Proofly from the permission list and allow the new one. Macs that keep the old entry stay exposed.

**Both stolen.** An update cannot repair this.

1. Stop releases and take down the downloads.
2. Warn users through a channel that does not depend on the update key.
3. Users stop updating, remove Proofly from the permission list and delete it.
4. Make new keys and publish a new build. Users download it by hand and allow it again.

**Update key lost.** Installed copies cannot update any more. Users download the next version by hand.

**Certificate lost.** An update with a new certificate works, but users must allow Proofly again.

## Make the disk image

```sh
mkdir <folder>
./scripts/make-disk-image.sh build/release/Proofly.app <folder>/Proofly.dmg
```

It has only Proofly and a shortcut to Applications. People download this file, and updates use the same one. The script needs no key and
asks nothing. It refuses an app without the certificate in `release-certificate.env`, and opens the finished file once to check it.

The file itself gets no certificate: macOS would not trust ours there, and Sparkle does not use it. Sparkle needs its own signature of
the finished file, which the next step makes. So do not change the file afterwards.

The first release also needs the install steps in the README to go live: replace "There is no ready-made download yet" with the link, and
add the screenshots. Go through [First launch test](first-launch-test.md) before that.

## Make the update feed

Put only the update file, the disk image from the step before, into a new folder. Then sign it and write `appcast.xml` next to it:

```sh
./scripts/release-keys.sh update-key ~/proofly-update-key/proofly-update-key.backup |
    ./scripts/make-feed.sh <folder> https://github.com/ayudovin/proofly/releases/download/v<version>
```

The script first opens the update file. It stops if the app inside has another bundle ID, another certificate than
`release-certificate.env`, another public update key or feed address than `update.env`, or is a test build.

Installed copies refuse an update file that was changed after this, and a feed with any change before its signature block at the end.
Text after that block is ignored. To change the feed, make it again. They also refuse a feed without Proofly's bundle ID, and never
fall back to a weaker check, so a lost update key cannot be replaced through an update. The feed gives the oldest macOS that the app
runs on, so older Macs are not offered the update.

An older feed that was signed for an earlier release stays valid. If someone serves it again, installed copies say "You're up to date!"
and do not learn about the newer version. They never go back to an older version. After publishing, check that the public address
serves the new feed.

## Try an update

`./scripts/update-test.sh <model.gguf>` builds two versions with throwaway keys and a made-up bundle ID, and updates one to the other from
a server on this Mac. It checks the warning on the disk image, consent, focus, changed files, a paused download and an update while the model is loaded.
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
- While restoring, the certificate's key is for a moment in a temporary file with older encryption (3DES), because macOS does not
  import AES there. Its password is random, used once and never saved.
- While the keychain is unlocked, programs running as you can ask `codesign` to sign with the certificate.
