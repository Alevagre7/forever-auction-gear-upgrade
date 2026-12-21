local _, NS = ...
NS = NS or {}

local ItemIntel = {}
NS.ItemIntel = ItemIntel

local MIN_FLB_VERSION = 4
local WISH_LIST_VERSION = 6
local TELEMETRY_VERSION = 6
local DEFAULT_UPGRADE_THRESHOLD = 0.05

local STANDING_LABELS = {
    [1] = "Hated",
    [2] = "Hostile",
    [3] = "Unfriendly",
    [4] = "Neutral",
    [5] = "Friendly",
    [6] = "Honored",
    [7] = "Revered",
    [8] = "Exalted",
}

local customAdapter = nil

local gainCache = {}
local scoreCache = {}
local sourcesCache = {}
local wishListCache = nil
local telemetryCache = {}

local hookedChangedAPI = nil
local hookedWishListAPI = nil

local function getFLBTable()
    if customAdapter then
        if type(customAdapter.GetFLB) == "function" then
            return customAdapter.GetFLB()
        end
        if customAdapter.flb ~= nil then
            return customAdapter.flb
        end
    end
    return ForeverLevelingBiS_API
end

local function callItemInfoInstant(itemIDOrLink)
    if customAdapter and type(customAdapter.GetItemInfoInstant) == "function" then
        return customAdapter.GetItemInfoInstant(itemIDOrLink)
    end
    if C_Item and type(C_Item.GetItemInfoInstant) == "function" then
        return C_Item.GetItemInfoInstant(itemIDOrLink)
    end
    if type(GetItemInfoInstant) == "function" then
        return GetItemInfoInstant(itemIDOrLink)
    end
    return nil
end

local function callItemInfo(itemIDOrLink)
    if customAdapter and type(customAdapter.GetItemInfo) == "function" then
        return customAdapter.GetItemInfo(itemIDOrLink)
    end
    if C_Item and type(C_Item.GetItemInfo) == "function" then
        return C_Item.GetItemInfo(itemIDOrLink)
    end
    if type(GetItemInfo) == "function" then
        return GetItemInfo(itemIDOrLink)
    end
    return nil
end

local function callRequestLoadItemData(itemID)
    if not itemID then
        return
    end
    if customAdapter and type(customAdapter.RequestLoadItemDataByID) == "function" then
        customAdapter.RequestLoadItemDataByID(itemID)
        return
    end
    if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

local function callFactionInfoByID(factionID)
    if not factionID then
        return nil
    end
    if customAdapter and type(customAdapter.GetFactionInfoByID) == "function" then
        return customAdapter.GetFactionInfoByID(factionID)
    end
    if type(GetFactionInfoByID) == "function" then
        return GetFactionInfoByID(factionID)
    end
    return nil
end

local function callUnitClass()
    if customAdapter and type(customAdapter.UnitClass) == "function" then
        return customAdapter.UnitClass("player")
    end
    if type(UnitClass) == "function" then
        return UnitClass("player")
    end
    return nil
end

local function callInventoryItemLink(slotID)
    if customAdapter and type(customAdapter.GetInventoryItemLink) == "function" then
        return customAdapter.GetInventoryItemLink("player", slotID)
    end
    if type(GetInventoryItemLink) == "function" then
        return GetInventoryItemLink("player", slotID)
    end
    return nil
end

local function safeInvoke(fn, ...)
    if type(fn) ~= "function" then
        return false, nil
    end
    local ok, a, b, c, d = pcall(fn, ...)
    if not ok then
        return false, nil
    end
    return true, a, b, c, d
end

local function extractItemIDFromString(itemString)
    if type(itemString) ~= "string" then
        return nil
    end
    local id = itemString:match("^item:(%d+)") or itemString:match("|Hitem:(%d+)")
    if id then
        return tonumber(id)
    end
    return nil
end

local function formatStandingText(standingID, factionName)
    local label = STANDING_LABELS[standingID] or (standingID and ("Standing " .. tostring(standingID))) or "Reputation"
    if type(factionName) == "string" and factionName ~= "" then
        return label .. " with " .. factionName
    end
    return label
end

