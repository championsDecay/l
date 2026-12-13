local Config = {
    AutoTutorial = true,
    AutoTrade = true, -- Main accepts anyone. Other accounts offer all points and chocolate.
    TradeStartSeconds = {10, 20}, -- First request after ClientLoaded.
    MinimumPoints = 21, -- Trial threshold.
    MainUsername = "GurbPj",
    -- Optional past trades from before this version, keyed by sender ID.
    -- Example entry inside the braces: [123456789] = true,
    AlreadyTraded = {},
    TeleportToMain = true, -- Senders only, when AutoTrade is enabled.
    TradeRetrySeconds = {7, 15}, -- Sampled again for each retry.
}

-- ==============================================================
-- === MASTER TUTORIAL AUTO-COMPLETE SCRIPT (FINAL WORKING) ===
-- ==============================================================
-- Tutorial order:
--  1. Chop the player's tree until the qualifying golden apple appears.
--  2. Pick up the apple.
--  3. Teleport to the tutorial's specified position.
--  4. Go to the player's base.
--  5. Find the incubator.
--  6. Put the apple in the incubator.
--  7. Take the egg.
--  8. Place the egg.
--  9. Hatch the egg.
-- 10. Place the pet.
-- 11. Buy the upgrade.
-- 12. At the game's Train step, teleport to TrainingLog and wait for nil.
-- Client settings and visual cleanup also run on completed accounts.
if not game:IsLoaded() then game.Loaded:Wait() end
local plr = game:GetService("Players").LocalPlayer
if not plr then
    warn("LocalPlayer is unavailable; tutorial did not start.")
    return
end

local playerGui = plr:WaitForChild("PlayerGui")

-- Bottom-left launcher marker, independent of tutorial progress.
task.spawn(function()
    local name = "LauncherReadinessMarkerV1"
    local old = playerGui:FindFirstChild(name)
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = name
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 2147483647
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Global
    pcall(function()
        gui.ScreenInsets = Enum.ScreenInsets.None
        gui.ClipToDeviceSafeArea = false
    end)

    local canvas = Instance.new("Frame")
    canvas.Name = "Canvas"
    canvas.Size = UDim2.fromScale(1, 1)
    canvas.BackgroundTransparency = 1
    canvas.BorderSizePixel = 0
    canvas.ZIndex = 2147483645
    canvas.Active = false
    canvas.Selectable = false
    canvas.Parent = gui

    local marker = Instance.new("Frame")
    marker.Name = "Marker"
    marker.AnchorPoint = Vector2.new(0, 1)
    marker.Size = UDim2.fromOffset(12, 12)
    marker.Position = UDim2.new(0, 3, 1, -3)
    marker.BackgroundColor3 = Color3.fromRGB(17, 23, 35)
    marker.BorderSizePixel = 0
    marker.ZIndex = 2147483646
    marker.Active = false
    marker.Selectable = false
    marker.Parent = canvas

    local colors = {
        Color3.fromRGB(235, 19, 215),
        Color3.fromRGB(19, 231, 215),
        Color3.fromRGB(245, 221, 35),
        Color3.fromRGB(41, 231, 83),
    }
    local cells = {}
    for index, color in ipairs(colors) do
        local cell = Instance.new("Frame")
        cell.Name = "Cell" .. index
        cell.BorderSizePixel = 0
        cell.BackgroundColor3 = color
        cell.ZIndex = 2147483647
        cell.Size = UDim2.fromOffset(5, 5)
        cell.Position = UDim2.fromOffset(1 + ((index - 1) % 2) * 5, 1 + math.floor((index - 1) / 2) * 5)
        cell.Active = false
        cell.Selectable = false
        cell.Parent = marker
        cells[index] = cell
    end

    local function layout()
        local size = canvas.AbsoluteSize
        local short = math.min(size.X, size.Y)
        if short <= 0 then return end
        local edge = math.clamp(math.floor(short * 0.045 + 0.5), 12, 32)
        edge = edge - edge % 2
        local margin = math.clamp(math.floor(short * 0.015 + 0.5), 3, 12)
        local half = (edge - 2) / 2
        marker.Size = UDim2.fromOffset(edge, edge)
        marker.Position = UDim2.new(0, margin, 1, -margin)
        for index, cell in ipairs(cells) do
            cell.Size = UDim2.fromOffset(half, half)
            cell.Position = UDim2.fromOffset(1 + ((index - 1) % 2) * half, 1 + math.floor((index - 1) / 2) * half)
        end
    end

    canvas:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
    gui.Parent = playerGui
    layout()
end)

-- Suppress only the game's [World] announcement banner on this client.
local worldNoticeConnections = {}
local noticeSession = type(getgenv) == "function" and getgenv() or _G
for _, connection in ipairs(noticeSession.WorldNoticeConnections or {}) do
    connection:Disconnect()
end
noticeSession.WorldNoticeConnections = worldNoticeConnections

