#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"

cleanup() {
    rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

assert_contains() {
    local file="$1"
    local text="$2"
    grep -Fq -- "$text" "$file" || fail "expected '$text' in $file"
}

assert_not_contains() {
    local file="$1"
    local text="$2"
    ! grep -Fq -- "$text" "$file" || fail "did not expect '$text' in $file"
}

make_fake_docker() {
    local path="$1"
    cat >"$path" <<'FAKE'
#!/usr/bin/env bash
set -u

log="${FAKE_DOCKER_LOG:?}"
printf 'ARGS:%s\n' "$*" >>"$log"

if [ "$#" -eq 1 ] && [ "$1" = "--version" ]; then
    printf 'Docker version fake\n'
    exit 0
fi

if [ "$#" -eq 1 ] && [ "$1" = "info" ]; then
    exit "${FAKE_DOCKER_INFO_EXIT:-0}"
fi

if [ "$#" -ge 2 ] && [ "$1" = "image" ] && [ "$2" = "inspect" ]; then
    exit "${FAKE_DOCKER_IMAGE_INSPECT_EXIT:-0}"
fi

if [ "$#" -ge 1 ] && [ "$1" = "pull" ]; then
    printf 'pulled %s\n' "${2:-}" >>"$log"
    exit "${FAKE_DOCKER_PULL_EXIT:-0}"
fi

if [ "$#" -ge 1 ] && [ "$1" = "run" ]; then
    printf 'TO_DIGI_RS_IMAGE=%s\n' "${TO_DIGI_RS_IMAGE:-}" >>"$log"
    printf 'TO_DIGI_RS_IMPORT_MANIFEST_PATH=%s\n' "${TO_DIGI_RS_IMPORT_MANIFEST_PATH:-}" >>"$log"
    printf 'SECRET_VISIBLE=%s\n' "${TO_DIGI_RS_CLIENT_SECRET:-}" >>"$log"
    joined=" $* "
    case "$joined" in
        *" --help "*|*" -h "*)
            printf 'help-ok\n'
            exit 0
            ;;
        *" import --plu 721 --test "*)
            printf 'error: the argument --plu cannot be used with --test\n' >&2
            exit 2
            ;;
        *" import --fake-startup-failure "*)
            printf 'startup failed before logs\n' >&2
            exit 2
            ;;
    esac
    printf 'run-ok\n' >logs.txt
    if [ -n "${TO_DIGI_RS_IMPORT_MANIFEST_PATH:-}" ]; then
        manifest_path="${TO_DIGI_RS_IMPORT_MANIFEST_PATH#/work/}"
        mkdir -p "$(dirname "$manifest_path")"
        printf '{"schema_version":2,"run_status":"success"}\n' >"$manifest_path"
    fi
    case "$joined" in
        *" analyze "*)
            printf 'analysis-ok\n' >analysis-report.txt
            printf '{"schema_version":1}\n' >analysis-report.json
            ;;
        *" doctor --inside-container "*)
            printf 'Selected image: %s\n' "${TO_DIGI_RS_IMAGE:-}"
            ;;
        *" discover "*)
            printf 'discovery-ok\n' >discovery-report.txt
            printf '{"schema_version":1}\n' >discovery-report.json
            ;;
        *" diagnose "*)
            printf 'diagnostics-ok\n' >diagnostics-report.txt
            printf '{"schema_version":1}\n' >diagnostics-report.json
            ;;
        *" dry-run "*|*" --dry-run "*)
            printf 'dry-run-ok\n' >dry-run-report.txt
            printf '{"schema_version":1,"summary":{"api_write_requests":0}}\n' >dry-run-manifest.json
            ;;
        *" verify "*)
            printf 'verify-ok\n' >verify-report.txt
            printf '{"schema_version":1,"readiness":"READY"}\n' >verify-report.json
            ;;
        *" map-audit "*)
            printf 'mapping-ok\n' >mapping-report.txt
            printf '{"schema_version":1}\n' >mapping-report.json
            ;;
        *" profile suggest "*)
            mkdir -p profiles
            printf 'profile_version = 1\nprofile_name = "bigway"\n' >profiles/bigway.draft.toml
            printf 'recommendations-ok\n' >profile-recommendations.txt
            ;;
        *" sanitize "*)
            printf 'sanitize-ok\n' >sanitization-report.txt
            printf '{"schema_version":1}\n' >sanitization-report.json
            printf 'profile_version = 1\nprofile_name = "test"\n' >sanitization-profile.snapshot.toml
            ;;
        *" resume "*|*" --resume "*)
            resume_path=""
            previous=""
            for arg in "$@"; do
                if [ "$previous" = "--resume" ] || [ "$previous" = "resume" ]; then
                    resume_path="$arg"
                    previous=""
                    continue
                fi
                case "$arg" in
                    --resume=*) resume_path="${arg#--resume=}" ;;
                    --resume|resume) previous="$arg" ;;
                esac
            done
            if [ -n "$resume_path" ]; then
                host_resume_path="${resume_path#/work/}"
                printf '{"schema_version":2,"run_status":"success"}\n' >"$host_resume_path"
            fi
            ;;
    esac
    mkdir -p payload-previews
    printf '{"pluno":1}\n' >payload-previews/plu-1.json
    exit "${FAKE_IMPORT_EXIT:-0}"
