# rules/lib/gradle.sh: what rules/gradle-deps and rules/apk share, sourced by
# both. Gradle reuses the work gradle-deps cached (compiled build scripts,
# dexed libraries, build-cache entries) only if the build runs at the SAME
# paths with the SAME flags, so both take them from here.
#
# Bound into each rule as the `gradle-lib` arg (see each .caos-expr).

export HOME=/tmp/home
export GRADLE_USER_HOME=/tmp/gradle-home
export ANDROID_USER_HOME=/tmp/android-user
PROJECT_DIR=/tmp/project
mkdir -p "$HOME" "$ANDROID_USER_HOME"

# arg NAME DEFAULT: a string arg, or DEFAULT when it is not bound.
arg() {
  if [ -e "/cas/args/$1" ]; then caos get "/cas/args/$1"; tr -d '\n' < "/cas/args/$1"; else printf '%s' "$2"; fi
}

# stage_project: copy the `project` arg to $PROJECT_DIR, writable, and cd there.
stage_project() {
  [ -e /cas/args/project ] || fail "project is required: the directory holding settings.gradle(.kts)"
  caos get -r /cas/args/project || fail "fetching project failed"
  mkdir -p "$PROJECT_DIR"
  cp -rL /cas/args/project/. "$PROJECT_DIR/"
  chmod -R u+w "$PROJECT_DIR"
  cd "$PROJECT_DIR"
  [ -e settings.gradle.kts ] || [ -e settings.gradle ] || fail "project holds no settings.gradle(.kts)"
  [ -e gradlew ] || fail "project holds no gradlew: the rules run the project's own wrapper"
}

# run_gradle LOG ARGS...: the project's wrapper with the shared flags. On
# failure, the log's tail goes to stderr and the job fails.
run_gradle() {
  local log=$1; shift
  if ! bash ./gradlew --no-daemon --console=plain --stacktrace --build-cache \
      -Pandroid.aapt2FromMavenOverride="$AAPT2" \
      -Pkotlin.compiler.execution.strategy=in-process \
      "$@" >"$log" 2>&1; then
    echo "gradle $*: failed; the last 200 lines of its log:" >&2
    tail -n 200 "$log" >&2
    exit 1
  fi
}
