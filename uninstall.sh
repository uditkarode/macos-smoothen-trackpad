#!/bin/zsh
# Stops TrackpadSmooth and removes it from login items and ~/Applications.
plist=~/Library/LaunchAgents/local.trackpadsmooth.plist
launchctl bootout gui/$UID $plist 2>/dev/null
rm -f $plist
rm -rf ~/Applications/TrackpadSmooth.app
echo "Uninstalled. You can also remove TrackpadSmooth from System Settings > Privacy & Security > Accessibility."
