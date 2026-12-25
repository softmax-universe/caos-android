# rules/gradle-files: the part of an Android project that decides what Gradle
# downloads and how the build is set up, and nothing else. Its output is what
# rules/gradle-deps takes, so editing app code changes this job's INPUT but not
# its OUTPUT, and gradle-deps is answered from the cache.
#
# Args: project, the directory holding settings.gradle(.kts).
# Output: a tree with, at the same paths:
#   - settings.gradle(.kts), every build.gradle(.kts), gradle.properties,
#     gradlew and gradle/ (the wrapper and any version catalog);
#   - buildSrc/ and every included build (a directory with its own settings
#     file), whole, since they are code that configures the build;
#   - every AndroidManifest.xml under a src/ directory;
#   - google-services.json, read by its plugin at configuration time.
set -euo pipefail
fail() { echo "gradle-files: $*" >&2; exit 1; }

[ -e /cas/args/project ] || fail "project is required"
caos get -r /cas/args/project || fail "fetching project failed"
cd /cas/args/project
[ -e settings.gradle.kts ] || [ -e settings.gradle ] || fail "project holds no settings.gradle(.kts)"

out=/tmp/out
mkdir -p "$out"
keep() { mkdir -p "$out/$(dirname "$1")"; cp -rL "$1" "$out/$1"; }

# Whole directories first: buildSrc and included builds.
whole=()
[ -d buildSrc ] && whole+=(buildSrc)
while IFS= read -r s; do
  d=$(dirname "$s"); d=${d#./}
  [ "$d" = . ] || whole+=("$d")
done < <(find -L . -path ./buildSrc -prune -o \( -name settings.gradle.kts -o -name settings.gradle \) -print)
for d in "${whole[@]}"; do keep "$d"; done

inside_whole() {
  local f=$1 d
  for d in "${whole[@]}"; do case $f in "$d"/*) return 0 ;; esac; done
  return 1
}

while IFS= read -r f; do
  f=${f#./}
  inside_whole "$f" || keep "$f"
done < <(
  find -L . \( -name build -o -name .gradle -o -name .kotlin -o -name .idea \) -prune -o -type f \( \
      -name 'settings.gradle' -o -name 'settings.gradle.kts' \
      -o -name 'build.gradle' -o -name 'build.gradle.kts' \
      -o -name 'gradle.properties' -o -name 'google-services.json' \
      -o -path '*/src/*/AndroidManifest.xml' \) -print
  [ -e gradlew ] && echo ./gradlew
  [ -d gradle ] && find -L ./gradle -type f
)

echo "gradle-files: kept $(find "$out" -type f | wc -l) file(s)" >&2
caos put "$out" /cas/out
