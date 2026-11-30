--!strict
--[[
	Locate: marks where a source's streams are, in the playtest's 3D view. Each 3D stream gets a Highlight on what holds
	its emitter, in the strip's colour, and a label with its source ID and stream ID (`Torch-BDFHW · KBN`: the strip's ID,
	then the stream's own) and its distance to the listener.

	The marks are the desk's own: made on the playtest client in one folder (workspace.OrchestraDeskLocate), changed
	as streams come and go, and removed when Locate is turned off or the desk closes. 2D streams have no place, so they
	get no mark. Roblox shows at most 31 Highlights at once; past that, streams get the label only.
]]

local RunService = game:GetService("RunService")

local Palette = require(script.Parent.Palette)
local Dependencies = require(script.Parent.Parent.Dependencies)
local ids = Dependencies.ids
local positions = require(script.Parent.positions)

-- How often the streams are read again, and the labels' distances updated
local REFRESH = 0.5
local MAX_HIGHLIGHTS = 31

-- Fixed size, like the strips: the label never shrinks to its text
local LABEL_SIZE = UDim2.fromOffset(200, 40)

export type Target = {
	Id: string,
	-- Only this stream; nil for every stream
	StreamId: string?,
	Name: string,
	Color: Color3,
}

type Mark = {
	Highlight: Highlight?,
	Label: BillboardGui,
	Distance: TextLabel,
	Emitter: AudioEmitter,
	Listener: AudioListener?,
}

local Locate = {}
Locate.__index = Locate

-- `streams` reads the live streams of a source ID (State.Streams)
function Locate.new(streams: (id: string) -> { any })
	local self = setmetatable({}, Locate)
	self._streams = streams
	self._target = nil :: Target?
	self._marks = {} :: { [Instance]: Mark }
	self._folder = nil :: Folder?
	self._elapsed = 0
	self._listeners = {} :: { (Target?) -> () }

	self._connection = RunService.Heartbeat:Connect(function(delta)
		if not self._target then
			return
		end
		self._elapsed += delta
		if self._elapsed >= REFRESH then
			self._elapsed = 0
			-- A failing refresh would fail again every time: turn Locate off and say so once
			local ok, problem = pcall(self._refresh, self)
			if not ok then
				warn("Orchestra desk: Locate stopped: " .. tostring(problem))
				self:Set(nil)
			end
		end
	end)

	return self
end

function Locate._folderFor(self: any): Folder
	local folder = self._folder
	if folder and folder.Parent then
		return folder
	end
	local made = Instance.new("Folder")
	made.Name = "OrchestraDeskLocate"
	made.Parent = workspace
	self._folder = made
	return made
end

local function distanceText(emitter: AudioEmitter, listener: AudioListener?): string
	local from = positions.of(emitter)
	local to = positions.of(listener)
	if not to then
		local camera = workspace.CurrentCamera
		to = camera and camera.CFrame.Position
	end
	if not from or not to then
		return "—"
	end
	return string.format("%d studs", math.floor((from - to).Magnitude + 0.5))
end

