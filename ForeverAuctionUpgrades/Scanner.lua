local _, NS = ...
NS = NS or {}

local Scanner = {}
NS.Scanner = Scanner

local MAX_BROWSE_PAGES = 50
local MAX_DETAIL_CANDIDATES = 1000
local DEFAULT_MAX_DETAIL_QUERIES = 0 -- 0 = All / uncapped (bounded by MAX_DETAIL_CANDIDATES)
local MAX_DETAIL_PAGES_MULTI = 3
local MAX_DETAIL_PAGES_DEDUPED = 1
local PARTIAL_EMIT_INTERVAL = 5
local RESPONSE_TIMEOUT_SECONDS = 8
local THROTTLE_RETRY_SECONDS = 0.25
local MAX_THROTTLE_RETRIES = 48
local MAX_DROPPED_RETRIES = 2

local function NewScanStats(scanMode)
    return {
        scanMode = scanMode or "BALANCED",
        browseTotalSeen = 0,
        browseTruncated = false,
        browsePriceSorted = true,
        prunedBySlot = 0,
        prunedByKeyInfo = 0,
        prunedByFLB = 0,
        prunedByDowngrade = 0,
        prunedByIgnore = 0,
        cacheHits = 0,
        detailCandidates = 0,
        candidatesDropped = 0,
        detailQueued = 0,
        detailInspected = 0,
        skippedByCap = 0,
        rawCount = 0,
        replicateUsed = false,
    }
end

local lastScanStats = NewScanStats("BALANCED")
local lastWishListSummary = nil
local prePruneGainCache = {}
local customAdapter = nil

local function getAH()
    if customAdapter and customAdapter.C_AuctionHouse then
        return customAdapter.C_AuctionHouse
    end
    return C_AuctionHouse
end

local function getTimer()
    if customAdapter and customAdapter.C_Timer then
        return customAdapter.C_Timer
    end
    return C_Timer
end

local function getCreateFrame()
    if customAdapter and customAdapter.CreateFrame then
        return customAdapter.CreateFrame
    end
    return CreateFrame
end

local function parseWishListItemString(itemString)
    if type(itemString) ~= "string" or itemString == "" then
        return nil, 0
    end
    local itemStr = itemString:match("|H(item:[^|]+)|h") or itemString:match("^(item:[^|]+)$")
    if not itemStr then
        return nil, 0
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
    local id = tonumber(fields[2])
    local suffix = tonumber(fields[8]) or 0
    if id and id > 0 then
        return math.floor(id), math.floor(suffix)
    end
    return nil, 0
end

local state = {
    mode = "IDLE", -- "IDLE", "BROWSE", "DETAIL", "SINGLE_DETAIL"
    scanMode = "BALANCED", -- "BALANCED", "FAST", "EXACT", "WISHLIST"
    opts = nil,
    onProgress = nil,
    onComplete = nil,
    onPartial = nil,
    rawListings = nil,

    -- Stage 1 (Browse)
    browseQuery = nil,
    browseProcessedCount = 0,
    browseTotalSeen = 0,
    browsePages = 0,
    budgetCutoffReached = false,
    browsePriceMonotonic = true,
    browseLastPrice = nil,
    browseSeenOverBudget = false,
    warnedCandidateCap = false,
    prefetchedIDs = {},

    -- Stage 2 (Detail / WishList / Single)
    detailQueue = nil,
    detailQueuedSet = nil,
    detailIndex = 0,
    currentItemKey = nil,
    currentDetailEntry = nil,
    detailPageCount = 0,
    detailCompletedSincePartial = 0,
    lastPartialCount = 0,
    wishListSummary = nil,
    wishListBudgetCopper = 0,

    -- Throttle & stall guards
    pendingAction = nil, -- "SEND_BROWSE", "MORE_BROWSE", "SEND_DETAIL", "MORE_DETAIL"
    lastSentAction = nil,
    droppedRetries = 0,
    throttleRetries = 0,
    timerToken = 0,
}

local eventFrame = nil

-- Forward declarations for local state machine transitions
local ExecutePendingAction
local ProcessNextDetail
local FinishScan

local function ResetState()
    state.timerToken = state.timerToken + 1
    state.mode = "IDLE"
    state.scanMode = "BALANCED"
    state.opts = nil
    state.onProgress = nil
    state.onComplete = nil
    state.onPartial = nil
    state.rawListings = nil

    state.browseQuery = nil
    state.browseProcessedCount = 0
    state.browseTotalSeen = 0
    state.browsePages = 0
    state.budgetCutoffReached = false
    state.browsePriceMonotonic = true
    state.browseLastPrice = nil
    state.browseSeenOverBudget = false
    state.warnedCandidateCap = false
    state.prefetchedIDs = {}

    state.detailQueue = nil
    state.detailQueuedSet = nil
    state.detailIndex = 0
    state.currentItemKey = nil
    state.currentDetailEntry = nil
    state.detailPageCount = 0
    state.detailCompletedSincePartial = 0
    state.lastPartialCount = 0
    state.wishListSummary = nil
    state.wishListBudgetCopper = 0

    state.pendingAction = nil
    state.lastSentAction = nil
    state.droppedRetries = 0
    state.throttleRetries = 0
end

function Scanner:SetAdapter(adapter)
    customAdapter = adapter
end

function Scanner:ResetAdapter()
    customAdapter = nil
end

function Scanner:InvalidatePrePruneCache()
    prePruneGainCache = {}
end

if NS.RegisterCallback then
    NS.RegisterCallback("FLB_CHANGED", function()
        Scanner:InvalidatePrePruneCache()
    end)
end

local function GetEffectiveBudgetCopper(opts)
    if type(opts) ~= "table" then
        return 0
    end
    if opts.canAffordOnly then
        local wallet = tonumber(opts.walletCopper)
        if wallet and wallet > 0 then
            return wallet
        end
        return 0
    end
    return math.max(0, tonumber(opts.maxBudgetCopper) or 0)
end

local function GetEffectiveMinGain(opts)
    if type(opts) == "table" and opts.minGain ~= nil then
        local explicit = tonumber(opts.minGain)
        if explicit ~= nil then
            return explicit
        end
    end
    if NS.ItemIntel and type(NS.ItemIntel.GetUpgradeThreshold) == "function" then
        return NS.ItemIntel:GetUpgradeThreshold()
    end
    return 0.05
