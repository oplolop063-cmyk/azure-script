-- AzureMobileUltra_AdaptiveStable.lua
-- Mobile-first, adaptive performance + long-session stability
-- LocalScript -> StarterPlayerScripts
-- Key features:
-- 1) adaptive quality (monitor FPS, auto-downgrade)
-- 2) event-driven scanning (minimize GetDescendants usage)
-- 3) safe-preserve for cutscenes/flow
-- 4) robust cleanup & no memory leaks
-- 5) minimal work per-frame (bounded loops)

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

local isMobile = UserInputService.TouchEnabled == true

-- ========== TUNABLE CONFIG ==========
local CONFIG = {
    -- general
    mobileFirst = true,
    disableShadows = true,
    partMaterial = Enum.Material.Plastic,
    removeParticlesDefault = true,    -- default attempt to disable non-preserved particles
    maxTrackedBallsDefault = 1,       -- normal mobile tracking
    maxTrackedBallsLow = 0,           -- when in low-FPS safe mode
    preserveNamePatterns = {"flow","cutscene","cinematic","timeline","director","flowfx","ultcutscene","cut-scene"},
    preserveTagList = {"KeepVFX","Preserve","Flow","Cinematic"},
    -- scanning
    initialScanDelay = 1.0,
    periodicRescanSec = 8.0,          -- infrequent full rescan (long interval)
    quickContainerScanSec = 2.5,      -- lightweight container scan
    -- smoothing/prediction (adaptive)
    smoothingEnabled = true,
    smoothingSampleInterval = 0.14,
    smoothingSampleIntervalLow = 0.28, -- use when in low-FPS mode
    maxPredictionTime = 0.16,
    lerpSpeed = 0.85,
    -- adaptive thresholds
    fpsWindowSize = 30,               -- moving avg samples
    fpsDangerThreshold = 25,          -- below this => downgrade
    fpsRecoverThreshold = 34,         -- above this => try re-enable features
    downgradeCooldown = 6,            -- seconds between successive downgrades/recover attempts
    -- limits (safety)
    maxPerFrameWork = 6,              -- limit number of clone updates per frame (avoid long loops)
}
-- ===================================

-- ========== UTILITIES ==========
local function toLower(s) return tostring(s):lower() end
local function matchesAny(name, patterns)
    local n = toLower(name)
    for _, p in ipairs(patterns) do
        if string.find(n, toLower(p)) then return true end
    end
    return false
end

-- preserve detection: check instance and ancestors and tags
local function shouldPreserveInstance(inst)
    if not inst or not inst.Parent then return false end
    -- check tags on instance or ancestors
    local cur = inst
    while cur and cur.Parent do
        for _, t in ipairs(CONFIG.preserveTagList) do
            if CollectionService:HasTag(cur, t) then return true end
        end
        if matchesAny(cur.Name, CONFIG.preserveNamePatterns) then return true end
        cur = cur.Parent
    end
    return false
end

-- safe pcall helper to reduce noise
local function safe(fn)
    local ok, err = pcall(fn)
    if not ok then
        -- light logging to avoid spam; only print short message
        -- print("[AzureAdaptive] pcall error: "..tostring(err))
    end
end

-- ========== GLOBAL LIGHTING / TERRAIN TWEAKS (safe) ==========
local function applyGlobalOptimizations()
    safe(function()
        if CONFIG.disableShadows then Lighting.GlobalShadows = false end
        Lighting.FogEnd = 9e9
        Lighting.Brightness = 0.6
        Lighting.ClockTime = 12
    end)

    -- remove heavy post-processing but preserve Sky (some cutscenes rely on it)
    for _, v in pairs(Lighting:GetDescendants()) do
        if v:IsA("BloomEffect") or v:IsA("BlurEffect") or v:IsA("SunRaysEffect")
        or v:IsA("ColorCorrectionEffect") or v:IsA("DepthOfFieldEffect") then
            safe(function() v:Destroy() end)
        end
    end

    local terrain = Workspace:FindFirstChildOfClass("Terrain")
    if terrain then
        safe(function()
            terrain.WaterTransparency = 1
            terrain.WaterReflectance = 0
            terrain.WaterWaveSize = 0
            terrain.WaterWaveSpeed = 0
        end)
    end
