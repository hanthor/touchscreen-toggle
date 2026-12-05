#!/bin/sh
# Tests for install.sh and uninstall.sh.
#
# Both scripts write under $HOME and, through sudo, under /usr. The test runs
# them with HOME pointing at a temp directory and stub `sudo` and
# `gnome-extensions` commands first on PATH that only record their arguments,
# so nothing outside the temp directory is touched.
#
# Run: sh tests/test-install.sh
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM

mkdir -p "$work/bin"

# sudo stub: log the command line, one invocation per line, and succeed.
cat > "$work/bin/sudo" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$STUB_LOG/sudo"
STUB

# gnome-extensions stub: log the call and exit with $STUB_GE_RC (default 0).
cat > "$work/bin/gnome-extensions" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$STUB_LOG/gnome-extensions"
exit "${STUB_GE_RC:-0}"
STUB
chmod +x "$work/bin/sudo" "$work/bin/gnome-extensions"

pass=0
fail=0

ok() {
    pass=$((pass + 1))
}

bad() {
    fail=$((fail + 1))
    printf 'FAIL: %s\n' "$1"
    shift
    [ $# -gt 0 ] && printf '  %s\n' "$@"
}

assert_eq() {
    name=$1 got=$2 want=$3
    if [ "$got" = "$want" ]; then ok; else bad "$name" "got:  $got" "want: $want"; fi
}

assert_file() {
    if [ -f "$2" ]; then ok; else bad "$1" "missing file: $2"; fi
}

assert_no_path() {
    if [ ! -e "$2" ]; then ok; else bad "$1" "still exists: $2"; fi
}

# new_env -> fresh HOME and log directory; sets $home, $log.
new_env() {
    rm -rf "$work/home" "$work/log"
    home="$work/home"
    log="$work/log"
    mkdir -p "$home" "$log"
}

# run_script SCRIPT -> sets $out (stdout), $err (stderr), $rc.
run_script() {
    out=$(HOME="$home" STUB_LOG="$log" PATH="$work/bin:$PATH" sh "$1" 2>"$work/err")
    rc=$?
    err=$(cat "$work/err")
}

uuid=$(sed -n 's/.*"uuid": *"\([^"]*\)".*/\1/p' "$root/extension/metadata.json")
ext_dir_rel=".local/share/gnome-shell/extensions/$uuid"

# --- repository consistency ------------------------------------------------

assert_eq "metadata uuid is read" "$uuid" "touchscreen-toggle@local"

helper_path=$(sed -n "s/^const HELPER = '\(.*\)';/\1/p" "$root/extension/extension.js")
policy_path=$(sed -n 's#.*exec\.path">\(.*\)</annotate>#\1#p' \
    "$root/org.local.gnome-touchscreen-toggle.policy")
assert_eq "extension HELPER matches polkit exec.path" "$helper_path" "$policy_path"

# --- install.sh ------------------------------------------------------------

new_env
run_script "$root/install.sh"
assert_eq "install: exit status" "$rc" "0"
assert_eq "install: stderr is empty" "$err" ""
assert_file "install: metadata.json installed" "$home/$ext_dir_rel/metadata.json"
assert_file "install: extension.js installed" "$home/$ext_dir_rel/extension.js"
if cmp -s "$root/extension/extension.js" "$home/$ext_dir_rel/extension.js" &&
    cmp -s "$root/extension/metadata.json" "$home/$ext_dir_rel/metadata.json"; then
    ok
else
    bad "install: extension files are byte-identical copies"
fi
mode=$(stat -c %a "$home/$ext_dir_rel/extension.js")
assert_eq "install: extension.js mode" "$mode" "644"

assert_eq "install: sudo called for helper and policy only" \
    "$(wc -l < "$log/sudo" | tr -d ' ')" "2"
assert_eq "install: helper goes to the path the extension and policy use" \
    "$(sed -n 1p "$log/sudo")" \
    "install -D -m 0755 $root/gnome-touchscreen-toggle $helper_path"
assert_eq "install: policy goes under polkit actions" \
    "$(sed -n 2p "$log/sudo")" \
    "install -D -m 0644 $root/org.local.gnome-touchscreen-toggle.policy /usr/share/polkit-1/actions/org.local.gnome-touchscreen-toggle.policy"
case $out in
    *"gnome-extensions enable $uuid"*) ok ;;
    *) bad "install: output tells the user how to enable the extension" "out=$out" ;;
