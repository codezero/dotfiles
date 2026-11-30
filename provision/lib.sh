#!/usr/bin/env bash
# Shared helpers for the provisioning scripts. SOURCE this; don't run directly.
# ----------------------------------------------------------------------------

# Repo layout: this file lives in <repo>/provision/lib.sh
# These vars are consumed by the step scripts that SOURCE this file, so shellcheck
# can't see their use when it lints lib.sh in isolation.
# shellcheck disable=SC2034
PROVISION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_ROOT="$(cd "$PROVISION_DIR/.." && pwd)"
PKG_DIR="$PROVISION_DIR/packages"
PINS="$PROVISION_DIR/pins.sh"     # the commits/hashes of code executed at install time (TODO J)
# shellcheck source=pins.sh
source "$PINS"
# shellcheck source=boot-pkgs.sh
source "$PROVISION_DIR/boot-pkgs.sh"   # is_boot_pkg: shared with versions-lock.sh
STEPS_DIR="$PROVISION_DIR/steps"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
# warn also RECORDS (WARN_LOG, set by provision.sh like SOFT_FAIL_LOG) so the
# end-of-run summary can list what was tolerated — a warning scrolled past
# 20 minutes ago is otherwise as good as swallowed (2026-09-22, assessment).
WARN_LOG="${WARN_LOG:-}"
warn() {
  printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2
  [ -n "$WARN_LOG" ] && printf '%s\n' "$*" >> "$WARN_LOG" 2>/dev/null || true
}
die()  { printf '\033[1;31m[err]\033[0m %s\n'  "$*" >&2; exit 1; }

is_root() { [ "$(id -u)" -eq 0 ]; }
SUDO=""; is_root || SUDO="sudo"

# --- dry-run support --------------------------------------------------------
# provision.sh exports DRY_RUN=1 for `--dry-run`. In that mode the helpers below
# PRINT the action they would take and change nothing.
DRY_RUN="${DRY_RUN:-0}"
dry()   { [ "$DRY_RUN" = "1" ]; }
would() { printf '   \033[2m[would]\033[0m %s\n' "$*"; }
# Execute a plain command (no pipes/redirects), or just print it in dry-run.
run()   { if dry; then would "$*"; else "$@"; fi; }

# --- profile + GUI -----------------------------------------------------------
# Two independent axes, on purpose:
#   PROFILE      picks the package MANIFESTS (steps 10/30): full lists, or the
#                lean apt.minimal.list / Brewfile.minimal for an AI-agent box.
#   gui_wanted   gates the GUI INSTALLS (36-alacritty, 38-kitty, 50-flatpak and
#                the VSCodium/Cursor block of step 20). Off under PROFILE=minimal
#                (an agent box has no display) and under HEADLESS=1, which is how
#                a full-toolset box with no GUI is built — e.g. a headless VM a
#                human and an agent share: btop/eza/bat/delta wanted, a cargo-built
#                Alacritty and two Electron editors not. Before HEADLESS existed,
#                "full without a desktop" built all of that on boxes that could
#                never show it (S2/S3/S12/S13 did, live).
# zsh + p10k + dotfiles + Docker + rust + Claude Code are kept on every
# combination. provision.sh validates PROFILE and refuses INSTALL_DESKTOP=1 with
# either PROFILE=minimal or HEADLESS=1. A GUI step needs exactly one line:
#   gui_wanted || { log "<step>: skipped ($(no_gui_reason))"; exit 0; }
PROFILE="${PROFILE:-full}"
HEADLESS="${HEADLESS:-0}"
minimal()    { [ "$PROFILE" = "minimal" ]; }
gui_wanted() { ! minimal && [ "$HEADLESS" != "1" ]; }
# The reason string for skip logs — the dry tier asserts these exact markers.
no_gui_reason() { if minimal; then echo "PROFILE=minimal"; else echo "HEADLESS=1"; fi; }

# --- strict / golden-image mode ---------------------------------------------
# GOLDEN_IMAGE=1 builds a reusable image: it implies STRICT (fail hard on the
# first real failure instead of warn-and-continue) and turns on the finalize
# step (90) + self-contained dotfile copies (step 60). STRICT may also be set
# on its own for a fail-fast run without the image finalize.
GOLDEN_IMAGE="${GOLDEN_IMAGE:-0}"
# GOLDEN_IMAGE HARD-forces STRICT — never let an explicit STRICT=0 weaken a
# golden build (a soft failure must abort before an image is ever captured).
# STRICT may still be set on its own for a fail-fast run without the finalize.
STRICT="${STRICT:-0}"
[ "$GOLDEN_IMAGE" = "1" ] && STRICT=1
strict() { [ "$STRICT" = "1" ]; }