end

local function RecordPruneReason(reason)
    if reason == "downgrade" then
        lastScanStats.prunedByDowngrade = lastScanStats.prunedByDowngrade + 1
    else
        lastScanStats.prunedByFLB = lastScanStats.prunedByFLB + 1
    end
end

local function PrefetchItemData(itemID)
    if not itemID or not state.prefetchedIDs or state.prefetchedIDs[itemID] then
        return
    end
    if NS.ItemIntel and type(NS.ItemIntel.RequestLoadItemData) == "function" then
        state.prefetchedIDs[itemID] = true
        NS.ItemIntel:RequestLoadItemData(itemID)
    end
end

local NON_GEAR_EQUIP_LOCS = {
    INVTYPE_NON_EQUIP = true,
    INVTYPE_NON_EQUIP_IGNORE = true,
    INVTYPE_BAG = true,
    INVTYPE_QUIVER = true,
    INVTYPE_AMMO = true,
}

local function CopyOpts(opts)
    local copy = {}
    if type(opts) == "table" then
        for k, v in pairs(opts) do
            copy[k] = v
        end
    end
    return copy
end

local function CacheSuffixLink(itemKey, itemLink, fallbackLevel)
    if not (NS.SuffixCache and type(NS.SuffixCache.Set) == "function") then
        return
    end
    if type(itemKey) ~= "table" or not itemKey.itemID then
        return
    end
    local suffix = itemKey.itemSuffix
    if not suffix or suffix == 0 then
        return
    end
    local level = tonumber(itemKey.itemLevel) or tonumber(fallbackLevel) or 0
    NS.SuffixCache:Set({
        itemID = itemKey.itemID,
        itemLevel = level,
        itemSuffix = suffix,
    }, itemLink)
end

local function GetCachedSuffixLink(itemID, itemLevel, itemSuffix)
    if not (NS.SuffixCache and type(NS.SuffixCache.Get) == "function") then
        return nil
    end
    return NS.SuffixCache:Get({
        itemID = itemID,
        itemLevel = itemLevel,
        itemSuffix = itemSuffix,
    })
end

local function ItemKeySignature(itemKey)
    if type(itemKey) ~= "table" then
        return ""
    end
    return string.format(
        "%d:%d:%d:%d",
        tonumber(itemKey.itemID) or 0,
        tonumber(itemKey.itemLevel) or 0,
        tonumber(itemKey.itemSuffix) or 0,
        tonumber(itemKey.battlePetSpeciesID) or 0
    )
end

local function ItemKeysMatch(a, b)
    if NS.PurchaseFlow and type(NS.PurchaseFlow.ItemKeysMatch) == "function" then
        return NS.PurchaseFlow.ItemKeysMatch(a, b)
    end
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    return a.itemID == b.itemID and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

local function MakeItemKey(itemID, itemLevel, itemSuffix)
    local ah = getAH()
    if ah and ah.MakeItemKey then
        return ah.MakeItemKey(itemID, itemLevel, itemSuffix)
    end
    return {
        itemID = itemID,
        itemLevel = itemLevel or 0,
        itemSuffix = itemSuffix or 0,
        battlePetSpeciesID = 0,
    }
end

local function IsThrottleReady()
    local ah = getAH()
    if ah and ah.IsThrottledMessageSystemReady then
        return ah.IsThrottledMessageSystemReady() and true or false
    end
    return true
end

local function NotifyProgress(statusText, current, total)
    if type(state.onProgress) == "function" then
        state.onProgress(statusText, current or 0, total or 0)
    end
end

local function NotifyPartial()
    if state.rawListings then
        lastScanStats.rawCount = #state.rawListings
    end
    if type(state.onPartial) == "function" and state.rawListings and #state.rawListings > 0 then
        state.lastPartialCount = #state.rawListings
        state.detailCompletedSincePartial = 0
        state.onPartial(state.rawListings)
    end
end

local function BuildBrowseSorts()
    local sorts = {}
    local sortOrder = Enum and Enum.AuctionHouseSortOrder
    if sortOrder and sortOrder.Price ~= nil then
        table.insert(sorts, { sortOrder = sortOrder.Price, reverseSort = false })
    elseif sortOrder and sortOrder.Buyout ~= nil then
        table.insert(sorts, { sortOrder = sortOrder.Buyout, reverseSort = false })
    end
    return sorts
end

local function BuildDetailSorts()
    local sorts = {}
    local sortOrder = Enum and Enum.AuctionHouseSortOrder
    if sortOrder and sortOrder.Buyout ~= nil then
        table.insert(sorts, { sortOrder = sortOrder.Buyout, reverseSort = false })
    elseif sortOrder and sortOrder.Price ~= nil then
        table.insert(sorts, { sortOrder = sortOrder.Price, reverseSort = false })
    end
    return sorts
end

local function BuildBrowseFilters(opts)
    local filters = {}
    local ahFilter = Enum and Enum.AuctionHouseFilter
    if not ahFilter then
        return filters
    end

    if opts.usableOnly and ahFilter.UsableOnly ~= nil then
        table.insert(filters, ahFilter.UsableOnly)
    end

    local minQuality = tonumber(opts.minQuality)
    if minQuality then
        if minQuality <= 0 and ahFilter.PoorQuality ~= nil then
            table.insert(filters, ahFilter.PoorQuality)
        end
        if minQuality <= 1 and ahFilter.CommonQuality ~= nil then
            table.insert(filters, ahFilter.CommonQuality)
        end
        if minQuality <= 2 and ahFilter.UncommonQuality ~= nil then
            table.insert(filters, ahFilter.UncommonQuality)
        end
        if minQuality <= 3 and ahFilter.RareQuality ~= nil then
            table.insert(filters, ahFilter.RareQuality)
        end
        if minQuality <= 4 and ahFilter.EpicQuality ~= nil then
            table.insert(filters, ahFilter.EpicQuality)
        end
    end

    return filters
end

