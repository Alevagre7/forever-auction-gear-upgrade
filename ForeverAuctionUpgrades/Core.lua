local addonName, NS = ...
NS = NS or {}

local ADDON_NAME = "ForeverAuctionUpgrades"
NS.ADDON_NAME = ADDON_NAME
NS.ICON_TEXTURE = "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Icon"
NS.EMBLEM_TEXTURE = "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Emblem"

local DEFAULT_VERSION = "0.2.0"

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
    return DEFAULT_VERSION
end

NS.VERSION = readAddonVersion()

NS.DEFAULTS = {
    maxGold = 0,
    autoLevel = true,
    minLevelOffset = 10,
    manualMinLevel = 1,
    manualMaxLevel = 60,
    lookAheadLevels = 0,
    -- minGain intentionally nil so Evaluator inherits FLB.UPGRADE_GAIN (fallback 0.05)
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
    canAffordOnly = false,
    multiSpec = false,
    reuseReplicate = true,
    wishListBypassFilters = true,
    bargainAlerts = true,
    showAdvancedFilters = false,
}

local VALID_SCAN_MODES = {
    FAST = true,
    EXACT = true,
    BALANCED = true,
}

function NS.NormalizeScanMode(input)
    if type(input) == "string" then
        local upper = string.upper(input)
        if VALID_SCAN_MODES[upper] then
            return upper
        end
        return "BALANCED"
    end
    if type(input) == "table" then
        if type(input.scanMode) == "string" and input.scanMode ~= "" then
            local upper = string.upper(input.scanMode)
            if VALID_SCAN_MODES[upper] then
                return upper
            end
        end
        if input.exactBuyoutsOnly == true then
            return "EXACT"
        end
        if input.fastScan == true then
            return "FAST"
        end
    end
    return "BALANCED"
end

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

local MAX_PRICE_SNAPSHOTS = 2000

local isReady = false
local readyCallbacks = {}
local eventCallbacks = {}
local suffixCacheInitedFor = nil
local sessionSnoozed = {}
local snapshotSeq = 0
local fallbackMinimapDB = { hide = false }

local FILTER_PRESETS = {
    {
        key = "default",
        label = "Default",
        description = "Balanced current-level scan with no gold cap.",
        options = {
            includeWeapons = true,
            includeArmor = true,
            minLevelOffset = 10,
            lookAheadLevels = 0,
            maxGold = 0,
            canAffordOnly = false,
            multiSpec = false,
            slotFilter = "ALL",
        },
    },
    {
        key = "cheap",
        label = "Cheap Now",
        description = "Upgrades up to 5g usable right now.",
        options = {
            lookAheadLevels = 0,
            minLevelOffset = 8,
            maxGold = 5,
            canAffordOnly = false,
            includeWeapons = true,
            includeArmor = true,
        },
    },
    {
        key = "bis5",
        label = "Lvl+5 BiS",
        description = "Plan ahead up to 5 levels with no budget cap.",
        options = {
            lookAheadLevels = 5,
            minLevelOffset = 6,
            maxGold = 0,
            canAffordOnly = false,
            includeWeapons = true,
            includeArmor = true,
        },
    },
    {
        key = "weapons",
        label = "Weapons Only",
        description = "Focus exclusively on weapon upgrades.",
        options = {
            includeWeapons = true,
            includeArmor = false,
            slotFilter = "ALL",
        },
    },
    {
        key = "armor",
        label = "Armor Only",
        description = "Focus exclusively on armor & accessory upgrades.",
        options = {
            includeWeapons = false,
            includeArmor = true,
            slotFilter = "ALL",
        },
    },
}

local function copyPreset(preset)
    local optsCopy = {}
    for k, v in pairs(preset.options) do
        optsCopy[k] = v
    end
    return {
        key = preset.key,
        label = preset.label,
        description = preset.description,
        options = optsCopy,
    }
end

function NS.GetFilterPresets()
    local list = {}
    for i = 1, #FILTER_PRESETS do
        list[i] = copyPreset(FILTER_PRESETS[i])
    end
    return list
end

