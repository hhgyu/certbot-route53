#!/bin/bash
# Shared helpers for the certbot manual DNS-01 hooks.
# The TXT record is written to wherever _acme-challenge.<domain> finally points
# (following CNAME delegation), in the Route53 hosted zone that owns that name.
set -euo pipefail

TXT_TTL=60
MAX_CNAME_HOPS=10

log() { echo "[route53-hook] $*" >&2; }

resolve_challenge_name() {
  local name target hops=0
  name="_acme-challenge.${1,,}"
  while :; do
    target=$(dig +short -t CNAME "$name") || { log "dig failed for $name"; return 1; }
    target=$(head -n1 <<<"$target")
    [[ -z $target ]] && break
    hops=$((hops + 1))
    if ((hops > MAX_CNAME_HOPS)); then
      log "more than $MAX_CNAME_HOPS CNAME hops from _acme-challenge.$1"
      return 1
    fi
    target=${target%.}
    target=${target,,}
    log "$name is a CNAME to $target"
    name=$target
  done
  echo "$name"
}

find_zone_id() {
  local fqdn="$1." zones id
  zones=$(aws route53 list-hosted-zones --output json)
  id=$(jq -r --arg n "$fqdn" '
    [.HostedZones[]
     | select(.Config.PrivateZone | not)
     | . as $zone
     | select($n == $zone.Name or ($n | endswith("." + $zone.Name)))]
    | sort_by(.Name | length) | last | .Id // empty' <<<"$zones")
  if [[ -z $id ]]; then
    log "no Route53 public hosted zone contains $1"
    return 1
  fi
  echo "${id##*/}"
}

get_txt_record() {
  aws route53 list-resource-record-sets --hosted-zone-id "$1" \
    --start-record-name "$2." --start-record-type TXT --max-items 1 --output json |
    jq -c --arg n "$2." '[.ResourceRecordSets[] | select(.Name == $n and .Type == "TXT")][0] // empty'
}

# upsert_txt <zone> <name> <JSON array of quoted values>
upsert_txt() {
  change_txt "$1" "$2" UPSERT "$TXT_TTL" "$3"
}

# delete_txt <zone> <record set JSON from get_txt_record>
# Route53 only deletes a record set that matches its current TTL and values exactly.
delete_txt() {
  change_txt "$1" "$(jq -r '.Name | rtrimstr(".")' <<<"$2")" DELETE \
    "$(jq '.TTL' <<<"$2")" "$(jq -c '[.ResourceRecords[].Value]' <<<"$2")"
}

change_txt() {
  local zone=$1 name=$2 action=$3 ttl=$4 values=$5 batch change_id
  batch=$(jq -nc --arg a "$action" --arg n "$name." --argjson t "$ttl" --argjson v "$values" \
    '{Changes: [{Action: $a, ResourceRecordSet: {Name: $n, Type: "TXT", TTL: $t,
      ResourceRecords: [$v[] | {Value: .}]}}]}')
  change_id=$(aws route53 change-resource-record-sets --hosted-zone-id "$zone" \
    --change-batch "$batch" --query ChangeInfo.Id --output text)
  log "$action TXT $name in zone $zone ($(jq length <<<"$values") value(s)), waiting for INSYNC"
  aws route53 wait resource-record-sets-changed --id "$change_id"
}
