#!/usr/bin/env bash
# tests/dry.sh — part of the smoke tier. Sourced by ../smoke-test.sh, which owns the
# CLI; this file only defines functions. Split out of the single 1,350-line
# smoke-test.sh (2026-09-22) so each tier is readable on its own — the
# external assessment's last open item. Shared helpers: tests/lib.sh.

# ── dry matrix ──────────────────────────────────────────────────────────────
# dry_case <desc> <expected-exit> [VAR=val ...] -- [pattern ...]
# Patterns are fixed strings; prefix '!' = must NOT appear in the output.
dry_case() {
  local desc="$1" want="$2"; shift 2
  local envs=() pats=() in_pats=0 a out rc p
  for a in "$@"; do
    if [ "$a" = "--" ]; then in_pats=1
    elif [ "$in_pats" = 1 ]; then pats+=("$a")
    else envs+=("$a"); fi
  done
  out="$(env "${envs[@]}" bash "$HERE/provision/provision.sh" --dry-run 2>&1)"; rc=$?
  if [ "$rc" = "$want" ]; then ok "$desc — exit $rc"; else bad "$desc — exit $rc (want $want)"; fi
  for p in "${pats[@]}"; do
    case "$p" in
      '!'*) if grep -qF -e "${p#!}" <<<"$out"; then bad "$desc — unexpectedly saw: ${p#!}"
            else ok "$desc — absent: ${p#!}"; fi ;;
      *)    if grep -qF -e "$p" <<<"$out"; then ok "$desc — saw: $p"
            else bad "$desc — MISSING: $p"; fi ;;
    esac
  done
}

# ── follow-up text (next_steps_text) ────────────────────────────────────────
# nst_case <desc> <fake-TARGET_HOME> [VAR=val ...] -- [pattern ...]
# Same pattern language as dry_case ('!' = must NOT appear).
#
# next_steps_text branches on machine STATE, which is exactly the class of bug
# a green run hides: a stale bullet still prints, it just tells the user to redo
# work the run already did (F items 8 + 10 were both found live, not here).
# lib.sh is sourced in a subshell and $TARGET_HOME repointed AFTER sourcing (it
# is derived from getent), so every branch is reachable from a temp dir.
nst_case() {
  local desc="$1" home="$2"; shift 2
  local envs=() pats=() in_pats=0 a out p
  for a in "$@"; do
    if [ "$a" = "--" ]; then in_pats=1
    elif [ "$in_pats" = 1 ]; then pats+=("$a")
    else envs+=("$a"); fi
  done
  out="$(env "${envs[@]}" DRY_RUN=1 PROVISION_USER="$(id -un)" bash -c \
    'source "$1"/provision/lib.sh; TARGET_HOME="$2"; next_steps_text' _ "$HERE" "$home" 2>&1)"
  for p in "${pats[@]}"; do
    case "$p" in
      '!'*) if grep -qF -e "${p#!}" <<<"$out"; then bad "$desc — unexpectedly saw: ${p#!}"
            else ok "$desc — absent: ${p#!}"; fi ;;
      *)    if grep -qF -e "$p" <<<"$out"; then ok "$desc — saw: $p"
            else bad "$desc — MISSING: $p"; fi ;;
    esac
  done
}