function NS.ApplyFilterPreset(presetKey)
    if type(presetKey) ~= "string" or presetKey == "" then
        return false, "Preset key required"
    end
    local target = string.lower(presetKey)
    for i = 1, #FILTER_PRESETS do
        local preset = FILTER_PRESETS[i]
        if preset.key == target then
            for k, v in pairs(preset.options) do
                NS.SetOption(k, v)
            end
            return true, copyPreset(preset)
        end
    end
    return false, "Unknown preset: " .. tostring(presetKey)
end

local function readNow()
    if type(time) == "function" then
        return tonumber(time()) or 0
    end
    if type(GetTime) == "function" then
        return tonumber(GetTime()) or 0
    end
    if os and type(os.time) == "function" then
        return tonumber(os.time()) or 0
    end
    return 0
end

local function parseItemStringKey(str)
    if type(str) ~= "string" then
        return nil, nil
    end
    local itemStr = str:match("|H(item:[^|]+)|h") or str:match("^(item:[^|]+)$")
    if not itemStr then
        return nil, nil
    end
    local fields = {}
    local pos = 1
    while true do
        local colon = itemStr:find(":", pos, true)
        if not colon then
            fields[#fields + 1] = itemStr:sub(pos)
            break
        end
        fields[#fields + 1] = itemStr:sub(pos, colon - 1)
        pos = colon + 1
    end
    local itemID = tonumber(fields[2])
    if not itemID or itemID <= 0 then
        return nil, nil
    end
    local suffix = tonumber(fields[8]) or 0
    return math.floor(itemID), math.floor(suffix)
end

local function normalizeItemKey(itemKeyOrID)
    if type(itemKeyOrID) == "table" then
        local itemID = tonumber(itemKeyOrID.itemID)
        if not itemID or itemID <= 0 then
            return nil, nil
        end
        local level = tonumber(itemKeyOrID.itemLevel) or 0
        if level < 0 then
            level = 0
        end
        local suffix = tonumber(itemKeyOrID.itemSuffix) or 0
        return string.format("%d:%d:%d", math.floor(itemID), math.floor(level), math.floor(suffix)), math.floor(itemID), math.floor(suffix)
    elseif type(itemKeyOrID) == "number" then
        if itemKeyOrID <= 0 then
            return nil, nil
        end
        local id = math.floor(itemKeyOrID)
        return tostring(id), id, nil
    elseif type(itemKeyOrID) == "string" then
        local num = tonumber(itemKeyOrID)
        if num and num > 0 then
            local id = math.floor(num)
            return tostring(id), id, nil
        end
        local itemID, suffix = parseItemStringKey(itemKeyOrID)
        if itemID then
            return string.format("%d:0:%d", itemID, suffix), itemID, suffix
        end
    end
    return nil, nil
end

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
    if type(globalDB.priceSnapshots) ~= "table" then
        globalDB.priceSnapshots = {}
    end
    if NS.SuffixCache and type(NS.SuffixCache.Init) == "function" and suffixCacheInitedFor ~= globalDB.suffixCache then
        NS.SuffixCache:Init(globalDB.suffixCache)
        suffixCacheInitedFor = globalDB.suffixCache
    end

    if globalDB.options.scanMode == nil then
        globalDB.options.scanMode = NS.NormalizeScanMode(globalDB.options)
    end

    if type(ForeverAuctionUpgradesCharDB) ~= "table" then
        ForeverAuctionUpgradesCharDB = {}
    end
    local charDB = ForeverAuctionUpgradesCharDB
    if type(charDB.options) ~= "table" then
        charDB.options = {}
    end
    if type(charDB.ignoredItems) ~= "table" then
        charDB.ignoredItems = {}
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
    if type(globalDB) == "table" and type(globalDB.minimap) == "table" then
        return globalDB.minimap
    end
    return fallbackMinimapDB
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
    globalDB.options.minGain = nil
    NS.FireCallback("OPTIONS_RESET")
end

function NS.ComputeAutoLevelRange(playerLevel, lookAhead, minLevelOffset)
    local lvl = tonumber(playerLevel) or 60
    local offset
    if minLevelOffset ~= nil then
        offset = tonumber(minLevelOffset) or 10
    else
        offset = tonumber(NS.GetOption("minLevelOffset")) or 10
    end
    if offset < 0 then
        offset = 0
    end

    local ahead
    if lookAhead ~= nil then
        ahead = tonumber(lookAhead) or 0
    else
        ahead = tonumber(NS.GetOption("lookAheadLevels")) or 0
    end
    if ahead < 0 then
        ahead = 0
    end

    local minLvl = math.floor(lvl - offset)
    local maxLvl = math.floor(lvl + ahead)
    if minLvl < 1 then
        minLvl = 1
    end
    if maxLvl > 60 then
        maxLvl = 60
    end
    if maxLvl < 1 then
        maxLvl = 1
    end
    if minLvl > maxLvl then
        minLvl = maxLvl
    end
    return minLvl, maxLvl
end

local function pickOpt(overrides, key, fallback)
    if type(overrides) == "table" and overrides[key] ~= nil then
        return overrides[key]
    end
    local val = NS.GetOption(key)
    if val ~= nil then
        return val
    end
    return fallback
end

local function getEffectivePlayerLevel(overrides)
    if type(overrides) == "table" and tonumber(overrides.playerLevel) then
        return tonumber(overrides.playerLevel)
    end
    if NS.Char and type(NS.Char.GetPlayerProfile) == "function" then
        local profile = NS.Char:GetPlayerProfile()
        if profile and tonumber(profile.level) then
            return tonumber(profile.level)
        end
    end
    if type(UnitLevel) == "function" then
        return tonumber(UnitLevel("player")) or 60
    end
    return 60
end

function NS.ResolveScanOptions(overrides)
    local ov = type(overrides) == "table" and overrides or nil
    local autoLevel = pickOpt(ov, "autoLevel", true) ~= false
    local lookAhead = tonumber(pickOpt(ov, "lookAheadLevels", 0)) or 0
    if lookAhead < 0 then
        lookAhead = 0
    end
    local minLevelOffset = tonumber(pickOpt(ov, "minLevelOffset", 10)) or 10

    local minLevel = ov and tonumber(ov.minLevel) or nil
    local maxLevel = ov and tonumber(ov.maxLevel) or nil
    if minLevel == nil or maxLevel == nil then
        if autoLevel then
            local autoMin, autoMax = NS.ComputeAutoLevelRange(getEffectivePlayerLevel(ov), lookAhead, minLevelOffset)
            if minLevel == nil then
                minLevel = autoMin
            end
            if maxLevel == nil then
                maxLevel = autoMax
            end
        else
            if minLevel == nil then
                minLevel = tonumber(NS.GetOption("manualMinLevel")) or 1
            end
            if maxLevel == nil then
                maxLevel = tonumber(NS.GetOption("manualMaxLevel")) or 60
            end
        end
    end
    if minLevel < 1 then
        minLevel = 1
    end
    if maxLevel > 60 then
        maxLevel = 60
    end
    if maxLevel < 1 then
        maxLevel = 1
    end
    if minLevel > maxLevel then
        minLevel = maxLevel
    end

    local maxGold = math.max(0, tonumber(pickOpt(ov, "maxGold", 0)) or 0)
    local maxBudgetCopper
    if ov and ov.maxBudgetCopper ~= nil then
        maxBudgetCopper = math.max(0, math.floor((tonumber(ov.maxBudgetCopper) or 0) + 0.5))
    else
        maxBudgetCopper = math.floor(maxGold * 10000 + 0.5)
    end

    local minGain = nil
    if ov and ov.minGain ~= nil then
        minGain = tonumber(ov.minGain)
    else
        local optMinGain = NS.GetOption("minGain")
        if optMinGain ~= nil then
            minGain = tonumber(optMinGain)
        end
    end

    local canAffordOnly = pickOpt(ov, "canAffordOnly", false) and true or false
    local walletCopper = nil
    if ov and ov.walletCopper ~= nil then
        walletCopper = math.max(0, math.floor((tonumber(ov.walletCopper) or 0) + 0.5))
    elseif canAffordOnly and type(GetMoney) == "function" then
        walletCopper = math.max(0, math.floor((tonumber(GetMoney()) or 0) + 0.5))
    end
    if canAffordOnly then
        maxBudgetCopper = walletCopper or 0
    end

    local scanMode
    if ov and (ov.scanMode ~= nil or ov.exactBuyoutsOnly ~= nil or ov.fastScan ~= nil) then
        scanMode = NS.NormalizeScanMode(ov)
    else
        scanMode = NS.NormalizeScanMode({
            scanMode = NS.GetOption("scanMode"),
            exactBuyoutsOnly = NS.GetOption("exactBuyoutsOnly"),
            fastScan = NS.GetOption("fastScan"),
        })
    end

    local detailLimit = ov and ov.maxDetailQueries ~= nil and ov.maxDetailQueries or pickOpt(ov, "detailLimit", 0)
    local maxDetailQueries = math.max(0, math.floor(tonumber(detailLimit) or 0))

    local usableOnly
    if ov and ov.usableOnly ~= nil then
        usableOnly = ov.usableOnly and true or false
    else
        usableOnly = autoLevel and (lookAhead == 0)
    end

    return {
        minLevel = minLevel,
        maxLevel = maxLevel,
        maxBudgetCopper = maxBudgetCopper,
        usableOnly = usableOnly,
        minQuality = tonumber(pickOpt(ov, "minQuality", 2)) or 2,
        includeWeapons = pickOpt(ov, "includeWeapons", true) ~= false,
        includeArmor = pickOpt(ov, "includeArmor", true) ~= false,
        scanMode = scanMode,
        maxDetailQueries = maxDetailQueries,
        specLine = tonumber(pickOpt(ov, "specLine", 1)) or 1,
        exactBuyoutsOnly = (scanMode == "EXACT"),
        fastScan = (scanMode == "FAST"),
        dedupeByItem = pickOpt(ov, "dedupeByItem", true) ~= false,
        slotFilter = pickOpt(ov, "slotFilter", "ALL"),
        searchString = (ov and ov.searchString) or "",
        lookAheadLevels = lookAhead,
        minGain = minGain,
        canAffordOnly = canAffordOnly,
        walletCopper = walletCopper,
    }
end

function NS.ResolveEvalOptions(overrides)
    local ov = type(overrides) == "table" and overrides or nil
    local maxGold = math.max(0, tonumber(pickOpt(ov, "maxGold", 0)) or 0)
    local lookAhead = tonumber(pickOpt(ov, "lookAheadLevels", 0)) or 0
    if lookAhead < 0 then
        lookAhead = 0
    end

    local minGain = nil
    if ov and ov.minGain ~= nil then
        minGain = tonumber(ov.minGain)
    else
        local optMinGain = NS.GetOption("minGain")
        if optMinGain ~= nil then
            minGain = tonumber(optMinGain)
        end
    end

    local includeLater
    if ov and ov.includeLater ~= nil then
        includeLater = ov.includeLater and true or false
    else
        includeLater = lookAhead > 0
    end

    local canAffordOnly = pickOpt(ov, "canAffordOnly", false) and true or false
    local walletCopper = nil
    if ov and ov.walletCopper ~= nil then
        walletCopper = math.max(0, math.floor((tonumber(ov.walletCopper) or 0) + 0.5))
    elseif canAffordOnly and type(GetMoney) == "function" then
        walletCopper = math.max(0, math.floor((tonumber(GetMoney()) or 0) + 0.5))
    end

    local maxBudgetCopper
    if canAffordOnly then
        maxBudgetCopper = walletCopper or 0
    elseif ov and ov.maxBudgetCopper ~= nil then
        maxBudgetCopper = math.max(0, math.floor((tonumber(ov.maxBudgetCopper) or 0) + 0.5))
    else
        maxBudgetCopper = math.floor(maxGold * 10000 + 0.5)
    end

    return {
        specLine = tonumber(pickOpt(ov, "specLine", 1)) or 1,
        minGain = minGain,
        minQuality = (ov and ov.minQuality ~= nil) and tonumber(ov.minQuality) or (tonumber(NS.GetOption("minQuality")) or 2),
        includeLater = includeLater,
        slotFilter = pickOpt(ov, "slotFilter", "ALL"),
        sortMode = string.upper(tostring(pickOpt(ov, "sortMode", "PRICE"))),
        dedupeByItem = pickOpt(ov, "dedupeByItem", true) ~= false,
        maxBudgetCopper = maxBudgetCopper,
        canAffordOnly = canAffordOnly,
        walletCopper = walletCopper,
    }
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
    if not (NS.ItemIntel and type(NS.ItemIntel.Subscribe) == "function") then
        return false
    end

    local changedOk, wishListOk = NS.ItemIntel:Subscribe(
        function(...)
            NS.FireCallback("FLB_CHANGED", ...)
        end,
        function(...)
            NS.FireCallback("WISHLIST_CHANGED", ...)
        end
    )

    return changedOk or wishListOk or (type(NS.ItemIntel.IsAvailable) == "function" and NS.ItemIntel:IsAvailable())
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
    NS.Print("  /fau [toggle]              - Show or hide the upgrade finder panel")
    NS.Print("  /fau scan                  - Scan the Auction House for upgrades")
    NS.Print("  /fau wishlist              - Scan the Auction House for FLB Wish List items")
    NS.Print("  /fau presets [key]         - List or apply quick filter presets")
    NS.Print("  /fau basket                - Show the current Upgrade Basket plan")
    NS.Print("  /fau clearignore [session] - Clear ignored items (or session snoozes only)")
    NS.Print("  /fau minimap               - Toggle the minimap button")
    NS.Print("  /fau clearcache            - Clear the persistent suffix-link cache")
    NS.Print("  /fau reset                 - Reset all filter options to defaults")
    NS.Print("  /fau debug                 - Print diagnostic information")
    NS.Print("  /fau help                  - Show this help message")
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
        "Options: maxGold=%s, autoLevel=%s, lookAhead=%s, minGain=%s, slot=%s, sort=%s, specLine=%s, scanMode=%s, detailLimit=%s, canAfford=%s, multiSpec=%s, weapons=%s, armor=%s, scanning=%s",
        tostring(NS.GetOption("maxGold")),
        tostring(NS.GetOption("autoLevel")),
        tostring(NS.GetOption("lookAheadLevels")),
        tostring(NS.GetOption("minGain")),
        tostring(NS.GetOption("slotFilter")),
        tostring(NS.GetOption("sortMode")),
        tostring(NS.GetOption("specLine")),
        tostring(NS.GetOption("scanMode")),
        tostring(NS.GetOption("detailLimit")),
        tostring(NS.GetOption("canAffordOnly")),
        tostring(NS.GetOption("multiSpec")),
        tostring(NS.GetOption("includeWeapons")),
        tostring(NS.GetOption("includeArmor")),
        tostring(scanning)
    ))
    if NS.Scanner and type(NS.Scanner.GetLastScanStats) == "function" then
        local s = NS.Scanner:GetLastScanStats()
        if type(s) == "table" and s.scanMode then
            NS.Print(string.format(
                "LastScan [%s]: seen=%d (trunc=%s,rep=%s), pruned(slot=%d,key=%d,flb=%d,down=%d,ign=%d), cacheHits=%d, detail=%d/%d (cand=%d,dropped=%d,skipped=%d), raw=%d",
                tostring(s.scanMode),
                tonumber(s.browseTotalSeen) or 0,
                tostring(s.browseTruncated == true),
                tostring(s.replicateUsed == true),
                tonumber(s.prunedBySlot) or 0,
                tonumber(s.prunedByKeyInfo) or 0,
                tonumber(s.prunedByFLB) or 0,
                tonumber(s.prunedByDowngrade) or 0,
                tonumber(s.prunedByIgnore) or 0,
                tonumber(s.cacheHits) or 0,
                tonumber(s.detailInspected) or 0,
                tonumber(s.detailQueued) or 0,
                tonumber(s.detailCandidates) or 0,
                tonumber(s.candidatesDropped) or 0,
                tonumber(s.skippedByCap) or 0,
                tonumber(s.rawCount) or 0
            ))
        end
    end
    if NS.SuffixCache and type(NS.SuffixCache.GetStats) == "function" then
        local cs = NS.SuffixCache:GetStats()
        NS.Print(string.format(
            "SuffixCache: count=%d, hits=%d, misses=%d, evictions=%d, persistent=%s",
            tonumber(cs.count) or 0,
            tonumber(cs.hits) or 0,
            tonumber(cs.misses) or 0,
            tonumber(cs.evictions) or 0,
            tostring(cs.persistent)
        ))
    end
    local ig = NS.GetIgnoredCount()
    NS.Print(string.format(
        "State: ignored(perm=%d,session=%d), priceSnapshots=%d",
        tonumber(ig.permanent) or 0,
        tonumber(ig.session) or 0,
        tonumber(NS.GetSnapshotCount()) or 0
    ))
