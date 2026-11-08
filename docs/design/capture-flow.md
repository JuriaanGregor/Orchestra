# Design: capturing a live mix and publishing it back

Status: draft, 2026-11-08

## Goal

Mix by ear while the game runs, the way you would at a desk during a tech rehearsal, then keep the result. In a
Studio playtest you pick the preset you're editing, move faders and insert parameters, and **Store** the scene. When
the playtest stops, the plugin shows what was stored and **Publish** writes it into the preset ModuleScripts. Two-way
sync (Rojo, or Studio's own script sync) carries those modules to the `.luau` files on disk, so the change shows up as
a normal git diff.

Out of scope for now: recording fader moves over time (automation), Team Test, and editing presets that were
registered inline with `Presets:Register` instead of from a module.

## The flow

```
 EDIT MODE                    PLAYTEST (client)                              EDIT MODE
 ─────────                    ─────────────────                              ─────────
 Play  ───────────────▶  1. Pick platform + edit target  ─────▶  Stop  ──▶  5. Review stored scenes
                         2. Move faders / inserts (live edits)              6. Publish → ModuleScripts
                         3. Store / Store As / Recall                          → two-way sync → files
                         4. Each store is saved to plugin settings
```

1. **Edit target.** You pick the preset you're editing: a platform preset (Base, Mobile, ...), an output profile
   (Headphones) or a snapshot (PauseMenu). It must be one of the active layers, so what you hear is what you're
   editing. Picking a snapshot that isn't pushed pushes it. On a desk, this is selecting the scene you're about to
   update.
2. **Live edits.** Every move goes into the edit target's definition and the mix is re-applied with no transition,
   so the fader responds right away. A control you've changed shows as modified (like a desk's "scene edited" flag)
   until you Store or Recall it.
3. **Ownership.** A value can be set by a higher layer than the edit target. Example: you're editing Base, but Mobile
   sets Music's volume. Moving that fader would change nothing you can hear, so the control shows **"held by
   Mobile"** and is locked. This is the same idea as recall safes.