fi

exit 0
FAKE
    chmod +x "$path"
}

copy_deploy() {
    local dir="$1"
    mkdir -p "$dir/profiles" "$dir/output"
    mkdir -p "$TEST_ROOT/home/digi"
    cp "$ROOT_DIR/deploy/to-digi" "$dir/to-digi"
    cp "$ROOT_DIR/deploy/import.sh" "$dir/import.sh"
    cp "$ROOT_DIR/deploy/run.sh" "$dir/run.sh"
    cp "$ROOT_DIR/deploy/compose.yaml" "$dir/compose.yaml"
    cp "$ROOT_DIR/deploy/config.example.toml" "$dir/config.toml"
    cp "$ROOT_DIR/profiles/example.toml" "$dir/profiles/example.toml"
    cp "$ROOT_DIR/profiles/bigway.toml" "$dir/profiles/bigway.toml"
    cp "$ROOT_DIR/profiles/starsky.toml" "$dir/profiles/starsky.toml"
    printf 'deployment-dir-mdb-should-not-be-used\n' >"$dir/plu.mdb"
    printf 'canonical-mdb\n' >"$TEST_ROOT/home/digi/plu.mdb"
    chmod +x "$dir/to-digi" "$dir/import.sh" "$dir/run.sh"
}

run_with_fake_docker() {
    local deploy_dir="$1"
    local output_file="$2"
    shift 2
    local fake_dir="$TEST_ROOT/fake-bin"
    mkdir -p "$fake_dir"
    make_fake_docker "$fake_dir/docker"
    FAKE_DOCKER_LOG="$TEST_ROOT/fake-docker.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" \
    "$deploy_dir/to-digi" "$@" >"$output_file" 2>&1
}

test_launcher_archives_output_and_preserves_exit_code() {
    local deploy_dir="$TEST_ROOT/deploy with spaces"
    local output="$TEST_ROOT/output-import.txt"
    local fake_dir="$TEST_ROOT/fake-bin"
    local log="$TEST_ROOT/fake-docker.log"
    copy_deploy "$deploy_dir"
    mkdir -p "$fake_dir"
    make_fake_docker "$fake_dir/docker"
    set +e
    FAKE_DOCKER_LOG="$log" FAKE_IMPORT_EXIT=7 TO_DIGI_RS_IMAGE=to-digi-rs:0.9.0 \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" PATH="$fake_dir:$PATH" \
    "$deploy_dir/to-digi" import --limit 1 >"$output" 2>&1
    local code=$?
    set -e
    [ "$code" -eq 7 ] || fail "launcher did not preserve importer exit code: $code"
    assert_contains "$output" "Using image: to-digi-rs:0.9.0"
    assert_contains "$output" "Importer exit code: 7"
    assert_contains "$log" "run --rm"
    assert_contains "$log" "--mount type=bind,src=$deploy_dir,dst=/work"
    assert_contains "$log" "--mount type=bind,src=$TEST_ROOT/home/digi/plu.mdb,dst=/work/plu.mdb,readonly"
    assert_contains "$log" "import --limit 1"
    [ -f "$deploy_dir"/output/run-*-import/logs.txt ] || fail "logs.txt was not archived"
    [ -f "$deploy_dir"/output/run-*-import/import-results.json ] || fail "manifest was not archived"
}

