local _, NS = ...
NS = NS or {}

local Session = {}
NS.Session = Session

local PARTIAL_DEBOUNCE_SEC = 0.15
local BARGAIN_DELTA_THRESHOLD = -25

local customAdapter = nil

local state = {
    rawListings = {},
    results = {},
    selectedRow = nil,
    statusMessage = "Open the Auction House to scan",
    lastScanFilters = nil,
    lastWishListSummary = nil,
    basketPlan = nil,
    isScanning = false,
    partialPending = false,
    hasDeliveredFirstPartial = false,
    lastProgressText = nil,
    scanSessionId = 0,
    evalStats = {
        totalRaw = 0,
        evaluated = 0,
        upgradesFound = 0,
        pendingLoad = 0,
        filteredByIgnore = 0,
    },
    anyLoading = false,
    alertedKeys = {},
}

local listeners = {}

local function getScanner()
    if customAdapter and customAdapter.scanner ~= nil then
        return customAdapter.scanner
    end
    return NS.Scanner
end

local function getEval()
    if customAdapter and customAdapter.eval ~= nil then
        return customAdapter.eval
    end
    return NS.Eval
end

local function getItemIntel()
    if customAdapter and customAdapter.itemIntel ~= nil then
        return customAdapter.itemIntel
    end
    return NS.ItemIntel
end

local function getPurchaseFlow()
    if customAdapter and customAdapter.purchaseFlow ~= nil then
        return customAdapter.purchaseFlow
    end
    return NS.PurchaseFlow
end

local function getOption(key, fallback)
    if customAdapter and type(customAdapter.GetOption) == "function" then
        local v = customAdapter.GetOption(key)
        if v ~= nil then
            return v
        end
        return fallback
    end
    if type(NS.GetOption) == "function" then
        local v = NS.GetOption(key)
        if v ~= nil then
            return v
        end
    end
    return fallback
end

local function resolveScanOptions(overrides)
    if type(NS.ResolveScanOptions) == "function" then
        return NS.ResolveScanOptions(overrides)
    end
    return type(overrides) == "table" and overrides or {}
end

local function resolveEvalOptions(overrides)
    if type(NS.ResolveEvalOptions) == "function" then
        return NS.ResolveEvalOptions(overrides)
    end
    return type(overrides) == "table" and overrides or {}
end

local function scheduleAfter(delay, fn)
    if customAdapter and type(customAdapter.After) == "function" then
        customAdapter.After(delay, fn)
        return true
    end
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(delay, fn)
        return true
    end
    return false
end

local function playAlertSound()
    local playFn = (customAdapter and customAdapter.PlaySound) or PlaySound
    local kit = (customAdapter and customAdapter.SOUNDKIT) or SOUNDKIT
    if type(playFn) == "function" then
        local id = (type(kit) == "table" and (kit.ALARM_CLOCK_WARNING_3 or kit.IG_MAINMENU_OPTION_CHECKBOX_ON)) or 8959
        pcall(playFn, id)
    end
end

local function emitChatMessage(text)
    local frame = (customAdapter and customAdapter.chatFrame) or DEFAULT_CHAT_FRAME
    if frame and type(frame.AddMessage) == "function" then
        pcall(frame.AddMessage, frame, text)
    end
end

local function getAuctionatorAPI()
    local auc = (customAdapter and customAdapter.Auctionator) or Auctionator
    if type(auc) == "table" and type(auc.API) == "table" and type(auc.API.v1) == "table" then
        return auc.API.v1
    end
    return nil
end

local function getPlayerMoney()
    if customAdapter and type(customAdapter.GetMoney) == "function" then
        local m = customAdapter.GetMoney()
        return tonumber(m) or 0
    end
    if type(GetMoney) == "function" then
        return tonumber(GetMoney()) or 0
    end
    return 0
end

local function isAuctionHouseOpen()
    if customAdapter and type(customAdapter.IsAuctionHouseOpen) == "function" then
        return customAdapter.IsAuctionHouseOpen() and true or false
    end
    if AuctionHouseFrame and type(AuctionHouseFrame.IsShown) == "function" then
        return AuctionHouseFrame:IsShown() and true or false
    end
    return true