function Locate._mark(
	self: any,
	key: Instance,
	emitter: AudioEmitter,
	listener: AudioListener?,
	title: string,
	highlight: boolean
)
	local target = self._target :: Target
	local folder = self:_folderFor()

	local label = Instance.new("BillboardGui")
	label.Name = title
	label.Size = LABEL_SIZE
	label.StudsOffsetWorldSpace = Vector3.new(0, 3, 0)
	label.AlwaysOnTop = true
	label.LightInfluence = 0
	label.Adornee = positions.anchor(emitter) :: any

	local back = Instance.new("Frame")
	back.Size = UDim2.fromScale(1, 1)
	back.BackgroundColor3 = Palette.Colors.Strip
	back.BackgroundTransparency = 0.15
	back.Parent = label
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 5)
	corner.Parent = back
	local stroke = Instance.new("UIStroke")
	stroke.Color = target.Color
	stroke.Thickness = 2
	stroke.Parent = back

	local name = Instance.new("TextLabel")
	name.BackgroundTransparency = 1
	name.Position = UDim2.fromOffset(8, 3)
	name.Size = UDim2.new(1, -16, 0, 18)
	name.Text = title
	name.FontFace = Palette.Fonts.Bold
	name.TextSize = 13
	name.TextColor3 = Palette.Colors.Text
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.Parent = back

	local distance = Instance.new("TextLabel")
	distance.BackgroundTransparency = 1
	distance.Position = UDim2.fromOffset(8, 20)
	distance.Size = UDim2.new(1, -16, 0, 16)
	distance.Text = distanceText(emitter, listener)
	distance.FontFace = Palette.Fonts.Body
	distance.TextSize = 12
	distance.TextColor3 = Palette.Colors.TextSoft
	distance.TextXAlignment = Enum.TextXAlignment.Left
	distance.Parent = back

	label.Parent = folder

	local mark: Mark = { Label = label, Distance = distance, Emitter = emitter, Listener = listener }
	local adornee = positions.holder(emitter)
	if highlight and adornee then
		local glow = Instance.new("Highlight")
		glow.Adornee = adornee
		glow.FillColor = target.Color
		glow.FillTransparency = 0.75
		glow.OutlineColor = target.Color
		glow.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		glow.Parent = folder
		mark.Highlight = glow
	end
	self._marks[key] = mark
end

function Locate._unmark(self: any, key: Instance)
	local mark = self._marks[key]
	if mark then
		mark.Label:Destroy()
		if mark.Highlight then
			mark.Highlight:Destroy()
		end
		self._marks[key] = nil
	end
end

-- Reads the streams again: marks new ones, drops gone ones, updates distances
function Locate._refresh(self: any)
	local target = self._target :: Target?
	if not target then
		return
	end

	local seen: { [Instance]: boolean } = {}
	local highlights = 0
	for _, mark in self._marks do
		if mark.Highlight then
			highlights += 1
		end
	end

	for _, stream in self._streams(target.Id) do
		if target.StreamId and stream.StreamId ~= target.StreamId then
			continue
		end
		local emitter = stream.Emitters and stream.Emitters[1]
		if stream.Space ~= "3D" or not emitter then
			continue
		end
		local key = stream.Instance :: Instance
		seen[key] = true
		local mark = self._marks[key]
		if mark then
			mark.Distance.Text = distanceText(mark.Emitter, mark.Listener)
		else
			-- The strip's ID, then this stream's own
			local title = ids.format(target.Id, stream.StreamId or "?")
			self:_mark(key, emitter, stream.Listener, title, highlights < MAX_HIGHLIGHTS)
			if self._marks[key].Highlight then
				highlights += 1
			end
		end
	end

	for key in self._marks do
		if not seen[key] then
			self:_unmark(key)
		end
	end
end

-- What's being located, or nil
function Locate.Get(self: any): Target?
	return self._target
end

-- Locates `target` (every stream of a source, or one stream), or turns Locate off with nil
function Locate.Set(self: any, target: Target?)
	for key in self._marks do
		self:_unmark(key)
	end
	self._target = target
	self._elapsed = 0
	if target then
		self:_refresh()
	end
	for _, listener in self._listeners do
		listener(target)
	end
end

-- Turns Locate on for `target`, or off when it's already what's located
function Locate.Toggle(self: any, target: Target)
	local current = self._target :: Target?
	if current and current.Id == target.Id and current.StreamId == target.StreamId then
		self:Set(nil)
	else
		self:Set(target)
	end
end

-- Calls `listener` with the new target whenever it changes. Returns a function that stops
function Locate.OnChanged(self: any, listener: (Target?) -> ()): () -> ()
	table.insert(self._listeners, listener)
	return function()
		local index = table.find(self._listeners, listener)
		if index then
			table.remove(self._listeners, index)
		end
	end
end

-- How many streams are marked now
function Locate.Count(self: any): number
	local count = 0
	for _ in self._marks do
		count += 1
	end
	return count
end

function Locate.Destroy(self: any)
	self._connection:Disconnect()
	self:Set(nil)
	if self._folder then
		self._folder:Destroy()
	end
	table.clear(self._listeners)
end

return Locate
