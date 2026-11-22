--[[
    Null Hub - single-file Roblox hub (no external dependencies)
    Tabs: Combat | Visuals | Movement | Misc
    Toggle UI: RightShift    Aim: hold Right Mouse Button
    Re-executing the script unloads the previous instance first.
]]

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local Lighting          = game:GetService("Lighting")
local Workspace         = game:GetService("Workspace")
local TeleportService   = game:GetService("TeleportService")
local VirtualUser       = game:GetService("VirtualUser")

local LocalPlayer = Players.LocalPlayer
local Camera      = Workspace.CurrentCamera

local env = (getgenv and getgenv()) or _G
if env.NullHubUnload then pcall(env.NullHubUnload) end

---------------------------------------------------------------------
-- Janitor
---------------------------------------------------------------------
local conns, objects = {}, {}
local function bind(signal, fn)
    local c = signal:Connect(fn)
    conns[#conns + 1] = c
    return c
end
local function track(inst)
    objects[#objects + 1] = inst
    return inst
end

---------------------------------------------------------------------
-- Config
---------------------------------------------------------------------
local Cfg = {
    Aim  = { Enabled = false, FOV = 150, Strength = 0.25, TeamCheck = true, WallCheck = true, Part = "Head", ShowFOV = true },
    ESP  = { Enabled = false, Names = true, Distance = true, TeamCheck = false, MaxDist = 2000 },
    Move = { Speed = false, SpeedValue = 32, Jump = false, JumpValue = 60, InfJump = false, Noclip = false, Fly = false, FlySpeed = 60 },
    Misc = { AntiAFK = true, Fullbright = false },
}

---------------------------------------------------------------------
-- Feature core (pure logic, no Roblox instances touched)
---------------------------------------------------------------------
local Core = {}

-- candidates: { {screen = Vector2, ...}, ... }; returns nearest to center within radius, or nil
function Core.pickTarget(candidates, center, radius)
    local best, bestDist = nil, radius
    for _, c in ipairs(candidates) do
        local d = (c.screen - center).Magnitude
        if d <= bestDist then
            best, bestDist = c, d
        end
    end
    return best
end

function Core.clampAlpha(a)
    return math.clamp(a, 0.01, 1)
end

---------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------
local function getChar() return LocalPlayer.Character end
local function getHum()
    local c = getChar()
    return c and c:FindFirstChildOfClass("Humanoid")
end
local function getRoot()
    local c = getChar()
    return c and c:FindFirstChild("HumanoidRootPart")
end
local function sameTeam(p)
    return p.Team ~= nil and p.Team == LocalPlayer.Team
end

---------------------------------------------------------------------
-- GUI parent
---------------------------------------------------------------------
local function resolveGuiParent()
    local ok, parent = pcall(function() return (gethui and gethui()) or game:GetService("CoreGui") end)
    if ok and parent then return parent end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local screenGui = track(Instance.new("ScreenGui"))
screenGui.Name = "NullHub"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = resolveGuiParent()

local function make(class, props, parent)
    local i = Instance.new(class)
    for k, v in pairs(props) do i[k] = v end
    if parent then i.Parent = parent end
    return i
end

---------------------------------------------------------------------
-- Aim assist
---------------------------------------------------------------------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function isVisible(part, targetChar)
    local ignore = { targetChar }
    local mine = getChar()
    if mine then ignore[#ignore + 1] = mine end
    rayParams.FilterDescendantsInstances = ignore
    local origin = Camera.CFrame.Position
    return Workspace:Raycast(origin, part.Position - origin, rayParams) == nil
end

local function getCandidates()
    local list = {}
    for _, p in ipairs(Players:GetPlayers()) do
        local char = p.Character
        if p ~= LocalPlayer and char and not (Cfg.Aim.TeamCheck and sameTeam(p)) then
            local hum = char:FindFirstChildOfClass("Humanoid")
            local part = char:FindFirstChild(Cfg.Aim.Part)
            if hum and hum.Health > 0 and part then
                local v, onScreen = Camera:WorldToViewportPoint(part.Position)
                if onScreen and v.Z > 0 and (not Cfg.Aim.WallCheck or isVisible(part, char)) then
                    list[#list + 1] = { screen = Vector2.new(v.X, v.Y), part = part }
                end
            end
        end
    end
    return list
end

local fovCircle = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Visible = false,
    Size = UDim2.fromOffset(300, 300), BorderSizePixel = 0,
}, screenGui)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, fovCircle)
make("UIStroke", { Color = Color3.fromRGB(255, 255, 255), Thickness = 1, Transparency = 0.3 }, fovCircle)

bind(RunService.RenderStepped, function()
    Camera = Workspace.CurrentCamera
    if not Camera then return end
    local mouse = UserInputService:GetMouseLocation()

    fovCircle.Visible = Cfg.Aim.Enabled and Cfg.Aim.ShowFOV
    local d = Cfg.Aim.FOV * 2
    fovCircle.Size = UDim2.fromOffset(d, d)
    fovCircle.Position = UDim2.fromOffset(mouse.X, mouse.Y)

    if Cfg.Aim.Enabled and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
        local t = Core.pickTarget(getCandidates(), mouse, Cfg.Aim.FOV)
        if t then
            local cf = Camera.CFrame
            Camera.CFrame = cf:Lerp(CFrame.lookAt(cf.Position, t.part.Position), Core.clampAlpha(Cfg.Aim.Strength))
        end
    end
end)

---------------------------------------------------------------------
-- ESP (Highlight + billboard label)
---------------------------------------------------------------------
local espObjs = {}

local function clearESP(p)
    local o = espObjs[p]
    if o then
        for _, i in pairs(o) do pcall(function() i:Destroy() end) end
        espObjs[p] = nil
    end
end

local function buildESP(p)
    clearESP(p)
    local char = p.Character
    if not char then return end
    local root = char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("Head")
    if not root then return end

    local hl = make("Highlight", {
        Adornee = char, FillColor = Color3.fromRGB(255, 60, 60), FillTransparency = 0.7,
        OutlineColor = Color3.new(1, 1, 1), DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
    }, screenGui)
    local bb = make("BillboardGui", {
        Adornee = root, AlwaysOnTop = true, Size = UDim2.fromOffset(180, 30), StudsOffset = Vector3.new(0, 3.2, 0),
    }, screenGui)
    local lbl = make("TextLabel", {
        BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBold, TextSize = 13,
        TextColor3 = Color3.new(1, 1, 1), TextStrokeTransparency = 0.4, Text = "",
    }, bb)
    espObjs[p] = { hl = hl, bb = bb, lbl = lbl, root = root }
end

local function refreshAllESP()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer then
            if Cfg.ESP.Enabled then buildESP(p) else clearESP(p) end
        end
    end
end

local function hookPlayer(p)
    if p == LocalPlayer then return end
    bind(p.CharacterAdded, function()
        task.wait(0.3)
        if Cfg.ESP.Enabled then buildESP(p) end
    end)
end
for _, p in ipairs(Players:GetPlayers()) do hookPlayer(p) end
bind(Players.PlayerAdded, hookPlayer)
bind(Players.PlayerRemoving, clearESP)

bind(RunService.RenderStepped, function()
    if not Cfg.ESP.Enabled then return end
    local myRoot = getRoot()
    for p, o in pairs(espObjs) do
        if not o.root or not o.root.Parent then
            -- character was replaced or removed; wait for CharacterAdded rebuild
            o.hl.Enabled = false
            o.bb.Enabled = false
        else
            local dist = myRoot and (o.root.Position - myRoot.Position).Magnitude or 0
            local show = dist <= Cfg.ESP.MaxDist and not (Cfg.ESP.TeamCheck and sameTeam(p))
            o.hl.Enabled = show
            o.bb.Enabled = show and (Cfg.ESP.Names or Cfg.ESP.Distance)
            if show then
                local text = ""
                if Cfg.ESP.Names then text = p.DisplayName end
                if Cfg.ESP.Distance then text = text .. (text ~= "" and "  " or "") .. string.format("[%d]", dist) end
                o.lbl.Text = text
            end
        end
    end
end)

---------------------------------------------------------------------
-- Movement
---------------------------------------------------------------------
local orig = {}

bind(RunService.Heartbeat, function()
    local hum = getHum()
    if hum then
        if Cfg.Move.Speed then hum.WalkSpeed = Cfg.Move.SpeedValue end
        if Cfg.Move.Jump then
            hum.UseJumpPower = true
            hum.JumpPower = Cfg.Move.JumpValue
        end
    end
    if Cfg.Misc.Fullbright then
        Lighting.Brightness = 2
        Lighting.ClockTime = 14
        Lighting.GlobalShadows = false
        Lighting.Ambient = Color3.fromRGB(178, 178, 178)
        Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
    end
end)

bind(UserInputService.JumpRequest, function()
    if Cfg.Move.InfJump then
        local hum = getHum()
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end)

bind(RunService.Stepped, function()
    if Cfg.Move.Noclip then
        local c = getChar()
        if c then
            for _, part in ipairs(c:GetDescendants()) do
                if part:IsA("BasePart") then part.CanCollide = false end
            end
        end
    end
end)

-- Fly
local flyBV, flyBG
local function stopFly()
    if flyBV then flyBV:Destroy() flyBV = nil end
    if flyBG then flyBG:Destroy() flyBG = nil end
    local hum = getHum()
    if hum then hum.PlatformStand = false end
end

local function startFly()
    local root, hum = getRoot(), getHum()
    if not root or not hum then return end
    stopFly()
    flyBV = make("BodyVelocity", { MaxForce = Vector3.new(9e9, 9e9, 9e9), Velocity = Vector3.zero }, root)
    flyBG = make("BodyGyro", { MaxTorque = Vector3.new(9e9, 9e9, 9e9), P = 9e4, CFrame = root.CFrame }, root)
    hum.PlatformStand = true
end

bind(RunService.RenderStepped, function()
    if not Cfg.Move.Fly then
        if flyBV then stopFly() end
        return
    end
    if not flyBV or not flyBV.Parent then startFly() end
    if not flyBV then return end

    local look, right = Camera.CFrame.LookVector, Camera.CFrame.RightVector
    local dir = Vector3.zero
    if UserInputService:IsKeyDown(Enum.KeyCode.W) then dir += look end
    if UserInputService:IsKeyDown(Enum.KeyCode.S) then dir -= look end
    if UserInputService:IsKeyDown(Enum.KeyCode.D) then dir += right end
    if UserInputService:IsKeyDown(Enum.KeyCode.A) then dir -= right end
    if UserInputService:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.yAxis end
    if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then dir -= Vector3.yAxis end

    flyBV.Velocity = dir.Magnitude > 0 and dir.Unit * Cfg.Move.FlySpeed or Vector3.zero
    flyBG.CFrame = Camera.CFrame
end)

---------------------------------------------------------------------
-- Misc
---------------------------------------------------------------------
bind(LocalPlayer.Idled, function()
    if Cfg.Misc.AntiAFK then
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end
end)

local lightingBackup = {
    Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime, GlobalShadows = Lighting.GlobalShadows,
    Ambient = Lighting.Ambient, OutdoorAmbient = Lighting.OutdoorAmbient,
}
local function restoreLighting()
    for k, v in pairs(lightingBackup) do Lighting[k] = v end
end

---------------------------------------------------------------------
-- UI toolkit
---------------------------------------------------------------------
local theme = {
    bg = Color3.fromRGB(20, 20, 26), panel = Color3.fromRGB(30, 30, 38), row = Color3.fromRGB(38, 38, 48),
    accent = Color3.fromRGB(125, 90, 255), text = Color3.fromRGB(235, 235, 245), dim = Color3.fromRGB(150, 150, 165),
}

local main = make("Frame", {
    Name = "Main", Size = UDim2.fromOffset(540, 380), Position = UDim2.new(0.5, -270, 0.5, -190),
    BackgroundColor3 = theme.bg, BorderSizePixel = 0, Active = true,
}, screenGui)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, main)

