local _, NS = ...
NS = NS or {}

local Eval = {}
NS.Eval = Eval

local cacheEpoch = 0
local cacheSpecLine = nil
local cacheIncludeLater = nil
local itemInfoCache = {}
local requestedLoad = {}
local equippedCache = {}
local marketCache = {}

local EQUIP_LOC_TO_SLOTS = {
    INVTYPE_HEAD = { 1 },
    INVTYPE_NECK = { 2 },
    INVTYPE_SHOULDER = { 3 },
    INVTYPE_BODY = { 4 },
    INVTYPE_CHEST = { 5 },
    INVTYPE_ROBE = { 5 },
    INVTYPE_WAIST = { 6 },
    INVTYPE_LEGS = { 7 },
    INVTYPE_FEET = { 8 },
    INVTYPE_WRIST = { 9 },
    INVTYPE_HAND = { 10 },
    INVTYPE_FINGER = { 11, 12 },
    INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_CLOAK = { 15 },
    INVTYPE_WEAPON = { 16 },
    INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_2HWEAPON = { 16 },
    INVTYPE_WEAPONOFFHAND = { 17 },
    INVTYPE_SHIELD = { 17 },
    INVTYPE_HOLDABLE = { 17 },
    INVTYPE_RANGED = { 18 },
    INVTYPE_RANGEDRIGHT = { 18 },
    INVTYPE_THROWN = { 18 },
    INVTYPE_RELIC = { 18 },
    INVTYPE_TABARD = { 19 },
}

local SLOT_BUCKET_MAP = {
    INVTYPE_HEAD = "HEAD",
    INVTYPE_NECK = "NECK",
    INVTYPE_SHOULDER = "SHOULDER",
    INVTYPE_BODY = "BODY",
    INVTYPE_CHEST = "CHEST",
    INVTYPE_ROBE = "CHEST",
    INVTYPE_WAIST = "WAIST",
    INVTYPE_LEGS = "LEGS",
    INVTYPE_FEET = "FEET",
    INVTYPE_WRIST = "WRIST",
    INVTYPE_HAND = "HAND",
    INVTYPE_CLOAK = "CLOAK",
    INVTYPE_FINGER = "FINGER",
    INVTYPE_TRINKET = "TRINKET",
    INVTYPE_2HWEAPON = "TWOHAND",
    INVTYPE_WEAPONMAINHAND = "MAINHAND",
    INVTYPE_WEAPON = "MAINHAND",
    INVTYPE_WEAPONOFFHAND = "OFFHAND",
    INVTYPE_SHIELD = "OFFHAND",
    INVTYPE_HOLDABLE = "OFFHAND",
    INVTYPE_RANGED = "RANGED",
    INVTYPE_RANGEDRIGHT = "RANGED",
    INVTYPE_THROWN = "RANGED",
    INVTYPE_RELIC = "RANGED",
    INVTYPE_TABARD = "TABARD",
}

local SLOT_BUCKET_CAP = {
    HEAD = 1,
    NECK = 1,
    SHOULDER = 1,
    BODY = 1,
    CHEST = 1,
    WAIST = 1,
    LEGS = 1,
    FEET = 1,
    WRIST = 1,
    HAND = 1,
    CLOAK = 1,
    FINGER = 2,
    TRINKET = 2,
    TWOHAND = 1,
    MAINHAND = 1,
    OFFHAND = 1,
    RANGED = 1,
    TABARD = 1,
}

function Eval:InvalidateCache()
    cacheEpoch = cacheEpoch + 1
    cacheSpecLine = nil
    cacheIncludeLater = nil
    itemInfoCache = {}
    requestedLoad = {}
    equippedCache = {}
    marketCache = {}
end

if type(NS.RegisterCallback) == "function" then
    NS.RegisterCallback("FLB_CHANGED", function()
        Eval:InvalidateCache()
    end)
end

