#!/usr/bin/env bash
set -euo pipefail
patch=${1:?Patch output path is required}

# ansible-lint's isolated Python environment uses the same ansible-core pin.
rust_config=images/rust/tools/config.toml
core=$(yq -p toml -o json -I 0 '.tools["pipx:ansible-core"]' "$rust_config" | jq -er 'strings')
lint_core=$(yq -p toml -o json -I 0 '.tools["pipx:ansible-lint"].with' "$rust_config" |
    jq -er '.[] | strings | select(startswith("ansible-core==")) | sub("^ansible-core=="; "")')
if [[ "$core" != "$lint_core" ]]; then
    CORE_VERSION=$core yq -p toml -o toml -i '
      (.tools["pipx:ansible-lint"].with[] | select(test("^ansible-core=="))) =
        ("ansible-core==" + strenv(CORE_VERSION))
    ' "$rust_config"
fi

if ! make check-common-lock check-go-lock check-rust-lock check-infra-lock; then
    make update-locks
fi
make check

git add -A -- tools/common/mise.lock images/go/tools/mise.lock images/rust/tools/mise.lock \
    images/infra/tools/mise.lock "$rust_config" images/rust/tools/.mise/locks
git diff --cached --binary > "$patch"
if [[ -s "$patch" ]]; then
    printf 'changed=true\n' >> "$GITHUB_OUTPUT"
fi