local function BuildBrowseQuery(opts)
    local profile = nil
    if NS.Char and NS.Char.GetPlayerProfile then
        profile = NS.Char:GetPlayerProfile()
    end

    local lookAhead = tonumber(opts.lookAheadLevels) or 0
    if lookAhead < 0 then
        lookAhead = 0
    end

    local minLevel = tonumber(opts.minLevel)
    local maxLevel = tonumber(opts.maxLevel)

    if minLevel == nil or maxLevel == nil then
        local playerLevel = (profile and profile.level) or 60
        local autoMin, autoMax = NS.ComputeAutoLevelRange(playerLevel, lookAhead, opts.minLevelOffset)
        if minLevel == nil then
            minLevel = autoMin
        end
        if maxLevel == nil then
            maxLevel = autoMax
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

    local includeWeapons = opts.includeWeapons
    if includeWeapons == nil then
        includeWeapons = true
    end
    local includeArmor = opts.includeArmor
    if includeArmor == nil then
        includeArmor = true
    end

    local itemClassFilters = {}
    if NS.Char and NS.Char.GetBrowseClassFilters then
        local classFile = profile and profile.classFile
        local filters = NS.Char:GetBrowseClassFilters(classFile, includeWeapons, includeArmor, opts.slotFilter, maxLevel)
        if type(filters) == "table" then
            itemClassFilters = filters
        end
    end

    return {
        searchString = opts.searchString or "",
        sorts = BuildBrowseSorts(),
        minLevel = minLevel,
        maxLevel = maxLevel,
        filters = BuildBrowseFilters(opts),
        itemClassFilters = itemClassFilters,
    }
end

local function ScheduleAsyncTimer(delaySeconds, callback)
    local timer = getTimer()
    if not (timer and timer.After) then
        return
    end
    -- Guard against synchronous mock implementations of C_Timer.After
    local inCall = true
    timer.After(delaySeconds, function()
        if inCall then
            return
        end
        callback()
    end)
    inCall = false
end

local function CollectCurrentItemSearchResults(eventItemKey)
    local ah = getAH()
    if not ah or not ah.GetNumItemSearchResults or not ah.GetItemSearchResultInfo then
        return
    end

    local queryKey = state.currentItemKey
    local numResults = queryKey and (ah.GetNumItemSearchResults(queryKey) or 0) or 0
    if numResults == 0 and eventItemKey and eventItemKey ~= queryKey then
        queryKey = eventItemKey
        numResults = ah.GetNumItemSearchResults(queryKey) or 0
    end

    local maxBudgetCopper = GetEffectiveBudgetCopper(state.opts)
    local enforceBudget = (state.mode ~= "SINGLE_DETAIL") and (maxBudgetCopper > 0)
    local wlMinPrice = nil

    for i = 1, numResults do
        local info = ah.GetItemSearchResultInfo(queryKey, i)
        if type(info) == "table" then
            local listingKey = info.itemKey or state.currentItemKey or queryKey
            local cacheKeySource = listingKey
            if (not cacheKeySource or not cacheKeySource.itemSuffix or cacheKeySource.itemSuffix == 0)
                and state.currentItemKey and state.currentItemKey.itemSuffix and state.currentItemKey.itemSuffix ~= 0 then
                cacheKeySource = state.currentItemKey
            end
            local fallbackLevel = (state.currentItemKey and state.currentItemKey.itemLevel)
                or (eventItemKey and eventItemKey.itemLevel)
                or 0
            CacheSuffixLink(cacheKeySource, info.itemLink, fallbackLevel)

            local buyout = tonumber(info.buyoutAmount) or 0
            if buyout > 0 then
                if not wlMinPrice or buyout < wlMinPrice then
                    wlMinPrice = buyout
                end
                if not enforceBudget or buyout <= maxBudgetCopper then
                    table.insert(state.rawListings, {
                        itemKey = listingKey,
                        itemID = listingKey and listingKey.itemID or nil,
                        itemLink = info.itemLink,
                        buyoutCopper = buyout,
                        bidCopper = info.bidAmount,
                        auctionID = info.auctionID,
                        quantity = info.quantity or 1,
                        isEstimate = false,
                    })
                end
            end
        end
    end

    if state.scanMode == "WISHLIST" and state.currentDetailEntry and state.currentDetailEntry.summaryEntry then
        local se = state.currentDetailEntry.summaryEntry
        se.minPrice = wlMinPrice
        if wlMinPrice == nil then
            se.status = "notListed"
        elseif state.wishListBudgetCopper > 0 and wlMinPrice > state.wishListBudgetCopper then
            se.status = "overBudget"
        else
            se.status = "listed"
        end
    end
end

local function SortListingsByBuyout(listings)
    table.sort(listings, function(a, b)
        local aPrice = a.buyoutCopper or 0
        local bPrice = b.buyoutCopper or 0
        if aPrice ~= bPrice then
            return aPrice < bPrice
        end
        return (a.auctionID or 0) < (b.auctionID or 0)
    end)
end

local function copyWishListSummary(summary)
    if type(summary) ~= "table" then
        return nil
    end
    local entries = {}
    if type(summary.entries) == "table" then
        for i = 1, #summary.entries do
            local src = summary.entries[i]
            entries[i] = {
                itemKey = src.itemKey,
                itemID = src.itemID,
                itemString = src.itemString,
                listName = src.listName,
                isAccount = src.isAccount,
                addedBy = src.addedBy,
                status = src.status,
                minPrice = src.minPrice,
            }
        end
    end
    return {
        total = summary.total or #entries,
        listed = summary.listed or 0,
        overBudget = summary.overBudget or 0,
        notListed = summary.notListed or 0,
        entries = entries,
    }
end

FinishScan = function(aborted)
    if state.mode == "IDLE" then
        return
    end

    local cb = state.onComplete
    local results = state.rawListings or {}
    local wasSingle = (state.mode == "SINGLE_DETAIL")
    local wlSummary = nil

    if not wasSingle then
        lastScanStats.rawCount = #results
    end

    if state.scanMode == "WISHLIST" and state.wishListSummary then
        local summary = state.wishListSummary
        summary.listed = 0
        summary.overBudget = 0
        summary.notListed = 0
        for i = 1, #summary.entries do
            local st = summary.entries[i].status
            if st == "listed" then
                summary.listed = summary.listed + 1
            elseif st == "overBudget" then
                summary.overBudget = summary.overBudget + 1
            else
                summary.notListed = summary.notListed + 1
            end
        end
        lastWishListSummary = summary
        wlSummary = copyWishListSummary(summary)
    end

    if wasSingle and not aborted then
        SortListingsByBuyout(results)
    end

    ResetState()

    if type(cb) == "function" then
        cb(results, aborted and true or false, wlSummary)
    end
