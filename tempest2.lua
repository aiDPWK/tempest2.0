--!strict
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")

local player = Players.LocalPlayer

type TargetEntry = {
	model: Model,
	hrp: BasePart,
	hum: Humanoid,
	dist: number,
}

type ScanResult = {
	timestamp: number,
	hasAnyEnemy: boolean,
	hasBoss: boolean,
	bossCount: number,
	mobCount: number,
	target: TargetEntry?,
}

-- ==========================================
-- 1. CONFIGURATION & UI STATE — BEYOND NEN RAID
-- ==========================================
local Config = {
	ToggleGuiKey = Enum.KeyCode.RightShift,
	BuildMode = "Nen",           -- "Nen" or "Physical"
	HoverHeight = 8.5,
	HoverOffset = 0,
	AttackCooldown = 0.22,
	SkillKeys = { Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C, Enum.KeyCode.V },
	SkillCooldown = 1.2,
	ParryKey = Enum.KeyCode.F,
	ParryRange = 18,
	RestartCooldown = 5.0,
	DebugLog = true,

	-- Otimização (intervalos de cache em segundos)
	MainLoopInterval = 0.08,
	EnemyScanInterval = 0.35,
	ParryScanInterval = 0.14,
	CardScanInterval = 0.60,
	RestartScanInterval = 0.80,

	-- Pastas/containers de inimigos
	EnemyContainer = (workspace:FindFirstChild("Enemies") or workspace:FindFirstChild("Mobs") or workspace) :: Instance,
	IgnoredFolders = { "NPCs", "NPC", "Shop", "Shops", "Vendors", "Lobby", "Allies", "Friendly", "Effects", "Debris" },

	BossNamePatterns = { "boss", "raid", "lord", "commander", "king", "emperor" },
	NpcNamePatterns = {
		"npc", "shop", "merchant", "vendor", "quest", "giver", "guide",
		"trainer", "sensei", "guard", "villager", "citizen", "bank", "lobby",
		"ally", "companion", "summon"
	},
	EnemyAttackAttrOrValue = "Attacking",

	-- Tudo inicia DESLIGADO para ativação manual
	Toggles = {
		MasterActive = false,
		AutoParry = false,
		AutoRaid = false,
		HoverAttack = false,
		AutoSkills = false,
		AutoCards = false,
		AutoRestart = false,
		PrioritizeBoss = true,
	},

	-- Pesos de cartas para longevidade na raid
	LongevityWeights = {
		{ word = "lifesteal", weight = 65 },
		{ word = "second wind", weight = 60 },
		{ word = "comeback spirit", weight = 58 },
		{ word = "relentless spirit", weight = 52 },
		{ word = "heal", weight = 35 },
		{ word = "hp regen", weight = 25 },
		{ word = "health", weight = 22 },
		{ word = "defense", weight = 28 },
		{ word = "shield", weight = 26 },
		{ word = "technique master", weight = 55 },
		{ word = "parry god", weight = 50 },
		{ word = "aura reversal", weight = 46 },
		{ word = "defensive instinct", weight = 42 },
		{ word = "counter pressure", weight = 36 },
		{ word = "stamina", weight = 24 },
		{ word = "posture", weight = 24 },
		{ word = "nen", weight = 22 },
		{ word = "aura", weight = 20 },
		{ word = "boss hunter", weight = 45 },
		{ word = "boss", weight = 35 },
		{ word = "pve", weight = 30 },
		{ word = "nen master", weight = 42 },
		{ word = "martial master", weight = 40 },
		{ word = "damage", weight = 34 },
		{ word = "dmg", weight = 34 },
		{ word = "crit", weight = 32 },
		{ word = "speed", weight = 20 },
	},

	PenaltyKeywords = {
		"disable", "disables", "no nen", "without nen", "reduce", "reduced",
		"less ", "lower", "minus", "take more", "incoming damage",
	},

	RestartButtonKeywords = {
		"retry", "restart", "play again", "rejoin", "enter raid", "start raid", "again",
	},

	LossScreenKeywords = {
		"defeat", "game over", "you died", "raid failed", "failed",
	},
}

-- ==========================================
-- 2. RETRO PURPLE HUB UI (ESTILO IMAGEM)
-- ==========================================
local statusLabelRef: TextLabel? = nil
local modeLabelRef: TextLabel? = nil
local timeLabelRef: TextLabel? = nil
local startClock = os.clock()

local scriptActive = true
local uiConnections: { RBXScriptConnection } = {}
local screenGuiRef: ScreenGui? = nil