local function ensureEpoch(specLine, includeLater)
    if cacheSpecLine ~= specLine or cacheIncludeLater ~= includeLater then
        Eval:InvalidateCache()
        cacheSpecLine = specLine
        cacheIncludeLater = includeLater
    end
end

local function getItemInfo(linkOrID)
    if NS.ItemIntel and type(NS.ItemIntel.GetItemInfo) == "function" then
        return NS.ItemIntel:GetItemInfo(linkOrID)
    end
    return nil
end

local function requestLoadOnce(itemID)
    if itemID and not requestedLoad[itemID] then
        requestedLoad[itemID] = true
        if NS.ItemIntel and type(NS.ItemIntel.RequestLoadItemData) == "function" then
            NS.ItemIntel:RequestLoadItemData(itemID)
        end
    end
end

local function getCachedItemInfo(linkOrID)
    local cached = itemInfoCache[linkOrID]
    if cached ~= nil then
        return cached.name, cached.resolvedLink, cached.quality, cached.reqLevel, cached.equipLoc, cached.icon
    end
    local name, resolvedLink, quality, _, reqLevel, _, _, _, equipLoc, icon = getItemInfo(linkOrID)
    if name == nil and resolvedLink == nil and quality == nil and reqLevel == nil and equipLoc == nil and icon == nil then
        return nil
    end
    itemInfoCache[linkOrID] = {
        name = name,
        resolvedLink = resolvedLink,
        quality = quality,
        reqLevel = reqLevel,
        equipLoc = equipLoc,
        icon = icon,
    }
    return name, resolvedLink, quality, reqLevel, equipLoc, icon
end

local function extractItemString(link)
    if type(link) ~= "string" then
        return nil
    end
    return link:match("|H(item:[^|]+)|h")
end

local function parseLinkIDAndSuffix(link)
    if type(link) ~= "string" then
        return nil, 0
    end
    local idStr, suffixStr = link:match("item:(%d+):[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(-?%d+)")
    if not idStr then
        idStr = link:match("item:(%d+)")
    end
    return idStr and tonumber(idStr) or nil, suffixStr and tonumber(suffixStr) or 0
end

local function normalizeItemIdentity(itemKey, itemLink, fallbackID)
    local itemID = fallbackID
    local itemLevel = 0
    local suffix = 0

    if type(itemKey) == "table" then
        itemID = tonumber(itemKey.itemID) or itemID
        itemLevel = tonumber(itemKey.itemLevel) or 0
        suffix = tonumber(itemKey.itemSuffix) or 0
    end

    if type(itemLink) == "string" and itemLink ~= "" then
        local linkID, linkSuffix = parseLinkIDAndSuffix(itemLink)
        if not itemID and linkID then
            itemID = linkID
        end
        if suffix == 0 and linkSuffix and linkSuffix ~= 0 then
            suffix = linkSuffix
        end
    end

    return tostring(itemID or 0) .. ":" .. tostring(itemLevel) .. ":" .. tostring(suffix)
end

local function getDedupeKey(raw, resolvedLink)
    local link = raw.itemLink or resolvedLink
    local itemID = raw.itemID or (raw.itemKey and raw.itemKey.itemID)
    return normalizeItemIdentity(raw.itemKey, link, itemID)
end

local function matchWishListEntry(wishIndex, itemID, itemLink)
    if not wishIndex then
        return nil
    end
    if itemLink then
        local itemStr = extractItemString(itemLink)
        if itemStr and wishIndex.byItemString and wishIndex.byItemString[itemStr] then
            return wishIndex.byItemString[itemStr][1]
        end
        if wishIndex.byItemString and wishIndex.byItemString[itemLink] then
            return wishIndex.byItemString[itemLink][1]
        end
    end
    if itemID and wishIndex.byItemID and wishIndex.byItemID[itemID] then
        return wishIndex.byItemID[itemID][1]
    end
    return nil
end

