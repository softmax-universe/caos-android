# rules/sign: sign an APK with a key bound to its package name.
#
# Args:
#   apk   an APK: a blob, or a tree holding exactly one .apk (rules/apk's
#         output for one module)
#   key   optional, a key in the format below, passed as an ordinary arg. A
#         key passed this way is visible to anyone who can read the request,
#         so it is for test keys only. Without it, the keys are the secrets
#         granted to this rule, at /secret/<name>.
#
# A key is a text file of key=value lines:
#   package=<the applicationId it may sign>
#   keystore-base64=<the keystore file (PKCS12 or JKS), base64, one line>
#   store-password=<its password>
#   key-alias=<the key's alias>
#   key-password=<the key's password>
#
# The rule signs with the one key whose `package` is the APK's package name,
# so a key granted for one app cannot sign another, and the caller never
# chooses a key. Everything a caller passes is untrusted: the APK is only
# signed, never run.
#
# Output: the signed APK, under the input's file name, and signing.txt with
# the signer certificate's digests (apksigner verify --print-certs), to check
# against the installed app's.
set -euo pipefail
fail() { echo "sign: $*" >&2; exit 1; }
# apksigner is a script that runs `java`; the image has the JDK at JAVA_HOME
# only.
export PATH="$JAVA_HOME/bin:$PATH"

work=/tmp/sign
mkdir -p "$work"
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT

# The APK.
[ -e /cas/args/apk ] || fail "apk is required: an APK, or rules/apk's output"
caos get -r /cas/args/apk || fail "fetching apk failed"
if [ -d /cas/args/apk ]; then
  mapfile -t apks < <(find -L /cas/args/apk -maxdepth 1 -type f -name '*.apk')
  [ "${#apks[@]}" -eq 1 ] || fail "apk must hold exactly one .apk, found ${#apks[@]}"
  apk=${apks[0]}
  name=$(basename "$apk")
else
  apk=/cas/args/apk
  name=app.apk
fi

bt=$(dirname "$AAPT2")
package=$("$AAPT2" dump packagename "$apk" 2>/dev/null | tr -d '\r\n') || true
[[ $package =~ ^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$ ]] || fail "could not read a package name from $name"

# The keys: the `key` arg, or every granted secret.
keys=()
if [ -e /cas/args/key ]; then
  caos get /cas/args/key
  keys=(/cas/args/key)
elif [ -d /secret ]; then
  for f in /secret/*; do [ -f "$f" ] && keys+=("$f"); done
fi
[ "${#keys[@]}" -gt 0 ] || fail "no key: grant one to this rule as a secret (see the README), or pass a test key as \`key\`"

field() { sed -n "s/^$2=//p" "$1" | head -n 1 | tr -d '\r'; }
key=
for k in "${keys[@]}"; do
  if [ "$(field "$k" package)" = "$package" ]; then
    [ -z "$key" ] || fail "more than one key is bound to $package"
    key=$k
  fi
done
if [ -z "$key" ]; then
  bound=$(for k in "${keys[@]}"; do field "$k" package; done | sort -u | tr '\n' ' ')
  fail "no key is bound to $package (keys here are bound to: ${bound:-nothing})"
fi

for f in keystore-base64 store-password key-alias key-password; do
  [ -n "$(field "$key" "$f")" ] || fail "the key for $package has no $f= line"
done
field "$key" keystore-base64 | base64 -d > "$work/keystore" 2>/dev/null || fail "the key for $package has a keystore-base64 that is not base64"
# Passwords go through the environment, never argv.
KS_PASS=$(field "$key" store-password) KEY_PASS=$(field "$key" key-password) \
  "$bt/apksigner" sign \
    --ks "$work/keystore" --ks-pass env:KS_PASS \
    --ks-key-alias "$(field "$key" key-alias)" --key-pass env:KEY_PASS \
    --out "$work/$name" "$apk" >"$work/apksigner.log" 2>&1 \
  || fail "apksigner failed for $package: $(grep -v -i pass "$work/apksigner.log" | tail -n 5)"

out=/tmp/out
mkdir -p "$out"
cp "$work/$name" "$out/$name"
"$bt/apksigner" verify --print-certs "$out/$name" > "$out/signing.txt" || fail "the signed APK does not verify"
echo "sign: signed $name ($package)" >&2
caos put "$out" /cas/out
