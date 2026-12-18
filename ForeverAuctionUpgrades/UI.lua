local _, NS = ...

local UI = {}
NS.UI = UI

local PANEL_WIDTH = 560
local PANEL_HEIGHT = 540
local ROW_HEIGHT = 24
local ROW_WIDTH = 516
local POPUP_BUY_KEY = "FOREVER_AUCTION_UPGRADES_CONFIRM_BUY"

local LOOKAHEAD_STEPS = { 0, 3, 5, 10 }

local QUALITY_OPTIONS = {
    { value = 2, label = "Uncommon+", hex = "ff1eff00" },
    { value = 3, label = "Rare+", hex = "ff0070dd" },
    { value = 4, label = "Epic+", hex = "ffa335ee" },
}

local SORT_OPTIONS = {
    { mode = "PRICE", label = "Cheapest", width = 86 },
    { mode = "VALUE", label = "Best Value", width = 92 },
    { mode = "GAIN", label = "Biggest Gain", width = 98 },
}

local SCAN_MODE_OPTIONS = {
    {
        value = "BALANCED",
        shortLabel = "Balanced",
        label = "Balanced (Fast estimates + uncached suffixes)",
    },
    {
        value = "FAST",
        shortLabel = "Fast",
        label = "Fast (Browse + cached suffixes only, ~1-2s)",
    },
    {
        value = "EXACT",
        shortLabel = "Exact",
        label = "Exact (Full Stage 2 exact buyouts for all items)",
    },
}

local DEPTH_OPTIONS = {
    { value = 0, shortLabel = "All", label = "All (Uncapped)" },
    { value = 200, shortLabel = "200", label = "200 items max" },
    { value = 80, shortLabel = "80", label = "80 items max (Quick)" },
}

local FALLBACK_QUALITY_HEX = {
    [0] = "ff9d9d9d",
    [1] = "ffffffff",
    [2] = "ff1eff00",
    [3] = "ff0070dd",
    [4] = "ffa335ee",
    [5] = "ffff8000",
}

local BACKDROP_MAIN = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local BACKDROP_BOX = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 10,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
}

-- ============================================================================
-- Small Defensive Helpers (WoW 16001 + headless mock compatibility)
-- ============================================================================

local function SafeCall(obj, method, ...)
    if obj and type(obj[method]) == "function" then
        return obj[method](obj, ...)
    end
    return nil
end

local function SetBackdropSafe(frame, backdrop, bgR, bgG, bgB, bgA, bdR, bdG, bdB, bdA)
    if not frame then
        return
    end
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop(backdrop)
    end
    if type(frame.SetBackdropColor) == "function" then
        frame:SetBackdropColor(bgR, bgG, bgB, bgA)
    end
    if type(frame.SetBackdropBorderColor) == "function" then
        frame:SetBackdropBorderColor(bdR, bdG, bdB, bdA)
    end
end

local function SetEnabledSafe(widget, enabled)
    if not widget then
        return
    end
    local flag = enabled and true or false
    if type(widget.SetEnabled) == "function" then
        widget:SetEnabled(flag)
    elseif flag and type(widget.Enable) == "function" then
        widget:Enable()
    elseif (not flag) and type(widget.Disable) == "function" then
        widget:Disable()
    end
    if type(widget.SetAlpha) == "function" then
        widget:SetAlpha(flag and 1.0 or 0.5)
    end
end

local function GetOption(key)
    if NS.GetOption then
        return NS.GetOption(key)
    end
    if NS.DEFAULTS then
        return NS.DEFAULTS[key]
    end
    return nil
end

local function SetOption(key, value)
    if NS.SetOption then
        NS.SetOption(key, value)
    end
end

local function GetQualityHex(quality)
    local q = tonumber(quality) or 1
    if GetItemQualityColor then
        local _, _, _, hex = GetItemQualityColor(q)
        if hex and hex ~= "" then
            if string.sub(hex, 1, 2) == "|c" then
                return string.sub(hex, 3)
            end
            return hex
        end
    end
    if ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q] and ITEM_QUALITY_COLORS[q].hex then
        local hex = ITEM_QUALITY_COLORS[q].hex
        if string.sub(hex, 1, 2) == "|c" then
            return string.sub(hex, 3)
        end
        return hex
    end
    return FALLBACK_QUALITY_HEX[q] or "ffffffff"
end

local function ColorizeQuality(text, quality)
    return "|c" .. GetQualityHex(quality) .. tostring(text or "Unknown Item") .. "|r"
end

local function GetClassHex(classFile)
    if classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile] then
        local c = RAID_CLASS_COLORS[classFile]
        if c.colorStr then
            return c.colorStr
        end
        if c.r and c.g and c.b then
            return string.format("ff%02x%02x%02x", math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255))
        end
    end
    return "ffffffff"
end

local function FormatCopper(copper)
    if NS.Eval and NS.Eval.FormatCopper then
        return NS.Eval:FormatCopper(copper)
    end
    local val = math.floor(tonumber(copper) or 0)
    local gold = math.floor(val / 10000)
    local silver = math.floor((val % 10000) / 100)
    local cop = val % 100
    if gold > 0 then
        return string.format("%dg %ds", gold, silver)
    elseif silver > 0 then
        return string.format("%ds %dc", silver, cop)
    end
    return string.format("%dc", cop)
end

local function FormatCostPerGain(cpg)
    if NS.Eval and NS.Eval.FormatCostPerGain then
        return NS.Eval:FormatCostPerGain(cpg)
    end
    if not cpg or cpg <= 0 then
        return "-"
    end
    return FormatCopper(cpg)
end

local function ItemKeysMatch(a, b)
    if not a or not b then
        return false
    end
    if a == b then
        return true
    end
    return a.itemID == b.itemID
        and (a.itemSuffix or 0) == (b.itemSuffix or 0)
        and (a.itemLevel or 0) == (b.itemLevel or 0)
end

local function ComputeAutoLevelRange(playerLevel)
    local lvl = tonumber(playerLevel) or 60
    local offset = tonumber(GetOption("minLevelOffset")) or 10
    local lookAhead = tonumber(GetOption("lookAheadLevels")) or 0
    local minLvl = math.max(1, lvl - offset)
    local maxLvl = lvl + lookAhead
    if lvl <= 60 and maxLvl > 60 then
        maxLvl = 60
    end
    if maxLvl < minLvl then
        maxLvl = minLvl
    end
    return minLvl, maxLvl
end

local function IsAuctionHouseOpen()
    if UI.isAuctionHouseOpen then
        return true
    end
    if AuctionHouseFrame and type(AuctionHouseFrame.IsShown) == "function" then
        return AuctionHouseFrame:IsShown() and true or false
    end
    return false
end

local function CreateLabel(parent, fontObject, text, justify)
    if not parent or type(parent.CreateFontString) ~= "function" then
        return nil
    end
    local fs = parent:CreateFontString(nil, "OVERLAY", fontObject or "GameFontHighlightSmall")
    if text then
        SafeCall(fs, "SetText", text)
    end
    if justify then
        SafeCall(fs, "SetJustifyH", justify)
    end
    return fs
end

local function CreateNumericEditBox(parent, width, height, maxLetters)
    local eb = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    SafeCall(eb, "SetSize", width, height)
    SafeCall(eb, "SetAutoFocus", false)
    SafeCall(eb, "SetFontObject", "ChatFontNormal")
    SafeCall(eb, "SetMaxLetters", maxLetters or 8)
    SafeCall(eb, "SetJustifyH", "CENTER")
    SafeCall(eb, "SetTextInsets", 4, 4, 0, 0)
    SetBackdropSafe(eb, BACKDROP_BOX, 0.06, 0.06, 0.08, 0.95, 0.35, 0.35, 0.42, 0.9)
    SafeCall(eb, "SetScript", "OnEscapePressed", function(self)
        SafeCall(self, "ClearFocus")
    end)
    return eb
end

