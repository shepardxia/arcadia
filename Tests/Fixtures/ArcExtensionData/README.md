An Arc folder whose Default profile has one extension (Tests/Fixtures/StartDataExtension) with data: `value` is `from-arc`
in chrome.storage.local, and `db-from-arc` in the `kv` store of its IndexedDB `settings`. Both databases were written by
Cra's Chromium on a throwaway profile, with no real browsing data. The sidebar is ArcStubContainer's. Used by the
arc-import-extension-data scenario.