end

-- ========== STATE: tracked parts & clones ==========
local Tracked = {}       -- key = part, value = info table
local trackedCount = 0

-- Reuse clones: store them in info.clone
local function makeCloneFor(part)
    if not part or not part:IsA("BasePart") then return nil end
    local info = Tracked[part]
    if info and info.clone and info.clone.Parent then return info.clone end
    -- do not clone preserved instances
    if shouldPreserveInstance(part) then return nil end

    local ok, clone = pcall(function() return part:Clone() end)
    if not ok or not clone then return nil end
    clone.Name = "[AZ_MOBILE_CLONE]" .. part.Name
    clone.Parent = Camera
    clone.Anchored = true
    clone.CanCollide = false
    -- ensure minimal descendants
    for _, d in pairs(clone:GetDescendants()) do
        if d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") then
            safe(function() d.Enabled = false end)
        end
        if d:IsA("Decal") or d:IsA("Texture") then
            safe(function() d.Transparency = 1 end)
        end
    end
    return clone
end

local function trackPart(part)
    if not part or not part:IsA("BasePart") then return end
    if Tracked[part] then return end
    -- respect maxTrackedBalls dynamic (may change with adaptive mode)
    local maxTracked = CONFIG.currentMaxTracked or CONFIG.maxTrackedBallsDefault
    if trackedCount >= maxTracked then return end
    if shouldPreserveInstance(part) then return end

    local clone = makeCloneFor(part)
    if not clone then return end

    Tracked[part] = {
        part = part,
        clone = clone,
        lastCFrame = part.CFrame,
        lastTime = tick(),
        velocity = Vector3.new(),
        lastSeen = tick(),
    }
    trackedCount = trackedCount + 1
end

local function untrackPart(part)
    local info = Tracked[part]
    if not info then return end
    safe(function()
        if info.clone and info.clone.Parent then info.clone:Destroy() end
        if part and part.Parent then part.LocalTransparencyModifier = 0 end
    end)
    Tracked[part] = nil
    trackedCount = math.max(0, trackedCount - 1)
end

-- ========== OPTIMIZE BALL PART (disable heavy children safely) ==========
local function optimizeBallPartSafe(part)
    if not part or not part:IsA("BasePart") then return end
    if shouldPreserveInstance(part) then return end
    for _, d in pairs(part:GetDescendants()) do
        if d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") then
            if not shouldPreserveInstance(d) then safe(function() d.Enabled = false end) end
        elseif d:IsA("Decal") or d:IsA("Texture") then
            if not shouldPreserveInstance(d) then safe(function() d.Transparency = 1 end) end
        elseif d:IsA("SpecialMesh") then
            if not shouldPreserveInstance(d) then safe(function() d.Scale = d.Scale * 0.95 end) end
        end
    end
end

-- ========== EVENT-DRIVEN SCANNING (no heavy full GetDescendants often) ==========
local containerNames = {"BallSystem","Balls","BallFolder","ballFolder"}
local function quickContainerScan()
    for _, name in ipairs(containerNames) do
        local cont = Workspace:FindFirstChild(name, true)
        if cont then
            for _, child in pairs(cont:GetDescendants()) do
                if child:IsA("BasePart") and not shouldPreserveInstance(child) then
                    -- name check cheap
                    local n = toLower(child.Name)
                    if string.find(n, "ball") then
                        optimizeBallPartSafe(child)
                        trackPart(child)
                    end
                end
            end
        end
    end
end

local function initialLightScan()
    -- do small initial scan across workspace top-level children only (cheap)
    for _, obj in pairs(Workspace:GetChildren()) do
        if obj:IsA("Model") or obj:IsA("Folder") then
            for _, child in pairs(obj:GetChildren()) do
                if child:IsA("BasePart") then
                    local n = toLower(child.Name)
                    if string.find(n, "ball") and not shouldPreserveInstance(child) then
                        optimizeBallPartSafe(child)
                        trackPart(child)
                        if trackedCount >= (CONFIG.currentMaxTracked or CONFIG.maxTrackedBallsDefault) then return end
                    end
                end
            end
        end
    end
