-- ================= STATUS EFFECTS OVERLAY =================
-- Finds the target player's model in nation_team or empire_team and
-- shows whichever status-effect StringValues they currently have.

local Workspace = game:GetService("Workspace")

-- ===========================
-- CONFIG
-- ===========================
local CONFIG = {
    targetName   = nil,           -- auto-detected (set a name here to force one)
    teamFolders  = { "nation_team", "empire_team" },
    updateRate   = 0.1,           -- seconds between reads of the model
    toggleKey    = 0x71,          -- F2
    position     = Vector2.new(20, 300),  -- top-left of the panel
    width        = 260,
    lineHeight   = 18,
}

-- only these StringValues count as status effects
local STATUS_EFFECTS = {
    buff_advance = "Advance",
    buff_defend  = "Defend",
    buff_focus   = "Focus",
    morale       = "Morale",
    buff_elite   = "Elite",
    flagbuff     = "Flag Buff",
    vanguardbuff = "Bulwarks Hope",
    ghosted      = "Apparition",
}
local MAX_LINES = 18

-- chemicals: workspace name -> display name (stored in <model>.chems as IntValues)
local CHEMS = {
    bic      = "Bicardine",
    syn      = "Synaptizine",
    mep      = "Mephedrone",
    hyd      = "Hydrocodone",
    hal      = "Haloperidol",
    ama      = "Amatoxin",
    sickness = "Pox",
    tric     = "Tricordazine",
    per      = "Peridaxon",
    inap     = "Inaprovaline",
}
local CHEM_ORDER = { "bic", "syn", "mep", "hyd", "hal", "ama", "sickness", "tric", "per", "inap" }
local CHEMS_FOLDER = "chems"

-- ===========================
-- STATE
-- ===========================
local enabled = true
local lastToggle = false
local currentTeam = nil
local currentModel = nil

-- ===========================
-- DRAWING
-- ===========================
local bg = Drawing.new("Square")
bg.Filled = true
bg.Color = Color3.fromRGB(20, 20, 20)
bg.Transparency = 0.6
bg.Position = CONFIG.position
bg.Size = Vector2.new(CONFIG.width, 30)
bg.ZIndex = 1
bg.Visible = true

local border = Drawing.new("Square")
border.Filled = false
border.Thickness = 1
border.Color = Color3.fromRGB(255, 200, 0)
border.Transparency = 1
border.Position = CONFIG.position
border.Size = Vector2.new(CONFIG.width, 30)
border.ZIndex = 2
border.Visible = true

local title = Drawing.new("Text")
title.Text = "Status Effects"
title.Size = 15
title.Color = Color3.fromRGB(255, 200, 0)
title.Outline = true
title.Center = false
title.Font = Drawing.Fonts.UI
title.Position = CONFIG.position + Vector2.new(8, 5)
title.ZIndex = 3
title.Visible = true

local lines = {}
for i = 1, MAX_LINES do
    local t = Drawing.new("Text")
    t.Size = 14
    t.Color = Color3.fromRGB(255, 255, 255)
    t.Outline = true
    t.Center = false
    t.Font = Drawing.Fonts.UI
    t.ZIndex = 3
    t.Visible = false
    lines[i] = t
end

local function setPanelVisible(v)
    bg.Visible = v
    border.Visible = v
    title.Visible = v
    if not v then
        for i = 1, MAX_LINES do lines[i].Visible = false end
    end
end

-- ===========================
-- FINDING THE PLAYER
-- ===========================
local Players = game:GetService("Players")

