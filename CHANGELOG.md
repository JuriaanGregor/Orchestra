# Changelog

## Unreleased

Groundwork for the Studio plugin's live mixing: edit a preset while the game runs, then store it.

### Added

- **Edit sessions**: `Presets:Edit(target)` returns an `EditSession` (`SetVolume`, `SetTransition`, `SetInsertProp`, `AddInsert`, `RemoveInsert`, `Store`, `StoreAs`, `Recall`, `End`, `GetDefinition`). Edits play right away; `Store` keeps only what differs from the presets the target extends. `Presets:GetEditSession`.
- **Device presets**: a definition's `Device` field (`Mobile`, `Desktop`, `Console`) lets a device type have several presets. Pick the active one with `Presets:SetDevicePreset`, or with a `Devices` module in a presets folder. `GetDevicePreset`, `GetDevicePresets`.
- **Transitions per bus and globally**: `Transition` on a bus or on Main in a preset, and `Orchestra:Start({ Transition = ... })` as the default. The most specific wins: bus, then layer, then global. A snapshot's push and pop use its own transitions per bus.
- **Value sources**: the resolved mix records which preset set each volume and transition field (`Sources`), and which preset added each insert (`AddedBy`).
- `Presets:GetSource` and `GetDevicesSource` (the ModuleScripts `RegisterFolder` read), and `Presets:GetDefinition`.
- **Preset serializer** (`Studio/serialize`): writes a definition as preset module source, keeping the module's comments, and tells whether an existing module is plain data. `Studio/codec` makes definitions safe for plugin settings (JSON).
- **Studio bridge**: in Studio, `Orchestra:Start` adds `OrchestraBridge` and `OrchestraBridgeChanged` to `SoundService.Mixes`, so the plugin can drive the live mix.

