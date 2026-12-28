# App icon

The iPhone, iPad and Mac app icon is Merc's face, winking, on navy: the art the
founder supplied on 2026-12-23. It replaces direction C, "Face" (2.3.1 to 2.3.2).

- `ios/Mercurius/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png` is the
  master: 1024 × 1024, full-bleed, RGB with no alpha, because iOS applies its own
  mask. There is no vector version of it yet.
- `mercurius-app-icon-ios.svg` is the previous icon's master, kept for reference. The
  website still uses that art (`marketing/assets/brand/mercurius-app-icon.svg`).
- The Mac set comes from that PNG, on Apple's macOS grid (824 px plate, 185 px
  radius, soft shadow). From `ios/`:

  ```bash
  python3 scripts/make-mac-icon.py Mercurius/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png MercuriusMac/Resources/MacAssets.xcassets/MacAppIcon.appiconset
  ```

The icon ships with the app binary, so a new icon needs a new build.