local function watchAnnouncement(gui)
    if not gui:IsA("ScreenGui") or gui.Name ~= "Announcement" then return end
    local suppressedByUs = false
    local function inspect()
        local banner = gui:FindFirstChild("Banner")
        local row = banner and banner:FindFirstChild("Row")
        local label = row and row:FindFirstChild("Text")
        if label and label:IsA("TextLabel") then
            local isWorld = label.Text:find("%[World%]") ~= nil
            if isWorld then
                suppressedByUs = true
                if gui.Enabled then gui.Enabled = false end
            elseif suppressedByUs then
                suppressedByUs = false
                gui.Enabled = true
            end
        end
    end
    local function watchLabel(label)
        if label.Name == "Text" and label:IsA("TextLabel") then
            table.insert(worldNoticeConnections, label:GetPropertyChangedSignal("Text"):Connect(inspect))
            inspect()
        end
    end
    for _, item in ipairs(gui:GetDescendants()) do watchLabel(item) end
    table.insert(worldNoticeConnections, gui.DescendantAdded:Connect(watchLabel))
    table.insert(worldNoticeConnections, gui:GetPropertyChangedSignal("Enabled"):Connect(inspect))
    inspect()
end
for _, gui in ipairs(playerGui:GetChildren()) do watchAnnouncement(gui) end
table.insert(worldNoticeConnections, playerGui.ChildAdded:Connect(watchAnnouncement))
print("[World notices] Hidden when received")

-- Hide only falling snow, including replacements after loading.
do
    local function watchSnowfall(source)
        if source.Name ~= "Snowfall" then return end
        local function watchEmitter(emitter)
            if not emitter:IsA("ParticleEmitter") then return end
            local function stopSnow()
                if source.Parent ~= workspace or emitter.Parent ~= source then return end
                if emitter.Enabled then emitter.Enabled = false end
                emitter:Clear()
            end
            emitter:GetPropertyChangedSignal("Enabled"):Connect(stopSnow)
            stopSnow()
            print("[Snow] Disabled", emitter:GetFullName())
        end
        source.ChildAdded:Connect(watchEmitter)
        for _, child in ipairs(source:GetChildren()) do watchEmitter(child) end
    end

    if not workspace:GetAttribute("LocalSnowWatcherActive") then
        workspace:SetAttribute("LocalSnowWatcherActive", true)
        workspace.ChildAdded:Connect(watchSnowfall)
        for _, child in ipairs(workspace:GetChildren()) do watchSnowfall(child) end
    end
end

-- Keep Zone1 for Chop. Filter direct children even if Lobby or TreeZones reloads.
do
    local function watchChildren(parent, callback)
        parent.ChildAdded:Connect(callback)
        for _, child in ipairs(parent:GetChildren()) do
            callback(child)
        end
    end

    if not workspace:GetAttribute("LocalZone1OnlyActive") then
        workspace:SetAttribute("LocalZone1OnlyActive", true)
        watchChildren(workspace, function(lobby)
            if lobby.Name ~= "Lobby" then return end
            watchChildren(lobby, function(zones)
                if zones.Name ~= "TreeZones" then return end
                watchChildren(zones, function(zone)
                    if zone.Parent ~= zones or zone.Name == "Zone1" then return end
                    if zone.Name:match("^Zone%d+$") then
                        local name = zone.Name
                        zone:Destroy()
                        print("[TreeZones] Removed locally", name)
                    end
                end)
            end)
        end)
    end
end

-- Trade sessions are independent of the tutorial and replaced on script reload.
local tradeEnv = type(getgenv) == "function" and getgenv() or _G
local previous = tradeEnv.EggHubTrade
local function retryDelay()
    return math.random(Config.TradeRetrySeconds[1], Config.TradeRetrySeconds[2])
end
local reuse = Config.AutoTrade and previous and previous.requestVersion == 5 and previous.player == plr
    and previous.configuredMinimum == Config.MinimumPoints
    and previous.username == Config.MainUsername and previous.connection
    and previous.connection.Connected and previous.remote
    and previous.remote:IsDescendantOf(game)
if not reuse and previous and previous.connection then previous.connection:Disconnect() end
if not reuse and previous and previous.pointsListener then previous.pointsListener:Disconnect() end
local session = reuse and previous or {player = plr, username = Config.MainUsername}
session.teleport = Config.TeleportToMain
session.requestVersion = 5
session.configuredMinimum = Config.MinimumPoints
session.minimumPoints = math.max(21, tonumber(Config.MinimumPoints) or 21)
session.alreadyTraded = Config.AlreadyTraded
tradeEnv.EggHubTrade = session

