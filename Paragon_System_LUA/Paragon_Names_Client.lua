--[[
    Paragon System - Name Suffix, client half (sent to the client via AIO)
    Shows a player's Paragon level in parentheses after the name:
    "Retadin (666)". The server half (Paragon_Names_Server.lua) sends the
    levels; only the displayed text changes, never a name the UI acts on.

    Where:
    - chat: GetColoredName (the name inside the [player] link; the link itself
      keeps the real name, so whisper/invite by click still work)
    - unit frames: player, target, focus, both target-of-targets, party 1-4
    - the unit tooltip (first line)
    - nameplates
    - friends list, who list, guild roster (both views)

    The who list and the guild roster read a clicked row's name back from its
    text (FriendsFrame.lua), so their rows get the plain name back on mouse
    down and the suffix again after the click.

    Hooks call through the global FLParagonNames table, so a re-sent version of
    this file replaces the behaviour without hooking twice.
]]

local AIO = AIO or require("AIO")

if AIO.AddAddon() then
	return
end

local HANDLER = "PARAGON_NAMES"
-- Re-ask the server for guild / friend levels at most this often (seconds).
local LIST_ASK_INTERVAL = 30
local PLATE_SCAN_INTERVAL = 0.2

FLParagonNames = FLParagonNames or {}
local N = FLParagonNames
N.levels = N.levels or {}   -- name -> Paragon level (only > 0 is stored)
N.hooked = N.hooked or {}   -- font string -> true
N.plates = N.plates or {}   -- nameplate frame -> its name font string
N.seen = N.seen or {}       -- WorldFrame child -> true (checked once)
N.lastAsk = N.lastAsk or {}

local function Suffix(name)
	local level = name and N.levels[name]
	if level then
		return " (" .. level .. ")"
	end
end

---------------------------------------------------------------------------
-- Font strings that show a name at the start of their text
---------------------------------------------------------------------------