test_help_version_and_pull_do_not_require_config_or_plu() {
    local deploy_dir="$TEST_ROOT/deploy-help"
    local output="$TEST_ROOT/output-help.txt"
    copy_deploy "$deploy_dir"
    rm "$deploy_dir/config.toml" "$deploy_dir/plu.mdb"

    run_with_fake_docker "$deploy_dir" "$output" version
    assert_contains "$TEST_ROOT/fake-docker.log" "ghcr.io/johed-velca/to-digi-rs:0.9.0 version"

    run_with_fake_docker "$deploy_dir" "$output" pull
    assert_contains "$TEST_ROOT/fake-docker.log" "ARGS:pull ghcr.io/johed-velca/to-digi-rs:0.9.0"
}

test_subcommand_help_does_not_warn_about_missing_logs() {
    local deploy_dir="$TEST_ROOT/deploy-subcommand-help"
    local output="$TEST_ROOT/output-subcommand-help.txt"
    copy_deploy "$deploy_dir"
    rm "$deploy_dir/config.toml" "$deploy_dir/plu.mdb"

    run_with_fake_docker "$deploy_dir" "$output" diagnose --help

    assert_contains "$TEST_ROOT/fake-docker.log" "diagnose --help"
    assert_not_contains "$output" "WARNING: Importer did not create logs.txt."
    assert_contains "$output" "Log file:"
    assert_contains "$output" "<not created>"
}

test_missing_config_and_plu_fail_clearly() {
    local deploy_dir="$TEST_ROOT/deploy-missing"
    local output="$TEST_ROOT/output-missing.txt"
    copy_deploy "$deploy_dir"
    rm "$deploy_dir/config.toml"
    set +e
    run_with_fake_docker "$deploy_dir" "$output" import
    local code=$?
    set -e
    [ "$code" -eq 2 ] || fail "missing config exit code was $code"
    assert_contains "$output" "Missing required configuration file"

    copy_deploy "$deploy_dir"
    rm "$TEST_ROOT/home/digi/plu.mdb"
    set +e
    run_with_fake_docker "$deploy_dir" "$output" analyze
    code=$?
    set -e
    [ "$code" -eq 2 ] || fail "missing plu exit code was $code"
    assert_contains "$output" "Missing required source database"
    assert_contains "$output" "~/digi/plu.mdb"
}

test_profile_and_resume_paths_are_translated() {
    local deploy_dir="$TEST_ROOT/deploy-paths"
    local output="$TEST_ROOT/output-paths.txt"
    copy_deploy "$deploy_dir"
    run_with_fake_docker "$deploy_dir" "$output" analyze --sanitize-profile profiles/starsky.toml
    assert_contains "$TEST_ROOT/fake-docker.log" "analyze --sanitize-profile /work/profiles/starsky.toml"

    mkdir -p "$deploy_dir/output/old"
    printf '{"schema_version":2,"run_status":"incomplete"}\n' >"$deploy_dir/output/old/import-results.json"
    run_with_fake_docker "$deploy_dir" "$output" resume output/old/import-results.json --retry-failed
    assert_contains "$TEST_ROOT/fake-docker.log" "resume /work/output/old/import-results.json --retry-failed"
    [ -f "$deploy_dir"/output/run-*-resume/import-results.snapshot.json ] || fail "resume snapshot was not archived"
}