local function startTrade()
    if not Config.AutoTrade or tradeEnv.EggHubTrade ~= session or session.started then return end
    session.started = true
    local players = game:GetService("Players")
    local loadedAt = os.clock()
    local eggGame = game:GetService("ReplicatedStorage"):WaitForChild("EggGame", 15)
    local remotes = eggGame and eggGame:WaitForChild("Remotes", 15)
    local trade = remotes and remotes:WaitForChild("Trade", 15)
    if not trade then warn("[Trade] Remote missing") return end
    local mainId
    while tradeEnv.EggHubTrade == session and not mainId do
        for _, player in ipairs(players:GetPlayers()) do
            if player.Name:lower() == Config.MainUsername:lower() then
                mainId = player.UserId
                break
            end
        end
        if not mainId then
            if not session.waitingForMain then
                session.waitingForMain = true
                warn("[Trade] Waiting for @" .. Config.MainUsername .. " in this server")
            end
            task.wait(retryDelay())
        end
    end
    if not mainId then return end
    local receiver = plr.UserId == mainId
    local function active()
        return tradeEnv.EggHubTrade == session and Config.AutoTrade == true
            and (plr.UserId == mainId) == receiver
            and (plr.Name:lower() == Config.MainUsername:lower()) == receiver
    end
    if not active() then warn("[Trade] Role mismatch or replaced session") return end
    local statusKey = "LocalTradeTo_" .. tostring(mainId)
    -- Each account pair has its own marker, so simultaneous trades cannot
    -- overwrite another sender's history. Both clients record completion.
    local function marker(senderId)
        return "EggTrade_" .. tostring(mainId) .. "_" .. tostring(senderId) .. ".txt"
    end
    local function alreadyTraded(senderId)
        if session.alreadyTraded[senderId] or plr:GetAttribute("EggTradeDone_" .. senderId .. "_" .. mainId) then
            return true
        end
        local ok, exists = pcall(isfile, marker(senderId))
        if not ok or type(exists) ~= "boolean" or type(writefile) ~= "function" then
            warn("[Trade] Cannot check persistent history, skipping this trade")
            return true
        end
        return exists
    end
    local function recordTrade(senderId)
        plr:SetAttribute("EggTradeDone_" .. senderId .. "_" .. mainId, true)
        local ok, err = pcall(function()
            local path = marker(senderId)
            writefile(path, "complete")
            assert(isfile(path), "record missing after write")
        end)
        if not ok then warn("[Trade] Saved for this session only", err) end
    end
    if not receiver and (plr:GetAttribute(statusKey) or alreadyTraded(plr.UserId)) then
        print("[Trade] Already confirmed or completed, skipping request")
        return
    end
    session.remote = trade
    local current
    local retryPending = false
    local function scheduleRetry()
        if receiver or retryPending or not active() or plr:GetAttribute(statusKey) then return end
        retryPending = true
        local delay = retryDelay()
        local due = os.clock() + delay
        task.delay(delay - (session.teleport and 1 or 0), function()
            retryPending = false
            if not active() or plr:GetAttribute(statusKey) then return end
            if current and current.preparing then return end
            session.request(due)
        end)
    end
    local function stopWaitingForPoints()
        if session.pointsListener then
            session.pointsListener:Disconnect()
            session.pointsListener = nil
        end
    end
    local function enoughPoints()
        local points = tonumber(plr:GetAttribute("TimePoints"))
        if points and points >= session.minimumPoints then
            stopWaitingForPoints()
            return true
        end
        if session.pointsListener then return false end
        print("[Trade] Waiting for points", points or "not loaded", "minimum", session.minimumPoints)
        session.pointsListener = plr:GetAttributeChangedSignal("TimePoints"):Connect(function()
            if not session.pointsListener then return end
            if not active() or session.stopped or plr:GetAttribute(statusKey) then
                stopWaitingForPoints()
                return
            end
            local balance = tonumber(plr:GetAttribute("TimePoints"))
            if not balance or balance < session.minimumPoints then return end
            stopWaitingForPoints()
            if not retryPending and not (current and current.preparing) then
                session.request()
            end
        end)
        return false
    end
    local function valid(deal)
        return active() and current == deal and players:GetPlayerByUserId(deal.id) == deal.player
            and deal.id ~= plr.UserId and (receiver or deal.id == mainId)
    end
    session.connection = trade.OnClientEvent:Connect(function(action, data)
        if not active() then return end
        if receiver and not current then
            print("[Trade] Incoming event", tostring(action), typeof(data), tostring(data))
        end
        if action == "complete" or action == "closed" then
            if not current then return end
            local finished = current
            current = nil
            session.inTrade = false
            session.pauseUntil = nil
            print("[Trade]", action)
            if action == "complete" and finished.preparing then
                if not receiver then plr:SetAttribute(statusKey, "complete") end
                recordTrade(receiver and finished.id or plr.UserId)
            end
            if not receiver then
                if plr:GetAttribute(statusKey) then
                    stopWaitingForPoints()
                    session.connection:Disconnect()
                else
                    scheduleRetry()
                end
            end
            return
        end
        if action == "requested" then
            if not receiver then return end
            -- Once answered, wait for state/closed before considering a new partner.
            if current and current.open then
                if current.preparing or os.clock() < current.expires then return end
                current = nil
            end
            -- A newer invite invalidates an earlier, still unsent answer.
            current = nil
            local raw = data
            if typeof(data) == "Instance" and data:IsA("Player") then
                raw = data.UserId
            elseif type(data) == "table" then
                raw = data.senderId or data.SenderId or data.senderUserId or data.SenderUserId
            end
            local id = tonumber(raw)
            local sender = id and players:GetPlayerByUserId(id)
            if not sender or id == plr.UserId then
                warn("[Trade] Request has no verified sender in this server", tostring(raw))
                return
            end
            print("[Trade] Request from @" .. sender.Name, id)
            if alreadyTraded(id) then
                print("[Trade] Skipping previously traded sender", id)
                return
            end
            local deal = {id = id, player = sender}
            current = deal
            session.pauseUntil = os.clock() + 4
            task.delay(0.25, function()
                if current ~= deal then return end
                if not valid(deal) or alreadyTraded(id) then
                    if current == deal then current = nil end
                    return
                end
                if not valid(deal) then return end
                deal.open = true
                deal.expires = os.clock() + 7 -- Receiver answer timeout stays fixed.
                print("[Trade] Sending answer", id, true)
                trade:FireServer("answer", id, true)
            end)
            return
        end
        local deal = current
        if not deal or not deal.open or not valid(deal) then return end
        if action == "state" and type(data) == "table" then
            local partner = data.partnerId or data.PartnerId or data.partnerUserId or data.PartnerUserId
            if partner ~= nil and tonumber(partner) ~= deal.id then
                current = nil
                session.stopped = true
                session.inTrade = false
                session.pauseUntil = nil
                warn("[Trade] Unexpected partner, stopped")
                return
            end
            if deal.preparing then return end
            deal.preparing = true
            stopWaitingForPoints()
            session.inTrade = true
            local points, chocolate = 0, 0
            if not receiver then
                points = plr:GetAttribute("TimePoints") or 0
                chocolate = plr:GetAttribute("Chocolate") or 0
                print("[Trade] Offering", points, "points and", chocolate, "chocolate")
                trade:FireServer("offer", {
                    points = points, chocolate = chocolate, pets = {}, fruits = {}, eggs = {}
                })
            end
            task.wait(1)
            if valid(deal) then
                deal.ready = true
                trade:FireServer("ready", true, {points = points, chocolate = chocolate})
            end
        elseif action == "ready" and deal.ready and not deal.confirming then
            deal.confirming = true
            task.wait(1)
            if valid(deal) then
                if not receiver then plr:SetAttribute(statusKey, "confirmSent") end
                trade:FireServer("confirm", deal.id)
            end
        end
    end)
    if receiver then
        print("[Trade] Receiver listening for requests")
    else
        function session.request(due)
            if not active() or session.stopped or plr:GetAttribute(statusKey) then return end
            if alreadyTraded(plr.UserId) then
                session.connection:Disconnect()
                print("[Trade] Skipping sender with existing trade record")
                return
            end
            if not enoughPoints() then return end
            local main = players:GetPlayerByUserId(mainId)
            if not main or main.Name:lower() ~= Config.MainUsername:lower() then
                current = nil
                scheduleRetry()
                return
            end
            if session.teleport then
                local target = main.Character and main.Character:FindFirstChild("HumanoidRootPart")
                local root = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
                if not target or not root then
                    warn("[Trade] Waiting for both characters before requesting")
                    scheduleRetry()
                    return
                end
                if not current or (root.Position - target.Position).Magnitude > 8 then
                    session.pauseUntil = os.clock() + 4
                    print("[Trade] Moving near @" .. main.Name)
                    root.CFrame = target.CFrame * CFrame.new(0, 0, 3)
                    task.wait(1)
                elseif due and due > os.clock() then
                    task.wait(due - os.clock())
                end
                if not root.Parent or not target.Parent or (root.Position - target.Position).Magnitude > 8 then
                    warn("[Trade] Arrival unconfirmed, retrying later")
                    scheduleRetry()
                    return
                end
            end
            if not active() or session.stopped or plr:GetAttribute(statusKey)
                or (current and current.preparing) then return end
            if players:GetPlayerByUserId(mainId) ~= main then scheduleRetry() return end
            if alreadyTraded(plr.UserId) then return end
            if not enoughPoints() then
                session.pauseUntil = nil
                return
            end
            print("[Trade] Requesting", main.Name)
            current = {id = mainId, player = main, open = true}
            trade:FireServer("request", mainId)
            scheduleRetry()
        end
        local due = loadedAt + math.random(Config.TradeStartSeconds[1], Config.TradeStartSeconds[2])
        local remaining = math.max(0, due - os.clock())
        print("[Trade] First request scheduled in", math.ceil(remaining), "seconds")
        task.delay(math.max(0, remaining - (session.teleport and 1 or 0)), function()
            session.request(due)
        end)
    end