local function unloadScript()
	if not scriptActive then
		return
	end
	scriptActive = false

	Config.Toggles.MasterActive = false
	Config.Toggles.AutoParry = false
	Config.Toggles.AutoRaid = false
	Config.Toggles.HoverAttack = false
	Config.Toggles.AutoSkills = false
	Config.Toggles.AutoCards = false
	Config.Toggles.AutoRestart = false

	for _, conn in ipairs(uiConnections) do
		if conn.Connected then
			conn:Disconnect()
		end
	end
	table.clear(uiConnections)

	if screenGuiRef and screenGuiRef.Parent then
		screenGuiRef:Destroy()
	end
	screenGuiRef = nil
end

local THEME = {
	Bg = Color3.fromRGB(10, 4, 16),
	Panel = Color3.fromRGB(16, 5, 26),
	Header = Color3.fromRGB(24, 7, 38),
	Border = Color3.fromRGB(122, 18, 178),
	BorderDim = Color3.fromRGB(76, 12, 114),
	Accent = Color3.fromRGB(178, 52, 245),
	Text = Color3.fromRGB(214, 166, 255),
	TextDim = Color3.fromRGB(154, 108, 198),
	On = Color3.fromRGB(72, 235, 122),
	Off = Color3.fromRGB(238, 68, 96),
	CheckBg = Color3.fromRGB(34, 10, 52),
}

local function formatElapsed(sec: number): string
	local total = math.max(0, math.floor(sec))
	local h = math.floor(total / 3600)
	local m = math.floor((total % 3600) / 60)
	local s = total % 60
	return string.format("%d Hr(s), %d Min(s), %d Sec(s)", h, m, s)
end

local function createBoxSection(parent: Instance, title: string, height: number, order: number): (Frame, Frame)
	local wrapper = Instance.new("Frame")
	wrapper.Name = title .. "Section"
	wrapper.LayoutOrder = order
	wrapper.Size = UDim2.new(1, 0, 0, height)
	wrapper.BackgroundTransparency = 1
	wrapper.Parent = parent

	local box = Instance.new("Frame")
	box.Size = UDim2.new(1, 0, 1, -8)
	box.Position = UDim2.fromOffset(0, 8)
	box.BackgroundColor3 = THEME.Panel
	box.BorderSizePixel = 0
	box.Parent = wrapper

	local stroke = Instance.new("UIStroke")
	stroke.Color = THEME.Border
	stroke.Thickness = 1
	stroke.Parent = box

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = box

	local content = Instance.new("Frame")
	content.Size = UDim2.new(1, 0, 1, 0)
	content.BackgroundTransparency = 1
	content.Parent = box

	local titleTag = Instance.new("TextLabel")
	titleTag.Size = UDim2.new(0, 0, 0, 14)
	titleTag.AutomaticSize = Enum.AutomaticSize.X
	titleTag.Position = UDim2.fromOffset(10, 0)
	titleTag.BackgroundColor3 = THEME.Bg
	titleTag.BorderSizePixel = 0
	titleTag.Text = " " .. title .. " "
	titleTag.TextColor3 = THEME.Accent
	titleTag.Font = Enum.Font.Code
	titleTag.TextSize = 12
	titleTag.ZIndex = 3
	titleTag.Parent = wrapper

	return wrapper, content
end

