#!/bin/sh
# Run once, as cmxau, after the first push of main. Sets the signing secret, uploads the scenes, protects the
# branches and re-runs the first release, which cannot succeed before the first two.
set -eu
cd "$(dirname "$0")/.."
repo=cmxau/vinyl-for-mac
test "$(gh api user --jq .login)" = cmxau || { echo "gh is not signed in as cmxau" >&2; exit 1; }

gh secret set UPDATE_KEY --repo "$repo" < "$HOME/.config/vinyl/update-key"

# The archive as committed in plates.sha256, not a fresh one.
shasum -a 256 -c plates.sha256
gh release view plates --repo "$repo" >/dev/null 2>&1 ||
    gh release create plates --repo "$repo" --prerelease --title "Scene plates" \
        --notes "Rendered scenes used to build releases."
gh release upload plates build/plates.tar --repo "$repo" --clobber

# Merge commits only, so dev and main keep a shared history. dev must survive its pull requests.
gh api -X PATCH "repos/$repo" -f default_branch=main -F delete_branch_on_merge=false \
    -F allow_merge_commit=true -F allow_squash_merge=false -F allow_rebase_merge=false >/dev/null

ruleset() { # name, extra rules
    gh api -X POST "repos/$repo/rulesets" --input - >/dev/null <<JSON
{ "name": "$1", "target": "branch", "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/$1"], "exclude": [] } },
  "rules": [ { "type": "deletion" }, { "type": "non_fast_forward" }$2 ] }
JSON
}
# No approvals are asked for: GitHub does not let the author of a pull request approve it.
ruleset main ', { "type": "pull_request", "parameters": {
      "required_approving_review_count": 0, "dismiss_stale_reviews_on_push": false,
      "require_code_owner_review": false, "require_last_push_approval": false,
      "required_review_thread_resolution": false } },
    { "type": "required_status_checks", "parameters": {
      "strict_required_status_checks_policy": false,
      "required_status_checks": [ { "context": "check" } ] } }'
ruleset dev ''

gh workflow run release.yml --repo "$repo" --ref main
echo "Done. Watch the release with: gh run watch --repo $repo"
