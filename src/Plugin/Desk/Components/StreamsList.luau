--!strict
--[[
	The live streams of a source ID: where each one is and what reaches the listener from it.

	Every stream shares the source's mix (its fader, inserts, mute and solo), so the list has no controls for that. What
	differs per stream is its place in the world and its own stream ID:
	- 3D streams first, nearest first: the distance from the bus's listener, and the emitter
	- 2D streams after them: no place, heard as they are
	- "As heard": the stream's channel level times its emitter's audibility at the listener
	  (AudioEmitter:GetAudibilityFor, distance and angle together). It's computed: the listener sums every stream, so one
	  stream can't be measured on its own after distance. Streams the listener can't hear are greyed.

	Locate marks every stream in the 3D view, or one stream from its row.
]]

local RunService = game:GetService("RunService")

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local positions = require(script.Parent.Parent.positions)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local volume = Dependencies.volume

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent
local peek = Fusion.peek

type Scope = Fusion.Scope<typeof(Fusion)>

export type Props = {
	State: any,
	Taps: any,
	Id: string,
	Name: string,
	Color: Color3,
	Locate: any,
	Locating: Fusion.StateObject<any>,
	LayoutOrder: number?,
}

-- How often the streams are read again
local REFRESH = 0.5
-- Fixed sizes, like the strips: rows and columns never shrink to their text
local ROW_HEIGHT = 30
local COLUMNS = {
	{ Title = "STREAM", Width = 70 },
	{ Title = "SPACE", Width = 56 },
	{ Title = "DISTANCE", Width = 90 },
	{ Title = "EMITTER", Width = 170 },
	{ Title = "AS HEARD", Width = 90 },
	{ Title = "", Width = 70 },
}

type Stream = {
	Instance: Instance,
	StreamId: string?,
	Space: "2D" | "3D",
	Emitters: { AudioEmitter },
	Outs: { Instance },
	Bus: string?,
	Listener: AudioListener?,
}

-- The distance from a stream's nearest emitter to its listener, in studs
local function distanceOf(stream: Stream): number?
	local to = positions.of(stream.Listener)
	if not to then
		local camera = workspace.CurrentCamera
		to = camera and camera.CFrame.Position
	end
	local nearest: number? = nil
	for _, emitter in stream.Emitters do
		local from = positions.of(emitter)
		if from and to then
			local distance = (from - to).Magnitude
			nearest = if nearest then math.min(nearest, distance) else distance
		end
	end
	return nearest
end

-- How much of a stream reaches its listener, 0 to 1: the loudest of its emitters; 1 for a 2D stream
local function audibilityOf(stream: Stream): number?
	if stream.Space == "2D" then
		return 1
	end
	local listener = stream.Listener
	if not listener then
		return nil
	end
	local best: number? = nil
	for _, emitter in stream.Emitters do
		local ok, value = pcall(function()
			return emitter:GetAudibilityFor(listener)
		end)
		if ok and typeof(value) == "number" then
			best = if best then math.max(best, value) else value
		end
	end
	return best
end

local function cell(
	scope: Scope,
	text: Fusion.UsedAs<string>,
	column: number,
	props: { Font: Font?, Color: Fusion.UsedAs<Color3>? }
)
	return scope:New("TextLabel")({
		LayoutOrder = column,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(COLUMNS[column].Width, ROW_HEIGHT),
		Text = text,
		FontFace = props.Font or Palette.Fonts.Body,
		TextSize = 13,
		TextColor3 = props.Color or Palette.Colors.TextSoft,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
end

local function locateKey(
	scope: Scope,
	active: Fusion.UsedAs<boolean>,
	onActivated: () -> (),
	width: number,
	order: number
)
	local colors = Palette.Colors
	return scope:New("TextButton")({
		Name = "Locate",
		LayoutOrder = order,
		AutoButtonColor = false,
		Size = UDim2.fromOffset(width, 24),
		BackgroundColor3 = scope:Computed(function(use)
			return if use(active) then colors.Locate else colors.Key
		end),
		Text = "LOC",
		FontFace = Palette.Fonts.Bold,
		TextSize = 12,
		TextColor3 = scope:Computed(function(use)
			return if use(active) then colors.SoloText else colors.TextSoft
		end),
		[OnEvent("Activated")] = onActivated,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
			scope:New("UIStroke")({
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				Color = scope:Computed(function(use)
					return if use(active) then colors.Locate else colors.KeyBorder
				end),
			}),
		}),
	})