end

-- Start independently of plot ownership, tutorial progress and settings.
if Config.AutoTrade and not reuse then
    task.spawn(function()
        while plr:GetAttribute("ClientLoaded") ~= true do
            if tradeEnv.EggHubTrade ~= session then return end
            task.wait(0.25)
        end
        startTrade()
    end)
end

local function waitForTrade()
    while true do
        local live = tradeEnv.EggHubTrade
        if not live or not (live.inTrade or (live.pauseUntil or 0) > os.clock()) then return end
        task.wait(0.25)
    end
end

local startupDeadline = os.clock() + 60
local function startupReady()
    if plr:GetAttribute("ClientLoaded") ~= true then return false end
    local eggGame = game:GetService("ReplicatedStorage"):FindFirstChild("EggGame")
    if not eggGame or not eggGame:FindFirstChild("Remotes") then return false end
    local plots = workspace:FindFirstChild("Plots")
    if not plots then return false end
    for _, plot in ipairs(plots:GetChildren()) do
        if tostring(plot:GetAttribute("OwnerUserId")) == tostring(plr.UserId) then
            return true
        end
    end
    return false
end
while not startupReady() and os.clock() < startupDeadline do task.wait(0.25) end
if not startupReady() then
    warn("Startup timed out waiting for client, remotes, or owned plot.")
    return
