# The setup menu: host name and passwords, asked before the first install. Sourced by install.sh when there is no
# test-system.env (or with --setup). The settings go to test-system.env, the passwords to /etc/vhp/secrets.env only.
# shellcheck shell=bash

# Letters, digits and . _ - only: the passwords go into JSON, SQL, XML and the demo panel's pages as they are.
valid_password() { [[ "$1" =~ ^[A-Za-z0-9._-]{8,64}$ ]]; }
valid_hostname() { [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && "$1" == *.* ]]; }

# Asks twice without echo; leaves the answer in REPLY ("" = generate one).
ask_password() {
    local a b
    while :; do
        read -r -s -p "$1 (8 or more of A-Z a-z 0-9 . _ -; Enter alone to generate one): " a || return 1; echo
        if [ -z "$a" ]; then REPLY=""; return 0; fi
        if ! valid_password "$a"; then echo "  Not accepted: 8 to 64 characters, letters, digits and . _ - only."; continue; fi
        read -r -s -p "Again: " b || return 1; echo
        if [ "$a" = "$b" ]; then REPLY=$a; return 0; fi
        echo "  The two didn't match."
    done
}

# setup_menu <env file>: returns once the settings are written; exits if the person quits.
setup_menu() {
    local env=$1 host demo="" admin="" casdoor="" choice saved=""
    if [ -e "$VHP_OPT/casdoor/current" ]; then
        die "this box is already installed: its host name and passwords are in use (README \"Secrets\"). Start from a fresh box to choose new ones"
    fi
    [ -t 0 ] || die "no env file $env, and no terminal to ask on: copy test-system.env.example to it, or run install.sh from a terminal"
    if [ -f "$env" ]; then host=$(sed -n 's/^VHP_HOSTNAME=//p' "$env" | head -1)
    elif [ "$(systemd-detect-virt -c 2>/dev/null || true)" != none ]; then host=vhp-test.localhost
    else host=$(hostname -f 2>/dev/null || hostname); fi
    if [ -f "$SECRETS_FILE" ]; then saved=1; fi
    show() { if [ -n "$1" ]; then echo "(entered)"; elif [ -n "$saved" ]; then echo "(saved)"; else echo "(generate)"; fi; }

    while :; do
        cat <<EOF

  VHP test system setup

    1) Host name                         $host
    2) Demo password                     $(show "$demo")
         demouser, the demo panel, RabbitMQ, the databases and service accounts
    3) Admin password                    $(show "$admin")
         vhp-admin: DDS UI and DataSteward administration
    4) Casdoor administrator password    $(show "$casdoor")
         built-in/admin: users and roles

    i) Install      q) Quit

EOF
        read -r -p "Choose: " choice || { echo; exit 1; }
        case "$choice" in
            1) read -r -p "Host name people will open in a browser [$host]: " REPLY || exit 1
               if [ -z "$REPLY" ]; then :
               elif valid_hostname "$REPLY"; then host=$REPLY
               else echo "  Not accepted: a DNS name with a dot, such as vhp.example.org."; fi ;;
            2) ask_password "Demo password" || exit 1; demo=$REPLY ;;
            3) ask_password "Admin password" || exit 1; admin=$REPLY ;;
            4) ask_password "Casdoor administrator password" || exit 1; casdoor=$REPLY ;;
            i|I) if valid_hostname "$host"; then break; fi; echo "  Set a host name with a dot first (1)." ;;
            q|Q) echo "Nothing was changed."; exit 0 ;;
            *) echo "  Choose 1 to 4, i or q." ;;
        esac
    done

    [ -f "$env" ] || cp "$HERE/test-system.env.example" "$env"
    sed -i "s/^VHP_HOSTNAME=.*/VHP_HOSTNAME=$host/" "$env"
    chmod 0644 "$env"
    load_secrets
    ensure_secret PW_DEMO 24
    if [ -n "$demo" ]; then set_secret PW_DEMO "$demo"; fi
    if [ -n "$admin" ]; then set_secret PW_ADMIN_USER "$admin"; fi
    if [ -n "$casdoor" ]; then set_secret PW_CASDOOR_ADMIN "$casdoor"; fi
    log "Settings written to $env, passwords to $SECRETS_FILE"
}
