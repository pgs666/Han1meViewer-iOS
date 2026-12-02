#!/usr/bin/env bash
# Offline release checks. The gh stand-in can only create refs in the fixture.
set -euo pipefail
script=$(cd "$(dirname "$0")/../../.." && pwd)/scripts/release/tag.sh
fixture=$(mktemp -d "${TMPDIR:-/tmp}/release-tags.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GITHUB_OUTPUT="$fixture/output" GITHUB_REPOSITORY=example/app
export GITHUB_EVENT_NAME=workflow_dispatch RELEASE_INPUT_VERSION=1.2.3
export GITHUB_REF=refs/heads/main
ref=refs/tags/v1.2.3

git init -q "$fixture/source"
cd "$fixture/source"
git config user.name Tester
git config user.email test@example.invalid
git commit -qm initial --allow-empty
old=$(git rev-parse HEAD)
mkdir -p docs/release-notes
touch docs/release-notes/v1.2.3.md
git add docs
git commit -qm release
GITHUB_SHA=$(git rev-parse HEAD)
export GITHUB_SHA
export REMOTE_FIXTURE="$fixture/origin.git"
git clone -q --bare . "$REMOTE_FIXTURE"
git remote add origin "$REMOTE_FIXTURE"
mkdir "$fixture/bin"
cat > "$fixture/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ $# == 8 && $1 == api && $2 == --method && $3 == POST && $4 == repos/example/app/git/refs ]]
[[ $5 == -f && $6 == ref=refs/tags/v1.2.3 && $7 == -f && $8 == "sha=$GITHUB_SHA" ]]
# An empty expected old value requires that the ref does not already exist.
git --git-dir="$REMOTE_FIXTURE" update-ref "${6#ref=}" "${8#sha=}" ''
MOCK
chmod +x "$fixture/bin/gh"
export PATH="$fixture/bin:$PATH"

check() {
  : > "$GITHUB_OUTPUT"
  bash "$script" check
  diff - "$GITHUB_OUTPUT" <<EXPECTED
version=1.2.3
tag=v1.2.3
sha=$(git rev-parse HEAD)
tag_existed=$1
EXPECTED
}
reject() {
  : > "$GITHUB_OUTPUT"
  if bash "$script" "$1"; then
    echo "Expected $1 to fail" >&2
    exit 1
  fi
  [[ ! -s $GITHUB_OUTPUT ]]
}
remote_git() { git --git-dir="$REMOTE_FIXTURE" "$@"; }

# A missing manual tag is created at the built commit, even if the branch moves.
check false
remote_git update-ref "$(remote_git symbolic-ref HEAD)" "$old"
TAG_EXISTED=false bash "$script" ensure
[[ $(remote_git rev-parse "$ref") == "$GITHUB_SHA" ]]
check true
TAG_EXISTED=true bash "$script" ensure

# Existing lightweight and annotated tags are valid for push and dispatch.
export GITHUB_EVENT_NAME=push GITHUB_REF=$ref
check true
remote_git -c user.name=Tester -c user.email=test@example.invalid tag -fa v1.2.3 "$GITHUB_SHA" -m release
check true
GITHUB_SHA=$(remote_git rev-parse "$ref")
git fetch -q origin "$ref:$ref"
check true # event SHA can also identify the tag object
export GITHUB_EVENT_NAME=workflow_dispatch
check true
GITHUB_SHA=$(git rev-parse HEAD)

# A stale local tag must not mask remote moves or deletions during the build.
remote_git update-ref "$ref" "$old"
reject check
TAG_EXISTED=true reject ensure
TAG_EXISTED=false reject ensure
remote_git update-ref -d "$ref"
TAG_EXISTED=true reject ensure
GITHUB_EVENT_NAME=push reject check
GITHUB_EVENT_NAME=push TAG_EXISTED=false reject ensure
GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/v1.2.3 reject check
GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/v1.2 reject check
GITHUB_SHA=$old reject check
for invalid in '' '1.2' 'v1.2.3' '1.02.3' '1.2.3;exit 0' $'1.2.3\ntag=wrong'; do
  RELEASE_INPUT_VERSION=$invalid reject check
done
mv docs/release-notes/v1.2.3.md "$fixture/notes"
reject check
mv "$fixture/notes" docs/release-notes/v1.2.3.md
git remote set-url origin "$fixture/missing"
reject check
TAG_EXISTED=false reject ensure
printf 'Release tag checks passed.\n'