end

local function TransitionToDetailOrFinish()
    local totalCandidates = state.detailQueue and #state.detailQueue or 0
    lastScanStats.detailCandidates = totalCandidates

    if totalCandidates > 0 then
        -- Sort Stage 2 candidates cheapest-first so best-value items inspect first
        table.sort(state.detailQueue, function(a, b)
            local aPrice = a.minPrice or 0
            local bPrice = b.minPrice or 0
            if aPrice ~= bPrice then
                return aPrice < bPrice
            end
            return (a.seq or 0) < (b.seq or 0)
        end)

        local maxDetail = tonumber(state.opts and state.opts.maxDetailQueries)
        if maxDetail == nil then
            maxDetail = DEFAULT_MAX_DETAIL_QUERIES
        end

        if maxDetail > 0 and totalCandidates > maxDetail then
            lastScanStats.skippedByCap = totalCandidates - maxDetail
            for i = totalCandidates, maxDetail + 1, -1 do
                state.detailQueue[i] = nil
            end
        else
            lastScanStats.skippedByCap = 0
        end

        lastScanStats.detailQueued = #state.detailQueue

        state.mode = "DETAIL"
        state.detailIndex = 0
        state.currentItemKey = nil
        state.detailPageCount = 0
        state.detailCompletedSincePartial = 0

        if state.rawListings and #state.rawListings > 0 then
            NotifyPartial()
            if state.mode == "IDLE" then
                return
            end
        end

        ProcessNextDetail()
    else
        lastScanStats.detailQueued = 0
        lastScanStats.skippedByCap = 0
        FinishScan(false)
    end
end

local function ArmResponseTimeout()
    state.timerToken = state.timerToken + 1
    local token = state.timerToken
    ScheduleAsyncTimer(RESPONSE_TIMEOUT_SECONDS, function()
        if state.mode == "IDLE" or state.timerToken ~= token then
            return
        end

        if state.mode == "BROWSE" then
            if state.browseTotalSeen > 0 then
                TransitionToDetailOrFinish()
            else
                FinishScan(true)
            end
        elseif state.mode == "DETAIL" then
            if state.detailPageCount > 0 then
                CollectCurrentItemSearchResults(state.currentItemKey)
            end
            ProcessNextDetail()
        elseif state.mode == "SINGLE_DETAIL" then
            if state.detailPageCount > 0 then
                CollectCurrentItemSearchResults(state.currentItemKey)
                FinishScan(false)
            else
                FinishScan(true)
            end
        end
    end)
end

local function ArmThrottleGuard()
    state.timerToken = state.timerToken + 1
    local token = state.timerToken
    ScheduleAsyncTimer(THROTTLE_RETRY_SECONDS, function()
        if state.mode == "IDLE" or state.timerToken ~= token or not state.pendingAction then
            return
        end

        if IsThrottleReady() then
            state.throttleRetries = 0
            ExecutePendingAction()
            return
        end

        state.throttleRetries = state.throttleRetries + 1
        if state.throttleRetries >= MAX_THROTTLE_RETRIES then
            if state.mode == "DETAIL" then
                state.pendingAction = nil
                state.throttleRetries = 0
                ProcessNextDetail()
            else
                FinishScan(true)
            end
        else
            ArmThrottleGuard()
        end
    end)
end

local function ScheduleThrottledAction(action)
    state.pendingAction = action
    state.throttleRetries = 0
    if IsThrottleReady() then
        ExecutePendingAction()
    else
        ArmThrottleGuard()
    end
end

ExecutePendingAction = function()
    local action = state.pendingAction
    if not action or state.mode == "IDLE" then
        return
    end

    local ah = getAH()
    if not ah then
        FinishScan(true)
        return
    end

    state.pendingAction = nil
    state.lastSentAction = action
    state.throttleRetries = 0

    -- Arm timeout before sending so synchronous event mocks invalidate this token cleanly
    ArmResponseTimeout()

    if action == "SEND_BROWSE" then
        if ah.SendBrowseQuery then
            ah.SendBrowseQuery(state.browseQuery)
        else
            FinishScan(true)
        end
    elseif action == "MORE_BROWSE" then
        if ah.RequestMoreBrowseResults then
            ah.RequestMoreBrowseResults()
        else
            TransitionToDetailOrFinish()
        end
    elseif action == "SEND_DETAIL" then
        if ah.SendSearchQuery then
            ah.SendSearchQuery(state.currentItemKey, BuildDetailSorts(), false)
        elseif state.mode == "DETAIL" then
            ProcessNextDetail()
        else
            FinishScan(true)
        end
    elseif action == "MORE_DETAIL" then
        if ah.RequestMoreItemSearchResults then
            ah.RequestMoreItemSearchResults(state.currentItemKey)
        else
            CollectCurrentItemSearchResults(state.currentItemKey)
            if state.mode == "SINGLE_DETAIL" then
                FinishScan(false)
            else
                ProcessNextDetail()
            end
        end
    end
end

ProcessNextDetail = function()
    if state.mode ~= "DETAIL" then
        return
    end

    state.detailIndex = state.detailIndex + 1
    local total = state.detailQueue and #state.detailQueue or 0

    if state.detailIndex > total then
        FinishScan(false)
        return
    end

    local entry = state.detailQueue[state.detailIndex]
    state.currentDetailEntry = (type(entry) == "table") and entry or nil
    state.currentItemKey = (type(entry) == "table" and entry.itemKey) or entry
    state.detailPageCount = 0
    state.droppedRetries = 0

    local progressText = "Inspecting details..."
    if lastScanStats.cacheHits > 0 then
        progressText = string.format("Inspecting details (%d cached)...", lastScanStats.cacheHits)
    end
    NotifyProgress(progressText, state.detailIndex, total)

    ScheduleThrottledAction("SEND_DETAIL")
end

