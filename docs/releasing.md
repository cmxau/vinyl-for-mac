# Releasing

## Branches

`main` is what is released. Work happens on `dev` (or branches off it) and reaches `main` by pull request. Neither
branch is ever deleted or force-pushed.

```mermaid
gitGraph
    commit id: "initial"
    branch dev
    commit id: "work"
    commit id: "VERSION 1.2.0"
    checkout main
    merge dev tag: "v1.2.0"
    checkout dev
    commit id: "more work"
```

A pull request must pass **Check** (lint, compile, self-test) before it can be merged. Read the diff and merge it
with a merge commit. GitHub does not let an author approve their own pull request, so no approval is required.

## What gets published

```mermaid
flowchart TD
    D[push to dev] --> N[nightly prerelease, replaced each time]
    M[merge into main] --> Q{v + VERSION already released?}
    Q -->|yes| Z[nothing]
    Q -->|no| R[release vX.Y.Z: Vinyl.dmg + signature]
    N --> BN[brew: vinyl@nightly]
    R --> B[brew: vinyl]
    R --> U[in-app updater]
```

- **Release:** raise `VERSION` on `dev`, then merge into `main`.
- **Nightly:** every push to `dev`. Its version is `VERSION` plus the run number. It is not signed for the in-app
  updater, which follows releases only.
- **Homebrew:** `Casks/` in this repository always points at the newest DMG, so it needs no editing. It takes
  effect from `main`. `brew upgrade --greedy` fetches a newer build; the release app also updates itself.

## Rendered scenes

The pipeline cannot path-trace, so it uses scenes rendered on your Mac. After changing `Sources/Render`,
`Resources/tracer.metal` or a texture:

```sh
./build.sh
./plates.sh                                   # uploads the scenes and writes plates.sha256
git commit -m "build: new scenes" plates.sha256
```

The upload replaces the previous scenes, so until `plates.sha256` reaches `main`, a release from `main` fails its
checksum rather than using the wrong ones.

## First time only

After the first push of `main`, run `./scripts/github-setup.sh`. It sets the `UPDATE_KEY` secret from
`~/.config/vinyl/update-key` (keep that file safe: installed copies accept only updates signed with it), uploads
the scenes, protects `main` and `dev`, and runs the first release.