local function CreateCheckOption(parent, labelText, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    SafeCall(cb, "SetSize", 22, 22)
    local label = CreateLabel(parent, "GameFontHighlightSmall", labelText, "LEFT")
    SafeCall(label, "SetPoint", "LEFT", cb, "RIGHT", 2, 0)
    cb.label = label
    SafeCall(cb, "SetScript", "OnClick", function(self)
        local checked = SafeCall(self, "GetChecked") and true or false
        if onClick then
            onClick(checked)
        end
    end)
    return cb
end

local function CreateSmallButton(parent, width, height, text, onClick)
    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    SafeCall(btn, "SetSize", width, height)
    SafeCall(btn, "SetText", text or "")
    SafeCall(btn, "RegisterForClicks", "LeftButtonUp", "RightButtonUp")
    local fs = SafeCall(btn, "GetFontString")
    if fs then
        SafeCall(fs, "SetFontObject", "GameFontNormalSmall")
    end
    if onClick then
        SafeCall(btn, "SetScript", "OnClick", onClick)
    end
    return btn
end

local function CreateDropdownButton(parent, width, height, text, onClick)
    local btn = CreateSmallButton(parent, width, height, text, onClick)
    if type(btn.CreateTexture) == "function" then
        local arrow = btn:CreateTexture(nil, "OVERLAY")
        SafeCall(arrow, "SetSize", 14, 14)
        SafeCall(arrow, "SetPoint", "RIGHT", btn, "RIGHT", -4, 0)
        SafeCall(arrow, "SetTexture", "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
        btn.arrowTex = arrow
    end
    local fs = SafeCall(btn, "GetFontString")
    if fs then
        SafeCall(fs, "ClearAllPoints")
        SafeCall(fs, "SetPoint", "LEFT", btn, "LEFT", 8, 0)
        SafeCall(fs, "SetPoint", "RIGHT", btn, "RIGHT", -20, 0)
        SafeCall(fs, "SetJustifyH", "LEFT")
        SafeCall(fs, "SetWordWrap", false)
    end
    return btn
end

-- ============================================================================
-- StaticPopup Safe Purchase Confirmation
-- ============================================================================

local function RegisterBuyPopup()
    if not StaticPopupDialogs then
        return
    end
    StaticPopupDialogs[POPUP_BUY_KEY] = {
        text = "Buy %s for %s?",
        button1 = ACCEPT or "Buy",
        button2 = CANCEL or "Cancel",
        timeout = 0,
        whileDead = false,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept = function(self, data)
            local info = data or (self and self.data)
            if not info or not info.auctionID or not info.buyoutCopper then
                return
            end
            if not IsAuctionHouseOpen() then
                UI:SetStatus("Auction House is closed; purchase cancelled.")
                return
            end
            if C_AuctionHouse and type(C_AuctionHouse.PlaceBid) == "function" then
                C_AuctionHouse.PlaceBid(info.auctionID, info.buyoutCopper)
                UI:SetStatus("Purchase submitted for " .. tostring(info.name or "item") .. ".")
            else
                UI:SetStatus("Auction House API unavailable.")
            end
        end,
    }
end

-- ============================================================================
-- Internal State Initialization
-- ============================================================================

UI.initialized = false
UI.isAuctionHouseOpen = false
UI.rawListings = {}
UI.results = {}
UI.lastStats = nil
UI.anyLoading = false
UI.pendingItemRefresh = false
UI.selectedRow = nil
UI.rowPool = {}
UI.activeRowCount = 0
UI.fetchingDetails = false
UI.dropdownMenu = nil
UI.dropdownCatcher = nil
UI.dropdownButtonPool = {}
UI.dropdownActiveCount = 0
UI.dropdownAnchor = nil
UI.dropdownColumns = 1
UI.dropdownRows = 0
UI.scanSessionId = 0
UI.hasDeliveredFirstPartial = false
UI.pendingPartialRefresh = false
UI.lastScanProgressText = nil
UI.reopenButton = nil
UI.shownCloseTip = false

-- ============================================================================
-- Docking, Header, Banner, Controls Sync
-- ============================================================================

function UI:UpdateDocking()
    if not self.panel then
        return
    end
    SafeCall(self.panel, "ClearAllPoints")
    local ahOpen = IsAuctionHouseOpen()
    if ahOpen and AuctionHouseFrame then
        SafeCall(self.panel, "SetPoint", "TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 6, 0)
        local ahHeight = SafeCall(AuctionHouseFrame, "GetHeight")
        if type(ahHeight) == "number" and ahHeight >= 460 and ahHeight <= 680 then
            SafeCall(self.panel, "SetHeight", ahHeight)
        else
            SafeCall(self.panel, "SetHeight", PANEL_HEIGHT)
        end
        self.isDocked = true
    else
        SafeCall(self.panel, "SetPoint", "CENTER", UIParent, "CENTER", 0, 0)
        SafeCall(self.panel, "SetHeight", PANEL_HEIGHT)
        self.isDocked = false
    end
end

function UI:UpdateReopenButton()
    if not self.reopenButton then
        return
    end
    local ahOpen = IsAuctionHouseOpen()
    local panelShown = (self.panel and SafeCall(self.panel, "IsShown")) and true or false
    if ahOpen and not panelShown then
        SafeCall(self.reopenButton, "ClearAllPoints")
        if AuctionHouseFrame then
            SafeCall(self.reopenButton, "SetPoint", "TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 4, -36)
        else
            SafeCall(self.reopenButton, "SetPoint", "CENTER", UIParent, "CENTER", 0, 0)
        end
        SafeCall(self.reopenButton, "Show")
    else
        SafeCall(self.reopenButton, "Hide")
    end
end

function UI:SetStatus(text)
    self.statusMessage = text or ""
    if self.statusText then
        SafeCall(self.statusText, "SetText", self.statusMessage)
    end
end

function UI:GetFLBAndProfile()
    local flb, reason = nil, nil
    if NS.Char and NS.Char.GetFLB then
        flb, reason = NS.Char:GetFLB()
    end
    local profile = nil
    if NS.Char and NS.Char.GetPlayerProfile then
        profile = NS.Char:GetPlayerProfile()
    end
    return flb, reason, profile
end

function UI:UpdateHeaderAndBanner()
    if not self.panel then
        return
    end
    local flb, reason, profile = self:GetFLBAndProfile()
    local classFile = (profile and profile.classFile) or "UNKNOWN"
    local level = (profile and profile.level) or (UnitLevel and UnitLevel("player")) or 1
    local spec = profile and profile.spec
    local setup = profile and profile.setup
    local classColored = "|c" .. GetClassHex(classFile) .. tostring(classFile) .. "|r"

    local summary
    if flb then
        local specText = spec or "Unknown Spec"
        if setup and setup ~= "" then
            specText = specText .. " (" .. setup .. ")"
        end
        summary = string.format("%s Lv %d  |  FLB: %s", classColored, level, specText)
    else
        summary = string.format("%s Lv %d  |  |cffffd100ForeverLevelingBiS unavailable|r", classColored, level)
    end
    if self.summaryText then
        SafeCall(self.summaryText, "SetText", summary)
    end

    if self.banner then
        if not flb then
            local msg = "ForeverLevelingBiS (v4+ API) must be installed and enabled to score upgrades."
            if reason and reason ~= "" then
                msg = msg .. " (" .. tostring(reason) .. ")"
            end
            if self.bannerText then
                SafeCall(self.bannerText, "SetText", msg)
            end
            SafeCall(self.banner, "Show")
            if self.controlsFrame then
                SafeCall(self.controlsFrame, "ClearAllPoints")
                SafeCall(self.controlsFrame, "SetPoint", "TOPLEFT", self.banner, "BOTTOMLEFT", 0, -4)
                SafeCall(self.controlsFrame, "SetPoint", "TOPRIGHT", self.banner, "BOTTOMRIGHT", 0, -4)
            end
        else
            SafeCall(self.banner, "Hide")
            if self.controlsFrame then
                SafeCall(self.controlsFrame, "ClearAllPoints")
                SafeCall(self.controlsFrame, "SetPoint", "TOPLEFT", self.panel, "TOPLEFT", 10, -48)
                SafeCall(self.controlsFrame, "SetPoint", "TOPRIGHT", self.panel, "TOPRIGHT", -10, -48)
            end
        end
    end
end

function UI:UpdateSpecButton(profile)
    if not self.specButton then
        return
    end
    local lines = profile and profile.specLines
    local specIdx = tonumber(GetOption("specLine")) or 1
    if lines and #lines > 0 then
        if specIdx < 1 or specIdx > #lines then
            specIdx = 1
            SetOption("specLine", 1)
        end
        local line = lines[specIdx]
        local label = (line and (line.label or line.spec)) or ("Spec " .. specIdx)
        if line and line.setup and line.setup ~= "" and not string.find(label, line.setup, 1, true) then
            label = label .. " (" .. line.setup .. ")"
        end
        local tag = (specIdx == 1) and "Main: " or ("Off " .. (specIdx - 1) .. ": ")
        SafeCall(self.specButton, "SetText", tag .. label)
        SetEnabledSafe(self.specButton, #lines > 1)
        if self.specButton.arrowTex then
            SafeCall(self.specButton.arrowTex, "SetAlpha", (#lines > 1) and 1.0 or 0.4)
        end
    else
        SafeCall(self.specButton, "SetText", "Spec: Default")
        SetEnabledSafe(self.specButton, false)
        if self.specButton.arrowTex then
            SafeCall(self.specButton.arrowTex, "SetAlpha", 0.4)
        end
    end
end

function UI:UpdateSlotButton()
    if not self.slotButton then
        return
    end
    local currentKey = GetOption("slotFilter") or "ALL"
    local options = (NS.Char and NS.Char.GetSlotFilterOptions and NS.Char:GetSlotFilterOptions())
        or { { key = "ALL", label = "All Slots" } }
    local label = "All Slots"
    for _, opt in ipairs(options) do
        if opt.key == currentKey then
            label = opt.label
            break
        end
    end
    SafeCall(self.slotButton, "SetText", "Slot: " .. label)
end

function UI:UpdateQualityButton()
    if not self.qualityButton then
        return
    end
    local current = tonumber(GetOption("minQuality")) or 2
    local chosen = QUALITY_OPTIONS[1]
    for _, opt in ipairs(QUALITY_OPTIONS) do
        if opt.value == current then
            chosen = opt
            break
        end
    end
    SafeCall(self.qualityButton, "SetText", "Min: |c" .. chosen.hex .. chosen.label .. "|r")
end

function UI:UpdateLookAheadButton()
    if not self.lookAheadButton then
        return
    end
    local val = tonumber(GetOption("lookAheadLevels")) or 0
    SafeCall(self.lookAheadButton, "SetText", string.format("Ahead: +%d lvls", val))
end

function UI:GetNormalizedScanMode()
    local raw = GetOption("scanMode")
    if type(raw) == "string" and raw ~= "" then
        local upper = string.upper(raw)
        if upper == "FAST" or upper == "EXACT" or upper == "BALANCED" then
            return upper
        end
    end
    if GetOption("exactBuyoutsOnly") == true then
        return "EXACT"
    end
    if GetOption("fastScan") == true then
        return "FAST"
    end
    return "BALANCED"
end

function UI:UpdateScanModeButton()
    if not self.scanModeButton then
        return
    end
    local mode = self:GetNormalizedScanMode()
    local chosen = SCAN_MODE_OPTIONS[1]
    for _, opt in ipairs(SCAN_MODE_OPTIONS) do
        if opt.value == mode then
            chosen = opt
            break
        end
    end
    SafeCall(self.scanModeButton, "SetText", "Mode: " .. chosen.shortLabel)
end

function UI:UpdateDepthButton()
    if not self.depthButton then
        return
    end
    local limit = tonumber(GetOption("detailLimit")) or 0
    local label = (limit <= 0) and "All" or tostring(limit)
    for _, opt in ipairs(DEPTH_OPTIONS) do
        if opt.value == limit then
            label = opt.shortLabel
            break
        end
    end
    SafeCall(self.depthButton, "SetText", "Depth: " .. label)
    local isFast = (self:GetNormalizedScanMode() == "FAST")
    SetEnabledSafe(self.depthButton, not isFast)
    if self.depthButton.arrowTex then
        SafeCall(self.depthButton.arrowTex, "SetAlpha", isFast and 0.4 or 1.0)
    end
end

function UI:UpdateSortButtons()
    if not self.sortButtons then
        return
    end
    local activeMode = GetOption("sortMode") or "PRICE"
    for _, info in ipairs(self.sortButtons) do
        local isActive = (info.mode == activeMode)
        if isActive then
            SafeCall(info.button, "SetText", "|cffffd100" .. info.label .. "|r")
            SetBackdropSafe(info.highlight, BACKDROP_BOX, 0.25, 0.20, 0.05, 0.55, 0.95, 0.78, 0.15, 0.95)
            SafeCall(info.highlight, "Show")
        else
            SafeCall(info.button, "SetText", info.label)
            SafeCall(info.highlight, "Hide")
        end
    end
end

function UI:UpdateLevelInputs(profile)
    local autoLevel = GetOption("autoLevel") ~= false
    if self.autoLevelCheck then
        SafeCall(self.autoLevelCheck, "SetChecked", autoLevel)
    end

    local minLvl, maxLvl
    if autoLevel then
        local playerLevel = (profile and profile.level) or (UnitLevel and UnitLevel("player")) or 60
        minLvl, maxLvl = ComputeAutoLevelRange(playerLevel)
    else
        minLvl = tonumber(GetOption("manualMinLevel")) or 1
        maxLvl = tonumber(GetOption("manualMaxLevel")) or 60
    end

    if self.minLevelEdit then
        SafeCall(self.minLevelEdit, "SetText", tostring(minLvl))
        SetEnabledSafe(self.minLevelEdit, not autoLevel)
    end
    if self.maxLevelEdit then
        SafeCall(self.maxLevelEdit, "SetText", tostring(maxLvl))
        SetEnabledSafe(self.maxLevelEdit, not autoLevel)
    end
end

function UI:UpdateActionButtons()
    local ahOpen = IsAuctionHouseOpen()
    local scanning = (NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning()) and true or false
    local flb = select(1, self:GetFLBAndProfile())
    local canScan = ahOpen and (not scanning) and (flb ~= nil)

    SetEnabledSafe(self.scanButton, canScan)
    SetEnabledSafe(self.wishListButton, canScan)

    if self.cancelButton then
        if scanning then
            SafeCall(self.cancelButton, "Show")
            SetEnabledSafe(self.cancelButton, true)
        else
            SafeCall(self.cancelButton, "Hide")
        end
    end

    if not ahOpen and not scanning then
        self:SetStatus("Open the Auction House to scan")
    elseif (not flb) and not scanning then
        self:SetStatus("Install & enable ForeverLevelingBiS (v4+) to scan upgrades.")
    end

    self:UpdateFooter()
end

function UI:SyncControlsFromOptions()
    local _, _, profile = self:GetFLBAndProfile()
    self:UpdateHeaderAndBanner()
    self:UpdateSpecButton(profile)

    if self.maxGoldEdit then
        SafeCall(self.maxGoldEdit, "SetText", tostring(tonumber(GetOption("maxGold")) or 0))
    end
    if self.minGainEdit then
        SafeCall(self.minGainEdit, "SetText", tostring(tonumber(GetOption("minGain")) or 0.05))
    end
    if self.dedupeCheck then
        SafeCall(self.dedupeCheck, "SetChecked", GetOption("dedupeByItem") ~= false)
    end

    self:UpdateLevelInputs(profile)
    self:UpdateLookAheadButton()
    self:UpdateQualityButton()
    self:UpdateSlotButton()
    self:UpdateScanModeButton()
    self:UpdateDepthButton()
    self:UpdateSortButtons()
    self:UpdateActionButtons()
end

-- ============================================================================
-- Reusable Clickable Dropdown List Popup
-- ============================================================================

function UI:EnsureDropdownMenu()
    if self.dropdownMenu or type(CreateFrame) ~= "function" then
        return
    end

    local catcher = CreateFrame("Button", nil, UIParent)
    SafeCall(catcher, "SetAllPoints", UIParent)
    SafeCall(catcher, "SetFrameStrata", "DIALOG")
    SafeCall(catcher, "EnableMouse", true)
    SafeCall(catcher, "EnableKeyboard", true)
    SafeCall(catcher, "SetScript", "OnClick", function()
        UI:CloseDropdownMenu()
    end)
    SafeCall(catcher, "SetScript", "OnKeyDown", function(self, key)
        local inCombat = InCombatLockdown and InCombatLockdown()
        if key == "ESCAPE" then
            if not inCombat then
                SafeCall(self, "SetPropagateKeyboardInput", false)
            end
            UI:CloseDropdownMenu()
        else
            if not inCombat then
                SafeCall(self, "SetPropagateKeyboardInput", true)
            end
        end
    end)
    SafeCall(catcher, "Hide")
    self.dropdownCatcher = catcher

    local menu = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    SafeCall(menu, "SetFrameStrata", "TOOLTIP")
    SafeCall(menu, "SetFrameLevel", 100)
    SafeCall(menu, "SetClampedToScreen", true)
    SafeCall(menu, "EnableMouse", true)
    SetBackdropSafe(menu, BACKDROP_MAIN, 0.06, 0.06, 0.09, 0.97, 0.55, 0.50, 0.35, 1.0)
    SafeCall(menu, "Hide")
    self.dropdownMenu = menu
    self.dropdownButtonPool = {}
end

function UI:AcquireDropdownButton(index)
    local btn = self.dropdownButtonPool[index]
    if btn then
        return btn
    end

    btn = CreateFrame("Button", nil, self.dropdownMenu)
    SafeCall(btn, "RegisterForClicks", "LeftButtonUp")

    if type(btn.CreateTexture) == "function" then
        local selectedTex = btn:CreateTexture(nil, "BACKGROUND")
        SafeCall(selectedTex, "SetAllPoints", btn)
        SafeCall(selectedTex, "SetColorTexture", 0.95, 0.78, 0.15, 0.20)
        SafeCall(selectedTex, "Hide")
        btn.selectedTex = selectedTex

        local hoverTex = btn:CreateTexture(nil, "HIGHLIGHT")
        SafeCall(hoverTex, "SetAllPoints", btn)
        SafeCall(hoverTex, "SetColorTexture", 1.0, 1.0, 1.0, 0.14)
        btn.hoverTex = hoverTex
    end

    local label = CreateLabel(btn, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(label, "SetPoint", "LEFT", btn, "LEFT", 6, 0)
    SafeCall(label, "SetPoint", "RIGHT", btn, "RIGHT", -6, 0)
    SafeCall(label, "SetWordWrap", false)
    btn.label = label

    SafeCall(btn, "SetScript", "OnClick", function(self)
        local val = self.optionValue
        local item = self.optionItem
        local cb = self.optionOnSelect
        UI:CloseDropdownMenu()
        if type(cb) == "function" then
            cb(val, item)
        end
    end)

    self.dropdownButtonPool[index] = btn
    return btn
end

function UI:CloseDropdownMenu()
    if self.dropdownMenu then
        SafeCall(self.dropdownMenu, "Hide")
    end
    if self.dropdownCatcher then
        SafeCall(self.dropdownCatcher, "Hide")
    end
    for i = 1, #self.dropdownButtonPool do
        local btn = self.dropdownButtonPool[i]
        if btn then
            btn.optionValue = nil
            btn.optionItem = nil
            btn.optionOnSelect = nil
            SafeCall(btn, "Hide")
        end
    end
    self.dropdownActiveCount = 0
    self.dropdownAnchor = nil
end

function UI:OpenDropdownMenu(anchorBtn, items, selectedValue, onSelect, numColumns)
    if type(items) ~= "table" or #items == 0 then
        self:CloseDropdownMenu()
        return false
    end

    local isShown = self.dropdownMenu and SafeCall(self.dropdownMenu, "IsShown")
    if isShown and self.dropdownAnchor == anchorBtn then
        self:CloseDropdownMenu()
        return false
    end

    self:EnsureDropdownMenu()
    if not self.dropdownMenu then
        return false
    end

    local cols = math.max(1, math.floor(tonumber(numColumns) or 1))
    local count = #items
    local rows = math.ceil(count / cols)
    local anchorWidth = (anchorBtn and SafeCall(anchorBtn, "GetWidth")) or 0
    local colWidth
    if cols >= 2 then
        colWidth = 144
    else
        local maxLabelLen = 0
        for i = 1, count do
            local lbl = tostring(items[i].label or items[i].value or "")
            if #lbl > maxLabelLen then
                maxLabelLen = #lbl
            end
        end
        colWidth = math.max(156, anchorWidth, math.min(340, (maxLabelLen * 6) + 26))
    end
    local itemHeight = 20
    local padX = 6
    local padY = 6
    local colGap = 4

    local menuWidth = (padX * 2) + (cols * colWidth) + ((cols - 1) * colGap)
    local menuHeight = (padY * 2) + (rows * itemHeight)

    SafeCall(self.dropdownMenu, "ClearAllPoints")
    if anchorBtn then
        SafeCall(self.dropdownMenu, "SetPoint", "TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -2)
    else
        SafeCall(self.dropdownMenu, "SetPoint", "CENTER", UIParent, "CENTER", 0, 0)
    end
    SafeCall(self.dropdownMenu, "SetSize", menuWidth, menuHeight)

    for i = 1, count do
        local item = items[i]
        local btn = self:AcquireDropdownButton(i)
        local col = math.floor((i - 1) / rows)
        local row = (i - 1) % rows
        local x = padX + col * (colWidth + colGap)
        local y = -(padY + row * itemHeight)

        SafeCall(btn, "ClearAllPoints")
        SafeCall(btn, "SetSize", colWidth, itemHeight)
        SafeCall(btn, "SetPoint", "TOPLEFT", self.dropdownMenu, "TOPLEFT", x, y)

        btn.optionValue = item.value
        btn.optionItem = item
        btn.optionOnSelect = onSelect

        local isSelected = (item.value == selectedValue)
        local text = tostring(item.label or item.value or "")
        if item.hex then
            if isSelected then
                SafeCall(btn.label, "SetText", "|cffffd100> |r|c" .. item.hex .. text .. "|r")
            else
                SafeCall(btn.label, "SetText", "  |c" .. item.hex .. text .. "|r")
            end
        else
            if isSelected then
                SafeCall(btn.label, "SetText", "|cffffd100> " .. text .. "|r")
            else
                SafeCall(btn.label, "SetText", "  " .. text)
            end
        end

        if btn.selectedTex then
            if isSelected then
                SafeCall(btn.selectedTex, "Show")
            else
                SafeCall(btn.selectedTex, "Hide")
            end
        end

        SafeCall(btn, "Show")
    end

    for i = count + 1, #self.dropdownButtonPool do
        local btn = self.dropdownButtonPool[i]
        if btn then
            btn.optionValue = nil
            btn.optionItem = nil
            btn.optionOnSelect = nil
            SafeCall(btn, "Hide")
        end
    end

    self.dropdownActiveCount = count
    self.dropdownColumns = cols
    self.dropdownRows = rows
    self.dropdownAnchor = anchorBtn

    if self.dropdownCatcher then
        SafeCall(self.dropdownCatcher, "Show")
    end
    SafeCall(self.dropdownMenu, "Show")
    return true
end

-- ============================================================================
-- Filter Interactions
-- ============================================================================

function UI:SelectSpecLine(specIdx)
    local _, _, profile = self:GetFLBAndProfile()
    local lines = profile and profile.specLines
    local idx = tonumber(specIdx) or 1
    if lines and #lines > 0 then
        if idx < 1 or idx > #lines then
            idx = 1
        end
    else
        idx = 1
    end
    SetOption("specLine", idx)
    self:UpdateSpecButton(profile)
    self:CloseDropdownMenu()
    self:RefreshResults()
end

function UI:OpenSpecDropdown(anchorBtn)
    local _, _, profile = self:GetFLBAndProfile()
    local lines = profile and profile.specLines
    if not lines or #lines <= 1 then
        return false
    end
    local items = {}
    for i, line in ipairs(lines) do
        local label = (line and (line.label or line.spec)) or ("Spec " .. i)
        if line and line.setup and line.setup ~= "" and not string.find(label, line.setup, 1, true) then
            label = label .. " (" .. line.setup .. ")"
        end
        local tag = (i == 1) and "Main: " or ("Off " .. (i - 1) .. ": ")
        table.insert(items, { value = i, label = tag .. label })
    end
    local current = tonumber(GetOption("specLine")) or 1
    return self:OpenDropdownMenu(anchorBtn or self.specButton, items, current, function(val)
        UI:SelectSpecLine(val)
    end, 1)
end

function UI:CycleSpecLine(step)
    local _, _, profile = self:GetFLBAndProfile()
    local lines = profile and profile.specLines
    if not lines or #lines <= 1 then
        return
    end
    local current = tonumber(GetOption("specLine")) or 1
    local nextIdx = ((current - 1 + (step or 1)) % #lines) + 1
    self:SelectSpecLine(nextIdx)
end

function UI:SelectLookAhead(value)
    local val = tonumber(value) or 0
    if val < 0 then
        val = 0
    end
    SetOption("lookAheadLevels", val)
    local _, _, profile = self:GetFLBAndProfile()
    self:UpdateLookAheadButton()
    self:UpdateLevelInputs(profile)
    self:CloseDropdownMenu()
    self:RefreshResults()
end

function UI:OpenLookAheadDropdown(anchorBtn)
    local items = {}
    for _, step in ipairs(LOOKAHEAD_STEPS) do
        local label = (step == 0) and "+0 lvls (Current)" or string.format("+%d lvls", step)
        table.insert(items, { value = step, label = label })
    end
    local current = tonumber(GetOption("lookAheadLevels")) or 0
    return self:OpenDropdownMenu(anchorBtn or self.lookAheadButton, items, current, function(val)
        UI:SelectLookAhead(val)
    end, 1)
end

function UI:CycleLookAhead(step)
    local current = tonumber(GetOption("lookAheadLevels")) or 0
    local idx = 1
    for i, v in ipairs(LOOKAHEAD_STEPS) do
        if v == current then
            idx = i
            break
        end
    end
    local nextIdx = ((idx - 1 + (step or 1)) % #LOOKAHEAD_STEPS) + 1
    self:SelectLookAhead(LOOKAHEAD_STEPS[nextIdx])
end

function UI:SelectQuality(value)
    local val = tonumber(value) or 2
    SetOption("minQuality", val)
    self:UpdateQualityButton()
    self:CloseDropdownMenu()
    self:RefreshResults()
end

function UI:OpenQualityDropdown(anchorBtn)
    local items = {}
    for _, opt in ipairs(QUALITY_OPTIONS) do
        table.insert(items, { value = opt.value, label = opt.label, hex = opt.hex })
    end
    local current = tonumber(GetOption("minQuality")) or 2
    return self:OpenDropdownMenu(anchorBtn or self.qualityButton, items, current, function(val)
        UI:SelectQuality(val)
    end, 1)
end

function UI:CycleQuality(step)
    local current = tonumber(GetOption("minQuality")) or 2
    local idx = 1
    for i, opt in ipairs(QUALITY_OPTIONS) do
        if opt.value == current then
            idx = i
            break
        end
    end
    local nextIdx = ((idx - 1 + (step or 1)) % #QUALITY_OPTIONS) + 1
    self:SelectQuality(QUALITY_OPTIONS[nextIdx].value)
end

function UI:SelectSlotFilter(key)
    SetOption("slotFilter", key or "ALL")
    self:UpdateSlotButton()
    self:CloseDropdownMenu()
    self:RefreshResults()
end

function UI:OpenSlotDropdown(anchorBtn)
    local options = (NS.Char and NS.Char.GetSlotFilterOptions and NS.Char:GetSlotFilterOptions())
        or { { key = "ALL", label = "All Slots" } }
    local items = {}
    for _, opt in ipairs(options) do
        table.insert(items, { value = opt.key, label = opt.label })
    end
    local current = GetOption("slotFilter") or "ALL"
    return self:OpenDropdownMenu(anchorBtn or self.slotButton, items, current, function(val)
        UI:SelectSlotFilter(val)
    end, 2)
end

function UI:CycleSlotFilter(step)
    local options = (NS.Char and NS.Char.GetSlotFilterOptions and NS.Char:GetSlotFilterOptions())
        or { { key = "ALL", label = "All Slots" } }
    if #options <= 1 then
        return
    end
    local current = GetOption("slotFilter") or "ALL"
    local idx = 1
    for i, opt in ipairs(options) do
        if opt.key == current then
            idx = i
            break
        end
    end
    local nextIdx = ((idx - 1 + (step or 1)) % #options) + 1
    self:SelectSlotFilter(options[nextIdx].key)
end

function UI:SelectScanMode(mode)
    local normalized = "BALANCED"
    if type(mode) == "string" then
        local upper = string.upper(mode)
        if upper == "FAST" or upper == "EXACT" or upper == "BALANCED" then
            normalized = upper
        end
    end
    SetOption("scanMode", normalized)
    SetOption("fastScan", normalized == "FAST")
    SetOption("exactBuyoutsOnly", normalized == "EXACT")
    self:UpdateScanModeButton()
    self:UpdateDepthButton()
    self:CloseDropdownMenu()
end

function UI:OpenScanModeDropdown(anchorBtn)
    local current = self:GetNormalizedScanMode()
    return self:OpenDropdownMenu(anchorBtn or self.scanModeButton, SCAN_MODE_OPTIONS, current, function(val)
        UI:SelectScanMode(val)
    end, 1)
end

function UI:SelectDetailLimit(limit)
    local val = math.floor(tonumber(limit) or 0)
    if val < 0 then
        val = 0
    end
    SetOption("detailLimit", val)
    self:UpdateDepthButton()
    self:CloseDropdownMenu()
end

function UI:OpenDepthDropdown(anchorBtn)
    if self:GetNormalizedScanMode() == "FAST" then
        return false
    end
    local current = tonumber(GetOption("detailLimit")) or 0
    return self:OpenDropdownMenu(anchorBtn or self.depthButton, DEPTH_OPTIONS, current, function(val)
        UI:SelectDetailLimit(val)
    end, 1)
end

function UI:SetSortMode(mode)
    SetOption("sortMode", mode)
    self:UpdateSortButtons()
    self:RefreshResults()
end

-- ============================================================================
-- Scan & Evaluation Pipeline
-- ============================================================================

function UI:BuildScanOptions()
    local _, _, profile = self:GetFLBAndProfile()
    local autoLevel = GetOption("autoLevel") ~= false
    local lookAhead = tonumber(GetOption("lookAheadLevels")) or 0
    local minLevel, maxLevel
    if autoLevel then
        local playerLevel = (profile and profile.level) or (UnitLevel and UnitLevel("player")) or 60
        minLevel, maxLevel = ComputeAutoLevelRange(playerLevel)
    else
        minLevel = math.max(1, tonumber(GetOption("manualMinLevel")) or 1)
        maxLevel = math.max(minLevel, tonumber(GetOption("manualMaxLevel")) or 60)
    end

    local maxGold = math.max(0, tonumber(GetOption("maxGold")) or 0)
    local scanMode = self:GetNormalizedScanMode()
    local maxDetailQueries = math.max(0, math.floor(tonumber(GetOption("detailLimit")) or 0))
    return {
        minLevel = minLevel,
        maxLevel = maxLevel,
        maxBudgetCopper = math.floor(maxGold * 10000),
        usableOnly = autoLevel and (lookAhead == 0),
        minQuality = tonumber(GetOption("minQuality")) or 2,
        includeWeapons = GetOption("includeWeapons") ~= false,
        includeArmor = GetOption("includeArmor") ~= false,
        scanMode = scanMode,
        maxDetailQueries = maxDetailQueries,
        specLine = tonumber(GetOption("specLine")) or 1,
        exactBuyoutsOnly = (scanMode == "EXACT"),
        fastScan = (scanMode == "FAST"),
        dedupeByItem = GetOption("dedupeByItem") ~= false,
        slotFilter = GetOption("slotFilter") or "ALL",
        searchString = "",
        lookAheadLevels = lookAhead,
    }
end

function UI:BuildEvalOptions()
    local maxGold = math.max(0, tonumber(GetOption("maxGold")) or 0)
    local lookAhead = tonumber(GetOption("lookAheadLevels")) or 0
    return {
        specLine = tonumber(GetOption("specLine")) or 1,
        minGain = tonumber(GetOption("minGain")) or 0.05,
        minQuality = tonumber(GetOption("minQuality")) or 2,
        includeLater = lookAhead > 0,
        slotFilter = GetOption("slotFilter") or "ALL",
        sortMode = GetOption("sortMode") or "PRICE",
        dedupeByItem = GetOption("dedupeByItem") ~= false,
        maxBudgetCopper = math.floor(maxGold * 10000),
    }
end

function UI:FormatLiveScanStatus()
    local count = #(self.results or {})
    if self.lastScanProgressText and self.lastScanProgressText ~= "" then
        return string.format("%d upgrades found - %s", count, self.lastScanProgressText)
    end
    return string.format("%d upgrades found (scanning...)", count)
end

function UI:OnScanProgress(statusText, current, total)
    local msg = statusText or "Scanning..."
    if total and total > 0 then
        msg = string.format("%s (%d/%d)", msg, current or 0, total)
    elseif current and current > 0 then
        msg = string.format("%s (%d)", msg, current)
    end
    self.lastScanProgressText = msg
    if self.hasDeliveredFirstPartial then
        self:SetStatus(self:FormatLiveScanStatus())
    else
        self:SetStatus(msg)
    end
end

function UI:ApplyPartialRefresh()
    self:RefreshResults()
    local scanning = (NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning()) and true or false
    if scanning then
        self:SetStatus(self:FormatLiveScanStatus())
    end
end

function UI:OnScanPartial(rawListings)
    self.rawListings = rawListings or {}
    if not self.hasDeliveredFirstPartial then
        self.hasDeliveredFirstPartial = true
        self.pendingPartialRefresh = false
        self:ApplyPartialRefresh()
        return
    end

    if self.pendingPartialRefresh then
        return
    end
    self.pendingPartialRefresh = true
    local sessionId = self.scanSessionId
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0.15, function()
            if UI.scanSessionId ~= sessionId then
                return
            end
            UI.pendingPartialRefresh = false
            UI:ApplyPartialRefresh()
        end)
    else
        self.pendingPartialRefresh = false
        self:ApplyPartialRefresh()
    end
end

function UI:OnScanComplete(rawListings, aborted)
    self.scanSessionId = self.scanSessionId + 1
    self.hasDeliveredFirstPartial = false
    self.pendingPartialRefresh = false
    self.lastScanProgressText = nil
    self.rawListings = rawListings or {}
    self.selectedRow = nil
    self:UpdateActionButtons()
    self:RefreshResults()
    if aborted then
        local count = #(self.results or {})
        self:SetStatus(string.format("Scan cancelled (%d upgrades from %d listings)", count, #self.rawListings))
    end
end

function UI:StartScan()
    if not self.initialized then
        self:Init()
    end
    if not IsAuctionHouseOpen() then
        self:SetStatus("Open the Auction House to scan")
        return false, "Auction House is closed"
    end
    local flb, reason = self:GetFLBAndProfile()
    if not flb then
        local msg = reason or "ForeverLevelingBiS (v4+) is required"
        self:SetStatus(msg)
        return false, msg
    end
    if not (NS.Scanner and NS.Scanner.StartBrowseScan) then
        self:SetStatus("Scanner module not loaded.")
        return false, "Scanner unavailable"
    end

    self:CloseDropdownMenu()
    self.scanSessionId = self.scanSessionId + 1
    self.hasDeliveredFirstPartial = false
    self.pendingPartialRefresh = false
    self.lastScanProgressText = nil

    local opts = self:BuildScanOptions()
    self:SetStatus("Starting Auction House scan...")
    local started, errMsg = NS.Scanner:StartBrowseScan(
        opts,
        function(statusText, current, total)
            UI:OnScanProgress(statusText, current, total)
        end,
        function(rawListings, aborted)
            UI:OnScanComplete(rawListings, aborted)
        end,
        function(partialListings)
            UI:OnScanPartial(partialListings)
        end
    )
    if not started then
        self:SetStatus(errMsg or "Unable to start scan.")
    end
    self:UpdateActionButtons()
    return started, errMsg
end

function UI:StartWishListScan()
    if not self.initialized then
        self:Init()
    end
    if not IsAuctionHouseOpen() then
        self:SetStatus("Open the Auction House to scan")
        return false, "Auction House is closed"
    end
    local flb, reason = self:GetFLBAndProfile()
    if not flb then
        local msg = reason or "ForeverLevelingBiS (v4+) is required"
        self:SetStatus(msg)
        return false, msg
    end
    if not (NS.Scanner and NS.Scanner.StartWishListScan) then
        self:SetStatus("Scanner module not loaded.")
        return false, "Scanner unavailable"
    end

    self:CloseDropdownMenu()
    self.scanSessionId = self.scanSessionId + 1
    self.hasDeliveredFirstPartial = false
    self.pendingPartialRefresh = false
    self.lastScanProgressText = nil

    local opts = self:BuildScanOptions()
    self:SetStatus("Scanning Wish List items...")
    local started, errMsg = NS.Scanner:StartWishListScan(
        opts,
        function(statusText, current, total)
            UI:OnScanProgress(statusText, current, total)
        end,
        function(rawListings, aborted)
            UI:OnScanComplete(rawListings, aborted)
        end,
        function(partialListings)
            UI:OnScanPartial(partialListings)
        end
    )
    if not started then
        self:SetStatus(errMsg or "Unable to start Wish List scan.")
    end
    self:UpdateActionButtons()
    return started, errMsg
end

function UI:RefreshResults()
    if not self.initialized then
        self:Init()
    end

    self:UpdateHeaderAndBanner()

    local flb = select(1, self:GetFLBAndProfile())
    if not flb or not (NS.Eval and NS.Eval.EvaluateListings) then
        self.results = {}
        self.anyLoading = false
        self.lastStats = { totalRaw = #(self.rawListings or {}), evaluated = 0, upgradesFound = 0, pendingLoad = 0 }
        self:RenderResults()
        self:UpdateActionButtons()
        return
    end

    local prevSelectedKey = self.selectedRow and self.selectedRow.itemKey or nil
    local prevSelectedAuctionID = self.selectedRow and self.selectedRow.auctionID or nil

    local opts = self:BuildEvalOptions()
    local results, anyLoading, stats = NS.Eval:EvaluateListings(self.rawListings or {}, opts)
    self.results = results or {}
    self.anyLoading = anyLoading and true or false
    self.lastStats = stats or {
        totalRaw = #(self.rawListings or {}),
        evaluated = #(self.rawListings or {}),
        upgradesFound = #self.results,
        pendingLoad = 0,
    }

    -- Preserve row selection across re-evaluations if still present
    local restored = nil
    if prevSelectedAuctionID or prevSelectedKey then
        for _, row in ipairs(self.results) do
            if prevSelectedAuctionID and row.auctionID == prevSelectedAuctionID then
                restored = row
                break
            elseif (not prevSelectedAuctionID) and prevSelectedKey and ItemKeysMatch(row.itemKey, prevSelectedKey) then
                restored = row
                break
            end
        end
    end
    self.selectedRow = restored

    self:RenderResults()

    local scanning = (NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning()) and true or false
    if not scanning then
        if not IsAuctionHouseOpen() and #(self.rawListings or {}) == 0 then
            self:SetStatus("Open the Auction House to scan")
        else
            local upgradesCount = self.lastStats.upgradesFound or #self.results
            local totalRaw = self.lastStats.totalRaw or #(self.rawListings or {})
            local status = string.format("%d upgrades found from %d listings", upgradesCount, totalRaw)
            if NS.Scanner and type(NS.Scanner.GetLastScanStats) == "function" then
                local scanStats = NS.Scanner:GetLastScanStats()
                if type(scanStats) == "table" then
                    if (scanStats.cacheHits or 0) > 0 then
                        status = status .. string.format(" (%d cached)", scanStats.cacheHits)
                    end
                    if (scanStats.skippedByCap or 0) > 0 then
                        local queued = scanStats.detailQueued or 0
                        local totalCand = scanStats.detailCandidates or (queued + scanStats.skippedByCap)
                        status = status .. string.format(" (capped %d/%d)", queued, totalCand)
                    end
                end
            end
            if self.lastStats.pendingLoad and self.lastStats.pendingLoad > 0 then
                status = status .. string.format(" (loading %d items...)", self.lastStats.pendingLoad)
            end
            self:SetStatus(status)
        end
    end

    self:UpdateFooter()
end

-- ============================================================================
-- Row Pooling, Rendering, Tooltips, Selection & Safe Buying
-- ============================================================================

function UI:ShowRowTooltip(rowFrame)
    local row = rowFrame and rowFrame.rowData
    if not row or not GameTooltip then
        return
    end
    SafeCall(GameTooltip, "SetOwner", rowFrame, "ANCHOR_RIGHT")
    if row.itemLink and type(GameTooltip.SetHyperlink) == "function" then
        GameTooltip:SetHyperlink(row.itemLink)
    elseif row.itemID and type(GameTooltip.SetItemByID) == "function" then
        GameTooltip:SetItemByID(row.itemID)
    else
        SafeCall(GameTooltip, "SetText", row.name or ("Item #" .. tostring(row.itemID or "?")))
    end

    SafeCall(GameTooltip, "AddLine", " ")

    local gainVal = tonumber(row.gain) or 0
    local gainLabel
    if row.pctGain and row.pctGain > 0 then
        gainLabel = string.format("+%.2f (%.1f%%)", gainVal, row.pctGain)
    else
        gainLabel = string.format("+%.2f", gainVal)
    end
    if row.isLater then
        local lvlNote = row.reqLevel and ("Lv " .. tostring(row.reqLevel)) or "Later"
        SafeCall(GameTooltip, "AddDoubleLine", "Upgrade Gain (Look-Ahead):", gainLabel .. " (" .. lvlNote .. ")", 0.2, 0.8, 1.0, 0.2, 0.8, 1.0)
    else
        SafeCall(GameTooltip, "AddDoubleLine", "Upgrade Gain:", gainLabel, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0)
    end

    SafeCall(GameTooltip, "AddDoubleLine", "Cost per Gain:", FormatCostPerGain(row.costPerGain), 1.0, 0.82, 0.0, 1.0, 1.0, 1.0)

    local buyoutStr = FormatCopper(row.buyoutCopper)
    if row.isEstimate then
        buyoutStr = "~" .. buyoutStr .. " (Estimate)"
    end
    SafeCall(GameTooltip, "AddDoubleLine", "Buyout:", buyoutStr, 1.0, 0.82, 0.0, 1.0, 1.0, 1.0)

    if row.isEstimate then
        SafeCall(GameTooltip, "AddLine", "Click row to fetch exact buyout & auction ID.", 0.7, 0.85, 1.0)
    end
    if row.isWishList then
        SafeCall(GameTooltip, "AddLine", "* On your Forever Leveling BiS Wish List", 1.0, 0.82, 0.0)
    end
    if row.vendorPrice and row.buyoutCopper and row.vendorPrice < row.buyoutCopper then
        SafeCall(
            GameTooltip,
            "AddLine",
            "! Vendor sells cheaper: " .. FormatCopper(row.vendorPrice),
            1.0,
            0.5,
            0.0
        )
    end

    SafeCall(GameTooltip, "Show")
end

function UI:ResolveEstimatedRow(row)
    if not row or not row.itemKey then
        return
    end
    if not IsAuctionHouseOpen() then
        self:SetStatus("Open the Auction House to inspect item details.")
        return
    end
    if NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning() then
        self:SetStatus("Wait for the current scan to finish.")
        return
    end
    if not (NS.Scanner and NS.Scanner.FetchItemDetails) then
        return
    end

    self.fetchingDetails = true
    self:SetStatus("Fetching exact buyout for " .. tostring(row.name or "item") .. "...")
    self:UpdateFooter()

    local targetKey = row.itemKey
    local started, errMsg = NS.Scanner:FetchItemDetails(targetKey, function(details, aborted)
        UI.fetchingDetails = false
        if aborted then
            UI:SetStatus("Item detail fetch cancelled.")
            UI:UpdateFooter()
            return
        end

        local best = nil
        if type(details) == "table" then
            for _, listing in ipairs(details) do
                if listing and listing.buyoutCopper and listing.buyoutCopper > 0 and listing.auctionID then
                    if (not best) or listing.buyoutCopper < best.buyoutCopper then
                        best = listing
                    end
                end
            end
        end

        if best then
            local replaced = false
            local updatedRaw = {}
            for _, raw in ipairs(UI.rawListings or {}) do
                if raw and ItemKeysMatch(raw.itemKey, targetKey) then
                    if not replaced then
                        table.insert(updatedRaw, best)
                        replaced = true
                    end
                else
                    table.insert(updatedRaw, raw)
                end
            end
            if not replaced then
                table.insert(updatedRaw, best)
            end
            UI.rawListings = updatedRaw
            UI.selectedRow = {
                itemKey = best.itemKey or targetKey,
                auctionID = best.auctionID,
            }
            UI:RefreshResults()
            UI:SetStatus(string.format(
                "Exact buyout: %s (%s)",
                tostring((UI.selectedRow and UI.selectedRow.name) or row.name or "Item"),
                FormatCopper(best.buyoutCopper)
            ))
        else
            UI:SetStatus("No active buyout listings found for " .. tostring(row.name or "item") .. ".")
            UI:UpdateFooter()
        end
    end)

    if not started then
        self.fetchingDetails = false
        self:SetStatus(errMsg or "Unable to fetch item details.")
        self:UpdateFooter()
    end
end

function UI:SelectRow(row)
    self.selectedRow = row
    self:UpdateRowHighlights()
    self:UpdateFooter()

    if not row or not row.itemKey then
        return
    end

    local scanning = (NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning()) and true or false
    if IsAuctionHouseOpen() and not scanning then
        if row.isEstimate or not row.auctionID then
            self:ResolveEstimatedRow(row)
        elseif C_AuctionHouse and type(C_AuctionHouse.SendSearchQuery) == "function" then
            local ready = true
            if type(C_AuctionHouse.IsThrottledMessageSystemReady) == "function" then
                ready = C_AuctionHouse.IsThrottledMessageSystemReady()
            end
            if ready then
                C_AuctionHouse.SendSearchQuery(row.itemKey, {}, false)
            end
        end
    end
end

function UI:RequestBuy(row)
    local target = row or self.selectedRow
    if not target then
        return false
    end
    if not IsAuctionHouseOpen() then
        self:SetStatus("Open the Auction House to buy items.")
        return false
    end
    if NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning() then
        self:SetStatus("Wait for scanning to finish before buying.")
        return false
    end
    if target.isEstimate or not target.auctionID then
        self:ResolveEstimatedRow(target)
        return false
    end
    if not target.buyoutCopper or target.buyoutCopper <= 0 then
        self:SetStatus("This listing has no valid buyout price.")
        return false
    end

    local displayName = target.itemLink or ColorizeQuality(target.name or ("Item #" .. tostring(target.itemID or "?")), target.quality)
    local priceText = FormatCopper(target.buyoutCopper)
    local buyData = {
        auctionID = target.auctionID,
        buyoutCopper = target.buyoutCopper,
        itemID = target.itemID,
        name = target.name,
    }

    if StaticPopupDialogs and not StaticPopupDialogs[POPUP_BUY_KEY] then
        RegisterBuyPopup()
    end
    if type(StaticPopup_Show) == "function" then
        StaticPopup_Show(POPUP_BUY_KEY, displayName, priceText, buyData)
        return true
    end
    self:SetStatus("Confirmation dialog unavailable.")
    return false
end

function UI:AcquireRow(index)
    local rowFrame = self.rowPool[index]
    if rowFrame then
        return rowFrame
    end

    rowFrame = CreateFrame("Button", nil, self.scrollChild)
    SafeCall(rowFrame, "SetSize", ROW_WIDTH, ROW_HEIGHT)
    SafeCall(rowFrame, "SetPoint", "TOPLEFT", self.scrollChild, "TOPLEFT", 0, -((index - 1) * ROW_HEIGHT))
    SafeCall(rowFrame, "RegisterForClicks", "LeftButtonUp")

    if type(rowFrame.CreateTexture) == "function" then
        local bg = rowFrame:CreateTexture(nil, "BACKGROUND")
        SafeCall(bg, "SetAllPoints", rowFrame)
        if index % 2 == 0 then
            SafeCall(bg, "SetColorTexture", 1, 1, 1, 0.04)
        else
            SafeCall(bg, "SetColorTexture", 0, 0, 0, 0.0)
        end
        rowFrame.bg = bg

        local selectedTex = rowFrame:CreateTexture(nil, "BORDER")
        SafeCall(selectedTex, "SetAllPoints", rowFrame)
        SafeCall(selectedTex, "SetColorTexture", 0.95, 0.78, 0.15, 0.18)
        SafeCall(selectedTex, "Hide")
        rowFrame.selectedTex = selectedTex

        local hoverTex = rowFrame:CreateTexture(nil, "HIGHLIGHT")
        SafeCall(hoverTex, "SetAllPoints", rowFrame)
        SafeCall(hoverTex, "SetColorTexture", 1, 1, 1, 0.10)
        rowFrame.hoverTex = hoverTex

        local icon = rowFrame:CreateTexture(nil, "ARTWORK")
        SafeCall(icon, "SetSize", 18, 18)
        SafeCall(icon, "SetPoint", "LEFT", rowFrame, "LEFT", 4, 0)
        SafeCall(icon, "SetTexCoord", 0.08, 0.92, 0.08, 0.92)
        rowFrame.icon = icon
    end

    local nameText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(nameText, "SetPoint", "LEFT", rowFrame, "LEFT", 26, 0)
    SafeCall(nameText, "SetWidth", 178)
    SafeCall(nameText, "SetWordWrap", false)
    rowFrame.nameText = nameText

    local slotText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(slotText, "SetPoint", "LEFT", rowFrame, "LEFT", 208, 0)
    SafeCall(slotText, "SetWidth", 68)
    SafeCall(slotText, "SetWordWrap", false)
    rowFrame.slotText = slotText

    local gainText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "RIGHT")
    SafeCall(gainText, "SetPoint", "LEFT", rowFrame, "LEFT", 280, 0)
    SafeCall(gainText, "SetWidth", 58)
    rowFrame.gainText = gainText

    local buyoutText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "RIGHT")
    SafeCall(buyoutText, "SetPoint", "LEFT", rowFrame, "LEFT", 342, 0)
    SafeCall(buyoutText, "SetWidth", 86)
    rowFrame.buyoutText = buyoutText

    local cpgText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "RIGHT")
    SafeCall(cpgText, "SetPoint", "LEFT", rowFrame, "LEFT", 432, 0)
    SafeCall(cpgText, "SetWidth", 54)
    rowFrame.cpgText = cpgText

    local badgeText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "CENTER")
    SafeCall(badgeText, "SetPoint", "LEFT", rowFrame, "LEFT", 488, 0)
    SafeCall(badgeText, "SetWidth", 26)
    rowFrame.badgeText = badgeText

    SafeCall(rowFrame, "SetScript", "OnEnter", function(self)
        UI:ShowRowTooltip(self)
    end)
    SafeCall(rowFrame, "SetScript", "OnLeave", function()
        if GameTooltip then
            SafeCall(GameTooltip, "Hide")
        end
    end)
    SafeCall(rowFrame, "SetScript", "OnClick", function(self)
        if self.rowData then
            UI:SelectRow(self.rowData)
        end
    end)

    self.rowPool[index] = rowFrame
    return rowFrame
end

function UI:UpdateRowHighlights()
    for i = 1, self.activeRowCount do
        local rowFrame = self.rowPool[i]
        if rowFrame and rowFrame.selectedTex then
            if self.selectedRow and rowFrame.rowData == self.selectedRow then
                SafeCall(rowFrame.selectedTex, "Show")
            else
                SafeCall(rowFrame.selectedTex, "Hide")
            end
        end
    end
end

function UI:UpdateFooter()
    if not self.selectedText or not self.buyButton then
        return
    end
    local ahOpen = IsAuctionHouseOpen()
    local scanning = (NS.Scanner and NS.Scanner.IsScanning and NS.Scanner:IsScanning()) and true or false
    local row = self.selectedRow

    if not row then
        SafeCall(self.selectedText, "SetText", "|cffaaaaaaSelect an item to inspect in AH or buy.|r")
        SafeCall(self.buyButton, "SetText", "Buy")
        SetEnabledSafe(self.buyButton, false)
        return
    end

    local priceStr = FormatCopper(row.buyoutCopper)
    if row.isEstimate then
        priceStr = "~" .. priceStr
    end
    local nameColored = ColorizeQuality(row.name or ("Item #" .. tostring(row.itemID or "?")), row.quality)
    local extra = ""
    if self.fetchingDetails then
        extra = " |cff66ccff(fetching...)|r"
    elseif row.isEstimate or not row.auctionID then
        extra = " |cffaaaaaa(estimate)|r"
    end
    SafeCall(self.selectedText, "SetText", nameColored .. " - " .. priceStr .. extra)

    if row.isEstimate or not row.auctionID then
        SafeCall(self.buyButton, "SetText", "Fetch Exact")
        SetEnabledSafe(self.buyButton, ahOpen and (not scanning) and (not self.fetchingDetails))
    else
        SafeCall(self.buyButton, "SetText", "Buy")
        SetEnabledSafe(self.buyButton, ahOpen and (not scanning) and (not self.fetchingDetails) and (row.buyoutCopper or 0) > 0)
    end
end

function UI:RenderResults()
    if not self.scrollChild then
        return
    end

    local results = self.results or {}
    local count = #results

    for i = 1, count do
        local row = results[i]
        local rowFrame = self:AcquireRow(i)
        rowFrame.rowData = row

        if row.icon then
            SafeCall(rowFrame.icon, "SetTexture", row.icon)
        else
            SafeCall(rowFrame.icon, "SetTexture", "Interface\\Icons\\INV_Misc_QuestionMark")
        end

        SafeCall(rowFrame.nameText, "SetText", ColorizeQuality(row.name or ("Item #" .. tostring(row.itemID or "?")), row.quality))
        SafeCall(rowFrame.slotText, "SetText", row.slotLabel or row.equipLoc or "")

        local gainVal = tonumber(row.gain) or 0
        local gainColor = row.isLater and "|cff33ccff" or "|cff00ff00"
        SafeCall(rowFrame.gainText, "SetText", string.format("%s+%.2f|r", gainColor, gainVal))

        local buyoutStr = FormatCopper(row.buyoutCopper)
        if row.isEstimate then
            buyoutStr = "~" .. buyoutStr
        end
        SafeCall(rowFrame.buyoutText, "SetText", buyoutStr)

        SafeCall(rowFrame.cpgText, "SetText", FormatCostPerGain(row.costPerGain))

        local badges = ""
        if row.isWishList then
            badges = badges .. "|cffffd100*|r"
        end
        if row.vendorPrice and row.buyoutCopper and row.vendorPrice < row.buyoutCopper then
            badges = badges .. "|cffff8000!|r"
        end
        SafeCall(rowFrame.badgeText, "SetText", badges)

        SafeCall(rowFrame, "Show")
    end

    for i = count + 1, #self.rowPool do
        local rowFrame = self.rowPool[i]
        if rowFrame then
            rowFrame.rowData = nil
            SafeCall(rowFrame, "Hide")
        end
    end

    self.activeRowCount = count
    SafeCall(self.scrollChild, "SetHeight", math.max(1, count * ROW_HEIGHT))
    self:UpdateRowHighlights()

    if self.emptyText then
        if count == 0 then
            if #(self.rawListings or {}) == 0 then
                SafeCall(self.emptyText, "SetText", "No listings scanned yet. Click 'Scan Upgrades' at the Auction House.")
            else
                SafeCall(self.emptyText, "SetText", "No upgrades match your current filters.")
            end
            SafeCall(self.emptyText, "Show")
        else
            SafeCall(self.emptyText, "Hide")
        end
    end
end

-- ============================================================================
-- Frame Construction
-- ============================================================================

function UI:BuildFrame()
    if type(CreateFrame) ~= "function" then
        return
    end
    local panel = CreateFrame("Frame", "ForeverAuctionUpgradesFrame", UIParent, "BackdropTemplate")
    SafeCall(panel, "SetSize", PANEL_WIDTH, PANEL_HEIGHT)
    SafeCall(panel, "SetFrameStrata", "HIGH")
    SafeCall(panel, "SetClampedToScreen", true)
    SafeCall(panel, "SetMovable", true)
    SafeCall(panel, "EnableMouse", true)
    SafeCall(panel, "RegisterForDrag", "LeftButton")
    SetBackdropSafe(panel, BACKDROP_MAIN, 0.05, 0.05, 0.07, 0.94, 0.45, 0.45, 0.52, 0.95)

    SafeCall(panel, "SetScript", "OnDragStart", function(self)
        if not UI.isDocked then
            SafeCall(self, "StartMoving")
        end
    end)
    SafeCall(panel, "SetScript", "OnDragStop", function(self)
        SafeCall(self, "StopMovingOrSizing")
    end)
    SafeCall(panel, "Hide")
    self.panel = panel

    -- Header
    local headerIcon = SafeCall(panel, "CreateTexture", nil, "ARTWORK")
    if headerIcon then
        SafeCall(headerIcon, "SetSize", 28, 28)
        SafeCall(headerIcon, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 10, -10)
        SafeCall(headerIcon, "SetTexture", NS.ICON_TEXTURE or "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Icon")
        SafeCall(headerIcon, "SetTexCoord", 0.06, 0.94, 0.06, 0.94)
    end
    self.headerIcon = headerIcon

    local title = CreateLabel(panel, "GameFontNormalLarge", "Forever Auction Upgrades", "LEFT")
    SafeCall(title, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 44, -10)
    self.titleText = title

    local closeBtn = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    SafeCall(closeBtn, "SetPoint", "TOPRIGHT", panel, "TOPRIGHT", -4, -4)
    SafeCall(closeBtn, "SetScript", "OnClick", function()
        if IsAuctionHouseOpen() then
            SetOption("panelOpen", false)
            if not UI.shownCloseTip then
                UI.shownCloseTip = true
                if NS.Print then
                    NS.Print("Panel hidden. Click the Upgrades button on the Auction House, the minimap icon, or type /fau to reopen.")
                end
            end
        end
        UI:Hide()
    end)
    self.closeButton = closeBtn

    local summary = CreateLabel(panel, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(summary, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 44, -27)
    SafeCall(summary, "SetWidth", PANEL_WIDTH - 80)
    self.summaryText = summary

    -- Missing FLB Dependency Banner
    local banner = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(banner, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 10, -48)
    SafeCall(banner, "SetPoint", "TOPRIGHT", panel, "TOPRIGHT", -10, -48)
    SafeCall(banner, "SetHeight", 40)
    SetBackdropSafe(banner, BACKDROP_BOX, 0.28, 0.20, 0.02, 0.94, 0.95, 0.78, 0.15, 1.0)
    local bannerText = CreateLabel(banner, "GameFontNormalSmall", "", "LEFT")
    SafeCall(bannerText, "SetPoint", "TOPLEFT", banner, "TOPLEFT", 8, -6)
    SafeCall(bannerText, "SetPoint", "BOTTOMRIGHT", banner, "BOTTOMRIGHT", -8, 6)
    SafeCall(bannerText, "SetTextColor", 1.0, 0.85, 0.15)
    SafeCall(banner, "Hide")
    self.banner = banner
    self.bannerText = bannerText

    -- Filter Controls Bar (3 compact rows)
    local controls = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(controls, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 10, -48)
    SafeCall(controls, "SetPoint", "TOPRIGHT", panel, "TOPRIGHT", -10, -48)
    SafeCall(controls, "SetHeight", 94)
    SetBackdropSafe(controls, BACKDROP_BOX, 0.09, 0.09, 0.12, 0.90, 0.30, 0.30, 0.36, 0.9)
    self.controlsFrame = controls

    -- Row 1: Spec Line | Max Gold | Min Gain | Dedupe
    self.specButton = CreateDropdownButton(controls, 194, 22, "Spec: Default", function(btn)
        UI:OpenSpecDropdown(btn)
    end)
    SafeCall(self.specButton, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 6, -6)

    local maxGoldLbl = CreateLabel(controls, "GameFontHighlightSmall", "Max Gold:", "LEFT")
    SafeCall(maxGoldLbl, "SetPoint", "LEFT", self.specButton, "RIGHT", 8, 0)
    self.maxGoldEdit = CreateNumericEditBox(controls, 56, 20, 7)
    SafeCall(self.maxGoldEdit, "SetPoint", "LEFT", maxGoldLbl, "RIGHT", 4, 0)
    local function commitMaxGold(editBox)
        local val = tonumber(SafeCall(editBox, "GetText"))
        if not val or val < 0 then
            val = 0
        end
        val = math.floor(val)
        SetOption("maxGold", val)
        SafeCall(editBox, "SetText", tostring(val))
        UI:RefreshResults()
    end
    SafeCall(self.maxGoldEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMaxGold(self)
    end)
    SafeCall(self.maxGoldEdit, "SetScript", "OnEditFocusLost", commitMaxGold)

    local minGainLbl = CreateLabel(controls, "GameFontHighlightSmall", "Min Gain:", "LEFT")
    SafeCall(minGainLbl, "SetPoint", "LEFT", self.maxGoldEdit, "RIGHT", 8, 0)
    self.minGainEdit = CreateNumericEditBox(controls, 48, 20, 6)
    SafeCall(self.minGainEdit, "SetPoint", "LEFT", minGainLbl, "RIGHT", 4, 0)
    local function commitMinGain(editBox)
        local val = tonumber(SafeCall(editBox, "GetText"))
        if not val or val < 0 then
            val = 0.05
        end
        SetOption("minGain", val)
        SafeCall(editBox, "SetText", tostring(val))
        UI:RefreshResults()
    end
    SafeCall(self.minGainEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMinGain(self)
    end)
    SafeCall(self.minGainEdit, "SetScript", "OnEditFocusLost", commitMinGain)

    self.dedupeCheck = CreateCheckOption(controls, "Dedupe", function(checked)
        SetOption("dedupeByItem", checked)
        UI:RefreshResults()
    end)
    SafeCall(self.dedupeCheck, "SetPoint", "LEFT", self.minGainEdit, "RIGHT", 8, 0)

    -- Row 2: Auto Level | Min / Max Level | Look-Ahead | Min Quality
    self.autoLevelCheck = CreateCheckOption(controls, "Auto Lvl", function(checked)
        SetOption("autoLevel", checked)
        local _, _, profile = UI:GetFLBAndProfile()
        UI:UpdateLevelInputs(profile)
    end)
    SafeCall(self.autoLevelCheck, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 6, -34)

    local minLvlLbl = CreateLabel(controls, "GameFontHighlightSmall", "Min:", "LEFT")
    SafeCall(minLvlLbl, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 90, -39)
    self.minLevelEdit = CreateNumericEditBox(controls, 36, 20, 3)
    SafeCall(self.minLevelEdit, "SetPoint", "LEFT", minLvlLbl, "RIGHT", 4, 0)
    local function commitMinLevel(editBox)
        local val = math.floor(tonumber(SafeCall(editBox, "GetText")) or 1)
        if val < 1 then
            val = 1
        end
        SetOption("manualMinLevel", val)
        SafeCall(editBox, "SetText", tostring(val))
    end
    SafeCall(self.minLevelEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMinLevel(self)
    end)
    SafeCall(self.minLevelEdit, "SetScript", "OnEditFocusLost", commitMinLevel)

    local maxLvlLbl = CreateLabel(controls, "GameFontHighlightSmall", "Max:", "LEFT")
    SafeCall(maxLvlLbl, "SetPoint", "LEFT", self.minLevelEdit, "RIGHT", 6, 0)
    self.maxLevelEdit = CreateNumericEditBox(controls, 36, 20, 3)
    SafeCall(self.maxLevelEdit, "SetPoint", "LEFT", maxLvlLbl, "RIGHT", 4, 0)
    local function commitMaxLevel(editBox)
        local val = math.floor(tonumber(SafeCall(editBox, "GetText")) or 60)
        if val < 1 then
            val = 1
        end
        SetOption("manualMaxLevel", val)
        SafeCall(editBox, "SetText", tostring(val))
    end
    SafeCall(self.maxLevelEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMaxLevel(self)
    end)
    SafeCall(self.maxLevelEdit, "SetScript", "OnEditFocusLost", commitMaxLevel)

    self.lookAheadButton = CreateDropdownButton(controls, 114, 22, "Ahead: +0 lvls", function(btn)
        UI:OpenLookAheadDropdown(btn)
    end)
    SafeCall(self.lookAheadButton, "SetPoint", "LEFT", self.maxLevelEdit, "RIGHT", 10, 0)

    self.qualityButton = CreateDropdownButton(controls, 152, 22, "Min: Uncommon+", function(btn)
        UI:OpenQualityDropdown(btn)
    end)
    SafeCall(self.qualityButton, "SetPoint", "LEFT", self.lookAheadButton, "RIGHT", 6, 0)

    -- Row 3: Slot Filter | Sort Segmented Buttons
    self.slotButton = CreateDropdownButton(controls, 156, 22, "Slot: All Slots", function(btn)
        UI:OpenSlotDropdown(btn)
    end)
    SafeCall(self.slotButton, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 6, -64)

    local sortLbl = CreateLabel(controls, "GameFontHighlightSmall", "Sort:", "LEFT")
    SafeCall(sortLbl, "SetPoint", "LEFT", self.slotButton, "RIGHT", 10, 0)

    self.sortButtons = {}
    local prevAnchor = sortLbl
    for i, opt in ipairs(SORT_OPTIONS) do
        local btn = CreateSmallButton(controls, opt.width, 22, opt.label, function()
            UI:SetSortMode(opt.mode)
        end)
        SafeCall(btn, "SetPoint", "LEFT", prevAnchor, "RIGHT", i == 1 and 6 or 4, 0)
        local hl = CreateFrame("Frame", nil, btn, "BackdropTemplate")
        SafeCall(hl, "SetAllPoints", btn)
        SafeCall(hl, "Hide")
        table.insert(self.sortButtons, {
            mode = opt.mode,
            label = opt.label,
            button = btn,
            highlight = hl,
        })
        prevAnchor = btn
    end

    -- Action & Status Bar
    local actionBar = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(actionBar, "SetPoint", "TOPLEFT", controls, "BOTTOMLEFT", 0, -4)
    SafeCall(actionBar, "SetPoint", "TOPRIGHT", controls, "BOTTOMRIGHT", 0, -4)
    SafeCall(actionBar, "SetHeight", 48)
    SetBackdropSafe(actionBar, BACKDROP_BOX, 0.08, 0.08, 0.10, 0.90, 0.28, 0.28, 0.34, 0.9)
    self.actionBar = actionBar

    self.scanButton = CreateSmallButton(actionBar, 104, 22, "Scan Upgrades", function()
        UI:StartScan()
    end)
    SafeCall(self.scanButton, "SetPoint", "TOPLEFT", actionBar, "TOPLEFT", 6, -5)

    self.wishListButton = CreateSmallButton(actionBar, 70, 22, "Wish List", function()
        UI:StartWishListScan()
    end)
    SafeCall(self.wishListButton, "SetPoint", "LEFT", self.scanButton, "RIGHT", 4, 0)

    self.cancelButton = CreateSmallButton(actionBar, 58, 22, "Cancel", function()
        if NS.Scanner and NS.Scanner.Cancel then
            NS.Scanner:Cancel()
        end
    end)
    SafeCall(self.cancelButton, "SetPoint", "LEFT", self.wishListButton, "RIGHT", 4, 0)
    SafeCall(self.cancelButton, "Hide")

    self.depthButton = CreateDropdownButton(actionBar, 118, 22, "Depth: All", function(btn)
        UI:OpenDepthDropdown(btn)
    end)
    SafeCall(self.depthButton, "SetPoint", "TOPRIGHT", actionBar, "TOPRIGHT", -6, -5)
    SafeCall(self.depthButton, "SetScript", "OnEnter", function(self)
        if GameTooltip then
            SafeCall(GameTooltip, "SetOwner", self, "ANCHOR_RIGHT")
            SafeCall(GameTooltip, "SetText", "Stage 2 Inspection Depth", 1.0, 0.82, 0.0)
            SafeCall(
                GameTooltip,
                "AddLine",
                "Maximum items to inspect in Stage 2 (All = uncapped, 200, or 80). Disabled in Fast mode.",
                1.0, 1.0, 1.0, true
            )
            SafeCall(GameTooltip, "Show")
        end
    end)
    SafeCall(self.depthButton, "SetScript", "OnLeave", function()
        if GameTooltip then
            SafeCall(GameTooltip, "Hide")
        end
    end)

    self.scanModeButton = CreateDropdownButton(actionBar, 134, 22, "Mode: Balanced", function(btn)
        UI:OpenScanModeDropdown(btn)
    end)
    SafeCall(self.scanModeButton, "SetPoint", "RIGHT", self.depthButton, "LEFT", -6, 0)
    SafeCall(self.scanModeButton, "SetScript", "OnEnter", function(self)
        if GameTooltip then
            SafeCall(GameTooltip, "SetOwner", self, "ANCHOR_RIGHT")
            SafeCall(GameTooltip, "SetText", "Scan Mode", 1.0, 0.82, 0.0)
            SafeCall(GameTooltip, "AddLine", "Balanced: Fast estimates + Stage 2 for uncached random-suffix items.", 1.0, 1.0, 1.0, true)
            SafeCall(GameTooltip, "AddLine", "Fast: Browse + cached suffix links only (0 Stage 2 queries, ~1-2s).", 0.8, 0.95, 1.0, true)
            SafeCall(GameTooltip, "AddLine", "Exact: Full Stage 2 exact buyout & auction ID lookup for all items.", 1.0, 0.85, 0.6, true)
            SafeCall(GameTooltip, "Show")
        end
    end)
    SafeCall(self.scanModeButton, "SetScript", "OnLeave", function()
        if GameTooltip then
            SafeCall(GameTooltip, "Hide")
        end
    end)

    self.statusText = CreateLabel(actionBar, "GameFontHighlightSmall", "Open the Auction House to scan", "LEFT")
    SafeCall(self.statusText, "SetPoint", "BOTTOMLEFT", actionBar, "BOTTOMLEFT", 8, 5)
    SafeCall(self.statusText, "SetPoint", "BOTTOMRIGHT", actionBar, "BOTTOMRIGHT", -8, 5)

    -- Footer Bar (Selection + Safe Buy)
    local footer = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(footer, "SetPoint", "BOTTOMLEFT", panel, "BOTTOMLEFT", 10, 10)
    SafeCall(footer, "SetPoint", "BOTTOMRIGHT", panel, "BOTTOMRIGHT", -10, 10)
    SafeCall(footer, "SetHeight", 34)
    SetBackdropSafe(footer, BACKDROP_BOX, 0.08, 0.08, 0.11, 0.92, 0.30, 0.30, 0.36, 0.9)
    self.footerBar = footer

    self.buyButton = CreateSmallButton(footer, 98, 24, "Buy", function()
        UI:RequestBuy(UI.selectedRow)
    end)
    SafeCall(self.buyButton, "SetPoint", "RIGHT", footer, "RIGHT", -6, 0)

    self.selectedText = CreateLabel(footer, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(self.selectedText, "SetPoint", "LEFT", footer, "LEFT", 8, 0)
    SafeCall(self.selectedText, "SetPoint", "RIGHT", self.buyButton, "LEFT", -8, 0)
    SafeCall(self.selectedText, "SetWordWrap", false)

    -- Results Table Header
    local tableHeader = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(tableHeader, "SetPoint", "TOPLEFT", actionBar, "BOTTOMLEFT", 0, -4)
    SafeCall(tableHeader, "SetPoint", "TOPRIGHT", actionBar, "BOTTOMRIGHT", 0, -4)
    SafeCall(tableHeader, "SetHeight", 20)
    SetBackdropSafe(tableHeader, BACKDROP_BOX, 0.12, 0.12, 0.16, 0.95, 0.30, 0.30, 0.38, 0.9)
    self.tableHeader = tableHeader

    local cols = {
        { text = "Item", x = 26, w = 178, justify = "LEFT" },
        { text = "Slot", x = 208, w = 68, justify = "LEFT" },
        { text = "+Gain", x = 280, w = 58, justify = "RIGHT" },
        { text = "Buyout", x = 342, w = 86, justify = "RIGHT" },
        { text = "g/pt", x = 432, w = 54, justify = "RIGHT" },
        { text = "Info", x = 488, w = 28, justify = "CENTER" },
    }
    for _, col in ipairs(cols) do
        local lbl = CreateLabel(tableHeader, "GameFontNormalSmall", col.text, col.justify)
        SafeCall(lbl, "SetPoint", "LEFT", tableHeader, "LEFT", col.x, 0)
        SafeCall(lbl, "SetWidth", col.w)
    end

    -- Scrollable Results Frame
    local scrollFrame = CreateFrame("ScrollFrame", "ForeverAuctionUpgradesScrollFrame", panel, "UIPanelScrollFrameTemplate")
    SafeCall(scrollFrame, "SetPoint", "TOPLEFT", tableHeader, "BOTTOMLEFT", 0, -2)
    SafeCall(scrollFrame, "SetPoint", "BOTTOMRIGHT", footer, "TOPRIGHT", -24, 4)
    self.scrollFrame = scrollFrame

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    SafeCall(scrollChild, "SetSize", ROW_WIDTH, 1)
    SafeCall(scrollFrame, "SetScrollChild", scrollChild)
    self.scrollChild = scrollChild

    local emptyText = CreateLabel(scrollFrame, "GameFontDisableSmall", "", "CENTER")
    SafeCall(emptyText, "SetPoint", "CENTER", scrollFrame, "CENTER", 0, 0)
    SafeCall(emptyText, "SetWidth", 440)
    self.emptyText = emptyText

    -- Docked Reopen Button on AuctionHouseFrame (visible when AH is open & panel is hidden)
    local reopenBtn = CreateFrame("Button", "ForeverAuctionUpgradesReopenButton", UIParent, "UIPanelButtonTemplate")
    SafeCall(reopenBtn, "SetSize", 104, 26)
    SafeCall(reopenBtn, "SetFrameStrata", "HIGH")
    SafeCall(reopenBtn, "SetClampedToScreen", true)
    SafeCall(reopenBtn, "SetText", "Upgrades")
    SafeCall(reopenBtn, "RegisterForClicks", "LeftButtonUp")
    local reopenIcon = SafeCall(reopenBtn, "CreateTexture", nil, "ARTWORK")
    if reopenIcon then
        SafeCall(reopenIcon, "SetSize", 18, 18)
        SafeCall(reopenIcon, "SetPoint", "LEFT", reopenBtn, "LEFT", 6, 0)
        SafeCall(reopenIcon, "SetTexture", NS.EMBLEM_TEXTURE or "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Emblem")
        SafeCall(reopenIcon, "SetTexCoord", 0.06, 0.94, 0.06, 0.94)
        reopenBtn.iconTex = reopenIcon
    end
    local reopenFS = SafeCall(reopenBtn, "GetFontString")
    if reopenFS then
        SafeCall(reopenFS, "SetFontObject", "GameFontNormalSmall")
        SafeCall(reopenFS, "ClearAllPoints")
        if reopenIcon then
            SafeCall(reopenFS, "SetPoint", "LEFT", reopenIcon, "RIGHT", 4, 0)
        else
            SafeCall(reopenFS, "SetPoint", "LEFT", reopenBtn, "LEFT", 8, 0)
        end
        SafeCall(reopenFS, "SetPoint", "RIGHT", reopenBtn, "RIGHT", -6, 0)
        SafeCall(reopenFS, "SetJustifyH", "CENTER")
    end
    SafeCall(reopenBtn, "SetScript", "OnClick", function()
        SetOption("panelOpen", true)
        UI:Show()
    end)
    SafeCall(reopenBtn, "SetScript", "OnEnter", function(self)
        if GameTooltip then
            SafeCall(GameTooltip, "SetOwner", self, "ANCHOR_RIGHT")
            SafeCall(GameTooltip, "SetText", "Forever Auction Upgrades", 1.0, 0.82, 0.0)
            SafeCall(GameTooltip, "AddLine", "Click to open the upgrade finder panel.", 1.0, 1.0, 1.0, true)
            SafeCall(GameTooltip, "Show")
        end
    end)
    SafeCall(reopenBtn, "SetScript", "OnLeave", function()
        if GameTooltip then
            SafeCall(GameTooltip, "Hide")
        end
    end)
    SafeCall(reopenBtn, "Hide")
    self.reopenButton = reopenBtn
end

-- ============================================================================
-- Events & Callbacks
-- ============================================================================

function UI:ScheduleItemInfoRefresh()
    if not self.anyLoading or #(self.rawListings or {}) == 0 then
        return
    end
    if self.pendingItemRefresh then
        return
    end
    self.pendingItemRefresh = true
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0.25, function()
            UI.pendingItemRefresh = false
            if UI.rawListings and #UI.rawListings > 0 then
                UI:RefreshResults()
            end
        end)
    else
        self.pendingItemRefresh = false
        self:RefreshResults()
    end
end

function UI:OnEvent(event)
    if event == "AUCTION_HOUSE_SHOW" then
        self.isAuctionHouseOpen = true
        self:UpdateDocking()
        self:SyncControlsFromOptions()
        if GetOption("panelOpen") ~= false then
            self:Show()
        else
            self:UpdateReopenButton()
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        self.isAuctionHouseOpen = false
        self.fetchingDetails = false
        self.scanSessionId = self.scanSessionId + 1
        self.hasDeliveredFirstPartial = false
        self.pendingPartialRefresh = false
        self.lastScanProgressText = nil
        self:Hide()
        self:UpdateActionButtons()
        self:UpdateReopenButton()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        self:ScheduleItemInfoRefresh()
    elseif event == "PLAYER_LEVEL_UP" then
        self:SyncControlsFromOptions()
    end
end

function UI:RegisterEventsAndCallbacks()
    if type(CreateFrame) == "function" then
        local eventFrame = CreateFrame("Frame")
        SafeCall(eventFrame, "RegisterEvent", "AUCTION_HOUSE_SHOW")
        SafeCall(eventFrame, "RegisterEvent", "AUCTION_HOUSE_CLOSED")
        SafeCall(eventFrame, "RegisterEvent", "GET_ITEM_INFO_RECEIVED")
        SafeCall(eventFrame, "RegisterEvent", "PLAYER_LEVEL_UP")
        SafeCall(eventFrame, "SetScript", "OnEvent", function(_, event, ...)
            UI:OnEvent(event, ...)
        end)
        self.eventFrame = eventFrame
    end

    if NS.RegisterCallback then
        NS.RegisterCallback("FLB_CHANGED", function()
            UI:SyncControlsFromOptions()
            if UI.rawListings and #UI.rawListings > 0 then
                UI:RefreshResults()
            end
        end)
        NS.RegisterCallback("WISHLIST_CHANGED", function()
            if UI.rawListings and #UI.rawListings > 0 then
                UI:RefreshResults()
            end
        end)
        NS.RegisterCallback("OPTIONS_RESET", function()
            UI:SyncControlsFromOptions()
            if UI.rawListings and #UI.rawListings > 0 then
                UI:RefreshResults()
            end
        end)
    end
end

-- ============================================================================
-- Public Lifecycle API
-- ============================================================================

function UI:Init()
    if self.initialized then
        return
    end
    self.initialized = true

    RegisterBuyPopup()
    self:BuildFrame()
    self:RegisterEventsAndCallbacks()
    self:UpdateDocking()
    self:SyncControlsFromOptions()
    self:RenderResults()
    self:UpdateReopenButton()
end

function UI:Show()
    if not self.initialized then
        self:Init()
    end
    self:UpdateDocking()
    self:SyncControlsFromOptions()
    if self.panel then
        SafeCall(self.panel, "Show")
    end
    self:UpdateReopenButton()
    self:RenderResults()
end

function UI:Hide()
    self:CloseDropdownMenu()
    if self.panel then
        SafeCall(self.panel, "Hide")
    end
    self:UpdateReopenButton()
end

function UI:Toggle()
    if not self.initialized then
        self:Init()
    end
    local shown = self.panel and SafeCall(self.panel, "IsShown")
    if shown then
        if IsAuctionHouseOpen() then
            SetOption("panelOpen", false)
        end
        self:Hide()
    else
        if IsAuctionHouseOpen() then
            SetOption("panelOpen", true)
        end
        self:Show()
    end
end

if NS.OnReady then
    NS.OnReady(function()
        UI:Init()
    end)
end