local function detectLocalName()
    -- 1) LocalPlayer
    local ok, name = pcall(function() return Players.LocalPlayer.Name end)
    if ok and type(name) == "string" and name ~= "" then return name end
    -- 2) camera subject (the humanoid you're viewing) -> its model
    local ok2, name2 = pcall(function()
        return Workspace.CurrentCamera.CameraSubject.Parent.Name
    end)
    if ok2 and type(name2) == "string" and name2 ~= "" then return name2 end
    return nil
end

local function findTargetModel()
    if not CONFIG.targetName then
        CONFIG.targetName = detectLocalName()
        if CONFIG.targetName then print("Detected local player: " .. CONFIG.targetName) end
    end
    if not CONFIG.targetName then return nil, nil end
    for _, folderName in ipairs(CONFIG.teamFolders) do
        local folder = Workspace:FindFirstChild(folderName)
        if folder then
            local model = folder:FindFirstChild(CONFIG.targetName)
            if model then
                return model, folderName
            end
        end
    end
    return nil, nil
end

-- ===========================
-- READING STATUS EFFECTS
-- ===========================
local function readEffects(model)
    local found = {}
    local ok, descendants = pcall(function() return model:GetDescendants() end)
    if not ok or not descendants then return found end

    for _, obj in ipairs(descendants) do
        local name = obj.Name
        if STATUS_EFFECTS[name] and (obj.ClassName == "StringValue" or name == "ghosted") and not found[name] then
            local vOk, value = pcall(function() return obj.Value end)
            found[name] = (vOk and value) or ""
        end
    end
    return found
end

-- ===========================
-- READING CHEMICALS
-- ===========================
local function getNum(obj, attr)
    local ok, v = pcall(function() return obj:GetAttribute(attr) end)
    if ok and type(v) == "number" then return v end
    -- fallback: a child value with that name
    local ok2, child = pcall(function() return obj:FindFirstChild(attr) end)
    if ok2 and child then
        local ok3, cv = pcall(function() return child.Value end)
        if ok3 and type(cv) == "number" then return cv end
    end
    return nil
end

-- returns { [key] = { count, left (lowest TickTimeLeft), duration (of that one) } }
local function readChems(model)
    local result = {}
    local ok, folder = pcall(function() return model:FindFirstChild(CHEMS_FOLDER) end)
    if not ok or not folder then return result end
    local ok2, kids = pcall(function() return folder:GetChildren() end)
    if not ok2 or not kids then return result end

    for _, c in ipairs(kids) do
        local key = string.lower(c.Name)
        if CHEMS[key] then
            local left = getNum(c, "TickTimeLeft")
            local dur = getNum(c, "Duration")
            local e = result[key]
            if not e then
                e = { count = 0, left = nil, duration = nil }
                result[key] = e
            end
            e.count = e.count + 1
            -- track the instance that will expire first
            if left and (not e.left or left < e.left) then
                e.left = left
                e.duration = dur
            elseif not e.left and dur then
                e.duration = dur
            end
        end
    end
    return result
end

-- ===========================
-- READING KILLS
-- ===========================
local startKills = nil

local GHOST_DURATION = 20
local ghostEnd = nil
local ghostLastKills = nil

local function updateGhost(effects, kills)
    local now = os.clock()
    local active = effects.ghosted ~= nil
    if active then
        if ghostEnd == nil then
            ghostEnd = now + GHOST_DURATION
        elseif kills and ghostLastKills and kills > ghostLastKills then
            ghostEnd = now + GHOST_DURATION
        end
    else
        ghostEnd = nil
    end
    if kills then ghostLastKills = kills end
end

-- Players.<detected name>.playerstats.kills (every step pcall-protected)
local function readKills()
    local name = CONFIG.targetName
    if not name then return nil end
    local ok, value = pcall(function()
        local plr = Players:FindFirstChild(name)
        local stats = plr:FindFirstChild("playerstats")
        local kills = stats:FindFirstChild("kills")
        return kills.Value
    end)
    if ok and type(value) == "number" then return value end
    return nil
end

-- ===========================
-- RENDER
-- ===========================
local ORDER = { "buff_advance", "buff_defend", "buff_focus", "morale", "buff_elite", "flagbuff", "vanguardbuff", "ghosted" }
local WHITE  = Color3.fromRGB(255, 255, 255)
local GOLD   = Color3.fromRGB(255, 200, 0)
local ORANGE = Color3.fromRGB(255, 140, 0)
local GRAY   = Color3.fromRGB(170, 170, 170)
local RED    = Color3.fromRGB(255, 90, 90)

local function fmt(n)
    return string.format("%.1f", n)
end

local function render(effects, chems, teamName, kills)
    if currentModel then
        local short = string.gsub(teamName, "_team", "")
        title.Text = tostring(CONFIG.targetName) .. " (" .. short .. ")"
    else
        title.Text = "Status Effects"
    end

    local rows = {}
    if not currentModel then
        rows[#rows + 1] = { (CONFIG.targetName and (CONFIG.targetName .. " not found") or "Detecting player..."), RED }
    else
        for _, key in ipairs(ORDER) do
            if effects[key] ~= nil then
                local text = STATUS_EFFECTS[key]
                if key == "ghosted" then
                    if ghostEnd then
                        text = text .. "  " .. fmt(math.max(0, ghostEnd - os.clock())) .. "s"
                    end
                elseif effects[key] ~= "" then
                    text = text .. ": " .. tostring(effects[key])
                end
                rows[#rows + 1] = { text, WHITE }
            end
        end

        local anyChem = false
        for _, key in ipairs(CHEM_ORDER) do
            if chems[key] then anyChem = true break end
        end
        if anyChem then
            rows[#rows + 1] = { "-- Chemicals --", GOLD }
            for _, key in ipairs(CHEM_ORDER) do
                local e = chems[key]
                if e then
                    local text = CHEMS[key] .. " x" .. e.count
                    local color = WHITE
                    if e.left then
                        text = text .. "  " .. fmt(e.left) .. "s"
                        if e.duration then text = text .. " / " .. fmt(e.duration) .. "s" end
                        if e.left <= 5 then color = ORANGE end
                    elseif e.duration then
                        text = text .. "  (" .. fmt(e.duration) .. "s)"
                    end
                    rows[#rows + 1] = { text, color }
                end
            end
        end

        if #rows == 0 then
            rows[1] = { "No active effects", GRAY }
        end
    end

    if kills then
        if startKills == nil then startKills = kills end
        local text = "Kills: " .. tostring(kills)
        local gained = kills - startKills
        if gained > 0 then text = text .. " (+" .. tostring(gained) .. ")" end
        table.insert(rows, 1, { text, GOLD })
    end

    for i = 1, MAX_LINES do
        local row = rows[i]
        local line = lines[i]
        if row then
            line.Text = row[1]
            line.Color = row[2]
            line.Position = CONFIG.position + Vector2.new(8, 26 + (i - 1) * CONFIG.lineHeight)
            line.Visible = true
        else
            line.Visible = false
        end
    end

    local shown = math.min(#rows, MAX_LINES)
    local height = 30 + shown * CONFIG.lineHeight
    bg.Size = Vector2.new(CONFIG.width, height)
    border.Size = Vector2.new(CONFIG.width, height)
end

-- ===========================
-- TRAP ESP  (F3 = traps on/off, F4 = also show your own team's traps)
-- ===========================
local TRAPS = {
    ["Tin Bomb"] = true,
    ["Mantrap"] = true,
    ["Gas Shell"] = true,
    ["Dynamite Stack"] = true,
    ["Shotshell Trap"] = true,
    ["Light Lure"] = true,
    ["Tripwire"] = true,
}
local TRAP_CFG = {
    toggleKey = 0x72,         -- F3
    ownToggleKey = 0x73,      -- F4
    scanInterval = 0.5,
    enemyColor = Color3.fromRGB(255, 60, 60),
    ownColor = Color3.fromRGB(60, 255, 90),
    mineColor = Color3.fromRGB(60, 140, 255),
    unknownColor = Color3.fromRGB(255, 220, 0),
    teamByFolder = { nation_team = "Royal Nation", empire_team = "Golden Empire" },
}

local trapsEnabled = true
local showOwnTraps = false

local STATUS_POS = Vector2.new(20, 250)

local function makeStatusText(y)
    local t = Drawing.new("Text")
    t.Size = 14
    t.Outline = true
    t.Center = false
    t.Font = Drawing.Fonts.UI
    t.Position = STATUS_POS + Vector2.new(0, y)
    t.Visible = true
    return t
end

local trapStatus = makeStatusText(0)
local ownStatus = makeStatusText(18)

local function refreshTrapStatus()
    trapStatus.Text = "[F3] Traps: " .. (trapsEnabled and "ON" or "OFF")
    trapStatus.Color = trapsEnabled and Color3.fromRGB(60, 255, 90) or Color3.fromRGB(255, 90, 90)
    ownStatus.Text = "[F4] Own Traps: " .. (showOwnTraps and "ON" or "OFF")
    if not trapsEnabled then
        ownStatus.Color = Color3.fromRGB(150, 150, 150)
    else
        ownStatus.Color = showOwnTraps and Color3.fromRGB(60, 255, 90) or Color3.fromRGB(255, 90, 90)
    end
end
refreshTrapStatus()
local trapEntries = {}   -- model -> entry

local function trapTeamOf(model)
    local ok, name = pcall(function()
        local t = model:FindFirstChild("team")
        if not t then return nil end
        local v = t.Value
        if type(v) == "string" then return v end
        return v.Name
    end)
    if ok then return name end
    return nil
end

local function trapOwnerOf(model)
    local ok, name = pcall(function()
        local o = model:FindFirstChild("owner")
        if not o then return nil end
        local v = o.Value
        if type(v) == "string" then return v end
        return v.Name
    end)
    if ok then return name end
    return nil
end

local function ownTeamName()
    if currentTeam and TRAP_CFG.teamByFolder[currentTeam] then
        return TRAP_CFG.teamByFolder[currentTeam]
    end
    local ok, n = pcall(function() return Players.LocalPlayer.Team.Name end)
    if ok then return n end
    return nil
end

local function newTrapEntry(model)
    local label = Drawing.new("Text")
    label.Size = 14
    label.Outline = true
    label.Center = true
    label.Font = Drawing.Fonts.UI
    label.Visible = false

    local box = Drawing.new("Square")
    box.Filled = false
    box.Thickness = 2
    box.Visible = false

    local line = nil
    pcall(function()
        line = Drawing.new("Line")
        line.Thickness = 2
        line.Visible = false
    end)

    return { model = model, isWire = (model.Name == "Tripwire"), label = label, box = box, line = line, team = nil, missed = 0 }
end

local function hideTrap(e)
    e.label.Visible = false
    e.box.Visible = false
    if e.line then e.line.Visible = false end
end

local function removeTrap(model)
    local e = trapEntries[model]
    if not e then return end
    pcall(function() e.label:Remove() end)
    pcall(function() e.box:Remove() end)
    if e.line then pcall(function() e.line:Remove() end) end
    trapEntries[model] = nil
end

local function scanTraps()
    local folder = Workspace:FindFirstChild("constructions")
    local seen = {}
    if folder then
        for _, m in ipairs(folder:GetChildren()) do
            if TRAPS[m.Name] then
                seen[m] = true
                local e = trapEntries[m]
                if not e then
                    e = newTrapEntry(m)
                    trapEntries[m] = e
                end
                e.team = trapTeamOf(m)
                e.owner = trapOwnerOf(m)
            end
        end
    end
    for m, _ in pairs(trapEntries) do
        if not seen[m] then removeTrap(m) end
    end
end

local PART_CLASSES = {
    Part = true, MeshPart = true, UnionOperation = true, WedgePart = true,
    CornerWedgePart = true, TrussPart = true, SpawnLocation = true, Seat = true,
}

local function trapPart(e)
    local m = e.model
    if e.isWire then
        return m:FindFirstChild("connector") or m:FindFirstChild("connector", true)
    end
    if PART_CLASSES[m.ClassName] then return m end

    -- models: use the largest part inside as the anchor point
    local best, bestVol = nil, -1
    for _, d in ipairs(m:GetDescendants()) do
        if PART_CLASSES[d.ClassName] then
            local ok, vol = pcall(function()
                local sz = d.Size
                return sz.X * sz.Y * sz.Z
            end)
            if ok and vol and vol > bestVol then
                best, bestVol = d, vol
            end
        end
    end
    return best
end

-- two world-space ends of a long thin part
local function wireEnds(part)
    local pos = part.Position
    local size = part.Size
    local longest, axis = size.X, "X"
    if size.Y > longest then longest, axis = size.Y, "Y" end
    if size.Z > longest then longest, axis = size.Z, "Z" end
    local dir
    local okc, cf = pcall(function() return part.CFrame end)
    if okc and cf then
        local okv, v = pcall(function()
            if axis == "X" then return cf.RightVector end
            if axis == "Y" then return cf.UpVector end
            return cf.LookVector
        end)
        if okv and v then dir = v end
    end
    if not dir then
        if axis == "X" then dir = Vector3.new(1, 0, 0)
        elseif axis == "Y" then dir = Vector3.new(0, 1, 0)
        else dir = Vector3.new(0, 0, 1) end
    end
    local half = longest / 2
    return pos + dir * half, pos - dir * half
end

local lastTrapScan = 0
local lastTrapToggle = false
local lastOwnToggle = false
local trapPlayerPos = nil

local function updateTraps()
    local down = false
    pcall(function() down = iskeypressed(TRAP_CFG.toggleKey) end)
    if down and not lastTrapToggle then
        trapsEnabled = not trapsEnabled
        if not trapsEnabled then
            for _, e in pairs(trapEntries) do hideTrap(e) end
        end
    end
    lastTrapToggle = down

    local down2 = false
    pcall(function() down2 = iskeypressed(TRAP_CFG.ownToggleKey) end)
    if down2 and not lastOwnToggle then
        showOwnTraps = not showOwnTraps
    end
    lastOwnToggle = down2

    refreshTrapStatus()

    if not trapsEnabled then return end

    local now = os.clock()
    if now - lastTrapScan >= TRAP_CFG.scanInterval then
        lastTrapScan = now
        pcall(scanTraps)
    end

    pcall(function()
        local root = currentModel and currentModel:FindFirstChild("HumanoidRootPart")
        if root then trapPlayerPos = root.Position end
    end)

    local own = ownTeamName()

    for model, e in pairs(trapEntries) do
        local ok = pcall(function()
            if not model.Parent then hideTrap(e) return end

            local isMine = (e.owner ~= nil and CONFIG.targetName ~= nil and e.owner == CONFIG.targetName)
            local isOwn = isMine or (own ~= nil and e.team == own)
            if isOwn and not showOwnTraps then hideTrap(e) return end

            local color = TRAP_CFG.enemyColor
            if isMine then color = TRAP_CFG.mineColor
            elseif isOwn then color = TRAP_CFG.ownColor
            elseif e.team == nil then color = TRAP_CFG.unknownColor end

            local part = trapPart(e)
            if not part then hideTrap(e) return end

            local pos = part.Position
            local dist = trapPlayerPos and (pos - trapPlayerPos).Magnitude or nil
            local suffix = dist and (" [" .. tostring(math.floor(dist)) .. "]") or ""

            if e.isWire and e.line then
                local a, b = wireEnds(part)
                local sa, onA = WorldToScreen(a)
                local sb, onB = WorldToScreen(b)
                if onA and onB then
                    e.line.From = sa
                    e.line.To = sb
                    e.line.Color = color
                    e.line.Visible = true
                    e.label.Text = "Tripwire" .. suffix
                    e.label.Color = color
                    e.label.Position = Vector2.new((sa.X + sb.X) / 2, (sa.Y + sb.Y) / 2 - 16)
                    e.label.Visible = true
                else
                    hideTrap(e)
                end
                e.box.Visible = false
                return
            end

            local sp, on = WorldToScreen(pos)
            if not on then hideTrap(e) return end

            e.box.Color = color
            e.box.Size = Vector2.new(14, 14)
            e.box.Position = Vector2.new(sp.X - 7, sp.Y - 7)
            e.box.Visible = true
            e.label.Text = model.Name .. suffix
            e.label.Color = color
            e.label.Position = Vector2.new(sp.X, sp.Y - 24)
            e.label.Visible = true
            if e.line then e.line.Visible = false end
        end)
        if not ok then hideTrap(e) end
    end
end

spawn(function()
    while true do
        wait(1 / 75)
        pcall(updateTraps)
    end
end)

-- ===========================
-- MAIN LOOP
-- ===========================
print("Status overlay running (auto-detect player, F2 to toggle)")

local lastUpdate = 0
while true do
    wait(0.05)

    local toggleDown = false
    pcall(function() toggleDown = iskeypressed(CONFIG.toggleKey) end)
    if toggleDown and not lastToggle then
        enabled = not enabled
        setPanelVisible(enabled)
        print("Status overlay: " .. (enabled and "ENABLED" or "DISABLED"))
    end
    lastToggle = toggleDown

    if enabled then
        local now = os.clock()
        if now - lastUpdate >= CONFIG.updateRate then
            lastUpdate = now
            pcall(function()
                -- re-resolve every pass: the player can switch teams or respawn
                if not currentModel or not currentModel.Parent then
                    currentModel, currentTeam = findTargetModel()
                else
                    local m, t = findTargetModel()
                    if m ~= currentModel then
                        currentModel, currentTeam = m, t
                    end
                end

                local effects, chems = {}, {}
                if currentModel then
                    effects = readEffects(currentModel)
                    chems = readChems(currentModel)
                end
                local kills = readKills()
                updateGhost(effects, kills)
                render(effects, chems, currentTeam or "", kills)
            end)
        end
    end
end
