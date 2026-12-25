# rules/emulator: an Android emulator that stays up between jobs, driven one
# job at a time.
#
# RESIDENT (caos design/daemons.md). A job's `affinity` names the device: the
# server hands every job with the same affinity to this one process, in
# order, so the emulator boots once and later jobs act on the same running
# device. A job finishes with `caos next`, which posts its result and waits
# for the device's next job. A job that fails is reported with
# `caos next --error`, which fails that job alone: the device stays up.
#
# Args, on every job:
#   affinity    the device's name, chosen by the caller (required)
#   request-id  anything unique per request (required). Results are cached
#               like any run's, and a device's state is not in its args, so
#               without it a second `screenshot` would answer the first.
#   op          what to do (default `status`), below
#   screenshot  `true`: also return screen.png, taken after the op
#   wait-ms     sleep this long after the op, before the screenshot
#
# Ops (every op but `stop` boots the device first if it is not up):
#   status      report the device
#   boot        boot it (nothing more)
#   install     install `apk`: a blob, or a tree of .apk files (rules/apk's
#               or rules/sign's output). Reinstalls over an earlier install.
#   launch      start `package`'s launcher activity, or `activity`
#               (package/.Activity); with neither, the package of `apk`
#   tap         x, y
#   swipe       x1, y1, x2, y2, [duration-ms]
#   text        type `text`
#   key         press `key`: a keycode name (HOME, BACK, ENTER, ...) or number
#   shell       run `cmd` with the device's shell: returns shell.txt and its
#               exit status (a nonzero status is a result, not a failure)
#   screenshot  screen.png (the same as screenshot=true with no op)
#   ui          ui.xml, the screen's view hierarchy (uiautomator dump)
#   logcat      logcat.txt; `clear=true` also clears the log afterwards
#   wait-ui     wait until an element with `text` (its text or content-desc)
#               is on screen, for up to `timeout-ms` (default 10000)
#   tap-text    tap the centre of the first element with `text`
#   steps       run `steps`, a JSON array of these ops (run_steps)
#   stop        shut the device down and end this process
#
# Every result holds status.txt. Coordinates are the device's pixels
# (status.txt gives the screen size).
set -uo pipefail

EMU=/tmp/emu
mkdir -p "$EMU"
export HOME=/tmp/home ANDROID_USER_HOME=/tmp/android-user TMPDIR=/tmp
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd" ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export PATH="$JAVA_HOME/bin:$PATH"
mkdir -p "$HOME" "$ANDROID_AVD_HOME"
AVD=caos

