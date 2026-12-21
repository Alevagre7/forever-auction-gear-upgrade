local _, NS = ...
NS = NS or {}

local Char = {}
NS.Char = Char

local MIN_FLB_VERSION = 4

local function getItemClass(name, fallback)
    if Enum and Enum.ItemClass and Enum.ItemClass[name] ~= nil then
        return Enum.ItemClass[name]
    end
    return fallback
end

local function getArmorSubclass(name, fallback)
    if Enum and Enum.ItemArmorSubclass and Enum.ItemArmorSubclass[name] ~= nil then
        return Enum.ItemArmorSubclass[name]
    end
    return fallback
end

local function getWeaponSubclass(name, fallback)
    if Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass[name] ~= nil then
        return Enum.ItemWeaponSubclass[name]
    end
    return fallback
end

local INVENTORY_TYPE_DEFAULTS = {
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
}

local function getInventoryType(name)
    if Enum and Enum.InventoryType and Enum.InventoryType[name] ~= nil then
        return Enum.InventoryType[name]
    end
    return INVENTORY_TYPE_DEFAULTS[name]
end

local WEARABLE_ARMOR_SUBCLASSES = {
    Cloth = true,
    Leather = true,
    Mail = true,
    Plate = true,
}

local RELIC_SUBCLASSES = {
    Idol = true,
    Totem = true,
    Libram = true,
}

local RANGED_WEAPON_INVTYPES = {
    Bows = "IndexRangedType",
    Guns = "IndexRangedrightType",
    Crossbow = "IndexRangedrightType",
    Thrown = "IndexThrownType",
    Wand = "IndexRangedrightType",
}

local TWOHAND_WEAPON_SUBCLASSES = {
    Axe2H = true,
    Mace2H = true,
    Sword2H = true,
    Polearm = true,
    Staff = true,
}

local ONEHAND_WEAPON_SUBCLASSES = {
    Axe1H = true,
    Mace1H = true,
    Sword1H = true,
    Dagger = true,
    Unarmed = true,
}

local ARMOR_SLOT_INVTYPES = {
    HEAD = "IndexHeadType",
    SHOULDER = "IndexShoulderType",
    WRIST = "IndexWristType",
    HANDS = "IndexHandType",
    WAIST = "IndexWaistType",
    LEGS = "IndexLegsType",
    FEET = "IndexFeetType",
}

local ACCESSORY_SLOT_INVTYPES = {
    NECK = "IndexNeckType",
    FINGER = "IndexFingerType",
    TRINKET = "IndexTrinketType",
}

local ARMOR_SUBCLASS_DEFAULTS = {
    Generic = 0,
    Cloth = 1,
    Leather = 2,
    Mail = 3,
    Plate = 4,
    Shield = 6,
    Libram = 7,
    Idol = 8,
    Totem = 9,
}

local WEAPON_SUBCLASS_DEFAULTS = {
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
}

-- Always includes Generic (rings/neck/trinkets/held-in-offhand) and Cloth (cloaks/cloth).
local CLASS_ARMOR_PROFICIENCIES = {
    MAGE = { "Generic", "Cloth" },
    PRIEST = { "Generic", "Cloth" },
    WARLOCK = { "Generic", "Cloth" },
    ROGUE = { "Generic", "Cloth", "Leather" },
    DRUID = { "Generic", "Cloth", "Leather", "Idol" },
    HUNTER = { "Generic", "Cloth", "Leather", "Mail" },
    SHAMAN = { "Generic", "Cloth", "Leather", "Mail", "Shield", "Totem" },
    WARRIOR = { "Generic", "Cloth", "Leather", "Mail", "Plate", "Shield" },
    PALADIN = { "Generic", "Cloth", "Leather", "Mail", "Plate", "Shield", "Libram" },
}

local DEFAULT_ARMOR_PROFICIENCIES = {
    "Generic", "Cloth", "Leather", "Mail", "Plate", "Shield",
}

