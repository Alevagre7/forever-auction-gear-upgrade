local _, NS = ...
NS = NS or {}

local Minimap = {}
NS.Minimap = Minimap

local ICON_NAME = "ForeverAuctionUpgrades"

local isRegistered = false
local ldbObject = nil
local registeredIconLib = nil
local fallbackDB = { hide = false }

local function getMinimapDB()
    if type(NS.GetMinimapDB) == "function" then
        local db = NS.GetMinimapDB()
        if type(db) == "table" then
            return db
        end
    end
    if type(ForeverAuctionUpgradesDB) == "table" then
        if type(ForeverAuctionUpgradesDB.minimap) ~= "table" then
            ForeverAuctionUpgradesDB.minimap = { hide = false }
        end
        return ForeverAuctionUpgradesDB.minimap
    end
    return fallbackDB
end

local function getLibrary(name)
    if type(LibStub) == "table" then
        if type(LibStub.GetLibrary) == "function" then
            return LibStub:GetLibrary(name, true)
        end
        local ok, lib = pcall(LibStub, name, true)
        if ok then
            return lib
        end
    elseif type(LibStub) == "function" then
        local ok, lib = pcall(LibStub, name, true)
        if ok then
            return lib
        end
    end
    return nil
end

local function isAuctionHouseOpen()
    return AuctionHouseFrame and type(AuctionHouseFrame.IsShown) == "function" and AuctionHouseFrame:IsShown() and true or false
end

function Minimap:Init()
    local db = getMinimapDB()
    local ldb = getLibrary("LibDataBroker-1.1")
    local dbIcon = getLibrary("LibDBIcon-1.0")
    if type(ldb) ~= "table" or type(dbIcon) ~= "table" then
        return false
    end

    if not isRegistered then
        if type(ldb.GetDataObjectByName) == "function" then
            ldbObject = ldb:GetDataObjectByName(ICON_NAME)
        end
        if not ldbObject and type(ldb.NewDataObject) == "function" then
            ldbObject = ldb:NewDataObject(ICON_NAME, {
                type = "launcher",
                text = "Forever Auction Upgrades",
                icon = NS.EMBLEM_TEXTURE or "Interface\\AddOns\\ForeverAuctionUpgrades\\Media\\Emblem",
                OnClick = function(_, button)
                    if button == "RightButton" then
                        if isAuctionHouseOpen() and NS.UI and type(NS.UI.StartScan) == "function" then
                            if type(NS.UI.Show) == "function" then
                                NS.UI:Show()
                            end
                            NS.UI:StartScan()
                        elseif NS.UI and type(NS.UI.Toggle) == "function" then
                            NS.UI:Toggle()
                        end
                    else
                        if NS.UI and type(NS.UI.Toggle) == "function" then
                            NS.UI:Toggle()
                        end
                    end
                end,
                OnTooltipShow = function(tooltip)
                    if not tooltip or type(tooltip.AddLine) ~= "function" then
                        return
                    end
                    local versionSuffix = (NS.VERSION and NS.VERSION ~= "") and (" v" .. tostring(NS.VERSION)) or ""
                    tooltip:AddLine("Forever Auction Upgrades" .. versionSuffix, 1, 0.82, 0)
                    tooltip:AddLine("Left-click: Toggle Upgrade Finder", 1, 1, 1)
                    tooltip:AddLine("Right-click: Scan Auction House (when open)", 0.8, 0.8, 0.8)
                end,
            })
        end

        if not ldbObject then
            return false
        end

        local alreadyRegistered = type(dbIcon.IsRegistered) == "function" and dbIcon:IsRegistered(ICON_NAME)
        if alreadyRegistered then
            if type(dbIcon.Refresh) == "function" then
                dbIcon:Refresh(ICON_NAME, db)
            end
        elseif type(dbIcon.Register) == "function" then
            dbIcon:Register(ICON_NAME, ldbObject, db)
        end

        isRegistered = true
        registeredIconLib = dbIcon
    elseif type(dbIcon.Refresh) == "function" then
        dbIcon:Refresh(ICON_NAME, db)
    end

    return true
end

function Minimap:IsHidden()
    local db = getMinimapDB()
    return db.hide == true
end

function Minimap:SetHidden(hidden)
    local db = getMinimapDB()
    local hideFlag = hidden and true or false
    db.hide = hideFlag

    if not isRegistered then
        self:Init()
    end

    local dbIcon = registeredIconLib or getLibrary("LibDBIcon-1.0")
    if type(dbIcon) == "table" and isRegistered then
        if hideFlag then
            if type(dbIcon.Hide) == "function" then
                dbIcon:Hide(ICON_NAME)
            end
        else
            if type(dbIcon.Show) == "function" then
                dbIcon:Show(ICON_NAME)
            end
        end
    end

    return hideFlag
end

function Minimap:Toggle()
    local nextHidden = not self:IsHidden()
    self:SetHidden(nextHidden)
    return not nextHidden
end

if type(NS.OnReady) == "function" then
    NS.OnReady(function()
        Minimap:Init()
    end)
end
