-- Comprehensive behavioral test suite for ForeverAuctionUpgrades (WoW: Forever 16001)
-- Runs under native Lua 5.1 / LuaJIT OR via tests/test_addon.py (Python Lua 5.1 VM).

local passed = 0
local failed = 0
local failures = {}

local function fail(name, err)
    failed = failed + 1
    table.insert(failures, { name = name, err = tostring(err) })
    print("[FAIL] " .. name .. ": " .. tostring(err))
end

local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("[PASS] " .. name)
    else
        fail(name, err)
    end
end

local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error((msg or "assertEq failed") .. " (expected=" .. tostring(expected) .. ", actual=" .. tostring(actual) .. ")")
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error(msg or "expected truthy value")
    end
end

local function assertFalse(cond, msg)
    if cond then
        error(msg or "expected falsy value, got " .. tostring(cond))
    end
end

local function assertContains(str, needle, msg)
    if type(str) ~= "string" or not string.find(str, needle, 1, true) then
        error((msg or "assertContains failed") .. " (expected '" .. tostring(needle) .. "' in '" .. tostring(str) .. "')")
    end
end

-- ============================================================================
-- Mock WoW: Forever (Interface 16001) + ForeverLevelingBiS_API (v8) Runtime
-- ============================================================================

local Mock = {}

local function resetEnvironment()
    Mock.frames = {}
    Mock.eventListeners = {}
    Mock.timers = {}
    Mock.chatLog = {}
    Mock.requestedItemLoads = {}
    Mock.browseQueries = {}
    Mock.moreBrowseRequests = 0
    Mock.searchQueries = {}
    Mock.moreSearchRequests = 0
    Mock.placedBids = {}
    Mock.popupsShown = {}
    Mock.flbGetGainCalls = {}
    Mock.flbChangedListeners = {}
    Mock.flbWishListListeners = {}
    Mock.tooltipLines = {}
    Mock.tooltipHyperlink = nil
    Mock.tooltipItemID = nil

    Mock.ahThrottledReady = true
    Mock.browseResults = {}
    Mock.hasFullBrowse = true
    Mock.itemSearchResults = {} -- keyed by itemID or sig
    Mock.hasFullItemSearch = {}
    Mock.itemKeyInfos = {}
    Mock.now = 1000
    Mock.getItemInfoCalls = 0
    Mock.flbScoreItemCalls = 0
    Mock.inCombat = false
    Mock.ldbObjects = {}
    Mock.dbIconRegistered = {}
    Mock.dbIconHidden = {}
    Mock.dbIconShowCalls = 0
    Mock.dbIconHideCalls = 0

    local mockLDB = {
        NewDataObject = function(_, name, obj)
            Mock.ldbObjects[name] = obj
            return obj
        end,
        GetDataObjectByName = function(_, name)
            return Mock.ldbObjects[name]
        end,
    }
    local mockDBIcon = {
        Register = function(_, name, obj, db)
            Mock.dbIconRegistered[name] = { obj = obj, db = db }
            Mock.dbIconHidden[name] = db and db.hide == true or false
        end,
        IsRegistered = function(_, name)
            return Mock.dbIconRegistered[name] ~= nil
        end,
        Refresh = function(_, name, db)
            if Mock.dbIconRegistered[name] then
                Mock.dbIconRegistered[name].db = db
            end
        end,
        Hide = function(_, name)
            Mock.dbIconHidden[name] = true
            Mock.dbIconHideCalls = Mock.dbIconHideCalls + 1
        end,
        Show = function(_, name)
            Mock.dbIconHidden[name] = false
            Mock.dbIconShowCalls = Mock.dbIconShowCalls + 1
        end,
    }
    LibStub = {
        GetLibrary = function(_, name)
            if name == "LibDataBroker-1.1" then return mockLDB end
            if name == "LibDBIcon-1.0" then return mockDBIcon end
            return nil
        end,
    }

    Mock.playerClass = "WARRIOR"
    Mock.playerLevel = 40

    GetTime = function()
        return Mock.now
    end

    InCombatLockdown = function()
        return Mock.inCombat
    end

    Mock.items = {
        [1001] = {
            name = "Savage Iron Helm",
            link = "|cff1eff00|Hitem:1001::::::::40:::::|h[Savage Iron Helm]|h|r",
            quality = 2,
            ilvl = 42,
            reqLevel = 37,
            equipLoc = "INVTYPE_HEAD",
            icon = 133130,
        },
        [1002] = {
            name = "Breastplate of the Tiger",
            link = "|cff0070dd|Hitem:1002::::::123::40:::::|h[Breastplate of the Tiger]|h|r",
            quality = 3,
            ilvl = 44,
            reqLevel = 39,
            equipLoc = "INVTYPE_CHEST",
            icon = 132624,
        },
        [1003] = {
            name = "Greatsword of Valor",
            link = "|cff0070dd|Hitem:1003::::::::40:::::|h[Greatsword of Valor]|h|r",
            quality = 3,
            ilvl = 45,
            reqLevel = 40,
            equipLoc = "INVTYPE_2HWEAPON",
            icon = 135349,
        },
        [1004] = {
            name = "Future Warlord Gauntlets",
            link = "|cffa335ee|Hitem:1004::::::::45:::::|h[Future Warlord Gauntlets]|h|r",
            quality = 4,
            ilvl = 48,
            reqLevel = 43,
            equipLoc = "INVTYPE_HAND",
            icon = 132958,
        },
        [1005] = {
            name = "Vendor Shield",
            link = "|cff1eff00|Hitem:1005::::::::40:::::|h[Vendor Shield]|h|r",
            quality = 2,
            ilvl = 40,
            reqLevel = 36,
            equipLoc = "INVTYPE_SHIELD",
            icon = 134955,
        },
        [1006] = {
            name = "Downgrade Boots",
            link = "|cff1eff00|Hitem:1006::::::::40:::::|h[Downgrade Boots]|h|r",
            quality = 2,
            ilvl = 35,
            reqLevel = 30,
            equipLoc = "INVTYPE_FEET",
            icon = 132535,
        },
        [1007] = {
            name = "Tiny Gain Cloak",
            link = "|cff1eff00|Hitem:1007::::::::40:::::|h[Tiny Gain Cloak]|h|r",
            quality = 2,
            ilvl = 40,
            reqLevel = 38,
            equipLoc = "INVTYPE_CLOAK",
            icon = 133768,
        },
        [1008] = {
            name = "Wish List Ring",
            link = "|cffa335ee|Hitem:1008::::::::40:::::|h[Wish List Ring]|h|r",
            quality = 4,
            ilvl = 46,
            reqLevel = 40,
            equipLoc = "INVTYPE_FINGER",
            icon = 133345,
        },
        -- 1009 intentionally omitted from Mock.items initially to simulate async item loading!
    }

    -- WoW globals
    ACCEPT = "Accept"
    CANCEL = "Cancel"
    SlashCmdList = {}
    StaticPopupDialogs = {}
    ForeverAuctionUpgradesDB = nil
    ForeverAuctionUpgradesCharDB = nil

    DEFAULT_CHAT_FRAME = {
        AddMessage = function(_, text)
            table.insert(Mock.chatLog, text)
        end,
    }

    Enum = {
        ItemClass = {
            Weapon = 2,
            Armor = 4,
        },
        ItemArmorSubclass = {
            Generic = 0,
            Cloth = 1,
            Leather = 2,
            Mail = 3,
            Plate = 4,
            Shield = 6,
            Libram = 7,
            Idol = 8,
            Totem = 9,
        },
        ItemWeaponSubclass = {
            Axe1H = 0,
            Axe2H = 1,
            Bows = 2,
            Guns = 3,
            Mace1H = 4,
            Mace2H = 5,
            Polearm = 6,
            Sword1H = 7,
            Sword2H = 8,
            Staff = 10,
            Unarmed = 13,
            Dagger = 15,
            Thrown = 16,
            Crossbow = 18,
            Wand = 19,
        },
        InventoryType = {
            IndexHeadType = 1,
            IndexNeckType = 2,
            IndexShoulderType = 3,
            IndexChestType = 5,
            IndexWaistType = 6,
            IndexLegsType = 7,
            IndexFeetType = 8,
            IndexWristType = 9,
            IndexHandType = 10,
            IndexFingerType = 11,
            IndexTrinketType = 12,
            IndexWeaponType = 13,
            IndexShieldType = 14,
            IndexRangedType = 15,
            IndexCloakType = 16,
            Index2HweaponType = 17,
            IndexRobeType = 20,
            IndexWeaponmainhandType = 21,
            IndexWeaponoffhandType = 22,
            IndexHoldableType = 23,
            IndexThrownType = 25,
            IndexRangedrightType = 26,
            IndexRelicType = 28,
        },
        AuctionHouseSortOrder = {
            Price = 0,
            Name = 1,
            Level = 2,
            Bid = 3,
            Buyout = 4,
        },
        AuctionHouseFilter = {
            UncollectedOnly = 1,
            UsableOnly = 2,
            UpgradesOnly = 3,
            PoorQuality = 4,
            CommonQuality = 5,
            UncommonQuality = 6,
            RareQuality = 7,
            EpicQuality = 8,
        },
    }

    ITEM_QUALITY_COLORS = {
        [0] = { hex = "|cff9d9d9d" },
        [1] = { hex = "|cffffffff" },
        [2] = { hex = "|cff1eff00" },
        [3] = { hex = "|cff0070dd" },
        [4] = { hex = "|cffa335ee" },
    }

    RAID_CLASS_COLORS = {
        WARRIOR = { colorStr = "ffc79c6e", r = 0.78, g = 0.61, b = 0.43 },
        MAGE = { colorStr = "ff69ccf0", r = 0.41, g = 0.80, b = 0.94 },
    }

    GetItemQualityColor = function(q)
        local c = ITEM_QUALITY_COLORS[q] or ITEM_QUALITY_COLORS[1]
        return 1, 1, 1, c.hex
    end

    UnitClass = function()
        return Mock.playerClass, Mock.playerClass
    end

    UnitLevel = function()
        return Mock.playerLevel
    end

    GetAddOnMetadata = function(_, field)
        if field == "Version" then
            return "0.1.0"
        end
        return nil
    end

    C_AddOns = {
        GetAddOnMetadata = GetAddOnMetadata,
    }

    Mock.instantItems = {}

    local function lookupItem(linkOrID)
        Mock.getItemInfoCalls = Mock.getItemInfoCalls + 1
        local id = tonumber(linkOrID)
        if not id and type(linkOrID) == "string" then
            id = tonumber(string.match(linkOrID, "item:(%d+)"))
        end
        local item = id and Mock.items[id]
        if not item then
            return nil
        end
        return item.name, item.link, item.quality, item.ilvl, item.reqLevel, "Armor", "Plate", 1, item.equipLoc, item.icon
    end

    local function lookupItemInstant(linkOrID)
        local id = tonumber(linkOrID)
        if not id and type(linkOrID) == "string" then
            id = tonumber(string.match(linkOrID, "item:(%d+)"))
        end
        local inst = id and Mock.instantItems[id]
        if inst then
            return id, "Armor", "Plate", inst.equipLoc, inst.icon or 0, inst.classID or 4, inst.subClassID or 4
        end
        local item = id and Mock.items[id]
        if item then
            return id, "Armor", "Plate", item.equipLoc, item.icon or 0, 4, 4
        end
        return nil
    end

    GetItemInfo = lookupItem
    GetItemInfoInstant = lookupItemInstant
    C_Item = {
        GetItemInfo = lookupItem,
        GetItemInfoInstant = lookupItemInstant,
        RequestLoadItemDataByID = function(id)
            table.insert(Mock.requestedItemLoads, id)
        end,
    }

    GetCoinTextureString = nil -- test fallback first, overridden in specific tests

    C_Timer = {
        After = function(delay, fn)
            table.insert(Mock.timers, { delay = delay, fn = fn, fired = false })
        end,
    }

    local function makeWidget(wtype, name, parent)
        local w = {
            _type = wtype,
            _name = name,
            _parent = parent,
            _shown = true,
            _enabled = true,
            _checked = false,
            _text = "",
            _points = {},
            _scripts = {},
            _events = {},
            _width = 0,
            _height = 0,
            _alpha = 1,
        }
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:IsShown() return self._shown end
        function w:SetEnabled(v) self._enabled = v and true or false end
        function w:IsEnabled() return self._enabled end
        function w:Enable() self._enabled = true end
        function w:Disable() self._enabled = false end
        function w:SetChecked(v) self._checked = v and true or false end
        function w:GetChecked() return self._checked end
        function w:SetText(t) self._text = tostring(t or "") end
        function w:GetText() return self._text end
        function w:SetSize(width, height) self._width = width; self._height = height end
        function w:SetWidth(width) self._width = width end
        function w:GetWidth() return self._width end
        function w:SetHeight(height) self._height = height end
        function w:GetHeight() return self._height end
        function w:SetAlpha(a) self._alpha = a end
        function w:ClearAllPoints() self._points = {} end
        function w:SetPoint(...) table.insert(self._points, { ... }) end
        function w:SetAllPoints(target) self._allPoints = target end
        function w:SetBackdrop(b) self._backdrop = b end
        function w:SetBackdropColor(...) self._bgColor = { ... } end
        function w:SetBackdropBorderColor(...) self._bdColor = { ... } end
        function w:SetFrameStrata(s) self._strata = s end
        function w:SetFrameLevel(lvl) self._frameLevel = lvl end
        function w:SetClampedToScreen(v) self._clamped = v end
        function w:SetMovable(v) self._movable = v end
        function w:EnableMouse(v) self._mouse = v end
        function w:EnableKeyboard(v) self._keyboard = v end
        function w:SetPropagateKeyboardInput(v) self._propagateKeyboard = v end
        function w:RegisterForDrag(...) self._drag = { ... } end
        function w:RegisterForClicks(...) self._clicks = { ... } end
        function w:StartMoving() self._moving = true end
        function w:StopMovingOrSizing() self._moving = false end
        function w:SetAutoFocus(v) self._autoFocus = v end
        function w:SetFontObject(f) self._font = f end
        function w:SetMaxLetters(n) self._maxLetters = n end
        function w:SetJustifyH(j) self._justifyH = j end
        function w:SetTextInsets(...) self._insets = { ... } end
        function w:SetWordWrap(v) self._wordWrap = v end
        function w:SetTextColor(...) self._textColor = { ... } end
        function w:SetTexture(tex) self._texture = tex end
        function w:SetColorTexture(...) self._colorTex = { ... } end
        function w:SetTexCoord(...) self._texCoord = { ... } end
        function w:ClearFocus() self._focused = false end
        function w:SetScrollChild(child) self._scrollChild = child end
        function w:GetFontString()
            if not self._fs then
                self._fs = makeWidget("FontString", nil, self)
            end
            return self._fs
        end
        function w:CreateFontString(fname, _, fontObj)
            local fs = makeWidget("FontString", fname, self)
            fs._font = fontObj
            return fs
        end
        function w:CreateTexture(tname)
            return makeWidget("Texture", tname, self)
        end
        function w:SetScript(scriptName, fn)
            self._scripts[scriptName] = fn
        end
        function w:GetScript(scriptName)
            return self._scripts[scriptName]
        end
        function w:RegisterEvent(ev)
            self._events[ev] = true
            Mock.eventListeners[ev] = Mock.eventListeners[ev] or {}
            table.insert(Mock.eventListeners[ev], self)
        end
        function w:UnregisterEvent(ev)
            self._events[ev] = nil
        end
        return w
    end

    UIParent = makeWidget("Frame", "UIParent", nil)
    AuctionHouseFrame = makeWidget("Frame", "AuctionHouseFrame", UIParent)
    AuctionHouseFrame:SetHeight(560)
    AuctionHouseFrame:Hide()

    CreateFrame = function(ftype, name, parent, template)
        local f = makeWidget(ftype, name, parent)
        f._template = template
        table.insert(Mock.frames, f)
        if name then
            _G[name] = f
        end
        return f
    end

    GameTooltip = {
        SetOwner = function(_, owner, anchor)
            Mock.tooltipLines = {}
            Mock.tooltipHyperlink = nil
            Mock.tooltipItemID = nil
            Mock.tooltipOwner = owner
            Mock.tooltipAnchor = anchor
        end,
        SetHyperlink = function(_, link) Mock.tooltipHyperlink = link end,
        SetItemByID = function(_, id) Mock.tooltipItemID = id end,
        SetText = function(_, text) table.insert(Mock.tooltipLines, text) end,
        AddLine = function(_, text) table.insert(Mock.tooltipLines, text) end,
        AddDoubleLine = function(_, left, right) table.insert(Mock.tooltipLines, tostring(left) .. " " .. tostring(right)) end,
        Show = function() Mock.tooltipShown = true end,
        Hide = function() Mock.tooltipShown = false end,
    }

    StaticPopup_Show = function(which, text1, text2, data)
        local rec = { which = which, text1 = text1, text2 = text2, data = data }
        table.insert(Mock.popupsShown, rec)
        return { data = data, which = which }
    end

    local function itemKeyLookup(itemKey)
        if type(itemKey) ~= "table" then return nil end
        local sig = tostring(itemKey.itemID or 0) .. ":" .. tostring(itemKey.itemSuffix or 0)
        if Mock.itemSearchResults[sig] then
            return Mock.itemSearchResults[sig], sig
        end
        return Mock.itemSearchResults[itemKey.itemID], itemKey.itemID
    end

    C_AuctionHouse = {
        IsThrottledMessageSystemReady = function()
            return Mock.ahThrottledReady
        end,
        SendBrowseQuery = function(query)
            table.insert(Mock.browseQueries, query)
        end,
        GetBrowseResults = function()
            return Mock.browseResults
        end,
        HasFullBrowseResults = function()
            return Mock.hasFullBrowse
        end,
        RequestMoreBrowseResults = function()
            Mock.moreBrowseRequests = Mock.moreBrowseRequests + 1
        end,
        SendSearchQuery = function(itemKey, sorts, separateOwnerItems)
            table.insert(Mock.searchQueries, { itemKey = itemKey, sorts = sorts, separateOwnerItems = separateOwnerItems })
        end,
        GetNumItemSearchResults = function(itemKey)
            local list = itemKeyLookup(itemKey)
            return list and #list or 0
        end,
        GetItemSearchResultInfo = function(itemKey, idx)
            local list = itemKeyLookup(itemKey)
            return list and list[idx] or nil
        end,
        HasFullItemSearchResults = function(itemKey)
            local _, k = itemKeyLookup(itemKey)
            if k ~= nil and Mock.hasFullItemSearch[k] ~= nil then
                return Mock.hasFullItemSearch[k]
            end
            return true
        end,
        RequestMoreItemSearchResults = function(itemKey)
            Mock.moreSearchRequests = Mock.moreSearchRequests + 1
            Mock.lastMoreSearchKey = itemKey
        end,
        MakeItemKey = function(itemID, itemLevel, itemSuffix, battlePetSpeciesID)
            return {
                itemID = itemID,
                itemLevel = itemLevel or 0,
                itemSuffix = itemSuffix or 0,
                battlePetSpeciesID = battlePetSpeciesID or 0,
            }
        end,
        GetItemKeyInfo = function(itemKey)
            if type(itemKey) ~= "table" then return nil end
            local sig = tostring(itemKey.itemID or 0) .. ":" .. tostring(itemKey.itemSuffix or 0)
            return Mock.itemKeyInfos[sig] or Mock.itemKeyInfos[itemKey.itemID]
        end,
        PlaceBid = function(auctionID, bidAmount)
            table.insert(Mock.placedBids, { auctionID = auctionID, amount = bidAmount })
        end,
    }

    -- Default ForeverLevelingBiS_API v8 mock
    Mock.flbGains = {
        [1001] = { gain = 2.0, score = 12.0 },     -- Helm: +2.0
        [1002] = { gain = 5.0, score = 25.0 },     -- Tiger Chest: +5.0
        [1003] = { gain = 10.0, score = 30.0 },    -- Greatsword: +10.0
        [1004] = { gain = nil, laterGain = 4.0, score = 20.0 }, -- Future Gauntlets (only with later=true)
        [1005] = { gain = 1.5, score = 10.0 },     -- Vendor Shield: +1.5
        [1006] = { gain = -1.2, score = 5.0 },     -- Downgrade Boots
        [1007] = { gain = 0.02, score = 8.0 },     -- Tiny gain below UPGRADE_GAIN (0.05)
        [1008] = { gain = 3.0, score = 3.0 },      -- Empty slot ring (score == gain -> 100%)
        [1009] = { loading = true },               -- Uncached item
    }

    Mock.flbSources = {
        [1005] = {
            { type = "drop", zone = "SM" },
            { type = "vendor", price = 25000 }, -- 2g 50s
            { type = "vendor", price = 30000 }, -- 3g
        },
        [1001] = {
            { type = "boe" },
        },
    }

    Mock.flbWishList = {
        { id = 1008, itemString = "item:1008::::::::40:::::" },
        { id = 1003, itemString = "item:1003::::::::40:::::" },
    }

    Mock.flbSpecLines = {
        { spec = "Arms", setup = "2H", label = "Arms (2H)" },
        { spec = "Protection", setup = "1H+Shield", label = "Protection (1H+Shield)" },
    }

    ForeverLevelingBiS_API = {
        version = 8,
        UPGRADE_GAIN = 0.05,
        GetSpec = function()
            return "Arms", "2H", Mock.playerClass
        end,
        GetSpecLines = function()
            return Mock.flbSpecLines
        end,
        GetGain = function(linkOrID, line, opts)
            table.insert(Mock.flbGetGainCalls, { linkOrID = linkOrID, line = line, opts = opts })
            local id = tonumber(linkOrID)
            if not id and type(linkOrID) == "string" then
                id = tonumber(string.match(linkOrID, "item:(%d+)"))
            end
            local rec = id and Mock.flbGains[id]
            if not rec then
                return nil, false
            end
            if rec.loading then
                return nil, true
            end
            local mult = (line == 2) and 0.5 or 1.0
            if opts and opts.later then
                if rec.laterGain ~= nil then
                    return rec.laterGain * mult, false
                end
                return nil, false
            end
            if rec.gain ~= nil then
                return rec.gain * mult, false
            end
            return nil, false
        end,
        ScoreItem = function(linkOrID, offHand, line)
            Mock.flbScoreItemCalls = Mock.flbScoreItemCalls + 1
            local id = tonumber(linkOrID)
            if not id and type(linkOrID) == "string" then
                id = tonumber(string.match(linkOrID, "item:(%d+)"))
            end
            local rec = id and Mock.flbGains[id]
            if not rec then return nil, false end
            if rec.loading then return nil, true end
            return rec.score, false
        end,
        GetSources = function(linkOrID)
            local id = tonumber(linkOrID)
            if not id and type(linkOrID) == "string" then
                id = tonumber(string.match(linkOrID, "item:(%d+)"))
            end
            return id and Mock.flbSources[id] or nil
        end,
        GetWishList = function()
            return Mock.flbWishList
        end,
        OnChanged = function(fn)
            table.insert(Mock.flbChangedListeners, fn)
        end,
        OnWishListChanged = function(fn)
            table.insert(Mock.flbWishListListeners, fn)
        end,
    }
end

local function fireEvent(event, ...)
    local listeners = Mock.eventListeners[event]
    if not listeners then
        return
    end
    -- Snapshot to avoid mutation issues
    local copy = {}
    for i = 1, #listeners do
        copy[i] = listeners[i]
    end
    for i = 1, #copy do
        local f = copy[i]
        if f._events[event] and f._scripts["OnEvent"] then
            f._scripts["OnEvent"](f, event, ...)
        end
    end
end

local function flushTimers()
    local pending = Mock.timers
    Mock.timers = {}
    for i = 1, #pending do
        if not pending[i].fired then
            pending[i].fired = true
            pending[i].fn()
        end
    end
end

