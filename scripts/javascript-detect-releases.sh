#!/usr/bin/env bash

# Usage: javascript-detect-releases.sh publish|deploy
# Prints "<path>|<name>|<version>" for each package that has something to release:
#   publish: libraries whose version is not on npm yet. Needs node and curl.
#   deploy:  applications whose deploy tag <name>-deploy-v<version> does not exist yet. Needs node and git.
# Mark a package in its package.json. Without it the package is a library:
#   "cicd-template": { "kind": "library" }   (or: "application", "both")
# Deploy detection asks the git remote $TAG_REMOTE (default: origin) with git ls-remote.

set -euo pipefail

mode="${1:-}"
case "$mode" in publish|deploy) ;; *) echo "Usage: $0 publish|deploy" >&2; exit 2 ;; esac
remote="${TAG_REMOTE:-origin}"

# --- Reading a package ---

# Prints a top-level field of a package.json (empty when missing), e.g.: package_field package.json name
package_field() { node -p "require('./$1').$2 ?? ''"; }

# Prints library, application or both. A missing "cicd-template" means library.
package_kind() {
  local kind
  kind=$(node -p "require('./$1')['cicd-template']?.kind ?? 'library'")
  case "$kind" in
    library|application|both) echo "$kind" ;;
    *) echo "Unknown cicd-template kind '$kind' in $1 (use library, application or both)" >&2; exit 1 ;;
  esac
}

# Add "private": true to any package.json that must never be published (e.g. a workspace root).
is_private() { [ "$(package_field "$1" private)" = "true" ]; }

# --- Asking the outside world: returns 0 for yes, 1 for no, and stops the script when it cannot ask ---

# Is this package version on the npm registry?
is_on_registry() {
  local enc="${1//\//%2F}"   # @scope/name -> @scope%2Fname; unscoped names are unchanged
  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" "https://registry.npmjs.org/$enc/$2")
  case "$code" in
    200) return 0 ;;                                # this version exists
    404) return 1 ;;                                # this version (or the whole package) is not published
    *)   echo "npm registry lookup failed (HTTP $code) for $1@$2" >&2; exit 1 ;;
  esac
}

# Deploy tag: <name>-deploy-v<version> (@scope/name -> scope-name)
deploy_tag() { local name="${1#@}"; echo "${name//\//-}-deploy-v$2"; }

# Does the deploy tag exist on the remote?
is_deployed() {
  local tag rc=0
  tag=$(deploy_tag "$1" "$2")
  git ls-remote --exit-code --tags "$remote" "refs/tags/$tag" >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0) return 0 ;;                                  # tag exists
    2) return 1 ;;                                  # no such tag: not deployed yet
    *) echo "Could not check tag $tag (git exit code $rc)" >&2; exit 1 ;;
  esac
}

# --- Main: print every package that has something to release ---

# Root package, plus workspace packages if you add them (adjust the glob to your layout).
for pkg in package.json */package.json; do
  [ -f "$pkg" ] || continue

  # publish is for libraries, deploy is for applications, "both" is for both
  kind=$(package_kind "$pkg")
  case "$mode:$kind" in publish:application|deploy:library) continue ;; esac
  # Applications are often private, so only publishing skips private packages
  if [ "$mode" = "publish" ] && is_private "$pkg"; then continue; fi

  name=$(package_field "$pkg" name)
  ver=$(package_field "$pkg" version)
  if [ -z "$name" ] || [ -z "$ver" ]; then
    echo "$pkg needs \"name\" and \"version\"" >&2
    exit 1
  fi
  dir=$(dirname "$pkg")

  case "$mode" in
    publish) is_on_registry "$name" "$ver" || echo "$dir|$name|$ver" ;;
    deploy)  is_deployed "$name" "$ver"    || echo "$dir|$name|$ver" ;;
  esac
done