local CLASS_WEAPON_PROFICIENCIES = {
    WARRIOR = {
        "Axe1H", "Axe2H", "Mace1H", "Mace2H", "Sword1H", "Sword2H",
        "Dagger", "Unarmed", "Polearm", "Staff", "Bows", "Guns", "Crossbow", "Thrown",
    },
    PALADIN = {
        "Axe1H", "Axe2H", "Mace1H", "Mace2H", "Sword1H", "Sword2H", "Polearm",
    },
    HUNTER = {
        "Axe1H", "Axe2H", "Sword1H", "Sword2H", "Dagger", "Unarmed",
        "Polearm", "Staff", "Bows", "Guns", "Crossbow",
    },
    ROGUE = {
        "Dagger", "Sword1H", "Mace1H", "Unarmed", "Bows", "Guns", "Crossbow", "Thrown",
    },
    PRIEST = {
        "Dagger", "Mace1H", "Staff", "Wand",
    },
    SHAMAN = {
        "Axe1H", "Axe2H", "Mace1H", "Mace2H", "Dagger", "Unarmed", "Staff",
    },
    MAGE = {
        "Dagger", "Sword1H", "Staff", "Wand",
    },
    WARLOCK = {
        "Dagger", "Sword1H", "Staff", "Wand",
    },
    DRUID = {
        "Dagger", "Mace1H", "Mace2H", "Unarmed", "Staff",
    },
}

local NON_DUAL_WIELD_CLASSES = {
    MAGE = true,
    PRIEST = true,
    WARLOCK = true,
    DRUID = true,
    PALADIN = true,
}

local DEFAULT_WEAPON_PROFICIENCIES = {
    "Axe1H", "Axe2H", "Bows", "Guns", "Mace1H", "Mace2H", "Polearm",
    "Sword1H", "Sword2H", "Staff", "Unarmed", "Dagger", "Thrown", "Crossbow", "Wand",
}

local SLOT_FILTER_OPTIONS = {
    { key = "ALL", label = "All Slots" },
    { key = "HEAD", label = "Head" },
    { key = "NECK", label = "Neck" },
    { key = "SHOULDER", label = "Shoulder" },
    { key = "BACK", label = "Back" },
    { key = "CHEST", label = "Chest" },
    { key = "WRIST", label = "Wrist" },
    { key = "HANDS", label = "Hands" },
    { key = "WAIST", label = "Waist" },
    { key = "LEGS", label = "Legs" },
    { key = "FEET", label = "Feet" },
    { key = "FINGER", label = "Ring" },
    { key = "TRINKET", label = "Trinket" },
    { key = "WEAPON", label = "Weapons" },
    { key = "MAINHAND", label = "Main Hand" },
    { key = "TWOHAND", label = "Two-Hand" },
    { key = "OFFHAND", label = "Off-Hand / Shield" },
    { key = "RANGED", label = "Ranged / Relic" },
}

local SLOT_FILTER_ALIASES = {
    CLOAK = "BACK",
    HAND = "HANDS",
    RING = "FINGER",
    SHIELD = "OFFHAND",
    HOLDABLE = "OFFHAND",
    RELIC = "RANGED",
}

local EQUIP_LOC_SLOTS = {
    INVTYPE_HEAD = { HEAD = true },
    INVTYPE_NECK = { NECK = true },
    INVTYPE_SHOULDER = { SHOULDER = true },
    INVTYPE_CLOAK = { BACK = true },
    INVTYPE_CHEST = { CHEST = true },
    INVTYPE_ROBE = { CHEST = true },
    INVTYPE_WRIST = { WRIST = true },
    INVTYPE_HAND = { HANDS = true },
    INVTYPE_WAIST = { WAIST = true },
    INVTYPE_LEGS = { LEGS = true },
    INVTYPE_FEET = { FEET = true },
    INVTYPE_FINGER = { FINGER = true },
    INVTYPE_TRINKET = { TRINKET = true },
    INVTYPE_WEAPON = { WEAPON = true, MAINHAND = true, OFFHAND = true },
    INVTYPE_2HWEAPON = { WEAPON = true, TWOHAND = true, MAINHAND = true },
    INVTYPE_WEAPONMAINHAND = { WEAPON = true, MAINHAND = true },
    INVTYPE_WEAPONOFFHAND = { WEAPON = true, OFFHAND = true },
    INVTYPE_SHIELD = { OFFHAND = true },
    INVTYPE_HOLDABLE = { OFFHAND = true },
    INVTYPE_RANGED = { RANGED = true, WEAPON = true },
    INVTYPE_RANGEDRIGHT = { RANGED = true, WEAPON = true },
    INVTYPE_THROWN = { RANGED = true, WEAPON = true },
    INVTYPE_RELIC = { RANGED = true },
}