# Workers share the host's network, so the emulator's ports and adb's server
# port are chosen per process, among free ones: another device on the same
# host must not answer this one's adb.
port_free() { ! (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
if [ ! -e "$EMU/adb-port" ]; then
  for p in $(seq 15037 2 15999); do port_free "$p" && { echo "$p" > "$EMU/adb-port"; break; }; done
fi
export ANDROID_ADB_SERVER_PORT
ANDROID_ADB_SERVER_PORT=$(cat "$EMU/adb-port")

log() { echo "emulator: $*" >&2; }
fail() { echo "emulator: $*" >&2; exit 1; }
# Where a job's args are read: /cas/args, or a step's own directory while
# `steps` runs it (run_steps). `apk` is always the call's own.
ARGS=/cas/args
have() { [ -e "$ARGS/$1" ]; }
have_apk() { [ -e /cas/args/apk ]; }
arg() {
  if have "$1"; then
    [ "$ARGS" != /cas/args ] || caos get "/cas/args/$1" >/dev/null
    tr -d '\r' < "$ARGS/$1"
  else
    printf '%s' "${2-}"
  fi
}
int() { [[ $2 =~ ^[0-9]+$ ]] || fail "$1 must be a whole number, got '$2'"; printf '%s' "$2"; }

serial() { echo "emulator-$(cat "$EMU/port")"; }
adb_() { adb -s "$(serial)" "$@"; }
running() { [ -e "$EMU/pid" ] && kill -0 "$(cat "$EMU/pid")" 2>/dev/null; }
booted() { running && [ "$(adb_ shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; }

shutdown() {
  if running; then
    adb_ emu kill >/dev/null 2>&1 || true
    for _ in $(seq 1 20); do running || break; sleep 1; done
    running && kill -9 "$(cat "$EMU/pid")" 2>/dev/null
  fi
  rm -f "$EMU/pid" "$EMU/port" "$EMU/booted-at"
  adb kill-server >/dev/null 2>&1 || true
}
# Eviction and the lifetime cap end the process with SIGTERM.
trap 'shutdown; exit 0' TERM INT

create_avd() {
  [ -e "$ANDROID_AVD_HOME/$AVD.ini" ] && return
  local pkg="system-images;android-$ANDROID_API_LEVEL;google_apis;x86_64"
  echo no | avdmanager create avd -n "$AVD" -k "$pkg" -d pixel_6 --force >"$EMU/avdmanager.log" 2>&1 \
    || fail "avdmanager failed: $(tail -n 20 "$EMU/avdmanager.log")"
  cat >> "$ANDROID_AVD_HOME/$AVD.avd/config.ini" <<CFG
hw.ramSize=4096
hw.cpu.ncore=4
disk.dataPartition.size=6G
hw.keyboard=yes
CFG
}

boot() {
  booted && return
  if running; then
    log "the emulator is up but not booted; waiting"
  else
    [ -c /dev/kvm ] || fail "no /dev/kvm here: the emulator needs a runner that grants it (the image asks with CAOS_GRANT_DEVICES)"
    [ -r /dev/kvm ] && [ -w /dev/kvm ] || fail "/dev/kvm is not readable and writable by uid $(id -u): the runner must grant it to the worker"
    create_avd
    local p
    for p in $(seq 5554 2 5682); do port_free "$p" && port_free $((p + 1)) && break; done
    echo "$p" > "$EMU/port"
    adb start-server >/dev/null 2>&1 || true
    date +%s > "$EMU/started-at"
    setsid emulator -avd "$AVD" -port "$p" -no-window -no-audio -no-boot-anim -no-snapshot \
      -no-metrics -gpu swiftshader_indirect >"$EMU/emulator.log" 2>&1 < /dev/null &
    echo $! > "$EMU/pid"
    log "started emulator pid $(cat "$EMU/pid") on port $p"
  fi
  local deadline=$(( $(date +%s) + 600 ))
  until booted; do
    running || fail "the emulator exited while booting: $(tail -n 30 "$EMU/emulator.log")"
    [ "$(date +%s)" -lt "$deadline" ] || fail "the device did not boot in 10 minutes: $(tail -n 30 "$EMU/emulator.log")"
    sleep 2
  done
  # Animations off: a screenshot shows where the UI went, not where it was going.
  for s in window_animation_scale transition_animation_scale animator_duration_scale; do
    adb_ shell settings put global "$s" 0 >/dev/null 2>&1 || true
  done
  adb_ shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
  adb_ shell wm dismiss-keyguard >/dev/null 2>&1 || true
  date +%s > "$EMU/booted-at"
  log "booted in $(( $(cat "$EMU/booted-at") - $(cat "$EMU/started-at") )) s"
}

# The APKs of the `apk` arg, one per line.
apks() {
  caos get -r /cas/args/apk >/dev/null || fail "fetching apk failed"
  if [ -d /cas/args/apk ]; then
    find -L /cas/args/apk -maxdepth 1 -type f -name '*.apk' | sort
  else
    # adb installs only a file named *.apk.
    cp /cas/args/apk "$EMU/job-$JOBS.apk"
    echo "$EMU/job-$JOBS.apk"
  fi
}

screenshot() { adb_ exec-out screencap -p > "$1/screen.png" && [ -s "$1/screen.png" ] || fail "screencap returned nothing"; }

# The screen's view hierarchy, to file $1.
dump_ui() {
  adb_ shell uiautomator dump /sdcard/caos-ui.xml >/dev/null 2>&1 \
    && adb_ exec-out cat /sdcard/caos-ui.xml > "$1" && [ -s "$1" ]
}

# The centre ("x y") of the first element in ui dump $1 whose text or
# content-desc is exactly $2; nothing if there is none. The text is matched as
# a fixed string, so nothing in it is a pattern.
find_text() {
  tr '>' '\n' < "$1" | grep -F -e "text=\"$2\"" -e "content-desc=\"$2\"" | head -n 1 \
    | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p' \
    | awk '{ print int(($1 + $3) / 2), int(($2 + $4) / 2) }'
}

status() {
  {
    echo "device=$AFFINITY"
    if booted; then
      echo "state=booted"
      echo "serial=$(serial)"
      echo "booted-at=$(date -u -d "@$(cat "$EMU/booted-at")" +%FT%TZ)"
      echo "boot-seconds=$(( $(cat "$EMU/booted-at") - $(cat "$EMU/started-at") ))"
      echo "screen=$(adb_ shell wm size 2>/dev/null | tr -d '\r' | sed -n 's/^Physical size: //p')"
      echo "android=$(adb_ shell getprop ro.build.version.release | tr -d '\r') (api $(adb_ shell getprop ro.build.version.sdk | tr -d '\r'))"
      echo "focus=$(adb_ shell dumpsys window 2>/dev/null | tr -d '\r' | sed -n 's/^ *mCurrentFocus=//p' | head -n 1)"
    elif running; then
      echo "state=booting"
    else
      echo "state=down"
    fi
    echo "jobs=$JOBS"
  } > "$1/status.txt"
}

# One job, in a subshell of its own: `fail` ends the job, not the device.
# State that must outlive a job lives in files under $EMU.
job() (
  set -e
  out=$1
  op=$(arg op status)
  case "$op" in
    status|boot) boot ;;
    install)
      have_apk || fail "install needs apk"
      boot
      n=0
      while IFS= read -r a; do
        n=$((n + 1))
        adb_ install -r -t "$a" >>"$out/install.txt" 2>&1 || fail "adb install $(basename "$a") failed: $(tail -n 5 "$out/install.txt")"
      done < <(apks)
      [ "$n" -gt 0 ] || fail "apk holds no .apk"
      ;;
    launch)
      boot
      activity=$(arg activity)
      package=$(arg package)
      if [ -z "$activity" ] && [ -z "$package" ]; then
        have_apk || fail "launch needs package, activity or apk"
        package=$("$AAPT2" dump packagename "$(apks | head -n 1)" | tr -d '\r\n')
      fi
      if [ -n "$activity" ]; then
        [[ $activity =~ ^[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+$ ]] || fail "activity must be package/.Activity, got '$activity'"
        adb_ shell am start -W -n "$activity" > "$out/launch.txt" 2>&1
      else
        [[ $package =~ ^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$ ]] || fail "not a package name: '$package'"
        adb_ shell monkey -p "$package" -c android.intent.category.LAUNCHER 1 > "$out/launch.txt" 2>&1
      fi
      grep -q -E 'Error|No activities found|aborted' "$out/launch.txt" && fail "launch failed: $(cat "$out/launch.txt")"
      ;;
    # Numbers are checked in assignments: a failed check inside an argument's
    # $( ) would not stop the command it is an argument of.
    tap)
      x=$(int x "$(arg x)"); y=$(int y "$(arg y)")
      boot
      adb_ shell input tap "$x" "$y"
      ;;
    swipe)
      x1=$(int x1 "$(arg x1)"); y1=$(int y1 "$(arg y1)")
      x2=$(int x2 "$(arg x2)"); y2=$(int y2 "$(arg y2)")
      ms=$(int duration-ms "$(arg duration-ms 300)")
      boot
      adb_ shell input swipe "$x1" "$y1" "$x2" "$y2" "$ms"
      ;;
    text)
      t=$(arg text)
      [ -n "$t" ] || fail "text needs text"
      boot
      # `input text` takes %s for a space. The text crosses the device's
      # shell as base64, so nothing in it is shell syntax there.
      b=$(printf '%s' "${t// /%s}" | base64 -w0)
      adb_ shell "input text \"\$(echo $b | base64 -d)\""
      ;;
    key)
      boot
      k=$(arg key)
      [[ $k =~ ^[0-9]+$ || $k =~ ^[A-Z0-9_]+$ ]] || fail "key must be a keycode name or number, got '$k'"
      [[ $k =~ ^[0-9]+$ || $k == KEYCODE_* ]] || k=KEYCODE_$k
      adb_ shell input keyevent "$k"
      ;;
    shell)
      boot
      cmd=$(arg cmd)
      [ -n "$cmd" ] || fail "shell needs cmd"
      rc=0
      adb_ shell "$cmd" > "$out/shell.txt" 2>&1 || rc=$?
      echo "$rc" > "$out/exit-status"
      ;;
    screenshot) boot; [ -e "$out/screen.png" ] || screenshot "$out" ;;
    ui)
      boot
      dump_ui "$out/ui.xml" || fail "uiautomator dump failed"
      ;;
    wait-ui)
      t=$(arg text)
      [ -n "$t" ] || fail "wait-ui needs text"
      limit=$(int timeout-ms "$(arg timeout-ms 10000)")
      boot
      deadline=$(( $(date +%s%3N) + limit ))
      until dump_ui "$out/ui.xml" && [ -n "$(find_text "$out/ui.xml" "$t")" ]; do
        [ "$(date +%s%3N)" -lt "$deadline" ] || fail "'$t' did not appear on screen in $limit ms"
        sleep 0.5
      done
      ;;
    tap-text)
      t=$(arg text)
      [ -n "$t" ] || fail "tap-text needs text"
      boot
      dump_ui "$out/ui.xml" || fail "uiautomator dump failed"
      xy=$(find_text "$out/ui.xml" "$t")
      [ -n "$xy" ] || fail "nothing on screen has the text '$t'"
      # shellcheck disable=SC2086 # two numbers, split on purpose
      adb_ shell input tap $xy
      ;;
    logcat)
      boot
      adb_ logcat -d -v threadtime > "$out/logcat.txt"
      [ "$(arg clear false)" = true ] && adb_ logcat -c
      ;;
    *) fail "unknown op '$op'" ;;
  esac
  ms=$(int wait-ms "$(arg wait-ms 0)")
  [ "$ms" -gt 0 ] && sleep "$(printf '%d.%03d' $((ms / 1000)) $((ms % 1000)))"
  if [ "$(arg screenshot false)" = true ] || [ "$op" = screenshot ]; then
    [ -e "$out/screen.png" ] || screenshot "$out"
  fi
  status "$out"
)

