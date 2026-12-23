#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "$0")" && pwd)"
url='https://puppetdoc.anytype.io/api/v1/prod-any-sync-compatible-versions/'
if ! response=$(curl --disable --fail --silent --show-error --connect-timeout 10 --max-time 30 "$url"); then
  echo 'Failed to fetch the Anytype prod compatibility record.' >&2
  exit 1
fi

if ! targets=$(jq -ers '
  if length != 1 or (.[0] | type != "object" or length == 0) then
    error("expected one nonempty object keyed by timestamps")
  else .[0] end
  | to_entries
  | if any(.[]; .key | test("^[0-9]+\\z") | not) then
      error("expected numerical timestamp keys")
    else . end
  # Sort decimal keys numerically without rounding them to floating point.
  | map(.key |= sub("^0+"; ""))
  | sort_by(.key | [length, .])
  | if length > 1 and .[-1].key == .[-2].key then
      error("ambiguous newest timestamp")
    else .[-1].value end
  | if type != "object" then error("expected an object for the newest record") else . end
  | . as $record
  | [
      ["pkg::any-sync-consensusnode", "any-sync-consensus"],
      ["pkg::any-sync-coordinator", "any-sync-coordinator"],
      ["pkg::any-sync-filenode", "any-sync-filenode"],
      ["pkg::any-sync-node", "any-sync-node"]
    ][]
  | . as [$key, $package]
  | $record[$key] as $version
  | if ($version | type == "string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+\\z")) then
      [$package, $version] | @tsv
    else error("expected an exact X.Y.Z version for \($key) in the newest record") end
' <<< "$response"); then
  echo 'Invalid Anytype prod compatibility response.' >&2
  exit 1
fi

paths=()
while IFS=$'\t' read -r package version; do
  paths+=("pkgs/any-sync/$package.nix")
  echo "::group::Update $package to $version"
  GITHUB_OUTPUT=/dev/null bash "$script_dir/update-package.sh" "$package" "$version"
  echo "::endgroup::"
done <<< "$targets"

paths+=("pkgs/any-sync/any-sync-tools.nix")
echo '::group::Update any-sync-tools from upstream tags'
GITHUB_OUTPUT=/dev/null bash "$script_dir/update-package.sh" any-sync-tools
echo '::endgroup::'

if git diff --quiet -- "${paths[@]}"; then
  echo "changed=false" >> "$GITHUB_OUTPUT"
else
  status=$?
  if [[ "$status" -ne 1 ]]; then
    exit "$status"
  fi
  echo "changed=true" >> "$GITHUB_OUTPUT"
fi