end

-- Remove other players' plots locally after our plot ownership is known.
local plotsFolder = workspace:WaitForChild("Plots")
local function removeOtherPlot(plot)
    local owner = plot:GetAttribute("OwnerUserId")
    if owner == nil then
        local connection
        connection = plot:GetAttributeChangedSignal("OwnerUserId"):Connect(function()
            if connection then connection:Disconnect() end
            removeOtherPlot(plot)
        end)
        return
    end
    if tostring(owner) ~= tostring(plr.UserId) then
        print("[Plots] Removing other plot locally:", plot.Name)
        plot:Destroy()
    end
end
if not plotsFolder:GetAttribute("LocalPlotWatcherActive") then
    plotsFolder:SetAttribute("LocalPlotWatcherActive", true)
    plotsFolder.ChildAdded:Connect(removeOtherPlot)
    for _, plot in ipairs(plotsFolder:GetChildren()) do removeOtherPlot(plot) end
end
-- Send settings only once for this client, including on a non-tutorial join.
local settingsRemote = game:GetService("ReplicatedStorage").EggGame.Remotes:WaitForChild("Settings", 10)
local startupSettings = {
    {"LowGraphics", true},
    {"Music", false},
    {"Sounds", false},
    {"HideOthersPets", true},
    {"SmallPets", true},
}
if not settingsRemote then
    warn("Settings unavailable, skipping startup settings.")
elseif not plr:GetAttribute("LocalStartupSettingsSent") then
    plr:SetAttribute("LocalStartupSettingsSent", true)
    for _, setting in ipairs(startupSettings) do
        settingsRemote:FireServer(setting[1], setting[2])
        task.wait(0.2)
    end
    print("Startup settings sent once.")
end

local function getStep() return plr:GetAttribute("TutorialStep") end
if not Config.AutoTutorial then
    return
end
-- Allow late replication with one delayed check and no idle polling.
if getStep() == nil then task.wait(5) end
if getStep() == nil then
    print("[Tutorial] No active step. Tutorial automation off.")
    return
end
if plr:GetAttribute("LocalTutorialRunning") then
    warn("Tutorial already running, skipping duplicate start.")
    return
end
plr:SetAttribute("LocalTutorialRunning", true)
local stepConnection
local function runTutorial()
local char = plr.Character or plr.CharacterAdded:Wait()
local hrp = char:WaitForChild("HumanoidRootPart")
local Remotes = game:GetService("ReplicatedStorage").EggGame.Remotes
local VIM = game:GetService("VirtualInputManager")
local camera = workspace.CurrentCamera

local function wait(sec) task.wait(sec) end

-- Independent output from the game's live tutorial attribute.
local observedStep = getStep()
print("[GAME STEP] Initial:", tostring(observedStep))
stepConnection = plr:GetAttributeChangedSignal("TutorialStep"):Connect(function()
    local current = getStep()
    print("[GAME STEP] Changed:", tostring(observedStep), "->", tostring(current))
    observedStep = current
end)

-- Helper: Auto-detect your plot
local function getMyPlot()
    for _, p in ipairs(workspace.Plots:GetChildren()) do
        if tostring(p:GetAttribute("OwnerUserId")) == tostring(plr.UserId) then
            return p
        end
    end
    return nil
end

-- Helper: Teleport
local function tp(pos)
    waitForTrade()
    hrp.CFrame = CFrame.new(pos + Vector3.new(0, 5, 0))
    wait(0.5)
end