# `steps`: a JSON array of steps, each an object of the args one call takes:
# `op` and that op's args, `wait-ms` and `screenshot` (`apk` is the call's
# own). They run in order on this device, and each step's files go to
# steps/NN-op/. The first step that fails stops the run, and the call still
# answers with what the steps made: result.txt says `ok`, or which step
# failed and why. Only a `steps` that cannot be read fails the call.
run_steps() {
  local out=$1 n i k v op dir sdir
  arg steps > "$EMU/steps.json"
  n=$(jq 'if type == "array" then length else error("not a JSON array") end' "$EMU/steps.json" 2>"$EMU/jq.err") \
    || { echo "emulator: steps must be a JSON array of objects: $(cat "$EMU/jq.err")" >&2; return 1; }
  [ "$n" -gt 0 ] || { echo "emulator: steps is empty" >&2; return 1; }
  mkdir -p "$out/steps"
  echo ok > "$out/result.txt"
  step_failed() { printf 'failed step=%d op=%s: %s\n' $((i + 1)) "$1" "$2" > "$out/result.txt"; }
  for ((i = 0; i < n; i++)); do
    dir="$EMU/step-args"
    rm -rf "$dir"
    mkdir -p "$dir"
    # Each field becomes a file, as a call's own args are; values cross as
    # base64 so a newline in one is still one value.
    if ! jq -r --argjson i "$i" '.[$i] | if type == "object" then to_entries[] | "\(.key)\t\(.value | if type == "string" then . else tojson end | @base64)" else error("not an object") end' \
      "$EMU/steps.json" > "$EMU/step.tsv" 2>"$EMU/jq.err"; then
      step_failed "?" "the step is not a JSON object"
      break
    fi
    while IFS=$'\t' read -r k v; do
      [[ $k =~ ^[a-z0-9-]+$ ]] || { step_failed "?" "bad arg name '$k'"; break 2; }
      [ "$k" != apk ] || { step_failed "?" "apk is the call's arg, not a step's"; break 2; }
      printf '%s' "$v" | base64 -d > "$dir/$k"
    done < "$EMU/step.tsv"
    op=$(cat "$dir/op" 2>/dev/null || echo status)
    case "$op" in
      steps|stop) step_failed "$op" "not allowed inside steps"; break ;;
    esac
    [[ $op =~ ^[a-z-]+$ ]] || { step_failed "?" "bad op '$op'"; break; }
    sdir="$out/steps/$(printf '%02d' $((i + 1)))-$op"
    mkdir -p "$sdir"
    if ARGS=$dir job "$sdir" 2>"$EMU/step.err"; then
      cat "$EMU/step.err" >&2
    else
      cat "$EMU/step.err" >&2
      step_failed "$op" "$(tail -n 5 "$EMU/step.err" | tr '\n' ' ')"
      break
    fi
  done
  status "$out"
}

