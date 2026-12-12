# Arcadia artwork

The green-leaf logo and its monochrome menu bar template live in `resources/brand/`. The default Dock icon layers the logo over `brand/arcadia-glass.png`, whose alpha channel lets the Dock background show through.

Run `swift scripts/make-app-icons.swift --icns` to regenerate the macOS bundle icon. Run the same script without arguments for the picker previews, or with `--ios` for the mobile catalog. The additional themed tiles are documented in [arc-icons](arc-icons/README.md).