local function ShouldPruneByFLB(itemID, hasSuffix, minGain)
    if not itemID then
        return false, nil
    end
    if not (NS.ItemIntel and NS.ItemIntel:IsAvailable()) then
        return false, nil
    end

    -- Backward-compatible default: omitted hasSuffix is treated as true so random-suffix
    -- items are never pruned on negative base gain unless explicitly false.
    local treatAsSuffix = (hasSuffix ~= false)

    local opts = state.opts or {}
    local specLine = tonumber(opts.specLine) or 1
    local lookAhead = tonumber(opts.lookAheadLevels) or 0
    local cacheKey = string.format("%d:%d:%d", itemID, specLine, lookAhead > 0 and 1 or 0)

    local g, loading
    local cached = prePruneGainCache[cacheKey]
    if cached ~= nil then
        g = cached.gain
        loading = false
    else
        g, loading = NS.ItemIntel:GetGain(itemID, specLine, { fallbackLater = (lookAhead > 0) })
        -- Only cache definitive (non-loading) responses; keep numeric gain (including negative).
        if not loading then
            prePruneGainCache[cacheKey] = {
                gain = g,
                prune = (g == nil) and true or false,
            }
        end
    end

    if loading then
        return false, nil
    end
    if g == nil then
        return true, "flb"
    end
    if not treatAsSuffix then
        local threshold = (minGain ~= nil) and tonumber(minGain) or GetEffectiveMinGain(opts)
        if type(g) == "number" and g < threshold then
            return true, "downgrade"
        end
    end
    return false, nil
end

local function QueueDetailItem(itemKey, minPrice)
    local sig = ItemKeySignature(itemKey)
    local existing = state.detailQueuedSet[sig]
    if existing then
        if minPrice and minPrice < (existing.minPrice or minPrice) then
            existing.minPrice = minPrice
        end
        return
    end
    if #state.detailQueue < MAX_DETAIL_CANDIDATES then
        local entry = {
            itemKey = itemKey,
            minPrice = minPrice or 0,
            seq = #state.detailQueue + 1,
        }
        state.detailQueuedSet[sig] = entry
        table.insert(state.detailQueue, entry)
    else
        lastScanStats.candidatesDropped = lastScanStats.candidatesDropped + 1
        if not state.warnedCandidateCap then
            state.warnedCandidateCap = true
            if type(NS.Print) == "function" then
                NS.Print(string.format(
                    "Scan candidate cap (%d) reached; narrow filters or lower budget to inspect all items.",
                    MAX_DETAIL_CANDIDATES
                ))
            end
        end
    end
end

local function ProcessBrowseBatch(batch)
    if type(batch) ~= "table" then
        return
    end

    local opts = state.opts or {}
    local effectiveBudgetCopper = GetEffectiveBudgetCopper(opts)
    local scanMode = state.scanMode or "BALANCED"
    local slotFilter = opts.slotFilter
    local hasSlotFilter = type(slotFilter) == "string" and slotFilter ~= "" and slotFilter ~= "ALL"
    local minQuality = tonumber(opts.minQuality)
    local includeWeapons = (opts.includeWeapons ~= false)
    local includeArmor = (opts.includeArmor ~= false)
    local weaponClassID = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2
    local armorClassID = (Enum and Enum.ItemClass and Enum.ItemClass.Armor) or 4
    local minGain = GetEffectiveMinGain(opts)
    local specLine = tonumber(opts.specLine) or 1
    local lookAhead = tonumber(opts.lookAheadLevels) or 0
    local ah = getAH()

    for i = 1, #batch do
        local res = batch[i]
        state.browseTotalSeen = state.browseTotalSeen + 1
        lastScanStats.browseTotalSeen = state.browseTotalSeen

        if type(res) == "table" and type(res.itemKey) == "table" and res.itemKey.itemID then
            local price = tonumber(res.minPrice) or 0
            if price > 0 then
                if state.browseLastPrice ~= nil and price < state.browseLastPrice then
                    state.browsePriceMonotonic = false
                end
                state.browseLastPrice = price
            end
            if effectiveBudgetCopper > 0 and price > effectiveBudgetCopper then
                -- Skip over-budget items; only halt pagination below if stream is verified monotonic Price ASC
                state.browseSeenOverBudget = true
            elseif price > 0 then
                if state.browseSeenOverBudget then
                    state.browsePriceMonotonic = false
                end
                local skip = false
                local itemID = res.itemKey.itemID

                -- Instant ignore pre-pruning (never waste a Stage 2 query on ignored items)
                if NS.IsItemIgnored and NS.IsItemIgnored(res.itemKey) then
                    skip = true
                    lastScanStats.prunedByIgnore = lastScanStats.prunedByIgnore + 1
                end

                -- Instant client-side slot, equipment & category pre-pruning (zero cache latency)
                if not skip and NS.ItemIntel and type(NS.ItemIntel.GetInstantInfo) == "function" then
                    local equipLoc, _, classID = NS.ItemIntel:GetInstantInfo(itemID)
                    if type(equipLoc) == "string" and NON_GEAR_EQUIP_LOCS[equipLoc] then
                        skip = true
                        lastScanStats.prunedByKeyInfo = lastScanStats.prunedByKeyInfo + 1
                    elseif classID ~= nil and classID ~= weaponClassID and classID ~= armorClassID then
                        skip = true
                        lastScanStats.prunedByKeyInfo = lastScanStats.prunedByKeyInfo + 1
                    elseif classID == weaponClassID and not includeWeapons then
                        skip = true
                        lastScanStats.prunedBySlot = lastScanStats.prunedBySlot + 1
                    elseif classID == armorClassID and not includeArmor then
                        skip = true
                        lastScanStats.prunedBySlot = lastScanStats.prunedBySlot + 1
                    elseif hasSlotFilter and type(equipLoc) == "string" and equipLoc ~= ""
                        and NS.Char and type(NS.Char.MatchesSlotFilter) == "function"
                        and not NS.Char:MatchesSlotFilter(equipLoc, slotFilter)
                    then
                        skip = true
                        lastScanStats.prunedBySlot = lastScanStats.prunedBySlot + 1
                    end
                end

                -- Instant client-side itemKeyInfo pre-pruning before Stage 2
                if not skip and ah and ah.GetItemKeyInfo then
                    local keyInfo = ah.GetItemKeyInfo(res.itemKey)
                    if type(keyInfo) == "table" then
                        if keyInfo.isEquipment == false then
                            skip = true
                            lastScanStats.prunedByKeyInfo = lastScanStats.prunedByKeyInfo + 1
                        elseif minQuality and type(keyInfo.quality) == "number" and keyInfo.quality < minQuality then
                            skip = true
                            lastScanStats.prunedByKeyInfo = lastScanStats.prunedByKeyInfo + 1
                        end
                    end
                end

                if not skip then
                    local suffix = res.itemKey.itemSuffix
                    local hasSuffix = (suffix and suffix ~= 0) and true or false

                    if scanMode == "EXACT" then
                        local cachedLink = hasSuffix and GetCachedSuffixLink(itemID, res.itemKey.itemLevel, suffix) or nil
                        if cachedLink then
                            local pruned = false
                            if NS.ItemIntel and NS.ItemIntel:IsAvailable() then
                                local g, loading = NS.ItemIntel:GetGain(cachedLink, specLine, { fallbackLater = (lookAhead > 0) })
                                if not loading and (g == nil or (type(g) == "number" and g < minGain)) then
                                    pruned = true
                                    RecordPruneReason(g == nil and "flb" or "downgrade")
                                end
                            end
                            if not pruned then
                                PrefetchItemData(itemID)
                                QueueDetailItem(res.itemKey, price)
                            end
                        else
                            local prune, reason = ShouldPruneByFLB(itemID, hasSuffix, minGain)
                            if prune then
                                RecordPruneReason(reason)
                            else
                                PrefetchItemData(itemID)
                                QueueDetailItem(res.itemKey, price)
                            end
                        end
                    elseif hasSuffix then
                        local cachedLink = GetCachedSuffixLink(itemID, res.itemKey.itemLevel, suffix)
                        if cachedLink then
                            lastScanStats.cacheHits = lastScanStats.cacheHits + 1
                            PrefetchItemData(itemID)
                            table.insert(state.rawListings, {
                                itemKey = res.itemKey,
                                itemID = itemID,
                                itemLink = cachedLink,
                                buyoutCopper = price,
                                bidCopper = nil,
                                auctionID = nil,
                                quantity = res.totalQuantity or 1,
                                isEstimate = true,
                            })
                        elseif scanMode ~= "FAST" then
                            local prune, reason = ShouldPruneByFLB(itemID, true, minGain)
                            if prune then
                                RecordPruneReason(reason)
                            else
                                PrefetchItemData(itemID)
                                QueueDetailItem(res.itemKey, price)
                            end
                        end
                    else
                        PrefetchItemData(itemID)
                        table.insert(state.rawListings, {
                            itemKey = res.itemKey,
                            itemID = itemID,
                            itemLink = nil,
                            buyoutCopper = price,
                            bidCopper = nil,
                            auctionID = nil,
                            quantity = res.totalQuantity or 1,
                            isEstimate = true,
                        })
                    end
                end
            end
        end
    end

    lastScanStats.browsePriceSorted = state.browsePriceMonotonic
    if effectiveBudgetCopper > 0 and state.browsePriceMonotonic and state.browseSeenOverBudget
        and (state.browseLastPrice or 0) > effectiveBudgetCopper
    then
        state.budgetCutoffReached = true
    else
        state.budgetCutoffReached = false
    end
