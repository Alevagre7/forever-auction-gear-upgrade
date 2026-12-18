local _, NS = ...
NS = NS or {}

local Scanner = {}
NS.Scanner = Scanner

local MAX_BROWSE_PAGES = 50
local MAX_DETAIL_CANDIDATES = 1000
local DEFAULT_MAX_DETAIL_QUERIES = 0 -- 0 = All / uncapped (bounded by MAX_DETAIL_CANDIDATES)
local MAX_DETAIL_PAGES_MULTI = 3
local MAX_DETAIL_PAGES_DEDUPED = 1
local MAX_SUFFIX_CACHE_ENTRIES = 3000
local PARTIAL_EMIT_INTERVAL = 3
local RESPONSE_TIMEOUT_SECONDS = 8
local THROTTLE_RETRY_SECONDS = 1
local MAX_THROTTLE_RETRIES = 12
local MAX_DROPPED_RETRIES = 2

-- Fallback in-memory cache used only if ForeverAuctionUpgradesDB is not yet initialized
local fallbackSuffixCache = {}
local suffixCacheRef = nil
local suffixCacheCount = 0

local function NewScanStats(scanMode)
    return {
        scanMode = scanMode or "BALANCED",
        browseTotalSeen = 0,
        prunedBySlot = 0,
        prunedByKeyInfo = 0,
        prunedByFLB = 0,
        cacheHits = 0,
        detailCandidates = 0,
        detailQueued = 0,
        detailInspected = 0,
        skippedByCap = 0,
        rawCount = 0,
    }
end

local lastScanStats = NewScanStats("BALANCED")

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
    flbPruneCache = nil,

    -- Stage 2 (Detail / WishList / Single)
    detailQueue = nil,
    detailQueuedSet = nil,
    detailIndex = 0,
    currentItemKey = nil,
    detailPageCount = 0,
    detailCompletedSincePartial = 0,
    lastPartialCount = 0,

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
    state.flbPruneCache = nil

    state.detailQueue = nil
    state.detailQueuedSet = nil
    state.detailIndex = 0
    state.currentItemKey = nil
    state.detailPageCount = 0
    state.detailCompletedSincePartial = 0
    state.lastPartialCount = 0

    state.pendingAction = nil
    state.lastSentAction = nil
    state.droppedRetries = 0
    state.throttleRetries = 0
end

local function CopyOpts(opts)
    local copy = {}
    if type(opts) == "table" then
        for k, v in pairs(opts) do
            copy[k] = v
        end
    end
    return copy
end

local function ResolveScanMode(opts)
    if type(opts) == "table" then
        if type(opts.scanMode) == "string" and opts.scanMode ~= "" then
            local normalized = string.upper(opts.scanMode)
            if normalized == "FAST" or normalized == "EXACT" or normalized == "BALANCED" then
                return normalized
            end
        end
        if opts.exactBuyoutsOnly == true then
            return "EXACT"
        end
        if opts.fastScan == true then
            return "FAST"
        end
    end
    return "BALANCED"
end

local function Now()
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

local function GetSuffixCacheTable()
    local db = _G and _G.ForeverAuctionUpgradesDB
    if type(db) == "table" then
        if type(db.suffixCache) ~= "table" then
            db.suffixCache = {}
        end
        return db.suffixCache
    end
    return fallbackSuffixCache
end

local function SuffixCacheKey(itemID, itemLevel, itemSuffix)
    return string.format(
        "%d:%d:%d",
        tonumber(itemID) or 0,
        tonumber(itemLevel) or 0,
        tonumber(itemSuffix) or 0
    )
end

local function SyncSuffixCacheCount(cache)
    if suffixCacheRef ~= cache then
        local count = 0
        for _ in pairs(cache) do
            count = count + 1
        end
        suffixCacheRef = cache
        suffixCacheCount = count
    end
end

local function PruneSuffixCache(cache)
    local entries = {}
    for k, v in pairs(cache) do
        local ts = (type(v) == "table" and tonumber(v.t)) or 0
        table.insert(entries, { key = k, t = ts })
    end

    if #entries <= MAX_SUFFIX_CACHE_ENTRIES then
        suffixCacheCount = #entries
        return
    end

    table.sort(entries, function(a, b)
        if a.t ~= b.t then
            return a.t < b.t
        end
        return a.key < b.key
    end)

    local removeCount = #entries - MAX_SUFFIX_CACHE_ENTRIES
    for i = 1, removeCount do
        cache[entries[i].key] = nil
    end
    suffixCacheCount = MAX_SUFFIX_CACHE_ENTRIES
