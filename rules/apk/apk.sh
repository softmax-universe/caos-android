# rules/apk: build one module's APK, offline, against rules/gradle-deps' cache.
#
# Args:
#   project      the directory holding settings.gradle(.kts), whole
#   gradle-deps  rules/gradle-deps' output for the same project
#   module       optional, the Gradle module path (default app; `feature:app`
#                for a nested one)
#   variant      optional, the build variant (default debug)
#
# The build has no git checkout, so it passes -PcaosInputHash=<12 hex>, the
# content hash of `project`: a build script may stamp it into versionName.
#
# Output: the module's APKs (everything under build/outputs/apk/<variant>/),
# build.log, and timings.txt (seconds per phase).
set -euo pipefail
fail() { echo "apk: $*" >&2; exit 1; }
caos get /cas/args/gradle-lib
. /cas/args/gradle-lib

timings=/tmp/timings.txt
last=$SECONDS
mark() { printf '%-20s %4ds\n' "$1" $((SECONDS - last)) >> "$timings"; last=$SECONDS; }

module=$(arg module app)
[[ $module =~ ^:?[A-Za-z0-9_.-]+(:[A-Za-z0-9_.-]+)*$ ]] || fail "module must be a Gradle path such as app or feature:app, got '$module'"
module=${module#:}
variant=$(arg variant debug)
[[ $variant =~ ^[a-z][A-Za-z0-9]*$ ]] || fail "variant must be a variant name such as debug, got '$variant'"

[ -e /cas/args/gradle-deps ] || fail "gradle-deps is required: rules/gradle-deps' output"
caos get -r /cas/args/gradle-deps || fail "fetching gradle-deps failed"
mark 'fetch gradle-home'
# Gradle writes into its user home (locks, file hashes), so build on a copy.
cp -rL /cas/args/gradle-deps/gradle-home "$GRADLE_USER_HOME"
chmod -R u+w "$GRADLE_USER_HOME"
mark 'copy gradle-home'

stage_project
mark 'fetch+copy project'

hash=$(caos hash /cas/args/project | cut -c1-12)
task=":$module:assemble${variant^}"
log=/tmp/build.log
run_gradle "$log" --offline -PcaosInputHash="$hash" "$task"
mark 'gradle'

apkdir="${module//://}/build/outputs/apk/$variant"
out=/tmp/out
mkdir -p "$out"
found=0
while IFS= read -r apk; do cp "$apk" "$out/"; found=$((found + 1)); done < <(find "$apkdir" -name '*.apk' 2>/dev/null)
[ "$found" -gt 0 ] || { tail -n 50 "$log" >&2; fail "$task produced no APK under $apkdir"; }
cp "$log" "$out/build.log"
cp "$timings" "$out/timings.txt"
caos put "$out" /cas/out