test_offline_diagnostics_archive_reports_without_config() {
    local deploy_dir="$TEST_ROOT/deploy-diagnostics"
    local output="$TEST_ROOT/output-diagnostics.txt"
    copy_deploy "$deploy_dir"
    rm "$deploy_dir/config.toml"

    run_with_fake_docker "$deploy_dir" "$output" discover
    assert_contains "$TEST_ROOT/fake-docker.log" "discover"
    [ -f "$deploy_dir"/output/run-*-discover/discovery-report.txt ] || fail "discovery report was not archived"
    [ -f "$deploy_dir"/output/run-*-discover/discovery-report.json ] || fail "discovery JSON was not archived"

    run_with_fake_docker "$deploy_dir" "$output" diagnose --invalid-only
    assert_contains "$TEST_ROOT/fake-docker.log" "diagnose --invalid-only"
    [ -f "$deploy_dir"/output/run-*-diagnose/diagnostics-report.txt ] || fail "diagnostics report was not archived"
    [ -f "$deploy_dir"/output/run-*-diagnose/diagnostics-report.json ] || fail "diagnostics JSON was not archived"

    run_with_fake_docker "$deploy_dir" "$output" dry-run
    assert_contains "$TEST_ROOT/fake-docker.log" "dry-run"
    [ -f "$deploy_dir"/output/run-*-dry-run/dry-run-report.txt ] || fail "dry-run report was not archived"
    [ -f "$deploy_dir"/output/run-*-dry-run/dry-run-manifest.json ] || fail "dry-run manifest was not archived"

    run_with_fake_docker "$deploy_dir" "$output" map-audit --sample 2 --plu 1
    assert_contains "$TEST_ROOT/fake-docker.log" "map-audit --sample 2 --plu 1"
    [ -f "$deploy_dir"/output/run-*-map-audit/mapping-report.txt ] || fail "mapping report was not archived"
    [ -f "$deploy_dir"/output/run-*-map-audit/mapping-report.json ] || fail "mapping JSON was not archived"

    run_with_fake_docker "$deploy_dir" "$output" profile suggest --name bigway
    assert_contains "$TEST_ROOT/fake-docker.log" "profile suggest --name bigway"
    [ -f "$deploy_dir"/profiles/bigway.draft.toml ] || fail "profile draft was not left in profiles/"
    [ -f "$deploy_dir"/output/run-*-profile/profile-recommendations.txt ] || fail "profile recommendations were not archived"
}

test_doctor_checks_image_and_never_imports_data() {
    local deploy_dir="$TEST_ROOT/deploy-doctor"
    local output="$TEST_ROOT/output-doctor.txt"
    local doctor_log="$TEST_ROOT/fake-doctor.log"
    copy_deploy "$deploy_dir"
    local fake_dir="$TEST_ROOT/fake-bin"
    mkdir -p "$fake_dir"
    make_fake_docker "$fake_dir/docker"
    FAKE_DOCKER_LOG="$doctor_log" TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" doctor >"$output" 2>&1
    assert_contains "$doctor_log" "image inspect ghcr.io/johed-velca/to-digi-rs:0.9.0"
    assert_contains "$doctor_log" "doctor --inside-container"
    assert_contains "$output" "Selected image: ghcr.io/johed-velca/to-digi-rs:0.9.0"
    assert_not_contains "$doctor_log" "import --limit"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-doctor-selected.log" TO_DIGI_RS_IMAGE=to-digi-rs:dev-selected \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" PATH="$fake_dir:$PATH" \
    "$deploy_dir/to-digi" doctor >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-doctor-selected.log" "image inspect to-digi-rs:dev-selected"
    assert_contains "$TEST_ROOT/fake-doctor-selected.log" "TO_DIGI_RS_IMAGE=to-digi-rs:dev-selected"
    assert_contains "$output" "Using image: to-digi-rs:dev-selected"
    assert_contains "$output" "Selected image: to-digi-rs:dev-selected"

    set +e
    FAKE_DOCKER_LOG="$TEST_ROOT/fake-doctor-image.log" FAKE_DOCKER_IMAGE_INSPECT_EXIT=1 \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" PATH="$TEST_ROOT/fake-bin:$PATH" \
    "$deploy_dir/to-digi" doctor >"$output" 2>&1
    local code=$?
    set -e
    [ "$code" -eq 2 ] || fail "missing image exit code was $code"
    assert_contains "$output" "Selected Docker image is not available locally"
}

