# Changelog

## v0.10.0 (unreleased)

- Added installation-wide barcode setup in the terminal UI, with rule inference from a working PLU example and dry-run previews
- Added Starsky-specific repair for legacy seven-digit PLU barcodes and logged the changes during dry runs
- Added a deployment updater that refreshes generated files and cleans old importer images after versionless updates
- Added a guided terminal UI that launches when `to-digi-rs` runs without a subcommand in an interactive terminal
- The guided UI import now shares the CLI import setup, so it applies the same no-valid-PLU stop, validation warning log, startup config validation, and per-record failure log lines
- Imports and resumes now end with a `NEEDS MANUAL CHECK IN DIGIWEB` list of PLUs that resume will not resend or re-poll, in `logs.txt`, the console, and the guided UI completion screen
- A missing `mdb-tables` or `mdb-export` binary is now reported as an mdbtools error with the install hint
- Removed the empty Advanced Tools menu from the guided UI
- Redesigned the guided flow with bounded analysis details, explicit error recovery, malformed-configuration checks, a technical DIGI wordmark, and a complete About/workflow screen
- CI now runs `cargo fmt --check`, `cargo clippy -D warnings`, and the tests on every push and pull request; packaging and publishing still run only for `v*` tags and manual dispatch
- Added tests for a crash during an in-flight submission, a manifest lock held by another process, and manifest write failures

## v0.9.0

- Added `to-digi-rs init` to generate a complete deployment directory from the Docker image
- Added the primary `./to-digi` launcher with direct `docker run` execution
- Kept `import.sh` and `run.sh` as compatibility wrappers
- Added `doctor`, `pull`, `resume`, and `version` command paths for deployment use
- Added built-in Starsky profile selection and deployment default profile support
- Added `analyze --raw` for explicit unsanitized analysis
- Added offline `discover` reports for raw customer MDB field quality, references, setup, and sanitization candidates
- Added offline `diagnose` reports for exact invalid/skipped PLUs, duplicate barcodes, and required label formats
- Expanded `diagnose --plu` so valid PLUs show local eligibility, Label Format, required references, barcode, ingredient, nutrition, and payload destination details
- Added offline `dry-run` command and `import --dry-run` alias with zero API writes and dry-run manifests
- Added offline `map-audit` reports for current source-to-DIGIweb payload mapping diagnostics
- Added `profile suggest --name NAME` to generate non-overwriting draft profiles and recommendations from deterministic findings
- Made `verify` fail closed when required departments, groups, or label formats cannot be confirmed through supported DIGIweb lookup endpoints
- Added explicit `[verification]` manual confirmations so `verify` can report `READY` or `READY_WITH_SKIPS` without inventing unsupported lookup results
- Added a shared reference-readiness gate that blocks import before any PLU write when required references are unverified
- Added `verify-report.txt/json` with manual/API/unverified reference status, stale confirmation warnings, skipped source records, and zero-write safety fields
- Improved duplicate barcode diagnostics so the first PLU remains canonical and later duplicates are skipped explicitly
- Added label-format prerequisite reporting to analysis and discovery output
- Confirmed source Label Format 0 defaults to effective Label Format 1 while preserving raw provenance in diagnostics
- Replaced ingredient/nutrition token-sniffing warnings with provenance-based mapping checks
- Split dry-run selected-execution counts from source-wide validation findings
- Added exact `--plu` selection for dry-run and import, including manifest selection metadata and selected payload previews
- Added a legacy `dry_run_inspect_only` conflict guard for live imports
- Added minimal generated configuration with documented defaults
- Added relative token URL resolution against `base_url`
- Added `TO_DIGI_RS_*` environment overrides and client-secret file support
- Improved visible console output for connection checks and command results
- Embedded deployment assets in the binary so init does not require a cloned repository
- Added release-image pinning for container `init`, RC package artifacts, and GHCR release-candidate publishing
- Updated deployment packaging and LF shell-script normalization

## v0.8.0

- Added profile-driven PLU sanitization
- Added offline sanitization analysis and reports
- Added safe fill-only rules for configured empty fields
- Added reusable customer TOML profiles
- Added Starsky sanitization profile
- Added sanitized analysis, readiness verification, and import
- Added sanitization profile identity to recovery manifests
- Added profile snapshots for resumable sanitized imports
- Added backward compatibility with v0.7.0 manifests
- Added automatic DIGIweb access-token refresh during import submission and status polling
- Added profile-driven Best Before normalization for DIGIweb selling-date terms
- Preserved the original MDB without modification

## v0.7.0

- Added persistent import-results.json manifests
- Added resumable imports
- Added crash-safe atomic manifest updates
- Added source and payload identity validation
- Added recovery of existing request-status polling
- Added explicit retry for confirmed failed requests
- Added protection against resending unknown submissions
- Added per-PLU attempt history
- Added manifest locking and consistency validation
- Added resume logs and final manifest snapshots

## v0.5.1

- Added a concise analysis summary directly to the terminal
- Added clear department and group prerequisite instructions
- Added source department and group names when available
- Added explicit handling for unavailable source names
- Renamed the deployment runner from run.sh to import.sh
- Retained run.sh as a backward-compatible wrapper
- Preserved detailed text and JSON analysis reports

## v0.5.0

- Expanded offline MDB prerequisite analysis
- Added structured department and group requirements
- Added barcode-format and price-category summaries
- Added source reference-table checks
- Added detailed PluIng matching statistics
- Added ingredient and nutrition availability summaries
- Added structured warning and blocking-error reporting
- Added machine-readable analysis-report.json
- Added installation recommendations
- Allowed analyze to run without DIGIweb credentials
- Reused analysis results in import-readiness verification

## v0.4.0

- Proper command-line interface with `analyze`, `import`, `test-connection`, and `verify`
- `import --limit N`, `import --test`, and `import --continue-on-error`
- Analysis-only report written to `analysis-report.txt`
- Command-specific deployment wrapper behavior and output directories
- Backward-compatible deprecated `[import]` config mapping when no command is supplied
- Deployment bundle, Compose defaults, and publish workflow updated for v0.4.0

## v0.3.0

- One-command importer execution
- Portable deployment directory
- Docker Compose-based runtime
- Automatic bind-mount and host-network handling
- Automatic UID/GID handling
- Timestamped output archiving
- GHCR release-image workflow
- Portable deployment bundle
- Offline image fallback

## v0.2.1

- Accurate status and skip reporting
- Improved batch summaries
- Concise polling logs
- Better backend error extraction
- Real payload-preview files
- Documentation and release polish

## v0.2.0

- First confirmed working full PLU import
- MDB extraction
- Ingredients and nutrition support
- DIGIweb authentication
- Department/group normalization
- Price and barcode mappings
- Asynchronous result polling