local titleBar = make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = theme.panel, BorderSizePixel = 0 }, main)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, titleBar)
make("TextLabel", {
    BackgroundTransparency = 1, Size = UDim2.new(1, -16, 1, 0), Position = UDim2.fromOffset(12, 0),
    Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = theme.text, TextXAlignment = Enum.TextXAlignment.Left,
    Text = "Null Hub  |  RightShift to hide",
}, titleBar)

-- Dragging
do
    local dragging, dragStart, startPos
    bind(titleBar.InputBegan, function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, i.Position, main.Position
        end
    end)
    bind(UserInputService.InputChanged, function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local delta = i.Position - dragStart
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    bind(UserInputService.InputEnded, function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
end

local sidebar = make("Frame", {
    Size = UDim2.new(0, 120, 1, -34), Position = UDim2.fromOffset(0, 34), BackgroundColor3 = theme.panel, BorderSizePixel = 0,
}, main)
make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, sidebar)
make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, sidebar)

local content = make("Frame", {
    Size = UDim2.new(1, -120, 1, -34), Position = UDim2.fromOffset(120, 34), BackgroundTransparency = 1,
}, main)

local pages, tabButtons = {}, {}

local function selectTab(name)
    for n, pg in pairs(pages) do pg.Visible = (n == name) end
    for n, b in pairs(tabButtons) do
        b.BackgroundColor3 = (n == name) and theme.accent or theme.row
    end
