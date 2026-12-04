#!/bin/zsh
# One-time: makes a "Nook Developer" code-signing certificate in your login keychain, which
# scripts/build-app.sh then signs every build with. One identity across builds means macOS
# remembers Nook's Accessibility and camera permissions instead of asking after each update.
# Self-made, so macOS shows it as untrusted; that's fine for signing your own builds.
set -euo pipefail
if security find-identity -p codesigning | grep -q '"Nook Developer"'; then echo "Already set up."; exit 0; fi
work=$(mktemp -d); trap 'rm -rf $work' EXIT
cat > $work/cert.cnf <<'CNF'
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = Nook Developer
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
openssl req -x509 -newkey rsa:2048 -nodes -keyout $work/key.pem -out $work/cert.pem -days 3650 -config $work/cert.cnf 2>/dev/null
pw=$(openssl rand -hex 16)
openssl pkcs12 -export -inkey $work/key.pem -in $work/cert.pem -name "Nook Developer" -out $work/nook.p12 -passout pass:$pw
# Only codesign may use the key, so signing never asks.
security import $work/nook.p12 -k ~/Library/Keychains/login.keychain-db -P "$pw" -T /usr/bin/codesign
echo "Made the Nook Developer certificate. Builds are now signed with it."
