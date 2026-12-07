#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

name=$(resolve_challenge_name "$CERTBOT_DOMAIN")
zone=$(find_zone_id "$name")
record=$(get_txt_record "$zone" "$name")

if [[ -z $record ]]; then
  log "no TXT record at $name, nothing to clean up"
  exit 0
fi

remaining=$(jq -c --arg v "\"$CERTBOT_VALIDATION\"" \
  '[.ResourceRecords[].Value | select(. != $v)]' <<<"$record")

if [[ $remaining == "[]" ]]; then
  delete_txt "$zone" "$record"
else
  upsert_txt "$zone" "$name" "$remaining"
fi
