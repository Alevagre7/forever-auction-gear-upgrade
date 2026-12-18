local addonName, NS = ...
NS = NS or {}

local ADDON_NAME = "ForeverAuctionUpgrades"
NS.ADDON_NAME = ADDON_NAME
NS.ICON_TEXTURE = "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Icon"
NS.EMBLEM_TEXTURE = "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Emblem"

local function readAddonVersion()
    if C_AddOns and type(C_AddOns.GetAddOnMetadata) == "function" then
        local v = C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
        if v and v ~= "" then
            return v
        end
    elseif type(GetAddOnMetadata) == "function" then
        local v = GetAddOnMetadata(ADDON_NAME, "Version")
        if v and v ~= "" then
            return v
        end
    end
    return "0.1.1"
end

NS.VERSION = readAddonVersion()

NS.DEFAULTS = {
    maxGold = 0,
    autoLevel = true,
    minLevelOffset = 10,
    manualMinLevel = 1,
    manualMaxLevel = 60,
    lookAheadLevels = 0,
    minGain = 0.05,
    minQuality = 2,
    includeWeapons = true,
    includeArmor = true,
    scanMode = "BALANCED",
    detailLimit = 0,
    exactBuyoutsOnly = false,
    fastScan = false,
    dedupeByItem = true,
    slotFilter = "ALL",
    sortMode = "PRICE",
    specLine = 1,
    panelOpen = true,
}

-- Options stored per-character so alts keep their own spec, budget, and level filters.
local CHAR_OPTION_KEYS = {
    maxGold = true,
    autoLevel = true,
    manualMinLevel = true,
    manualMaxLevel = true,
    lookAheadLevels = true,
    slotFilter = true,
    specLine = true,
}

local isReady = false
local readyCallbacks = {}
local eventCallbacks = {}
local flbChangedHooked = false
local flbWishListHooked = false

local function ensureDB()
    if type(ForeverAuctionUpgradesDB) ~= "table" then
        ForeverAuctionUpgradesDB = {}
    end
    local globalDB = ForeverAuctionUpgradesDB
    if type(globalDB.options) ~= "table" then
        globalDB.options = {}
    end
    if type(globalDB.minimap) ~= "table" then
        globalDB.minimap = { hide = false }
    elseif globalDB.minimap.hide == nil then
        globalDB.minimap.hide = false
    end
    if type(globalDB.suffixCache) ~= "table" then
        globalDB.suffixCache = {}
    end

    if globalDB.options.scanMode == nil then
        if globalDB.options.exactBuyoutsOnly == true then
            globalDB.options.scanMode = "EXACT"
        elseif globalDB.options.fastScan == true then
            globalDB.options.scanMode = "FAST"
        else
            globalDB.options.scanMode = "BALANCED"
        end
    end

    if type(ForeverAuctionUpgradesCharDB) ~= "table" then
        ForeverAuctionUpgradesCharDB = {}
    end
    local charDB = ForeverAuctionUpgradesCharDB
    if type(charDB.options) ~= "table" then
        charDB.options = {}
    end

    for key, defaultVal in pairs(NS.DEFAULTS) do
        if CHAR_OPTION_KEYS[key] then
            if charDB.options[key] == nil then
                charDB.options[key] = defaultVal
            end
        else
            if globalDB.options[key] == nil then
                globalDB.options[key] = defaultVal
            end
        end
    end

    return globalDB, charDB
end

function NS.Print(msg)
    local text = "|cff33ccff[FAU]|r " .. tostring(msg)
    if DEFAULT_CHAT_FRAME and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        DEFAULT_CHAT_FRAME:AddMessage(text)
    elseif type(print) == "function" then
        print(text)
    end
end

function NS.GetMinimapDB()
    local globalDB = ensureDB()
    return globalDB.minimap
end

function NS.GetOption(key)
    local globalDB, charDB = ensureDB()
    local val
    if CHAR_OPTION_KEYS[key] then
        val = charDB.options[key]
    else
        val = globalDB.options[key]
    end
    if val ~= nil then
        return val
    end
    return NS.DEFAULTS[key]
end

function NS.SetOption(key, value)
    if key == nil then
        return
    end
    local globalDB, charDB = ensureDB()
    local stored = value
    if stored == nil then
        stored = NS.DEFAULTS[key]
    end
    if CHAR_OPTION_KEYS[key] then
        charDB.options[key] = stored
    else
        globalDB.options[key] = stored
    end
    NS.FireCallback("OPTION_CHANGED", key, stored)
end