local function createRetroHubUI()
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local existing = playerGui:FindFirstChild("BeyondNenRaidHub")
	if existing then
		existing:Destroy()
	end

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "BeyondNenRaidHub"
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Parent = playerGui
	screenGuiRef = screenGui

	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "RetroHubPanel"
	mainFrame.Size = UDim2.fromOffset(470, 430)
	mainFrame.Position = UDim2.fromOffset(18, 95)
	mainFrame.BackgroundColor3 = THEME.Bg
	mainFrame.BorderSizePixel = 0
	mainFrame.Active = true
	mainFrame.Parent = screenGui

	local mainStroke = Instance.new("UIStroke")
	mainStroke.Color = THEME.Border
	mainStroke.Thickness = 1.5
	mainStroke.Parent = mainFrame

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 28)
	header.BackgroundColor3 = THEME.Header
	header.BorderSizePixel = 0
	header.Active = true
	header.Parent = mainFrame

	local headerLine = Instance.new("Frame")
	headerLine.Size = UDim2.new(1, 0, 0, 1)
	headerLine.Position = UDim2.new(0, 0, 1, -1)
	headerLine.BackgroundColor3 = THEME.Border
	headerLine.BorderSizePixel = 0
	headerLine.Parent = header

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Size = UDim2.new(1, -116, 1, 0)
	titleLbl.Position = UDim2.fromOffset(8, 0)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = "Beyond Nen [ Raid ] | General"
	titleLbl.TextColor3 = THEME.Text
	titleLbl.Font = Enum.Font.Code
	titleLbl.TextSize = 13
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.Parent = header

	local modeBtn = Instance.new("TextButton")
	modeBtn.Size = UDim2.fromOffset(56, 20)
	modeBtn.Position = UDim2.new(1, -110, 0.5, -10)
	modeBtn.BackgroundColor3 = THEME.CheckBg
	modeBtn.Text = Config.BuildMode
	modeBtn.TextColor3 = THEME.Accent
	modeBtn.Font = Enum.Font.Code
	modeBtn.TextSize = 11
	modeBtn.Parent = header

	local modeStroke = Instance.new("UIStroke")
	modeStroke.Color = THEME.BorderDim
	modeStroke.Thickness = 1
	modeStroke.Parent = modeBtn

	table.insert(uiConnections, modeBtn.MouseButton1Click:Connect(function()
		Config.BuildMode = (Config.BuildMode == "Nen") and "Physical" or "Nen"
		modeBtn.Text = Config.BuildMode
		if modeLabelRef then
			modeLabelRef.Text = "Build  : " .. Config.BuildMode
		end
	end))

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.Size = UDim2.fromOffset(22, 20)
	closeBtn.Position = UDim2.new(1, -50, 0.5, -10)
	closeBtn.BackgroundColor3 = Color3.fromRGB(64, 12, 28)
	closeBtn.Text = "X"
	closeBtn.TextColor3 = THEME.Off
	closeBtn.Font = Enum.Font.Code
	closeBtn.TextSize = 12
	closeBtn.Parent = header

	local closeStroke = Instance.new("UIStroke")
	closeStroke.Color = THEME.BorderDim
	closeStroke.Thickness = 1
	closeStroke.Parent = closeBtn

	table.insert(uiConnections, closeBtn.MouseButton1Click:Connect(unloadScript))

	local hideBtn = Instance.new("TextButton")
	hideBtn.Size = UDim2.fromOffset(22, 20)
	hideBtn.Position = UDim2.new(1, -26, 0.5, -10)
	hideBtn.BackgroundColor3 = THEME.CheckBg
	hideBtn.Text = "-"
	hideBtn.TextColor3 = THEME.Text
	hideBtn.Font = Enum.Font.Code
	hideBtn.TextSize = 13
	hideBtn.Parent = header

	local hideStroke = Instance.new("UIStroke")
	hideStroke.Color = THEME.BorderDim
	hideStroke.Thickness = 1
	hideStroke.Parent = hideBtn

	local body = Instance.new("Frame")
	body.Size = UDim2.new(1, -16, 1, -38)
	body.Position = UDim2.fromOffset(8, 34)
	body.BackgroundTransparency = 1
	body.Parent = mainFrame

	local leftCol = Instance.new("Frame")
	leftCol.Size = UDim2.new(0.47, -4, 1, 0)
	leftCol.BackgroundTransparency = 1
	leftCol.Parent = body

	local leftLayout = Instance.new("UIListLayout")
	leftLayout.SortOrder = Enum.SortOrder.LayoutOrder
	leftLayout.Padding = UDim.new(0, 6)
	leftLayout.Parent = leftCol

	local rightCol = Instance.new("Frame")
	rightCol.Size = UDim2.new(0.53, -4, 1, 0)
	rightCol.Position = UDim2.new(0.47, 8, 0, 0)
	rightCol.BackgroundTransparency = 1
	rightCol.Parent = body

	local rightLayout = Instance.new("UIListLayout")
	rightLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rightLayout.Padding = UDim.new(0, 6)
	rightLayout.Parent = rightCol

	-- Seção Time
	local _, timeContent = createBoxSection(leftCol, "Time", 50, 1)
	local timeLbl = Instance.new("TextLabel")
	timeLbl.Size = UDim2.new(1, 0, 1, 0)
	timeLbl.BackgroundTransparency = 1
	timeLbl.Text = "0 Hr(s), 0 Min(s), 0 Sec(s)"
	timeLbl.TextColor3 = THEME.Text
	timeLbl.Font = Enum.Font.Code
	timeLbl.TextSize = 12
	timeLbl.TextXAlignment = Enum.TextXAlignment.Left
	timeLbl.Parent = timeContent
	timeLabelRef = timeLbl

	-- Seção Status
	local _, statusContent = createBoxSection(leftCol, "Status", 118, 2)
	local statusLayout = Instance.new("UIListLayout")
	statusLayout.Padding = UDim.new(0, 4)
	statusLayout.Parent = statusContent

	local function makeInfoLine(text: string): TextLabel
		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(1, 0, 0, 18)
		lbl.BackgroundTransparency = 1
		lbl.Text = text
		lbl.TextColor3 = THEME.Text
		lbl.Font = Enum.Font.Code
		lbl.TextSize = 12
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextTruncate = Enum.TextTruncate.AtEnd
		lbl.Parent = statusContent
		return lbl
	end

	makeInfoLine("Name   : " .. player.Name)
	modeLabelRef = makeInfoLine("Build  : " .. Config.BuildMode)
	statusLabelRef = makeInfoLine("State  : Manual OFF")
	makeInfoLine("Toggle : RightShift")

	-- Seção Info
	local _, infoContent = createBoxSection(leftCol, "Info", 125, 3)
	local infoLbl = Instance.new("TextLabel")
	infoLbl.Size = UDim2.new(1, 0, 1, 0)
	infoLbl.BackgroundTransparency = 1
	infoLbl.Text = "NPC Filter : Strict\nScan Cache : Active\nManual Lock: ON\nHover Y   : " .. tostring(Config.HoverHeight)
	infoLbl.TextColor3 = THEME.TextDim
	infoLbl.Font = Enum.Font.Code
	infoLbl.TextSize = 12
	infoLbl.TextXAlignment = Enum.TextXAlignment.Left
	infoLbl.TextYAlignment = Enum.TextYAlignment.Top
	infoLbl.Parent = infoContent

	-- Seção Raid Controls
	local _, raidContent = createBoxSection(rightCol, "Raid Controls", 305, 1)
	local raidLayout = Instance.new("UIListLayout")
	raidLayout.Padding = UDim.new(0, 5)
	raidLayout.Parent = raidContent

	local refreshCallbacks: { () -> () } = {}

	local masterBtn = Instance.new("TextButton")
	masterBtn.LayoutOrder = 0
	masterBtn.Size = UDim2.new(1, 0, 0, 28)
	masterBtn.Font = Enum.Font.Code
	masterBtn.TextSize = 12
	masterBtn.Parent = raidContent

	local masterStroke = Instance.new("UIStroke")
	masterStroke.Color = THEME.Border
	masterStroke.Thickness = 1
	masterStroke.Parent = masterBtn

	local function refreshMaster()
		local active = Config.Toggles.MasterActive
		masterBtn.Text = active and "[ MANUAL : RUNNING (STOP) ]" or "[ MANUAL : OFF (START) ]"
		masterBtn.BackgroundColor3 = active and Color3.fromRGB(24, 72, 42) or Color3.fromRGB(48, 14, 68)
		masterBtn.TextColor3 = active and THEME.On or THEME.Text
	end

	local function refreshAllToggles()
		refreshMaster()
		for _, fn in ipairs(refreshCallbacks) do
			fn()
		end
	end

	local function getToggle(key: string): boolean
		local t = Config.Toggles :: any
		return t[key] == true
	end

	local function setToggle(key: string, val: boolean)
		local t = Config.Toggles :: any
		t[key] = val
	end

	local function addCheckboxRow(order: number, label: string, toggleKey: string)
		local row = Instance.new("TextButton")
		row.LayoutOrder = order
		row.Size = UDim2.new(1, 0, 0, 26)
		row.BackgroundTransparency = 1
		row.Text = ""
		row.AutoButtonColor = false
		row.Parent = raidContent

		local box = Instance.new("TextLabel")
		box.Size = UDim2.fromOffset(20, 20)
		box.Position = UDim2.fromOffset(0, 3)
		box.BackgroundColor3 = THEME.CheckBg
		box.Font = Enum.Font.Code
		box.TextSize = 13
		box.Parent = row

		local boxStroke = Instance.new("UIStroke")
		boxStroke.Color = THEME.BorderDim
		boxStroke.Thickness = 1
		boxStroke.Parent = box

		local txt = Instance.new("TextLabel")
		txt.Size = UDim2.new(1, -28, 1, 0)
		txt.Position = UDim2.fromOffset(28, 0)
		txt.BackgroundTransparency = 1
		txt.Font = Enum.Font.Code
		txt.TextSize = 12
		txt.TextXAlignment = Enum.TextXAlignment.Left
		txt.Parent = row

		local function refresh()
			local active = getToggle(toggleKey)
			box.Text = active and "✓" or "✗"
			box.TextColor3 = active and THEME.On or THEME.Off
			txt.Text = ": " .. label
			txt.TextColor3 = active and THEME.Text or THEME.TextDim
		end

		table.insert(refreshCallbacks, refresh)
		refresh()

		table.insert(uiConnections, row.MouseButton1Click:Connect(function()
			local nextState = not getToggle(toggleKey)
			setToggle(toggleKey, nextState)
			if nextState and toggleKey ~= "PrioritizeBoss" then
				Config.Toggles.MasterActive = true
			end
			refreshAllToggles()
		end))
	end

	addCheckboxRow(1, "Auto Parry", "AutoParry")
	addCheckboxRow(2, "Auto Raid", "AutoRaid")
	addCheckboxRow(3, "Hover + Attack", "HoverAttack")
	addCheckboxRow(4, "Auto Skills", "AutoSkills")
	addCheckboxRow(5, "Auto Cards", "AutoCards")
	addCheckboxRow(6, "Auto Restart", "AutoRestart")
	addCheckboxRow(7, "Prioritize Boss", "PrioritizeBoss")

	refreshMaster()

	table.insert(uiConnections, masterBtn.MouseButton1Click:Connect(function()
		local nextState = not Config.Toggles.MasterActive
		Config.Toggles.MasterActive = nextState
		Config.Toggles.AutoParry = nextState
		Config.Toggles.AutoRaid = nextState
		Config.Toggles.HoverAttack = nextState
		Config.Toggles.AutoSkills = nextState
		Config.Toggles.AutoCards = nextState
		Config.Toggles.AutoRestart = nextState
		refreshAllToggles()
	end))

	-- Drag
	local dragging = false
	local dragStart = Vector3.zero
	local startPos = mainFrame.Position

	table.insert(uiConnections, header.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = mainFrame.Position
		end
	end))

	table.insert(uiConnections, header.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))

	table.insert(uiConnections, UserInputService.InputChanged:Connect(function(input: InputObject)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			mainFrame.Position = UDim2.new(
				startPos.X.Scale,
				startPos.X.Offset + delta.X,
				startPos.Y.Scale,
				startPos.Y.Offset + delta.Y
			)
		end
	end))

	local collapsed = false
	table.insert(uiConnections, hideBtn.MouseButton1Click:Connect(function()
		collapsed = not collapsed
		body.Visible = not collapsed
		mainFrame.Size = collapsed and UDim2.fromOffset(470, 28) or UDim2.fromOffset(470, 430)
		hideBtn.Text = collapsed and "+" or "-"
	end))

	table.insert(uiConnections, UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed or not scriptActive then return end
		if input.KeyCode == Config.ToggleGuiKey then
			screenGui.Enabled = not screenGui.Enabled
		end
	end))