local EQUIP_LOC_LABELS = {
    INVTYPE_HEAD = "Head",
    INVTYPE_NECK = "Neck",
    INVTYPE_SHOULDER = "Shoulder",
    INVTYPE_CLOAK = "Back",
    INVTYPE_CHEST = "Chest",
    INVTYPE_ROBE = "Chest",
    INVTYPE_WRIST = "Wrist",
    INVTYPE_HAND = "Hands",
    INVTYPE_WAIST = "Waist",
    INVTYPE_LEGS = "Legs",
    INVTYPE_FEET = "Feet",
    INVTYPE_FINGER = "Ring",
    INVTYPE_TRINKET = "Trinket",
    INVTYPE_WEAPON = "One-Hand",
    INVTYPE_2HWEAPON = "Two-Hand",
    INVTYPE_WEAPONMAINHAND = "Main Hand",
    INVTYPE_WEAPONOFFHAND = "Off-Hand",
    INVTYPE_SHIELD = "Shield",
    INVTYPE_HOLDABLE = "Off-Hand",
    INVTYPE_RANGED = "Ranged",
    INVTYPE_RANGEDRIGHT = "Ranged",
    INVTYPE_THROWN = "Thrown",
    INVTYPE_RELIC = "Relic",
}

function Char:GetFLB()
    local flb = ForeverLevelingBiS_API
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

function Char:GetPlayerProfile()
    local classFile
    if type(UnitClass) == "function" then
        local _, englishClass = UnitClass("player")
        classFile = englishClass
    end

    local level = 1
    if type(UnitLevel) == "function" then
        level = tonumber(UnitLevel("player")) or 1
    end

    local spec, setup, specLines
    local flb = self:GetFLB()
    if flb then
        if type(flb.GetSpec) == "function" then
            local flbSpec, flbSetup, flbClass = flb.GetSpec()
            spec = flbSpec
            setup = flbSetup
            if (not classFile or classFile == "") and flbClass then
                classFile = flbClass
            end
        end
        if type(flb.GetSpecLines) == "function" then
            specLines = flb.GetSpecLines()
        end
    end

    return {
        classFile = classFile or "UNKNOWN",
        level = level,
        spec = spec,
        setup = setup,
        specLines = type(specLines) == "table" and specLines or {},
    }
end

function Char:GetItemEquipLocInstant(itemID)
    if itemID == nil then
        return nil
    end
    local fn
    if C_Item and type(C_Item.GetItemInfoInstant) == "function" then
        fn = C_Item.GetItemInfoInstant
    elseif type(GetItemInfoInstant) == "function" then
        fn = GetItemInfoInstant
    end
    if not fn then
        return nil
    end
    local _, _, _, equipLoc, icon, classID, subClassID = fn(itemID)
    return equipLoc, icon, classID, subClassID
end

local function normalizeSlotFilter(slotFilter)
    if type(slotFilter) ~= "string" or slotFilter == "" then
        return "ALL"
    end
    local normalized = string.upper(slotFilter)
    return SLOT_FILTER_ALIASES[normalized] or normalized
end

