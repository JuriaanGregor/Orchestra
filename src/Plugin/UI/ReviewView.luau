--!strict
--[[
	The Review view (edit mode): the scenes stored during playtests, each with what Publish would change in its
	module, and Publish / Discard. Like checking the scene list after a tech rehearsal before saving the show file.

	Below them, the source IDs assigned on the desk during playtests, each with where it goes in the place, and Apply /
	Discard. A sound the game creates itself can't be tagged here: its card shows the line to add to the game's code.

	Last, the source IDs presets set a mix for that no sound may carry (see Orphans), to take out of those presets.
]]

-- Required directly, not through Dependencies, so its types come along
local Fusion = require(script.Parent.Parent.DevPackages.Fusion)

local PendingStores = require(script.Parent.Parent.PendingStores)
local PendingTags = require(script.Parent.Parent.PendingTags)
local Tagging = require(script.Parent.Parent.Tagging)
local Orphans = require(script.Parent.Parent.Orphans)
local Publish = require(script.Parent.Parent.Publish)
local paths = require(script.Parent.Parent.Util.paths)
local ThemeModule = require(script.Parent.Theme)
local Widgets = require(script.Parent.Widgets)

local Children = Fusion.Children
local Child = Fusion.Child

type Scope = Fusion.Scope<typeof(Fusion)>
type Theme = ThemeModule.Theme

local Label = Widgets.Label
local Button = Widgets.Button
local List = Widgets.List

local Color = Enum.StudioStyleGuideColor

export type Props = {
	Theme: Theme,
	Entries: Fusion.StateObject<{ PendingStores.Entry }>,
	-- Moves when the place may have changed under the entries, so they're inspected again
	Revision: Fusion.StateObject<number>,
	OnPublish: (entry: PendingStores.Entry, force: boolean) -> (),
	OnDiscard: (entry: PendingStores.Entry) -> (),
	OnPublishAll: () -> (),
	-- The last error or result, shown at the top
	Notice: Fusion.StateObject<string?>,
	-- Source IDs assigned on the desk during playtests
	Tags: Fusion.StateObject<{ PendingTags.Entry }>,
	OnApplyTag: (entry: PendingTags.Entry, force: boolean) -> (),
	OnDiscardTag: (entry: PendingTags.Entry) -> (),
	-- Source IDs presets set a mix for that no sound may carry
	Orphans: Fusion.StateObject<{ Orphans.Orphan }>,
}