end

local function HandleBrowseResults(addedResults)
    if state.mode ~= "BROWSE" then
        return
    end

    -- Cancel response timeout for the batch we just received
    state.timerToken = state.timerToken + 1
    state.lastSentAction = nil
    state.droppedRetries = 0
    state.browsePages = state.browsePages + 1

    local ah = getAH()
    if type(addedResults) == "table" then
        if #addedResults > 0 then
            ProcessBrowseBatch(addedResults)
            state.browseProcessedCount = state.browseProcessedCount + #addedResults
        end
    elseif ah and ah.GetBrowseResults then
        local allResults = ah.GetBrowseResults() or {}
        if #allResults > state.browseProcessedCount then
            local slice = {}
            for i = state.browseProcessedCount + 1, #allResults do
                table.insert(slice, allResults[i])
            end
            ProcessBrowseBatch(slice)
            state.browseProcessedCount = #allResults
        end
    end

    NotifyProgress("Browsing Auction House...", state.browseTotalSeen, 0)

    local hasFull = true
    if ah and ah.HasFullBrowseResults then
        hasFull = ah.HasFullBrowseResults() and true or false
    end

    if not hasFull and not state.budgetCutoffReached and ah and ah.RequestMoreBrowseResults then
        if state.browsePages < MAX_BROWSE_PAGES then
            ScheduleThrottledAction("MORE_BROWSE")
        else
            lastScanStats.browseTruncated = true
            TransitionToDetailOrFinish()
        end
    else
        TransitionToDetailOrFinish()
    end
end

local function GetMaxDetailPages()
    if state.mode == "DETAIL" and (not state.opts or state.opts.dedupeByItem ~= false) then
        return MAX_DETAIL_PAGES_DEDUPED
    end
    return MAX_DETAIL_PAGES_MULTI
end

local function HandleItemSearchResults(eventItemKey)
    if state.mode ~= "DETAIL" and state.mode ~= "SINGLE_DETAIL" then
        return
    end

    if eventItemKey ~= nil and not ItemKeysMatch(eventItemKey, state.currentItemKey) then
        return
    end

    -- Cancel response timeout
    state.timerToken = state.timerToken + 1
    state.lastSentAction = nil
    state.droppedRetries = 0

    local ah = getAH()
    local hasFull = true
    if ah and ah.HasFullItemSearchResults then
        local keyForCheck = state.currentItemKey or eventItemKey
        hasFull = ah.HasFullItemSearchResults(keyForCheck) and true or false
    end

    local maxPages = GetMaxDetailPages()
    if not hasFull and ah and ah.RequestMoreItemSearchResults and (state.detailPageCount + 1) < maxPages then
        state.detailPageCount = state.detailPageCount + 1
        ScheduleThrottledAction("MORE_DETAIL")
        return
    end

    CollectCurrentItemSearchResults(eventItemKey)

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(false)
    else
        lastScanStats.detailInspected = lastScanStats.detailInspected + 1
        lastScanStats.rawCount = state.rawListings and #state.rawListings or 0
        state.detailCompletedSincePartial = state.detailCompletedSincePartial + 1
        local hasNewListings = state.rawListings and #state.rawListings > state.lastPartialCount
        if hasNewListings and (state.lastPartialCount == 0 or state.detailCompletedSincePartial >= PARTIAL_EMIT_INTERVAL) then
            NotifyPartial()
            if state.mode == "IDLE" then
                return
            end
        end
        ProcessNextDetail()
    end
