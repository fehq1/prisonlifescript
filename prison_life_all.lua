-- Prison Life for Matcha: fling, vehicle fly, savepoints, gun mods, spinbot, Linoria menu.
local sections = {}

-- Menu: Linoria (https://github.com/ars240/Linoria-UI). This bridge offers the calls the features already use.
local UI
do
    local LIBRARY_URL = "https://raw.githubusercontent.com/ars240/Linoria-UI/main/linoria.lua"

    -- Stop the older hand-drawn menu if it is still running.
    local old = _G.PrisonLifeMenu
    if old then
        for _, drawing in ipairs(old.drawings) do pcall(function() drawing:Remove() end) end
        _G.PrisonLifeMenu = nil
    end

    local ok, source = pcall(httpget, LIBRARY_URL)
    if not ok or type(source) ~= "string" or not string.find(source, "CreateWindow", 1, true) then
        notify("Could not download the menu library", "Prison Life", 6)
        error("[Menu] download failed: " .. tostring(source))
    end
    loadstring(source)() -- Matcha drops the return value; the library also publishes a global
    local Library = (getgenv and getgenv().Linoria) or _G.Linoria
    if not Library then error("[Menu] library did not load") end

    local LAYOUT = { -- section name = { tab, side }
        ["Fling"] = { "Movement", "Left" }, ["Vehicle Fly"] = { "Movement", "Right" },
        ["Spinbot"] = { "Movement", "Right" }, ["Savepoints"] = { "Teleport", "Left" },
        ["Teleport"] = { "Teleport", "Right" }, ["Gun Mods"] = { "Guns", "Left" },
        ["Anti Riot Shield"] = { "Guns", "Right" },
    }

    local function unload()
        _G.PrisonLifeFling = nil -- ends the fling loop
        if _G.PrisonLifeSedan then pcall(_G.PrisonLifeSedan.shutdown) end
        for _, name in ipairs({ "PrisonLifeWaypoints", "PrisonLifeExtras" }) do
            local state = _G[name]
            if state then
                pcall(function() state.connection:Disconnect() end)
                for _, drawing in ipairs(state.drawings or {}) do pcall(function() drawing:Remove() end) end
                _G[name] = nil
            end
        end
        Library:Unload()
    end

    local keybindBox -- "Keybinds" groupbox on the Settings tab

    -- A box under the slider for typing an exact number. Enter applies it.
    local function addNumberInput(box, id)
        local slider = Library.Options[id]
        local input = box:AddInput(id .. "_input",
            { Numeric = true, Finished = true, Placeholder = "type a number, press Enter" })
        local syncing = false -- each control updates the other; this stops the loop
        local function show()
            syncing = true
            input:SetValue(tostring(slider.Value))
            syncing = false
        end
        slider:OnChanged(show)
        input:OnChanged(function(text)
            if syncing then return end
            local number = tonumber(text)
            if number then slider:SetValue(number) end -- clamps to the slider's range
            show() -- show what was actually applied
        end)
    end

    local function section(box, name)
        local methods = {}
        function methods:Toggle(id, label, default)
            box:AddToggle(id, { Text = label, Default = default == true })
        end
        function methods:SliderInt(id, label, min, max, default)
            box:AddSlider(id, { Text = label, Min = min, Max = max, Default = default or min, Rounding = 0 })
            addNumberInput(box, id)
        end
        function methods:Button(label, callback) box:AddButton(label, callback) end
        function methods:Text(label) box:AddLabel(label, true) end
        function methods:Keybind(id, key, title)
            title = title or name
            keybindBox:AddLabel(title):AddKeyPicker(id, { Default = string.char(key), Mode = "Hold",
                Modes = { "Hold" }, Text = title })
            local picker = Library.Options[id]
            -- GetKey returns 0 so only the picker's current (rebindable) key counts.
            return { IsEnabled = function() return picker:GetState() end, GetKey = function() return 0 end }
        end
        return methods
    end

    UI = {
        GetValue = function(id)
            local element = Library.Toggles[id] or Library.Options[id]
            if not element or element.Type == "KeyPicker" then return nil end
            return element.Value
        end,
        AddTab = function(title, build)
            local window = Library:CreateWindow({ Title = title, Center = true, AutoShow = true,
                Size = { 560, 520 }, ToggleKey = "Insert" })
            local tabs = {}
            for _, name in ipairs({ "Movement", "Teleport", "Guns", "Settings" }) do
                tabs[name] = window:AddTab(name)
            end
            keybindBox = tabs.Settings:AddRightGroupbox("Keybinds")
            keybindBox:AddLabel("Click a key, then press the new one", true)
            keybindBox:AddLabel("Open / hide menu"):AddKeyPicker("menu_key",
                { Default = "Insert", Mode = "Toggle", Modes = { "Toggle" }, NoUI = true, Text = "Menu" })
            Library.ToggleKeybind = Library.Options.menu_key
            build({ Section = function(_, name)
                local place = LAYOUT[name] or { "Settings", "Left" }
                local tab = tabs[place[1]]
                if place[2] == "Right" then return section(tab:AddRightGroupbox(name), name) end
                return section(tab:AddLeftGroupbox(name), name)
            end })
            tabs.Settings:AddLeftGroupbox("Menu"):AddButton("Unload script", unload)
            Library.ThemeManager:SetLibrary(Library)
            Library.ThemeManager:SetFolder("PrisonLife")
            Library.ThemeManager:ApplyToTab(tabs.Settings)
        end,
    }
end

do
-- Prison Life for Matcha: fling (G) and vehicle fly (F).
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local DEFAULTS = {
    forward = 50,    -- studs/s
    up = 40,         -- studs/s
    holdMs = 100,    -- how long the velocity is re-applied
    cooldownMs = 500,
    key = 0x47,      -- G; rebind in the menu
}

local run = {}
_G.PrisonLifeFling = run -- a newer execution replaces this and stops the old loop

local requested = false
local flipRequested = false
local keybind = nil -- widget returned by sec:Keybind
local warned = false

local function setting(id, default)
    local ok, value = pcall(UI.GetValue, id)
    if ok and type(value) == type(default) then return value end
    return default
end

local function finite(n)
    return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

-- Y is up. Only the horizontal part of the look vector is used for "forward".
local function flingVelocity(look, forward, up)
    local x, z = look.X, look.Z
    if not (finite(x) and finite(z)) then return nil end
    local length = math.sqrt(x * x + z * z)
    if length < 0.001 then return nil end
    return Vector3.new(x / length * forward, up, z / length * forward)
end

local function localBody()
    local character = LocalPlayer and LocalPlayer.Character
    if not character then return nil end
    local root = character:FindFirstChild("HumanoidRootPart")
    local humanoid = character:FindFirstChild("Humanoid")
    if not root or not humanoid or humanoid.Health <= 0 then return nil end
    return root, humanoid
end

local function fail(reason)
    if not warned then
        warned = true
        warn("[Fling] " .. reason)
        notify(reason, "Fling", 5)
    end
end

local function fling()
    local root = localBody()
    if not root then return end

    local ok, look = pcall(function()
        if setting("fling_camera", false) then
            return workspace.CurrentCamera.CFrame.LookVector
        end
        return root.CFrame.LookVector
    end)
    if not ok or not look then return fail("Could not read LookVector") end

    local velocity = flingVelocity(look,
        setting("fling_forward", DEFAULTS.forward),
        setting("fling_up", DEFAULTS.up))
    if not velocity then return end -- looking straight up/down

    local stopAt = tick() + setting("fling_hold", DEFAULTS.holdMs) / 1000
    repeat
        local current = localBody()
        if current ~= root or _G.PrisonLifeFling ~= run then return end
        local wrote, err = pcall(function()
            root.AssemblyLinearVelocity = velocity
        end)
        if not wrote then return fail("Velocity write failed: " .. tostring(err)) end
        task.wait()
    until tick() >= stopAt
end

-- Returns whether the bind is held, and which API reported it.
local function bindDown(keybind, id)
    if keybind then
        local ok, active = pcall(function() return keybind:IsEnabled() end)
        if ok and active == true then return true, "IsEnabled" end
    end
    if setting(id, false) then return true, "GetValue" end
    if keybind then
        local ok, down = pcall(function()
            local key = keybind:GetKey()
            return type(key) == "number" and key > 0 and iskeypressed(key)
        end)
        if ok and down == true then return true, "iskeypressed" end
    end
    return false
end

local SEAT_RANGE = 6 -- studs between HumanoidRootPart and the seat it sits in

local function near(a, b)
    return (a.Position - b.Position).Magnitude <= SEAT_RANGE
end

-- SeatPart is preferred. The scan covers a VM that does not expose it.
local function findSeat()
    local root, humanoid = localBody()
    if not root then return nil end
    local ok, seat = pcall(function() return humanoid.SeatPart end)
    if ok and seat then return seat, true end

    local best, bestDistance = nil, SEAT_RANGE
    for _, item in ipairs(workspace:GetDescendants()) do
        if item:IsA("VehicleSeat") then
            local distance = (item.Position - root.Position).Magnitude
            if distance <= bestDistance then best, bestDistance = item, distance end
        end
    end
    return best, false
end

-- Writes the seat's CFrame upright. Keeps its heading, or the camera's if the nose is vertical.
local function levelCar(seat)
    local look = seat.CFrame.LookVector
    if look.X * look.X + look.Z * look.Z < 0.1 then look = workspace.CurrentCamera.CFrame.LookVector end
    local p = seat.Position
    local target = Vector3.new(p.X, p.Y + 3, p.Z)
    seat.CFrame = CFrame.lookAt(target, Vector3.new(target.X + look.X, target.Y, target.Z + look.Z))
end

task.spawn(function()
    while _G.PrisonLifeFling == run do
        if flipRequested then
            flipRequested = false
            local ok, err = pcall(function()
                local seat = findSeat()
                if seat then levelCar(seat) end
            end)
            if not ok then warn("[Fly] flip failed: " .. tostring(err)) end
        end
        task.wait(0.05)
    end
end)

sections[#sections + 1] = function(tab)
    local sec = tab:Section("Fling", "Left")
    sec:Toggle("fling_enabled", "Enabled", true)
    -- Matcha requires a Keybind to directly follow a Toggle.
    keybind = sec:Keybind("fling_key", DEFAULTS.key, "hold")
    sec:SliderInt("fling_forward", "Forward power", 0, 250, DEFAULTS.forward)
    sec:SliderInt("fling_up", "Up power", 0, 200, DEFAULTS.up)
    sec:SliderInt("fling_hold", "Push time (ms)", 0, 500, DEFAULTS.holdMs)
    sec:SliderInt("fling_cooldown", "Cooldown (ms)", 0, 3000, DEFAULTS.cooldownMs)
    sec:Toggle("fling_camera", "Aim with camera", false)
    sec:Button("Fling now", function() requested = true end)

    sec:Button("Flip upright", function() flipRequested = true end)
end

task.spawn(function()
    local wasDown = false
    local nextAllowed = 0
    while _G.PrisonLifeFling == run do
        local down = bindDown(keybind, "fling_key")
        local pressed = down and not wasDown and isrbxactive()
        wasDown = down

        if (pressed or requested) and setting("fling_enabled", true) and tick() >= nextAllowed then
            nextAllowed = tick() + setting("fling_cooldown", DEFAULTS.cooldownMs) / 1000
            fling()
        end
        requested = false
        task.wait()
    end
end)


notify("Loaded. Insert = menu. Keys are in Settings.", "Fling", 4)
end

do
-- Savepoints and teleport
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer

-- Fixed world positions supplied by the script owner.
local WAYPOINTS = {
    { id = "prison", position = Vector3.new(888.238, 99.990, 2365.744), title = "Prison", color = Color3.fromRGB(80, 170, 255) },
    { id = "yard", position = Vector3.new(778.967, 98.000, 2477.802), title = "Yard", color = Color3.fromRGB(90, 230, 120) },
    { id = "criminal_base", position = Vector3.new(-935.731, 94.129, 2057.857), title = "Criminal Base", color = Color3.fromRGB(255, 80, 80) },
    { id = "armory", position = Vector3.new(829.679, 99.977, 2246.694), title = "Armory", color = Color3.fromRGB(255, 200, 60) },
}

local previous = _G.PrisonLifeWaypoints
if previous then
    if previous.connection then pcall(function() previous.connection:Disconnect() end) end
    for _, drawing in ipairs(previous.drawings) do pcall(function() drawing:Remove() end) end
end
local run = { drawings = {} }
_G.PrisonLifeWaypoints = run

local function rootPart()
    local character = LocalPlayer and LocalPlayer.Character
    return character and character:FindFirstChild("HumanoidRootPart")
end

for _, waypoint in ipairs(WAYPOINTS) do
    local dot = Drawing.new("Circle")
    dot.Radius, dot.NumSides, dot.Thickness = 5, 16, 2
    dot.Color, dot.Visible = waypoint.color, false
    local label = Drawing.new("Text")
    label.Center, label.Outline = true, true
    label.Color, label.Visible = waypoint.color, false
    waypoint.dot, waypoint.label = dot, label
    run.drawings[#run.drawings + 1] = dot
    run.drawings[#run.drawings + 1] = label
end

local function teleport(waypoint)
    local root, goal = rootPart(), waypoint.position
    if not root or not goal then return notify("Cannot teleport right now", "Waypoints", 3) end
    local target = Vector3.new(goal.X, goal.Y + 2, goal.Z) -- slightly above, so you do not clip the floor
    local ok, err = pcall(function()
        local look = root.CFrame.LookVector
        root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        root.CFrame = CFrame.lookAt(target, Vector3.new(target.X + look.X, target.Y, target.Z + look.Z))
    end)
    if not ok then return warn("[Waypoints] teleport failed: " .. tostring(err)) end

    task.wait(0.5) -- then check whether it held
    local away = (root.Position - target).Magnitude
    print(string.format("[Waypoints] %s: %.0f studs from target after 0.5s", waypoint.title, away))
end

sections[#sections + 1] = function(tab)
    local show = tab:Section("Savepoints", "Left")
    show:Toggle("wp_show", "Show savepoints", true)
    local travel = tab:Section("Teleport", "Left")
    for _, waypoint in ipairs(WAYPOINTS) do
        show:Toggle("wp_" .. waypoint.id, waypoint.title, true)
        travel:Button("Teleport: " .. waypoint.title, function()
            task.spawn(function() teleport(waypoint) end)
        end)
    end
end

run.connection = RunService.RenderStepped:Connect(function()
    if _G.PrisonLifeWaypoints ~= run then return end
    local root = rootPart()
    for _, waypoint in ipairs(WAYPOINTS) do
        local visible = false
        if waypoint.position and UI.GetValue("wp_show") ~= false and UI.GetValue("wp_" .. waypoint.id) ~= false then
            local screen, onScreen = WorldToScreen(waypoint.position)
            if onScreen then
                visible = true
                waypoint.dot.Position = screen
                local text = waypoint.title
                if root then
                    text = text .. string.format(" [%.0f studs]", (root.Position - waypoint.position).Magnitude)
                end
                waypoint.label.Text = text
                waypoint.label.Position = Vector2.new(screen.X, screen.Y - 24)
            end
        end
        waypoint.dot.Visible = visible
        waypoint.label.Visible = visible
    end
end)

notify("Savepoints are in the menu.", "Waypoints", 4)
end

-- Gun mods and spinbot
do
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local LocalPlayer = Players.LocalPlayer

    -- Stat names come from public Prison Life scripts for older builds: candidates, not verified.
    -- Only values that exist as numbers in the running game are changed.
    local GUN_KEYS = { "CurrentAmmo", "MaxAmmo", "StoredAmmo", "FireRate" }

    -- Gun names supplied by the script owner. Compared ignoring case.
    local GUNS = {}
    for _, name in ipairs({ "Remington 870", "AK-47", "M700", "Revolver", "FAL", "MP5", "M4A1" }) do
        GUNS[string.lower(name)] = true
    end

    local previous = _G.PrisonLifeExtras
    if previous then
        pcall(function() previous.connection:Disconnect() end)
    end
    local run = {}
    _G.PrisonLifeExtras = run

    local function setting(id, default)
        local ok, value = pcall(UI.GetValue, id)
        if ok and type(value) == type(default) then return value end
        return default
    end

    local function body()
        local character = LocalPlayer and LocalPlayer.Character
        if not character then return nil end
        local root = character:FindFirstChild("HumanoidRootPart")
        local humanoid = character:FindFirstChild("Humanoid")
        if not root or not humanoid or humanoid.Health <= 0 then return nil end
        return character, root, humanoid
    end

    local function wantedStats()
        local wanted = {}
        if setting("gun_ammo", false) then
            local amount = setting("gun_amount", 9999)
            wanted.CurrentAmmo, wanted.MaxAmmo, wanted.StoredAmmo = amount, amount, amount
        end
        if setting("gun_rate", false) then wanted.FireRate = setting("gun_delay", 30) / 1000 end
        return wanted
    end

    -- Listed guns you carry, in your hands or in the Backpack.
    local function carriedGuns(character)
        local guns, names = {}, {}
        for _, container in ipairs({ character, LocalPlayer:FindFirstChild("Backpack") }) do
            for _, item in ipairs(container:GetChildren()) do
                if item.ClassName == "Tool" and GUNS[string.lower(item.Name)] then
                    guns[#guns + 1] = item
                    names[#names + 1] = item.Name
                end
            end
        end
        table.sort(names)
        return guns, table.concat(names, ", ")
    end

    local cache, scannedFor, lastApply, reported = nil, nil, 0, nil
    local rescan = false

    local function applyGunMods(character)
        local wanted = wantedStats()
        if not next(wanted) then return end
        local guns, names = carriedGuns(character)
        if #guns == 0 then return end

        local fromAttributes = 0
        for _, gun in ipairs(guns) do
            for key, value in pairs(wanted) do
                local ok, current = pcall(function() return gun:GetAttribute(key) end)
                if ok and type(current) == "number" then
                    fromAttributes = fromAttributes + 1 -- found; write only when it differs
                    if current ~= value then pcall(function() gun:SetAttribute(key, value) end) end
                end
            end
        end

        -- A GC scan is slow, so scan only when the carried guns change.
        if scannedFor ~= names or rescan then
            local ok, result = pcall(getgc, GUN_KEYS)
            cache = ok and result or nil
            scannedFor, rescan, reported = names, false, nil
            if not ok then warn("[Gun] GC scan failed: " .. tostring(result)) end
        end
        local found = cache and #cache or 0
        if found > 0 then
            local ok, err = pcall(applygc, cache, wanted)
            if not ok then warn("[Gun] GC write failed: " .. tostring(err)) end
        end

        local summary = string.format("[Gun] %s: attributes=%d gcEntries=%d", names, fromAttributes, found)
        if summary ~= reported then
            print(summary)
            reported = summary
        end
    end

    local angle, lastFrame, spinFailed = 0, tick(), false

    local function spin(root, humanoid, dt)
        local ok, sitting = pcall(function() return humanoid.Sit end)
        if ok and sitting == true then return end
        angle = (angle + math.rad(setting("spin_speed", 720)) * dt) % (2 * math.pi)
        local wrote, err = pcall(function()
            local p = root.Position
            root.CFrame = CFrame.lookAt(p, Vector3.new(p.X + math.sin(angle), p.Y, p.Z + math.cos(angle)))
        end)
        if not wrote then
            spinFailed = true
            warn("[Spin] CFrame write failed: " .. tostring(err))
        end
    end

    run.connection = RunService.RenderStepped:Connect(function()
        if _G.PrisonLifeExtras ~= run then return end
        local now = tick()
        local dt = math.min(now - lastFrame, 0.1)
        lastFrame = now

        local character, root, humanoid = body()
        if not character then return end

        if setting("spin_on", false) and not spinFailed then spin(root, humanoid, dt) end

        if now - lastApply >= 1 then
            lastApply = now
            applyGunMods(character)
        end
    end)

    sections[#sections + 1] = function(tab)
        local gun = tab:Section("Gun Mods", "Left")
        gun:Toggle("gun_ammo", "Custom ammo", false)
        gun:SliderInt("gun_amount", "Ammo amount", 1, 9999, 9999)
        gun:Toggle("gun_rate", "Custom fire speed", false)
        gun:SliderInt("gun_delay", "Shot delay ms (lower = faster)", 1, 1000, 30)
        gun:Button("Rescan weapon", function() rescan = true end)
    end
end

-- Vehicle fly (owner's Sedan script) and anti riot shield
do
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local LocalPlayer = Players.LocalPlayer

    local previous = _G.PrisonLifeSedan
    if previous then pcall(previous.shutdown) end
    local run = {}
    _G.PrisonLifeSedan = run

    local target, previousSubject = nil, nil
    local keys = {}
    local wasDown, lastShield, shieldWarned = false, 0, false

    local function setting(id, default)
        local ok, value = pcall(UI.GetValue, id)
        if ok and type(value) == type(default) then return value end
        return default
    end

    local function held(name)
        local bind = keys[name]
        return bind ~= nil and bind:IsEnabled() == true
    end

    local function findClosestSedanParts()
        local container = workspace:FindFirstChild("CarContainer")
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not container or not root then return nil end

        local best, bestDistance = nil, math.huge
        for _, child in ipairs(container:GetChildren()) do
            if child:IsA("Model") and child.Name == "Sedan" then
                local body, wheels = child:FindFirstChild("Body"), child:FindFirstChild("Wheels")
                local seat = body and body:FindFirstChild("VehicleSeat")
                local main = body and body:FindFirstChild("Main")
                if wheels and seat and seat:IsA("BasePart") and main and main:IsA("BasePart") then
                    local wheelParts = {}
                    for _, wheel in ipairs(wheels:GetDescendants()) do
                        if wheel:IsA("BasePart") then wheelParts[#wheelParts + 1] = wheel end
                    end
                    local distance = (seat.Position - root.Position).Magnitude
                    if #wheelParts > 0 and distance < bestDistance then
                        best, bestDistance = { seat = seat, main = main, wheels = wheelParts }, distance
                    end
                end
            end
        end
        return best
    end

    local function push(part, velocity)
        pcall(function()
            part.AssemblyLinearVelocity = velocity
            part.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
        end)
    end

    local function applyVelocity(velocity)
        if not target then return end
        push(target.seat, velocity)
        push(target.main, velocity)
        for _, wheel in ipairs(target.wheels) do push(wheel, velocity) end
    end

    local function stop()
        if not target then return end
        applyVelocity(Vector3.new(0, 0, 0))
        target = nil
        if previousSubject then
            pcall(function() workspace.CurrentCamera.CameraSubject = previousSubject end)
            previousSubject = nil
        end
        notify("OFF", "Vehicle Fly", 2)
    end

    local function start()
        target = findClosestSedanParts()
        if not target then return notify("No Sedan seat/main/wheels found", "Vehicle Fly", 3) end
        if setting("fly_follow", true) then
            pcall(function()
                previousSubject = workspace.CurrentCamera.CameraSubject
                workspace.CurrentCamera.CameraSubject = target.seat
            end)
        end
        notify("ON (seat + main + " .. #target.wheels .. " wheels)", "Vehicle Fly", 2)
    end

    local function fly()
        local camera = workspace.CurrentCamera
        local speed = setting("fly_speed", 600)
        local forward, right = camera.CFrame.LookVector, camera.CFrame.RightVector
        local x, y, z = 0, 0, 0
        local function add(v, scale) x, y, z = x + v.X * scale, y + v.Y * scale, z + v.Z * scale end
        if isrbxactive() then
            if iskeypressed(0x57) then add(forward, speed) end
            if iskeypressed(0x53) then add(forward, -speed) end
            if iskeypressed(0x44) then add(right, speed) end
            if iskeypressed(0x41) then add(right, -speed) end
            if held("up") then y = y + speed end
            if held("down") then y = y - speed end
        end
        applyVelocity(Vector3.new(x, y, z))
    end

    local function removeShields()
        for _, player in ipairs(Players:GetPlayers()) do
            local character = player ~= LocalPlayer and player.Character
            local shield = character and character:FindFirstChild("RiotShieldPart")
            if shield and shield:IsA("BasePart") then
                local ok, err = pcall(function()
                    if shield.Size.Magnitude > 0 then
                        shield.Size = Vector3.new(0, 0, 0)
                        shield.CanCollide = false
                    end
                end)
                if not ok and not shieldWarned then
                    shieldWarned = true
                    warn("[Shield] could not change the shield: " .. tostring(err))
                end
            end
        end
    end

    run.connection = RunService.Heartbeat:Connect(function()
        if _G.PrisonLifeSedan ~= run then return end
        local down = held("toggle")
        local pressed = down and not wasDown
        wasDown = down
        if pressed and setting("fly_enabled", true) then
            if target then stop() else start() end
        end
        if target and not setting("fly_enabled", true) then stop() end
        if target then fly() end

        if tick() - lastShield >= 1 then
            lastShield = tick()
            if setting("shield_on", true) then removeShields() end
        end
    end)

    run.shutdown = function()
        pcall(stop)
        pcall(function() run.connection:Disconnect() end)
        _G.PrisonLifeSedan = nil
    end

    sections[#sections + 1] = function(tab)
        local section = tab:Section("Vehicle Fly", "Right")
        section:Toggle("fly_enabled", "Enabled", true)
        keys.toggle = section:Keybind("fly_key", 0x50, "Vehicle fly")   -- P
        keys.up = section:Keybind("fly_up", 0x45, "Fly up")             -- E
        keys.down = section:Keybind("fly_down", 0x51, "Fly down")       -- Q
        section:SliderInt("fly_speed", "Speed", 10, 1000, 600)
        section:Toggle("fly_follow", "Camera follows car", true)
        section:Text("WASD to move")

        local shield = tab:Section("Anti Riot Shield", "Right")
        shield:Toggle("shield_on", "Enabled", true)
    end
end

sections[#sections + 1] = function(tab)
    local spinSection = tab:Section("Spinbot", "Right")
    spinSection:Toggle("spin_on", "Enabled", false)
    spinSection:SliderInt("spin_speed", "Degrees per second", 90, 2000, 720)
end

UI.AddTab("Prison Life", function(tab)
    for _, draw in ipairs(sections) do draw(tab) end
end)
