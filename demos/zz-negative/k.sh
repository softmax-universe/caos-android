set -euo pipefail
ks=/tmp/t.p12
"$JAVA_HOME/bin/keytool" -genkeypair -keystore "$ks" -storetype PKCS12 -storepass android -keypass android -alias x -keyalg RSA -keysize 2048 -validity 100 -dname "CN=other" >&2
printf 'package=com.example.other\nkeystore-base64=%s\nstore-password=android\nkey-alias=x\nkey-password=android\n' "$(base64 -w0 "$ks")" > /tmp/key
caos put /tmp/key /cas/out
