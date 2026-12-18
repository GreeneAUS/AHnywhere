local function EnsureDB()
    if type(AHnywhere_DB) ~= "table" then
        AHnywhere_DB = {}
    end
    if type(AHnywhere_DB.names) ~= "table" then
        AHnywhere_DB.names = {}
    end
    if type(AHnywhere_DB.info) ~= "table" then
        AHnywhere_DB.info = {}
    end
end

EnsureDB()

local RED_R, RED_G, RED_B = 197 / 255, 16 / 255, 16 / 255
local VISIBLE = 12
local ROW_H = 20

local hits = {}
local offset = 0
local selectedId = nil
local searchText = ""
local applying = false
local appliedStamp = nil
local publishedStamp = nil
local cjHooked = false
local hookTries = 0
local warned = false
local remindArmed = false
local remindedOnce = false
local nextRemindAt = nil
local remindPausedUntil = nil
local nameQueue = {}
local namePos = 1
local nameTicker = nil
local renderQueued = false
local remote = false
local atHouse = false
local openingSnapshot = false
local remoteHinted = false
local drillId = nil
local clearDrill = false
local queryKey = nil
local sortKey = "name"
local sortReverse = false
local selectedItem = nil
local selectedRung = nil
local browseView = {}
local originals = {}
local titleFs = nil
local titleSaved = nil
local modernTitleSaved = nil
local filterOverride = nil
local modernSkippedShow = false
local modernClosing = false
local modernFiltering = false
local auctionWrapped = false

local RefreshRemoteBrowse
local RestoreTitle
local UpdateRefreshButton
local HideRefreshButton

local frame, titleText, editBox, headerBlizz, headerUe, statusLine, rows, detail

local INV_SLOT = {
    INVTYPE_HEAD = 1,
    INVTYPE_NECK = 2,
    INVTYPE_SHOULDER = 3,
    INVTYPE_BODY = 4,
    INVTYPE_CHEST = 5,
    INVTYPE_WAIST = 6,
    INVTYPE_LEGS = 7,
    INVTYPE_FEET = 8,
    INVTYPE_WRIST = 9,
    INVTYPE_HAND = 10,
    INVTYPE_FINGER = 11,
    INVTYPE_TRINKET = 12,
    INVTYPE_WEAPON = 13,
    INVTYPE_SHIELD = 14,
    INVTYPE_RANGED = 15,
    INVTYPE_CLOAK = 16,
    INVTYPE_2HWEAPON = 17,
    INVTYPE_BAG = 18,
    INVTYPE_TABARD = 19,
    INVTYPE_ROBE = 5,
    INVTYPE_WEAPONMAINHAND = 21,
    INVTYPE_WEAPONOFFHAND = 22,
    INVTYPE_HOLDABLE = 23,
    INVTYPE_AMMO = 24,
    INVTYPE_THROWN = 25,
    INVTYPE_RANGEDRIGHT = 26,
    INVTYPE_QUIVER = 27,
    INVTYPE_RELIC = 28,
}

local function Say(msg)
    local chat = DEFAULT_CHAT_FRAME
    if chat then
        chat:AddMessage("|cffc51010AHnywhere|r " .. msg)
    end
end

local function Snapshot()
    local snap = AHnywhere_SNAPSHOT
    if type(snap) ~= "table" or snap.v ~= 1 or type(snap.items) ~= "table" then
        return nil
    end
    return snap
end

local function ItemCount(items)
    local n = 0
    for _ in pairs(items) do
        n = n + 1
    end
    return n
end

local function NowUnix()
    if type(GetServerTime) == "function" then
        local ok, server = pcall(GetServerTime)
        server = ok and tonumber(server) or 0
        if server > 1000000000 then
            return server
        end
    end
    return time()
end

local function Age(unix)
    unix = tonumber(unix) or 0
    if unix <= 0 then
        return "no snapshot"
    end
    local secs = NowUnix() - unix
    if secs < 0 then
        secs = 0
    end
    local stamp = date("!%Y-%m-%d %H:%M UTC", unix)
    local mins = math.floor(secs / 60)
    if mins < 1 then
        return stamp .. " (just now)"
    end
    if mins < 60 then
        return stamp .. " (" .. mins .. " min ago)"
    end
    local hours = math.floor(mins / 60)
    return stamp .. " (" .. hours .. " h " .. (mins % 60) .. " min ago)"
end

local function SnapshotIsStale()
    local snap = Snapshot()
    local unix = snap and tonumber(snap.updated) or 0
    if unix <= 0 then
        return false
    end
    return NowUnix() - unix > 3600
end

local function StaleMessage()
    local snap = Snapshot()
    local when = snap and Age(snap.updated) or "no snapshot"
    return "Prices are more than an hour old (" .. when .. "). Blizzard updates auction prices once an hour. Type /reload to load the latest."
end

local function RemindEvery()
    local n = tonumber(AHnywhere_REMIND)
    if n == nil then
        return -1
    end
    return n
end

local function NoteReminded()
    remindedOnce = true
    local every = RemindEvery()
    if every > 0 then
        nextRemindAt = NowUnix() + every
    end
end

local function NextPriceHour()
    local now = NowUnix()
    local snap = Snapshot()
    local updated = snap and tonumber(snap.updated) or 0
    if updated <= 0 then
        return now - (now % 3600) + 3600
    end
    local elapsed = now - updated
    if elapsed < 0 then
        elapsed = 0
    end
    local untilAt = updated + (math.floor(elapsed / 3600) + 1) * 3600
    if untilAt <= now then
        untilAt = now + 3600
    end
    return untilAt
end

local function PauseLink()
    return "|cffc51010|Hahnywhere:pause|h[Pause until next hour]|h|r"
end

local function PauseReminders()
    local untilAt = NextPriceHour()
    remindPausedUntil = untilAt
    Say("Reminders paused until " .. date("!%H:%M UTC", untilAt) .. ". They return then if prices are still old.")
end

local function IsPauseLink(value)
    if type(value) ~= "string" then
        return false
    end
    if value:sub(1, 15) == "ahnywhere:pause" then
        return true
    end
    return value:find("|Hahnywhere:pause|h", 1, true) ~= nil
end

local function HandleChatLink(...)
    for i = 1, select("#", ...) do
        if IsPauseLink(select(i, ...)) then
            PauseReminders()
            return true
        end
    end
    return false
end

if type(ChatFrame_OnHyperlinkShow) == "function" then
    local origHyperlink = ChatFrame_OnHyperlinkShow
    function ChatFrame_OnHyperlinkShow(...)
        if HandleChatLink(...) then
            return
        end
        return origHyperlink(...)
    end
elseif type(hooksecurefunc) == "function" and type(SetItemRef) == "function" then
    hooksecurefunc("SetItemRef", function(...)
        HandleChatLink(...)
    end)
end

local function MaybeRemind()
    if not remindArmed then
        return
    end
    if remindPausedUntil and NowUnix() < remindPausedUntil then
        return
    end
    local every = RemindEvery()
    if every == 0 or not SnapshotIsStale() then
        return
    end
    if every < 0 then
        if remindedOnce then
            return
        end
        Say(StaleMessage())
        NoteReminded()
        return
    end
    local now = NowUnix()
    if nextRemindAt and now < nextRemindAt then
        return
    end
    Say(StaleMessage() .. " " .. PauseLink())
    nextRemindAt = now + every
    remindedOnce = true
end