end

local function CacheSuffixLink(itemKey, itemLink, fallbackLevel)
    if type(itemKey) ~= "table" or not itemKey.itemID then
        return
    end
    local suffix = itemKey.itemSuffix
    if not suffix or suffix == 0 then
        return
    end
    if type(itemLink) ~= "string" or itemLink == "" then
        return
    end

    local cache = GetSuffixCacheTable()
    SyncSuffixCacheCount(cache)

    local level = tonumber(itemKey.itemLevel) or tonumber(fallbackLevel) or 0
    local key = SuffixCacheKey(itemKey.itemID, level, suffix)
    local isNew = (cache[key] == nil)

    cache[key] = {
        link = itemLink,
        t = Now(),
    }

    if isNew then
        suffixCacheCount = suffixCacheCount + 1
        if suffixCacheCount > MAX_SUFFIX_CACHE_ENTRIES then
            PruneSuffixCache(cache)
        end
    end
end

local function GetCachedSuffixLink(itemID, itemLevel, itemSuffix)
    if not itemID or not itemSuffix or itemSuffix == 0 then
        return nil
    end

    local cache = GetSuffixCacheTable()
    local level = tonumber(itemLevel) or 0
    local entry = cache[SuffixCacheKey(itemID, level, itemSuffix)]
    if not entry and level ~= 0 then
        entry = cache[SuffixCacheKey(itemID, 0, itemSuffix)]
    end

    if type(entry) == "table" and type(entry.link) == "string" and entry.link ~= "" then
        return entry.link
    end
    return nil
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
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    if a.itemID ~= b.itemID then
        return false
    end
    local aSuffix = a.itemSuffix or 0
    local bSuffix = b.itemSuffix or 0
    if aSuffix ~= bSuffix then
        return false
    end
    local aLevel = a.itemLevel or 0
    local bLevel = b.itemLevel or 0
    if aLevel ~= 0 and bLevel ~= 0 and aLevel ~= bLevel then
        return false
    end
    return true
end

local function MakeItemKey(itemID)
    if C_AuctionHouse and C_AuctionHouse.MakeItemKey then
        return C_AuctionHouse.MakeItemKey(itemID)
    end
    return {
        itemID = itemID,
        itemLevel = 0,
        itemSuffix = 0,
        battlePetSpeciesID = 0,
    }
end

local function IsThrottleReady()
    if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
        return C_AuctionHouse.IsThrottledMessageSystemReady() and true or false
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

    if minLevel == nil and profile and profile.level then
        minLevel = math.max(1, profile.level - 10)
    end

    if maxLevel == nil and profile and profile.level then
        maxLevel = profile.level + lookAhead
    end

    if minLevel and maxLevel and maxLevel > 0 and minLevel > maxLevel then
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
        local filters = NS.Char:GetBrowseClassFilters(classFile, includeWeapons, includeArmor, opts.slotFilter)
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
    if not (C_Timer and C_Timer.After) then
        return
    end
    -- Guard against synchronous mock implementations of C_Timer.After
    local inCall = true
    C_Timer.After(delaySeconds, function()
        if inCall then
            return
        end
        callback()
    end)
    inCall = false
end

local function CollectCurrentItemSearchResults(eventItemKey)
    if not C_AuctionHouse or not C_AuctionHouse.GetNumItemSearchResults or not C_AuctionHouse.GetItemSearchResultInfo then
        return
    end

    local queryKey = state.currentItemKey
    local numResults = queryKey and (C_AuctionHouse.GetNumItemSearchResults(queryKey) or 0) or 0
    if numResults == 0 and eventItemKey and eventItemKey ~= queryKey then
        queryKey = eventItemKey
        numResults = C_AuctionHouse.GetNumItemSearchResults(queryKey) or 0
    end

    local maxBudgetCopper = (state.opts and tonumber(state.opts.maxBudgetCopper)) or 0
    local enforceBudget = (state.mode ~= "SINGLE_DETAIL") and (maxBudgetCopper > 0)

    for i = 1, numResults do
        local info = C_AuctionHouse.GetItemSearchResultInfo(queryKey, i)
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
            if buyout > 0 and (not enforceBudget or buyout <= maxBudgetCopper) then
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

