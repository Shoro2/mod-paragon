--[[
    Paragon System - Client UI
    Complete UI for stat allocation, sent to WoW client via AIO.
]]

local AIO = AIO or require("AIO")

-- Register as AIO addon; server-side execution stops here.
if AIO.AddAddon() then
	return
end

---------------------------------------------------------------------------
-- Handler table
---------------------------------------------------------------------------
local Client = AIO.AddHandlers("PARAGON_CLIENT", {})

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local categories = {}       -- received from server
local stats = {}            -- received from server
local allocations = {}      -- stat ID -> current points
local availablePoints = 0
local selectedCategoryId = 1
local initialized = false

-- Lookup: categoryId -> list of stats
local statsByCategory = {}

---------------------------------------------------------------------------
-- Style constants: frames, buttons and highlights come from FLUI
-- (fl-lua-scripts AIO_UI/) in the player's theme; these are text colors.
---------------------------------------------------------------------------
local FLUI = assert(FLUI, "Paragon needs AIO_UI/FLUI_Client.lua loaded first")

local COLORS = {
	gold       = { 1.0, 0.82, 0.0 },
	white      = { 1.0, 1.0, 1.0 },
	gray       = { 0.5, 0.5, 0.5 },
	green      = { 0.1, 0.8, 0.1 },
}

local FRAME_WIDTH  = 620
local FRAME_HEIGHT = 444
local TOP          = FLUI.HEADER + 4 -- the tabs and the stat rows
local TAB_WIDTH    = 150
local TAB_HEIGHT   = 36
local ROW_HEIGHT   = 48
local ICON_SIZE    = 32
local BTN_SIZE     = 24

---------------------------------------------------------------------------
-- Frame references
---------------------------------------------------------------------------
local mainFrame
local tabButtons = {}
local statRows = {}
local pointsText
local contentPanel

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function SetColor(fontString, colorKey)
	local c = COLORS[colorKey]
	fontString:SetTextColor(c[1], c[2], c[3])
end

local function CreateIcon(parent, size, texturePath)
	local icon = parent:CreateTexture(nil, "ARTWORK")
	icon:SetSize(size, size)
	icon:SetTexture(texturePath)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	return icon
end

---------------------------------------------------------------------------
-- Main Frame
---------------------------------------------------------------------------
local function CreateMainFrame()
	-- ESC closes; no saved position (as before)
	mainFrame = FLUI.Window("ParagonFrame", {
		width = FRAME_WIDTH, height = FRAME_HEIGHT,
		point = { "CENTER", UIParent, "CENTER", 0, 40 },
		title = "Paragon System", icon = "Interface/Icons/Achievement_Level_80",
		savePosition = false,
	})

	-- Divider line between tabs and content
	local divider = FLUI.Line(mainFrame)
	divider:SetSize(1, FRAME_HEIGHT - TOP - 40)
	divider:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", TAB_WIDTH + 14, -TOP)

	-- Content panel (right side)
	contentPanel = CreateFrame("Frame", nil, mainFrame)
	contentPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", TAB_WIDTH + 20, -TOP)
	contentPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 40)

	-- Bottom bar: available points
	pointsText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	pointsText:SetPoint("BOTTOM", mainFrame, "BOTTOM", 0, 14)
	SetColor(pointsText, "gold")
	pointsText:SetText("Available Points: 0")
end

---------------------------------------------------------------------------
-- Category Tabs (left sidebar)
---------------------------------------------------------------------------
local function SelectCategory(catId)
	selectedCategoryId = catId
	RefreshTabs()
	RefreshStats()
end

