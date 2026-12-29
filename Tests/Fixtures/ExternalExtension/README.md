A data folder in which an app left an extension for Chromium to install: `Chromium/External Extensions/<id>.json`
names a package beside it, as an app that ships a Chromium extension does. Chromium installs it by itself in every
profile, as location 2 (EXTERNAL_PREF), turned off until the person turns it on. `Dropped.crx` is the made-up package
of `Tests/Fixtures/Dropped.crx`; its key gives the ID the descriptor is named after, acfegkeogbdbagagoiedckachnmnhfpk.
It is a copy, not a link: a scenario copies this folder into its data folder. Change both together.
For `Tests/Scenarios/extension-external-install.scenario`.
