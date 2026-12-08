#!/usr/bin/env bash
set -euo pipefail

kind=$1
name=$2
repo=EloToJaa/dotfiles
base=main
branch="chore/update-$name"

git fetch origin "$base"
git switch -C "$branch" "origin/$base"

if [[ $kind == lock ]]; then
  nix flake update
elif [[ $kind == input ]]; then
  ref_kind=tags
  case "$name" in
  clan-core)
    upstream=https://git.clan.lol/clan/clan-core.git
    # Clan publishes numeric release branches rather than release tags.
    ref_kind=heads
    pattern='^[0-9]+\.[0-9]+$'
    prefix=https://git.clan.lol/clan/clan-core/archive/
    suffix=.tar.gz
    ;;
  bun2nix)
    upstream=https://github.com/nix-community/bun2nix.git
    pattern='^[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:nix-community/bun2nix/
    suffix=
    ;;
  unifi-mcp)
    upstream=https://github.com/sirkirby/unifi-mcp.git
    pattern='^network/v[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:sirkirby/unifi-mcp/
    suffix=
    ;;
  yamtrack)
    upstream=https://github.com/FuzzyGrim/Yamtrack.git
    pattern='^v[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:FuzzyGrim/Yamtrack/
    suffix=
    ;;
  agent-browser-skills)
    upstream=https://github.com/vercel-labs/agent-browser.git
    pattern='^v[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:vercel-labs/agent-browser/
    suffix=
    ;;
  mattpocock-skills)
    upstream=https://github.com/mattpocock/skills.git
    pattern='^v[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:mattpocock/skills/
    suffix=
    ;;
  workmux-skills)
    upstream=https://github.com/raine/workmux.git
    pattern='^v[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:raine/workmux/
    suffix=
    ;;
  rex-rune)
    upstream=https://github.com/shuv1337/rex-rune.git
    pattern='^v[0-9]+\.[0-9]+\.[0-9]+$'
    prefix=github:shuv1337/rex-rune/
    suffix=
    ;;
  *)
    echo "Unsupported tagged input: $name" >&2
    exit 1
    ;;
  esac
  old_version=$(grep -oE "${prefix}[^\"]+" flake.nix | head -1)
  old_version=${old_version#"$prefix"}
  old_version=${old_version%"$suffix"}
  old_version=${old_version#network/}
  old_version=${old_version#v}
  # Only stable release references, never development branches or prereleases.
  tag=$(git ls-remote --refs "--$ref_kind" "$upstream" | sed "s|.*refs/$ref_kind/||" | grep -E "$pattern" | sort -V | tail -1)
  test -n "$tag"
  new_version=${tag#network/}
  new_version=${new_version#v}
  url="$prefix$tag$suffix"
  if [[ $name == clan-core ]]; then
    sed -i -E "s|https://git.clan.lol/clan/clan-core/archive/[^\"]+|$url|" flake.nix
  elif [[ $name == unifi-mcp ]]; then
    sed -i -E "s|github:sirkirby/unifi-mcp/[^\"]+|$url|" flake.nix
    sed -i -E "s|version = \"[^\"]+\";|version = \"$new_version\";|" pkgs/unifi-network-mcp/default.nix
  elif [[ $name == bun2nix ]]; then
    sed -i -E "s|github:nix-community/bun2nix/[^\"]+|$url|" flake.nix
  elif [[ $name == yamtrack ]]; then
    sed -i -E "s|github:FuzzyGrim/Yamtrack/[^\"]+|$url|" flake.nix
    sed -i -E "s|version = \"[^\"]+\";|version = \"${tag#v}\";|; s|/releases/tag/[^\"]+|/releases/tag/$tag|" pkgs/yamtrack/default.nix
  else
    sed -i -E "s|${prefix}[^\"]+|$url|" flake.nix
  fi
  # Only refresh the selected release input when its reference changes.
  if git diff --quiet; then exit 0; fi
  nix flake update "$name"
else
  case "$name" in
  yazi-*) package_file="pkgs/yazi/${name#yazi-}.nix" ;;
  ai-*) package_file="pkgs/ai/${name#ai-}.nix" ;;
  *) package_file="pkgs/$name/default.nix" ;;
  esac
  old_version=$(nix eval --raw ".#$name.version")
  # Wrapped builders (e.g. Home Assistant components) report positions in
  # nixpkgs. Always direct nix-update to the repository's package definition.
  update=(nix-update --flake "$name" --override-filename "$package_file")
  case "$name" in
  dreame-vacuum)
    "${update[@]}" --version=stable --version-regex '^v(2\.[0-9]+\.[0-9]+)$'
    ;;
  ai-pi-vim | yazi-ouch)
    # Pinned to stable release tags; skip development commits between releases.
    "${update[@]}" --version=stable --version-regex '^v([0-9]+\.[0-9]+\.[0-9]+)$'
    ;;
  yazi-* | ai-* | smart-splits-backend-* | tmux-smart-splits)
    # These definitions pin git revisions rather than tagged releases.
    "${update[@]}" --version=branch
    ;;
  delfin)
    # nix-update's branch mode requests Codeberg's nonexistent commits/<branch>.atom
    # feed, so resolve the fork's head commit through the API and only let it refresh
    # the hashes.
    head=$(curl -fsS https://codeberg.org/api/v1/repos/Fisch/delfin/branches/main)
    rev=$(jq -er .commit.id <<<"$head")
    date=$(jq -er '.commit.timestamp[0:10]' <<<"$head")
    sed -i -E "s|rev = \"[0-9a-f]{40}\";|rev = \"$rev\";|; s|(version = \"[^\"]*-unstable-)[0-9-]+\";|\1$date\";|" "$package_file"
    "${update[@]}" --version=skip
    ;;
  streamystats)
    # src wraps the upstream fetcher to inject the vendored Bun lockfile.
    nix-update --flake "$name.updateSource" --override-filename pkgs/streamystats/default.nix
    if git diff --quiet; then exit 0; fi
    nix fmt
    source=$(nix build --no-link --print-out-paths ".#$name.upstreamSrc")
    workdir=$(mktemp -d)
    cp -R "$source/." "$workdir"
    chmod -R u+w "$workdir"
    (cd "$workdir" && bun2nix --lock-file bun.lock --output-file bun.nix)
    cp "$workdir/bun.nix" pkgs/streamystats/bun.nix
    rm -rf "$workdir"
    ;;
  *) "${update[@]}" ;;
  esac
