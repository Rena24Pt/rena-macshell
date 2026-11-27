#!/usr/bin/env bash
# macshell-wg.sh: WireGuard tunnels through NetworkManager, for MacShell's Settings -> Network and the Wi-Fi menu.
#
#   list                        one line per tunnel:  WG <TAB> uuid <TAB> name <TAB> state <TAB> autoconnect <TAB> address
#                               (state: on | starting | off;  autoconnect: yes | no)
#   import <file.conf>          import a wg-quick style .conf file; the tunnel is left off and not auto-connecting
#   create <name>               the same, with the .conf text read from stdin (the "Add Manually" form)
#   up | down | delete <uuid>
#   autoconnect <uuid> yes|no
#
# Output: "OK:<message>" on success; "ERR:<message>" and exit 1 on failure. Keys are never printed.
# NetworkManager keeps the private key in /etc/NetworkManager/system-connections/ (root-only). The only copy this
# script makes lives in a private folder under $XDG_RUNTIME_DIR and is deleted on exit.
set -u
umask 077

err() { printf 'ERR:%s\n' "$*"; exit 1; }
command -v nmcli >/dev/null 2>&1 || err "NetworkManager (nmcli) is not installed"

TMP=""
cleanup() { [ -n "$TMP" ] && rm -rf -- "$TMP"; }
trap cleanup EXIT
tmpdir() { [ -n "$TMP" ] || TMP=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/macshell-wg.XXXXXX") || err "Cannot create a private temp folder"; }

# NetworkManager uses the file name as the connection name AND the interface name:
# at most 15 characters, only letters, digits and _ = + . -
sanitize() {
    local n
    n=$(printf '%s' "$1" | tr -c 'A-Za-z0-9_=+.-' '-' | sed 's/^-*//; s/-*$//' | cut -c1-15)
    [ -n "$n" ] || n="wg0"
    printf '%s' "$n"
}
name_taken() { nmcli -g NAME connection show 2>/dev/null | sed 's/\\:/:/g' | grep -qxF -- "$1"; }
uuid_ok() { printf '%s' "$1" | grep -qE '^[0-9a-fA-F-]{36}$' || err "Bad tunnel id"; }
first_err() { printf '%s' "$1" | grep -v '^\s*$' | head -n1 | sed 's/^Error: //'; }

do_import() { # do_import <source .conf> <wanted name>
    local src="$1" name out uuid
    name=$(sanitize "$2")
    [ -r "$src" ] || err "Cannot read $src"
    grep -qiE '^[[:space:]]*\[Interface\]' "$src" || err "Not a WireGuard file (no [Interface] section)"
    grep -qiE '^[[:space:]]*PrivateKey[[:space:]]*=' "$src" || err "The file has no PrivateKey"
    grep -qiE '^[[:space:]]*\[Peer\]' "$src" || err "The file has no [Peer] section"
    name_taken "$name" && err "A connection named \"$name\" already exists"
    tmpdir
    # wg-quick hooks (PreUp/PostUp/PreDown/PostDown) and SaveConfig have no NetworkManager equivalent: drop them
    grep -viE '^[[:space:]]*(PreUp|PostUp|PreDown|PostDown|SaveConfig)[[:space:]]*=' "$src" > "$TMP/$name.conf" \
        || err "Cannot copy $src"
    out=$(nmcli connection import type wireguard file "$TMP/$name.conf" 2>&1) || err "$(first_err "$out")"
    uuid=$(printf '%s' "$out" | grep -oE '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}' | head -n1)
    [ -n "$uuid" ] || uuid="$name"
    # NetworkManager turns imported tunnels on and makes them auto-connect: leave it off until the user switches it on
    nmcli connection modify "$uuid" connection.autoconnect no >/dev/null 2>&1
    nmcli connection down "$uuid" >/dev/null 2>&1
    printf 'OK:Added %s\n' "$name"
}

cmd="${1:-}"
case "$cmd" in
    list)
        nmcli -g UUID,TYPE connection show 2>/dev/null | while IFS=: read -r u t; do
            [ "$t" = "wireguard" ] || continue
            mapfile -t f < <(nmcli -g connection.id,connection.autoconnect,ipv4.addresses connection show "$u" 2>/dev/null)
            st=$(nmcli -g GENERAL.STATE connection show "$u" 2>/dev/null)
            case "$st" in activated) st=on ;; activating) st=starting ;; *) st=off ;; esac
            name=$(printf '%s' "${f[0]:-}" | sed 's/\\:/:/g')
            addr=$(printf '%s' "${f[2]:-}" | sed 's/\\:/:/g' | cut -d, -f1 | tr -d ' ')
            printf 'WG\t%s\t%s\t%s\t%s\t%s\n' "$u" "$name" "$st" "${f[1]:-no}" "$addr"
        done
        ;;
    import)
        [ -n "${2:-}" ] || err "No file given"
        base=$(basename -- "$2"); base="${base%.*}"
        do_import "$2" "$base"
        ;;
    create)
        [ -n "${2:-}" ] || err "No name given"
        tmpdir
        cat > "$TMP/input.conf" || err "Could not read the tunnel settings"
        do_import "$TMP/input.conf" "$2"
        ;;
    up|down)
        uuid_ok "${2:-}"
        out=$(nmcli --wait 20 connection "$cmd" uuid "$2" 2>&1) || err "$(first_err "$out")"
        printf 'OK:\n'
        ;;
    delete)
        uuid_ok "${2:-}"
        out=$(nmcli connection delete uuid "$2" 2>&1) || err "$(first_err "$out")"
        printf 'OK:Removed\n'
        ;;
    autoconnect)
        uuid_ok "${2:-}"
        case "${3:-}" in yes|no) ;; *) err "autoconnect needs yes or no" ;; esac
        out=$(nmcli connection modify uuid "$2" connection.autoconnect "$3" 2>&1) || err "$(first_err "$out")"
        printf 'OK:\n'
        ;;
    *)
        err "usage: macshell-wg.sh list | import <file> | create <name> | up|down|delete <uuid> | autoconnect <uuid> yes|no"
        ;;
esac
