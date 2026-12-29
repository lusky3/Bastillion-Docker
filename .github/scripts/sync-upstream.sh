#!/usr/bin/env bash
#
# Merge upstream into a fixed, force-updated sync branch and verify the result.
#
# Run from the root of a clone whose current HEAD is the fork's main. Steps:
#   1. fetch upstream; stop with has_updates=false if there is nothing to merge
#   2. (re)create SYNC_BRANCH from HEAD, so a branch left by an earlier failed
#      run never matters
#   3. merge upstream/main WITHOUT any "-X ours": a conflict in application
#      source must fail, not silently drop upstream's side. Conflicts confined
#      to fork-owned paths are resolved by keeping the fork's side.
#   4. restore .github/workflows/ exactly as it was before the merge
#   5. guard: fail if anything outside the fork-owned allowlist differs from
#      upstream/main
#   6. force-push SYNC_BRANCH to PUSH_REMOTE
#
# Environment (all optional):
#   UPSTREAM_URL  canonical upstream (default https://github.com/Loophole-LLC/Bastillion.git)
#   SYNC_BRANCH   branch to create/update (default sync-upstream)
#   PUSH_REMOTE   remote to push to (default origin); PUSH=0 skips the push
#   GIT_USER_NAME / GIT_USER_EMAIL  committer identity if none is configured
# Writes has_updates, upstream_sha, commits_count, head_sha, branch to
# $GITHUB_OUTPUT when set. Exit 0 = ok or nothing to do, non-zero = fail.
set -euo pipefail

UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/Loophole-LLC/Bastillion.git}"
SYNC_BRANCH="${SYNC_BRANCH:-sync-upstream}"
PUSH_REMOTE="${PUSH_REMOTE:-origin}"
PUSH="${PUSH:-1}"
OUT="${GITHUB_OUTPUT:-/dev/null}"

# Paths the fork owns. A trailing slash means a directory.
ALLOWLIST=(
  .github/ .vscode/ .dockerignore .gitignore CHANGELOG.md Dockerfile README.md
  auth.env docker-compose.test.yml docker/ patches/ tests/
)

is_fork_owned() {
  local f="$1" a
  for a in "${ALLOWLIST[@]}"; do
    if [[ "$a" == */ ]]; then
      [[ "$f" == "$a"* ]] && return 0
    else
      [[ "$f" == "$a" ]] && return 0
    fi
  done
  return 1
}

out() { echo "$1=$2" >> "$OUT"; }

if [[ -n "${GIT_USER_NAME:-}" ]]; then git config user.name "$GIT_USER_NAME"; fi
if [[ -n "${GIT_USER_EMAIL:-}" ]]; then git config user.email "$GIT_USER_EMAIL"; fi

if git remote get-url upstream >/dev/null 2>&1; then
  git remote set-url upstream "$UPSTREAM_URL"
else
  git remote add upstream "$UPSTREAM_URL"
fi
git fetch --quiet upstream main

COMMITS=$(git rev-list --count HEAD..upstream/main)
if [[ "$COMMITS" -eq 0 ]]; then
  echo "No new commits to merge from upstream"
  out has_updates false
  exit 0
fi
UPSTREAM_SHA=$(git rev-parse upstream/main)
echo "Found $COMMITS commits to merge from upstream ($UPSTREAM_SHA)"
out has_updates true
out upstream_sha "${UPSTREAM_SHA:0:7}"
out commits_count "$COMMITS"
out branch "$SYNC_BRANCH"

FORK_HEAD=$(git rev-parse HEAD)
git checkout -q -B "$SYNC_BRANCH" "$FORK_HEAD"

if ! git merge upstream/main --no-ff --no-edit; then
  # Conflicts in fork-owned paths (workflows we removed but upstream still
  # edits, README, Dockerfile, ...) are resolved by keeping our side. Anything
  # else is a genuine conflict that needs a human.
  REAL=()
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    if is_fork_owned "$f"; then
      if git cat-file -e "$FORK_HEAD:$f" 2>/dev/null; then
        git checkout "$FORK_HEAD" -- "$f"
        git add -- "$f"
      else
        git rm -q -f -- "$f"
      fi
    else
      REAL+=("$f")
    fi
  done < <(git diff --name-only --diff-filter=U)

  if [[ "${#REAL[@]}" -gt 0 ]]; then
    git merge --abort
    echo "ERROR: merge conflict outside fork-owned paths; manual merge required:" >&2
    printf '  %s\n' "${REAL[@]}" >&2
    exit 1
  fi
  git commit -q --no-edit
fi

# Restore our workflows exactly, deleting any workflow upstream added.
# --no-overlay against the pre-merge commit is what removes new paths.
if git cat-file -e "$FORK_HEAD:.github/workflows" 2>/dev/null; then
  git checkout --no-overlay "$FORK_HEAD" -- .github/workflows/
else
  git rm -r -q -f --ignore-unmatch -- .github/workflows
fi
if ! git diff --cached --quiet; then
  git commit -q --amend --no-edit
fi

# Source guard.
BAD=()
while IFS= read -r f; do
  [[ -z "$f" ]] && continue
  is_fork_owned "$f" || BAD+=("$f")
done < <(git diff --name-only upstream/main HEAD)
if [[ "${#BAD[@]}" -gt 0 ]]; then
  echo "ERROR: source guard failed; these paths differ from upstream/main and are not fork-owned:" >&2
  printf '  %s\n' "${BAD[@]}" >&2
  exit 1
fi

HEAD_SHA=$(git rev-parse HEAD)
out head_sha "$HEAD_SHA"
echo "Source guard passed; sync branch $SYNC_BRANCH at $HEAD_SHA"

if [[ "$PUSH" == "1" ]]; then
  git push --force "$PUSH_REMOTE" "HEAD:refs/heads/$SYNC_BRANCH"
fi