-- Helper: Travel to zone
local function travel(zone)
    waitForTrade()
    Remotes.Travel:FireServer(zone)
    wait(2)
end

-- Helper: Press E Virtually
local function pressE(holdDuration)
    waitForTrade()
    -- Emulator input and proximity prompts need time to register after moving.
    wait(2)
    local emulatorHold = math.max((holdDuration or 0) + 1.5, 5)
    hrp.Anchored = true
    VIM:SendKeyEvent(true, Enum.KeyCode.E, false, game)
    wait(emulatorHold)
    VIM:SendKeyEvent(false, Enum.KeyCode.E, false, game)
    wait(2.5)
    hrp.Anchored = false
end

-- Trigger a specific proximity prompt directly. Hold extra long on emulators.
local function holdPrompt(prompt)
    waitForTrade()
    if not prompt or not prompt:IsA("ProximityPrompt") or not prompt.Enabled then
        return false
    end
    local part = prompt.Parent
    while part and not part:IsA("BasePart") do part = part.Parent end
    if part and (hrp.Position - part.Position).Magnitude > math.max(prompt.MaxActivationDistance - 1, 2) then
        hrp.CFrame = CFrame.new(part.Position + Vector3.new(0, 2, 0))
    end
    wait(2)
    prompt:InputHoldBegin()
    wait(math.max(prompt.HoldDuration + 2, 5))
    prompt:InputHoldEnd()
    wait(2)
    return true
end

-- Helper: Center Screen Click
local function centerClick(targetPos, approachOffset)
    waitForTrade()
    -- Teleport backwards to look at the target
    hrp.CFrame = CFrame.new(targetPos + (approachOffset or Vector3.new(0, 10, 15)))
    wait(0.5)
    
    -- Point camera at target
    camera.CFrame = CFrame.new(hrp.Position, targetPos)
    wait(0.5)
    
    -- Click center
    local viewport = camera.ViewportSize
    local cx, cy = viewport.X / 2, viewport.Y / 2
    
    VIM:SendMouseButtonEvent(cx, cy, 0, true, game, 1)
    wait(0.2)
    VIM:SendMouseButtonEvent(cx, cy, 0, false, game, 1)
    wait(2)
end

print("=== STARTING MASTER AUTO-COMPLETE ===")
print("Current Step:", getStep() or "nil")

local myPlot = getMyPlot()
if not myPlot then print("❌ Plot not found") return end
print("✅ Plot:", myPlot.Name)

local knownSteps = {
    Chop = true, Apple = true, CollectApple = true, Home = true, Feed = true,
    Take = true, TakeEgg = true, PlaceEgg = true, Hatch = true,
    PlacePet = true, Upgrade = true, Train = true,
}

local function waitForStepChange(previous, timeout)
    local deadline = os.clock() + timeout
    repeat
        local current = getStep()
        if current ~= previous then return current, true end
        task.wait(0.25)
    until os.clock() >= deadline
    return getStep(), false
end

-- The guide target is specific to this player's tutorial. A spawned apple can
-- already be waiting even while TutorialStep still reports "Chop".
local function getMarkedApple()
    local mark = workspace:FindFirstChild("GuideMark", true)
    local target = mark and mark.Adornee
    if target and target:IsDescendantOf(workspace.GroundFruits)
        and target.Name:lower():find("apple") then
        return target
    end
    return nil
end

local function collectMarkedApple()
    local apple = getMarkedApple()
    if not apple then return false end
    local pos = apple:IsA("BasePart") and apple.Position or apple:GetBoundingBox().Position
    print("Marked tutorial apple:", apple:GetFullName())
    if (hrp.Position - pos).Magnitude > 8 then
        tp(pos)
        wait(1.5) -- Let the pickup prompt appear after teleporting.
    end

    local stepBefore = getStep()
    local prompt = apple:FindFirstChildWhichIsA("ProximityPrompt", true)
    if not prompt then
        warn("Marked apple has no ProximityPrompt.")
        return false
    end
    local deadline = os.clock() + 60
    local attempt = 0
    while os.clock() < deadline do
        attempt += 1
        print("  Collecting apple... (" .. attempt .. ")")
        if not holdPrompt(prompt) then break end
        if getStep() ~= stepBefore or not apple:IsDescendantOf(workspace) then
            print("✅ Apple pickup confirmed")
            local nextPosition = Vector3.new(85.427315, 3.096320, -7.482294)
            tp(nextPosition)
            if (hrp.Position - nextPosition).Magnitude > 8 then
                warn("Step 3 teleport was not confirmed.")
                return false
            end
            print("✅ Arrived at step 3 position")
            return true
        end
        -- Remain near the apple for another attempt; do not teleport again.
    end
    warn("Apple pickup was not confirmed within 60 seconds.")
    return false
end

