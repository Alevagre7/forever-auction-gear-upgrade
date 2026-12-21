local _, NS = ...
NS = NS or {}

local PurchaseFlow = {}
NS.PurchaseFlow = PurchaseFlow

local POPUP_KEY = "FOREVER_AUCTION_UPGRADES_CONFIRM_BUY"
PurchaseFlow.POPUP_KEY = POPUP_KEY

local customAdapter = nil
local purchasedAuctionIDs = {}

local function getAH()
    if customAdapter and customAdapter.C_AuctionHouse then
        return customAdapter.C_AuctionHouse
    end
    return C_AuctionHouse
end

local function getPopupDialogs()
    if customAdapter and customAdapter.StaticPopupDialogs then
        return customAdapter.StaticPopupDialogs
    end
    return StaticPopupDialogs
end

local function getShowPopup()
    if customAdapter and customAdapter.StaticPopup_Show then
        return customAdapter.StaticPopup_Show
    end
    return StaticPopup_Show
end

local function getScanner()
    if customAdapter and customAdapter.Scanner then
        return customAdapter.Scanner
    end
    return NS.Scanner
end

local function isAHOpen(override)
    if override ~= nil then
        return override and true or false
    end
    if customAdapter and customAdapter.isAuctionHouseOpen ~= nil then
        if type(customAdapter.isAuctionHouseOpen) == "function" then
            return customAdapter.isAuctionHouseOpen() and true or false
        end
        return customAdapter.isAuctionHouseOpen and true or false
    end
    if NS.UI and NS.UI.isAuctionHouseOpen then
        return true
    end
    if AuctionHouseFrame and type(AuctionHouseFrame.IsShown) == "function" then
        return AuctionHouseFrame:IsShown() and true or false
    end
    return false
end

local function formatPrice(copper)
    if NS.Eval and type(NS.Eval.FormatCopper) == "function" then
        return NS.Eval:FormatCopper(copper)
    end
    return tostring(copper or 0) .. "c"
end

local function buildFocusSorts()
    local sorts = {}
    local sortOrder = Enum and Enum.AuctionHouseSortOrder
    if sortOrder and sortOrder.Buyout ~= nil then
        sorts[1] = { sortOrder = sortOrder.Buyout, reverseSort = false }
    elseif sortOrder and sortOrder.Price ~= nil then
        sorts[1] = { sortOrder = sortOrder.Price, reverseSort = false }
    end
    return sorts
end

