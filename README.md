# caos-android

Build rules for Android apps in caos. Any Gradle project with its own wrapper
builds into an APK, in three cached jobs, so that editing app code re-runs
only the last one.

## Using the rules from another repository

Name the rules by locator, pinned to a commit of this repository, and pass
your Android project (the directory holding `settings.gradle.kts`). For
example, as the `.caos-expr` of a directory in your repository (one
expression per line; a line cannot be wrapped):

```text
FILES=run --base:@@=github:softmax-universe/caos-android?rev=<sha>&dir=rules/gradle-files --project:@=DEEP-DEPS/android
GRADLE=run --base:@@=github:softmax-universe/caos-android?rev=<sha>&dir=rules/gradle-deps --project=$FILES
run --base:@@=github:softmax-universe/caos-android?rev=<sha>&dir=rules/apk --project:@=DEEP-DEPS/android --gradle-deps=$GRADLE --module=app
```

Evaluating that directory builds the APK. A locator descends through this
repository's evaluated root, so each rule arrives with its image in place.
[`demos/hello-android`](demos/hello-android/.caos-expr) is the same thing
with `DEPS` in place of locators.

## The rules

| rule | takes | returns | re-runs when |
|---|---|---|---|
| [`rules/gradle-files`](rules/gradle-files/gradle-files.sh) | `project` | the project cut down to its Gradle files: settings and build scripts, `gradle.properties`, the wrapper, `gradle/` (version catalogs), `buildSrc` and included builds, the `AndroidManifest.xml` files, `google-services.json` | anything in the project changes (a short job: it only copies files) |
| [`rules/gradle-deps`](rules/gradle-deps/gradle-deps.sh) | `project` (gradle-files' output), `tasks` (default `assembleDebug`) | `gradle-home/`: Gradle, every plugin and library the build resolves, and the work that depends only on them | gradle-files' OUTPUT changes: a dependency, a plugin, the Gradle version or a manifest |
| [`rules/apk`](rules/apk/apk.sh) | `project`, `gradle-deps`, `module` (default `app`), `variant` (default `debug`) | the module's APKs, `build.log`, `timings.txt` | the project changes |

`rules/gradle-deps` is the only job that downloads; `rules/apk` builds
`--offline`. It gets its speed by building a skeleton of the project (one
placeholder source per module) with the same tasks and flags as the real
build, and keeping Gradle's caches: the compiled build scripts, each library
extracted and dexed, and build-cache entries. The APK build then compiles
only your code. Gradle reuses those caches only when both jobs build at the
same paths with the same flags, which is why both take them from
[`rules/lib/gradle.sh`](rules/lib/gradle.sh).

`rules/apk` passes `-PcaosInputHash=<12 hex>`, the content hash of the
project, since a job has no git checkout to describe. A build script can
stamp it into `versionName`, as the demo does.

## What the image holds

[`images/android`](images/android/flake.nix): JDK 17 and the Android SDK
with platforms 34, 35 and 36 and the matching build-tools. There is no
emulator, system image or NDK. The SDK is read-only, so Gradle cannot
install a platform the image lacks: an app whose `compileSdk` is not listed
fails, and the fix is a line in that flake. The Android Gradle plugin is
pointed at the SDK's `aapt2` (`-Pandroid.aapt2FromMavenOverride`), because
the one it downloads from Maven cannot run in a nix image.

## Signing

Debug builds are signed with a fresh debug key each time, so a new build
does not install over an earlier one. Signing with a stable key is planned as
a separate signer that holds the keys; the rules here never see one.

## How the repository is put together

The root [`.caos-expr`](.caos-expr) works as caos' own and caos-apple's do.
It mounts caos' core at `caos-core/`, from a pinned caos rev, and runs caos'
`deep-deps` over the tree, so any directory can name what it depends on in a
`DEPS` file and find it at `DEEP-DEPS/<name>`.

The root [`flake.lock`](flake.lock) is the one nixpkgs pin for every image
here. Move it with `caos-std/flake-update` on this directory.

## Not yet

- Signing with a stable key (above).
- Release builds: `variant=release` should work, but is untested.
- App bundles (`.aab`), tests, lint.
- A per-module cut: `rules/apk` takes the whole project, so an edit to one
  module rebuilds every module's APK job.