4. **Store** writes the live edits into a pending copy of the target. **Store As** saves them under a new, unique
   name, as one of two kinds (see [Store As](#store-as-device-presets-and-snapshots)):
   - a **device preset** for Console, Desktop or Mobile, which you can make the device's active preset
   - a **snapshot**, such as `Underwater` or `Paused`

   **Recall** throws the live edits away and goes back to the last stored state. Stores are queued, not published: you can store the same target as many
   times as you like, and the last one wins.
5. **Review.** After Stop, the plugin lists each changed preset with a before/after table (for example
   `Music.Volume 0.80 → 0.65`, `Main / Glue.Ratio 2 → 4`, `+ Presence (Equalizer) after Glue`). For each one you
   choose Publish or Discard.
6. **Publish** regenerates the preset's ModuleScript and records a ChangeHistory waypoint, so Ctrl+Z undoes it.

### Store As: device presets and snapshots

**Names are unique** across every preset and snapshot, because they share one registry. Store As refuses a name that
is already registered or already used by a module in the presets folder, and the reserved names `Main` and
`Devices`. The new preset `Extends` the current edit target by default, so it starts as a small override.

**Device presets.** A device type can have several presets, like keeping several show files for one venue. Each one
says which device type it's for, and exactly one is active per device type:

```lua
-- Presets/Mobile Loud
return { Device = "Mobile", Extends = "Mobile", Buses = { Dialogue = { Volume = 1.4 } } }

-- Presets/Devices (reserved): the active preset per device type
return { Mobile = "Mobile Loud", Desktop = "Desktop", Console = "Console" }
```

- `Device` is a new, optional field on a definition: `"Console" | "Desktop" | "Mobile"`. A preset named after a device
  type with no `Device` field counts as that device's preset, so existing presets keep working.
- The `Devices` module is the one place that stores which preset is active. `RegisterFolder` reads it.
  `Store As → Make active` rewrites only that module, not the presets themselves.
- Which preset a device plays, highest first: `Start({ Presets = ... })` in code, then the `Devices` module, then the
  preset named after the device type, then `Base`. When code overrides the `Devices` module, the plugin shows that
  "make active" won't take effect.
- Errors: making a preset active for a device type other than its own `Device`, or a `Devices` module that names an
  unknown preset.
- The desk's Scenes view lists the presets per device type and lets you switch between them while playing. That is
  `Presets:SetDevicePreset(device, name)`, which is live only and is stored by Store As or by a separate "make
  active" action.

**Snapshots** are written to the presets folder's `Snapshots` subfolder (the convention the demo presets already use)
and have no `Device`. During the playtest they're pushed like any other snapshot, so you hear them straight away.

### Transitions

Transitions are set at three levels. For each bus, and for Main, **the most specific one wins**:

1. **Bus**: `Buses.Music.Transition` or `Main.Transition` in a preset or snapshot (new)
2. **Layer**: a preset's or snapshot's `Transition` (exists today)
3. **Global**: `Orchestra:Start({ Transition = { ... } })`, 0.5 seconds by default (new, replaces the hard-coded
   default)

The fields are `Time`, `EasingStyle` and `EasingDirection`. Each one is resolved on its own, so a bus can set only
its `Time` and take its easing from the layer. A bus transition anywhere in the layer stack beats a layer transition
anywhere in the stack. Within one level, the later layer wins, as with everything else. For example, Base sets
`Music.Transition.Time = 2` and Mobile sets its layer `Transition.Time = 0.3`: Music fades over 2 seconds and the
other buses over 0.3.

- **Snapshot push and pop** use the snapshot's own transitions, bus before layer, falling back to the resolved mix
  for buses where the snapshot sets none. Today a snapshot's transition applies to the whole mix.
- **Scope of a bus transition**: the bus Fader and that bus's insert property tweens. Main's transition covers Master
  and the Main inserts. The 0.05 s dip while a chain is rebuilt stays fixed.
- **On the desk**: each strip has a transition control, and so does the edit target as a whole. Live edits always
  apply with no transition. Store writes the transitions the same way as every other value, pruned against the
  parent.

### Writing only what differs from the parent

When a preset is stored, only values that differ from what its `Extends` chain gives are kept. If you're editing
Mobile and turn Music back to Base's value, Mobile's override is removed, not written as a duplicate. Inserts follow
the existing merge rules: a prop override on an inherited `Id`, a new entry placed with `After`, `Bypass = true`, or
`Remove = true`.

## Architecture

### 1. A Studio bridge in the SDK

The plugin can't call the game's `Orchestra` object directly. A plugin runs in its own script context, so requiring
the module there gives a separate copy with its own state. So when `RunService:IsStudio()`, `Orchestra:Start()` also
creates a bridge in `SoundService.Mixes`: a `BindableFunction` for commands, and a `BindableEvent` that fires when
the mix changes. Bindables do work across that boundary, but they copy tables, and Effect enum items are cyclic
tables. So the protocol is plain data, and effects are passed by name (`"Equalizer"`).

| Command | Does |
|---|---|
| `GetState` | Bus names, layers, platform, the resolved mix with an owner per value, presets and their source modules |
| `BeginEdit(target)` | Starts an edit session on a preset; pushes it if it's a snapshot that isn't active |
| `SetVolume(chain, volume)` | `chain` is a bus name or `Main` |
| `SetInsertProp(chain, id, prop, value)` | Includes `Bypass` |
| `AddInsert(chain, id, effectName, after?)` / `RemoveInsert(chain, id)` | |
| `Store()` / `StoreAs(name, extends?)` | Returns the new definition, as plain data |
| `Recall()` | Drops the live edits |
| `SetPlatform`, `SetOutputProfile`, `Push`, `Pop` | What the debug panel does today |

The plugin reads meters and live volumes straight off the instances, which doesn't need the bridge. The bridge only
handles commands that change the mix.

### 2. SDK changes (testable without Roblox)

- **`Presets/edit.luau`** (pure, with specs): applies an edit to a definition, and prunes a definition against its
  parent chain (removes values that equal what the parent resolves to, and empty buses and insert lists).
- **Owners per value**: `resolve` already records `Sources` for insert props; add owners for volumes, insert presence
  and order. These drive the "held by" locks.
- **Edit session** in `Presets`: `Presets:Edit(target)` returns a session that patches a working copy of the target's
  definition and re-applies with `Time = 0`. Store commits the working copy to the registry; Recall restores it.
- **Device presets**: a `Device` field, the reserved `Devices` module, `Presets:SetDevicePreset`, and the order in
  which a device's preset is picked (see Store As).
- **Transitions**: `Transition` on a bus and on Main, a global default in `Start`, per-bus resolution in `resolve`
  (the most specific level wins), and `_apply` tweening each bus with its own TweenInfo.
- **Source modules**: `RegisterFolder` remembers each preset's ModuleScript (`Presets:GetSource(name)`). Presets
  without a module can be auditioned but not stored.
- Re-applying on every fader frame should be cheap enough (resolve plus a few property sets). If it isn't, throttle
  edits to Heartbeat.

### 3. Getting from the playtest back to edit mode

What changes in a playtest DataModel is thrown away when it stops. During Play, Studio runs a separate instance of
the plugin for each DataModel, so the client instance does the Store and the edit instance does the Publish. The
handoff goes through `plugin:SetSetting`: each Store writes `{ sessionId, presetPath, definition, sourceHash }`
under a pending-stores key. The edit instance reads that key after Stop, and on startup, so stores survive a Studio
crash.

**Confirmed by the spike (see below).** The edit instance sees the client's write within half a second, while the
playtest is still running. So the Review view can fill up live during the playtest, and it doesn't have to wait for
Stop. The write also survives Stop.

### 4. Finding the module in edit mode

The plugin stores the module's full path, with runtime clone locations mapped back:
`Players.<name>.PlayerScripts` → `StarterPlayer.StarterPlayerScripts`, and `PlayerGui` → `StarterGui`. Presets in
ReplicatedStorage have the same path in both DataModels, so the docs will recommend keeping presets there.

At Play, the plugin also stores a hash of each preset module's source. If the module changed in edit mode by the time
you publish (someone edited it, or the sync pulled a change), the review shows a conflict and doesn't overwrite it
silently.

### 5. Writing the module

Publish regenerates the whole module, in the same shape as today's demo presets:

```lua
--!nonstrict
-- <the module's leading comment block, kept>
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Enums = require(ReplicatedStorage.Packages.Orchestra).Enums
local Effect, Transform = Enums.Effect, Enums.Transform

return {
	Extends = "Base",
	Buses = {
		Music = { Inserts = { { Id = "Tone", Props = { LowGain = -12, HighGain = 2 } } } },
	},
}
```

- The require path to Orchestra comes from where the plugin finds the package in edit mode.
- Output is deterministic: a fixed key order, buses sorted by name, inserts in chain order, numbers rounded to 3
  decimals. So storing the same mix twice gives an identical file, and diffs stay small.
- It's written with `ScriptEditorService:UpdateSourceAsync`, which works when the script is open in an editor.
- **Rule: preset modules are data.** Publishing replaces everything below the leading comment block, so helpers or
  computed values in a preset module would be lost. The review warns when a module has more than a single `return`
  of a table.
- The serializer is pure (`src/Orchestra/Studio/serialize.luau`, so the plugin and Jest can both load it) and has
  specs. The round trip (serialize, load, compare) matches for every demo preset, and stylua leaves its output
  unchanged.
- Pending stores go through plugin settings, which only take JSON. `Studio/codec.luau` writes EnumItems,
  NumberRange, Vector2/3, Color3 and infinite numbers as tagged tables, and reads them back.

### 6. The plugin

A new Rojo project, `plugin.project.json`, builds the `.rbxm` plugin from `src/Plugin`, with Fusion for the UI (the
debug panel components can move over). It has a DockWidget with three views:

- **Desk** (playtest): an edit target picker, a channel strip per bus plus Main (a fader in dB, a signal meter, mute,
  inserts with bypass and parameters), and Store / Store As / Recall.
- **Scenes** (playtest): platform, output profile, snapshot push and pop, and the layer stack.
- **Review** (edit mode): pending stores with before/after tables, and Publish / Discard.

Faders work in dB internally, mapped to the 0 - 3 linear range (+9.5 dB maximum). The current `Lin2DB` helper clamps
at 0 dB, so it needs a fix before the plugin can use it.

## Theatre terms, mapped

| Desk | Orchestra |
|---|---|
| Show file per venue | Platform preset (Mobile / Desktop / Console) |
| Scene / cue recall | Snapshot push, with its own crossfade (`Transition`) |
| Update scene | Store into the edit target |
| Store as new scene | Store As |
| Scene edited flag | Modified marker on a control |
| Recall safes | "Held by" lock from a higher layer; player trims, which presets never touch |
| Insert rack | InsertChain per bus and on Main |

## Build order

1. ~~**Spike**~~: done, see Spike results.
2. ~~**SDK**~~ (done): `edit.luau` and pruning, owners per value, edit sessions, `GetSource`, and the Studio bridge, all with
   specs.
3. ~~**Serializer**~~ (done): `Studio/serialize.luau` and `Studio/codec.luau`, with specs.
4. **Plugin**: the Review view and Publish first (they can be tested with a hand-made pending store), then the Desk
   view.
5. **Metering and dB faders** (the next piece of the vision, built on this plugin).

## Spike results (2026-11-08)

The test used a throwaway local plugin (a `.lua` file in `~/Documents/Roblox/Plugins`, which Studio loaded without a
restart) and a throwaway LocalScript that started the real Orchestra engine (synced by Rojo), in a Play Solo session.

| Check | Result |
|---|---|
| Plugin → game: `BindableFunction:Invoke` with a nested table | ✅ The game received it and returned a table (`engineStarted = true`). Nested tables and arrays came through both ways |
| Game → plugin: `BindableEvent:Fire` | ✅ The plugin received a table with the engine's bus names |
| Plugin and game share module state through `require` | ❌ As expected: a field the game set on a module was `nil` in the plugin's `require`. This confirms the bridge is needed |
| `plugin:SetSetting` in the client instance | ✅ The write worked and read back right away |
| The edit instance reads it **during** the playtest | ✅ Seen within one 0.5 s poll |
| The edit instance reads it **after** Stop | ✅ Same stamp, after two separate runs |

Notes:
- There is one plugin instance each for the Edit, Server and Client DataModels. Only the Client one has the live mix.
- Attributes set in edit mode on a service (such as SoundService) are copied into the playtest DataModels. So the
  plugin shouldn't use attributes in the edit DataModel to keep its own state.
- The spike didn't cover: Team Test, Play Here or Run modes, a large payload (a full preset tree), or clearing the
  setting once it's published. That last one is part of building the Review view.

## Decisions

- 2026-11-08: Publish writes the preset ModuleScripts in Studio; two-way sync (Rojo or Studio's own) writes the files.
- 2026-11-08: "Record" means storing scenes, not recording fader moves.
- 2026-11-08: Store writes to an edit target you choose, pruned against its parent.
- 2026-11-08: Store As makes a uniquely named device preset (Console, Desktop or Mobile; several per device type,
  one active) or a snapshot.
- 2026-11-08: Transitions exist at global, layer and bus level; the most specific wins. They can be edited from the
  desk.
- 2026-11-08: `Presets:SetDevicePreset` (live, from the desk) beats the `Start` mapping, which beats the `Devices`
  module.
- 2026-11-08: `BeginEdit` doesn't push a snapshot that isn't in the mix; the plugin pushes it first.
- 2026-11-08: Store As registers the new preset and leaves the session on the target with its edits live. The plugin
  then recalls them and pushes the snapshot, or makes the new preset the device's active one. Without `Extends`, the
  new preset holds only the edits (the shape of a snapshot).

## Status

- 2026-11-08: SDK step done on `feature/capture-sdk`: `Presets/edit.luau` (with specs), value sources and per-bus
  transitions in `resolve`, edit sessions, device presets, `GetSource`, and `Studio/Bridge.luau`. Checked live
  through the bridge from a separate script context during a playtest.
- 2026-11-08: Serializer done. All 7 demo presets round-trip to the same definition and give stable output. Four
  come out byte-identical; Base and Mobile differ only in prop order (props are sorted), and Underwater fits one
  insert on a single line.

## Open questions

- Output profiles (Headphones) can't be created with Store As yet. Is that needed, or are they rare enough to write
  by hand?
