# Releasing exowm

Pushing a version tag to GitHub makes a release: the [Release workflow](.github/workflows/release.yml) builds exowm on a macOS runner, runs the tests, signs the app with a Developer ID certificate, has Apple notarize it, and publishes a GitHub release with `exowm-<version>.zip`. Notarized, the app opens on any Mac without Gatekeeper warnings, and updates keep the Accessibility permission, since they're signed with the same certificate.

The [Test workflow](.github/workflows/test.yml) runs the unit tests on every push to `main` and on pull requests; it needs none of this.

## One-time setup

### 1. A Developer ID Application certificate

1. Join the [Apple Developer Program](https://developer.apple.com/programs/) (99 USD a year), as yourself or as an organization. The name on the certificate is the one macOS shows as the app's developer.
2. In Xcode: **Settings → Accounts**, select the team, **Manage Certificates…**, then **+ → Developer ID Application**. Only the account holder can create one.
3. In **Keychain Access**, find "Developer ID Application: …" under **My Certificates**, right-click it, **Export…**, and save it as a `.p12` file with a strong password.

### 2. An App Store Connect API key, for notarization

1. In [App Store Connect](https://appstoreconnect.apple.com/): **Users and Access → Integrations → App Store Connect API → Team Keys**, and generate a key with the **Developer** role.
2. Download the `.p8` file: Apple offers it only once. Note the key's **Key ID**, and the **Issuer ID** shown above the list.

### 3. The repository secrets

On GitHub, in the repository's **Settings → Secrets and variables → Actions**, add five repository secrets:

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | The `.p12` file in base64: `base64 -i DeveloperID.p12 \| pbcopy`, then paste |
| `DEVELOPER_ID_P12_PASSWORD` | The `.p12` file's password |
| `NOTARY_KEY_P8_BASE64` | The `.p8` file in base64: `base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy` |
| `NOTARY_KEY_ID` | The API key's Key ID |
| `NOTARY_ISSUER_ID` | The Issuer ID |

Then delete the `.p12` and `.p8` files from wherever you downloaded them, or keep them somewhere safe: anyone with them can sign apps in your name.

## Making a release

1. Set the new version in `VERSION` (for example `1.8.1`), commit, and push `main`.
2. Tag the commit and push the tag:
   ```sh
   git tag -a v1.8.1 -m "exowm 1.8.1"
   git push github v1.8.1
   ```
3. Watch the run under the repository's **Actions** tab. Notarization usually takes a few minutes. The release appears under **Releases**, with install instructions and the commits since the previous tag as notes; edit them there if you like.

The workflow refuses a tag that doesn't match `VERSION`, and a build it can't notarize.

## Releasing from a Mac

`make release` signs with the Developer ID certificate when it's in your keychain (an Apple Development one otherwise), and notarizes when it's given credentials. Store them once in your keychain:

```sh
xcrun notarytool store-credentials exowm-notary --key AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

Then:

```sh
EXOWM_NOTARY_PROFILE=exowm-notary make release
```

Without notary credentials, `make release` still builds and signs: fine for your own Macs, not for anyone else's.

## Good to know

- **Accessibility, once:** builds signed with a different certificate than before count as a different app to macOS's privacy settings. The first Developer ID build asks for the Accessibility permission again, once; later releases keep it.
- **The runner:** exowm needs Xcode 26 (Swift 6.2 and the macOS 26 SDK), so both workflows run on GitHub's `macos-26` image, and pick the newest Xcode 26 on it.
- **Build numbers** count commits, so the workflow checks out the whole history.