local function isBetterDuplicate(candidate, existing)
    if candidate.buyoutCopper ~= existing.buyoutCopper then
        return candidate.buyoutCopper < existing.buyoutCopper
    end
    if candidate.isEstimate ~= existing.isEstimate then
        return not candidate.isEstimate
    end
    if candidate.gain ~= existing.gain then
        return candidate.gain > existing.gain
    end
    return false
end

local function comparePrice(a, b)
    if a.buyoutCopper ~= b.buyoutCopper then
        return a.buyoutCopper < b.buyoutCopper
    end
    if a.gain ~= b.gain then
        return a.gain > b.gain
    end
    return (a.name or "") < (b.name or "")
end

local function compareValue(a, b)
    if a.costPerGain ~= b.costPerGain then
        return a.costPerGain < b.costPerGain
    end
    if a.buyoutCopper ~= b.buyoutCopper then
        return a.buyoutCopper < b.buyoutCopper
    end
    if a.gain ~= b.gain then
        return a.gain > b.gain
    end
    return (a.name or "") < (b.name or "")
end

local function compareGain(a, b)
    if a.gain ~= b.gain then
        return a.gain > b.gain
    end
    if a.buyoutCopper ~= b.buyoutCopper then
        return a.buyoutCopper < b.buyoutCopper
    end
    return (a.name or "") < (b.name or "")
end

local function compareBasketRatio(a, b)
    local ra = a.gain / math.max(a.buyoutCopper, 1)
    local rb = b.gain / math.max(b.buyoutCopper, 1)
    if ra ~= rb then
        return ra > rb
    end
    if a.gain ~= b.gain then
        return a.gain > b.gain
    end
    if a.buyoutCopper ~= b.buyoutCopper then
        return a.buyoutCopper < b.buyoutCopper
    end
    return (a.name or "") < (b.name or "")
end

local function resolveOption(opts, key, fallback)
    if opts and opts[key] ~= nil then
        return opts[key]
    end
    if NS.GetOption then
        local val = NS.GetOption(key)
        if val ~= nil then
            return val
        end
    end
    return fallback
end

local function normalizeSpecLineMeta(specLines, idx)
    local entry = type(specLines) == "table" and specLines[idx] or nil
    if type(entry) == "table" then
        local label = entry.label or entry.name or ("Spec " .. tostring(idx))
        return label, entry.icon
    elseif type(entry) == "string" and entry ~= "" then
        return entry, nil
    end
    return "Spec " .. tostring(idx), nil
end

local function getEquippedInfo(intel, equipLoc, specLine)
    if type(equipLoc) ~= "string" or equipLoc == "" then
        return nil, nil, false
    end
    local cacheKey = equipLoc .. "|" .. tostring(specLine)
    local cached = equippedCache[cacheKey]
    if cached ~= nil then
        return cached.link, cached.score, cached.isEmpty
    end

    local slotIDs = EQUIP_LOC_TO_SLOTS[equipLoc]
    if not slotIDs or type(intel.GetEquippedItemLink) ~= "function" then
        local info = { link = nil, score = nil, isEmpty = false }
        equippedCache[cacheKey] = info
        return nil, nil, false
    end

    local chosenLink = nil
    local chosenScore = nil
    local hasEmpty = false

    for i = 1, #slotIDs do
        local link = intel:GetEquippedItemLink(slotIDs[i])
        if not link or link == "" then
            hasEmpty = true
            break
        end
        local score = nil
        if type(intel.ScoreItem) == "function" then
            local s = intel:ScoreItem(link, specLine)
            if type(s) == "number" then
                score = s
            end
        end
        if chosenLink == nil then
            chosenLink = link
            chosenScore = score
        elseif score ~= nil and (chosenScore == nil or score < chosenScore) then
            chosenLink = link
            chosenScore = score
        end
    end

    local info
    if hasEmpty then
        info = { link = nil, score = nil, isEmpty = true }
    else
        info = { link = chosenLink, score = chosenScore, isEmpty = false }
    end
    equippedCache[cacheKey] = info
    return info.link, info.score, info.isEmpty
