# TrackpadSmooth

If you use an Apple Magic Trackpad or any other trackpad that has a polling rate lower than your display's refresh rate, scrolling/pinching/gestures can feel laggy. TrackpadSmooth fixes this by smoothening your trackpad inputs to match your display's refresh rate! It holds trackpad input back by about 10 ms and sends it once per display refresh, with in-between positions for the missing inputs.

## Requirements

- macOS 27
- Xcode Command Line Tools (`xcode-select --install`)

## Install

```
git clone https://github.com/uditkarode/macos-smoothen-trackpad
cd macos-smoothen-trackpad
./install.sh
```

Then turn on `TrackpadSmooth` in System Settings > Privacy & Security > Accessibility.

## Uninstall

```
./uninstall.sh
```