esac

# Running from another working directory must resolve files relative to the
# script, not the caller's cwd.
new_env
out=$(cd "$work" && HOME="$home" STUB_LOG="$log" PATH="$work/bin:$PATH" \
    sh "$root/install.sh" 2>"$work/err")
rc=$?
assert_eq "install: works from another cwd" "$rc" "0"
assert_file "install: other cwd still installs extension.js" "$home/$ext_dir_rel/extension.js"

# A second run overwrites rather than failing.
run_script "$root/install.sh"
assert_eq "install: idempotent second run" "$rc" "0"

# A missing source file aborts before any sudo call (set -e).
new_env
mkdir -p "$work/broken/extension"
cp "$root/install.sh" "$work/broken/install.sh"
cp "$root/extension/metadata.json" "$work/broken/extension/metadata.json"
run_script "$work/broken/install.sh"
if [ "$rc" != 0 ]; then ok; else bad "install: missing extension.js is an error"; fi
if [ ! -e "$log/sudo" ]; then ok; else bad "install: no sudo call after a failed copy"; fi
rm -rf "$work/broken"

# --- uninstall.sh ----------------------------------------------------------

new_env
mkdir -p "$home/$ext_dir_rel"
: > "$home/$ext_dir_rel/extension.js"
run_script "$root/uninstall.sh"
assert_eq "uninstall: exit status" "$rc" "0"
assert_no_path "uninstall: extension directory removed" "$home/$ext_dir_rel"
assert_eq "uninstall: disables the extension first" \
    "$(cat "$log/gnome-extensions")" "disable $uuid"
assert_eq "uninstall: sudo removes the helper" \
    "$(sed -n 1p "$log/sudo")" "rm -f $helper_path"
assert_eq "uninstall: sudo removes the policy" \
    "$(sed -n 2p "$log/sudo")" \
    "rm -f /usr/share/polkit-1/actions/org.local.gnome-touchscreen-toggle.policy"
assert_eq "uninstall: confirmation message" "$out" "Touchscreen Toggle was removed."

# Nothing installed and gnome-extensions failing (shell not running, or the
# extension unknown) must not stop the cleanup.
new_env
out=$(HOME="$home" STUB_LOG="$log" STUB_GE_RC=1 PATH="$work/bin:$PATH" \
    sh "$root/uninstall.sh" 2>"$work/err")
rc=$?
assert_eq "uninstall: tolerates failing gnome-extensions" "$rc" "0"
assert_eq "uninstall: still removes system files after that failure" \
    "$(wc -l < "$log/sudo" | tr -d ' ')" "2"

# gnome-extensions absent from PATH entirely.
new_env
nogext="$work/nogext"
mkdir -p "$nogext"
cp "$work/bin/sudo" "$nogext/sudo"
out=$(HOME="$home" STUB_LOG="$log" PATH="$nogext:/usr/bin:/bin" \
    sh "$root/uninstall.sh" 2>"$work/err")
rc=$?
assert_eq "uninstall: tolerates missing gnome-extensions" "$rc" "0"
assert_eq "uninstall: silences the missing-command error" "$(cat "$work/err")" ""

# Only the extension directory is removed, not its parent or siblings.
new_env
mkdir -p "$home/.local/share/gnome-shell/extensions/other@ext" "$home/$ext_dir_rel"
run_script "$root/uninstall.sh"
if [ -d "$home/.local/share/gnome-shell/extensions/other@ext" ]; then ok; else bad "uninstall: sibling extension kept"; fi

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