local function CreateCategoryTab(index, cat)
	local btn = CreateFrame("Button", nil, mainFrame)
	btn:SetSize(TAB_WIDTH, TAB_HEIGHT)
	btn:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -TOP - (index - 1) * (TAB_HEIGHT + 4))

	-- Background, the chosen tab's mark and the mouse-over glow
	FLUI.Skin(btn, "panel")
	btn.sel = FLUI.Selection(btn)
	FLUI.Hover(btn)

	-- Icon
	btn.icon = CreateIcon(btn, 20, cat.icon)
	btn.icon:SetPoint("LEFT", btn, "LEFT", 8, 0)

	-- Text
	btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	btn.text:SetPoint("LEFT", btn.icon, "RIGHT", 8, 0)
	btn.text:SetText(cat.name)
	btn.text:SetJustifyH("LEFT")
	SetColor(btn.text, "white")

	btn.categoryId = cat.id
	btn:SetScript("OnClick", function()
		SelectCategory(cat.id)
	end)

	tabButtons[index] = btn
end

function RefreshTabs()
	for _, btn in ipairs(tabButtons) do
		if btn.categoryId == selectedCategoryId then
			btn.sel:Show()
			SetColor(btn.text, "gold")
		else
			btn.sel:Hide()
			SetColor(btn.text, "white")
		end
	end
end

---------------------------------------------------------------------------
-- Stat Rows (right side content)
---------------------------------------------------------------------------
local MAX_VISIBLE_ROWS = 8

local function CreateStatRow(index)
	local row = CreateFrame("Frame", nil, contentPanel)
	row:SetSize(contentPanel:GetWidth() or (FRAME_WIDTH - TAB_WIDTH - 30), ROW_HEIGHT)
	row:SetPoint("TOPLEFT", contentPanel, "TOPLEFT", 0, -(index - 1) * (ROW_HEIGHT + 4))

	-- Row backdrop
	FLUI.Skin(row, "panel")

	-- Icon
	row.icon = CreateIcon(row, ICON_SIZE, "Interface/Icons/INV_Misc_QuestionMark")
	row.icon:SetPoint("LEFT", row, "LEFT", 8, 0)

	-- Stat name
	row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.nameText:SetPoint("LEFT", row.icon, "RIGHT", 10, 6)
	row.nameText:SetJustifyH("LEFT")
	SetColor(row.nameText, "white")

	-- Tooltip text
	row.tooltipText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	row.tooltipText:SetPoint("LEFT", row.icon, "RIGHT", 10, -8)
	row.tooltipText:SetPoint("RIGHT", row, "RIGHT", -112, 0) -- clear of the points and the buttons
	row.tooltipText:SetJustifyH("LEFT")
	row.tooltipText:SetWordWrap(false)
	SetColor(row.tooltipText, "gray")

	-- Points display: "X / MAX"
	row.pointsText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.pointsText:SetPoint("RIGHT", row, "RIGHT", -70, 0)
	row.pointsText:SetJustifyH("RIGHT")
	SetColor(row.pointsText, "gold")

	-- Minus and plus buttons (disabled at 0 and at the maximum)
	row.minusBtn = FLUI.Button(row, "-", BTN_SIZE, BTN_SIZE)
	row.minusBtn:SetPoint("RIGHT", row, "RIGHT", -38, 0)

	row.plusBtn = FLUI.Button(row, "+", BTN_SIZE, BTN_SIZE)
	row.plusBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0)

	-- Store stat ID on the row
	row.statId = nil

	-- Click handlers (Shift+Click = 10 points at once)
	row.plusBtn:SetScript("OnClick", function()
		if row.statId then
			local amount = IsShiftKeyDown() and 10 or 1
			AIO.Handle("PARAGON_SERVER", "AllocatePoint", row.statId, amount)
		end
	end)

	row.minusBtn:SetScript("OnClick", function()
		if row.statId then
			local amount = IsShiftKeyDown() and 10 or 1
			AIO.Handle("PARAGON_SERVER", "DeallocatePoint", row.statId, amount)
		end
	end)

	row:Hide()
	statRows[index] = row
end