local TOC_FILES = {
    "ForeverAuctionUpgrades/Core.lua",
    "ForeverAuctionUpgrades/SuffixCache.lua",
    "ForeverAuctionUpgrades/ItemIntel.lua",
    "ForeverAuctionUpgrades/Character.lua",
    "ForeverAuctionUpgrades/Evaluator.lua",
    "ForeverAuctionUpgrades/PurchaseFlow.lua",
    "ForeverAuctionUpgrades/Scanner.lua",
    "ForeverAuctionUpgrades/Session.lua",
    "ForeverAuctionUpgrades/Minimap.lua",
    "ForeverAuctionUpgrades/UI.lua",
}

local function loadAddon()
    local NS = {}
    for i = 1, #TOC_FILES do
        local path = TOC_FILES[i]
        local chunk, err = loadfile(path)
        if not chunk then
            error("Failed to load " .. path .. ": " .. tostring(err))
        end
        chunk("ForeverAuctionUpgrades", NS)
    end
    fireEvent("ADDON_LOADED", "ForeverAuctionUpgrades")
    fireEvent("PLAYER_LOGIN")
    return NS
end

-- ============================================================================
-- TEST SUITE
-- ============================================================================

-- A. Missing / unsupported FLB API
test("A1: Graceful behavior when ForeverLevelingBiS_API is missing", function()
    resetEnvironment()
    ForeverLevelingBiS_API = nil
    local NS = loadAddon()

    local flb, reason = NS.Char:GetFLB()
    assertEq(flb, nil, "GetFLB should return nil when missing")
    assertTrue(type(reason) == "string" and #reason > 0, "GetFLB should return reason string")

    local profile = NS.Char:GetPlayerProfile()
    assertEq(profile.classFile, "WARRIOR")
    assertEq(profile.level, 40)
    assertEq(profile.spec, nil)
    assertEq(#profile.specLines, 0)

    local results, anyLoading, stats = NS.Eval:EvaluateListings({
        { itemID = 1001, buyoutCopper = 10000 },
    }, {})
    assertEq(#results, 0)
    assertFalse(anyLoading)
    assertEq(stats.totalRaw, 1)

    local ok, err = NS.Scanner:StartWishListScan({}, nil, nil)
    assertFalse(ok)
    assertEq(err, "Forever Leveling BiS v6+ required")

    NS.UI:Show()
    assertTrue(NS.UI.banner:IsShown(), "Missing FLB banner must be shown")
    assertFalse(NS.UI.scanButton:IsEnabled(), "Scan button must be disabled without FLB")
    assertFalse(NS.UI.wishListButton:IsEnabled(), "Wish List button must be disabled without FLB")
end)

test("A2: Graceful behavior when ForeverLevelingBiS_API version < 4", function()
    resetEnvironment()
    ForeverLevelingBiS_API = { version = 3 }
    local NS = loadAddon()

    local flb, reason = NS.Char:GetFLB()
    assertEq(flb, nil)
    assertContains(reason, "v3", "Reason should mention unsupported version")
    assertContains(reason, "v4+", "Reason should mention minimum v4+")

    NS.UI:Show()
    assertTrue(NS.UI.banner:IsShown(), "Banner must be shown for FLB v3")
    local started = NS.UI:StartScan()
    assertFalse(started)
end)

test("A3: FLB v4 works for core eval while WishList requires v6+", function()
    resetEnvironment()
    ForeverLevelingBiS_API.version = 4
    ForeverLevelingBiS_API.GetWishList = nil
    ForeverLevelingBiS_API.GetSources = nil
    local NS = loadAddon()

    local flb = NS.Char:GetFLB()
    assertTrue(flb ~= nil)

    local results = NS.Eval:EvaluateListings({
        { itemID = 1001, buyoutCopper = 10000 },
    }, {})
    assertEq(#results, 1)
    assertFalse(results[1].isWishList)
    assertEq(results[1].vendorPrice, nil)

    local ok, err = NS.Scanner:StartWishListScan({}, nil, nil)
    assertFalse(ok)
    assertEq(err, "Forever Leveling BiS v6+ required")
end)

-- B. Core.lua: SavedVariables, options, callbacks, FLB hooks
test("B1: Core defensive SavedVariables init, GetOption/SetOption/ResetOptions, FLB callbacks", function()
    resetEnvironment()
    ForeverAuctionUpgradesDB = "corrupted"
    ForeverAuctionUpgradesCharDB = 12345
    local NS = loadAddon()

    assertEq(type(ForeverAuctionUpgradesDB), "table")
    assertEq(type(ForeverAuctionUpgradesCharDB), "table")
    assertEq(NS.GetOption("sortMode"), "PRICE")
    assertEq(NS.GetOption("maxGold"), 0)

    local optionChangedCount = 0
    NS.RegisterCallback("OPTION_CHANGED", function() optionChangedCount = optionChangedCount + 1 end)
    NS.SetOption("maxGold", 25)
    NS.SetOption("sortMode", "VALUE")
    assertEq(NS.GetOption("maxGold"), 25)
    assertEq(NS.GetOption("sortMode"), "VALUE")
    assertEq(optionChangedCount, 2)

    local resetFired = false
    NS.RegisterCallback("OPTIONS_RESET", function() resetFired = true end)
    NS.ResetOptions()
    assertTrue(resetFired)
    assertEq(NS.GetOption("maxGold"), 0)
    assertEq(NS.GetOption("sortMode"), "PRICE")

    local flbChanged = false
    local wlChanged = false
    NS.RegisterCallback("FLB_CHANGED", function() flbChanged = true end)
    NS.RegisterCallback("WISHLIST_CHANGED", function() wlChanged = true end)
    for i = 1, #Mock.flbChangedListeners do Mock.flbChangedListeners[i]() end
    for i = 1, #Mock.flbWishListListeners do Mock.flbWishListListeners[i]() end
    assertTrue(flbChanged, "FLB.OnChanged should fire FLB_CHANGED")
    assertTrue(wlChanged, "FLB.OnWishListChanged should fire WISHLIST_CHANGED")
end)

-- C. Character.lua: all 9 classes + slot filters
test("C1: Character.lua armor filters for all 9 WoW Classic/Forever classes", function()
    resetEnvironment()
    local NS = loadAddon()

    local function armorSubSet(classFile)
        local filters = NS.Char:GetBrowseClassFilters(classFile, false, true)
        local set = {}
        for i = 1, #filters do
            assertEq(filters[i].classID, 4, classFile .. " armor filter should have classID=4")
            set[filters[i].subClassID] = true
        end
        return set
    end

    local expected = {
        WARRIOR = { [0]=true, [1]=true, [2]=true, [3]=true, [4]=true, [6]=true },
        PALADIN = { [0]=true, [1]=true, [2]=true, [3]=true, [4]=true, [6]=true, [7]=true },
        HUNTER  = { [0]=true, [1]=true, [2]=true, [3]=true },
        SHAMAN  = { [0]=true, [1]=true, [2]=true, [3]=true, [6]=true, [9]=true },
        ROGUE   = { [0]=true, [1]=true, [2]=true },
        DRUID   = { [0]=true, [1]=true, [2]=true, [8]=true },
        MAGE    = { [0]=true, [1]=true },
        PRIEST  = { [0]=true, [1]=true },
        WARLOCK = { [0]=true, [1]=true },
    }

    for classFile, want in pairs(expected) do
        local got = armorSubSet(classFile)
        for sub, _ in pairs(want) do
            assertTrue(got[sub], classFile .. " missing armor subclass " .. tostring(sub))
        end
        for sub, _ in pairs(got) do
            assertTrue(want[sub], classFile .. " has unexpected armor subclass " .. tostring(sub))
        end
    end

    -- Weapons toggle
    local wOnly = NS.Char:GetBrowseClassFilters("MAGE", true, false)
    assertEq(#wOnly, 4, "Mage should have 4 weapon subclasses (Dagger, Sword1H, Staff, Wand)")
    for i = 1, #wOnly do
        assertEq(wOnly[i].classID, 2)
    end
end)

test("C2: Character.lua slot filter options, matching, and labels", function()
    resetEnvironment()
    local NS = loadAddon()

    local opts = NS.Char:GetSlotFilterOptions()
    assertEq(opts[1].key, "ALL")
    assertTrue(#opts >= 15)

    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_HEAD", "ALL"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_HEAD", "HEAD"))
    assertFalse(NS.Char:MatchesSlotFilter("INVTYPE_HEAD", "CHEST"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_ROBE", "CHEST"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_CLOAK", "BACK"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_HAND", "HANDS"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_2HWEAPON", "TWOHAND"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_2HWEAPON", "WEAPON"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_SHIELD", "OFFHAND"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_HOLDABLE", "OFFHAND"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_RANGED", "RANGED"))
    assertTrue(NS.Char:MatchesSlotFilter("INVTYPE_RELIC", "RANGED"))
    assertFalse(NS.Char:MatchesSlotFilter("", "HEAD"))

    assertEq(NS.Char:GetSlotLabel("INVTYPE_CLOAK"), "Back")
    assertEq(NS.Char:GetSlotLabel("INVTYPE_ROBE"), "Chest")
    assertEq(NS.Char:GetSlotLabel("INVTYPE_2HWEAPON"), "Two-Hand")
end)

-- D. Evaluator.lua
test("D1: Evaluator sorting (PRICE, VALUE, GAIN) & UPGRADE_GAIN threshold", function()
    resetEnvironment()
    local NS = loadAddon()

    local raw = {
        -- 1001: gain=2.0, price=10000 (1g) -> costPerGain = 5000
        { itemID = 1001, buyoutCopper = 10000, auctionID = 1, isEstimate = false },
        -- 1002: gain=5.0, price=40000 (4g) -> costPerGain = 8000
        { itemID = 1002, buyoutCopper = 40000, auctionID = 2, isEstimate = false },
        -- 1003: gain=10.0, price=30000 (3g) -> costPerGain = 3000 (best value & biggest gain)
        { itemID = 1003, buyoutCopper = 30000, auctionID = 3, isEstimate = false },
        -- 1006: gain=-1.2 (downgrade, excluded)
        { itemID = 1006, buyoutCopper = 5000, auctionID = 4, isEstimate = false },
        -- 1007: gain=0.02 (below UPGRADE_GAIN 0.05, excluded)
        { itemID = 1007, buyoutCopper = 5000, auctionID = 5, isEstimate = false },
    }

    -- PRICE sort
    local byPrice, anyLoad, stats = NS.Eval:EvaluateListings(raw, { sortMode = "PRICE" })
    assertFalse(anyLoad)
    assertEq(stats.totalRaw, 5)
    assertEq(stats.evaluated, 5)
    assertEq(stats.upgradesFound, 3)
    assertEq(byPrice[1].itemID, 1001, "PRICE #1 should be 1001 (1g)")
    assertEq(byPrice[2].itemID, 1003, "PRICE #2 should be 1003 (3g)")
    assertEq(byPrice[3].itemID, 1002, "PRICE #3 should be 1002 (4g)")

    -- VALUE sort (costPerGain ASC)
    local byValue = NS.Eval:EvaluateListings(raw, { sortMode = "VALUE" })
    assertEq(byValue[1].itemID, 1003, "VALUE #1 should be 1003 (3000 c/pt)")
    assertEq(byValue[2].itemID, 1001, "VALUE #2 should be 1001 (5000 c/pt)")
    assertEq(byValue[3].itemID, 1002, "VALUE #3 should be 1002 (8000 c/pt)")

    -- GAIN sort (gain DESC)
    local byGain = NS.Eval:EvaluateListings(raw, { sortMode = "GAIN" })
    assertEq(byGain[1].itemID, 1003, "GAIN #1 should be 1003 (+10)")
    assertEq(byGain[2].itemID, 1002, "GAIN #2 should be 1002 (+5)")
    assertEq(byGain[3].itemID, 1001, "GAIN #3 should be 1001 (+2)")

    -- Lower minGain override includes 1007
    local withTiny = NS.Eval:EvaluateListings(raw, { minGain = 0.01 })
    assertEq(#withTiny, 4)

    -- Respects FLB.UPGRADE_GAIN when opts.minGain omitted and user left default
    ForeverLevelingBiS_API.UPGRADE_GAIN = 3.0
    local highThresh = NS.Eval:EvaluateListings(raw, {})
    assertEq(#highThresh, 2, "Should respect FLB.UPGRADE_GAIN=3.0 (only 1002 and 1003)")
end)

test("D2: Evaluator look-ahead (later=true), async loading, dedupe, vendor warning, wish list, and NO carried arg", function()
    resetEnvironment()
    local NS = loadAddon()

    local raw = {
        { itemID = 1004, buyoutCopper = 50000, auctionID = 10, isEstimate = false }, -- later=true only
        { itemID = 1009, buyoutCopper = 20000, auctionID = 11, isEstimate = false }, -- loading=true
        { itemID = 1005, buyoutCopper = 60000, auctionID = 12, isEstimate = false }, -- vendor sells for 25000
        { itemID = 1008, buyoutCopper = 90000, auctionID = 13, isEstimate = false }, -- wish list + empty slot
        -- Duplicates of 1001: expensive, cheap estimate, cheap exact
        { itemID = 1001, buyoutCopper = 30000, auctionID = 14, isEstimate = false },
        { itemID = 1001, buyoutCopper = 15000, auctionID = nil, isEstimate = true },
        { itemID = 1001, buyoutCopper = 15000, auctionID = 15, isEstimate = false },
    }

    -- Without look-ahead
    local resNoLater, anyLoading1, stats1 = NS.Eval:EvaluateListings(raw, { includeLater = false, dedupeByItem = true })
    assertTrue(anyLoading1, "Should report anyLoading for item 1009")
    assertEq(stats1.pendingLoad, 1)
    assertEq(Mock.requestedItemLoads[1], 1009, "Should call C_Item.RequestLoadItemDataByID(1009)")

    local found1004 = false
    for i = 1, #resNoLater do
        if resNoLater[i].itemID == 1004 then found1004 = true end
    end
    assertFalse(found1004, "1004 must be excluded when includeLater=false")

    -- With look-ahead
    local resLater = NS.Eval:EvaluateListings(raw, { includeLater = true, dedupeByItem = true })
    assertEq(#resLater, 4, "Should have 4 deduped upgrades (1001, 1004, 1005, 1008)")

    local byID = {}
    for i = 1, #resLater do byID[resLater[i].itemID] = resLater[i] end

    assertTrue(byID[1004] ~= nil and byID[1004].isLater == true, "1004 should be marked isLater=true")
    assertEq(byID[1005].vendorPrice, 25000, "1005 should carry cheapest vendor price 25000")
    assertTrue(byID[1008].isWishList == true, "1008 should be starred as Wish List")
    assertEq(byID[1008].pctGain, 100, "Empty slot (score==gain) should yield pctGain=100")
    assertFalse(byID[1001].isWishList, "1001 is not wishlisted")
    assertEq(byID[1001].buyoutCopper, 15000, "Dedupe should keep cheapest 1001")
    assertEq(byID[1001].auctionID, 15, "Dedupe should prefer exact listing over estimate on equal price")
    assertFalse(byID[1001].isEstimate)

    -- Without dedupe: all 3 listings of 1001 kept
    local resNoDedupe = NS.Eval:EvaluateListings(raw, { includeLater = true, dedupeByItem = false })
    assertEq(#resNoDedupe, 6)

    -- CRITICAL: verify `carried` is NEVER passed to FLB.GetGain
    assertTrue(#Mock.flbGetGainCalls > 0)
    for i = 1, #Mock.flbGetGainCalls do
        local call = Mock.flbGetGainCalls[i]
        if call.opts ~= nil then
            assertEq(call.opts.carried, nil, "FLB.GetGain must NEVER receive carried option for auctions!")
        end
    end
end)

test("D3: Evaluator FormatCopper & FormatCostPerGain", function()
    resetEnvironment()
    local NS = loadAddon()

    assertEq(NS.Eval:FormatCopper(123456), "12g 34s 56c")
    assertEq(NS.Eval:FormatCopper(50000), "5g")
    assertEq(NS.Eval:FormatCopper(250), "2s 50c")
    assertEq(NS.Eval:FormatCopper(42), "42c")
    assertEq(NS.Eval:FormatCopper(nil), "--")

    assertEq(NS.Eval:FormatCostPerGain(1250000), "125g")
    assertEq(NS.Eval:FormatCostPerGain(155000), "15.5g")
    assertEq(NS.Eval:FormatCostPerGain(25000), "2.50g")
    assertEq(NS.Eval:FormatCostPerGain(500), "5.0s")
    assertEq(NS.Eval:FormatCostPerGain(45), "45c")
    assertEq(NS.Eval:FormatCostPerGain(0), "--")

    GetCoinTextureString = function(c) return "COIN(" .. tostring(c) .. ")" end
    assertEq(NS.Eval:FormatCopper(10000), "COIN(10000)")
end)

-- E. Scanner.lua
test("E1: Scanner Stage 1 browse + pagination + throttle wait + Stage 2 suffix vs fast-path + budget pruning", function()
    resetEnvironment()
    local NS = loadAddon()

    Mock.ahThrottledReady = false
    local progressCalls = {}
    local completedListings, wasAborted

    local started, err = NS.Scanner:StartBrowseScan({
        minLevel = 30,
        maxLevel = 40,
        maxBudgetCopper = 50000, -- 5g cap
        usableOnly = true,
        minQuality = 2,
        includeWeapons = true,
        includeArmor = true,
        exactBuyoutsOnly = false,
    }, function(status, cur, tot)
        table.insert(progressCalls, { status = status, cur = cur, tot = tot })
    end, function(listings, aborted)
        completedListings = listings
        wasAborted = aborted
    end)

    assertTrue(started, "StartBrowseScan should succeed: " .. tostring(err))
    assertTrue(NS.Scanner:IsScanning())
    assertEq(#Mock.browseQueries, 0, "Should wait for throttle before SendBrowseQuery")

    -- Release throttle
    Mock.ahThrottledReady = true
    fireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    assertEq(#Mock.browseQueries, 1, "SendBrowseQuery should fire once throttle ready")
    assertEq(Mock.browseQueries[1].minLevel, 30)
    assertEq(Mock.browseQueries[1].maxLevel, 40)
    assertTrue(#Mock.browseQueries[1].itemClassFilters > 0)

    -- Page 1 of browse results (hasFull = false, all items within budget so Page 2 is fetched)
    Mock.browseResults = {
        -- Non-suffix within budget -> fast path estimate!
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 20000, totalQuantity = 2 },
    }
    Mock.hasFullBrowse = false
    Mock.ahThrottledReady = false -- force throttle wait before RequestMoreBrowseResults
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(Mock.moreBrowseRequests, 0, "Should wait for throttle before RequestMoreBrowseResults")

    Mock.ahThrottledReady = true
    fireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    assertEq(Mock.moreBrowseRequests, 1, "Should request page 2 of browse results")

    -- Page 2 via AUCTION_HOUSE_BROWSE_RESULTS_ADDED: random suffix within budget + over-budget item pruned!
    local suffixKey = { itemID = 1002, itemLevel = 44, itemSuffix = 123 }
    Mock.hasFullBrowse = true
    Mock.itemSearchResults["1002:123"] = {
        { itemKey = suffixKey, itemLink = Mock.items[1002].link, buyoutAmount = 40000, bidAmount = 35000, auctionID = 9001, quantity = 1 },
        { itemKey = suffixKey, itemLink = Mock.items[1002].link, buyoutAmount = 80000, bidAmount = 70000, auctionID = 9002, quantity = 1 }, -- over budget, pruned in Stage 2
    }
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", {
        { itemKey = suffixKey, minPrice = 40000, totalQuantity = 2 },
        { itemKey = { itemID = 1003, itemLevel = 45, itemSuffix = 0 }, minPrice = 90000, totalQuantity = 1 },
    })

    -- Stage 2 should have sent search query ONLY for suffixKey (NOT for 1001!)
    assertEq(#Mock.searchQueries, 1, "Only random-suffix item should trigger Stage 2 SendSearchQuery")
    assertEq(Mock.searchQueries[1].itemKey.itemID, 1002)
    assertEq(Mock.searchQueries[1].itemKey.itemSuffix, 123)

    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", suffixKey)

    assertFalse(NS.Scanner:IsScanning(), "Scan should finish cleanly")
    assertFalse(wasAborted)
    assertEq(#completedListings, 2, "Should emit 1 fast-path estimate (1001) + 1 exact within-budget detail (1002)")

    local fastPath, detail
    for i = 1, #completedListings do
        if completedListings[i].itemID == 1001 then fastPath = completedListings[i] end
        if completedListings[i].itemID == 1002 then detail = completedListings[i] end
    end
    assertTrue(fastPath ~= nil and fastPath.isEstimate == true and fastPath.buyoutCopper == 20000 and fastPath.auctionID == nil)
    assertTrue(detail ~= nil and detail.isEstimate == false and detail.buyoutCopper == 40000 and detail.auctionID == 9001)
end)

test("E2: Scanner StartWishListScan + FetchItemDetails + Cancel + AUCTION_HOUSE_CLOSED", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Duplicate ID in wish list to verify deduplication
    Mock.flbWishList = {
        { id = 1008 },
        { id = 1008 },
        { id = 1003 },
    }
    Mock.itemSearchResults[1008] = {
        { itemKey = { itemID = 1008, itemSuffix = 0 }, itemLink = Mock.items[1008].link, buyoutAmount = 50000, auctionID = 501, quantity = 1 },
    }
    Mock.itemSearchResults[1003] = {
        { itemKey = { itemID = 1003, itemSuffix = 0 }, itemLink = Mock.items[1003].link, buyoutAmount = 30000, auctionID = 502, quantity = 1 },
    }

    local wlListings, wlAborted
    local ok = NS.Scanner:StartWishListScan({}, nil, function(l, a) wlListings = l; wlAborted = a end)
    assertTrue(ok)
    assertEq(#Mock.searchQueries, 1)
    assertEq(Mock.searchQueries[1].itemKey.itemID, 1008)

    -- While full scan active, FetchItemDetails must reject
    local fetchOk, fetchErr = NS.Scanner:FetchItemDetails({ itemID = 1001 }, function() end)
    assertFalse(fetchOk)
    assertContains(fetchErr, "already in progress")

    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 1008, itemSuffix = 0 })
    assertEq(#Mock.searchQueries, 2)
    assertEq(Mock.searchQueries[2].itemKey.itemID, 1003)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 1003, itemSuffix = 0 })

    assertFalse(NS.Scanner:IsScanning())
    assertFalse(wlAborted)
    assertEq(#wlListings, 2, "Wish list scan should dedupe IDs and return 2 listings")

    -- Empty wish list returns clear error
    Mock.flbWishList = {}
    local emptyOk, emptyErr = NS.Scanner:StartWishListScan({}, nil, nil)
    assertFalse(emptyOk)
    assertEq(emptyErr, "Your wish list is empty")

    -- FetchItemDetails returns buyout-sorted results
    Mock.itemSearchResults[1001] = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemLink = Mock.items[1001].link, buyoutAmount = 45000, auctionID = 702, quantity = 1 },
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemLink = Mock.items[1001].link, buyoutAmount = 12000, auctionID = 701, quantity = 1 },
    }
    local singleRes, singleAborted
    local sOk = NS.Scanner:FetchItemDetails({ itemID = 1001, itemSuffix = 0 }, function(res, ab) singleRes = res; singleAborted = ab end)
    assertTrue(sOk)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 1001, itemSuffix = 0 })
    assertFalse(singleAborted)
    assertEq(#singleRes, 2)
    assertEq(singleRes[1].buyoutCopper, 12000, "FetchItemDetails should sort cheapest buyout first")
    assertEq(singleRes[1].auctionID, 701)

    -- Cancel() aborts active scan cleanly
    local cancelAborted = false
    NS.Scanner:StartBrowseScan({}, nil, function(_, ab) cancelAborted = ab end)
    assertTrue(NS.Scanner:IsScanning())
    NS.Scanner:Cancel()
    assertFalse(NS.Scanner:IsScanning())
    assertTrue(cancelAborted, "Cancel() must fire onComplete(..., true)")

    -- AUCTION_HOUSE_CLOSED cancels active scan cleanly
    local closedAborted = false
    NS.Scanner:StartBrowseScan({}, nil, function(_, ab) closedAborted = ab end)
    assertTrue(NS.Scanner:IsScanning())
    fireEvent("AUCTION_HOUSE_CLOSED")
    assertFalse(NS.Scanner:IsScanning(), "AUCTION_HOUSE_CLOSED must cancel active scan")
    assertTrue(closedAborted)
end)

-- F. UI.lua
test("F1: UI lifecycle (Init, Show, Hide, Toggle), docking, slash /fau dispatch, row pooling & badges", function()
    resetEnvironment()
    local NS = loadAddon()

    assertTrue(NS.UI.initialized, "UI:Init() should run via NS.OnReady")
    assertFalse(NS.UI.panel:IsShown(), "Panel starts hidden")
    assertFalse(NS.UI.banner:IsShown(), "Banner hidden when FLB v8 is available")

    -- Slash command /fau toggles open (AH closed -> centered, scan disabled)
    assertEq(SLASH_FOREVERAUCTIONUPGRADES1, "/fau")
    assertEq(SLASH_FOREVERAUCTIONUPGRADES2, "/foreverah")
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("toggle")
    assertTrue(NS.UI.panel:IsShown())
    assertFalse(NS.UI.isDocked)
    assertFalse(NS.UI.scanButton:IsEnabled())
    assertContains(NS.UI.statusMessage, "Open the Auction House to scan")

    -- /fau hides again
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("")
    assertFalse(NS.UI.panel:IsShown())

    -- AUCTION_HOUSE_SHOW docks & auto-shows (panelOpen=true)
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertTrue(NS.UI.panel:IsShown())
    assertTrue(NS.UI.isDocked)
    assertTrue(NS.UI.scanButton:IsEnabled())
    assertTrue(NS.UI.wishListButton:IsEnabled())

    -- Verify row pooling, badges (* and !), look-ahead color, estimate ~
    NS.SetOption("lookAheadLevels", 5)
    NS.UI.rawListings = {
        { itemKey = { itemID = 1005, itemSuffix = 0 }, itemID = 1005, buyoutCopper = 60000, auctionID = 801, isEstimate = false },
        { itemKey = { itemID = 1008, itemSuffix = 0 }, itemID = 1008, buyoutCopper = 90000, auctionID = 802, isEstimate = false },
        { itemKey = { itemID = 1004, itemSuffix = 0 }, itemID = 1004, buyoutCopper = 50000, auctionID = nil, isEstimate = true },
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 3)
    assertEq(#NS.UI.rowPool, 3)
    assertEq(NS.UI.activeRowCount, 3)

    -- Check row rendering (sorted by PRICE: 1004 5g, 1005 6g, 1008 9g)
    assertContains(NS.UI.rowPool[1].gainText:GetText(), "|cff33ccff", "Look-ahead gain should be cyan")
    assertContains(NS.UI.rowPool[1].buyoutText:GetText(), "~", "Estimated buyout should have ~ prefix")
    assertContains(NS.UI.rowPool[2].badgeText:GetText(), "!", "Vendor-cheaper item should show ! badge")
    assertContains(NS.UI.rowPool[3].badgeText:GetText(), "*", "Wish list item should show * badge")

    -- Tooltip check
    NS.UI:ShowRowTooltip(NS.UI.rowPool[2])
    local joinedTT = table.concat(Mock.tooltipLines, "\n")
    assertContains(joinedTT, "Vendor sells cheaper")

    -- Re-render with fewer rows reuses pool without creating extra frames
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 803, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.rowPool, 3, "Row pool should reuse existing frames without leaking")
    assertTrue(NS.UI.rowPool[1]:IsShown())
    assertFalse(NS.UI.rowPool[2]:IsShown())
    assertFalse(NS.UI.rowPool[3]:IsShown())

    -- Debounced GET_ITEM_INFO_RECEIVED refresh
    NS.UI.rawListings = {
        { itemKey = { itemID = 1009, itemSuffix = 0 }, itemID = 1009, buyoutCopper = 10000, auctionID = 804, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertTrue(NS.UI.anyLoading)
    Mock.timers = {}
    fireEvent("GET_ITEM_INFO_RECEIVED", 1009, true)
    fireEvent("GET_ITEM_INFO_RECEIVED", 1009, true) -- debounced!
    assertEq(#Mock.timers, 1, "GET_ITEM_INFO_RECEIVED should debounce to a single C_Timer.After")
    assertEq(Mock.timers[1].delay, 0.25)

    -- Now make item 1009 loaded and fire timer
    Mock.items[1009] = { name = "Loaded Belt", link = "|cff1eff00|Hitem:1009::::::::40:::::|h[Loaded Belt]|h|r", quality = 2, ilvl = 40, reqLevel = 38, equipLoc = "INVTYPE_WAIST", icon = 132510 }
    Mock.flbGains[1009] = { gain = 2.5, score = 15.0 }
    flushTimers()
    assertFalse(NS.UI.anyLoading)
    assertEq(#NS.UI.results, 1)
    assertEq(NS.UI.results[1].name, "Loaded Belt")

    -- /fau reset & /fau debug & /fau help
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("reset")
    assertEq(NS.GetOption("lookAheadLevels"), 0)
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("debug")
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("help")

    -- AUCTION_HOUSE_CLOSED hides panel
    AuctionHouseFrame:Hide()
    fireEvent("AUCTION_HOUSE_CLOSED")
    assertFalse(NS.UI.panel:IsShown())
end)

test("F2: Safe purchasing — C_AuctionHouse.PlaceBid ONLY fires from confirmation popup OnAccept", function()
    resetEnvironment()
    local NS = loadAddon()

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    -- Populate an estimated row and an exact row
    local estKey = { itemID = 1001, itemSuffix = 0 }
    NS.UI.rawListings = {
        { itemKey = estKey, itemID = 1001, buyoutCopper = 20000, auctionID = nil, isEstimate = true },
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 1)

    -- Selecting estimated row fetches exact details, NEVER calls PlaceBid
    Mock.itemSearchResults[1001] = {
        { itemKey = estKey, itemLink = Mock.items[1001].link, buyoutAmount = 19500, auctionID = 4242, quantity = 1 },
    }
    NS.UI:SelectRow(NS.UI.results[1])
    assertEq(#Mock.placedBids, 0, "Selecting a row must NEVER call PlaceBid")
    assertEq(#Mock.popupsShown, 0)

    -- Deliver exact details
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", estKey)
    assertTrue(NS.UI.selectedRow ~= nil)
    assertEq(NS.UI.selectedRow.auctionID, 4242)
    assertEq(NS.UI.selectedRow.buyoutCopper, 19500)
    assertFalse(NS.UI.selectedRow.isEstimate)
    assertEq(#Mock.placedBids, 0, "Resolving details must NEVER call PlaceBid")

    -- Clicking Buy opens confirmation popup, STILL does NOT call PlaceBid
    local shown = NS.UI:RequestBuy(NS.UI.selectedRow)
    assertTrue(shown)
    assertEq(#Mock.popupsShown, 1)
    assertEq(Mock.popupsShown[1].which, "FOREVER_AUCTION_UPGRADES_CONFIRM_BUY")
    assertEq(#Mock.placedBids, 0, "RequestBuy must NOT call PlaceBid before user accepts popup")

    -- Invoking OnAccept when AH is open executes PlaceBid once with exact auctionID & buyoutCopper
    local popupDef = StaticPopupDialogs["FOREVER_AUCTION_UPGRADES_CONFIRM_BUY"]
    assertTrue(popupDef ~= nil and type(popupDef.OnAccept) == "function")
    popupDef.OnAccept({}, Mock.popupsShown[1].data)
    assertEq(#Mock.placedBids, 1, "Popup OnAccept should invoke C_AuctionHouse.PlaceBid")
    assertEq(Mock.placedBids[1].auctionID, 4242)
    assertEq(Mock.placedBids[1].amount, 19500)

    -- If AH closes before Accept, PlaceBid must NOT fire
    AuctionHouseFrame:Hide()
    fireEvent("AUCTION_HOUSE_CLOSED")
    popupDef.OnAccept({}, Mock.popupsShown[1].data)
    assertEq(#Mock.placedBids, 1, "Popup OnAccept must not call PlaceBid when AH is closed")
end)

test("E3: Scanner exactBuyoutsOnly, Stage 2 pagination, browse failure, dropped-message retry, stall timeout", function()
    resetEnvironment()
    local NS = loadAddon()

    -- 1) exactBuyoutsOnly forces Stage 2 even when itemSuffix == 0, AND test Stage 2 pagination!
    local exactKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }
    Mock.browseResults = {
        { itemKey = exactKey, minPrice = 15000, totalQuantity = 2 },
    }
    Mock.hasFullBrowse = true
    Mock.itemSearchResults["1001:0"] = {
        { itemKey = exactKey, itemLink = Mock.items[1001].link, buyoutAmount = 15000, auctionID = 601, quantity = 1 },
    }
    Mock.hasFullItemSearch["1001:0"] = false

    local gotListings, gotAborted
    local ok = NS.Scanner:StartBrowseScan({ exactBuyoutsOnly = true, dedupeByItem = false }, nil, function(l, a)
        gotListings = l
        gotAborted = a
    end)
    assertTrue(ok)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(#Mock.searchQueries, 1, "exactBuyoutsOnly must queue non-suffix items for Stage 2")

    -- Page 1 of detail search (hasFull = false -> RequestMoreItemSearchResults)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", exactKey)
    assertEq(Mock.moreSearchRequests, 1, "Stage 2 should request more pages when HasFullItemSearchResults is false")

    -- Page 2 arrives with additional result appended
    table.insert(Mock.itemSearchResults["1001:0"], {
        itemKey = exactKey, itemLink = Mock.items[1001].link, buyoutAmount = 18000, auctionID = 602, quantity = 1,
    })
    Mock.hasFullItemSearch["1001:0"] = true
    fireEvent("ITEM_SEARCH_RESULTS_ADDED", exactKey)

    assertFalse(NS.Scanner:IsScanning())
    assertFalse(gotAborted)
    assertEq(#gotListings, 2, "Stage 2 pagination should collect both pages without duplicates")
    assertFalse(gotListings[1].isEstimate)
    assertFalse(gotListings[2].isEstimate)

    -- 2) AUCTION_HOUSE_BROWSE_FAILURE aborts cleanly
    local failAborted = false
    NS.Scanner:StartBrowseScan({}, nil, function(_, a) failAborted = a end)
    fireEvent("AUCTION_HOUSE_BROWSE_FAILURE")
    assertFalse(NS.Scanner:IsScanning())
    assertTrue(failAborted)

    -- 3) AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED retries SendBrowseQuery
    local beforeQueries = #Mock.browseQueries
    NS.Scanner:StartBrowseScan({}, nil, function() end)
    assertEq(#Mock.browseQueries, beforeQueries + 1)
    fireEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    assertEq(#Mock.browseQueries, beforeQueries + 2, "Dropped message should retry SendBrowseQuery")

    -- 4) Response timeout guard prevents wedged state if server never replies
    local timedOutAborted = false
    NS.Scanner:Cancel()
    Mock.timers = {}
    NS.Scanner:StartBrowseScan({}, nil, function(_, a) timedOutAborted = a end)
    assertTrue(NS.Scanner:IsScanning())
    flushTimers()
    assertFalse(NS.Scanner:IsScanning(), "Stall timeout must unwind IDLE state")
    assertTrue(timedOutAborted)
end)

test("F3: UI filter cycling (specLine, lookAhead, quality, slot, sort), live FLB_CHANGED/WISHLIST_CHANGED, /fau scan & wishlist, panelOpen=false", function()
    resetEnvironment()
    local NS = loadAddon()

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 91, isEstimate = false },
        { itemKey = { itemID = 1003, itemSuffix = 0 }, itemID = 1003, buyoutCopper = 30000, auctionID = 92, isEstimate = false },
        { itemKey = { itemID = 1004, itemSuffix = 0 }, itemID = 1004, buyoutCopper = 20000, auctionID = 93, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 2, "1004 hidden when lookAhead=0")

    -- Switch spec line -> line 2 halves gain in mock
    NS.UI:SelectFilterValue("specLine", 2)
    assertEq(NS.GetOption("specLine"), 2)
    assertEq(NS.UI.results[1].gain, 1.0, "Off-spec line 2 should pass line=2 to FLB.GetGain")

    -- Switch back to line 1
    NS.UI:SelectFilterValue("specLine", 1)
    assertEq(NS.GetOption("specLine"), 1)
    assertEq(NS.UI.results[1].gain, 2.0)

    -- Switch lookAhead -> +3 enables includeLater -> 1004 appears
    NS.UI:SelectFilterValue("lookAheadLevels", 3)
    assertEq(NS.GetOption("lookAheadLevels"), 3)
    assertEq(#NS.UI.results, 3)

    -- Switch minQuality -> Rare+ (3) excludes Uncommon 1001
    NS.UI:SelectFilterValue("minQuality", 3)
    assertEq(NS.GetOption("minQuality"), 3)
    assertEq(#NS.UI.results, 2)

    -- Sort mode VALUE vs GAIN
    NS.UI:SetSortMode("GAIN")
    assertEq(NS.UI.results[1].itemID, 1003)

    -- Live FLB_CHANGED re-evaluates without rescanning AH
    local beforeBrowse = #Mock.browseQueries
    Mock.flbGains[1003].gain = 1.0
    for i = 1, #Mock.flbChangedListeners do Mock.flbChangedListeners[i]() end
    assertEq(#Mock.browseQueries, beforeBrowse, "FLB_CHANGED must NOT rescan AH")
    assertEq(NS.UI.results[1].itemID, 1004, "1004 (+4) should now outrank 1003 (+1) under GAIN sort")

    -- Live WISHLIST_CHANGED updates star badges without rescanning AH
    Mock.flbWishList = { { id = 1004 } }
    for i = 1, #Mock.flbWishListListeners do Mock.flbWishListListeners[i]() end
    assertTrue(NS.UI.results[1].isWishList, "1004 should now be starred after WISHLIST_CHANGED")

    -- /fau scan triggers browse scan when AH is open
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("scan")
    assertTrue(NS.Scanner:IsScanning())
    NS.Scanner:Cancel()

    -- /fau wishlist triggers wish list scan when AH is open
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("wishlist")
    assertTrue(NS.Scanner:IsScanning())
    NS.Scanner:Cancel()

    -- panelOpen=false prevents auto-show on AUCTION_HOUSE_SHOW
    NS.SetOption("panelOpen", false)
    AuctionHouseFrame:Hide()
    fireEvent("AUCTION_HOUSE_CLOSED")
    assertFalse(NS.UI.panel:IsShown())
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertFalse(NS.UI.panel:IsShown(), "Panel must stay hidden on AUCTION_HOUSE_SHOW when panelOpen=false")
end)

-- G. Performance Optimizations & Dropdown List UI Tests
test("G1: Server-side slot filtering (inventoryType) in Character & Scanner", function()
    resetEnvironment()
    local NS = loadAddon()

    -- HEAD for Warrior: Cloth(1), Leather(2), Mail(3), Plate(4) with IndexHeadType(1); no Generic/Shield/Weapons
    local headF = NS.Char:GetBrowseClassFilters("WARRIOR", true, true, "HEAD")
    assertEq(#headF, 4, "Warrior HEAD should emit 4 wearable armor subclasses")
    for i = 1, #headF do
        assertEq(headF[i].classID, 4)
        assertEq(headF[i].inventoryType, 1)
        assertTrue(headF[i].subClassID >= 1 and headF[i].subClassID <= 4)
    end

    -- BACK: ONLY Cloth(1) + IndexCloakType(16)
    local backF = NS.Char:GetBrowseClassFilters("WARRIOR", true, true, "BACK")
    assertEq(#backF, 1)
    assertEq(backF[1].classID, 4)
    assertEq(backF[1].subClassID, 1)
    assertEq(backF[1].inventoryType, 16)

    -- FINGER (and alias RING): ONLY Generic(0) + IndexFingerType(11)
    local ringF = NS.Char:GetBrowseClassFilters("MAGE", true, true, "RING")
    assertEq(#ringF, 1)
    assertEq(ringF[1].classID, 4)
    assertEq(ringF[1].subClassID, 0)
    assertEq(ringF[1].inventoryType, 11)

    -- CHEST for Mage: Cloth(1) with BOTH IndexChestType(5) and IndexRobeType(20)
    local chestF = NS.Char:GetBrowseClassFilters("MAGE", true, true, "CHEST")
    assertEq(#chestF, 2)
    assertEq(chestF[1].inventoryType, 5)
    assertEq(chestF[2].inventoryType, 20)

    -- TWOHAND for Mage: only Staff(10) with Index2HweaponType(17)
    local twohF = NS.Char:GetBrowseClassFilters("MAGE", true, true, "TWOHAND")
    assertEq(#twohF, 1)
    assertEq(twohF[1].classID, 2)
    assertEq(twohF[1].subClassID, 10)
    assertEq(twohF[1].inventoryType, 17)

    -- OFFHAND for Warrior: Shield(6, invType=14) + Holdable(0, invType=23) + 1H weapons (invType=13 & 22)
    local offF = NS.Char:GetBrowseClassFilters("WARRIOR", true, true, "OFFHAND")
    local hasShield, hasHoldable = false, false
    for i = 1, #offF do
        if offF[i].classID == 4 and offF[i].subClassID == 6 and offF[i].inventoryType == 14 then hasShield = true end
        if offF[i].classID == 4 and offF[i].subClassID == 0 and offF[i].inventoryType == 23 then hasHoldable = true end
    end
    assertTrue(hasShield, "Warrior OFFHAND must include Shield (invType=14)")
    assertTrue(hasHoldable, "Warrior OFFHAND must include Holdable (invType=23)")

    -- RANGED for Paladin: ONLY Libram(7) with IndexRelicType(28)
    local palRanged = NS.Char:GetBrowseClassFilters("PALADIN", true, true, "RANGED")
    assertEq(#palRanged, 1)
    assertEq(palRanged[1].classID, 4)
    assertEq(palRanged[1].subClassID, 7)
    assertEq(palRanged[1].inventoryType, 28)

    -- Scanner passes opts.slotFilter to SendBrowseQuery.itemClassFilters
    NS.Scanner:StartBrowseScan({ slotFilter = "BACK" }, nil, function() end)
    assertEq(#Mock.browseQueries, 1)
    assertEq(#Mock.browseQueries[1].itemClassFilters, 1)
    assertEq(Mock.browseQueries[1].itemClassFilters[1].inventoryType, 16)
    NS.Scanner:Cancel()
end)

test("G2: Stage 1 budget early-stop halts pagination when price > maxBudgetCopper", function()
    resetEnvironment()
    local NS = loadAddon()

    Mock.browseResults = {
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 20000, totalQuantity = 1 },
        { itemKey = { itemID = 1003, itemLevel = 45, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 }, -- exceeds 50000
    }
    Mock.hasFullBrowse = false -- server claims more pages exist

    local listings, aborted
    NS.Scanner:StartBrowseScan({ maxBudgetCopper = 50000 }, nil, function(l, a) listings = l; aborted = a end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    assertEq(Mock.moreBrowseRequests, 0, "Budget early-stop must NOT request more browse pages")
    assertFalse(NS.Scanner:IsScanning(), "Scan should complete immediately after budget cutoff")
    assertFalse(aborted)
    assertEq(#listings, 1)
    assertEq(listings[1].itemID, 1001)
end)

test("G3: Instant pre-pruning, 1-page Stage 2 cap, suffixLinkCache, fastScan, and cheapest-first Stage 2 ordering", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Instant slot pre-pruning + GetItemKeyInfo pre-pruning + cheapest-first ordering + 1-page Stage 2 cap
    local kExpensive = { itemID = 1002, itemLevel = 44, itemSuffix = 201 }
    local kCheap = { itemID = 1002, itemLevel = 44, itemSuffix = 202 }
    local kWrongSlot = { itemID = 1001, itemLevel = 42, itemSuffix = 203 } -- HEAD item while slotFilter="CHEST"
    local kNonEquip = { itemID = 2001, itemLevel = 1, itemSuffix = 204 }   -- isEquipment=false
    local kLowQual = { itemID = 2002, itemLevel = 40, itemSuffix = 205 }   -- quality=1 < minQuality=2

    Mock.itemKeyInfos["2001:204"] = { isEquipment = false, quality = 2 }
    Mock.itemKeyInfos["2002:205"] = { isEquipment = true, quality = 1 }

    Mock.browseResults = {
        { itemKey = kExpensive, minPrice = 45000, totalQuantity = 1 },
        { itemKey = kWrongSlot, minPrice = 10000, totalQuantity = 1 },
        { itemKey = kNonEquip, minPrice = 5000, totalQuantity = 1 },
        { itemKey = kLowQual, minPrice = 5000, totalQuantity = 1 },
        { itemKey = kCheap, minPrice = 15000, totalQuantity = 1 },
    }
    Mock.hasFullBrowse = true

    local cheapLink = "|cff0070dd|Hitem:1002::::::202::40:::::|h[Breastplate of the Bear]|h|r"
    local expLink = "|cff0070dd|Hitem:1002::::::201::40:::::|h[Breastplate of the Monkey]|h|r"
    Mock.itemSearchResults["1002:202"] = {
        { itemKey = kCheap, itemLink = cheapLink, buyoutAmount = 15000, auctionID = 301, quantity = 1 },
    }
    Mock.itemSearchResults["1002:201"] = {
        { itemKey = kExpensive, itemLink = expLink, buyoutAmount = 45000, auctionID = 302, quantity = 1 },
    }
    -- Pretend server has more pages; with dedupeByItem=true (default), Scanner must cap at 1 page!
    Mock.hasFullItemSearch["1002:202"] = false
    Mock.hasFullItemSearch["1002:201"] = false

    local scan1Listings
    NS.Scanner:StartBrowseScan({ slotFilter = "CHEST", minQuality = 2, dedupeByItem = true }, nil, function(l) scan1Listings = l end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    -- Cheapest (kCheap, 15000) must be queried FIRST, and wrong-slot/non-equip/low-qual pruned!
    assertEq(#Mock.searchQueries, 1)
    assertEq(Mock.searchQueries[1].itemKey.itemSuffix, 202, "Cheapest Stage 2 candidate (15000) must inspect first")

    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", kCheap)
    assertEq(Mock.moreSearchRequests, 0, "1-page Stage 2 cap must NOT call RequestMoreItemSearchResults when dedupeByItem=true")
    assertEq(#Mock.searchQueries, 2)
    assertEq(Mock.searchQueries[2].itemKey.itemSuffix, 201, "More expensive candidate (45000) inspects second")

    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", kExpensive)
    assertEq(Mock.moreSearchRequests, 0)
    assertFalse(NS.Scanner:IsScanning())
    assertEq(#scan1Listings, 2)

    -- 2nd scan within 120s TTL: suffixLinkCache hits -> ZERO Stage 2 queries!
    Mock.searchQueries = {}
    local scan2Listings
    NS.Scanner:StartBrowseScan({ slotFilter = "CHEST", minQuality = 2 }, nil, function(l) scan2Listings = l end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(#Mock.searchQueries, 0, "Cached suffix items must emit instantly with zero Stage 2 queries")
    assertFalse(NS.Scanner:IsScanning())
    assertEq(#scan2Listings, 2)
    assertEq(scan2Listings[1].itemLink, expLink)
    assertEq(scan2Listings[2].itemLink, cheapLink)
    assertTrue(scan2Listings[1].isEstimate)

    -- ClearCache + fastScan=true skips uncached suffix items completely (zero Stage 2 queries)
    NS.Scanner:ClearCache()
    Mock.searchQueries = {}
    local fastListings
    NS.Scanner:StartBrowseScan({ slotFilter = "CHEST", minQuality = 2, fastScan = true }, nil, function(l) fastListings = l end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(#Mock.searchQueries, 0, "fastScan=true must skip uncached Stage 2 suffix queries")
    assertFalse(NS.Scanner:IsScanning())
    assertEq(#fastListings, 0)
end)

test("G4: Progressive streaming (onPartial) renders upgrades live in UI during Stage 2", function()
    resetEnvironment()
    local NS = loadAddon()

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    local kSuffix = { itemID = 1002, itemLevel = 44, itemSuffix = 333 }
    Mock.browseResults = {
        -- Fast-path Stage 1 item (1001) + Stage 2 suffix item (1002)
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 10000, totalQuantity = 1 },
        { itemKey = kSuffix, minPrice = 20000, totalQuantity = 1 },
    }
    Mock.hasFullBrowse = true
    Mock.itemSearchResults["1002:333"] = {
        { itemKey = kSuffix, itemLink = Mock.items[1002].link, buyoutAmount = 20000, auctionID = 950, quantity = 1 },
    }

    -- Start scan through UI (which wires onPartial)
    local started = NS.UI:StartScan()
    assertTrue(started)

    -- Deliver Stage 1 browse results -> Stage 2 starts, onPartial fires immediately!
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertTrue(NS.Scanner:IsScanning(), "Scanner should still be in Stage 2")
    assertEq(#NS.UI.results, 1, "UI must already display Stage 1 upgrade via onPartial while Stage 2 runs")
    assertEq(NS.UI.results[1].itemID, 1001)
    assertContains(NS.UI.statusMessage, "1 upgrade found", "Live scan status should show streamed upgrade count")

    -- Finish Stage 2 -> both upgrades present
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", kSuffix)
    assertFalse(NS.Scanner:IsScanning())
    assertEq(#NS.UI.results, 2)
end)

test("G5: Evaluator memoization & instant synchronous wrong-slot rejection", function()
    resetEnvironment()
    local NS = loadAddon()

    -- 3001 is NOT in Mock.items (uncached!), only in Mock.instantItems as INVTYPE_FEET
    Mock.instantItems[3001] = { equipLoc = "INVTYPE_FEET", icon = 132535, classID = 4, subClassID = 4 }

    local raw = {
        -- 3 identical listings of 1001 -> FLB.GetGain & ScoreItem must be called only ONCE!
        { itemID = 1001, buyoutCopper = 10000, auctionID = 1 },
        { itemID = 1001, buyoutCopper = 15000, auctionID = 2 },
        { itemID = 1001, buyoutCopper = 20000, auctionID = 3 },
        -- Uncached wrong-slot item (FEET while filtering HEAD) -> rejected synchronously!
        { itemID = 3001, buyoutCopper = 5000, auctionID = 4 },
    }

    Mock.flbGetGainCalls = {}
    Mock.flbScoreItemCalls = 0
    Mock.getItemInfoCalls = 0

    local results, anyLoading = NS.Eval:EvaluateListings(raw, { slotFilter = "HEAD", dedupeByItem = false })
    assertFalse(anyLoading, "Uncached wrong-slot item must not trigger loading")
    assertEq(#results, 3)
    assertEq(#Mock.flbGetGainCalls, 1, "Duplicate listings must memoize FLB.GetGain to 1 call (and reject 3001 before GetGain)")
    assertEq(Mock.flbGetGainCalls[1].linkOrID, 1001)
    assertEq(Mock.flbScoreItemCalls, 1, "Duplicate listings must memoize FLB.ScoreItem to 1 call")
    assertEq(Mock.getItemInfoCalls, 1, "Duplicate listings must memoize GetItemInfo to 1 call (and skip 3001)")
end)

test("G6: Slot 2-column dropdown list UI, close triggers (toggle/click/Escape/Hide), and fastScanCheck", function()
    resetEnvironment()
    local NS = loadAddon()

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 10, isEstimate = false }, -- HEAD
        { itemKey = { itemID = 1002, itemSuffix = 0 }, itemID = 1002, buyoutCopper = 20000, auctionID = 11, isEstimate = false }, -- CHEST
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 2)

    -- Clicking slotButton opens 2-column dropdown with all 18 slot options
    local slotClick = NS.UI.slotButton:GetScript("OnClick")
    assertTrue(type(slotClick) == "function")
    slotClick(NS.UI.slotButton, "LeftButton")

    assertTrue(NS.UI.dropdownMenu ~= nil and NS.UI.dropdownMenu:IsShown(), "Slot dropdown must open on click")
    assertEq(NS.UI.dropdownColumns, 2, "Slot dropdown must use 2 columns")
    assertEq(NS.UI.dropdownActiveCount, 18, "Slot dropdown must show all 18 slot options")
    assertEq(NS.UI.dropdownRows, 9, "18 options in 2 columns -> 9 rows")

    -- Find and click the "HEAD" option button
    local headBtn
    for i = 1, NS.UI.dropdownActiveCount do
        local b = NS.UI.dropdownButtonPool[i]
        if b.optionValue == "HEAD" then
            headBtn = b
            break
        end
    end
    assertTrue(headBtn ~= nil, "HEAD option button must exist in dropdown")
    headBtn:GetScript("OnClick")(headBtn)

    assertEq(NS.GetOption("slotFilter"), "HEAD", "Clicking HEAD option must update slotFilter")
    assertEq(NS.UI.slotButton:GetText(), "Slot: Head", "slotButton label must update cleanly without literal ' v'")
    assertTrue(NS.UI.slotButton.arrowTex ~= nil, "slotButton must have native arrowTex")
    assertFalse(NS.UI.dropdownMenu:IsShown(), "Dropdown must close after selecting an option")
    assertEq(#NS.UI.results, 1, "RefreshResults must filter results to HEAD")
    assertEq(NS.UI.results[1].itemID, 1001)

    -- Clicking slotButton again opens, clicking same button again toggles closed
    slotClick(NS.UI.slotButton, "LeftButton")
    assertTrue(NS.UI.dropdownMenu:IsShown())
    slotClick(NS.UI.slotButton, "LeftButton")
    assertFalse(NS.UI.dropdownMenu:IsShown(), "Clicking same anchor button must toggle dropdown closed")

    -- Escape closes dropdown
    slotClick(NS.UI.slotButton, "LeftButton")
    assertTrue(NS.UI.dropdownMenu:IsShown())
    NS.UI.dropdownCatcher:GetScript("OnKeyDown")(NS.UI.dropdownCatcher, "ESCAPE")
    assertFalse(NS.UI.dropdownMenu:IsShown(), "ESCAPE must close dropdown")

    -- UI:Hide() closes open dropdown
    slotClick(NS.UI.slotButton, "LeftButton")
    assertTrue(NS.UI.dropdownMenu:IsShown())
    NS.UI:Hide()
    assertFalse(NS.UI.dropdownMenu:IsShown(), "UI:Hide() must close open dropdown")

    -- scanModeButton & depthButton dropdowns persist options and propagate into BuildScanOptions
    NS.UI:Show()
    assertEq(NS.GetOption("scanMode"), "BALANCED")
    assertEq(NS.GetOption("detailLimit"), 0)
    assertTrue(NS.UI.depthButton:IsEnabled(), "depthButton enabled in BALANCED mode")

    NS.UI:SelectFilterValue("scanMode", "FAST")
    assertEq(NS.GetOption("scanMode"), "FAST")
    assertFalse(NS.UI.depthButton:IsEnabled(), "depthButton must be disabled in FAST mode")

    NS.UI:SelectFilterValue("scanMode", "EXACT")
    assertTrue(NS.UI.depthButton:IsEnabled(), "depthButton enabled in EXACT mode")
    NS.UI:SelectFilterValue("detailLimit", 200)
    assertEq(NS.GetOption("detailLimit"), 200)

    local scanOpts = NS.UI:BuildScanOptions()
    assertEq(scanOpts.scanMode, "EXACT", "BuildScanOptions must include scanMode")
    assertEq(scanOpts.maxDetailQueries, 200, "BuildScanOptions must include maxDetailQueries")
    assertEq(scanOpts.slotFilter, "HEAD", "BuildScanOptions must include slotFilter")
    assertTrue(scanOpts.dedupeByItem, "BuildScanOptions must include dedupeByItem")
end)

test("H1: Icon textures, Addon Compartment toggle, and UI headerIcon setup", function()
    resetEnvironment()
    local NS = loadAddon()

    assertEq(NS.ICON_TEXTURE, "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Icon")
    assertEq(NS.EMBLEM_TEXTURE, "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Emblem")
    assertEq(type(ForeverAuctionUpgrades_OnAddonCompartmentClick), "function")

    -- UI headerIcon texture wired properly (28x28, icon texture, cropped texcoords)
    assertTrue(NS.UI.headerIcon ~= nil, "UI.headerIcon must be created")
    assertEq(NS.UI.headerIcon._texture, NS.ICON_TEXTURE)
    assertEq(NS.UI.headerIcon._width, 28)
    assertEq(NS.UI.headerIcon._height, 28)
    assertTrue(NS.UI.headerIcon._texCoord ~= nil and NS.UI.headerIcon._texCoord[1] == 0.06)

    -- Addon Compartment click toggles UI open and closed
    assertFalse(NS.UI.panel:IsShown())
    ForeverAuctionUpgrades_OnAddonCompartmentClick()
    assertTrue(NS.UI.panel:IsShown(), "AddonCompartmentClick should show UI when hidden")
    ForeverAuctionUpgrades_OnAddonCompartmentClick()
    assertFalse(NS.UI.panel:IsShown(), "AddonCompartmentClick should hide UI when shown")
end)

-- I. v0.1.1 Fixes: Minimap LDB/LibDBIcon, AH Reopen Button & Arrows, Uncapped Depth / FLB Pre-Pruning / Persistent Cache / Unified ScanMode
test("I1: Minimap LDB + LibDBIcon registration, clicks, tooltip, /fau minimap toggle, and graceful LibStub=nil", function()
    resetEnvironment()
    local NS = loadAddon()

    local ldbObj = Mock.ldbObjects["ForeverAuctionUpgrades"]
    assertTrue(ldbObj ~= nil, "LDB launcher ForeverAuctionUpgrades must be registered")
    assertEq(ldbObj.type, "launcher")
    assertEq(ldbObj.icon, NS.EMBLEM_TEXTURE)
    assertTrue(Mock.dbIconRegistered["ForeverAuctionUpgrades"] ~= nil, "LibDBIcon must register ForeverAuctionUpgrades")
    assertFalse(ForeverAuctionUpgradesDB.minimap.hide)

    -- Left-click toggles UI
    assertFalse(NS.UI.panel:IsShown())
    ldbObj.OnClick(nil, "LeftButton")
    assertTrue(NS.UI.panel:IsShown(), "Minimap LeftButton should open UI")
    ldbObj.OnClick(nil, "LeftButton")
    assertFalse(NS.UI.panel:IsShown(), "Minimap LeftButton should hide UI")

    -- Right-click when AH is open starts scan
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    ldbObj.OnClick(nil, "RightButton")
    assertTrue(NS.Scanner:IsScanning(), "Minimap RightButton at AH should start scan")
    NS.Scanner:Cancel()

    -- OnTooltipShow adds lines cleanly
    local ttLines = {}
    ldbObj.OnTooltipShow({ AddLine = function(_, line) table.insert(ttLines, line) end })
    assertTrue(#ttLines >= 3, "Minimap tooltip should show title + click hints")

    -- /fau minimap toggles ForeverAuctionUpgradesDB.minimap.hide and calls LibDBIcon:Hide/Show
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("minimap")
    assertTrue(ForeverAuctionUpgradesDB.minimap.hide, "/fau minimap should hide minimap button")
    assertEq(Mock.dbIconHideCalls, 1)
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("minimap")
    assertFalse(ForeverAuctionUpgradesDB.minimap.hide, "2nd /fau minimap should show minimap button")
    assertEq(Mock.dbIconShowCalls, 1)

    -- Graceful when LibStub is missing
    resetEnvironment()
    LibStub = nil
    local NS2 = loadAddon()
    assertFalse(NS2.Minimap:Init(), "Minimap:Init should return false gracefully without LibStub")
end)

test("I2: AH Reopen Button visibility/click/close and crisp WoW dropdown arrow textures (no literal ' v')", function()
    resetEnvironment()
    local NS = loadAddon()

    assertTrue(NS.UI.reopenButton ~= nil, "UI.reopenButton must be created")
    assertFalse(NS.UI.reopenButton:IsShown(), "reopenButton starts hidden when AH is closed")
    assertEq(NS.UI.reopenButton.iconTex._texture, NS.EMBLEM_TEXTURE)

    -- Open AH (panelOpen=true): panel shown, reopenButton hidden
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertTrue(NS.UI.panel:IsShown())
    assertFalse(NS.UI.reopenButton:IsShown(), "reopenButton must be hidden while panel is open")

    -- Click X close button at AH: panel hides, panelOpen=false, reopenButton shows & one-time tip printed
    local chatBefore = #Mock.chatLog
    NS.UI.closeButton:GetScript("OnClick")(NS.UI.closeButton)
    assertFalse(NS.UI.panel:IsShown())
    assertFalse(NS.GetOption("panelOpen"))
    assertTrue(NS.UI.reopenButton:IsShown(), "reopenButton must show when panel is closed at AH")
    assertTrue(#Mock.chatLog > chatBefore, "Closing panel at AH should print one-time reopen tip")

    -- Verify reopenButton is anchored to AuctionHouseFrame
    local anchoredToAH = false
    for i = 1, #NS.UI.reopenButton._points do
        if NS.UI.reopenButton._points[i][2] == AuctionHouseFrame then
            anchoredToAH = true
        end
    end
    assertTrue(anchoredToAH, "reopenButton must anchor to AuctionHouseFrame")

    -- Clicking reopenButton sets panelOpen=true, opens panel, hides reopenButton
    NS.UI.reopenButton:GetScript("OnClick")(NS.UI.reopenButton)
    assertTrue(NS.GetOption("panelOpen"))
    assertTrue(NS.UI.panel:IsShown())
    assertFalse(NS.UI.reopenButton:IsShown())

    -- Close again (panelOpen=false) and verify AUCTION_HOUSE_CLOSED hides reopenButton
    NS.UI.closeButton:GetScript("OnClick")(NS.UI.closeButton)
    assertTrue(NS.UI.reopenButton:IsShown())
    AuctionHouseFrame:Hide()
    fireEvent("AUCTION_HOUSE_CLOSED")
    assertFalse(NS.UI.reopenButton:IsShown(), "AUCTION_HOUSE_CLOSED must hide reopenButton")

    -- Re-open AH while panelOpen=false -> reopenButton appears immediately
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertFalse(NS.UI.panel:IsShown())
    assertTrue(NS.UI.reopenButton:IsShown(), "reopenButton must show on AUCTION_HOUSE_SHOW when panelOpen=false")

    -- All 6 dropdown buttons must have arrowTex and NO literal " v" suffix
    local dropdownBtns = {
        specButton = NS.UI.specButton,
        slotButton = NS.UI.slotButton,
        qualityButton = NS.UI.qualityButton,
        lookAheadButton = NS.UI.lookAheadButton,
        scanModeButton = NS.UI.scanModeButton,
        depthButton = NS.UI.depthButton,
    }
    for name, btn in pairs(dropdownBtns) do
        assertTrue(btn ~= nil, name .. " must exist")
        assertTrue(btn.arrowTex ~= nil, name .. " must have arrowTex")
        assertEq(btn.arrowTex._texture, "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up", name .. " arrowTex texture mismatch")
        local txt = btn:GetText()
        assertFalse(string.sub(txt, -2) == " v", name .. " must NOT contain literal ' v' suffix (got '" .. txt .. "')")
    end
end)

test("I3: Uncapped Depth (All >80), explicit cap telemetry, FLB base-item pre-pruning, persistent suffixCache & unified scanMode", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Build 100 distinct suffix candidates for item 1002 (gain=+5.0 -> passes FLB pre-prune)
    local hundredBrowse = {}
    for i = 1, 100 do
        local key = { itemID = 1002, itemLevel = 44, itemSuffix = 500 + i }
        table.insert(hundredBrowse, { itemKey = key, minPrice = 10000 + i * 100, totalQuantity = 1 })
        Mock.itemSearchResults["1002:" .. tostring(500 + i)] = {
            {
                itemKey = key,
                itemLink = "|cff0070dd|Hitem:1002::::::" .. tostring(500 + i) .. "::40:::::|h[Tiger #" .. i .. "]|h|r",
                buyoutAmount = 10000 + i * 100,
                auctionID = 8000 + i,
                quantity = 1,
            },
        }
    end
    Mock.browseResults = hundredBrowse
    Mock.hasFullBrowse = true

    -- 1) Default detailLimit=0 (All): ALL 100 inspected without 80-item truncation!
    local allListings
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED", maxDetailQueries = 0 }, nil, function(l) allListings = l end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for i = 1, 100 do
        assertTrue(NS.Scanner:IsScanning())
        fireEvent("ITEM_SEARCH_RESULTS_UPDATED", Mock.searchQueries[#Mock.searchQueries].itemKey)
    end
    assertFalse(NS.Scanner:IsScanning())
    assertEq(#allListings, 100, "Uncapped depth (0) must inspect all 100 candidates without truncating at 80")
    local stAll = NS.Scanner:GetLastScanStats()
    assertEq(stAll.detailQueued, 100)
    assertEq(stAll.detailInspected, 100)
    assertEq(stAll.skippedByCap, 0)

    -- 2) Explicit maxDetailQueries=20 caps at 20 and records skippedByCap=80
    NS.Scanner:ClearCache()
    Mock.searchQueries = {}
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED", maxDetailQueries = 20 }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for i = 1, 20 do
        fireEvent("ITEM_SEARCH_RESULTS_UPDATED", Mock.searchQueries[#Mock.searchQueries].itemKey)
    end
    assertFalse(NS.Scanner:IsScanning())
    local stCap = NS.Scanner:GetLastScanStats()
    assertEq(stCap.detailQueued, 20)
    assertEq(stCap.skippedByCap, 80)

    -- 3) FLB base-item pre-pruning: nil (not loading) skipped; NEGATIVE gain (-15.0) KEPT for Stage 2!
    NS.Scanner:ClearCache()
    Mock.searchQueries = {}
    Mock.flbGains[4001] = nil                        -- returns nil, false -> PRUNED
    Mock.flbGains[4002] = { gain = -15.0, score = 1 } -- negative numeric gain -> KEPT!
    local kPruned = { itemID = 4001, itemLevel = 40, itemSuffix = 701 }
    local kNeg = { itemID = 4002, itemLevel = 40, itemSuffix = 702 }
    Mock.browseResults = {
        { itemKey = kPruned, minPrice = 5000, totalQuantity = 1 },
        { itemKey = kNeg, minPrice = 6000, totalQuantity = 1 },
    }
    local negLink = "|cff1eff00|Hitem:4002::::::702::40:::::|h[Bear Greaves]|h|r"
    Mock.itemSearchResults["4002:702"] = {
        { itemKey = kNeg, itemLink = negLink, buyoutAmount = 6000, auctionID = 9901, quantity = 1 },
    }
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(#Mock.searchQueries, 1, "Only negative-gain item 4002 should enter Stage 2; nil-gain 4001 must be pruned")
    assertEq(Mock.searchQueries[1].itemKey.itemID, 4002)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", kNeg)
    local stPrune = NS.Scanner:GetLastScanStats()
    assertEq(stPrune.prunedByFLB, 1, "prunedByFLB must count the skipped nil-gain item")

    -- 4) Persistent SavedVariables suffixCache survives simulated reload + /fau clearcache wipes it!
    assertTrue(ForeverAuctionUpgradesDB.suffixCache["4002:40:702"] ~= nil, "Suffix link must persist in ForeverAuctionUpgradesDB.suffixCache")
    assertEq(ForeverAuctionUpgradesDB.suffixCache["4002:40:702"].link, negLink)

    -- Simulate full /reload by reloading Scanner.lua into a fresh NS while keeping ForeverAuctionUpgradesDB!
    local savedDB = ForeverAuctionUpgradesDB
    local savedCharDB = ForeverAuctionUpgradesCharDB
    resetEnvironment()
    ForeverAuctionUpgradesDB = savedDB
    ForeverAuctionUpgradesCharDB = savedCharDB
    Mock.flbGains[4002] = { gain = -15.0, score = 1 }
    Mock.browseResults = {
        { itemKey = kNeg, minPrice = 6000, totalQuantity = 1 },
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 10000, totalQuantity = 1 },
    }
    Mock.hasFullBrowse = true
    local NSReload = loadAddon()

    -- 2nd scan after reload hits persistent cache with 0 Stage 2 queries!
    local cachedListings
    NSReload.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function(l) cachedListings = l end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(#Mock.searchQueries, 0, "Persistent suffixCache must survive reload and yield 0 Stage 2 queries")
    assertEq(NSReload.Scanner:GetLastScanStats().cacheHits, 1)
    assertEq(#cachedListings, 2)

    -- /fau clearcache wipes persistent suffixCache
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("clearcache")
    assertEq(ForeverAuctionUpgradesDB.suffixCache["4002:40:702"], nil, "/fau clearcache must clear ForeverAuctionUpgradesDB.suffixCache")

    -- 5) Unified scanMode: FAST (0 Stage 2) vs BALANCED (suffix only) vs EXACT (all surviving)
    Mock.searchQueries = {}
    NSReload.Scanner:StartBrowseScan({ scanMode = "FAST" }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(#Mock.searchQueries, 0, "FAST mode must run 0 Stage 2 queries")
    assertFalse(NSReload.Scanner:IsScanning())

    Mock.searchQueries = {}
    NSReload.Scanner:StartBrowseScan({ scanMode = "EXACT" }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    -- Both 4002 (suffix) AND 1001 (non-suffix) must be queued in EXACT mode!
    assertEq(NSReload.Scanner:GetLastScanStats().detailQueued, 2, "EXACT mode must queue all surviving items (suffix + non-suffix)")
    NSReload.Scanner:Cancel()
end)

-- J. Milestone 1: Unified Options (C1), FLB.UPGRADE_GAIN fix, AutoLevel clamp, Per-Char isolation, UI/Character fixes
test("J1: FLB.UPGRADE_GAIN propagates through UI:BuildEvalOptions() -> Evaluator when minGain is unset", function()
    resetEnvironment()
    local NS = loadAddon()

    assertEq(NS.GetOption("minGain"), nil, "minGain must default to nil so FLB.UPGRADE_GAIN is respected")
    assertEq(NS.UI:BuildEvalOptions().minGain, nil, "UI:BuildEvalOptions must NOT force 0.05 when minGain is unset")

    NS.UI.rawListings = {
        { itemID = 1001, buyoutCopper = 10000, auctionID = 1, isEstimate = false }, -- gain 2.0
        { itemID = 1002, buyoutCopper = 20000, auctionID = 2, isEstimate = false }, -- gain 5.0
        { itemID = 1003, buyoutCopper = 30000, auctionID = 3, isEstimate = false }, -- gain 10.0
        { itemID = 1007, buyoutCopper = 5000, auctionID = 4, isEstimate = false },  -- gain 0.02
    }

    -- FLB.UPGRADE_GAIN = 3.0 should exclude 1001 (2.0) and 1007 (0.02) via UI:RefreshResults()
    ForeverLevelingBiS_API.UPGRADE_GAIN = 3.0
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 2, "UI:RefreshResults should honor FLB.UPGRADE_GAIN=3.0 when minGain is unset")

    -- FLB omits UPGRADE_GAIN -> fallback to 0.05 (excludes 1007 at 0.02, includes 1001/1002/1003)
    ForeverLevelingBiS_API.UPGRADE_GAIN = nil
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 3, "Should fall back to 0.05 when FLB.UPGRADE_GAIN is nil")

    -- Explicit user minGain via EditBox overrides FLB.UPGRADE_GAIN
    ForeverLevelingBiS_API.UPGRADE_GAIN = 3.0
    NS.UI.minGainEdit:SetText("0.01")
    NS.UI.minGainEdit:GetScript("OnEnterPressed")(NS.UI.minGainEdit)
    assertEq(NS.GetOption("minGain"), 0.01)
    assertEq(NS.UI:BuildEvalOptions().minGain, 0.01)
    assertEq(#NS.UI.results, 4, "Explicit minGain=0.01 must include 1007 even when FLB.UPGRADE_GAIN=3.0")

    -- Clearing EditBox resets minGain to nil (re-inheriting FLB.UPGRADE_GAIN)
    NS.UI.minGainEdit:SetText("")
    NS.UI.minGainEdit:GetScript("OnEditFocusLost")(NS.UI.minGainEdit)
    assertEq(NS.GetOption("minGain"), nil)
    assertEq(#NS.UI.results, 2, "Clearing minGain must restore FLB.UPGRADE_GAIN=3.0 inheritance")

    -- Explicit minGain reset by NS.ResetOptions()
    NS.SetOption("minGain", 8.0)
    assertEq(NS.GetOption("minGain"), 8.0)
    NS.ResetOptions()
    assertEq(NS.GetOption("minGain"), nil, "ResetOptions must clear minGain back to nil")
end)

test("J2: NS.ComputeAutoLevelRange clamping & Scanner using minLevelOffset instead of hardcoded -10", function()
    resetEnvironment()
    local NS = loadAddon()

    local mn, mx = NS.ComputeAutoLevelRange(40, 0, 10)
    assertEq(mn, 30); assertEq(mx, 40)

    mn, mx = NS.ComputeAutoLevelRange(5, 0, 10)
    assertEq(mn, 1); assertEq(mx, 5)

    mn, mx = NS.ComputeAutoLevelRange(58, 5, 10)
    assertEq(mn, 48); assertEq(mx, 60)

    mn, mx = NS.ComputeAutoLevelRange(75, 5, 10)
    assertEq(mn, 60); assertEq(mx, 60)

    mn, mx = NS.ComputeAutoLevelRange(0, -3, -5)
    assertEq(mn, 1); assertEq(mx, 1)

    -- Scanner honors custom minLevelOffset and clamps maxLevel <= 60
    Mock.playerLevel = 58
    NS.SetOption("minLevelOffset", 5)
    NS.Scanner:StartBrowseScan({ lookAheadLevels = 10 }, nil, function() end)
    assertEq(Mock.browseQueries[1].minLevel, 53, "Scanner must use configured minLevelOffset=5 (not hardcoded 10)")
    assertEq(Mock.browseQueries[1].maxLevel, 60, "Scanner must clamp maxLevel <= 60")
    NS.Scanner:Cancel()
end)

test("J3: CHAR_OPTION_KEYS per-character isolation across alts", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Main character settings
    NS.SetOption("maxGold", 25.5)
    NS.SetOption("specLine", 2)
    NS.SetOption("slotFilter", "HEAD")
    NS.SetOption("autoLevel", false)
    NS.SetOption("manualMinLevel", 20)
    NS.SetOption("manualMaxLevel", 35)
    NS.SetOption("lookAheadLevels", 5)

    -- Account-wide settings
    NS.SetOption("scanMode", "EXACT")
    NS.SetOption("sortMode", "GAIN")
    NS.SetOption("minQuality", 3)
    NS.SetOption("detailLimit", 200)
    NS.SetOption("dedupeByItem", false)

    -- Save main's per-char table and switch to a brand-new alt
    local mainCharDB = ForeverAuctionUpgradesCharDB
    ForeverAuctionUpgradesCharDB = {}

    assertEq(NS.GetOption("maxGold"), 0, "Alt should get default maxGold")
    assertEq(NS.GetOption("specLine"), 1, "Alt should get default specLine")
    assertEq(NS.GetOption("slotFilter"), "ALL", "Alt should get default slotFilter")
    assertEq(NS.GetOption("autoLevel"), true, "Alt should get default autoLevel")
    assertEq(NS.GetOption("manualMinLevel"), 1, "Alt should get default manualMinLevel")
    assertEq(NS.GetOption("manualMaxLevel"), 60, "Alt should get default manualMaxLevel")
    assertEq(NS.GetOption("lookAheadLevels"), 0, "Alt should get default lookAheadLevels")

    -- Account-wide options remain shared
    assertEq(NS.GetOption("scanMode"), "EXACT", "scanMode is account-wide")
    assertEq(NS.GetOption("sortMode"), "GAIN", "sortMode is account-wide")
    assertEq(NS.GetOption("minQuality"), 3, "minQuality is account-wide")
    assertEq(NS.GetOption("detailLimit"), 200, "detailLimit is account-wide")
    assertEq(NS.GetOption("dedupeByItem"), false, "dedupeByItem is account-wide")

    -- Mutating alt does not affect main
    NS.SetOption("maxGold", 2.25)
    ForeverAuctionUpgradesCharDB = mainCharDB
    assertEq(NS.GetOption("maxGold"), 25.5, "Main's maxGold must be isolated from alt")
    assertEq(NS.GetOption("slotFilter"), "HEAD", "Main's slotFilter must be isolated from alt")
end)

test("J4: UI decimal maxGold parsing and manual Min <= Max level clamping", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Decimal maxGold: "0.5" -> 5000 copper
    NS.UI.maxGoldEdit:SetText("0.5")
    NS.UI.maxGoldEdit:GetScript("OnEnterPressed")(NS.UI.maxGoldEdit)
    assertEq(NS.GetOption("maxGold"), 0.5)
    assertEq(NS.UI:BuildScanOptions().maxBudgetCopper, 5000)
    assertEq(NS.UI:BuildEvalOptions().maxBudgetCopper, 5000)

    -- Decimal maxGold: "1.25" -> 12500 copper
    NS.UI.maxGoldEdit:SetText("1.25")
    NS.UI.maxGoldEdit:GetScript("OnEditFocusLost")(NS.UI.maxGoldEdit)
    assertEq(NS.GetOption("maxGold"), 1.25)
    assertEq(NS.UI:BuildScanOptions().maxBudgetCopper, 12500)

    -- Negative / non-numeric maxGold clamps to 0
    NS.UI.maxGoldEdit:SetText("-3.5")
    NS.UI.maxGoldEdit:GetScript("OnEnterPressed")(NS.UI.maxGoldEdit)
    assertEq(NS.GetOption("maxGold"), 0)

    -- Manual Min <= Max clamping within [1, 60]
    NS.SetOption("autoLevel", false)
    NS.SetOption("manualMinLevel", 10)
    NS.SetOption("manualMaxLevel", 30)

    -- Pushing Min above Max raises Max to match
    NS.UI.minLevelEdit:SetText("45")
    NS.UI.minLevelEdit:GetScript("OnEnterPressed")(NS.UI.minLevelEdit)
    assertEq(NS.GetOption("manualMinLevel"), 45)
    assertEq(NS.GetOption("manualMaxLevel"), 45)
    assertEq(NS.UI.maxLevelEdit:GetText(), "45")

    -- Pushing Max below Min lowers Min to match
    NS.UI.maxLevelEdit:SetText("20")
    NS.UI.maxLevelEdit:GetScript("OnEditFocusLost")(NS.UI.maxLevelEdit)
    assertEq(NS.GetOption("manualMinLevel"), 20)
    assertEq(NS.GetOption("manualMaxLevel"), 20)
    assertEq(NS.UI.minLevelEdit:GetText(), "20")

    -- Out-of-bounds values clamp to [1, 60]
    NS.UI.maxLevelEdit:SetText("99")
    NS.UI.maxLevelEdit:GetScript("OnEnterPressed")(NS.UI.maxLevelEdit)
    assertEq(NS.GetOption("manualMaxLevel"), 60)

    NS.UI.minLevelEdit:SetText("0")
    NS.UI.minLevelEdit:GetScript("OnEnterPressed")(NS.UI.minLevelEdit)
    assertEq(NS.GetOption("manualMinLevel"), 1)
end)

test("J5: Character.lua level < 40 armor filters and non-dual-wield OFFHAND filtering", function()
    resetEnvironment()
    local NS = loadAddon()

    local function armorSubs(classFile, maxLevel, slot)
        local f = NS.Char:GetBrowseClassFilters(classFile, false, true, slot, maxLevel)
        local set = {}
        for i = 1, #f do
            if f[i].classID == 4 then
                set[f[i].subClassID] = true
            end
        end
        return set
    end

    -- Level 39 excludes Mail (3) for Hunter/Shaman and Plate (4) for Warrior/Paladin
    assertFalse(armorSubs("HUNTER", 39, "ALL")[3], "Hunter <40 must exclude Mail")
    assertFalse(armorSubs("SHAMAN", 39, "ALL")[3], "Shaman <40 must exclude Mail")
    assertFalse(armorSubs("WARRIOR", 39, "ALL")[4], "Warrior <40 must exclude Plate")
    assertTrue(armorSubs("WARRIOR", 39, "ALL")[3], "Warrior <40 must still include Mail")
    assertFalse(armorSubs("PALADIN", 39, "HEAD")[4], "Paladin HEAD <40 must exclude Plate")
    assertFalse(armorSubs("PALADIN", 39, "CHEST")[4], "Paladin CHEST <40 must exclude Plate")

    -- Level 40 includes Mail & Plate again
    assertTrue(armorSubs("HUNTER", 40, "ALL")[3], "Hunter >=40 must include Mail")
    assertTrue(armorSubs("SHAMAN", 40, "ALL")[3], "Shaman >=40 must include Mail")
    assertTrue(armorSubs("WARRIOR", 40, "ALL")[4], "Warrior >=40 must include Plate")
    assertTrue(armorSubs("PALADIN", 40, "ALL")[4], "Paladin >=40 must include Plate")

    -- Non-dual-wield classes exclude 1H/OH weapons (classID=2) from OFFHAND
    local nonDW = { "MAGE", "PRIEST", "WARLOCK", "DRUID", "PALADIN" }
    for i = 1, #nonDW do
        local cls = nonDW[i]
        local off = NS.Char:GetBrowseClassFilters(cls, true, true, "OFFHAND")
        for j = 1, #off do
            assertTrue(off[j].classID ~= 2, cls .. " OFFHAND must exclude weapon classID=2")
        end
        assertTrue(#off >= 1, cls .. " OFFHAND must still include holdable/shield")
    end
    -- Paladin OFFHAND keeps Shield (6) and Holdable (0)
    local palOff = NS.Char:GetBrowseClassFilters("PALADIN", true, true, "OFFHAND")
    assertEq(#palOff, 2, "Paladin OFFHAND should have Shield + Holdable only")

    -- Dual-wield classes keep 1H/OH weapons in OFFHAND
    local dw = { "WARRIOR", "ROGUE", "HUNTER", "SHAMAN" }
    for i = 1, #dw do
        local cls = dw[i]
        local off = NS.Char:GetBrowseClassFilters(cls, true, true, "OFFHAND")
        local hasWeapon = false
        for j = 1, #off do
            if off[j].classID == 2 then hasWeapon = true end
        end
        assertTrue(hasWeapon, cls .. " OFFHAND must keep 1H/OH weapons")
    end

    -- Scanner forwards computed maxLevel to Character.lua (level 30 Warrior excludes Plate)
    Mock.playerClass = "WARRIOR"
    Mock.playerLevel = 30
    NS.Scanner:StartBrowseScan({ lookAheadLevels = 0 }, nil, function() end)
    local foundPlate = false
    for i = 1, #Mock.browseQueries[1].itemClassFilters do
        local flt = Mock.browseQueries[1].itemClassFilters[i]
        if flt.classID == 4 and flt.subClassID == 4 then foundPlate = true end
    end
    assertFalse(foundPlate, "Scanner for Lv 30 Warrior must exclude Plate")
    NS.Scanner:Cancel()
end)

test("J6: Core.lua NS.NormalizeScanMode migration, hookFLB pcall resilience, and Minimap NS.VERSION", function()
    resetEnvironment()
    -- Legacy SavedVariables with exactBuyoutsOnly=true and no scanMode
    ForeverAuctionUpgradesDB = { options = { exactBuyoutsOnly = true } }
    ForeverLevelingBiS_API.OnChanged = function() error("boom OnChanged") end
    ForeverLevelingBiS_API.OnWishListChanged = function() error("boom OnWishListChanged") end
    local NS = loadAddon()

    assertEq(NS.GetOption("scanMode"), "EXACT", "Legacy exactBuyoutsOnly=true must migrate to scanMode=EXACT")
    assertEq(NS.NormalizeScanMode("fast"), "FAST")
    assertEq(NS.NormalizeScanMode({ fastScan = true }), "FAST")
    assertEq(NS.NormalizeScanMode({ scanMode = "INVALID" }), "BALANCED")
    assertEq(NS.NormalizeScanMode(nil), "BALANCED")

    -- Verify Minimap tooltip uses NS.VERSION directly
    local ttLines = {}
    local ldbObj = Mock.ldbObjects["ForeverAuctionUpgrades"]
    ldbObj.OnTooltipShow({ AddLine = function(_, line) table.insert(ttLines, line) end })
    assertContains(ttLines[1], "v" .. NS.VERSION)
end)

-- K. Milestone 2: SuffixCache (C4) & ItemIntel (C5) deep module integration tests
test("K1: SuffixCache true LRU eviction, missing-DB fallback, malformed cleanup, and itemLevel=0 non-collision", function()
    resetEnvironment()
    local NS = loadAddon()
    local cache = NS.SuffixCache

    -- 1) Missing-DB in-memory fallback
    local isPersist = cache:Init(nil, function() return 100 end)
    assertFalse(isPersist, "Init(nil) must report persistent=false")
    assertEq(cache:Count(), 0)
    assertTrue(cache:Set({ itemID = 1001, itemLevel = 42, itemSuffix = 10 }, "link-42"))
    assertFalse(cache:Set({ itemID = 1001, itemLevel = 42, itemSuffix = 0 }, "non-suffix"))
    assertEq(cache:Count(), 1)

    -- 2) itemLevel=0 non-collision: level 42 must NOT collide with level 0!
    assertTrue(cache:Set({ itemID = 1001, itemLevel = 0, itemSuffix = 10 }, "link-0"))
    assertEq(cache:Get({ itemID = 1001, itemLevel = 42, itemSuffix = 10 }), "link-42")
    assertEq(cache:Get({ itemID = 1001, itemLevel = 0, itemSuffix = 10 }), "link-0")
    assertEq(cache:Get({ itemID = 1001, itemLevel = 99, itemSuffix = 10 }), nil, "Missing itemLevel=99 must NOT fall back to itemLevel=0")

    -- 3) Deterministic LRU eviction even when clock returns the same timestamp!
    local backing = {
        ["bad_non_table"] = "oops",
        ["bad_empty"] = { link = "", t = 5 },
    }
    assertTrue(cache:Init(backing, function() return 500 end))
    assertEq(cache:Count(), 0, "Malformed SavedVariables entries must be sanitized on Init")
    cache:Set({ itemID = 1, itemLevel = 10, itemSuffix = 1 }, "A", 3)
    cache:Set({ itemID = 2, itemLevel = 10, itemSuffix = 2 }, "B", 3)
    cache:Set({ itemID = 3, itemLevel = 10, itemSuffix = 3 }, "C", 3)
    -- Touch A so B becomes least-recently-used
    assertEq(cache:Get({ itemID = 1, itemLevel = 10, itemSuffix = 1 }), "A")
    cache:Set({ itemID = 4, itemLevel = 10, itemSuffix = 4 }, "D", 3)
    assertEq(cache:Count(), 3)
    assertEq(cache:Get({ itemID = 2, itemLevel = 10, itemSuffix = 2 }), nil, "LRU entry B must be evicted")
    assertEq(cache:Get({ itemID = 1, itemLevel = 10, itemSuffix = 1 }), "A", "Touched entry A must survive eviction")
    assertEq(cache:Get({ itemID = 3, itemLevel = 10, itemSuffix = 3 }), "C")
    assertEq(cache:Get({ itemID = 4, itemLevel = 10, itemSuffix = 4 }), "D")

    -- 4) Bounded eviction past default MAX_ENTRIES (3000)
    assertEq(cache:GetMaxEntries(), 3000)
    local largeBacking = {}
    cache:Init(largeBacking, function() return 1000 end)
    for i = 1, 3005 do
        local key = string.format("%d:40:%d", 10000 + i, i)
        largeBacking[key] = { link = "L" .. i, t = i }
    end
    cache:Init(largeBacking, function() return 4000 end)
    assertEq(cache:Count(), 3005)
    local evicted = cache:Prune()
    assertEq(evicted, 5, "Prune() must evict 5 oldest entries past 3000")
    assertEq(cache:Count(), 3000)
    assertEq(cache:Get({ itemID = 10001, itemLevel = 40, itemSuffix = 1 }), nil, "Oldest entry #1 must be evicted")
    assertEq(cache:Get({ itemID = 10006, itemLevel = 40, itemSuffix = 6 }), "L6", "Entry #6 must survive")
    local st = cache:GetStats()
    assertEq(st.evictions, 5)
    assertTrue(st.persistent)

    -- /fau clearcache delegates to SuffixCache:Clear()
    cache:Init(ForeverAuctionUpgradesDB.suffixCache)
    cache:Set({ itemID = 555, itemLevel = 40, itemSuffix = 7 }, "L555")
    assertEq(NS.GetSuffixCacheCount(), 1)
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("clearcache")
    assertEq(NS.GetSuffixCacheCount(), 0)
end)

test("K2: ItemIntel v4/v6/v8 degradation, never-carried sanitization, and idempotent Subscribe", function()
    resetEnvironment()
    local NS = loadAddon()
    local intel = NS.ItemIntel

    -- Default v8 mock capabilities (telemetry false until a telemetry method exists)
    assertTrue(intel:IsAvailable())
    assertTrue(intel:SupportsWishList())
    assertFalse(intel:SupportsTelemetry())
    ForeverLevelingBiS_API.GetTotals = function() return { worn = 1, best = 2 } end
    assertTrue(intel:SupportsTelemetry())
    assertEq(intel:GetUpgradeThreshold(), 0.05)

    -- Sanitization: caller attempting to pass carried=true must NEVER leak to FLB.GetGain
    local capturedOpts = nil
    local subCount = 0
    local fakeFLB = {
        version = 6,
        UPGRADE_GAIN = 0.25,
        GetGain = function(_, _, opts)
            capturedOpts = opts
            return 1.5, false
        end,
        ScoreItem = function(_, offHand)
            assertFalse(offHand, "ScoreItem must always pass false as 2nd arg")
            return 10.0, false
        end,
        GetWishList = function() return {} end,
        OnChanged = function() subCount = subCount + 1 end,
    }
    intel:SetAdapter({ flb = fakeFLB })
    assertEq(intel:GetVersion(), 6)
    assertEq(intel:GetUpgradeThreshold(), 0.25)

    local gain = intel:GetGain(1001, { specLine = 1, later = true, carried = true })
    assertEq(gain, 1.5)
    assertTrue(capturedOpts ~= nil and capturedOpts.later == true)
    assertEq(capturedOpts.carried, nil, "ItemIntel must strip carried before calling FLB.GetGain")

    local score = intel:ScoreItem(1001, 1)
    assertEq(score, 10.0)

    -- Idempotent Subscribe per FLB table identity
    local c1 = intel:Subscribe(function() end, function() end)
    local c2 = intel:Subscribe(function() end, function() end)
    assertTrue(c1 and c2)
    assertEq(subCount, 1, "Subscribe must only register once per FLB table identity")

    -- v4 degradation: available, no wish list, no telemetry
    intel:SetAdapter({ flb = { version = 4 } })
    assertTrue(intel:IsAvailable())
    assertFalse(intel:SupportsWishList())
    assertFalse(intel:SupportsTelemetry())
    assertEq(intel:GetUpgradeThreshold(), 0.05)

    intel:ResetAdapter()
end)

test("K3: Rich GetSources rep-gated vendor warning suppression and alternatives in Evaluator", function()
    resetEnvironment()
    local NS = loadAddon()

    local playerStanding = 5 -- Friendly (below Honored = 6)
    GetFactionInfoByID = function(factionID)
        if factionID == 529 then
            return "Argent Dawn", "desc", playerStanding
        end
        return nil
    end

    Mock.flbSources[1005] = {
        { type = "vendor", name = "Quartermaster Miranda", zone = "EPL", price = 20000, repFaction = 529, repStanding = 6 },
        { type = "drop", zone = "Stratholme", npc = "Barthilas", pct = 14.5 },
        { type = "quest", name = "A Worthy Cause", level = 40 },
        { type = "crafted", profession = "Blacksmithing", skill = 225, bop = true },
    }

    -- Rep-blocked: vendorPrice MUST be nil (no false ! badge), vendorRepBlocked = true
    local resBlocked = NS.Eval:EvaluateListings({
        { itemID = 1005, buyoutCopper = 60000, auctionID = 901, isEstimate = false },
    }, {})
    assertEq(#resBlocked, 1)
    assertEq(resBlocked[1].vendorPrice, nil, "Rep-blocked vendor must suppress vendorPrice warning")
    assertTrue(resBlocked[1].vendorRepBlocked, "vendorRepBlocked flag must be set")
    assertContains(resBlocked[1].vendorRepText, "Honored")
    assertContains(resBlocked[1].vendorRepText, "Argent Dawn")
    assertEq(#resBlocked[1].sourceAlternatives, 4)

    -- Now player hits Honored (6): vendorPrice becomes active (20000)!
    playerStanding = 6
    NS.ItemIntel:InvalidateCache()
    local resOpen = NS.Eval:EvaluateListings({
        { itemID = 1005, buyoutCopper = 60000, auctionID = 901, isEstimate = false },
    }, {})
    assertEq(resOpen[1].vendorPrice, 20000, "Accessible vendor must surface vendorPrice=20000")
    assertFalse(resOpen[1].vendorRepBlocked)
end)

test("K4: Multi-list and Account GetWishLists() preserving random-suffix itemString and addedBy alt tag", function()
    resetEnvironment()
    local NS = loadAddon()

    local bearLink = "|cff0070dd|Hitem:1002::::::777::40:::::|h[Breastplate of the Bear]|h|r"
    local bearStr = "item:1002::::::777::40:::::"
    local wrongSuffixLink = "|cff0070dd|Hitem:1002::::::888::40:::::|h[Breastplate of the Owl]|h|r"

    ForeverLevelingBiS_API.GetWishLists = function()
        return {
            {
                name = "Main Raid Prep",
                account = false,
                items = {
                    { id = 1002, itemString = bearStr },
                },
            },
            {
                name = "Shared BoE Finds",
                account = true,
                items = {
                    { id = 1003, by = "AltMage" },
                },
            },
        }
    end
    NS.ItemIntel:InvalidateWishList()

    local entries = NS.ItemIntel:GetWishListEntries()
    assertEq(#entries, 2)
    assertEq(entries[1].itemString, bearStr)
    assertEq(entries[1].listName, "Main Raid Prep")
    assertFalse(entries[1].isAccount)
    assertEq(entries[2].itemID, 1003)
    assertEq(entries[2].listName, "Shared BoE Finds")
    assertTrue(entries[2].isAccount)
    assertEq(entries[2].addedBy, "AltMage")

    -- Evaluator attaches wishList metadata and preserves isWishList compatibility
    local res = NS.Eval:EvaluateListings({
        { itemID = 1002, itemLink = bearLink, buyoutCopper = 20000, auctionID = 1 },
        { itemID = 1003, buyoutCopper = 30000, auctionID = 2 },
        { itemID = 1002, itemLink = wrongSuffixLink, buyoutCopper = 40000, auctionID = 3 },
    }, { dedupeByItem = false })
    assertEq(#res, 3)
    assertTrue(res[1].isWishList)
    assertEq(res[1].wishListName, "Main Raid Prep")
    assertFalse(res[1].wishListAccount)
    assertTrue(res[2].isWishList)
    assertEq(res[2].wishListName, "Shared BoE Finds")
    assertTrue(res[2].wishListAccount)
    assertEq(res[2].wishListBy, "AltMage")
end)

test("K5: Cached GetCharacterTelemetry() does not re-call GetTotals until invalidated or FLB_CHANGED", function()
    resetEnvironment()
    local NS = loadAddon()

    local totalsCalls = 0
    ForeverLevelingBiS_API.GetTotals = function(line)
        totalsCalls = totalsCalls + 1
        return { worn = 42 + line, best = 100 }
    end
    ForeverLevelingBiS_API.GetHit = function() return 4 end
    ForeverLevelingBiS_API.GetWeights = function() return { STR = 2.0, AGI = 1.5 }, { source = "default" } end
    NS.ItemIntel:InvalidateTelemetry()

    local t1 = NS.ItemIntel:GetCharacterTelemetry(1)
    local t2 = NS.ItemIntel:GetCharacterTelemetry(1)
    assertEq(totalsCalls, 1, "GetTotals must be cached per specLine")
    assertEq(t1.bisPercent, 43)
    assertEq(t2.hit, 4)
    assertEq(t2.weights.STR, 2.0)

    -- Different specLine queries once and caches separately
    local tLine2 = NS.ItemIntel:GetCharacterTelemetry(2)
    assertEq(totalsCalls, 2)
    assertEq(tLine2.bisPercent, 44)

    -- InvalidateTelemetry forces refresh
    NS.ItemIntel:InvalidateTelemetry()
    NS.ItemIntel:GetCharacterTelemetry(1)
    assertEq(totalsCalls, 3, "InvalidateTelemetry must trigger fresh GetTotals call")

    -- FLB_CHANGED clears telemetry cache via Subscribe hook
    for i = 1, #Mock.flbChangedListeners do Mock.flbChangedListeners[i]() end
    NS.ItemIntel:GetCharacterTelemetry(1)
    assertEq(totalsCalls, 4, "FLB_CHANGED must invalidate telemetry cache")
end)

-- L. Milestone 3: Core Ignore/Snapshots, Scanner Adapter/Replicate/WishList/PrePrune, Evaluator C7/Basket
test("L1: Core ignore/snooze (per-char persistence, alt isolation, session snooze, clear) and priceSnapshots cap (2000)", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Per-character ignore vs session snooze
    local key1001 = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }
    local link1002 = "|cff0070dd|Hitem:1002::::::123::40:::::|h[Tiger Chest]|h|r"
    local key1002 = { itemID = 1002, itemLevel = 44, itemSuffix = 123 }

    assertTrue(NS.IgnoreItem(key1001, false))
    assertTrue(NS.IgnoreItem(link1002, true)) -- session snooze by link
    assertTrue(NS.IsItemIgnored(key1001))
    assertTrue(NS.IsItemIgnored(key1002), "Ignoring by link (ilvl=0) must match itemKey with ilvl=44")
    assertTrue(NS.IgnoreItem(1003, false))
    assertTrue(NS.IsItemIgnored({ itemID = 1003, itemLevel = 45, itemSuffix = 0 }), "Ignoring numeric base itemID must match itemKey")

    local cnt = NS.GetIgnoredCount()
    assertEq(cnt.permanent, 2)
    assertEq(cnt.session, 1)

    -- Alt isolation: switching ForeverAuctionUpgradesCharDB keeps session snooze, isolates permanent ignores
    local mainChar = ForeverAuctionUpgradesCharDB
    ForeverAuctionUpgradesCharDB = {}
    assertFalse(NS.IsItemIgnored(key1001), "Alt must NOT inherit main's permanent ignore")
    assertTrue(NS.IsItemIgnored(key1002), "Session snooze stays active across alt swap in same session")
    ForeverAuctionUpgradesCharDB = mainChar
    assertTrue(NS.IsItemIgnored(key1001))

    -- Unignore & ClearIgnoredItems
    assertTrue(NS.UnignoreItem(1003))
    assertFalse(NS.IsItemIgnored(1003))
    assertEq(NS.ClearIgnoredItems(true), 1)
    assertFalse(NS.IsItemIgnored(key1002))
    assertTrue(NS.IsItemIgnored(key1001))
    assertEq(NS.ClearIgnoredItems(false), 1)
    assertFalse(NS.IsItemIgnored(key1001))

    -- Price snapshots: record, lookup, and 2000-entry cap (oldest-first eviction)
    assertEq(NS.GetPreviousPrice(key1001), nil)
    assertTrue(NS.RecordPriceSnapshot(key1001, 15000, 100))
    assertEq(NS.GetPreviousPrice(key1001), 15000)

    local snaps = ForeverAuctionUpgradesDB.priceSnapshots
    snaps["1001:42:0"] = nil
    for i = 1, 2003 do
        snaps[string.format("%d:40:0", 20000 + i)] = { p = 1000 + i, t = i, s = i }
    end
    assertTrue(NS.RecordPriceSnapshot({ itemID = 99999, itemLevel = 40, itemSuffix = 0 }, 7777, 5000))
    assertEq(NS.GetPreviousPrice({ itemID = 20001, itemLevel = 40, itemSuffix = 0 }), nil, "Oldest snapshot #1 must be evicted")
    assertEq(NS.GetPreviousPrice({ itemID = 20004, itemLevel = 40, itemSuffix = 0 }), nil, "Oldest snapshot #4 must be evicted")
    assertEq(NS.GetPreviousPrice({ itemID = 20005, itemLevel = 40, itemSuffix = 0 }), 1005, "Snapshot #5 must survive")
    assertEq(NS.GetPreviousPrice({ itemID = 99999, itemLevel = 40, itemSuffix = 0 }), 7777)
    local totalSnaps = 0
    for _ in pairs(snaps) do totalSnaps = totalSnaps + 1 end
    assertEq(totalSnaps, 2000, "priceSnapshots must stay capped at 2000")
end)

test("L2: Scanner:SetAdapter mock seam, browseTruncated (50 pages), and candidatesDropped (1000 cap)", function()
    resetEnvironment()
    local NS = loadAddon()

    local sentBrowse = 0
    local sentMore = 0
    local fakeAH = {
        IsThrottledMessageSystemReady = function() return true end,
        SendBrowseQuery = function() sentBrowse = sentBrowse + 1 end,
        RequestMoreBrowseResults = function() sentMore = sentMore + 1 end,
        HasFullBrowseResults = function() return false end,
        GetBrowseResults = function() return {} end,
        SendSearchQuery = function() end,
        MakeItemKey = function(id, ilvl, suffix) return { itemID = id, itemLevel = ilvl or 0, itemSuffix = suffix or 0, battlePetSpeciesID = 0 } end,
    }
    NS.Scanner:SetAdapter({ C_AuctionHouse = fakeAH })

    -- 1) 50 browse pages with HasFullBrowseResults=false sets browseTruncated=true
    assertTrue(NS.Scanner:StartBrowseScan({}, nil, function() end))
    assertEq(sentBrowse, 1)
    for page = 1, 50 do
        NS.Scanner:HandleEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", {
            { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 10000 + page, totalQuantity = 1 },
        })
    end
    assertFalse(NS.Scanner:IsScanning())
    assertEq(sentMore, 49, "Should request 49 more pages after initial page 1 (50 total)")
    assertTrue(NS.Scanner:GetLastScanStats().browseTruncated, "browseTruncated must be true after 50 pages with hasFull=false")

    -- 2) 1002 distinct suffix candidates drops 2 past MAX_DETAIL_CANDIDATES=1000
    fakeAH.HasFullBrowseResults = function() return true end
    local batch = {}
    for i = 1, 1002 do
        batch[i] = { itemKey = { itemID = 1002, itemLevel = 44, itemSuffix = 1000 + i }, minPrice = 5000 + i, totalQuantity = 1 }
    end
    assertTrue(NS.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function() end))
    NS.Scanner:HandleEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", batch)
    local st = NS.Scanner:GetLastScanStats()
    assertEq(st.detailQueued, 1000)
    assertEq(st.candidatesDropped, 2, "Should record 2 dropped candidates past 1000 cap")
    NS.Scanner:Cancel()
    NS.Scanner:ResetAdapter()
end)

test("L3: Scanner cross-scan prePruneGainCache numeric gain caching & FLB_CHANGED invalidation", function()
    resetEnvironment()
    local NS = loadAddon()

    local getGainCalls = 0
    local origGetGain = ForeverLevelingBiS_API.GetGain
    ForeverLevelingBiS_API.GetGain = function(linkOrID, line, opts)
        getGainCalls = getGainCalls + 1
        if linkOrID == 5001 then
            return nil, false
        end
        return origGetGain(linkOrID, line, opts)
    end
    NS.ItemIntel:InvalidateCache()
    NS.Scanner:InvalidatePrePruneCache()

    local kPrune = { itemID = 5001, itemLevel = 40, itemSuffix = 901 }
    Mock.browseResults = { { itemKey = kPrune, minPrice = 5000, totalQuantity = 1 } }
    Mock.hasFullBrowse = true

    -- Scan 1 calls FLB.GetGain once and prunes 5001
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(getGainCalls, 1)
    assertEq(NS.Scanner:GetLastScanStats().prunedByFLB, 1)

    -- Scan 2 hits cross-scan prePruneGainCache -> 0 extra FLB.GetGain calls
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(getGainCalls, 1, "Second scan must reuse cross-scan prePruneGainCache")
    assertEq(NS.Scanner:GetLastScanStats().prunedByFLB, 1)

    -- FLB_CHANGED invalidates both ItemIntel and Scanner prePruneGainCache -> re-queries once
    for i = 1, #Mock.flbChangedListeners do Mock.flbChangedListeners[i]() end
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assertEq(getGainCalls, 2, "FLB_CHANGED must invalidate prePruneGainCache")
end)

test("L4: Scanner StartWishListScan preserves random-suffix itemString, bypassFilters, and lastWishListSummary", function()
    resetEnvironment()
    local NS = loadAddon()

    local bearStr = "item:1002::::::777::40:::::"
    local bearLink = "|cff0070dd|H" .. bearStr .. "|h[Breastplate of the Bear]|h|r"
    ForeverLevelingBiS_API.GetWishLists = function()
        return {
            {
                name = "Main List",
                account = false,
                items = {
                    { id = 1002, itemString = bearStr },
                    { id = 1003 },
                },
            },
            {
                name = "Alt Shared",
                account = true,
                items = {
                    { id = 1008, by = "AltPriest" },
                },
            },
        }
    end

    Mock.itemSearchResults["1002:777"] = {
        { itemKey = { itemID = 1002, itemLevel = 0, itemSuffix = 777 }, itemLink = bearLink, buyoutAmount = 15000, auctionID = 1, quantity = 1 },
    }
    Mock.itemSearchResults["1003:0"] = {
        { itemKey = { itemID = 1003, itemLevel = 0, itemSuffix = 0 }, itemLink = Mock.items[1003].link, buyoutAmount = 90000, auctionID = 2, quantity = 1 },
    }
    Mock.itemSearchResults["1008:0"] = {}

    local gotListings, gotSummary
    -- Pass strict slot/budget filters that would normally hide 1002/1003; bypassFilters=true keeps them visible
    assertTrue(NS.Scanner:StartWishListScan({
        slotFilter = "HEAD",
        minQuality = 4,
        maxBudgetCopper = 50000,
        bypassFilters = true,
    }, nil, function(listings, aborted, summary)
        assertFalse(aborted)
        gotListings = listings
        gotSummary = summary
    end))

    -- Deliver all 3 queries
    assertEq(Mock.searchQueries[1].itemKey.itemID, 1002)
    assertEq(Mock.searchQueries[1].itemKey.itemSuffix, 777, "Wish List scan must preserve random suffix from itemString")
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", Mock.searchQueries[1].itemKey)

    assertEq(Mock.searchQueries[2].itemKey.itemID, 1003)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", Mock.searchQueries[2].itemKey)

    assertEq(Mock.searchQueries[3].itemKey.itemID, 1008)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", Mock.searchQueries[3].itemKey)

    assertEq(#gotListings, 2, "bypassFilters=true must keep both listed wish-list items including over-budget 1003")
    assertEq(gotSummary.total, 3)
    assertEq(gotSummary.listed, 1, "1002 (15000 <= 50000) is listed")
    assertEq(gotSummary.overBudget, 1, "1003 (90000 > 50000) is overBudget")
    assertEq(gotSummary.notListed, 1, "1008 has no active listings")

    local stored = NS.Scanner:GetLastWishListSummary()
    assertEq(stored.total, 3)
    assertEq(stored.entries[3].addedBy, "AltPriest")
    assertTrue(stored.entries[3].isAccount)
end)

test("L5: Scanner TryReadReplicateSnapshot reads full-scan snapshot with zero SendBrowseQuery calls", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Missing API returns nil, reason
    local miss, missReason = NS.Scanner:TryReadReplicateSnapshot({})
    assertEq(miss, nil)
    assertEq(missReason, "replicate_unavailable")

    -- Empty snapshot returns nil, replicate_empty
    local repItems = {}
    local adapter = {
        GetNumReplicateItems = function() return #repItems end,
        GetReplicateItemInfo = function(idx)
            local r = repItems[idx + 1]
            if not r then return nil end
            return r.name, nil, r.count, r.quality, true, r.level, nil, 0, 0, r.buyout, r.bid, nil, nil, nil, nil, r.saleStatus, r.itemID, true
        end,
        GetReplicateItemLink = function(idx)
            local r = repItems[idx + 1]
            return r and r.link or nil
        end,
    }
    NS.Scanner:SetAdapter(adapter)
    local empty, emptyReason = NS.Scanner:TryReadReplicateSnapshot({})
    assertEq(empty, nil)
    assertEq(emptyReason, "replicate_empty")

    -- Populated snapshot filters by budget, quality, level, slot, and sold status
    repItems = {
        { name = "Good Helm", count = 1, quality = 2, level = 37, buyout = 15000, bid = 10000, saleStatus = 0, itemID = 1001, link = Mock.items[1001].link },
        { name = "Too Expensive", count = 1, quality = 2, level = 37, buyout = 90000, bid = 80000, saleStatus = 0, itemID = 1001, link = Mock.items[1001].link },
        { name = "Sold Item", count = 1, quality = 2, level = 37, buyout = 10000, bid = 10000, saleStatus = 1, itemID = 1001, link = Mock.items[1001].link },
        { name = "Wrong Slot", count = 1, quality = 3, level = 39, buyout = 12000, bid = 10000, saleStatus = 0, itemID = 1002, link = Mock.items[1002].link },
    }
    local listings, meta = NS.Scanner:TryReadReplicateSnapshot({
        maxBudgetCopper = 50000,
        minQuality = 2,
        minLevel = 30,
        maxLevel = 40,
        slotFilter = "HEAD",
    })
    assertEq(#Mock.browseQueries, 0, "TryReadReplicateSnapshot must never send SendBrowseQuery")
    assertEq(#listings, 1)
    assertEq(listings[1].itemID, 1001)
    assertEq(listings[1].buyoutCopper, 15000)
    assertTrue(listings[1].fromReplicate)
    assertEq(meta.totalReplicate, 4)
    assertEq(meta.matched, 1)
    assertEq(meta.source, "replicate")

    NS.Scanner:ResetAdapter()
end)

test("L6: Evaluator persistent per-epoch memoization, normalized dedupe across uniqueIDs/nil links, and ignore filter", function()
    resetEnvironment()
    local NS = loadAddon()

    Mock.getItemInfoCalls = 0
    Mock.flbGetGainCalls = {}

    local raw = {
        { itemID = 1001, buyoutCopper = 20000, auctionID = 1, isEstimate = false },
    }
    local r1 = NS.Eval:EvaluateListings(raw, { specLine = 1 })
    assertEq(#r1, 1)
    local info1 = Mock.getItemInfoCalls
    local gain1 = #Mock.flbGetGainCalls

    -- Re-evaluating within same epoch skips duplicate GetItemInfo and FLB.GetGain calls
    local r2 = NS.Eval:EvaluateListings(raw, { specLine = 1 })
    assertEq(#r2, 1)
    assertEq(Mock.getItemInfoCalls, info1, "ItemInfo must be memoized across calls in same epoch")
    assertEq(#Mock.flbGetGainCalls, gain1, "FLB.GetGain must be memoized across calls in same epoch")

    -- InvalidateCache forces fresh lookup
    NS.Eval:InvalidateCache()
    NS.Eval:EvaluateListings(raw, { specLine = 1 })
    assertTrue(Mock.getItemInfoCalls > info1, "InvalidateCache must clear ItemInfo cache")

    -- Normalized dedupe across differing seller uniqueIDs AND nil link
    local linkA = "|cff1eff00|Hitem:1001::::::0:111111:40:::::|h[Savage Iron Helm]|h|r"
    local linkB = "|cff1eff00|Hitem:1001::::::0:222222:40:::::|h[Savage Iron Helm]|h|r"
    local deduped = NS.Eval:EvaluateListings({
        { itemID = 1001, itemLink = linkA, buyoutCopper = 25000, auctionID = 10, isEstimate = false },
        { itemID = 1001, itemLink = linkB, buyoutCopper = 15000, auctionID = 11, isEstimate = false },
        { itemID = 1001, itemLink = nil, buyoutCopper = 15000, auctionID = nil, isEstimate = true },
    }, { dedupeByItem = true })
    assertEq(#deduped, 1, "Listings with different uniqueIDs or nil links must dedupe to 1")
    assertEq(deduped[1].buyoutCopper, 15000)
    assertEq(deduped[1].auctionID, 11)

    -- Ignore filter excludes ignored item unless includeIgnored=true
    NS.IgnoreItem(1001, false)
    local filtered, _, stats = NS.Eval:EvaluateListings(raw, {})
    assertEq(#filtered, 0)
    assertEq(stats.filteredByIgnore, 1)
    local included = NS.Eval:EvaluateListings(raw, { includeIgnored = true })
    assertEq(#included, 1)
end)

test("L7: Evaluator equipped comparison, multiSpec specGains + isBestForSlot, Auctionator marketDeltaPct, and session priceDeltaCopper", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Equipped head link exists; ring slot 11 is empty
    GetInventoryItemLink = function(_, slotID)
        if slotID == 1 then
            return "|cff1eff00|Hitem:1006::::::::40:::::|h[Old Helm]|h|r"
        end
        return nil
    end

    -- Soft Auctionator.API.v1
    Auctionator = {
        API = {
            v1 = {
                GetAuctionPriceByItemLink = function(_, link)
                    if link == Mock.items[1001].link then return 20000 end
                    return nil
                end,
                GetAuctionAgeByItemLink = function(_, link)
                    if link == Mock.items[1001].link then return 2 end
                    return nil
                end,
            },
        },
    }

    -- Record previous scan snapshot for 1001 at 18000c
    NS.RecordPriceSnapshot({ itemID = 1001, itemLevel = 0, itemSuffix = 0 }, 18000, 100)

    local res = NS.Eval:EvaluateListings({
        { itemID = 1001, itemLink = Mock.items[1001].link, buyoutCopper = 13000, auctionID = 1, isEstimate = false },
        { itemID = 1008, itemLink = Mock.items[1008].link, buyoutCopper = 50000, auctionID = 2, isEstimate = false },
    }, { multiSpec = true, sortMode = "PRICE" })

    assertEq(#res, 2)
    -- 1001: equipped, -35% vs Auctionator 20000c, -5000c vs previous 18000c, 2 specGains, isBestForSlot
    local helm = res[1]
    assertEq(helm.itemID, 1001)
    assertFalse(helm.isEmptySlot)
    assertTrue(helm.equippedLink ~= nil)
    assertEq(helm.marketPriceCopper, 20000)
    assertEq(helm.marketDeltaPct, -35)
    assertEq(helm.marketAgeDays, 2)
    assertEq(helm.prevPriceCopper, 18000)
    assertEq(helm.priceDeltaCopper, -5000)
    assertEq(#helm.specGains, 2)
    assertEq(helm.specGains[1].gain, 2.0)
    assertEq(helm.specGains[2].gain, 1.0)
    assertTrue(helm.isBestForSlot)
    assertTrue(helm.bestSlotSpecs[1] and helm.bestSlotSpecs[2])

    -- 1008: empty ring slot
    local ring = res[2]
    assertTrue(ring.isEmptySlot)
    assertEq(ring.equippedLink, nil)

    -- RecordScanSnapshots updates stored price
    assertEq(NS.Eval:RecordScanSnapshots(res, 200), 2)
    assertEq(NS.GetPreviousPrice({ itemID = 1001, itemLevel = 0, itemSuffix = 0 }), 13000)

    Auctionator = nil
end)

test("L8: Evaluator:ComputeUpgradeBasket greedy solver (single slot, dual rings/trinkets, 2H vs MH/OH conflict, budget, dedupe)", function()
    resetEnvironment()
    local NS = loadAddon()

    local candidates = {
        -- High gain/copper 2H weapon (10 / 2000 = 0.005)
        { itemID = 1, equipLoc = "INVTYPE_2HWEAPON", gain = 10, buyoutCopper = 2000, auctionID = 1, name = "Big 2H" },
        -- MH (4 / 1500 = 0.0026) and OH (3 / 1000 = 0.003) -> blocked by 2H!
        { itemID = 2, equipLoc = "INVTYPE_WEAPONMAINHAND", gain = 4, buyoutCopper = 1500, auctionID = 2, name = "MH Sword" },
        { itemID = 3, equipLoc = "INVTYPE_SHIELD", gain = 3, buyoutCopper = 1000, auctionID = 3, name = "Shield" },
        -- Two competing helms (single slot: only best ratio chosen)
        { itemID = 4, equipLoc = "INVTYPE_HEAD", gain = 5, buyoutCopper = 1000, auctionID = 4, name = "Helm A" },
        { itemID = 5, equipLoc = "INVTYPE_HEAD", gain = 8, buyoutCopper = 4000, auctionID = 5, name = "Helm B" },
        -- Three rings (dual slot cap = 2, and duplicate itemID 6 skipped by dedupe)
        { itemID = 6, equipLoc = "INVTYPE_FINGER", gain = 4, buyoutCopper = 1000, auctionID = 6, name = "Ring A" },
        { itemID = 6, equipLoc = "INVTYPE_FINGER", gain = 4, buyoutCopper = 1100, auctionID = 7, name = "Ring A dup" },
        { itemID = 7, equipLoc = "INVTYPE_FINGER", gain = 3, buyoutCopper = 1000, auctionID = 8, name = "Ring B" },
        { itemID = 8, equipLoc = "INVTYPE_FINGER", gain = 2, buyoutCopper = 1000, auctionID = 9, name = "Ring C" },
        -- Expensive boots that blow remaining budget
        { itemID = 9, equipLoc = "INVTYPE_FEET", gain = 6, buyoutCopper = 5000, auctionID = 10, name = "Pricey Boots" },
    }

    local basket = NS.Eval:ComputeUpgradeBasket(candidates, 5500)
    -- Expected picks by ratio DESC:
    -- 1. Big 2H (0.005, 2000c) -> total 2000, blocks MH & Shield
    -- 2. Helm A (0.005, 1000c) -> total 3000, blocks Helm B
    -- 3. Ring A (0.004, 1000c) -> total 4000, ring count 1
    --    Ring A dup skipped (same itemID)
    -- 4. Ring B (0.003, 1000c) -> total 5000, ring count 2 (blocks Ring C)
    --    Pricey Boots skipped (5000 > 500 remaining)
    assertEq(#basket.items, 4)
    assertEq(basket.totalCost, 5000)
    assertEq(basket.totalGain, 22)
    assertEq(basket.remainingBudget, 500)

    local pickedIDs = {}
    for i = 1, #basket.items do
        pickedIDs[basket.items[i].itemID] = true
    end
    assertTrue(pickedIDs[1] and pickedIDs[4] and pickedIDs[6] and pickedIDs[7])
    assertFalse(pickedIDs[2] or pickedIDs[3], "2H must block MH and Shield")
    assertFalse(pickedIDs[5], "Single HEAD slot must pick only one helm")
    assertFalse(pickedIDs[8], "Dual FINGER slot must cap at 2 rings")
    assertFalse(pickedIDs[9], "Over-budget boots must be skipped")
end)

-- M. Milestone 4: PurchaseFlow (C3) & Session (C6) deep modules & UI integration
test("M1: PurchaseFlow.ItemKeysMatch canonical matching, FocusInAuctionHouse sort, and double-buy guard", function()
    resetEnvironment()
    local NS = loadAddon()
    local pf = NS.PurchaseFlow

    -- Canonical ItemKeysMatch works with both dot and colon syntax
    assertTrue(pf.ItemKeysMatch({ itemID = 1002, itemSuffix = 123, itemLevel = 44 }, { itemID = 1002, itemSuffix = 123, itemLevel = 44 }))
    assertTrue(pf:ItemKeysMatch({ itemID = 1002, itemSuffix = 123, itemLevel = 0 }, { itemID = 1002, itemSuffix = 123, itemLevel = 44 }), "Zero itemLevel acts as wildcard")
    assertFalse(pf.ItemKeysMatch({ itemID = 1002, itemSuffix = 123, itemLevel = 40 }, { itemID = 1002, itemSuffix = 123, itemLevel = 44 }), "Mismatched positive itemLevels must NOT match")
    assertFalse(pf.ItemKeysMatch({ itemID = 1002, itemSuffix = 123 }, { itemID = 1002, itemSuffix = 124 }))

    -- FocusInAuctionHouse passes explicit ascending Buyout sort (not empty {})
    Mock.searchQueries = {}
    local ok = pf:FocusInAuctionHouse({ itemKey = { itemID = 1001, itemSuffix = 0 } })
    assertTrue(ok)
    assertEq(#Mock.searchQueries, 1)
    assertTrue(#Mock.searchQueries[1].sorts >= 1, "FocusInAuctionHouse must send explicit ascending sort")
    assertEq(Mock.searchQueries[1].sorts[1].sortOrder, Enum.AuctionHouseSortOrder.Buyout)
    assertFalse(Mock.searchQueries[1].sorts[1].reverseSort)

    -- Double-buy guard helpers
    pf:ResetPurchased()
    assertFalse(pf:IsPurchased(500))
    assertTrue(pf:MarkPurchased(500))
    assertTrue(pf:IsPurchased(500))
    pf:ResetPurchased()
    assertFalse(pf:IsPurchased(500))
end)

test("M2: PurchaseFlow:ResolveRow structured outcomes (exact, over_budget, missing) and alternate listings", function()
    resetEnvironment()
    local NS = loadAddon()
    local pf = NS.PurchaseFlow
    pf:ResetPurchased()
    AuctionHouseFrame:Show()

    local estRow = { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, itemID = 1001, name = "Savage Iron Helm", isEstimate = true }

    -- 1) Exact with multiple listings
    Mock.itemSearchResults[1001] = {
        { itemKey = estRow.itemKey, itemLink = Mock.items[1001].link, buyoutAmount = 30000, auctionID = 101, quantity = 1 },
        { itemKey = estRow.itemKey, itemLink = Mock.items[1001].link, buyoutAmount = 20000, auctionID = 102, quantity = 1 },
    }
    local outExact
    assertTrue(pf:ResolveRow(estRow, { maxBudgetCopper = 50000, onResult = function(o) outExact = o end }))
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", estRow.itemKey)
    assertEq(outExact.status, "exact")
    assertEq(outExact.buyoutCopper, 20000)
    assertEq(outExact.row.auctionID, 102)
    assertEq(#outExact.listings, 2, "ResolveRow must preserve alternate listings")

    -- 2) Over budget (fixes lying status bug!)
    local outOver
    assertTrue(pf:ResolveRow(estRow, { maxBudgetCopper = 15000, onResult = function(o) outOver = o end }))
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", estRow.itemKey)
    assertEq(outOver.status, "over_budget")
    assertEq(outOver.buyoutCopper, 20000)
    assertContains(outOver.message, "over your budget")

    -- 3) Missing (all listings already purchased or absent)
    pf:MarkPurchased(101)
    pf:MarkPurchased(102)
    local outMissing
    assertTrue(pf:ResolveRow(estRow, { maxBudgetCopper = 50000, onResult = function(o) outMissing = o end }))
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", estRow.itemKey)
    assertEq(outMissing.status, "missing")
    pf:ResetPurchased()
end)

test("M3: PurchaseFlow:RequestBuy confirmation-gated flow with injected adapter & double-buy prevention", function()
    resetEnvironment()
    local NS = loadAddon()
    local pf = NS.PurchaseFlow
    pf:ResetPurchased()

    local bids = {}
    local popups = {}
    local dialogs = {}
    local purchasedLog = {}
    local errorsLog = {}
    local ahOpen = true

    pf:SetAdapter({
        C_AuctionHouse = {
            PlaceBid = function(id, amt) table.insert(bids, { id = id, amt = amt }) end,
        },
        StaticPopupDialogs = dialogs,
        StaticPopup_Show = function(which, t1, t2, data)
            table.insert(popups, { which = which, data = data })
        end,
        isAuctionHouseOpen = function() return ahOpen end,
    })

    local row = { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, name = "Helm", auctionID = 777, buyoutCopper = 25000, isEstimate = false }

    -- RequestBuy shows confirmation popup, NEVER calls PlaceBid
    local ok = pf:RequestBuy(row, {
        onPurchased = function(id) table.insert(purchasedLog, id) end,
        onError = function(msg) table.insert(errorsLog, msg) end,
    })
    assertTrue(ok)
    assertEq(#popups, 1)
    assertEq(#bids, 0, "RequestBuy must never call PlaceBid")

    -- Clicking Accept inside OnAccept executes PlaceBid once and marks purchased
    local popupDef = dialogs[pf.POPUP_KEY]
    popupDef.OnAccept({}, popups[1].data)
    assertEq(#bids, 1)
    assertEq(bids[1].id, 777)
    assertEq(bids[1].amt, 25000)
    assertEq(purchasedLog[1], 777)
    assertTrue(pf:IsPurchased(777))

    -- Re-requesting buy on same auctionID is blocked
    local okDup, errDup = pf:RequestBuy(row, {})
    assertFalse(okDup)
    assertContains(errDup, "already purchased")

    -- Even calling OnAccept again is blocked by double-buy guard
    popupDef.OnAccept({}, popups[1].data)
    assertEq(#bids, 1)

    pf:ResetAdapter()
    pf:ResetPurchased()
end)

test("M4: Session stale-filter hints, RemovePurchasedAuction, ReplaceExactListing(dedupe=false), and HandleFLBChanged", function()
    resetEnvironment()
    local NS = loadAddon()
    local ses = NS.Session
    ses:Reset()

    -- Stale-filter drift detection
    ses:CaptureScanFilters({ slotFilter = "HEAD", minQuality = 3, lookAheadLevels = 0, minLevel = 30, maxLevel = 40, maxBudgetCopper = 50000, specLine = 1, scanMode = "BALANCED" })
    assertEq(ses:GetStaleFilterHint({ slotFilter = "HEAD", minQuality = 3, lookAheadLevels = 0, minLevel = 30, maxLevel = 40, maxBudgetCopper = 50000, specLine = 1, scanMode = "BALANCED" }), nil)
    local hint = ses:GetStaleFilterHint({ slotFilter = "ALL", minQuality = 2, lookAheadLevels = 0, minLevel = 30, maxLevel = 40, maxBudgetCopper = 50000, specLine = 1, scanMode = "BALANCED" })
    assertTrue(hint ~= nil and #hint > 0, "Widening slotFilter and lowering minQuality must produce stale-filter hint")

    -- ReplaceExactListing with dedupeByItem=false preserves alternate listings
    local estA = { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 20000, auctionID = nil, isEstimate = true }
    local otherB = { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 30000, auctionID = 802, isEstimate = false }
    ses:SetRawListings({ estA, otherB })
    local resolvedA = { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 19000, auctionID = 801, isEstimate = false }
    ses:ReplaceExactListing(estA, resolvedA, { dedupeByItem = false })
    assertEq(#ses:GetRawListings(), 2, "dedupeByItem=false must preserve alternate listing 802")

    -- RemovePurchasedAuction removes only matching auctionID
    ses:RemovePurchasedAuction(801)
    assertEq(#ses:GetRawListings(), 1)
    assertEq(ses:GetRawListings()[1].auctionID, 802)

    -- HandleFLBChanged invalidates caches and re-evaluates without rescanning
    local beforeBrowse = #Mock.browseQueries
    Mock.flbGains[1001].gain = 9.0
    ses:HandleFLBChanged()
    assertEq(#Mock.browseQueries, beforeBrowse)
    assertEq(ses:GetResults()[1].gain, 9.0)
end)

test("M5: Session:StartBrowseScan opportunistic replicate reuse, fallback, snapshot recording, and deduped alerts", function()
    resetEnvironment()
    local NS = loadAddon()
    local ses = NS.Session
    ses:Reset()

    local sounds = 0
    local chats = {}
    ses:SetAdapter({
        PlaySound = function() sounds = sounds + 1 end,
        SOUNDKIT = { READY_CHECK = 1234 },
        chatFrame = { AddMessage = function(_, msg) table.insert(chats, msg) end },
    })

    -- Populate replicate snapshot containing wish-listed item 1003 (gain=+10)
    local repItems = {
        { name = "Greatsword", count = 1, quality = 3, level = 40, buyout = 25000, bid = 20000, saleStatus = 0, itemID = 1003, link = Mock.items[1003].link },
    }
    NS.Scanner:SetAdapter({
        GetNumReplicateItems = function() return #repItems end,
        GetReplicateItemInfo = function(idx)
            local r = repItems[idx + 1]
            return r.name, nil, r.count, r.quality, true, r.level, nil, 0, 0, r.buyout, r.bid, nil, nil, nil, nil, r.saleStatus, r.itemID, true
        end,
        GetReplicateItemLink = function(idx) return repItems[idx + 1].link end,
    })

    NS.SetOption("reuseReplicate", true)
    NS.SetOption("bargainAlerts", true)
    assertTrue(ses:StartBrowseScan({ minQuality = 2, minLevel = 30, maxLevel = 40 }))
    assertEq(#Mock.browseQueries, 0, "Replicate reuse must avoid SendBrowseQuery")
    assertEq(#ses:GetResults(), 1)
    assertEq(ses:GetResults()[1].itemID, 1003)
    assertEq(NS.GetPreviousPrice({ itemID = 1003, itemLevel = 0, itemSuffix = 0 }), 25000, "Completed scan must record price snapshot")
    assertEq(sounds, 1, "Wish-list hit should trigger bargain alert sound once")
    assertTrue(#chats >= 1)

    -- 2nd scan with same item does NOT spam alert again (session-deduped)
    assertTrue(ses:StartBrowseScan({ minQuality = 2, minLevel = 30, maxLevel = 40 }))
    assertEq(sounds, 1, "Alert must be deduped per session")

    -- When replicate unavailable, falls back seamlessly to 2-stage SendBrowseQuery
    NS.Scanner:ResetAdapter()
    assertTrue(ses:StartBrowseScan({ minQuality = 2, minLevel = 30, maxLevel = 40 }))
    assertEq(#Mock.browseQueries, 1, "Must fall back to SendBrowseQuery when replicate unavailable")
    ses:CancelScan()
    ses:ResetAdapter()
end)

test("M6: Session:ExportToAuctionator soft integration and UI end-to-end purchase pruning", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Graceful when Auctionator is absent
    Auctionator = nil
    local okMiss, errMiss = NS.Session:ExportToAuctionator({ { name = "Sword" } }, "FAU")
    assertFalse(okMiss)
    assertTrue(type(errMiss) == "string" and #errMiss > 0)

    -- Soft MultiSearchExact integration
    local exported = nil
    Auctionator = {
        API = {
            v1 = {
                MultiSearchExact = function(listName, names)
                    exported = { listName = listName, names = names }
                end,
            },
        },
    }
    local okExp, countExp = NS.Session:ExportToAuctionator({
        { name = "Savage Iron Helm" },
        { name = "Savage Iron Helm" },
        { name = "Greatsword of Valor" },
    }, "FAU Upgrades")
    assertTrue(okExp)
    assertEq(countExp, 2, "Export should dedupe item names")
    assertEq(exported.listName, "FAU Upgrades")
    Auctionator = nil

    -- UI end-to-end: buying via popup OnAccept removes purchased auction from UI.results
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    NS.PurchaseFlow:ResetPurchased()
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 12000, auctionID = 9991, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 1)
    assertTrue(NS.UI:RequestBuy(NS.UI.results[1]))
    local popupDef = StaticPopupDialogs[NS.PurchaseFlow.POPUP_KEY]
    popupDef.OnAccept({}, Mock.popupsShown[#Mock.popupsShown].data)
    assertEq(#NS.UI.results, 0, "Purchased auction must be removed from UI.results after OnAccept")
    assertTrue(NS.PurchaseFlow:IsPurchased(9991))
    NS.PurchaseFlow:ResetPurchased()
end)

-- ============================================================================
-- N. Milestone 5: FilterMenu (C8), Visibility Seam (C9) & Rich UX Features
-- ============================================================================

test("N1: C8 data-driven FilterMenu seam and deletion of dead Cycle* helpers", function()
    resetEnvironment()
    local NS = loadAddon()

    assertTrue(NS.UI.CycleSpecLine == nil, "CycleSpecLine must be deleted")
    assertTrue(NS.UI.CycleLookAhead == nil, "CycleLookAhead must be deleted")
    assertTrue(NS.UI.CycleQuality == nil, "CycleQuality must be deleted")
    assertTrue(NS.UI.CycleSlotFilter == nil, "CycleSlotFilter must be deleted")

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    NS.UI:UpdateAllFilterButtons()
    assertContains(NS.UI.slotButton:GetText(), "All Slots")
    assertContains(NS.UI.qualityButton:GetText(), "Uncommon+")
    assertContains(NS.UI.lookAheadButton:GetText(), "+0 lvls")
    assertContains(NS.UI.scanModeButton:GetText(), "Balanced")
    assertContains(NS.UI.depthButton:GetText(), "All")

    NS.UI:SelectFilterValue("slotFilter", "CHEST")
    assertEq(NS.GetOption("slotFilter"), "CHEST")
    assertEq(NS.UI.slotButton:GetText(), "Slot: Chest")

    NS.UI:SelectFilterValue("scanMode", "FAST")
    assertFalse(NS.UI.depthButton:IsEnabled(), "FAST mode disables depth button via unified FilterMenu")
    assertFalse(NS.UI:OpenFilterDropdown("detailLimit"), "Disabled depth dropdown must not open in FAST mode")

    NS.UI:SelectFilterValue("scanMode", "EXACT")
    NS.UI:SelectFilterValue("detailLimit", 80)
    assertTrue(NS.UI.depthButton:IsEnabled())
    assertEq(NS.UI.depthButton:GetText(), "Depth: 80")
end)

test("N2: C9 unified Panel Visibility seam and pure Minimap adapter", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Missing DB fallback in Core.lua guarantees GetMinimapDB always returns a table
    local origDB = ForeverAuctionUpgradesDB
    ForeverAuctionUpgradesDB = nil
    local fallback = NS.GetMinimapDB()
    assertTrue(type(fallback) == "table", "NS.GetMinimapDB must return fallback table when DB absent")
    ForeverAuctionUpgradesDB = origDB

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertTrue(NS.UI:IsAuctionHouseOpen())

    -- SetPanelOpen persists panelOpen option consistently
    NS.UI:SetPanelOpen(false)
    assertEq(NS.GetOption("panelOpen"), false)
    assertFalse(NS.UI.panel:IsShown())

    -- RequestScanFromLauncher re-opens panel, persists panelOpen=true, and starts scan
    local ok = NS.UI:RequestScanFromLauncher()
    assertTrue(ok)
    assertEq(NS.GetOption("panelOpen"), true)
    assertTrue(NS.UI.panel:IsShown())
    assertTrue(NS.Scanner:IsScanning())
    NS.Scanner:Cancel()
end)

test("N3: Narrow-screen docking avoids AH overlap and reopen button supports drag positioning", function()
    resetEnvironment()
    local NS = loadAddon()

    local origGetWidth = UIParent.GetWidth
    local origGetRight = AuctionHouseFrame.GetRight
    local origGetLeft = AuctionHouseFrame.GetLeft

    -- Case 1: Plenty of room on right -> scale 1.0, dock RIGHT
    UIParent.GetWidth = function() return 1920 end
    AuctionHouseFrame.GetRight = function() return 900 end
    AuctionHouseFrame.GetLeft = function() return 100 end
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertEq(NS.UI.dockSide, "RIGHT")
    assertEq(NS.UI.panelScale, 1.0)

    -- Case 2: Tight right side (450px avail) -> still RIGHT but auto-scaled below 1.0
    UIParent.GetWidth = function() return 1280 end
    AuctionHouseFrame.GetRight = function() return 822 end
    AuctionHouseFrame.GetLeft = function() return 20 end
    NS.UI:UpdateDocking()
    assertEq(NS.UI.dockSide, "RIGHT")
    assertTrue(NS.UI.panelScale < 1.0 and NS.UI.panelScale >= 0.65, "Narrow right edge should scale down panel")

    -- Case 3: No room on right, room on left -> dock LEFT
    UIParent.GetWidth = function() return 1280 end
    AuctionHouseFrame.GetRight = function() return 1250 end
    AuctionHouseFrame.GetLeft = function() return 450 end
    NS.UI:UpdateDocking()
    assertEq(NS.UI.dockSide, "LEFT")

    -- Draggable reopen button saves offset on DragStop and ignores accidental OnClick after drag
    NS.UI:SetPanelOpen(false)
    assertTrue(NS.UI.reopenButton:IsShown())
    NS.UI.reopenButton.GetPoint = function() return "CENTER", UIParent, "CENTER", 120, -40 end
    NS.UI.reopenButton:GetScript("OnDragStart")(NS.UI.reopenButton)
    NS.UI.reopenButton:GetScript("OnDragStop")(NS.UI.reopenButton)
    assertTrue(NS.UI.reopenOffset ~= nil and NS.UI.reopenOffset.x == 120 and NS.UI.reopenOffset.y == -40)
    NS.UI.reopenButton:GetScript("OnClick")(NS.UI.reopenButton)
    assertFalse(NS.UI.panel:IsShown(), "Click immediately after drag must not open panel")
    NS.UI.reopenButton:GetScript("OnClick")(NS.UI.reopenButton)
    assertTrue(NS.UI.panel:IsShown(), "Normal click after drag opens panel")

    UIParent.GetWidth = origGetWidth
    AuctionHouseFrame.GetRight = origGetRight
    AuctionHouseFrame.GetLeft = origGetLeft
end)

test("N4: Row click modifiers (Shift chat link, Ctrl dress-up, Right-click ignore, Shift+Right snooze)", function()
    resetEnvironment()
    local NS = loadAddon()

    local origShift = IsShiftKeyDown
    local origCtrl = IsControlKeyDown
    local origInsert = ChatEdit_InsertLink
    local origDress = DressUpItemLink
    local linked, dressed = nil, nil
    local shiftFlag, ctrlFlag = false, false

    IsShiftKeyDown = function() return shiftFlag end
    IsControlKeyDown = function() return ctrlFlag end
    ChatEdit_InsertLink = function(l) linked = l end
    DressUpItemLink = function(l) dressed = l end

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 101, isEstimate = false },
        { itemKey = { itemID = 1003, itemSuffix = 0 }, itemID = 1003, buyoutCopper = 20000, auctionID = 102, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertEq(#NS.UI.results, 2)

    local row1 = NS.UI.results[1]
    local row2 = NS.UI.results[2]

    -- Shift-click inserts chat link
    shiftFlag = true; ctrlFlag = false
    NS.UI:HandleRowClick(row1, "LeftButton")
    assertTrue(linked ~= nil)

    -- Ctrl-click dresses up item
    shiftFlag = false; ctrlFlag = true
    NS.UI:HandleRowClick(row1, "LeftButton")
    assertTrue(dressed ~= nil)

    -- Plain right-click permanently ignores row1
    shiftFlag = false; ctrlFlag = false
    NS.UI:HandleRowClick(row1, "RightButton")
    assertEq(#NS.UI.results, 1, "Ignored item must disappear immediately")
    local cnt = NS.GetIgnoredCount()
    assertEq(cnt.permanent, 1)

    -- Shift+right-click session-snoozes row2
    shiftFlag = true
    NS.UI:HandleRowClick(row2, "RightButton")
    assertEq(#NS.UI.results, 0, "Snoozed item must disappear immediately")
    cnt = NS.GetIgnoredCount()
    assertEq(cnt.session, 1)

    -- /fau clearignore restores both
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("clearignore")
    assertEq(#NS.UI.results, 2)

    IsShiftKeyDown = origShift
    IsControlKeyDown = origCtrl
    ChatEdit_InsertLink = origInsert
    DressUpItemLink = origDress
end)

test("N5: Clickable column headers, visible Lvl column, wallet affordability dimming & canAffordOnly", function()
    resetEnvironment()
    local NS = loadAddon()

    local origMoney = GetMoney
    GetMoney = function() return 15000 end

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 201, isEstimate = false },
        { itemKey = { itemID = 1003, itemSuffix = 0 }, itemID = 1003, buyoutCopper = 30000, auctionID = 202, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertEq(NS.UI.activeRowCount, 2)
    assertFalse(NS.UI.rowPool[1].isUnaffordable)
    assertTrue(NS.UI.rowPool[2].isUnaffordable, "30000c item must be dimmed when wallet has 15000c")
    assertTrue(NS.UI.rowPool[1].levelText:GetText() ~= "", "Level column must display item reqLevel")

    -- Clickable +Gain header switches sort mode to GAIN
    local gainHdr = NS.UI.headerButtons.gain
    assertTrue(gainHdr ~= nil)
    gainHdr:GetScript("OnClick")(gainHdr)
    assertEq(NS.GetOption("sortMode"), "GAIN")

    -- Clickable g/pt header switches sort mode to VALUE
    NS.UI.headerButtons.cpg:GetScript("OnClick")(NS.UI.headerButtons.cpg)
    assertEq(NS.GetOption("sortMode"), "VALUE")

    -- canAffordOnly filters out the 30000c item
    NS.SetOption("canAffordOnly", true)
    NS.UI:RenderResults()
    assertEq(NS.UI.activeRowCount, 1, "canAffordOnly must hide unaffordable listings")

    GetMoney = origMoney
end)

test("N6: Rich tooltip renders equipped/Empty Slot, sources, market delta, session delta, multi-spec & alt WL", function()
    resetEnvironment()
    local NS = loadAddon()

    local origTooltip = GameTooltip
    local lines = {}
    GameTooltip = {
        SetOwner = function() lines = {} end,
        SetHyperlink = function() end,
        SetItemByID = function() end,
        SetText = function(_, t) lines[#lines + 1] = tostring(t) end,
        AddLine = function(_, t) lines[#lines + 1] = tostring(t) end,
        AddDoubleLine = function(_, l, r) lines[#lines + 1] = tostring(l) .. " " .. tostring(r) end,
        Show = function() end,
        Hide = function() end,
    }

    local fakeFrame = {
        rowData = {
            itemID = 9001,
            name = "Test Blade",
            itemLink = "|Hitem:9001|h[Test Blade]|h",
            gain = 5.5,
            pctGain = 12.3,
            costPerGain = 2000,
            buyoutCopper = 11000,
            isEmptySlot = true,
            marketPriceCopper = 20000,
            marketDeltaPct = -45,
            marketAgeDays = 2,
            prevPriceCopper = 15000,
            priceDeltaCopper = -4000,
            isWishList = true,
            wishListName = "Alt Gear",
            wishListAccount = true,
            wishListBy = "Thrall",
            vendorPrice = nil,
            vendorRepBlocked = true,
            vendorRepText = "Requires Exalted with Stormpike Guard",
            sourceAlternatives = { { kind = "drop", text = "Deadmines - Rhahk'Zor (5.2%)" } },
            specGains = { { index = 1, label = "Arms", gain = 5.5 }, { index = 2, label = "Prot", gain = 1.2 } },
            bestSlotSpecs = { [1] = true },
        }
    }
    NS.UI:ShowRowTooltip(fakeFrame)
    local joined = table.concat(lines, "\n")
    assertContains(joined, "Empty Slot")
    assertContains(joined, "-45%")
    assertContains(joined, "2d old")
    assertContains(joined, "Last Scan:")
    assertContains(joined, "Alt Gear")
    assertContains(joined, "[Account]")
    assertContains(joined, "Thrall")
    assertContains(joined, "Requires Exalted")
    assertContains(joined, "Deadmines")
    assertContains(joined, "Arms *")

    GameTooltip = origTooltip
end)

test("N7: Quick Filter Presets, /fau basket, /fau clearignore, and conditional Auctionator export button", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Presets seam
    local presets = NS.GetFilterPresets()
    assertTrue(#presets >= 5)
    local okApply, applied = NS.ApplyFilterPreset("cheap")
    assertTrue(okApply and applied.key == "cheap")
    assertEq(NS.GetOption("canAffordOnly"), false)
    assertEq(NS.GetOption("maxGold"), 5)

    -- /fau presets command
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("presets weapons")
    assertEq(NS.GetOption("includeWeapons"), true)
    assertEq(NS.GetOption("includeArmor"), false)

    -- Auctionator export button hidden when absent, shown when present
    Auctionator = nil
    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")
    assertFalse(NS.UI.exportAuctionatorButton:IsShown())

    local exported = nil
    Auctionator = {
        API = {
            v1 = {
                MultiSearchExact = function(listName, terms)
                    exported = { listName = listName, count = #terms }
                end,
            },
        },
    }
    NS.ApplyFilterPreset("default")
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 301, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertTrue(NS.UI.exportAuctionatorButton:IsShown())
    assertTrue(NS.UI.exportAuctionatorButton:IsEnabled())
    NS.UI.exportAuctionatorButton:GetScript("OnClick")(NS.UI.exportAuctionatorButton)
    assertTrue(exported ~= nil and exported.count == 1)

    -- /fau basket executes cleanly with active basket plan
    SlashCmdList["FOREVERAUCTIONUPGRADES"]("basket")
    assertTrue(NS.UI.rowPool[1].inBasket ~= nil)

    Auctionator = nil
end)

-- ============================================================================
-- O. v0.2.0 Polish: Simplified Drawer UI, Scan Speedups & Sort Highlights
-- ============================================================================

test("O1: Simplified UI & collapsible drawer (default collapsed, ToggleAdvancedDrawer re-anchors, auto-hide single-spec)", function()
    resetEnvironment()
    local NS = loadAddon()

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    -- Default collapsed state
    assertFalse(NS.GetOption("showAdvancedFilters"), "showAdvancedFilters must default to false")
    assertEq(NS.UI.controlsFrame:GetHeight(), 64, "Primary controls bar must be compact 64px")
    assertEq(NS.UI.statusBar:GetHeight(), 18, "Dedicated status strip must be 18px")
    assertEq(NS.UI.advancedPanel:GetHeight(), 86, "Advanced drawer must be 86px")
    assertFalse(NS.UI.advancedPanel:IsShown(), "advancedPanel must be hidden by default")
    assertEq(NS.UI.advancedToggleButton:GetText(), "More +", "Closed toggle must read 'More +'")
    assertFalse(string.find(NS.UI.advancedToggleButton:GetText(), " v", 1, true) ~= nil, "Toggle must NOT contain literal ' v'")

    -- infoStrip anchors beneath statusBar when collapsed
    assertTrue(#NS.UI.infoStrip._points >= 1)
    assertEq(NS.UI.infoStrip._points[1][2], NS.UI.statusBar, "infoStrip must anchor to statusBar when drawer collapsed")

    -- Toggle open: shows advancedPanel, updates text, persists option, re-anchors infoStrip beneath advancedPanel
    local opened = NS.UI:ToggleAdvancedDrawer()
    assertTrue(opened)
    assertTrue(NS.GetOption("showAdvancedFilters"))
    assertTrue(NS.UI.advancedPanel:IsShown())
    assertEq(NS.UI.advancedToggleButton:GetText(), "Less -")
    assertEq(NS.UI.infoStrip._points[1][2], NS.UI.advancedPanel, "infoStrip must anchor to advancedPanel when drawer expanded")

    -- Toggle button OnClick closes drawer again
    NS.UI.advancedToggleButton:GetScript("OnClick")(NS.UI.advancedToggleButton)
    assertFalse(NS.GetOption("showAdvancedFilters"))
    assertFalse(NS.UI.advancedPanel:IsShown())
    assertEq(NS.UI.advancedToggleButton:GetText(), "More +")
    assertEq(NS.UI.infoStrip._points[1][2], NS.UI.statusBar, "infoStrip must re-anchor back to statusBar when collapsed")

    -- Default mock has 2 spec lines -> specButton & multiSpecCheck shown
    assertTrue(NS.UI.specButton:IsShown(), "specButton must show when >= 2 spec lines")
    assertTrue(NS.UI.multiSpecCheck:IsShown(), "multiSpecCheck must show when >= 2 spec lines")
    assertTrue(NS.UI.multiSpecCheck.label:IsShown(), "multiSpecCheck label must show when >= 2 spec lines")

    -- Single spec line -> specButton & multiSpecCheck auto-hide
    Mock.flbSpecLines = { { spec = "Arms", setup = "2H", label = "Arms (2H)" } }
    NS.UI:SyncControlsFromOptions()
    assertFalse(NS.UI.specButton:IsShown(), "specButton must auto-hide when <= 1 spec line")
    assertFalse(NS.UI.multiSpecCheck:IsShown(), "multiSpecCheck must auto-hide when <= 1 spec line")
    assertFalse(NS.UI.multiSpecCheck.label:IsShown(), "multiSpecCheck label must auto-hide when <= 1 spec line")

    -- Restore 2 spec lines -> both reappear
    Mock.flbSpecLines = {
        { spec = "Arms", setup = "2H", label = "Arms (2H)" },
        { spec = "Protection", setup = "1H+Shield", label = "Protection (1H+Shield)" },
    }
    NS.UI:UpdateAllFilterButtons()
    assertTrue(NS.UI.specButton:IsShown(), "specButton must reappear when >= 2 spec lines")
    assertTrue(NS.UI.multiSpecCheck:IsShown(), "multiSpecCheck must reappear when >= 2 spec lines")
end)

test("O2: Exact mode Stage 1 non-suffix downgrade pruning keeps wearable random-suffix items", function()
    resetEnvironment()
    local NS = loadAddon()

    Mock.flbGains[4001] = nil                          -- nil (unwearable/non-gear) -> pruned by FLB
    Mock.flbGains[4002] = { gain = -15.0, score = 1 }  -- negative base gain WITH suffix -> KEPT!

    Mock.browseResults = {
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 10000, totalQuantity = 1 },   -- non-suffix upgrade (+2.0) -> KEPT
        { itemKey = { itemID = 1006, itemLevel = 35, itemSuffix = 0 }, minPrice = 5000, totalQuantity = 1 },    -- non-suffix downgrade (-1.2) -> PRUNED
        { itemKey = { itemID = 1007, itemLevel = 40, itemSuffix = 0 }, minPrice = 6000, totalQuantity = 1 },    -- non-suffix below minGain (0.02 < 0.05) -> PRUNED
        { itemKey = { itemID = 4002, itemLevel = 40, itemSuffix = 702 }, minPrice = 7000, totalQuantity = 1 },  -- wearable suffix with negative base gain -> KEPT!
        { itemKey = { itemID = 4001, itemLevel = 40, itemSuffix = 701 }, minPrice = 8000, totalQuantity = 1 },  -- nil-gain suffix -> PRUNED by FLB
    }
    Mock.hasFullBrowse = true

    NS.Scanner:StartBrowseScan({ scanMode = "EXACT", minGain = 0.05 }, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    -- Drain Stage 2 queue (cheapest-first: 4002 at 7000, then 1001 at 10000)
    local guard = 0
    while NS.Scanner:IsScanning() and guard < 10 do
        guard = guard + 1
        local lastQ = Mock.searchQueries[#Mock.searchQueries]
        fireEvent("ITEM_SEARCH_RESULTS_UPDATED", lastQ and lastQ.itemKey)
    end
    assertFalse(NS.Scanner:IsScanning(), "EXACT scan should complete after draining Stage 2 queue")

    local queuedIDs = {}
    for i = 1, #Mock.searchQueries do
        queuedIDs[Mock.searchQueries[i].itemKey.itemID] = true
    end
    assertTrue(queuedIDs[1001], "Non-suffix upgrade 1001 must enter Stage 2 in EXACT mode")
    assertTrue(queuedIDs[4002], "Wearable random-suffix item 4002 must NOT be pruned on negative base gain")
    assertFalse(queuedIDs[1006], "Non-suffix downgrade 1006 must be pruned before Stage 2")
    assertFalse(queuedIDs[1007], "Non-suffix sub-threshold 1007 must be pruned before Stage 2")
    assertFalse(queuedIDs[4001], "Nil-gain suffix 4001 must be pruned by FLB")

    local st = NS.Scanner:GetLastScanStats()
    assertEq(st.detailQueued, 2, "Only 1001 and 4002 should enter Stage 2")
    assertEq(st.prunedByDowngrade, 2, "1006 and 1007 must increment prunedByDowngrade")
    assertEq(st.prunedByFLB, 1, "4001 must increment prunedByFLB")
end)

test("O3: Exact cached-suffix downgrade pruning, ignored-item pruning, and Can Afford wallet early-stop", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Seed SuffixCache with a downgrade suffix link (gain=-2.0) and an upgrade suffix link (gain=+6.0)
    local kBadSuffix = { itemID = 1002, itemLevel = 44, itemSuffix = 801 }
    local kGoodSuffix = { itemID = 1002, itemLevel = 44, itemSuffix = 802 }
    local badLink = "|cff0070dd|Hitem:1002::::::801::40:::::|h[Breastplate of the Whale]|h|r"
    local goodLink = "|cff0070dd|Hitem:1002::::::802::40:::::|h[Breastplate of the Tiger]|h|r"
    NS.SuffixCache:Set(kBadSuffix, badLink)
    NS.SuffixCache:Set(kGoodSuffix, goodLink)

    local origGetGain = ForeverLevelingBiS_API.GetGain
    ForeverLevelingBiS_API.GetGain = function(linkOrID, line, opts)
        if linkOrID == badLink then return -2.0, false end
        if linkOrID == goodLink then return 6.0, false end
        return origGetGain(linkOrID, line, opts)
    end
    NS.ItemIntel:InvalidateCache()
    NS.Scanner:InvalidatePrePruneCache()

    -- Ignore item 1003
    local kIgnored = { itemID = 1003, itemLevel = 45, itemSuffix = 0 }
    NS.IgnoreItem(kIgnored, false)

    Mock.browseResults = {
        { itemKey = kBadSuffix, minPrice = 10000, totalQuantity = 1 },                                       -- cached downgrade -> pruned
        { itemKey = kIgnored, minPrice = 12000, totalQuantity = 1 },                                         -- ignored -> pruned
        { itemKey = kGoodSuffix, minPrice = 15000, totalQuantity = 1 },                                      -- cached upgrade -> queued in EXACT
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 30000, totalQuantity = 1 }, -- over wallet (25000) -> early stop!
    }
    Mock.hasFullBrowse = false -- verify wallet early-stop prevents pagination

    local origMoney = GetMoney
    GetMoney = function() return 25000 end
    NS.SetOption("canAffordOnly", true)
    local scanOpts = NS.ResolveScanOptions({ scanMode = "EXACT", maxBudgetCopper = 50000 })
    assertTrue(scanOpts.canAffordOnly)
    assertEq(scanOpts.walletCopper, 25000)

    NS.Scanner:StartBrowseScan(scanOpts, nil, function() end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    assertEq(Mock.moreBrowseRequests, 0, "Wallet early-stop must halt Stage 1 pagination when minPrice > walletCopper")
    assertEq(#Mock.searchQueries, 1, "Only cached-upgrade 1002:802 within wallet should enter Stage 2")
    assertEq(Mock.searchQueries[1].itemKey.itemSuffix, 802)

    local st = NS.Scanner:GetLastScanStats()
    assertEq(st.prunedByDowngrade, 1, "Cached downgrade suffix must increment prunedByDowngrade")
    assertEq(st.prunedByIgnore, 1, "Ignored item must increment prunedByIgnore")

    NS.Scanner:Cancel()
    GetMoney = origMoney
end)

test("O4: Stage 1 parallel metadata prefetch deduping, replicate SuffixCache warming, and immediate first partial emit", function()
    resetEnvironment()
    local NS = loadAddon()

    -- 1) Parallel RequestLoadItemData prefetch deduped per unique itemID
    local kA = { itemID = 1002, itemLevel = 44, itemSuffix = 901 }
    local kB = { itemID = 1002, itemLevel = 44, itemSuffix = 902 }
    Mock.browseResults = {
        { itemKey = kA, minPrice = 10000, totalQuantity = 1 },
        { itemKey = kB, minPrice = 11000, totalQuantity = 1 },
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 12000, totalQuantity = 1 },
    }
    Mock.hasFullBrowse = true
    Mock.requestedItemLoads = {}
    Mock.itemSearchResults["1002:901"] = {
        { itemKey = kA, itemLink = "|cff0070dd|Hitem:1002::::::901::40:::::|h[BP 901]|h|r", buyoutAmount = 10000, auctionID = 1, quantity = 1 },
    }
    Mock.itemSearchResults["1002:902"] = {
        { itemKey = kB, itemLink = "|cff0070dd|Hitem:1002::::::902::40:::::|h[BP 902]|h|r", buyoutAmount = 11000, auctionID = 2, quantity = 1 },
    }

    local partialCounts = {}
    -- Test immediate first-result partial emit when Stage 1 produces NO fast-path items (only 1002 suffixes)
    Mock.browseResults = {
        { itemKey = kA, minPrice = 10000, totalQuantity = 1 },
        { itemKey = kB, minPrice = 11000, totalQuantity = 1 },
    }
    NS.Scanner:StartBrowseScan({ scanMode = "BALANCED" }, nil, function() end, function(partial)
        partialCounts[#partialCounts + 1] = #partial
    end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    -- Verify prefetch deduped itemID 1002 to a single RequestLoadItemData call
    local loadsFor1002 = 0
    for i = 1, #Mock.requestedItemLoads do
        if Mock.requestedItemLoads[i] == 1002 then
            loadsFor1002 = loadsFor1002 + 1
        end
    end
    assertEq(loadsFor1002, 1, "Stage 1 prefetch must dedupe RequestLoadItemData per unique itemID")
    assertEq(#partialCounts, 0, "No partial emitted before first upgrade is found")

    -- Delivering first Stage 2 suffix result must emit partial IMMEDIATELY (not wait for 5!)
    fireEvent("ITEM_SEARCH_RESULTS_UPDATED", kA)
    assertEq(#partialCounts, 1, "First discovered upgrade must trigger immediate onPartial emit")
    assertEq(partialCounts[1], 1)
    NS.Scanner:Cancel()

    -- 2) TryReadReplicateSnapshot warms NS.SuffixCache for suffix ~= 0 items
    local repSuffixLink = "|cff0070dd|Hitem:1002::::::654::40:::::|h[Replicate Tiger]|h|r"
    local repItems = {
        { name = "Replicate Tiger", count = 1, quality = 3, level = 40, buyout = 15000, bid = 10000, saleStatus = 0, itemID = 1002, link = repSuffixLink },
    }
    NS.Scanner:SetAdapter({
        GetNumReplicateItems = function() return #repItems end,
        GetReplicateItemInfo = function(idx)
            local r = repItems[idx + 1]
            return r.name, nil, r.count, r.quality, true, r.level, nil, 0, 0, r.buyout, r.bid, nil, nil, nil, nil, r.saleStatus, r.itemID, true
        end,
        GetReplicateItemLink = function(idx) return repItems[idx + 1].link end,
    })
    NS.SuffixCache:Clear()
    local repRes = NS.Scanner:TryReadReplicateSnapshot({ minQuality = 2, minLevel = 30, maxLevel = 45 })
    assertEq(#repRes, 1)
    assertEq(NS.SuffixCache:Get({ itemID = 1002, itemLevel = 0, itemSuffix = 654 }), repSuffixLink, "TryReadReplicateSnapshot must warm SuffixCache for suffix ~= 0 links")
    NS.Scanner:ResetAdapter()
end)

test("O5: Active column-header sort highlight (PRICE/VALUE/GAIN) and Basket pluralization (1 item vs 2 items)", function()
    resetEnvironment()
    local NS = loadAddon()

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    -- Default PRICE highlights Buyout header in gold
    assertEq(NS.UI.headerButtons.buyout.label:GetText(), "|cffffd100Buyout *|r")
    assertEq(NS.UI.headerButtons.cpg.label:GetText(), "g/pt")
    assertEq(NS.UI.headerButtons.gain.label:GetText(), "+Gain")

    -- VALUE highlights g/pt header
    NS.UI:SetSortMode("VALUE")
    assertEq(NS.UI.headerButtons.buyout.label:GetText(), "Buyout")
    assertEq(NS.UI.headerButtons.cpg.label:GetText(), "|cffffd100g/pt *|r")
    assertEq(NS.UI.headerButtons.gain.label:GetText(), "+Gain")

    -- GAIN highlights +Gain header
    NS.UI:SetSortMode("GAIN")
    assertEq(NS.UI.headerButtons.buyout.label:GetText(), "Buyout")
    assertEq(NS.UI.headerButtons.cpg.label:GetText(), "g/pt")
    assertEq(NS.UI.headerButtons.gain.label:GetText(), "|cffffd100+Gain *|r")

    -- Basket pluralization: 1 item (singular)
    NS.SetOption("maxGold", 5)
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 1, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertTrue(NS.UI.infoStrip:IsShown(), "infoStrip must show when basket has 1 item")
    assertContains(NS.UI.infoStripText:GetText(), "Basket: 1 item ", "Singular basket must say '1 item'")
    assertFalse(string.find(NS.UI.infoStripText:GetText(), "1 items", 1, true) ~= nil, "Singular basket must NOT say '1 items'")

    -- Basket pluralization: 2 items (plural)
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 10000, auctionID = 1, isEstimate = false },
        { itemKey = { itemID = 1002, itemSuffix = 0 }, itemID = 1002, buyoutCopper = 20000, auctionID = 2, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertTrue(NS.UI.infoStrip:IsShown(), "infoStrip must show when basket has 2 items")
    assertContains(NS.UI.infoStripText:GetText(), "Basket: 2 items ", "Plural basket must say '2 items'")
end)

test("O6: Can Afford and Max Gold are mutually exclusive (wallet overrides Max Gold & disables input)", function()
    resetEnvironment()
    local NS = loadAddon()

    local origMoney = GetMoney
    GetMoney = function() return 120000 end -- 12g wallet

    AuctionHouseFrame:Show()
    fireEvent("AUCTION_HOUSE_SHOW")

    NS.SetOption("maxGold", 5) -- 5g Max Gold
    NS.SetOption("canAffordOnly", false)
    NS.UI:SyncControlsFromOptions()
    assertTrue(NS.UI.maxGoldEdit:IsEnabled(), "Max Gold input must be enabled when Can Afford is off")

    local evalOff = NS.ResolveEvalOptions()
    assertEq(evalOff.maxBudgetCopper, 50000, "Max Gold (5g) drives eval budget when Can Afford is off")
    local scanOff = NS.ResolveScanOptions()
    assertEq(scanOff.maxBudgetCopper, 50000, "Max Gold (5g) drives scan budget when Can Afford is off")

    -- Feed a 8g upgrade (between 5g Max Gold and 12g wallet)
    NS.UI.rawListings = {
        { itemKey = { itemID = 1001, itemSuffix = 0 }, itemID = 1001, buyoutCopper = 80000, auctionID = 1, isEstimate = false },
    }
    NS.UI:RefreshResults()
    assertEq(NS.UI.activeRowCount, 0, "8g item must be filtered out when Max Gold=5g and Can Afford is off")

    -- Check Can Afford: wallet (12g) overrides Max Gold (5g) and disables Max Gold input
    NS.UI.canAffordCheck:SetChecked(true)
    NS.UI.canAffordCheck:GetScript("OnClick")(NS.UI.canAffordCheck)
    assertEq(NS.GetOption("canAffordOnly"), true)
    assertFalse(NS.UI.maxGoldEdit:IsEnabled(), "Max Gold input must be disabled when Can Afford is on")
    assertEq(NS.ResolveEvalOptions().maxBudgetCopper, 120000, "Wallet (12g) drives eval budget when Can Afford is on")
    assertEq(NS.ResolveScanOptions().maxBudgetCopper, 120000, "Wallet (12g) drives scan budget when Can Afford is on")
    assertEq(NS.UI.activeRowCount, 1, "8g item MUST show when Can Afford is on with 12g wallet (ignoring Max Gold=5g)")

    -- Stale-filter hint warns when toggling Can Afford widens effective budget
    NS.Session:CaptureScanFilters({ maxGold = 5, canAffordOnly = false, maxBudgetCopper = 50000 })
    local hint = NS.Session:GetStaleFilterHint()
    assertTrue(hint ~= nil and string.find(hint, "budget", 1, true) ~= nil, "Expected budget stale-filter hint when Can Afford widens cap")

    -- Uncheck Can Afford: Max Gold (5g) takes back over and re-enables input
    NS.UI.canAffordCheck:SetChecked(false)
    NS.UI.canAffordCheck:GetScript("OnClick")(NS.UI.canAffordCheck)
    assertTrue(NS.UI.maxGoldEdit:IsEnabled(), "Max Gold input must re-enable when Can Afford is unchecked")
    assertEq(NS.UI.activeRowCount, 0, "8g item must hide again when Max Gold=5g resumes")

    -- When wallet (2.5g) is lower than Max Gold (5g), Can Afford uses wallet (2.5g)
    GetMoney = function() return 25000 end
    NS.SetOption("canAffordOnly", true)
    assertEq(NS.ResolveScanOptions().maxBudgetCopper, 25000, "Lower wallet (2.5g) drives scan budget when Can Afford is on")

    GetMoney = origMoney
end)

test("O7: Unsorted/alphabetical browse stream skips over-budget items without halting Stage 1 pagination", function()
    resetEnvironment()
    local NS = loadAddon()

    -- Simulate WoW: Forever returning browse pages alphabetically (non-monotonic prices),
    -- where an early item (15g) exceeds wallet (10g27s75c) before Keeper's Woolies (2g4s) on page 2.
    Mock.browseResults = {
        { itemKey = { itemID = 1001, itemLevel = 42, itemSuffix = 0 }, minPrice = 48000, totalQuantity = 1 },
        { itemKey = { itemID = 1002, itemLevel = 44, itemSuffix = 0 }, minPrice = 84400, totalQuantity = 1 },
        { itemKey = { itemID = 1003, itemLevel = 45, itemSuffix = 0 }, minPrice = 11500, totalQuantity = 1 }, -- drop proves non-monotonic
        { itemKey = { itemID = 1004, itemLevel = 46, itemSuffix = 0 }, minPrice = 150000, totalQuantity = 1 }, -- exceeds 10g27s75c wallet
    }
    Mock.hasFullBrowse = false

    local origReqMore = C_AuctionHouse.RequestMoreBrowseResults
    C_AuctionHouse.RequestMoreBrowseResults = function()
        Mock.moreBrowseRequests = Mock.moreBrowseRequests + 1
        table.insert(Mock.browseResults, { itemKey = { itemID = 14668, itemLevel = 47, itemSuffix = 0 }, minPrice = 20400, totalQuantity = 1 }) -- Keeper's Woolies
        Mock.hasFullBrowse = true
        fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    end

    local listings, aborted
    NS.Scanner:StartBrowseScan({ maxBudgetCopper = 102775, canAffordOnly = true, walletCopper = 102775 }, nil, function(l, a)
        listings = l
        aborted = a
    end)
    fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")

    C_AuctionHouse.RequestMoreBrowseResults = origReqMore

    assertFalse(aborted)
    assertEq(Mock.moreBrowseRequests, 1, "Unsorted browse stream MUST continue paginating past early over-budget items")
    local st = NS.Scanner:GetLastScanStats()
    assertFalse(st.browsePriceSorted, "Non-monotonic stream must record browsePriceSorted=false")

    local foundWoolies = false
    local foundOverBudget = false
    for i = 1, #listings do
        if listings[i].itemID == 14668 then foundWoolies = true end
        if listings[i].itemID == 1004 then foundOverBudget = true end
    end
    assertTrue(foundWoolies, "Keeper's Woolies (2g4s) on page 2 MUST be captured")
    assertFalse(foundOverBudget, "Over-budget 15g item MUST still be filtered out")
end)

-- ============================================================================
-- Summary
-- ============================================================================

print(string.format("\nBehavioral Test Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
    for i = 1, #failures do
        print("  - " .. failures[i].name .. ": " .. failures[i].err)
    end
    error("Test suite failed with " .. tostring(failed) .. " failure(s)")
end
