--!strict
--[[
	A vertical fader in dB with its scale, on the console fader law (Utility/faderLaw): unity a quarter of the way down,
	+9.5 dB at the top, silence at the bottom.

	- Drag the cap (or click the track) to move it. The drag goes through the desk's drag layer, so letting go outside
	  the strip still ends it.
	- Scroll for 0.5 dB steps.
	- Double-click the cap for 0 dB.
	- Held: a later layer sets this value, so the cap greys out and doesn't move.
]]

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local faderLaw = Dependencies.faderLaw

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>
type UsedAs<T> = Fusion.UsedAs<T>

export type Drag = {
	-- Starts a drag at `startY` (the press's position): `onMove` gets the mouse's Y, in the same coordinates, every
	-- frame until the button is released
	begin: (startY: number, onMove: (y: number) -> (), onEnd: () -> ()) -> (),
	-- Ends a drag (the button came up over the track)
	finish: () -> (),
	-- The mouse is over a fader: the strip row stops scrolling, so the wheel moves the fader instead
	hover: (over: boolean) -> (),
	-- The mouse's Y in the widget, in the same coordinates as AbsolutePosition. GUI input positions in a dock widget
	-- are offset from that (measured: 58 px in a floating widget), so the fader never uses them
	mouseY: () -> number,
	mouseX: () -> number,
	-- Starts a two-axis drag (EQ handles, sliders): `onMove` gets the mouse's X and Y every frame until release
	beginPoint: (onMove: (x: number, y: number) -> (), onEnd: () -> ()) -> (),
}

export type Props = {
	Decibels: Fusion.StateObject<number>,
	Held: UsedAs<boolean>?,
	OnChange: (decibels: number) -> (),
	Drag: Drag,
	Height: number,
	LayoutOrder: number?,
}

local CAP_HEIGHT = 40
local DOUBLE_CLICK = 0.35
local WHEEL_STEP = 0.5

local function Fader(scope: Scope, props: Props): Fusion.Child
	local track: GuiObject? = nil
	local lastClick = 0

	local function held(): boolean
		local value = props.Held
		if value == nil then
			return false
		end
		return Fusion.peek(value) == true
	end

	-- The dB at a widget-space Y on the track
	local function decibelsAtY(y: number): number
		local frame = track :: GuiObject
		local position = (y - frame.AbsolutePosition.Y) / frame.AbsoluteSize.Y
		local decibels = faderLaw.DecibelsAt(position)
		-- Snap to unity within a hair, like a detent
		if math.abs(decibels) < 0.25 then
			return 0
		end
		return decibels
	end

	local function startDrag(y: number)
		if held() or not track then
			return
		end
		local frame = track :: GuiObject

		-- Grabbing the cap moves it from where it is; clicking the track jumps there
		local capY = frame.AbsolutePosition.Y + faderLaw.PositionOf(Fusion.peek(props.Decibels)) * frame.AbsoluteSize.Y
		local offset = y - capY
		if math.abs(offset) > CAP_HEIGHT / 2 then
			offset = 0
			props.OnChange(decibelsAtY(y))
		end

		local last = y
		props.Drag.begin(y, function(moveY)
			if moveY ~= last then
				last = moveY
				local decibels = decibelsAtY(moveY - offset)
				props.OnChange(decibels)
			end
		end, function() end)
	end

	local function press(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
			return
		end
		local now = os.clock()
		if now - lastClick < DOUBLE_CLICK then
			lastClick = 0
			if not held() then
				props.OnChange(0)
			end
			return
		end
		lastClick = now
		startDrag(props.Drag.mouseY())
	end

	-- One wheel notch: +1 up, -1 down
	local function wheel(direction: number)
		if held() then
			return
		end
		local current = Fusion.peek(props.Decibels)
		local base = if current == -math.huge then -80 else current
		local nextValue = math.clamp(base + direction * WHEEL_STEP, -80, faderLaw.MaxDecibels)
		props.OnChange(if nextValue <= -80 then -math.huge else nextValue)
	end

	local marks = {}
	for index, mark in faderLaw.Marks do
		local decibels, label = mark.Decibels, mark.Label
		table.insert(
			marks,
			scope:New("TextLabel")({
				Name = label,
				LayoutOrder = index,
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.fromScale(1, faderLaw.PositionOf(decibels)),
				Size = UDim2.fromOffset(26, 10),
				Text = label,
				FontFace = Palette.Fonts.Mono,
				TextSize = 9,
				TextColor3 = if decibels == 0 then Palette.Colors.Text else Palette.Colors.TextDim,
				TextXAlignment = Enum.TextXAlignment.Right,
			})
		)
	end

	-- A button, so a click anywhere on it (cap included) is caught
	local trackFrame = scope:New("TextButton")({
		Name = "Track",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(30, 10),
		Size = UDim2.new(1, -30, 1, -10),
		[OnEvent("InputBegan")] = press,
		[OnEvent("MouseWheelForward")] = function()
			wheel(1)
		end,
		[OnEvent("MouseWheelBackward")] = function()
			wheel(-1)
		end,
		[OnEvent("InputEnded")] = function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				props.Drag.finish()
			end
		end,
		[OnEvent("MouseEnter")] = function()
			props.Drag.hover(true)
		end,
		[OnEvent("MouseLeave")] = function()
			props.Drag.hover(false)
		end,
		[Children] = Child({
			scope:New("Frame")({
				Name = "Groove",
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0),
				Size = UDim2.new(0, 4, 1, 0),
				BackgroundColor3 = Palette.Colors.Track,
				BorderSizePixel = 0,
				[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
			}),
			scope:New("Frame")({
				Name = "Unity",
				Position = UDim2.new(0, 2, faderLaw.PositionOf(0), 0),
				Size = UDim2.new(1, -4, 0, 1),
				BackgroundColor3 = Palette.Colors.Unity,
				BorderSizePixel = 0,
			}),
			scope:New("Frame")({
				Name = "Cap",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = scope:Computed(function(use)
					return UDim2.fromScale(0.5, faderLaw.PositionOf(use(props.Decibels)))
				end),
				Size = UDim2.fromOffset(28, CAP_HEIGHT),
				BackgroundColor3 = scope:Computed(function(use)
					return if use(props.Held or false) then Palette.Colors.CapHeld else Palette.Colors.Cap
				end),
				BorderSizePixel = 0,
				Active = false,
				ZIndex = 2,
				[Children] = Child({
					scope:New("UICorner")({ CornerRadius = UDim.new(0, 4) }),
					scope:New("Frame")({
						Name = "Line",
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.fromScale(0.5, 0.5),
						Size = UDim2.fromOffset(20, 2),
						BackgroundColor3 = Palette.Colors.Bar,
						BorderSizePixel = 0,
					}),
				}),
			}),
		}),
	})
	track = trackFrame :: GuiObject

	return scope:New("Frame")({
		Name = "Fader",
		LayoutOrder = props.LayoutOrder,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, props.Height),
		[Children] = Child({
			scope:New("Frame")({
				Name = "Scale",
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(0, 10),
				Size = UDim2.new(0, 26, 1, -10),
				[Children] = Child(marks),
			}),
			trackFrame,
		}),
	})
end

return Fader