test_wrappers_forward_to_to_digi() {
    local deploy_dir="$TEST_ROOT/deploy-wrappers"
    local output="$TEST_ROOT/output-wrapper.txt"
    copy_deploy "$deploy_dir"
    FAKE_DOCKER_LOG="$TEST_ROOT/fake-docker.log" TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$TEST_ROOT/fake-bin:$PATH" "$deploy_dir/import.sh" analyze >"$output" 2>&1
    assert_contains "$output" "NOTICE: import.sh is a compatibility wrapper"
    assert_contains "$TEST_ROOT/fake-docker.log" "analyze"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-docker.log" TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$TEST_ROOT/fake-bin:$PATH" "$deploy_dir/run.sh" version >"$output" 2>&1
    assert_contains "$output" "NOTICE: run.sh is a compatibility wrapper"
}

test_cli_parse_error_without_log_is_not_warned_as_missing_log() {
    local deploy_dir="$TEST_ROOT/deploy-parse-error"
    local output="$TEST_ROOT/output-parse-error.txt"
    copy_deploy "$deploy_dir"

    set +e
    FAKE_DOCKER_LOG="$TEST_ROOT/fake-parse-error.log" TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$TEST_ROOT/fake-bin:$PATH" "$deploy_dir/to-digi" import --plu 721 --test >"$output" 2>&1
    local code=$?
    set -e

    [ "$code" -eq 2 ] || fail "parse error exit code was $code"
    assert_contains "$output" "argument --plu"
    assert_not_contains "$output" "Importer did not create logs.txt"
}

test_non_usage_exit_without_log_still_warns_as_missing_log() {
    local deploy_dir="$TEST_ROOT/deploy-missing-log"
    local output="$TEST_ROOT/output-missing-log.txt"
    copy_deploy "$deploy_dir"

    set +e
    FAKE_DOCKER_LOG="$TEST_ROOT/fake-missing-log.log" TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$TEST_ROOT/fake-bin:$PATH" "$deploy_dir/to-digi" import --fake-startup-failure >"$output" 2>&1
    local code=$?
    set -e

    [ "$code" -eq 2 ] || fail "startup failure exit code was $code"
    assert_contains "$output" "startup failed before logs"
    assert_contains "$output" "Importer did not create logs.txt"
}

test_launcher_allocates_tty_only_for_interactive_stdout() {
    local deploy_dir="$TEST_ROOT/deploy-tty"
    local output="$TEST_ROOT/output-tty.txt"
    local fake_dir="$TEST_ROOT/fake-bin"
    copy_deploy "$deploy_dir"
    mkdir -p "$fake_dir"
    make_fake_docker "$fake_dir/docker"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-tty-interactive.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDIN_TTY=1 TO_DIGI_RS_TEST_STDOUT_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" import --test >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-tty-interactive.log" "--interactive"
    assert_contains "$TEST_ROOT/fake-tty-interactive.log" "--tty"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-tty-redirected.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" import --test </dev/null >"$output" 2>&1
    assert_not_contains "$TEST_ROOT/fake-tty-redirected.log" "--interactive"
    assert_not_contains "$TEST_ROOT/fake-tty-redirected.log" "--tty"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-tty-piped.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDIN_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" import --test | cat >"$output"
    assert_contains "$TEST_ROOT/fake-tty-piped.log" "--interactive"
    assert_not_contains "$TEST_ROOT/fake-tty-piped.log" "--tty"
}

