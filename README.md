<p align="center">
  <img src="resources/app-icons/arcadia.png" alt="Arcadia logo" width="128" height="128">
</p>

<h1 align="center">Arcadia</h1>

<p align="center">A native macOS browser with spaces, pinned tabs, nested split views, and a searchable command bar.</p>

## Build and open Arcadia

On a Mac with Xcode 16 or newer, run these commands from this checkout. The first build downloads the pinned Chromium engine.

```sh
scripts/build.sh debug
open build/Arcadia.app
```

See the [development guide](docs/development.md) for build options and the [testing guide](docs/testing.md) for checks.
The iPhone app lives in [iOS/](iOS/).

## Coming from Arc

| Arc feature | Arcadia |
|---|:---:|
| Spaces | ✅ |
| Pinned tabs | ✅ |
| Today tabs and auto-archive | ✅ |
| Favorites | ✅ |
| Folders | ✅ |
| Command bar | ✅ |
| Little Arc | ✅ |
| Split View | ✅ |
| Picture in Picture | ✅ |
| Developer Mode | ✅ |
| Library | ✅ Media, Downloads, Easels, Spaces, Boosts and Archive; screenshots you take show up by themselves in the Library button's downloads list, ready to drag onto a page |
| Air Traffic Control | ✅ |
| Live folders | ✅ |
| Profiles | ✅ |
| Private windows | ✅ |
| Arc's keyboard shortcuts | ✅ |
| Import from Arc | ✅ |
| Easels | ✅ |
| Boosts | ✅ |
| Peek | ✅ |
| Netflix, Disney+, Spotify and other DRM streaming | ✅ In Safari's engine with Apple's FairPlay; Disney+ and Prime Video [confirmed playing signed in](docs/protected-media.md#confirmed-playing). Not only a fixed list: [any site whose Widevine fails](docs/protected-media.md#widevine-that-fails) moves to Safari's engine by itself, signed in |
| Notes | Left out: Arc itself no longer makes new Notes |
| Arc Max | Ask on Page, Instant Links, Tidy Tabs, Tidy Tab Titles, Tidy Downloads and 5-Second Previews, on the Mac's Apple Intelligence; only Instant Links' search queries leave the Mac, to the search engine |

## Import

On first launch, or later from Arcadia ▸ Import from Arc or Dia…, Arcadia brings over:

- **Arc:** spaces, pinned tabs, folders, favorites and the archive, plus passwords and
  sign-ins.
- **Yab and Ardia:** spaces, pinned tabs, folders and favorites, plus sign-ins and
  extensions, and Ardia's passwords. A space with sign-ins of its own lands on an Arcadia profile.
- **Phi:** spaces, pinned tabs, folders and favorites, plus passwords, sign-ins and
  extensions. A space on another Phi profile lands on an Arcadia profile.
- **Dia, Chrome, Brave, Edge, Opera, Vivaldi, Chromium, Helium:** tabs, bookmarks, history,
  passwords, sign-ins and extensions.
- **Zen and Firefox:** open tabs, bookmarks and history, and Zen's spaces, Essentials and
  pinned tabs.
- **Safari:** whatever Safari exports itself (File ▸ Export Browsing Data): bookmarks,
  history and passwords.

Spaces with the same name merge, tabs that are already there are skipped, and every
step can be skipped.

## Keyboard

Arcadia uses Arc's defaults, and every one can be changed in Settings ▸ Shortcuts. The ones
you'll use most:

| Shortcut | Action |
|---|---|
| <kbd>⌘</kbd> <kbd>T</kbd> | New tab (command bar) |
| <kbd>⌘</kbd> <kbd>L</kbd> | Edit the URL |
| <kbd>⌘</kbd> <kbd>W</kbd> | Close tab |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>T</kbd> | Restore closed tab |
| <kbd>⌘</kbd> <kbd>D</kbd> | Pin or unpin tab |
| <kbd>⌘</kbd> <kbd>S</kbd> | Show or hide the sidebar |
| <kbd>⌃</kbd> <kbd>1</kbd>…<kbd>9</kbd> | Go to space |
| <kbd>⌘</kbd> <kbd>1</kbd>…<kbd>9</kbd> | Go to tab |
| <kbd>⌃</kbd> <kbd>Tab</kbd> | Switch to recent tab |
| <kbd>⌃</kbd> <kbd>⇧</kbd> <kbd>=</kbd> | Split view |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>N</kbd> | New Little Window |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>N</kbd> | New incognito window |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd> | Copy URL |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>K</kbd> | Clear Today |
| <kbd>⌘</kbd> <kbd>Y</kbd> | History and archive |
| <kbd>⌃</kbd> <kbd>D</kbd> | Developer Mode |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>I</kbd> | DevTools |

Pages get the first chance at shortcuts Arcadia doesn't reserve, like in Chrome, so ⌘F in
Google Docs works.

## Privacy and security

Arcadia has no account, and it shares nothing about how you use it unless you turn that on:
anonymous daily usage stats and crash reports, never the sites you visit
([what they hold](docs/sharing.md)). Spaces, tabs and the archive are plain JSON in
`~/Library/Application Support/Cra`. A built-in blocker stops
requests to more than 22,000 ad and tracker domains.

## Credits and license

Arcadia is based on [Cra](https://github.com/VictorKildahl/cra) by Victor Kildahl. See the [MIT license](LICENSE).
Arc is a trademark of The Browser Company.
