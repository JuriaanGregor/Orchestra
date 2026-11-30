--!strict
--[[
	The Sources panel (edit mode): the place's patch list. Every source ID in the place with the sounds that carry it,
	and the keys to tag the selected sounds: with a new ID, or with an ID that's already here (they join it as streams).

	A source whose streams play different sounds is flagged: most likely a Studio Duplicate kept the ID. The odd streams
	get a New ID key that gives them their own.

	Also where you choose how source IDs assigned on the desk during a playtest come back: waiting in Review for you to
	Apply them, or applied as soon as they arrive.
]]

-- Required directly, not through Dependencies, so its types come along
local Fusion = require(script.Parent.Parent.DevPackages.Fusion)

local PendingTags = require(script.Parent.Parent.PendingTags)
local Tagging = require(script.Parent.Parent.Tagging)
local ThemeModule = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local Children = Fusion.Children
local Child = Fusion.Child

type Scope = Fusion.Scope<typeof(Fusion)>
type Theme = ThemeModule.Theme

local Color = Enum.StudioStyleGuideColor

local Label = Widgets.Label
local Button = Widgets.Button
local List = Widgets.List

export type Props = {
	Theme: Theme,
	Tagged: Fusion.StateObject<{ Tagging.Tagged }>,
	-- How many sounds are selected that can carry an ID
	Selected: Fusion.StateObject<number>,
	-- "Review" or "Apply", see PendingTags.Mode
	Mode: Fusion.StateObject<string>,
	Notice: Fusion.StateObject<string?>,
	-- `id` nil: a new ID
	OnTag: (id: string?) -> (),
	OnSelect: (instances: { Instance }) -> (),
	OnUntag: (instances: { Instance }) -> (),
	-- Gives one stream a source ID of its own
	OnNewId: (instance: Instance) -> (),
	OnSetMode: (mode: PendingTags.Mode) -> (),
}

local function Row(scope: Scope, theme: Theme, order: number, children: { any })
	return scope:New("Frame")({
		LayoutOrder = order,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, theme.ButtonHeight),
		[Children] = Child({
			List(scope, theme.Gap, true),
			children,
		}),
	})
end

local function CopyRow(scope: Scope, props: Props, stream: any, order: number)
	local theme = props.Theme
	return scope:New("Frame")({
		Name = stream.StreamId or "?",
		LayoutOrder = order,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, theme.ButtonHeight),
		[Children] = Child({
			List(scope, 8, true),
			Label(scope, theme, {
				Text = stream.StreamId or "—",
				Font = theme.Fonts.Mono,
				Size = theme.TextSize.Small,
				Width = UDim.new(0, 36),
				Wrap = false,
				LayoutOrder = 1,
			}),
			Label(scope, theme, {
				Text = stream.Instance:GetFullName(),
				Color = if stream.Odd then theme.Color(Color.WarningText) else theme.Color(Color.SubText),
				Size = theme.TextSize.Small,
				Width = UDim.new(1, if stream.Odd then -270 else -190),
				Wrap = false,
				LayoutOrder = 2,
			}),
			Button(scope, theme, {
				Text = "Select",
				LayoutOrder = 3,
				OnActivated = function()
					props.OnSelect({ stream.Instance })
				end,
			}),
			Button(scope, theme, {
				Text = "Untag",
				LayoutOrder = 4,
				OnActivated = function()
					props.OnUntag({ stream.Instance })
				end,
			}),
			if stream.Odd
				then Button(scope, theme, {
					Text = "New ID",
					Primary = true,
					LayoutOrder = 5,
					OnActivated = function()
						props.OnNewId(stream.Instance)
					end,
				}) :: Fusion.Child
				else {},
		}),
	})
end

local function SourceCard(scope: Scope, props: Props, group: Tagging.Tagged, order: number)
	local theme = props.Theme
	local instances = {}
	for _, stream in group.Streams do
		table.insert(instances, stream.Instance)
	end

	local rows = {}
	for index, stream in group.Streams do
		table.insert(rows, CopyRow(scope, props, stream, 10 + index))
	end

	return scope:New("Frame")({
		Name = group.Id,
		LayoutOrder = order,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = theme.Color(Color.InputFieldBackground),
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = theme.Corner }),
			scope:New("UIStroke")({ Color = theme.Color(Color.Border) }),
			scope:New("UIPadding")({
				PaddingTop = UDim.new(0, theme.Padding),
				PaddingBottom = UDim.new(0, theme.Padding),
				PaddingLeft = UDim.new(0, theme.Padding),
				PaddingRight = UDim.new(0, theme.Padding),
			}),
			List(scope, theme.Gap),
			Row(scope, theme, 1, {
				Label(scope, theme, {
					Text = group.Name,
					Font = theme.Fonts.Bold,
					Size = theme.TextSize.Title,
					Width = UDim.new(0, 0),
					Wrap = false,
					LayoutOrder = 1,
				}) :: any,
				Label(scope, theme, {
					Text = group.Id,
					Font = theme.Fonts.Mono,
					Color = theme.Color(Color.SubText),
					Width = UDim.new(0, 0),
					Wrap = false,
					LayoutOrder = 2,
				}),
				Label(scope, theme, {
					Text = if #group.Streams == 1 then "1 stream" else string.format("%d streams", #group.Streams),
					Color = theme.Color(Color.DimmedText),
					Size = theme.TextSize.Small,
					Width = UDim.new(0, 0),
					Wrap = false,
					LayoutOrder = 3,
				}),
			}),
			if group.Mixed
				then Label(scope, theme, {
					Text = "⚠ These streams don't all play the same sound. A Duplicate in Studio copies the ID too: give the odd ones their own with New ID, or keep them if they're meant to share this mix.",
					Color = theme.Color(Color.WarningText),
					Size = theme.TextSize.Small,
					LayoutOrder = 2,
				}) :: Fusion.Child
				else {},
			Row(scope, theme, 3, {
				scope:Computed(function(use, innerScope: Scope): Fusion.Child
					local count = use(props.Selected)
					return Button(innerScope, theme, {
						Text = if count > 0 then string.format("Add selection (%d)", count) else "Add selection",
						LayoutOrder = 1,
						OnActivated = function()
							props.OnTag(group.Id)
						end,
					})
				end),
				Button(scope, theme, {
					Text = "Select all",
					LayoutOrder = 2,
					OnActivated = function()
						props.OnSelect(instances)
					end,
				}),
				Button(scope, theme, {
					Text = "Untag all",
					LayoutOrder = 3,
					OnActivated = function()
						props.OnUntag(instances)
					end,
				}),
			}),
			rows,
		}),
	})