end

local function getAuctionatorMarketInfo(itemLink, buyoutCopper)
    if type(itemLink) ~= "string" or itemLink == "" then
        return nil, nil, nil
    end
    if not Auctionator or type(Auctionator.API) ~= "table" or type(Auctionator.API.v1) ~= "table" then
        return nil, nil, nil
    end
    local api = Auctionator.API.v1

    local cached = marketCache[itemLink]
    local price, age
    if cached ~= nil then
        price = cached.price
        age = cached.age
    else
        if type(api.GetAuctionPriceByItemLink) == "function" then
            local okP, p = pcall(api.GetAuctionPriceByItemLink, "ForeverAuctionUpgrades", itemLink)
            if okP and type(p) == "number" and p > 0 then
                price = p
            end
        end
        if type(api.GetAuctionAgeByItemLink) == "function" then
            local okA, a = pcall(api.GetAuctionAgeByItemLink, "ForeverAuctionUpgrades", itemLink)
            if okA and type(a) == "number" and a >= 0 then
                age = a
            end
        end
        marketCache[itemLink] = {
            price = price or false,
            age = age,
        }
        if price == false then
            price = nil
        end
    end

    if price == false then
        price = nil
    end
    if not price or price <= 0 then
        return nil, nil, nil
    end
    local deltaPct = math.floor(((buyoutCopper - price) / price) * 100 + 0.5)
    return price, deltaPct, age
end

local function filterListing(raw, ctx)
    if type(raw) ~= "table" then
        return nil
    end
    local buyoutCopper = raw.buyoutCopper
    local itemID = raw.itemID or (raw.itemKey and raw.itemKey.itemID)
    local linkOrID = raw.itemLink or itemID

    if type(buyoutCopper) ~= "number" or buyoutCopper <= 0 or linkOrID == nil then
        return nil
    end
    if ctx.maxBudgetCopper and ctx.maxBudgetCopper > 0 and buyoutCopper > ctx.maxBudgetCopper then
        return nil
    end

    if not ctx.includeIgnored and type(NS.IsItemIgnored) == "function" then
        local ignoreKey = raw.itemKey or raw.itemLink or itemID
        if NS.IsItemIgnored(ignoreKey) then
            ctx.stats.filteredByIgnore = ctx.stats.filteredByIgnore + 1
            return nil
        end
    end

    local slotPassed = true
    local instantEquipLoc, instantIcon
    if ctx.hasSlotFilter and itemID ~= nil then
        slotPassed, instantEquipLoc, instantIcon = ctx.intel:CanWearOrMatchSlot(itemID, ctx.slotFilter, NS.Char)
    end
    if not slotPassed then
        return nil
    end

    local name, resolvedLink, quality, reqLevel, equipLoc, icon = getCachedItemInfo(linkOrID)
    local itemLink = raw.itemLink or resolvedLink
    if (not equipLoc or equipLoc == "") and instantEquipLoc and instantEquipLoc ~= "" then
        equipLoc = instantEquipLoc
    end
    if not icon and instantIcon then
        icon = instantIcon
    end

    if ctx.hasSlotFilter and equipLoc and equipLoc ~= "" then
        if not NS.Char:MatchesSlotFilter(equipLoc, ctx.slotFilter) then
            return nil
        end
    end

    return {
        raw = raw,
        buyoutCopper = buyoutCopper,
        itemID = itemID,
        linkOrID = linkOrID,
        name = name,
        resolvedLink = resolvedLink,
        itemLink = itemLink,
        quality = quality,
        reqLevel = reqLevel,
        equipLoc = equipLoc,
        icon = icon,
    }
end

