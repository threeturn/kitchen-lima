# Kitchen::Lima

A native **Test Kitchen** driver for **Lima** (Linux & BSD virtual machines) on macOS.

Replaces Vagrant and VirtualBox with lightweight, fast, native virtualization powered by Lima and QEMU (or Apple Virtualization.framework).

---

## Why Kitchen-Lima?

- **Zero Kernel Extensions**: Runs entirely on modern macOS hypervisors (`hvf` with QEMU or `vz`).
- **Apple Silicon & Intel Ready**: First-class support for both ARM64 and x86_64 Macs.
- **Official Cloud Images**: Uses unmodified upstream cloud images (`.qcow2`, `.raw.xz`, `.iso`) without needing specialized Vagrant boxes.
- **Fast Local Caching**: Images are cached locally in `~/Library/Caches/lima/download/`, spinning up new instances in seconds.
- **Automatic SSH Configuration**: Reads SSH ports and auto-generated keys directly from `limactl`.
- **Full Lima Customization**: Pass arbitrary `limactl --set` expressions, structured configuration hashes, or custom template YAML files.
- **Pre-warmed Cloud Images**: Automated GitHub Actions workflows to build, optimize, and distribute pre-warmed cloud images (such as FreeBSD 15 with Cinc Client) for blazing fast CI test runs.

---

## Prerequisites

