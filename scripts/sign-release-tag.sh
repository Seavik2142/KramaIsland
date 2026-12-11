#!/bin/zsh
# Run in the app or landing checkout after the intended release commit is on GitHub.
set -euo pipefail
tag=${1:?Usage: sign-release-tag.sh vX.Y.Z [commit]}
commit=$(git rev-parse --verify "${2:-HEAD}^{commit}")
git check-ref-format "refs/tags/$tag"

remote_tag=$(git ls-remote --refs origin "refs/tags/$tag")
if [[ -z "$remote_tag" ]]; then
  if ! git show-ref --verify --quiet "refs/tags/$tag"; then
    git tag -s "$tag" "$commit" -m "Release $tag"
  fi
  [[ "$(git rev-parse "refs/tags/$tag^{commit}")" == "$commit" ]] || { echo "Local tag points to a different commit."; exit 1; }
  # A local retry can reuse a signed tag. GitHub verifies its signature below.
  signature=$(git for-each-ref --format='%(contents:signature)' "refs/tags/$tag")
  [[ -n "$signature" ]] || { echo "The existing local tag is unsigned."; exit 1; }
  git push origin "refs/tags/$tag"
fi

# GitHub checks that the signer is associated with the account. Never move an existing tag.
object=$(gh api "repos/{owner}/{repo}/git/ref/tags/$tag" --jq 'select(.object.type == "tag") | .object.sha')
[[ -n "$object" ]] || { echo "GitHub tag is lightweight."; exit 1; }
verified_commit=$(gh api "repos/{owner}/{repo}/git/tags/$object" --jq 'select(.verification.verified and .object.type == "commit") | .object.sha')
[[ "$verified_commit" == "$commit" ]] || { echo "GitHub did not verify the tag signature for the requested commit."; exit 1; }
echo "GitHub verified $tag at $commit."
