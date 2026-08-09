--========================================================--
--        POTATO LOW LAG AI OPTIMIZER v5
--        LocalScript
--        StarterPlayer > StarterPlayerScripts
--        (v5: smarter AI + AI พูดคุยโต้ตอบกับผู้เล่นได้)
--========================================================--

local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

--========================================================--
-- SETTINGS
--========================================================--

local Enabled = false
local AIEnabled = false
local ShadowEnabled = false

local QualityMode = "ต่ำ"

local QualityOrder = {
	"กาก", "ต่ำ", "กลาง", "ปกติ", "สูง", "สูงมาก", "RTX"
}

local SmallPartSize = 0.35
local SmallModelSize = 0.45

local FPSHistory = {}
local LastAIUpdate = 0
local AIInterval = 5

local gui
local main
local guiCreated = false

-- ให้โค้ดส่วนอื่น (RunAI / คำสั่งแชท) เรียก refresh หน้า UI ได้
local RefreshUIFunc = nil

--========================================================--
-- REAL CLIENT FPS (แม่นกว่า Stats.Heartbeat)
--========================================================--

local RenderFPS = 60
local _frameCount = 0
local _frameTimer = 0

RunService.RenderStepped:Connect(function(dt)

	_frameCount += 1
	_frameTimer += dt

	if _frameTimer >= 1 then
		RenderFPS = _frameCount / _frameTimer
		_frameCount = 0
		_frameTimer = 0
	end
end)

local function GetFPS()

	if RenderFPS and RenderFPS > 0 then
		return math.floor(RenderFPS + 0.5)
	end

	local ok, value = pcall(function()
		return Stats.Workspace.Heartbeat:GetValue()
	end)

	if ok and type(value) == "number" and value > 0 then
		return math.floor(value + 0.5)
	end

	return 60
end

--========================================================--
-- RESTORE SYSTEM
--========================================================--

local RestoreData = {}

local LightingOriginal = nil
local RenderingOriginalQuality = nil
local OriginalsStored = false

local function GetRecord(inst)

	local rec = RestoreData[inst]

	if not rec then
		rec = { props = {} }
		RestoreData[inst] = rec
	end

	return rec
end

local function RecordProp(inst, propName, value)

	local rec = GetRecord(inst)

	if rec.props[propName] == nil then
		rec.props[propName] = value
	end
end

local function RecordParent(inst)

	local rec = GetRecord(inst)

	if rec.parent == nil then
		rec.parent = inst.Parent
	end
end

--========================================================--
-- QUALITY PRESETS
--========================================================--

local QualityPresets = {

	["กาก"] = {
		level = Enum.QualityLevel.Level01,
		shadow = false, diffuse = 0, specular = 0,
		brightness = 1, effects = false
	},

	["ต่ำ"] = {
		level = Enum.QualityLevel.Level02,
		shadow = false, diffuse = 0, specular = 0,
		brightness = 1, effects = false
	},

	["กลาง"] = {
		level = Enum.QualityLevel.Level04,
		shadow = false, diffuse = 0.15, specular = 0.15,
		brightness = 1.2, effects = false
	},

	["ปกติ"] = {
		level = Enum.QualityLevel.Level06,
		shadow = true, diffuse = 0.35, specular = 0.35,
		brightness = 1.5, effects = true
	},

	["สูง"] = {
		level = Enum.QualityLevel.Level08,
		shadow = true, diffuse = 0.6, specular = 0.6,
		brightness = 1.7, effects = true
	},

	["สูงมาก"] = {
		level = Enum.QualityLevel.Level10,
		shadow = true, diffuse = 0.8, specular = 0.8,
		brightness = 2, effects = true
	},

	["RTX"] = {
		level = Enum.QualityLevel.Level10,
		shadow = true, diffuse = 1, specular = 1,
		brightness = 2, effects = true
	}
}

--========================================================--
-- DEVICE CHECK
--========================================================--

local function GetDeviceInfo()

	return {
		mobile = UserInputService.TouchEnabled,
		desktop = UserInputService.KeyboardEnabled and UserInputService.MouseEnabled,
	}
end

--========================================================--
-- SMALL OBJECT / SAFE CHECK
--========================================================--

local function IsSmallObject(inst)

	if inst:IsA("BasePart") then

		local size = inst.Size
		return math.max(size.X, size.Y, size.Z) <= SmallPartSize
	end

	if inst:IsA("Model") then

		local success, _, size = pcall(function()
			return inst:GetBoundingBox()
		end)

		if success and size then
			return math.max(size.X, size.Y, size.Z) <= SmallModelSize
		end
	end

	return false
