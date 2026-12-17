local _, NS = ...
NS = NS or {}

local Eval = {}
NS.Eval = Eval

local function getItemInfo(linkOrID)
    if C_Item and type(C_Item.GetItemInfo) == "function" then
        return C_Item.GetItemInfo(linkOrID)
    elseif type(GetItemInfo) == "function" then
        return GetItemInfo(linkOrID)
    end
    return nil
end

local function requestLoadItemData(itemID)
    if itemID and C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

local function extractItemString(link)
    if type(link) ~= "string" then
        return nil
    end
    return link:match("|H(item:[^|]+)|h")
end

local function buildWishListLookup(flb)
    local byID = {}
    local byString = {}
    if not flb or type(flb.GetWishList) ~= "function" then
        return byID, byString
    end

    local list = flb.GetWishList()
    if type(list) ~= "table" then
        return byID, byString
    end

    for i = 1, #list do
        local entry = list[i]
        if type(entry) == "table" then
            if entry.id ~= nil then
                byID[entry.id] = true
            end
            if type(entry.itemString) == "string" and entry.itemString ~= "" then
                byString[entry.itemString] = true
            end
        elseif type(entry) == "number" then
            byID[entry] = true
        end
    end

    return byID, byString
end

local function getVendorPrice(flb, linkOrID, itemID, cache)
    if not flb or type(flb.GetSources) ~= "function" then
        return nil
    end
    local cacheKey = linkOrID or itemID
    if cacheKey == nil then
        return nil
    end
    local cached = cache[cacheKey]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local sources = flb.GetSources(linkOrID)
    if type(sources) ~= "table" and itemID and itemID ~= linkOrID then
        sources = flb.GetSources(itemID)
    end

    local cheapest
    if type(sources) == "table" then
        for i = 1, #sources do
            local src = sources[i]
            if type(src) == "table" and src.type == "vendor" and type(src.price) == "number" and src.price > 0 then
                if not cheapest or src.price < cheapest then
                    cheapest = src.price
                end
            end
        end
    end

    cache[cacheKey] = cheapest or false
    return cheapest
end

local function getDedupeKey(raw, resolvedLink)
    local link = raw.itemLink or resolvedLink
    if type(link) == "string" and link ~= "" then
        return link
    end
    local itemID = raw.itemID or (raw.itemKey and raw.itemKey.itemID) or 0
    local suffix = (raw.itemKey and raw.itemKey.itemSuffix) or 0
    return tostring(itemID) .. ":" .. tostring(suffix)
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

