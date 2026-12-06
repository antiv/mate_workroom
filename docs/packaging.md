# Pakovanje i distribucija (MATE Desktop)

Konfiguracija za [`flutter_distributor`](https://distributor.leanflutter.dev/) je pripremljena u korenu projekta (`distribute_options.yaml`).

## Preduslovi

```bash
dart pub global activate flutter_distributor
```

## macOS (DMG + potpisivanje / notarizacija)

1. Izgradnja DMG paketa:
   ```bash
   flutter_distributor package --platform macos --target dmg
   ```
   *(zahteva `appdmg`: `npm install -g appdmg`)*

2. Potpisivanje i notarizacija (za distribuciju van App Store-a, sa isključenim App Sandbox-om):
   ```bash
   codesign --deep --force --options runtime \
     --entitlements macos/Runner/Release.entitlements \
     --sign "Developer ID Application: <YOUR TEAM>" \
     build/macos/Build/Products/Release/mate_desktop.app

   xcrun notarytool submit dist/<version>/mate_desktop-<version>-macos.dmg \
     --apple-id "<APPLE_ID>" --team-id "<TEAM_ID>" --password "<APP_SPECIFIC_PW>" --wait

   xcrun stapler staple dist/<version>/mate_desktop-<version>-macos.dmg
   ```

## Windows i Linux

```bash
# Windows (ZIP / MSIX)
flutter_distributor package --platform windows --target zip

# Linux (AppImage)
flutter_distributor package --platform linux --target appimage
```