end

local function printBasket()
    local plan = NS.Session and type(NS.Session.GetBasketPlan) == "function" and NS.Session:GetBasketPlan() or nil
    if type(plan) ~= "table" or type(plan.items) ~= "table" or #plan.items == 0 then
        NS.Print("No Upgrade Basket plan yet. Run a scan with a budget (or gold in bags) first.")
        return
    end
    local fmt = (NS.Eval and type(NS.Eval.FormatCopper) == "function")
        and function(c) return NS.Eval:FormatCopper(c) end
        or function(c) return tostring(c or 0) .. "c" end
    NS.Print(string.format(
        "Upgrade Basket: %d item(s), total %s, +%.2f gain, %s left:",
        #plan.items,
        fmt(plan.totalCost),
        tonumber(plan.totalGain) or 0,
        fmt(plan.remainingBudget)
    ))
    local limit = math.min(#plan.items, 5)
    for i = 1, limit do
        local item = plan.items[i]
        local label = item.itemLink or item.name or ("Item #" .. tostring(item.itemID or "?"))
        NS.Print(string.format("  %d. %s (+%.2f, %s)", i, label, tonumber(item.gain) or 0, fmt(item.buyoutCopper)))
    end
    if #plan.items > limit then
        NS.Print(string.format("  ...and %d more.", #plan.items - limit))
    end
end

local function handleSlashCommand(msg)
    local lower = string.lower(tostring(msg or ""))
    local cmd, arg = lower:match("^%s*(%S*)%s*(%S*)")
    cmd = cmd or ""
    arg = arg or ""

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
    elseif cmd == "presets" or cmd == "preset" then
        if arg == "" then
            NS.Print("Available filter presets (/fau presets <key>):")
            for i = 1, #FILTER_PRESETS do
                local p = FILTER_PRESETS[i]
                NS.Print(string.format("  %s - %s: %s", p.key, p.label, p.description))
            end
        else
            local ok, res = NS.ApplyFilterPreset(arg)
            if ok then
                NS.Print("Applied preset: " .. tostring(res.label) .. ".")
                if NS.UI and type(NS.UI.SyncControlsFromOptions) == "function" then
                    NS.UI:SyncControlsFromOptions()
                end
                if NS.Session and type(NS.Session.RefreshResults) == "function" then
                    NS.Session:RefreshResults()
                elseif NS.UI and type(NS.UI.RefreshResults) == "function" then
                    NS.UI:RefreshResults()
                end
            else
                NS.Print(tostring(res) .. ". Type /fau presets to list keys.")
            end
        end
    elseif cmd == "basket" then
        printBasket()
    elseif cmd == "clearignore" then
        local sessionOnly = (arg == "session") and true or nil
        local cleared = NS.ClearIgnoredItems(sessionOnly)
        if sessionOnly then
            NS.Print(string.format("Cleared %d session-snoozed item(s).", cleared))
        else
            NS.Print(string.format("Cleared %d ignored/snoozed item(s).", cleared))
        end
        if NS.Session and type(NS.Session.RefreshResults) == "function" then
            NS.Session:RefreshResults()
        elseif NS.UI and type(NS.UI.RefreshResults) == "function" then
            NS.UI:RefreshResults()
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
        if NS.SuffixCache and type(NS.SuffixCache.Clear) == "function" then
            NS.SuffixCache:Clear()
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

function NS.GetSuffixCacheCount()
    if NS.SuffixCache and type(NS.SuffixCache.Count) == "function" then
        return NS.SuffixCache:Count()
    end
    return 0
end

local function clearTableSafe(tbl)
    local keys = {}
    for k in pairs(tbl) do
        keys[#keys + 1] = k
    end
    for i = 1, #keys do
        tbl[keys[i]] = nil
    end
    return #keys
end

local function countTableKeys(tbl)
    local count = 0
    for _ in pairs(tbl) do
        count = count + 1
    end
    return count
end

function NS.IsItemIgnored(itemKeyOrID)
    local key, itemID, suffix = normalizeItemKey(itemKeyOrID)
    if not key then
        return false
    end
    local _, charDB = ensureDB()
    local perm = charDB.ignoredItems

    if perm[key] or sessionSnoozed[key] then
        return true
    end
    if suffix ~= nil then
        local noLvlKey = string.format("%d:0:%d", itemID, suffix)
        if noLvlKey ~= key and (perm[noLvlKey] or sessionSnoozed[noLvlKey]) then
            return true
        end
    end
    local baseKey = tostring(itemID)
    if baseKey ~= key and (perm[baseKey] or sessionSnoozed[baseKey]) then
        return true
    end
    return false
end

function NS.IgnoreItem(itemKeyOrID, sessionOnly)
    local key = normalizeItemKey(itemKeyOrID)
    if not key then
        return false
    end
    if sessionOnly then
        sessionSnoozed[key] = true
    else
        local _, charDB = ensureDB()
        charDB.ignoredItems[key] = true
    end
    return true
end

function NS.UnignoreItem(itemKeyOrID)
    local key, itemID, suffix = normalizeItemKey(itemKeyOrID)
    if not key then
        return false
    end
    local _, charDB = ensureDB()
    local perm = charDB.ignoredItems
    local removed = false

    local candidates = { key }
    if suffix ~= nil then
        local noLvlKey = string.format("%d:0:%d", itemID, suffix)
        if noLvlKey ~= key then
            candidates[#candidates + 1] = noLvlKey
        end
    end
    local baseKey = tostring(itemID)
    if baseKey ~= key then
        candidates[#candidates + 1] = baseKey
    end

    for i = 1, #candidates do
        local k = candidates[i]
        if perm[k] then
            perm[k] = nil
            removed = true
        end
        if sessionSnoozed[k] then
            sessionSnoozed[k] = nil
            removed = true
        end
    end
    return removed
end

function NS.ClearIgnoredItems(sessionOnly)
    local _, charDB = ensureDB()
    local cleared = 0
    if sessionOnly == true then
        cleared = clearTableSafe(sessionSnoozed)
    elseif sessionOnly == false then
        cleared = clearTableSafe(charDB.ignoredItems)
    else
        cleared = clearTableSafe(charDB.ignoredItems) + clearTableSafe(sessionSnoozed)
    end
    return cleared
end

function NS.GetIgnoredCount()
    local _, charDB = ensureDB()
    return {
        permanent = countTableKeys(charDB.ignoredItems),
        session = countTableKeys(sessionSnoozed),
    }
end

function NS.GetSnapshotCount()
    local globalDB = ensureDB()
    return countTableKeys(globalDB.priceSnapshots)
end

function NS.GetPreviousPrice(itemKeyOrID)
    local key, itemID, suffix = normalizeItemKey(itemKeyOrID)
    if not key then
        return nil
    end
    local globalDB = ensureDB()
    local snaps = globalDB.priceSnapshots

    local entry = snaps[key]
    if type(entry) ~= "table" and suffix ~= nil then
        local noLvlKey = string.format("%d:0:%d", itemID, suffix)
        if noLvlKey ~= key then
            entry = snaps[noLvlKey]
        end
    end
    if type(entry) == "table" and type(entry.p) == "number" and entry.p > 0 then
        return entry.p
    end
    return nil
end

function NS.RecordPriceSnapshot(itemKeyOrID, priceCopper, now)
    local key = normalizeItemKey(itemKeyOrID)
    local price = tonumber(priceCopper)
    if not key or not price or price <= 0 then
        return false
    end
    local globalDB = ensureDB()
    local snaps = globalDB.priceSnapshots
    local ts = (now ~= nil) and (tonumber(now) or 0) or readNow()
    snapshotSeq = snapshotSeq + 1

    snaps[key] = {
        p = math.floor(price + 0.5),
        t = ts,
        s = snapshotSeq,
    }

    local count = countTableKeys(snaps)
    if count > MAX_PRICE_SNAPSHOTS then
        local entries = {}
        for k, v in pairs(snaps) do
            entries[#entries + 1] = {
                key = k,
                t = (type(v) == "table" and tonumber(v.t)) or 0,
                s = (type(v) == "table" and tonumber(v.s)) or 0,
            }
        end
        table.sort(entries, function(a, b)
            if a.t ~= b.t then
                return a.t < b.t
            end
            if a.s ~= b.s then
                return a.s < b.s
            end
            return a.key < b.key
        end)
        local removeCount = #entries - MAX_PRICE_SNAPSHOTS
        for i = 1, removeCount do
            snaps[entries[i].key] = nil
        end
    end
    return true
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