function NS.ResetOptions()
    local globalDB, charDB = ensureDB()
    for key, defaultVal in pairs(NS.DEFAULTS) do
        if CHAR_OPTION_KEYS[key] then
            charDB.options[key] = defaultVal
        else
            globalDB.options[key] = defaultVal
        end
    end
    NS.FireCallback("OPTIONS_RESET")
end

function NS.OnReady(fn)
    if type(fn) ~= "function" then
        return
    end
    if isReady then
        fn()
        return
    end
    readyCallbacks[#readyCallbacks + 1] = fn
end

function NS.RegisterCallback(event, fn)
    if type(event) ~= "string" or type(fn) ~= "function" then
        return
    end
    local list = eventCallbacks[event]
    if not list then
        list = {}
        eventCallbacks[event] = list
    end
    for i = 1, #list do
        if list[i] == fn then
            return fn
        end
    end
    list[#list + 1] = fn
    return fn
end

function NS.UnregisterCallback(event, fn)
    local list = eventCallbacks[event]
    if not list then
        return
    end
    for i = #list, 1, -1 do
        if list[i] == fn then
            table.remove(list, i)
        end
    end
end

function NS.FireCallback(event, ...)
    local list = eventCallbacks[event]
    if not list or #list == 0 then
        return
    end
    local snapshot = {}
    for i = 1, #list do
        snapshot[i] = list[i]
    end
    for i = 1, #snapshot do
        local ok, err = pcall(snapshot[i], ...)
        if not ok then
            if type(geterrorhandler) == "function" then
                geterrorhandler()(err)
            else
                NS.Print("Callback error (" .. tostring(event) .. "): " .. tostring(err))
            end
        end
    end
end

local function hookFLB()
    local flb
    if NS.Char and type(NS.Char.GetFLB) == "function" then
        flb = NS.Char:GetFLB()
    else
        local api = ForeverLevelingBiS_API
        if type(api) == "table" and type(api.version) == "number" and api.version >= 4 then
            flb = api
        end
    end

    if not flb then
        return false
    end

    if not flbChangedHooked and type(flb.OnChanged) == "function" then
        flbChangedHooked = true
        flb.OnChanged(function(...)
            NS.FireCallback("FLB_CHANGED", ...)
        end)
    end

    if not flbWishListHooked and type(flb.OnWishListChanged) == "function" then
        flbWishListHooked = true
        flb.OnWishListChanged(function(...)
            NS.FireCallback("WISHLIST_CHANGED", ...)
        end)
    end

    return true
end

local function flushReady()
    if isReady then
        return
    end
    isReady = true
    local pending = readyCallbacks
    readyCallbacks = {}
    for i = 1, #pending do
        local ok, err = pcall(pending[i])
        if not ok then
            if type(geterrorhandler) == "function" then
                geterrorhandler()(err)
            else
                NS.Print("OnReady error: " .. tostring(err))
            end
        end
    end
end

local function printHelp()
    NS.Print("Commands (/fau or /foreverah):")
    NS.Print("  /fau [toggle]   - Show or hide the upgrade finder panel")
    NS.Print("  /fau scan       - Scan the Auction House for upgrades")
    NS.Print("  /fau wishlist   - Scan the Auction House for FLB Wish List items")
    NS.Print("  /fau minimap    - Toggle the minimap button")
    NS.Print("  /fau clearcache - Clear the persistent suffix-link cache")
    NS.Print("  /fau reset      - Reset all filter options to defaults")
    NS.Print("  /fau debug      - Print diagnostic information")
    NS.Print("  /fau help       - Show this help message")
end

local function printDebug()
    NS.Print("ForeverAuctionUpgrades v" .. tostring(NS.VERSION))
    if NS.Char and type(NS.Char.GetFLB) == "function" then
        local flb, reason = NS.Char:GetFLB()
        if flb then
            NS.Print("FLB API: v" .. tostring(flb.version) .. ", UPGRADE_GAIN=" .. tostring(flb.UPGRADE_GAIN))
        else
            NS.Print("FLB API: unavailable (" .. tostring(reason) .. ")")
        end
        local profile = NS.Char:GetPlayerProfile()
        NS.Print(string.format(
            "Player: %s L%d | Spec: %s (%s) | Lines: %d",
            tostring(profile.classFile),
            tonumber(profile.level) or 0,
            tostring(profile.spec or "n/a"),
            tostring(profile.setup or "n/a"),
            profile.specLines and #profile.specLines or 0
        ))
    end
    local scanning = NS.Scanner and type(NS.Scanner.IsScanning) == "function" and NS.Scanner:IsScanning() or false
    NS.Print(string.format(
        "Options: maxGold=%s, autoLevel=%s, lookAhead=%s, minGain=%s, slot=%s, sort=%s, specLine=%s, scanMode=%s, detailLimit=%s, scanning=%s",
        tostring(NS.GetOption("maxGold")),
        tostring(NS.GetOption("autoLevel")),
        tostring(NS.GetOption("lookAheadLevels")),
        tostring(NS.GetOption("minGain")),
        tostring(NS.GetOption("slotFilter")),
        tostring(NS.GetOption("sortMode")),
        tostring(NS.GetOption("specLine")),
        tostring(NS.GetOption("scanMode")),
        tostring(NS.GetOption("detailLimit")),
        tostring(scanning)
    ))
    if NS.Scanner and type(NS.Scanner.GetLastScanStats) == "function" then
        local s = NS.Scanner:GetLastScanStats()
        if type(s) == "table" and s.scanMode then
            NS.Print(string.format(
                "LastScan [%s]: seen=%d, pruned(slot=%d,key=%d,flb=%d), cacheHits=%d, detail=%d/%d (cand=%d,skipped=%d), raw=%d",
                tostring(s.scanMode),
                tonumber(s.browseTotalSeen) or 0,
                tonumber(s.prunedBySlot) or 0,
                tonumber(s.prunedByKeyInfo) or 0,
                tonumber(s.prunedByFLB) or 0,
                tonumber(s.cacheHits) or 0,
                tonumber(s.detailInspected) or 0,
                tonumber(s.detailQueued) or 0,
                tonumber(s.detailCandidates) or 0,
                tonumber(s.skippedByCap) or 0,
                tonumber(s.rawCount) or 0
            ))
        end
    end
end

local function handleSlashCommand(msg)
    local cmd = string.lower(tostring(msg or ""))
    cmd = cmd:match("^%s*(%S*)") or ""

    if cmd == "" or cmd == "toggle" then
        if NS.UI and type(NS.UI.Toggle) == "function" then
            NS.UI:Toggle()
        else
            NS.Print("UI is not initialized yet.")
        end
    elseif cmd == "scan" then
        if NS.UI and type(NS.UI.StartScan) == "function" then
            if type(NS.UI.Show) == "function" then
                NS.UI:Show()
            end
            NS.UI:StartScan()
        else
            NS.Print("Scanner UI is not available.")
        end
    elseif cmd == "wishlist" or cmd == "wl" then
        if NS.UI and type(NS.UI.StartWishListScan) == "function" then
            if type(NS.UI.Show) == "function" then
                NS.UI:Show()
            end
            NS.UI:StartWishListScan()
        else
            NS.Print("Wish List UI is not available.")
        end
    elseif cmd == "minimap" then
        if NS.Minimap and type(NS.Minimap.Toggle) == "function" then
            NS.Minimap:Toggle()
            if type(NS.Minimap.IsHidden) == "function" and NS.Minimap:IsHidden() then
                NS.Print("Minimap button hidden. Type /fau minimap to show it again.")
            else
                NS.Print("Minimap button shown.")
            end
        else
            NS.Print("Minimap module is not available.")
        end
    elseif cmd == "clearcache" then
        if NS.Scanner and type(NS.Scanner.ClearCache) == "function" then
            NS.Scanner:ClearCache()
        else
            local globalDB = ensureDB()
            for k in pairs(globalDB.suffixCache) do
                globalDB.suffixCache[k] = nil
            end
        end
        NS.Print("Cleared suffix-link cache.")
    elseif cmd == "reset" then
        NS.ResetOptions()
        NS.Print("All options reset to defaults.")
        if NS.UI and type(NS.UI.RefreshResults) == "function" then
            NS.UI:RefreshResults()
        end
    elseif cmd == "debug" then
        printDebug()
    else
        printHelp()
    end
end

NS.HandleSlashCommand = handleSlashCommand

function ForeverAuctionUpgrades_OnAddonCompartmentClick()
    if NS.UI and type(NS.UI.Toggle) == "function" then
        NS.UI:Toggle()
    end
end

SLASH_FOREVERAUCTIONUPGRADES1 = "/fau"
SLASH_FOREVERAUCTIONUPGRADES2 = "/foreverah"
if type(SlashCmdList) == "table" then
    SlashCmdList["FOREVERAUCTIONUPGRADES"] = handleSlashCommand
end

if type(CreateFrame) == "function" then
    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("ADDON_LOADED")
    eventFrame:RegisterEvent("PLAYER_LOGIN")
    eventFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "ADDON_LOADED" then
            if arg1 == addonName or arg1 == ADDON_NAME then
                ensureDB()
                flushReady()
            elseif arg1 == "ForeverLevelingBiS" then
                hookFLB()
            end
        elseif event == "PLAYER_LOGIN" then
            ensureDB()
            flushReady()
            hookFLB()
        end
    end)
end
