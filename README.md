<p align="center">
  <img src="resources/app-icons/arcadia.png" alt="Arcadia logo" width="128" height="128">
</p>

<h1 align="center">Arcadia</h1>

<p align="center">A macOS browser.</p>

## Install on macOS 14 or later

Download Arcadia for [Apple silicon](https://github.com/shepardxia/arcadia/releases/latest/download/Arcadia.dmg) or [Intel](https://github.com/shepardxia/arcadia/releases/latest/download/Arcadia-Intel.dmg). Open the disk image, drag Arcadia to Applications, and launch it from there. The [release notes](https://github.com/shepardxia/arcadia/releases/latest) explain the first-launch warning for builds without Apple notarization.

Release builds check for signed updates every eight hours. You can also choose **Arcadia → Check for Updates…**. If you built from source, install a release once to switch to automatic updates.

## Install from source

On a Mac with Xcode 16 or newer, run this command from the repository root. It downloads the pinned Chromium engine, builds Arcadia, and installs it directly at `/Applications/Arcadia.app`.

```sh
CRA_INSTALL_DIR=/Applications scripts/build.sh debug
```

See the [development guide](docs/development.md) for build options and the [testing guide](docs/testing.md) for checks.

## Import

On first launch, or later from Arcadia ▸ Import from Arc / Dia / Yab / Ardia / Phi / Dia / Chrome / Brave / Edge / Opera / Vivaldi / Chromium / Helium / Zen / Firefox / Safari. 

## Keyboard

Arcadia uses Arc's defaults, and every one can be changed in Settings ▸ Shortcuts. 

## Privacy and security

Arcadia stores Spaces, tabs and the archive locally as JSON in
`~/Library/Application Support/Cra`. Sync is optional. Settings → Sync lets
you choose a folder or use iCloud on a build signed for the container.
Sync through CloudKit also requires the CloudKit entitlement.

## Credits and license

Arcadia is based on [Cra](https://github.com/VictorKildahl/cra) by Victor Kildahl. 
