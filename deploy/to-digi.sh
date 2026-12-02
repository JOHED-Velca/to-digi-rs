#!/usr/bin/env bash
set -euo pipefail

repository=ghcr.io/johed-velca/to-digi-rs
docker_bin="${DOCKER_BIN:-docker}"
release_pattern='^v?[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$'

usage() {
    cat <<'HELP'
Usage: ./to-digi.sh update [VERSION]
       ./to-digi.sh cleanup_images
Pull the latest published importer image, including prereleases, or select a version.
Clean old local importer release tags automatically after a versionless update,
or manually with cleanup_images. Run these commands when the importer is idle.
HELP
}

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

case "${1:---help}" in
    --help|-h) usage; exit 0 ;;
    update) [[ $# -le 2 ]] || fail "Expected update [VERSION]." ;;
    cleanup_images) [[ $# -eq 1 ]] || fail "Expected cleanup_images." ;;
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
flock -n 9 || fail "Another maintenance command is already running."

cleanup_images() {
    local keep_id="$1" images repo old_tag old_id cleanup_failed=0
    images="$("$docker_bin" image ls --no-trunc --format '{{.Repository}} {{.Tag}} {{.ID}}' "$repository")"
    while read -r repo old_tag old_id; do
        if [[ "$repo" == "$repository" && "$old_tag" =~ $release_pattern && "$old_id" != "$keep_id" ]]; then
            "$docker_bin" image rm "$repo:$old_tag" || cleanup_failed=1
        fi
    done <<< "$images"
    [[ "$cleanup_failed" == 0 ]] || fail "Docker could not remove some older importer tags. Check whether they are in use."
}

launcher_image() {
    local pinned
    pinned="$(sed -n 's/^DEFAULT_IMAGE="\([^"]*\)"$/\1/p' ./to-digi)"
    [[ "$pinned" == "$repository:"* ]] || fail "Could not read the launcher's pinned importer image."
    printf '%s\n' "$pinned"
}

if [[ "${1:-}" == cleanup_images ]]; then
    pinned_image="$(launcher_image)"
    [[ -z "${TO_DIGI_RS_IMAGE:-}" || "$TO_DIGI_RS_IMAGE" == "$pinned_image" ]] ||
        fail "Clear the TO_DIGI_RS_IMAGE override before cleaning installed importer images."
    pinned_id="$("$docker_bin" image inspect --format '{{.Id}}' "$pinned_image")" ||
        fail "The installed image $pinned_image is missing locally. Pull it before cleanup."
    cleanup_images "$pinned_id"
    printf 'Kept installed importer image %s\n' "$pinned_image"
    exit 0
fi

[[ -z "${TO_DIGI_RS_IMAGE:-}" ]] || fail "Clear the TO_DIGI_RS_IMAGE override before updating."
image="$repository:$tag"
"$docker_bin" pull "$image" || fail "Could not pull $image. Check the release tag and GHCR login."
image_id="$("$docker_bin" image inspect --format '{{.Id}}' "$image")"
"$docker_bin" run --rm --network none \
    --user "$(id -u):$(id -g)" \
    --mount "type=bind,src=$PWD,dst=/work" --workdir /work \
    "$image_id" init --refresh-generated-files

pinned_image="$(launcher_image)"
if ! "$docker_bin" image inspect "$pinned_image" >/dev/null 2>&1; then
    "$docker_bin" pull "$pinned_image" || fail "Pull the launcher's pinned image $pinned_image before importing."
fi
pinned_id="$("$docker_bin" image inspect --format '{{.Id}}' "$pinned_image")"
[[ "$pinned_id" == "$image_id" ]] || fail "Launcher image differs from the update image. Check the launcher backup before importing."

printf 'Updated importer to %s\n' "$pinned_image"
if [[ "$tag" == latest ]]; then
    cleanup_images "$image_id"
fi
