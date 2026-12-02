#!/bin/sh
# Keep linker lengths consistent with config.vh; requires the existing bc dependency.
set -eu

config=${1:-config.vh}
linker=${2:-app/link.ld}
fail() { echo "Memory configuration error: $*" >&2; exit 1; }

memory_size() {
    # Strip line/block comments, then require exactly one definition.
    expression=$(awk -v name="$1" '
        {
            line = ""; rest = $0
            while (length(rest)) {
                if (comment) {
                    end = index(rest, "*/")
                    if (!end) break
                    rest = substr(rest, end + 2); comment = 0
                } else {
                    block = index(rest, "/*"); slash = index(rest, "//")
                    if (slash && (!block || slash < block)) {
                        line = line substr(rest, 1, slash - 1); break
                    }
                    if (!block) { line = line rest; break }
                    line = line substr(rest, 1, block - 1)
                    rest = substr(rest, block + 2); comment = 1
                }
            }
            if (line ~ "^[[:space:]]*`define[[:space:]]+" name "[[:space:]]+") {
                sub("^[[:space:]]*`define[[:space:]]+" name "[[:space:]]+", "", line)
                value = line; count++
            }
        }
        END { if (count != 1 || comment) exit 1; print value }
    ' "$config") || fail "expected one $1 definition"
    # No shell evaluation, macro expansion, or bc statements are allowed.
    case "$expression" in
        ''|*[!0123456789\ \	\(\)\+\-\*\/\%]*) fail "unsupported expression for $1" ;;
    esac
    value=$(printf 'scale=20; (%s)\n' "$expression" | BC_LINE_LENGTH=0 bc 2>/dev/null) \
        || fail "invalid expression for $1"
    value=$(printf '%s\n' "$value" | sed 's/\.0*$//')
    case "$value" in ''|*[!0-9]*) fail "$1 must evaluate to an integer" ;; esac
    # Check the range before using shell arithmetic.
    [ "$(printf '%s >= 4 && %s <= 268435456\n' "$value" "$value" | bc)" = 1 ] \
        || fail "$1 must be between 4 and 268435456 bytes"
    [ "$((value & (value - 1)))" -eq 0 ] || fail "$1 must be a power of two"
    printf '%s\n' "$value"
}

imem=$(memory_size IMEM_SIZE) || exit 1
dmem=$(memory_size DMEM_SIZE) || exit 1
[ -f "$linker" ] || fail "linker script not found: $linker"
temporary=$(mktemp "${linker}.XXXXXX")
trap 'rm -f "$temporary"' EXIT HUP INT TERM

# Validate both regions before replacing the original file. Preserve other text.
awk -v imem="$imem" -v dmem="$dmem" '
    function number(s,    n,i,c) {
        if (s !~ /^0[xX]/) return s + 0
        n = 0
        for (i = 3; i <= length(s); i++) {
            c = index("0123456789abcdef", tolower(substr(s,i,1))) - 1
            n = n * 16 + c
        }
        return n
    }
    /^[[:space:]]*MEMORY[[:space:]]*\{/ { inside = 1; blocks++ }
    inside {
        for (region = 1; region <= 2; region++) {
            name = region == 1 ? "imem" : "dmem"
            size = region == 1 ? imem : dmem
            if ($0 !~ "^[[:space:]]*" name "[[:space:]]*:") continue
            if ($0 !~ /ORIGIN[[:space:]]*=[[:space:]]*(0[xX][0-9a-fA-F]+|[0-9]+)[[:space:]]*,[[:space:]]*LENGTH[[:space:]]*=[[:space:]]*(0[xX][0-9a-fA-F]+|[0-9]+)[[:space:]]*$/) exit 1
            seen[name]++
            match($0, /LENGTH[[:space:]]*=[[:space:]]*/)
            prefix = substr($0, 1, RSTART + RLENGTH - 1)
            value = substr($0, RSTART + RLENGTH)
            if (number(value) != size) $0 = prefix sprintf("0x%08x", size)
        }
    }
    { print }
    inside && /\}/ { inside = 0 }
    END { if (blocks != 1 || seen["imem"] != 1 || seen["dmem"] != 1) exit 1 }
' "$linker" > "$temporary" || fail "unrecognized MEMORY layout in $linker"
if ! cmp -s "$linker" "$temporary"; then
    cat "$temporary" > "$linker"
    echo "Updated $linker: IMEM=$imem bytes, DMEM=$dmem bytes"
fi
