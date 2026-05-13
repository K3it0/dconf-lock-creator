#!/bin/bash
# Creates a dconf lock file from one or more dconf settings files.
#
# A dconf settings file uses INI syntax:
#   [org/gnome/desktop/background]
#   picture-uri='file:///path/to/image.jpg'
#
# The resulting lock file contains one absolute path per line:
#   /org/gnome/desktop/background/picture-uri

set -euo pipefail

usage() {
    cat >&2 <<EOF
Usage: $(basename "$0") [-o OUTPUT] [-d DIR] FILE [FILE...]

Parses dconf settings files and writes a dconf lock file.

Options:
  -o OUTPUT   Write lock entries to OUTPUT instead of stdout
  -d DIR      Process all *.conf files in DIR (non-recursively)
  -h          Show this help
EOF
    exit 1
}

output=""
dir_input=""
while getopts ":o:d:h" opt; do
    case "$opt" in
        o) output="$OPTARG" ;;
        d) dir_input="$OPTARG" ;;
        h) usage ;;
        :) echo "Error: option -$OPTARG requires an argument." >&2; usage ;;
        \?) echo "Error: unknown option -$OPTARG." >&2; usage ;;
    esac
done
shift $((OPTIND - 1))

# Collect .conf files from the directory specified by -d
dir_files=()
if [ -n "$dir_input" ]; then
    if [ ! -d "$dir_input" ]; then
        echo "Error: directory not found: $dir_input" >&2
        exit 1
    fi
    while IFS= read -r -d '' f; do
        dir_files+=("$f")
    done < <(find "$dir_input" -maxdepth 1 -name "*.conf" -type f -print0 | sort -z)
    if [ ${#dir_files[@]} -eq 0 ]; then
        echo "Warning: no *.conf files found in directory: $dir_input" >&2
    fi
fi

if [ $# -eq 0 ] && [ ${#dir_files[@]} -eq 0 ]; then
    echo "Error: no input files specified." >&2
    usage
fi

tmpfile=$(mktemp)
trap 'rm -f "$tmpfile"' EXIT

for file in "${dir_files[@]+"${dir_files[@]}"}" "$@"; do
    if [ ! -f "$file" ]; then
        echo "Error: file not found: $file" >&2
        exit 1
    fi

    current_section=""
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        # skip blank lines and comments
        [[ "$line" =~ ^[[:space:]]*$ ]] && continue
        local_comment_re='^[[:space:]]*[#;]'
        [[ "$line" =~ $local_comment_re ]] && continue

        # section header: [path/to/section]
        if [[ "$line" =~ ^\[([^]]+)\]$ ]]; then
            current_section="${BASH_REMATCH[1]}"
            # normalise: ensure exactly one leading slash, no trailing slash
            current_section="/${current_section#/}"
            current_section="${current_section%/}"
            continue
        fi

        # key = value  (key may contain letters, digits, hyphens)
        if [[ "$line" =~ ^([A-Za-z0-9_-]+)[[:space:]]*= ]]; then
            if [ -z "$current_section" ]; then
                echo "Warning: key '${BASH_REMATCH[1]}' in $file has no section header — skipping" >&2
            else
                echo "${current_section}/${BASH_REMATCH[1]}" >> "$tmpfile"
            fi
        fi
    done < "$file"
done

# deduplicate and sort
sort -u -o "$tmpfile" "$tmpfile"

if [ -n "$output" ]; then
    cp "$tmpfile" "$output"
    echo "Lock file written to: $output" >&2
else
    cat "$tmpfile"
fi
