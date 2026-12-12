<p align="center">
  <img src="resources/app-icons/arcadia.png" alt="Arcadia logo" width="128" height="128">
</p>

<h1 align="center">Arcadia</h1>

<p align="center">A macOS browser.</p>

## Install from source

On a Mac with Xcode 16 or newer, run these commands from the repository root. The first command downloads the pinned Chromium engine on the first build, builds Arcadia, and copies the app to `/Applications`. The second opens the installed app.

```sh
CRA_INSTALL_DIR=/Applications scripts/build.sh debug
open /Applications/Arcadia.app
```

To run Arcadia directly from the checkout, run `scripts/build.sh debug` followed by `open build/Arcadia.app`.

See the [development guide](docs/development.md) for build options and the [testing guide](docs/testing.md) for checks.

## Import

On first launch, or later from Arcadia ▸ Import from Arc / Dia / Yab / Ardia / Phi / Dia / Chrome / Brave / Edge / Opera / Vivaldi / Chromium / Helium / Zen / Firefox / Safari. 

## Keyboard

Arcadia uses Arc's defaults, and every one can be changed in Settings ▸ Shortcuts. 

## Privacy and security

Arcadia has no account sync. Spaces, tabs and the archive are plain JSON in
`~/Library/Application Support/Cra`. A built-in blocker.

## Credits and license

Arcadia is based on [Cra](https://github.com/VictorKildahl/cra) by Victor Kildahl. 