end

local function addTab(name)
    local btn = make("TextButton", {
        Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = theme.row, BorderSizePixel = 0, AutoButtonColor = false,
        Font = Enum.Font.GothamMedium, TextSize = 13, TextColor3 = theme.text, Text = name,
    }, sidebar)
    make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)

    local page = make("ScrollingFrame", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, content)
    make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    make("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 12), PaddingBottom = UDim.new(0, 10) }, page)

    pages[name], tabButtons[name] = page, btn
    btn.MouseButton1Click:Connect(function() selectTab(name) end)
    return page
end

local function row(page, height)
    local r = make("Frame", { Size = UDim2.new(1, 0, 0, height or 32), BackgroundColor3 = theme.row, BorderSizePixel = 0 }, page)
    make("UICorner", { CornerRadius = UDim.new(0, 6) }, r)
    return r
end

local function rowLabel(r, text)
    return make("TextLabel", {
        BackgroundTransparency = 1, Size = UDim2.new(1, -60, 0, 32), Position = UDim2.fromOffset(10, 0),
        Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = theme.text, TextXAlignment = Enum.TextXAlignment.Left, Text = text,
    }, r)
end

local function addToggle(page, text, default, cb)
    local r = row(page)
    rowLabel(r, text)
    local box = make("TextButton", {
        Size = UDim2.fromOffset(38, 18), Position = UDim2.new(1, -48, 0.5, -9), Text = "", AutoButtonColor = false,
        BackgroundColor3 = default and theme.accent or theme.panel, BorderSizePixel = 0,
    }, r)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, box)
    local knob = make("Frame", {
        Size = UDim2.fromOffset(14, 14), Position = default and UDim2.fromOffset(22, 2) or UDim2.fromOffset(2, 2),
        BackgroundColor3 = theme.text, BorderSizePixel = 0,
    }, box)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, knob)

    local state = default
    box.MouseButton1Click:Connect(function()
        state = not state
        box.BackgroundColor3 = state and theme.accent or theme.panel
        knob.Position = state and UDim2.fromOffset(22, 2) or UDim2.fromOffset(2, 2)
        cb(state)
    end)
    if default then cb(true) end