test_launcher_allocates_interactive_stdin_independently() {
    local deploy_dir="$TEST_ROOT/deploy-stdin"
    local output="$TEST_ROOT/output-stdin.txt"
    local fake_dir="$TEST_ROOT/fake-bin"
    copy_deploy "$deploy_dir"
    mkdir -p "$fake_dir"
    make_fake_docker "$fake_dir/docker"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-stdin-interactive.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDIN_TTY=1 TO_DIGI_RS_TEST_STDOUT_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" confirm all --profile bigway >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-stdin-interactive.log" "--interactive"
    assert_contains "$TEST_ROOT/fake-stdin-interactive.log" "--tty"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-stdin-yes.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" confirm all --profile bigway --yes \
        </dev/null >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-stdin-yes.log" "confirm all --profile bigway --yes"
    assert_not_contains "$TEST_ROOT/fake-stdin-yes.log" "--interactive"
    assert_not_contains "$TEST_ROOT/fake-stdin-yes.log" "--tty"

    printf 'test-secret' | FAKE_DOCKER_LOG="$TEST_ROOT/fake-stdin-secret.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDOUT_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" import --config-ip 192.168.0.150 --config-secret-stdin \
        >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-stdin-secret.log" "--interactive"
    assert_not_contains "$TEST_ROOT/fake-stdin-secret.log" "--tty"
    assert_contains "$TEST_ROOT/fake-stdin-secret.log" "import --config-ip 192.168.0.150 --config-secret-stdin"

    printf 'test-secret' | FAKE_DOCKER_LOG="$TEST_ROOT/fake-stdin-secret-underscore.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDOUT_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" import --config_ip 192.168.0.150 --config_secret_stdin \
        >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-stdin-secret-underscore.log" "--interactive"
    assert_not_contains "$TEST_ROOT/fake-stdin-secret-underscore.log" "--tty"
    assert_contains "$TEST_ROOT/fake-stdin-secret-underscore.log" "import --config_ip 192.168.0.150 --config_secret_stdin"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-stdin-secret-prompt.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDIN_TTY=1 TO_DIGI_RS_TEST_STDOUT_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" import --config_ip 192.168.0.150 --config_secret \
        >"$output" 2>&1
    assert_contains "$TEST_ROOT/fake-stdin-secret-prompt.log" "--interactive"
    assert_contains "$TEST_ROOT/fake-stdin-secret-prompt.log" "--tty"
    assert_contains "$TEST_ROOT/fake-stdin-secret-prompt.log" "import --config_ip 192.168.0.150 --config_secret"
}

test_package_archive_contains_expected_files_only() {
    local archive
    archive="$(TO_DIGI_RS_VERSION=0.9.0-rc.3 TO_DIGI_RS_PACKAGE_IMAGE=ghcr.io/johed-velca/to-digi-rs:0.9.0-rc.3 "$ROOT_DIR/scripts/package-deploy.sh")"
    [ -f "$archive" ] || fail "archive was not created"
    [ "$(basename "$archive")" = "to-digi-rs-deploy-v0.9.0-rc.3.tar.gz" ] || fail "unexpected archive name: $archive"
    local listing="$TEST_ROOT/archive-list.txt"
    tar -tzf "$archive" | sort >"$listing"

    assert_contains "$listing" "to-digi-rs-deploy/to-digi"
    assert_contains "$listing" "to-digi-rs-deploy/to-digi.sh"
    assert_contains "$listing" "to-digi-rs-deploy/import.sh"
    assert_contains "$listing" "to-digi-rs-deploy/run.sh"
    assert_contains "$listing" "to-digi-rs-deploy/compose.yaml"
    assert_contains "$listing" "to-digi-rs-deploy/config.example.toml"
    assert_contains "$listing" "to-digi-rs-deploy/profiles/bigway.toml"
    assert_contains "$listing" "to-digi-rs-deploy/profiles/starsky.toml"
    assert_contains "$listing" "to-digi-rs-deploy/output/"
    assert_not_contains "$listing" "to-digi-rs-deploy/config.toml"
    assert_not_contains "$listing" "to-digi-rs-deploy/plu.mdb"
    assert_not_contains "$listing" "payload-previews"
    assert_not_contains "$listing" "import-results.json"

    local extract_dir="$TEST_ROOT/archive-extract"
    mkdir -p "$extract_dir"
    tar -xzf "$archive" -C "$extract_dir"
    assert_contains "$extract_dir/to-digi-rs-deploy/to-digi" "DEFAULT_IMAGE=\"ghcr.io/johed-velca/to-digi-rs:0.9.0-rc.3\""
    assert_contains "$extract_dir/to-digi-rs-deploy/compose.yaml" "image: \${TO_DIGI_RS_IMAGE:-ghcr.io/johed-velca/to-digi-rs:0.9.0-rc.3}"
    assert_contains "$extract_dir/to-digi-rs-deploy/README.md" "IMAGE=\"ghcr.io/johed-velca/to-digi-rs:0.9.0-rc.3\""
    assert_not_contains "$extract_dir/to-digi-rs-deploy/README.md" "0.9.0-rc.1"
    [ ! -f "$extract_dir/to-digi-rs-deploy/config.toml" ] || fail "archive unexpectedly contains config.toml"
    [ ! -f "$extract_dir/to-digi-rs-deploy/plu.mdb" ] || fail "archive unexpectedly contains plu.mdb"

    local alpha_version="0.10.0-alpha.999"
    local alpha_image="ghcr.io/johed-velca/to-digi-rs:$alpha_version"
    local alpha_archive
    alpha_archive="$(TO_DIGI_RS_VERSION="$alpha_version" TO_DIGI_RS_PACKAGE_IMAGE="$alpha_image" "$ROOT_DIR/scripts/package-deploy.sh")"
    [ -f "$alpha_archive" ] || fail "alpha archive was not created"
    [ "$(basename "$alpha_archive")" = "to-digi-rs-deploy-v$alpha_version.tar.gz" ] || fail "unexpected alpha archive name: $alpha_archive"
    local alpha_extract_dir="$TEST_ROOT/alpha-archive-extract"
    mkdir -p "$alpha_extract_dir"
    tar -xzf "$alpha_archive" -C "$alpha_extract_dir"
    assert_contains "$alpha_extract_dir/to-digi-rs-deploy/to-digi" "DEFAULT_IMAGE=\"$alpha_image\""
    assert_contains "$alpha_extract_dir/to-digi-rs-deploy/compose.yaml" "image: \${TO_DIGI_RS_IMAGE:-$alpha_image}"
    assert_contains "$alpha_extract_dir/to-digi-rs-deploy/README.md" "IMAGE=\"$alpha_image\""
    rm -f "$alpha_archive"
}

