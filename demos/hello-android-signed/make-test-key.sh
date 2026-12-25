# A throwaway signing key for the demo, in rules/sign's key format. It is
# made once and cached; anyone can read it, which is fine for a demo and
# never for a real app's key (README.md, "Signing").
set -euo pipefail
ks=/tmp/test.p12
"$JAVA_HOME/bin/keytool" -genkeypair -keystore "$ks" -storetype PKCS12 -storepass android -keypass android \
  -alias demo -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=caos-android demo" >&2
{
  echo "package=dev.caos.demo.hello"
  echo "keystore-base64=$(base64 -w0 "$ks")"
  echo "store-password=android"
  echo "key-alias=demo"
  echo "key-password=android"
} > /tmp/key
caos put /tmp/key /cas/out
