local _, NS = ...

local UI = {}
NS.UI = UI

local PANEL_WIDTH = 560
local PANEL_HEIGHT = 560
local ROW_HEIGHT = 24
local ROW_WIDTH = 516
local MIN_DOCK_WIDTH = 360
local MIN_PANEL_SCALE = 0.65

local LOOKAHEAD_STEPS = { 0, 3, 5, 10 }

local QUALITY_OPTIONS = {
    { value = 2, label = "Uncommon+", hex = "ff1eff00" },
    { value = 3, label = "Rare+", hex = "ff0070dd" },
    { value = 4, label = "Epic+", hex = "ffa335ee" },
}

local SORT_OPTIONS = {
    { mode = "PRICE", label = "Cheapest", width = 70 },
    { mode = "VALUE", label = "Best Value", width = 76 },
    { mode = "GAIN", label = "Biggest Gain", width = 84 },
}

local SCAN_MODE_OPTIONS = {
    { value = "BALANCED", shortLabel = "Balanced", label = "Balanced (Fast estimates + uncached suffixes)" },
    { value = "FAST", shortLabel = "Fast", label = "Fast (Browse + cached suffixes only, ~1-2s)" },
    { value = "EXACT", shortLabel = "Exact", label = "Exact (Full Stage 2 exact buyouts for all items)" },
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

local function GetPlayerMoney()
    if type(GetMoney) == "function" then
        return tonumber(GetMoney()) or 0
    end
    return 0
end

local function IsAuctionatorAvailable()
    return Auctionator and type(Auctionator.API) == "table" and type(Auctionator.API.v1) == "table" and true or false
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
    return NS.Eval:FormatCopper(copper)
end

local function FormatCostPerGain(cpg)
    return NS.Eval:FormatCostPerGain(cpg)
end

local function FormatSpecLineLabel(line, idx)
    local label = (line and (line.label or line.spec)) or ("Spec " .. tostring(idx))
    if line and line.setup and line.setup ~= "" and not string.find(label, line.setup, 1, true) then
        label = label .. " (" .. line.setup .. ")"
    end
    local tag = (idx == 1) and "Main: " or ("Off " .. tostring(idx - 1) .. ": ")
    return tag .. label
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
    SafeCall(cb, "SetSize", 20, 20)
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
UI.reopenButton = nil
UI.shownCloseTip = false
UI.reopenOffset = nil
UI.panelScale = 1.0
UI.dockSide = "RIGHT"

-- ============================================================================
-- C9: Unified Panel Visibility & Smart Docking Seam
-- ============================================================================

function UI:IsAuctionHouseOpen()
    if self.isAuctionHouseOpen then
        return true
    end
    if AuctionHouseFrame and type(AuctionHouseFrame.IsShown) == "function" then
        return AuctionHouseFrame:IsShown() and true or false
    end
    return false
end

function UI:SetPanelOpen(open, reason)
    if not self.initialized then
        self:Init()
    end
    local flag = open and true or false
    if self:IsAuctionHouseOpen() or reason == "force" then
        SetOption("panelOpen", flag)
    end
    if flag then
        self:Show()
    else
        self:Hide()
    end
    return flag
end

function UI:RequestScanFromLauncher()
    self:SetPanelOpen(true, "launcher")
    if self:IsAuctionHouseOpen() then
        return self:StartScan()
    end
    self:SetStatus("Open the Auction House to scan")
    return false, "Auction House is closed"
end

function UI:UpdateDocking()
    if not self.panel then
        return
    end
    SafeCall(self.panel, "ClearAllPoints")
    local ahOpen = self:IsAuctionHouseOpen()
    if ahOpen and AuctionHouseFrame then
        local uiWidth = (UIParent and SafeCall(UIParent, "GetWidth")) or 0
        local ahRight = SafeCall(AuctionHouseFrame, "GetRight") or 0
        local ahLeft = SafeCall(AuctionHouseFrame, "GetLeft") or 0
        local scale = 1.0
        local side = "RIGHT"

        if type(uiWidth) == "number" and uiWidth > 0 and type(ahRight) == "number" and ahRight > 0 then
            local availRight = uiWidth - ahRight - 8
            if availRight >= PANEL_WIDTH then
                scale = 1.0
                side = "RIGHT"
            elseif availRight >= MIN_DOCK_WIDTH then
                scale = math.max(MIN_PANEL_SCALE, availRight / PANEL_WIDTH)
                side = "RIGHT"
            elseif type(ahLeft) == "number" and ahLeft >= MIN_DOCK_WIDTH then
                scale = math.min(1.0, math.max(MIN_PANEL_SCALE, (ahLeft - 8) / PANEL_WIDTH))
                side = "LEFT"
            else
                scale = math.max(MIN_PANEL_SCALE, math.min(1.0, (uiWidth - 16) / (PANEL_WIDTH + 20)))
                side = "EDGE"
            end
        end

        SafeCall(self.panel, "SetScale", scale)
        self.panelScale = scale
        self.dockSide = side

        if side == "RIGHT" then
            SafeCall(self.panel, "SetPoint", "TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 6, 0)
        elseif side == "LEFT" then
            SafeCall(self.panel, "SetPoint", "TOPRIGHT", AuctionHouseFrame, "TOPLEFT", -6, 0)
        else
            SafeCall(self.panel, "SetPoint", "TOPRIGHT", UIParent, "TOPRIGHT", -4, -40)
        end

        local ahHeight = SafeCall(AuctionHouseFrame, "GetHeight")
        if type(ahHeight) == "number" and ahHeight >= 460 and ahHeight <= 680 then
            SafeCall(self.panel, "SetHeight", ahHeight)
        else
            SafeCall(self.panel, "SetHeight", PANEL_HEIGHT)
        end
        self.isDocked = true
    else
        SafeCall(self.panel, "SetScale", 1.0)
        SafeCall(self.panel, "SetPoint", "CENTER", UIParent, "CENTER", 0, 0)
        SafeCall(self.panel, "SetHeight", PANEL_HEIGHT)
        self.panelScale = 1.0
        self.dockSide = "CENTER"
        self.isDocked = false
    end
end

function UI:UpdateReopenButton()
    if not self.reopenButton then
        return
    end
    local ahOpen = self:IsAuctionHouseOpen()
    local panelShown = (self.panel and SafeCall(self.panel, "IsShown")) and true or false
    if ahOpen and not panelShown then
        SafeCall(self.reopenButton, "ClearAllPoints")
        if self.reopenOffset and type(self.reopenOffset.x) == "number" and type(self.reopenOffset.y) == "number" then
            SafeCall(self.reopenButton, "SetPoint", self.reopenOffset.point or "CENTER", UIParent, self.reopenOffset.relPoint or "CENTER", self.reopenOffset.x, self.reopenOffset.y)
        elseif AuctionHouseFrame then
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
    if not self._syncingFromSession and NS.Session and type(NS.Session.SetStatus) == "function" then
        self._syncingFromSession = true
        NS.Session:SetStatus(self.statusMessage)
        self._syncingFromSession = false
    end
end

function UI:SyncFromSession(st, reason)
    if self._syncingFromSession or type(st) ~= "table" then
        return
    end
    self._syncingFromSession = true
    self.rawListings = st.rawListings or {}
    self.results = st.results or {}
    self.selectedRow = st.selectedRow
    self.anyLoading = st.anyLoading and true or false
    self.lastStats = st.evalStats
    self.statusMessage = st.statusMessage or ""
    if self.statusText then
        SafeCall(self.statusText, "SetText", self.statusMessage)
    end
    if reason == "refresh" or reason == "complete" or reason == "cancelled" or reason == "purchased" then
        self:UpdateHeaderAndBanner()
        self:UpdateInfoStrip()
        self:RenderResults()
        self:UpdateActionButtons()
        self:UpdateFooter()
    elseif reason == "progress" or reason == "scanning" or reason == "error" or reason == "status" then
        self:UpdateActionButtons()
    end
    self._syncingFromSession = false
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

function UI:GetNormalizedScanMode()
    return NS.NormalizeScanMode({
        scanMode = GetOption("scanMode"),
        exactBuyoutsOnly = GetOption("exactBuyoutsOnly"),
        fastScan = GetOption("fastScan"),
    })
end

function UI:FormatTelemetryLine(specLine)
    if not (NS.ItemIntel and type(NS.ItemIntel.GetCharacterTelemetry) == "function") then
        return ""
    end
    local tel = NS.ItemIntel:GetCharacterTelemetry(specLine or tonumber(GetOption("specLine")) or 1)
    if type(tel) ~= "table" then
        return ""
    end
    local parts = {}
    if type(tel.bisPercent) == "number" and tel.bisPercent > 0 then
        parts[#parts + 1] = string.format("%.0f%% BiS", tel.bisPercent)
    end
    if type(tel.hit) == "table" and tel.hit.value ~= nil then
        local cap = tel.hit.cap
        parts[#parts + 1] = cap and string.format("Hit %.1f/%.0f%%", tonumber(tel.hit.value) or 0, tonumber(cap) or 0) or string.format("Hit %.1f%%", tonumber(tel.hit.value) or 0)
    end
    if type(tel.expertise) == "table" and tel.expertise.value ~= nil then
        local cap = tel.expertise.cap
        parts[#parts + 1] = cap and string.format("Exp %.1f/%.1f%%", tonumber(tel.expertise.value) or 0, tonumber(cap) or 0) or string.format("Exp %.1f%%", tonumber(tel.expertise.value) or 0)
    end
    if type(tel.defense) == "table" and tel.defense.value ~= nil then
        local cap = tel.defense.cap
        parts[#parts + 1] = cap and string.format("Def %d/%d", math.floor(tonumber(tel.defense.value) or 0), math.floor(tonumber(cap) or 0)) or string.format("Def %d", math.floor(tonumber(tel.defense.value) or 0))
    end
    return table.concat(parts, " · ")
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

    if self.telemetryText then
        local telLine = flb and self:FormatTelemetryLine(tonumber(GetOption("specLine")) or 1) or ""
        if telLine ~= "" then
            SafeCall(self.telemetryText, "SetText", "|cff9ec8ff" .. telLine .. "|r")
            SafeCall(self.telemetryText, "Show")
        else
            SafeCall(self.telemetryText, "SetText", "")
            SafeCall(self.telemetryText, "Hide")
        end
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
                SafeCall(self.controlsFrame, "SetPoint", "TOPLEFT", self.panel, "TOPLEFT", 10, -56)
                SafeCall(self.controlsFrame, "SetPoint", "TOPRIGHT", self.panel, "TOPRIGHT", -10, -56)
            end
        end
    end
end

function UI:FormatWishListSummaryText()
    if not (NS.Session and type(NS.Session.GetLastWishListSummary) == "function") then
        return nil
    end
    local s = NS.Session:GetLastWishListSummary()
    if type(s) ~= "table" or (s.total or 0) <= 0 then
        return nil
    end
    return string.format("WL: %d listed, %d over budget, %d not on AH", s.listed or 0, s.overBudget or 0, s.notListed or 0)
end

function UI:UpdateInfoStrip()
    if not self.infoStrip or not self.infoStripText then
        return
    end
    local parts = {}
    if NS.Session and type(NS.Session.GetStaleFilterHint) == "function" then
        local hint = NS.Session:GetStaleFilterHint(self:BuildScanOptions())
        if hint and hint ~= "" then
            parts[#parts + 1] = "|cffffc040" .. hint .. "|r"
        end
    end
    local wlText = self:FormatWishListSummaryText()
    if wlText then
        parts[#parts + 1] = "|cffffd100" .. wlText .. "|r"
    end
    if NS.Session and type(NS.Session.GetBasketPlan) == "function" then
        local basket = NS.Session:GetBasketPlan()
        if type(basket) == "table" and type(basket.items) == "table" and #basket.items > 0 then
            local count = #basket.items
            parts[#parts + 1] = string.format(
                "|cff66ddffBasket: %d %s · %s · +%.1f gain|r",
                count,
                count == 1 and "item" or "items",
                FormatCopper(basket.totalCost or 0),
                tonumber(basket.totalGain) or 0
            )
        end
    end

    if #parts > 0 then
        SafeCall(self.infoStripText, "SetText", table.concat(parts, "  |  "))
        SafeCall(self.infoStrip, "Show")
    else
        SafeCall(self.infoStripText, "SetText", "")
        SafeCall(self.infoStrip, "Hide")
    end
    self:UpdateTableAnchor()
end

function UI:UpdateTableAnchor()
    local expanded = (GetOption("showAdvancedFilters") == true)
    local topAnchor = (expanded and self.advancedPanel) or self.statusBar
    if not topAnchor then
        return
    end
    if self.infoStrip then
        SafeCall(self.infoStrip, "ClearAllPoints")
        SafeCall(self.infoStrip, "SetPoint", "TOPLEFT", topAnchor, "BOTTOMLEFT", 0, -2)
        SafeCall(self.infoStrip, "SetPoint", "TOPRIGHT", topAnchor, "BOTTOMRIGHT", 0, -2)
    end
    if self.tableHeader then
        SafeCall(self.tableHeader, "ClearAllPoints")
        local infoShown = self.infoStrip and SafeCall(self.infoStrip, "IsShown")
        if infoShown then
            SafeCall(self.tableHeader, "SetPoint", "TOPLEFT", self.infoStrip, "BOTTOMLEFT", 0, -2)
            SafeCall(self.tableHeader, "SetPoint", "TOPRIGHT", self.infoStrip, "BOTTOMRIGHT", 0, -2)
        else
            SafeCall(self.tableHeader, "SetPoint", "TOPLEFT", topAnchor, "BOTTOMLEFT", 0, -2)
            SafeCall(self.tableHeader, "SetPoint", "TOPRIGHT", topAnchor, "BOTTOMRIGHT", 0, -2)
        end
    end
end

function UI:UpdateAdvancedDrawer()
    local expanded = (GetOption("showAdvancedFilters") == true)
    if self.advancedPanel then
        if expanded then
            SafeCall(self.advancedPanel, "Show")
        else
            SafeCall(self.advancedPanel, "Hide")
        end
    end
    if self.advancedToggleButton then
        SafeCall(self.advancedToggleButton, "SetText", expanded and "Less -" or "More +")
    end
    self:UpdateTableAnchor()
    return expanded
end

function UI:ToggleAdvancedDrawer()
    local nextState = not (GetOption("showAdvancedFilters") == true)
    SetOption("showAdvancedFilters", nextState)
    return self:UpdateAdvancedDrawer()
end

function UI:UpdateSpecLineVisibility(profile)
    if not profile then
        profile = select(3, self:GetFLBAndProfile())
    end
    local lines = profile and profile.specLines
    local hasMultiSpec = (type(lines) == "table" and #lines >= 2)
    if self.specButton then
        if hasMultiSpec then
            SafeCall(self.specButton, "Show")
        else
            SafeCall(self.specButton, "Hide")
        end
    end
    if self.multiSpecCheck then
        if hasMultiSpec then
            SafeCall(self.multiSpecCheck, "Show")
            if self.multiSpecCheck.label then
                SafeCall(self.multiSpecCheck.label, "Show")
            end
        else
            SafeCall(self.multiSpecCheck, "Hide")
            if self.multiSpecCheck.label then
                SafeCall(self.multiSpecCheck.label, "Hide")
            end
        end
    end
    return hasMultiSpec
end

-- ============================================================================
-- C8: Data-Driven Filter Controls Module (replaces per-filter boilerplate)
-- ============================================================================

local FILTER_ORDER = { "specLine", "slotFilter", "minQuality", "lookAheadLevels", "scanMode", "detailLimit" }

local FILTER_DEFS = {
    specLine = {
        buttonKey = "specButton",
        columns = 1,
        getItems = function(_, profile)
            local lines = profile and profile.specLines
            if not lines or #lines <= 1 then
                return {}
            end
            local items = {}
            for i = 1, #lines do
                items[#items + 1] = { value = i, label = FormatSpecLineLabel(lines[i], i) }
            end
            return items
        end,
        getValue = function()
            return tonumber(GetOption("specLine")) or 1
        end,
        getTextAndState = function(_, profile)
            local lines = profile and profile.specLines
            local idx = tonumber(GetOption("specLine")) or 1
            if lines and #lines > 0 then
                if idx < 1 or idx > #lines then
                    idx = 1
                    SetOption("specLine", 1)
                end
                return FormatSpecLineLabel(lines[idx], idx), (#lines > 1)
            end
            return "Spec: Default", false
        end,
        onSelect = function(ui, val, profile)
            local lines = profile and profile.specLines
            local idx = tonumber(val) or 1
            if not lines or #lines == 0 or idx < 1 or idx > #lines then
                idx = 1
            end
            SetOption("specLine", idx)
            ui:UpdateFilterButton("specLine", profile)
            ui:UpdateHeaderAndBanner()
            ui:RefreshResults()
        end,
    },
    slotFilter = {
        buttonKey = "slotButton",
        columns = 2,
        getItems = function()
            local options = (NS.Char and NS.Char.GetSlotFilterOptions and NS.Char:GetSlotFilterOptions())
                or { { key = "ALL", label = "All Slots" } }
            local items = {}
            for i = 1, #options do
                items[#items + 1] = { value = options[i].key, label = options[i].label }
            end
            return items
        end,
        getValue = function()
            return GetOption("slotFilter") or "ALL"
        end,
        getTextAndState = function()
            local currentKey = GetOption("slotFilter") or "ALL"
            local options = (NS.Char and NS.Char.GetSlotFilterOptions and NS.Char:GetSlotFilterOptions())
                or { { key = "ALL", label = "All Slots" } }
            local label = "All Slots"
            for i = 1, #options do
                if options[i].key == currentKey then
                    label = options[i].label
                    break
                end
            end
            return "Slot: " .. label, true
        end,
        onSelect = function(ui, val)
            SetOption("slotFilter", val or "ALL")
            ui:UpdateFilterButton("slotFilter")
            ui:RefreshResults()
        end,
    },
    minQuality = {
        buttonKey = "qualityButton",
        columns = 1,
        getItems = function()
            local items = {}
            for i = 1, #QUALITY_OPTIONS do
                local opt = QUALITY_OPTIONS[i]
                items[#items + 1] = { value = opt.value, label = opt.label, hex = opt.hex }
            end
            return items
        end,
        getValue = function()
            return tonumber(GetOption("minQuality")) or 2
        end,
        getTextAndState = function()
            local current = tonumber(GetOption("minQuality")) or 2
            local chosen = QUALITY_OPTIONS[1]
            for i = 1, #QUALITY_OPTIONS do
                if QUALITY_OPTIONS[i].value == current then
                    chosen = QUALITY_OPTIONS[i]
                    break
                end
            end
            return "Min: |c" .. chosen.hex .. chosen.label .. "|r", true
        end,
        onSelect = function(ui, val)
            SetOption("minQuality", tonumber(val) or 2)
            ui:UpdateFilterButton("minQuality")
            ui:RefreshResults()
        end,
    },
    lookAheadLevels = {
        buttonKey = "lookAheadButton",
        columns = 1,
        getItems = function()
            local items = {}
            for i = 1, #LOOKAHEAD_STEPS do
                local step = LOOKAHEAD_STEPS[i]
                items[#items + 1] = {
                    value = step,
                    label = (step == 0) and "+0 lvls (Current)" or string.format("+%d lvls", step),
                }
            end
            return items
        end,
        getValue = function()
            return tonumber(GetOption("lookAheadLevels")) or 0
        end,
        getTextAndState = function()
            return string.format("Ahead: +%d lvls", tonumber(GetOption("lookAheadLevels")) or 0), true
        end,
        onSelect = function(ui, val, profile)
            local n = math.max(0, tonumber(val) or 0)
            SetOption("lookAheadLevels", n)
            ui:UpdateFilterButton("lookAheadLevels")
            ui:UpdateLevelInputs(profile)
            ui:RefreshResults()
        end,
    },
    scanMode = {
        buttonKey = "scanModeButton",
        columns = 1,
        getItems = function()
            return SCAN_MODE_OPTIONS
        end,
        getValue = function(ui)
            return ui:GetNormalizedScanMode()
        end,
        getTextAndState = function(ui)
            local mode = ui:GetNormalizedScanMode()
            local chosen = SCAN_MODE_OPTIONS[1]
            for i = 1, #SCAN_MODE_OPTIONS do
                if SCAN_MODE_OPTIONS[i].value == mode then
                    chosen = SCAN_MODE_OPTIONS[i]
                    break
                end
            end
            return "Mode: " .. chosen.shortLabel, true
        end,
        onSelect = function(ui, val)
            local normalized = NS.NormalizeScanMode(val)
            SetOption("scanMode", normalized)
            SetOption("fastScan", normalized == "FAST")
            SetOption("exactBuyoutsOnly", normalized == "EXACT")
            ui:UpdateFilterButton("scanMode")
            ui:UpdateFilterButton("detailLimit")
            ui:UpdateInfoStrip()
        end,
    },
    detailLimit = {
        buttonKey = "depthButton",
        columns = 1,
        getItems = function(ui)
            if ui:GetNormalizedScanMode() == "FAST" then
                return {}
            end
            return DEPTH_OPTIONS
        end,
        getValue = function()
            return tonumber(GetOption("detailLimit")) or 0
        end,
        getTextAndState = function(ui)
            local limit = tonumber(GetOption("detailLimit")) or 0
            local label = (limit <= 0) and "All" or tostring(limit)
            for i = 1, #DEPTH_OPTIONS do
                if DEPTH_OPTIONS[i].value == limit then
                    label = DEPTH_OPTIONS[i].shortLabel
                    break
                end
            end
            return "Depth: " .. label, (ui:GetNormalizedScanMode() ~= "FAST")
        end,
        onSelect = function(ui, val)
            local n = math.floor(tonumber(val) or 0)
            if n < 0 then
                n = 0
            end
            SetOption("detailLimit", n)
            ui:UpdateFilterButton("detailLimit")
        end,
    },
}

function UI:UpdateFilterButton(id, profile)
    local def = FILTER_DEFS[id]
    if not def then
        return
    end
    local btn = self[def.buttonKey]
    if not btn then
        return
    end
    if not profile and id == "specLine" then
        profile = select(3, self:GetFLBAndProfile())
    end
    local text, enabled = def.getTextAndState(self, profile)
    SafeCall(btn, "SetText", text)
    SetEnabledSafe(btn, enabled)
    if btn.arrowTex then
        SafeCall(btn.arrowTex, "SetAlpha", enabled and 1.0 or 0.4)
    end
end

function UI:UpdateAllFilterButtons(profile)
    if not profile then
        profile = select(3, self:GetFLBAndProfile())
    end
    for i = 1, #FILTER_ORDER do
        self:UpdateFilterButton(FILTER_ORDER[i], profile)
    end
    self:UpdateSpecLineVisibility(profile)
end

function UI:SelectFilterValue(id, value)
    local def = FILTER_DEFS[id]
    if not def then
        return false
    end
    local profile = select(3, self:GetFLBAndProfile())
    def.onSelect(self, value, profile)
    self:CloseDropdownMenu()
    return true
end

function UI:OpenFilterDropdown(id, anchorBtn)
    local def = FILTER_DEFS[id]
    if not def then
        return false
    end
    local profile = select(3, self:GetFLBAndProfile())
    local items = def.getItems(self, profile)
    if #items == 0 then
        return false
    end
    local current = def.getValue(self, profile)
    return self:OpenDropdownMenu(anchorBtn or self[def.buttonKey], items, current, function(val)
        UI:SelectFilterValue(id, val)
    end, def.columns)
end

function UI:OpenPresetsDropdown(anchorBtn)
    if type(NS.GetFilterPresets) ~= "function" then
        return false
    end
    local presets = NS.GetFilterPresets()
    if type(presets) ~= "table" or #presets == 0 then
        return false
    end
    local items = {}
    for i = 1, #presets do
        local p = presets[i]
        items[#items + 1] = {
            value = p.key,
            label = p.label or p.key,
        }
    end
    return self:OpenDropdownMenu(anchorBtn or self.presetsButton, items, nil, function(val)
        if type(NS.ApplyFilterPreset) == "function" then
            local ok, applied = NS.ApplyFilterPreset(val)
            if ok then
                UI:SyncControlsFromOptions()
                UI:RefreshResults()
                UI:SetStatus("Applied preset: " .. tostring((applied and applied.label) or val))
            end
        end
    end, 1)
end

function UI:UpdateSortButtons()
    local activeMode = GetOption("sortMode") or "PRICE"
    if self.sortButtons then
        for i = 1, #self.sortButtons do
            local info = self.sortButtons[i]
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
    if self.headerButtons then
        local sortHeaderIDs = { "buyout", "cpg", "gain" }
        for i = 1, #sortHeaderIDs do
            local hdrBtn = self.headerButtons[sortHeaderIDs[i]]
            if hdrBtn and hdrBtn.label and hdrBtn.baseText then
                if hdrBtn.sortMode == activeMode then
                    SafeCall(hdrBtn.label, "SetText", "|cffffd100" .. hdrBtn.baseText .. " *|r")
                else
                    SafeCall(hdrBtn.label, "SetText", hdrBtn.baseText)
                end
            end
        end
    end
end

function UI:UpdateBudgetInputs()
    local canAffordOnly = GetOption("canAffordOnly") == true
    if self.maxGoldEdit then
        if canAffordOnly then
            SafeCall(self.maxGoldEdit, "ClearFocus")
            SafeCall(self.maxGoldEdit, "SetEnabled", false)
            SafeCall(self.maxGoldEdit, "SetAlpha", 0.45)
        else
            SafeCall(self.maxGoldEdit, "SetEnabled", true)
            SafeCall(self.maxGoldEdit, "SetAlpha", 1.0)
        end
    end
    if self.maxGoldLbl then
        SafeCall(self.maxGoldLbl, "SetAlpha", canAffordOnly and 0.45 or 1.0)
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
        minLvl, maxLvl = NS.ComputeAutoLevelRange(playerLevel)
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
    local ahOpen = self:IsAuctionHouseOpen()
    local scanning = (NS.Session and NS.Session.IsScanning and NS.Session:IsScanning()) and true or false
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

    if self.exportAuctionatorButton then
        if IsAuctionatorAvailable() then
            SafeCall(self.exportAuctionatorButton, "Show")
            SetEnabledSafe(self.exportAuctionatorButton, #(self.results or {}) > 0)
        else
            SafeCall(self.exportAuctionatorButton, "Hide")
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
    self:UpdateAllFilterButtons(profile)

    if self.maxGoldEdit then
        SafeCall(self.maxGoldEdit, "SetText", tostring(tonumber(GetOption("maxGold")) or 0))
    end
    if self.minGainEdit then
        local optMinGain = GetOption("minGain")
        local displayGain = optMinGain
        if displayGain == nil then
            local flb = select(1, self:GetFLBAndProfile())
            displayGain = (flb and type(flb.UPGRADE_GAIN) == "number" and flb.UPGRADE_GAIN) or 0.05
        end
        SafeCall(self.minGainEdit, "SetText", tostring(displayGain))
    end
    if self.dedupeCheck then
        SafeCall(self.dedupeCheck, "SetChecked", GetOption("dedupeByItem") ~= false)
    end
    if self.canAffordCheck then
        SafeCall(self.canAffordCheck, "SetChecked", GetOption("canAffordOnly") == true)
    end
    if self.multiSpecCheck then
        SafeCall(self.multiSpecCheck, "SetChecked", GetOption("multiSpec") == true)
    end

    self:UpdateBudgetInputs()
    self:UpdateLevelInputs(profile)
    self:UpdateSortButtons()
    self:UpdateSpecLineVisibility(profile)
    self:UpdateAdvancedDrawer()
    self:UpdateInfoStrip()
    self:UpdateActionButtons()
end

function UI:SetSortMode(mode)
    SetOption("sortMode", mode)
    self:UpdateSortButtons()
    self:RefreshResults()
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
        elseif not inCombat then
            SafeCall(self, "SetPropagateKeyboardInput", true)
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
        elseif isSelected then
            SafeCall(btn.label, "SetText", "|cffffd100> " .. text .. "|r")
        else
            SafeCall(btn.label, "SetText", "  " .. text)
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
-- Scan & Evaluation Pipeline
-- ============================================================================

function UI:BuildScanOptions()
    local _, _, profile = self:GetFLBAndProfile()
    return NS.ResolveScanOptions({
        playerLevel = (profile and profile.level) or (UnitLevel and UnitLevel("player")) or 60,
    })
end

function UI:BuildEvalOptions()
    return NS.ResolveEvalOptions()
end

function UI:StartScan()
    if not self.initialized then
        self:Init()
    end
    if not self:IsAuctionHouseOpen() then
        self:SetStatus("Open the Auction House to scan")
        return false, "Auction House is closed"
    end
    local flb, reason = self:GetFLBAndProfile()
    if not flb then
        local msg = reason or "ForeverLevelingBiS (v4+) is required"
        self:SetStatus(msg)
        return false, msg
    end
    if not (NS.Session and NS.Session.StartBrowseScan) then
        self:SetStatus("Session module not loaded.")
        return false, "Session unavailable"
    end
    self:CloseDropdownMenu()
    local started, errMsg = NS.Session:StartBrowseScan(self:BuildScanOptions())
    self:UpdateActionButtons()
    return started, errMsg
end

function UI:StartWishListScan()
    if not self.initialized then
        self:Init()
    end
    if not self:IsAuctionHouseOpen() then
        self:SetStatus("Open the Auction House to scan")
        return false, "Auction House is closed"
    end
    local flb, reason = self:GetFLBAndProfile()
    if not flb then
        local msg = reason or "ForeverLevelingBiS (v4+) is required"
        self:SetStatus(msg)
        return false, msg
    end
    if not (NS.Session and NS.Session.StartWishListScan) then
        self:SetStatus("Session module not loaded.")
        return false, "Session unavailable"
    end
    self:CloseDropdownMenu()
    local started, errMsg = NS.Session:StartWishListScan(self:BuildScanOptions())
    self:UpdateActionButtons()
    return started, errMsg
end

function UI:RefreshResults()
    if not self.initialized then
        self:Init()
    end
    self:UpdateHeaderAndBanner()
    if NS.Session and type(NS.Session.RefreshResults) == "function" then
        if self.rawListings ~= NS.Session:GetRawListings() and type(NS.Session.SetRawListings) == "function" then
            NS.Session:SetRawListings(self.rawListings or {})
        end
        NS.Session:RefreshResults(self:BuildEvalOptions())
        return
    end
    self:UpdateInfoStrip()
    self:RenderResults()
    self:UpdateFooter()
end

-- ============================================================================
-- Rich Tooltips, Row Interactions & Safe Buying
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
    local gainLabel = (row.pctGain and row.pctGain > 0)
        and string.format("+%.2f (%.1f%%)", gainVal, row.pctGain)
        or string.format("+%.2f", gainVal)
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

    -- Equipped comparison
    if row.isEmptySlot then
        SafeCall(GameTooltip, "AddDoubleLine", "Currently Equipped:", "Empty Slot", 0.75, 0.75, 0.75, 0.4, 1.0, 0.4)
    elseif row.equippedLink then
        local eqLabel = row.equippedLink
        if type(row.equippedScore) == "number" then
            eqLabel = eqLabel .. string.format(" (score %.1f)", row.equippedScore)
        end
        SafeCall(GameTooltip, "AddDoubleLine", "Currently Equipped:", eqLabel, 0.75, 0.75, 0.75, 1.0, 1.0, 1.0)
    end

    -- Market & Session Price Delta
    if type(row.marketPriceCopper) == "number" and row.marketPriceCopper > 0 then
        local pct = tonumber(row.marketDeltaPct) or 0
        local ageStr = (type(row.marketAgeDays) == "number") and string.format(" (%dd old)", row.marketAgeDays) or ""
        local colorR, colorG, colorB = (pct <= 0) and 0.3 or 1.0, (pct <= 0) and 1.0 or 0.45, 0.3
        SafeCall(
            GameTooltip,
            "AddDoubleLine",
            "vs Market:",
            string.format("%s (%+d%%)%s", FormatCopper(row.marketPriceCopper), pct, ageStr),
            0.7, 0.9, 1.0, colorR, colorG, colorB
        )
    end
    if type(row.prevPriceCopper) == "number" and type(row.priceDeltaCopper) == "number" then
        local sign = row.priceDeltaCopper < 0 and "-" or (row.priceDeltaCopper > 0 and "+" or "")
        local deltaText = (row.priceDeltaCopper == 0)
            and "unchanged"
            or (sign .. FormatCopper(math.abs(row.priceDeltaCopper)))
        SafeCall(GameTooltip, "AddDoubleLine", "Last Scan:", FormatCopper(row.prevPriceCopper) .. " (" .. deltaText .. ")", 0.75, 0.75, 0.75, 0.9, 0.9, 0.9)
    end

    -- Multi-spec breakdown
    if type(row.specGains) == "table" and #row.specGains > 0 then
        SafeCall(GameTooltip, "AddLine", "Spec Gains:", 0.85, 0.85, 1.0)
        for i = 1, #row.specGains do
            local sg = row.specGains[i]
            if sg and type(sg.gain) == "number" then
                local star = (row.bestSlotSpecs and row.bestSlotSpecs[sg.index]) and " *" or ""
                SafeCall(
                    GameTooltip,
                    "AddDoubleLine",
                    "  " .. tostring(sg.label or ("Spec " .. i)) .. star,
                    string.format("%+.2f", sg.gain),
                    0.8, 0.8, 0.8,
                    sg.gain > 0 and 0.2 or 0.7, sg.gain > 0 and 1.0 or 0.7, sg.gain > 0 and 0.2 or 0.7
                )
            end
        end
    end

    -- Wish List metadata
    if row.isWishList then
        local wlLine = "* Wish List"
        if row.wishListName and row.wishListName ~= "" then
            wlLine = wlLine .. ": " .. row.wishListName
        end
        if row.wishListAccount then
            wlLine = wlLine .. " [Account]"
        end
        if row.wishListBy and row.wishListBy ~= "" then
            wlLine = wlLine .. " (added by " .. row.wishListBy .. ")"
        end
        SafeCall(GameTooltip, "AddLine", wlLine, 1.0, 0.82, 0.0)
    end

    -- Vendor warning (rep-safe) & alternative sources
    if row.vendorPrice and row.buyoutCopper and row.vendorPrice < row.buyoutCopper and not row.vendorRepBlocked then
        SafeCall(GameTooltip, "AddLine", "! Vendor sells cheaper: " .. FormatCopper(row.vendorPrice), 1.0, 0.5, 0.0)
    elseif row.vendorRepBlocked and row.vendorRepText then
        SafeCall(GameTooltip, "AddLine", "Vendor gated: " .. row.vendorRepText, 0.7, 0.7, 0.7)
    end

    if type(row.sourceAlternatives) == "table" and #row.sourceAlternatives > 0 then
        local shown = 0
        for i = 1, #row.sourceAlternatives do
            local alt = row.sourceAlternatives[i]
            if alt and alt.text and alt.kind ~= "vendor" and shown < 3 then
                SafeCall(GameTooltip, "AddLine", "Also from " .. tostring(alt.kind) .. ": " .. alt.text, 0.75, 0.85, 0.95)
                shown = shown + 1
            end
        end
    end

    if row.isEstimate then
        SafeCall(GameTooltip, "AddLine", "Click row to fetch exact buyout & auction ID.", 0.7, 0.85, 1.0)
    end
    SafeCall(GameTooltip, "AddLine", "Shift-click: Link | Ctrl-click: DressUp | Right-click: Ignore", 0.55, 0.55, 0.60)
    SafeCall(GameTooltip, "Show")
end

function UI:ResolveEstimatedRow(row)
    if not row or not row.itemKey then
        return
    end
    if not (NS.PurchaseFlow and type(NS.PurchaseFlow.ResolveRow) == "function") then
        return
    end

    self.fetchingDetails = true
    self:SetStatus("Fetching exact buyout for " .. tostring(row.name or "item") .. "...")
    self:UpdateFooter()

    local evalOpts = self:BuildEvalOptions()
    local started, errMsg = NS.PurchaseFlow:ResolveRow(row, {
        isAuctionHouseOpen = self:IsAuctionHouseOpen(),
        maxBudgetCopper = evalOpts and evalOpts.maxBudgetCopper or 0,
        onResult = function(outcome)
            UI.fetchingDetails = false
            if (outcome.status == "exact" or outcome.status == "over_budget") and outcome.row then
                if NS.Session and type(NS.Session.ReplaceExactListing) == "function" then
                    NS.Session:ReplaceExactListing(row, outcome.row, {
                        dedupeByItem = GetOption("dedupeByItem") ~= false,
                    })
                end
                UI:SetStatus(outcome.message or ("Exact buyout: " .. tostring(row.name or "Item")))
            else
                UI:SetStatus(outcome.message or ("No active buyout listings found for " .. tostring(row.name or "item") .. "."))
                UI:UpdateFooter()
            end
        end,
    })

    if not started then
        self.fetchingDetails = false
        self:SetStatus(errMsg or "Unable to fetch item details.")
        self:UpdateFooter()
    end
end

function UI:HandleRowClick(row, button)
    if not row then
        return
    end
    local shiftDown = (type(IsShiftKeyDown) == "function" and IsShiftKeyDown()) and true or false
    local ctrlDown = (type(IsControlKeyDown) == "function" and IsControlKeyDown()) and true or false

    if button == "RightButton" then
        if type(NS.IgnoreItem) == "function" then
            local key = row.itemKey or row.itemLink or row.itemID
            NS.IgnoreItem(key, shiftDown)
            local modeLabel = shiftDown and "Snoozed for session" or "Ignored"
            self:RefreshResults()
            self:SetStatus(string.format("%s: %s (type /fau clearignore to undo)", modeLabel, tostring(row.name or "item")))
        end
        return
    end

    if shiftDown and row.itemLink and type(ChatEdit_InsertLink) == "function" then
        ChatEdit_InsertLink(row.itemLink)
        return
    end
    if ctrlDown and row.itemLink and type(DressUpItemLink) == "function" then
        DressUpItemLink(row.itemLink)
        return
    end

    self:SelectRow(row)
end

function UI:SelectRow(row)
    self.selectedRow = row
    if NS.Session and type(NS.Session.SetSelectedRow) == "function" then
        self._syncingFromSession = true
        NS.Session:SetSelectedRow(row)
        self._syncingFromSession = false
    end
    self:UpdateRowHighlights()
    self:UpdateFooter()

    if not row or not row.itemKey then
        return
    end

    local scanning = (NS.Session and NS.Session.IsScanning and NS.Session:IsScanning()) and true or false
    if self:IsAuctionHouseOpen() and not scanning then
        if row.isEstimate or not row.auctionID then
            self:ResolveEstimatedRow(row)
        elseif NS.PurchaseFlow and type(NS.PurchaseFlow.FocusInAuctionHouse) == "function" then
            NS.PurchaseFlow:FocusInAuctionHouse(row)
        end
    end
end

function UI:RequestBuy(row)
    local target = row or self.selectedRow
    if not (NS.PurchaseFlow and type(NS.PurchaseFlow.RequestBuy) == "function") then
        self:SetStatus("Purchase module unavailable.")
        return false
    end
    local displayName = target and (target.itemLink or ColorizeQuality(target.name or ("Item #" .. tostring(target.itemID or "?")), target.quality)) or nil
    local priceText = (target and target.buyoutCopper) and FormatCopper(target.buyoutCopper) or nil
    local shown = NS.PurchaseFlow:RequestBuy(target, {
        isAuctionHouseOpen = self:IsAuctionHouseOpen(),
        displayName = displayName,
        priceText = priceText,
        onNeedResolve = function(r)
            UI:ResolveEstimatedRow(r)
        end,
        onPurchased = function(auctionID)
            if NS.Session and type(NS.Session.RemovePurchasedAuction) == "function" then
                NS.Session:RemovePurchasedAuction(auctionID)
            end
        end,
        onError = function(msg)
            if msg and msg ~= "" then
                UI:SetStatus(msg)
            end
        end,
    })
    return shown and true or false
end

function UI:AcquireRow(index)
    local rowFrame = self.rowPool[index]
    if rowFrame then
        return rowFrame
    end

    rowFrame = CreateFrame("Button", nil, self.scrollChild)
    SafeCall(rowFrame, "SetSize", ROW_WIDTH, ROW_HEIGHT)
    SafeCall(rowFrame, "SetPoint", "TOPLEFT", self.scrollChild, "TOPLEFT", 0, -((index - 1) * ROW_HEIGHT))
    SafeCall(rowFrame, "RegisterForClicks", "LeftButtonUp", "RightButtonUp")

    if type(rowFrame.CreateTexture) == "function" then
        local bg = rowFrame:CreateTexture(nil, "BACKGROUND")
        SafeCall(bg, "SetAllPoints", rowFrame)
        SafeCall(bg, "SetColorTexture", (index % 2 == 0) and 1 or 0, (index % 2 == 0) and 1 or 0, (index % 2 == 0) and 1 or 0, (index % 2 == 0) and 0.04 or 0.0)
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
    SafeCall(nameText, "SetPoint", "LEFT", rowFrame, "LEFT", 25, 0)
    SafeCall(nameText, "SetWidth", 146)
    SafeCall(nameText, "SetWordWrap", false)
    rowFrame.nameText = nameText

    local levelText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "CENTER")
    SafeCall(levelText, "SetPoint", "LEFT", rowFrame, "LEFT", 174, 0)
    SafeCall(levelText, "SetWidth", 26)
    rowFrame.levelText = levelText

    local slotText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(slotText, "SetPoint", "LEFT", rowFrame, "LEFT", 203, 0)
    SafeCall(slotText, "SetWidth", 62)
    SafeCall(slotText, "SetWordWrap", false)
    rowFrame.slotText = slotText

    local gainText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "RIGHT")
    SafeCall(gainText, "SetPoint", "LEFT", rowFrame, "LEFT", 268, 0)
    SafeCall(gainText, "SetWidth", 54)
    rowFrame.gainText = gainText

    local buyoutText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "RIGHT")
    SafeCall(buyoutText, "SetPoint", "LEFT", rowFrame, "LEFT", 325, 0)
    SafeCall(buyoutText, "SetWidth", 82)
    rowFrame.buyoutText = buyoutText

    local cpgText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "RIGHT")
    SafeCall(cpgText, "SetPoint", "LEFT", rowFrame, "LEFT", 410, 0)
    SafeCall(cpgText, "SetWidth", 52)
    rowFrame.cpgText = cpgText

    local badgeText = CreateLabel(rowFrame, "GameFontHighlightSmall", "", "CENTER")
    SafeCall(badgeText, "SetPoint", "LEFT", rowFrame, "LEFT", 465, 0)
    SafeCall(badgeText, "SetWidth", 48)
    rowFrame.badgeText = badgeText

    SafeCall(rowFrame, "SetScript", "OnEnter", function(self)
        UI:ShowRowTooltip(self)
    end)
    SafeCall(rowFrame, "SetScript", "OnLeave", function()
        if GameTooltip then
            SafeCall(GameTooltip, "Hide")
        end
    end)
    SafeCall(rowFrame, "SetScript", "OnClick", function(self, button)
        if self.rowData then
            UI:HandleRowClick(self.rowData, button)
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
    local ahOpen = self:IsAuctionHouseOpen()
    local scanning = (NS.Session and NS.Session.IsScanning and NS.Session:IsScanning()) and true or false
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

    local money = GetPlayerMoney()
    local canAffordOnly = (GetOption("canAffordOnly") == true)
    local source = self.results or {}
    local displayRows = {}
    for i = 1, #source do
        local r = source[i]
        if (not canAffordOnly) or money <= 0 or ((tonumber(r.buyoutCopper) or 0) <= money) then
            displayRows[#displayRows + 1] = r
        end
    end

    local basketSet = {}
    if NS.Session and type(NS.Session.GetBasketPlan) == "function" then
        local basket = NS.Session:GetBasketPlan()
        if type(basket) == "table" and type(basket.items) == "table" then
            for i = 1, #basket.items do
                basketSet[basket.items[i]] = true
            end
        end
    end

    local count = #displayRows
    for i = 1, count do
        local row = displayRows[i]
        local rowFrame = self:AcquireRow(i)
        rowFrame.rowData = row

        local unaffordable = (money > 0 and (tonumber(row.buyoutCopper) or 0) > money)
        rowFrame.isUnaffordable = unaffordable
        rowFrame.inBasket = basketSet[row] and true or false
        SafeCall(rowFrame, "SetAlpha", unaffordable and 0.50 or 1.0)

        SafeCall(rowFrame.icon, "SetTexture", row.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        SafeCall(rowFrame.nameText, "SetText", ColorizeQuality(row.name or ("Item #" .. tostring(row.itemID or "?")), row.quality))
        SafeCall(rowFrame.levelText, "SetText", (row.reqLevel and row.reqLevel > 0) and tostring(row.reqLevel) or "-")
        SafeCall(rowFrame.slotText, "SetText", row.slotLabel or row.equipLoc or "")

        local gainVal = tonumber(row.gain) or 0
        local gainColor = row.isLater and "|cff33ccff" or "|cff00ff00"
        SafeCall(rowFrame.gainText, "SetText", string.format("%s+%.2f|r", gainColor, gainVal))

        local buyoutStr = FormatCopper(row.buyoutCopper)
        if row.isEstimate then
            buyoutStr = "~" .. buyoutStr
        end
        if unaffordable then
            buyoutStr = "|cffff5555" .. buyoutStr .. "|r"
        end
        SafeCall(rowFrame.buyoutText, "SetText", buyoutStr)
        SafeCall(rowFrame.cpgText, "SetText", FormatCostPerGain(row.costPerGain))

        local badges = ""
        if row.isWishList then
            badges = badges .. "|cffffd100*|r"
        end
        if row.vendorPrice and row.buyoutCopper and row.vendorPrice < row.buyoutCopper and not row.vendorRepBlocked then
            badges = badges .. "|cffff8000!|r"
        end
        if row.isBestForSlot then
            badges = badges .. "|cff66ff66+|r"
        end
        if basketSet[row] then
            badges = badges .. "|cff66ddffB|r"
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
            elseif canAffordOnly and #source > 0 then
                SafeCall(self.emptyText, "SetText", "No affordable upgrades match your current gold.")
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
    SafeCall(title, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 44, -8)
    self.titleText = title

    local closeBtn = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    SafeCall(closeBtn, "SetPoint", "TOPRIGHT", panel, "TOPRIGHT", -4, -4)
    SafeCall(closeBtn, "SetScript", "OnClick", function()
        if UI:IsAuctionHouseOpen() and not UI.shownCloseTip then
            UI.shownCloseTip = true
            if NS.Print then
                NS.Print("Panel hidden. Click the Upgrades button on the Auction House, the minimap icon, or type /fau to reopen.")
            end
        end
        UI:SetPanelOpen(false, "close")
    end)
    self.closeButton = closeBtn

    local summary = CreateLabel(panel, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(summary, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 44, -25)
    SafeCall(summary, "SetWidth", PANEL_WIDTH - 80)
    self.summaryText = summary

    local telemetry = CreateLabel(panel, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(telemetry, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 44, -39)
    SafeCall(telemetry, "SetWidth", PANEL_WIDTH - 80)
    SafeCall(telemetry, "Hide")
    self.telemetryText = telemetry

    -- Missing FLB Banner
    local banner = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(banner, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 10, -56)
    SafeCall(banner, "SetPoint", "TOPRIGHT", panel, "TOPRIGHT", -10, -56)
    SafeCall(banner, "SetHeight", 40)
    SetBackdropSafe(banner, BACKDROP_BOX, 0.28, 0.20, 0.02, 0.94, 0.95, 0.78, 0.15, 1.0)
    local bannerText = CreateLabel(banner, "GameFontNormalSmall", "", "LEFT")
    SafeCall(bannerText, "SetPoint", "TOPLEFT", banner, "TOPLEFT", 8, -6)
    SafeCall(bannerText, "SetPoint", "BOTTOMRIGHT", banner, "BOTTOMRIGHT", -8, 6)
    SafeCall(bannerText, "SetTextColor", 1.0, 0.85, 0.15)
    SafeCall(banner, "Hide")
    self.banner = banner
    self.bannerText = bannerText

    -- Primary Controls Bar (compact 2-row everyday-first toolbar)
    local controls = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(controls, "SetPoint", "TOPLEFT", panel, "TOPLEFT", 10, -56)
    SafeCall(controls, "SetPoint", "TOPRIGHT", panel, "TOPRIGHT", -10, -56)
    SafeCall(controls, "SetHeight", 64)
    SetBackdropSafe(controls, BACKDROP_BOX, 0.09, 0.09, 0.12, 0.90, 0.30, 0.30, 0.36, 0.9)
    self.controlsFrame = controls

    -- Row 1: Slot | Max Gold | Ahead | Spec (auto-hides when <= 1 spec line)
    self.slotButton = CreateDropdownButton(controls, 144, 22, "Slot: All Slots", function(btn)
        UI:OpenFilterDropdown("slotFilter", btn)
    end)
    SafeCall(self.slotButton, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 6, -6)

    local maxGoldLbl = CreateLabel(controls, "GameFontHighlightSmall", "Max Gold:", "LEFT")
    SafeCall(maxGoldLbl, "SetPoint", "LEFT", self.slotButton, "RIGHT", 8, 0)
    self.maxGoldLbl = maxGoldLbl
    self.maxGoldEdit = CreateNumericEditBox(controls, 50, 20, 7)
    SafeCall(self.maxGoldEdit, "SetPoint", "LEFT", maxGoldLbl, "RIGHT", 4, 0)
    local function commitMaxGold(editBox)
        local val = tonumber(SafeCall(editBox, "GetText"))
        if not val or val < 0 then
            val = 0
        end
        val = math.floor(val * 10000 + 0.5) / 10000
        SetOption("maxGold", val)
        SafeCall(editBox, "SetText", tostring(val))
        UI:UpdateInfoStrip()
        UI:RefreshResults()
    end
    SafeCall(self.maxGoldEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMaxGold(self)
    end)
    SafeCall(self.maxGoldEdit, "SetScript", "OnEditFocusLost", commitMaxGold)

    self.lookAheadButton = CreateDropdownButton(controls, 114, 22, "Ahead: +0 lvls", function(btn)
        UI:OpenFilterDropdown("lookAheadLevels", btn)
    end)
    SafeCall(self.lookAheadButton, "SetPoint", "LEFT", self.maxGoldEdit, "RIGHT", 8, 0)

    self.specButton = CreateDropdownButton(controls, 136, 22, "Spec: Default", function(btn)
        UI:OpenFilterDropdown("specLine", btn)
    end)
    SafeCall(self.specButton, "SetPoint", "TOPRIGHT", controls, "TOPRIGHT", -6, -6)

    -- Row 2: Scan Upgrades | Wish List | Cancel | Can Afford | More + / Less -
    self.scanButton = CreateSmallButton(controls, 106, 22, "Scan Upgrades", function()
        UI:StartScan()
    end)
    SafeCall(self.scanButton, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 6, -34)

    self.wishListButton = CreateSmallButton(controls, 74, 22, "Wish List", function()
        UI:StartWishListScan()
    end)
    SafeCall(self.wishListButton, "SetPoint", "LEFT", self.scanButton, "RIGHT", 4, 0)

    self.cancelButton = CreateSmallButton(controls, 56, 22, "Cancel", function()
        if NS.Session and type(NS.Session.CancelScan) == "function" then
            NS.Session:CancelScan()
        elseif NS.Scanner and NS.Scanner.Cancel then
            NS.Scanner:Cancel()
        end
    end)
    SafeCall(self.cancelButton, "SetPoint", "LEFT", self.wishListButton, "RIGHT", 4, 0)
    SafeCall(self.cancelButton, "Hide")

    self.canAffordCheck = CreateCheckOption(controls, "Can Afford", function(checked)
        SetOption("canAffordOnly", checked)
        UI:UpdateBudgetInputs()
        UI:UpdateInfoStrip()
        UI:RefreshResults()
    end)
    SafeCall(self.canAffordCheck, "SetPoint", "TOPLEFT", controls, "TOPLEFT", 256, -35)

    self.advancedToggleButton = CreateSmallButton(controls, 76, 22, "More +", function()
        UI:ToggleAdvancedDrawer()
    end)
    SafeCall(self.advancedToggleButton, "SetPoint", "TOPRIGHT", controls, "TOPRIGHT", -6, -34)

    -- Compact Status Strip (dedicated line directly below controls)
    local statusBar = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(statusBar, "SetPoint", "TOPLEFT", controls, "BOTTOMLEFT", 0, -2)
    SafeCall(statusBar, "SetPoint", "TOPRIGHT", controls, "BOTTOMRIGHT", 0, -2)
    SafeCall(statusBar, "SetHeight", 18)
    SetBackdropSafe(statusBar, BACKDROP_BOX, 0.08, 0.08, 0.10, 0.90, 0.28, 0.28, 0.34, 0.9)
    self.statusBar = statusBar

    self.statusText = CreateLabel(statusBar, "GameFontHighlightSmall", "Open the Auction House to scan", "LEFT")
    SafeCall(self.statusText, "SetPoint", "LEFT", statusBar, "LEFT", 8, 0)
    SafeCall(self.statusText, "SetPoint", "RIGHT", statusBar, "RIGHT", -8, 0)
    SafeCall(self.statusText, "SetWordWrap", false)

    -- Collapsible Advanced Filters Drawer (hidden by default)
    local advancedPanel = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(advancedPanel, "SetPoint", "TOPLEFT", statusBar, "BOTTOMLEFT", 0, -2)
    SafeCall(advancedPanel, "SetPoint", "TOPRIGHT", statusBar, "BOTTOMRIGHT", 0, -2)
    SafeCall(advancedPanel, "SetHeight", 86)
    SetBackdropSafe(advancedPanel, BACKDROP_BOX, 0.07, 0.07, 0.10, 0.92, 0.28, 0.28, 0.36, 0.9)
    SafeCall(advancedPanel, "Hide")
    self.advancedPanel = advancedPanel

    -- Adv Row 1: Auto Lvl | Min | Max | Quality | Dedupe
    self.autoLevelCheck = CreateCheckOption(advancedPanel, "Auto Lvl", function(checked)
        SetOption("autoLevel", checked)
        UI:UpdateLevelInputs(select(3, UI:GetFLBAndProfile()))
    end)
    SafeCall(self.autoLevelCheck, "SetPoint", "TOPLEFT", advancedPanel, "TOPLEFT", 6, -6)

    local minLvlLbl = CreateLabel(advancedPanel, "GameFontHighlightSmall", "Min:", "LEFT")
    SafeCall(minLvlLbl, "SetPoint", "TOPLEFT", advancedPanel, "TOPLEFT", 84, -11)
    self.minLevelEdit = CreateNumericEditBox(advancedPanel, 34, 20, 3)
    SafeCall(self.minLevelEdit, "SetPoint", "LEFT", minLvlLbl, "RIGHT", 4, 0)
    local function commitMinLevel(editBox)
        local val = math.floor(tonumber(SafeCall(editBox, "GetText")) or 1)
        val = math.max(1, math.min(60, val))
        local currentMax = math.max(1, math.min(60, math.floor(tonumber(GetOption("manualMaxLevel")) or 60)))
        if val > currentMax then
            currentMax = val
            SetOption("manualMaxLevel", currentMax)
            SafeCall(UI.maxLevelEdit, "SetText", tostring(currentMax))
        end
        SetOption("manualMinLevel", val)
        SafeCall(editBox, "SetText", tostring(val))
    end
    SafeCall(self.minLevelEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMinLevel(self)
    end)
    SafeCall(self.minLevelEdit, "SetScript", "OnEditFocusLost", commitMinLevel)

    local maxLvlLbl = CreateLabel(advancedPanel, "GameFontHighlightSmall", "Max:", "LEFT")
    SafeCall(maxLvlLbl, "SetPoint", "LEFT", self.minLevelEdit, "RIGHT", 6, 0)
    self.maxLevelEdit = CreateNumericEditBox(advancedPanel, 34, 20, 3)
    SafeCall(self.maxLevelEdit, "SetPoint", "LEFT", maxLvlLbl, "RIGHT", 4, 0)
    local function commitMaxLevel(editBox)
        local val = math.floor(tonumber(SafeCall(editBox, "GetText")) or 60)
        val = math.max(1, math.min(60, val))
        local currentMin = math.max(1, math.min(60, math.floor(tonumber(GetOption("manualMinLevel")) or 1)))
        if val < currentMin then
            currentMin = val
            SetOption("manualMinLevel", currentMin)
            SafeCall(UI.minLevelEdit, "SetText", tostring(currentMin))
        end
        SetOption("manualMaxLevel", val)
        SafeCall(editBox, "SetText", tostring(val))
    end
    SafeCall(self.maxLevelEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMaxLevel(self)
    end)
    SafeCall(self.maxLevelEdit, "SetScript", "OnEditFocusLost", commitMaxLevel)

    self.qualityButton = CreateDropdownButton(advancedPanel, 146, 22, "Min: Uncommon+", function(btn)
        UI:OpenFilterDropdown("minQuality", btn)
    end)
    SafeCall(self.qualityButton, "SetPoint", "LEFT", self.maxLevelEdit, "RIGHT", 10, 0)

    self.dedupeCheck = CreateCheckOption(advancedPanel, "Dedupe", function(checked)
        SetOption("dedupeByItem", checked)
        UI:RefreshResults()
    end)
    SafeCall(self.dedupeCheck, "SetPoint", "LEFT", self.qualityButton, "RIGHT", 10, 0)

    -- Adv Row 2: Mode | Depth | Min Gain | Multi-Spec (auto-hides when <= 1 spec line)
    self.scanModeButton = CreateDropdownButton(advancedPanel, 128, 22, "Mode: Balanced", function(btn)
        UI:OpenFilterDropdown("scanMode", btn)
    end)
    SafeCall(self.scanModeButton, "SetPoint", "TOPLEFT", advancedPanel, "TOPLEFT", 6, -34)

    self.depthButton = CreateDropdownButton(advancedPanel, 108, 22, "Depth: All", function(btn)
        UI:OpenFilterDropdown("detailLimit", btn)
    end)
    SafeCall(self.depthButton, "SetPoint", "LEFT", self.scanModeButton, "RIGHT", 6, 0)

    local minGainLbl = CreateLabel(advancedPanel, "GameFontHighlightSmall", "Min Gain:", "LEFT")
    SafeCall(minGainLbl, "SetPoint", "LEFT", self.depthButton, "RIGHT", 10, 0)
    self.minGainEdit = CreateNumericEditBox(advancedPanel, 46, 20, 6)
    SafeCall(self.minGainEdit, "SetPoint", "LEFT", minGainLbl, "RIGHT", 4, 0)
    local function commitMinGain(editBox)
        local raw = tostring(SafeCall(editBox, "GetText") or "")
        local trimmed = raw:match("^%s*(.-)%s*$")
        local val = (trimmed ~= "") and tonumber(trimmed) or nil
        if val == nil or val < 0 then
            SetOption("minGain", nil)
            local flb = select(1, UI:GetFLBAndProfile())
            local fallback = (flb and type(flb.UPGRADE_GAIN) == "number" and flb.UPGRADE_GAIN) or 0.05
            SafeCall(editBox, "SetText", tostring(fallback))
        else
            SetOption("minGain", val)
            SafeCall(editBox, "SetText", tostring(val))
        end
        UI:RefreshResults()
    end
    SafeCall(self.minGainEdit, "SetScript", "OnEnterPressed", function(self)
        SafeCall(self, "ClearFocus")
        commitMinGain(self)
    end)
    SafeCall(self.minGainEdit, "SetScript", "OnEditFocusLost", commitMinGain)

    self.multiSpecCheck = CreateCheckOption(advancedPanel, "Multi-Spec", function(checked)
        SetOption("multiSpec", checked)
        UI:RefreshResults()
    end)
    SafeCall(self.multiSpecCheck, "SetPoint", "LEFT", self.minGainEdit, "RIGHT", 10, 0)

    -- Adv Row 3: Presets | Sort buttons | Send to Auctionator (right-aligned)
    self.presetsButton = CreateDropdownButton(advancedPanel, 84, 20, "Presets", function(btn)
        UI:OpenPresetsDropdown(btn)
    end)
    SafeCall(self.presetsButton, "SetPoint", "TOPLEFT", advancedPanel, "TOPLEFT", 6, -61)

    local sortLbl = CreateLabel(advancedPanel, "GameFontHighlightSmall", "Sort:", "LEFT")
    SafeCall(sortLbl, "SetPoint", "LEFT", self.presetsButton, "RIGHT", 8, 0)

    self.sortButtons = {}
    local prevAnchor = sortLbl
    for i = 1, #SORT_OPTIONS do
        local opt = SORT_OPTIONS[i]
        local btn = CreateSmallButton(advancedPanel, opt.width, 20, opt.label, function()
            UI:SetSortMode(opt.mode)
        end)
        SafeCall(btn, "SetPoint", "LEFT", prevAnchor, "RIGHT", i == 1 and 4 or 4, 0)
        local hl = CreateFrame("Frame", nil, btn, "BackdropTemplate")
        SafeCall(hl, "SetAllPoints", btn)
        SafeCall(hl, "Hide")
        self.sortButtons[i] = { mode = opt.mode, label = opt.label, button = btn, highlight = hl }
        prevAnchor = btn
    end

    self.exportAuctionatorButton = CreateSmallButton(advancedPanel, 138, 20, "Send to Auctionator", function()
        if NS.Session and type(NS.Session.ExportToAuctionator) == "function" then
            local ok, countOrErr = NS.Session:ExportToAuctionator()
            if ok then
                UI:SetStatus(string.format("Sent %d items to Auctionator Shopping.", countOrErr))
            else
                UI:SetStatus(tostring(countOrErr or "Auctionator export unavailable."))
            end
        end
    end)
    SafeCall(self.exportAuctionatorButton, "SetPoint", "TOPRIGHT", advancedPanel, "TOPRIGHT", -6, -61)
    SafeCall(self.exportAuctionatorButton, "Hide")

    -- Compact Info Strip (stale hint / WL summary / basket plan)
    local infoStrip = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(infoStrip, "SetPoint", "TOPLEFT", statusBar, "BOTTOMLEFT", 0, -2)
    SafeCall(infoStrip, "SetPoint", "TOPRIGHT", statusBar, "BOTTOMRIGHT", 0, -2)
    SafeCall(infoStrip, "SetHeight", 16)
    SetBackdropSafe(infoStrip, BACKDROP_BOX, 0.10, 0.10, 0.14, 0.85, 0.30, 0.35, 0.45, 0.8)
    local infoStripText = CreateLabel(infoStrip, "GameFontHighlightSmall", "", "LEFT")
    SafeCall(infoStripText, "SetPoint", "LEFT", infoStrip, "LEFT", 6, 0)
    SafeCall(infoStripText, "SetPoint", "RIGHT", infoStrip, "RIGHT", -6, 0)
    SafeCall(infoStripText, "SetWordWrap", false)
    SafeCall(infoStrip, "Hide")
    self.infoStrip = infoStrip
    self.infoStripText = infoStripText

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

    -- Results Table Header (clickable sort headers)
    local tableHeader = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    SafeCall(tableHeader, "SetPoint", "TOPLEFT", statusBar, "BOTTOMLEFT", 0, -2)
    SafeCall(tableHeader, "SetPoint", "TOPRIGHT", statusBar, "BOTTOMRIGHT", 0, -2)
    SafeCall(tableHeader, "SetHeight", 20)
    SetBackdropSafe(tableHeader, BACKDROP_BOX, 0.12, 0.12, 0.16, 0.95, 0.30, 0.30, 0.38, 0.9)
    self.tableHeader = tableHeader

    self.headerButtons = {}
    local cols = {
        { id = "item", text = "Item", x = 25, w = 146, justify = "LEFT", sortMode = "PRICE" },
        { id = "level", text = "Lvl", x = 174, w = 26, justify = "CENTER", sortMode = "PRICE" },
        { id = "slot", text = "Slot", x = 203, w = 62, justify = "LEFT", sortMode = "PRICE" },
        { id = "gain", text = "+Gain", x = 268, w = 54, justify = "RIGHT", sortMode = "GAIN" },
        { id = "buyout", text = "Buyout", x = 325, w = 82, justify = "RIGHT", sortMode = "PRICE" },
        { id = "cpg", text = "g/pt", x = 410, w = 52, justify = "RIGHT", sortMode = "VALUE" },
        { id = "info", text = "Info", x = 465, w = 48, justify = "CENTER", sortMode = nil },
    }
    for i = 1, #cols do
        local col = cols[i]
        local hdrBtn = CreateFrame("Button", nil, tableHeader)
        SafeCall(hdrBtn, "SetSize", col.w, 18)
        SafeCall(hdrBtn, "SetPoint", "LEFT", tableHeader, "LEFT", col.x, 0)
        local lbl = CreateLabel(hdrBtn, "GameFontNormalSmall", col.text, col.justify)
        SafeCall(lbl, "SetAllPoints", hdrBtn)
        hdrBtn.label = lbl
        hdrBtn.baseText = col.text
        hdrBtn.sortMode = col.sortMode
        if col.sortMode then
            SafeCall(hdrBtn, "SetScript", "OnClick", function()
                UI:SetSortMode(col.sortMode)
            end)
        end
        self.headerButtons[col.id] = hdrBtn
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

    -- Docked, Draggable Reopen Button on AuctionHouseFrame
    local reopenBtn = CreateFrame("Button", "ForeverAuctionUpgradesReopenButton", UIParent, "UIPanelButtonTemplate")
    SafeCall(reopenBtn, "SetSize", 104, 26)
    SafeCall(reopenBtn, "SetFrameStrata", "HIGH")
    SafeCall(reopenBtn, "SetClampedToScreen", true)
    SafeCall(reopenBtn, "SetMovable", true)
    SafeCall(reopenBtn, "RegisterForDrag", "LeftButton")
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
    local reopenDragged = false
    SafeCall(reopenBtn, "SetScript", "OnDragStart", function(self)
        reopenDragged = true
        SafeCall(self, "StartMoving")
    end)
    SafeCall(reopenBtn, "SetScript", "OnDragStop", function(self)
        SafeCall(self, "StopMovingOrSizing")
        if type(self.GetPoint) == "function" then
            local pt, _, relPt, x, y = self:GetPoint(1)
            if type(x) == "number" and type(y) == "number" then
                UI.reopenOffset = { point = pt or "CENTER", relPoint = relPt or "CENTER", x = x, y = y }
            end
        end
    end)
    SafeCall(reopenBtn, "SetScript", "OnClick", function()
        if reopenDragged then
            reopenDragged = false
            return
        end
        UI:SetPanelOpen(true, "reopen")
    end)
    SafeCall(reopenBtn, "SetScript", "OnEnter", function(self)
        if GameTooltip then
            SafeCall(GameTooltip, "SetOwner", self, "ANCHOR_RIGHT")
            SafeCall(GameTooltip, "SetText", "Forever Auction Upgrades", 1.0, 0.82, 0.0)
            SafeCall(GameTooltip, "AddLine", "Click to open. Drag to reposition.", 1.0, 1.0, 1.0, true)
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
            if NS.Session and type(NS.Session.HandleFLBChanged) == "function" then
                if UI.rawListings ~= NS.Session:GetRawListings() then
                    NS.Session:SetRawListings(UI.rawListings or {})
                end
                NS.Session:HandleFLBChanged()
            end
            UI:SyncControlsFromOptions()
            if (not (NS.Session and type(NS.Session.HandleFLBChanged) == "function")) and UI.rawListings and #UI.rawListings > 0 then
                UI:RefreshResults()
            end
        end)
        NS.RegisterCallback("WISHLIST_CHANGED", function()
            if NS.Session and type(NS.Session.HandleWishListChanged) == "function" then
                if UI.rawListings ~= NS.Session:GetRawListings() then
                    NS.Session:SetRawListings(UI.rawListings or {})
                end
                NS.Session:HandleWishListChanged()
            elseif UI.rawListings and #UI.rawListings > 0 then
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

    if NS.PurchaseFlow and type(NS.PurchaseFlow.RegisterPopup) == "function" then
        NS.PurchaseFlow:RegisterPopup()
    end
    if NS.Session and type(NS.Session.Subscribe) == "function" then
        NS.Session:Subscribe(function(st, reason)
            UI:SyncFromSession(st, reason)
        end)
    end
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
    return self:SetPanelOpen(not shown, "toggle")
end

if NS.OnReady then
    NS.OnReady(function()
        UI:Init()
    end)
end