test_publish_workflow_supports_prereleases() {
    local workflow="$ROOT_DIR/.github/workflows/publish-container.yml"
    local version_regex='^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$'
    assert_contains "$workflow" "tags:"
    assert_contains "$workflow" "- \"v*\""
    assert_contains "$workflow" "$version_regex"
    assert_not_contains "$workflow" '^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$'
    assert_contains "$workflow" "TO_DIGI_RS_RELEASE_IMAGE=\${{ needs.release-metadata.outputs.image }}"
    assert_contains "$workflow" "Verify README release image"
    assert_contains "$workflow" "README step 3 must contain"
    assert_contains "$workflow" "platforms: linux/amd64"
    assert_contains "$workflow" "to-digi-rs-deploy-\${{ needs.release-metadata.outputs.tag }}.tar.gz"
    assert_not_contains "$workflow" "to-digi-rs-deploy-v0.8.0"
    assert_contains "$workflow" '${{ env.IMAGE_NAME }}:latest'

    local version
    for version in 0.10.0 0.10.0-alpha.1 0.10.0-alpha.25 0.10.0-beta.1 0.10.0-rc.1; do
        [[ "$version" =~ $version_regex ]] || fail "expected workflow regex to accept $version"
    done
    for version in 0.10 0.10.0-alpha 0.10.0-alpha.foo 0.10.0-preview.1 v0.10.0; do
        ! [[ "$version" =~ $version_regex ]] || fail "expected workflow regex to reject $version"
    done
}

test_updater_cleans_only_old_importer_releases_after_refresh() {
    local deploy_dir="$TEST_ROOT/deploy-update"
    local fake="$TEST_ROOT/docker-update"
    local log="$TEST_ROOT/update.log"
    copy_deploy "$deploy_dir"
    cp "$ROOT_DIR/deploy/to-digi.sh" "$deploy_dir/"
    cat >"$fake" <<'DOCKER'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UPDATE_LOG"
repo=ghcr.io/johed-velca/to-digi-rs
case "$1 $2" in
    "pull $repo:latest") ;;
    "image inspect") printf 'sha256:new\n' ;;
    "run --rm")
        [[ "${FAIL_INIT:-0}" != 1 ]] || exit 1
        sed -i 's/:0.9.0"/:0.10.0"/' ./to-digi
        ;;
    "image ls")
        printf '%s\n' "$repo 0.10.0 sha256:new" "$repo v0.10.0 sha256:new" \
            "$repo 0.9.0 sha256:old" "unrelated/app 0.9.0 sha256:other"
        ;;
    "image rm") [[ "$3" == "$repo:0.9.0" ]] ;;
    *) exit 1 ;;
