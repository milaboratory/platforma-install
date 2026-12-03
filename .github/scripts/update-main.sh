#!/usr/bin/env bash
# =============================================================================
# Make main reflect the highest release tag.
# =============================================================================
# Usage: update-main.sh <tag>      (run in a clone that has all v* tags and
#                                   origin/main)
# Environment: DRY_RUN=true makes the commit, but does not push it.
#
# Rule:
#   - When <tag> is not the highest v* tag by semver (a prerelease is lower
#     than its release), do nothing.
#   - Else main gets terraform/ and helm/ of the tag: their paths that the tag
#     has not are deleted. All other paths of main stay.
#   - One new commit "release: <tag>" with the current main as its parent.
#     When the tree is the same as the tree of main, no commit. Never a force
#     push.
# =============================================================================
set -euo pipefail

tag="${1:?tag}"

highest="$(git tag -l 'v*' | python3 -c '
import re, sys

def key(tag):
    m = re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?", tag)
    if not m:
        return None
    pre = m.group(4)
    if pre is None:
        pre_key = (1,)
    else:
        parts = tuple((0, int(p), "") if p.isdigit() else (1, 0, p) for p in pre.split("."))
        pre_key = (0, parts)
    return (int(m.group(1)), int(m.group(2)), int(m.group(3)), pre_key)

tags = [t for t in sys.stdin.read().split() if key(t) is not None]
print(max(tags, key=key) if tags else "")
')"

if [[ "${tag}" != "${highest}" ]]; then
  echo "update-main: ${tag} is not the highest release tag (${highest}): main stays"
  exit 0
fi

main="$(git rev-parse origin/main)"
index="$(mktemp)"
rm -f "${index}"
# The tree of main, with terraform/ and helm/ of the tag.
GIT_INDEX_FILE="${index}" git read-tree "${main}^{tree}"
GIT_INDEX_FILE="${index}" git rm -r -q --cached --ignore-unmatch -- terraform helm
for dir in terraform helm; do
  if git cat-file -e "${tag}^{commit}:${dir}" 2>/dev/null; then
    GIT_INDEX_FILE="${index}" git read-tree --prefix="${dir}/" "${tag}^{commit}:${dir}"
  fi
done
tree="$(GIT_INDEX_FILE="${index}" git write-tree)"
rm -f "${index}"

if [[ "${tree}" == "$(git rev-parse "${main}^{tree}")" ]]; then
  echo "update-main: main already has the content of ${tag}"
  exit 0
fi

commit="$(git commit-tree "${tree}" -p "${main}" -m "release: ${tag}")"
if [[ "${DRY_RUN:-false}" == "true" ]]; then
  echo "update-main: dry run: main would be ${commit}"
else
  git push origin "${commit}:refs/heads/main"
  echo "update-main: main is ${commit} (release: ${tag})"
fi