local function computeMultiSpecGains(intel, linkOrID, specLines, includeLater)
    if type(specLines) ~= "table" or #specLines == 0 then
        return nil
    end
    local gains = {}
    for i = 1, #specLines do
        local label, icon = normalizeSpecLineMeta(specLines, i)
        local g, _, isLat = intel:GetGain(linkOrID, i, { fallbackLater = includeLater })
        gains[i] = {
            index = i,
            label = label,
            icon = icon,
            gain = g,
            isLater = isLat and true or false,
        }
    end
    return gains
end

local function scoreListing(meta, ctx)
    local gain, loading, isLater = ctx.intel:GetGain(meta.linkOrID, ctx.specLine, { fallbackLater = ctx.includeLater })
    if loading or (meta.name == nil and gain == nil) then
        requestLoadOnce(meta.itemID)
        ctx.anyLoading = true
        ctx.stats.pendingLoad = ctx.stats.pendingLoad + 1
        return nil
    end

    ctx.stats.evaluated = ctx.stats.evaluated + 1
    if type(gain) ~= "number" or gain <= 0 or gain < ctx.minGain then
        return nil
    end

    if ctx.hasSlotFilter and not NS.Char:MatchesSlotFilter(meta.equipLoc, ctx.slotFilter) then
        return nil
    end
    if ctx.minQuality and meta.quality and meta.quality < ctx.minQuality then
        return nil
    end

    if meta.name == nil and meta.itemID then
        requestLoadOnce(meta.itemID)
        ctx.anyLoading = true
    end

    local score, scoreLoading = ctx.intel:ScoreItem(meta.linkOrID, ctx.specLine)
    if scoreLoading then
        requestLoadOnce(meta.itemID)
        ctx.anyLoading = true
    end

    local pctGain
    if type(score) == "number" and score > gain then
        pctGain = (gain / (score - gain)) * 100
    else
        pctGain = 100
    end

    local specGains = nil
    if ctx.multiSpec then
        specGains = computeMultiSpecGains(ctx.intel, meta.linkOrID, ctx.specLines, ctx.includeLater)
    end

    return {
        gain = gain,
        score = score,
        pctGain = pctGain,
        costPerGain = meta.buyoutCopper / gain,
        isLater = isLater,
        specGains = specGains,
    }
end

local function enrichListing(meta, scored, ctx)
    local raw = meta.raw
    local wishMatch = matchWishListEntry(ctx.wishIndex, meta.itemID, meta.itemLink)
    local srcInfo = ctx.intel:GetSources(meta.linkOrID, meta.itemID)
    local slotLabel = (NS.Char and NS.Char:GetSlotLabel(meta.equipLoc)) or ""
    local eqLink, eqScore, isEmptySlot = getEquippedInfo(ctx.intel, meta.equipLoc, ctx.specLine)
    local marketPrice, marketDeltaPct, marketAge = getAuctionatorMarketInfo(meta.itemLink, meta.buyoutCopper)

    local prevPriceCopper = nil
    local priceDeltaCopper = nil
    if type(NS.GetPreviousPrice) == "function" then
        local prevKey = raw.itemKey or meta.itemLink or meta.itemID
        local prev = NS.GetPreviousPrice(prevKey)
        if type(prev) == "number" and prev > 0 then
            prevPriceCopper = prev
            priceDeltaCopper = meta.buyoutCopper - prev
        end
    end

    return {
        itemKey = raw.itemKey,
        itemID = meta.itemID,
        itemLink = meta.itemLink,
        name = meta.name or ("Item #" .. tostring(meta.itemID)),
        quality = meta.quality or 1,
        icon = meta.icon,
        reqLevel = meta.reqLevel or 0,
        equipLoc = meta.equipLoc or "",
        slotLabel = slotLabel,
        auctionID = raw.auctionID,
        buyoutCopper = meta.buyoutCopper,
        bidCopper = raw.bidCopper,
        quantity = raw.quantity or 1,
        gain = scored.gain,
        score = scored.score,
        pctGain = scored.pctGain,
        costPerGain = scored.costPerGain,
        isLater = scored.isLater,
        specGains = scored.specGains,
        isBestForSlot = false,
        bestSlotSpecs = nil,
        isWishList = (wishMatch ~= nil),
        wishListName = wishMatch and wishMatch.listName or nil,
        wishListAccount = wishMatch and wishMatch.isAccount or false,
        wishListBy = wishMatch and wishMatch.addedBy or nil,
        vendorPrice = srcInfo.vendorPrice,
        vendorRepBlocked = srcInfo.vendorRepBlocked and true or false,
        vendorRepText = srcInfo.vendorRepText,
        sourceAlternatives = srcInfo.alternatives,
        equippedLink = eqLink,
        equippedScore = eqScore,
        isEmptySlot = isEmptySlot,
        marketPriceCopper = marketPrice,
        marketDeltaPct = marketDeltaPct,
        marketAgeDays = marketAge,
        prevPriceCopper = prevPriceCopper,
        priceDeltaCopper = priceDeltaCopper,
        isEstimate = raw.isEstimate and true or false,
    }
