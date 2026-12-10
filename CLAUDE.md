# VOLTLINE: architecture notes

Native macOS light-bike arena game. Swift + SwiftUI shell, custom Metal renderer, code-generated audio.
No SceneKit, no web views, no external assets: meshes, textures, music and sound are all generated at runtime.

## Build, test, install

- `swift test -c release`: headless simulation tests (VoltlineCore).
- `scripts/build_app.sh`: universal (arm64 + x86_64) release build, assembles `build/VOLTLINE.app`
  (Info.plist from `Resources/`, icon from `Tools/make_icon.swift`), ad-hoc signs, installs to
  `/Applications`, registers with LaunchServices and launches it. Flags: `--no-install`, `--no-open`.
- `VOLTLINE.app/Contents/MacOS/Voltline --selftest [--shots DIR]`: compiles every shader and pipeline,
  simulates every mode with AI riders, renders offscreen frames, prints timings, writes PNGs.
  `VOLTLINE_PRESET=low|medium|high|ultra` picks the preset; `VOLTLINE_BIKES=1` adds bike model shots.
- Diagnostics in the real app: `VOLTLINE_LOGFPS=1` logs frame rate every 5 s,
  `VOLTLINE_AUTOPLAY=arena|race|split` starts a match with AI-driven humans.

The Metal offline compiler is not required: shaders live in `Render/ShaderSource.swift` as a string and are
compiled at startup with `makeLibrary(source:)`.

## Release

- `scripts/package_release.sh`: universal build into `dist/VOLTLINE-macOS.dmg`, `.zip` and `SHA256SUMS.txt`
  (fails unless the binary has both arm64 and x86_64). Upload them to a GitHub release with these exact names:
  the README links to `releases/latest/download/VOLTLINE-macOS.dmg`.
- README art lives in `docs/`: screenshots come from `--selftest --shots` with `VOLTLINE_PRESET=ultra`;
  `swift Tools/make_brand.swift <icon-1024.png> <screenshot.png> docs` regenerates `logo.png`
  (icon PNG from `swift Tools/make_icon.swift <dir>.iconset`).
- `docs/social-preview.png` (GitHub Settings > Social preview, must stay under 1 MB) is a GitHub-style repo card:
  `swift Tools/make_social_card.swift <owner-avatar.png> <github-mark.svg> docs/social-preview.png`.
  Its badges mirror the README badges: update both together.
- CI (`.github/workflows/ci.yml`) runs `swift build` and `swift test` on macOS.

## Layout

```
Sources/VoltlineCore/        pure simulation, no AppKit/Metal (unit tested)
  Math.swift                 vector helpers, segment/ray intersection, SplitMix RNG
  Config.swift               modes, arenas, tracks, bike catalog, palette, match settings, input
  Trail.swift                light-wall polyline (committed points + live head), fade, wall segments
  Bike.swift                 bike state, stats, race progress
  Arena.swift                4 arenas: grid, stack (deck/ramps/kickers), rotor (spinning floor + sweepers), collapse
  Track.swift                closed Catmull-Rom race tracks, checkpoints, projection
  OccupancyGrid.swift        2.5 m grid of walls for AI flood fill
  AI.swift                   rival AI: ray casts, steering-arc simulation, opponent prediction, flood fill, race lines
  World.swift                fixed 120 Hz simulation: physics, collisions, energy cells, race logic, events
  Match.swift                best-of-5 round flow
  Replay.swift               ring-buffer replay recorder, ghost laps
  SaveData.swift             settings, unlocks, records (JSON in ~/Library/Application Support/VOLTLINE)
Sources/Voltline/            the app
  App/VoltlineApp.swift      entry point (`--selftest` or SwiftUI app)
  App/AppModel.swift         screens, menus (controller/keyboard/mouse), save, match start/finish, frame loop
  App/GameSession.swift      one match: stepping, cameras, round replay, banners, effects, audio cues, HUD feed
  App/MenuScene.swift        animated 3D menu backdrop (hero bike + AI demo battle)
  App/SelfTest.swift         headless render/simulation test
  Render/Renderer.swift      MTKViewDelegate; HDR passes, planar reflection, bloom chain, composite
  Render/ShaderSource.swift  all Metal shaders
  Render/Environment.swift   static city/arena/track geometry per scene (instanced)
  Render/Meshes.swift        procedural mesh builder (sweep, tube, revolve, ellipsoid)
  Render/Vehicles.swift      5 bikes + 2 cars, armored rider/driver (IK limbs), hubless and turbine wheels
  Render/RenderTypes.swift   GPU structs, RenderFrame, wall mesher
  Render/Camera.swift        chase / tactical / cockpit rigs
  Render/Particles.swift     derezz shards, sparks, rings
  Render/TextureFactory.swift  billboard atlas (original brands drawn with CoreGraphics)
  Audio/Synth.swift          real-time synth: 4 procedural synthwave songs, engines, trail hum/crackle, SFX
  Audio/AudioEngine.swift    AVAudioEngine + AVAudioSourceNode wrapper
  Audio/CustomMusic.swift    player's own files from Application Support/VOLTLINE/Music (AVAudioPlayer playlist)
  Input/InputManager.swift   keyboard (rebindable) + GameController, menu navigation edges
  UI/                        SwiftUI overlays: title, setups, garage, settings, key bindings, HUD, pause, results
```

## Key conventions

- Y-up, right-handed. Heading `h` maps to direction `(cos h, sin h)` in XZ; increasing heading turns right.
- Arena geometry is simulated in "arena space"; the rotor arena spins, so the renderer receives
  `arenaModel` and trails are meshed in arena space.
- The simulation runs at a fixed 120 Hz (`World.dt`); rendering interpolates nothing and runs at the display rate.
- Vertex glow: 0…1 mixes in the racer tint; negative = fixed-color emitter of strength -glow.
- Cockpit camera is true first person (eye in the helmet, own head mesh hidden).
- Rider/driver and head meshes carry 3 GPU morph targets (lean right, lean left, tuck) built from
  `RiderPose.moved`; `lit_morph_vs` blends them from instance params.zw (`riderLean`, `surge`).
- Speed balance: humans get `World.humanEdge`, rivals are capped to the best human top speed,
  and riding close behind anyone gives human riders slipstream (speed + energy); rivals do not draft.
- Classic mode: 90° turns queued from key taps. Free mode: analog steering. Race always uses free steering.
- Trails are lethal walls; a bike ignores the last 3 m of its own trail. `trailFade` 0 means permanent.
- Graphics presets scale internal resolution, reflection resolution, rain count, bloom levels and city density.

## Working on it

- Keep VoltlineCore free of AppKit/Metal so `swift test` stays headless.
- After shader edits run `--selftest`: it fails on shader compile or GPU errors.
- Look at `--shots` PNGs to check visuals without needing screen recording.
