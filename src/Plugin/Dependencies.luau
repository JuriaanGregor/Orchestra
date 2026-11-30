--!strict
--[[
	Where the plugin's dependencies live in the plugin bundle (plugin.project.json): Fusion, and the Orchestra
	package's pure modules. Only those are required, so the rest of Orchestra never loads in the plugin.
]]

local Root = script.Parent

local Fusion = require(Root.DevPackages.Fusion)
local serialize = require(Root.Orchestra.Studio.serialize)
local codec = require(Root.Orchestra.Studio.codec)
local metering = require(Root.Orchestra.Utility.metering)
local faderLaw = require(Root.Orchestra.Utility.faderLaw)
local volume = require(Root.Orchestra.Utility.volume)
local eqResponse = require(Root.Orchestra.Utility.eqResponse)
local channelCount = require(Root.Orchestra.Utility.channelCount)
local ids = require(Root.Orchestra.Sources.ids)
local playlist = require(Root.Orchestra.Utility.playlist)

return {
	Fusion = Fusion,
	serialize = serialize,
	codec = codec,
	metering = metering,
	faderLaw = faderLaw,
	volume = volume,
	eqResponse = eqResponse,
	channelCount = channelCount,
	ids = ids,
	playlist = playlist,
}