local function ago(timestamp: number): string
	local seconds = math.max(0, os.time() - timestamp)
	if seconds < 60 then
		return "just now"
	elseif seconds < 3600 then
		return string.format("%d min ago", seconds // 60)
	elseif seconds < 86400 then
		return string.format("%d h ago", seconds // 3600)
	end
	return os.date("%d %b %H:%M", timestamp) :: string
end

local function kindLabel(entry: PendingStores.Entry): string
	if entry.Kind == "Update" then
		return "Update"
	end
	return if entry.Definition.Device then "New " .. entry.Definition.Device .. " preset" else "New snapshot"
end

-- One before/after row: the path on the left, the values on the right
local function ChangeRow(scope: Scope, theme: Theme, row: any, order: number)
	local before = row.Before or "—"
	local after = row.After or "not set"

	return scope:New("Frame")({
		LayoutOrder = order,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,

		[Children] = Child({
			List(scope, 8, true),
			Label(scope, theme, {
				Text = table.concat(row.Path, " › "),
				Width = UDim.new(0.45, -4),
				Size = theme.TextSize.Small,
				Color = theme.Color(Color.SubText),
				Wrap = false,
				LayoutOrder = 1,
			}),
			Label(scope, theme, {
				Text = before .. "  →  " .. after,
				Width = UDim.new(0.55, -4),
				Size = theme.TextSize.Small,
				Font = theme.Fonts.Mono,
				LayoutOrder = 2,
			}),
		}),
	})
end

local function EntryCard(scope: Scope, props: Props, entry: PendingStores.Entry, order: number)
	local theme = props.Theme

	local inspection = scope:Computed(function(use)
		use(props.Revision)
		return Publish.inspect(entry)
	end)

	local status = scope:Computed(function(use)
		return use(inspection).Status
	end)

	local rows = scope:Computed(function(use)
		return use(inspection).Rows
	end)

	return scope:New("Frame")({
		Name = entry.Preset,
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

			scope:New("Frame")({
				Name = "Title",
				LayoutOrder = 1,
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				[Children] = Child({
					List(scope, 8, true),
					Label(scope, theme, {
						Text = entry.Preset,
						Font = theme.Fonts.Bold,
						Size = theme.TextSize.Title,
						Width = UDim.new(0, 0),
						Wrap = false,
						LayoutOrder = 1,
					}),
					scope:New("TextLabel")({
						LayoutOrder = 2,
						AutomaticSize = Enum.AutomaticSize.XY,
						BackgroundColor3 = theme.Color(Color.Button),
						Text = kindLabel(entry),
						TextColor3 = theme.Color(Color.ButtonText),
						FontFace = theme.Fonts.Body,
						TextSize = theme.TextSize.Small,
						[Children] = Child({
							scope:New("UICorner")({ CornerRadius = theme.Corner }),
							scope:New("UIPadding")({
								PaddingLeft = UDim.new(0, 6),
								PaddingRight = UDim.new(0, 6),
								PaddingTop = UDim.new(0, 1),
								PaddingBottom = UDim.new(0, 1),
							}),
						}),
					}),
					Label(scope, theme, {
						Text = "Stored " .. ago(entry.StoredAt),
						Color = theme.Color(Color.DimmedText),
						Size = theme.TextSize.Small,
						Width = UDim.new(0, 0),
						Wrap = false,
						LayoutOrder = 3,
					}) :: any,
				}),
			}),

			Label(scope, theme, {
				Text = paths.format(entry.ModulePath),
				Color = theme.Color(Color.SubText),
				Size = theme.TextSize.Small,
				LayoutOrder = 2,
			}),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local message = use(inspection).Message
				if not message then
					return nil
				end
				return Label(innerScope, theme, {
					Text = "⚠ " .. message,
					Color = theme.Color(Color.WarningText),
					LayoutOrder = 3,
				})
			end),

			scope:New("Frame")({
				Name = "Changes",
				LayoutOrder = 4,
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				[Children] = Child({
					List(scope, 2),
					scope:Computed(function(use, innerScope: Scope): Fusion.Child?
						local list = use(rows)
						if #list == 0 then
							return Label(innerScope, theme, {
								Text = "No changes: the module already holds this.",
								Color = theme.Color(Color.DimmedText),
								Size = theme.TextSize.Small,
							})
						end

						local children = {}
						for index, row in list do
							table.insert(children, ChangeRow(innerScope, theme, row, index))
						end
						return children
					end),
				}),
			}),

			scope:New("Frame")({
				Name = "Actions",
				LayoutOrder = 5,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, theme.ButtonHeight),
				[Children] = Child({
					List(scope, theme.Gap, true),
					scope:Computed(function(use, innerScope: Scope): Fusion.Child?
						local current = use(status)
						local forceable = use(inspection).Forceable
						if current == "Ready" then
							return Button(innerScope, theme, {
								Text = "Publish",
								Primary = true,
								LayoutOrder = 1,
								OnActivated = function()
									props.OnPublish(entry, false)
								end,
							})
						elseif forceable then
							return Button(innerScope, theme, {
								Text = "Publish anyway",
								LayoutOrder = 1,
								OnActivated = function()
									props.OnPublish(entry, true)
								end,
							})
						end
						return nil
					end),
					Button(scope, theme, {
						Text = "Discard",
						LayoutOrder = 2,
						OnActivated = function()
							props.OnDiscard(entry)
						end,
					}),
				}),
			}),
		}),
	})
end