esac
DOCKER
    chmod +x "$fake"
    if UPDATE_LOG="$log" DOCKER_BIN="$fake" FAIL_INIT=1 "$deploy_dir/to-digi.sh" update; then
        fail "update accepted a failed refresh"
    fi
    assert_not_contains "$log" "image rm"
    UPDATE_LOG="$log" DOCKER_BIN="$fake" "$deploy_dir/to-digi.sh" update
    assert_contains "$log" "image rm ghcr.io/johed-velca/to-digi-rs:0.9.0"
    assert_not_contains "$log" "image rm ghcr.io/johed-velca/to-digi-rs:0.10.0"
    assert_not_contains "$log" "image rm unrelated"
    : >"$log"
    UPDATE_LOG="$log" DOCKER_BIN="$fake" "$deploy_dir/to-digi.sh" cleanup_images
    assert_contains "$log" "image rm ghcr.io/johed-velca/to-digi-rs:0.9.0"
    assert_not_contains "$log" "pull "
    assert_not_contains "$log" "run --rm"
    assert_not_contains "$log" "image rm unrelated"
}

test_launcher_does_not_print_secrets() {
    local deploy_dir="$TEST_ROOT/deploy-secrets"
    local output="$TEST_ROOT/output-secrets.txt"
    copy_deploy "$deploy_dir"
    TO_DIGI_RS_CLIENT_SECRET="super-secret-value" run_with_fake_docker "$deploy_dir" "$output" test-connection
    assert_not_contains "$output" "super-secret-value"
}

test_no_argument_tui_uses_tty_and_does_not_require_mdb() {
    local deploy_dir="$TEST_ROOT/deploy-tui"
    local output="$TEST_ROOT/output-tui.txt"
    local fake_dir="$TEST_ROOT/fake-bin"
    copy_deploy "$deploy_dir"
    mkdir -p "$fake_dir"
    make_fake_docker "$fake_dir/docker"
    rm "$TEST_ROOT/home/digi/plu.mdb"

    FAKE_DOCKER_LOG="$TEST_ROOT/fake-tui.log" \
    TO_DIGI_RS_ALLOW_NON_LINUX_FOR_TESTS=1 TO_DIGI_RS_TEST_STDIN_TTY=1 TO_DIGI_RS_TEST_STDOUT_TTY=1 \
    TO_DIGI_RS_TEST_HOME="$TEST_ROOT/home" \
    PATH="$fake_dir:$PATH" "$deploy_dir/to-digi" >"$output" 2>&1

    assert_contains "$TEST_ROOT/fake-tui.log" "--interactive"
    assert_contains "$TEST_ROOT/fake-tui.log" "--tty"
    assert_contains "$output" "Command: tui"
    assert_not_contains "$TEST_ROOT/fake-tui.log" "$deploy_dir/plu.mdb,dst=/work/plu.mdb"
    ! compgen -G "$deploy_dir/output/run-*-tui/.container-output.tmp" >/dev/null || fail "TUI stream was captured to .container-output.tmp"
}

test_launcher_archives_output_and_preserves_exit_code
test_help_version_and_pull_do_not_require_config_or_plu
test_subcommand_help_does_not_warn_about_missing_logs
test_missing_config_and_plu_fail_clearly
test_profile_and_resume_paths_are_translated
test_offline_diagnostics_archive_reports_without_config
test_doctor_checks_image_and_never_imports_data
test_wrappers_forward_to_to_digi
test_cli_parse_error_without_log_is_not_warned_as_missing_log
test_non_usage_exit_without_log_still_warns_as_missing_log
test_launcher_allocates_tty_only_for_interactive_stdout
test_launcher_allocates_interactive_stdin_independently
test_package_archive_contains_expected_files_only
test_publish_workflow_supports_prereleases
test_updater_cleans_only_old_importer_releases_after_refresh
test_launcher_does_not_print_secrets
test_no_argument_tui_uses_tty_and_does_not_require_mdb

printf 'deployment script tests passed\n'