-- Puts the suffix behind the name at the start of fs.flpnBase (the text the
-- UI last set); fs.flpnName(fs, base) says which name that is, or nil.
N.Decorate = function(fs)
	local base = fs.flpnBase
	if type(base) ~= "string" or base == "" then
		return
	end
	local text = base
	if not fs.flpnPlain then
		local name = fs.flpnName(fs, base)
		local suffix = Suffix(name)
		if suffix and strsub(base, 1, #name) == name then
			text = name .. suffix .. strsub(base, #name + 1)
		end
	end
	if fs:GetText() ~= text then
		N.busy = true
		fs:SetText(text)
		N.busy = false
	end
end

N.OnSetText = function(fs, text)
	if N.busy then
		return
	end
	fs.flpnBase = text
	N.Decorate(fs)
end

local function HookFontString(fs, nameOf)
	if not fs then
		return
	end
	fs.flpnName = nameOf
	if not N.hooked[fs] then
		N.hooked[fs] = true
		hooksecurefunc(fs, "SetText", function(self, text)
			FLParagonNames.OnSetText(self, text)
		end)
	end
	fs.flpnBase = fs:GetText()
	N.Decorate(fs)
end

-- The leading name of a list row: up to the first comma or blank.
local function LeadingName(fs, text)
	return strmatch(text, "^([^,%s]+)")
end

-- A unit frame's name, only while its unit is a player.
local function UnitFrameName(frame)
	return function(fs, text)
		local unit = frame.unit
		if unit and UnitIsPlayer(unit) then
			return (UnitName(unit))
		end
	end
end

-- Rows whose text FrameXML reads back on click: plain name while the mouse
-- button is down, suffix again after the click handler ran. OnMouseUp comes
-- before OnClick, so it restores the suffix only when no click follows.
local function GuardClicks(button, fs)
	if not button or not fs or button.flpnGuarded then
		return
	end
	button.flpnGuarded = true
	button:HookScript("OnMouseDown", function()
		FLParagonNames.SetPlain(fs, true)
	end)
	button:HookScript("OnClick", function()
		FLParagonNames.SetPlain(fs, false)
	end)
	button:HookScript("OnMouseUp", function(self, mouseButton)
		local clicks = mouseButton == "LeftButton" or mouseButton == "RightButton"
		if not clicks or not MouseIsOver(self) then
			FLParagonNames.SetPlain(fs, false)
		end
	end)
end

N.SetPlain = function(fs, plain)
	fs.flpnPlain = plain or nil
	N.Decorate(fs)
end

N.RefreshAll = function()
	for fs in pairs(N.hooked) do
		N.Decorate(fs)
	end
	for frame, fs in pairs(N.plates) do
		if frame:IsShown() then
			N.DecoratePlate(fs)
		end
	end
end

---------------------------------------------------------------------------
-- Chat
---------------------------------------------------------------------------

N.ChatName = function(event, ...)
	local colored = N.origGetColoredName(event, ...)
	if type(colored) ~= "string" or type(event) ~= "string"
		or strsub(event, 10, 11) == "BN" then
		return colored
	end
	local suffix = Suffix((select(2, ...)))
	if not suffix then
		return colored
	end
	-- keep the suffix inside the class colour
	if strsub(colored, -2) == "|r" then
		return strsub(colored, 1, -3) .. suffix .. "|r"
	end
	return colored .. suffix
end

if not N.origGetColoredName and GetColoredName then
	N.origGetColoredName = GetColoredName
	GetColoredName = function(event, ...)
		return FLParagonNames.ChatName(event, ...)
	end
end

---------------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------------

N.OnTooltipUnit = function(tt)
	local _, unit = tt:GetUnit()
	if not unit or not UnitIsPlayer(unit) then
		return
	end
	local suffix = Suffix((UnitName(unit)))
	local line = _G[tt:GetName() .. "TextLeft1"]
	local text = line and line:GetText()
	if not suffix or not text or strfind(text, suffix, 1, true) then
		return
	end
	line:SetText(text .. suffix)
	tt:Show()
end

if not N.tooltipHooked then
	N.tooltipHooked = true
	GameTooltip:HookScript("OnTooltipSetUnit", function(tt)
		FLParagonNames.OnTooltipUnit(tt)
	end)
end

---------------------------------------------------------------------------
-- Nameplates (unnamed WorldFrame children with the nameplate border)
---------------------------------------------------------------------------

local function IsNamePlate(frame)
	if frame:GetName() then
		return false
	end
	local _, border = frame:GetRegions()
	return border and border:GetObjectType() == "Texture"
		and border:GetTexture() == "Interface\\Tooltips\\Nameplate-Border"
end

local function PlateNameString(frame)
	for _, region in ipairs({ frame:GetRegions() }) do
		if region:GetObjectType() == "FontString" then
			return region
		end
	end
end

-- The client writes the plain name when it (re)assigns a plate; any text
-- other than the one we wrote last is a new base.
N.DecoratePlate = function(fs)
	local text = fs:GetText()
	if not text then
		return
	end
	if text ~= fs.flpnShown then
		fs.flpnBase = text
	end
	local base = fs.flpnBase
	local suffix = Suffix(base)
	local want = suffix and (base .. suffix) or base
	if want ~= text then
		fs:SetText(want)
	end
	fs.flpnShown = want
end

N.ScanPlates = function()
	local count = WorldFrame:GetNumChildren()
	if count ~= N.plateCount then
		N.plateCount = count
		for _, frame in ipairs({ WorldFrame:GetChildren() }) do
			if not N.seen[frame] then
				N.seen[frame] = true
				if IsNamePlate(frame) then
					N.plates[frame] = PlateNameString(frame)
				end
			end
		end
	end
	for frame, fs in pairs(N.plates) do
		if frame:IsShown() then
			N.DecoratePlate(fs)
		end
	end
end

---------------------------------------------------------------------------
-- Hook installation
---------------------------------------------------------------------------

local UNIT_FRAMES = {
	"PlayerFrame", "TargetFrame", "FocusFrame", "TargetFrameToT",
	"FocusFrameToT", "PartyMemberFrame1", "PartyMemberFrame2",
	"PartyMemberFrame3", "PartyMemberFrame4",
}

local function FriendName(button)
	return function(fs, text)
		if button.buttonType == FRIENDS_BUTTON_TYPE_WOW then
			return LeadingName(fs, text)
		end
	end
end

N.InstallHooks = function()
	for _, frameName in ipairs(UNIT_FRAMES) do
		local frame = _G[frameName]
		if frame and frame.name then
			HookFontString(frame.name, UnitFrameName(frame))
		end
	end

	for i = 1, WHOS_TO_DISPLAY or 17 do
		local fs = _G["WhoFrameButton" .. i .. "Name"]
		HookFontString(fs, LeadingName)
		GuardClicks(_G["WhoFrameButton" .. i], fs)
	end

	for i = 1, GUILDMEMBERS_TO_DISPLAY or 13 do
		local fs = _G["GuildFrameButton" .. i .. "Name"]
		HookFontString(fs, LeadingName)
		GuardClicks(_G["GuildFrameButton" .. i], fs)
		fs = _G["GuildFrameGuildStatusButton" .. i .. "Name"]
		HookFontString(fs, LeadingName)
		GuardClicks(_G["GuildFrameGuildStatusButton" .. i], fs)
	end

	local scroll = FriendsFrameFriendsScrollFrame
	local buttons = scroll and scroll.buttons
	if not buttons then
		buttons = {}
		local i = 1
		while _G["FriendsFrameFriendsScrollFrameButton" .. i] do
			buttons[i] = _G["FriendsFrameFriendsScrollFrameButton" .. i]
			i = i + 1
		end
	end
	for _, button in ipairs(buttons) do
		HookFontString(button.name, FriendName(button))
	end
end

N.InstallHooks()

if not N.plateFrame then
	N.plateFrame = CreateFrame("Frame")
	N.plateFrame.elapsed = 0
	N.plateFrame:SetScript("OnUpdate", function(self, elapsed)
		self.elapsed = self.elapsed + elapsed
		if self.elapsed >= PLATE_SCAN_INTERVAL then
			self.elapsed = 0
			FLParagonNames.ScanPlates()
		end
	end)
end

---------------------------------------------------------------------------
-- Server data
---------------------------------------------------------------------------

N.Ask = function(kind)
	local now = GetTime()
	if N.lastAsk[kind] and now - N.lastAsk[kind] < LIST_ASK_INTERVAL then
		return
	end
	N.lastAsk[kind] = now
	AIO.Handle(HANDLER, kind)
end

N.OnEvent = function(self, event)
	if event == "GUILD_ROSTER_UPDATE" then
		if IsInGuild() then
			N.Ask("Guild")
		end
	elseif event == "FRIENDLIST_UPDATE" then
		N.Ask("Friends")
	end
end

if not N.eventFrame then
	N.eventFrame = CreateFrame("Frame")
	N.eventFrame:RegisterEvent("GUILD_ROSTER_UPDATE")
	N.eventFrame:RegisterEvent("FRIENDLIST_UPDATE")
	N.eventFrame:SetScript("OnEvent", function(self, event, ...)
		FLParagonNames.OnEvent(self, event, ...)
	end)
end

FLParagonNames_Handlers = FLParagonNames_Handlers or {}

-- Set(levels): name -> level; 0 removes the suffix.
FLParagonNames_Handlers.Set = function(player, levels)
	if type(levels) ~= "table" then
		return
	end
	for name, level in pairs(levels) do
		if type(name) == "string" then
			level = tonumber(level)
			if level and level > 0 then
				N.levels[name] = level
			else
				N.levels[name] = nil
			end
		end
	end
	N.RefreshAll()
end

if not FLParagonNames_Registered then
	AIO.AddHandlers(HANDLER, FLParagonNames_Handlers)
	FLParagonNames_Registered = true
end

AIO.Handle(HANDLER, "Subscribe")
if IsInGuild() then
	N.Ask("Guild")
end
N.Ask("Friends")