cmd_dry() {
  hdr "dry-run matrix (no sudo, no changes)"
  dry_case "plain" 0 -- \
    "verify the OpenPGP signature against pinned fingerprint 3CE1780F78DD88DF45194FD706BC317B515ACE7C" \
    "finalize: skipped" "rootless Docker: skipped" "GNOME dconf: skipped" \
    "step: 80-next-steps.sh" "symlink " "!PROFILE=minimal —" \
    "step: 85-versions-lock.sh" "versions-lock.sh emit -o" "[flags: PROFILE=full" \
    "installer pinned to Homebrew/install@" "rustup/archive/" "fetch_pinned 'https://downloads.claude.ai/claude-code-releases/bootstrap.sh'" \
    "clone_pinned 'https://github.com/ohmyzsh/ohmyzsh'" "clone_pinned 'https://github.com/romkatv/powerlevel10k'" \
    "clone_pinned 'https://github.com/alacritty/alacritty-theme'" "omz_reminder_reset"
  dry_case "desktop" 0 INSTALL_DESKTOP=1 -- \
    "!GNOME dconf: skipped"
  dry_case "golden" 0 GOLDEN_IMAGE=1 -- \
    "truncate /etc/machine-id" "copy " "!symlink " "!power off as the last action" \
    "scrub EVERY account (uid >= 1000" "authorized_keys (always" "backup.<ts> files" ".zsh-update" \
    "no private key in any home or /root outside the software folders this repo installs" "!restart apt-daily.timer"
  dry_case "plain run restores the apt timers" 0 -- \
    "restart apt-daily.timer + apt-daily-upgrade.timer"
  dry_case "golden+poweroff" 0 GOLDEN_IMAGE=1 GOLDEN_POWEROFF=1 -- \
    "power off as the last action (GOLDEN_POWEROFF=1)"
  dry_case "lowercase golden_poweroff typo warns" 0 golden_poweroff=1 GOLDEN_IMAGE=1 -- \
    "did you mean 'GOLDEN_POWEROFF'" "!power off as the last action"
  dry_case "copy" 0 DOTFILES_COPY=1 -- \
    "(self-contained)" "finalize: skipped"
  dry_case "rootless" 0 DOCKER_ROOTLESS=1 -- \
    "preflight: require kernel.apparmor_restrict_unprivileged_userns"
  dry_case "minimal" 0 PROFILE=minimal -- \
    "using apt.minimal.list" "using Brewfile.minimal" \
    "VSCodium: skipped (PROFILE=minimal)" "Cursor: skipped (PROFILE=minimal)" \
    "alacritty: skipped (PROFILE=minimal)" "flatpak: skipped (PROFILE=minimal)" \
    "kitty: skipped (PROFILE=minimal)"
  # S14's combination. The load-bearing claim is that PROFILE=minimal drops the
  # GUI set while KEEPING Docker *and* its rootless prerequisites — a future
  # `minimal &&` gate on the Docker block would silently break rootless on the
  # very profile (headless agent box) most likely to want it.
  dry_case "minimal+rootless" 0 PROFILE=minimal DOCKER_ROOTLESS=1 -- \
    "docker-ce-rootless-extras uidmap dbus-user-session" \
    "preflight: require kernel.apparmor_restrict_unprivileged_userns" \
    "Cursor: skipped (PROFILE=minimal)" "!Docker: skipped"
  # HEADLESS=1: the FULL manifests with every GUI install skipped — the shared
  # human+agent box. The load-bearing pair: the 5 GUI markers say HEADLESS=1
  # (not PROFILE=minimal), and NO lean-manifest marker appears. Before this flag
  # "full without a desktop" cargo-built Alacritty and installed two Electron
  # editors on boxes that could never display them (S2/S3/S12/S13, live).
  dry_case "headless" 0 HEADLESS=1 -- \
    "VSCodium: skipped (HEADLESS=1)" "Cursor: skipped (HEADLESS=1)" \
    "alacritty: skipped (HEADLESS=1)" "kitty: skipped (HEADLESS=1)" \
    "flatpak: skipped (HEADLESS=1)" \
    "!using apt.minimal.list" "!using Brewfile.minimal" "Docker: repo + Engine"
  # Redundant, not contradictory: minimal already implies no GUI. The reason
  # string must stay PROFILE=minimal — minimal is the more specific fact.
  dry_case "headless+minimal accepted (redundant)" 0 HEADLESS=1 PROFILE=minimal -- \
    "using apt.minimal.list" "alacritty: skipped (PROFILE=minimal)"
  dry_case "bogus profile dies" 1 PROFILE=bogus --
  dry_case "minimal+desktop dies" 1 PROFILE=minimal INSTALL_DESKTOP=1 --
  dry_case "headless+desktop dies" 1 HEADLESS=1 INSTALL_DESKTOP=1 -- \
    "HEADLESS=1 and INSTALL_DESKTOP=1 conflict"
  dry_case "lowercase headless typo warns" 0 headless=1 -- \
    "did you mean 'HEADLESS'" "!skipped (HEADLESS=1)"
  dry_case "lowercase flag typo warns" 0 golden_image=1 -- \
    "did you mean 'GOLDEN_IMAGE'" "finalize: skipped"

  # --help is a user-facing surface, not just syntax: it answers "which one do I
  # want" with the recipes and points at the canonical flag table. Asserted here
  # so a later rewrite can't quietly drop either. Must work without root.
  local h hrc hp
  h="$(bash "$HERE/provision/provision.sh" --help 2>&1)"; hrc=$?
  if [ "$hrc" = 0 ]; then ok "--help — exit 0"; else bad "--help — exit $hrc (want 0)"; fi
  for hp in "PROFILE=minimal" "INSTALL_DESKTOP=1" "GOLDEN_IMAGE=1" "APT_UPGRADE=1" \
            "--dry-run" "provision/README.md#flags"; do
    if grep -qF -e "$hp" <<<"$h"; then ok "--help — saw: $hp"; else bad "--help — MISSING: $hp"; fi
  done

  # F item 4: the runbook and the audit vocabulary used to be two hand-translated
  # languages. Now `verify S4` is the only thing to type — so the map has to stay
  # complete. Every S-id the runbook prints must resolve (S1 is the lint+dry tier
  # and deliberately resolves to "nothing to audit"); add a scenario, forget the
  # map, and this goes red instead of failing months later on a live box.
  local sid smap
  smap="$(cmd_scenarios 2>/dev/null | grep -oE '^ S[0-9]+' | tr -d ' ' | sort -u)"
  for sid in $smap; do
    if [ "$sid" = S1 ]; then
      if scenario_tokens S1 >/dev/null 2>&1; then bad "scenario map — S1 should have no tokens"
      else ok "scenario map — S1 correctly has no audit"; fi
    elif scenario_tokens "$sid" >/dev/null 2>&1; then ok "scenario map — $sid"
    else bad "scenario map — $sid is in the runbook with no verify tokens"; fi
  done
  if [ "$(scenario_tokens s4)" = "plain full desktop" ]; then ok "scenario map — s4 lowercase"
  else bad "scenario map — s4 lowercase did not expand"; fi
  if scenario_tokens S99 >/dev/null 2>&1; then bad "scenario map — S99 should be unknown"
  else ok "scenario map — unknown id rejected"; fi
  # The composition rules (F item 5) live in `scenarios` output; assert the
  # section is actually there, since it is the only place they are written down.
  # Capture first, THEN grep: `cmd_scenarios | grep -q` under `set -o pipefail`
  # is a race — grep -q exits on the first match, the writer takes SIGPIPE on
  # whatever it still had to print, and the pipeline reports 141. It flaked
  # about 1 run in 8 once the vocabulary grew past the matched line.
  local scen; scen="$(cmd_scenarios)"
  if grep -q "MODE (exactly one" <<<"$scen"; then ok "scenarios — composition rules present"
  else bad "scenarios — composition rules MISSING"; fi
  # ...and that they are ENFORCED, not merely printed. These exit before any
  # audit runs, so they are safe in the no-changes tier.
  local combo crc
  for combo in "plain copy" "full minimal" "plain golden-clone" "installsh full"; do
    # shellcheck disable=SC2086
    bash "$HERE/smoke-test.sh" verify $combo >/dev/null 2>&1; crc=$?
    # Exit 2 is "rejected before auditing". Merely asserting non-zero would ALSO
    # pass if the guard broke and a real audit ran and failed — a false green of
    # exactly the kind this suite exists to catch.
    if [ "$crc" = 2 ]; then ok "combo guard — '$combo' rejected (exit 2)"
    else bad "combo guard — '$combo' gave exit $crc (want 2 = rejected unaudited)"; fi
  done

  # ── the follow-up text's state branches (F items 8 + 10) ───────────────────
  local nst_home; nst_home="$(mktemp -d)"
  # The mise bullet's PATH line must reach the user LITERALLY — the heredoc is
  # unquoted, so an unescaped $PATH expands to the builder's PATH and a backtick
  # runs a command (both happened on first writing it).
  nst_case "follow-ups: full, no desktop" "$nst_home" -- \
    "desktop was installed here" "!GNOME's monospace font" \
    "Docker access for" "mise use -g node@lts" "mise use -g go@latest" \
    'export PATH="$HOME/.local/share/mise/shims:$PATH"'
  nst_case "follow-ups: full + desktop" "$nst_home" INSTALL_DESKTOP=1 -- \
    "GNOME's monospace font is already set to it" \
    "!desktop was installed here"
  nst_case "follow-ups: minimal" "$nst_home" PROFILE=minimal -- \
    "No Nerd Font on this box (PROFILE=minimal skips it)" \
    "!MesloLGS NF (Nerd Font) is installed system-wide"
  # Same no-font branch, other reason — and the reason must be the flag that
  # actually skipped step 36, because `verify` auto-detect reads it back.
  nst_case "follow-ups: headless" "$nst_home" HEADLESS=1 -- \
    "No Nerd Font on this box (HEADLESS=1 skips it)" \
    "re-provision without HEADLESS=1" \
    "!MesloLGS NF (Nerd Font) is installed system-wide"
  # The load-bearing half of item 10: the flag says what was ASKED FOR. On a
  # userns-restricted host step 25 soft-fails and leaves the box rootful, so
  # the setup recipe must still print.
  nst_case "follow-ups: rootless asked for, not up" "$nst_home" DOCKER_ROOTLESS=1 -- \
    "Docker access for" "!ALREADY set up"
  mkdir -p "$nst_home/.config/systemd/user" \
    && : > "$nst_home/.config/systemd/user/docker.service"
  nst_case "follow-ups: rootless actually up" "$nst_home" DOCKER_ROOTLESS=1 -- \
    "rootless is ALREADY set up" "docker info --format" \
    "!choose ONE" "!usermod -aG docker"
  # Both builds leave the newest kernel out, so both must tell the engineer to
  # upgrade and reboot — never "no action needed" (what the notes said until
  # 2026-10-08). Only the explanation differs by flag.
  nst_case "follow-ups: apt not upgraded (default)" "$nst_home" -- \
    "sudo apt update && sudo apt upgrade" "sudo reboot" "did NOT upgrade what" \
    "!ran 'apt-get upgrade'" "!no action needed"
  nst_case "follow-ups: apt upgraded" "$nst_home" APT_UPGRADE=1 -- \
    "sudo apt update && sudo apt upgrade" "sudo reboot" "ran 'apt-get upgrade' (APT_UPGRADE=1)" \
    "!did NOT upgrade what" "!no action needed"
  rm -rf "$nst_home"

  # ── the follow-ups are FIRST-RUN notes (owner, 2026-11-30) ────────────────
  # A monthly refresh used to rewrite ~/PROVISION-NEXT-STEPS.md and re-arm the
  # login notice every time. next_steps_wanted: yes on a first run (no lock), on
  # a golden build, and while the file is still there; no once it was deleted
  # after an earlier run. Driven with a scratch TARGET_HOME, like nst_case.
  _nsw() {  # <home> [VAR=val ...] — prints 0 (wanted) or 1
    local h="$1"; shift
    env "$@" DRY_RUN=1 PROVISION_USER="$(id -un)" bash -c \
      'source "$1"/provision/lib.sh >/dev/null 2>&1; TARGET_HOME="$2"; next_steps_wanted' _ "$HERE" "$h" >/dev/null 2>&1
    echo $?
  }
  local nw nw1 nw2 nw3 nw4; nw="$(mktemp -d)"
  nw1="$(_nsw "$nw")"                                   # fresh box
  : > "$nw/versions.lock"; nw2="$(_nsw "$nw")"          # re-run, notes deleted
  nw3="$(_nsw "$nw" GOLDEN_IMAGE=1)"                    # golden built on a clone
  : > "$nw/PROVISION-NEXT-STEPS.md"; nw4="$(_nsw "$nw")" # re-run, notes still pending
  if [ "$nw1" = 0 ] && [ "$nw2" = 1 ] && [ "$nw3" = 0 ] && [ "$nw4" = 0 ]; then
    ok "next_steps_wanted — first run yes; refresh after the notes were deleted no; golden yes; notes still pending yes"
  else bad "next_steps_wanted — first=$nw1 deleted=$nw2 golden=$nw3 pending=$nw4 (want 0/1/0/0)"; fi
  rm -rf "$nw"
  # Step 80 obeys the decision provision.sh exports, and provision.sh makes it
  # BEFORE the steps run (after step 85 every run would look like a re-run)
  # and gates its end-of-run print on the same answer.
  local s80y s80n
  s80y="$(env DRY_RUN=1 PROVISION_USER="$(id -un)" NEXT_STEPS_WANTED=1 bash "$HERE/provision/steps/80-next-steps.sh" 2>&1)"
  s80n="$(env DRY_RUN=1 PROVISION_USER="$(id -un)" NEXT_STEPS_WANTED=0 bash "$HERE/provision/steps/80-next-steps.sh" 2>&1)"
  if grep -qF 'write /' <<<"$s80y" && grep -qF 'PROVISION-NEXT-STEPS.md' <<<"$s80y" \
     && grep -qF 'Post-provision notes: skipped' <<<"$s80n" && ! grep -qF '[would]' <<<"$s80n"; then
    ok "step 80 — writes the notes + MOTD when wanted, touches nothing when not"
  else bad "step 80 — wanted: $(printf %.80s "$s80y" | tr '\n' ' ') | not wanted: $(printf %.80s "$s80n" | tr '\n' ' ')"; fi
  local pdec ploop pgate
  pdec="$(grep -n 'if next_steps_wanted; then NEXT_STEPS_WANTED=1' "$HERE/provision/provision.sh" | head -1 | cut -d: -f1)"
  ploop="$(grep -n 'for s in "\${STEPS\[@\]}"; do' "$HERE/provision/provision.sh" | head -1 | cut -d: -f1)"
  pgate="$(grep -c 'if \[ "\$NEXT_STEPS_WANTED" = 1 \]; then' "$HERE/provision/provision.sh")"
  if [ -n "$pdec" ] && [ -n "$ploop" ] && [ "$pdec" -lt "$ploop" ] && [ "$pgate" -ge 1 ]; then
    ok "provision.sh — decides next_steps_wanted before the steps run, and gates the end-of-run follow-ups on it"
  else bad "provision.sh — first-run decision at line ${pdec:-?} (steps loop ${ploop:-?}), print gates: $pgate"; fi

  # ── every step file is REGISTERED in provision.sh ─────────────────────────
  # provision.sh's STEPS array is hand-maintained, not a glob, so a new
  # steps/NN-*.sh is inert until it is added there — it shellchecks clean, it
  # dry-runs clean, and it simply never runs. (Caught exactly this while adding
  # 38-kitty.sh.) Assert both directions: no orphan file, no phantom entry.
  local sf sname
  for sf in "$HERE"/provision/steps/*.sh; do
    sname="$(basename "$sf")"
    if grep -qE "^[[:space:]]+$sname\$" "$HERE/provision/provision.sh"; then
      ok "step registered — $sname"
    else bad "step NOT in provision.sh's STEPS array (dead code) — $sname"; fi
  done
  while read -r sname; do
    [ -f "$HERE/provision/steps/$sname" ] \
      || bad "STEPS lists a step that does not exist — $sname"
  done < <(sed -n '/^STEPS=(/,/^)/p' "$HERE/provision/provision.sh" \
           | sed -n 's/^[[:space:]]*\([0-9][0-9]*-[a-z-]*\.sh\)[[:space:]]*$/\1/p')

  # ── CI actually runs both tiers, on BOTH hosts ─────────────────────────────
  # The tiers need no sudo, root or network precisely so they can gate a PR;
  # the two CI files are what cash that in. Deleting or renaming either breaks
  # nothing locally — this is the only thing that would notice. Comments are
  # stripped first (a prose mention of the command must not satisfy it).
  local wf tier wfcode
  for wf in .github/workflows/smoke.yml .gitlab-ci.yml; do
    if [ -f "$HERE/$wf" ]; then
      wfcode="$(grep -vE '^[[:space:]]*#' "$HERE/$wf")"
      for tier in lint dry; do
        if grep -qE "bash smoke-test\.sh ${tier}([^a-z]|\$)" <<<"$wfcode"; then
          ok "CI runs the $tier tier ($wf)"
        else bad "CI does NOT run the $tier tier — $wf has no 'bash smoke-test.sh $tier'"; fi
      done
    else bad "CI config missing — $wf"; fi
  done

  # Tracked docs must carry no commit SHAs. The public repo has no history
  # before its parentless root (re-exported 2026-10-08), so a "fixed in abc1234"
  # points at nothing a reader of this repo can open; the record that matters is
  # docs/DESIGN-NOTES.md, the full history is in the owner's private archive. Tracked *.md only — CLAUDE.local.md and the owner's
  # engineering log are untracked and keep their SHAs, which resolve in the
  # private archive.
  # Uppercase key fingerprints and 64-char sha256s are not matched.
  local mdf mdhit=0 mdbad
  while IFS= read -r mdf; do
    mdbad="$(grep -oE '\b[0-9a-f]{7,40}\b' "$HERE/$mdf" 2>/dev/null | grep -vE '^[0-9]+$' | sort -u | head -3)"
    [ -n "$mdbad" ] && { bad "docs — $mdf cites commit SHAs that do not resolve here: $(tr '\n' ' ' <<<"$mdbad")"; mdhit=1; }
  done < <(cd "$HERE" && git ls-files '*.md' 2>/dev/null)
  [ "$mdhit" = 0 ] && ok "docs — no tracked *.md cites a commit SHA (history lives in docs/DESIGN-NOTES.md)"
  # The two community files, and the one thing SECURITY.md must not lose: a
  # private report channel. An issue is the wrong place for a vulnerability in
  # a repo that installs software as root.
  if [ -s "$HERE/SECURITY.md" ] && [ -s "$HERE/CONTRIBUTING.md" ] \
     && grep -qi 'private vulnerability reporting' "$HERE/SECURITY.md" \
     && grep -q 'security/advisories/new' "$HERE/SECURITY.md"; then
    ok "docs — SECURITY.md (private reporting channel) and CONTRIBUTING.md are present"
  else bad "docs — SECURITY.md/CONTRIBUTING.md missing, or SECURITY.md lost its private channel"; fi
  # The design note is the one place in this repo the pre-export history survives.
  if [ -s "$HERE/docs/DESIGN-NOTES.md" ] && grep -q 'DESIGN-NOTES' "$HERE/CLAUDE.md" && grep -q 'DESIGN-NOTES' "$HERE/README.md"; then
    ok "docs — DESIGN-NOTES.md exists and both CLAUDE.md and README.md point at it"
  else bad "docs — DESIGN-NOTES.md missing, or the entry points no longer link it"; fi
  # ...and CLAUDE.md imports it (a line of its own), so Claude Code loads the
  # reasons and declined decisions in every session, not only when it happens
  # to open the file (owner's decision, 2026-10-17).
  if grep -qx '@docs/DESIGN-NOTES.md' "$HERE/CLAUDE.md"; then
    ok "docs — CLAUDE.md imports docs/DESIGN-NOTES.md (loaded every session)"
  else bad "docs — CLAUDE.md no longer imports docs/DESIGN-NOTES.md (@docs/DESIGN-NOTES.md on its own line)"; fi

  # ── versions.lock: emit + check, self-contained ────────────────────────────
  # No shims, no brew needed: every source is optional, so the emitter is valid
  # on this box AND on a bare CI runner (system + apt kinds at least). The
  # checker must report exactly what changed, in both directions, and stay
  # silent when nothing did — a drift report that lies is worse than none.
  local vl="$HERE/provision/versions-lock.sh" vlt vrc vout
  vlt="$(mktemp -d)"
  if bash "$vl" emit -o "$vlt/a.lock" >/dev/null 2>&1 \
     && grep -q '^system	kernel	' "$vlt/a.lock" && grep -q '^# generated: ' "$vlt/a.lock"; then
    ok "versions.lock — emit writes a parseable lock with the system kind"
  else bad "versions.lock — emit failed or produced no system kind"; fi
  # The header's provenance field: always present, honest when unresolvable.
  # The emitter runs as the TARGET USER, and git refuses a repo owned by
  # someone else — under cloud-init that is root-owned /opt/dotfiles, so the
  # field silently vanished from every cloud-provisioned box's lock (found live
  # on AWS, TODO K 2026-09-24). Step 85 now resolves it as root and hands it
  # down; "unknown" is recorded when nothing can.
  local vhdr
  vhdr="$(PROVISION_REPO_SHA=abc1234 bash "$vl" emit | sed -n 2p)"
  if grep -q 'repo: abc1234' <<<"$vhdr"; then ok "versions.lock — the header takes PROVISION_REPO_SHA (handed down by step 85 as root)"
  else bad "versions.lock — PROVISION_REPO_SHA ignored: $vhdr"; fi
  mkdir -p "$vlt/nogit" && cp "$vl" "$HERE/provision/boot-pkgs.sh" "$vlt/nogit/"
  vhdr="$(bash "$vlt/nogit/versions-lock.sh" emit 2>/dev/null | sed -n 2p)"
  if grep -q 'repo: unknown' <<<"$vhdr"; then ok "versions.lock — records 'repo: unknown' rather than dropping the field"
  else bad "versions.lock — no repo field when git cannot resolve one: $vhdr"; fi
  if grep -q 'PROVISION_REPO_SHA=' "$HERE/provision/steps/85-versions-lock.sh"; then
    ok "versions.lock — step 85 hands the repo SHA down to the user-context emit"
  else bad "versions.lock — step 85 no longer passes PROVISION_REPO_SHA; cloud-init locks lose provenance"; fi
  # Several installed versions of one name must be ONE row: check pairs rows on
  # (kind, name), so two rows made a lock disagree with itself (Gen-5, go 1.27.1
  # + 1.27.2). The merge is shared by every source — a fake mise AND a fake
  # flatpak (one app in both installations) on PATH keep this independent of
  # the box, and one emit serves every assertion below.
  mkdir -p "$vlt/fakebin"
  printf '%s\n' '#!/bin/sh' 'printf "Tool  Version  Source  Requested\ngo    1.27.2   ~/.config/mise/config.toml  latest\ngo    1.27.1\nnode  24.21.0  ~/.config/mise/config.toml  lts\ngo    1.9.0\ngo    1.27.2\n"' > "$vlt/fakebin/mise"
  printf '%s\n' '#!/bin/sh' 'printf "org.example.App\t1.1\norg.example.App\t1.0\n"' > "$vlt/fakebin/flatpak"
  chmod +x "$vlt/fakebin/mise" "$vlt/fakebin/flatpak"
  local vemit vmise vflat vdup
  vemit="$(PATH="$vlt/fakebin:$PATH" bash "$vl" emit 2>/dev/null)"
  vmise="$(grep '^mise' <<<"$vemit" | tr '\t' ' ' | tr '\n' '|')"
  vflat="$(grep '^flatpak' <<<"$vemit" | tr '\t' ' ' | tr '\n' '|')"
  vdup="$(grep -v '^#' <<<"$vemit" | cut -f1,2 | LC_ALL=C sort | uniq -d)"
  if [ "$vmise" = "mise go 1.9.0,1.27.1,1.27.2|mise node 24.21.0|" ] && [ "$vflat" = "flatpak org.example.App 1.0,1.1|" ] && [ -z "$vdup" ]; then
    ok "versions.lock — one row per name from any source, versions de-duplicated and comma-joined in version order"
  else bad "versions.lock — rows wrong or duplicated: mise=[$vmise] flatpak=[$vflat] dup=[$vdup]"; fi
  printf '%s\n' "$vemit" > "$vlt/multi.lock"
  vout="$(PATH="$vlt/fakebin:$PATH" bash "$vl" check "$vlt/multi.lock" 2>&1)"; vrc=$?
  if [ "$vrc" = 0 ] && grep -q '^no drift' <<<"$vout"; then ok "versions.lock — a lock with multi-version names checks clean against its own box"
  else bad "versions.lock — multi-version self-check gave exit $vrc: $vout"; fi
  # No local path may reach the lock: a mise `path:` version names a home dir.
  mkdir -p "$vlt/fakepath"
  printf '%s\n' '#!/bin/sh' 'printf "Tool Version\nnode path:/home/someone/src/node\ngo /opt/go-custom\n"' > "$vlt/fakepath/mise"
  chmod +x "$vlt/fakepath/mise"
  vout="$(PATH="$vlt/fakepath:$PATH" bash "$vl" emit 2>/dev/null | grep '^mise' | tr '\t' ' ' | tr '\n' '|')"
  if [ "$vout" = "mise go <local>|mise node path:<local>|" ]; then ok "versions.lock — a version that is a local path is recorded as <local>, never the path"
  else bad "versions.lock — a local path reached the lock: [$vout]"; fi
  # rustup's OWN version is a row, not only the toolchain it manages: pins.sh
  # pins the installer, and rustup can update itself past it. A fake HOME with
  # fake rustup/rustc/cargo keeps this independent of the box (CI has none);
  # rustup's real --version also prints an info line on stderr, mimicked here.
  mkdir -p "$vlt/rhome/.cargo/bin"
  printf '%s\n' '#!/bin/sh' 'case "$1" in --version) echo "rustup 9.8.7 (0000000 2026-01-01)"; echo "info: this is the version for the rustup toolchain manager" >&2 ;; show) echo "stable-x-unknown-linux-gnu (default)" ;; esac' > "$vlt/rhome/.cargo/bin/rustup"
  printf '%s\n' '#!/bin/sh' 'echo "rustc 1.2.3 (0000000 2026-01-01)"' > "$vlt/rhome/.cargo/bin/rustc"
  printf '%s\n' '#!/bin/sh' 'echo "cargo 1.2.4 (0000000 2026-01-01)"' > "$vlt/rhome/.cargo/bin/cargo"
  chmod +x "$vlt/rhome/.cargo/bin/rustup" "$vlt/rhome/.cargo/bin/rustc" "$vlt/rhome/.cargo/bin/cargo"
  vout="$(HOME="$vlt/rhome" PATH="/usr/bin:/bin" bash "$vl" emit 2>/dev/null | grep '^rustup' | tr '\t' ' ' | tr '\n' '|')"
  if [ "$vout" = "rustup cargo 1.2.4|rustup rustc 1.2.3|rustup rustup 9.8.7|rustup toolchain stable-x-unknown-linux-gnu|" ]; then
    ok "versions.lock — records rustup's own version beside the toolchain, rustc and cargo"
  else bad "versions.lock — rustup rows wrong: [$vout]"; fi
  # A lock written BEFORE the merge rule (one row per version) must compare
  # clean too, not as "2 changed" for one tool.
  { grep -v '^mise	go	' "$vlt/multi.lock"; printf 'mise\tgo\t1.27.2\nmise\tgo\t1.9.0\nmise\tgo\t1.27.1\n'; } > "$vlt/oldfmt.lock"
  vout="$(PATH="$vlt/fakebin:$PATH" bash "$vl" check "$vlt/oldfmt.lock" 2>&1)"; vrc=$?
  if [ "$vrc" = 0 ] && grep -q '^no drift' <<<"$vout"; then ok "versions.lock — an old one-row-per-version lock is merged before comparing: no drift"
  else bad "versions.lock — old-format lock gave exit $vrc: $vout"; fi
  # `check` must compare in the collation its inputs are sorted in (bytes). Under
  # en_US.UTF-8 `join` ignored "-" and "." and silently paired the wrong rows:
  # names that differ only by punctuation, from a fake mise so the live side is
  # known. Truth: ab changed, a.c added, nothing removed.
  mkdir -p "$vlt/fakepunct"
  printf '%s\n' '#!/bin/sh' 'printf "Tool Version\na-b 1\nab 1\na.c 1\nac 1\n"' > "$vlt/fakepunct/mise"
  chmod +x "$vlt/fakepunct/mise"
  PATH="$vlt/fakepunct:$PATH" bash "$vl" emit 2>/dev/null \
    | sed -e '/^mise	a\.c	/d' -e 's/^\(mise	ab	\).*/\10/' > "$vlt/punct.lock"
  if locale -a 2>/dev/null | grep -qix 'en_US\.utf-\?8'; then
    vout="$(PATH="$vlt/fakepunct:$PATH" LC_ALL=en_US.UTF-8 bash "$vl" check "$vlt/punct.lock" 2>&1)"
    if grep -q '1 changed, 1 added, 0 removed' <<<"$vout" && grep -q 'changed  mise/ab ' <<<"$vout" \
       && grep -q 'added    mise/a\.c ' <<<"$vout" && ! grep -q 'not sorted\|not in sorted order' <<<"$vout"; then
      ok "versions.lock — check pairs rows in byte order, whatever the caller's locale (en_US.UTF-8)"
    else bad "versions.lock — wrong drift under en_US.UTF-8: $(grep -E '^drift|mise/|sorted' <<<"$vout" | tr '\n' ' ')"; fi
  else skip "versions.lock — locale en_US.UTF-8 not installed here; the collation test needs it"; fi
  # A lock with no data rows: everything on the box is "added", nothing is
  # "removed" — no phantom "removed /" from an empty line.
  head -2 "$vlt/a.lock" > "$vlt/empty.lock"
  vout="$(bash "$vl" check "$vlt/empty.lock" 2>&1)"
  if grep -q ' 0 removed' <<<"$vout" && ! grep -q 'removed  /' <<<"$vout"; then ok "versions.lock — a lock with no rows reports no phantom 'removed /'"
  else bad "versions.lock — empty lock: $(grep -E '^drift|removed  /' <<<"$vout" | tr '\n' ' ')"; fi
  vout="$(bash "$vl" check "$vlt/a.lock" 2>&1)"; vrc=$?
  if [ "$vrc" = 0 ] && grep -q '^no drift' <<<"$vout"; then ok "versions.lock — check against its own emit: no drift, exit 0"
  else bad "versions.lock — self-check gave exit $vrc: $vout"; fi
  # Mutate: change the kernel's version, drop the arch line, add a phantom.
  sed -e 's/^\(system	kernel	\).*/\1x.y.z-mutated/' -e '/^system	arch	/d' "$vlt/a.lock" > "$vlt/b.lock"
  printf 'brew\tphantom\t0.0\n' >> "$vlt/b.lock"
  vout="$(bash "$vl" check "$vlt/b.lock" 2>&1)"; vrc=$?
  if [ "$vrc" = 1 ] && grep -q '1 changed, 1 added, 1 removed' <<<"$vout" \
     && grep -q 'changed  system/kernel' <<<"$vout" && grep -q 'added    system/arch' <<<"$vout" \
     && grep -q 'removed  brew/phantom' <<<"$vout"; then
    ok "versions.lock — check reports changed/added/removed exactly, exit 1"
  else bad "versions.lock — mutated check gave exit $vrc: $vout"; fi
  bash "$vl" check "$vlt/does-not-exist" >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ]; then ok "versions.lock — missing lock is exit 2 (error, not drift)"
  else bad "versions.lock — missing lock gave exit $vrc"; fi
  # --ignore-boot: the running kernel and the kernel/bootloader apt rows are
  # Ubuntu's, not provisioning's. A lock with a different kernel and a kernel
  # meta this box lacks must be drift plainly and NO drift with the flag —
  # and the flag must not blanket-ignore: a brew phantom stays drift.
  sed -e 's/^\(system	kernel	\).*/\1x.y.z-mutated/' "$vlt/a.lock" > "$vlt/c.lock"
  printf 'apt\tlinux-generic-hwe-24.04\t0.0-mutated\napt\tshim-signed\t0.0-mutated\n' >> "$vlt/c.lock"
  bash "$vl" check "$vlt/c.lock" --brief >/dev/null 2>&1; vrc=$?
  vout="$(bash "$vl" check "$vlt/c.lock" --brief --ignore-boot 2>&1)"; local vrc2=$?
  if [ "$vrc" = 1 ] && [ "$vrc2" = 0 ] && grep -q 'boot rows ignored' <<<"$vout"; then
    ok "versions.lock — check --ignore-boot: kernel + boot-package rows are not drift (plain: exit 1, flag: exit 0)"
  else bad "versions.lock — --ignore-boot gave plain=$vrc flag=$vrc2: $vout"; fi
  printf 'brew\tphantom\t0.0\n' >> "$vlt/c.lock"
  bash "$vl" check "$vlt/c.lock" --brief --ignore-boot >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 1 ]; then ok "versions.lock — --ignore-boot ignores ONLY boot rows (a brew phantom is still drift)"
  else bad "versions.lock — --ignore-boot swallowed a non-boot drift (exit $vrc)"; fi
  bash "$vl" check "$vlt/a.lock" --bogus >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ]; then ok "versions.lock — unknown check option is exit 2"
  else bad "versions.lock — unknown check option gave exit $vrc"; fi
  # Option order is free: `check --brief LOCK` must not read --brief as the path.
  if bash "$vl" check --brief --ignore-boot "$vlt/a.lock" >/dev/null 2>&1 \
     && bash "$vl" check "$vlt/a.lock" --ignore-boot --brief >/dev/null 2>&1; then
    ok "versions.lock — check accepts options before or after the lock path"
  else bad "versions.lock — check is position-sensitive about its options"; fi
  bash "$vl" check >/dev/null 2>&1; vrc=$?
  bash "$vl" check "$vlt/a.lock" "$vlt/a.lock" >/dev/null 2>&1; local vrc3=$?
  if [ "$vrc" = 2 ] && [ "$vrc3" = 2 ]; then ok "versions.lock — check with no lock, or two, is exit 2"
  else bad "versions.lock — check arg-count errors gave $vrc / $vrc3"; fi
  # One owner for "boot package": step 10's deny list and the lock's --ignore-boot
  # both source provision/boot-pkgs.sh, and the predicate says what it must.
  if grep -q 'source "\$PROVISION_DIR/boot-pkgs.sh"' "$HERE/provision/lib.sh" \
     && grep -q 'source "\$HERE/boot-pkgs.sh"' "$vl" \
     && grep -q 'is_boot_pkg "\$1" && return 0' "$HERE/provision/steps/10-apt.sh"; then
    ok "boot-pkgs.sh — sourced by lib.sh (step 10) and versions-lock.sh; is_denied delegates to it"
  else bad "boot-pkgs.sh — step 10 and versions-lock.sh no longer share one boot-package definition"; fi
  if ( source "$HERE/provision/boot-pkgs.sh"; is_boot_pkg linux-generic-hwe-24.04 && is_boot_pkg linux-image-7.0.0-31-generic \
       && is_boot_pkg grub-efi-arm64-signed && is_boot_pkg shim-signed && is_boot_pkg efibootmgr \
       && ! is_boot_pkg curl && ! is_boot_pkg util-linux && ! is_boot_pkg flatpak ); then
    ok "boot-pkgs.sh — is_boot_pkg: kernel/grub/shim/efibootmgr yes; curl/util-linux/flatpak no"
  else bad "boot-pkgs.sh — is_boot_pkg misclassifies"; fi
  # A broken dpkg must stop emit and check, never produce a lock with missing
  # packages. dpkg-query answers 1 for "not installed" AND for "broken", so the
  # old per-package loop turned a failure into "absent" (round-2 review); and a
  # one-off health probe did not help, because the probe can pass while the
  # queries that produce the rows fail (round-3 review). Both shapes tested:
  local dshim; dshim="$(mktemp -d)"
  cp "$vlt/a.lock" "$vlt/keep.lock"
  #  (1) always failing
  printf '#!/bin/sh\nexit 9\n' > "$dshim/dpkg-query"; chmod +x "$dshim/dpkg-query"
  PATH="$dshim:$PATH" bash "$vl" emit -o "$vlt/broken.lock" >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ] && [ ! -e "$vlt/broken.lock" ]; then
    ok "versions.lock — a broken dpkg-query stops emit (exit 2, no lock written)"
  else bad "versions.lock — broken dpkg-query gave exit $vrc$([ -e "$vlt/broken.lock" ] && echo ', and a lock was written')"; fi
  #  (2) the reviewers' shim: answers a `-W dpkg` health probe, fails everything else
  printf '#!/bin/sh\n[ "$*" = "-W dpkg" ] && exit 0\nexit 9\n' > "$dshim/dpkg-query"
  PATH="$dshim:$PATH" bash "$vl" emit -o "$vlt/keep.lock" >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ] && cmp -s "$vlt/keep.lock" "$vlt/a.lock"; then
    ok "versions.lock — dpkg failing AFTER a health check still stops emit, and the previous lock is kept"
  else bad "versions.lock — post-probe dpkg failure gave exit $vrc$(cmp -s "$vlt/keep.lock" "$vlt/a.lock" || echo ', and the previous lock was overwritten')"; fi
  PATH="$dshim:$PATH" bash "$vl" check "$vlt/a.lock" --brief >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ]; then ok "versions.lock — check with a failing dpkg is an error (exit 2), not drift"
  else bad "versions.lock — check with a failing dpkg gave exit $vrc (want 2; 1 means it called it drift)"; fi
  #  `emit -o` with no file name is a usage error (exit 2) — it used to loop
  #  forever, because `shift 2` fails when only one argument is left.
  timeout 10 bash "$vl" emit -o >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ]; then ok "versions.lock — a bare 'emit -o' is a usage error (exit 2), not a hang"
  else bad "versions.lock — bare 'emit -o' gave exit $vrc (124 = it hung)"; fi
  #  emit -o writes EXACTLY its target (round-4 review): a symlink to a
  #  directory used to swallow the file (exit 0, file inside the dir); a real
  #  directory must be an error, with no temp file left behind.
  mkdir -p "$vlt/tgt"; ln -sfn "$vlt/tgt" "$vlt/link.lock"
  bash "$vl" emit -o "$vlt/link.lock" >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 0 ] && [ -f "$vlt/link.lock" ] && [ ! -L "$vlt/link.lock" ] && [ -z "$(ls -A "$vlt/tgt")" ]; then
    ok "versions.lock — emit onto a symlink-to-dir replaces the link with the lock file"
  else bad "versions.lock — symlink-to-dir target: exit $vrc, link=$([ -L "$vlt/link.lock" ] && echo kept || echo gone), dir has: $(ls -A "$vlt/tgt" | tr '\n' ' ')"; fi
  mkdir -p "$vlt/dir.lock"
  bash "$vl" emit -o "$vlt/dir.lock" >/dev/null 2>&1; vrc=$?
  if [ "$vrc" = 2 ] && [ -z "$(find "$vlt" -maxdepth 2 -name '*.tmp.*')" ]; then
    ok "versions.lock — emit onto an existing directory is an error (exit 2), no temp file left"
  else bad "versions.lock — directory target gave exit $vrc$([ -n "$(find "$vlt" -maxdepth 2 -name '*.tmp.*')" ] && echo ', temp file left')"; fi
  #  (3) ONE read of the dpkg database per emit, so the apt and deb rows always
  #      describe the same moment (round-4 review: two reads could straddle a
  #      package change and produce a lock that never existed).
  if [ -x /usr/bin/dpkg-query ]; then
    printf '#!/bin/sh\necho x >> "%s/calls"\nexec /usr/bin/dpkg-query "$@"\n' "$dshim" > "$dshim/dpkg-query"
    : > "$dshim/calls"
    PATH="$dshim:$PATH" bash "$vl" emit >/dev/null 2>&1
    if [ "$(wc -l < "$dshim/calls")" = 1 ]; then ok "versions.lock — emit reads the dpkg database exactly once"
    else bad "versions.lock — emit read the dpkg database $(wc -l < "$dshim/calls") times (want 1)"; fi
  else skip "versions.lock single dpkg read (no /usr/bin/dpkg-query)"; fi
  rm -rf "$dshim"

  # ── provenance is fail-closed for a golden (external review, 2026-09-25) ───
  # `repo: unknown` and `repo: <sha> (dirty)` used to be annotations nobody
  # consumed: check strips the header, v_core only tests the lock is non-empty.
  # So a golden could be captured with no traceable commit while the repo claims
  # "this commit produced this image". Three gates now, all three guarded.
  #
  # (a) provision.sh refuses EARLY under GOLDEN_IMAGE. Early matters: step 85 is
  # second to last, so failing there costs a whole build. Runnable without root
  # because the gate sits ahead of the is_root check, and it changes nothing.
  local gt gout grc
  # Every tracked path, at its WORKING-TREE content. Two traps here, both hit
  # while writing this: a partial copy makes step 36 soft_fail on the missing
  # vendored font dir, which under STRICT aborts and looks exactly like the gate
  # firing; and `git archive HEAD` copies the COMMITTED scripts, so the test
  # silently exercises HEAD instead of the change under test — green as soon as
  # you commit, having never tested anything.
  gt="$(mktemp -d)"
  ( cd "$HERE" && git ls-files -z | tar --null -T - -cf - ) 2>/dev/null | tar -x -C "$gt" 2>/dev/null
  ( cd "$gt" && git init -q && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm x ) >/dev/null 2>&1
  printf '\n# dirty\n' >> "$gt/provision/lib.sh"
  gout="$(cd "$gt" && GOLDEN_IMAGE=1 PROVISION_USER="$(id -un)" bash provision/provision.sh 2>&1)"; grc=$?
  if [ "$grc" != 0 ] && grep -q 'uncommitted changes' <<<"$gout"; then
    ok "golden provenance — a dirty checkout is REFUSED before any step runs"
  else bad "golden provenance — dirty tree gave exit $grc: $(printf %.200s "$gout")"; fi
  # An UNTRACKED file must count too: step 36 copies every fonts/MesloLGS-NF/*.ttf,
  # so an extra untracked font changes the image while HEAD looks clean.
  # `git diff --quiet HEAD` missed that (round-2 review).
  git -C "$gt" checkout -q -- provision/lib.sh
  : > "$gt/fonts/MesloLGS-NF/untracked-extra.ttf"
  gout="$(cd "$gt" && GOLDEN_IMAGE=1 PROVISION_USER="$(id -un)" bash provision/provision.sh 2>&1)"; grc=$?
  if [ "$grc" != 0 ] && grep -q 'uncommitted changes' <<<"$gout"; then
    ok "golden provenance — an UNTRACKED file is refused too (not only tracked edits)"
  else bad "golden provenance — untracked file gave exit $grc: $(printf %.200s "$gout")"; fi
  gout="$(cd "$gt" && GOLDEN_IMAGE=1 PROVISION_USER="$(id -un)" bash provision/provision.sh --dry-run 2>&1)"; grc=$?
  if [ "$grc" = 0 ] && grep -q 'a real run would refuse' <<<"$gout"; then
    ok "golden provenance — --dry-run only WARNS (previewing from a dirty tree is normal)"
  else bad "golden provenance — dry run gave exit $grc / no warning"; fi
  rm -f "$gt/fonts/MesloLGS-NF/untracked-extra.ttf"
  # Three more ways a tree only LOOKED clean (round-3 review), each refused:
  _golden_refuses() {   # <label> — run the real (non-dry) gate in $gt, expect a refusal
    gout="$(cd "$gt" && GOLDEN_IMAGE=1 PROVISION_USER="$(id -un)" bash provision/provision.sh 2>&1)"; grc=$?
    if [ "$grc" != 0 ] && grep -q 'uncommitted changes' <<<"$gout"; then ok "golden provenance — $1 is refused"
    else bad "golden provenance — $1 gave exit $grc: $(printf %.160s "$gout")"; fi
  }
  #  - an IGNORED file that the image would still copy (whole-dir .config/nvim)
  : > "$gt/.config/nvim/lazy-lock.json"
  _golden_refuses "an ignored-but-copied file (.config/nvim/lazy-lock.json)"
  rm -f "$gt/.config/nvim/lazy-lock.json"
  #  - status.showUntrackedFiles=no hiding an untracked font
  git -C "$gt" config status.showUntrackedFiles no
  : > "$gt/fonts/MesloLGS-NF/untracked-extra.ttf"
  _golden_refuses "an untracked file hidden by status.showUntrackedFiles=no"
  rm -f "$gt/fonts/MesloLGS-NF/untracked-extra.ttf"; git -C "$gt" config --unset status.showUntrackedFiles
  #  - git status itself failing (corrupt index) — it prints nothing, so it
  #    used to read as clean
  #  - index flags that make git status look away from an edited file
  #    (round-4 review): assume-unchanged, and skip-worktree (sparse checkouts
  #    set it without anyone meaning harm)
  printf '\n-- probe\n' >> "$gt/.config/nvim/init.lua"
  git -C "$gt" update-index --assume-unchanged .config/nvim/init.lua
  _golden_refuses "an edited file marked assume-unchanged"
  git -C "$gt" update-index --no-assume-unchanged .config/nvim/init.lua
  git -C "$gt" update-index --skip-worktree .config/nvim/init.lua
  _golden_refuses "an edited file marked skip-worktree"
  git -C "$gt" update-index --no-skip-worktree .config/nvim/init.lua
  git -C "$gt" checkout -q -- .config/nvim/init.lua
  # Control: a truly clean tree must get PAST the gate (it then stops at the
  # root check, since this tier is not root). Without this, a gate that refused
  # everything would pass every assertion above.
  gout="$(cd "$gt" && GOLDEN_IMAGE=1 PROVISION_USER="$(id -un)" bash provision/provision.sh 2>&1)"
  if ! grep -q 'uncommitted changes' <<<"$gout" && grep -q 'Run with sudo/root' <<<"$gout"; then
    ok "golden provenance — a clean checkout passes the gate (control)"
  else bad "golden provenance — the gate refused a CLEAN tree: $(printf %.160s "$gout")"; fi
  printf 'garbage' > "$gt/.git/index"
  _golden_refuses "a failing git status (corrupt index)"
  rm -rf "$gt"
  # (b) step 85 is the backstop for the non-golden and got-dirty-mid-run cases.
  if grep -q 'soft_fail "cannot resolve the repo commit' "$HERE/provision/steps/85-versions-lock.sh" \
     && grep -q 'soft_fail "the repo at .* uncommitted changes' "$HERE/provision/steps/85-versions-lock.sh"; then
    ok "golden provenance — step 85 soft_fails on an unresolvable OR dirty repo"
  else bad "golden provenance — step 85 no longer soft_fails on bad provenance"; fi
  # (c) the SHA is recorded in full. A shallow cloud-init clone cannot know an
  # abbreviation is unique in a history it does not have.
  if grep -q 'rev-parse HEAD' "$HERE/provision/steps/85-versions-lock.sh" \
     && ! grep -q 'rev-parse --short' "$HERE/provision/steps/85-versions-lock.sh"; then
    ok "golden provenance — step 85 records the full 40-hex commit, not an abbreviation"
  else bad "golden provenance — step 85 records an abbreviated SHA"; fi
  # (d) and the clone audit ASSERTS the shape rather than mere presence.
  if sed -n "/^v_golden_clone() {/,/^}/p" "$HERE/tests/verify.sh" | grep -q 'traceable commit'; then
    ok "golden provenance — v_golden_clone asserts the repo: field's shape"
  else bad "golden provenance — v_golden_clone does not assert provenance"; fi

  # No PII: the lock must carry no username, hostname or home path.
  if grep -qE "$(id -un)|$(hostname)|$HOME" "$vlt/a.lock"; then bad "versions.lock — emit leaked a username/hostname/path"
  else ok "versions.lock — no username, hostname or home path in the lock"; fi
  rm -rf "$vlt"

  # ── supply chain (TODO J): nothing executes from a moving branch ──────────
  # The assertion that keeps J true: no `curl … | sh|bash` pipeline and no raw
  # `git clone` anywhere code runs during provisioning. Comment-stripped, so a
  # prose mention (like the ones in pins.sh's header) cannot satisfy or trip it.
  local jf jcode jhit=0
  for jf in provision/steps/*.sh provision/lib.sh provision/pins.sh install.sh; do
    jcode="$(grep -vE '^[[:space:]]*#' "$HERE/$jf")"
    if grep -qE 'curl[^|#]*\|[[:space:]]*(sh|bash)\b' <<<"$jcode"; then bad "supply chain — curl|sh pipeline in $jf"; jhit=1; fi
    if grep -qE '\bgit clone\b' <<<"$jcode"; then bad "supply chain — raw git clone in $jf (use clone_pinned)"; jhit=1; fi
  done
  [ "$jhit" = 0 ] && ok "supply chain — no curl|sh pipeline and no raw git clone in any install path"
  # The helper contract, enforced: apt only through apt_get/apt_install. A bare
  # apt-get is not just dry-run-blind — it is INTERACTIVE. finalize's bare
  # `apt-get autoremove` hung the Gen-4 build on needrestart's dialog (stdin
  # was /dev/null) once APT_UPGRADE=1 had left a newer kernel installed than
  # the one running (2026-09-13).
  local af ahit=0
  for af in provision/steps/*.sh; do
    # Command position only: line start or after && || ; | { ( — optionally
    # prefixed by $SUDO/sudo. Not the word inside a soft_fail/would message.
    if grep -vE '^[[:space:]]*#' "$HERE/$af" | grep -qE '(^|&&|\|\||;|\||\{|\()[[:space:]]*(\$SUDO |sudo )?apt-get[[:space:]]'; then
      bad "helper contract — bare apt-get in $af (use apt_get / apt_install)"; ahit=1; fi
  done
  [ "$ahit" = 0 ] && ok "helper contract — no bare apt-get in any step"
  # rustup's binary dispatches on its own filename (rustup-init = installer; any
  # other name = toolchain proxy that does nothing). A mktemp name verified fine
  # and silently did nothing in the J rehearsal — so the target must literally
  # end in /rustup-init.
  if grep -vE '^[[:space:]]*#' "$HERE/provision/steps/35-rust.sh" | grep -q 'fetch_pinned .*/rustup-init\\"'; then
    ok "step 35 — rustup-init is downloaded under its own name (argv[0] dispatch)"
  else bad "step 35 — rustup-init download target is not named rustup-init"; fi
  # Every pin has the shape it claims: 40-hex commits, 64-hex sha256.
  local pk pv
  while IFS='=' read -r pk pv; do
    pv="${pv%%[[:space:]]*}"; pv="${pv%%#*}"
    case "$pk" in
      *_SHA|*_COMMIT) [[ "$pv" =~ ^[0-9a-f]{40}$ ]] && ok "pin $pk is a 40-hex commit" || bad "pin $pk is not a 40-hex commit: '$pv'" ;;
      *_SHA256*)      [[ "$pv" =~ ^[0-9a-f]{64}$ ]] && ok "pin $pk is a sha256" || bad "pin $pk is not a sha256: '$pv'" ;;
    esac
  done < <(grep -E '^[A-Za-z0-9_]+=' "$HERE/provision/pins.sh")
  # The helpers, functionally and without network: a local bare repo with two
  # commits for clone_pinned, a file:// URL for fetch_pinned. Both the happy
  # path and the refusal are asserted — a verifier that cannot fail is décor.
  local jt jsha1 jsha2 jout
  jt="$(mktemp -d)"
  git -C "$jt" init -q -b master src && ( cd "$jt/src" && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m one && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m two )
  git -C "$jt/src" config uploadpack.allowReachableSHA1InWant true   # GitHub allows this; a local repo must opt in
  jsha1="$(git -C "$jt/src" rev-parse HEAD~1)"; jsha2="$(git -C "$jt/src" rev-parse HEAD)"
  if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "$jsha1" "$jt/dst" >/dev/null 2>&1 \
     && [ "$(git -C "$jt/dst" rev-parse HEAD)" = "$jsha1" ] && [ "$(git -C "$jt/dst" rev-list --count HEAD)" = 1 ]; then
    ok "clone_pinned — checks out exactly the pinned commit, shallow, detached (not $jsha2)"
  else bad "clone_pinned — did not land on the pinned commit"; fi
  if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "0000000000000000000000000000000000000000" "$jt/dst2" >/dev/null 2>&1; then
    bad "clone_pinned — accepted an unreachable commit"
  else ok "clone_pinned — refuses an unreachable commit"; fi
  if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "not-a-sha" "$jt/dst3" >/dev/null 2>&1; then
    bad "clone_pinned — accepted a malformed pin"
  else ok "clone_pinned — refuses a malformed pin"; fi
  # Convergence (2026-09-21): a pin bump must reach EXISTING checkouts on the
  # next run, and `omz update` drift must be undone by it — while untracked
  # content (~/.oh-my-zsh/custom/) survives and a non-checkout dir is never
  # wiped. Three states on the same dst: at the pin (no-op, no fetch — proven
  # by pointing origin at a dead path), at another commit (moved), not a repo
  # (refused, content intact).
  mkdir -p "$jt/dst/custom" && printf 'mine\n' > "$jt/dst/custom/keep"
  git -C "$jt/dst" remote set-url origin "$jt/nowhere"
  if bash "$HERE/provision/pins.sh" clone_pinned "$jt/nowhere" "$jsha1" "$jt/dst" >/dev/null 2>&1 \
     && [ "$(git -C "$jt/dst" rev-parse HEAD)" = "$jsha1" ]; then
    ok "clone_pinned — a checkout already at the pin is a no-op (no fetch: origin was dead)"
  else bad "clone_pinned — re-run at the pin was not a silent no-op"; fi
  git -C "$jt/dst" remote set-url origin "$jt/src"
  if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "$jsha2" "$jt/dst" >/dev/null 2>&1 \
     && [ "$(git -C "$jt/dst" rev-parse HEAD)" = "$jsha2" ] && [ "$(cat "$jt/dst/custom/keep")" = mine ]; then
    ok "clone_pinned — moves an existing checkout to a bumped pin, untracked custom/ kept"
  else bad "clone_pinned — did not converge an existing checkout to the new pin (or lost untracked files)"; fi
  mkdir -p "$jt/plain" && printf 'x\n' > "$jt/plain/file"
  if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "$jsha1" "$jt/plain" >/dev/null 2>&1; then
    bad "clone_pinned — replaced a non-checkout directory"
  elif [ -f "$jt/plain/file" ]; then ok "clone_pinned — refuses a non-empty non-checkout dir and leaves it intact"
  else bad "clone_pinned — refused but WIPED the non-checkout dir"; fi
  # omz_reminder_reset (2026-11-30). On a pinned checkout (detached, no local
  # master) omz's 30-day reminder never restarted, so once due it printed at
  # every shell start, forever. The helper writes omz's own format and refuses
  # a dir that is not an omz checkout; every update act must call it — a
  # forgotten call shows up only 30 days later, so each site is asserted.
  local ot oday; ot="$(mktemp -d)"; oday="LAST_EPOCH=$(( $(date +%s) / 86400 ))"
  mkdir -p "$ot/fake" && : > "$ot/fake/oh-my-zsh.sh"
  if bash "$HERE/provision/pins.sh" omz_reminder_reset "$ot/fake" >/dev/null 2>&1 \
     && [ "$(cat "$ot/fake/cache/.zsh-update")" = "$oday" ]; then
    ok "omz_reminder_reset — writes today's LAST_EPOCH to cache/.zsh-update, omz's own format"
  else bad "omz_reminder_reset — did not write '$oday' to cache/.zsh-update"; fi
  mkdir -p "$ot/plain"
  if bash "$HERE/provision/pins.sh" omz_reminder_reset "$ot/plain" >/dev/null 2>&1 || [ -e "$ot/plain/cache" ]; then
    bad "omz_reminder_reset — wrote into a dir that is not an oh-my-zsh checkout"
  else ok "omz_reminder_reset — refuses a dir that is not an oh-my-zsh checkout and writes nothing"; fi
  # `bump omz` restarts the clock, for real and offline: `git ls-remote` works
  # on a local path, so the actual _bump_clone runs against a scratch "omz"
  # repo (two commits holding oh-my-zsh.sh) and a scratch checkout at the old
  # pin. Converge → clock restarted; --check → not touched; already at
  # upstream → still restarted (the bump is the review the reminder asks for).
  git -C "$ot" init -q -b master src && ( cd "$ot/src" && : > oh-my-zsh.sh && git add oh-my-zsh.sh \
    && git -c user.name=t -c user.email=t@t commit -qm one && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m two )
  git -C "$ot/src" config uploadpack.allowReachableSHA1InWant true
  local osha1 osha2 obc ock oat
  osha1="$(git -C "$ot/src" rev-parse HEAD~1)"; osha2="$(git -C "$ot/src" rev-parse HEAD)"
  cp "$HERE/provision/pins.sh" "$ot/pins.sh"
  ( source "$ot/pins.sh"; _pin_set OMZ_SHA "$osha1" "test" ) \
    && bash "$HERE/provision/pins.sh" clone_pinned "$ot/src" "$osha1" "$ot/omz" >/dev/null 2>&1
  ( cd "$ot" && bash -c 'source ./pins.sh; CHECK=1; _bump_clone omz OMZ_SHA "$1" "$2"' _ "$ot/src" "$ot/omz" ) >/dev/null 2>&1
  ock=no; [ -e "$ot/omz/cache/.zsh-update" ] && ock=yes
  ( cd "$ot" && bash -c 'source ./pins.sh; CHECK=0; _bump_clone omz OMZ_SHA "$1" "$2"' _ "$ot/src" "$ot/omz" ) >/dev/null 2>&1; obc=$?
  local oconv=no; [ "$(git -C "$ot/omz" rev-parse HEAD)" = "$osha2" ] && [ "$(cat "$ot/omz/cache/.zsh-update" 2>/dev/null)" = "$oday" ] && oconv=yes
  rm -f "$ot/omz/cache/.zsh-update"
  # --check at upstream is the one path where a check run reaches the clock
  # code at all (with news it returns before converging) — so test it there.
  ( cd "$ot" && bash -c 'source ./pins.sh; CHECK=1; _bump_clone omz OMZ_SHA "$1" "$2"' _ "$ot/src" "$ot/omz" ) >/dev/null 2>&1
  [ -e "$ot/omz/cache/.zsh-update" ] && ock=yes
  ( cd "$ot" && bash -c 'source ./pins.sh; CHECK=0; _bump_clone omz OMZ_SHA "$1" "$2"' _ "$ot/src" "$ot/omz" ) >/dev/null 2>&1
  oat=no; [ "$(cat "$ot/omz/cache/.zsh-update" 2>/dev/null)" = "$oday" ] && oat=yes
  if [ "$obc" = 3 ] && [ "$oconv" = yes ] && [ "$ock" = no ] && [ "$oat" = yes ]; then
    ok "pins.sh bump omz — restarts omz's reminder clock on converge and at upstream, never under --check"
  else bad "pins.sh bump omz — clock: converge rc=$obc restarted=$oconv; --check touched=$ock; at-upstream restarted=$oat"; fi
  rm -rf "$ot"
  # The provisioning sites: step 60 and install.sh restart the clock AFTER
  # their omz clone (a reset before it would land in a dir clone_pinned then
  # refuses or replaces), and finalize removes it so a golden clone's clock
  # starts at its own first shell, not at the build.
  local of ol_c ol_r
  for of in provision/steps/60-shell.sh install.sh; do
    ol_c="$(grep -nF "clone_pinned" "$HERE/$of" | grep -F 'OMZ_URL' | head -1 | cut -d: -f1)"
    ol_r="$(grep -nF "omz_reminder_reset" "$HERE/$of" | grep -v '^[0-9]*:[[:space:]]*#' | head -1 | cut -d: -f1)"
    if [ -n "$ol_c" ] && [ -n "$ol_r" ] && [ "$ol_r" -gt "$ol_c" ]; then
      ok "$of — restarts omz's reminder clock after the omz clone"
    else bad "$of — no omz_reminder_reset after the omz clone_pinned (clone line ${ol_c:-?}, reset line ${ol_r:-?})"; fi
  done
  if grep -qF 'rm -f "$HOME/.oh-my-zsh/cache/.zsh-update"' "$HERE/provision/steps/90-finalize.sh"; then
    ok "finalize — removes omz's reminder clock, so each clone starts its own"
  else bad "finalize — no longer removes ~/.oh-my-zsh/cache/.zsh-update (clones would inherit the build day)"; fi
  # `pins.sh bump` — the cadence as a command (2026-09-21). Offline parts:
  # argument validation, and the line rewrite must touch ONLY the named pin
  # (the rest of the file byte-identical, shapes intact). The upstream fetches
  # need the network and are exercised by hand on each cadence run.
  # _pins_file must be ABSOLUTE even when pins.sh is invoked by a relative
  # path: `bump` stages with `git -C "$(dirname …)" add "$(…)"`, which with a
  # relative path becomes provision/provision/pins.sh and fails. It did, for
  # two days, silently (2026-09-24).
  local pabs; pabs="$(cd "$HERE" && bash -c 'source provision/pins.sh; _pins_file' 2>/dev/null)"
  case "$pabs" in
    /*) [ -f "$pabs" ] && ok "pins.sh — _pins_file is absolute even when invoked by a relative path" \
          || bad "pins.sh — _pins_file returned '$pabs', which is not a readable file" ;;
    *)  bad "pins.sh — _pins_file returned a RELATIVE path ('$pabs'); bump's git add will fail" ;;
  esac
  bash "$HERE/provision/pins.sh" bump >/dev/null 2>&1; local brc=$?
  bash "$HERE/provision/pins.sh" bump nosuchpin >/dev/null 2>&1; local brc2=$?
  if [ "$brc" = 2 ] && [ "$brc2" = 2 ]; then ok "pins.sh bump — no name / unknown name is exit 2"
  else bad "pins.sh bump — argument errors gave $brc / $brc2 (want 2 / 2)"; fi
  # bump's OUTCOME must be read off the file, not inferred from a worker's exit
  # code (external review, 2026-09-25, F2). A worker returns 1 both for "cannot
  # reach GitHub" (nothing written) and for "pin rewritten, checkout would not
  # converge" (written), so the old `1 -> changed=1` mapping printed "rewritten
  # and staged" for a bump that never touched the file. And when the rewrite
  # happened but `git add` failed, it warned honestly and still returned 0, so
  # automation saw success. Both are exercised offline with a stub worker.
  local bt bout
  bt="$(mktemp -d)"; cp "$HERE/provision/pins.sh" "$bt/pins.sh"
  # (1) worker fails BEFORE any rewrite: no rewrite claim, exit 1.
  bout="$( cd "$bt" && bash -c 'source ./pins.sh; _bump_brew() { echo "stub: cannot reach GitHub" >&2; return 1; }; bump brew-installer' 2>&1 )"; brc=$?
  if [ "$brc" = 1 ] && ! grep -q 'rewritten' <<<"$bout"; then
    ok "pins.sh bump — a worker that fails before rewriting claims NO rewrite (exit 1)"
  else bad "pins.sh bump — failed-before-rewrite gave exit $brc and said: $(printf %.120s "$bout")"; fi
  # (2) rewrite really happens but staging cannot ($bt is not a git checkout):
  #     the message is honest AND the exit code is a failure.
  bout="$( cd "$bt" && bash -c 'source ./pins.sh; _bump_brew() { _pin_set HOMEBREW_INSTALL_COMMIT deadbeefdeadbeefdeadbeefdeadbeefdeadbeef "stub"; return 3; }; bump brew-installer' 2>&1 )"; brc=$?
  if [ "$brc" = 1 ] && grep -q 'NOT staged' <<<"$bout"; then
    ok "pins.sh bump — a rewrite that cannot be staged is exit 1, not 0"
  else bad "pins.sh bump — unstageable rewrite gave exit $brc and said: $(printf %.120s "$bout")"; fi
  # (3) and a worker reporting "already at upstream" must claim nothing at all.
  bout="$( cd "$bt" && bash -c 'source ./pins.sh; _bump_brew() { echo "stub: at upstream HEAD"; return 0; }; bump brew-installer' 2>&1 )"; brc=$?
  if [ "$brc" = 0 ] && ! grep -q 'rewritten' <<<"$bout"; then
    ok "pins.sh bump — nothing to do claims no rewrite and exits 0"
  else bad "pins.sh bump — no-op gave exit $brc and said: $(printf %.120s "$bout")"; fi
  # (5) a bad name is refused before the snapshot and before any worker runs:
  #     `brew-installer bogus` must not rewrite the first pin, and nothing is
  #     left in the temp dir.
  cp "$HERE/provision/pins.sh" "$bt/pins.sh"; mkdir -p "$bt/tmp"
  bout="$( cd "$bt" && TMPDIR="$bt/tmp" bash -c 'source ./pins.sh; _bump_brew() { _pin_set HOMEBREW_INSTALL_COMMIT deadbeefdeadbeefdeadbeefdeadbeefdeadbeef stub; return 3; }; bump brew-installer bogus' 2>&1 )"; brc=$?
  if [ "$brc" = 2 ] && cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh" && [ -z "$(ls -A "$bt/tmp")" ]; then
    ok "pins.sh bump — a bad name changes nothing and leaves no temp file (exit 2)"
  else bad "pins.sh bump — 'brew-installer bogus' gave exit $brc$(cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh" || echo ', rewrote a pin')$([ -z "$(ls -A "$bt/tmp")" ] || echo ', left a temp file')"; fi
  # (6) `all` must be alone: `all bogus` used to drop `bogus` unvalidated, run
  #     every worker and exit 0 (round-4 review). Stub every worker so this is
  #     offline, and make one of them rewrite a pin: nothing may change.
  cp "$HERE/provision/pins.sh" "$bt/pins.sh"
  bout="$( cd "$bt" && bash -c 'source ./pins.sh
    _bump_clone() { return 0; }; _bump_claude() { return 0; }; _bump_rustup() { return 0; }
    _bump_brew() { _pin_set HOMEBREW_INSTALL_COMMIT deadbeefdeadbeefdeadbeefdeadbeefdeadbeef stub; return 3; }
    bump all bogus' 2>&1 )"; brc=$?
  if [ "$brc" = 2 ] && cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh"; then
    ok "pins.sh bump — 'all' with another name is refused, nothing changed (exit 2)"
  else bad "pins.sh bump — 'all bogus' gave exit $brc$(cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh" || echo ', rewrote a pin')"; fi
  # (7) never as root (2026-10-07: a sudo'd bump left root-owned files in the
  #     repo and skipped ~/.oh-my-zsh). A fake `id` reports uid 0; a stub worker
  #     would rewrite a pin; nothing may change.
  cp "$HERE/provision/pins.sh" "$bt/pins.sh"; mkdir -p "$bt/idshim"
  printf '#!/bin/sh\n[ "$1" = "-u" ] && { echo 0; exit 0; }\nexec /usr/bin/id "$@"\n' > "$bt/idshim/id"; chmod +x "$bt/idshim/id"
  bout="$( cd "$bt" && PATH="$bt/idshim:$PATH" bash -c 'source ./pins.sh; _bump_brew() { _pin_set HOMEBREW_INSTALL_COMMIT deadbeefdeadbeefdeadbeefdeadbeefdeadbeef stub; return 3; }; bump brew-installer' 2>&1 )"; brc=$?
  if [ "$brc" = 2 ] && cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh" && grep -q 'not root' <<<"$bout"; then
    ok "pins.sh bump — refuses to run as root, nothing changed (exit 2)"
  else bad "pins.sh bump — as root gave exit $brc$(cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh" || echo ', rewrote a pin')"; fi
  # (8) an uncommitted pins.sh (an earlier bump not yet committed) is refused:
  #     the next bump would review only its own step (2026-10-10: a commit held
  #     six upstream commits, its review covered three). --check may still run;
  #     once committed, bump works. A throwaway git repo holds the copy.
  local gr; gr="$(mktemp -d)"; cp "$HERE/provision/pins.sh" "$gr/pins.sh"
  git -C "$gr" init -q && git -C "$gr" add pins.sh \
    && git -C "$gr" -c user.name=t -c user.email=t@t.invalid commit -qm base
  printf '# an earlier, uncommitted bump\n' >> "$gr/pins.sh"; cp "$gr/pins.sh" "$gr/dirty.copy"
  local stub='_bump_brew() { _pin_set HOMEBREW_INSTALL_COMMIT deadbeefdeadbeefdeadbeefdeadbeefdeadbeef stub; return 3; }'
  bout="$( cd "$gr" && bash -c "source ./pins.sh; $stub; bump brew-installer" 2>&1 )"; brc=$?
  local untouched=no; cmp -s "$gr/pins.sh" "$gr/dirty.copy" && untouched=yes
  local chk; chk="$( cd "$gr" && bash -c "source ./pins.sh; _bump_brew() { echo stub-check; return 0; }; bump --check brew-installer" 2>&1 )"
  git -C "$gr" checkout -q -- pins.sh
  local cout crc; cout="$( cd "$gr" && bash -c "source ./pins.sh; $stub; bump brew-installer" 2>&1 )"; crc=$?
  if [ "$brc" = 2 ] && grep -q 'uncommitted changes' <<<"$bout" && [ "$untouched" = yes ] \
     && grep -q 'stub-check' <<<"$chk" && ! grep -q 'uncommitted' <<<"$chk" \
     && [ "$crc" = 0 ] && grep -q 'rewritten and staged' <<<"$cout"; then
    ok "pins.sh bump — refuses while pins.sh has uncommitted changes (exit 2); --check still runs; clean bump works"
  else bad "pins.sh bump — dirty-pins guard: dirty exit $brc untouched=$untouched [$(printf %.80s "$bout")] check [$(printf %.60s "$chk")] clean exit $crc"; fi
  rm -rf "$gr"
  # (4) the safety copy cannot be made (mktemp fails): stop before any worker
  #     runs — exit 1 and pins.sh untouched (round-2 review).
  cp "$HERE/provision/pins.sh" "$bt/pins.sh"; mkdir -p "$bt/shim"
  printf '#!/bin/sh\nexit 1\n' > "$bt/shim/mktemp"; chmod +x "$bt/shim/mktemp"
  bout="$( cd "$bt" && PATH="$bt/shim:$PATH" bash -c 'source ./pins.sh; _bump_brew() { _pin_set HOMEBREW_INSTALL_COMMIT deadbeefdeadbeefdeadbeefdeadbeefdeadbeef stub; return 3; }; bump brew-installer' 2>&1 )"; brc=$?
  if [ "$brc" = 1 ] && cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh"; then
    ok "pins.sh bump — no safety copy means no bump (exit 1, file untouched)"
  else bad "pins.sh bump — failed mktemp gave exit $brc$(cmp -s "$bt/pins.sh" "$HERE/provision/pins.sh" || echo ', and pins.sh was rewritten')"; fi
  rm -rf "$bt"
  cp "$HERE/provision/pins.sh" "$jt/pins-copy.sh"
  if ( source "$jt/pins-copy.sh"; _pin_set OMZ_SHA "$(printf 'a%.0s' {1..40})" "test note" ) \
     && grep -q "^OMZ_SHA=$(printf 'a%.0s' {1..40})     # test note$" "$jt/pins-copy.sh" \
     && diff -q <(grep -v '^OMZ_SHA=' "$jt/pins-copy.sh") <(grep -v '^OMZ_SHA=' "$HERE/provision/pins.sh") >/dev/null; then
    ok "pins.sh bump — _pin_set rewrites exactly the named pin line, rest byte-identical"
  else bad "pins.sh bump — _pin_set changed more than the named line (or not that line)"; fi
  if ( source "$jt/pins-copy.sh"; _pin_set NO_SUCH_PIN x y ) >/dev/null 2>&1; then bad "pins.sh bump — _pin_set accepted an unknown pin name"
  else ok "pins.sh bump — _pin_set refuses an unknown pin name"; fi
  # `omz update` on a pinned box must point at the bump, not run omz's updater
  # (which fails with a pathspec error here — no local master). Needs zsh AND
  # an oh-my-zsh checkout to load .zshrc for real; the CI runners have neither.
  # ZDOTDIR is a SCRATCH dir holding a copy of the repo's .zshrc, not the repo
  # itself: zsh writes .zcompdump* wherever ZDOTDIR points, and the repo root is
  # not a scratch space (they were landing there, gitignored but real).
  if command -v zsh >/dev/null 2>&1 && [ -f "$HOME/.oh-my-zsh/oh-my-zsh.sh" ]; then
    local ozd; ozd="$(mktemp -d)"; cp "$HERE/.zshrc" "$ozd/.zshrc"
    local oz; oz="$(ZDOTDIR="$ozd" zsh -ic 'omz update' 2>&1)"; local ozrc=$?
    rm -rf "$ozd"
    if [ "$ozrc" = 1 ] && grep -q 'pins.sh bump omz' <<<"$oz" && ! grep -q 'invalid reference' <<<"$oz"; then
      ok ".zshrc — \`omz update\` is routed to \`pins.sh bump omz\` (exit 1, no git error)"
    else bad ".zshrc — \`omz update\` not routed to the bump (rc=$ozrc): $oz"; fi
  else skip ".zshrc — omz update routing (needs zsh + ~/.oh-my-zsh here)"; fi
  # A checkout at the pin with a MODIFIED tracked file is not "pinned" — the
  # code differs from what the SHA says (2026-09-22, assessment). Untracked
  # content stays exempt (omz's custom/ lives there).
  printf 'edited\n' >> "$jt/dst/README.md" 2>/dev/null || printf 'edited\n' > "$jt/dst/tracked-probe"
  if git -C "$jt/dst" ls-files --error-unmatch README.md >/dev/null 2>&1; then
    if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "$jsha2" "$jt/dst" >/dev/null 2>&1; then
      bad "clone_pinned — accepted a checkout with locally modified tracked files"
    else ok "clone_pinned — refuses a checkout whose tracked files are modified (untracked custom/ still fine)"; fi
    git -C "$jt/dst" checkout -q -- README.md
  else
    # the test repo has no tracked file to edit: make one in src, re-clone, edit it
    ( cd "$jt/src" && printf 'x\n' > tracked && git add tracked && git -c user.name=t -c user.email=t@t commit -q -m three )
    local jsha3; jsha3="$(git -C "$jt/src" rev-parse HEAD)"
    bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "$jsha3" "$jt/dst4" >/dev/null 2>&1
    printf 'edited\n' >> "$jt/dst4/tracked"
    if bash "$HERE/provision/pins.sh" clone_pinned "$jt/src" "$jsha3" "$jt/dst4" >/dev/null 2>&1; then
      bad "clone_pinned — accepted a checkout with locally modified tracked files"
    else ok "clone_pinned — refuses a checkout whose tracked files are modified (untracked custom/ still fine)"; fi
  fi
  # The sites must call it unconditionally — a sentinel gate in front of it
  # would bring back "bumped pins reach fresh boxes only".
  if ! grep -E 'test -f[^|]*\|\| *\\?$' "$HERE/provision/steps/60-shell.sh" | grep -q clone_pinned \
     && ! grep -qE 'if \[ ! -f .*(oh-my-zsh\.sh|powerlevel10k\.zsh-theme)' "$HERE/install.sh" \
     && ! grep -qE 'if \[ -d "\$themes_dir/\.git" \]' "$HERE/install.sh"; then
    ok "clone sites — clone_pinned runs on every run (no sentinel gate in front of it)"
  else bad "clone sites — a sentinel gate in front of clone_pinned would stop pin bumps reaching existing boxes"; fi
  printf 'echo hi\n' > "$jt/script.sh"
  local jgood; jgood="$(sha256sum "$jt/script.sh" | cut -d' ' -f1)"
  if PINS_TEST_ALLOW_FILE=1 bash "$HERE/provision/pins.sh" fetch_pinned "file://$jt/script.sh" "$jgood" "$jt/out1" >/dev/null 2>&1 \
     && cmp -s "$jt/script.sh" "$jt/out1"; then ok "fetch_pinned — delivers a file whose sha256 matches the pin"
  else bad "fetch_pinned — failed on a correct pin"; fi
  jout="$(PINS_TEST_ALLOW_FILE=1 bash "$HERE/provision/pins.sh" fetch_pinned "file://$jt/script.sh" "$(printf '0%.0s' {1..64})" "$jt/out2" 2>&1)"; local jrc=$?
  if [ "$jrc" != 0 ] && [ ! -e "$jt/out2" ] && grep -q 'REFUSING' <<<"$jout" && grep -q 're-pin' <<<"$jout"; then
    ok "fetch_pinned — refuses a hash mismatch, removes the file, says how to re-pin"
  else bad "fetch_pinned — mismatch handling wrong (rc=$jrc): $jout"; fi
  if bash "$HERE/provision/pins.sh" fetch_pinned "file://$jt/script.sh" "$jgood" "$jt/out3" >/dev/null 2>&1; then
    bad "fetch_pinned — accepted a non-https URL outside the test hook"
  else ok "fetch_pinned — https only (file:// refused without the test hook)"; fi
  rm -rf "$jt"

  # ── kitty on an arch upstream does not build for ───────────────────────────
  # Must WARN and exit 0, never soft_fail: under STRICT a soft_fail would abort
  # a whole golden build over something the operator cannot fix. Untestable
  # without a shim, and an untested branch is how the wrong severity survives.
  local kshim krc kout
  kshim="$(mktemp -d)"
  printf '#!/bin/sh\n[ "$1" = --print-architecture ] && { echo s390x; exit 0; }\nexec /usr/bin/dpkg "$@"\n' > "$kshim/dpkg"
  chmod +x "$kshim/dpkg"
  kout="$(PATH="$kshim:$PATH" DRY_RUN=1 STRICT=1 PROVISION_USER="$(id -un)" \
          bash "$HERE/provision/steps/38-kitty.sh" 2>&1)"; krc=$?
  if [ "$krc" = 0 ] && grep -q "upstream ships no binary for architecture" <<<"$kout"; then
    ok "kitty — unsupported arch warns and skips (exit 0, even under STRICT)"
  else bad "kitty — unsupported arch gave exit $krc: $kout"; fi
  rm -rf "$kshim"

  # ── kitty's signature check is BOUND to the pinned fingerprint ─────────────
  # verify_keyring compares only the FIRST key in kovid.gpg, so a file carrying
  # the real key first plus an APPENDED attacker key still passes the pin — and
  # a bare `gpg --verify` then accepts a tarball signed by EITHER key. That
  # reduces "forge Kovid Goyal's signature" to "compromise a second web host",
  # defeating the one property the pin exists to provide. --assert-signer is
  # what ties the two together. Neither tier can exercise the real verify (it
  # needs the network and a genuine signature), so assert the FLAG instead —
  # this is the only guard standing between the two.
  # Grep CODE, never comments: the paragraph above the call quotes both flags,
  # so scanning the raw file makes the second assertion pass on prose alone.
  local kcode kunbound
  kcode="$(grep -vE '^[[:space:]]*#' "$HERE/provision/steps/38-kitty.sh")"
  kunbound="$(grep -- '--verify' <<<"$kcode" | grep -v -- '--assert-signer' || true)"
  if [ -z "$kunbound" ]; then
    ok "kitty — every gpg --verify is bound with --assert-signer"
  else bad "kitty — gpg --verify WITHOUT --assert-signer:$(printf '\n    %s' "$kunbound")"; fi
  if grep -q -- '--assert-signer "\$KITTY_FP"' <<<"$kcode"; then
    ok "kitty — --assert-signer asserts the pinned \$KITTY_FP"
  else bad "kitty — --assert-signer does not reference \$KITTY_FP"; fi
  # Every signing-key pin in the steps is a literal 40-hex fingerprint. A
  # ${X_FP:-…} default would let an environment variable change which key is
  # trusted, with no commit to review (VSCodium's was one until 2026-10-08).
  local fps fpbad
  fps="$(grep -hE '^[[:space:]]*[A-Z_]+_FP=' "$HERE"/provision/steps/*.sh)"
  fpbad="$(grep -vE '^[[:space:]]*[A-Z_]+_FP="[0-9A-F]{40}"[[:space:]]*(#.*)?$' <<<"$fps" || true)"
  if [ -z "$fpbad" ] && [ "$(grep -c . <<<"$fps")" -ge 4 ]; then
    ok "key pins — every *_FP in the steps is a fixed fingerprint (Docker, Cursor, VSCodium, kitty)"
  else bad "key pins — not a fixed 40-hex fingerprint, or fewer than four found:$(printf '\n    %s' "$fpbad")"; fi
  # verify_keyring gates every vendor repo (step 20) and kitty (step 38): ONE
  # primary key, equal to the pin. apt and gpg trust every key in the file, but
  # it used to compare only the first — a key appended after the real one on a
  # compromised vendor server passed and was trusted. Fixtures are PUBLIC keys
  # already on every Ubuntu box (ubuntu-keyring); nothing is generated.
  local ukr=/usr/share/keyrings/ubuntu-archive-keyring.gpg kg kf1 kf2 kone
  if [ -r "$ukr" ] && [ "$(gpg --show-keys --with-colons "$ukr" 2>/dev/null | grep -c '^pub:')" -ge 2 ]; then
    kg="$(mktemp -d)"; chmod 700 "$kg"; kone="$kg/one.gpg"
    kf1="$(gpg --show-keys --with-colons "$ukr" 2>/dev/null | awk -F: '$1=="pub"{p=1;next} p&&$1=="fpr"{print $10; p=0}' | sed -n 1p)"
    kf2="$(gpg --show-keys --with-colons "$ukr" 2>/dev/null | awk -F: '$1=="pub"{p=1;next} p&&$1=="fpr"{print $10; p=0}' | sed -n 2p)"
    gpg --homedir "$kg" --batch --quiet --import "$ukr" 2>/dev/null
    gpg --homedir "$kg" --batch --export "$kf1" > "$kone" 2>/dev/null
    : > "$kg/empty.gpg"
    _vk() { env DRY_RUN=1 PROVISION_USER="$(id -un)" bash -c 'source "$1"/provision/lib.sh 2>/dev/null; verify_keyring "$2" "$3"' _ "$HERE" "$1" "$2" >/dev/null 2>&1; echo $?; }
    local ka kb kc kd ke
    ka="$(_vk "$kone" "$kf1")"; kb="$(_vk "$kone" "$kf2")"; ke="$(_vk "$kg/empty.gpg" "$kf1")"
    kc="$(_vk "$ukr" "$kf1")"; kd="$(_vk "$kone" "")"
    if [ "$ka" = 0 ] && [ "$kb" = 1 ] && [ "$ke" = 1 ]; then ok "verify_keyring — accepts the one pinned key; rejects a wrong fingerprint and an empty file"
    else bad "verify_keyring — single-key cases gave pinned=$ka wrong-fp=$kb empty=$ke (want 0/1/1)"; fi
    if [ "$kc" = 1 ] && [ "$kd" = 1 ]; then ok "verify_keyring — rejects a file with a second key appended (pin still first), and an empty pin"
    else bad "verify_keyring — appended-key file gave $kc, empty pin gave $kd (want 1/1)"; fi
    gpgconf --homedir "$kg" --kill all >/dev/null 2>&1; rm -rf "$kg"; unset -f _vk
  else skip "verify_keyring — $ukr missing or holds <2 keys; the appended-key fixture needs it"; fi

  # install.sh supports Homebrew at ONE place. A brew elsewhere on PATH must stop
  # the run before [0/7] — it used to count as installed, then [2/7] failed to
  # load it. Runs the real check, with the prefix pointed at an empty dir.
  local ib iblock iout irc
  ib="$(mktemp -d)"; mkdir -p "$ib/bin"; printf '#!/bin/sh\n' > "$ib/bin/brew"; chmod +x "$ib/bin/brew"
  iblock="$(sed -n '/^HB_PREFIX=/,/^fi$/p' "$HERE/install.sh" | sed "s|^HB_PREFIX=.*|HB_PREFIX=$ib/none|")"
  iout="$(PATH="$ib/bin:$PATH" bash -c "$iblock" 2>&1)"; irc=$?
  if [ -n "$iblock" ] && [ "$irc" = 1 ] && grep -q "found at $ib/bin/brew" <<<"$iout"; then
    ok "install.sh — a brew outside /home/linuxbrew/.linuxbrew stops the run before anything changes"
  else bad "install.sh — brew outside the supported prefix not refused (rc=$irc): $iout"; fi
  rm -rf "$ib"
  # install.sh puts oh-my-zsh exactly where .zshrc loads it from, and sets ZSH
  # once. It used to honour a ZSH from the environment while .zshrc does not.
  local zline='export ZSH="$HOME/.oh-my-zsh"'
  if grep -qxF "$zline" "$HERE/install.sh" && grep -qxF "$zline" "$HERE/.zshrc" \
     && [ "$(grep -cE '^[[:space:]]*(export[[:space:]]+)?ZSH=' "$HERE/install.sh")" = 1 ]; then
    ok "install.sh — oh-my-zsh goes to ~/.oh-my-zsh, the same place .zshrc loads it from"
  else bad "install.sh — ZSH is not set exactly as .zshrc sets it (want one line: $zline)"; fi

  # ── terminfo for INBOUND ssh — every surface, every profile ───────────────
  # ssh forwards TERM and not the terminfo, so what a box needs is decided by
  # the CLIENT, never by which terminal (if any) is installed here. That makes
  # it profile-independent and GUI-independent, which is why it lives in the
  # apt lists rather than in step 36/38. ncurses-base (Essential) already has
  # xterm-256color/screen-*/tmux-256color; ncurses-term adds alacritty, wezterm,
  # foot and ~2,900 more; kitty-terminfo adds xterm-kitty, which ncurses-term
  # does NOT carry. Neither buys anything visible on the box that installs it,
  # so both are exactly the kind of line a tidy-up deletes as noise — and
  # install.sh is the surface a fix forgets, which is how it went the first time.
  local tmiss=0 al pkg
  for pkg in kitty-terminfo ncurses-term; do
    for al in provision/packages/apt.list provision/packages/apt.minimal.list; do
      grep -qx "$pkg" "$HERE/$al" \
        || { bad "$al — $pkg missing (inbound ssh from that terminal breaks here)"; tmiss=1; }
    done
    grep -qE "^APT_PKGS=\(.*$pkg" "$HERE/install.sh" \
      || { bad "install.sh — $pkg missing from APT_PKGS"; tmiss=1; }
  done
  # ...and step 36 must NOT have grown its per-user tic back: $HOME/.terminfo
  # covers one account, shadows the system entry for that account only, and is
  # the user's own space. Match the WRITE (a tic aimed there), not any mention of
  # the path — the step now has to name it in order to REPORT a stale entry left
  # by an earlier revision, and the first version of this guard reddened on that.
  if grep -vE '^[[:space:]]*#' "$HERE/provision/steps/36-alacritty.sh" \
     | grep -qE '(^|[^[:alnum:]_])tic[^#]*HOME/\.terminfo'; then
    bad "36-alacritty.sh — a tic writes \$HOME/.terminfo again (one account only; ncurses-term owns this)"; tmiss=1
  fi
  # BOTH whole-box audits must run the terminfo probe. `verify installsh`
  # deliberately replaces v_core rather than extending it, so a check added to
  # v_core silently does not apply to an install.sh box — which is the shape
  # most likely to be reached ONLY over ssh. That is not hypothetical: S10
  # scored 28/28 on a box that answered "unknown terminal type xterm-kitty" at
  # every prompt for the operator who ssh'd in (2026-09-24).
  # sed, not awk: the first version of this guard passed on Ubuntu 26.04's mawk
  # (1.3.4 20260129) and failed on BOTH CI runners (24.04, older mawk), because
  # `\(` / `\{` escaping in a dynamic -v regex is not stable across mawk
  # versions. In a POSIX sed BRE `(`, `)` and `{` are literal and need no
  # escaping at all, so there is nothing left to differ.
  local vf
  for vf in v_core v_installsh; do
    sed -n "/^$vf() {/,/^}/p" "$HERE/tests/verify.sh" \
      | grep -q '^[[:space:]]*v_terminfo' \
      || { bad "verify.sh — $vf does not call v_terminfo (that audit cannot see a missing entry)"; tmiss=1; }
  done
  [ "$tmiss" = 0 ] && ok "terminfo — kitty-terminfo + ncurses-term on all 3 surfaces, no per-user tic"

  # ── .gitconfig's delta hooks degrade on a box without delta ────────────────
  # Every dotfiles.list entry must EXIST in the repo. Step 60 and install.sh
  # only `warn "missing … — skipping"` for a path that isn't there, so a typo'd
  # manifest line would bake a golden without that file and nothing would go
  # red until someone looked (found while adding the vendored kitty theme,
  # 2026-09-13). The manifest is the single owner of the set — keep it honest.
  local mf mmiss=0
  while IFS= read -r mf; do
    [ -e "$HERE/$mf" ] || { bad "dotfiles.list names a path missing from the repo: $mf"; mmiss=1; }
  done < <(grep -vE '^[[:space:]]*(#|$)' "$HERE/dotfiles.list")
  [ "$mmiss" = 0 ] && ok "dotfiles.list — every entry exists in the repo ($(grep -cvE '^[[:space:]]*(#|$)' "$HERE/dotfiles.list") entries)"
  # ── dotfiles-install.sh: the ONE dotfile installer (install.sh + step 60) ──
  # Runs as the user into a scratch HOME (2026-09-22, assessment #2: step 60
  # used to do this as root through user-controlled paths). Symlink mode, copy
  # mode, backup exactly once, identical content untouched, a symlinked parent
  # REFUSED (never followed), root refused.
  local dh; dh="$(mktemp -d)"
  if HOME="$dh" bash "$HERE/dotfiles-install.sh" --src "$HERE" >/dev/null 2>&1 && [ -L "$dh/.zshrc" ] \
     && [ "$(readlink "$dh/.zshrc")" = "$HERE/.zshrc" ] && [ -L "$dh/.config/kitty/themes/catppuccin-mocha.conf" ]; then
    ok "dotfiles-install — symlink mode links every manifest entry into \$HOME (nested parents created)"
  else bad "dotfiles-install — symlink mode failed"; fi
  if HOME="$dh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1 && [ -f "$dh/.zshrc" ] && [ ! -L "$dh/.zshrc" ] \
     && cmp -s "$dh/.zshrc" "$HERE/.zshrc" && ! ls "$dh"/.zshrc.backup.* >/dev/null 2>&1; then
    ok "dotfiles-install — --copy replaces symlinks with byte-identical copies, no backup of a symlink"
  else bad "dotfiles-install — --copy failed or backed up a symlink"; fi
  local dout; dout="$(HOME="$dh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" 2>&1)"
  if [ -z "$dout" ] && ! ls "$dh"/.zshrc.backup.* >/dev/null 2>&1; then ok "dotfiles-install — identical re-run is silent, no backup churn"
  else bad "dotfiles-install — identical re-run did work: $dout"; fi
  printf 'local edit\n' >> "$dh/.tmux.conf"
  HOME="$dh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1
  if [ "$(ls "$dh"/.tmux.conf.backup.* 2>/dev/null | wc -l)" = 1 ] && cmp -s "$dh/.tmux.conf" "$HERE/.tmux.conf"; then
    ok "dotfiles-install — a changed file is backed up exactly once, then replaced"
  else bad "dotfiles-install — backup-once broken"; fi
  rm -rf "$dh/.config" && mkdir -p "$dh/elsewhere" && ln -s "$dh/elsewhere" "$dh/.config"
  dout="$(HOME="$dh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" 2>&1)"; local drc=$?
  if [ "$drc" != 0 ] && grep -q 'REFUSED' <<<"$dout" && [ -z "$(ls -A "$dh/elsewhere")" ]; then
    ok "dotfiles-install — a symlinked parent (~/.config -> elsewhere) is REFUSED, nothing written through it, exit non-zero"
  else bad "dotfiles-install — followed a symlinked parent (rc=$drc): $(ls -A "$dh/elsewhere" 2>/dev/null | head -2)"; fi
  rm -rf "$dh"
  # Refresh churn (2026-11-30): every copy-mode refresh backed up and replaced
  # ~/.claude/settings.json (dropping the preferences Claude Code writes there)
  # and the whole ~/.config/nvim (only because LazyVim's lazy-lock.json is in
  # it). settings.json is now a SEED — installed when missing, then the app's —
  # and the tree comparison ignores lazy-lock.json and nothing else.
  local sh sj sbk; sh="$(mktemp -d)"; sj="$sh/.claude/settings.json"
  HOME="$sh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1
  local s_seed=no; cmp -s "$sj" "$HERE/.claude/settings.json" && s_seed=yes
  printf '{"effortLevel":"xhigh"}\n' > "$sj"; printf '{}\n' > "$sh/.config/nvim/lazy-lock.json"
  HOME="$sh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1
  local s_kept=no; [ "$(cat "$sj")" = '{"effortLevel":"xhigh"}' ] && [ -f "$sh/.config/nvim/lazy-lock.json" ] \
    && ! ls -d "$sj".backup.* "$sh/.config/nvim.backup."* >/dev/null 2>&1 && s_kept=yes
  printf -- '-- local edit\n' >> "$sh/.config/nvim/init.lua"
  HOME="$sh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1
  sbk="$(ls -d "$sh/.config/nvim.backup."* 2>/dev/null | wc -l)"
  rm -f "$sj"; HOME="$sh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1
  local s_back=no; cmp -s "$sj" "$HERE/.claude/settings.json" && s_back=yes
  if [ "$s_seed" = yes ] && [ "$s_kept" = yes ] && [ "$sbk" = 1 ] && [ "$s_back" = yes ]; then
    ok "dotfiles-install — settings.json seeded once then left to Claude Code; nvim's lazy-lock.json alone causes no backup, a real nvim edit still does"
  else bad "dotfiles-install — seeded=$s_seed kept-on-refresh=$s_kept nvim-backups-after-real-edit=$sbk (want 1) re-seeded-when-missing=$s_back"; fi
  # ...and the installer's own LINK is not the app's: a box built in symlink mode
  # and later switched to copies gets a real file (same content), not a link
  # that dies with the repo. A symlink-mode re-run leaves the link alone.
  rm -rf "$sh"; sh="$(mktemp -d)"; sj="$sh/.claude/settings.json"
  HOME="$sh" bash "$HERE/dotfiles-install.sh" --src "$HERE" >/dev/null 2>&1
  local s_link=no; [ -L "$sj" ] && [ "$(readlink "$sj")" = "$HERE/.claude/settings.json" ] && s_link=yes
  HOME="$sh" bash "$HERE/dotfiles-install.sh" --src "$HERE" >/dev/null 2>&1
  [ -L "$sj" ] || s_link=no
  HOME="$sh" bash "$HERE/dotfiles-install.sh" --copy --src "$HERE" >/dev/null 2>&1
  if [ "$s_link" = yes ] && [ -f "$sj" ] && [ ! -L "$sj" ] && cmp -s "$sj" "$HERE/.claude/settings.json"; then
    ok "dotfiles-install — a seed's own symlink stays on a symlink re-run and becomes a copy on a --copy run"
  else bad "dotfiles-install — seed link: linked-and-kept=$s_link, after --copy: $( [ -L "$sj" ] && echo 'still a link' || echo 'file' )"; fi
  rm -rf "$sh"
  if grep -q 'id -u)" = 0' "$HERE/dotfiles-install.sh" && grep -q 'refusing to run as root' "$HERE/dotfiles-install.sh"; then
    ok "dotfiles-install — refuses uid 0 (provision runs it via as_user)"
  else bad "dotfiles-install — the uid-0 refusal is gone"; fi
  # No root WRITE into a home, in any step. Steps run as root — lib.sh sets
  # SUDO="" then — so a write is a root write whether or not it says $SUDO, and
  # the old `$SUDO`-only pattern missed bare `rm "$TARGET_HOME/x"` as well as the
  # braced `${TARGET_HOME}` form (round-2 review). This is a LINT for common
  # mistakes, not a proof: it catches a mutating command (bare, after $SUDO,
  # then/do/else, or after ; && || ) aimed at $VAR or ${VAR} of a home path,
  # plus redirects into one. as_user/as_owner pieces are skipped, since they run
  # as the owner. Known blind spots, accepted: a redirect, pipe, `&` or $(…)
  # attached to an as_user call (the outer shell runs those as root), and a
  # command split across lines. Deliberately dodging it is out of scope
  # (SECURITY.md). Root may still READ a home (finalize's verify pass does).
  # Home aliases are derived per file from assignments off TARGET_HOME.
  # Capture, never `{ … } | grep -q .` — under pipefail that could not fail.
  local rh rhit=0 rcode ralias rpat ra rwrites
  local rmut='rm|rmdir|mv|cp|install|tee|mkdir|chown|chgrp|chmod|ln|tar|truncate|dd|touch|sed|shred|rsync'
  for rh in "$HERE"/provision/steps/*.sh; do
    # Split at ; && || first and skip only the PIECES that are as_user/as_owner
    # calls — dropping whole lines let `as_user true; rm -rf "$TARGET_HOME/x"`
    # through (round-3 review). A command split across lines is still a limit.
    rcode="$(grep -vE '^[[:space:]]*#' "$rh" | sed -E 's/(;|&&|\|\|)/\n/g' \
             | grep -vE '^[[:space:]]*((if|then|do|else)[[:space:]]+)?!?[[:space:]]*(as_user|as_owner)([[:space:]]|$)' || true)"
    ralias="$(grep -oE '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=["]?\$\{?TARGET_HOME' <<<"$rcode" \
              | sed -E 's/^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=.*/\1/' | LC_ALL=C sort -u)"
    rpat='\$\{?TARGET_HOME|"\$\{?home|"\$\{?dst'
    for ra in $ralias; do rpat="$rpat|\\\$\{?$ra"; done
    rwrites="$( { grep -E "(^|[;&|(]|\\\$SUDO|then|do|else)[[:space:]]*(env[[:space:]]+[^[:space:]]+=[^[:space:]]*[[:space:]]+)*($rmut)\\b[^#]*($rpat)" <<<"$rcode"
                 grep -E "(^|[^-])>[[:space:]]*\"?($rpat)" <<<"$rcode"; } || true )"   # not the "->" arrows in log text
    if [ -n "$rwrites" ]; then
      bad "root-in-home — $(basename "$rh") looks like it writes a home as root:$(printf '\n      %s' "$rwrites")"; rhit=1; fi
  done
  if grep -qE '^\s*\$SUDO rm -rf "\$home/' "$HERE/provision/steps/90-finalize.sh"; then
    bad "root-in-home — finalize scrubs a home as root instead of as its owner"; rhit=1; fi
  grep -q 'as_owner "\$owner"' "$HERE/provision/steps/90-finalize.sh" || { bad "root-in-home — finalize lost its as_owner scrub"; rhit=1; }
  [ "$rhit" = 0 ] && ok "root-in-home — text scan of all $(ls "$HERE"/provision/steps/*.sh | wc -l) steps found no root write into a home; finalize scrubs each home as its owner"
  # finalize's whole-image key sweep: broad detection, skipped only inside the
  # software this repo installs (Homebrew's prefix + KEY_SWEEP_SKIP_IN_HOME).
  # Rehearsals 1 and 2 aborted on docs in exactly those folders; a stricter
  # "looks like a key file" rule then missed real leaks (.env value, cloud JSON)
  # and was reverted. Scratch tree, synthetic text only. Headers are assembled
  # at run time: a literal key block in this file trips gitleaks (it did once).
  local kb khits kpk kbody
  kb="$(mktemp -d)"
  kpk="PRIVATE"; kpk="$kpk KEY"
  kbody="$(printf 'A%.0s' $(seq 64))"
  mkdir -p "$kb/alice/notes" "$kb/alice/Downloads" "$kb/alice/projects/themes" "$kb/.orphan" \
           "$kb/linuxbrew/.linuxbrew/Cellar/openssl/doc" "$kb/alice/.oh-my-zsh/plugins/dotenv" \
           "$kb/alice/.rustup/toolchains/x/share/doc" "$kb/alice/.cargo/registry" \
           "$kb/alice/.local/kitty.app/lib" "$kb/alice/.config/alacritty/themes"
  # MUST be found — real leak shapes, anywhere outside the installed software:
  printf -- '-----BEGIN RSA %s-----\n%s\n-----END RSA %s-----\n' "$kpk" "$kbody" "$kpk" > "$kb/alice/notes/key.pem"
  printf -- 'URL=x\nSIGNING_KEY="-----BEGIN RSA %s-----\n%s\n-----END RSA %s-----"\n' "$kpk" "$kbody" "$kpk" > "$kb/alice/app.env"
  printf -- '{"private_key": "-----BEGIN %s-----\\n%s\\n-----END %s-----\\n"}\n' "$kpk" "$kbody" "$kpk" > "$kb/alice/Downloads/sa.json"
  printf -- '-----BEGIN OPENSSH %s-----\n%s\n' "$kpk" "$kbody" > "$kb/.orphan/id"
  printf -- '-----BEGIN EC %s-----\n%s\n' "$kpk" "$kbody" > "$kb/alice/projects/themes/key.pem"   # a folder NAMED themes is not skipped
  printf -- '-----BEGIN %s-----\n%s\n' "$kpk" "$kbody" > "$kb/loose-key.pem"                   # a loose FILE in /home
  mkdir -p "$kb/..archive"; printf -- '-----BEGIN %s-----\n%s\n' "$kpk" "$kbody" > "$kb/..archive/key.pem"  # a "..name" entry
  mkdir -p "$kb/linuxbrew/notes"; printf -- '-----BEGIN %s-----\n%s\n' "$kpk" "$kbody" > "$kb/linuxbrew/notes/key.pem"  # beside Homebrew's prefix
  # must NOT be found — the same markers inside the software the repo installs:
  for f in linuxbrew/.linuxbrew/Cellar/openssl/doc/PEM_read.html alice/.oh-my-zsh/plugins/dotenv/README.md \
           alice/.rustup/toolchains/x/share/doc/a.md alice/.cargo/registry/b.md \
           alice/.local/kitty.app/lib/c.txt alice/.config/alacritty/themes/d.toml; do
    printf -- 'PRIVATE_KEY="-----BEGIN RSA %s-----\n%s\n-----END RSA %s-----"\n' "$kpk" "$kbody" "$kpk" > "$kb/$f"
  done
  # PROVISION_USER pins lib.sh's target-user resolution, like every other
  # non-dry `source lib.sh` here. Without it, under rootless Docker the host's
  # loginuid reads 0 inside the container, `logname` says root, lib.sh refuses
  # to load, and this test printed "found []" on any tree (2026-10-17).
  khits="$(PROVISION_USER="$(id -un)" bash -c 'source "$1"/provision/lib.sh 2>/dev/null; kd=(); while IFS= read -r d; do kd+=("$d"); done < <(key_sweep_dirs "$2"); key_sweep_files "${kd[@]}"' _ "$HERE" "$kb" \
           | sed "s|^$kb/||" | LC_ALL=C sort | tr '\n' ' ')"
  if [ "$khits" = "..archive/key.pem .orphan/id alice/Downloads/sa.json alice/app.env alice/notes/key.pem alice/projects/themes/key.pem linuxbrew/notes/key.pem loose-key.pem " ]; then
    ok "finalize key sweep — keys found in PEM files, .env values, JSON, loose /home files, ..name entries, beside the Homebrew prefix; installed software skipped"
  else bad "finalize key sweep — found [$khits] (want: ..archive/key.pem .orphan/id alice/Downloads/sa.json alice/app.env alice/notes/key.pem alice/projects/themes/key.pem linuxbrew/notes/key.pem loose-key.pem)"; fi
  rm -rf "$kb"
  if grep -q 'key_sweep_dirs /home' "$HERE/provision/steps/90-finalize.sh" \
     && grep -q 'key_sweep_files "${local_sweep\[@\]}"' "$HERE/provision/steps/90-finalize.sh"; then
    ok "finalize key sweep — finalize uses key_sweep_dirs (plus /root) and key_sweep_files"
  else bad "finalize key sweep — finalize no longer uses key_sweep_dirs + key_sweep_files"; fi
  # finalize: keys always removed (no keep branch, no flag), every account
  if ! grep -q 'cloud_init_reinjects\|KEEP_AUTHORIZED' "$HERE/provision/steps/90-finalize.sh" \
     && grep -q 'authorized_keys' "$HERE/provision/steps/90-finalize.sh" \
     && grep -q '\$3>=1000' "$HERE/provision/steps/90-finalize.sh"; then
    ok "finalize — authorized_keys removed unconditionally, every uid>=1000 account + root scrubbed, no keep flag"
  else bad "finalize — a keep-keys branch/flag is back, or the account set shrank to the target user"; fi
  # The tracked dotfiles must PARSE with their own tools — a syntax slip in a
  # file that ships to every box is the cheapest bug to catch here. git is
  # always present; zsh and tmux are checked where installed — the stock
  # GitHub runners have neither (the first push went red on zsh). Added with
  # the 2026-09-13 housekeeping pass (T1/T3/T5/T7/T11).
  if command -v zsh >/dev/null 2>&1; then check "dotfiles — .zshrc parses (zsh -n)" zsh -n "$HERE/.zshrc"
  else skip "dotfiles — .zshrc parse (zsh not installed here — the GitHub runners lack it; found in CI 2026-09-13)"; fi
  check "dotfiles — .gitconfig parses (git config --list)" git config --file "$HERE/.gitconfig" --list
  # tmux never fails on a bad config — `start-server -f bad.conf` exits 0 and
  # hides the error behind a "config error" prompt at attach time, and
  # `source-file` prints "invalid option: …" but still exits 0. The only honest
  # signal is source-file's stderr, so assert it is EMPTY (mutation-checked
  # with a bogus option).
  if command -v tmux >/dev/null 2>&1; then
    local tmo
    tmo="$(command tmux -L smoke-dry -f /dev/null start-server \; source-file "$HERE/.tmux.conf" \; kill-server 2>&1)"
    if [ -z "$tmo" ]; then ok "dotfiles — .tmux.conf sources with no errors (headless server)"
    else bad "dotfiles — .tmux.conf errors: $tmo"; fi
    # OSC 52 from programs reaches the clipboard only with set-clipboard on:
    # tmux's default `external` drops it, and allow-passthrough covers only
    # DCS-wrapped sequences (2026-10-17, reproduced on a private server).
    tmo="$(command tmux -L smoke-dry -f /dev/null start-server \; source-file "$HERE/.tmux.conf" \; show -gv set-clipboard \; kill-server 2>&1)"
    if [ "$tmo" = on ]; then ok "dotfiles — .tmux.conf passes programs' OSC 52 copies on (set-clipboard on)"
    else bad "dotfiles — .tmux.conf set-clipboard is '$tmo', not on: OSC 52 from nvim/ssh never reaches the clipboard"; fi
  else skip "dotfiles — .tmux.conf parse (tmux not installed here)"; fi
  # verify's "zsh starts clean" must judge the output, not just the exit status:
  # a fake zsh that prints an error and exits 0 has to fail it, a silent one has
  # to pass (2026-10-17 — the old check passed with errors on screen).
  if command -v script >/dev/null 2>&1; then
    local zfake; zfake="$(mktemp -d)"
    mkdir -p "$zfake/noisy" "$zfake/quiet"
    printf '%s\n' '#!/bin/sh' 'echo "zsh: something went wrong" >&2' 'exit 0' > "$zfake/noisy/zsh"
    printf '%s\n' '#!/bin/sh' 'exit 0' > "$zfake/quiet/zsh"
    chmod +x "$zfake/noisy/zsh" "$zfake/quiet/zsh"
    if ! PATH="$zfake/noisy:$PATH" zsh_starts_clean && PATH="$zfake/quiet:$PATH" zsh_starts_clean; then
      ok "verify — 'zsh starts clean' fails a start that prints an error and passes a silent one"
    else bad "verify — 'zsh starts clean' cannot tell a noisy start from a silent one"; fi
    rm -rf "$zfake"
  else skip "verify — zsh-starts-clean helper (script(1) not installed here)"; fi
  # verify's checks on step 80's notes (2026-11-30): deleting the notes is the
  # documented cleanup, so a content check runs only while they exist — a
  # missing file is a skip, never a failure, and never a vacuous pass of a
  # negated check (grep on a missing file is "no match"). Driven with a scratch
  # HOME: present + matching / present + not matching / absent, both helpers.
  local nh nout; nh="$(mktemp -d)"; printf 'the font is installed system-wide\n' > "$nh/PROVISION-NEXT-STEPS.md"
  nout="$( HOME="$nh"; notes_check c1 "installed system-wide"; notes_check c2 "choose ONE"
           notes_checkno n1 "choose ONE"; notes_checkno n2 "installed system-wide"
           rm -f "$HOME/PROVISION-NEXT-STEPS.md"; notes_check c3 "installed system-wide"; notes_checkno n3 "choose ONE" )"
  nout="$(sed 's/\x1b\[[0-9;]*m//g' <<<"$nout")"
  if grep -q '✓ c1$' <<<"$nout" && grep -q '✗ c2$' <<<"$nout" && grep -q '✓ n1$' <<<"$nout" && grep -q '✗ n2$' <<<"$nout" \
     && grep -q -- '- c3 — notes deleted' <<<"$nout" && grep -q -- '- n3 — notes deleted' <<<"$nout"; then
    ok "verify — notes checks pass/fail on the content while the file exists and skip once it is deleted"
  else bad "verify — notes checks: $(tr '\n' ' ' <<<"$nout")"; fi
  rm -rf "$nh"
  # ...and every content check goes through those helpers: no other line in
  # verify.sh may grep the notes file itself (the four that did are why a
  # tidied box failed, or passed vacuously).
  local ndirect; ndirect="$(grep -nE 'grep [^|]*PROVISION-NEXT-STEPS\.md' "$HERE/tests/verify.sh" || true)"
  if [ -z "$ndirect" ]; then ok "verify — no check reads the notes file except through notes_check/notes_checkno"
  else bad "verify — reads the notes file directly:$(printf '\n    %s' "$ndirect")"; fi
  # The one place absence IS a failure: a first-boot clone cannot have deleted
  # its notes yet, so the golden-clone audit still requires them.
  if sed -n "/^v_golden_clone() {/,/^}/p" "$HERE/tests/verify.sh" | grep -qF 'test -f "$HOME/PROVISION-NEXT-STEPS.md"'; then
    ok "verify — the golden-clone audit still requires the notes file (first boot: nothing deleted yet)"
  else bad "verify — v_golden_clone no longer requires ~/PROVISION-NEXT-STEPS.md"; fi
  # The modern-defaults keys and the global ignore hook (2026-09-13). One
  # representative from each concern: a behaviour key, the ignore file the
  # manifest ships, and the delta feature lazygit's config selects by name.
  local gd
  for gd in pull.rebase=true core.excludesfile=~/.config/git/ignore delta.lazygit.side-by-side=false init.defaultbranch=main; do
    if [ "$(git config --file "$HERE/.gitconfig" --get "${gd%%=*}" 2>/dev/null)" = "${gd#*=}" ]; then ok ".gitconfig ${gd%%=*} = ${gd#*=}"
    else bad ".gitconfig ${gd%%=*} — expected ${gd#*=}, got '$(git config --file "$HERE/.gitconfig" --get "${gd%%=*}" 2>/dev/null)'"; fi
  done
  # The two zsh integrations must keep their order: fzf binds Ctrl-R too, and
  # only because atuin's init runs LATER does atuin keep it (last binding wins).
  if [ "$(grep -n 'fzf --zsh' "$HERE/.zshrc" | cut -d: -f1 | head -1)" -lt "$(grep -n 'atuin init zsh' "$HERE/.zshrc" | cut -d: -f1 | head -1)" ] 2>/dev/null; then
    ok ".zshrc — fzf integration is sourced BEFORE atuin (atuin keeps Ctrl-R)"
  else bad ".zshrc — fzf must be sourced before atuin, or fzf steals Ctrl-R"; fi
  # .gitconfig ships to EVERY box via dotfiles.list, but git-delta is in the
  # FULL Brewfile only (minimal drops the niceties; install.sh installs fewer
  # still). Two real failure modes, one of which bit during development:
  #   1. git-config treats an UNQUOTED `;` as a comment, so the value is
  #      silently truncated at the first one and every paged git command dies
  #      with "Syntax error: end of file unexpected".
  #   2. An unguarded pager breaks `git diff` outright where delta is absent.
  local gk gv
  for gk in core.pager interactive.diffFilter; do
    gv="$(git config --file "$HERE/.gitconfig" --get "$gk" 2>/dev/null)"
    if [ "${gv%fi}" != "$gv" ]; then ok ".gitconfig $gk — value intact (not cut at ';')"
    else bad ".gitconfig $gk — truncated or missing: '$gv'"; fi
    # PATH without the brew prefix = a box that never installed delta.
    if printf 'x\n' | PATH=/usr/bin:/bin LESS=FRX sh -c "$gv" >/dev/null 2>&1; then
      ok ".gitconfig $gk — falls back cleanly with delta absent"
    else bad ".gitconfig $gk — fails when delta is absent"; fi
  done
  # Same two failure modes for the gh credential helper (added 2026-09-13 after
  # the Gen-3 clone had gh logged in and still could not push): the value must
  # survive git-config's `;`-comment rule, and with gh ABSENT it must stay
  # silent so git falls through to its own prompt instead of erroring.
  local ch
  ch="$(git config --file "$HERE/.gitconfig" --get 'credential.https://github.com.helper' 2>/dev/null)"
  if [ "${ch%\}; f}" != "$ch" ] && grep -q 'command -v gh' <<<"$ch"; then
    ok ".gitconfig credential helper — intact and guarded on gh"
  else bad ".gitconfig credential helper — truncated, unguarded or missing: '$ch'"; fi
  if out="$(printf 'protocol=https\nhost=github.com\n' | PATH=/usr/bin:/bin GIT_TERMINAL_PROMPT=0 \
             git -c "credential.https://github.com.helper=$ch" credential fill 2>&1)"; then
    bad ".gitconfig credential helper — produced credentials with gh absent?!"
  elif grep -q 'Syntax error\|not found' <<<"$out"; then
    bad ".gitconfig credential helper — errors when gh is absent: $out"
  else ok ".gitconfig credential helper — silent with gh absent (git falls through to its prompt)"; fi
  # A real identity goes in ~/.gitconfig.local, which .gitconfig includes LAST:
  # ~/.gitconfig is managed, so an identity typed into it is put back to the
  # placeholder by the next re-run. Scratch HOME; every path absolute ("$gch/…"),
  # never ~/…, which the calling shell would expand to the REAL home.
  local gch gplace
  gch="$(mktemp -d)"; cp "$HERE/.gitconfig" "$gch/.gitconfig"
  gplace="$(git config --file "$HERE/.gitconfig" user.name)"
  gwho() { env HOME="$gch" GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME="$gch/.config" git config user.name; }
  if [ "$(gwho)" = "$gplace" ]; then
    git config --file "$gch/.gitconfig.local" user.name "Local Person"
    if [ "$(gwho)" = "Local Person" ]; then ok ".gitconfig — ~/.gitconfig.local is included last and overrides the placeholder (absent file ignored)"
    else bad ".gitconfig — ~/.gitconfig.local does not override the placeholder (include missing or not last)"; fi
  else bad ".gitconfig — placeholder identity not read in a clean HOME"; fi
  unset -f gwho; rm -rf "$gch"
  nst_case "follow-ups: git identity goes to ~/.gitconfig.local" "/nonexistent" -- \
    "git config --file ~/.gitconfig.local user.name"

  # ── the "no non-root user" edge ────────────────────────────────────────────
  # The auto-detect chain's last rung is a GUESS ("ubuntu") and was never
  # checked, so a box with no non-root account got an EMPTY $TARGET_HOME
  # instead of a refusal. Sourcing lib.sh mutates nothing, so exercising the
  # real (non-dry) die path is safe in this tier.
  #
  # BOTH `getent` and `id` are shimmed. Shimming only getent would make the
  # test vacuous on any host that happens to have a real `ubuntu` account —
  # it would pass without ever reaching the guard.
  local shim; shim="$(mktemp -d)"
  printf '#!/bin/sh\nexit 2\n' > "$shim/getent"
  printf '#!/bin/sh\nfor a in "$@"; do case "$a" in ubuntu|__nosuch__) exit 1;; esac; done\nexec /usr/bin/id "$@"\n' > "$shim/id"
  chmod +x "$shim/getent" "$shim/id"
  local nro nrc
  nro="$(PATH="$shim:$PATH" PROVISION_USER='' SUDO_USER=__nosuch__ DRY_RUN=0 \
         bash -c 'source "$1"/provision/lib.sh' _ "$HERE" 2>&1)"; nrc=$?
  if [ "$nrc" = 1 ] && grep -q "No non-root user on this box" <<<"$nro"; then
    ok "no-non-root-user — refused (exit 1)"
  else bad "no-non-root-user — exit $nrc, said: $nro"; fi
  nro="$(PATH="$shim:$PATH" PROVISION_USER='' SUDO_USER=__nosuch__ DRY_RUN=1 \
         bash -c 'source "$1"/provision/lib.sh' _ "$HERE" 2>&1)"; nrc=$?
  if [ "$nrc" = 0 ] && grep -q "no non-root user found" <<<"$nro"; then
    ok "no-non-root-user — dry-run warns, never blocks a preview"
  else bad "no-non-root-user (dry) — exit $nrc, said: $nro"; fi
  rm -rf "$shim"
}
