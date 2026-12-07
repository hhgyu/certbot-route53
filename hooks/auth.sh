#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

name=$(resolve_challenge_name "$CERTBOT_DOMAIN")
zone=$(find_zone_id "$name")
record=$(get_txt_record "$zone" "$name")

# Keep existing values: "example.com" and "*.example.com" share one TXT name.
values=$(jq -c --arg v "\"$CERTBOT_VALIDATION\"" \
  '((.ResourceRecords // []) | map(.Value)) + [$v] | unique' <<<"${record:-null}")

upsert_txt "$zone" "$name" "$values"
