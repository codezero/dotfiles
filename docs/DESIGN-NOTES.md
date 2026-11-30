# Design notes — why this repo is the way it is

This repo turns a fresh Ubuntu 26.04 into a working machine, and it is deliberately plain Bash.
Most of what follows was learned by **running it on real hardware and finding out**, which is
also why so much of the code is commented with a *reason* rather than a description.

`CLAUDE.md` and `provision/README.md` hold the **rules** — what a change must not break.
This file holds the **record**: what was built, what it cost to get right, and what was
deliberately not done. It exists because the public repo carries no history before its
parentless root commit (re-exported 2026-10-08; first re-published 2026-09-23). The full
history since 2026-05-24 — every older commit, and the `golden/gen-3` and `gen-4` tags — lives
in the owner's private archive repo, and the owner's engineering log is a separate untracked
file. Everything below is what was worth carrying out of them.

---

## The two roles, and why they never merged

1. **Fresh Ubuntu → clean, credential-free machine.** A golden image is *never* built from the
   owner's daily box, because that box holds credentials. Credentials land on a clone
   afterwards, by hand.
2. **A re-runnable bring-to-latest layer** on top of an existing image, to keep it current.

Everything else follows from those two. Re-running must be safe (idempotent), a build must be
able to fail loudly (`STRICT`), and "reproducible" means *re-runnable to the same state and
recorded* — not version-pinned. See `provision/README.md#versions--recorded-not-pinned`.

---

## Golden images: the generations

Each generation is a full desktop image, built on a **throwaway** box from a reviewed commit,
captured, and then audited on a **booted clone** (`smoke-test.sh verify S8`). A generation's
value is what it proved and what it broke.

| Gen | When | Built with | What it proved / found |
|---|---|---|---|
| **Gen-1** | 2026-05-25 → 05-27 | `GOLDEN_IMAGE=1`, later `+INSTALL_DESKTOP=1` | First strict build. Both the pass *and* the abort proven: an un-removable credential (`chattr +i`) made finalize `die` instead of capturing a dirty image. Found three live-only bugs — `as_user` corrupting exit status through a login shell, the real run's follow-up text printed under `--dry-run`, completions installed 0600 so `compinit` refused them. |
| **Gen-2** | 2026-06-07 | re-run *on* a Gen-1 clone | The iterate-on-golden path: a re-run reaches `Finalize done`, the post-provision notes survive the wipe, copies stay copies. The trap it taught: a re-run on a golden clone must keep `DOTFILES_COPY=1` — without it, every copy that differs from the checkout is backed up and replaced by a symlink into a repo path the image may not keep (identical copies are left alone). `GOLDEN_IMAGE=1` belongs only on a throwaway clone that is building the next image, never on a VM in use: it scrubs every account. |
| **Gen-3** | 2026-09-12 | `+INSTALL_DESKTOP=1` | First image whose clone was audited live rather than by hand: 67/70. The dock lacked Alacritty because the GNOME favourites still named the *snap* id of the old dev box's Alacritty — the exact drift the dogfooding exists to kill. Also: the SSH-host-key check assumed sshd, and `~/.gnupg`/atuin are legitimately recreated at first login. 84/84 after the fixes. |
| **Gen-4** | 2026-09-13 | `+APT_UPGRADE=1 +GOLDEN_POWEROFF=1` | First image with the versions lock emitted **in-build** and every install-time script pinned. First clone to pass its first-boot audit clean: 95/95, zero drift against the lock written inside the build. It took two attempts — see the needrestart and atuin entries under Gotchas. |
| **Gen-5** | 2026-10-08 | `+APT_UPGRADE=1 +GOLDEN_POWEROFF=1`, from the public repo's root commit | First with the 2026-09-22 security model (nothing root-side writes `$HOME`; finalize fail-closed for every account), and the first built from the re-exported public history — its lock's `repo:` is that root commit. Three rehearsal builds first; the first two stopped on key-sweep false alarms (see *Skip by where*). Clone `verify S8` 106/0/0, the first with nothing skipped. Lock vs Gen-4: 47 versions moved, 3 rows added (the two inbound-ssh terminfo packages and a new Homebrew OpenSSL), none removed. |