# --- soft-failure tracking --------------------------------------------------
# Tolerant helpers (apt_install, installer steps) call soft_fail on a REAL
# failure. Normally it warns + records to $SOFT_FAIL_LOG so the run finishes
# every step yet still exits non-zero. Under STRICT it dies on the first failure
# (so a golden image is never captured from a partial/broken provision).
SOFT_FAIL_LOG="${SOFT_FAIL_LOG:-}"
soft_fail() {
  strict && die "$*"
  warn "$*"
  [ -n "$SOFT_FAIL_LOG" ] && printf '%s\n' "$*" >> "$SOFT_FAIL_LOG" 2>/dev/null || true
}

# A bring-to-latest updater that failed (rustup update, brew update): on a
# normal run the box just stays where it was — warn and carry on. Under
# GOLDEN_IMAGE that staleness would be baked into every clone, so it is a
# real failure there (soft_fail → die). Added 2026-09-22 (assessment): those
# sites were `|| true`, so a stale golden could never be noticed.
stale_warn() {
  if [ "${GOLDEN_IMAGE:-0}" = 1 ]; then soft_fail "$*"; else warn "$*"; fi
}

# key_sweep_dirs [HOME_BASE] — the entries of /home that finalize's whole-image
# private-key sweep reads: all of them EXCEPT Homebrew's prefix,
# /home/linuxbrew/.linuxbrew — anything else inside /home/linuxbrew is read.
# That prefix is installed software, not anyone's home, and its bottles ship
# documentation with example PEM blocks — OpenSSL's PEM man pages, libssh2's
# changelog. The first real run of the rewritten finalize (Gen-5 rehearsal)
# aborted on exactly those. Content can't tell a doc example from a key, so the
# fix is scope. HOME_BASE is a parameter only so the dry tier can test this.
key_sweep_dirs() {
  local base="${1:-/home}" d c
  for d in "$base"/* "$base"/.[!.]* "$base"/..?*; do    # ..?* : names that start with ".."
    [ -e "$d" ] || continue                 # unmatched glob
    if [ "$d" = "$base/linuxbrew" ] && [ -d "$d" ]; then
      for c in "$d"/* "$d"/.[!.]* "$d"/..?*; do
        [ -e "$c" ] || continue
        [ "$c" = "$d/.linuxbrew" ] || printf '%s\n' "$c"
      done
      continue
    fi
    printf '%s\n' "$d"
  done
}

# Software this repo installs INTO a home, from pinned or signed sources — not
# anyone's data. Finalize's key sweep skips these folders and nothing else:
# every false alarm in the first two real golden builds came from them
# (Homebrew's OpenSSL/libssh2 docs, then oh-my-zsh's dotenv README). If a new
# install folder ships key examples, the build stops until it is added here —
# it fails loudly, never misses silently.
KEY_SWEEP_SKIP_IN_HOME=(.oh-my-zsh .rustup .cargo .local/kitty.app .config/alacritty/themes)

# key_sweep_files HOME... — text files under each HOME that contain a private-key
# marker, skipping the folders above (exact paths, not names) and .git.
# Deliberately broad: "PRIVATE KEY-----" is in every key format — a PEM file, a
# key pasted into a .env value, a cloud service-account JSON with escaped
# newlines. A stricter "looks like a key file" rule was tried on 2026-10-08 and
# reverted the same day: it missed exactly those two common leaks. Skip by
# WHERE, not by WHAT. find does not follow symlinks; binary files are skipped.
key_sweep_files() {
  local h s prune
  for h in "$@"; do
    [ -e "$h" ] || continue    # -e, not -d: a loose file in /home is swept too
    prune=(-name .git)
    for s in "${KEY_SWEEP_SKIP_IN_HOME[@]}"; do prune+=(-o -path "$h/$s"); done
    find "$h" \( "${prune[@]}" \) -prune -o -type f -print0 2>/dev/null \
      | xargs -0 -r grep -IlF -e 'PRIVATE KEY-----' 2>/dev/null
  done
}

# repo_is_clean DIR — true only when `git status` SUCCEEDED and listed nothing.
#   - a failing status (corrupt index, not a repo) is NOT clean — it used to
#     print nothing and so read as clean;
#   - untracked files always count; --untracked-files=all overrides a
#     `status.showUntrackedFiles=no` setting that would hide them;
#   - ignored files count too for a golden: they can still be copied into the
#     image (e.g. .config/nvim/lazy-lock.json sits under a whole-directory
#     dotfile entry). A golden is cloned fresh, so it has none. A daily box keeps
#     an ignored CLAUDE.local.md, which is why normal runs leave them out.
# Shared by provision.sh's golden gate and step 85's backstop (round-3 review).
repo_is_clean() {
  local out ign=""
  [ "${GOLDEN_IMAGE:-0}" = 1 ] && ign="--ignored"
  # shellcheck disable=SC2086
  out="$(git -C "$1" status --porcelain --untracked-files=all $ign 2>/dev/null)" || return 1
  [ -z "$out" ] || return 1
  # Index flags tell git status to look away from a file ON PURPOSE:
  # assume-unchanged (a lowercase tag in `ls-files -v`) and skip-worktree (S).
  # An edited file carrying either reads as clean (round-4 review). A sparse
  # checkout sets skip-worktree without anyone meaning harm, so refuse both.
  out="$(git -C "$1" ls-files -v 2>/dev/null)" || return 1
  ! grep -q '^[a-zS] ' <<<"$out"
}

# --- target user resolution -------------------------------------------------
# Per-user installs (Homebrew, oh-my-zsh, rustup, Claude Code, dotfiles) can't
# run as root, and cloud-init runs as root — so those steps drop to this user.
#   - PROVISION_USER set explicitly -> it MUST exist, else die. This catches a
#     typo in cloud-init before we silently provision the wrong account; an
#     existing user such as the AWS AMI default `ubuntu` is honored as-is.
#   - PROVISION_USER unset           -> best-effort: the invoking user
#     (SUDO_USER / logname), then the uid-1000 user, then literally "ubuntu" —
#     and if even THAT doesn't exist, die the same way: this repo never creates
#     users, so a box with no non-root account must be told which one to use.
# (In --dry-run a missing explicit user only warns, so previews never block.)
if [ -n "${PROVISION_USER:-}" ]; then
  TARGET_USER="$PROVISION_USER"
  if ! id "$TARGET_USER" >/dev/null 2>&1; then
    if dry; then
      warn "PROVISION_USER='$TARGET_USER' does not exist (continuing for dry-run preview)"
    else
      die "PROVISION_USER='$TARGET_USER' does not exist. Create the user first, or unset PROVISION_USER to auto-detect the invoking/uid-1000 user."
    fi
  fi
else
  TARGET_USER="${SUDO_USER:-$(logname 2>/dev/null || true)}"
  if [ -z "${TARGET_USER:-}" ] || ! id "$TARGET_USER" >/dev/null 2>&1; then
    TARGET_USER="$(getent passwd 1000 2>/dev/null | cut -d: -f1)"
  fi
  [ -n "${TARGET_USER:-}" ] || TARGET_USER="ubuntu"
  # That last rung is a GUESS, and nothing ever checked it landed on a real
  # account. On a box with no non-root user at all — a bare container image, a
  # hardened cloud image with the default user removed — the chain ends at the
  # literal "ubuntu", which then doesn't exist: TARGET_HOME comes out EMPTY and
  # the per-user steps chown/write into nowhere. Refuse, and name the one thing
  # that fixes it. Deliberately NOT auto-creating the account: user creation is
  # cloud-init's job (`users:` + ssh_authorized_keys), and inventing one here
  # would produce a box whose login story nobody wrote down.
  if ! id "$TARGET_USER" >/dev/null 2>&1; then
    if dry; then
      warn "no non-root user found (auto-detect fell through to '$TARGET_USER', which does not exist) — set PROVISION_USER to an existing account"
    else
      die "No non-root user on this box (auto-detect fell through to '$TARGET_USER', which does not exist). Create the account first — cloud-init's 'users:' owns that — then set PROVISION_USER=<name>."
    fi
  fi
fi
TARGET_HOME="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6)"
# Primary GROUP of the target user — do NOT assume it equals the username
# (true for stock Ubuntu users, not for custom/cloud-directory accounts).
TARGET_GROUP="$(id -gn "$TARGET_USER" 2>/dev/null || echo "$TARGET_USER")"

# Per-user installs (Homebrew/oh-my-zsh/rustup) must NOT run as root and
# shouldn't land in /root. Refuse a root/uid-0 target (covers SUDO_USER=root,
# PROVISION_USER=root, or a uid-1000 that happens to be root). Dry-run only warns.
if [ "$(id -u "$TARGET_USER" 2>/dev/null || true)" = "0" ]; then
  if dry; then
    warn "TARGET_USER '$TARGET_USER' is root (uid 0) — per-user steps would fail; set PROVISION_USER to a normal user"
  else
    die "Refusing to target root (uid 0): set PROVISION_USER to a non-root user — Homebrew/oh-my-zsh won't run as root."
  fi
fi

# Run a command as the target (non-root) user.
# Deliberately a NON-login shell (`bash -c`, not `-lc`): a non-interactive LOGIN
# bash runs ~/.bash_logout on exit, and Ubuntu's default runs `clear_console`,
# which FAILS without a controlling tty (we have none under sudo). On an explicit
# `exit N` that failure overwrites the status — so an idempotent skip (`exit 0`)
# was wrongly reported as a step failure. We don't need login PATH: brew is
# eval'd by absolute path, rustup installs --no-modify-path, and blocks that need
# cargo source ~/.cargo/env themselves — so the profile never provided anything.
as_user() {
  if dry; then would "(as $TARGET_USER) $*"; return 0; fi
  if [ "$(id -un)" = "$TARGET_USER" ]; then
    bash -c "$*"
  else
    sudo -u "$TARGET_USER" -H bash -c "$*"
  fi
}

# Non-interactive apt. Wrap every call in `env` so the noninteractive/needrestart
# settings survive `sudo` (sudo resets the environment by default). The force-conf*
# options auto-resolve dpkg config-file prompts. `apt_get` returns apt's real exit
# status; `apt_install` is the tolerant variant most steps use.
export DEBIAN_FRONTEND=noninteractive
apt_get() {
  if dry; then would "apt-get $*"; return 0; fi
  # DPkg::Lock::Timeout makes apt WAIT for the lock instead of failing — essential
  # on cloud-init first boot where unattended-upgrades often holds it.
  # </dev/null: detach stdin so a maintainer script / trigger that reads the
  # terminal gets EOF instead of blocking or stopping the run on a tty (the
  # job-control "T (stopped)" symptom seen on an interactive run).
  $SUDO env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 \
    apt-get -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
            -o DPkg::Lock::Timeout=600 "$@" </dev/null
}
apt_install() { apt_get install -y "$@" || soft_fail "apt: some of [$*] failed to install"; }

# verify_keyring FILE EXPECTED_FP — gate a repo add on its signing-key file:
# exactly ONE primary key, and its fingerprint must equal the pin. Non-zero on
# anything else, so callers skip the vendor instead of trusting a bad key.
#   - Exactly one: apt (signed-by) and gpg trust EVERY key in the file, but
#     this used to compare only the FIRST fingerprint. A key appended after the
#     real one on a compromised vendor server passed the pin and was then
#     trusted — Docker serves its key and its packages from the same host, so
#     one compromise sufficed. All four vendor files hold one key (2026-10-12).
#   - A pin is required: an empty EXPECTED_FP used to accept any key. Every
#     caller passes a literal, and the dry tier keeps them literal, but the
#     gate should not depend on that.
verify_keyring() {
  local kr="$1" want="${2:-}" cols npub got
  [ -n "$want" ] || { warn "GPG keyring $kr: no expected fingerprint given — refusing (a pin is required)"; return 1; }
  [ -s "$kr" ] || { warn "GPG keyring $kr is empty/missing"; return 1; }
  cols="$(gpg --show-keys --with-colons "$kr" 2>/dev/null)"
  npub="$(grep -c '^pub:' <<<"$cols")"
  [ "$npub" -ge 1 ] || { warn "no GPG key found in $kr"; return 1; }
  [ "$npub" -eq 1 ] || { warn "GPG keyring $kr holds $npub primary keys — expected exactly one (every key in it would be trusted)"; return 1; }
  got="$(awk -F: '$1=="pub" {p=1; next} p && $1=="fpr" {print $10; exit}' <<<"$cols")"
  if [ "$got" != "$want" ]; then
    warn "GPG fingerprint mismatch in $kr: got ${got:-none} expected $want"
    return 1
  fi
  return 0
}

# Fresh-boot apt preflight. On first boot Ubuntu's apt-daily timers + unattended-
# upgrades fire and hold the dpkg lock, so our first apt-get blocks and looks
# frozen (and may fail if the upgrade runs > Lock::Timeout). STOP those units for
# this run (temporary — `stop` resumes on next boot; we don't disable/mask), then
# WAIT for any in-flight run to finish via a transient systemd unit ordered After
# them (the modern way — no brittle lock-file polling). apt_get's
# DPkg::Lock::Timeout=600 is the final backstop. Verified current for 26.04/APT 3.x.
apt_preflight() {
  if dry; then
    would "pause apt-daily/unattended-upgrades/packagekit units (30s cap each), then wait up to ${APT_PREFLIGHT_TIMEOUT:-300}s for any in-flight run"
    return 0
  fi
  # Everything here is BEST-EFFORT and time-bounded. apt's own
  # DPkg::Lock::Timeout=600 (see apt_get) is the real backstop, so this may
  # always give up and continue — it exists to avoid a lock wait, not to
  # guarantee one never happens.
  local wait_max="${APT_PREFLIGHT_TIMEOUT:-300}"
  log "apt preflight: pausing background updaters for this run (they resume on next boot)"
  for u in unattended-upgrades.service apt-daily.service apt-daily-upgrade.service \
           apt-daily.timer apt-daily-upgrade.timer packagekit.service; do
    # `systemctl stop` BLOCKS until the unit stops, and a stop queued behind a
    # still-running start job waits for that job to finish first — unbounded on
    # a fresh boot. Cap it; a unit we couldn't stop is not fatal.
    timeout 30 $SUDO systemctl stop "$u" 2>/dev/null \
      || warn "apt preflight: could not stop $u within 30s — continuing"
  done
  if command -v systemd-run >/dev/null 2>&1; then
    # Transient unit ordered After= the updaters: it runs once they're done, so
    # waiting on it waits for any in-flight run. MUST be bounded — on a freshly
    # booted desktop image unattended-upgrade can churn for many minutes, and an
    # unbounded silent wait here is indistinguishable from a hang (observed live,
    # S4: the run sat on this for minutes with no output). Announce the bound
    # BEFORE waiting so it never reads as frozen.
    log "apt preflight: waiting up to ${wait_max}s for any in-flight apt-daily / unattended-upgrade run (set APT_PREFLIGHT_TIMEOUT to change)"
    if timeout "$wait_max" $SUDO systemd-run --quiet --collect --wait \
         --property="After=apt-daily.service apt-daily-upgrade.service unattended-upgrades.service" \
         /bin/true 2>/dev/null; then
      log "apt preflight: no in-flight run (or it finished)"
    else
      warn "apt preflight: a background updater is STILL running after ${wait_max}s — continuing anyway; apt will wait for the dpkg lock (DPkg::Lock::Timeout=600)"
    fi
  fi
}

# apt_preflight STOPS the apt-daily timers for the run (see above) and, until
# 2026-09-22, left them stopped until the next reboot — a normal provision
# ended with unattended-upgrades switched off for days (assessment). Restart
# them at the end of a non-golden run; a golden build is captured/powered off
# and the enabled timers return at the clone's first boot on their own.
apt_preflight_restore() {
  if dry; then would "restart apt-daily.timer + apt-daily-upgrade.timer (paused by the preflight for this run)"; return 0; fi
  command -v systemctl >/dev/null 2>&1 || return 0
  $SUDO systemctl start apt-daily.timer apt-daily-upgrade.timer 2>/dev/null \
    || warn "could not restart the apt-daily timers — they resume at next boot"
}

load_brew() {
  [ -x /home/linuxbrew/.linuxbrew/bin/brew ] && \
    eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
}

# Is rootless Docker actually SET UP for the target user? Keyed off the artifact
# `dockerd-rootless-setuptool.sh install` leaves behind, NOT off $DOCKER_ROOTLESS:
# step 25 soft-fails on a userns-restricted host and deliberately leaves the box
# rootful, so the flag says what was ASKED FOR and this says what HAPPENED.
# A file test rather than `docker info` on purpose: both callers run as root,
# where the user's rootless socket/context isn't reachable without their session
# bus. Weaker than the smoke-test audit (which must read the daemon) — and the
# right trade here, because this only decides which paragraph to print.
rootless_docker_ready() {
  [ -n "${TARGET_HOME:-}" ] && [ -f "$TARGET_HOME/.config/systemd/user/docker.service" ]
}

# next_steps_wanted — does this run write ~/PROVISION-NEXT-STEPS.md + the MOTD
# pointer (step 80) and print the follow-ups at the end (provision.sh)? They are
# FIRST-RUN notes (owner, 2026-11-30). Every run used to rewrite the file and
# re-arm the login notice, so a monthly refresh told a box in use for months to
# install Node and take its first kernel again, and undid "delete when done".
# Yes when:
#   - GOLDEN_IMAGE=1 — every clone boots into its first run (this also covers a
#     golden built by re-running on a clone, S9, which already has a lock);
#   - there is no ~/versions.lock — step 85 writes one on EVERY run, after step
#     80, so before the steps run it exists only if an earlier run got that far;
#   - the notes file is still there — not done yet, so refresh its text (it
#     branches on machine state).
# No once the user deleted the file after an earlier run: deleted stays deleted.
# provision.sh evaluates this ONCE, before any step runs — after step 85 every
# run would look like a re-run — and exports the answer as NEXT_STEPS_WANTED.
next_steps_wanted() {
  [ "${GOLDEN_IMAGE:-0}" = "1" ] && return 0
  [ -n "${TARGET_HOME:-}" ] || return 0
  [ -e "$TARGET_HOME/PROVISION-NEXT-STEPS.md" ] && return 0
  [ ! -e "$TARGET_HOME/versions.lock" ]
}

# The manual post-provision follow-ups. ONE source of truth: provision.sh prints
# this at the end of a normal run, and step 80 writes it to
# ~/PROVISION-NEXT-STEPS.md (+ an MOTD pointer) — a GOLDEN build exits + wipes
# before the end-of-run summary, so without the file a clone / cloud-init user
# would have no on-box record of these. Plain text that also reads as Markdown.
#
# THIS FUNCTION OWNS THE FACT. Any other surface (either README, the MOTD
# pointer, CLAUDE.md) must point at it rather than re-list the follow-ups —
# restating them is how the "jj/bun may warn" claim stayed wrong in two places.
#
# It branches on machine STATE, not only on flags: a bullet telling the user to
# do something this very run already did is worse than no bullet, because they
# do the work twice and lose trust in the rest of the list.
next_steps_text() {
  # Ubuntu updates come FIRST and as an action. Every box ships without the
  # newest kernel: step 10 never installs a new package NAME (with APT_UPGRADE=1
  # it runs 'apt-get upgrade', without it nothing is upgraded at all), so taking
  # the kernel and rebooting is the engineer's one apt step (VM-LIFECYCLE.md,
  # Day 1). This used to sit at the end under "Expected, no action needed",
  # which told the reader to do nothing. Flag-keyed only in the WHY: step 10's
  # upgrade branch is gated on precisely this variable.
  cat <<EOF
Manual follow-ups (need an interactive login session):

  - Update Ubuntu once now, then reboot:
        sudo apt update && sudo apt upgrade
        sudo reboot
EOF
  if [ "${APT_UPGRADE:-0}" = "1" ]; then
    cat <<EOF
    This build ran 'apt-get upgrade' (APT_UPGRADE=1), which never installs a NEW
    package name, and a kernel update usually is one — so the newest kernel is
    left for you. 'apt upgrade' takes it. Afterwards, "deferred due to phasing"
    is Ubuntu rolling an update out gradually; those arrive on their own.
EOF
  else
    cat <<EOF
    This build installed the packages its lists name and did NOT upgrade what
    was already on the box. 'apt upgrade' brings everything current, the kernel
    included; afterwards, "deferred due to phasing" is Ubuntu rolling an update
    out gradually, and those arrive on their own.
EOF
  fi
  cat <<EOF
  - Open a new terminal so zsh + Powerlevel10k load.
  - Node:  mise use -g node@lts        (mise replaced nvm; writes the global
           ~/.config/mise/config.toml. 'mise use node@22' inside a repo writes
           that repo's mise.toml and layers on top.) Interactive
           shells get it via 'mise activate' in .zshrc; for scripts, cron or an
           agent's non-interactive shell, add its shims to PATH:
             export PATH="\$HOME/.local/share/mise/shims:\$PATH"
  - Go:    mise use -g go@latest        (no brew go any more — one global owner
           per runtime; a project pins its own with 'mise use go@1.24')
  - corepack (was in your Brewfile as 'npm "corepack"' — it ships with Node):
        corepack enable
EOF
  # Step 36 (which installs the vendored Nerd Font) is skipped whenever the GUI
  # is off (PROFILE=minimal or HEADLESS=1), so the two cases need opposite
  # advice. Fonts render CLIENT-side: over SSH the glyphs come from the font on
  # the machine you're sitting at, so a headless box genuinely doesn't need one.
  # But if you open a terminal ON such a box that happens to have a desktop,
  # p10k's glyphs are tofu — say so rather than staying silent (observed live,
  # S11). Keyed on gui_wanted, not on the profile: the font follows the GUI.
  if ! gui_wanted; then
    cat <<EOF
  - No Nerd Font on this box ($(no_gui_reason) skips it). Over SSH that's
    fine — glyphs render with YOUR local terminal's font. Only if you open a
    terminal ON this box will p10k show boxes/tofu; then either install the
    font here (repo: fonts/MesloLGS-NF -> ~/.local/share/fonts && fc-cache -f)
    or re-provision without $(no_gui_reason).
EOF
  elif [ "${INSTALL_DESKTOP:-0}" = "1" ]; then
    # Step 55 pointed GNOME's monospace-font-name at it (f945b93), so the stock
    # terminals need no hand-editing any more — telling the user to go and set
    # it is work that is already done. Flag-keyed, unlike rootless_docker_ready:
    # step 55 is gated on exactly this flag, and a failed `dconf load` soft-fails
    # loudly in the run output rather than passing silently.
    cat <<EOF
  - MesloLGS NF (Nerd Font) is installed system-wide, Alacritty pins it, and
    GNOME's monospace font is already set to it — the stock terminals are
    covered. Only a NON-GNOME terminal you add later needs "MesloLGS NF"
    chosen by hand in its font settings.
EOF
  else
    cat <<EOF
  - MesloLGS NF (Nerd Font) is installed system-wide and Alacritty pins it. No
    desktop was installed here, so any other terminal you add later needs
    "MesloLGS NF" chosen by hand in its font settings.
EOF
  fi
  cat <<EOF
  - Set your real git identity in ~/.gitconfig.local — read last, so it wins
    over the placeholder, and no re-run ever touches it (~/.gitconfig itself
    is managed: a re-run puts the repo's copy back):
        git config --file ~/.gitconfig.local user.name  "Your Name"
        git config --file ~/.gitconfig.local user.email "you@example.com"
EOF
  if rootless_docker_ready; then
    cat <<EOF
  - Docker for $TARGET_USER: rootless is ALREADY set up (systemd --user unit +
    linger; the CLI defaults to the 'rootless' context). Nothing to do. Confirm
    it any time with:
        docker info --format '{{.SecurityOptions}} {{.DockerRootDir}}'
    'name=rootless' plus a DockerRootDir under \$HOME means you really are on
    the rootless daemon — a context merely NAMED rootless proves nothing.
    The rootful system daemon is still installed but unused; to drop it:
        sudo systemctl disable --now docker.service docker.socket
EOF
  else
    cat <<EOF
  - Docker access for $TARGET_USER — choose ONE:
      - rootless (recommended, unprivileged): re-run with DOCKER_ROOTLESS=1, or:
            dockerd-rootless-setuptool.sh install && systemctl --user enable --now docker
            sudo loginctl enable-linger $TARGET_USER   # survive logout (headless)
            docker context use rootless
        If 'docker' then fails with a user-namespace/clone error, Ubuntu 24.04+
        blocks unprivileged userns via AppArmor by default. Allow it persistently
        (host-wide security trade-off), then re-run the rootless setup:
            echo kernel.apparmor_restrict_unprivileged_userns=0 | sudo tee /etc/sysctl.d/99-rootless-userns.conf
            sudo sysctl --system
      - rootful without sudo (convenience; the 'docker' group is ROOT-equivalent):
            sudo usermod -aG docker $TARGET_USER
EOF
  fi
}
