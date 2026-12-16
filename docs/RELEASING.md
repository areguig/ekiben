# Releasing Ekiben

Push a stable tag `vX.Y.Z` after reviewing the release commit. The Release workflow tests the code, builds `Ekiben-vX.Y.Z.dmg`, and publishes it with generated notes, a SHA-256 digest and a matching `.sha256` asset. It marks that release Latest, which is what Ekiben's daily version check reads, and attaches a signed `appcast.xml`, the feed Sparkle reads at `releases/latest/download/appcast.xml` when someone clicks Update.

The release runner is GitHub's hosted `xcode-27` Apple silicon image, the same as lair's, with Xcode 27 / Apple Swift 6.4 or newer and GitHub CLI. Swift 6.4's resource accessor locates the bundled templates after installation; packaging rejects older toolchains. The shipped binary targets macOS 15 or newer. `ci.yml` remains the independent push/PR test workflow. Checkout fetches full history so `CFBundleVersion` remains the commit count; `EKIBEN_VERSION` supplies the three-part marketing version, without the tag's `v`.

## One-time Apple and GitHub setup

Use the same certificate and team notary key as lair, or create equivalents for the same Apple Developer team. Secrets are repository-scoped unless an organization secret explicitly grants Ekiben access.

1. In Apple Developer Certificates, create a **Developer ID Application** certificate from a CSR made in Keychain Access. Install the downloaded `.cer` on the Mac that made the CSR, so it is paired with its private key. Export that certificate **with its private key** from Keychain Access as a password-protected `.p12`. A `.cer` alone is insufficient. Do not use Developer ID Installer, Mac Distribution or Apple Development certificates.
2. In App Store Connect → Users and Access → Integrations → Team Keys, create a team API key authorized for notarization. Download its `AuthKey_<KEY_ID>.p8` once, and record its Key ID and the team's Issuer ID. This workflow uses a **team** key and supplies the issuer; it does not use an individual API key or an Apple ID password.
3. Add these five GitHub Actions secrets to `areguig/ekiben`:

