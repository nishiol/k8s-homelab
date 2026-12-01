#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "run this script as root on the wg-easy node" >&2
  exit 1
fi

source_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/apparmor"
policy_dir=/etc/apparmor.d
for profile in wg wg-quick; do
  grep -Fq "include if exists <local/$profile>" "$policy_dir/$profile"
done

install -d -m 0755 "$policy_dir/local/k8s-homelab"
for profile in wg wg-quick; do
  install -m 0644 "$source_dir/$profile" "$policy_dir/local/k8s-homelab/$profile"
  local_policy="$policy_dir/local/$profile"
  include="include <local/k8s-homelab/$profile>"
  if [[ ! -f $local_policy ]] || ! grep -Fxq "$include" "$local_policy"; then
    printf '\n%s\n' "$include" >> "$local_policy"
  fi
done

apparmor_parser -r -T "$policy_dir/wg" "$policy_dir/wg-quick"