end

local function setStatus(text: string)
	if not scriptActive then return end
	if statusLabelRef then
		statusLabelRef.Text = "State  : " .. text
	end
	if timeLabelRef then
		timeLabelRef.Text = formatElapsed(os.clock() - startClock)
	end
end

-- ==========================================
-- 3. FILTRO RIGOROSO CONTRA NPCs + CACHE
-- ==========================================
local function isInsideIgnoredFolder(instance: Instance): boolean
	local current: Instance? = instance.Parent
	while current and current ~= workspace do
		local lower = string.lower(current.Name)
		for _, folderName in ipairs(Config.IgnoredFolders) do
			if lower == string.lower(folderName) then
				return true
			end
		end
		current = current.Parent
	end
	return false
end

local function isPlayerCharacter(model: Model): boolean
	return Players:GetPlayerFromCharacter(model) ~= nil
end

local function isNpcOrFriendly(model: Model, hum: Humanoid): boolean
	if isPlayerCharacter(model) then return true end
	if isInsideIgnoredFolder(model) then return true end

	if model:GetAttribute("IsNPC") == true
		or model:GetAttribute("NPC") == true
		or model:GetAttribute("Friendly") == true
		or model:GetAttribute("Ally") == true
		or model:GetAttribute("Shop") == true
	then
		return true
	end

	local teamAttr = hum:GetAttribute("Team")
	if teamAttr == "Friendly" or teamAttr == "NPC" then
		return true
	end

	local lowerName = string.lower(model.Name)
	for _, pat in ipairs(Config.NpcNamePatterns) do
		if string.find(lowerName, pat, 1, true) then
			return true
		end
	end

	if hum.MaxHealth <= 1 or hum.MaxHealth >= 1e8 then
		return true
	end

	return false
