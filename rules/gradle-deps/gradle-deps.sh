# rules/gradle-deps: everything Gradle needs or derives from the build scripts
# and the dependencies alone, as a Gradle user home that rules/apk builds
# --offline against.
#
# Args:
#   project  rules/gradle-files' output for the project (NOT the whole
#            project: then every code edit would re-run this job)
#   tasks    optional, the Gradle tasks to run, space-separated (default
#            assembleDebug); name the tasks the apk builds will run, so that
#            everything they resolve is downloaded
#
# How: it builds a skeleton of the project, with one placeholder Kotlin file
# per module, running the same tasks with the same flags as the real build
# (lib/gradle.sh). That downloads every plugin, compiler and library the real
# build resolves, and does the work that depends only on those, which the apk
# builds then reuse:
#   - caches/<gradle version>/kotlin-dsl, caches/jars-*: the compiled build
#     scripts and the instrumented plugin classpath;
#   - caches/transforms-*: each library extracted and dexed;
#   - caches/build-cache-1: task outputs such as the merged library dex.
#
# Output: gradle-home/ (the wrapper distribution and caches/),
# gradle-home-sizes.txt and gradle-deps.log.
set -euo pipefail
fail() { echo "gradle-deps: $*" >&2; exit 1; }
caos get /cas/args/gradle-lib
. /cas/args/gradle-lib

tasks=$(arg tasks assembleDebug)
stage_project
mkdir -p "$GRADLE_USER_HOME"

# A placeholder source in every module (a directory with a src/main
# manifest), so compile tasks have something to compile.
n=0
while IFS= read -r m; do
  module=${m%/src/main/AndroidManifest.xml}
  mkdir -p "$module/src/main/kotlin/caosdeps"
  printf 'package caosdeps\n\ninternal object Placeholder\n' > "$module/src/main/kotlin/caosdeps/Placeholder.kt"
  n=$((n + 1))
done < <(find . -path '*/src/main/AndroidManifest.xml' | sed 's|^\./||')
echo "gradle-deps: $n module(s); running: $tasks" >&2

log=/tmp/gradle-deps.log
# shellcheck disable=SC2086
run_gradle "$log" -PcaosInputHash=deps $tasks

# Keep the wrapper distribution (unpacked, with its .ok marker) and the
# caches. Drop the distribution zip, lock files and daemon-only state.
out=/tmp/out
mkdir -p "$out/gradle-home"
mv "$GRADLE_USER_HOME/wrapper" "$out/gradle-home/wrapper"
mv "$GRADLE_USER_HOME/caches" "$out/gradle-home/caches"
find "$out/gradle-home" \( -name '*.zip' -path '*/wrapper/dists/*' -o -name '*.lck' -o -name '*.lock' -o -name 'gc.properties' \) -type f -delete
du -sh "$out"/gradle-home/caches/* "$out"/gradle-home/caches/*/* 2>/dev/null | sort -h > "$out/gradle-home-sizes.txt" || true
cp "$log" "$out/gradle-deps.log"
caos put "$out" /cas/out