local function TagCard(scope: Scope, props: Props, entry: PendingTags.Entry, order: number)
	local theme = props.Theme

	local inspection = scope:Computed(function(use)
		use(props.Revision)
		return Tagging.inspect(entry)
	end)

	return scope:New("Frame")({
		Name = entry.SourceId,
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

			scope:New("Frame")({
				Name = "Title",
				LayoutOrder = 1,
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				[Children] = Child({
					List(scope, 8, true),
					Label(scope, theme, {
						Text = entry.Name,
						Font = theme.Fonts.Bold,
						Size = theme.TextSize.Title,
						Width = UDim.new(0, 0),
						Wrap = false,
						LayoutOrder = 1,
					}),
					Label(scope, theme, {
						Text = entry.SourceId,
						Font = theme.Fonts.Mono,
						Color = theme.Color(Color.SubText),
						Width = UDim.new(0, 0),
						Wrap = false,
						LayoutOrder = 2,
					}),
					Label(scope, theme, {
						Text = "Assigned " .. ago(entry.StoredAt),
						Color = theme.Color(Color.DimmedText),
						Size = theme.TextSize.Small,
						Width = UDim.new(0, 0),
						Wrap = false,
						LayoutOrder = 3,
					}) :: any,
				}),
			}),

			Label(scope, theme, {
				Text = paths.format(entry.Path) .. "  (" .. entry.ClassName .. ")",
				Color = theme.Color(Color.SubText),
				Size = theme.TextSize.Small,
				LayoutOrder = 2,
			}),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local message = use(inspection).Message
				if not message then
					return nil
				end
				return Label(innerScope, theme, {
					Text = "⚠ " .. message,
					Color = theme.Color(Color.WarningText),
					LayoutOrder = 3,
				})
			end),

			-- The line to add for a sound the game creates, selectable so it can be copied
			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local line = use(inspection).CodeLine
				if not line then
					return nil
				end
				return innerScope:New("TextBox")({
					Name = "CodeLine",
					LayoutOrder = 4,
					Size = UDim2.new(1, 0, 0, theme.ButtonHeight),
					BackgroundColor3 = theme.Color(Color.MainBackground),
					Text = line,
					TextEditable = false,
					ClearTextOnFocus = false,
					TextColor3 = theme.Color(Color.MainText),
					FontFace = theme.Fonts.Mono,
					TextSize = theme.TextSize.Small,
					TextXAlignment = Enum.TextXAlignment.Left,
					[Children] = Child({
						innerScope:New("UICorner")({ CornerRadius = theme.Corner }),
						innerScope:New("UIPadding")({ PaddingLeft = UDim.new(0, 6) }),
					}),
				})
			end),

			scope:New("Frame")({
				Name = "Actions",
				LayoutOrder = 5,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, theme.ButtonHeight),
				[Children] = Child({
					List(scope, theme.Gap, true),
					scope:Computed(function(use, innerScope: Scope): Fusion.Child?
						local current = use(inspection)
						if current.Status == "Ready" or current.Status == "Done" then
							return Button(innerScope, theme, {
								Text = "Apply",
								Primary = true,
								LayoutOrder = 1,
								OnActivated = function()
									props.OnApplyTag(entry, false)
								end,
							})
						elseif current.Forceable then
							return Button(innerScope, theme, {
								Text = "Apply anyway",
								LayoutOrder = 1,
								OnActivated = function()
									props.OnApplyTag(entry, true)
								end,
							})
						end
						return nil
					end),
					Button(scope, theme, {
						Text = "Discard",
						LayoutOrder = 2,
						OnActivated = function()
							props.OnDiscardTag(entry)
						end,
					}),
				}),
			}),
		}),
	})
end