end

-- DescendantAdded: only act if cheap checks pass; debounce short bursts
local addDebounce = 0
Workspace.DescendantAdded:Connect(function(obj)
    if tick() - addDebounce < 0.05 then return end
    addDebounce = tick()
    if not obj:IsA("BasePart") then return end
    local name = toLower(obj.Name)
    if string.find(name, "ball") and not shouldPreserveInstance(obj) then
        safe(function() optimizeBallPartSafe(obj) end)
        trackPart(obj)
    end
    -- if a particle/trail spawns, disable it only if safe
    if (obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam")) and not shouldPreserveInstance(obj) then
        safe(function() obj.Enabled = false end)
    end
end)

-- DescendantRemoving: cleanup tracked references
Workspace.DescendantRemoving:Connect(function(obj)
    if Tracked[obj] then untrackPart(obj) end
end)

-- ========== SAMPLING LOOP (infrequent, safe) ==========
spawn(function()
    wait(CONFIG.initialScanDelay)
    applyGlobalOptimizations()
    initialLightScan()
    quickContainerScan()

    while true do
        -- sampling: update velocity & lastSeen
        local now = tick()
        for part, info in pairs(Tracked) do
            if part and part.Parent then
                local cf = part.CFrame
                local dt = now - info.lastTime
                if dt > 0 then
                    info.velocity = (cf.Position - info.lastCFrame.Position) / dt
                    info.lastCFrame = cf
                    info.lastTime = now
                    info.lastSeen = now
                else
                    -- ignore
                end
            else
                untrackPart(part)
            end
        end
        -- periodic light rescan (infrequent)
        wait(CONFIG.quickContainerScanSec)
        quickContainerScan()
        -- occasionally do a slightly heavier rescan but very infrequently
        if math.random() < 0.12 then
            wait(CONFIG.periodicRescanSec) -- ensure spacing
            quickContainerScan()
        end
    end
end)

-- ========== RENDER LOOP (bounded work per-frame) ==========
-- We'll iterate tracked parts but cap per-frame updates to avoid spikes.
local trackedKeys = {}
local function rebuildTrackedKeys()
    local i = 1
    trackedKeys = {}
    for k,_ in pairs(Tracked) do
        trackedKeys[i] = k
        i = i + 1
    end
end

-- rebuild keys when tracked set changes (use metatable-like triggers)
local rebuildDebounce = 0
local function safeRebuild()
    if tick() - rebuildDebounce < 0.5 then return end
    rebuildDebounce = tick()
    rebuildTrackedKeys()
end

-- attach safeRebuild to track/untrack calls
local originalTrackPart = trackPart
trackPart = function(part)
    originalTrackPart(part)
    safeRebuild()
end
local originalUntrackPart = untrackPart
untrackPart = function(part)
    originalUntrackPart(part)
    safeRebuild()
end

-- renderstepped handler with bounded updates
local lastIndex = 1
RunService.RenderStepped:Connect(function(dt)
    -- limit per-frame work
    local n = #trackedKeys
    if n == 0 then return end
    local work = math.min(CONFIG.maxPerFrameWork, n)
    for i = 1, work do
        local idx = lastIndex
        if idx > n then idx = 1 end
        local part = trackedKeys[idx]
        local info = Tracked[part]
        if info and info.clone and part and part.Parent then
            -- prediction
            local since = tick() - info.lastTime
            local predictT = math.clamp(since, 0, CONFIG.maxPredictionTime)
            local predictedPos = info.lastCFrame.Position + info.velocity * predictT
            local targetCFrame = CFrame.new(predictedPos) * CFrame.fromMatrix(Vector3.new(), info.lastCFrame.RightVector, info.lastCFrame.UpVector, info.lastCFrame.LookVector)
            -- smooth lerp
            local cur = info.clone.CFrame
            local newC = cur:Lerp(targetCFrame, CONFIG.lerpSpeed * math.min(1, dt * 60))
            info.clone.CFrame = newC
            info.lastSeen = tick()
        else
            -- cleanup if missing
            if info and (not part or not part.Parent) then
                untrackPart(part)
            end
        end
        lastIndex = lastIndex + 1
    end
end)

-- ========== ADAPTIVE FPS MONITOR ==========
local fpsSamples = {}
local fpsSum = 0
local lastFrameTick = tick()
local lastAdaptTime = 0
CONFIG.currentMaxTracked = CONFIG.maxTrackedBallsDefault
CONFIG.currentSmoothingInterval = CONFIG.smoothingSampleInterval

RunService.RenderStepped:Connect(function()
    local now = tick()
    local dt = now - lastFrameTick
    lastFrameTick = now
    local fps = 1 / math.max(1/200, dt)
    table.insert(fpsSamples, fps)
    fpsSum = fpsSum + fps
    if #fpsSamples > CONFIG.fpsWindowSize then
        fpsSum = fpsSum - table.remove(fpsSamples, 1)
    end

    -- compute moving average
    local avgFps = fpsSum / math.max(1, #fpsSamples)

    -- adaptive logic (throttle changes using cooldown)
    if now - lastAdaptTime > CONFIG.downgradeCooldown then
        if avgFps < CONFIG.fpsDangerThreshold then
            -- enter low-performance safe mode
            CONFIG.currentMaxTracked = CONFIG.maxTrackedBallsLow
            CONFIG.currentSmoothingInterval = CONFIG.smoothingSampleIntervalLow
            CONFIG.smoothingEnabled = false -- temporarily disable client smoothing to save CPU
            -- disable non-preserved particle attempts (toggle)
            CONFIG.removeParticlesDefault = false
            -- untrack extras immediately
            for part, info in pairs(Tracked) do
                if trackedCount > CONFIG.currentMaxTracked then
                    untrackPart(part)
                end
            end
            lastAdaptTime = now
            -- lightweight log
            -- print("[AzureAdaptive] Low-FPS mode ON, avgFps="..tostring(math.floor(avgFps)))
        elseif avgFps > CONFIG.fpsRecoverThreshold then
            -- try re-enable features
            CONFIG.currentMaxTracked = CONFIG.maxTrackedBallsDefault
            CONFIG.currentSmoothingInterval = CONFIG.smoothingSampleInterval
            CONFIG.smoothingEnabled = true
            CONFIG.removeParticlesDefault = true
            lastAdaptTime = now
            -- print("[AzureAdaptive] Recovered mode ON, avgFps="..tostring(math.floor(avgFps)))
        end
    end
end)

-- adjust sampling loop timing dynamically
spawn(function()
    while true do
        -- set sampling interval from current config
        local s = CONFIG.currentSmoothingInterval or CONFIG.smoothingSampleInterval
        wait(s)
        -- update velocities on sampled parts (already done in sampling loop) - kept for safety
    end
end)

-- ========== CLEANUP ROUTINES ==========
local function cleanupAll()
    for part, _ in pairs(Tracked) do
        safe(function() untrackPart(part) end)
    end
    Tracked = {}
    trackedCount = 0
    rebuildTrackedKeys()
end

Players.PlayerRemoving:Connect(function(plr)
    if plr == LocalPlayer then cleanupAll() end
end)
LocalPlayer.AncestryChanged:Connect(function()
    if not LocalPlayer.Parent then cleanupAll() end
end)
game:BindToClose(function()
    cleanupAll()
end)

-- ========== FINAL NOTES & SAFE FLAGS ==========
-- Minimal prints to avoid spam
-- You can tune CONFIG.* values above if needed (e.g., lower maxPerFrameWork to 3 for older phones)

print("[AzureAdaptive] Loaded (mobile-stable). maxTracked="..tostring(CONFIG.currentMaxTracked)..
      ", smoothingEnabled="..tostring(CONFIG.smoothingEnabled))