end

local function IsSafeToRemove(inst)

	local name = string.lower(inst.Name)

	local protectedNames = {
		"spawn", "spawnlocation", "door", "button", "lever",
		"checkpoint", "teleport", "objective", "shop", "quest",
		"npc", "player", "character", "weapon", "tool", "vehicle"
	}

	for _, word in ipairs(protectedNames) do
		if name:find(word) then
			return false
		end
	end

	if inst:IsA("Humanoid") or inst:IsA("HumanoidRootPart") then
		return false
	end

	return true
end

--========================================================--
-- POTATO MODE (reversible)
--========================================================--

local function Potatoify(inst)

	if not Enabled then
		return
	end

	if inst:IsA("Texture") or inst:IsA("Decal") then

		pcall(function()
			RecordProp(inst, "Transparency", inst.Transparency)
			inst.Transparency = 1
		end)

		return
	end

	if inst:IsA("SurfaceAppearance") then

		pcall(function()
			RecordParent(inst)
			inst.Parent = nil
		end)

		return
	end

	if inst:IsA("MeshPart") then

		pcall(function()
			RecordProp(inst, "TextureID", inst.TextureID)
			RecordProp(inst, "Material", inst.Material)
			RecordProp(inst, "Reflectance", inst.Reflectance)
			RecordProp(inst, "CastShadow", inst.CastShadow)

			inst.TextureID = ""
			inst.Material = Enum.Material.Plastic
			inst.Reflectance = 0
			inst.CastShadow = false
		end)
	end

	if inst:IsA("SpecialMesh") then

		pcall(function()
			RecordProp(inst, "TextureId", inst.TextureId)
			inst.TextureId = ""
		end)
	end

	if inst:IsA("BasePart") then

		pcall(function()
			RecordProp(inst, "Material", inst.Material)
			RecordProp(inst, "Reflectance", inst.Reflectance)

			inst.Material = Enum.Material.Plastic
			inst.Reflectance = 0

			if not ShadowEnabled then
				RecordProp(inst, "CastShadow", inst.CastShadow)
				inst.CastShadow = false
			end
		end)
	end

	if inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam")
		or inst:IsA("Smoke") or inst:IsA("Fire") or inst:IsA("Sparkles") then

		pcall(function()
			RecordProp(inst, "Enabled", inst.Enabled)
			inst.Enabled = false
		end)

		return
	end

	if inst:IsA("PostEffect") then

		pcall(function()
			RecordProp(inst, "Enabled", inst.Enabled)
			inst.Enabled = false
		end)

		return
	end

	if (inst:IsA("Model") or inst:IsA("BasePart"))
		and IsSmallObject(inst)
		and IsSafeToRemove(inst) then

		pcall(function()
			RecordParent(inst)
			inst.Parent = nil
		end)
	end
end

--========================================================--
-- RESTORE WORLD
--========================================================--

local function RestoreWorld()

	for inst, rec in pairs(RestoreData) do

		pcall(function()

			for propName, value in pairs(rec.props) do
				inst[propName] = value
			end

			if rec.parent ~= nil then
				inst.Parent = rec.parent
			end
		end)
	end

	RestoreData = {}

	if LightingOriginal then

		pcall(function()
			Lighting.GlobalShadows = LightingOriginal.GlobalShadows
			Lighting.EnvironmentDiffuseScale = LightingOriginal.EnvironmentDiffuseScale
			Lighting.EnvironmentSpecularScale = LightingOriginal.EnvironmentSpecularScale
			Lighting.Brightness = LightingOriginal.Brightness
		end)
	end

	if RenderingOriginalQuality then

		pcall(function()
			settings().Rendering.QualityLevel = RenderingOriginalQuality
		end)
	end

	OriginalsStored = false
end

--========================================================--
-- SHADOW
--========================================================--

local function ApplyShadow()

	for _, obj in ipairs(Workspace:GetDescendants()) do

		if obj:IsA("BasePart") then

			pcall(function()

				if Enabled then
					RecordProp(obj, "CastShadow", obj.CastShadow)
				end

				obj.CastShadow = ShadowEnabled
			end)
		end
	end

	pcall(function()
		Lighting.GlobalShadows = ShadowEnabled
	end)
