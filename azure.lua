-- =========================
-- Diagnoser: AI-like heuristics for lag root-cause detection
-- Paste this at the end of your AntiLagController / azure.lua
-- =========================

do
    local RunService = game:GetService("RunService")
    local Players = game:GetService("Players")
    local StatsService = game:GetService("Stats")
    local Workspace = game:GetService("Workspace")
    local LocalPlayer = Players.LocalPlayer

    local Diagnoser = {}
    Diagnoser.running = false

    -- CONFIG (tweakable)
    local DCFG = {
        sampleInterval = 4,      -- seconds between heavy samples
        fpsWindow = 30,
        fpsSpikeThreshold = 12,  -- ms per-frame threshold for a spike
        memMBThreshold = 300,    -- MB, above this consider memory pressure (adjust to device)
        vfxCountThreshold = 180, -- number of particle/trail/beam/mesh-like objects to call map-heavy
        perFrameSpikeRatio = 0.15, -- fraction of frames that can spike before flagging scripts
        boundedScanLimit = 800,  -- limit how many descendants to inspect per scan
    }

    -- state
    local fpsSamples = {}
    local fpsSum = 0
    local lastTick = tick()
    local frameTimes = {} -- store recent frame dt (seconds)
    local frameSpikeCount = 0

    -- utility safe wrappers
    local function safe(fn) local ok,err = pcall(fn) if not ok then end end
    local function getPingStat()
        -- prefer Stats.Network.ServerStatsItem["Data Ping"]
        local statPing
        safe(function()
            local net = StatsService and StatsService.Network
            if net and net.ServerStatsItem and net.ServerStatsItem["Data Ping"] then
                statPing = net.ServerStatsItem["Data Ping"]:GetValue()
            end
        end)
        if statPing and type(statPing) == "number" and statPing > 0 then
            return statPing -- ms-ish value from Stats
        end
        -- fallback to Player:GetNetworkPing() (returns seconds-ish)
        local ok, p = pcall(function() return LocalPlayer:GetNetworkPing() end)
        if ok and type(p) == "number" then
            return p * 1000
        end
        return nil
    end

    local function getMemoryMB()
        local ok, kbytes = pcall(function() return collectgarbage("count") end) -- kilobytes
        if not ok or not kbytes then return nil end
        return tonumber(kbytes) / 1024
    end

    local function boundedCountVFX()
        -- count ParticleEmitter / Trail / Beam / SpecialMesh / MeshPart / Decal / Texture
        local count = 0
        local scanned = 0
        for _, obj in ipairs(Workspace:GetDescendants()) do
            scanned = scanned + 1
            if scanned > DCFG.boundedScanLimit then break end
            local t = obj.ClassName
            if t == "ParticleEmitter" or t == "Trail" or t == "Beam"
            or t == "SpecialMesh" or t == "MeshPart" or t == "Decal" or t == "Texture" then
                count = count + 1
            end
        end
        return count
    end

    -- measure per-frame heavy time: track dt on RenderStepped (quick)
    RunService.RenderStepped:Connect(function()
        local now = tick()
        local dt = now - lastTick
        lastTick = now
        local fps = 1 / math.max(1/200, dt)
        table.insert(fpsSamples, fps); fpsSum = fpsSum + fps
        if #fpsSamples > DCFG.fpsWindow then fpsSum = fpsSum - table.remove(fpsSamples, 1) end

        table.insert(frameTimes, dt)
        if #frameTimes > DCFG.fpsWindow then table.remove(frameTimes, 1) end

        -- count spikes
        if (dt * 1000) > DCFG.fpsSpikeThreshold then
            frameSpikeCount = math.min(999999, frameSpikeCount + 1)
        end
        -- keep frameSpikeCount time-decayed (avoid unbounded growth)
        -- we'll reset it periodically in sample loop
    end)

    -- diagnosis engine (heuristics rules)
    local function diagnoseOnce()
        local avgFps = (#fpsSamples > 0) and (fpsSum / #fpsSamples) or 60
        local ping = getPingStat() -- ms or nil
        local mem = getMemoryMB() -- MB
        local vfxCount = boundedCountVFX()

        -- compute frame spike ratio
        local spikes = 0
        for _, dt in ipairs(frameTimes) do
            if (dt * 1000) > DCFG.fpsSpikeThreshold then spikes = spikes + 1 end
        end
        local spikeRatio = (#frameTimes > 0) and (spikes / #frameTimes) or 0

        -- basic scores
        local reasons = {}
        -- 1 network/server
        if ping and ping > 200 then
            table.insert(reasons, {type="network", score = math.clamp((ping - 100)/200, 0.2, 1.0), msg = ("High ping: %.0f ms"):format(ping)})
        elseif ping and ping > 80 then
            table.insert(reasons, {type="network", score = math.clamp((ping - 50)/150, 0.05, 0.6), msg = ("Medium ping: %.0f ms"):format(ping)})
        end

        -- 2 client memory pressure
        if mem and mem > DCFG.memMBThreshold then
            table.insert(reasons, {type="memory", score = math.clamp((mem - DCFG.memMBThreshold)/200, 0.2, 1.0), msg = ("High memory: %.1f MB"):format(mem)})
        end

        -- 3 map heavy (render workload)
        if vfxCount and vfxCount >= DCFG.vfxCountThreshold then
            table.insert(reasons, {type="map_render", score = math.clamp((vfxCount - DCFG.vfxCountThreshold)/200, 0.25, 1.0), msg = ("Heavy VFX/meshes: %d objects"):format(vfxCount)})
        end

        -- 4 per-frame script spikes (too much per-frame work)
        if spikeRatio > DCFG.perFrameSpikeRatio then
            table.insert(reasons, {type="script_spike", score = math.clamp((spikeRatio - DCFG.perFrameSpikeRatio)*5, 0.2, 1.0), msg = ("Frame spikes ratio: %.2f"):format(spikeRatio)})
        end

        -- 5 FPS low but none of above => maybe server-side physics or replication
        if avgFps < 22 and #reasons == 0 then
            table.insert(reasons, {type="server_physics", score = 0.7, msg = ("Low FPS: %.1f (possible server physics/replication)"):format(avgFps)})
        end

        -- sort by score desc
        table.sort(reasons, function(a,b) return a.score > b.score end)
        return {
            avgFps = avgFps,
            ping = ping,
            mem = mem,
            vfxCount = vfxCount,
            spikeRatio = spikeRatio,
            reasons = reasons
        }
    end

    -- Auto-apply recommended fix (safe, client-only)
    local function applyRecommendation(diagnosis)
        if not diagnosis or not diagnosis.reasons or #diagnosis.reasons == 0 then return end
        local top = diagnosis.reasons[1]
        if top.type == "network" then
            -- can't fix network from client: recommend actions
            -- we will reduce render & enable thermal to lessen perceived lag
            if _G.AntiLag and _G.AntiLag.enable then safe(function() _G.AntiLag.enable() end) end
            if _G.AntiLag and _G.AntiLag.enableThermal then safe(function() _G.AntiLag.enableThermal() end) end
            return "Network issue detected — enabling conservative visual reductions and thermal mode. Recommendation: switch to a lower-latency network or server."
        elseif top.type == "memory" then
            -- try force cleanup and disable smoothing, untrack clones
            pcall(function() collectgarbage("collect") end)
            if _G.AntiLag and _G.AntiLag.disableThermal then safe(function() _G.AntiLag.disableThermal() end) end
            if _G.AntiLag and _G.AntiLag.throttle then safe(function() _G.AntiLag.throttle(true) end) end
            return "Memory pressure detected — forcing GC and enabling aggressive VFX throttle."
        elseif top.type == "map_render" then
            -- throttle VFX aggressively
            if _G.AntiLag and _G.AntiLag.throttle then safe(function() _G.AntiLag.throttle(true) end) end
            if _G.AntiLag and _G.AntiLag.enableThermal then safe(function() _G.AntiLag.enableThermal() end) end
            return "Map-heavy rendering detected — throttling VFX and reducing per-frame work."
        elseif top.type == "script_spike" then
            -- reduce per-frame work: lower maxPerFrameWork & disable smoothing
            if _G.AntiLag then
                safe(function()
                    CONFIG.maxPerFrameWork = 2
                    CONFIG.enableSmoothing = false
                end)
            end
            return "Per-frame script spikes detected — lowering per-frame work and disabling smoothing. Recommend closing other client scripts."
        elseif top.type == "server_physics" then
            -- conservative: reduce visuals but prompt user to try different server
            if _G.AntiLag and _G.AntiLag.enableThermal then safe(function() _G.AntiLag.enableThermal() end) end
            return "Possible server-side physics/replication lag — client can't fully fix. Try joining a different server or checking server status."
        end
        return "No action performed"
    end

    -- GUI: small diagnostics panel (creates one if no PlayerGui)
    local diagGui
    local function buildGui()
        if diagGui and diagGui.Parent then return diagGui end
        local screen = Instance.new("ScreenGui")
        screen.Name = "AntiLagDiagnoser"
        screen.ResetOnSpawn = false
        local frame = Instance.new("Frame", screen)
        frame.Size = UDim2.new(0,260,0,120)
        frame.Position = UDim2.new(0.02,0,0.06,0)
        frame.BackgroundTransparency = 0.25
        frame.BackgroundColor3 = Color3.fromRGB(10,10,10)
        frame.BorderSizePixel = 0

        local title = Instance.new("TextLabel", frame)
        title.Size = UDim2.new(1,0,0,28)
        title.Position = UDim2.new(0,0,0,0)
        title.Text = "Diagnoser"
        title.TextScaled = true
        title.BackgroundTransparency = 1
        title.TextColor3 = Color3.new(1,1,1)

        local info = Instance.new("TextLabel", frame)
        info.Name = "Info"
        info.Size = UDim2.new(1,-10,0,56)
        info.Position = UDim2.new(0,5,0,30)
        info.TextWrapped = true
        info.TextXAlignment = Enum.TextXAlignment.Left
        info.TextYAlignment = Enum.TextYAlignment.Top
        info.Text = "Initializing..."
        info.BackgroundTransparency = 1
        info.TextColor3 = Color3.fromRGB(220,220,220)
        info.TextScaled = false
        info.Font = Enum.Font.SourceSans

        local btn = Instance.new("TextButton", frame)
        btn.Size = UDim2.new(0,110,0,26)
        btn.Position = UDim2.new(0.52,0,0.72,0)
        btn.Text = "Apply Fix"
        btn.TextScaled = true
        btn.BackgroundColor3 = Color3.fromRGB(30,30,30)
        btn.TextColor3 = Color3.new(1,1,1)
        btn.MouseButton1Click:Connect(function()
            local diag = Diagnoser.lastResult
            if diag then
                local msg = applyRecommendation(diag)
                if info then info.Text = (msg or "Applied") end
            end
        end)

        local close = Instance.new("TextButton", frame)
        close.Size = UDim2.new(0,110,0,26)
        close.Position = UDim2.new(0.02,0,0.72,0)
        close.Text = "Hide"
        close.TextScaled = true
        close.BackgroundColor3 = Color3.fromRGB(30,30,30)
        close.TextColor3 = Color3.new(1,1,1)
        close.MouseButton1Click:Connect(function()
            screen.Enabled = not screen.Enabled
        end)

        screen.Parent = LocalPlayer:WaitForChild("PlayerGui")
        diagGui = screen
        return screen
    end

    -- main loop: periodic diagnosis
    spawn(function()
        Diagnoser.running = true
        buildGui()
        while Diagnoser.running do
            local res = diagnoseOnce()
            Diagnoser.lastResult = res
            -- format summary string
            local lines = {}
            table.insert(lines, ("FPS: %.1f"):format(res.avgFps))
            if res.ping then table.insert(lines, ("Ping: %.0f ms"):format(res.ping)) end
            if res.mem then table.insert(lines, ("Mem: %.1f MB"):format(res.mem)) end
            table.insert(lines, ("VFX count sample: %d"):format(res.vfxCount))
            table.insert(lines, ("Frame spike ratio: %.2f"):format(res.spikeRatio))
            if res.reasons and #res.reasons>0 then
                table.insert(lines, "Top causes:")
                for i=1, math.min(3,#res.reasons) do
                    local r = res.reasons[i]
                    table.insert(lines, (" - %s (%.2f): %s"):format(r.type, r.score, r.msg))
                end
            else
                table.insert(lines, "No dominant cause detected")
            end

            -- update GUI
            pcall(function()
                if diagGui and diagGui.Parent then
                    local info = diagGui:FindFirstChildWhichIsA("Frame") and diagGui:FindFirstChildWhichIsA("Frame"):FindFirstChild("Info")
                    if info then info.Text = table.concat(lines,"\n") end
                end
            end)

            -- auto-suggestion: if network is top and ping is very high, show message (do not auto-kick)
            if res.reasons and #res.reasons>0 then
                local top = res.reasons[1]
                -- auto-apply for memory/map_render/script spikes (safe)
                if top.type == "memory" or top.type == "map_render" or top.type == "script_spike" then
                    applyRecommendation(res)
                end
            end

            -- reset spike count trackers (decay)
            frameSpikeCount = 0

            wait(DCFG.sampleInterval)
        end
    end)

    -- expose API
    _G.Diagnoser = {
        getLast = function() return Diagnoser.lastResult end,
        showGui = function() if diagGui and diagGui.Parent then diagGui.Enabled = true else buildGui() end end,
        hideGui = function() if diagGui and diagGui.Parent then diagGui.Enabled = false end end,
        stop = function() Diagnoser.running = false end,
        runOnce = function() return diagnoseOnce() end,
        applyTop = function() if Diagnoser.lastResult then return applyRecommendation(Diagnoser.lastResult) end end
    }

    print("[Diagnoser] Loaded: automatic diagnostic + recommendations active.")
end