local function Coin(copper)
    copper = tonumber(copper)
    if not copper or copper <= 0 then
        return "-"
    end
    copper = math.floor(copper + 0.5)
    if GetCoinTextureString then
        return GetCoinTextureString(copper)
    end
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then
        parts[#parts + 1] = g .. "g"
    end
    if s > 0 or g > 0 then
        parts[#parts + 1] = s .. "s"
    end
    parts[#parts + 1] = c .. "c"
    return table.concat(parts, " ")
end

local function GameMode()
    local rules = C_GameRules
    if not (rules and rules.GetCurrentGameModeRecordID) then
        return nil
    end
    local ok, id = pcall(rules.GetCurrentGameModeRecordID)
    if ok and type(id) == "number" and id > 0 then
        return id
    end
    return nil
end

local function CharacterFaction()
    local first, second = UnitFactionGroup("player")
    if first == "Alliance" or first == "Horde" then
        return first
    end
    if second == "Alliance" or second == "Horde" then
        return second
    end
    return nil
end

local function RulesetMode(token)
    if token == "pvp" then
        return 14
    end
    if token == "pve" or token == "normal" then
        return 15
    end
    if token == "rp" or token == "roleplay" then
        return 16
    end
    if token == "rppvp" or token == "rp-pvp" then
        return 18
    end
    return nil
end

local function FactionName(token)
    if type(token) ~= "string" then
        return nil
    end
    local lower = token:lower()
    if lower == "alliance" then
        return "Alliance"
    end
    if lower == "horde" then
        return "Horde"
    end
    return nil
end

local function TargetMode(snap)
    if type(snap) ~= "table" then
        return nil
    end
    local mode = tonumber(snap.gameMode)
    if mode and mode > 0 then
        return mode
    end
    return RulesetMode(snap.ruleset)
end

local function TargetFaction(snap)
    if type(snap) ~= "table" then
        return nil
    end
    return FactionName(snap.faction)
end

local function TargetCjKey(snap)
    if type(snap) ~= "table" then
        return nil
    end
    if type(snap.cjKey) == "string" and snap.cjKey ~= "" then
        return snap.cjKey
    end
    local mode = TargetMode(snap)
    local faction = TargetFaction(snap)
    if mode and faction then
        return "gm" .. tostring(mode) .. "-" .. faction
    end
    return nil
end

local function HouseLabel(snap)
    if type(snap) == "table" and type(snap.label) == "string" and snap.label ~= "" then
        return snap.label
    end
    if type(snap) ~= "table" then
        return "selected house"
    end
    local region = type(snap.region) == "string" and snap.region:upper() or ""
    local rule = ""
    local mode = TargetMode(snap)
    if mode == 14 then
        rule = "PvP"
    elseif mode == 15 then
        rule = "PvE"
    elseif mode == 16 then
        rule = "RP"
    elseif mode == 18 then
        rule = "RP PvP"
    end
    local faction = TargetFaction(snap) or ""
    local label = region
    if rule ~= "" then
        label = label .. " " .. rule
    end
    if faction ~= "" then
        label = label .. " " .. faction
    end
    if label ~= "" then
        return label
    end
    return "selected house"
end

local function IsTargetCharacter()
    local snap = Snapshot()
    local wantFaction = TargetFaction(snap)
    local wantMode = TargetMode(snap)
    if not wantFaction or not wantMode then
        return false
    end
    return CharacterFaction() == wantFaction and GameMode() == wantMode
end

local function CharacterWords()
    local faction = CharacterFaction() or "unknown faction"
    local mode = GameMode()
    local ruleset = "ruleset " .. tostring(mode)
    if mode == 14 then
        ruleset = "PvP"
    elseif mode == 15 then
        ruleset = "PvE"
    elseif mode == 16 then
        ruleset = "RP"
    elseif mode == 18 then
        ruleset = "RP PvP"
    elseif mode == nil then
        ruleset = "unknown ruleset"
    end
    return faction .. " " .. ruleset
end

local function ItemName(id)
    EnsureDB()
    local saved = AHnywhere_DB.names[id]
    if type(saved) == "string" and saved ~= "" then
        return saved
    end
    return "#" .. tostring(id)
end

local function IsContainerClass(classID)
    if classID == nil then
        return false
    end
    if Enum and Enum.ItemClass then
        if classID == Enum.ItemClass.Container or classID == Enum.ItemClass.Quiver then
            return true
        end
    end
    return classID == 1 or classID == 11
end

local slotTip

local function ReadBagSlots(id, name)
    if type(name) == "string" then
        local fromName = name:match("(%d+)%s+[Ss]lot")
        if fromName then
            return tonumber(fromName)
        end
    end
    if not CreateFrame then
        return nil
    end
    if not slotTip then
        slotTip = CreateFrame("GameTooltip", "AHnywhereSlotTip", nil, "GameTooltipTemplate")
        slotTip:SetOwner(UIParent, "ANCHOR_NONE")
    end
    slotTip:ClearLines()
    if slotTip.SetItemByID then
        pcall(slotTip.SetItemByID, slotTip, id)
    elseif slotTip.SetHyperlink then
        pcall(slotTip.SetHyperlink, slotTip, "item:" .. id)
    end
    local lines = slotTip.NumLines and slotTip:NumLines() or 0
    for i = 1, lines do
        local left = _G["AHnywhereSlotTipTextLeft" .. i]
        local text = left and left.GetText and left:GetText()
        if type(text) == "string" then
            local slots = text:match("(%d+)%s+[Ss]lot")
            if slots then
                return tonumber(slots)
            end
        end
    end
end

local function RememberItem(id)
    id = tonumber(id)
    if not id then
        return false
    end
    local name, quality, reqLevel, equipLoc, icon, classID, subclassID
    if GetItemInfo then
        local _
        name, _, quality, _, reqLevel, _, _, _, equipLoc, icon, _, classID, subclassID = GetItemInfo(id)
    end
    if (type(name) ~= "string" or name == "") and C_Item and C_Item.GetItemInfo then
        local a, _, c, _, e, _, _, _, i, j, _, l, m = C_Item.GetItemInfo(id)
        if type(a) == "table" then
            name = a.itemName or a.name
            quality = a.itemQuality or a.quality
            reqLevel = a.minLevel or a.itemMinLevel
            equipLoc = a.equipLoc or a.itemEquipLoc
            icon = a.iconFileID or a.itemTexture or a.icon
            classID = a.classID
            subclassID = a.subClassID or a.subclassID
        elseif type(a) == "string" then
            name = a
            quality = c
            reqLevel = e
            equipLoc = i
            icon = j
            classID = l
            subclassID = m
        end
    end
    if type(name) ~= "string" or name == "" then
        if C_Item and C_Item.GetItemNameByID then
            name = C_Item.GetItemNameByID(id)
        end
    end
    if GetItemInfoInstant then
        local _, _, _, instantEquip, instantIcon, instantClass, instantSub = GetItemInfoInstant(id)
        if classID == nil then
            classID = instantClass
        end
        if subclassID == nil then
            subclassID = instantSub
        end
        if (equipLoc == nil or equipLoc == "") and type(instantEquip) == "string" then
            equipLoc = instantEquip
        end
        if (icon == nil or icon == "") and (type(instantIcon) == "string" or type(instantIcon) == "number") then
            icon = instantIcon
        end
    end
    if type(icon) ~= "string" and type(icon) ~= "number" and C_Item and C_Item.GetItemIconByID then
        icon = C_Item.GetItemIconByID(id)
    end
    local named = type(name) == "string" and name ~= ""
    if not named and classID == nil then
        return false
    end
    EnsureDB()
    local prev = AHnywhere_DB.info[id]
    local inv
    if C_Item and C_Item.GetItemInventoryTypeByID then
        local ok, value = pcall(C_Item.GetItemInventoryTypeByID, id)
        if ok and type(value) == "number" then
            inv = value
        end
    end
    if inv == nil and type(equipLoc) == "string" then
        inv = INV_SLOT[equipLoc]
    elseif inv == 20 then
        inv = 5
    end
    if type(prev) == "table" then
        if classID == nil then
            classID = prev.class
        end
        if subclassID == nil then
            subclassID = prev.sub
        end
        if inv == nil then
            inv = prev.inv
        end
        if icon == nil or icon == "" then
            icon = prev.icon
        end
        if quality == nil then
            quality = prev.q
        end
        if reqLevel == nil then
            reqLevel = prev.lvl
        end
    end
    local q = tonumber(quality)
    local classNum = tonumber(classID)
    local slots = type(prev) == "table" and prev.slots or nil
    if IsContainerClass(classNum) then
        slots = ReadBagSlots(id, name) or slots
    end
    local changed = (named and AHnywhere_DB.names[id] ~= name) or type(prev) ~= "table" or prev.class == nil
    if named then
        AHnywhere_DB.names[id] = name
    end
    AHnywhere_DB.info[id] = {
        q = q,
        lvl = tonumber(reqLevel) or 0,
        class = classNum,
        sub = tonumber(subclassID),
        inv = inv,
        icon = icon,
        slots = slots,
    }
    return changed or (type(prev) == "table" and prev.class == nil and AHnywhere_DB.info[id].class ~= nil)
end

local function AttachLadder(scan)
    local snap = Snapshot()
    if not snap or type(scan) ~= "table" or scan.ahnywhereLadder or type(scan.items) ~= "table" then
        return
    end
    for id, row in pairs(scan.items) do
        local src = snap.items[id] or snap.items[tonumber(id)]
        if type(row) == "table" and type(src) == "table" and type(src.ladder) == "table" then
            row.ladder = src.ladder
            if src.med and not row.median then
                row.median = src.med
            end
            if src.avg and not row.avgUnit then
                row.avgUnit = src.avg
            end
        end
    end
    scan.ahnywhereLadder = true
end

local function TryHookJournal()
    if cjHooked then
        return true
    end
    local found
    for _, value in pairs(_G) do
        if type(value) == "table" and type(value.CurrentScan) == "function" and type(value.CommunityPrices) == "table" then
            found = value
            break
        end
    end
    if not found then
        return false
    end
    local original = found.CurrentScan
    function found:CurrentScan(key)
        local scan = original(self, key)
        local effective = key
        if effective == nil and self.RealmKey then
            effective = self:RealmKey()
        end
        local key = TargetCjKey(Snapshot())
        if key and effective == key and type(scan) == "table" and scan.community then
            AttachLadder(scan)
        end
        return scan
    end
    cjHooked = true
    return true
end

local function RetryHookJournal()
    if cjHooked or hookTries >= 6 then
        return
    end
    hookTries = hookTries + 1
    if TryHookJournal() then
        return
    end
    if C_Timer then
        C_Timer.After(2, RetryHookJournal)
    end
end

local function PublishJournal(snap)
    local houses = {}
    local existing = rawget(_G, "CraftersJournalPrices")
    if type(existing) == "table" and type(existing.houses) == "table" then
        for key, value in pairs(existing.houses) do
            houses[key] = value
        end
    end
    local key = TargetCjKey(snap)
    if not key then
        TryHookJournal()
        return
    end
    local prev = houses[key]
    local prevTime = type(prev) == "table" and tonumber(prev.time) or 0
    if prevTime > (tonumber(snap.updated) or 0) then
        TryHookJournal()
        return
    end
    houses[key] = {
        time = snap.updated,
        total = snap.total or 0,
        items = snap.cj or ";",
    }
    local region = "us"
    if type(snap.region) == "string" and snap.region ~= "" then
        region = snap.region
    end
    _G.CraftersJournalPrices = {
        v = 1,
        region = region,
        generated = snap.updated,
        houses = houses,
    }
    TryHookJournal()
end

local function AuctionatorLastScan()
    local saved = Auctionator and Auctionator.SavedState
    if type(saved) ~= "table" then
        return 0
    end
    local replicate = tonumber(saved.TimeOfLastReplicateScan) or 0
    local browse = tonumber(saved.TimeOfLastBrowseScan) or 0
    if replicate > browse then
        return replicate
    end
    return browse
end

local function ApplyAuctionator(snap)
    local db = Auctionator and Auctionator.Database
    if not (db and db.SetPrice) then
        Say("Auctionator is not loaded. /ah still searches these prices.")
        return
    end
    local stamp = tonumber(snap.updated) or 0
    if AuctionatorLastScan() >= stamp and stamp > 0 then
        Say("Kept Auctionator's newer in-game scan. /ah still shows the hourly snapshot.")
        return
    end
    if applying or appliedStamp == stamp then
        return
    end
    applying = true
    local ids = {}
    for id, row in pairs(snap.items) do
        if type(row) == "table" and tonumber(row.min) and row.min > 0 then
            ids[#ids + 1] = id
        end
    end
    local index = 1
    local function Step()
        local budget = 0
        while index <= #ids and budget < 400 do
            local id = ids[index]
            local row = snap.items[id]
            local ok, err = pcall(db.SetPrice, db, tostring(id), row.min, row.qty or 0)
            if not ok then
                applying = false
                Say("Auctionator rejected a price (" .. tostring(err) .. "). /ah still searches.")
                return
            end
            index = index + 1
            budget = budget + 1
        end
        if index <= #ids then
            C_Timer.After(0, Step)
            return
        end
        applying = false
        appliedStamp = stamp
        Say("Auctionator prices updated for " .. #ids .. " items. They save when you log out.")
    end
    if #ids == 0 then
        applying = false
        Say("The snapshot has no priced items yet. Run update.ps1, then /reload.")
        return
    end
    Step()
end

local function ApplyPrices()
    local snap = Snapshot()
    if not snap or (tonumber(snap.updated) or 0) <= 0 then
        return
    end
    local mode = GameMode()
    if mode == nil then
        return
    end
    if IsTargetCharacter() then
        local stamp = tonumber(snap.updated) or 0
        if publishedStamp ~= stamp then
            PublishJournal(snap)
            publishedStamp = stamp
        end
        ApplyAuctionator(snap)
        if not warned then
            warned = true
            remindArmed = true
            local count = ItemCount(snap.items)
            local line = HouseLabel(snap) .. ", " .. count .. " items, Blizzard " .. Age(snap.updated) .. ". /ah to search."
            if SnapshotIsStale() then
                NoteReminded()
                line = line .. " " .. StaleMessage()
                if RemindEvery() > 0 then
                    line = line .. " " .. PauseLink()
                end
            else
                line = line .. " /reload after the next updater run."
            end
            Say(line)
        end
        return
    end
    if not warned then
        warned = true
        remindArmed = true
        Say("This character is " .. CharacterWords() .. ". " .. HouseLabel(snap) .. " prices were left out of Crafter's Journal and Auctionator. /ah still searches that house.")
    end
end

local function QueueNames()
    EnsureDB()
    wipe(nameQueue)
    namePos = 1
    local snap = Snapshot()
    if not snap then
        return
    end
    for id in pairs(snap.items) do
        local info = AHnywhere_DB.info[id]
        local named = type(AHnywhere_DB.names[id]) == "string"
        local known = named and type(info) == "table" and info.class ~= nil
        if AHnywhere_DB.names[id] ~= false and not known then
            nameQueue[#nameQueue + 1] = id
        end
    end
end

local function NameProgress()
    local snap = Snapshot()
    if not snap then
        return ""
    end
    local total = ItemCount(snap.items)
    local known = 0
    for id in pairs(snap.items) do
        if type(AHnywhere_DB.names[id]) == "string" then
            known = known + 1
        end
    end
    return "Names " .. known .. "/" .. total
end

local houseFrame

local function SnapshotHouse()
    if AuctionHouseFrame then
        houseFrame = AuctionHouseFrame
    end
    return houseFrame
end

local function QueueRender()
    local customOpen = frame and frame:IsShown()
    local house = SnapshotHouse()
    local auctionOpen = remote and ((house and house:IsShown()) or (AuctionFrame and AuctionFrame:IsShown()))
    if renderQueued or (not customOpen and not auctionOpen) then
        return
    end
    renderQueued = true
    if not C_Timer then
        renderQueued = false
        if customOpen and frame.Refresh then
            frame:Refresh()
        end
        if RefreshRemoteBrowse then
            RefreshRemoteBrowse()
        end
        return
    end
    C_Timer.After(0.25, function()
        renderQueued = false
        if frame and frame:IsShown() then
            frame:Refresh()
        end
        if RefreshRemoteBrowse then
            RefreshRemoteBrowse()
        end
    end)
end

local function PumpNames()
    EnsureDB()
    local n = 0
    while namePos <= #nameQueue and n < 40 do
        local id = nameQueue[namePos]
        namePos = namePos + 1
        n = n + 1
        local info = AHnywhere_DB.info[id]
        local needsClass = type(info) ~= "table" or info.class == nil
        if not RememberItem(id) or needsClass then
            if C_Item and C_Item.RequestLoadItemDataByID then
                pcall(C_Item.RequestLoadItemDataByID, id)
            end
        end
    end
    if n > 0 then
        QueueRender()
    end
    if namePos > #nameQueue and nameTicker then
        nameTicker:Cancel()
        nameTicker = nil
    end
end

local function StartNames()
    QueueNames()
    if nameTicker then
        nameTicker:Cancel()
        nameTicker = nil
    end
    if #nameQueue == 0 or not C_Timer then
        return
    end
    nameTicker = C_Timer.NewTicker(0.05, PumpNames)
end

local function MaxOffset()
    local extra = #hits - VISIBLE
    if extra < 0 then
        return 0
    end
    return extra
end

local function LadderText(row)
    if type(row) ~= "table" or type(row.ladder) ~= "table" then
        return "No price ladder for this item."
    end
    local lines = {}
    local i = 1
    while row.ladder[i] and row.ladder[i + 1] and #lines < 8 do
        lines[#lines + 1] = Coin(row.ladder[i]) .. " x " .. row.ladder[i + 1]
        i = i + 2
    end
    if row.ladder[i] then
        lines[#lines + 1] = "..."
    end
    if #lines == 0 then
        return "No price ladder for this item."
    end
    return table.concat(lines, "   ")
end

local function ShowDetail(id)
    local snap = Snapshot()
    local row = snap and snap.items[id]
    if not row then
        detail:SetText("")
        return
    end
    detail:SetText(ItemName(id)
        .. "   min " .. Coin(row.min)
        .. "   median " .. Coin(row.med)
        .. "   average " .. Coin(row.avg)
        .. "   qty " .. (row.qty or 0)
        .. "   listings " .. (row.n or 0)
        .. "   Undermine " .. Coin(row.uePrice) .. " x " .. (row.ueQty or 0)
        .. "\n" .. LadderText(row))
end

local function RenderRows()
    if offset < 0 then
        offset = 0
    end
    if offset > MaxOffset() then
        offset = MaxOffset()
    end
    for i = 1, VISIBLE do
        local row = rows[i]
        local id = hits[offset + i]
        if not id then
            row:Hide()
        else
            row:Show()
            row.itemId = id
            row.name:SetText(ItemName(id))
            local snap = Snapshot()
            local data = snap and snap.items[id]
            if data then
                row.min:SetText(Coin(data.min))
                row.med:SetText(Coin(data.med))
                row.avg:SetText(Coin(data.avg))
                row.qty:SetText(tostring(data.qty or 0))
                row.n:SetText(tostring(data.n or 0))
                row.ue:SetText(Coin(data.uePrice))
            end
            if id == selectedId then
                row.bg:SetColorTexture(RED_R, RED_G, RED_B, 0.45)
            elseif i % 2 == 0 then
                row.bg:SetColorTexture(1, 1, 1, 0.04)
            else
                row.bg:SetColorTexture(1, 1, 1, 0.08)
            end
        end
    end
end

local function RunSearch(query)
    local snap = Snapshot()
    wipe(hits)
    offset = 0
    selectedId = nil
    searchText = query or ""
    if not snap or (tonumber(snap.updated) or 0) <= 0 then
        statusLine:SetText("No snapshot yet. Run update.ps1, then /reload.")
        detail:SetText("")
        RenderRows()
        return
    end
    local q = strtrim(searchText):lower()
    if q == "" then
        statusLine:SetText("Type an item name or item id. " .. NameProgress())
        detail:SetText("")
        RenderRows()
        return
    end
    local exact = tonumber(q)
    for id in pairs(snap.items) do
        local name = AHnywhere_DB.names[id]
        local asText = tostring(id)
        local nameHit = type(name) == "string" and name:lower():find(q, 1, true)
        if asText == q or nameHit then
            hits[#hits + 1] = id
        end
    end
    table.sort(hits, function(a, b)
        if exact and a == exact then
            return true
        end
        if exact and b == exact then
            return false
        end
        return ItemName(a):lower() < ItemName(b):lower()
    end)
    local shown = #hits
    local label = shown .. " match"
    if shown ~= 1 then
        label = label .. "es"
    end
    if shown > 100 then
        while #hits > 100 do
            hits[#hits] = nil
        end
        label = "100 of " .. shown .. " matches"
    end
    statusLine:SetText(label .. ". " .. NameProgress())
    if hits[1] then
        selectedId = hits[1]
        ShowDetail(hits[1])
    else
        detail:SetText("No priced item matched.")
    end
    RenderRows()
end

local function RefreshHeader()
    local snap = Snapshot()
    if not snap then
        headerBlizz:SetText("Blizzard: snapshot missing")
        headerUe:SetText("Undermine: snapshot missing")
        return
    end
    local house = tonumber(snap.house)
    local houseBit = ""
    if house then
        houseBit = " house " .. tostring(house)
    end
    headerBlizz:SetText("Blizzard " .. HouseLabel(snap) .. houseBit .. "  " .. Age(snap.updated) .. "  " .. ItemCount(snap.items) .. " items")
    if titleText then
        titleText:SetText("AHnywhere  " .. HouseLabel(snap))
    end
    if tonumber(snap.ueUpdated) and snap.ueUpdated > 0 then
        headerUe:SetText("Undermine " .. HouseLabel(snap) .. "  " .. Age(snap.ueUpdated))
    else
        headerUe:SetText("Undermine: no file in this snapshot")
    end
end

local function ItemLink(id)
    id = tonumber(id)
    if not id then
        return nil
    end
    if GetItemInfo then
        local _, link = GetItemInfo(id)
        if type(link) == "string" and link ~= "" then
            return link
        end
    end
    if C_Item and C_Item.GetItemInfo then
        local info, link = C_Item.GetItemInfo(id)
        if type(info) == "table" then
            local found = info.itemLink or info.link
            if type(found) == "string" and found ~= "" then
                return found
            end
        elseif type(link) == "string" and link ~= "" then
            return link
        end
    end
    local name = ItemName(id)
    if type(name) ~= "string" or name == "" or name:sub(1, 1) == "#" then
        name = "Item"
    end
    return "|Hitem:" .. id .. "::::::::::|h[" .. name .. "]|h"
end

local function InsertItemLink(id)
    local link = ItemLink(id)
    if type(link) ~= "string" or link == "" then
        return false
    end
    local inserted = false
    if type(ChatEdit_InsertLink) == "function" then
        inserted = ChatEdit_InsertLink(link) and true or false
    elseif ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then
        inserted = ChatFrameUtil.InsertLink(link) and true or false
    end
    if inserted then
        return true
    end
    if type(ChatFrame_OpenChat) == "function" then
        ChatFrame_OpenChat(link)
        return true
    end
    if ChatFrameUtil and type(ChatFrameUtil.OpenChat) == "function" then
        ChatFrameUtil.OpenChat(link)
        return true
    end
    return false
end

local function WantsItemLink()
    return IsModifiedClick and IsModifiedClick("CHATLINK")
end

local function BuildFrame()
    if BackdropTemplateMixin then
        frame = CreateFrame("Frame", "AHnywhereFrame", UIParent, "BackdropTemplate")
    else
        frame = CreateFrame("Frame", "AHnywhereFrame", UIParent)
    end
    frame:SetSize(920, 460)
    frame:SetPoint("CENTER", 0, 40)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, rel, x, y = self:GetPoint()
        AHnywhere_DB.point = { point, rel, x, y }
    end)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(0.07, 0.07, 0.08, 0.96)
        frame:SetBackdropBorderColor(RED_R, RED_G, RED_B, 1)
    else
        local bg = frame:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.07, 0.07, 0.08, 0.96)
    end
    if AHnywhere_DB.point then
        frame:ClearAllPoints()
        frame:SetPoint(AHnywhere_DB.point[1], UIParent, AHnywhere_DB.point[2] or "CENTER", AHnywhere_DB.point[3] or 0, AHnywhere_DB.point[4] or 0)
    end

    titleText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleText:SetPoint("TOPLEFT", 14, -10)
    titleText:SetText("AHnywhere")

    local close = CreateFrame("Button", nil, frame)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -8, -8)
    local closeBg = close:CreateTexture(nil, "BACKGROUND")
    closeBg:SetAllPoints()
    closeBg:SetColorTexture(RED_R, RED_G, RED_B, 1)
    local closeText = close:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    closeText:SetPoint("CENTER")
    closeText:SetText("x")
    close:SetScript("OnClick", function()
        frame:Hide()
    end)

    headerBlizz = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    headerBlizz:SetPoint("TOPLEFT", 14, -34)
    headerBlizz:SetJustifyH("LEFT")
    headerUe = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    headerUe:SetPoint("TOPLEFT", 14, -50)
    headerUe:SetJustifyH("LEFT")

    editBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    editBox:SetSize(620, 22)
    editBox:SetPoint("TOPLEFT", 18, -74)
    editBox:SetAutoFocus(false)
    editBox:SetScript("OnEnterPressed", function(self)
        RunSearch(self:GetText() or "")
        self:ClearFocus()
    end)
    editBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        frame:Hide()
    end)

    local search = CreateFrame("Button", nil, frame)
    search:SetSize(90, 22)
    search:SetPoint("LEFT", editBox, "RIGHT", 10, 0)
    local searchBg = search:CreateTexture(nil, "BACKGROUND")
    searchBg:SetAllPoints()
    searchBg:SetColorTexture(RED_R, RED_G, RED_B, 1)
    local searchTextFs = search:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    searchTextFs:SetPoint("CENTER")
    searchTextFs:SetText("Search")
    search:SetScript("OnClick", function()
        RunSearch(editBox:GetText() or "")
    end)
    search:SetScript("OnEnter", function()
        searchBg:SetColorTexture(0.9, 0.12, 0.12, 1)
    end)
    search:SetScript("OnLeave", function()
        searchBg:SetColorTexture(RED_R, RED_G, RED_B, 1)
    end)

    local columns = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    columns:SetPoint("TOPLEFT", 14, -104)
    columns:SetText("Item")
    local colMin = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    colMin:SetPoint("TOPLEFT", 250, -104)
    colMin:SetText("Min")
    local colMed = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    colMed:SetPoint("TOPLEFT", 360, -104)
    colMed:SetText("Median")
    local colAvg = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    colAvg:SetPoint("TOPLEFT", 470, -104)
    colAvg:SetText("Average")
    local colQty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    colQty:SetPoint("TOPLEFT", 590, -104)
    colQty:SetText("Qty")
    local colN = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    colN:SetPoint("TOPLEFT", 660, -104)
    colN:SetText("Listings")
    local colUe = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    colUe:SetPoint("TOPLEFT", 740, -104)
    colUe:SetText("Undermine")

    local list = CreateFrame("Frame", nil, frame)
    list:SetPoint("TOPLEFT", 10, -122)
    list:SetPoint("TOPRIGHT", -10, -122)
    list:SetHeight(VISIBLE * ROW_H)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        RenderRows()
    end)

    rows = {}
    for i = 1, VISIBLE do
        local button = CreateFrame("Button", nil, list)
        button:SetSize(890, ROW_H)
        button:SetPoint("TOPLEFT", 4, -((i - 1) * ROW_H))
        button.bg = button:CreateTexture(nil, "BACKGROUND")
        button.bg:SetAllPoints()
        button.bg:SetColorTexture(1, 1, 1, 0.05)
        button.name = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.name:SetPoint("LEFT", 4, 0)
        button.name:SetWidth(230)
        button.name:SetJustifyH("LEFT")
        button.name:SetWordWrap(false)
        button.min = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.min:SetPoint("LEFT", 240, 0)
        button.min:SetWidth(100)
        button.min:SetJustifyH("LEFT")
        button.med = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.med:SetPoint("LEFT", 350, 0)
        button.med:SetWidth(100)
        button.med:SetJustifyH("LEFT")
        button.avg = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.avg:SetPoint("LEFT", 460, 0)
        button.avg:SetWidth(110)
        button.avg:SetJustifyH("LEFT")
        button.qty = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.qty:SetPoint("LEFT", 580, 0)
        button.qty:SetWidth(60)
        button.qty:SetJustifyH("LEFT")
        button.n = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.n:SetPoint("LEFT", 650, 0)
        button.n:SetWidth(70)
        button.n:SetJustifyH("LEFT")
        button.ue = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.ue:SetPoint("LEFT", 730, 0)
        button.ue:SetWidth(150)
        button.ue:SetJustifyH("LEFT")
        button:SetScript("OnClick", function(self)
            if WantsItemLink() then
                InsertItemLink(self.itemId)
                return
            end
            selectedId = self.itemId
            ShowDetail(self.itemId)
            RenderRows()
        end)
        rows[i] = button
    end

    statusLine = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    statusLine:SetPoint("BOTTOMLEFT", 14, 78)
    statusLine:SetJustifyH("LEFT")
    statusLine:SetText("Type an item name or item id.")

    detail = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detail:SetPoint("BOTTOMLEFT", 14, 12)
    detail:SetPoint("BOTTOMRIGHT", -14, 12)
    detail:SetHeight(60)
    detail:SetJustifyH("LEFT")
    detail:SetJustifyV("TOP")
    detail:SetWordWrap(true)

    frame:SetScript("OnShow", function()
        RefreshHeader()
        RunSearch(editBox:GetText() or searchText)
        if UpdateRefreshButton then
            UpdateRefreshButton()
        end
    end)
    frame:SetScript("OnHide", function()
        if HideRefreshButton then
            HideRefreshButton()
        end
    end)
    frame.Refresh = function()
        RefreshHeader()
        if searchText ~= "" then
            local keepOffset, keepSel = offset, selectedId
            RunSearch(searchText)
            selectedId = keepSel
            offset = keepOffset
            if offset > MaxOffset() then
                offset = MaxOffset()
            end
            if selectedId then
                ShowDetail(selectedId)
            end
            RenderRows()
        else
            statusLine:SetText("Type an item name or item id. " .. NameProgress())
        end
    end
    frame:Hide()
end

local function ShowWindow(query)
    if not frame then
        BuildFrame()
    end
    frame:Show()
    if UpdateRefreshButton then
        UpdateRefreshButton()
    end
    if query and query ~= "" then
        editBox:SetText(query)
        RunSearch(query)
    else
        RefreshHeader()
        editBox:SetFocus()
    end
end

local function ToggleWindow()
    if not frame then
        BuildFrame()
    end
    if frame:IsShown() then
        frame:Hide()
    else
        ShowWindow(nil)
    end
end

local rendering = false

local function PageSize()
    return NUM_AUCTION_ITEMS_PER_PAGE or 50
end

local function VisibleRows()
    return NUM_BROWSE_TO_DISPLAY or 8
end

local function TokenCategory()
    return AuctionFrame_DoesCategoryHaveFlag
        and AuctionFrameBrowse
        and AuctionFrame_DoesCategoryHaveFlag("WOW_TOKEN_FLAG", AuctionFrameBrowse.selectedCategoryIndex)
end

local function LevelBounds()
    if filterOverride then
        return filterOverride.minL or 0, filterOverride.maxL or 0
    end
    local minL = 0
    local maxL = 0
    if BrowseMinLevel and BrowseMinLevel.GetNumber then
        minL = BrowseMinLevel:GetNumber() or 0
    end
    if BrowseMaxLevel and BrowseMaxLevel.GetNumber then
        maxL = BrowseMaxLevel:GetNumber() or 0
    end
    return minL, maxL
end

local function WantUsable()
    if filterOverride then
        return filterOverride.usable and true or false
    end
    return IsUsableCheckButton and IsUsableCheckButton:GetChecked() and true or false
end

local function QualityFilter()
    if not AuctionFrameBrowse then
        return nil
    end
    local q = AuctionFrameBrowse.qualityIndex
    if type(q) ~= "number" or q < 0 then
        return nil
    end
    return q
end

local function QueryKey()
    local name = ""
    if BrowseName then
        name = BrowseName:GetText() or ""
    end
    local minL, maxL = LevelBounds()
    local cat, sub, subsub = 0, 0, 0
    local quality = -1
    if AuctionFrameBrowse then
        cat = AuctionFrameBrowse.selectedCategoryIndex or 0
        sub = AuctionFrameBrowse.selectedSubCategoryIndex or 0
        subsub = AuctionFrameBrowse.selectedSubSubCategoryIndex or 0
        if type(AuctionFrameBrowse.qualityIndex) == "number" then
            quality = AuctionFrameBrowse.qualityIndex
        end
    end
    local usable = WantUsable() and 1 or 0
    return name .. "\n" .. minL .. "\n" .. maxL .. "\n" .. cat .. "\n" .. sub .. "\n" .. subsub .. "\n" .. usable .. "\n" .. quality
end

local function ParseQueryText(raw)
    raw = strtrim(raw or "")
    if raw == "" then
        return nil
    end
    local exact = false
    local text = raw
    if DequoteString then
        local stripped = DequoteString(raw)
        if stripped ~= nil then
            exact = true
            text = stripped
        end
    end
    text = strtrim(text):lower()
    if text == "" then
        return nil
    end
    return {
        text = text,
        exact = exact,
        id = tonumber(text),
    }
end

local function CurrentQuery()
    if filterOverride then
        return filterOverride.query
    end
    local raw = ""
    if BrowseName then
        raw = BrowseName:GetText() or ""
    end
    return ParseQueryText(raw)
end

local function SelectedFilters()
    if filterOverride then
        return filterOverride.categoryFilters
    end
    if not AuctionCategories or not AuctionFrameBrowse then
        return nil
    end
    local cat = AuctionFrameBrowse.selectedCategoryIndex
    if not cat or not AuctionCategories[cat] then
        return nil
    end
    local node = AuctionCategories[cat]
    local sub = AuctionFrameBrowse.selectedSubCategoryIndex
    if sub and node.subCategories and node.subCategories[sub] then
        node = node.subCategories[sub]
    end
    local subsub = AuctionFrameBrowse.selectedSubSubCategoryIndex
    if subsub and node.subCategories and node.subCategories[subsub] then
        node = node.subCategories[subsub]
    end
    return node.filters
end

local function PassesCategory(info, filters)
    if not filters then
        return true
    end
    if type(info) ~= "table" or info.class == nil then
        return false
    end
    for i = 1, #filters do
        local f = filters[i]
        local ok = true
        if f.classID ~= nil and f.classID ~= info.class then
            ok = false
        end
        if ok and f.subClassID ~= nil and f.subClassID ~= info.sub then
            ok = false
        end
        if ok and f.inventoryType ~= nil and f.inventoryType ~= info.inv then
            ok = false
        end
        if ok then
            return true
        end
    end
    return false
end

local function IsItemUsable(id, info)
    if type(info) ~= "table" then
        return false
    end
    if IsUsableItem then
        return IsUsableItem(id) and true or false
    end
    if C_Item and C_Item.IsUsableItem then
        local ok, usable = pcall(C_Item.IsUsableItem, id)
        if ok then
            return usable and true or false
        end
    end
    return true
end

local function PassesFilters(id, info)
    if filterOverride and filterOverride.blockAll then
        return false
    end
    if not PassesCategory(info, SelectedFilters()) then
        return false
    end
    if filterOverride and filterOverride.qualities then
        if type(info) ~= "table" or not filterOverride.qualities[info.q] then
            return false
        end
    else
        local q = QualityFilter()
        if q ~= nil and (type(info) ~= "table" or info.q ~= q) then
            return false
        end
    end
    local minL, maxL = LevelBounds()
    if minL > 0 or maxL > 0 then
        if type(info) ~= "table" then
            return false
        end
        local lvl = info.lvl or 0
        if minL > 0 and lvl < minL then
            return false
        end
        if maxL > 0 and lvl > maxL then
            return false
        end
    end
    if WantUsable() and not IsItemUsable(id, info) then
        return false
    end
    return true
end

local function PassesQuery(id, query)
    if not query then
        return true
    end
    if query.id and id == query.id then
        return true
    end
    local name = AHnywhere_DB.names[id]
    if type(name) ~= "string" then
        return false
    end
    local lower = name:lower()
    if query.exact then
        return lower == query.text
    end
    return lower:find(query.text, 1, true) ~= nil
end

local function CategoryUsesSlots()
    local house = SnapshotHouse()
    local list = house and house.GetCategoriesList and house:GetCategoriesList()
    if not list or not list.GetCategoryData then
        return false
    end
    local ok, data = pcall(list.GetCategoryData, list)
    if not ok or type(data) ~= "table" or not data.GetDetailColumnStringUnsafe then
        return false
    end
    local readOk, text = pcall(data.GetDetailColumnStringUnsafe, data)
    return readOk and text ~= nil and text == AUCTION_HOUSE_BROWSE_HEADER_CONTAINER_SLOTS
end

local function RowMetric(info)
    if type(info) ~= "table" then
        return 0
    end
    if CategoryUsesSlots() then
        return info.slots or 0
    end
    return info.lvl or 0
end

local function SortBrowse()
    table.sort(browseView, function(a, b)
        local av, bv
        if sortKey == "buyout" then
            av = a.price or 0
            bv = b.price or 0
        elseif sortKey == "level" then
            av = a.level or 0
            bv = b.level or 0
        elseif sortKey == "qty" then
            av = a.qty or 0
            bv = b.qty or 0
        else
            av = a.sortName
            bv = b.sortName
        end
        if av ~= bv then
            if sortReverse then
                return av > bv
            end
            return av < bv
        end
        if a.sortName ~= b.sortName then
            return a.sortName < b.sortName
        end
        if a.id ~= b.id then
            return a.id < b.id
        end
        return (a.rung or 0) < (b.rung or 0)
    end)
end

local function AppendRungs(id, data, info)
    local level = RowMetric(info)
    local sortName = ItemName(id):lower()
    local ladder = data.ladder
    local n = 0
    if type(ladder) == "table" then
        local i = 1
        while ladder[i] and ladder[i + 1] do
            n = n + 1
            browseView[#browseView + 1] = {
                id = id,
                price = tonumber(ladder[i]) or 0,
                qty = tonumber(ladder[i + 1]) or 0,
                level = level,
                sortName = sortName,
                rung = n,
            }
            i = i + 2
        end
    end
    if n == 0 then
        browseView[#browseView + 1] = {
            id = id,
            price = tonumber(data.min) or 0,
            qty = tonumber(data.qty) or 0,
            level = level,
            sortName = sortName,
            rung = 1,
        }
    end
end

local function RebuildBrowse()
    wipe(browseView)
    local snap = Snapshot()
    if not snap or type(snap.items) ~= "table" or (tonumber(snap.updated) or 0) <= 0 then
        return false
    end
    local query = CurrentQuery()
    if drillId then
        local data = snap.items[drillId]
        local info = AHnywhere_DB.info[drillId]
        if type(data) ~= "table" or not PassesFilters(drillId, info) or not PassesQuery(drillId, query) then
            drillId = nil
        else
            AppendRungs(drillId, data, info)
            SortBrowse()
            return true
        end
    end
    for id, data in pairs(snap.items) do
        if type(data) == "table" then
            local info = AHnywhere_DB.info[id]
            if PassesFilters(id, info) and PassesQuery(id, query) then
                browseView[#browseView + 1] = {
                    id = id,
                    price = tonumber(data.min) or 0,
                    qty = tonumber(data.qty) or 0,
                    level = RowMetric(info),
                    sortName = ItemName(id):lower(),
                    rung = 0,
                }
            end
        end
    end
    SortBrowse()
    return true
end

local function TitleWidget()
    if not AuctionFrame then
        return nil
    end
    if AuctionFrame.TitleText then
        return AuctionFrame.TitleText
    end
    if AuctionFrame.TitleContainer and AuctionFrame.TitleContainer.TitleText then
        return AuctionFrame.TitleContainer.TitleText
    end
    return _G.AuctionFrameTitleText
end

local function SnapshotTitle()
    local snap = Snapshot()
    if not snap or (tonumber(snap.updated) or 0) <= 0 then
        return "AHnywhere snapshot missing"
    end
    local text = "AHnywhere  " .. HouseLabel(snap) .. "  " .. Age(snap.updated)
    if drillId then
        text = text .. "  |  " .. ItemName(drillId)
    end
    return text
end

local function ApplyTitle()
    if not remote then
        return
    end
    local house = SnapshotHouse()
    if house and house:IsShown() then
        local text = SnapshotTitle()
        local fs = house.TitleText
        if house.TitleContainer and house.TitleContainer.TitleText then
            fs = house.TitleContainer.TitleText
        end
        if modernTitleSaved == nil then
            if house.GetTitle then
                modernTitleSaved = house:GetTitle()
            elseif fs and fs.GetText then
                modernTitleSaved = fs:GetText()
            end
            if modernTitleSaved == nil then
                modernTitleSaved = ""
            end
        end
        if house.SetTitle then
            house:SetTitle(text)
        end
        if fs and fs.SetText then
            fs:SetText(text)
        end
        return
    end
    local fs = TitleWidget()
    if not fs or not fs.SetText then
        return
    end
    if titleSaved == nil then
        titleSaved = fs:GetText() or ""
        titleFs = fs
    end
    local snap = Snapshot()
    if not snap or (tonumber(snap.updated) or 0) <= 0 then
        fs:SetText("AHnywhere snapshot missing")
        return
    end
    local text = "AHnywhere  " .. HouseLabel(snap) .. "  " .. Age(snap.updated)
    if drillId then
        text = text .. "  |  " .. ItemName(drillId)
    end
    fs:SetText(text)
end

RestoreTitle = function()
    if titleFs and titleSaved ~= nil then
        titleFs:SetText(titleSaved)
    end
    local house = SnapshotHouse()
    if house and modernTitleSaved ~= nil then
        if house.SetTitle then
            house:SetTitle(modernTitleSaved)
        end
        local fs = house.TitleText
        if house.TitleContainer and house.TitleContainer.TitleText then
            fs = house.TitleContainer.TitleText
        end
        if fs and fs.SetText then
            fs:SetText(modernTitleSaved)
        end
    end
end

local function SetMoney(moneyFrame, copper)
    if not moneyFrame or not MoneyFrame_Update then
        return
    end
    local name = moneyFrame.GetName and moneyFrame:GetName()
    if name then
        MoneyFrame_Update(name, copper or 0)
    else
        MoneyFrame_Update(moneyFrame, copper or 0)
    end
end

local function SetSortArrow(button, active)
    if not button or not button.Arrow then
        return
    end
    if not active then
        button.Arrow:Hide()
        return
    end
    button.Arrow:Show()
    if sortReverse then
        button.Arrow:SetTexCoord(0, 0.5625, 1, 0)
    else
        button.Arrow:SetTexCoord(0, 0.5625, 0, 1)
    end
end

local function ShowWidget(widget)
    if widget and widget.Show then
        widget:Show()
    end
end

local function SelectedPrice()
    if not selectedItem then
        return nil
    end
    for i = 1, #browseView do
        local row = browseView[i]
        if row.id == selectedItem and row.rung == selectedRung then
            return row.price
        end
    end
    return nil
end

local function RenderBrowseBody()
    local pageSize = PageSize()
    local visible = VisibleRows()
    local page = AuctionFrameBrowse.page or 0
    local offset = 0
    if FauxScrollFrame_GetOffset and BrowseScrollFrame then
        offset = FauxScrollFrame_GetOffset(BrowseScrollFrame) or 0
    end
    local total = #browseView
    local pageStart = page * pageSize
    local onPage = total - pageStart
    if onPage < 0 then
        onPage = 0
    end
    if onPage > pageSize then
        onPage = pageSize
    end

    ShowWidget(BrowseBidButton)
    ShowWidget(BrowseBuyoutButton)
    ShowWidget(BrowseBidPrice)
    ShowWidget(BrowseQualitySort)
    ShowWidget(BrowseLevelSort)
    ShowWidget(BrowseDurationSort)
    ShowWidget(BrowseHighBidderSort)
    ShowWidget(BrowseCurrentBidSort)
    ShowWidget(BrowsePriceOptionsButtonFrame)
    ShowWidget(BrowsePrevPageButton)
    ShowWidget(BrowseNextPageButton)
    if BrowseWowTokenResults then
        BrowseWowTokenResults:Hide()
    end
    if BrowseSearchDotsText then
        BrowseSearchDotsText:Hide()
    end
    AuctionFrameBrowse.isSearching = nil

    if BrowseNoResultsText then
        if total == 0 then
            local snap = Snapshot()
            if not snap or (tonumber(snap.updated) or 0) <= 0 then
                BrowseNoResultsText:SetText("No snapshot yet. Run update.ps1, then /reload.")
            else
                BrowseNoResultsText:SetText("No priced item matched.")
            end
            BrowseNoResultsText:Show()
        else
            BrowseNoResultsText:Hide()
        end
    end

    local isLastSlotEmpty = false
    local wide = onPage < visible or (onPage == visible and total <= visible)
    for i = 1, visible do
        local button = _G["BrowseButton" .. i]
        if not button then
            break
        end
        button.ahnywhereSlot = i
        local indexOnPage = offset + i
        local globalIndex = pageStart + indexOnPage
        if indexOnPage > onPage then
            button:Hide()
            if i == visible then
                isLastSlotEmpty = true
            end
        else
            local row = browseView[globalIndex]
            button:Show()
            button.ahnywhereIndex = globalIndex
            local buttonName = "BrowseButton" .. i
            local highlight = _G[buttonName .. "Highlight"]
            if wide then
                button:SetWidth(625)
                if highlight then
                    highlight:SetWidth(589)
                end
                if BrowseCurrentBidSort then
                    BrowseCurrentBidSort:SetWidth(207)
                end
            else
                button:SetWidth(600)
                if highlight then
                    highlight:SetWidth(562)
                end
                if BrowseCurrentBidSort then
                    BrowseCurrentBidSort:SetWidth(184)
                end
            end
            local info = row and AHnywhere_DB.info[row.id]
            local itemName = _G[buttonName .. "Name"]
            if itemName then
                itemName:SetText(row and ItemName(row.id) or "")
                local color = type(info) == "table" and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[info.q]
                if color then
                    itemName:SetVertexColor(color.r, color.g, color.b)
                else
                    itemName:SetVertexColor(1, 1, 1)
                end
            end
            local levelText = _G[buttonName .. "Level"]
            if levelText then
                local lvl = type(info) == "table" and info.lvl or nil
                if lvl ~= nil then
                    if lvl > (UnitLevel("player") or 0) and RED_FONT_COLOR_CODE and FONT_COLOR_CODE_CLOSE then
                        levelText:SetText(RED_FONT_COLOR_CODE .. lvl .. FONT_COLOR_CODE_CLOSE)
                    else
                        levelText:SetText(lvl)
                    end
                else
                    levelText:SetText("")
                end
            end
            local closing = _G[buttonName .. "ClosingTimeText"]
            if closing then
                closing:SetText("")
            end
            local closingFrame = _G[buttonName .. "ClosingTime"]
            if closingFrame then
                closingFrame.tooltip = nil
            end
            local iconTexture = _G[buttonName .. "ItemIconTexture"]
            if iconTexture then
                local icon = type(info) == "table" and info.icon or nil
                if (icon == nil or icon == "") and row and C_Item and C_Item.GetItemIconByID then
                    icon = C_Item.GetItemIconByID(row.id)
                end
                if type(icon) == "string" or type(icon) == "number" then
                    iconTexture:SetTexture(icon)
                else
                    iconTexture:SetTexture(134400)
                end
                if row and type(info) == "table" and not IsItemUsable(row.id, info) then
                    iconTexture:SetVertexColor(1.0, 0.1, 0.1)
                else
                    iconTexture:SetVertexColor(1, 1, 1)
                end
            end
            local itemCount = _G[buttonName .. "ItemCount"]
            local qty = row and (row.qty or 0) or 0
            if itemCount then
                if qty > 1 then
                    itemCount:SetText(qty)
                    itemCount:Show()
                else
                    itemCount:Hide()
                end
            end
            local moneyFrame = _G[buttonName .. "MoneyFrame"]
            if moneyFrame then
                moneyFrame:Hide()
            end
            local yourBidText = _G[buttonName .. "YourBidText"]
            if yourBidText then
                yourBidText:Hide()
            end
            local buyoutFrame = _G[buttonName .. "BuyoutFrame"]
            local price = row and (row.price or 0) or 0
            if buyoutFrame then
                if price > 0 then
                    buyoutFrame:Show()
                    local moneyName = buyoutFrame.GetName and buyoutFrame:GetName()
                    if moneyName then
                        SetMoney(_G[moneyName .. "Money"], price)
                        local buyoutText = _G[moneyName .. "Text"]
                        if buyoutText and buyoutText.Text and buyoutText.Text.SetText then
                            buyoutText.Text:SetText(UNIT_BUYOUT_COST or BUYOUT or "Buyout")
                        end
                    end
                else
                    buyoutFrame:Hide()
                end
            end
            local highBidder = _G[buttonName .. "HighBidder"]
            if highBidder then
                highBidder.fullName = nil
                if highBidder.Name and highBidder.Name.SetText then
                    highBidder.Name:SetText("")
                elseif highBidder.SetText then
                    highBidder:SetText("")
                end
            end
            button.buyoutPrice = price
            button.itemCount = qty
            button.itemIndex = globalIndex
            if row and row.id == selectedItem and row.rung == selectedRung then
                button:LockHighlight()
            else
                button:UnlockHighlight()
            end
        end
    end

    if BrowseBidButton then
        BrowseBidButton:Enable()
    end
    if BrowseBuyoutButton then
        BrowseBuyoutButton:Enable()
    end
    local footerPrice = SelectedPrice()
    if BrowseBuyoutPrice then
        if footerPrice and footerPrice > 0 then
            SetMoney(BrowseBuyoutPrice, footerPrice)
            BrowseBuyoutPrice:Show()
        else
            BrowseBuyoutPrice:Hide()
        end
    end
    if footerPrice and MoneyInputFrame_SetCopper and BrowseBidPrice then
        MoneyInputFrame_SetCopper(BrowseBidPrice, footerPrice)
    end

    local showCount = false
    if total > pageSize and isLastSlotEmpty and onPage > 0 and BrowseSearchCountText then
        local itemsMin = pageStart + 1
        local itemsMax = pageStart + onPage
        if NUMBER_OF_RESULTS_TEMPLATE and BrowseSearchCountText.SetFormattedText then
            BrowseSearchCountText:SetFormattedText(NUMBER_OF_RESULTS_TEMPLATE, itemsMin, itemsMax, total)
        else
            BrowseSearchCountText:SetText(itemsMin .. "-" .. itemsMax .. " of " .. total)
        end
        BrowseSearchCountText:Show()
        showCount = true
    end
    if not showCount and BrowseSearchCountText then
        BrowseSearchCountText:Hide()
    end

    local pages = math.ceil(total / pageSize)
    if pages < 1 then
        pages = 1
    end
    local hasPages = total > pageSize
    if BrowsePrevPageButton then
        BrowsePrevPageButton.isEnabled = hasPages and page > 0
        if BrowsePrevPageButton.isEnabled then
            BrowsePrevPageButton:Enable()
        else
            BrowsePrevPageButton:Disable()
        end
    end
    if BrowseNextPageButton then
        BrowseNextPageButton.isEnabled = hasPages and page < pages - 1
        if BrowseNextPageButton.isEnabled then
            BrowseNextPageButton:Enable()
        else
            BrowseNextPageButton:Disable()
        end
    end

    local scrollCount = onPage
    if hasPages then
        scrollCount = onPage + 1
    end
    if FauxScrollFrame_Update and BrowseScrollFrame then
        FauxScrollFrame_Update(BrowseScrollFrame, scrollCount, visible, AUCTIONS_BUTTON_HEIGHT or 37)
    end

    if BrowseQualitySort then
        BrowseQualitySort:Enable()
    end
    if BrowseLevelSort then
        BrowseLevelSort:Enable()
    end
    if BrowseDurationSort then
        BrowseDurationSort:Enable()
    end
    if BrowseHighBidderSort then
        BrowseHighBidderSort:Enable()
    end
    if BrowseCurrentBidSort then
        BrowseCurrentBidSort:Enable()
    end
    if BrowsePriceOptionsButtonFrame and BrowsePriceOptionsButtonFrame.Button then
        BrowsePriceOptionsButtonFrame.Button:Enable()
    end
    SetSortArrow(BrowseQualitySort, sortKey == "name")
    SetSortArrow(BrowseLevelSort, sortKey == "level")
    SetSortArrow(BrowseDurationSort, false)
    SetSortArrow(BrowseHighBidderSort, false)
    SetSortArrow(BrowseCurrentBidSort, sortKey == "buyout")
    ApplyTitle()
end

local function RenderBrowse()
    if rendering or not AuctionFrameBrowse then
        return
    end
    rendering = true
    local ok, err = pcall(RenderBrowseBody)
    rendering = false
    if not ok then
        Say("AHnywhere browse failed (" .. tostring(err) .. ").")
    end
end

local function ClampPage()
    if not AuctionFrameBrowse then
        return
    end
    local pageSize = PageSize()
    local pages = math.ceil(#browseView / pageSize)
    if pages < 1 then
        pages = 1
    end
    local page = AuctionFrameBrowse.page or 0
    if page < 0 then
        page = 0
    end
    if page > pages - 1 then
        page = pages - 1
    end
    AuctionFrameBrowse.page = page
end

local function ResetBrowseScroll()
    if AuctionFrameBrowse then
        AuctionFrameBrowse.page = 0
    end
    if FauxScrollFrame_SetOffset and BrowseScrollFrame then
        FauxScrollFrame_SetOffset(BrowseScrollFrame, 0)
    end
    if BrowseScrollFrameScrollBar then
        BrowseScrollFrameScrollBar:SetValue(0)
    end
end

local function RemoteSearch()
    if not remote then
        if originals.Search then
            return originals.Search()
        end
        return
    end
    if TokenCategory() then
        if originals.Search then
            return originals.Search()
        end
        return
    end
    if AuctionFrameBrowse then
        AuctionFrameBrowse.isSearching = nil
    end
    if clearDrill then
        drillId = nil
        clearDrill = false
        selectedItem = nil
        selectedRung = nil
        queryKey = nil
        ResetBrowseScroll()
    end
    local key = QueryKey()
    if key ~= queryKey then
        drillId = nil
        selectedItem = nil
        selectedRung = nil
        ResetBrowseScroll()
        queryKey = key
    end
    RebuildBrowse()
    ClampPage()
    RenderBrowse()
end

local function RemoteSort(column)
    local key
    if column == "bid" then
        key = "buyout"
    elseif column == "level" then
        key = "level"
    elseif column == "quality" then
        key = "name"
    else
        return
    end
    if sortKey == key then
        sortReverse = not sortReverse
    else
        sortKey = key
        sortReverse = key == "level"
    end
    ResetBrowseScroll()
    RebuildBrowse()
    ClampPage()
    RenderBrowse()
end

local function RemoteBrowseClick(button)
    local pageSize = PageSize()
    local page = AuctionFrameBrowse and (AuctionFrameBrowse.page or 0) or 0
    local offset = 0
    if FauxScrollFrame_GetOffset and BrowseScrollFrame then
        offset = FauxScrollFrame_GetOffset(BrowseScrollFrame) or 0
    end
    local slot = button:GetID()
    if not slot or slot < 1 then
        slot = button.ahnywhereSlot or 1
    end
    local row = browseView[page * pageSize + offset + slot]
    if not row then
        return
    end
    if WantsItemLink() then
        InsertItemLink(row.id)
        return
    end
    if GetCVarBool and GetCVarBool("auctionDisplayOnCharacter") and DressUpItemLink then
        local link = "item:" .. row.id
        if GetItemInfo then
            local found = select(2, GetItemInfo(row.id))
            if type(found) == "string" and found ~= "" then
                link = found
            end
        end
        pcall(DressUpItemLink, link)
    end
    if drillId == nil then
        drillId = row.id
        selectedItem = nil
        selectedRung = nil
        ResetBrowseScroll()
        RebuildBrowse()
        ClampPage()
        if browseView[1] then
            selectedItem = browseView[1].id
            selectedRung = browseView[1].rung
        end
        RenderBrowse()
        return
    end
    selectedItem = row.id
    selectedRung = row.rung
    RenderBrowse()
end

local refreshButton

HideRefreshButton = function()
    if refreshButton then
        refreshButton:Hide()
    end
end

local function RemoteHouse()
    local house = SnapshotHouse()
    if house and house:IsShown() then
        return house
    end
    if AuctionFrame and AuctionFrame:IsShown() then
        return AuctionFrame
    end
end

local function OpenPriceList()
    if remote then
        local house = RemoteHouse()
        if house then
            return house
        end
    end
    if frame and frame:IsShown() then
        return frame
    end
end

local function EnsureRefreshButton()
    if refreshButton then
        return refreshButton
    end
    local button = CreateFrame("Button", "AHnywhereRefreshButton", UIParent)
    button:SetSize(100, 26)
    if button.RegisterForClicks then
        button:RegisterForClicks("LeftButtonUp")
    end
    button.bg = button:CreateTexture(nil, "BACKGROUND")
    button.bg:SetAllPoints()
    button.bg:SetColorTexture(RED_R, RED_G, RED_B, 1)
    local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("CENTER")
    label:SetText("/reload")
    button.bright = true
    button.flash = 0
    button.hover = false
    button:SetScript("OnUpdate", function(self, elapsed)
        if self.hover then
            return
        end
        self.flash = (self.flash or 0) + (elapsed or 0)
        if self.flash < 0.45 then
            return
        end
        self.flash = 0
        self.bright = not self.bright
        self:SetAlpha(self.bright and 1 or 0.35)
    end)
    button:SetScript("OnClick", function()
        Say(StaleMessage())
    end)
    button:SetScript("OnEnter", function(self)
        self.hover = true
        self:SetAlpha(1)
        self.bg:SetColorTexture(0.9, 0.12, 0.12, 1)
    end)
    button:SetScript("OnLeave", function(self)
        self.hover = false
        self.bright = true
        self.flash = 0
        self:SetAlpha(1)
        self.bg:SetColorTexture(RED_R, RED_G, RED_B, 1)
    end)
    button:Hide()
    refreshButton = button
    return button
end

UpdateRefreshButton = function()
    local house = OpenPriceList()
    if not house or not SnapshotIsStale() then
        HideRefreshButton()
        return
    end
    local button = EnsureRefreshButton()
    if not button then
        return
    end
    if button.anchor ~= house then
        button.anchor = house
        pcall(button.SetParent, button, house)
        button:ClearAllPoints()
        button:SetPoint("BOTTOM", house, "BOTTOM", 0, 16)
        if button.SetClampedToScreen then
            button:SetClampedToScreen(true)
        end
    end
    button:SetFrameStrata(house:GetFrameStrata() or "HIGH")
    button:SetFrameLevel((house:GetFrameLevel() or 0) + 40)
    if button.Raise then
        button:Raise()
    end
    if not button:IsShown() then
        button.bright = true
        button.flash = 0
        button.hover = false
        button:SetAlpha(1)
        button.bg:SetColorTexture(RED_R, RED_G, RED_B, 1)
        button:Show()
    end
end

local refreshWatch = CreateFrame("Frame")
refreshWatch:SetScript("OnUpdate", function(self, elapsed)
    self.t = (self.t or 0) + elapsed
    if self.t < 1 then
        return
    end
    self.t = 0
    if OpenPriceList() then
        UpdateRefreshButton()
    else
        HideRefreshButton()
    end
    MaybeRemind()
end)

local function RemoteSearchOnUpdate(self)
    self:Enable()
    if BrowsePrevPageButton then
        if BrowsePrevPageButton.isEnabled then
            BrowsePrevPageButton:Enable()
        else
            BrowsePrevPageButton:Disable()
        end
    end
    if BrowseNextPageButton then
        if BrowseNextPageButton.isEnabled then
            BrowseNextPageButton:Enable()
        else
            BrowseNextPageButton:Disable()
        end
    end
    if BrowseQualitySort then
        BrowseQualitySort:Enable()
    end
    if BrowseLevelSort then
        BrowseLevelSort:Enable()
    end
    if BrowseDurationSort then
        BrowseDurationSort:Enable()
    end
    if BrowseHighBidderSort then
        BrowseHighBidderSort:Enable()
    end
    if BrowseCurrentBidSort then
        BrowseCurrentBidSort:Enable()
    end
    if BrowsePriceOptionsButtonFrame and BrowsePriceOptionsButtonFrame.Button then
        BrowsePriceOptionsButtonFrame.Button:Enable()
    end
    if AuctionFrameBrowse then
        AuctionFrameBrowse.isSearching = nil
    end
    if BrowseSearchDotsText then
        BrowseSearchDotsText:Hide()
    end
    UpdateRefreshButton()
end

local function WrappedUpdate()
    if rendering then
        return
    end
    if not remote then
        if originals.Update then
            return originals.Update()
        end
        return
    end
    if TokenCategory() then
        if originals.Update then
            return originals.Update()
        end
        return
    end
    if queryKey == nil then
        RebuildBrowse()
        ClampPage()
    end
    RenderBrowse()
end

local function WrappedSort(sortTable, sortColumn)
    if remote and sortTable == "list" then
        RemoteSort(sortColumn)
        return
    end
    if originals.Sort then
        return originals.Sort(sortTable, sortColumn)
    end
end

local function WrappedReset(self)
    if remote then
        clearDrill = true
        drillId = nil
        queryKey = nil
    end
    if originals.Reset then
        originals.Reset(self)
    end
    if remote then
        RemoteSearch()
    end
end

local function ShowRowTooltip(itemButton)
    local parent = itemButton and itemButton:GetParent()
    local row = parent and parent.ahnywhereIndex and browseView[parent.ahnywhereIndex]
    if not row or not GameTooltip then
        return
    end
    GameTooltip:SetOwner(itemButton, "ANCHOR_RIGHT")
    local shown = false
    if GameTooltip.SetItemByID then
        shown = pcall(GameTooltip.SetItemByID, GameTooltip, row.id)
    end
    if not shown and GameTooltip.SetHyperlink then
        local link = "item:" .. row.id
        if GetItemInfo then
            local found = select(2, GetItemInfo(row.id))
            if type(found) == "string" and found ~= "" then
                link = found
            end
        end
        pcall(GameTooltip.SetHyperlink, GameTooltip, link)
    end
    if GameTooltip_ShowCompareItem then
        pcall(GameTooltip_ShowCompareItem)
    end
    GameTooltip:Show()
end

local function HookBuyButton(button)
    if not button or button.ahnywhereBuy then
        return
    end
    button.ahnywhereBuy = true
    if button.SetMotionScriptsWhileDisabled then
        button:SetMotionScriptsWhileDisabled(true)
    end
    local orig = button:GetScript("OnClick")
    button:SetScript("OnClick", function(self, ...)
        if remote then
            Say("This is an AHnywhere snapshot. Buying and bidding need an auctioneer.")
            return
        end
        if orig then
            return orig(self, ...)
        end
    end)
    button:HookScript("OnEnter", function(self)
        if not remote or not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("AHnywhere snapshot", 1, 0.82, 0)
        GameTooltip:AddLine("Buying and bidding need an auctioneer. These prices are the last hourly scan.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    button:HookScript("OnLeave", function()
        if remote and GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

local function LoadAuctionUI()
    if AuctionFrame and type(AuctionFrameBrowse_Update) == "function" then
        return true
    end
    local function try(func)
        if type(func) == "function" then
            pcall(func, "Blizzard_AuctionUI")
        end
    end
    try(C_AddOns and C_AddOns.LoadAddOn)
    try(LoadAddOn)
    try(UIParentLoadAddOn)
    return AuctionFrame ~= nil and type(AuctionFrameBrowse_Update) == "function"
end

local function AuctionUiReady()
    return AuctionFrame
        and type(AuctionFrameBrowse_Update) == "function"
        and type(AuctionFrameBrowse_Search) == "function"
        and BrowseName
        and BrowseScrollFrame
        and _G.BrowseButton1
end

local function InstallAuctionHooks()
    if auctionWrapped or not AuctionUiReady() then
        return auctionWrapped
    end
    auctionWrapped = true
    originals.Update = AuctionFrameBrowse_Update
    originals.Search = AuctionFrameBrowse_Search
    originals.Sort = AuctionFrame_OnClickSortColumn
    originals.Reset = AuctionFrameBrowse_Reset
    AuctionFrameBrowse_Update = WrappedUpdate
    AuctionFrameBrowse_Search = RemoteSearch
    if type(AuctionFrame_OnClickSortColumn) == "function" then
        AuctionFrame_OnClickSortColumn = WrappedSort
    end
    if type(AuctionFrameBrowse_Reset) == "function" then
        AuctionFrameBrowse_Reset = WrappedReset
    end
    if type(CloseAuctionHouse) == "function" then
        originals.Close = CloseAuctionHouse
        CloseAuctionHouse = function(...)
            if remote then
                return
            end
            return originals.Close(...)
        end
    end
    if not AuctionFrame.ahnywhereHide then
        AuctionFrame.ahnywhereHide = true
        AuctionFrame:HookScript("OnHide", function()
            if remote then
                remote = false
                RestoreTitle()
            end
            HideRefreshButton()
        end)
    end
    HookBuyButton(BrowseBuyoutButton)
    HookBuyButton(BrowseBidButton)
    if BrowseSearchButton and not BrowseSearchButton.ahnywhereClick then
        BrowseSearchButton.ahnywhereClick = true
        local origClick = BrowseSearchButton:GetScript("OnClick")
        BrowseSearchButton:SetScript("OnClick", function(self, ...)
            if remote then
                clearDrill = true
                RemoteSearch()
                return
            end
            if origClick then
                return origClick(self, ...)
            end
            return RemoteSearch()
        end)
        local origUpdate = BrowseSearchButton:GetScript("OnUpdate")
        BrowseSearchButton:SetScript("OnUpdate", function(self, elapsed)
            if remote then
                RemoteSearchOnUpdate(self)
            elseif origUpdate then
                origUpdate(self, elapsed)
            end
        end)
    end
    if IsUsableCheckButton and not IsUsableCheckButton.ahnywhereClick then
        IsUsableCheckButton.ahnywhereClick = true
        local origUse = IsUsableCheckButton:GetScript("OnClick")
        IsUsableCheckButton:SetScript("OnClick", function(self, ...)
            if origUse then
                origUse(self, ...)
            end
            if remote then
                RemoteSearch()
            end
        end)
    end
    local hookedFilters = false
    if AuctionFrameBrowse.FilterButtons then
        for _, button in ipairs(AuctionFrameBrowse.FilterButtons) do
            if button and not button.ahnywhereFilter then
                button.ahnywhereFilter = true
                hookedFilters = true
                local orig = button:GetScript("OnClick")
                button:SetScript("OnClick", function(self, btn)
                    if orig then
                        orig(self, btn)
                    elseif AuctionFrameFilter_OnClick then
                        AuctionFrameFilter_OnClick(self, btn)
                    end
                    if remote then
                        RemoteSearch()
                    end
                end)
            end
        end
    end
    if not hookedFilters and type(AuctionFrameFilter_OnClick) == "function" and not originals.Filter then
        originals.Filter = AuctionFrameFilter_OnClick
        AuctionFrameFilter_OnClick = function(self, button)
            originals.Filter(self, button)
            if remote then
                RemoteSearch()
            end
        end
    end
    for i = 1, VisibleRows() do
        local button = _G["BrowseButton" .. i]
        if not button then
            break
        end
        if not button.ahnywhereClick then
            button.ahnywhereClick = true
            local orig = button:GetScript("OnClick")
            button:SetScript("OnClick", function(self, ...)
                if remote then
                    RemoteBrowseClick(self)
                    return
                end
                if orig then
                    return orig(self, ...)
                end
                if BrowseButton_OnClick then
                    return BrowseButton_OnClick(self)
                end
            end)
        end
        local itemButton = _G["BrowseButton" .. i .. "Item"]
        if itemButton and not itemButton.ahnywhereEnter then
            itemButton.ahnywhereEnter = true
            local origEnter = itemButton:GetScript("OnEnter")
            itemButton:SetScript("OnEnter", function(self, ...)
                if remote then
                    ShowRowTooltip(self)
                    return
                end
                if origEnter then
                    return origEnter(self, ...)
                end
            end)
        end
    end
    return true
end

local function HideAuctionFrame()
    if not AuctionFrame then
        return
    end
    if HideUIPanel then
        HideUIPanel(AuctionFrame)
    else
        AuctionFrame:Hide()
    end
end

local QUALITY_BY_FILTER = {
    PoorQuality = 0,
    CommonQuality = 1,
    UncommonQuality = 2,
    RareQuality = 3,
    EpicQuality = 4,
    LegendaryQuality = 5,
    ArtifactQuality = 6,
}

local function AsFilterList(filters)
    if type(filters) ~= "table" then
        return nil
    end
    if filters.classID ~= nil or filters.subClassID ~= nil or filters.inventoryType ~= nil then
        return { filters }
    end
    if #filters == 0 then
        return nil
    end
    return filters
end

local function CollectFlags(filtersArray, implicit)
    local qualities
    local usable = false
    local exact = false
    local function consider(flag)
        local enumFilters = Enum and Enum.AuctionHouseFilter
        if not enumFilters or flag == nil then
            return
        end
        for name, quality in pairs(QUALITY_BY_FILTER) do
            if enumFilters[name] == flag then
                qualities = qualities or {}
                qualities[quality] = true
                return
            end
        end
        if enumFilters.UsableOnly == flag then
            usable = true
        elseif enumFilters.ExactMatch == flag then
            exact = true
        end
    end
    if type(filtersArray) == "table" then
        for i = 1, #filtersArray do
            consider(filtersArray[i])
        end
    end
    consider(implicit)
    return qualities, usable, exact
end

local QTY_SORT = "ahnywhere-available"

local function ModernSortKey(sortOrder)
    if sortOrder == QTY_SORT then
        return "qty"
    end
    local orders = Enum and Enum.AuctionHouseSortOrder
    if not orders then
        return nil
    end
    if sortOrder == orders.Price then
        return "buyout"
    end
    if sortOrder == orders.Name then
        return "name"
    end
    if sortOrder == orders.Level then
        return "level"
    end
    if orders.Quantity and sortOrder == orders.Quantity then
        return "qty"
    end
    return nil
end

local nextAuctioneerSay = 0

local function NeedAuctioneer()
    local now = GetTime and GetTime() or 0
    if now < nextAuctioneerSay then
        return
    end
    nextAuctioneerSay = now + 2
    Say("This is an AHnywhere snapshot. Buying, selling, and your auctions need an auctioneer.")
end

local function AllowFullResults(list)
    if not list or list.ahnywhereFullWrapped then
        return
    end
    list.ahnywhereFullWrapped = true
    local origFull = list.hasFullResultsFunc
    list.hasFullResultsFunc = function(...)
        if remote then
            return true
        end
        if origFull then
            return origFull(...)
        end
        return true
    end
end

local function AtAuctioneer()
    local manager = C_PlayerInteractionManager
    local kind = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Auctioneer
    if not (manager and manager.IsInteractingWithNpcOfType and kind) then
        return nil
    end
    local ok, value = pcall(manager.IsInteractingWithNpcOfType, kind)
    if not ok then
        return nil
    end
    return value and true or false
end

local function ReleaseBagClicks(release)
    local house = SnapshotHouse()
    if not house then
        return
    end
    if release and remote and AtAuctioneer() ~= true then
        _G.AuctionHouseFrame = nil
    else
        _G.AuctionHouseFrame = house
    end
end

local function SetSnapshotTabs(house, hideSell)
    if not house then
        return
    end
    if house.SellTab and house.SellTab.SetShown then
        house.SellTab:SetShown(not hideSell)
    end
    if house.AuctionsTab and house.AuctionsTab.SetShown then
        house.AuctionsTab:SetShown(not hideSell)
    end
end

local function CachedItemKeyInfo(itemKey)
    local id = type(itemKey) == "table" and itemKey.itemID
    if not id then
        return nil
    end
    EnsureDB()
    local name = AHnywhere_DB.names[id]
    if type(name) ~= "string" then
        return nil
    end
    local cached = AHnywhere_DB.info[id]
    local quality = 1
    local icon
    if type(cached) == "table" then
        if type(cached.q) == "number" then
            quality = cached.q
        end
        icon = cached.icon
    end
    return {
        itemName = name,
        iconFileID = icon,
        quality = quality,
        isEquipment = false,
        isCommodity = false,
    }
end

local function WithBrowseNames(refresh)
    local api = C_AuctionHouse
    local orig = api and api.GetItemKeyInfo
    if not remote or not api then
        refresh()
        return
    end
    api.GetItemKeyInfo = function(itemKey, ...)
        if type(orig) == "function" then
            local ok, info = pcall(orig, itemKey, ...)
            if ok and info then
                return info
            end
            if type(itemKey) ~= "table" then
                if ok then
                    return info
                end
                return nil
            end
        elseif type(itemKey) ~= "table" then
            return nil
        end
        return CachedItemKeyInfo(itemKey)
    end
    local ok, err = pcall(refresh)
    api.GetItemKeyInfo = orig
    if not ok then
        error(err, 0)
    end
end

local function PushModernResults(house, keepScroll)
    local results = house and house.BrowseResultsFrame
    local list = results and results.ItemList
    if not results or not list then
        return
    end
    AllowFullResults(list)
    local rows = {}
    for i = 1, #browseView do
        local row = browseView[i]
        rows[i] = {
            itemKey = {
                itemID = row.id,
                itemLevel = 0,
                itemSuffix = 0,
                battlePetSpeciesID = 0,
            },
            totalQuantity = row.qty or 0,
            minPrice = row.price or 0,
            containsOwnerItem = false,
        }
    end
    WithBrowseNames(function()
        if results.tableBuilderLayoutDirty and results.SetupTableBuilder then
            pcall(results.SetupTableBuilder, results, results.pendingExtraColumnInfo)
            results.pendingExtraColumnInfo = nil
        end
        results.browseResults = rows
        results.searchStarted = true
        if list.SetRefreshCallback then
            list:SetRefreshCallback(nil)
        end
        if keepScroll and list.RefreshScrollFrame then
            list:RefreshScrollFrame()
        elseif list.Reset then
            list:Reset()
        end
        local snap = Snapshot()
        if #rows == 0 and (not snap or (tonumber(snap.updated) or 0) <= 0) and list.ResultsText then
            list.ResultsText:SetText("No snapshot yet. Run update.ps1, then /reload.")
            list.ResultsText:Show()
        end
    end)
end

local function RestoreSearchText(house, searchString)
    if not searchString or searchString == "" or not house.SearchBar or not house.SearchBar.SetSearchText then
        return
    end
    local box = house.SearchBar.SearchBox
    local current = box and box.GetText and box:GetText() or ""
    if current == "" then
        house.SearchBar:SetSearchText(searchString)
    end
end

local function ModernReady()
    local house = SnapshotHouse()
    return house and house.BrowseResultsFrame and true or false
end

local modernLoadReason = nil

local function GuardAuctionAPI()
    if C_AuctionHouse == nil then
        C_AuctionHouse = {}
    end
    local function guard(name, fallback)
        pcall(function()
            if C_AuctionHouse["ahnywhereSafe" .. name] then
                return
            end
            local orig = C_AuctionHouse[name]
            if type(orig) == "function" then
                C_AuctionHouse["ahnywhereSafe" .. name] = true
                return
            end
            local function fallbackValue()
                if type(fallback) == "function" then
                    return fallback()
                end
                return fallback
            end
            C_AuctionHouse[name] = function()
                return fallbackValue()
            end
            C_AuctionHouse["ahnywhereSafe" .. name] = true
        end)
    end
    guard("HasFavorites", false)
    guard("HasFullBrowseResults", true)
    guard("GetBrowseResults", function()
        return {}
    end)
    guard("GetFilterGroups", function()
        return {}
    end)
    guard("QueryBids", nil)
    guard("QueryOwnedAuctions", nil)
    guard("SearchForFavorites", nil)
    guard("RequestMoreBrowseResults", nil)
    guard("CloseAuctionHouse", nil)
    guard("SendBrowseQuery", nil)
    guard("SendSearchQuery", nil)
    guard("GetExtraBrowseInfo", nil)
    guard("GetItemKeyRequiredLevel", 0)
    if C_WowTokenUI == nil then
        C_WowTokenUI = {}
    end
    if type(C_WowTokenUI.ShouldDisplayInAuctionHouse) ~= "function" then
        pcall(function()
            C_WowTokenUI.ShouldDisplayInAuctionHouse = function()
                return false
            end
        end)
    end
    if type(AuctionCategories) ~= "table" then
        AuctionCategories = {}
    end
end

local function NoteLoad(label, ok, loaded, reason)
    if ModernReady() then
        return true
    end
    if not ok then
        modernLoadReason = label .. ": " .. tostring(loaded)
    elseif loaded == false then
        modernLoadReason = label .. ": " .. tostring(reason)
    end
    return false
end

local function LoadModernAuction()
    if ModernReady() then
        return true
    end
    modernLoadReason = nil
    GuardAuctionAPI()
    if type(AuctionHouseFrame_LoadUI) == "function" then
        local ok, loaded = pcall(AuctionHouseFrame_LoadUI)
        if NoteLoad("AuctionHouseFrame_LoadUI", ok, loaded, nil) then
            return true
        end
    end
    local loaders = {
        { C_AddOns and C_AddOns.LoadAddOn, "C_AddOns.LoadAddOn" },
        { LoadAddOn, "LoadAddOn" },
        { UIParentLoadAddOn, "UIParentLoadAddOn" },
    }
    for i = 1, #loaders do
        local func, label = loaders[i][1], loaders[i][2]
        if type(func) == "function" then
            local ok, loaded, reason = pcall(func, "Blizzard_AuctionHouseUI")
            if NoteLoad(label, ok, loaded, reason) then
                return true
            end
        end
    end
    if C_AddOns and C_AddOns.GetAddOnInfo then
        local name, _, _, loadable, why = C_AddOns.GetAddOnInfo("Blizzard_AuctionHouseUI")
        modernLoadReason = tostring(modernLoadReason or "not loaded") .. " (" .. tostring(name) .. ", " .. tostring(why) .. ", loadable=" .. tostring(loadable) .. ")"
    end
    if not modernLoadReason then
        modernLoadReason = "Blizzard_AuctionHouseUI did not load"
    end
    return false
end

local function InstallModernHooks()
    local house = SnapshotHouse()
    if not house or house.ahnywhereModern then
        return house and house.ahnywhereModern and true or false
    end
    house.ahnywhereModern = true
    local results = house.BrowseResultsFrame
    AllowFullResults(results and results.ItemList)

    local origOnShow = house.OnShow
    originals.ModernOnShow = origOnShow
    house.OnShow = function(self)
        if not remote then
            modernSkippedShow = false
            SetSnapshotTabs(self, false)
            ReleaseBagClicks(false)
            if origOnShow then
                return origOnShow(self)
            end
            return
        end
        modernSkippedShow = true
        SetSnapshotTabs(self, true)
        if self.SetPortraitToUnit then
            pcall(self.SetPortraitToUnit, self, "player")
        end
        if AuctionHouseFrameDisplayMode and self.SetDisplayMode then
            self:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
        end
        if self.UpdateMoneyFrame then
            pcall(self.UpdateMoneyFrame, self)
        end
        if PlaySound and SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN then
            pcall(PlaySound, SOUNDKIT.AUCTION_WINDOW_OPEN)
        end
        ReleaseBagClicks(true)
    end

    local origOnHide = house.OnHide
    house.OnHide = function(self)
        if not remote and not modernClosing then
            if origOnHide then
                return origOnHide(self)
            end
            return
        end
        SetSnapshotTabs(self, false)
        remote = false
        filterOverride = nil
        drillId = nil
        modernSkippedShow = false
        HideRefreshButton()
        RestoreTitle()
        if self.BrowseResultsFrame and self.BrowseResultsFrame.Reset then
            pcall(self.BrowseResultsFrame.Reset, self.BrowseResultsFrame)
        end
        if PlaySound and SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_CLOSE then
            pcall(PlaySound, SOUNDKIT.AUCTION_WINDOW_CLOSE)
        end
        ReleaseBagClicks(false)
    end

    local origSend = house.SendBrowseQuery
    house.SendBrowseQuery = function(self, searchString, minLevel, maxLevel, filtersArray)
        if not remote then
            return origSend(self, searchString, minLevel, maxLevel, filtersArray)
        end
        drillId = nil
        local list = self.GetCategoriesList and self:GetCategoriesList()
        local token = false
        if list and list.IsWoWTokenCategorySelected then
            local ok, selected = pcall(list.IsWoWTokenCategorySelected, list)
            token = ok and selected and true or false
        end
        if token then
            Say("The WoW Token is not in this snapshot.")
            if list.SetSelectedCategory then
                pcall(list.SetSelectedCategory, list, nil)
            end
        end
        local categoryFilters, implicit
        if list and list.GetCategoryFilterData then
            local ok, filters, extra = pcall(list.GetCategoryFilterData, list)
            if ok then
                categoryFilters = AsFilterList(filters)
                implicit = extra
            end
        end
        local qualities, usable, exact = CollectFlags(filtersArray, implicit)
        local query = ParseQueryText(searchString)
        if query and exact then
            query.exact = true
        end
        filterOverride = {
            query = query,
            minL = tonumber(minLevel) or 0,
            maxL = tonumber(maxLevel) or 0,
            usable = usable,
            qualities = qualities,
            categoryFilters = categoryFilters,
        }
        RebuildBrowse()
        PushModernResults(self)
        ApplyTitle()
        UpdateRefreshButton()
        RestoreSearchText(self, searchString)
        if self.BrowseResultsFrame and self.BrowseResultsFrame.UpdateHeaders then
            pcall(self.BrowseResultsFrame.UpdateHeaders, self.BrowseResultsFrame)
        end
    end

    local origSelect = house.SelectBrowseResult
    house.SelectBrowseResult = function(self, browseResult)
        local itemKey = browseResult and browseResult.itemKey
        local id = (itemKey and itemKey.itemID) or (browseResult and browseResult.itemID)
        if WantsItemLink() then
            if id then
                InsertItemLink(id)
            end
            return
        end
        if not remote then
            return origSelect(self, browseResult)
        end
        if not id or drillId then
            return
        end
        drillId = id
        RebuildBrowse()
        PushModernResults(self)
        ApplyTitle()
    end

    local origSort = house.SetBrowseSortOrder
    house.SetBrowseSortOrder = function(self, sortOrder)
        if not remote then
            return origSort(self, sortOrder)
        end
        local key = ModernSortKey(sortOrder)
        if not key then
            return
        end
        if sortKey == key then
            sortReverse = not sortReverse
        else
            sortKey = key
            sortReverse = key == "level" or key == "qty"
        end
        RebuildBrowse()
        PushModernResults(self)
        if self.BrowseResultsFrame and self.BrowseResultsFrame.UpdateHeaders then
            pcall(self.BrowseResultsFrame.UpdateHeaders, self.BrowseResultsFrame)
        end
    end

    local origState = house.GetBrowseSortOrderState
    house.GetBrowseSortOrderState = function(self, sortOrder)
        if not remote then
            return origState(self, sortOrder)
        end
        local states = AuctionHouseSortOrderState
        local key = ModernSortKey(sortOrder)
        if not states or not key or sortKey ~= key then
            return states and states.None or nil
        end
        if sortReverse then
            return states.PrimaryReversed
        end
        return states.PrimarySorted
    end

    local function BlockLive(orig, self, ...)
        if remote then
            NeedAuctioneer()
            return
        end
        return orig(self, ...)
    end
    if type(house.QueryAll) == "function" then
        local origQueryAll = house.QueryAll
        house.QueryAll = function(self, ...)
            return BlockLive(origQueryAll, self, ...)
        end
    end

    if results and type(results.UpdateBrowseResults) == "function" then
        local origUpdate = results.UpdateBrowseResults
        results.UpdateBrowseResults = function(self, ...)
            if remote then
                return
            end
            return origUpdate(self, ...)
        end
    end
    if results and type(results.OnBrowseSearchStarted) == "function" then
        local origStarted = results.OnBrowseSearchStarted
        results.OnBrowseSearchStarted = function(self, ...)
            if remote then
                self.searchStarted = true
                return
            end
            return origStarted(self, ...)
        end
    end
    if results and type(results.OnEvent) == "function" then
        local origEvent = results.OnEvent
        results.OnEvent = function(self, event, ...)
            if remote and (event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" or event == "AUCTION_HOUSE_BROWSE_FAILURE") then
                return
            end
            return origEvent(self, event, ...)
        end
    end
    if C_TradeSkillUI == nil then
        C_TradeSkillUI = {}
    end
    if type(C_TradeSkillUI) == "table" and type(C_TradeSkillUI.GetItemReagentQualityInfo) ~= "function" then
        C_TradeSkillUI.GetItemReagentQualityInfo = function()
            return nil
        end
    end
    if C_AuctionHouse and type(C_AuctionHouse.GetItemKeyRequiredLevel) == "function" and not C_AuctionHouse.ahnywhereReq then
        C_AuctionHouse.ahnywhereReq = true
        local origReq = C_AuctionHouse.GetItemKeyRequiredLevel
        C_AuctionHouse.GetItemKeyRequiredLevel = function(itemKey)
            local ok, level = pcall(origReq, itemKey)
            if ok and level ~= nil then
                return level
            end
            if remote and type(itemKey) == "table" then
                local cached = AHnywhere_DB.info[itemKey.itemID]
                if type(cached) == "table" then
                    return cached.lvl or 0
                end
            end
            if ok then
                return level
            end
            return 0
        end
    end
    local categories = house.GetCategoriesList and house:GetCategoriesList()
    if categories and type(categories.SetSelectedCategory) == "function" and not categories.ahnywhereCat then
        categories.ahnywhereCat = true
        local origCat = categories.SetSelectedCategory
        categories.SetSelectedCategory = function(self, ...)
            origCat(self, ...)
            if not remote or modernFiltering then
                return
            end
            modernFiltering = true
            local bar = house.SearchBar
            local text = ""
            if bar and bar.SearchBox and bar.SearchBox.GetText then
                text = bar.SearchBox:GetText() or ""
            end
            local minL, maxL = 0, 0
            if bar and bar.GetLevelFilterRange then
                local ok, a, b = pcall(bar.GetLevelFilterRange, bar)
                if ok then
                    minL, maxL = tonumber(a) or 0, tonumber(b) or 0
                end
            end
            local filtersArray = {}
            if bar and bar.FilterButton and bar.FilterButton.CalculateFiltersArray then
                local ok, built = pcall(bar.FilterButton.CalculateFiltersArray, bar.FilterButton)
                if ok and type(built) == "table" then
                    filtersArray = built
                end
            end
            pcall(house.SendBrowseQuery, house, text, minL, maxL, filtersArray)
            modernFiltering = false
        end
    end
    if AuctionHouseTableBuilderMixin and not AuctionHouseTableBuilderMixin.ahnywhereQty and type(AuctionHouseTableBuilderMixin.AddUnsortableFixedWidthColumn) == "function" then
        AuctionHouseTableBuilderMixin.ahnywhereQty = true
        local origCol = AuctionHouseTableBuilderMixin.AddUnsortableFixedWidthColumn
        AuctionHouseTableBuilderMixin.AddUnsortableFixedWidthColumn = function(self, owner, padding, width, leftPad, rightPad, headerText, cellTemplate, ...)
            local column = origCol(self, owner, padding, width, leftPad, rightPad, headerText, cellTemplate, ...)
            if remote and headerText == AUCTION_HOUSE_BROWSE_HEADER_QUANTITY and column and column.GetHeaderFrame then
                local header = column:GetHeaderFrame()
                if header then
                    header.sortOrder = QTY_SORT
                    if header.SetEnabled then
                        header:SetEnabled(true)
                    end
                    if owner and owner.RegisterHeader then
                        owner:RegisterHeader(header)
                    end
                    if header.UpdateArrow then
                        header:UpdateArrow()
                    end
                end
            end
            return column
        end
    end
    if C_AuctionHouse and type(C_AuctionHouse.GetExtraBrowseInfo) == "function" and not C_AuctionHouse.ahnywhereExtra then
        C_AuctionHouse.ahnywhereExtra = true
        local origExtra = C_AuctionHouse.GetExtraBrowseInfo
        C_AuctionHouse.GetExtraBrowseInfo = function(itemKey)
            if remote and type(itemKey) == "table" then
                EnsureDB()
                local cached = AHnywhere_DB.info[itemKey.itemID]
                local quality = type(cached) == "table" and type(cached.q) == "number" and cached.q or nil
                return RowMetric(cached), quality
            end
            local ok, extra, quality = pcall(origExtra, itemKey)
            if ok then
                return extra, quality
            end
        end
    end
    return true
end

local function OpenModernAuction(query)
    local house = SnapshotHouse()
    if not house then
        return false
    end
    if frame then
        frame:Hide()
    end
    remote = true
    drillId = nil
    filterOverride = nil
    clearDrill = false
    selectedItem = nil
    selectedRung = nil
    openingSnapshot = true
    if not house:IsShown() then
        if ShowUIPanel then
            pcall(ShowUIPanel, house)
        end
        if not house:IsShown() then
            pcall(house.Show, house)
        end
    end
    openingSnapshot = false
    if not house:IsShown() then
        remote = false
        filterOverride = nil
        modernLoadReason = modernLoadReason or "the window would not open"
        ReleaseBagClicks(false)
        return false
    end
    SetSnapshotTabs(house, true)
    local text = query or ""
    if house.SearchBar and house.SearchBar.SetSearchText then
        house.SearchBar:SetSearchText(text)
    end
    local minL, maxL = 0, 0
    if house.SearchBar and house.SearchBar.GetLevelFilterRange then
        local ok, a, b = pcall(house.SearchBar.GetLevelFilterRange, house.SearchBar)
        if ok then
            minL, maxL = tonumber(a) or 0, tonumber(b) or 0
        end
    elseif g_auctionHouseFilters then
        minL = g_auctionHouseFilters.minLevel or 0
        maxL = g_auctionHouseFilters.maxLevel or 0
    end
    local filtersArray = {}
    if house.SearchBar and house.SearchBar.FilterButton and house.SearchBar.FilterButton.CalculateFiltersArray then
        local ok, built = pcall(house.SearchBar.FilterButton.CalculateFiltersArray, house.SearchBar.FilterButton)
        if ok and type(built) == "table" then
            filtersArray = built
        end
    end
    local searched, err = pcall(house.SendBrowseQuery, house, text, minL, maxL, filtersArray)
    if not searched then
        Say("AHnywhere browse failed (" .. tostring(err) .. ")")
    end
    if house.Raise then
        house:Raise()
    end
    UpdateRefreshButton()
    if not remoteHinted then
        remoteHinted = true
        Say("Snapshot in the auction house window. Click an item for its prices. Search again for the full list. Buying needs an auctioneer.")
    end
    if text == "" and house.SearchBar and house.SearchBar.SearchBox and house.SearchBar.SearchBox.SetFocus then
        house.SearchBar.SearchBox:SetFocus()
    end
    ReleaseBagClicks(true)
    return true
end

local function OpenRemote(query)
    if atHouse then
        Say("You're at the auction house. This window is the live house.")
        return
    end
    if LoadModernAuction() and InstallModernHooks() and OpenModernAuction(query) then
        return
    end
    filterOverride = nil
    if not LoadAuctionUI() or not AuctionUiReady() or not InstallAuctionHooks() then
        Say("The normal auction house window could not be loaded (" .. tostring(modernLoadReason or "no auction ui") .. "). Opening the AHnywhere list instead.")
        ShowWindow(query)
        return
    end
    if frame then
        frame:Hide()
    end
    remote = true
    drillId = nil
    clearDrill = false
    queryKey = nil
    selectedItem = nil
    selectedRung = nil
    if BrowseName then
        if query and query ~= "" then
            BrowseName:SetText(query)
        else
            BrowseName:SetText("")
        end
    end
    if AuctionFrameBrowse then
        AuctionFrameBrowse.page = 0
    end
    if not AuctionFrame:IsShown() then
        if ShowUIPanel then
            pcall(ShowUIPanel, AuctionFrame)
        end
        if not AuctionFrame:IsShown() then
            pcall(AuctionFrame.Show, AuctionFrame)
        end
    end
    if not AuctionFrame:IsShown() then
        remote = false
        Say("The normal auction house window could not be loaded. Opening the AHnywhere list instead.")
        ShowWindow(query)
        return
    end
    if AuctionFrameBrowse and not AuctionFrameBrowse:IsShown() and AuctionFrameTab_OnClick and AuctionFrameTab1 then
        pcall(AuctionFrameTab_OnClick, AuctionFrameTab1)
    end
    AuctionFrame.type = "list"
    RemoteSearch()
    if AuctionFrame.Raise then
        AuctionFrame:Raise()
    end
    UpdateRefreshButton()
    if not remoteHinted then
        remoteHinted = true
        Say("Snapshot in the auction house window. Click an item for its prices. Buyout and bids stay off.")
    end
    if (not query or query == "") and BrowseName and BrowseName.SetFocus then
        BrowseName:SetFocus()
    end
end

RefreshRemoteBrowse = function()
    if not remote then
        return
    end
    local house = SnapshotHouse()
    if house and house:IsShown() then
        RebuildBrowse()
        PushModernResults(house, true)
        ApplyTitle()
        return
    end
    if not AuctionFrame or not AuctionFrame:IsShown() or TokenCategory() then
        return
    end
    RebuildBrowse()
    ClampPage()
    RenderBrowse()
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("ACTIVE_GAME_MODE_UPDATED")
eventFrame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
eventFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
    EnsureDB()
    if event == "ADDON_LOADED" then
        return
    end
    if event == "AUCTION_HOUSE_SHOW" then
        local here = AtAuctioneer()
        if openingSnapshot or (remote and here ~= true) then
            ApplyPrices()
            return
        end
        atHouse = true
        ReleaseBagClicks(false)
        local house = SnapshotHouse()
        if remote or modernSkippedShow then
            local replay = modernSkippedShow
            modernSkippedShow = false
            remote = false
            filterOverride = nil
            drillId = nil
            RestoreTitle()
            HideRefreshButton()
            SetSnapshotTabs(house, false)
            if house and house.BrowseResultsFrame and house.BrowseResultsFrame.Reset then
                pcall(house.BrowseResultsFrame.Reset, house.BrowseResultsFrame)
            end
            if replay and originals.ModernOnShow and house and house:IsShown() then
                pcall(originals.ModernOnShow, house)
            end
            if originals.Update and AuctionFrame and AuctionFrame:IsShown() then
                pcall(originals.Update)
            end
        end
        ApplyPrices()
        return
    end
    if event == "AUCTION_HOUSE_CLOSED" then
        atHouse = false
        ApplyPrices()
        return
    end
    if event == "ITEM_DATA_LOAD_RESULT" then
        local id, success = arg1, arg2
        if success then
            RememberItem(id)
            if type(AHnywhere_DB.names[id]) == "string" then
                QueueRender()
            end
        elseif success == false then
            EnsureDB()
            AHnywhere_DB.names[id] = false
            AHnywhere_DB.info[id] = false
        end
        return
    end
    ApplyPrices()
    if event == "PLAYER_LOGIN" then
        StartNames()
        if C_Timer then
            C_Timer.After(2, RetryHookJournal)
            C_Timer.After(5, function()
                if not warned then
                    remindArmed = true
                end
            end)
        else
            remindArmed = true
        end
    end
end)

SLASH_AHnywhere1 = "/ah"
SLASH_AHnywhere2 = "/ahnywhere"
SlashCmdList["AHnywhere"] = function(msg)
    msg = strtrim(msg or "")
    if msg == "" and remote then
        local house = SnapshotHouse()
        if house and house:IsShown() then
            modernClosing = true
            if HideUIPanel then
                pcall(HideUIPanel, house)
            end
            if house:IsShown() then
                house:Hide()
            end
            modernClosing = false
            return
        end
        if AuctionFrame and AuctionFrame:IsShown() then
            HideAuctionFrame()
            return
        end
    end
    if msg == "" then
        OpenRemote(nil)
        return
    end
    OpenRemote(msg)
end
