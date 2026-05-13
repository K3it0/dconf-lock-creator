#!/bin/bash
# Unit tests for dconf-lock-creator.sh

set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/dconf-lock-creator.sh"
PASS=0
FAIL=0

assert_eq() {
    local description="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        echo "  PASS: $description"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $description"
        echo "        expected: $(echo "$expected" | head -5)"
        echo "        actual:   $(echo "$actual"   | head -5)"
        FAIL=$((FAIL + 1))
    fi
}

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

# --- test helpers ---

make_settings() {
    local file="$tmpdir/$1"
    cat > "$file"
    echo "$file"
}

# --- tests ---

echo "=== basic key extraction ==="
f=$(make_settings basic.conf <<'EOF'
[org/gnome/desktop/background]
picture-uri='file:///bg.jpg'
color-shading-type='solid'
EOF
)
result=$(bash "$SCRIPT" "$f")
assert_eq "extracts two keys" \
    "/org/gnome/desktop/background/color-shading-type
/org/gnome/desktop/background/picture-uri" \
    "$result"

echo "=== comments and blank lines are ignored ==="
f=$(make_settings comments.conf <<'EOF'
# top-level comment
; another comment style

[org/gnome/desktop/interface]
# inline comment before key
gtk-theme='Adwaita'

EOF
)
result=$(bash "$SCRIPT" "$f")
assert_eq "only one key extracted" \
    "/org/gnome/desktop/interface/gtk-theme" \
    "$result"

echo "=== leading slash in section header is normalised ==="
f=$(make_settings leading_slash.conf <<'EOF'
[/org/gnome/desktop/session]
idle-delay=uint32 900
EOF
)
result=$(bash "$SCRIPT" "$f")
assert_eq "no double leading slash" \
    "/org/gnome/desktop/session/idle-delay" \
    "$result"

echo "=== multiple input files, deduplication ==="
f1=$(make_settings multi1.conf <<'EOF'
[org/gnome/desktop/background]
picture-uri='bg.jpg'
color-shading-type='solid'
EOF
)
f2=$(make_settings multi2.conf <<'EOF'
[org/gnome/desktop/background]
picture-uri='other.jpg'

[org/gnome/desktop/interface]
gtk-theme='Adwaita'
EOF
)
result=$(bash "$SCRIPT" "$f1" "$f2")
assert_eq "deduplicates and merges both files" \
    "/org/gnome/desktop/background/color-shading-type
/org/gnome/desktop/background/picture-uri
/org/gnome/desktop/interface/gtk-theme" \
    "$result"

echo "=== output written to file with -o ==="
f=$(make_settings outfile.conf <<'EOF'
[org/gnome/desktop/session]
idle-delay=uint32 900
EOF
)
outfile="$tmpdir/locks"
bash "$SCRIPT" -o "$outfile" "$f" 2>/dev/null
result=$(cat "$outfile")
assert_eq "-o writes to file" \
    "/org/gnome/desktop/session/idle-delay" \
    "$result"

echo "=== error on missing input file ==="
if bash "$SCRIPT" /nonexistent/file.conf 2>/dev/null; then
    echo "  FAIL: should have exited non-zero for missing file"
    FAIL=$((FAIL + 1))
else
    echo "  PASS: exits non-zero for missing file"
    PASS=$((PASS + 1))
fi

echo "=== error when no arguments given ==="
if bash "$SCRIPT" 2>/dev/null; then
    echo "  FAIL: should have exited non-zero with no args"
    FAIL=$((FAIL + 1))
else
    echo "  PASS: exits non-zero with no args"
    PASS=$((PASS + 1))
fi

echo "=== -d DIR processes all .conf files in directory ==="
dirmode_dir="$tmpdir/dirmode"
mkdir -p "$dirmode_dir"
cat > "$dirmode_dir/alpha.conf" <<'EOF'
[org/gnome/desktop/background]
picture-uri='file:///bg.jpg'
EOF
cat > "$dirmode_dir/beta.conf" <<'EOF'
[org/gnome/desktop/interface]
gtk-theme='Adwaita'
EOF
result=$(bash "$SCRIPT" -d "$dirmode_dir")
assert_eq "-d processes both .conf files" \
    "/org/gnome/desktop/background/picture-uri
