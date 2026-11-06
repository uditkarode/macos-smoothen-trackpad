#!/bin/zsh
# Builds TrackpadSmooth, copies it to ~/Applications, and runs it at login (restarted if it crashes).
set -e
cd "${0:A:h}"
./build.sh

app=~/Applications/TrackpadSmooth.app
mkdir -p ~/Applications
rm -rf $app
cp -R TrackpadSmooth.app $app

plist=~/Library/LaunchAgents/local.trackpadsmooth.plist
mkdir -p ~/Library/LaunchAgents
cat > $plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.trackpadsmooth</string>
<key>ProgramArguments</key><array><string>$app/Contents/MacOS/TrackpadSmooth</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
<key>StandardOutPath</key><string>$HOME/Library/Logs/TrackpadSmooth.log</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/TrackpadSmooth.log</string>
</dict></plist>
EOF
launchctl bootout gui/$UID $plist 2>/dev/null || true
launchctl bootstrap gui/$UID $plist
echo "Installed. If asked, turn on TrackpadSmooth in System Settings > Privacy & Security > Accessibility."