end

local function StreamsList(scope: Scope, props: Props): Fusion.Child
	local colors = Palette.Colors
	local streams = scope:Value({} :: { Stream })

	-- 3D streams nearest first, then 2D streams; by stream ID within each
	local function sorted(list: { Stream }): { Stream }
		local distances: { [Stream]: number } = {}
		for _, stream in list do
			distances[stream] = distanceOf(stream) or math.huge
		end
		table.sort(list, function(a, b)
			if a.Space ~= b.Space then
				return a.Space == "3D"
			end
			if distances[a] ~= distances[b] then
				return distances[a] < distances[b]
			end
			return (a.StreamId or "") < (b.StreamId or "")
		end)
		return list
	end

	local function read()
		streams:set(sorted(props.State.Streams(props.Id)))
	end
	read()
	local elapsed = 0
	table.insert(
		scope,
		RunService.Heartbeat:Connect(function(delta)
			elapsed += delta
			if elapsed >= REFRESH then
				elapsed = 0
				read()
			end
		end)
	)

	-- Rebuild the rows only when the streams or their order change, not on every read
	local order = scope:Computed(function(use): string
		local keys = {}
		for _, stream in use(streams) do
			table.insert(keys, (stream.StreamId or "?") .. ":" .. stream.Space .. ":" .. #stream.Outs)
		end
		return table.concat(keys, "|")
	end)

	local function row(innerScope: Scope, stream: Stream, index: number)
		local distance = innerScope:Value(distanceOf(stream))
		local audibility = innerScope:Value(audibilityOf(stream))
		local level = innerScope:Value(-math.huge)

		-- The channel's level: what this stream sends, before distance
		local tap = stream.Outs[1] or (if stream.Instance:IsA("AudioEmitter") then nil else stream.Instance)
		if tap then
			local stop = props.Taps:listen(tap, function(reading)
				level:set(reading.Rms)
			end)
			table.insert(innerScope, stop)
		end
		table.insert(
			innerScope,
			RunService.Heartbeat:Connect(function()
				distance:set(distanceOf(stream))
				audibility:set(audibilityOf(stream))
			end)
		)

		local heard = innerScope:Computed(function(use): string
			local gain = use(audibility)
			local rms = use(level)
			if gain == nil or tap == nil then
				return "—"
			elseif gain <= 0 then
				return "out of range"
			end
			return volume.FormatDecibels(rms + volume.ToDecibels(gain), "dB", -60)
		end)
		local quiet = innerScope:Computed(function(use)
			local gain = use(audibility)
			return gain ~= nil and gain <= 0
		end)
		local textColor = innerScope:Computed(function(use)
			return if use(quiet) then colors.TextDim else colors.TextSoft
		end)

		local firstEmitter = stream.Emitters[1]
		local holder = firstEmitter and firstEmitter.Parent
		local emitterName = if stream.Space == "2D"
			then "into " .. (stream.Bus or "the bus")
			elseif firstEmitter then (if holder then holder.Name else "?") .. " › " .. firstEmitter.Name
			else "—"

		return innerScope:New("Frame")({
			Name = stream.StreamId or "?",
			LayoutOrder = index + 1,
			BackgroundColor3 = if index % 2 == 0 then colors.Strip else colors.Bar,
			BackgroundTransparency = 0,
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			[Children] = Child({
				innerScope:New("UIListLayout")({
					FillDirection = Enum.FillDirection.Horizontal,
					VerticalAlignment = Enum.VerticalAlignment.Center,
					SortOrder = Enum.SortOrder.LayoutOrder,
				}),
				innerScope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10) }),
				cell(innerScope, stream.StreamId or "?", 1, {
					Font = Palette.Fonts.Bold,
					Color = innerScope:Computed(function(use)
						return if use(quiet) then colors.TextDim else colors.Text
					end),
				}),
				cell(innerScope, stream.Space, 2, { Color = textColor }),
				cell(
					innerScope,
					innerScope:Computed(function(use)
						if stream.Space == "2D" then
							return "—"
						end
						local studs = use(distance)
						return if studs then string.format("%d studs", math.floor(studs + 0.5)) else "—"
					end),
					3,
					{ Color = textColor }
				),
				cell(innerScope, emitterName, 4, { Color = textColor }),
				cell(innerScope, heard, 5, { Font = Palette.Fonts.Bold, Color = textColor }),
				if stream.Space == "3D"
					then locateKey(
						innerScope,
						innerScope:Computed(function(use)
							local target = use(props.Locating)
							return target ~= nil and target.Id == props.Id and target.StreamId == stream.StreamId
						end),
						function()
							props.Locate:Toggle({
								Id = props.Id,
								StreamId = stream.StreamId,
								Name = props.Name,
								Color = props.Color,
							})
						end,
						COLUMNS[6].Width - 10,
						6
					) :: Fusion.Child
					else {},
			}),
		})
	end

	local rows = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		use(order)
		local list = peek(streams)
		local children = {}
		for index, stream in list do
			table.insert(children, row(innerScope, stream, index))
		end
		if #list == 0 then
			table.insert(
				children,
				innerScope:New("TextLabel")({
					Name = "Empty",
					LayoutOrder = 2,
					BackgroundTransparency = 1,
					Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
					Text = "No streams of " .. props.Id .. " are in the world right now.",
					FontFace = Palette.Fonts.Body,
					TextSize = 13,
					TextColor3 = colors.TextQuiet,
					TextXAlignment = Enum.TextXAlignment.Left,
				})
			)
		end
		return children
	end)

	local header = {}
	for column, spec in COLUMNS do
		table.insert(header, cell(scope, spec.Title, column, { Font = Palette.Fonts.Bold, Color = colors.TextDim }))
	end

	local count = scope:Computed(function(use): string
		local list = use(streams)
		local spatial = 0
		for _, stream in list do
			if stream.Space == "3D" then
				spatial += 1
			end
		end
		return string.format(
			"%d %s live · %d in the world",
			#list,
			if #list == 1 then "stream" else "streams",
			spatial
		)
	end)

	return scope:New("Frame")({
		Name = "Streams",
		LayoutOrder = props.LayoutOrder,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		[Children] = Child({
			scope:New("UIListLayout")({ Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
			scope:New("Frame")({
				Name = "Title",
				LayoutOrder = 1,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 28),
				[Children] = Child({
					scope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						VerticalAlignment = Enum.VerticalAlignment.Center,
						Padding = UDim.new(0, 10),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					scope:New("TextLabel")({
						LayoutOrder = 1,
						BackgroundTransparency = 1,
						AutomaticSize = Enum.AutomaticSize.X,
						Size = UDim2.fromOffset(0, 24),
						Text = count,
						FontFace = Palette.Fonts.Bold,
						TextSize = 14,
						TextColor3 = colors.Text,
					}),
					locateKey(
						scope,
						scope:Computed(function(use)
							local target = use(props.Locating)
							return target ~= nil and target.Id == props.Id and target.StreamId == nil
						end),
						function()
							props.Locate:Toggle({ Id = props.Id, Name = props.Name, Color = props.Color })
						end,
						60,
						2
					),
					scope:New("TextLabel")({
						LayoutOrder = 3,
						BackgroundTransparency = 1,
						AutomaticSize = Enum.AutomaticSize.X,
						Size = UDim2.fromOffset(0, 24),
						Text = "Every stream shares this mix. As heard is computed: the channel's level times the emitter's audibility at the listener.",
						FontFace = Palette.Fonts.Body,
						TextSize = 11,
						TextColor3 = colors.TextDim,
					}),
				}),
			}),
			scope:New("Frame")({
				Name = "Header",
				LayoutOrder = 2,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 20),
				[Children] = Child({
					scope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					scope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10) }),
					header,
				}),
			}),
			scope:New("ScrollingFrame")({
				Name = "Rows",
				LayoutOrder = 3,
				BackgroundTransparency = 1,
				BorderSizePixel = 0,
				Size = UDim2.new(1, 0, 1, -70),
				CanvasSize = UDim2.new(),
				AutomaticCanvasSize = Enum.AutomaticSize.Y,
				ScrollingDirection = Enum.ScrollingDirection.Y,
				ScrollBarThickness = 4,
				[Children] = Child({
					scope:New("UIListLayout")({ SortOrder = Enum.SortOrder.LayoutOrder }),
					rows,
				}),
			}),
		}),
	})
end

return StreamsList
