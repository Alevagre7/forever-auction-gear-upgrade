local _, NS = ...
NS = NS or {}

local SuffixCache = {}
NS.SuffixCache = SuffixCache

local MAX_ENTRIES = 3000
SuffixCache.MAX_ENTRIES = MAX_ENTRIES

local fallbackStore = {}
local store = fallbackStore
local isPersistent = false
local customNow = nil
local entryCount = 0
local seq = 0
local stats = {
    hits = 0,
    misses = 0,
    evictions = 0,
}

local function readClock()
    if type(customNow) == "function" then
        return tonumber(customNow()) or 0
    end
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

local function nextStamp()
    local now = readClock()
    seq = seq + 1
    return now, seq
end

local function isValidEntry(entry)
    return type(entry) == "table" and type(entry.link) == "string" and entry.link ~= ""
end

local function sanitizeAndCount(target)
    local badKeys = {}
    local valid = 0
    for k, v in pairs(target) do
        if type(k) == "string" and isValidEntry(v) then
            if type(v.t) ~= "number" then
                v.t = tonumber(v.t) or 0
            end
            if type(v.s) ~= "number" then
                v.s = tonumber(v.s) or 0
            end
            valid = valid + 1
        else
            badKeys[#badKeys + 1] = k
        end
    end
    for i = 1, #badKeys do
        target[badKeys[i]] = nil
    end
    return valid
end

local function compareOldestFirst(a, b)
    if a.t ~= b.t then
        return a.t < b.t
    end
    if a.s ~= b.s then
        return a.s < b.s
    end
    return a.key < b.key
end

function SuffixCache:GetMaxEntries()
    return MAX_ENTRIES
end

function SuffixCache:Init(backingTable, nowFn)
    if type(nowFn) == "function" then
        customNow = nowFn
    else
        customNow = nil
    end

    if type(backingTable) == "table" then
        store = backingTable
        isPersistent = true
    else
        store = fallbackStore
        isPersistent = false
    end

    entryCount = sanitizeAndCount(store)
    seq = 0
    for _, v in pairs(store) do
        if v.s > seq then
            seq = v.s
        end
    end
    stats.hits = 0
    stats.misses = 0
    stats.evictions = 0

    return isPersistent
end

function SuffixCache:MakeKey(itemKey)
    if type(itemKey) ~= "table" then
        return nil
    end
    local itemID = tonumber(itemKey.itemID)
    local suffix = tonumber(itemKey.itemSuffix)
    if not itemID or itemID <= 0 or not suffix or suffix == 0 then
        return nil
    end
    local level = tonumber(itemKey.itemLevel) or 0
    if level < 0 then
        level = 0
    end
    return string.format("%d:%d:%d", math.floor(itemID), math.floor(level), math.floor(suffix))
end

function SuffixCache:Get(itemKey)
    local key = self:MakeKey(itemKey)
    if not key then
        stats.misses = stats.misses + 1
        return nil
    end

    local entry = store[key]
    if isValidEntry(entry) then
        local t, s = nextStamp()
        entry.t = t
        entry.s = s
        stats.hits = stats.hits + 1
        return entry.link
    end

    if entry ~= nil then
        store[key] = nil
        if entryCount > 0 then
            entryCount = entryCount - 1
        end
    end

    stats.misses = stats.misses + 1
    return nil
end

function SuffixCache:Set(itemKey, link, maxEntries)
    local key = self:MakeKey(itemKey)
    if not key then
        return false
    end
    if type(link) ~= "string" or link == "" then
        return false
    end

    local existing = store[key]
    local isNew = not isValidEntry(existing)
    local t, s = nextStamp()

    store[key] = {
        link = link,
        t = t,
        s = s,
    }

    if isNew then
        entryCount = entryCount + 1
    end

    local cap = tonumber(maxEntries)
    if cap == nil then
        cap = MAX_ENTRIES
    else
        cap = math.floor(cap)
    end

    if cap >= 0 and entryCount > cap then
        self:Prune(cap)
    end

    return true
end

function SuffixCache:Prune(maxEntries)
    local cap = tonumber(maxEntries)
    if cap == nil then
        cap = MAX_ENTRIES
    else
        cap = math.floor(cap)
    end
    if cap < 0 then
        cap = 0
    end

    local entries = {}
    local badKeys = {}
    for k, v in pairs(store) do
        if type(k) == "string" and isValidEntry(v) then
            entries[#entries + 1] = {
                key = k,
                t = tonumber(v.t) or 0,
                s = tonumber(v.s) or 0,
            }
        else
            badKeys[#badKeys + 1] = k
        end
    end

    for i = 1, #badKeys do
        store[badKeys[i]] = nil
    end

    local total = #entries
    if total <= cap then
        entryCount = total
        return 0
    end

    table.sort(entries, compareOldestFirst)

    local removeCount = total - cap
    for i = 1, removeCount do
        store[entries[i].key] = nil
    end

    entryCount = cap
    stats.evictions = stats.evictions + removeCount
    return removeCount
end

function SuffixCache:Clear()
    local keys = {}
    for k in pairs(store) do
        keys[#keys + 1] = k
    end
    for i = 1, #keys do
        store[keys[i]] = nil
    end
    entryCount = 0
    stats.hits = 0
    stats.misses = 0
    stats.evictions = 0
end

function SuffixCache:Count()
    return entryCount
end

function SuffixCache:GetStats()
    return {
        count = entryCount,
        hits = stats.hits,
        misses = stats.misses,
        evictions = stats.evictions,
        persistent = isPersistent,
    }
end
