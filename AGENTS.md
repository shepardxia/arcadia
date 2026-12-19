# Repository Guidelines

## Find the owner of a change

Arcadia is a native macOS browser with a Swift shell and an embedded Chromium engine. Start with the path that handles the user's action.

| If the issue involves | Start here |
| --- | --- |
| Sidebar reveal, hover, or window focus | `Sources/Cra/UI/Windows/FloatingSidebar.swift` and `MainWindowController.swift` in the same directory |
| Peek, Little Windows, or a link opening in the wrong profile | `Sources/Cra/Services/BrowserManager.swift` for link routing, then `UI/Windows/LittleWindowController.swift` under `Sources/Cra/` for the preview |
| Command-T suggestions or ranking | `Sources/Cra/UI/CommandBar/CommandBarController.swift` for input and selection, `Sources/Cra/Services/SuggestionEngine.swift` for results |
| Arc import or missing extensions | `Sources/Cra/UI/Onboarding/ImportFlow.swift`, `Sources/Cra/Services/Import/`, and `Sources/Cra/Services/ExtensionStore.swift` |

Shared models and layout rules belong in `Packages/CraCore/`. Keep it independent of AppKit, SwiftUI, and Chromium. Native window and view code belongs in `Sources/Cra/`. The Chromium bridge lives in `engine/chromium/cra/` and exposes its Swift interface through `Sources/CraEngine/include/CraEngine.h`. Bundled artwork and app metadata live in `resources/`. Follow the surrounding Swift style: four spaces, `UpperCamelCase` types, and `lowerCamelCase` members.

## Build and run

From the checkout root, run `scripts/build.sh debug` to build and sign `build/Arcadia.app`. It uses the pinned engine, so Swift changes need only a shell build. Launch with `open build/Arcadia.app`. An engine-side change requires a matching framework build. See the [engine guide](docs/chromium-engine.md).

The app still uses `~/Library/Application Support/Cra` and the existing Safe Storage keychain item. Preserve those identifiers when changing branding. Keep the configured local signer (`git config --local --get arcadia.signingIdentity`) stable across developer builds. Set `CRA_DATA_DIR` to a disposable directory for profile tests. For private-window fixes, check which profile owns the page, history writes, and extension permissions.

## Test the reported behavior

| Change | Focused check |
| --- | --- |
| A pure rule such as Shift-click opening Peek | `swift test --package-path Packages/CraCore --filter PeekTriggerTests` |
| Sidebar hover or animation | `bash scripts/test-floating-sidebar.sh` uses an offscreen AppKit panel |
| Extensions visible in incognito | `scripts/scenario.sh incognito-extension-list` uses a throwaway profile and fixture extensions |

Put Swift Testing suites in `Packages/CraCore/Tests/CraCoreTests/<Feature>Tests.swift` and browser scenarios in `Tests/Scenarios/`. For persistence changes, exercise an older saved fixture. Run `scripts/lint.py` for repository lint and `scripts/test.sh` before a PR. The [testing guide](docs/testing.md) documents the coverage gates of 85% for CraCore and 70% for measured changed lines.

## Commits and pull requests

Use an imperative subject that names the behavior, such as “Keep page text from showing through the floating sidebar.” Follow the [PR template](.github/pull_request_template.md): describe what changed and why, link the relevant issue, and record what you tested. Include a screenshot or short clip for visible changes. Use paired Arc and Arcadia captures for a parity fix.
