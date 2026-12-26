#!/bin/zsh
# One-time: makes a "Nook Developer" code-signing certificate in your login keychain, which
# scripts/build-app.sh then signs every build with. One identity across builds means macOS
# remembers Nook's Accessibility and camera permissions instead of asking after each update.
# Self-made, so macOS shows it as untrusted; that's fine for signing your own builds.
set -euo pipefail
chain=${NOOK_KEYCHAIN:-$HOME/.nook/signing/nook.keychain-db}
chain_dir=${chain:h}
if [[ -f $chain ]]; then echo "Already set up."; exit 0; fi
work=$(mktemp -d); trap 'rm -rf $work' EXIT
mkdir -p $chain_dir; chmod 700 $chain_dir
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
pw=$(openssl rand -hex 24)
printf %s "$pw" > $chain_dir/password
chmod 600 $chain_dir/password
openssl pkcs12 -export -inkey $work/key.pem -in $work/cert.pem -name "Nook Developer" -out $work/nook.p12 -passout pass:$pw
security create-keychain -p "$pw" "$chain"
security set-keychain-settings "$chain"
security import $work/nook.p12 -k "$chain" -P "$pw" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$pw" "$chain" >/dev/null 2>&1 || true
security unlock-keychain -p "$pw" "$chain"
echo "Made the Nook Developer certificate in $chain."