end

local function dedupeInsert(results, dedupeIndex, entry, raw, resolvedLink)
    local key = getDedupeKey(raw, resolvedLink)
    local existingIdx = dedupeIndex[key]
    if existingIdx then
        if isBetterDuplicate(entry, results[existingIdx]) then
            results[existingIdx] = entry
        end
    else
        local nextIdx = #results + 1
        results[nextIdx] = entry
        dedupeIndex[key] = nextIdx
    end
end

local function markBestForSlot(results, multiSpec)
    local bestByBucket = {}
    local bestByBucketSpec = {}

    for i = 1, #results do
        local entry = results[i]
        local bucket = SLOT_BUCKET_MAP[entry.equipLoc] or entry.equipLoc
        if bucket and bucket ~= "" then
            local prevBest = bestByBucket[bucket]
            if not prevBest or compareValue(entry, prevBest) then
                bestByBucket[bucket] = entry
            end

            if multiSpec and type(entry.specGains) == "table" then
                local specMap = bestByBucketSpec[bucket]
                if not specMap then
                    specMap = {}
                    bestByBucketSpec[bucket] = specMap
                end
                for s = 1, #entry.specGains do
                    local sg = entry.specGains[s]
                    if sg and type(sg.gain) == "number" and sg.gain > 0 then
                        local prevSpec = specMap[sg.index]
                        if not prevSpec or sg.gain > prevSpec.gain
                            or (sg.gain == prevSpec.gain and entry.buyoutCopper < prevSpec.entry.buyoutCopper)
                        then
                            specMap[sg.index] = { gain = sg.gain, entry = entry }
                        end
                    end
                end
            end
        end
    end

    for _, entry in pairs(bestByBucket) do
        entry.isBestForSlot = true
    end

    if multiSpec then
        for _, specMap in pairs(bestByBucketSpec) do
            for specIdx, rec in pairs(specMap) do
                if not rec.entry.bestSlotSpecs then
                    rec.entry.bestSlotSpecs = {}
                end
                rec.entry.bestSlotSpecs[specIdx] = true
            end
        end
    end
end

local function sortResults(results, sortMode)
    if sortMode == "VALUE" then
        table.sort(results, compareValue)
    elseif sortMode == "GAIN" then
        table.sort(results, compareGain)
    else
        table.sort(results, comparePrice)
    end
end

