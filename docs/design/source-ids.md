# Design: source IDs that survive streaming, respawns and new sessions

Status: built (2026-11-29). Open: Rojo-managed sounds, and snapshot transitions per source

## Goal

Mix a sound once and have that mix hold every time the sound comes back. On Roblox the instance that plays a sound
doesn't last: streaming removes a model and creates it again, a respawn clones a fresh character, a new session
starts from the place file. When the holder goes, its descendants go with it, emitters and streams included. Today the
desk knows a source only by its live instance (`Channel.Root`) or its path (`GetFullName`), so every one of those
events loses the mix.

A **source ID** fixes that: a short code stored on the sound itself, which the mix is keyed by instead of the
instance. On a desk, this is the patch label on an input. The channel is "Footsteps", whichever actor is wearing the
mic tonight.

Out of scope for now: Team Test, and tagging sounds that only exist on another player's client.

**Terms.** Orchestra has mixes (the buses and Main), and layers inside them; a layer plays an audio stream. So every
instance that carries a source ID is called a **stream** of that source, and its own 3-letter ID is its **stream ID**.
(Earlier drafts called them copies.)

## Why the ID is written when the sound is authored

A random ID made at runtime is useless here: every session would make a new one and the mix would never find it
again. (Orchestra's `Routing` stores a runtime GUID in an `ID` attribute; that's fine for what it does, but it isn't
this.) The ID has to be in the place, or in the game's code, before the game runs.

What survives is what Roblox copies along with the instance, its **attributes and tags**, and not the instance itself:

| Event | The instance | Its attributes and tags |
|---|---|---|
| Streamed out, streamed back in | a new instance | kept: the server's copy still has them |
| Cloned from a template (spawn, respawn) | a new instance | copied |
| New session | gone | kept in the place file, or set again by the same code |
| Renamed or moved | the same | kept (a path would break) |

So an ID names a **role**, not an object. Thirty zombies cloned from one template all carry the same ID, and that's
the point: one mix for all of them.

## The ID format

IDs are meant to be read and typed by people: in a preset file, on a scribble strip, said across the room. An ID is
a readable **name** and a short **code**, joined by a hyphen:

```
Footsteps-KAFMR
```

- **The name** says what the sound is. It's chosen when the ID is made, usually from the sound's own name: letters
  and digits, starting with a letter, up to 20 characters, no hyphen. It's part of the ID, so it doesn't follow a
  later rename of the instance. A preset can give the desk a different display name (`Name`) without changing the
  ID.
- **The code** makes it unique: 5 upper-case letters. It leaves out the letters that are easy to mistake for another:
  - `I`, `J` and `L` (look like each other and like `1`)
  - `O` and `Q` (look like each other and like `0`)
  - `U` and `V` (look alike in some fonts)
- **Alphabet:** `A B C D E F G H K M N P R S T W X Y Z`, 19 letters. That gives about 2.5 million codes for each name,
  and the generator also checks the IDs already in the place, so it never hands out one that's taken.
- **No offensive codes.** The code can spell words, which is fine, but never profanity or slurs. The generator checks
  each code against a blocklist, matching the word anywhere in the code, and draws again on a hit. Leaving out `I`,
  `O` and `U` already rules out many words; the blocklist covers what's left. A code typed in by hand gets the same
  check. The name is chosen by the developer and isn't filtered.
- **Typing one in:** the code is accepted in lower case and normalised to upper case. A left-out letter is refused
  with a hint ("`O` isn't used in codes").

## Where the ID lives: on the stream, with the emitter as fallback

The ID goes on the **stream**: the `AudioPlayer`, `AudioTextToSpeech` or `AudioDeviceInput` that starts the sound. An
ID on an **emitter** applies to every stream that reaches it and has no ID of its own. The stream comes first because:

