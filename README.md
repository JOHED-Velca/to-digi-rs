# to-digi-rs

`to-digi-rs` is a Linux-compatible, one-shot PLU importer for DIGIweb. It reads the customer Access database, normalizes and validates PLUs, submits them through the DIGIweb Third-Party API, writes audit artifacts, and exits.

It is not a GUI, service, scheduler, folder watcher, staging database, or permanent sync loop.

## What's new in v0.10.0-alpha.10

- Configure an installation-wide PLU barcode rule from a working example in the terminal UI. Dry runs show the outgoing barcode and change count. See [Configure an installation's PLU barcode rule](#configure-an-installations-plu-barcode-rule).

## What's new in v0.10.0-alpha.9

- `./to-digi.sh update` follows the latest published importer image, including prereleases.
- `./to-digi.sh cleanup_images` removes old local importer release tags while keeping the image pinned by the installed launcher.

## What's new in v0.10.0-alpha.8

- The Starsky profile now adds the `02` prefix to legacy seven-digit barcodes derived from the PLU number. Dry-run logs show the old and new values so you can identify affected PLUs before importing. See [Starsky barcode correction](#starsky-barcode-correction).
- The deployment now includes `to-digi.sh`. It pulls the selected importer image, refreshes generated files, and verifies the launcher's image while preserving customer configuration and previous output. See [Update an existing device](#update-an-existing-device).

Download the [alpha.8 deployment bundle from GitHub Actions](https://github.com/JOHED-Velca/to-digi-rs/actions/runs/46928421332/artifacts/15632173572) or pull `ghcr.io/johed-velca/to-digi-rs:0.10.0-alpha.8`.

## Quick Start

Place the customer MDB on the host at:

```text
~/digi/plu.mdb
```

Then run the guided terminal workflow:

```bash
./to-digi
```

First-download TODOs:

1. Put the customer database at `~/digi/plu.mdb`.
2. Set the DIGIweb IP address.
3. Set the DIGIweb client secret.
4. Choose the customer profile when needed, such as `bigway` or `starsky`.
5. Confirm required departments, groups, and label formats in DIGIweb.
6. Follow the guided flow: analysis, diagnostics, reference confirmation, readiness verification, dry-run, one-PLU live test, error handling, full import, and result review.

## Install and Run on Another Device

The destination device needs a Linux shell and Docker. It does not need Git, Rust, or a copy of this repository. The commands below target Ubuntu or Debian; WSL 2 users may use Docker Desktop's WSL integration instead of installing `docker.io` inside WSL.

### 1. Install and start Docker

Run these commands as the normal user who will run imports:

```bash
sudo apt-get update
sudo apt-get install -y docker.io
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
```

Apply the new Docker group membership by signing out and back in, or run:

```bash
newgrp docker
```

Membership in the `docker` group grants root-equivalent control of the device. Only add trusted users; otherwise keep Docker restricted and use an administrator-managed deployment.

Confirm that the Docker daemon is reachable without `sudo`:

```bash
docker info
```

Do not initialize the deployment with `sudo`; doing so creates root-owned files that `./to-digi` may not be able to update.

### 2. Authenticate to GHCR if the image is private

Public images do not require login. If `docker pull` reports `denied`, create a GitHub personal access token with `read:packages`, then log in without placing the token in shell history:

```bash
export GHCR_USER="YOUR_GITHUB_USERNAME"
read -rsp "GHCR token: " GHCR_TOKEN; echo
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u "$GHCR_USER" --password-stdin
unset GHCR_TOKEN
```

### 3. Pull the release image

Use the release tag supplied for the customer. To test the current guided-UI prerelease:

```bash
export IMAGE="ghcr.io/johed-velca/to-digi-rs:0.10.0-alpha.10"
docker pull "$IMAGE"
```

### 4. Generate the local deployment files

Create an empty deployment directory, then run the image's `init` command. This generates `to-digi`, `config.toml`, profiles, compatibility scripts, and the output directory on the host:

```bash
mkdir -p "$HOME/digi/to-digi-rs-deploy"
cd "$HOME/digi/to-digi-rs-deploy"

docker run --rm \
  --user "$(id -u):$(id -g)" \
  --mount type=bind,src="$PWD",dst=/work \
  --workdir /work \
  "$IMAGE" \
  init
```

Confirm that the launcher exists and is executable:

```bash
test -x ./to-digi && echo "to-digi launcher is ready"
```

Pulling the image alone does not create `./to-digi`; the `init` command above is required on every new device or deployment directory.

### 5. Place the customer MDB in the required location

Copy the Access database to the exact lowercase path `~/digi/plu.mdb`. Replace `/path/to/customer/plu.mdb` with its real location:

```bash
mkdir -p "$HOME/digi"
install -m 600 /path/to/customer/plu.mdb "$HOME/digi/plu.mdb"
test -r "$HOME/digi/plu.mdb" && echo "MDB source is ready"
```

The source must be a regular file, not a symbolic link. It is mounted read-only inside the importer.

### 6. Launch the guided importer

Run the launcher from the deployment directory:

```bash
cd "$HOME/digi/to-digi-rs-deploy"
./to-digi
```

On first launch, use the guided screens to:

1. Check the deployment and `~/digi/plu.mdb`.
2. Enter the DIGIweb host and client secret.
3. Choose `Generic`, `Bigway`, or `Starsky` as appropriate.
4. Run analysis and diagnostics.
5. Confirm required departments, groups, and label formats in DIGIweb.
6. Run readiness verification and a dry run.
7. Complete a successful single-PLU live test before allowing a full import.
8. Review the completion result and files under `output/`.

### Update an existing device

Run these commands from the importer directory, where `to-digi` and `to-digi.sh` live, while the importer is idle. `digiweb.sh` manages the separate DIGIweb application.

```bash
./to-digi.sh update
./to-digi version
```

An existing alpha.8 updater can run this command as soon as the `latest` image is published. The update installs the new updater. If you do not have `to-digi.sh`, copy it from the deployment bundle into the importer directory and run `chmod +x ./to-digi.sh` first.

The updater backs up changed generated files and preserves `config.toml`, the MDB, and previous output. Updating the importer leaves live PLU data untouched. A versionless update removes old local importer release tags after verifying the new image. Use `./to-digi.sh update RELEASE_VERSION` to pin a version and skip automatic cleanup.

To clean old local importer images separately, run `./to-digi.sh cleanup_images`. It keeps the image pinned by the installed launcher and never forces Docker to remove an image. Docker may retain images in use. A rollback may require pulling an older image again.

The generated `to-digi` launcher mounts:

```text
host:      $HOME/digi/plu.mdb
container: /work/plu.mdb read-only
```

## Commands

Recommended:

```bash
./to-digi
```

Advanced CLI commands remain available:

```bash
./to-digi pull
./to-digi doctor [--pull]
./to-digi test-connection
./to-digi analyze [--raw] [--profile starsky|bigway]
./to-digi discover [--timings]
./to-digi diagnose [--invalid-only] [--plu PLU_NUMBER]
./to-digi map-audit [--sample N] [--plu PLU_NUMBER]
./to-digi profile suggest --name NAME
./to-digi sanitize [--profile starsky|bigway|profiles/custom.toml]
./to-digi dry-run [--limit N | --test | --plu PLU_NUMBER] [--profile starsky|bigway]
./to-digi verify [--profile starsky|bigway]
./to-digi confirm departments|groups|label-formats|all [--profile bigway]
./to-digi import [--limit N | --test | --plu PLU_NUMBER] [--profile starsky|bigway]
./to-digi import [--config-ip IP] [--config-secret | --config-secret-stdin]
./to-digi resume output/run-YYYYMMDD-HHMMSS-import/import-results.json [--retry-failed]
./to-digi version
```

## Configuration

Generated `config.toml` contains the customer settings. The fields most often changed first are:

```toml
[digiweb]
base_url = "https://CHANGE_ME"
client_secret = "CHANGE_ME"
store_number = 1
allow_invalid_certificates = true

[profiles]
default = ""
```

Use the guided UI or these safe setup commands:

```bash
./to-digi import --config-ip 192.168.0.150 --config-secret --test
```

For non-interactive setup:

```bash
printf '%s' "$DIGI_SECRET" |
./to-digi import --config-ip 192.168.0.150 --config-secret-stdin --test
```

Do not put real secrets directly in shell history.

### Destination store selection

`digiweb.store_number` remains compatible with existing configurations, but it is now a preference rather than an assumption that store 1 exists. Before any live single-PLU or bulk import, to-digi reads the active stores from DIGIweb's authenticated Registry API.

1. If exactly one active store exists, that store is selected automatically even when its number differs from `store_number`. The TUI and logs show the selected number and name.
2. If multiple active stores exist, the TUI requires an explicit choice. A valid configured `store_number` is highlighted, but it is not silently accepted. Non-interactive CLI imports use `store_number` only when it matches an active store; otherwise they stop and tell you to update the config or use the TUI.
3. If no active stores exist, or the store list cannot be read safely, the import stops before submitting a PLU.

The chosen store is applied to the dry-run payload, every PLU in the live operation, and the recovery manifest. Re-run readiness if DIGIweb store configuration changes before importing.

### Configure an installation's PLU barcode rule

Open **Configure Barcodes** from the terminal menu, or continue from **Customer Profile** in Guided Import. Choose **Enter Working Example**, then type the PLU number and its known working barcode separated by a space, for example `37 0200037`. The TUI proposes `02#####`, meaning the flag `02` followed by the PLU number padded to five digits. Use **Save Rule** to apply it to CLI and TUI imports for every store using this installation's `config.toml`.

This setup supports the importer's existing seven- and eight-digit PLU barcode formats. It changes PLU-derived barcodes of the matching width and keeps the existing mapping for unrelated item barcodes. The saved rule takes precedence over Starsky's built-in repair for the matching width. Choose **Use Profile Defaults** and confirm to clear it. The setup leaves barcode format and reference settings in place.

After saving, dry-run known PLUs from each applicable store. The TUI shows the first selected outgoing barcode and the total barcode changes found in the MDB. See the archived `logs.txt` for before-and-after values. Test a fresh label on each store before a bulk import. **Version / About** lists the host commands for importer updates and image cleanup.

### Starsky barcode correction

The Starsky profile converts legacy seven-digit, zero-padded PLU barcodes such as `0000037` and `0000497` to `0200037` and `0200497`. It preserves already-prefixed seven-digit values and applies the existing mapping to unrelated barcode patterns. The dry-run log lists changed outgoing barcodes from the MDB. Use each store's current export because the dry run reads the MDB and makes no live catalog queries.

1. Update the importer and take a DIGIweb backup before any live writes.
2. Put a current export for the first store at `~/digi/plu.mdb`. Keep both original store exports separately. The importer submits full PLU records, so stale data can overwrite changes made in DIGIweb.
3. Set the store number and run a dry run and readiness check. Replace `123` with the actual DIGIweb store number.

   ```bash
   export TO_DIGI_RS_STORE_NUMBER=123
   ./to-digi dry-run --profile starsky
   grep -F 'Starsky barcode change for PLU' output/latest/logs.txt
   ./to-digi verify --profile starsky
   ```

   Save the dry-run folder path printed by the command. Review the reported barcode changes and any skipped or duplicate records. Confirm the resolved store name and number in verification. The importer automatically selects a store if the credentials see only one, so stop if the resolved store differs from the intended one.
4. Test one affected PLU from that store's dry-run log. Here `37` is an example.

   ```bash
   ./to-digi import --profile starsky --plu 37
   ```

   Confirm the import succeeded and scan a fresh label at that store.
5. Use the same single-PLU command for the remaining affected records if you want to submit only those PLUs. If there are many changes and the entire current export is approved for reimport, run `./to-digi import --profile starsky` and review the manifest for skipped, failed, and unknown records. The bulk command submits all eligible PLUs in the export.
6. Replace `~/digi/plu.mdb` with the second store's export, set its store number, and repeat steps 3–5.

## Architecture

```text
launcher
-> Docker container
-> fixed /work/plu.mdb reader
-> source rows
-> normalized domain models
-> validation
-> DIGIweb payloads
-> authenticated API client
-> import manifest, reports, and logs
```

The source reader never sends HTTP requests. The DIGIweb client never parses MDB rows. Validation and readiness checks happen before live submission. Failed or unknown asynchronous submissions are recorded without blind retry.

## Modules

```text
src/cli.rs             command-line parsing
src/terminal_ui/       guided terminal UI
src/config.rs          configuration and secret resolution
src/config_setup.rs    IP and secret config updates
src/source/            MDB validation, schema inspection, export, mapping
src/models/            normalized PLU, ingredient, nutrition models
src/validation/        validation issues and blocking checks
src/digiweb/           auth, payloads, API client, status polling
src/import/            import runner, manifests, final results
src/recovery/          resume state, locking, source identity checks
src/diagnostics.rs     analyze, diagnose, dry-run reporting
src/confirm.rs         operator prerequisite confirmations
src/deployment.rs      generated launcher and packaging assets
```

## Output

Launcher runs archive artifacts under:

```text
output/run-YYYYMMDD-HHMMSS-COMMAND/
```

Common artifacts include `logs.txt`, analysis/diagnostic reports, dry-run manifests, import manifests, and payload previews. Secrets, access tokens, and authorization headers must not appear in output files.

## Development

Ubuntu prerequisite outside Docker:

```bash
sudo apt install mdbtools
```

Useful checks:

```bash
cargo fmt --check
cargo test --locked
git diff --check
bash scripts/test-deploy.sh
```