| Secret | Value supplied privately |
| --- | --- |
| `DEVELOPER_ID_P12` | Base64 of the exported certificate/private-key `.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | The password used when exporting that `.p12` |
| `NOTARY_KEY` | Base64 of the downloaded `.p8` API private key |
| `NOTARY_KEY_ID` | That API key's Key ID |
| `NOTARY_ISSUER` | The team API Issuer ID |

These commands are templates; replace file paths and bracketed identifiers. They pipe private file contents directly to GitHub instead of printing them. The password command prompts for the value.

```sh
base64 < '/path/to/DeveloperID.p12' | tr -d '\n' | gh secret set DEVELOPER_ID_P12 --repo areguig/ekiben
gh secret set DEVELOPER_ID_P12_PASSWORD --repo areguig/ekiben
base64 < '/path/to/AuthKey_KEY_ID.p8' | tr -d '\n' | gh secret set NOTARY_KEY --repo areguig/ekiben
gh secret set NOTARY_KEY_ID --repo areguig/ekiben --body '<KEY_ID>'
gh secret set NOTARY_ISSUER --repo areguig/ekiben --body '<ISSUER_UUID>'
gh secret list --repo areguig/ekiben
```

4. Make the update signing key once, on your Mac. `generate_keys` stores the private key in the login Keychain and prints the public key: put that in `sparkle_public_key` in `scripts/build-app.sh`. Then export the private key straight into a sixth secret, `SPARKLE_ED_PRIVATE_KEY`:

```sh
swift package resolve
.build/artifacts/sparkle/Sparkle/bin/generate_keys
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x /tmp/ekiben-sparkle.key
gh secret set SPARKLE_ED_PRIVATE_KEY --repo areguig/ekiben < /tmp/ekiben-sparkle.key && rm /tmp/ekiben-sparkle.key
```

Back the key up (the Keychain item is "Private key for signing Sparkle updates"). If it is lost, installed copies cannot verify a new key's updates and everyone must download the next release by hand once. A tag release fails when the secret is missing or is not the private half of the public key in `build-app.sh` (`scripts/sparkle-public-key.swift` checks this); a trial run without it builds no feed.

Keep the exported files outside the repository. The workflow imports the certificate through `Apple-Actions/import-codesign-certs@v7`, decodes the notary key into a private temporary file, and removes the file in an always-run cleanup step. Checkout v6 and upload-artifact v6 require a current Actions runner (at least 2.327.1 for their Node 24 runtime).

With all five secrets present, signing/notarization failures stop publication. A partial configuration fails before building. With none present, the workflow deliberately produces an ad hoc development artifact and labels it **not notarized** in its release notes; this is not a Gatekeeper-approved distribution build.

## Trial run before a tag

Actions → Release → Run workflow (or `gh workflow run release.yml -f version=1.0.0`) builds, signs and notarizes exactly like a tag, and keeps `Ekiben-v1.0.0-trial.dmg` as a run artifact. Nothing is published and no tag is made. Use it after changing secrets or the packaging scripts.

## Signing and entitlements

`scripts/build-app.sh` defaults to `EKIBEN_SIGN_IDENTITY=-`: it never chooses a certificate from the local Keychain. CI explicitly selects the one imported Developer ID Application identity by its certificate hash, avoiding ambiguity with older certificates in the runner’s Keychains. It signs inside out: Sparkle's `Autoupdate` and `Updater.app`, `Sparkle.framework`, `Contents/MacOS/ekiben-cli`, then the app. Sparkle's XPC services are removed, since only sandboxed apps need them. Developer ID signatures have secure timestamps and the hardened runtime; ad hoc signatures omit both, because library validation would refuse a framework in an app without a Team ID. Signatures are verified before packaging.

The app is signed with one entitlement, `com.apple.security.personal-information.calendars` (`assets/Ekiben.entitlements`): the hardened runtime blocks EventKit without it, and macOS still asks the user before Calendar or Reminders widgets read anything. Ekiben is not App Sandbox-enabled: its loopback server and outbound sources do not require sandbox network permissions. Local notifications use user authorization, not remote-push entitlements. User scripts execute as child processes rather than loaded plug-ins; the app needs no JIT or library-validation exception (Sparkle.framework is signed with the same Developer ID). Credentials use ordinary generic-password Keychain items, without shared access groups. Release builds request no other entitlement: no `get-task-allow`, Apple Events, sandbox, keychain-sharing or hardened-runtime exceptions. This follows the distinction in Apple's [hardened runtime guidance](https://developer.apple.com/documentation/security/hardened-runtime) and [sandbox server entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.server).

`scripts/make-dmg.sh` builds only in its temporary staging folder. With the API credentials, it notarizes a ZIP of the signed app, staples and verifies the app, creates a compressed DMG containing `Ekiben.app` and an `/Applications` link, signs/notarizes/staples the DMG, and checks both tickets and Gatekeeper assessments. Only Accepted notarization results pass. See Apple's [notarization requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Cut a release

1. Review and merge the intended changes to main. Confirm CI and any manual UI checks pass; verify the five signing secrets and the `xcode-27` runner are ready.
2. Fetch full history, choose a new unused numeric version, and tag the reviewed main commit. The following are future release commands, not part of a local build:

```sh
git fetch origin --tags
git switch main
git pull --ff-only
git tag -a vX.Y.Z -m 'Ekiben X.Y.Z'
git push origin vX.Y.Z
```

3. Watch the Release workflow. It runs unit and isolated e2e tests before building; a valid tag becomes `CFBundleShortVersionString=X.Y.Z`. The generated release notes include the artifact's SHA-256. `--verify-tag` prevents GitHub CLI from silently creating a tag on a different commit; `--latest` makes the new version discoverable by the app.
4. Download the assets and verify the checksum, tickets and Gatekeeper result on the packaged image. Open the DMG and drag Ekiben to Applications. Test launching the copied app on another Mac if available. Do not rewrite an already-published version or replace its assets: fix the issue and cut a new version.

```sh
shasum -a 256 -c Ekiben-vX.Y.Z.dmg.sha256
xcrun stapler validate Ekiben-vX.Y.Z.dmg
spctl --assess --type open --context context:primary-signature --verbose=2 Ekiben-vX.Y.Z.dmg
# After mounting the image:
xcrun stapler validate /Volumes/Ekiben/Ekiben.app
spctl --assess --type execute --verbose=2 /Volumes/Ekiben/Ekiben.app
```

## Local development packaging

Build an ad hoc DMG without accessing a signing identity or touching the installed app:

```sh
EKIBEN_SIGN_IDENTITY=- EKIBEN_VERSION=0.1.0 scripts/make-dmg.sh /private/tmp/Ekiben-development.dmg
```

For an isolated smoke test, mount it read-only without opening Finder, copy its app to a temporary folder, and launch its executable with `--no-menu-bar --home <temporary-data-folder> --port <free-port>`. Confirm `/health`, the copied CLI's `mcp` bridge and all five bundled templates work, then stop only that process and detach the image. Ad hoc packaging can validate layout, code signatures and startup, but **cannot validate successful Developer ID notarization or Gatekeeper trust**; those checks run in the credentialed workflow. Nothing in these scripts downloads or installs an app update.