- the channel (inserts, fader, mute) is spliced in right after the stream
- a 2D sound has no emitter at all
- one emitter often carries several sounds (a character's footsteps and voice), which should mix separately
- one stream can feed several emitters (the demo's left and right), and it's still one sound

Each tagged instance gets two things:
- an attribute `OrchestraId` with the ID
- the tag `OrchestraSource`, so Orchestra hears about new tagged instances through
  `CollectionService:GetInstanceAddedSignal` without scanning the game

The tag should be set on the server, or in the place, so it replicates. A tag a client sets stays on that client. That
still works for the mix, since the mixer runs on the client, but other players won't see it.

## The mix per ID

Presets get a `Sources` section next to `Buses` and `Main`, keyed by ID:

```lua
Sources = {
	["Footsteps-KAFMR"] = {
		Volume = 0.8,
		Inserts = { { Id = "Tone", Effect = "Equalizer", Props = { LowGain = -4 } } },
	},
}
```

It follows the same layer rules as a bus: inserts merge by `Id`, `Bypass` and `Remove` work, a later layer holds what
it sets, and device presets and output profiles can retune a source like anything else.

At runtime Orchestra watches the tag. When a tagged stream appears (placed in the world, streamed in, cloned) and the
resolved mix has settings for its ID, Orchestra:
- makes it a Channel, as the desk does today on a first change
- applies that ID's volume and inserts

When the instance goes (streamed out, destroyed), its channel goes with it. The settings stay in the preset, waiting
for the next stream. A tagged sound with no settings is left alone and costs nothing.

## Many streams, one mix

Every instance with the same ID gets the same processing: one fader, one set of inserts, one mute and solo. On the
desk that's **one strip per ID**, with a count of the live streams ("×12"). Moving its fader moves every stream;
adding an insert adds it to every stream, including streams that appear later.

Streams differ in exactly two things, and nothing else:

1. **Where they are.** A 3D stream has a place in the world, and with spatial sound that changes what you hear:
   distance and direction set each stream's level at the listener. A 2D stream has no place and is heard as it is.
2. **Their own stream ID**, to tell them apart (see below).

The mix doesn't touch either. Distance attenuation stays the emitter's job; the source's processing, its bus and Main
are applied globally on top, the same for every stream. There is no per-stream fader or trim. But you need to see where
streams are to mix by ear, so the desk shows it.

### Stream IDs

Each stream also gets a **stream ID** of its own: 3 letters from the same alphabet, with the same blocklist, unique among
the streams of one source. The desk shows it after the source ID, as in `Footsteps-KAFMR · TKM`. It lives in a second
attribute, `OrchestraStreamId`, and it's only for telling streams apart: in the Streams list, for Locate, and when you
talk about "the zombie by the gate". Presets never use it, since streams never mix differently.

- **Streams saved in the place** get their stream ID when they're tagged in edit mode, so a placed stream keeps the same
  one through streaming and across sessions.
- **Streams made at runtime** (clones, spawns) get one from Orchestra when they appear. It lasts as long as that
  instance.
- **A clone carries its template's stream ID**, because cloning copies attributes. When two live streams of a source
  have the same stream ID, the one seen first keeps it and the other gets a fresh one.

### Seeing the streams around you

The Inside view of a source gets a **Streams** list:

- every live stream, by its stream ID: 3D streams nearest first, then 2D streams
- per 3D stream: its distance to the listener, and its emitter
- a level **as heard**: the channel's measured output times the emitter's audibility at the listener
  (`AudioEmitter:GetAudibilityFor`, which covers distance and angle, the default curve included). This is computed,
  not measured: the listener sums every stream, so one stream can't be measured on its own after distance. The desk says
  so. A 2D stream's level as heard is its channel's output.
- 3D streams too far away to be heard are greyed

**Locate** (a key on the strip and in the Streams list) highlights the streams in the 3D view of the playtest:
- a `Highlight` on each stream's part, in the strip's colour, plus a small label with the scribble name and the distance
- these are made by the plugin, only on the playtest client, in a folder it owns, and removed when Locate is turned
  off
- picking a stream in the list highlights only that one and can move the camera to it
- 2D streams have no place to highlight; Locate skips them, and the list marks them as 2D

The strip meter keeps measuring what the channels send, the sum of every stream before distance, because that's what
the inserts and the fader work on. The Streams list is where you read what reaches the listener.

## Getting IDs onto sounds

- **In code:** `Orchestra.Sources:Tag(instance, "Footsteps-KAFMR")` sets the attribute and the tag and checks the format.
  `Orchestra.Sources:NewId("Footsteps")` makes a fresh ID with that name. Use it once while building the game and paste the result into the code;
  calling it every time the game runs puts back the runtime problem.
- **In Studio (edit mode):** the plugin tags the selected streams or emitters with a fresh ID, or an existing one when
  you want a sound to join a mix that's already there. That works for anything saved in the place, including the
  templates that are cloned at runtime.
- **From the desk, in a playtest:** an untagged source shows as untagged, live only, with an **Assign ID** key. A tag
  set in the playtest is lost at Stop, so the plugin carries it back the way Store carries scenes back: it finds the
  same instance in edit mode by its path and tags it there. If there's no such instance because code creates the
  sound, the desk shows the `Tag` line to add instead.

Lookups: `Orchestra.Sources:GetId(instance)`, `Orchestra.Sources:GetInstances(id)`, and a signal when streams come and
go, which the desk's count and Streams list use.

### How it's built (step 5)

- **The Sources panel** (edit mode, toolbar button "Sources") lists every source ID in the place with the sounds that
  carry it. *Tag selection with a new ID* tags the selected streams and emitters together: one ID for all of them,
  named after the first without its number (Lantern1, Lantern2 → `Lantern-…`), each with its own stream ID. *Add
  selection* on an ID joins the selection to it as more streams. *Select* and *Untag* per stream, or for the whole ID.
  Every change is one step in Studio's undo history.
- **Assign ID** on the desk (inside an untagged source) gives it a new ID, or *Join* one of the IDs on its bus. It's
  tagged live straight away, and kept in a plugin setting for edit mode.
- **How it reaches edit mode is a setting**, on the Sources panel: *Review first* (the default) lists it in Review
  with Apply / Discard, like a stored scene; *Apply automatically* puts it on the sound as soon as it arrives. What
  can't be applied stays in Review either way:
  - *Missing*: the game creates the sound, so it isn't in the place. The card shows the line to add, such as
    `Orchestra.Sources:Tag(player, "Torch-BDFHW")`, in a box you can copy from.
  - *Ambiguous*: siblings share a name, so the path could mean more than one sound. Tag it from the Sources panel.
  - *Retag*: it already has another ID; *Apply anyway* replaces it.
  - *WrongClass*, *OtherPlace*: something else is there now, or it was assigned in another place.

## Capture and Store

The desk's edit session gets `Sources[id]` next to its buses. A fader move or an insert on a tagged source goes there,
**Store** writes it into the preset module like any other change, and the readable `Name` goes with it. Changes to
untagged sources stay live only, as they are today.

### Notes from building the desk

- Plugins can't call `GetWorldCFrame` on emitters and listeners (it needs a capability they don't have), so the desk
  works out where they are from what holds them: their parent, or their `PositionInstance`.
- `GetAudibilityFor` works from the plugin. Measured: 0.2 at 20 studs on an emitter with the default settings, which
  is 4 / distance (the default 4-stud minimum of `DistanceAttenuationBounds`).

## Pitfalls

- **Duplicate in Studio copies the ID.** A copied sound meant to be different still mixes with the original. The
  Sources panel flags an ID whose streams play different sounds (the most common one counts as the source's), and the
  odd streams get a New ID key.
- **IDs in presets that nothing carries any more** (the sound was deleted) stay harmless, and Review lists them so
  they can be taken out. From edit mode alone that can't be told apart from an ID the game tags in code, so an ID is
  listed only when a preset sets it, it isn't tagged in the place, and it had no stream during the last playtest: the
  desk records which IDs had streams, and where each preset's module is.
- **Several streams under one emitter with the emitter's ID** all get that one mix. Tag the streams if they need their
  own.

## Theatre terms, mapped

| Desk | Orchestra |
|---|---|
| Input patch label | source ID |
| Channel strip | one strip per ID, controlling every stream |
| Radio mics on several actors in one role | many streams with one ID |
| Seeing where an actor is on stage | the Streams list and Locate |

## Build order

1. `Orchestra.Sources`: the ID format and blocklist, `NewId`, `Tag`, `GetId`, `GetInstances`, stream IDs and their
   duplicate check, the tag watcher, with specs.
2. `Sources` in presets: schema, resolve, edit sessions, the serializer.
3. Runtime: tagged streams become channels automatically and take their ID's mix; channels group by ID.
4. Desk: one strip per ID with the stream count, the Streams list with distance and level as heard, Locate.
5. Tagging in the plugin: in edit mode, and Assign ID from the playtest carried back to edit mode.
6. Store and Review for `Sources`, and the duplicate and orphaned ID warnings.

## Decisions

- An ID is a readable name and a 5-letter code, as in `Footsteps-KAFMR`. (2026-11-29)
- Codes use 19 letters: no `I`, `J`, `L`, `O`, `Q`, `U` or `V`. Codes may spell words, but never offensive ones: a
  blocklist is checked when a code is made or typed in. (2026-11-29)
- The ID lives on the stream, and an emitter's ID applies to the streams reaching it that have none. (2026-11-29)
- Edit mode tags through a Sources panel; sounds tagged together share one ID as streams. A playtest's Assign ID
  reaches edit mode through Review or automatically, as the user chooses on the panel. (2026-11-29)
- All streams with one ID share one mix. Streams differ only in where they are (3D or 2D) and in their own stream ID.
  Processing, buses and Main stay global; the desk shows where streams are and highlights them. (2026-11-29)
- The blocklist is our own: a small list kept in the SDK (`Sources/blocklist.luau`), so it works offline and in edit
  mode, where Roblox's text filtering isn't available. (2026-11-29)

### The blocklist

- It lists offensive words and fragments, in upper case, and a code is refused when any entry appears anywhere in it.
  Stream IDs are checked the same way, and so is the code next to its stream ID, so `Footsteps-KAFMR · TKM` can't spell
  anything across the join either.
- Only words that can be written with the 19 code letters can ever turn up, so only those go on the list. A spec
  checks that every entry is spellable (an entry that can't be is dead weight) and that `NewId` never returns a code
  containing one, over many draws.
- It's kept short on purpose and grows when someone spots a bad code. Adding a word never changes existing IDs: they
  stay valid, and the check only applies to new codes and codes typed in.

## Open questions

- A snapshot's own per-source `Transition` isn't used for its push and pop yet; its layer transition is.
- Tags and attributes set in Studio on an instance that Rojo syncs from files are replaced on the next sync unless
  they're in its files too (`Attributes` and `Tags` in a `.meta.json` or `.model.json`). The Sources panel can't
  write those yet; tag Rojo-managed sounds in code, or in their files, for now.