- macOS with Homebrew
- [Lima](https://github.com/lima-vm/lima) (`brew install lima`)
- [QEMU](https://www.qemu.org/) (`brew install qemu`)
- Cinc Workstation or Chef Workstation with Test Kitchen

---

## Installation

Install the gem into your Workstation environment:

```bash
# For Cinc Workstation
sudo cinc gem install kitchen-lima
# or:
sudo /opt/cinc-workstation/embedded/bin/gem install kitchen-lima

# For Chef Workstation
chef gem install kitchen-lima
```

Or add it to your cookbook's `Gemfile`:

```ruby
group :integration do
  gem "kitchen-lima"
end
```

---

## Configuration

In your cookbook's `.kitchen.yml`:

```yaml
---
driver:
  name: lima
  vm_type: qemu     # or "vz" on macOS 13+
  cpus: 2
  memory: 2         # in GiB

provisioner:
  name: cinc_infra  # or chef_zero

verifier:
  name: cinc_auditor # or inspec

platforms:
  - name: almalinux-9
    driver:
      set:
        - ".upgradePackages = false"

  - name: freebsd-15.1
    driver:
      template: freebsd-15
      set:
        - '.images[0].location = "https://github.com/threeturn/kitchen-lima/releases/download/v15.1-cinc-20261111/freebsd-15.1-cinc-amd64-latest.qcow2.xz"'
        - '.images[0].digest = "sha256:2238ca173552d7bfaf9e390b66d4d3890ec5d2f4355a7011a6fa69ce0a3a5f6b"'

  - name: ubuntu-24.04

suites:
  - name: default
    verifier:
      inspec_tests:
        - test/integration/default
```

---

## Driver Configuration Options

| Key | Default | Description |
|---|---|---|
| `template` | `instance.platform.name` | Lima template name (`almalinux-9`, `freebsd-15`, etc.), local file path (`./my-template.yaml`), or remote URL |
| `vm_type` | `qemu` | VM hypervisor driver (`qemu` or `vz`) |
| `cpus` | `2` | Number of virtual CPU cores |
| `memory` | `2` | RAM allocated to the VM (in GiB) |
| `disk` | `nil` | Disk size allocated to the VM (e.g. `20` in GiB) |
| `set` | `[]` | Array of `yq` expressions passed as `--set` flags to `limactl start` |
| `lima_config` | `{}` | Hash of Lima settings converted into `--set` flags (e.g. `{ plain: true, upgradePackages: false }`) |

---

## Advanced Customization: `set` & `lima_config`

Kitchen-Lima provides native integration with Lima's `--set` command-line overrides. You can manipulate any property in the generated Lima YAML template directly from `.kitchen.yml`.

### Example 1: Disable Automatic Guest OS Package Upgrades
By default, Lima enables `upgradePackages: true` which invokes system updates on guest boot. You can disable this to speed up provisioning:

```yaml
driver:
  name: lima
  set:
    - ".upgradePackages = false"
```

Or using `lima_config`:

```yaml
driver:
  name: lima
  lima_config:
    upgradePackages: false
    plain: true
```

### Example 2: Add Early Cloud-Init / Boot Scripts
On Linux instances (e.g., AlmaLinux, Rocky, Ubuntu), you can append custom `boot` provisioners that map to `cloud-init` `bootcmd`:

```yaml
platforms:
  - name: almalinux-9
    driver:
      set:
        - '.provision += [{"mode": "boot", "script": "echo hello > /tmp/boot_test.txt"}]'
```

---

## Pre-warmed Cloud Images & Custom Image Pipeline

### The FreeBSD 15 Provisioning Challenge
Official cloud images for FreeBSD 15 (`FreeBSD-15.1-RELEASE-amd64-BASIC-CLOUDINIT-zfs.qcow2.xz`) include:
- `firstboot_pkg_upgrade_enable=YES` in `/etc/rc.conf`.
- `nuageinit` (the lightweight cloud-init replacement in FreeBSD base), which installs `sudo` from packages during the first boot.
- Base package upgrades (`pkg upgrade -r FreeBSD-base -y`) pulling 111 packages (~558 MiB).
- Subsequent download and installation of Cinc Client omnibus (~150 MiB).

In standard Test Kitchen runs, this boot & install sequence takes **10 to 12 minutes per run**.

### The Solution: Pre-warmed Cinc Images
By pointing Kitchen-Lima to a pre-warmed image where:
1. `sudo` and base packages are pre-installed.
2. Cinc Client is pre-installed.
3. `/firstboot` is safely re-armed for consumer hostname and user creation.
4. Deleted sectors are zeroed out and compressed with multi-threaded `xz -9`.

The complete Test Kitchen lifecycle (`create` -> `converge` -> `verify` -> `destroy`) drops from **10+ minutes down to 2 minutes** (with VM boot taking only **~20 seconds**).

```yaml
platforms:
  - name: freebsd-15.1
    driver:
      template: freebsd-15
      set:
        - '.images[0].location = "https://github.com/threeturn/kitchen-lima/releases/download/v15.1-cinc-20261111/freebsd-15.1-cinc-amd64-latest.qcow2.xz"'
        - '.images[0].digest = "sha256:2238ca173552d7bfaf9e390b66d4d3890ec5d2f4355a7011a6fa69ce0a3a5f6b"'
```

### AlmaLinux 10.3 with Cinc
AlmaLinux images with Cinc Client pre-installed are published as `almalinux-10.3-cinc-YYYYMMDD` releases. They are based on the `x86_64_v2` build, so they also run on Intel Macs without AVX2. For a newer build, replace the date and the digest with the values from its [release](https://github.com/threeturn/kitchen-lima/releases):

```yaml
platforms:
  - name: almalinux-10.3
    driver:
      template: almalinux-10
      set:
        - '.images[0].location = "https://github.com/threeturn/kitchen-lima/releases/download/almalinux-10.3-cinc-20261226/almalinux-10.3-cinc-x86_64_v2-20261226.qcow2"'
        - '.images[0].digest = "sha256:1e04b1bd382ed6431af27a9a099916e368bed8b964979bc7e7774422d99f31be"'
```

---

## Automated Image Build Pipeline (GitHub Actions)

This repository includes two GitHub Actions workflows that build and publish images every Sunday:

- FreeBSD: [`.github/workflows/build-freebsd-image.yml`](.github/workflows/build-freebsd-image.yml), described below.
- AlmaLinux: [`.github/workflows/build-almalinux-image.yml`](.github/workflows/build-almalinux-image.yml), which follows the same steps but resets `cloud-init` instead of re-arming `/firstboot`, and publishes a compressed `.qcow2` instead of `.qcow2.xz`.

### FreeBSD Workflow Features
- **Hardware Acceleration**: Runs on Ubuntu GitHub Actions runners with native KVM (`/dev/kvm`) acceleration.
- **UEFI Boot with OVMF**: Boots FreeBSD under QEMU matching real-world modern environments.
- **Cloud-Init (cidata) Provisioning**: Generates an ephemeral ISO containing `user-data` and `meta-data` to inject builder SSH keys via `nuageinit`.
- **Pre-provisioning**:
  - Updates FreeBSD pkg repositories and upgrades installed packages.
  - Installs `sudo` and `curl`.
  - Installs Cinc Client via official omnichannel installer (`omnitruck.cinc.sh`).
- **Sanitization & Clean State**:
  - Cleans the package cache (`pkg clean -y -a`).
  - Removes the builder user, its sudo rule, and ephemeral SSH keys.
  - Removes SSH host keys so each VM generates its own on first boot.
  - Clears logs, temporary files, and machine-specific identifiers.
  - Re-creates `/firstboot` so consumer VM instances correctly trigger hostname and network configuration on their initial launch.
  - Zeroes free disk sectors (`dd if=/dev/zero ...`) to maximize compression efficiency.
- **Compression & Release**:
  - Converts and compacts the disk image using `qemu-img convert -O qcow2`.
  - Compresses using `xz -9 -T0` (multi-threaded), reducing image size to ~700 MiB (safely below GitHub's 2GB release limit).
  - Calculates SHA256 checksums.
  - Automatically publishes releases with version tag `v15.2-cinc-YYYYMMDD` and a persistent `latest` asset.
- **Schedule**: Automatically runs on a weekly schedule (every Sunday at 03:00 UTC) or manually via `workflow_dispatch`.

### Building Custom Images Manually
You can trigger the image build directly via GitHub CLI:

```bash
gh workflow run "Build & Publish FreeBSD Cloud Image" --repo threeturn/kitchen-lima
gh workflow run "Build & Publish AlmaLinux Cloud Image" --repo threeturn/kitchen-lima
```

---

## License

Apache License 2.0. See [LICENSE](LICENSE) for details.