local function goToTrainingLog()
    travel("Base")
    local trainingLog = myPlot:FindFirstChild("TrainingLog", true)
    if not trainingLog then
        warn("TrainingLog not found on the player's plot.")
        return false
    end
    local pos = trainingLog:IsA("BasePart") and trainingLog.Position or trainingLog:GetBoundingBox().Position
    tp(pos + Vector3.new(0, -2, 3))
    if (hrp.Position - pos).Magnitude > 12 then
        warn("TrainingLog teleport was not confirmed.")
        return false
    end
    print("✅ Arrived at TrainingLog")
    return true
end

local visitedTrain = false
local attempts = {}
while true do
    waitForTrade()
    local step = getStep()
    if not step then
        if visitedTrain then
            print("=== TUTORIAL COMPLETE ===")
            print("[GAME STEP] Train -> nil")
            return true
        else
            warn("TutorialStep is nil; cannot verify tutorial progress.")
        end
        break
    end
    if not knownSteps[step] then
        warn("Unknown tutorial step: " .. tostring(step))
        break
    end

    attempts[step] = (attempts[step] or 0) + 1
    print("[SCRIPT ACTION]", step, "| [GAME STEP]", tostring(getStep()))
    print("Tutorial step:", step, "attempt", attempts[step])

-- ==========================================
-- 1. CHOP
-- ==========================================
if step == "Chop" then
    print("\n=== STEP: Chop / Collect Marked Apple ===")
    travel("Farm")
    if getMarkedApple() then
        collectMarkedApple()
    else
        local trees = workspace.Lobby.TreeZones.Zone1.Trees
        local tutorialTree = plr:GetAttribute("TutorialTree")
        local tree, closest = nil, math.huge
        for _, candidate in ipairs(trees:GetChildren()) do
            local part = candidate.PrimaryPart or candidate:FindFirstChildWhichIsA("BasePart")
            if candidate:GetAttribute("State") == "Standing" and part then
                local distance = typeof(tutorialTree) == "Vector3"
                    and (part.Position - tutorialTree).Magnitude or 0
                if distance < closest then tree, closest = candidate, distance end
            end
        end
        if tree then
            local tPart = tree.PrimaryPart or tree:FindFirstChildWhichIsA("BasePart")
            tp(tPart.Position)
            local axe = plr.Backpack:FindFirstChild("Axe")
            if axe then axe.Parent = char; wait(0.5) end
            local hits = 0
            while tree:GetAttribute("State") == "Standing" and hits < 15 and getStep() == "Chop" do
                if getMarkedApple() then
                    collectMarkedApple()
                    break
                end
                hits += 1
                print("  Swinging Axe... (" .. hits .. ")")
                if char:FindFirstChild("Axe") then char.Axe:Activate() end
                wait(1.2)
            end
            if getMarkedApple() then collectMarkedApple() end
        else
            warn("No standing tutorial tree or marked apple found.")
        end
    end
    wait(1)

-- ==========================================
-- 2. APPLE
-- ==========================================
elseif step == "Apple" or step == "CollectApple" then
    print("\n=== STEP: Collect Apple ===")
    travel("Farm")
    if not collectMarkedApple() then warn("Marked tutorial apple not found.") end
    wait(1)

-- ==========================================
-- 3. HOME: enter the base on this player's plot
-- ==========================================
elseif step == "Home" then
    print("\n=== STEP: Go Home ===")
    travel("Base")
    local base = myPlot:FindFirstChild("Base")
    if base then
        local basePosition = base:IsA("BasePart") and base.Position or base:GetPivot().Position
        tp(basePosition)
        print("  Arrived at owned base:", base:GetFullName())
    else
        warn("Base not found on owned plot " .. myPlot.Name)
    end

-- ==========================================
-- 4. FEED
-- ==========================================
elseif step == "Feed" then
    print("\n=== STEP: Feed Incubator ===")
    travel("Base")
    
    local incubator = myPlot:FindFirstChild("Incubator1", true)
    if incubator then
        local primary = incubator.PrimaryPart or incubator:FindFirstChildWhichIsA("BasePart")
        tp(primary.Position)
        local feedPrompt
        for _, item in ipairs(incubator:GetDescendants()) do
            if item:IsA("ProximityPrompt") and item.Enabled
                and item.ActionText:lower():find("feed") then
                feedPrompt = item
                break
            end
        end
        print("  Feeding incubator...")
        if not holdPrompt(feedPrompt) then pressE() end
    end
    wait(1)

-- ==========================================
-- 4. TAKE
-- ==========================================
elseif step == "Take" or step == "TakeEgg" then
    print("\n=== STEP: Take Egg ===")
    travel("Base")
    
    local incubator = myPlot:FindFirstChild("Incubator1", true)
    if incubator then
        local primary = incubator.PrimaryPart or incubator:FindFirstChildWhichIsA("BasePart")
        tp(primary.Position)
        local eggPrompt = incubator:FindFirstChild("EggPrompt", true)
        print("  Taking egg...")
        if not holdPrompt(eggPrompt) then pressE() end
    end
    wait(1)