JOBS=0
while true; do
  JOBS=$((JOBS + 1))
  out="/tmp/out-$JOBS"
  mkdir -p "$out"
  AFFINITY=$(arg affinity)
  [ -n "$AFFINITY" ] || { echo "emulator: affinity (the device's name) is required" >&2; exit 1; }
  [ -n "$(arg request-id)" ] || { caos next --error "request-id is required: results are cached, and the device is not"; rc=$?; [ "$rc" -eq 0 ] && continue; [ "$rc" -eq 10 ] && { shutdown; exit 0; }; exit "$rc"; }

  if [ "$(arg op status)" = stop ]; then
    shutdown
    printf 'device=%s\nstate=stopped\njobs=%s\n' "$AFFINITY" "$JOBS" > "$out/status.txt"
    caos put "$out" /cas/out
    exit 0
  fi

  export JOBS AFFINITY
  run=job
  [ "$(arg op status)" = steps ] && run=run_steps
  if "$run" "$out" 2>"$EMU/job.err"; then
    cat "$EMU/job.err" >&2
    caos put "$out" /cas/out
    caos next
  else
    cat "$EMU/job.err" >&2
    caos next --error "$(tail -n 20 "$EMU/job.err")"
  fi
  rc=$?
  [ "$rc" -eq 0 ] && continue
  shutdown
  [ "$rc" -eq 10 ] && exit 0
  exit "$rc"
done