local function appendFilter(filters, classID, subClassID, inventoryType)
    if subClassID == nil then
        return
    end
    local entry = {
        classID = classID,
        subClassID = subClassID,
    }
    if inventoryType ~= nil then
        entry.inventoryType = inventoryType
    end
    filters[#filters + 1] = entry
end

function Char:GetBrowseClassFilters(classFile, includeWeapons, includeArmor, slotFilter, maxLevel)
    if includeWeapons == nil then
        includeWeapons = true
    end
    if includeArmor == nil then
        includeArmor = true
    end

    local key
    if type(classFile) == "string" and classFile ~= "" then
        key = string.upper(classFile)
    elseif type(UnitClass) == "function" then
        local _, englishClass = UnitClass("player")
        key = englishClass and string.upper(englishClass) or nil
    end

    local effectiveMaxLevel = tonumber(maxLevel)
    local function isArmorAllowedAtLevel(armorName)
        if effectiveMaxLevel == nil or effectiveMaxLevel >= 40 then
            return true
        end
        if armorName == "Mail" and (key == "HUNTER" or key == "SHAMAN") then
            return false
        end
        if armorName == "Plate" and (key == "WARRIOR" or key == "PALADIN") then
            return false
        end
        return true
    end

    local armorClassID = getItemClass("Armor", 4)
    local weaponClassID = getItemClass("Weapon", 2)
    local armorNames = (key and CLASS_ARMOR_PROFICIENCIES[key]) or DEFAULT_ARMOR_PROFICIENCIES
    local weaponNames = (key and CLASS_WEAPON_PROFICIENCIES[key]) or DEFAULT_WEAPON_PROFICIENCIES

    local slot = normalizeSlotFilter(slotFilter)
    local filters = {}

    if slot ~= "ALL" then
        local armorSlotInvType = ARMOR_SLOT_INVTYPES[slot]
        if armorSlotInvType then
            if includeArmor then
                local invType = getInventoryType(armorSlotInvType)
                for i = 1, #armorNames do
                    local name = armorNames[i]
                    if WEARABLE_ARMOR_SUBCLASSES[name] and isArmorAllowedAtLevel(name) then
                        appendFilter(filters, armorClassID, getArmorSubclass(name, ARMOR_SUBCLASS_DEFAULTS[name]), invType)
                    end
                end
            end
            return filters
        elseif slot == "CHEST" then
            if includeArmor then
                local chestType = getInventoryType("IndexChestType")
                local robeType = getInventoryType("IndexRobeType")
                for i = 1, #armorNames do
                    local name = armorNames[i]
                    if WEARABLE_ARMOR_SUBCLASSES[name] and isArmorAllowedAtLevel(name) then
                        local subID = getArmorSubclass(name, ARMOR_SUBCLASS_DEFAULTS[name])
                        appendFilter(filters, armorClassID, subID, chestType)
                        appendFilter(filters, armorClassID, subID, robeType)
                    end
                end
            end
            return filters
        elseif slot == "BACK" then
            if includeArmor then
                appendFilter(
                    filters,
                    armorClassID,
                    getArmorSubclass("Cloth", ARMOR_SUBCLASS_DEFAULTS.Cloth),
                    getInventoryType("IndexCloakType")
                )
            end
            return filters
        elseif ACCESSORY_SLOT_INVTYPES[slot] then
            if includeArmor then
                appendFilter(
                    filters,
                    armorClassID,
                    getArmorSubclass("Generic", ARMOR_SUBCLASS_DEFAULTS.Generic),
                    getInventoryType(ACCESSORY_SLOT_INVTYPES[slot])
                )
            end
            return filters
        elseif slot == "WEAPON" then
            if includeWeapons then
                for i = 1, #weaponNames do
                    local name = weaponNames[i]
                    appendFilter(filters, weaponClassID, getWeaponSubclass(name, WEAPON_SUBCLASS_DEFAULTS[name]))
                end
            end
            return filters
        elseif slot == "MAINHAND" then
            if includeWeapons then
                local weaponType = getInventoryType("IndexWeaponType")
                local mainHandType = getInventoryType("IndexWeaponmainhandType")
                local twoHandType = getInventoryType("Index2HweaponType")
                for i = 1, #weaponNames do
                    local name = weaponNames[i]
                    if not RANGED_WEAPON_INVTYPES[name] then
                        local subID = getWeaponSubclass(name, WEAPON_SUBCLASS_DEFAULTS[name])
                        if TWOHAND_WEAPON_SUBCLASSES[name] then
                            appendFilter(filters, weaponClassID, subID, twoHandType)
                        else
                            appendFilter(filters, weaponClassID, subID, weaponType)
                            appendFilter(filters, weaponClassID, subID, mainHandType)
                        end
                    end
                end
            end
            return filters
        elseif slot == "TWOHAND" then
            if includeWeapons then
                local twoHandType = getInventoryType("Index2HweaponType")
                for i = 1, #weaponNames do
                    local name = weaponNames[i]
                    if TWOHAND_WEAPON_SUBCLASSES[name] then
                        appendFilter(filters, weaponClassID, getWeaponSubclass(name, WEAPON_SUBCLASS_DEFAULTS[name]), twoHandType)
                    end
                end
            end
            return filters
        elseif slot == "OFFHAND" then
            if includeArmor then
                local hasShield = false
                for i = 1, #armorNames do
                    if armorNames[i] == "Shield" then
                        hasShield = true
                        break
                    end
                end
                if hasShield then
                    appendFilter(
                        filters,
                        armorClassID,
                        getArmorSubclass("Shield", ARMOR_SUBCLASS_DEFAULTS.Shield),
                        getInventoryType("IndexShieldType")
                    )
                end
                appendFilter(
                    filters,
                    armorClassID,
                    getArmorSubclass("Generic", ARMOR_SUBCLASS_DEFAULTS.Generic),
                    getInventoryType("IndexHoldableType")
                )
            end
            if includeWeapons and not (key and NON_DUAL_WIELD_CLASSES[key]) then
                local weaponType = getInventoryType("IndexWeaponType")
                local offHandType = getInventoryType("IndexWeaponoffhandType")
                for i = 1, #weaponNames do
                    local name = weaponNames[i]
                    if ONEHAND_WEAPON_SUBCLASSES[name] then
                        local subID = getWeaponSubclass(name, WEAPON_SUBCLASS_DEFAULTS[name])
                        appendFilter(filters, weaponClassID, subID, weaponType)
                        appendFilter(filters, weaponClassID, subID, offHandType)
                    end
                end
            end
            return filters
        elseif slot == "RANGED" then
            if includeWeapons then
                for i = 1, #weaponNames do
                    local name = weaponNames[i]
                    local invTypeName = RANGED_WEAPON_INVTYPES[name]
                    if invTypeName then
                        appendFilter(
                            filters,
                            weaponClassID,
                            getWeaponSubclass(name, WEAPON_SUBCLASS_DEFAULTS[name]),
                            getInventoryType(invTypeName)
                        )
                    end
                end
            end
            if includeArmor then
                local relicType = getInventoryType("IndexRelicType")
                for i = 1, #armorNames do
                    local name = armorNames[i]
                    if RELIC_SUBCLASSES[name] then
                        appendFilter(filters, armorClassID, getArmorSubclass(name, ARMOR_SUBCLASS_DEFAULTS[name]), relicType)
                    end
                end
            end
            return filters
        end
    end

    if includeArmor then
        for i = 1, #armorNames do
            local name = armorNames[i]
            if isArmorAllowedAtLevel(name) then
                appendFilter(filters, armorClassID, getArmorSubclass(name, ARMOR_SUBCLASS_DEFAULTS[name]))
            end
        end
    end

    if includeWeapons then
        for i = 1, #weaponNames do
            local name = weaponNames[i]
            appendFilter(filters, weaponClassID, getWeaponSubclass(name, WEAPON_SUBCLASS_DEFAULTS[name]))
        end
    end

    return filters
end

function Char:GetSlotFilterOptions()
    local copy = {}
    for i = 1, #SLOT_FILTER_OPTIONS do
        local opt = SLOT_FILTER_OPTIONS[i]
        copy[i] = { key = opt.key, label = opt.label }
    end
    return copy
end

function Char:MatchesSlotFilter(equipLoc, slotFilter)
    if not slotFilter or slotFilter == "" or slotFilter == "ALL" then
        return true
    end
    if type(equipLoc) ~= "string" or equipLoc == "" then
        return false
    end

    local normalizedFilter = string.upper(slotFilter)
    normalizedFilter = SLOT_FILTER_ALIASES[normalizedFilter] or normalizedFilter

    local slots = EQUIP_LOC_SLOTS[equipLoc]
    if not slots then
        return false
    end
    return slots[normalizedFilter] == true
end

function Char:GetSlotLabel(equipLoc)
    if type(equipLoc) ~= "string" or equipLoc == "" then
        return ""
    end
    local label = EQUIP_LOC_LABELS[equipLoc]
    if label then
        return label
    end
    local stripped = equipLoc:gsub("^INVTYPE_", "")
    if stripped == "" then
        return ""
    end
    return stripped:sub(1, 1):upper() .. stripped:sub(2):lower()
end