end

local function addSlider(page, text, min, max, default, step, cb)
    local r = row(page, 48)
    local lbl = make("TextLabel", {
        BackgroundTransparency = 1, Size = UDim2.new(1, -20, 0, 24), Position = UDim2.fromOffset(10, 0),
        Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = theme.text, TextXAlignment = Enum.TextXAlignment.Left,
    }, r)
    local bar = make("Frame", { Size = UDim2.new(1, -20, 0, 6), Position = UDim2.fromOffset(10, 32), BackgroundColor3 = theme.panel, BorderSizePixel = 0 }, r)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, bar)
    local fill = make("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = theme.accent, BorderSizePixel = 0 }, bar)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)

    local function set(v)
        v = math.clamp(math.floor(v / step + 0.5) * step, min, max)
        fill.Size = UDim2.fromScale((v - min) / (max - min), 1)
        lbl.Text = string.format("%s: %s", text, tostring(math.floor(v * 100 + 0.5) / 100))
        cb(v)
    end
    set(default)

    local dragging = false
    local function fromInput(i)
        local rel = (i.Position.X - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1)
        set(min + math.clamp(rel, 0, 1) * (max - min))
    end
    bar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            fromInput(i)
        end
    end)
    bind(UserInputService.InputChanged, function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            fromInput(i)
        end
    end)
    bind(UserInputService.InputEnded, function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
end

local function addButton(page, text, cb)
    local r = row(page)
    local b = make("TextButton", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 13,
        TextColor3 = theme.text, Text = text,
    }, r)
    b.MouseButton1Click:Connect(cb)
    return b
end

local function addCycle(page, text, options, default, cb)
    local idx = table.find(options, default) or 1
    local b
    b = addButton(page, string.format("%s: %s", text, options[idx]), function()
        idx = idx % #options + 1
        b.Text = string.format("%s: %s", text, options[idx])
        cb(options[idx])
    end)
end

---------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------
local combat   = addTab("Combat")
local visuals  = addTab("Visuals")
local movement = addTab("Movement")
local misc     = addTab("Misc")