function Eval:EvaluateListings(rawListings, opts)
    opts = opts or {}

    local stats = {
        totalRaw = type(rawListings) == "table" and #rawListings or 0,
        evaluated = 0,
        upgradesFound = 0,
        pendingLoad = 0,
    }

    if stats.totalRaw == 0 then
        return {}, false, stats
    end

    local flb = NS.Char and NS.Char:GetFLB()
    if not flb or type(flb.GetGain) ~= "function" then
        return {}, false, stats
    end

    local specLine = resolveOption(opts, "specLine", 1)

    local minGain
    if opts.minGain ~= nil then
        minGain = opts.minGain
    else
        local optMinGain = NS.GetOption and NS.GetOption("minGain")
        local defaultMinGain = NS.DEFAULTS and NS.DEFAULTS.minGain or 0.05
        if optMinGain ~= nil and optMinGain ~= defaultMinGain then
            minGain = optMinGain
        elseif type(flb.UPGRADE_GAIN) == "number" then
            minGain = flb.UPGRADE_GAIN
        else
            minGain = optMinGain or 0.05
        end
    end

    local includeLater
    if opts.includeLater ~= nil then
        includeLater = opts.includeLater
    else
        local lookAhead = NS.GetOption and NS.GetOption("lookAheadLevels") or 0
        includeLater = lookAhead > 0
    end

    local slotFilter = resolveOption(opts, "slotFilter", "ALL")
    local sortMode = string.upper(tostring(resolveOption(opts, "sortMode", "PRICE")))
    local dedupeByItem = resolveOption(opts, "dedupeByItem", true)

    local maxBudgetCopper
    if opts.maxBudgetCopper ~= nil then
        maxBudgetCopper = opts.maxBudgetCopper
    else
        local maxGold = NS.GetOption and NS.GetOption("maxGold") or 0
        maxBudgetCopper = maxGold * 10000
    end

    local minQuality = opts.minQuality

    local wishByID, wishByString = buildWishListLookup(flb)
    local vendorCache = {}
    local itemInfoCache = {}
    local gainCache = {}
    local scoreCache = {}
    local requestedLoad = {}
    local dedupeIndex = {}
    local results = {}
    local anyLoading = false

    local hasInstantLookup = NS.Char and type(NS.Char.GetItemEquipLocInstant) == "function"
    local hasSlotFilter = slotFilter and slotFilter ~= "ALL" and NS.Char and type(NS.Char.MatchesSlotFilter) == "function"

    local function requestLoadOnce(id)
        if id and not requestedLoad[id] then
            requestedLoad[id] = true
            requestLoadItemData(id)
        end
    end

    local function getCachedItemInfo(linkOrID)
        local cached = itemInfoCache[linkOrID]
        if cached ~= nil then
            if cached == false then
                return nil
            end
            return cached.name, cached.resolvedLink, cached.quality, cached.reqLevel, cached.equipLoc, cached.icon
        end
        local name, resolvedLink, quality, _, reqLevel, _, _, _, equipLoc, icon = getItemInfo(linkOrID)
        if name == nil and resolvedLink == nil and quality == nil and reqLevel == nil and equipLoc == nil and icon == nil then
            itemInfoCache[linkOrID] = false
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

    local function getCachedGain(linkOrID)
        local cached = gainCache[linkOrID]
        if cached ~= nil then
            return cached.gain, cached.loading, cached.isLater
        end
        -- Never pass carried=true for auction house items.
        local gain, loading = flb.GetGain(linkOrID, specLine)
        local isLater = false
        if gain == nil and not loading and includeLater then
            gain, loading = flb.GetGain(linkOrID, specLine, { later = true })
            if gain ~= nil then
                isLater = true
            end
        end
        gainCache[linkOrID] = {
            gain = gain,
            loading = loading and true or false,
            isLater = isLater,
        }
        return gain, loading, isLater
    end

    local function getCachedScore(linkOrID)
        if type(flb.ScoreItem) ~= "function" then
            return nil, false
        end
        local cached = scoreCache[linkOrID]
        if cached ~= nil then
            return cached.score, cached.loading
        end
        local score, scoreLoading = flb.ScoreItem(linkOrID, false, specLine)
        scoreCache[linkOrID] = {
            score = score,
            loading = scoreLoading and true or false,
        }
        return score, scoreLoading
    end

    for i = 1, stats.totalRaw do
        local raw = rawListings[i]
        if type(raw) == "table" then
            local buyoutCopper = raw.buyoutCopper
            local itemID = raw.itemID or (raw.itemKey and raw.itemKey.itemID)
            local linkOrID = raw.itemLink or itemID

            if type(buyoutCopper) == "number" and buyoutCopper > 0
                and (not maxBudgetCopper or maxBudgetCopper <= 0 or buyoutCopper <= maxBudgetCopper)
                and linkOrID ~= nil
            then
                -- Synchronous zero-latency slot rejection before GetItemInfo / FLB.GetGain.
                local slotPassed = true
                local instantEquipLoc, instantIcon
                if hasSlotFilter and hasInstantLookup and itemID ~= nil then
                    instantEquipLoc, instantIcon = NS.Char:GetItemEquipLocInstant(itemID)
                    if type(instantEquipLoc) == "string" and instantEquipLoc ~= "" then
                        if not NS.Char:MatchesSlotFilter(instantEquipLoc, slotFilter) then
                            slotPassed = false
                        end
                    end
                end

                if slotPassed then
                    local name, resolvedLink, quality, reqLevel, equipLoc, icon = getCachedItemInfo(linkOrID)
                    local itemLink = raw.itemLink or resolvedLink
                    if (not equipLoc or equipLoc == "") and instantEquipLoc and instantEquipLoc ~= "" then
                        equipLoc = instantEquipLoc
                    end
                    if not icon and instantIcon then
                        icon = instantIcon
                    end

                    if hasSlotFilter and equipLoc and equipLoc ~= "" then
                        if not NS.Char:MatchesSlotFilter(equipLoc, slotFilter) then
                            slotPassed = false
                        end
                    end

                    if slotPassed then
                        local gain, loading, isLater = getCachedGain(linkOrID)

                        if loading then
                            requestLoadOnce(itemID)
                            anyLoading = true
                            stats.pendingLoad = stats.pendingLoad + 1
                        elseif name == nil and gain == nil then
                            requestLoadOnce(itemID)
                            anyLoading = true
                            stats.pendingLoad = stats.pendingLoad + 1
                        else
                            stats.evaluated = stats.evaluated + 1

                            if type(gain) == "number" and gain > 0 and gain >= minGain then
                                local finalSlotOk = true
                                if hasSlotFilter then
                                    if not NS.Char:MatchesSlotFilter(equipLoc, slotFilter) then
                                        finalSlotOk = false
                                    end
                                end

                                local qualityOk = true
                                if minQuality and quality and quality < minQuality then
                                    qualityOk = false
                                end

                                if finalSlotOk and qualityOk then
                                    if name == nil and itemID then
                                        requestLoadOnce(itemID)
                                        anyLoading = true
                                    end

                                    local score, scoreLoading = getCachedScore(linkOrID)
                                    if scoreLoading then
                                        requestLoadOnce(itemID)
                                        anyLoading = true
                                    end

                                    local pctGain
                                    if type(score) == "number" and score > gain then
                                        pctGain = (gain / (score - gain)) * 100
                                    else
                                        pctGain = 100
                                    end

                                    local costPerGain = buyoutCopper / gain

                                    local isWishList = false
                                    if itemID and wishByID[itemID] then
                                        isWishList = true
                                    elseif itemLink then
                                        local itemStr = extractItemString(itemLink)
                                        if (itemStr and wishByString[itemStr]) or wishByString[itemLink] then
                                            isWishList = true
                                        end
                                    end

                                    local vendorPrice = getVendorPrice(flb, linkOrID, itemID, vendorCache)
                                    local slotLabel = (NS.Char and NS.Char:GetSlotLabel(equipLoc)) or ""

                                    local entry = {
                                        itemKey = raw.itemKey,
                                        itemID = itemID,
                                        itemLink = itemLink,
                                        name = name or ("Item #" .. tostring(itemID)),
                                        quality = quality or 1,
                                        icon = icon,
                                        reqLevel = reqLevel or 0,
                                        equipLoc = equipLoc or "",
                                        slotLabel = slotLabel,
                                        auctionID = raw.auctionID,
                                        buyoutCopper = buyoutCopper,
                                        bidCopper = raw.bidCopper,
                                        quantity = raw.quantity or 1,
                                        gain = gain,
                                        score = score,
                                        pctGain = pctGain,
                                        costPerGain = costPerGain,
                                        isLater = isLater,
                                        isWishList = isWishList,
                                        vendorPrice = vendorPrice,
                                        isEstimate = raw.isEstimate and true or false,
                                    }

                                    if dedupeByItem then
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
                                    else
                                        results[#results + 1] = entry
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if sortMode == "VALUE" then
        table.sort(results, compareValue)
    elseif sortMode == "GAIN" then
        table.sort(results, compareGain)
    else
        table.sort(results, comparePrice)
    end

    stats.upgradesFound = #results
    return results, anyLoading, stats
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