local function itemKeysMatch(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    if a == b then
        return true
    end
    if a.itemID == nil or b.itemID == nil or a.itemID ~= b.itemID then
        return false
    end
    if (tonumber(a.itemSuffix) or 0) ~= (tonumber(b.itemSuffix) or 0) then
        return false
    end
    local aLevel = tonumber(a.itemLevel) or 0
    local bLevel = tonumber(b.itemLevel) or 0
    if aLevel > 0 and bLevel > 0 and aLevel ~= bLevel then
        return false
    end
    return true
end

function PurchaseFlow.ItemKeysMatch(a, b, c)
    if a == PurchaseFlow then
        return itemKeysMatch(b, c)
    end
    return itemKeysMatch(a, b)
end

function PurchaseFlow:SetAdapter(adapter)
    customAdapter = adapter
end

function PurchaseFlow:ResetAdapter()
    customAdapter = nil
end

function PurchaseFlow:IsPurchased(auctionID)
    if auctionID == nil then
        return false
    end
    return purchasedAuctionIDs[auctionID] == true
end

function PurchaseFlow:MarkPurchased(auctionID)
    if auctionID == nil then
        return false
    end
    purchasedAuctionIDs[auctionID] = true
    return true
end

function PurchaseFlow:ResetPurchased()
    local keys = {}
    for k in pairs(purchasedAuctionIDs) do
        keys[#keys + 1] = k
    end
    for i = 1, #keys do
        purchasedAuctionIDs[keys[i]] = nil
    end
end

function PurchaseFlow:FocusInAuctionHouse(row)
    if type(row) ~= "table" or type(row.itemKey) ~= "table" then
        return false, "Invalid listing"
    end
    local ah = getAH()
    if not ah or type(ah.SendSearchQuery) ~= "function" then
        return false, "Auction House API unavailable"
    end
    local ready = true
    if type(ah.IsThrottledMessageSystemReady) == "function" then
        ready = ah.IsThrottledMessageSystemReady() and true or false
    end
    if not ready then
        return false, "Auction House is busy"
    end
    ah.SendSearchQuery(row.itemKey, buildFocusSorts(), false)
    return true, nil
end

function PurchaseFlow:ResolveRow(row, opts)
    opts = type(opts) == "table" and opts or {}
    local onResult = opts.onResult

    local function emit(outcome)
        if type(onResult) == "function" then
            onResult(outcome)
        end
        return outcome
    end

    if type(row) ~= "table" or type(row.itemKey) ~= "table" then
        return false, "Invalid listing"
    end
    if not isAHOpen(opts.isAuctionHouseOpen) then
        return false, "Open the Auction House to inspect item details."
    end

    local scanner = getScanner()
    if not scanner or type(scanner.FetchItemDetails) ~= "function" then
        return false, "Scanner unavailable"
    end
    if type(scanner.IsScanning) == "function" and scanner:IsScanning() then
        return false, "Wait for the current scan to finish."
    end

    local targetKey = row.itemKey
    local itemName = tostring(row.name or ("Item #" .. tostring(targetKey.itemID or "?")))
    local maxBudgetCopper = tonumber(opts.maxBudgetCopper) or 0

    local started, errMsg = scanner:FetchItemDetails(targetKey, function(details, aborted)
        if aborted then
            emit({
                status = "error",
                aborted = true,
                row = nil,
                buyoutCopper = nil,
                listings = {},
                message = "Item detail fetch cancelled.",
            })
            return
        end

        local validListings = {}
        local best = nil
        if type(details) == "table" then
            for i = 1, #details do
                local listing = details[i]
                if type(listing) == "table"
                    and type(listing.buyoutCopper) == "number" and listing.buyoutCopper > 0
                    and listing.auctionID ~= nil
                    and not purchasedAuctionIDs[listing.auctionID]
                    and (listing.itemKey == nil or itemKeysMatch(listing.itemKey, targetKey))
                then
                    validListings[#validListings + 1] = listing
                    if not best or listing.buyoutCopper < best.buyoutCopper then
                        best = listing
                    end
                end
            end
        end

        if not best then
            emit({
                status = "missing",
                row = nil,
                buyoutCopper = nil,
                listings = validListings,
                message = "No active buyout listings found for " .. itemName .. ".",
            })
            return
        end

        local priceStr = formatPrice(best.buyoutCopper)
        if maxBudgetCopper > 0 and best.buyoutCopper > maxBudgetCopper then
            emit({
                status = "over_budget",
                row = best,
                buyoutCopper = best.buyoutCopper,
                listings = validListings,
                message = string.format(
                    "Lowest exact buyout for %s is %s (over your budget).",
                    itemName,
                    priceStr
                ),
            })
            return
        end

        emit({
            status = "exact",
            row = best,
            buyoutCopper = best.buyoutCopper,
            listings = validListings,
            message = string.format("Exact buyout: %s (%s)", itemName, priceStr),
        })
    end)

    if not started then
        return false, errMsg or "Unable to fetch item details."
    end
    return true, nil
end

function PurchaseFlow:RegisterPopup()
    local dialogs = getPopupDialogs()
    if type(dialogs) ~= "table" then
        return false
    end

    dialogs[POPUP_KEY] = {
        text = "Buy %s for %s?",
        button1 = ACCEPT or "Buy",
        button2 = CANCEL or "Cancel",
        timeout = 0,
        whileDead = false,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept = function(self, data)
            local info = data or (self and self.data)
            if type(info) ~= "table" or info.auctionID == nil or type(info.buyoutCopper) ~= "number" or info.buyoutCopper <= 0 then
                return
            end

            local function reportError(msg)
                if type(info.onError) == "function" then
                    info.onError(msg)
                end
            end

            if not isAHOpen() then
                reportError("Auction House is closed; purchase cancelled.")
                return
            end

            if purchasedAuctionIDs[info.auctionID] then
                reportError("This listing was already purchased this session.")
                return
            end

            local ah = getAH()
            if ah and type(ah.PlaceBid) == "function" then
                ah.PlaceBid(info.auctionID, info.buyoutCopper)
                purchasedAuctionIDs[info.auctionID] = true
                if type(info.onPurchased) == "function" then
                    info.onPurchased(info.auctionID, info.row)
                end
            else
                reportError("Auction House API unavailable.")
            end
        end,
    }
    return true
end

function PurchaseFlow:RequestBuy(row, callbacks)
    callbacks = type(callbacks) == "table" and callbacks or {}

    local function fail(reason)
        if type(callbacks.onError) == "function" then
            callbacks.onError(reason)
        end
        return false, reason
    end

    if type(row) ~= "table" then
        return fail("No listing selected.")
    end
    if not isAHOpen(callbacks.isAuctionHouseOpen) then
        return fail("Open the Auction House to buy items.")
    end

    local scanner = getScanner()
    if scanner and type(scanner.IsScanning) == "function" and scanner:IsScanning() then
        return fail("Wait for scanning to finish before buying.")
    end

    if row.isEstimate or row.auctionID == nil then
        if type(callbacks.onNeedResolve) == "function" then
            callbacks.onNeedResolve(row)
        end
        return false, "needs_resolve"
    end

    if type(row.buyoutCopper) ~= "number" or row.buyoutCopper <= 0 then
        return fail("This listing has no valid buyout price.")
    end

    if purchasedAuctionIDs[row.auctionID] then
        return fail("This listing was already purchased this session.")
    end

    local dialogs = getPopupDialogs()
    if type(dialogs) == "table" and not dialogs[POPUP_KEY] then
        self:RegisterPopup()
    end

    local showPopup = getShowPopup()
    if type(showPopup) ~= "function" then
        return fail("Confirmation dialog unavailable.")
    end

    local displayName = callbacks.displayName or row.itemLink or tostring(row.name or ("Item #" .. tostring(row.itemID or "?")))
    local priceText = callbacks.priceText or formatPrice(row.buyoutCopper)
    local buyData = {
        auctionID = row.auctionID,
        buyoutCopper = row.buyoutCopper,
        itemID = row.itemID,
        name = row.name,
        row = row,
        onPurchased = callbacks.onPurchased,
        onError = callbacks.onError,
    }

    showPopup(POPUP_KEY, displayName, priceText, buyData)
    return true, nil
end