/org/gnome/desktop/interface/gtk-theme" \
    "$result"

echo "=== -d DIR combined with explicit FILE argument ==="
extra_file=$(make_settings extra.conf <<'EOF'
[org/gnome/desktop/session]
idle-delay=uint32 300
EOF
)
result=$(bash "$SCRIPT" -d "$dirmode_dir" "$extra_file")
assert_eq "-d combined with FILE argument merges all keys" \
    "/org/gnome/desktop/background/picture-uri
/org/gnome/desktop/interface/gtk-theme
/org/gnome/desktop/session/idle-delay" \
    "$result"

echo "=== -d DIR with empty directory warns but does not fail ==="
empty_dir="$tmpdir/empty_dir"
mkdir -p "$empty_dir"
# Must not exit non-zero; warning goes to stderr
if bash "$SCRIPT" -d "$empty_dir" "$extra_file" 2>/tmp/dconf_test_stderr; then
    echo "  PASS: exits zero even when -d dir has no .conf files"
    PASS=$((PASS + 1))
else
    echo "  FAIL: should not exit non-zero when -d dir is empty"
    FAIL=$((FAIL + 1))
fi
if grep -q "Warning" /tmp/dconf_test_stderr; then
    echo "  PASS: warning printed to stderr for empty directory"
    PASS=$((PASS + 1))
else
    echo "  FAIL: no warning printed to stderr for empty directory"
    FAIL=$((FAIL + 1))
fi
rm -f /tmp/dconf_test_stderr

echo "=== orphan key before any section header triggers warning ==="
f=$(make_settings orphan_key.conf <<'EOF'
orphan-key=some-value

[org/gnome/desktop/interface]
gtk-theme='Adwaita'
EOF
)
stdout=$(bash "$SCRIPT" "$f" 2>/tmp/dconf_test_orphan_stderr)
stderr=$(cat /tmp/dconf_test_orphan_stderr)
rm -f /tmp/dconf_test_orphan_stderr
# The orphan key must NOT appear in stdout
assert_eq "orphan key does not appear in stdout" \
    "/org/gnome/desktop/interface/gtk-theme" \
    "$stdout"
# A warning must be printed to stderr
if echo "$stderr" | grep -q "Warning: key 'orphan-key'"; then
    echo "  PASS: warning printed to stderr for orphan key"
    PASS=$((PASS + 1))
else
    echo "  FAIL: expected warning for orphan key on stderr"
    echo "        stderr was: $stderr"
    FAIL=$((FAIL + 1))
fi
# Exit code must be 0 (warning is non-fatal)
bash "$SCRIPT" "$f" > /dev/null 2>&1
orphan_exit=$?
if [ "$orphan_exit" -eq 0 ]; then
    echo "  PASS: exit code is 0 for orphan key (non-fatal warning)"
    PASS=$((PASS + 1))
else
    echo "  FAIL: exit code should be 0 for orphan key warning, got $orphan_exit"
    FAIL=$((FAIL + 1))
fi

echo "=== normal file with all keys inside sections produces no warning ==="
f=$(make_settings no_orphan.conf <<'EOF'
[org/gnome/desktop/background]
picture-uri='file:///bg.jpg'

[org/gnome/desktop/interface]
gtk-theme='Adwaita'
EOF
)
stderr=$(bash "$SCRIPT" "$f" 2>&1 >/dev/null)
if [ -z "$stderr" ]; then
    echo "  PASS: no warning for well-formed file"
    PASS=$((PASS + 1))
else
    echo "  FAIL: unexpected stderr output for well-formed file"
    echo "        stderr was: $stderr"
    FAIL=$((FAIL + 1))
fi

echo "=== Windows-style CRLF line endings are handled ==="
crlf_file="$tmpdir/crlf.conf"
printf '[org/gnome/desktop/background]\r\npicture-uri=bg.jpg\r\n' > "$crlf_file"
result=$(bash "$SCRIPT" "$crlf_file")
assert_eq "CRLF file produces clean lock path" \
    "/org/gnome/desktop/background/picture-uri" \
    "$result"

# --- summary ---
echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
