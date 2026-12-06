#!/bin/bash
for root in /usr/lib/riak /etc/riak /usr/sbin /var/lib/riak /var/log/riak; do
    find "$root" \( -type f -o -type l -o -type d \) 2>/dev/null | sort | while read -r f; do
        if [ -f "$f" ] && [ ! -L "$f" ]; then
            printf '%s\t%s\t%s\n' "$f" "$(stat -c '%a %U:%G' "$f")" "$(sha256sum "$f" | cut -c1-16)"
        else
            printf '%s\t%s\t%s\n' "$f" "$(stat -c '%a %U:%G' "$f")" "$(stat -c '%F' "$f")"
        fi
    done
done