end

local function getCharacterParts(model: Instance): (Model?, BasePart?, Humanoid?)
	if not model:IsA("Model") then return nil, nil, nil end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then return nil, nil, nil end
	local hrp = (model:FindFirstChild("HumanoidRootPart") :: BasePart?) or model.PrimaryPart
	if not hrp then return nil, nil, nil end
	return model, hrp, hum
end

local function isBossModel(model: Model, hum: Humanoid): boolean
	if model:GetAttribute("IsBoss") == true or model:GetAttribute("Boss") == true then
		return true
	end
	local lowerName = string.lower(model.Name)
	for _, pattern in ipairs(Config.BossNamePatterns) do
		if string.find(lowerName, pattern, 1, true) then
			return true
		end
	end
	return hum.MaxHealth >= 5000
end

local cachedScan: ScanResult = {
	timestamp = 0,
	hasAnyEnemy = false,
	hasBoss = false,
	bossCount = 0,
	mobCount = 0,
	target = nil,
}

local function collectEnemiesFromContainer(container: Instance, myChar: Model?, myHRP: BasePart?, bosses: { TargetEntry }, mobs: { TargetEntry })
	for _, obj in ipairs(container:GetChildren()) do
		if obj:IsA("Model") and obj ~= myChar then
			local model, hrp, hum = getCharacterParts(obj)
			if model and hrp and hum and not isNpcOrFriendly(model, hum) then
				local dist = myHRP and (hrp.Position - myHRP.Position).Magnitude or 0
				local entry: TargetEntry = { model = model, hrp = hrp, hum = hum, dist = dist }
				if isBossModel(model, hum) then
					table.insert(bosses, entry)
				else
					table.insert(mobs, entry)
				end
			end
		end
	end
