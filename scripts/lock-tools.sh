#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail
mode=${1:-check}
case "$mode" in check|update) ;; *) echo 'Usage: lock-tools.sh [check|update]' >&2; exit 2 ;; esac
docker=${DOCKER:-docker}
image=${LOCK_IMAGE_REF:-devcontainer-images:lock-tools}
fixture=$(mktemp -d)
container=
cleanup() {
    if [[ -n "$container" ]]; then "$docker" rm -f "$container" >/dev/null; fi
    rm -rf "$fixture"
}
trap cleanup EXIT
paths=(tools/common images/go/tools images/rust/tools images/infra/tools)
for path in "${paths[@]}"; do
    mkdir -p "$fixture/input/$path"
    cp -R "$path/." "$fixture/input/$path/"
done
# mise preserves lock entries for the same version with different options.
# Drop stale ansible-lint entries in the fixture so only the declared graph is kept.
rust_tools="$fixture/input/images/rust/tools"
lint_with=$(yq -p toml -o json -I 0 '.tools["pipx:ansible-lint"].with' "$rust_tools/config.toml")
lint_entries=$(yq -p toml -o json -I 0 '.tools["pipx:ansible-lint"] // []' "$rust_tools/mise.lock" |
    jq -c 'to_entries | reverse | .[]')
while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    if jq -e --argjson with "$lint_with" '(.value.options.with // "null" | fromjson) == $with' <<< "$entry" >/dev/null; then
        if sidecar=$(jq -er '.value.uv.path | strings | select(startswith(".mise/locks/pipx-ansible-lint/") and (contains("..") | not))' <<< "$entry") &&
            [[ -f "$rust_tools/$sidecar/pyproject.toml" ]] &&
            yq -p toml -o json '.project.dependencies' "$rust_tools/$sidecar/pyproject.toml" |
                jq -e --argjson lock "$entry" --argjson with "$lint_with" '
                  sort == (["ansible-lint==" + $lock.value.version] + $with | sort)' >/dev/null; then
            continue
        fi
    fi
    index=$(jq -r '.key' <<< "$entry")
    INDEX=$index yq -p toml -o toml -i 'del(.tools["pipx:ansible-lint"][env(INDEX)])' "$rust_tools/mise.lock"
done <<< "$lint_entries"
if [[ "$(yq -p toml -o json '.tools["pipx:ansible-lint"] // [] | length' "$rust_tools/mise.lock")" == 0 ]]; then
    yq -p toml -o toml -i 'del(.tools["pipx:ansible-lint"])' "$rust_tools/mise.lock"
fi
# Lock uv independently so its pin can change before the locked install.
mkdir -p "$fixture/input/uv"
yq -p toml -o toml '.tools |= with_entries(select(.key == "aqua:astral-sh/uv"))' images/rust/tools/config.toml > "$fixture/input/uv/config.toml"
yq -p toml -o toml '.tools |= with_entries(select(.key == "aqua:astral-sh/uv"))' images/rust/tools/mise.lock > "$fixture/input/uv/mise.lock"
container=$("$docker" create --user "$(id -u):$(id -g)" -e HOME=/tmp --network bridge --cap-drop ALL --security-opt no-new-privileges \
    "$image" bash -ec '
      export MISE_CONFIG_FILE=/work/uv/config.toml
      mise --yes lock --global --platform linux-x64,linux-arm64
      mise install --yes --locked
      export PATH="$(dirname "$(mise which uv)"):$PATH"
      for path in tools/common images/go/tools images/rust/tools images/infra/tools; do
        export MISE_CONFIG_FILE="/work/$path/config.toml"
        mise --yes lock --global --platform linux-x64,linux-arm64
      done
    ')
"$docker" cp -a "$fixture/input" "$container:/work"
"$docker" start -a "$container"
status=$("$docker" inspect --format '{{.State.ExitCode}}' "$container")
[[ "$status" == 0 ]] || exit "$status"
mkdir -p "$fixture/output"
"$docker" cp "$container:/work/." "$fixture/output/"
# The output starts from the input copy; remove sidecars that no lock entry references.
for path in "${paths[@]}"; do
    locks="$fixture/output/$path/.mise/locks"
    [[ -d "$locks" ]] || continue
    referenced=$(yq -p toml -o json '[.tools[][] | select(has("uv")) | .uv.path]' "$fixture/output/$path/mise.lock")
    while IFS= read -r -d '' sidecar; do
        relative=${sidecar#"$fixture/output/$path/"}
        if ! jq -e --arg path "$relative" 'any(. == $path)' <<< "$referenced" >/dev/null; then
            rm -rf "$sidecar"
        fi
    done < <(find "$locks" -mindepth 2 -maxdepth 2 -type d -print0)
    find "$locks" -depth -type d -empty -delete
done
for path in "${paths[@]}"; do
    bash tests/check_tool_lock.sh "$fixture/output/$path"
done
changed=0
for path in "${paths[@]}"; do
    if ! diff -ru "$path" "$fixture/output/$path"; then changed=1; fi
done
if [[ "$mode" == check ]]; then
    if [[ "$changed" == 1 ]]; then
        echo 'Tool locks differ; run make update-locks and review the changes.' >&2
        exit 1
    fi
else
    for path in "${paths[@]}"; do
        rsync -r --delete "$fixture/output/$path/" "$path/"
        chmod -R a+rX "$path"
    done
fi
