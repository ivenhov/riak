#!/bin/bash
#
# Prints one line for each file, link and directory in the Riak directories of an image. compare.sh runs this script
# in a container of each image, and then compares the results.
#
# Each line has three fields with a tab between them:
#
#   1  the path
#   2  the mode, the owner and the group
#   3  for a regular file, the first 16 characters of its SHA-256 sum; for a link or a directory, its type
#
# compare.sh uses only the fields 1 and 2, because the compiled files of the two platforms are different.

for root in /usr/lib/riak /etc/riak /usr/sbin /var/lib/riak /var/log/riak; do
    find "$root" \( -type f -o -type l -o -type d \) 2>/dev/null | sort | while read -r f; do

        if [ -f "$f" ] && [ ! -L "$f" ]; then
            content=$(sha256sum "$f" | cut -c1-16)
        else
            content=$(stat -c '%F' "$f")
        fi

        printf '%s\t%s\t%s\n' "$f" "$(stat -c '%a %U:%G' "$f")" "$content"
    done
done