- **Sources and channels**: `Orchestra:GetSources(bus)` finds the streams feeding a bus (through emitters with that `AudioInteractionGroup`, or wired straight into the bus). `Orchestra:AdoptSource(root, { Bus })` makes one a `Channel`: an insert chain, a fader and a mute stage spliced in after its stream, leaving the rest of the game's graph as it was. `Orchestra.Channels`.
- **Mute and solo**: `Orchestra:SetMuted(target, on)` and `Orchestra:SetSoloed(target, on)` for buses, Main and channels. Live desk controls; presets never set them.
- **Utilities** for the plugin's desk: `Utility/metering` (0 dB = -18 dBFS, Pk at -3 dBFS), `Utility/faderLaw`, `Utility/eqResponse` (an approximate AudioEqualizer response), `Utility/channelCount` (mono or stereo, by measuring).
- **Source IDs**: `Orchestra.Sources` gives the game's sounds an ID that survives streaming, respawns and new sessions: a readable name and a 5-letter code (`Footsteps-KAFMR`), stored on a stream or emitter as the `OrchestraId` attribute and the `OrchestraSource` tag. `NewId(name)` makes one (never one in use, never an offensive code, from 19 letters without `I J L O Q U V`), `Tag`, `Untag`, `GetId`. Instances with the same ID are streams of one source, each with its own 3-letter stream ID: `GetInstances`, `GetIds`, `GetStreamId`, and the `StreamAdded` / `StreamRemoved` signals, followed from `Orchestra:Start`.
- **Sources in presets**: a preset's `Sources` sets the mix of the game's sounds by source ID (`Name`, `Volume`, `Inserts`, `Transition`), layered like buses. `GetResolved` returns them under `Sources`; edit sessions take a source ID as a chain (`SetVolume`, `SetInsertProp`, `AddInsert`, `RemoveInsert`, `SetTransition`) plus `SetSourceName`, and Store writes only what differs. The serializer writes them, and the bridge carries them with a `SetSourceName` command.
- **Source mixes play**: when the mix sets a source ID, every live stream of that source is made a channel by itself and plays the source's volume and inserts, tweening with its transition. A tagged stream is adopted as itself, a tagged emitter as the streams feeding it that have no ID of their own; the bus is found along the wires, and a stream wired a moment later is picked up then. A stream that goes takes its channel with it, and a source the mix stops setting goes back to how the game made it. The desk state gives each channel its `SourceId` and `StreamId`.
- **Playlists**: an AudioPlayer can play one of several assets each time, for variance (`Orchestra.Playlists`, or the AudioPlayer component's `SetContent`). Each playlist picks `Random` (never the same twice in a row), `Shuffle` or `Sequential`, and moves on when its player ends or is stopped through Orchestra. It's kept on the instance as the `OrchestraPlaylist` and `OrchestraPlaylistMode` attributes. Bridge: `SetPlaylist`, `ClearPlaylist`, `NextAsset`.
- **AudioPlayer transport**: `Start()` plays from the start (the loop start while looping), `Play()` carries on, `Pause()` keeps the position, `Stop()` rewinds. `SetLooping`, `SetLoopRegion(from, to)`, `ClearLoopRegion`, `GetContent`.
- **Bypass on effects**: every effect component has `SetBypass(on)` and `IsBypassed()`, using the instance's own `Bypass` property. The effect keeps its place in the chain, its wires and its settings.
- **Bridge**: `GetSources`, `GetDesk`, `Adopt`, `SetChannelVolume`, `SetMuted`, `SetSoloed`, `AddChannelInsert`, `SetChannelInsertProp`, `RemoveChannelInsert`.

### Changed

- `AudioPlayer:Pause()` works: it called an AudioPlayer method that doesn't exist. `Stop()` now also moves a playlist on.

- Each bus has a `Mute:<bus>` fader after its trim, and Master feeds `Mute:Main` before MainOut: the desk's mute and solo stages.
- `Main` and `Devices` are reserved and can't be preset names.
- **Mute and solo by source ID**: `Orchestra:SetMuted(id, on)` and `SetSoloed(id, on)` take a source ID: every stream of the source, now and later. The desk state reports them under `Sources`. The bridge's `GetSources` gives each source its `SourceId`, `StreamId` and tagged `Stream`, and `GetStreams(id)` lists a source's live streams with their emitters, channel outputs, bus and listener. `GetSourceIds()` lists the IDs with live streams.
- A channel whose stream leaves the game is removed, along with its splice.
- A bus name can't look like a source ID (`Name-CODE`), since edits name a chain by either.
- `Presets:GetResolved` returns more fields per bus (`Transition`, `BusTransition`, `Sources`) and on the mix (`LayerTransition`, `LayerTransitionSources`). Its `Transition` now includes the global default.

## 0.1.0

Presets: one mix definition per platform, with insert effects on every bus and on the Main layer.

### Breaking changes

- **Wire into a bus through its inserts.** Each bus now runs `Listener:<bus> → Inserts:<bus> → MixBus:<bus> → Trim:<bus> → Inserts:Main → Master → MainOut`. Code that wires straight into `Orchestra.Mixes[bus].In` skips the bus's inserts; wire into `Orchestra.Inserts[bus].In` instead. Emitters picked up by a bus listener (through `AudioInteractionGroup`) need no change.
- **`Orchestra:AddMix` errors before `Orchestra:Start()`.** It used to fail with an unclear error; call `Start()` first, or declare the buses with `Start({ Buses = { ... } })`.
- **Presets own the bus faders and Master.** Applying a preset (including the one `Start()` applies) sets `Orchestra.Mixes[bus]` and `Orchestra.Master`. With no presets registered they stay at volume 1, as before. Put player volume settings on the new trim faders (`Orchestra:SetPlayerVolume`) and game-driven fades on your own faders.

### Added

- **Insert chains**: `InsertChain` component (`Add`, `Remove`, `SetInserts`, `GetInserts`), on every bus (`Orchestra.Inserts`) and the Main layer (`Orchestra.MainInserts`).
- **Player trims**: a trim fader after each bus fader (`Orchestra.Trims`), set with `Orchestra:SetPlayerVolume(bus, volume)`.
- **Custom buses**: `Orchestra:Start({ Buses = { ... } })`; the six in `Config.MIX_BUSES` stay the default. `Orchestra:GetBusNames()`.
- **Presets** (`Orchestra.Presets`):
  - `Register`, and `RegisterFolder` to register one ModuleScript per preset
  - `Extends`, per-bus and Main `Volume` and `Inserts` (merged by `Id`; `Props`, `Bypass`, `Remove`, `After`), `Transition`
  - Platform detection with `Start({ Platform, Presets })` and `SetPlatform`: Console on a TV screen (`GuiService:IsTenFootInterface()`), Mobile when touch is the preferred input (`UserInputService.PreferredInput`), Desktop otherwise
  - Output profiles, such as Headphones: `SetOutputProfile`
  - Snapshots: `Push(name, { Priority })` returns a handle with `Pop()`
  - `GetLayers`, `GetResolved`, `GetSnapshots`, `Changed`
  - Changes tween; a chain whose inserts change dips for 0.05 seconds and is rebuilt. A change whose mix doesn't resolve is rolled back and leaves the live mix as it was.

### Fixed

- `scripts/test.lua` looked for Jest in `Packages` instead of `DevPackages`, and ran other packages' tests too.