local function ReviewView(scope: Scope, props: Props)
	local theme = props.Theme

	local here = scope:Computed(function(use)
		local list = {}
		for _, entry in use(props.Entries) do
			if PendingStores.isThisPlace(entry) then
				table.insert(list, entry)
			end
		end
		return list
	end)

	local tagsHere = scope:Computed(function(use)
		local list = {}
		for _, entry in use(props.Tags) do
			if PendingTags.isThisPlace(entry) then
				table.insert(list, entry)
			end
		end
		return list
	end)

	return scope:New("ScrollingFrame")({
		Name = "Review",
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

			scope:New("Frame")({
				Name = "Header",
				LayoutOrder = 0,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, theme.ButtonHeight),
				[Children] = Child({
					Label(scope, theme, {
						Text = scope:Computed(function(use)
							local count = #use(here)
							return if count == 1 then "1 stored scene" else string.format("%d stored scenes", count)
						end),
						Font = theme.Fonts.Bold,
						Size = theme.TextSize.Title,
						Width = UDim.new(1, -110),
						Wrap = false,
					}),
					scope:Computed(function(use, innerScope: Scope): Fusion.Child?
						if #use(here) < 2 then
							return nil
						end
						local button = Button(innerScope, theme, {
							Text = "Publish all",
							Primary = true,
							OnActivated = props.OnPublishAll,
						})
						local placed = button :: TextButton
						placed.AnchorPoint = Vector2.new(1, 0)
						placed.Position = UDim2.fromScale(1, 0)
						return button
					end),
				}),
			}),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local notice = use(props.Notice)
				if not notice then
					return nil
				end
				return Label(innerScope, theme, { Text = notice, Color = theme.Color(Color.SubText), LayoutOrder = 1 })
			end),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				if #use(here) > 0 or #use(tagsHere) > 0 then
					return nil
				end
				return Label(innerScope, theme, {
					Text = "Nothing stored yet. Start a playtest, mix on the Orchestra desk, and Store a scene: it shows up here to publish into its preset module.",
					Color = theme.Color(Color.DimmedText),
					LayoutOrder = 2,
				})
			end),

			scope:ForPairs(here, function(_use, innerScope: Scope, index: number, entry: PendingStores.Entry)
				return index, EntryCard(innerScope, props, entry, 10 + index)
			end),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local count = #use(tagsHere)
				if count == 0 then
					return nil
				end
				return Label(innerScope, theme, {
					Text = if count == 1
						then "1 source ID from playtests"
						else string.format("%d source IDs from playtests", count),
					Font = theme.Fonts.Bold,
					Size = theme.TextSize.Title,
					LayoutOrder = 1000,
				})
			end),

			scope:ForPairs(tagsHere, function(_use, innerScope: Scope, index: number, entry: PendingTags.Entry)
				return index, TagCard(innerScope, props, entry, 1000 + index)
			end),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local list = use(props.Orphans)
				if #list == 0 then
					return nil
				end
				local lines = {}
				for _, orphan in list do
					table.insert(lines, string.format("%s  in %s", orphan.Id, table.concat(orphan.Presets, ", ")))
				end
				return innerScope:New("Frame")({
					Name = "Orphans",
					LayoutOrder = 2000,
					Size = UDim2.fromScale(1, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					BackgroundColor3 = theme.Color(Color.InputFieldBackground),
					[Children] = Child({
						innerScope:New("UICorner")({ CornerRadius = theme.Corner }),
						innerScope:New("UIStroke")({ Color = theme.Color(Color.Border) }),
						innerScope:New("UIPadding")({
							PaddingTop = UDim.new(0, theme.Padding),
							PaddingBottom = UDim.new(0, theme.Padding),
							PaddingLeft = UDim.new(0, theme.Padding),
							PaddingRight = UDim.new(0, theme.Padding),
						}),
						List(innerScope, theme.Gap),
						Label(innerScope, theme, {
							Text = if #list == 1
								then "1 source ID no sound carries"
								else string.format("%d source IDs no sound carries", #list),
							Font = theme.Fonts.Bold,
							Size = theme.TextSize.Title,
							LayoutOrder = 1,
						}),
						Label(innerScope, theme, {
							Text = "Presets set a mix for these, but nothing in the place is tagged with them and they had no stream in the last playtest. If the game doesn't tag them in code where it didn't run, take them out of those presets: the mix does nothing for them.",
							Color = theme.Color(Color.SubText),
							Size = theme.TextSize.Small,
							LayoutOrder = 2,
						}),
						Label(innerScope, theme, {
							Text = table.concat(lines, "\n"),
							Font = theme.Fonts.Mono,
							Size = theme.TextSize.Small,
							LayoutOrder = 3,
						}),
					}),
				})
			end),
		}),
	})
end

return ReviewView
