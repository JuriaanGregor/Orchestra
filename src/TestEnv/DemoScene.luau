--!strict
--[[
	Demo scene for manually testing Orchestra in Studio.

	Plays a track through an Equalizer, splits it into stereo channels, and sends Left / Right
	to two emitters placed either side of the origin. An analyzer is wired off the Equalizer.

	Silent placeholder sources on SFX (3D), UI (2D) and Dialogue (text to speech) give the Orchestra Desk's Inputs view
	something to list on more than one bus.

	Source IDs (see Orchestra.Sources), for trying the desk's source strips, Streams list and Locate:
	- Theme-KTRMN: the music stream above. It plays, so its meters and "as heard" levels are real
	- Footsteps-KAFMR: the Footsteps placeholder
	- Torch-BDFHW: four silent torches around the origin, all streams of one source
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Trove = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Trove"))

local function createPart(name: string, position: Vector3, transparency: number): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Position = position
	part.Size = Vector3.new(4, 4, 4)
	part.Transparency = transparency
	part.Anchored = true
	part.CanCollide = false
	part.Parent = workspace

	return part
end

-- Builds the demo scene on a started engine. Destroy the returned Trove to tear it down.
local function DemoScene(engine: any)
	local Enums = engine.Enums
	local trove = Trove.new()

	-- Parts to hold our audio
	local audioPart = trove:Add(createPart("AudioEngine", Vector3.new(0, 4, 0), 1))
	local audioPartL = trove:Add(createPart("AudioEngineL", Vector3.new(-10, 4, 0), 0))
	local audioPartR = trove:Add(createPart("AudioEngineR", Vector3.new(10, 4, 0), 0))

	-- Create a new AudioLayer
	local audioLayer = trove:Construct(engine.Layer, Enums.Stream.Player, audioPart, {
		Name = "DefaultAudioLayer",
		Content = "rbxassetid://15287092994",
	})

	-- Add an Equalizer after the layer
	local audioEffect = trove:Construct(engine.Effects, Enums.Effect.Equalizer, audioLayer.Instance, {
		Name = "DefaultEqualizer",
	})

	-- Create our AudioAnalyzer
	local audioAnalyzer = trove:Construct(engine.Analyzers, Enums.Analyzer.Spectrum, audioLayer.Instance, {
		Name = "SpectrumAnalyzer",
	})

	audioEffect.Routing:WireTo(audioAnalyzer.In)

	-- Create a channel transform
	local audioTransform = trove:Construct(engine.Transforms, Enums.Transform.ChannelSplitter, audioLayer.Instance, {
		Name = "ChannelSplitter",
		Layout = Enum.AudioChannelLayout.Stereo,
	})

	audioEffect.Routing:WireTo(audioTransform.In)

	-- Wire the AudioLayer into the Equalizer
	audioLayer.Routing:WireTo(audioEffect.In)

	-- Create our Emitters
	local emitterL = trove:Construct(engine.Output, Enums.Output.Emitter, audioPartL, {
		AudioInteractionGroup = "Music",
		Name = "EmitterL",
	})

	local emitterR = trove:Construct(engine.Output, Enums.Output.Emitter, audioPartR, {
		AudioInteractionGroup = "Music",
		Name = "EmitterR",
	})

	audioTransform.Routing:Wire(
		{ Instance = audioTransform.Instance, PinType = Enums.Pin.Output, Pin = "Left" },
		{ Instance = emitterL.Instance, PinType = Enums.Pin.Input }
	)

	audioTransform.Routing:Wire(
		{ Instance = audioTransform.Instance, PinType = Enums.Pin.Output, Pin = "Right" },
		{ Instance = emitterR.Instance, PinType = Enums.Pin.Input }
	)

	-- Silent placeholders on other buses, so the desk's Inputs view has sources to show: streams with no audio, so
	-- they're found and metered but play nothing
	local footstepsPart = trove:Add(createPart("Footsteps", Vector3.new(0, 4, 12), 1))
	local footsteps = trove:Construct(engine.Layer, Enums.Stream.Player, footstepsPart, { Name = "Footsteps" })
	local footstepsEmitter = trove:Construct(engine.Output, Enums.Output.Emitter, footstepsPart, {
		AudioInteractionGroup = "SFX",
		Name = "FootstepsEmitter",
	})
	footsteps.Routing:WireTo(footstepsEmitter.In)
	engine.Sources:Tag(footsteps.Stream.Instance, "Footsteps-KAFMR")

	if engine.Inserts.UI then
		local click = trove:Construct(engine.Layer, Enums.Stream.Player, engine.Inserts.UI.Instance, { Name = "Click" })
		click.Routing:WireTo(engine.Inserts.UI.In)
	end

	local narratorPart = trove:Add(createPart("Narrator", Vector3.new(0, 4, -12), 1))
	local narrator = trove:Construct(engine.Layer, Enums.Stream.TextToSpeech, narratorPart, { Name = "Narrator" })
	local narratorEmitter = trove:Construct(engine.Output, Enums.Output.Emitter, narratorPart, {
		AudioInteractionGroup = "Dialogue",
		Name = "NarratorEmitter",
	})
	narrator.Routing:WireTo(narratorEmitter.In)

	-- The music is one source: one stream, heard through two emitters
	engine.Sources:Tag(audioLayer.Stream.Instance, "Theme-KTRMN")

	-- Four silent torches, streams of one source: one strip on the desk, four places in the world
	for index, offset in
		{ Vector3.new(16, 0, 16), Vector3.new(-16, 0, 16), Vector3.new(-16, 0, -16), Vector3.new(16, 0, -16) }
	do
		local torchPart = trove:Add(createPart("Torch" .. index, Vector3.new(0, 3, 0) + offset, 0))
		torchPart.Size = Vector3.new(1, 3, 1)
		torchPart.Color = Color3.fromRGB(255, 140, 40)
		local torch = trove:Construct(engine.Layer, Enums.Stream.Player, torchPart, { Name = "Torch" })
		local torchEmitter = trove:Construct(engine.Output, Enums.Output.Emitter, torchPart, {
			AudioInteractionGroup = "SFX",
			Name = "TorchEmitter",
		})
		torch.Routing:WireTo(torchEmitter.In)
		engine.Sources:Tag(torch.Stream.Instance, "Torch-BDFHW")
	end

	-- Play the Stream connected to the AudioLayer
	audioLayer.Stream:Play()

	-- Fade the layer up to full volume over 1 second
	audioLayer.Fader:Tween(3, TweenInfo.new(1))

	return trove
end

return DemoScene
