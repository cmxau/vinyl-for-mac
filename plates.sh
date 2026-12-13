#!/bin/sh
# Uploads the rendered scenes, which the release pipeline cannot render itself. Run after ./build.sh
# whenever Sources/Render, tracer.metal or a texture has changed. Then commit plates.sha256: the pipeline accepts
# only the archive that matches it, so replacing the upload is not enough to change what is released.
set -eu
cd "$(dirname "$0")"
cat Sources/Render/*.swift Resources/tracer.metal Resources/textures/* | shasum > build/plates/sources.sha
# Owner names are left out: the archive is public.
tar --uid 0 --gid 0 --uname root --gname wheel -cf build/plates.tar -C build plates
shasum -a 256 build/plates.tar > plates.sha256
gh release view plates >/dev/null 2>&1 ||
    gh release create plates --prerelease --title "Scene plates" --notes "Rendered scenes used to build releases."
gh release upload plates build/plates.tar --clobber
