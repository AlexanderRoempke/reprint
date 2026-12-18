#!/usr/bin/env bash
# Reprint bootstrap for Ubuntu 24.04/26.04, amd64/arm64.
# Run as the intended non-root user; sudo is used only for system packages/UID ranges.
set -Eeuo pipefail

usage() {
  cat <<'HELP'
Usage: bash scripts/install-ubuntu.sh [options]

Default: install Podman/system dependencies, build images and start Reprint.
  --native      Also install local Erlang/OTP 29.1, Elixir 1.20.5, Hex, Rebar,
                Rust/Cargo (stable), Python venv/pip and compiler tools.
  --simulator   Start the optional simulated Pi after startup.
  --test        Run integration tests (creates test data and restarts services).
  --no-start    Install dependencies only; do not build/start project containers.
  --dry-run     Print actions without installing or modifying anything.
  -h, --help    Show this help.

Copy the complete project to the new machine first. Do not run this script
with sudo. No database or application secrets are copied from another host.
Existing .env files and persistent database/notebook volumes are preserved.
HELP
}
native=0 simulator=0 tests=0 start=1 dry=0
for argument in "$@"; do
  case "$argument" in
    --native) native=1 ;;
    --simulator) simulator=1 ;;
    --test) tests=1 ;;
    --no-start) start=0 ;;
    --dry-run) dry=1 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$argument" >&2; usage >&2; exit 2 ;;
  esac
done
if (( !start && (simulator || tests) )); then
  echo '--no-start cannot be combined with --simulator or --test.' >&2; exit 2
fi
project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$project_dir"
run() {
  printf '+ '; printf '%q ' "$@"; printf '\n'
  if (( !dry )); then "$@"; fi
}
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
trap 'printf "Installation stopped at line %s. Correct the error above, then rerun the script.\n" "$LINENO" >&2' ERR

# shellcheck source=/dev/null
source /etc/os-release
[[ "${ID:-}" == ubuntu ]] || fail 'This script requires Ubuntu.'
case "${VERSION_ID:-}" in
  24.04|26.04) ;;
  *) fail 'Use Ubuntu 24.04 LTS or 26.04 LTS; older Podman/networking versions are not supported here.' ;;
esac
case "$(uname -m)" in x86_64|aarch64) ;; *) fail 'Only amd64 and arm64 are supported.' ;; esac
(( EUID != 0 )) || fail 'Run as a normal user with sudo access, not as root.'
command -v sudo >/dev/null || fail 'sudo is required. Ask the administrator to grant this user sudo access.'
[[ -f platform/mix.exs && -f livebook/rust-language.patch && -f scripts/stack.py ]] || fail 'Copy the entire Reprint project before running this script.'

run sudo apt-get update
run sudo apt-get install -y software-properties-common
run sudo add-apt-repository -y universe
run sudo apt-get update
packages=(podman uidmap slirp4netns fuse-overlayfs netavark aardvark-dns
          python3 make git curl ca-certificates unzip xz-utils openssh-client rsync)
if (( native )); then
  packages+=(build-essential pkg-config libssl-dev libncurses6 python3-venv python3-pip)
fi
run sudo apt-get install -y "${packages[@]}"

# Allocate missing subordinate IDs without overlapping any existing UID/GID ranges.
# Keep all existing mappings; serialize this installer's allocation across concurrent runs.
if (( dry )); then
  echo '+ Check/allocate missing subordinate UID/GID ranges for the current user.'
else
  sudo python3 - "$(id -un)" "$(id -u)" <<'PY'
import fcntl, pathlib, subprocess, sys
user, uid = sys.argv[1:]
with open('/run/lock/reprint-subids.lock', 'w') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    files = [pathlib.Path('/etc/subuid'), pathlib.Path('/etc/subgid')]
    entries = []
    for path in files:
        rows = []
        if path.exists():
            for line in path.read_text().splitlines():
                if line.strip() and not line.startswith('#'):
                    name, start, count = line.split(':')
                    rows.append((name, int(start), int(count)))
        entries.append(rows)
    occupied = sorted((start, start + count) for rows in entries for _, start, count in rows)
    candidate = 100000
    for start, end in occupied:
        if candidate + 65536 <= start:
            break
        if candidate < end:
            candidate = end
    options = []
    for option, rows in zip(['--add-subuids', '--add-subgids'], entries):
        if not any(name in (user, uid) and count >= 65536 for name, _, count in rows):
            options += [option, f'{candidate}-{candidate+65535}']
    if options:
        subprocess.run(['usermod', *options, user], check=True)
        print('Allocated rootless container IDs. Existing mappings preserved.')
PY
fi
run podman info
if (( !dry )); then
  [[ "$(podman info --format '{{.Host.Security.Rootless}}')" == true ]] || fail 'Podman must run rootless.'
  [[ "$(podman info --format '{{.Host.NetworkBackend}}')" == netavark ]] || fail 'Podman must use netavark for internal DNS. Existing container configuration was not changed.'
fi

if (( native )); then
  if (( dry )); then
    echo '+ Download https://elixir-lang.org/install.sh and install elixir@1.20.5 otp@29.1.'
    echo '+ Install Rust/Cargo stable with official rustup; initialize Hex and Rebar.'
    echo '+ Write ~/.config/reprint/env.sh (shell profiles remain unchanged).'
  else
    install_tmp=$(mktemp -d)
    trap 'rm -rf -- "$install_tmp"' EXIT
    curl --proto '=https' --tlsv1.2 -fsSL https://elixir-lang.org/install.sh -o "$install_tmp/elixir-install.sh"
    sh "$install_tmp/elixir-install.sh" elixir@1.20.5 otp@29.1
    export PATH="$HOME/.elixir-install/installs/elixir/1.20.5-otp-29/bin:$HOME/.elixir-install/installs/otp/29.1/bin:$HOME/.cargo/bin:$PATH"
    if command -v rustup >/dev/null; then
      rustup toolchain install stable --profile minimal
    else
      curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs -o "$install_tmp/rustup-init.sh"
      sh "$install_tmp/rustup-init.sh" -y --profile minimal --default-toolchain stable --no-modify-path
    fi
    mix local.hex --force
    mix local.rebar --force
    mkdir -p "$HOME/.config/reprint"
    cat > "$HOME/.config/reprint/env.sh" <<'ENV'
# Source this file in bash: . "$HOME/.config/reprint/env.sh"
export PATH="$HOME/.elixir-install/installs/elixir/1.20.5-otp-29/bin:$HOME/.elixir-install/installs/otp/29.1/bin:$HOME/.cargo/bin:$PATH"
ENV
    elixir --version
    cargo +stable --version
    rustc +stable --version
    python3 --version
  fi
fi

if (( start )); then
  run make init
  run make build
  # Recreate ensures an existing deployment actually uses the freshly built images.
  run make restart
  if (( simulator )); then run make simulator; fi
  if (( tests )); then run make test; fi
  run make status
  if (( !dry )); then
    python3 - <<'PY'
from pathlib import Path
settings = dict(line.split('=', 1) for line in Path('.env').read_text().splitlines() if line and not line.startswith('#'))
print('Livebook: http://localhost:' + settings['REPRINT_PORT'])
print("Show password locally: sed -n 's/^LIVEBOOK_PASSWORD=//p' .env")
PY
  fi
fi
if (( native )); then
  echo 'For local development in each new shell: source "$HOME/.config/reprint/env.sh"'
  echo 'Rust: cargo +stable / rustc +stable (existing default toolchains are preserved).'
fi
if (( dry )); then echo 'Dry run complete: no changes made.'; fi