end

local function SourcesView(scope: Scope, props: Props)
	local theme = props.Theme

	-- Rebuild the cards only when the IDs or their sounds change, not on every read
	local signature = scope:Computed(function(use): string
		local parts = {}
		for _, group in use(props.Tagged) do
			table.insert(parts, group.Id .. "=" .. group.Name)
			for _, stream in group.Streams do
				table.insert(
					parts,
					(stream.StreamId or "?") .. "@" .. stream.Instance:GetFullName() .. (if stream.Odd then "!" else "")
				)
			end
		end
		return table.concat(parts, "\n")
	end)

	local function modeButton(innerScope: Scope, mode: PendingTags.Mode, text: string, order: number)
		return innerScope:Computed(function(use, buttonScope: Scope): Fusion.Child
			return Button(buttonScope, theme, {
				Text = text,
				Primary = use(props.Mode) == mode,
				LayoutOrder = order,
				OnActivated = function()
					props.OnSetMode(mode)
				end,
			})
		end)
	end

	return scope:New("ScrollingFrame")({
		Name = "Sources",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = theme.Color(Color.MainBackground),
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = theme.Color(Color.ScrollBar),

		[Children] = Child({
			scope:New("UIPadding")({
				PaddingTop = UDim.new(0, theme.Padding),
				PaddingBottom = UDim.new(0, theme.Padding),
				PaddingLeft = UDim.new(0, theme.Padding),
				PaddingRight = UDim.new(0, theme.Padding + 6),
			}),
			List(scope, theme.Padding),

			Label(scope, theme, {
				Text = scope:Computed(function(use)
					local count = #use(props.Tagged)
					return if count == 1 then "1 source ID" else string.format("%d source IDs", count)
				end),
				Font = theme.Fonts.Bold,
				Size = theme.TextSize.Title,
				LayoutOrder = 1,
			}),
			Label(scope, theme, {
				Text = "A source ID lets the mix find a sound again after streaming, respawns and new sessions. Tag the stream (AudioPlayer, TTS, mic) or its emitter. Sounds tagged together are streams of one source and share its mix.",
				Color = theme.Color(Color.SubText),
				Size = theme.TextSize.Small,
				LayoutOrder = 2,
			}),

			Row(scope, theme, 3, {
				scope:Computed(function(use, innerScope: Scope): Fusion.Child
					local count = use(props.Selected)
					return Button(innerScope, theme, {
						Text = if count > 0
							then string.format("Tag selection with a new ID (%d)", count)
							else "Tag selection with a new ID",
						Primary = count > 0,
						OnActivated = function()
							props.OnTag(nil)
						end,
					})
				end),
			}),

			Row(scope, theme, 4, {
				Label(scope, theme, {
					Text = "IDs from playtests:",
					Size = theme.TextSize.Small,
					Width = UDim.new(0, 0),
					Wrap = false,
					LayoutOrder = 1,
				}) :: any,
				modeButton(scope, "Review", "Review first", 2),
				modeButton(scope, "Apply", "Apply automatically", 3),
			}),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local notice = use(props.Notice)
				if not notice then
					return nil
				end
				return Label(innerScope, theme, { Text = notice, Color = theme.Color(Color.SubText), LayoutOrder = 5 })
			end),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child
				use(signature)
				local list = Fusion.peek(props.Tagged)
				if #list == 0 then
					return Label(innerScope, theme, {
						Text = "No sounds in the place have a source ID yet. Select some and tag them, or Assign ID on the desk during a playtest.",
						Color = theme.Color(Color.DimmedText),
						LayoutOrder = 10,
					})
				end
				local cards = {}
				for index, group in list do
					table.insert(cards, SourceCard(innerScope, props, group, 10 + index))
				end
				return cards
			end),
		}),
	})
end

return SourcesView
