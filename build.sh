#!/bin/zsh
# Builds TrackpadSmooth.app, signed with a local certificate so the Accessibility permission
# stays valid across rebuilds. The certificate is created in the login keychain on first build.
set -e
cd "${0:A:h}"
identity="TrackpadSmooth Local Signing"
if ! security find-identity -p codesigning | grep -q "\"$identity\""; then
    tmp=$(mktemp -d)
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout $tmp/key.pem -out $tmp/cert.pem -days 3650 \
        -subj "/CN=$identity" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey $tmp/key.pem -in $tmp/cert.pem -out $tmp/id.p12 -passout pass:local
    security import $tmp/id.p12 -k ~/Library/Keychains/login.keychain-db -P local -T /usr/bin/codesign >/dev/null
    rm -rf $tmp
fi

app=TrackpadSmooth.app
mkdir -p $app/Contents/MacOS
swiftc -O Sources/*.swift -o $app/Contents/MacOS/TrackpadSmooth
cat > $app/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.trackpadsmooth</string>
<key>CFBundleName</key><string>TrackpadSmooth</string>
<key>CFBundleExecutable</key><string>TrackpadSmooth</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign "$identity" $app