local function buildAlternativeText(src)
    local kind = src.type
    if kind == "drop" then
        local parts = {}
        if type(src.zone) == "string" and src.zone ~= "" then
            parts[#parts + 1] = src.zone
        end
        if type(src.npc) == "string" and src.npc ~= "" then
            parts[#parts + 1] = src.npc
        end
        local base = #parts > 0 and table.concat(parts, " - ") or "Drop"
        if type(src.pct) == "number" and src.pct > 0 then
            base = base .. string.format(" (%.1f%%)", src.pct)
        end
        if src.raid then
            base = base .. " [Raid]"
        end
        return base
    elseif kind == "quest" then
        local label = (type(src.name) == "string" and src.name ~= "") and src.name or "Quest"
        if type(src.level) == "number" and src.level > 0 then
            label = label .. string.format(" (L%d)", src.level)
        end
        return label
    elseif kind == "crafted" then
        local prof = (type(src.profession) == "string" and src.profession ~= "") and src.profession or "Crafted"
        if type(src.skill) == "number" and src.skill > 0 then
            prof = prof .. string.format(" (%d)", src.skill)
        end
        if src.bop then
            prof = prof .. " [BoP]"
        end
        return prof
    elseif kind == "vendor" then
        local name = (type(src.name) == "string" and src.name ~= "") and src.name or "Vendor"
        if type(src.zone) == "string" and src.zone ~= "" then
            name = name .. " (" .. src.zone .. ")"
        end
        return name
    end
    return nil
end

local function parseGainArgs(optsOrSpecLine, extraOpts)
    local specLine = 1
    local later = false
    local fallbackLater = false

    if type(optsOrSpecLine) == "table" then
        specLine = tonumber(optsOrSpecLine.specLine or optsOrSpecLine.line) or 1
        later = optsOrSpecLine.later and true or false
        fallbackLater = optsOrSpecLine.fallbackLater and true or false
    else
        specLine = tonumber(optsOrSpecLine) or 1
        if type(extraOpts) == "table" then
            later = extraOpts.later and true or false
            fallbackLater = extraOpts.fallbackLater and true or false
        end
    end

    if specLine < 1 then
        specLine = 1
    end
    return specLine, later, fallbackLater
end

function ItemIntel:SetAdapter(adapter)
    customAdapter = adapter
    hookedChangedAPI = nil
    hookedWishListAPI = nil
    self:InvalidateCache()
end

function ItemIntel:ResetAdapter()
    customAdapter = nil
    hookedChangedAPI = nil
    hookedWishListAPI = nil
    self:InvalidateCache()
end

function ItemIntel:GetAPI()
    local flb = getFLBTable()
    if type(flb) ~= "table" then
        return nil, "ForeverLevelingBiS is not installed or enabled (ForeverLevelingBiS_API missing)."
    end
    if type(flb.version) ~= "number" or flb.version < MIN_FLB_VERSION then
        return nil, string.format(
            "ForeverLevelingBiS API v%s is unsupported (v%d+ required).",
            tostring(flb.version),
            MIN_FLB_VERSION
        )
    end
    return flb, nil
end

function ItemIntel:GetVersion()
    local flb = getFLBTable()
    if type(flb) == "table" and type(flb.version) == "number" then
        return flb.version
    end
    return nil
end

function ItemIntel:IsAvailable()
    local flb = self:GetAPI()
    return flb ~= nil
end

function ItemIntel:SupportsWishList()
    local flb = self:GetAPI()
    if not flb or flb.version < WISH_LIST_VERSION then
        return false
    end
    return type(flb.GetWishLists) == "function" or type(flb.GetWishList) == "function"
end

function ItemIntel:SupportsTelemetry()
    local flb = self:GetAPI()
    if not flb or flb.version < TELEMETRY_VERSION then
        return false
    end
    return type(flb.GetTotals) == "function"
        or type(flb.GetHit) == "function"
        or type(flb.GetExpertise) == "function"
        or type(flb.GetDefense) == "function"
        or type(flb.GetWeights) == "function"
        or type(flb.GetBuild) == "function"
end

function ItemIntel:GetUpgradeThreshold()
    local flb = self:GetAPI()
    if flb and type(flb.UPGRADE_GAIN) == "number" then
        return flb.UPGRADE_GAIN
    end
    return DEFAULT_UPGRADE_THRESHOLD
end

function ItemIntel:InvalidateWishList()
    wishListCache = nil
end

function ItemIntel:InvalidateTelemetry()
    telemetryCache = {}
end

function ItemIntel:InvalidateCache()
    gainCache = {}
    scoreCache = {}
    sourcesCache = {}
    wishListCache = nil
    telemetryCache = {}
end

function ItemIntel:Subscribe(onChanged, onWishListChanged)
    local flb = self:GetAPI()
    if not flb then
        return false, false
    end

    local changedOk = (hookedChangedAPI == flb)
    if not changedOk and type(flb.OnChanged) == "function" then
        local ok = pcall(flb.OnChanged, function(...)
            self:InvalidateCache()
            if type(onChanged) == "function" then
                onChanged(...)
            end
        end)
        if ok then
            hookedChangedAPI = flb
            changedOk = true
        end
    end

    local wishListOk = (hookedWishListAPI == flb)
    if not wishListOk and type(flb.OnWishListChanged) == "function" then
        local ok = pcall(flb.OnWishListChanged, function(...)
            self:InvalidateWishList()
            if type(onWishListChanged) == "function" then
                onWishListChanged(...)
            end
        end)
        if ok then
            hookedWishListAPI = flb
            wishListOk = true
        end
    end

    return changedOk, wishListOk
end

function ItemIntel:GetGain(itemLinkOrID, optsOrSpecLine, extraOpts)
    if itemLinkOrID == nil then
        return nil, false, false
    end
    local flb = self:GetAPI()
    if not flb or type(flb.GetGain) ~= "function" then
        return nil, false, false
    end

    local specLine, later, fallbackLater = parseGainArgs(optsOrSpecLine, extraOpts)
    local mode
    if later and not fallbackLater then
        mode = "later"
    elseif later or fallbackLater then
        mode = "fb"
    else
        mode = "now"
    end
    local cacheKey = tostring(itemLinkOrID) .. "|" .. tostring(specLine) .. "|" .. mode
    local cached = gainCache[cacheKey]
    if cached ~= nil then
        return cached.gain, false, cached.isLater
    end

    -- Build clean options containing only allowed fields for unowned Auction House items.
    local gain, loading
    local isLater = false
    if later and not fallbackLater then
        local callOpts = { later = true }
        gain, loading = flb.GetGain(itemLinkOrID, specLine, callOpts)
        if gain ~= nil then
            isLater = true
        end
    else
        gain, loading = flb.GetGain(itemLinkOrID, specLine)
        if gain == nil and not loading and (later or fallbackLater) then
            local callOpts = { later = true }
            gain, loading = flb.GetGain(itemLinkOrID, specLine, callOpts)
            if gain ~= nil then
                isLater = true
            end
        end
    end

    local isLoading = loading and true or false
    if not isLoading then
        gainCache[cacheKey] = {
            gain = gain,
            isLater = isLater,
        }
    end
    return gain, isLoading, isLater
end

function ItemIntel:ScoreItem(itemLinkOrID, optsOrSpecLine)
    if itemLinkOrID == nil then
        return nil, false
    end
    local flb = self:GetAPI()
    if not flb or type(flb.ScoreItem) ~= "function" then
        return nil, false
    end

    local specLine = parseGainArgs(optsOrSpecLine, nil)
    local cacheKey = tostring(itemLinkOrID) .. "|" .. tostring(specLine)
    local cached = scoreCache[cacheKey]
    if cached ~= nil then
        return cached.score, false
    end

    -- Second argument to FLB.ScoreItem is always false for unowned Auction House listings.
    local score, loading = flb.ScoreItem(itemLinkOrID, false, specLine)
    local isLoading = loading and true or false
    if not isLoading then
        scoreCache[cacheKey] = {
            score = score,
        }
    end
    return score, isLoading
end

function ItemIntel:GetInstantInfo(itemIDOrLink)
    if itemIDOrLink == nil then
        return nil
    end
    local _, itemType, itemSubType, equipLoc, icon, classID, subClassID = callItemInfoInstant(itemIDOrLink)
    return equipLoc, icon, classID, subClassID, itemType, itemSubType
end

function ItemIntel:GetItemInfo(itemIDOrLink)
    if itemIDOrLink == nil then
        return nil
    end
    return callItemInfo(itemIDOrLink)
end

function ItemIntel:RequestLoadItemData(itemID)
    callRequestLoadItemData(itemID)
end

function ItemIntel:GetEquippedItemLink(slotID)
    if slotID == nil then
        return nil
    end
    return callInventoryItemLink(slotID)
end

function ItemIntel:CanWearOrMatchSlot(itemIDOrLink, slotFilter, charModule)
    local equipLoc, icon = self:GetInstantInfo(itemIDOrLink)
    if not slotFilter or slotFilter == "" or slotFilter == "ALL" then
        return true, equipLoc, icon
    end
    local char = charModule or NS.Char
    if type(equipLoc) == "string" and equipLoc ~= "" and char and type(char.MatchesSlotFilter) == "function" then
        return char:MatchesSlotFilter(equipLoc, slotFilter) and true or false, equipLoc, icon
    end
    return true, equipLoc, icon
end

function ItemIntel:GetSources(itemLinkOrID, fallbackItemID)
    local cacheKey = itemLinkOrID or fallbackItemID
    if cacheKey == nil then
        return {
            vendorPrice = nil,
            vendorRepBlocked = false,
            vendorRepFaction = nil,
            vendorRepStanding = nil,
            vendorRepText = nil,
            alternatives = {},
            raw = nil,
        }
    end

    local cached = sourcesCache[cacheKey]
    if cached ~= nil then
        return cached
    end

    local result = {
        vendorPrice = nil,
        vendorRepBlocked = false,
        vendorRepFaction = nil,
        vendorRepStanding = nil,
        vendorRepText = nil,
        alternatives = {},
        raw = nil,
    }

    local flb = self:GetAPI()
    if not flb or type(flb.GetSources) ~= "function" then
        sourcesCache[cacheKey] = result
        return result
    end

    local sources = flb.GetSources(itemLinkOrID)
    if type(sources) ~= "table" and fallbackItemID and fallbackItemID ~= itemLinkOrID then
        sources = flb.GetSources(fallbackItemID)
    end
    result.raw = type(sources) == "table" and sources or nil

    if type(sources) == "table" then
        local bestOpenPrice = nil
        local bestBlockedPrice = nil
        local blockedFaction = nil
        local blockedStanding = nil
        local blockedText = nil

        for i = 1, #sources do
            local src = sources[i]
            if type(src) == "table" then
                local kind = src.type
                local text = buildAlternativeText(src)
                if kind == "vendor" then
                    local price = (type(src.price) == "number" and src.price > 0) and src.price or nil
                    local repFaction = src.repFaction
                    local repStanding = tonumber(src.repStanding)
                    local isRepBlocked = false
                    local repText = nil

                    if repFaction and repStanding and repStanding > 0 then
                        local factionName, _, standingID = callFactionInfoByID(repFaction)
                        if type(standingID) == "number" and standingID < repStanding then
                            isRepBlocked = true
                            repText = "Requires " .. formatStandingText(repStanding, factionName)
                        end
                    end

                    if price then
                        if isRepBlocked then
                            if not bestBlockedPrice or price < bestBlockedPrice then
                                bestBlockedPrice = price
                                blockedFaction = repFaction
                                blockedStanding = repStanding
                                blockedText = repText
                            end
                        else
                            if not bestOpenPrice or price < bestOpenPrice then
                                bestOpenPrice = price
                            end
                        end
                    end

                    if text then
                        result.alternatives[#result.alternatives + 1] = {
                            kind = "vendor",
                            text = text,
                            price = price,
                            repBlocked = isRepBlocked,
                            repText = repText,
                        }
                    end
                elseif kind == "drop" or kind == "quest" or kind == "crafted" then
                    if text then
                        result.alternatives[#result.alternatives + 1] = {
                            kind = kind,
                            text = text,
                        }
                    end
                end
            end
        end

        if bestOpenPrice then
            result.vendorPrice = bestOpenPrice
            result.vendorRepBlocked = false
        elseif bestBlockedPrice then
            result.vendorPrice = nil
            result.vendorRepBlocked = true
            result.vendorRepFaction = blockedFaction
            result.vendorRepStanding = blockedStanding
            result.vendorRepText = blockedText
        end
    end

    sourcesCache[cacheKey] = result
    return result
end

local function appendNormalizedWishItems(out, listName, isAccount, items)
    if type(items) ~= "table" then
        return
    end
    for i = 1, #items do
        local entry = items[i]
        if type(entry) == "table" then
            local itemString = (type(entry.itemString) == "string" and entry.itemString ~= "") and entry.itemString or nil
            local itemID = tonumber(entry.id) or extractItemIDFromString(itemString)
            if itemID or itemString then
                out[#out + 1] = {
                    itemID = itemID,
                    itemString = itemString,
                    listName = listName,
                    isAccount = isAccount and true or false,
                    addedBy = (type(entry.by) == "string" and entry.by ~= "") and entry.by or nil,
                }
            end
        elseif type(entry) == "number" then
            out[#out + 1] = {
                itemID = entry,
                itemString = nil,
                listName = listName,
                isAccount = isAccount and true or false,
                addedBy = nil,
            }
        end
    end
end

function ItemIntel:GetWishListEntries()
    if wishListCache then
        return wishListCache.entries
    end

    local entries = {}
    local flb = self:GetAPI()
    if flb then
        if type(flb.GetWishLists) == "function" then
            local ok, lists = safeInvoke(flb.GetWishLists)
            if ok and type(lists) == "table" then
                for i = 1, #lists do
                    local list = lists[i]
                    if type(list) == "table" then
                        local name = (type(list.name) == "string" and list.name ~= "") and list.name or "Wish List"
                        local isAccount = list.account and true or false
                        appendNormalizedWishItems(entries, name, isAccount, list.items)
                    end
                end
            end
        elseif type(flb.GetWishList) == "function" then
            local ok, items = safeInvoke(flb.GetWishList)
            if ok and type(items) == "table" then
                appendNormalizedWishItems(entries, "Wish List", false, items)
            end
        end
    end

    local byItemID = {}
    local byItemString = {}
    for i = 1, #entries do
        local e = entries[i]
        if e.itemID then
            local bucket = byItemID[e.itemID]
            if not bucket then
                bucket = {}
                byItemID[e.itemID] = bucket
            end
            bucket[#bucket + 1] = e
        end
        if e.itemString then
            local bucket = byItemString[e.itemString]
            if not bucket then
                bucket = {}
                byItemString[e.itemString] = bucket
            end
            bucket[#bucket + 1] = e
        end
    end

    wishListCache = {
        entries = entries,
        byItemID = byItemID,
        byItemString = byItemString,
        count = #entries,
    }
    return entries
end

function ItemIntel:GetWishListIndex()
    if not wishListCache then
        self:GetWishListEntries()
    end
    return wishListCache
end

function ItemIntel:GetCharacterTelemetry(specLine)
    local line = tonumber(specLine) or 1
    if line < 1 then
        line = 1
    end
    local cached = telemetryCache[line]
    if cached ~= nil then
        return cached
    end

    local flb = self:GetAPI()
    local data = {
        specLine = line,
        version = flb and flb.version or nil,
        totals = nil,
        bisPercent = nil,
        hit = nil,
        expertise = nil,
        defense = nil,
        weights = nil,
        weightsInfo = nil,
        build = nil,
    }

    if not flb then
        telemetryCache[line] = data
        return data
    end

    if type(flb.GetTotals) == "function" then
        local ok, totals = safeInvoke(flb.GetTotals, line)
        if ok and type(totals) == "table" then
            data.totals = totals
            local worn = tonumber(totals.worn)
            local best = tonumber(totals.best)
            if worn and best and best > 0 then
                data.bisPercent = (worn / best) * 100
            end
        end
    end

    if type(flb.GetHit) == "function" then
        local ok, hit = safeInvoke(flb.GetHit)
        if ok and hit ~= nil then
            data.hit = hit
        end
    end

    if type(flb.GetExpertise) == "function" then
        local ok, expertise = safeInvoke(flb.GetExpertise)
        if ok and expertise ~= nil then
            data.expertise = expertise
        end
    end

    if type(flb.GetDefense) == "function" then
        local ok, defense = safeInvoke(flb.GetDefense)
        if ok and defense ~= nil then
            data.defense = defense
        end
    end

    if type(flb.GetWeights) == "function" then
        local ok, weights, info = safeInvoke(flb.GetWeights)
        if ok then
            data.weights = weights
            data.weightsInfo = info
        end
    end

    if type(flb.GetBuild) == "function" then
        local spec, _, flbClass = nil, nil, nil
        if type(flb.GetSpec) == "function" then
            local okSpec, s, _, c = safeInvoke(flb.GetSpec)
            if okSpec then
                spec = s
                flbClass = c
            end
        end
        local classFile = flbClass
        if not classFile or classFile == "" then
            local _, englishClass = callUnitClass()
            classFile = englishClass
        end
        if classFile then
            local okBuild, build = safeInvoke(flb.GetBuild, classFile, spec)
            if okBuild and build ~= nil then
                data.build = build
            end
        end
    end

    telemetryCache[line] = data
    return data
end