-- ==========================================
-- 5. PLACE EGG
-- ==========================================
elseif step == "PlaceEgg" then
    print("\n=== STEP: Place Egg ===")
    travel("Base")
    
    local plate = myPlot:FindFirstChild("Plate")
    if plate then
        local plateCFrame = plate.CFrame
        local plateSize = plate.Size
        
        -- Put egg in hotbar
        Remotes.Inventory:FireServer("layout", {
            Slots = {"tool|Axe", "egg|Orchard|Normal|0", "", "", ""},
            Sort = {}
        })
        wait(0.5)
        
        -- Use the actual Plate surface. A raycast that excludes myPlot can
        -- hit the ground below the plate and place outside the egg row.
        for col = 1, 4 do
            if getStep() ~= "PlaceEgg" then break end
            local localX = (col - 0.5) * (plateSize.X / 4) - (plateSize.X / 2)
            local localZ = (2 - 0.5) * (plateSize.Z / 3) - (plateSize.Z / 2)
            local target = (plateCFrame * CFrame.new(localX, plateSize.Y/2 + 0.1, localZ)).Position
            print("  Trying egg cell R2-C" .. col)
            centerClick(target, plateCFrame:VectorToWorldSpace(Vector3.new(0, 4, 5)))
            local nextStep, advanced = waitForStepChange("PlaceEgg", 3)
            if advanced then
                print("✅ Egg placement confirmed:", tostring(nextStep))
                break
            end
        end
    end
    wait(1)

-- ==========================================
-- 6. HATCH / PLACE PET
-- ==========================================
elseif step == "Hatch" then
    print("\n=== STEP: Hatch Egg ===")
    travel("Base")
    local eggs = myPlot:FindFirstChild("Eggs")
    local readyEgg, hatchPrompt
    if eggs then
        for _, egg in ipairs(eggs:GetChildren()) do
            local owner = egg:GetAttribute("OwnerUserId")
            local prompt = egg:FindFirstChild("HatchPrompt", true)
            if tostring(owner) == tostring(plr.UserId)
                and egg:GetAttribute("Ready") == true
                and prompt and prompt.Enabled then
                readyEgg, hatchPrompt = egg, prompt
                break
            end
        end
    end
    if readyEgg then
        local part = hatchPrompt.Parent
        if not part:IsA("BasePart") then
            part = readyEgg.PrimaryPart or readyEgg:FindFirstChildWhichIsA("BasePart", true)
        end
        if part then
            print("  Ready egg:", readyEgg:GetFullName())
            if (hrp.Position - part.Position).Magnitude > hatchPrompt.MaxActivationDistance then
                tp(part.Position)
                wait(1)
            end
            holdPrompt(hatchPrompt)
        end
    else
        warn("No ready, enabled HatchPrompt found on an egg owned by this player.")
    end

elseif step == "PlacePet" then
    print("\n=== STEP: Place Pet ===")
    travel("Base")
    
    local plate = myPlot:FindFirstChild("Plate")
    if plate then
        local plateCFrame = plate.CFrame
        local plateSize = plate.Size
        
        -- R3-C1
        local localX = (1 - 0.5) * (plateSize.X / 4) - (plateSize.X / 2)
        local localZ = (3 - 0.5) * (plateSize.Z / 3) - (plateSize.Z / 2)
        local worldPos = plateCFrame * CFrame.new(localX, plateSize.Y/2 + 20, localZ)
        
        local rayParams = RaycastParams.new()
        rayParams.FilterDescendantsInstances = {myPlot, char}
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
        local result = workspace:Raycast(worldPos.Position, Vector3.new(0, -50, 0), rayParams)
        local groundPos = result and result.Position or worldPos.Position
        
        -- Equip pet
        print("  Firing EquipBestPets...")
        Remotes.EquipBestPets:FireServer()
        wait(1)
        
        print("  Clicking center screen to place pet...")
        centerClick(groundPos)
    end
    wait(1)

-- ==========================================
-- 7. UPGRADE & FINISH
-- ==========================================
elseif step == "Upgrade" then
    print("\n=== STEP: Upgrade ===")
    travel("Base")
    
    print("  Firing TrainUpgrade...")
    Remotes.TrainUpgrade:FireServer()
    wait(2)

elseif step == "Train" then
    visitedTrain = true
    print("\n=== STEP: Training Log ===")
    goToTrainingLog()
end

    local nextStep, advanced = waitForStepChange(step, 8)
    if advanced then
        print("[CHECKER] Confirmed game transition:", step, "->", tostring(nextStep))
    else
        warn("[CHECKER] Game still reports " .. tostring(getStep()) .. "; retrying " .. step)
        wait(5)
    end
end
end

local ok, result = pcall(runTutorial)
if stepConnection then stepConnection:Disconnect() end
plr:SetAttribute("LocalTutorialRunning", nil)
if not ok then
    warn("[Tutorial] Stopped with error", result)
end
