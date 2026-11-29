--!strict
--[[
	Words a source ID's code may never contain: profanity, slurs and hate symbols, in upper case.

	A code is refused when any entry appears anywhere in it (see ids.isClean), and the generator draws again. Codes
	only use the 19 letters of ids.ALPHABET, so only words that can be written with those letters can ever turn up:
	only those go here. blocklist.spec checks that every entry can.

	Kept short on purpose. Add a word when someone spots a bad code; existing IDs stay valid, the list only applies to
	new codes and codes typed in.
]]

return table.freeze({
	"ASS",
	"BTCH",
	"BYTCH",
	"CCK",
	"CNT",
	"CRAP",
	"DCK",
	"DYKE",
	"FAG",
	"FAP",
	"FCK",
	"KKK",
	"KMS",
	"KYS",
	"NGA",
	"NGGA",
	"NGGR",
	"NGR",
	"PSSY",
	"RAPE",
	"SEX",
	"SHT",
	"SPAZ",
	"SPC",
	"TRANNY",
	"TRNY",
	"TWAT",
	"WANK",
	"WHRE",
	"WTF",
})