end

local function scanFloorTargets(force: boolean?): ScanResult
	local now = os.clock()
	if not force and (now - cachedScan.timestamp) < Config.EnemyScanInterval then
		local t = cachedScan.target
		if t and t.hum.Health > 0 and t.hrp.Parent then
			local myHRP = player.Character and (player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?)
			if myHRP then
				t.dist = (t.hrp.Position - myHRP.Position).Magnitude
			end
			return cachedScan
		end
	end

	local myChar = player.Character
	local myHRP = myChar and (myChar:FindFirstChild("HumanoidRootPart") :: BasePart?)
	local bosses: { TargetEntry } = {}
	local mobs: { TargetEntry } = {}

	local container = Config.EnemyContainer
	collectEnemiesFromContainer(container, myChar, myHRP, bosses, mobs)

	if (#bosses + #mobs) == 0 and container == workspace then
		for _, folder in ipairs(workspace:GetChildren()) do
			if folder:IsA("Folder") then
				local lower = string.lower(folder.Name)
				if string.find(lower, "enemy", 1, true) or string.find(lower, "mob", 1, true) or string.find(lower, "raid", 1, true) then
					collectEnemiesFromContainer(folder, myChar, myHRP, bosses, mobs)
				end
			end
		end
	end

	table.sort(bosses, function(a, b) return a.dist < b.dist end)
	table.sort(mobs, function(a, b) return a.dist < b.dist end)

	local selectedTarget: TargetEntry? = nil
	if Config.Toggles.PrioritizeBoss and #bosses > 0 then
		selectedTarget = bosses[1]
	elseif #mobs > 0 then
		selectedTarget = mobs[1]
	elseif #bosses > 0 then
		selectedTarget = bosses[1]
	end

	cachedScan = {
		timestamp = now,
		hasAnyEnemy = (#bosses + #mobs) > 0,
		hasBoss = #bosses > 0,
		bossCount = #bosses,
		mobCount = #mobs,
		target = selectedTarget,
	}

	return cachedScan
end

-- ==========================================
-- 4. COMBATE & HOVER
-- ==========================================
local lastAttack = 0
local lastSkill = 0
local skillIndex = 1

local function pressKey(keyCode: Enum.KeyCode, holdTime: number)
	if not scriptActive then return end
	VirtualInputManager:SendKeyEvent(true, keyCode, false, game)
	task.delay(holdTime, function()
		if not scriptActive then return end
		VirtualInputManager:SendKeyEvent(false, keyCode, false, game)
	end)
end

local function clickAttack()
	if not scriptActive then return end
	local cam = workspace.CurrentCamera
	local viewport = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local x, y = viewport.X * 0.5, viewport.Y * 0.5
	VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 1)
	task.delay(0.03, function()
		if not scriptActive then return end
		VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 1)
	end)
end

local function hoverAboveTarget(targetHRP: BasePart)
	local myChar = player.Character
	local myHRP = myChar and (myChar:FindFirstChild("HumanoidRootPart") :: BasePart?)
	local myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
	if not myHRP or not myHum or myHum.Health <= 0 then return end

	myHum.PlatformStand = false
	local head = targetHRP.Parent and targetHRP.Parent:FindFirstChild("Head") :: BasePart?
	local baseY = head and (head.Position.Y + head.Size.Y * 0.5) or (targetHRP.Position.Y + 2.5)
	local desiredPos = Vector3.new(
		targetHRP.Position.X + Config.HoverOffset,
		baseY + Config.HoverHeight,
		targetHRP.Position.Z
	)
	local lookAtPos = Vector3.new(targetHRP.Position.X, desiredPos.Y - 2, targetHRP.Position.Z)
	myHRP.AssemblyLinearVelocity = Vector3.zero
	myHRP.CFrame = CFrame.lookAt(desiredPos, lookAtPos)
