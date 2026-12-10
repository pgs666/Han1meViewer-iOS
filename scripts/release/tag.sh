#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

die() { printf '%s\n' "$1" >&2; exit 1; }

case "$GITHUB_EVENT_NAME" in
  push)
    [[ $GITHUB_REF == refs/tags/v* ]] || die 'Expected a vX.Y.Z tag push.'
    version=${GITHUB_REF#refs/tags/v}
    ;;
  workflow_dispatch) version=$RELEASE_INPUT_VERSION ;;
  *) die 'Unsupported release event.' ;;
esac
component='(0|[1-9][0-9]*)'
[[ $version =~ ^${component}\.${component}\.${component}$ ]] || die 'Version must be X.Y.Z with no leading zeroes.'
tag="v$version"
ref="refs/tags/$tag"
[[ -f "docs/release-notes/$tag.md" ]] || die "Missing release notes for $tag."
sha=$(git rev-parse --verify 'HEAD^{commit}')
event_sha=$(git rev-parse --verify "$GITHUB_SHA^{commit}")
[[ $sha == "$event_sha" ]] || die 'Checkout differs from the event commit.'

# Read both forms in one remote snapshot. Annotated tags advertise a peeled
# object id, while lightweight tags advertise only the direct id.
remote_target() {
  git ls-remote origin "$ref" "$ref^{}" | awk -v ref="$ref" '
    $2 == ref       { direct = $1 }
    $2 == ref "^{}" { peeled = $1 }
    END { print (peeled != "" ? peeled : direct) }'
}
target=$(remote_target)
if [[ -n $target ]]; then
  [[ $target == "$sha" ]] || die "$tag points to $target, expected $sha."
  existed=true
else
  [[ $GITHUB_EVENT_NAME == workflow_dispatch ]] || die "Pushed tag $tag is missing."
  existed=false
fi

case "$1" in
  check)
    printf 'version=%s\ntag=%s\nsha=%s\ntag_existed=%s\n' "$version" "$tag" "$sha" "$existed" >> "$GITHUB_OUTPUT"
    ;;
  ensure)
    if [[ $existed == false ]]; then
      [[ $TAG_EXISTED == false ]] || die "$tag disappeared during the build."
      # Create only. A competing writer cannot have its tag overwritten.
      gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" -f "ref=$ref" -f "sha=$sha" > /dev/null
      target=$(remote_target)
      [[ $target == "$sha" ]] || die "Could not verify the newly created $tag."
    fi
    ;;
  *) die 'Expected check or ensure.' ;;
esac
