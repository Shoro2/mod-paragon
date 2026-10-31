--[[
    Paragon System - Name Suffix, server half
    Tells every client the Paragon level that belongs behind a player's name,
    so the client half (Paragon_Names_Client.lua) can show "Retadin (666)" in
    chat and in the UI. The real character names never change.

    The level is account-wide (character_paragon, keyed by accountID), so
    every character of the account shows it (from MIN_CHAR_LEVEL on).
    - Online players: a tick every TICK_MS reads the level of every account in
      the world and sends what changed to every subscribed client. A client
      subscribes when its addon code runs and gets the whole online table.
    - Offline guild members and friends: the client asks after a roster or
      friend list update; the answer comes from the asking character's own
      guild_member / character_social rows, so no client value reaches SQL.

    The engine has no bind parameters: every value concatenated into SQL here
    is a number read from the server's own objects (tonumber-coerced).
    This file is server-only (no AIO.AddAddon).
]]

local AIO = AIO or require("AIO")

local HANDLER = "PARAGON_NAMES"

-- Characters below this level show no suffix. 1 = every character of the
-- account shows the account's level (the operator 2026-10-31: "b", alts below
-- 80 included).
local MIN_CHAR_LEVEL = 1
local TICK_MS = 10000
-- Per character: one Subscribe / Guild / Friends answer per this many seconds.
local ASK_COOLDOWN = 5

-- Global state, so a Lua reload replaces the functions but keeps the tables.
ParagonNames_SV = ParagonNames_SV or {}
local SV = ParagonNames_SV
SV.known = SV.known or {}           -- name -> level last sent to clients
SV.subscribed = SV.subscribed or {} -- guid low -> true
SV.lastAsk = SV.lastAsk or {}       -- "kind:guid" -> os.time()

local function DisplayLevel(charLevel, paragonLevel)
	if (tonumber(charLevel) or 0) < MIN_CHAR_LEVEL then
		return 0
	end
	return tonumber(paragonLevel) or 0
end

local function Cooldown(kind, player)
	local key = kind .. ":" .. player:GetGUIDLow()
	local now = os.time()
	local last = SV.lastAsk[key]
	if last and now - last < ASK_COOLDOWN then
		return true
	end
	SV.lastAsk[key] = now
	return false
end

-- Hidden game masters stay out of the tables every client receives.
local function IsListed(player)
	return not (player:IsGM() and not player:IsGMVisible())
end

--- Read the display level of every listed player in the world.
-- @return table name -> level, table of the players read
local function ReadOnline()
	local players = GetPlayersInWorld() or {}
	local accounts, listed = {}, {}
	for _, p in pairs(players) do
		if IsListed(p) then
			table.insert(listed, p)
			accounts[tonumber(p:GetAccountId())] = true
		end
	end

	local ids = {}
	for id in pairs(accounts) do
		table.insert(ids, id)
	end
	local levels = {}
	if #ids > 0 then
		local q = CharDBQuery("SELECT `accountID`, `level` FROM `character_paragon` "
			.. "WHERE `accountID` IN (" .. table.concat(ids, ",") .. ")")
		if q then
			repeat
				levels[q:GetUInt32(0)] = q:GetInt32(1)
			until not q:NextRow()
		end
	end

	local online = {}
	for _, p in ipairs(listed) do
		online[p:GetName()] = DisplayLevel(p:GetLevel(), levels[tonumber(p:GetAccountId())])
	end
	return online, players
end

local function SendTo(player, tbl)
	if next(tbl) then
		AIO.Handle(player, HANDLER, "Set", tbl)
	end
end

--- Re-read the online levels and send the changes to every subscriber.
-- @return table name -> level of everyone online
local function Refresh()
	local online, players = ReadOnline()
	local changes = {}
	for name, level in pairs(online) do
		if SV.known[name] ~= level then
			SV.known[name] = level
			changes[name] = level
		end
	end
	if next(changes) then
		for _, p in pairs(players) do
			if SV.subscribed[p:GetGUIDLow()] then
				SendTo(p, changes)
			end
		end
	end
	SV.online = online
	return online
end

--- Answer a guild/friends query: name, character level, Paragon level rows.
-- Online names are left out: the tick's values are fresher than the DB's.
local function SendRows(player, query)
	if not query then
		return
	end
	local online = SV.online or {}
	local tbl = {}
	repeat
		local name = query:GetString(0)
		if name and name ~= "" and online[name] == nil then
			local level = DisplayLevel(query:GetUInt8(1), query:GetInt32(2))
			if level > 0 then
				tbl[name] = level
			end
		end
	until not query:NextRow()
	SendTo(player, tbl)
end

local Handlers = {}

--- A client's addon code has run: send it everyone online.
function Handlers.Subscribe(player)
	if Cooldown("sub", player) then
		return
	end
	SV.subscribed[player:GetGUIDLow()] = true
	local online = Refresh()
	local tbl = {}
	for name, level in pairs(online) do
		if level > 0 then
			tbl[name] = level
		end
	end
	SendTo(player, tbl)
end

--- Offline members of the asking character's own guild.
function Handlers.Guild(player)
	local guildId = tonumber(player:GetGuildId()) or 0
	if guildId == 0 or Cooldown("guild", player) then
		return
	end
	SendRows(player, CharDBQuery(
		"SELECT c.`name`, c.`level`, IFNULL(p.`level`, 0) FROM `guild_member` gm "
		.. "JOIN `characters` c ON c.`guid` = gm.`guid` "
		.. "LEFT JOIN `character_paragon` p ON p.`accountID` = c.`account` "
		.. "WHERE gm.`guildid` = " .. guildId))
end

--- Offline characters on the asking character's own friend list.
function Handlers.Friends(player)
	if Cooldown("friends", player) then
		return
	end
	local guid = tonumber(player:GetGUIDLow())
	SendRows(player, CharDBQuery(
		"SELECT c.`name`, c.`level`, IFNULL(p.`level`, 0) FROM `character_social` s "
		.. "JOIN `characters` c ON c.`guid` = s.`friend` "
		.. "LEFT JOIN `character_paragon` p ON p.`accountID` = c.`account` "
		.. "WHERE s.`guid` = " .. guid .. " AND (s.`flags` & 1) <> 0"))
end

-- Replace the handlers in place: AIO keeps the table it was given.
SV.handlers = SV.handlers or {}
for k, v in pairs(Handlers) do
	SV.handlers[k] = v
end
if not SV.registered then
	AIO.AddHandlers(HANDLER, SV.handlers)
	SV.registered = true
end

local function OnLogout(_, player)
	local guid = player:GetGUIDLow()
	SV.subscribed[guid] = nil
	SV.lastAsk["sub:" .. guid] = nil
	SV.lastAsk["guild:" .. guid] = nil
	SV.lastAsk["friends:" .. guid] = nil
end

RegisterPlayerEvent(4, OnLogout) -- PLAYER_EVENT_ON_LOGOUT
CreateLuaEvent(function() Refresh() end, TICK_MS, 0)

-- After a Lua reload the clients still run their half but this state is new:
-- whoever is in the world keeps receiving. (At server start nobody is.)
for _, p in pairs(GetPlayersInWorld() or {}) do
	SV.subscribed[p:GetGUIDLow()] = true
end