FinishScan = function(aborted)
    if state.mode == "IDLE" then
        return
    end

    local cb = state.onComplete
    local results = state.rawListings or {}
    local wasSingle = (state.mode == "SINGLE_DETAIL")

    if not wasSingle then
        lastScanStats.rawCount = #results
    end

    if wasSingle and not aborted then
        SortListingsByBuyout(results)
    end

    ResetState()

    if type(cb) == "function" then
        cb(results, aborted and true or false)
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

    if not C_AuctionHouse then
        FinishScan(true)
        return
    end

    state.pendingAction = nil
    state.lastSentAction = action
    state.throttleRetries = 0

    -- Arm timeout before sending so synchronous event mocks invalidate this token cleanly
    ArmResponseTimeout()

    if action == "SEND_BROWSE" then
        if C_AuctionHouse.SendBrowseQuery then
            C_AuctionHouse.SendBrowseQuery(state.browseQuery)
        else
            FinishScan(true)
        end
    elseif action == "MORE_BROWSE" then
        if C_AuctionHouse.RequestMoreBrowseResults then
            C_AuctionHouse.RequestMoreBrowseResults()
        else
            TransitionToDetailOrFinish()
        end
    elseif action == "SEND_DETAIL" then
        if C_AuctionHouse.SendSearchQuery then
            C_AuctionHouse.SendSearchQuery(state.currentItemKey, BuildDetailSorts(), false)
        elseif state.mode == "DETAIL" then
            ProcessNextDetail()
        else
            FinishScan(true)
        end
    elseif action == "MORE_DETAIL" then
        if C_AuctionHouse.RequestMoreItemSearchResults then
            C_AuctionHouse.RequestMoreItemSearchResults(state.currentItemKey)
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

local function ShouldPruneByFLB(itemID)
    if not itemID then
        return false
    end
    if state.flbPruneCache and state.flbPruneCache[itemID] ~= nil then
        return state.flbPruneCache[itemID]
    end

    local flb = nil
    if NS.Char and NS.Char.GetFLB then
        flb = NS.Char:GetFLB()
    end
    if not flb or type(flb.GetGain) ~= "function" then
        return false
    end

    local opts = state.opts or {}
    local specLine = tonumber(opts.specLine) or 1
    local lookAhead = tonumber(opts.lookAheadLevels) or 0

    local g, loading = flb.GetGain(itemID, specLine)
    if g == nil and not loading and lookAhead > 0 then
        g, loading = flb.GetGain(itemID, specLine, { later = true })
    end

    -- Only prune when FLB definitively returns nil (not loading): non-gear / unworn / excluded by setup.
    -- Keep any numeric gain (including negative) or loading==true so random-suffix items are never dropped.
    local prune = (g == nil and not loading) and true or false
    if state.flbPruneCache then
        state.flbPruneCache[itemID] = prune
    end
    return prune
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
    end
end