end

--========================================================--
-- QUALITY
--========================================================--

local function ApplyQuality()

	local preset = QualityPresets[QualityMode]

	if not preset then
		return
	end

	if not OriginalsStored then

		pcall(function()
			LightingOriginal = {
				GlobalShadows = Lighting.GlobalShadows,
				EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
				EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
				Brightness = Lighting.Brightness
			}
			RenderingOriginalQuality = settings().Rendering.QualityLevel
		end)

		OriginalsStored = true
	end

	pcall(function()
		settings().Rendering.QualityLevel = preset.level
	end)

	pcall(function()
		Lighting.GlobalShadows = ShadowEnabled
		Lighting.EnvironmentDiffuseScale = preset.diffuse
		Lighting.EnvironmentSpecularScale = preset.specular
		Lighting.Brightness = preset.brightness
	end)

	for _, obj in ipairs(Lighting:GetDescendants()) do

		if obj:IsA("PostEffect") then

			pcall(function()
				RecordProp(obj, "Enabled", obj.Enabled)
				obj.Enabled = preset.effects
			end)
		end
	end

	ApplyShadow()
end

local function AdjustQuality(step)

	local idx = table.find(QualityOrder, QualityMode) or 2
	idx = math.clamp(idx + step, 1, #QualityOrder)

	local newQ = QualityOrder[idx]

	if newQ == QualityMode then
		return false
	end

	QualityMode = newQ
	AIEnabled = false

	if Enabled then
		ApplyQuality()
	end

	return true
end

--========================================================--
-- FULL OPTIMIZE
--========================================================--

local function OptimizeWorld()

	if not Enabled then
		return
	end

	ApplyQuality()

	for _, obj in ipairs(Workspace:GetDescendants()) do
		Potatoify(obj)
	end

	for _, obj in ipairs(Lighting:GetDescendants()) do
		Potatoify(obj)
	end
end

--========================================================--
-- AI: CALIBRATION (วัดสเปกเครื่องจริงของผู้เล่นแต่ละคน)
--========================================================--

local Calibrating = false
local CalibrationStart = 0
local CalibrationSamples = {}
local DeviceCeiling = nil
local CalibrationDuration = 3

-- ประกาศ AddAIMessage ล่วงหน้า (ตัวจริงถูกสร้างตอน CreateUI)
local AddAIMessage = function(_) end

local function StartCalibration()

	Calibrating = true
	CalibrationStart = os.clock()
	CalibrationSamples = {}

	AddAIMessage("🔍 กำลังวัดสเปกเครื่อง ~3 วิ รอแป๊บนะ...")
end

local function UpdateCalibration(fps)

	table.insert(CalibrationSamples, fps)

	if os.clock() - CalibrationStart >= CalibrationDuration then

		local total = 0

		for _, v in ipairs(CalibrationSamples) do
			total += v
		end

		DeviceCeiling = total / math.max(1, #CalibrationSamples)
		Calibrating = false

		AddAIMessage(
			"✅ วัดเสร็จแล้ว! เครื่องนี้วิ่งได้ประมาณ "
			.. math.floor(DeviceCeiling)
			.. " FPS เดี๋ยว AI จะปรับกราฟิกให้เหมาะกับเครื่องนี้เลย"
		)
	end
end

--========================================================--
-- AI: เลือกคุณภาพ (ปรับตามสเปกเครื่องจริง ถ้ายังไม่ calibrate ใช้ threshold สำรอง)
--========================================================--

local function AIChooseQuality(fps)

	local device = GetDeviceInfo()

	if DeviceCeiling and DeviceCeiling > 5 then

		local ratio = fps / DeviceCeiling

		if ratio < 0.45 then
			return "กาก"
		elseif ratio < 0.65 then
			return "ต่ำ"
		elseif ratio < 0.8 then
			return "กลาง"
		elseif ratio < 0.92 then
			return "ปกติ"
		elseif ratio < 1.05 then
			return "สูง"
		else

			if device.mobile then
				return "สูง"
			end

			if DeviceCeiling > 90 then
				return "RTX"
			end

			return "สูงมาก"
		end
	end

	-- fallback: ยังไม่ calibrate เสร็จ ใช้ threshold ตายตัว
	if device.mobile then

		if fps < 25 then return "กาก"
		elseif fps < 35 then return "ต่ำ"
		elseif fps < 48 then return "กลาง"
		elseif fps < 58 then return "ปกติ"
		else return "สูง" end
	end

	if device.desktop then

		if fps < 25 then return "กาก"
		elseif fps < 35 then return "ต่ำ"
		elseif fps < 50 then return "กลาง"
		elseif fps < 60 then return "ปกติ"
		elseif fps < 90 then return "สูง"
		elseif fps < 120 then return "สูงมาก"
		else return "RTX" end
	end

	return "กลาง"
end

--========================================================--
-- AI: RUN (มี hysteresis กันสลับถี่ + emergency drop)
--========================================================--

local PendingQuality = nil
local PendingCount = 0
local LastSwitchTime = 0
local SwitchCooldown = 8       -- วิ ระหว่างการสลับคุณภาพปกติ
local RequiredConfirmations = 2 -- ต้องเจอค่าเดิมกี่ครั้งก่อนสลับจริง
local EmergencyFPS = 15        -- ต่ำกว่านี้ = ลดทันทีไม่รอ cooldown

local function RunAI()

	if not AIEnabled or not Enabled then
		return
	end

	local fps = GetFPS()

	table.insert(FPSHistory, fps)

	if #FPSHistory > 10 then
		table.remove(FPSHistory, 1)
	end

	local total = 0

	for _, value in ipairs(FPSHistory) do
		total += value
	end

	local average = total / #FPSHistory

	if average < 40 then
		ShadowEnabled = false
	elseif average >= 70 then
		ShadowEnabled = true
	end

	local newQuality = AIChooseQuality(average)
	local isEmergency = average < EmergencyFPS and QualityMode ~= "กาก"

	if isEmergency then

		QualityMode = "กาก"
		ApplyQuality()

		LastSwitchTime = os.clock()
		PendingQuality = nil
		PendingCount = 0

		AddAIMessage(
			"⚠️ FPS ตกหนักมาก ("
			.. math.floor(average)
			.. ") ลดกราฟิกลงสุดให้ทันทีเพื่อกันเกมกระตุก!"
		)

	elseif newQuality == QualityMode then

		PendingQuality = nil
		PendingCount = 0

	else

		if newQuality == PendingQuality then
			PendingCount += 1
		else
			PendingQuality = newQuality
			PendingCount = 1
		end

		local cooldownOk = (os.clock() - LastSwitchTime) >= SwitchCooldown

		if PendingCount >= RequiredConfirmations and cooldownOk then

			local improving = table.find(QualityOrder, newQuality)
				> table.find(QualityOrder, QualityMode)

			QualityMode = newQuality
			ApplyQuality()

			LastSwitchTime = os.clock()
			PendingQuality = nil
			PendingCount = 0

			if improving then
				AddAIMessage(
					"📈 FPS เฉลี่ย " .. math.floor(average)
					.. " เสถียรดี เพิ่มความชัดเป็น \"" .. QualityMode .. "\" ให้แล้ว"
				)
			else
				AddAIMessage(
					"📉 FPS เฉลี่ย " .. math.floor(average)
					.. " เริ่มต่ำ ลดความชัดเป็น \"" .. QualityMode .. "\" ให้นะ"
				)
			end
		end
	end

	if RefreshUIFunc then
		RefreshUIFunc()
	end

	if gui and gui.Parent then

		local status = gui:FindFirstChild("AIStatus", true)

		if status then
			status.Text = "AI: AUTO | FPS: " .. math.floor(average) .. " | " .. QualityMode
		end
	end
end

--========================================================--
-- AI: รับคำสั่งจากผู้เล่น (ตอบโต้ได้)
--========================================================--

local function ParseUserCommand(rawText)

	local text = string.lower(rawText)

	if text == "" then
		return
	end

	if text:find("สถานะ") or text:find("status") then

		AddAIMessage(
			"📊 สถานะตอนนี้ — Potato: " .. (Enabled and "เปิด" or "ปิด")
			.. " | AI Auto: " .. (AIEnabled and "ทำงาน" or "หยุด")
			.. " | คุณภาพ: " .. QualityMode
			.. " | FPS: " .. GetFPS()
		)
		return
	end

	if text:find("เพิ่ม") or text:find("ชัดขึ้น") then

		if AdjustQuality(1) then
			AddAIMessage("👍 โอเค เพิ่มความชัดเป็น \"" .. QualityMode .. "\" ให้แล้วนะ")
		else
			AddAIMessage("อันนี้ชัดสุดแล้วนะ เพิ่มต่อไม่ได้แล้ว 😅")
		end

	elseif text:find("ลด") or text:find("กระตุก") or text:find("แลค") or text:find("ลาก") then

		if AdjustQuality(-1) then
			AddAIMessage("🔧 เข้าใจละ ลดความชัดลงเหลือ \"" .. QualityMode .. "\" ให้แล้ว")
		else
			AddAIMessage("อันนี้ต่ำสุดแล้วนะ ลดต่อไม่ได้แล้ว")
		end

	elseif text:find("เปิด ai") or text:find("auto") or text:find("อัตโนมัติ") then

		AIEnabled = true
		FPSHistory = {}
		StartCalibration()
		AddAIMessage("🤖 เปิด AI Auto แล้ว เดี๋ยวช่วยดู FPS แล้วปรับกราฟิกให้เองนะ")

	elseif text:find("หยุด ai") or text:find("ปิด ai") then

		AIEnabled = false
		AddAIMessage("🤖 หยุด AI Auto แล้ว ตอนนี้ปรับกราฟิกเองได้เลย")

	elseif text:find("เงา") or text:find("shadow") then

		ShadowEnabled = not ShadowEnabled
		ApplyShadow()
		AddAIMessage("💡 เงา: " .. (ShadowEnabled and "เปิด" or "ปิด") .. " แล้วนะ")

	elseif text:find("เปิด") and not text:find("ai") then

		Enabled = true
		OptimizeWorld()
		AddAIMessage("✅ เปิด Potato Mode แล้ว โลกจะเบาลง เกมลื่นขึ้นนะ")

	elseif (text:find("ปิด") and not text:find("ai") and not text:find("เงา")) then

		Enabled = false
		RestoreWorld()
		AddAIMessage("🔄 ปิดแล้ว คืนค่าทุกอย่างกลับเหมือนเดิมให้แล้ว")

	elseif text:find("สวัสดี") or text:find("หวัดดี") or text:find("hi") or text:find("hello") then

		AddAIMessage("👋 สวัสดี! พิมพ์ \"สถานะ\", \"เพิ่ม\", \"ลด\", \"เปิด ai\" หรือ \"เงา\" ได้เลยนะ")

	else

		AddAIMessage("🤔 ไม่เข้าใจคำสั่งนี้ ลองพิมพ์ \"สถานะ\" / \"เพิ่ม\" / \"ลด\" / \"เปิด ai\" / \"เงา\" ดูนะ")
	end

	if RefreshUIFunc then
		RefreshUIFunc()
	end
end

--========================================================--
-- NEW OBJECT
--========================================================--

Workspace.DescendantAdded:Connect(function(obj)

	task.wait()

	if Enabled then
		Potatoify(obj)
	end
end)

Lighting.DescendantAdded:Connect(function(obj)

	task.wait()

	if Enabled then
		Potatoify(obj)
	end
end)

--========================================================--
-- UI
--========================================================--

local function CreateButton(parent, text, position, size)

	local button = Instance.new("TextButton")

	button.Size = size
	button.Position = position
	button.BackgroundColor3 = Color3.fromRGB(55,55,55)
	button.Text = text
	button.TextColor3 = Color3.fromRGB(255,255,255)
	button.Font = Enum.Font.GothamBold
	button.TextSize = 14
	button.BorderSizePixel = 0
	button.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0,10)
	corner.Parent = button

	return button
end

local function CreateUI()

	if guiCreated then
		return
	end

	guiCreated = true

	gui = Instance.new("ScreenGui")
	gui.Name = "PotatoAIOptimizer"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = playerGui

	main = Instance.new("Frame")
	main.Size = UDim2.fromOffset(390, 630)
	main.Position = UDim2.new(0.5, -195, 0.5, -315)
	main.BackgroundColor3 = Color3.fromRGB(12,12,12)
	main.BorderSizePixel = 0
	main.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0,20)
	corner.Parent = main

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(70,70,70)
	stroke.Thickness = 1
	stroke.Parent = main

	-- TITLE
	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -60, 0, 42)
	title.Position = UDim2.fromOffset(18, 8)
	title.BackgroundTransparency = 1
	title.Text = "POTATO AI OPTIMIZER"
	title.TextColor3 = Color3.fromRGB(255,255,255)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 19
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = main

	-- CLOSE
	local close = CreateButton(main, "X", UDim2.new(1, -50, 0, 8), UDim2.fromOffset(38, 38))
	close.BackgroundColor3 = Color3.fromRGB(230,45,45)

	-- MAIN TOGGLE
	local toggle = CreateButton(main, "TURN ON", UDim2.new(0.5, -95, 0, 58), UDim2.fromOffset(190, 60))
	toggle.TextSize = 22

	-- SHADOW
	local shadowLabel = Instance.new("TextLabel")
	shadowLabel.Size = UDim2.fromOffset(130, 30)
	shadowLabel.Position = UDim2.fromOffset(18, 130)
	shadowLabel.BackgroundTransparency = 1
	shadowLabel.Text = "Shadow"
	shadowLabel.TextColor3 = Color3.fromRGB(220,220,220)
	shadowLabel.Font = Enum.Font.GothamBold
	shadowLabel.TextSize = 15
	shadowLabel.TextXAlignment = Enum.TextXAlignment.Left
	shadowLabel.Parent = main

	local shadowButton = CreateButton(main, "OFF", UDim2.fromOffset(150, 128), UDim2.fromOffset(90, 34))
	local aiButton = CreateButton(main, "AI AUTO: OFF", UDim2.fromOffset(250, 128), UDim2.fromOffset(120, 34))

	-- QUALITY LABEL
	local qualityLabel = Instance.new("TextLabel")
	qualityLabel.Size = UDim2.new(1, -36, 0, 25)
	qualityLabel.Position = UDim2.fromOffset(18, 170)
	qualityLabel.BackgroundTransparency = 1
	qualityLabel.Text = "ความคมชัด: ต่ำ"
	qualityLabel.TextColor3 = Color3.fromRGB(230,230,230)
	qualityLabel.Font = Enum.Font.GothamBold
	qualityLabel.TextSize = 15
	qualityLabel.TextXAlignment = Enum.TextXAlignment.Left
	qualityLabel.Parent = main

	-- QUALITY BUTTONS
	local buttons = {}
	local buttonWidth = 82
	local gap = 8

	for i, name in ipairs(QualityOrder) do

		local row = math.floor((i - 1) / 4)
		local col = (i - 1) % 4
		local x = 18 + col * (buttonWidth + gap)
		local y = 202 + row * 42

		local btn = CreateButton(main, name, UDim2.fromOffset(x, y), UDim2.fromOffset(buttonWidth, 34))
		buttons[name] = btn

		btn.MouseButton1Click:Connect(function()

			QualityMode = name
			AIEnabled = false

			if Enabled then
				ApplyQuality()
			end

			AddAIMessage("🎛️ ปรับคุณภาพเป็น \"" .. QualityMode .. "\" ด้วยตัวเองแล้วนะ")

			if RefreshUIFunc then
				RefreshUIFunc()
			end
		end)
	end

	-- AI STATUS
	local aiStatus = Instance.new("TextLabel")
	aiStatus.Name = "AIStatus"
	aiStatus.Size = UDim2.new(1, -36, 0, 20)
	aiStatus.Position = UDim2.fromOffset(18, 294)
	aiStatus.BackgroundTransparency = 1
	aiStatus.Text = "AI: OFF"
	aiStatus.TextColor3 = Color3.fromRGB(150,150,150)
	aiStatus.Font = Enum.Font.Gotham
	aiStatus.TextSize = 13
	aiStatus.TextXAlignment = Enum.TextXAlignment.Left
	aiStatus.Parent = main

	-- INFO
	local info = Instance.new("TextLabel")
	info.Size = UDim2.new(1, -36, 0, 20)
	info.Position = UDim2.fromOffset(18, 318)
	info.BackgroundTransparency = 1
	info.Text = "Status: OFF"
	info.TextColor3 = Color3.fromRGB(200,200,200)
	info.Font = Enum.Font.Gotham
	info.TextSize = 15
	info.TextXAlignment = Enum.TextXAlignment.Left
	info.Parent = main

	-- HINT
	local hint = Instance.new("TextLabel")
	hint.Size = UDim2.new(1, -36, 0, 18)
	hint.Position = UDim2.fromOffset(18, 342)
	hint.BackgroundTransparency = 1
	hint.Text = "RightShift = ซ่อน / แสดง UI"
	hint.TextColor3 = Color3.fromRGB(110,110,110)
	hint.Font = Enum.Font.Gotham
	hint.TextSize = 12
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.Parent = main

	--====================================================--
	-- AI CHAT PANEL
	--====================================================--

	local chatTitle = Instance.new("TextLabel")
	chatTitle.Size = UDim2.new(1, -36, 0, 18)
	chatTitle.Position = UDim2.fromOffset(18, 366)
	chatTitle.BackgroundTransparency = 1
	chatTitle.Text = "💬 คุยกับ AI"
	chatTitle.TextColor3 = Color3.fromRGB(150,190,255)
	chatTitle.Font = Enum.Font.GothamBold
	chatTitle.TextSize = 13
	chatTitle.TextXAlignment = Enum.TextXAlignment.Left
	chatTitle.Parent = main

	local aiChatScroll = Instance.new("ScrollingFrame")
	aiChatScroll.Size = UDim2.fromOffset(354, 150)
	aiChatScroll.Position = UDim2.fromOffset(18, 388)
	aiChatScroll.BackgroundColor3 = Color3.fromRGB(20,20,20)
	aiChatScroll.BorderSizePixel = 0
	aiChatScroll.ScrollBarThickness = 4
	aiChatScroll.CanvasSize = UDim2.new(0,0,0,0)
	aiChatScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	aiChatScroll.Parent = main

	local chatCorner = Instance.new("UICorner")
	chatCorner.CornerRadius = UDim.new(0,10)
	chatCorner.Parent = aiChatScroll

	local chatPadding = Instance.new("UIPadding")
	chatPadding.PaddingLeft = UDim.new(0,8)
	chatPadding.PaddingRight = UDim.new(0,8)
	chatPadding.PaddingTop = UDim.new(0,6)
	chatPadding.PaddingBottom = UDim.new(0,6)
	chatPadding.Parent = aiChatScroll

	local chatLayout = Instance.new("UIListLayout")
	chatLayout.SortOrder = Enum.SortOrder.LayoutOrder
	chatLayout.Padding = UDim.new(0,4)
	chatLayout.Parent = aiChatScroll

	local aiMessages = {}
	local MAX_MESSAGES = 40

	AddAIMessage = function(text)

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, 0, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.BackgroundTransparency = 1
		label.TextColor3 = Color3.fromRGB(200,225,255)
		label.Font = Enum.Font.Gotham
		label.TextSize = 13
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Text = text
		label.LayoutOrder = #aiMessages + 1
		label.Parent = aiChatScroll

		table.insert(aiMessages, label)

		if #aiMessages > MAX_MESSAGES then
			local old = table.remove(aiMessages, 1)
			if old then
				old:Destroy()
			end
		end

		task.defer(function()
			aiChatScroll.CanvasPosition =
				Vector2.new(0, math.max(0, chatLayout.AbsoluteContentSize.Y))
		end)
	end

	-- TEXT INPUT
	local userInput = Instance.new("TextBox")
	userInput.Size = UDim2.fromOffset(276, 34)
	userInput.Position = UDim2.fromOffset(18, 546)
	userInput.BackgroundColor3 = Color3.fromRGB(30,30,30)
	userInput.TextColor3 = Color3.fromRGB(255,255,255)
	userInput.PlaceholderText = "พิมพ์คุยกับ AI... (เช่น \"ลด\", \"สถานะ\")"
	userInput.PlaceholderColor3 = Color3.fromRGB(120,120,120)
	userInput.Font = Enum.Font.Gotham
	userInput.TextSize = 13
	userInput.ClearTextOnFocus = false
	userInput.Text = ""
	userInput.BorderSizePixel = 0
	userInput.Parent = main

	local inputCorner = Instance.new("UICorner")
	inputCorner.CornerRadius = UDim.new(0,10)
	inputCorner.Parent = userInput

	local inputPad = Instance.new("UIPadding")
	inputPad.PaddingLeft = UDim.new(0,10)
	inputPad.Parent = userInput

	local sendButton = CreateButton(main, "ส่ง", UDim2.fromOffset(300, 546), UDim2.fromOffset(72, 34))
	sendButton.BackgroundColor3 = Color3.fromRGB(80,60,200)

	local function SendMessage()

		local txt = userInput.Text

		if txt and txt ~= "" then

			AddAIMessage("🗣️ คุณ: " .. txt)
			userInput.Text = ""

			ParseUserCommand(txt)
		end
	end

	sendButton.MouseButton1Click:Connect(SendMessage)

	userInput.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			SendMessage()
		end
	end)

	--====================================================--
	-- FUNCTIONS
	--====================================================--

	local function Refresh()

		if Enabled then

			toggle.Text = "TURN OFF"
			toggle.BackgroundColor3 = Color3.fromRGB(30,170,90)
			info.Text = "Status: ON"

			OptimizeWorld()

		else

			toggle.Text = "TURN ON"
			toggle.BackgroundColor3 = Color3.fromRGB(120,40,220)
			info.Text = "Status: OFF"

			RestoreWorld()
		end

		shadowButton.Text = ShadowEnabled and "ON" or "OFF"
		shadowButton.BackgroundColor3 =
			ShadowEnabled and Color3.fromRGB(30,170,90) or Color3.fromRGB(55,55,55)

		aiButton.Text = AIEnabled and "AI AUTO: ON" or "AI AUTO: OFF"
		aiButton.BackgroundColor3 =
			AIEnabled and Color3.fromRGB(30,170,90) or Color3.fromRGB(55,55,55)

		qualityLabel.Text = "ความคมชัด: " .. QualityMode

		for n, b in pairs(buttons) do

			if n == QualityMode then
				b.BackgroundColor3 = Color3.fromRGB(120,40,220)
			else
				b.BackgroundColor3 = Color3.fromRGB(55,55,55)
			end
		end
	end

	RefreshUIFunc = Refresh

	-- Toggle
	toggle.MouseButton1Click:Connect(function()

		Enabled = not Enabled

		if Enabled then
			AddAIMessage("✅ เปิด Potato Mode แล้ว โลกจะเบาลง เกมลื่นขึ้นนะ")
		else
			AddAIMessage("🔄 ปิดแล้ว คืนค่าทุกอย่างกลับเหมือนเดิมให้แล้ว")
		end

		Refresh()
	end)

	-- Shadow
	shadowButton.MouseButton1Click:Connect(function()

		ShadowEnabled = not ShadowEnabled
		ApplyShadow()

		AddAIMessage("💡 เงา: " .. (ShadowEnabled and "เปิด" or "ปิด") .. " แล้วนะ")

		Refresh()
	end)

	-- AI
	aiButton.MouseButton1Click:Connect(function()

		AIEnabled = not AIEnabled

		if AIEnabled then

			FPSHistory = {}
			StartCalibration()
			AddAIMessage("🤖 เปิด AI Auto แล้ว เดี๋ยวช่วยดู FPS แล้วปรับกราฟิกให้เองนะ")
			RunAI()

		else

			AddAIMessage("🤖 หยุด AI Auto แล้ว ตอนนี้ปรับกราฟิกเองได้เลย")
		end

		Refresh()
	end)

	-- Close
	close.MouseButton1Click:Connect(function()

		gui:Destroy()
		guiCreated = false
	end)

	--====================================================--
	-- DRAG
	--====================================================--

	local dragging = false
	local dragStart
	local startPosition

	main.Active = true

	main.InputBegan:Connect(function(input)

		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then

			dragging = true
			dragStart = input.Position
			startPosition = main.Position
		end
	end)

	main.InputEnded:Connect(function(input)

		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then

			dragging = false
		end
	end)

	UserInputService.InputChanged:Connect(function(input)

		if dragging and
			(input.UserInputType == Enum.UserInputType.MouseMovement
				or input.UserInputType == Enum.UserInputType.Touch) then

			local delta = input.Position - dragStart

			main.Position = UDim2.new(
				startPosition.X.Scale, startPosition.X.Offset + delta.X,
				startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
			)
		end
	end)

	-- RightShift
	UserInputService.InputBegan:Connect(function(input, processed)

		if processed then
			return
		end

		if input.KeyCode == Enum.KeyCode.RightShift then
			main.Visible = not main.Visible
		end
	end)

	Refresh()
	AddAIMessage("👋 สวัสดี! พิมพ์คุยได้เลย เช่น \"สถานะ\", \"เพิ่ม\", \"ลด\", \"เปิด ai\"")
end

--========================================================--
-- MAIN LOOP (calibration sampling + AI interval)
--========================================================--

RunService.Heartbeat:Connect(function()

	if not AIEnabled or not Enabled then
		return
	end

	if Calibrating then
		UpdateCalibration(GetFPS())
		return
	end

	if os.clock() - LastAIUpdate >= AIInterval then
		LastAIUpdate = os.clock()
		RunAI()
	end
end)

--========================================================--
-- START
--========================================================--

CreateUI()