end

local function OnEvent(_, event, arg1)
    if event == "AUCTION_HOUSE_CLOSED" then
        if state.mode ~= "IDLE" then
            Scanner:Cancel()
        end
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        HandleBrowseResults(nil)
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        HandleBrowseResults(arg1)
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if state.mode == "BROWSE" then
            FinishScan(true)
        end
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
        HandleItemSearchResults(arg1)
    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if state.mode ~= "IDLE" and state.pendingAction and IsThrottleReady() then
            ExecutePendingAction()
        end
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if state.mode ~= "IDLE" and state.lastSentAction then
            if state.droppedRetries < MAX_DROPPED_RETRIES then
                state.droppedRetries = state.droppedRetries + 1
                ScheduleThrottledAction(state.lastSentAction)
            elseif state.mode == "DETAIL" then
                state.lastSentAction = nil
                state.droppedRetries = 0
                ProcessNextDetail()
            else
                FinishScan(true)
            end
        end
    end
end

local function EnsureEventFrame()
    local cf = getCreateFrame()
    if eventFrame or not cf then
        return
    end
    eventFrame = cf("Frame")
    eventFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_FAILURE")
    eventFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
    eventFrame:RegisterEvent("ITEM_SEARCH_RESULTS_ADDED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    eventFrame:SetScript("OnEvent", OnEvent)
end

EnsureEventFrame()

function Scanner:HandleEvent(event, arg1)
    OnEvent(nil, event, arg1)
end

function Scanner:ClearCache()
    if NS.SuffixCache and type(NS.SuffixCache.Clear) == "function" then
        NS.SuffixCache:Clear()
    end
end

function Scanner:GetLastScanStats()
    local copy = {}
    for k, v in pairs(lastScanStats) do
        copy[k] = v
    end
    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        copy.rawCount = state.rawListings and #state.rawListings or copy.rawCount
    end
    return copy
end

function Scanner:GetLastWishListSummary()
    return copyWishListSummary(lastWishListSummary)
end

function Scanner:TryReadReplicateSnapshot(opts)
    local ah = getAH()
    local getNum = (customAdapter and customAdapter.GetNumReplicateItems)
        or (ah and ah.GetNumReplicateItems)
        or GetNumReplicateItems
    local getInfo = (customAdapter and customAdapter.GetReplicateItemInfo)
        or (ah and ah.GetReplicateItemInfo)
        or GetReplicateItemInfo
    local getLink = (customAdapter and customAdapter.GetReplicateItemLink)
        or (ah and ah.GetReplicateItemLink)
        or GetReplicateItemLink

    if type(getNum) ~= "function" or type(getInfo) ~= "function" then
        return nil, "replicate_unavailable"
    end

    local okNum, numItems = pcall(getNum)
    numItems = okNum and tonumber(numItems) or 0
    if not numItems or numItems <= 0 then
        return nil, "replicate_empty"
    end

    local scanOpts = CopyOpts(opts)
    local maxBudgetCopper = GetEffectiveBudgetCopper(scanOpts)
    local minQuality = tonumber(scanOpts.minQuality)
    local minLevel = tonumber(scanOpts.minLevel)
    local maxLevel = tonumber(scanOpts.maxLevel)
    local slotFilter = scanOpts.slotFilter
    local hasSlotFilter = type(slotFilter) == "string" and slotFilter ~= "" and slotFilter ~= "ALL"

    local allowedClassSub = nil
    if NS.Char and type(NS.Char.GetBrowseClassFilters) == "function" then
        local profile = NS.Char.GetPlayerProfile and NS.Char:GetPlayerProfile() or nil
        local classFile = profile and profile.classFile
        local includeWeapons = scanOpts.includeWeapons ~= false
        local includeArmor = scanOpts.includeArmor ~= false
        local classFilters = NS.Char:GetBrowseClassFilters(classFile, includeWeapons, includeArmor, slotFilter, maxLevel)
        if type(classFilters) == "table" and #classFilters > 0 then
            allowedClassSub = {}
            for i = 1, #classFilters do
                local cf = classFilters[i]
                local cKey = tostring(cf.classID) .. ":" .. tostring(cf.subClassID)
                allowedClassSub[cKey] = true
            end
        end
    end

    local listings = {}
    for idx = 0, numItems - 1 do
        local ok, _, _, count, quality, _, level, _, _, _, buyoutPrice, bidAmount, _, _, _, _, saleStatus, itemId = pcall(getInfo, idx)
        if ok and itemId and tonumber(buyoutPrice) and buyoutPrice > 0 and saleStatus ~= 1 then
            local skip = false
            if maxBudgetCopper > 0 and buyoutPrice > maxBudgetCopper then
                skip = true
            elseif minQuality and type(quality) == "number" and quality < minQuality then
                skip = true
            elseif minLevel and type(level) == "number" and level > 0 and level < minLevel then
                skip = true
            elseif maxLevel and type(level) == "number" and level > 0 and level > maxLevel then
                skip = true
            end

            if not skip and NS.ItemIntel and type(NS.ItemIntel.GetInstantInfo) == "function" then
                local equipLoc, _, classID, subClassID = NS.ItemIntel:GetInstantInfo(itemId)
                if hasSlotFilter and type(equipLoc) == "string" and equipLoc ~= "" and NS.Char and NS.Char.MatchesSlotFilter then
                    if not NS.Char:MatchesSlotFilter(equipLoc, slotFilter) then
                        skip = true
                    end
                end
                if not skip and allowedClassSub and classID ~= nil and subClassID ~= nil then
                    if not allowedClassSub[tostring(classID) .. ":" .. tostring(subClassID)] then
                        skip = true
                    end
                end
            end

            if not skip then
                local link = nil
                if type(getLink) == "function" then
                    local okLink, l = pcall(getLink, idx)
                    if okLink and type(l) == "string" and l ~= "" then
                        link = l
                    end
                end
                local parsedID, parsedSuffix = parseWishListItemString(link)
                local suffix = (parsedID == itemId and parsedSuffix) or 0
                local itemKey = MakeItemKey(itemId, 0, suffix)
                if suffix ~= 0 and link then
                    CacheSuffixLink(itemKey, link, 0)
                end
                listings[#listings + 1] = {
                    itemKey = itemKey,
                    itemID = itemId,
                    itemLink = link,
                    buyoutCopper = buyoutPrice,
                    bidCopper = bidAmount,
                    quantity = count or 1,
                    isEstimate = false,
                    fromReplicate = true,
                }
            end
        end
    end

    return listings, {
        totalReplicate = numItems,
        matched = #listings,
        source = "replicate",
    }
end

function Scanner:IsScanning()
    return state.mode ~= "IDLE"
end

function Scanner:Cancel()
    if state.mode == "IDLE" then
        return
    end
    FinishScan(true)
end

function Scanner:StartBrowseScan(opts, onProgress, onComplete, onPartial)
    EnsureEventFrame()

    local ah = getAH()
    if not ah or not ah.SendBrowseQuery then
        return false, "Auction House API unavailable"
    end

    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        return false, "A scan is already in progress"
    end

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(true)
    end

    local scanOpts = CopyOpts(opts)
    local scanMode = NS.NormalizeScanMode(scanOpts)
    local query = BuildBrowseQuery(scanOpts)

    ResetState()
    lastScanStats = NewScanStats(scanMode)

    state.mode = "BROWSE"
    state.scanMode = scanMode
    state.opts = scanOpts
    state.onProgress = onProgress
    state.onComplete = onComplete
    state.onPartial = onPartial
    state.rawListings = {}
    state.browseQuery = query
    state.detailQueue = {}
    state.detailQueuedSet = {}

    NotifyProgress("Browsing Auction House...", 0, 0)
    ScheduleThrottledAction("SEND_BROWSE")

    return true, nil
end

function Scanner:StartWishListScan(opts, onProgress, onComplete, onPartial)
    EnsureEventFrame()

    local ah = getAH()
    if not ah or not ah.SendSearchQuery then
        return false, "Auction House API unavailable"
    end

    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        return false, "A scan is already in progress"
    end

    if not (NS.ItemIntel and NS.ItemIntel:SupportsWishList()) then
        return false, "Forever Leveling BiS v6+ required"
    end

    NS.ItemIntel:InvalidateWishList()
    local wishList = NS.ItemIntel:GetWishListEntries()
    local detailQueue = {}
    local seenKeys = {}
    local summaryEntries = {}

    if type(wishList) == "table" then
        for i = 1, #wishList do
            local entry = wishList[i]
            local id = type(entry) == "table" and tonumber(entry.itemID) or tonumber(entry)
            local itemString = type(entry) == "table" and entry.itemString or nil
            local suffix = 0
            if itemString then
                local parsedID, parsedSuffix = parseWishListItemString(itemString)
                if (not id or id <= 0) and parsedID then
                    id = parsedID
                end
                suffix = parsedSuffix or 0
            end
            if id and id > 0 then
                local itemKey = MakeItemKey(id, 0, suffix)
                local sig = ItemKeySignature(itemKey)
                if not seenKeys[sig] then
                    seenKeys[sig] = true
                    local summaryEntry = {
                        itemKey = itemKey,
                        itemID = id,
                        itemString = itemString,
                        listName = (type(entry) == "table" and entry.listName) or "Wish List",
                        isAccount = (type(entry) == "table" and entry.isAccount) or false,
                        addedBy = (type(entry) == "table" and entry.addedBy) or nil,
                        status = "notListed",
                        minPrice = nil,
                    }
                    summaryEntries[#summaryEntries + 1] = summaryEntry
                    detailQueue[#detailQueue + 1] = {
                        itemKey = itemKey,
                        minPrice = 0,
                        seq = #detailQueue + 1,
                        summaryEntry = summaryEntry,
                    }
                end
            end
        end
    end

    if #detailQueue == 0 then
        return false, "Your wish list is empty"
    end

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(true)
    end

    local scanOpts = CopyOpts(opts)
    local configuredBudget = tonumber(scanOpts.maxBudgetCopper) or 0
    local bypassFilters = scanOpts.bypassFilters
    if bypassFilters == nil then
        bypassFilters = (NS.GetOption and NS.GetOption("wishListBypassFilters") ~= false) or false
    end
    if bypassFilters then
        scanOpts.slotFilter = "ALL"
        scanOpts.minQuality = nil
        scanOpts.maxBudgetCopper = 0
    end

    ResetState()
    lastScanStats = NewScanStats("WISHLIST")
    lastScanStats.detailCandidates = #detailQueue
    lastScanStats.detailQueued = #detailQueue

    state.mode = "DETAIL"
    state.scanMode = "WISHLIST"
    state.opts = scanOpts
    state.onProgress = onProgress
    state.onComplete = onComplete
    state.onPartial = onPartial
    state.rawListings = {}
    state.detailQueue = detailQueue
    state.detailQueuedSet = {}
    state.wishListBudgetCopper = configuredBudget
    state.wishListSummary = {
        total = #summaryEntries,
        listed = 0,
        overBudget = 0,
        notListed = #summaryEntries,
        entries = summaryEntries,
    }

    ProcessNextDetail()

    return true, nil
end

function Scanner:FetchItemDetails(itemKey, onComplete)
    EnsureEventFrame()

    if type(itemKey) ~= "table" or not itemKey.itemID then
        return false, "Invalid itemKey"
    end

    local ah = getAH()
    if not ah or not ah.SendSearchQuery then
        return false, "Auction House API unavailable"
    end

    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        return false, "A scan is already in progress"
    end

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(true)
    end

    ResetState()
    state.mode = "SINGLE_DETAIL"
    state.scanMode = "EXACT"
    state.opts = {}
    state.onComplete = onComplete
    state.rawListings = {}
    state.currentItemKey = itemKey

    ScheduleThrottledAction("SEND_DETAIL")

    return true, nil
end