end

local function itemKeysMatch(a, b)
    local pf = getPurchaseFlow()
    if pf and type(pf.ItemKeysMatch) == "function" then
        return pf.ItemKeysMatch(a, b)
    end
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    if a.itemID ~= b.itemID then
        return false
    end
    if (a.itemSuffix or 0) ~= (b.itemSuffix or 0) then
        return false
    end
    if a.itemLevel and a.itemLevel > 0 and b.itemLevel and b.itemLevel > 0 then
        return a.itemLevel == b.itemLevel
    end
    return true
end

local function makeAlertKey(row)
    local id = row.itemID or (row.itemKey and row.itemKey.itemID) or 0
    local suffix = (row.itemKey and row.itemKey.itemSuffix) or 0
    local auc = row.auctionID or 0
    return tostring(id) .. ":" .. tostring(suffix) .. ":" .. tostring(auc)
end

local function formatCopperFallback(copper)
    local eval = getEval()
    if eval and type(eval.FormatCopper) == "function" then
        return eval:FormatCopper(copper)
    end
    return tostring(copper or 0) .. "c"
end

function Session:SetAdapter(adapter)
    customAdapter = adapter
end

function Session:ResetAdapter()
    customAdapter = nil
end

function Session:Subscribe(fn)
    if type(fn) ~= "function" then
        return function() end
    end
    listeners[#listeners + 1] = fn
    return function()
        for i = #listeners, 1, -1 do
            if listeners[i] == fn then
                table.remove(listeners, i)
            end
        end
    end
end

function Session:Notify(reason)
    for i = 1, #listeners do
        local fn = listeners[i]
        if type(fn) == "function" then
            pcall(fn, self:GetState(), reason)
        end
    end
end

function Session:Reset()
    state.rawListings = {}
    state.results = {}
    state.selectedRow = nil
    state.statusMessage = "Open the Auction House to scan"
    state.lastScanFilters = nil
    state.lastWishListSummary = nil
    state.basketPlan = nil
    state.isScanning = false
    state.partialPending = false
    state.hasDeliveredFirstPartial = false
    state.lastProgressText = nil
    state.scanSessionId = state.scanSessionId + 1
    state.evalStats = {
        totalRaw = 0,
        evaluated = 0,
        upgradesFound = 0,
        pendingLoad = 0,
        filteredByIgnore = 0,
    }
    state.anyLoading = false
    state.alertedKeys = {}
    self:Notify("reset")
end

function Session:GetState()
    return {
        rawListings = state.rawListings,
        results = state.results,
        selectedRow = state.selectedRow,
        statusMessage = state.statusMessage,
        lastScanFilters = state.lastScanFilters,
        lastWishListSummary = state.lastWishListSummary,
        basketPlan = state.basketPlan,
        isScanning = state.isScanning,
        partialPending = state.partialPending,
        evalStats = state.evalStats,
        anyLoading = state.anyLoading,
    }
end

function Session:GetRawListings()
    return state.rawListings
end

function Session:SetRawListings(listings)
    state.rawListings = type(listings) == "table" and listings or {}
end

function Session:GetResults()
    return state.results
end

function Session:GetSelectedRow()
    return state.selectedRow
end

function Session:SetSelectedRow(row)
    state.selectedRow = row
    self:Notify("selection")
end

function Session:GetStatus()
    return state.statusMessage
end

function Session:SetStatus(msg)
    state.statusMessage = msg
    self:Notify("status")
end

function Session:GetLastScanFilters()
    return state.lastScanFilters
end

function Session:GetLastWishListSummary()
    return state.lastWishListSummary
end

function Session:GetBasketPlan()
    return state.basketPlan
end

function Session:GetEvalStats()
    return state.evalStats
end

function Session:IsScanning()
    local scanner = getScanner()
    if state.isScanning then
        return true
    end
    if scanner and type(scanner.IsScanning) == "function" then
        return scanner:IsScanning() and true or false
    end
    return false
end

function Session:IsAnyLoading()
    return state.anyLoading
end

function Session:CaptureScanFilters(scanOpts)
    local opts = resolveScanOptions(scanOpts)
    state.lastScanFilters = {
        slotFilter = opts.slotFilter or "ALL",
        minQuality = tonumber(opts.minQuality) or 2,
        lookAheadLevels = tonumber(opts.lookAheadLevels) or 0,
        minLevel = tonumber(opts.minLevel) or 1,
        maxLevel = tonumber(opts.maxLevel) or 60,
        maxGold = tonumber(opts.maxGold) or 0,
        canAffordOnly = opts.canAffordOnly and true or false,
        maxBudgetCopper = tonumber(opts.maxBudgetCopper) or 0,
        specLine = tonumber(opts.specLine) or 1,
        scanMode = opts.scanMode or getOption("scanMode", "BALANCED"),
    }
    return state.lastScanFilters
end

function Session:GetStaleFilterHint(currentOpts)
    local prev = state.lastScanFilters
    if not prev then
        return nil
    end
    local cur = resolveScanOptions(currentOpts)
    local reasons = {}

    local curSlot = cur.slotFilter or "ALL"
    if prev.slotFilter ~= "ALL" and curSlot ~= prev.slotFilter then
        reasons[#reasons + 1] = "slot"
    end

    local curQuality = tonumber(cur.minQuality) or 2
    if curQuality < (prev.minQuality or 2) then
        reasons[#reasons + 1] = "quality"
    end

    local curLookAhead = tonumber(cur.lookAheadLevels) or 0
    if curLookAhead ~= (prev.lookAheadLevels or 0) then
        reasons[#reasons + 1] = "look-ahead"
    end

    local curMinLevel = tonumber(cur.minLevel) or 1
    local curMaxLevel = tonumber(cur.maxLevel) or 60
    if curMinLevel < (prev.minLevel or 1) or curMaxLevel > (prev.maxLevel or 60) then
        reasons[#reasons + 1] = "level range"
    end

    local curCanAfford = cur.canAffordOnly and true or false
    local prevCanAfford = prev.canAffordOnly and true or false
    local curBudget = tonumber(cur.maxBudgetCopper) or 0
    local prevBudget = tonumber(prev.maxBudgetCopper) or 0
    if curCanAfford ~= prevCanAfford then
        if prevBudget > 0 and (curBudget == 0 or curBudget > prevBudget) then
            reasons[#reasons + 1] = "budget"
        end
    else
        local curMaxGold = tonumber(cur.maxGold) or 0
        local prevMaxGold = prev.maxGold or 0
        if prevMaxGold > 0 and (curMaxGold == 0 or curMaxGold > prevMaxGold) then
            reasons[#reasons + 1] = "max gold"
        end
    end

    local curSpec = tonumber(cur.specLine) or 1
    if curSpec ~= (prev.specLine or 1) then
        reasons[#reasons + 1] = "spec"
    end

    local curMode = cur.scanMode or getOption("scanMode", "BALANCED")
    if curMode ~= prev.scanMode then
        reasons[#reasons + 1] = "scan mode"
    end

    if #reasons == 0 then
        return nil
    end
    return "Filters changed (" .. table.concat(reasons, ", ") .. ") - rescan to update"
end

local function buildCompletionStatus(evalStats, resultsCount, rawCount)
    local status = string.format(
        "%d %s found from %d %s",
        resultsCount,
        resultsCount == 1 and "upgrade" or "upgrades",
        rawCount,
        rawCount == 1 and "listing" or "listings"
    )

    local scanner = getScanner()
    if scanner and type(scanner.GetLastScanStats) == "function" then
        local scanStats = scanner:GetLastScanStats()
        if type(scanStats) == "table" then
            if scanStats.replicateUsed then
                status = status .. " (instant snapshot)"
            end
            if (scanStats.cacheHits or 0) > 0 then
                status = status .. string.format(" (%d cached)", scanStats.cacheHits)
            end
            if (scanStats.prunedByDowngrade or 0) > 0 then
                status = status .. string.format(" (%d pruned)", scanStats.prunedByDowngrade)
            end
            if (scanStats.skippedByCap or 0) > 0 then
                local queued = scanStats.detailQueued or 0
                local totalCand = scanStats.detailCandidates or (queued + scanStats.skippedByCap)
                status = status .. string.format(" (capped %d/%d)", queued, totalCand)
            end
            if (scanStats.candidatesDropped or 0) > 0 then
                status = status .. string.format(" (%d dropped)", scanStats.candidatesDropped)
            end
            if scanStats.browseTruncated then
                status = status .. " (page limit reached)"
            end
        end
    end

    if evalStats and (evalStats.filteredByIgnore or 0) > 0 then
        status = status .. string.format(" (%d ignored)", evalStats.filteredByIgnore)
    end
    if evalStats and (evalStats.pendingLoad or 0) > 0 then
        status = status .. string.format(" (loading %d items...)", evalStats.pendingLoad)
    end
    return status
end

function Session:RefreshResults(evalOptsOverride)
    local eval = getEval()
    local intel = getItemIntel()

    if not eval or type(eval.EvaluateListings) ~= "function" or (intel and type(intel.IsAvailable) == "function" and not intel:IsAvailable()) then
        state.results = {}
        state.anyLoading = false
        state.basketPlan = nil
        state.evalStats = {
            totalRaw = #state.rawListings,
            evaluated = 0,
            upgradesFound = 0,
            pendingLoad = 0,
            filteredByIgnore = 0,
        }
        self:Notify("refresh")
        return state.results, false, state.evalStats
    end

    local prevSelectedKey = state.selectedRow and state.selectedRow.itemKey or nil
    local prevSelectedAuctionID = state.selectedRow and state.selectedRow.auctionID or nil

    local evalOpts = resolveEvalOptions(evalOptsOverride)
    local results, anyLoading, stats = eval:EvaluateListings(state.rawListings, evalOpts)
    state.results = type(results) == "table" and results or {}
    state.anyLoading = anyLoading and true or false
    state.evalStats = type(stats) == "table" and stats or {
        totalRaw = #state.rawListings,
        evaluated = #state.rawListings,
        upgradesFound = #state.results,
        pendingLoad = 0,
        filteredByIgnore = 0,
    }

    local restored = nil
    if prevSelectedAuctionID or prevSelectedKey then
        for i = 1, #state.results do
            local row = state.results[i]
            if prevSelectedAuctionID and row.auctionID == prevSelectedAuctionID then
                restored = row
                break
            elseif (not prevSelectedAuctionID) and prevSelectedKey and itemKeysMatch(row.itemKey, prevSelectedKey) then
                restored = row
                break
            end
        end
    end
    state.selectedRow = restored

    local budget = tonumber(evalOpts.maxBudgetCopper) or 0
    if budget <= 0 then
        budget = getPlayerMoney()
    end
    if budget > 0 and #state.results > 0 and type(eval.ComputeUpgradeBasket) == "function" then
        state.basketPlan = eval:ComputeUpgradeBasket(state.results, budget)
    else
        state.basketPlan = nil
    end

    if not self:IsScanning() then
        if not isAuctionHouseOpen() and #state.rawListings == 0 then
            state.statusMessage = "Open the Auction House to scan"
        else
            state.statusMessage = buildCompletionStatus(
                state.evalStats,
                state.evalStats.upgradesFound or #state.results,
                state.evalStats.totalRaw or #state.rawListings
            )
        end
    end

    self:Notify("refresh")
    return state.results, state.anyLoading, state.evalStats
end

function Session:RemovePurchasedAuction(auctionID)
    if not auctionID then
        return 0
    end
    local updated = {}
    local removed = 0
    for i = 1, #state.rawListings do
        local raw = state.rawListings[i]
        if type(raw) == "table" and raw.auctionID == auctionID then
            removed = removed + 1
        else
            updated[#updated + 1] = raw
        end
    end
    if removed == 0 then
        return 0
    end
    state.rawListings = updated
    if state.selectedRow and state.selectedRow.auctionID == auctionID then
        state.selectedRow = nil
    end
    self:RefreshResults()
    state.statusMessage = "Purchase submitted - removed listing from results"
    self:Notify("purchased")
    return removed
end

function Session:ReplaceExactListing(oldRow, resolvedRow, opts)
    if type(resolvedRow) ~= "table" then
        return false
    end
    local dedupeByItem = not (type(opts) == "table" and opts.dedupeByItem == false)
    local targetKey = resolvedRow.itemKey or (oldRow and oldRow.itemKey)
    local updated = {}
    local replaced = false

    for i = 1, #state.rawListings do
        local raw = state.rawListings[i]
        local isMatch = false
        if not dedupeByItem then
            if oldRow and oldRow.auctionID and raw.auctionID then
                isMatch = (raw.auctionID == oldRow.auctionID)
            elseif raw == oldRow then
                isMatch = true
            elseif (not replaced) and oldRow and targetKey and itemKeysMatch(raw.itemKey, targetKey)
                and raw.buyoutCopper == oldRow.buyoutCopper
                and (raw.isEstimate and true or false) == (oldRow.isEstimate and true or false)
            then
                isMatch = true
            end
        else
            isMatch = targetKey and itemKeysMatch(raw.itemKey, targetKey) or false
        end

        if isMatch then
            if not replaced then
                updated[#updated + 1] = resolvedRow
                replaced = true
            elseif not dedupeByItem then
                updated[#updated + 1] = raw
            end
        else
            updated[#updated + 1] = raw
        end
    end

    if not replaced then
        updated[#updated + 1] = resolvedRow
    end

    state.rawListings = updated
    state.selectedRow = {
        itemKey = resolvedRow.itemKey or targetKey,
        auctionID = resolvedRow.auctionID,
    }
    self:RefreshResults()
    return true
end

local function emitBargainAlerts(results)
    if getOption("bargainAlerts", true) == false then
        return 0
    end
    local alerted = 0
    for i = 1, #results do
        local row = results[i]
        if type(row) == "table" then
            local isWish = row.isWishList and true or false
            local isDeal = (type(row.marketDeltaPct) == "number" and row.marketDeltaPct <= BARGAIN_DELTA_THRESHOLD)
            if isWish or isDeal then
                local key = makeAlertKey(row)
                if not state.alertedKeys[key] then
                    state.alertedKeys[key] = true
                    alerted = alerted + 1
                    local tag = isWish and "[Wish List]" or string.format("[%d%% vs Market]", row.marketDeltaPct)
                    local itemLabel = row.itemLink or row.name or ("Item #" .. tostring(row.itemID or "?"))
                    emitChatMessage(string.format(
                        "|cff00ccffForeverAuctionUpgrades|r %s %s - %s",
                        tag,
                        itemLabel,
                        formatCopperFallback(row.buyoutCopper)
                    ))
                end
            end
        end
    end
    if alerted > 0 then
        playAlertSound()
    end
    return alerted
end

local function formatLiveScanStatus()
    local count = #(state.results or {})
    local upgradeWord = (count == 1) and "upgrade" or "upgrades"
    if state.lastProgressText and state.lastProgressText ~= "" then
        return string.format("%d %s found - %s", count, upgradeWord, state.lastProgressText)
    end
    return string.format("%d %s found (scanning...)", count, upgradeWord)
end

local function applyPartialRefresh()
    local scanner = getScanner()
    if scanner and type(scanner.GetCurrentListings) == "function" then
        state.rawListings = scanner:GetCurrentListings() or state.rawListings
    end
    Session:RefreshResults()
    if Session:IsScanning() then
        state.statusMessage = formatLiveScanStatus()
        Session:Notify("status")
    end
end

local function handleScanPartial(partialListings)
    if type(partialListings) == "table" then
        state.rawListings = partialListings
    end
    if not state.hasDeliveredFirstPartial then
        state.hasDeliveredFirstPartial = true
        state.partialPending = false
        applyPartialRefresh()
        return
    end
    if state.partialPending then
        return
    end
    state.partialPending = true
    local sid = state.scanSessionId
    local scheduled = scheduleAfter(PARTIAL_DEBOUNCE_SEC, function()
        if state.scanSessionId ~= sid then
            return
        end
        state.partialPending = false
        applyPartialRefresh()
    end)
    if not scheduled then
        state.partialPending = false
        applyPartialRefresh()
    end
end

local function handleScanComplete(rawListings, aborted, wlSummary)
    state.scanSessionId = state.scanSessionId + 1
    state.isScanning = false
    state.partialPending = false
    state.hasDeliveredFirstPartial = false
    state.lastProgressText = nil
    state.rawListings = type(rawListings) == "table" and rawListings or {}
    state.selectedRow = nil

    if wlSummary ~= nil then
        state.lastWishListSummary = wlSummary
    else
        local scanner = getScanner()
        if scanner and type(scanner.GetLastWishListSummary) == "function" then
            state.lastWishListSummary = scanner:GetLastWishListSummary()
        end
    end

    Session:RefreshResults()

    if aborted then
        state.statusMessage = string.format(
            "Scan cancelled (%d upgrades from %d listings)",
            #state.results,
            #state.rawListings
        )
        Session:Notify("cancelled")
        return
    end

    local eval = getEval()
    if eval and type(eval.RecordScanSnapshots) == "function" then
        eval:RecordScanSnapshots(state.results)
    end
    emitBargainAlerts(state.results)
    Session:Notify("complete")
end

function Session:StartBrowseScan(opts)
    local scanner = getScanner()
    if not scanner or type(scanner.StartBrowseScan) ~= "function" then
        state.statusMessage = "Scanner module not loaded."
        self:Notify("error")
        return false, "Scanner unavailable"
    end

    local scanOpts = resolveScanOptions(opts)
    if scanOpts.canAffordOnly and customAdapter and type(customAdapter.GetMoney) == "function"
        and not (type(opts) == "table" and opts.walletCopper ~= nil)
    then
        local wallet = math.max(0, math.floor(getPlayerMoney() + 0.5))
        scanOpts.walletCopper = wallet
        scanOpts.maxBudgetCopper = wallet
    end
    self:CaptureScanFilters(scanOpts)
    state.lastWishListSummary = nil
    state.scanSessionId = state.scanSessionId + 1
    state.hasDeliveredFirstPartial = false
    state.partialPending = false

    local reuseReplicate = (getOption("reuseReplicate", true) ~= false) and not (type(opts) == "table" and opts.skipReplicate == true)
    if reuseReplicate and type(scanner.TryReadReplicateSnapshot) == "function" then
        local repListings = scanner:TryReadReplicateSnapshot(scanOpts)
        if type(repListings) == "table" and #repListings > 0 then
            state.isScanning = false
            handleScanComplete(repListings, false, nil)
            return true, "replicate"
        end
    end

    state.isScanning = true
    state.statusMessage = "Starting Auction House scan..."
    self:Notify("scanning")

    local started, errMsg = scanner:StartBrowseScan(
        scanOpts,
        function(statusText, current, total)
            if statusText and statusText ~= "" then
                local msg = statusText
                if total and total > 0 then
                    msg = string.format("%s (%d/%d)", msg, current or 0, total)
                elseif current and current > 0 then
                    msg = string.format("%s (%d)", msg, current)
                end
                state.lastProgressText = msg
                if state.hasDeliveredFirstPartial then
                    state.statusMessage = formatLiveScanStatus()
                else
                    state.statusMessage = msg
                end
                Session:Notify("progress")
            end
        end,
        handleScanComplete,
        handleScanPartial
    )
    if not started then
        state.isScanning = false
        state.statusMessage = errMsg or "Unable to start scan."
        self:Notify("error")
    end
    return started, errMsg
end

function Session:StartWishListScan(opts)
    local scanner = getScanner()
    if not scanner or type(scanner.StartWishListScan) ~= "function" then
        state.statusMessage = "Scanner module not loaded."
        self:Notify("error")
        return false, "Scanner unavailable"
    end

    local scanOpts = resolveScanOptions(opts)
    if scanOpts.bypassFilters == nil then
        scanOpts.bypassFilters = (getOption("wishListBypassFilters", true) ~= false)
    end
    self:CaptureScanFilters(scanOpts)
    state.scanSessionId = state.scanSessionId + 1
    state.hasDeliveredFirstPartial = false
    state.partialPending = false
    state.isScanning = true
    state.statusMessage = "Scanning Wish List items..."
    self:Notify("scanning")

    local started, errMsg = scanner:StartWishListScan(
        scanOpts,
        function(statusText, current, total)
            if statusText and statusText ~= "" then
                local msg = statusText
                if total and total > 0 then
                    msg = string.format("%s (%d/%d)", msg, current or 0, total)
                elseif current and current > 0 then
                    msg = string.format("%s (%d)", msg, current)
                end
                state.lastProgressText = msg
                if state.hasDeliveredFirstPartial then
                    state.statusMessage = formatLiveScanStatus()
                else
                    state.statusMessage = msg
                end
                Session:Notify("progress")
            end
        end,
        handleScanComplete,
        handleScanPartial
    )
    if not started then
        state.isScanning = false
        state.statusMessage = errMsg or "Unable to start Wish List scan."
        self:Notify("error")
    end
    return started, errMsg
end

function Session:CancelScan()
    local scanner = getScanner()
    if scanner and type(scanner.Cancel) == "function" then
        scanner:Cancel()
    end
    state.isScanning = false
    state.partialPending = false
    state.scanSessionId = state.scanSessionId + 1
    self:Notify("cancelled")
end

function Session:HandleFLBChanged()
    local intel = getItemIntel()
    if intel and type(intel.InvalidateCache) == "function" then
        intel:InvalidateCache()
    end
    local eval = getEval()
    if eval and type(eval.InvalidateCache) == "function" then
        eval:InvalidateCache()
    end
    local scanner = getScanner()
    if scanner and type(scanner.InvalidatePrePruneCache) == "function" then
        scanner:InvalidatePrePruneCache()
    end
    if #state.rawListings > 0 then
        self:RefreshResults()
    else
        self:Notify("flb_changed")
    end
end

function Session:HandleWishListChanged()
    local intel = getItemIntel()
    if intel and type(intel.InvalidateWishList) == "function" then
        intel:InvalidateWishList()
    end
    local eval = getEval()
    if eval and type(eval.InvalidateCache) == "function" then
        eval:InvalidateCache()
    end
    if #state.rawListings > 0 then
        self:RefreshResults()
    else
        self:Notify("wishlist_changed")
    end
end

function Session:ExportToAuctionator(resultsOrNil, listName)
    local api = getAuctionatorAPI()
    if not api then
        return false, "Auctionator API v1 not available"
    end
    local searchFn = nil
    if type(api.MultiSearchExact) == "function" then
        searchFn = api.MultiSearchExact
    elseif type(api.MultiSearch) == "function" then
        searchFn = api.MultiSearch
    else
        return false, "Auctionator MultiSearch unavailable"
    end

    local source = type(resultsOrNil) == "table" and resultsOrNil or state.results
    local terms = {}
    local seen = {}
    for i = 1, #source do
        local row = source[i]
        if type(row) == "table" then
            local name = row.name
            if type(name) == "string" and name ~= "" and not seen[name] then
                seen[name] = true
                terms[#terms + 1] = name
            end
        end
    end

    if #terms == 0 then
        return false, "No items to export"
    end

    local ok, err = pcall(searchFn, listName or "ForeverAuctionUpgrades", terms)
    if not ok then
        return false, tostring(err)
    end
    return true, #terms
end
