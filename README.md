# TrackpadSmooth

A trackpad reports finger movement at a fixed rate, which can be lower than the refresh rate of a high refresh rate display. macOS moves things on screen once per report, so scrolling, pinching and swiping between spaces update less often than the display can show.

TrackpadSmooth holds trackpad input back by about 10 ms and sends it on once per display refresh, with in-between positions for the frames that fall between reports.

It smooths:

- two-finger scrolling, including momentum
- pinch to zoom and rotate
- swipes between spaces and into Mission Control or App Exposé

The cursor keeps the trackpad's rate, because macOS moves it before any app can see the input.

## Requirements

- macOS 27
- Xcode Command Line Tools (`xcode-select --install`)

## Install

```
git clone https://github.com/uditkarode/macos-smoothen-trackpad
cd macos-smoothen-trackpad
./install.sh
```

Then turn on TrackpadSmooth in System Settings > Privacy & Security > Accessibility. It starts at login, and its menu bar icon turns smoothing on and off.

The first build adds a code signing certificate named "TrackpadSmooth Local Signing" to your login keychain, so the Accessibility permission stays valid when you rebuild.

## Uninstall

```
./uninstall.sh
```
