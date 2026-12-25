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

`rules/apk`'s debug builds are signed with a fresh debug key each time, so a
new build does not install over an earlier one. [`rules/sign`](rules/sign/sign.sh)
re-signs an APK with a key of yours, held as a caos secret. It returns the
signed APK and `signing.txt`, the signer certificate's digests.

**What you grant.** Not `rules/sign` itself, but a one-line directory in
your app's repository that curries it with `apk` bound to your own build:

```text
curry --base:@@=github:softmax-universe/caos-android?rev=<sha>&dir=rules/sign --apk:@=DEEP-DEPS/app
```

with a `DEPS` line mounting the directory that builds your APK (`rules/apk`)
as `app`. That directory runs no code of its own. Its evaluated tree holds
everything it mounts, down to your source, so a grant approves exactly the
versions of your app you name in the reader:

- `reader:@@=git+https://github.com/<you>/<app>?ref=refs/heads/main&dir=<that directory>`
  approves the newest 20 commits of the branch (`since=<sha>` for another
  range). It is fixed when you push the secret, so **push again after the
  branch moves** to let the new commits sign.
- `reader:@=<path in a session> session=<id>` approves whatever is at that
  path in one session, as it changes, so an agent there can edit and sign.

When the curried tool runs, the server injects the key straight into
`rules/sign`'s job at `/secret/<name>`: it is never in an argument, and a
curried argument cannot be bound again, so no caller can point the granted
tool at another APK. Run it as a tool with no arguments. caos' own
`tests/secrets` grants a curry the same way (`mytool`).

**Which key it uses.** A key is bound to one app: each key states the
`package` (applicationId) it may sign, and the rule signs with the granted
key whose package is the APK's. The caller never names a key, and a key
granted for one app cannot sign another. The binding is inside the secret,
which only you write, so the rule needs no list of apps.

**Who can use it.** A caos secret reaches only requests that present your
SecretReaderKey, that is, your own sessions, and only jobs formed from a
granted tree see the value. Granting `rules/sign` itself would also work,
but would sign any APK of the bound package that your sessions build, from
any source; granting your app's curry limits it to the source you approved.

### Granting a key

1. Write the key file, OUTSIDE your secrets directory (every file in that
   directory is a secret of its own). For the debug key a local build uses:

   ```bash
   ks=<path>/debug.keystore
   {
     echo package=<your applicationId>
     echo "keystore-base64=$(base64 < "$ks" | tr -d '\n')"
     echo store-password=android
     echo key-alias=androiddebugkey
     echo key-password=android
   } > <keys-dir>/<app>.key
   chmod 600 <keys-dir>/<app>.key
   ```

2. Add a secret to your secrets directory, granting it to your app's curry
   directory on a branch, in a session, or both:

   ```text
   # <secrets-dir>/android-key-<app>
   value:@=../<keys-dir>/<app>.key
   reader:@@=git+https://github.com/<you>/<app>?ref=refs/heads/main&dir=<curry directory>
   reader:@=<path to the curry directory in the session> session=<session id>
   ```

3. Push it: `caos-cli secrets-push --dir=<secrets-dir> --server=<server>`,
   and again whenever the branch has moved and you want its new commits to
   sign.

[`demos/hello-android-signed`](demos/hello-android-signed/.caos-expr) signs
the demo with a throwaway key passed as the `key` arg instead of a secret.
That arg is for test keys only: anyone who can read the request can read it.

## The emulator

[`rules/emulator`](rules/emulator/emulator.sh) is an Android emulator (API
35, `google_apis`, x86_64) that stays up between calls, for installing an app
and driving it: tap, swipe, type, press keys, run a device shell command, and
read back screenshots, the view hierarchy and logcat.

It is a RESIDENT worker (caos `design/daemons.md`). Every call names a
device with `affinity`, and caos hands every call with the same affinity to
one running process, in order. That process boots the emulator on its first
call and keeps it until a `stop` call or the image's 4-hour cap. Each call
does one `op` and returns `status.txt` and the op's files; `screenshot=true`
adds `screen.png` after any op. Every call also needs a fresh `request-id`:
caos caches results by their arguments, and the device's state is not one of
them. A failed op fails that call only; the device stays up.

A device is a cache, not a lease. A parked device holds a runner slot, and
caos evicts it when other work needs that slot, once it has been idle for
5 minutes (the image's `CAOS_RESIDENT_IDLE_SECS`; servers that predate it
use their own, shorter period). The next call then boots a fresh device
(about 30–60 s) with nothing installed. A sequence of calls that
needs state, such as install and then launch, should be able to start again
from install. A boot also waits only for `sys.boot_completed`, so the
launcher may need a few more seconds before it takes input.

Called as a tool from a session, with `<rule>` the rule's path:

```text
run <rule> {affinity: my-device, request-id: 1, op: install, apk: <hash of rules/apk's output>}
run <rule> {affinity: my-device, request-id: 2, op: launch, package: com.example.app, screenshot: true, wait-ms: 2000}
run <rule> {affinity: my-device, request-id: 3, op: tap, x: 540, y: 1200, screenshot: true}
run <rule> {affinity: my-device, request-id: 4, op: stop}
```

One call at a time is for exploring: dump `ui.xml`, decide, act, look again.
A sequence you already know runs as one call with `op=steps`: `steps` is a
JSON array of the same ops, run in order, each step's files under
`steps/NN-op/`. One call cannot be evicted halfway, and the same APK and
steps make the same calls. Two ops make a script independent of timing and
coordinates: `wait-ui` waits until an element with some text is on screen,
and `tap-text` taps it. The first failing step stops the run, and the call
still returns what the steps made, with `result.txt` saying which step
failed and why:

```text
run <rule> {affinity: my-device, request-id: 5, op: steps, apk: <hash>, steps: '[
  {"op": "install"},
  {"op": "launch", "package": "com.example.app"},
  {"op": "wait-ui", "text": "Open settings", "timeout-ms": 15000},
  {"op": "tap-text", "text": "Open settings", "wait-ms": 1500, "screenshot": true}
]'}
```

It needs KVM. [`images/android-emulator`](images/android-emulator/flake.nix)
asks the runner for `/dev/kvm` (`CAOS_GRANT_DEVICES`), which must be readable
and writable by the worker's uid inside the container. Workers share the
host's network, so each device picks free ports for the emulator and for
adb's server.

## How the repository is put together

The root [`.caos-expr`](.caos-expr) works as caos' own and caos-apple's do.
It mounts caos' core at `caos-core/`, from a pinned caos rev, and runs caos'
`deep-deps` over the tree, so any directory can name what it depends on in a
`DEPS` file and find it at `DEEP-DEPS/<name>`.

The root [`flake.lock`](flake.lock) is the one nixpkgs pin for every image
here. Move it with `caos-std/flake-update` on this directory.

## Not yet

- Release signing configs in the build itself: `rules/sign` signs after the
  build, so a build script's own `signingConfig` is not used.
- Release builds: `variant=release` should work, but is untested.
- App bundles (`.aab`), tests, lint.
- A per-module cut: `rules/apk` takes the whole project, so an edit to one
  module rebuilds every module's APK job.