function RefreshStats()
	local catStats = statsByCategory[selectedCategoryId] or {}

	for i = 1, MAX_VISIBLE_ROWS do
		local row = statRows[i]
		if not row then break end

		local stat = catStats[i]
		if stat then
			row.statId = stat.id
			row.icon:SetTexture(stat.icon)
			row.nameText:SetText(stat.name)
			row.tooltipText:SetText(stat.tooltip)

			local current = allocations[stat.id] or 0
			local max = stat.maxPoints
			row.pointsText:SetText(current .. " / " .. max)

			-- Color the points text based on allocation
			if current >= max then
				SetColor(row.pointsText, "gold")
			elseif current > 0 then
				SetColor(row.pointsText, "green")
			else
				SetColor(row.pointsText, "gray")
			end

			-- Disable buttons at boundaries
			if current >= max then row.plusBtn:Disable() else row.plusBtn:Enable() end
			if current <= 0 then row.minusBtn:Disable() else row.minusBtn:Enable() end

			row:Show()
		else
			row:Hide()
		end
	end

	-- Update points display
	pointsText:SetText("Available Points: " .. availablePoints)
end

---------------------------------------------------------------------------
-- Build UI once categories/stats are known
---------------------------------------------------------------------------
local function BuildUI()
	if initialized then return end
	initialized = true

	CreateMainFrame()

	-- Create category tabs
	for i, cat in ipairs(categories) do
		CreateCategoryTab(i, cat)
	end

	-- Create stat rows (pool)
	for i = 1, MAX_VISIBLE_ROWS do
		CreateStatRow(i)
	end

	-- Select first category
	if #categories > 0 then
		selectedCategoryId = categories[1].id
	end

	RefreshTabs()
	RefreshStats()
end

---------------------------------------------------------------------------
-- AIO Client Handlers
---------------------------------------------------------------------------

--- Receive full data from server (on first open).
function Client.ReceiveData(player, cats, sts, allocs, points)
	categories = cats
	stats = sts
	allocations = allocs
	availablePoints = points

	-- Build lookup
	statsByCategory = {}
	for _, stat in ipairs(stats) do
		if not statsByCategory[stat.categoryId] then
			statsByCategory[stat.categoryId] = {}
		end
		table.insert(statsByCategory[stat.categoryId], stat)
	end

	BuildUI()
	RefreshTabs()
	RefreshStats()
	mainFrame:Show()
end

--- Receive updated points after allocate/deallocate.
function Client.UpdatePoints(player, allocs, points)
	allocations = allocs
	availablePoints = points
	RefreshStats()
end

--- Play a sound effect (e.g., "not enough points").
function Client.PlaySound(player, soundId)
	PlaySoundFile(soundId)
end

---------------------------------------------------------------------------
-- Game Menu Integration
---------------------------------------------------------------------------
local gameMenuModified = false
local function AddParagonToGameMenu()
	if gameMenuModified then return end
	local frame = GameMenuFrame
	if not frame then return end

	gameMenuModified = true

	-- Resize frame and reposition options button to make room
	local optionsBtn = GameMenuButtonOptions
	if optionsBtn then
		frame:SetSize(195, 270)
		optionsBtn:SetPoint("CENTER", frame, "TOP", 0, -70)
	end

	local paragonButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	-- Anchored to the menu's TOP like the Options button: another addon that
	-- grows the menu (the command hub) must not move it over Options.
	paragonButton:SetPoint("CENTER", frame, "TOP", 0, -40)
	paragonButton:SetSize(144, 21)

	paragonButton.Text = paragonButton:CreateFontString()
	paragonButton.Text:SetFont("Fonts\\FRIZQT__.TTF", 13, "OUTLINE")
	paragonButton.Text:SetShadowOffset(1, -1)
	paragonButton.Text:SetPoint("CENTER", paragonButton, "CENTER", 0, 1)
	paragonButton.Text:SetText("|cffdbe005Paragon")

	paragonButton:SetScript("OnClick", function()
		HideUIPanel(frame)
		AIO.Handle("PARAGON_SERVER", "RequestData")
	end)
end

-- AIO addon code executes after PLAYER_LOGIN has already fired,
-- so call directly instead of waiting for an event.
AddParagonToGameMenu()

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
SLASH_PARAGON1 = "/paragon"
SlashCmdList["PARAGON"] = function()
	AIO.Handle("PARAGON_SERVER", "RequestData")
end