-- Combat
addToggle(combat, "Aim assist (hold RMB)", Cfg.Aim.Enabled, function(v) Cfg.Aim.Enabled = v end)
addSlider(combat, "Aim FOV (px)", 30, 500, Cfg.Aim.FOV, 5, function(v) Cfg.Aim.FOV = v end)
addSlider(combat, "Aim strength", 0.05, 1, Cfg.Aim.Strength, 0.05, function(v) Cfg.Aim.Strength = v end)
addCycle(combat, "Aim part", { "Head", "HumanoidRootPart" }, Cfg.Aim.Part, function(v) Cfg.Aim.Part = v end)
addToggle(combat, "Team check", Cfg.Aim.TeamCheck, function(v) Cfg.Aim.TeamCheck = v end)
addToggle(combat, "Wall check", Cfg.Aim.WallCheck, function(v) Cfg.Aim.WallCheck = v end)
addToggle(combat, "Show FOV circle", Cfg.Aim.ShowFOV, function(v) Cfg.Aim.ShowFOV = v end)

-- Visuals
addToggle(visuals, "ESP", Cfg.ESP.Enabled, function(v) Cfg.ESP.Enabled = v refreshAllESP() end)
addToggle(visuals, "Show names", Cfg.ESP.Names, function(v) Cfg.ESP.Names = v end)
addToggle(visuals, "Show distance", Cfg.ESP.Distance, function(v) Cfg.ESP.Distance = v end)
addToggle(visuals, "ESP team check (hide teammates)", Cfg.ESP.TeamCheck, function(v) Cfg.ESP.TeamCheck = v end)
addSlider(visuals, "ESP max distance", 100, 5000, Cfg.ESP.MaxDist, 50, function(v) Cfg.ESP.MaxDist = v end)
addToggle(visuals, "Fullbright", Cfg.Misc.Fullbright, function(v)
    Cfg.Misc.Fullbright = v
    if not v then restoreLighting() end
end)

-- Movement
addToggle(movement, "Walk speed", Cfg.Move.Speed, function(v)
    local hum = getHum()
    if v then
        orig.speed = hum and hum.WalkSpeed or 16
    elseif hum then
        hum.WalkSpeed = orig.speed or 16
    end
    Cfg.Move.Speed = v
end)
addSlider(movement, "Speed value", 16, 200, Cfg.Move.SpeedValue, 1, function(v) Cfg.Move.SpeedValue = v end)
addToggle(movement, "Jump power", Cfg.Move.Jump, function(v)
    local hum = getHum()
    if v then
        orig.jump = hum and hum.JumpPower or 50
    elseif hum then
        hum.JumpPower = orig.jump or 50
    end
    Cfg.Move.Jump = v
end)
addSlider(movement, "Jump value", 50, 300, Cfg.Move.JumpValue, 5, function(v) Cfg.Move.JumpValue = v end)
addToggle(movement, "Infinite jump", Cfg.Move.InfJump, function(v) Cfg.Move.InfJump = v end)
addToggle(movement, "Noclip", Cfg.Move.Noclip, function(v) Cfg.Move.Noclip = v end)
addToggle(movement, "Fly (WASD, Space/Ctrl)", Cfg.Move.Fly, function(v) Cfg.Move.Fly = v end)
addSlider(movement, "Fly speed", 10, 300, Cfg.Move.FlySpeed, 5, function(v) Cfg.Move.FlySpeed = v end)

-- Misc
addToggle(misc, "Anti-AFK", Cfg.Misc.AntiAFK, function(v) Cfg.Misc.AntiAFK = v end)
if setfpscap then
    addSlider(misc, "FPS cap", 30, 360, 144, 1, function(v) pcall(setfpscap, v) end)
end
addButton(misc, "Reset character", function()
    local hum = getHum()
    if hum then hum.Health = 0 end
end)
addButton(misc, "Rejoin server", function()
    TeleportService:Teleport(game.PlaceId, LocalPlayer)
end)

---------------------------------------------------------------------
-- Unload + hotkey
---------------------------------------------------------------------
local function unload()
    Cfg.Aim.Enabled, Cfg.ESP.Enabled, Cfg.Move.Fly = false, false, false
    stopFly()
    for p in pairs(espObjs) do clearESP(p) end
    restoreLighting()
    local hum = getHum()
    if hum then
        if orig.speed then hum.WalkSpeed = orig.speed end
        if orig.jump then hum.JumpPower = orig.jump end
    end
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    for _, o in ipairs(objects) do pcall(function() o:Destroy() end) end
    env.NullHubUnload = nil
end
env.NullHubUnload = unload

addButton(misc, "Unload hub", unload)

bind(UserInputService.InputBegan, function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.RightShift then
        main.Visible = not main.Visible
    end
end)

selectTab("Combat")