function Eval:EvaluateListings(rawListings, opts)
    opts = opts or {}

    local stats = {
        totalRaw = type(rawListings) == "table" and #rawListings or 0,
        evaluated = 0,
        upgradesFound = 0,
        pendingLoad = 0,
        filteredByIgnore = 0,
    }

    if stats.totalRaw == 0 then
        return {}, false, stats
    end

    local intel = NS.ItemIntel
    if not intel or not intel:IsAvailable() then
        return {}, false, stats
    end

    local specLine = resolveOption(opts, "specLine", 1)

    local minGain
    if opts.minGain ~= nil then
        minGain = opts.minGain
    else
        local optMinGain = NS.GetOption and NS.GetOption("minGain")
        if optMinGain ~= nil then
            minGain = optMinGain
        else
            minGain = intel:GetUpgradeThreshold()
        end
    end

    local includeLater
    if opts.includeLater ~= nil then
        includeLater = opts.includeLater
    else
        local lookAhead = NS.GetOption and NS.GetOption("lookAheadLevels") or 0
        includeLater = lookAhead > 0
    end

    ensureEpoch(specLine, includeLater)

    local slotFilter = resolveOption(opts, "slotFilter", "ALL")
    local sortMode = string.upper(tostring(resolveOption(opts, "sortMode", "PRICE")))
    local dedupeByItem = resolveOption(opts, "dedupeByItem", true)
    local multiSpec = resolveOption(opts, "multiSpec", false) and true or false

    local maxBudgetCopper
    if opts.maxBudgetCopper ~= nil then
        maxBudgetCopper = opts.maxBudgetCopper
    else
        local maxGold = NS.GetOption and NS.GetOption("maxGold") or 0
        maxBudgetCopper = maxGold * 10000
    end

    local specLines = nil
    if multiSpec then
        local flb = intel:GetAPI()
        if flb and type(flb.GetSpecLines) == "function" then
            local ok, lines = pcall(flb.GetSpecLines)
            if ok and type(lines) == "table" then
                specLines = lines
            end
        end
    end

    local ctx = {
        intel = intel,
        specLine = specLine,
        minGain = minGain,
        minQuality = opts.minQuality,
        includeLater = includeLater,
        includeIgnored = opts.includeIgnored and true or false,
        slotFilter = slotFilter,
        hasSlotFilter = slotFilter and slotFilter ~= "ALL" and NS.Char and type(NS.Char.MatchesSlotFilter) == "function",
        maxBudgetCopper = maxBudgetCopper,
        multiSpec = multiSpec,
        specLines = specLines,
        wishIndex = intel:GetWishListIndex(),
        stats = stats,
        anyLoading = false,
    }

    local dedupeIndex = {}
    local results = {}

    for i = 1, stats.totalRaw do
        local meta = filterListing(rawListings[i], ctx)
        if meta then
            local scored = scoreListing(meta, ctx)
            if scored then
                local entry = enrichListing(meta, scored, ctx)
                if dedupeByItem then
                    dedupeInsert(results, dedupeIndex, entry, meta.raw, meta.resolvedLink)
                else
                    results[#results + 1] = entry
                end
            end
        end
    end

    markBestForSlot(results, multiSpec)
    sortResults(results, sortMode)

    stats.upgradesFound = #results
    return results, ctx.anyLoading, stats
end

function Eval:RecordScanSnapshots(results, now)
    if type(results) ~= "table" or type(NS.RecordPriceSnapshot) ~= "function" then
        return 0
    end
    local recorded = 0
    for i = 1, #results do
        local row = results[i]
        if type(row) == "table" and type(row.buyoutCopper) == "number" and row.buyoutCopper > 0 then
            local key = row.itemKey or row.itemLink or row.itemID
            if key ~= nil and NS.RecordPriceSnapshot(key, row.buyoutCopper, now) then
                recorded = recorded + 1
            end
        end
    end
    return recorded
end

function Eval:ComputeUpgradeBasket(results, budgetCopper, opts)
    opts = opts or {}
    local budget = math.max(0, tonumber(budgetCopper) or 0)
    local dedupeItem = (opts.dedupeItem ~= false)

    local basket = {
        items = {},
        totalCost = 0,
        totalGain = 0,
        remainingBudget = budget,
    }

    if type(results) ~= "table" or #results == 0 or budget <= 0 then
        return basket
    end

    local candidates = {}
    for i = 1, #results do
        local row = results[i]
        if type(row) == "table"
            and type(row.gain) == "number" and row.gain > 0
            and type(row.buyoutCopper) == "number" and row.buyoutCopper > 0
            and row.buyoutCopper <= budget
        then
            candidates[#candidates + 1] = row
        end
    end

    table.sort(candidates, compareBasketRatio)

    local usedSlots = {}
    local usedItems = {}

    for i = 1, #candidates do
        local row = candidates[i]
        local cost = row.buyoutCopper
        if basket.totalCost + cost <= budget then
            local bucket = SLOT_BUCKET_MAP[row.equipLoc]
            local slotAllowed = true

            if bucket then
                local cap = SLOT_BUCKET_CAP[bucket] or 1
                if bucket == "TWOHAND" then
                    if (usedSlots.TWOHAND or 0) >= 1 or (usedSlots.MAINHAND or 0) >= 1 or (usedSlots.OFFHAND or 0) >= 1 then
                        slotAllowed = false
                    end
                elseif bucket == "MAINHAND" or bucket == "OFFHAND" then
                    if (usedSlots.TWOHAND or 0) >= 1 or (usedSlots[bucket] or 0) >= cap then
                        slotAllowed = false
                    end
                elseif (usedSlots[bucket] or 0) >= cap then
                    slotAllowed = false
                end
            end

            local itemIdent = normalizeItemIdentity(row.itemKey, row.itemLink, row.itemID)
            if slotAllowed and dedupeItem and usedItems[itemIdent] then
                slotAllowed = false
            end

            if slotAllowed then
                basket.items[#basket.items + 1] = row
                basket.totalCost = basket.totalCost + cost
                basket.totalGain = basket.totalGain + row.gain
                if bucket then
                    usedSlots[bucket] = (usedSlots[bucket] or 0) + 1
                end
                if dedupeItem then
                    usedItems[itemIdent] = true
                end
            end
        end
    end

    basket.remainingBudget = budget - basket.totalCost
    return basket
end

function Eval:FormatCopper(copper)
    if type(copper) ~= "number" or copper ~= copper or copper == math.huge or copper == -math.huge then
        return "--"
    end
    local rounded = math.floor(copper + 0.5)
    if rounded < 0 then
        rounded = 0
    end
    if type(GetCoinTextureString) == "function" then
        return GetCoinTextureString(rounded)
    end

    local gold = math.floor(rounded / 10000)
    local silver = math.floor((rounded % 10000) / 100)
    local cop = rounded % 100

    if gold > 0 then
        if cop > 0 then
            return string.format("%dg %ds %dc", gold, silver, cop)
        elseif silver > 0 then
            return string.format("%dg %ds", gold, silver)
        else
            return string.format("%dg", gold)
        end
    elseif silver > 0 then
        if cop > 0 then
            return string.format("%ds %dc", silver, cop)
        else
            return string.format("%ds", silver)
        end
    else
        return string.format("%dc", cop)
    end
end

function Eval:FormatCostPerGain(costPerGain)
    if type(costPerGain) ~= "number" or costPerGain ~= costPerGain or costPerGain == math.huge or costPerGain <= 0 then
        return "--"
    end

    if costPerGain >= 10000 then
        local gold = costPerGain / 10000
        if gold >= 100 then
            return string.format("%.0fg", gold)
        elseif gold >= 10 then
            return string.format("%.1fg", gold)
        else
            return string.format("%.2fg", gold)
        end
    elseif costPerGain >= 100 then
        local silver = costPerGain / 100
        if silver >= 10 then
            return string.format("%.0fs", silver)
        else
            return string.format("%.1fs", silver)
        end
    else
        return string.format("%.0fc", costPerGain)
    end
end