fi

if git diff --quiet; then exit 0; fi
nix fmt
# New source/dependency lockfiles must be visible to the Git flake.
git add -A
if [[ $kind == package ]]; then
  new_version=$(nix eval --raw ".#$name.version")
fi
if [[ $kind == lock ]]; then
  # No local gate for lock updates: the pull request's checks already build
  # desktop, laptop, server, worker, hbox and every package, a superset of
  # anything gated here. Gating instead hid a broken lock inside the effect's
  # own log, where the absence of a PR was the only symptom. Publishing first
  # turns the same breakage into red checks on a PR that can be read and fixed.
  :
elif [[ $kind == package ]]; then
  nix build --no-link ".#$name"
elif [[ $name == yamtrack ]]; then
  nix build --no-link .#yamtrack
elif [[ $name == unifi-mcp ]]; then
  nix build --no-link .#unifi-network-mcp
elif [[ $name == bun2nix ]]; then
  nix build --no-link .#streamystats .#nixosConfigurations.server.config.system.build.toplevel .#nixosConfigurations.desktop.config.system.build.toplevel .#nixosConfigurations.laptop.config.system.build.toplevel
else
  nix build --no-link .#nixosConfigurations.server.config.system.build.toplevel .#nixosConfigurations.desktop.config.system.build.toplevel .#nixosConfigurations.laptop.config.system.build.toplevel
fi

# Avoid rewriting an open PR when the generated tree is unchanged.
push_required=true
if git fetch origin "refs/heads/$branch:refs/remotes/origin/$branch"; then
  if [[ $(git write-tree) == "$(git rev-parse "origin/$branch^{tree}")" ]]; then
    push_required=false
  fi
fi
if [[ $kind == lock ]]; then
  title="flake.lock: update"
else
  title="$name: $old_version -> $new_version"
fi
if [[ $push_required == true ]]; then
  git commit -m "$title"
  git push --force-with-lease origin "HEAD:refs/heads/$branch"
fi
open_prs=$(gh pr list --head "$branch" --state open --repo "$repo" --json number --jq length)
# The labels let .github/workflows/auto-merge.yml enable GitHub auto-merge;
# the main ruleset holds the merge until the required checks pass.
if [[ $open_prs == 0 ]]; then
  gh pr create --repo "$repo" --base "$base" --head "$branch" --title "$title" --label dependencies,auto-merge \
    --body "Automated dependency update from a daily Nixbot effect. Host, package and formatting checks run on this PR; it merges automatically once they pass."
else
  # A later run may have moved the open PR to a newer version.
  gh pr edit "$branch" --repo "$repo" --title "$title" --add-label dependencies,auto-merge
fi