local function ProcessBrowseBatch(batch)
    if type(batch) ~= "table" then
        return
    end

    local opts = state.opts or {}
    local maxBudgetCopper = tonumber(opts.maxBudgetCopper) or 0
    local scanMode = state.scanMode or "BALANCED"
    local slotFilter = opts.slotFilter
    local hasSlotFilter = type(slotFilter) == "string" and slotFilter ~= "" and slotFilter ~= "ALL"
    local minQuality = tonumber(opts.minQuality)

    for i = 1, #batch do
        local res = batch[i]
        state.browseTotalSeen = state.browseTotalSeen + 1
        lastScanStats.browseTotalSeen = state.browseTotalSeen

        if type(res) == "table" and type(res.itemKey) == "table" and res.itemKey.itemID then
            local price = tonumber(res.minPrice) or 0
            if maxBudgetCopper > 0 and price > maxBudgetCopper then
                -- SendBrowseQuery sorts by Price ASC; stop paginating once over budget
                state.budgetCutoffReached = true
            elseif price > 0 then
                local skip = false

                -- Instant client-side slot pre-pruning (zero cache latency)
                if hasSlotFilter and NS.Char and NS.Char.GetItemEquipLocInstant and NS.Char.MatchesSlotFilter then
                    local equipLoc = NS.Char:GetItemEquipLocInstant(res.itemKey.itemID)
                    if type(equipLoc) == "string" and equipLoc ~= "" then
                        if not NS.Char:MatchesSlotFilter(equipLoc, slotFilter) then
                            skip = true
                            lastScanStats.prunedBySlot = lastScanStats.prunedBySlot + 1
                        end
                    end
                end

                -- Instant client-side itemKeyInfo pre-pruning before Stage 2
                if not skip and C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo then
                    local keyInfo = C_AuctionHouse.GetItemKeyInfo(res.itemKey)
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
                    local hasSuffix = suffix and suffix ~= 0

                    if scanMode == "EXACT" then
                        if ShouldPruneByFLB(res.itemKey.itemID) then
                            lastScanStats.prunedByFLB = lastScanStats.prunedByFLB + 1
                        else
                            QueueDetailItem(res.itemKey, price)
                        end
                    elseif hasSuffix then
                        local cachedLink = GetCachedSuffixLink(res.itemKey.itemID, res.itemKey.itemLevel, suffix)
                        if cachedLink then
                            lastScanStats.cacheHits = lastScanStats.cacheHits + 1
                            table.insert(state.rawListings, {
                                itemKey = res.itemKey,
                                itemID = res.itemKey.itemID,
                                itemLink = cachedLink,
                                buyoutCopper = price,
                                bidCopper = nil,
                                auctionID = nil,
                                quantity = res.totalQuantity or 1,
                                isEstimate = true,
                            })
                        elseif scanMode ~= "FAST" then
                            if ShouldPruneByFLB(res.itemKey.itemID) then
                                lastScanStats.prunedByFLB = lastScanStats.prunedByFLB + 1
                            else
                                QueueDetailItem(res.itemKey, price)
                            end
                        end
                    else
                        table.insert(state.rawListings, {
                            itemKey = res.itemKey,
                            itemID = res.itemKey.itemID,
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

    if type(addedResults) == "table" then
        if #addedResults > 0 then
            ProcessBrowseBatch(addedResults)
            state.browseProcessedCount = state.browseProcessedCount + #addedResults
        end
    elseif C_AuctionHouse and C_AuctionHouse.GetBrowseResults then
        local allResults = C_AuctionHouse.GetBrowseResults() or {}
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
    if C_AuctionHouse and C_AuctionHouse.HasFullBrowseResults then
        hasFull = C_AuctionHouse.HasFullBrowseResults() and true or false
    end

    if not hasFull and not state.budgetCutoffReached and C_AuctionHouse and C_AuctionHouse.RequestMoreBrowseResults and state.browsePages < MAX_BROWSE_PAGES then
        ScheduleThrottledAction("MORE_BROWSE")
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

    local hasFull = true
    if C_AuctionHouse and C_AuctionHouse.HasFullItemSearchResults then
        local keyForCheck = state.currentItemKey or eventItemKey
        hasFull = C_AuctionHouse.HasFullItemSearchResults(keyForCheck) and true or false
    end

    local maxPages = GetMaxDetailPages()
    if not hasFull and C_AuctionHouse and C_AuctionHouse.RequestMoreItemSearchResults and (state.detailPageCount + 1) < maxPages then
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
        if state.detailCompletedSincePartial >= PARTIAL_EMIT_INTERVAL
            and state.rawListings
            and #state.rawListings > state.lastPartialCount then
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
    if eventFrame or not CreateFrame then
        return
    end
    eventFrame = CreateFrame("Frame")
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

function Scanner:ClearCache()
    fallbackSuffixCache = {}
    local db = _G and _G.ForeverAuctionUpgradesDB
    if type(db) == "table" then
        db.suffixCache = {}
    end
    suffixCacheRef = nil
    suffixCacheCount = 0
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

    if not C_AuctionHouse or not C_AuctionHouse.SendBrowseQuery then
        return false, "Auction House API unavailable"
    end

    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        return false, "A scan is already in progress"
    end

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(true)
    end

    local scanOpts = CopyOpts(opts)
    local scanMode = ResolveScanMode(scanOpts)
    local query = BuildBrowseQuery(scanOpts)

    lastScanStats = NewScanStats(scanMode)

    state.mode = "BROWSE"
    state.scanMode = scanMode
    state.opts = scanOpts
    state.onProgress = onProgress
    state.onComplete = onComplete
    state.onPartial = onPartial
    state.rawListings = {}

    state.browseQuery = query
    state.browseProcessedCount = 0
    state.browseTotalSeen = 0
    state.browsePages = 0
    state.budgetCutoffReached = false
    state.flbPruneCache = {}

    state.detailQueue = {}
    state.detailQueuedSet = {}
    state.detailIndex = 0
    state.currentItemKey = nil
    state.detailPageCount = 0
    state.detailCompletedSincePartial = 0
    state.lastPartialCount = 0

    state.pendingAction = nil
    state.lastSentAction = nil
    state.droppedRetries = 0
    state.throttleRetries = 0

    NotifyProgress("Browsing Auction House...", 0, 0)
    ScheduleThrottledAction("SEND_BROWSE")

    return true, nil
end

function Scanner:StartWishListScan(opts, onProgress, onComplete, onPartial)
    EnsureEventFrame()

    if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then
        return false, "Auction House API unavailable"
    end

    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        return false, "A scan is already in progress"
    end

    local flb = nil
    if NS.Char and NS.Char.GetFLB then
        flb = NS.Char:GetFLB()
    end

    if not flb or (tonumber(flb.version) or 0) < 6 or type(flb.GetWishList) ~= "function" then
        return false, "Forever Leveling BiS v6+ required"
    end

    local wishList = flb.GetWishList()
    local detailQueue = {}
    local seenIDs = {}

    if type(wishList) == "table" then
        for i = 1, #wishList do
            local entry = wishList[i]
            local id = type(entry) == "table" and tonumber(entry.id) or tonumber(entry)
            if id and id > 0 and not seenIDs[id] then
                seenIDs[id] = true
                table.insert(detailQueue, {
                    itemKey = MakeItemKey(id),
                    minPrice = 0,
                    seq = #detailQueue + 1,
                })
            end
        end
    end

    if #detailQueue == 0 then
        return false, "Your wish list is empty"
    end

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(true)
    end

    lastScanStats = NewScanStats("WISHLIST")
    lastScanStats.detailCandidates = #detailQueue
    lastScanStats.detailQueued = #detailQueue

    state.mode = "DETAIL"
    state.scanMode = "WISHLIST"
    state.opts = CopyOpts(opts)
    state.onProgress = onProgress
    state.onComplete = onComplete
    state.onPartial = onPartial
    state.rawListings = {}

    state.browseQuery = nil
    state.browseProcessedCount = 0
    state.browseTotalSeen = 0
    state.browsePages = 0
    state.budgetCutoffReached = false
    state.flbPruneCache = nil

    state.detailQueue = detailQueue
    state.detailQueuedSet = {}
    state.detailIndex = 0
    state.currentItemKey = nil
    state.detailPageCount = 0
    state.detailCompletedSincePartial = 0
    state.lastPartialCount = 0

    state.pendingAction = nil
    state.lastSentAction = nil
    state.droppedRetries = 0
    state.throttleRetries = 0

    ProcessNextDetail()

    return true, nil
end

function Scanner:FetchItemDetails(itemKey, onComplete)
    EnsureEventFrame()

    if type(itemKey) ~= "table" or not itemKey.itemID then
        return false, "Invalid itemKey"
    end

    if not C_AuctionHouse or not C_AuctionHouse.SendSearchQuery then
        return false, "Auction House API unavailable"
    end

    if state.mode == "BROWSE" or state.mode == "DETAIL" then
        return false, "A scan is already in progress"
    end

    if state.mode == "SINGLE_DETAIL" then
        FinishScan(true)
    end

    state.mode = "SINGLE_DETAIL"
    state.scanMode = "EXACT"
    state.opts = {}
    state.onProgress = nil
    state.onComplete = onComplete
    state.onPartial = nil
    state.rawListings = {}

    state.browseQuery = nil
    state.browseProcessedCount = 0
    state.browseTotalSeen = 0
    state.browsePages = 0
    state.budgetCutoffReached = false
    state.flbPruneCache = nil

    state.detailQueue = nil
    state.detailQueuedSet = nil
    state.detailIndex = 0
    state.currentItemKey = itemKey
    state.detailPageCount = 0
    state.detailCompletedSincePartial = 0
    state.lastPartialCount = 0

    state.pendingAction = nil
    state.lastSentAction = nil
    state.droppedRetries = 0
    state.throttleRetries = 0

    ScheduleThrottledAction("SEND_DETAIL")

    return true, nil
end