end

local function executeCombatRotation()
	local now = os.clock()
	if Config.Toggles.HoverAttack and (now - lastAttack >= Config.AttackCooldown) then
		lastAttack = now
		clickAttack()
	end
	if Config.Toggles.AutoSkills and #Config.SkillKeys > 0 and (now - lastSkill >= Config.SkillCooldown) then
		lastSkill = now
		local key = Config.SkillKeys[skillIndex]
		skillIndex = (skillIndex % #Config.SkillKeys) + 1
		pressKey(key, 0.04)
	end
end

-- ==========================================
-- 5. AUTO PARRY (OTIMIZADO)
-- ==========================================
local lastParry = 0
local lastParryCheck = 0

local function checkAutoParry(scanResult: ScanResult)
	if not Config.Toggles.AutoParry then return end
	local now = os.clock()
	if now - lastParryCheck < Config.ParryScanInterval then return end
	lastParryCheck = now
	if now - lastParry < 0.25 then return end

	local myHRP = player.Character and (player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?)
	if not myHRP then return end

	local target = scanResult.target
	if target and target.dist <= Config.ParryRange then
		local isAttackingAttr = target.model:GetAttribute(Config.EnemyAttackAttrOrValue) == true
		local attackFlag = target.model:FindFirstChild(Config.EnemyAttackAttrOrValue)
		local isAttackingVal = attackFlag and attackFlag:IsA("BoolValue") and attackFlag.Value == true
		local animFlag = target.hum:GetAttribute("Attacking") == true

		if isAttackingAttr or isAttackingVal or animFlag then
			lastParry = now
			pressKey(Config.ParryKey, 0.05)
		end
	end
end

-- ==========================================
-- 6. AUTO CARDS & AUTO RESTART
-- ==========================================
local function fireButton(btn: GuiButton)
	local fn = (getgenv and (getgenv() :: any).getconnections) or (getconnections :: any)
	if fn then
		for _, conn in ipairs(fn(btn.Activated)) do
			conn:Fire()
		end
		for _, conn in ipairs(fn(btn.MouseButton1Click)) do
			conn:Fire()
		end
	end
end

local function collectCardData(root: Instance): (string, number, boolean)
	local texts: { string } = {}
	local visualBonus = 0
	local hasPenalty = false

	for _, node in ipairs(root:GetDescendants()) do
		if node:IsA("TextLabel") or node:IsA("TextButton") then
			if node.Text ~= "" then
				table.insert(texts, node.Text)
			end
		elseif node:IsA("UIStroke") and node.Enabled then
			local h, s, v = node.Color:ToHSV()
			if s > 0.45 and v > 0.5 then
				visualBonus += 12
				if h > 0.72 and h < 0.92 then
					visualBonus += 15
				elseif h > 0.08 and h < 0.17 then
					visualBonus += 18
				end
			end
		end
	end

	local combinedText = table.concat(texts, " | ")
	local lower = string.lower(combinedText)

	for _, bad in ipairs(Config.PenaltyKeywords) do
		if string.find(lower, bad, 1, true) then
			hasPenalty = true
			break
		end
	end

	if Config.BuildMode == "Nen" and string.find(lower, "heavenly restriction", 1, true) then
		hasPenalty = true
	end

	return combinedText, visualBonus, hasPenalty
end

local function scoreLongevityCard(fullText: string, visualBonus: number, hasPenalty: boolean): number
	local lower = string.lower(fullText)
	local score = visualBonus

	for numStr in string.gmatch(lower, "%+?(%d+%.?%d*)") do
		local n = tonumber(numStr)
		if n and n > 0 then
			score += math.clamp(n, 1, 35)
		end
	end

	for _, item in ipairs(Config.LongevityWeights) do
		if string.find(lower, item.word, 1, true) then
			score += item.weight
		end
	end

	if string.find(lower, "mythic", 1, true) or string.find(lower, "extraordinary", 1, true) then
		score += 40
	elseif string.find(lower, "legendary", 1, true) then
		score += 32
	elseif string.find(lower, "rare", 1, true) then
		score += 18
	end

	if hasPenalty then
		score -= 140
	end
	return score
end

local lastCardCheck = 0
local lastCardSignature = ""

local function autoSelectBestRaidCard()
	if not Config.Toggles.AutoCards then return end
	local now = os.clock()
	if now - lastCardCheck < Config.CardScanInterval then return end
	lastCardCheck = now

	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then return end

	local bestBtn: GuiButton? = nil
	local bestScore = -9999
	local logs: { string } = {}
	local sigParts: { string } = {}

	for _, gui in ipairs(playerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Enabled and gui.Name ~= "BeyondNenRaidHub" then
			for _, obj in ipairs(gui:GetDescendants()) do
				if obj:IsA("TextButton") and obj.Visible and obj.Active then
					local parent = obj.Parent
					if parent and parent:IsA("GuiObject") then
						local fullText, visualBonus, hasPenalty = collectCardData(parent)
						local lower = string.lower(fullText)
						if fullText ~= "" and not string.find(lower, "close", 1, true) and not string.find(lower, "skip", 1, true) then
							local score = scoreLongevityCard(fullText, visualBonus, hasPenalty)
							table.insert(logs, string.format("%.1f | %s", score, fullText))
							table.insert(sigParts, fullText .. "#" .. tostring(math.floor(score)))
							if score > bestScore then
								bestScore = score
								bestBtn = obj
							end
						end
					end
				end
			end
		end
	end

	if #logs == 0 then
		lastCardSignature = ""
		return
	end

	local sig = table.concat(sigParts, "||")
	if Config.DebugLog and sig ~= lastCardSignature then
		lastCardSignature = sig
		print("=== [RaidCards] Evaluated options ===")
		for _, line in ipairs(logs) do
			print(line)
		end
	end

	if bestBtn then
		fireButton(bestBtn)
	end
end

local lastRestartCheck = 0
local lastRestartAttempt = 0
local wasDead = false

local function handleRaidLossAndRestart()
	if not Config.Toggles.AutoRestart then return end
	local now = os.clock()
	if now - lastRestartCheck < Config.RestartScanInterval then return end
	lastRestartCheck = now

	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local isDead = (not hum) or (hum.Health <= 0)
	if isDead then wasDead = true end

	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local restartBtn: GuiButton? = nil
	local lossUi = false

	if playerGui then
		for _, gui in ipairs(playerGui:GetChildren()) do
			if gui:IsA("ScreenGui") and gui.Enabled and gui.Name ~= "BeyondNenRaidHub" then
				for _, desc in ipairs(gui:GetDescendants()) do
					if desc:IsA("TextLabel") and desc.Visible and desc.Text ~= "" then
						local lower = string.lower(desc.Text)
						for _, kw in ipairs(Config.LossScreenKeywords) do
							if string.find(lower, kw, 1, true) then
								lossUi = true
								break
							end
						end
					elseif (desc:IsA("TextButton") or desc:IsA("ImageButton")) and desc.Visible and desc.Active then
						local btn = desc :: GuiButton
						local text = desc:IsA("TextButton") and desc.Text or desc.Name
						local lower = string.lower(text)
						for _, kw in ipairs(Config.RestartButtonKeywords) do
							if string.find(lower, kw, 1, true) then
								restartBtn = btn
								break
							end
						end
					end
				end
			end
		end
	end

	if (isDead or wasDead or lossUi or restartBtn ~= nil) and (now - lastRestartAttempt >= Config.RestartCooldown) then
		if isDead then
			setStatus("Dead - waiting")
			return
		end
		lastRestartAttempt = now
		wasDead = false
		setStatus("Restarting...")
		if Config.DebugLog then
			print("[AutoRestart] Raid loss detected — attempting to restart...")
		end
		if restartBtn then
			fireButton(restartBtn)
		end
	end
end

-- ==========================================
-- 7. MAIN LOOP (BLOQUEADO ATÉ ATIVAÇÃO MANUAL)
-- ==========================================
createRetroHubUI()

task.spawn(function()
	while scriptActive do
		task.wait(Config.MainLoopInterval)
		if not scriptActive then break end

		if not Config.Toggles.MasterActive then
			setStatus("Manual OFF")
		else
			handleRaidLossAndRestart()
			autoSelectBestRaidCard()

			if not Config.Toggles.AutoRaid then
				setStatus("Raid OFF")
			else
				local char = player.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local scan = scanFloorTargets(false)
					if scan.hasAnyEnemy and scan.target then
						checkAutoParry(scan)
						if Config.Toggles.HoverAttack then
							hoverAboveTarget(scan.target.hrp)
						end
						executeCombatRotation()
						setStatus(string.format("%s (%d)", scan.hasBoss and "BOSS" or "Mob", scan.bossCount + scan.mobCount))
					else
						setStatus("Floor clear")
					end
				else
					setStatus("No char")
				end
			end
		end
	end
end)
