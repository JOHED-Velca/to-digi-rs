#!/usr/bin/env bash
set -euo pipefail

repository=ghcr.io/johed-velca/to-digi-rs
docker_bin="${DOCKER_BIN:-docker}"
release_pattern='^v?[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$'

usage() {
    cat <<'HELP'
Usage: ./to-digi.sh update [VERSION]
Pull the latest stable importer image or an explicitly selected release.
Refresh generated deployment files and remove older local importer release tags.
Run the update when no importer jobs are active.
HELP
}

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

case "${1:---help}" in
    --help|-h) usage; exit 0 ;;
    update) [[ $# -le 2 ]] || fail "Expected update [VERSION]." ;;
    *) usage >&2; exit 2 ;;
esac

tag="${2:-latest}"
if [[ "$tag" != latest && ! "$tag" =~ $release_pattern ]]; then
    fail "Use a published release version, for example 0.10.0-alpha.7."
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
[[ -x ./to-digi && ! -L ./to-digi ]] || fail "Run from an initialized deployment with a regular to-digi launcher."
command -v flock >/dev/null || fail "Install flock before updating."
exec 9> .to-digi-update.lock
flock -n 9 || fail "Another update is already running."

image="$repository:$tag"
"$docker_bin" pull "$image" || fail "Could not pull $image. Check the release tag and GHCR login."
image_id="$("$docker_bin" image inspect --format '{{.Id}}' "$image")"
"$docker_bin" run --rm --network none \
    --user "$(id -u):$(id -g)" \
    --mount "type=bind,src=$PWD,dst=/work" --workdir /work \
    "$image_id" init --refresh-generated-files

pinned_image="$(sed -n 's/^DEFAULT_IMAGE="\([^"]*\)"$/\1/p' ./to-digi)"
[[ "$pinned_image" == "$repository:"* ]] || fail "Could not verify the refreshed launcher. Check the init output and launcher backup."
if ! "$docker_bin" image inspect "$pinned_image" >/dev/null 2>&1; then
    "$docker_bin" pull "$pinned_image" || fail "Pull the launcher's pinned image $pinned_image before importing."
fi
pinned_id="$("$docker_bin" image inspect --format '{{.Id}}' "$pinned_image")"
[[ "$pinned_id" == "$image_id" ]] || fail "Launcher image differs from the update image. Check the launcher backup before importing."

# An explicit version can be a rollback, so clean images only on the stable channel.
if [[ "$tag" == latest ]]; then
    images="$("$docker_bin" image ls --no-trunc --format '{{.Repository}} {{.Tag}} {{.ID}}' "$repository")"
    cleanup_failed=0
    while read -r repo old_tag old_id; do
        if [[ "$repo" == "$repository" && "$old_tag" =~ $release_pattern && "$old_id" != "$image_id" ]]; then
            "$docker_bin" image rm "$repo:$old_tag" || cleanup_failed=1
        fi
    done <<< "$images"
    [[ "$cleanup_failed" == 0 ]] || fail "Updated to $pinned_image, but Docker could not remove some older tags. Check whether they are in use."
fi

printf 'Updated importer to %s\n' "$pinned_image"
