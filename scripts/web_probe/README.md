# Web probe rig: playwright-core + chromium against the live WASM export

The acceptance vehicle for the Accessibility + Agent-Action layer
(`labs/prd-accessibility.md`). The probes boot the REAL web export in a
real chromium, consume the A11yService `[A11Y]` JSON stream from the
browser console, and act by action name at the rects the game itself
reports -- zero hardcoded coordinates; the oracles are the game's own
log marks.

Built and proven across R32-R33 (engine boot + sandbox GL recipe), R35
(the full menu -> world journey by action name), and R37 (in-world
entity entries).

## Layout

| File | What it does |
|------|--------------|
| `probe_boot.js` | Boot smoke: serves `web/`, launches chromium, waits for canvas + cross-origin isolation + the Godot banner. Exit 0 = the engine booted. |
| `probe_a11y.js` | Full journey: Start -> register (email-bound) -> lobby -> Create New -> species -> class -> Enter World (each hop verified by log marks), a pixel check that the world + terrain DRAW, pause/resume, then the in-world entity step (spawn-dependent, reported not hard-failed). |
| `probe_mount_journey.js` | The mount journey (R47): guest -> world -> menu bar -> the Mounts stable -> BUY the starter (lawful: role-0 starter kit 500g, the 150g level-1 Meadow Pacer) -> summon -> gallop -> air-tap demount. Oracles are RideService's GameLog audit marks PLUS batching-proof a11y label transitions (Buy -> Ride -> Dismiss -> Ride). |

## Setup

1. Node 18+ (22 tested).
2. `bun install` (or `npm install`) in this directory for
   `playwright-core`.
3. A chromium build. playwright-core resolves its browser cache
   automatically (`~/.cache/ms-playwright`); override with
   `PROBE_CHROME=/path/to/chrome`.

The probes run **headless by default** and need no display server: chrome's
own swiftshader supplies WebGL2, so `xvfb` and `mesa-vulkan-drivers` are not
required (installing a Vulkan stack in a sandbox has taken whole sessions
down). Set `PROBE_HEADED=1` to watch a run in a real window.

## Run (from the repo root)

    sh scripts/pack_web.sh                           # refresh web/game.pck
    node scripts/web_probe/probe_boot.js
    node scripts/web_probe/probe_a11y.js
    node scripts/web_probe/probe_agent_wire.js
    node scripts/web_probe/probe_mount_journey.js

`probe_agent_wire.js` is gated in CI (`web-ci.yml`, job `probe-agent-wire`)
against the wasm bundle the export job produces, and takes ~3 min.

## Env vars

| Var | Default | Purpose |
|-----|---------|---------|
| `PROBE_CHROME` | playwright browser cache | chromium binary to launch |
| `PROBE_PORT` | 8134 (boot: 8123, wire: 8138) | local static server port |
| `PROBE_WEB` | `<cwd>/web` | export directory to serve |
| `PROBE_OUT` | `/tmp` | directory for screenshots + the console dump on failure |
| `PROBE_HEADED` | unset (headless) | set to `1` to launch a real window instead of headless |

## What PASS means

- **boot**: canvas created + `window.crossOriginIsolated` +
  `Godot Engine v` banner in the console.
- **a11y journey**: every hop verified by the game's own marks
  (`Game state changed: ...`, `Linked new character`, world
  registration) plus zero SCRIPT ERROR / pageerror lines; the
  `[A11Y]` stream announced the actions that were clicked; and the
  world frame's GROUND band is not flat dark (the world + terrain
  actually drew). The entity step reports whether `kind=entity`
  entries ("Attack <name>") were announced and activates one if so;
  the damage path itself is pinned by `game/tests/test_a11y_service.gd`
  with hard assertions.

## Known sandbox limitation

At 2-4 fps software GL the first world frames are still black while
the clipmap bakes; `probe_a11y.js` polls (up to ~180s) until the frame
is no longer flat dark rather than trusting a fixed sleep. If it still
reports `RENDER-FAIL`, screenshots in `$PROBE_OUT/syn_a1_*.png` and the
console dump `$PROBE_OUT/syn_a1_console.txt` are the forensics. On a
GPU-capable machine the same commands complete far faster.

`scripts/serve_web.py` is the repo's manual static server (same COOP/
COEP headers) for browsing the export by hand.

## Bootstrapping the rig on a bare image

A fresh cloud sandbox has no browser, no `glib`, and no export templates, so
every probe fails with `exitCode=127` until the eye exists. This is the recipe
that works with **no root** (measured 2026-12-02, Ubuntu 24.04):

```sh
# 1. The rig itself (installs into this directory).
npm install --prefix scripts/web_probe
node scripts/web_probe/node_modules/playwright-core/cli.js install chromium

# 2. The 20 system libraries chromium is linked against. `ldd` on the
#    headless shell names them; resolve the closure and unpack it to a prefix.
B=~/.cache/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell
ldd "$B" | grep 'not found'
mkdir -p /tmp/al/partial /tmp/ac/archives/partial /tmp/debs /tmp/chromelibs
apt-get -o Dir::State::lists=/tmp/al -o Dir::Cache=/tmp/ac update
ALL=$(apt-cache -o Dir::State::lists=/tmp/al depends --recurse \
  --no-recommends --no-suggests --no-conflicts --no-breaks \
  --no-replaces --no-enhances \
  libx11-6 libxcomposite1 libxdamage1 libxext6 libxfixes3 libxrandr2 \
  libasound2t64 libatk1.0-0t64 libatk-bridge2.0-0t64 libatspi2.0-0t64 \
  libdbus-1-3 libgbm1 libglib2.0-0t64 libnspr4 libnss3 libxcb1 libxkbcommon0 \
  | awk '/^[a-zA-Z0-9][^ ]*$/ {print $1}' | sort -u)
(cd /tmp/debs && apt-get -o Dir::State::lists=/tmp/al -o Dir::Cache=/tmp/ac \
  download $ALL)
for d in /tmp/debs/*.deb; do dpkg -x "$d" /tmp/chromelibs; done
export LD_LIBRARY_PATH=/tmp/chromelibs/usr/lib/x86_64-linux-gnu
"$B" --version          # Google Chrome for Testing ...
```

`/tmp` does not survive a session: redo steps 1-2 (about 90 s) rather than
trusting a stale prefix. `PROBE_CHROME` can point at any chrome that already
runs.

A **local** target also needs `web/game.pck`, which is gitignored and fetched
from R2 at runtime by the deployed site. Build it from the tree under test:

```sh
# 1.28 GB, once per machine -- the web export templates for the pinned engine.
curl -sL -o /tmp/et.tpz \
  https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_export_templates.tpz
mkdir -p /tmp/etx && (cd /tmp/etx && unzip -oq /tmp/et.tpz)
mkdir -p ~/.local/share/godot/export_templates/4.7.2.stable
cp /tmp/etx/templates/* ~/.local/share/godot/export_templates/4.7.2.stable/

# 2. Pack and play. `pack_web.sh` also rewrites the tracked web/game.pck.hash;
#    revert that when the pack was only for your eyes (`git checkout -- web/game.pck.hash`).
sh scripts/pack_web.sh
node scripts/agent_play/play.mjs start
node scripts/agent_play/play.mjs act "Start playing"
```

That pck renders what THIS tree builds, which is the point: a screenshot of
`web/game.pck` from R2 shows the deployed build, not the branch in front of
you.