The daily desktop has been a clone of the current generation since Gen-3 — the repo is
developed on a machine it built. That removed a standing caveat from every test note ("the dev
box is old and is not a verification target") and immediately surfaced three bugs that only a
real desktop session shows (kitty's font fallback, a tripled prompt glyph, a missing git
credential helper).

---

## Live-test record

Every scenario below ran on real hardware — `smoke-test.sh scenarios` prints the current
runbook and the audit each one maps to. The point of the table is what each *found*.

| # | Scenario | Found |
|---|---|---|
| S1 | lint + dry tier | (the pre-commit gate itself) |
| S2/S3 | plain run, then re-run | idempotence; a non-login `as_user` shell is required — a login shell runs `~/.bash_logout`, which fails without a tty and corrupts the step's exit status |
| S4 | desktop | `apt_preflight`'s wait for the background updaters was **unbounded** and could hang longer than the problem it solved; the Nerd Font was installed but GNOME's `monospace-font-name` never pointed at it, so the stock terminal drew tofu while Alacritty looked fine |
| S5 | rootless Docker | a failed rootless setup still switched the Docker context and broke even rootful use, so the switch is now gated on success; and (proved in S14) a context *named* `rootless` proves nothing — the audit reads `docker info` (`SecurityOptions`, `DockerRootDir`) |
| S6 | copy mode | "the run logged the word copy" is not evidence; only a byte-for-byte comparison is |
| S7/S8 | golden, golden-desktop | see the generations above |
| S9 | iterate on a golden | the keep-`DOTFILES_COPY` trap (Gen-2) |
| S10 | `install.sh` | a redirected run parked on an **invisible** sudo prompt (sudo reads the tty, prints to stderr) — hence the explicit `[0/7]` priming; and the tmux plugin nagged on every shell start because the bootstrap shipped `.tmux.conf` without tmux. Re-proven bare-metal later: **it needs its own box** — Homebrew is one owner per prefix, so a second user on someone else's provisioned box cannot get past `[5/7]` |
| S11/S14 | `PROFILE=minimal`, ± rootless | the lean box keeps Docker on purpose; `command -v` guards in `.zshrc` are what make it start silently |
| S12 | `APT_UPGRADE=1` | "N packages can be upgraded" never reaches zero, by design — see Gotchas |
| S13 | real cloud-init | cloud-init does **not** assign uid 1000 in `users:` list order; `chsh` works with no controlling terminal; a primary group ≠ username exercises code that had never run |
| S13×S11 | cloud-init **and** `PROFILE=minimal`, one box | the versions lock had **no `repo:` field**: it is emitted as the target user, and git refuses to parse a repo owned by someone else — under cloud-init the repo is root-owned in `/opt`, so the one field saying *which commit produced this* silently vanished. Only this path could show it; four months of desktop runs never did |
| S15 | `HEADLESS=1` | the full CLI set with every GUI install skipped — one `gui_wanted` gate, not a third profile |

**Every scenario in that table has run on real hardware at least once.** The last full runs
were cloud-init and `install.sh` (2026-09-24) and the Gen-5 build (S8, 2026-10-08). Commits
since then that no box has run yet say so in their own bodies — debt still to collect, not
proof. The pattern worth keeping: a live run usually finds a defect no tier could see, and
rarely the one that was expected — which is the argument for running them at all rather than
reasoning about them.

A second pattern produced most of the guards in `tests/`: **writing a rule down precisely is
what exposes that nothing enforces it.** It happened at least six times — two flags documented
in the table but missing from the typo guard, composition rules stated in the runbook but not
refused by `verify`, a "boot package" definition that lived in two places, the no-non-root-user
edge that turned out to need code rather than a sentence. The habit that follows: when a fact
gets written down, check the same commit that something goes red when it stops being true.

---

## Decisions, and what would reopen them

- **Plain Bash, no build layer.** Packer and chezmoi were evaluated in detail and declined.
  Packer is *mismatched*, not merely unnecessary: finalize deletes the SSH host keys and wipes
  `/tmp` as its last acts, so a build driven over SSH would destroy its own transport, and the
  audit that matters runs on a **booted clone**, which no build-time provisioner can do.
  chezmoi would replace the one mechanism proven in every scenario and would cost `install.sh`
  its "git is the only dependency" property. *Reopen if*: images must be built unattended from
  CI (write a shellcheck'd Bash script, not HCL), or two machines need genuinely different
  dotfile **content** rather than different file sets.
- **No `PIN_VERSIONS=1` mode.** Homebrew cannot be version-pinned — versioned formulae exist
  only where a maintainer made one, `brew pin` only freezes what is already installed, and the
  Brewfile has no version field. A flag that *reads* as reproducible while the largest group
  floats underneath is worse than no flag. The honest claim is "this commit, built on this
  date, produced these versions" — which is what `versions.lock` records.
- **Code that executes at install time IS pinned** (`provision/pins.sh`) — installer scripts
  and the shell-code clones that run in every shell. That is a security control, not a version
  policy, and the distinction is deliberate: *tools* float and the lock records them.
- **Homebrew attestations: documented, not enabled.** Verification needs a GitHub token;
  a credential-free build box has none, so enabling it would break every golden. `brew verify`
  post hoc is documented instead.
- **No inventory exporter.** `inventory-export.sh` regenerated `apt.list`, `flatpak.list` and
  the `Brewfile` from `apt-mark showmanual` and `brew bundle dump`. It was deleted once
  re-running it had come to make the lists strictly worse. Measured on the daily box, it took
  `apt.list` from 65 entries to 95, and all thirty additions were noise: the Essential/required
  set its own header promised to exclude, that box's kernel ABI, the build dependencies step 36
  installs itself, and step 20's rootless prerequisites — while silently dropping a real entry
  that no live state could justify. It also flattened the Brewfile's per-tool rationale
  comments into Homebrew's generic blurbs. Underneath sat a genuine bug: `sort` under a UTF-8
  locale ignores the hyphen, so `ibus-table-cangjie-big` sorts after `…cangjie5` while `comm`
  compares bytes, and both subtractions stopped working from the first mismatch onward. The
  lists had quietly stopped being an export and become curated inputs. What is lost is real and
  small: nothing now notices a package installed by hand months ago and never written down —
  but at thirty noise lines to zero real ones, the script was not delivering that signal
  either. *Reopen if*: the lists must track a machine automatically rather than be chosen — in
  which case it needs `LC_ALL=C` on every sort and a pruning pass, not a revert.

- **apt dependencies are not in the lock.** A `dep` row per installed package was tried in
  2026-09 and removed the same day. It made the lock wrong by construction — the lock is written
  before `apt-get autoremove`, and dependencies are exactly what autoremove deletes — and its
  report got swallowed by the audit. For apt, the lock records the packages the repo *names*;
  brew, cask and mise rows include dependencies, because those tools manage their own trees. To
  see apt dependency drift, diff `dpkg-query -W` output between two boxes. *Reopen if*: dependency drift has to be
  audited routinely — then emit it after the last package change, as its own file.
- **The tracked `.gitconfig` carries a placeholder identity** — the owner's handle and an
  address that receives no mail — so commits work on a fresh box; a placeholder that refuses to
  commit would only add ceremony. A real identity, the owner's included, goes in
  `~/.gitconfig.local`, which the tracked file includes last: `~/.gitconfig` is managed, so an
  identity typed into it was quietly put back by the next re-run — the on-box notes had been
  telling people to do exactly that.
- **No tmux session persistence, no btop config.** Persistence would add two more pinned clones
  and a footgun (its autosave can recreate files *after* the golden scrub) for something the
  terminal's own tabs cover; btop rewrites its config on every exit, which would make a
  symlinked repo copy churn.
- **No snap from provisioning.** Alacritty — the one thing that wanted it — is built with
  `cargo install`, so provisioning needs no snapd. It does not remove snapd either: stock
  desktop images ship it, and the dock pins the Firefox, Thunderbird and App Center snaps on
  purpose. Snap's confinement was also the best explanation for the AI agent's sandbox failing
  on the old box (not provable once that box was retired).
- **Docker: root-run in provisioning and in every golden; rootless is each VM's own opt-in.**
  Whoever uses a VM — a person or an agent — is encouraged to switch it to rootless, the more
  secure mode, with the recipe in `~/PROVISION-NEXT-STEPS.md` or `DOCKER_ROOTLESS=1` on a
  normal run; never with the `docker` group, which is root-equivalent. Golden images stay
  rootful so each clone chooses. The reason long given for that — rootless needs a host-wide
  AppArmor relaxation that every clone would inherit — does not hold on the daily box, where
  rootless has run since 2026-10-09 with the restriction on (see the user-namespace gotcha).
  Step 25 and the docs still assume the relaxation until one `DOCKER_ROOTLESS=1` run on a fresh
  box confirms otherwise.
- **No `KEEP_AUTHORIZED_KEYS` escape hatch.** A golden keeps no access material for any
  account. A cloud clone gets its keys back from cloud-init; a local clone is logged into at
  the console first.

---

## Gotchas that outlive the code

- **A bare `apt-get` is interactive.** When `apt-get autoremove` drops the old kernel after an
  upgrade installed a new one, needrestart asks "restart services?" — its output sent to
  `/dev/null`, its stdin still on the tty — and the build waits forever. Everything goes through
  the `apt_get` wrapper, which sets noninteractive mode and `NEEDRESTART_MODE=a` and detaches
  stdin; the dry tier rejects `apt-get` in command position in any step.
- **`apt-get upgrade` never installs a new package *name*,** so a kernel ABI bump (a new
  `linux-image-…` name every time) is held back by design, and Ubuntu's phased updates hold
  back another slice. "N can be upgraded" reaching zero is not the goal.
- **A shell with `atuin` records at pre-exec** — including the `poweroff` you type after the
  scrub, which recreates the history database *inside* the image. `unset HISTFILE` never
  covered that. `GOLDEN_POWEROFF=1` exists so nothing is typed after finalize at all.
- **Probe the program that matters, not a stand-in.** `kernel.apparmor_restrict_unprivileged_userns=1`
  (the default since Ubuntu 24.04) does not stop a program from creating a user namespace: an
  unconfined program is moved into AppArmor's `unprivileged_userns` profile, which strips its
  capabilities inside it. On 26.04 `unshare --user true` therefore succeeds and
  `unshare --user --map-root-user true` fails (`write failed /proc/self/uid_map`). A program
  whose own AppArmor profile grants `userns` is exempt, and the apparmor package ships such a
  profile for `/usr/bin/rootlesskit` — so Docker's packaged rootless mode runs with the setting
  at 1 (on the daily box since 2026-10-09; Docker's docs say the same for the deb install on
  24.04+). An earlier note here called the `unshare` test a false OK and concluded that rootless
  needs the setting relaxed; neither held up on 26.04, and the second was inferred, never
  observed.
- **Never run an Electron app's `--version` in a headless audit** (VSCodium, Cursor) — it can
  hang with no output. Use `dpkg-query -W`.
- **`gh`'s token lives in the system keyring,** not in `~/.config/gh`. Copying that directory
  to a new machine carries the account name and nothing else; `gh auth login` is a per-machine
  step, and until it runs `git push` fails through the credential helper.
- **kitty's `window_padding_width` is in points, not pixels** — copying Alacritty's numbers
  makes the window a third roomier than intended. kitty also ignores GNOME's monospace font
  setting, so it has to pin the family itself.
- **lazygit rewrites its own config** in place when the schema changes, which shows up as
  drift on a copy-mode box. Keep the shipped file on the current schema.
- **ssh forwards `TERM`, not the terminfo behind it.** A modern terminal sets `TERM` to its own
  name, so connecting from kitty to a box with no `xterm-kitty` entry makes every ncurses tool
  there fail with "unknown terminal type" — `less`, `vim`, `clear`, and the prompt's own
  probing. What a box needs is therefore decided by the *client*, and is independent of which
  terminal (if any) the box has: it belongs in the apt lists, not in a terminal's install step.
  The first fix missed this twice — `kitty-terminfo` alone covers kitty clients and nothing else
  (the copy inside the kitty tarball is reachable only through kitty's own `$TERMINFO`), and it
  left `install.sh`, the entry point most likely to be run on a box you only ever ssh into.
  `ncurses-term` turned out to cover alacritty, wezterm and foot already, so both packages ship
  on every profile. Ubuntu ships a `ghostty` entry but not `xterm-ghostty`, Ghostty's default
  `TERM`, and will never cover whatever ships next — that case is the client's
  (`infocmp -x … | ssh host 'tic -x -'`).
- **An audit that *replaces* another inherits none of its later checks.** `verify installsh`
  deliberately does not run `v_core` — install.sh installs about nine fewer things — so a check
  added to `v_core` silently does not apply to an install.sh box, which is the shape most likely
  to be reached only over ssh. That is how S10 scored 28/28 on a box that answered "unknown
  terminal type" at every prompt for the person who connected to it. Shared checks now live in
  their own function that both audits call, with a dry-tier assertion that they still do.
- **A per-user `~/.terminfo` hides a missing system entry.** Step 36 used to `tic` Alacritty's
  entry into `$TARGET_HOME`, which covered exactly one account: a second user, or root via
  `sudo -i`, had nothing, and the invoking user's own copy made every check look green. Audits
  of system-wide state have to probe with `env -i`, or they pass off the one home that happens
  to be populated. `~/.terminfo` is the user's space and the repo no longer writes it.
- **A regex built in `awk -v` is not portable across mawk versions.** A test guard that
  extracted a shell function with `awk -v f="^name\(\) \{"` matched on Ubuntu 26.04's mawk
  and matched *nothing* on 24.04's, so the guard reported every function as missing its call —
  green locally, red on both CI runners, and not reproducible on the machine that wrote it. In
  a POSIX sed BRE `(`, `)` and `{` are literal and need no escaping, so `sed -n "/^name() {/,
  /^}/p"` has nothing left to differ. The wider rule this repo already states and that pass
  ignored: rehearse anything CI-visible in a stock `ubuntu:24.04` container first.
- **Skip by where, not by what.** Finalize's whole-image key sweep matched the words "PRIVATE
  KEY", and the first two real golden builds both aborted on documentation shipped by software
  this repo installs into homes: Homebrew's OpenSSL and libssh2 docs, then oh-my-zsh's `dotenv`
  README. Two wrong fixes first. Excluding only the folder that had tripped it found the next
  false alarm one run later — the failure message showed just five paths, so it was probably
  already in the list. Then a stricter "looks like a key file" rule silenced the docs but missed
  the two most common real leaks: a key pasted into a `.env` value, and a cloud service-account
  JSON with escaped newlines. The sweep now stays broad and skips only the software folders the
  repo installs from pinned or signed sources (`KEY_SWEEP_SKIP_IN_HOME` in `lib.sh`, plus
  Homebrew's prefix). A new install folder that ships key examples makes the build stop, not miss.
  The third rehearsal build went through clean, and its clone passed `verify S8` 106/0/0.
- **`setsid` does not simulate cloud-init** — `logname` resolves from the audit loginuid, which
  survives it. Only a systemd unit (or real cloud-init) has none.
- **A first-boot audit cannot see a 30-day bug.** oh-my-zsh's "time to update" reminder, set to
  the monthly cadence, printed at every shell start from day 30 on, whatever the pin: the
  pinned checkout is detached with no local `master`, so omz's update check assumes an update,
  and the only paths that restart its clock can never run there. Every golden clone passed its
  first-boot `verify` and then nagged a month later; the daily box did from 2026-11-07 until
  the clock was made the repo's to restart (provision runs and `bump omz`; finalize clears it
  so each clone's starts at its first shell).

---

## Security model

Two external assessments (2026-09-08, 2026-09-22) shaped the parts of this repo that look
paranoid. What they changed:

- **Identity pins must bind the check.** kitty's release is verified by signature, and the
  pinned fingerprint is passed to `gpg --assert-signer` at the call site. Without that, a key
  file with the real key *first* and an attacker key **appended** passed the pin and then
  validated a tarball signed by the appended key — the pin would have constrained nothing.
  The three apt vendors had the same shape (apt trusts every key in a `signed-by` file) until
  `verify_keyring` began refusing any key file with more than one primary key.
- **Nothing root-side writes into `$HOME`.** A root `chown`/`cp`/`rm`/`tar` through a path the
  user controls follows a planted symlink (`~/.config → /etc` turns `chown user ~/.config`
  into `chown user /etc`). Every write into a home goes through the user; `dotfiles-install.sh`
  is the single installer both entry points run, and it refuses uid 0 and any symlinked parent.
  Root may *read* a home (the finalize audit) but never writes one, and never executes a
  user-owned binary.
- **Finalize is fail-closed and covers every account** — each uid ≥ 1000 plus root, scrubbed as
  its own owner, `authorized_keys` always removed, and a verify pass that fails the build on any
  listed credential store, dotfile backup or registry auth left in a home, and on any private
  key anywhere under `/home` (bar the software folders this repo installs there, whose docs
  contain example keys) or `/root`. Proven against planted credentials in a container, including
  a private key outside every list, which the whole-image sweep caught — then on a real desktop
  build box in the Gen-5 rehearsals (2026-09-26 to 10-08), where it took three runs (see *Skip
  by where*).
- **Two checks guard against mistakes, not adversaries.** The golden build's clean-checkout
  check and the dry tier's scan for root writes into a home went through five review rounds;
  each of the first four found one more way around them — git can be told to look away from a
  file, and a text pattern can't fully understand shell — and the fifth was accepted once their
  purpose was written down. The lesson was to say what they are for:
  catching a forgotten commit, a stray file, a careless line. The builder is root on the build
  box anyway; SECURITY.md puts deliberate evasion out of scope. A real guarantee for the
  second would need every home write to go through one owner-context function — noted, not
  built.
- **A pin means the code, not the label.** A checkout sitting at the pinned commit with locally
  modified tracked files is refused rather than silently accepted or silently reset.

The limits that remain, stated plainly: nothing here defends against a malicious *upstream
release* except lag (re-provision on a monthly, observed cadence — never a cron), and nothing
short of freezing homebrew-core defends against a malicious formula. What the repo does is
narrow the surface from "trusts four moving branches at execution time" to "trusts reviewed
commits and checksums", and make everything else **visible** — which is what `versions.lock`
is for.
