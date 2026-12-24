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
        ["Spinbot"] = { "Movement", "Right" }, 
        ["Teleport"] = { "Teleport", "Left" }, ["Gun Mods"] = { "Guns", "Left" },
        ["Anti Riot Shield"] = { "Guns", "Right" },
        ["Auto Arrest"] = { "Arrest", "Left" }, ["Rage"] = { "Arrest", "Right" },
        ["Gun Teleport"] = { "Teleport", "Right" },
        ["Return After Death"] = { "Movement", "Left" },
    }

    local function unload()
        _G.PrisonLifeFling = nil -- ends the fling loop
        if _G.PrisonLifeSedan then pcall(_G.PrisonLifeSedan.shutdown) end
        if _G.PrisonLifeExtras then pcall(_G.PrisonLifeExtras.restore) end
        _G.PrisonLifeReturn = nil
        _G.PrisonLifeFlip = nil
        for _, name in ipairs({ "PrisonLifeWaypoints", "PrisonLifeExtras" }) do
            local state = _G[name]
            if state then
                pcall(function() state.connection:Disconnect() end)
                for _, drawing in ipairs(state.drawings or {}) do pcall(function() drawing:Remove() end) end
                _G[name] = nil
            end
        end
        _G.PrisonLifeArrest = nil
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
        function methods:Dropdown(id, label, values)
            box:AddDropdown(id, { Text = label, Values = values, Default = 1 })
        end
        function methods:MultiDropdown(id, label, values, default)
            box:AddDropdown(id, { Text = label, Values = values, Default = default, Multi = true })
        end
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
        SetValue = function(id, value)
            if Library.Toggles[id] then Library.Toggles[id]:SetValue(value) end
        end,
        SetList = function(id, values, fallback)
            local dropdown = Library.Options[id]
            if not dropdown then return end
            dropdown:SetValues(values) -- clears the selection if that name is gone
            if dropdown.Value == nil then dropdown:SetValue(fallback) end
        end,
        IsOpen = function() return Library.Toggled == true end,
        AddTab = function(title, build)
            local window = Library:CreateWindow({ Title = title, Center = true, AutoShow = true,
                Size = { 560, 520 }, ToggleKey = "Insert" })
            local tabs = {}
            for _, name in ipairs({ "Movement", "Teleport", "Guns", "Arrest", "Settings" }) do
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

            local configs = Library.SaveManager
            configs:SetLibrary(Library)
            configs:IgnoreThemeSettings()
            -- Number boxes mirror their sliders. Auto arrest never turns itself on from a config.
            local ignored = { "cuffs_on", "cuffs_target", "rage_on", "SaveManager_ConfigName", "SaveManager_ConfigList" }
            for id in pairs(Library.Options) do
                if string.sub(id, -6) == "_input" then ignored[#ignored + 1] = id end
            end
            configs:SetIgnoreIndexes(ignored)
            configs:SetFolder("PrisonLife/configs")
            configs:BuildConfigSection(tabs.Settings)
            configs:LoadAutoloadConfig()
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
_G.PrisonLifeFlip = function() flipRequested = true end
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
-- Teleports
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

-- Fixed world positions supplied by the script owner.
local WAYPOINTS = {
    { id = "prison", position = Vector3.new(888.238, 99.990, 2365.744), title = "Prison" },
    { id = "yard", position = Vector3.new(778.967, 98.000, 2477.802), title = "Yard" },
    { id = "criminal_base", position = Vector3.new(-935.731, 94.129, 2057.857), title = "Criminal Base" },
    { id = "armory", position = Vector3.new(829.679, 99.977, 2246.694), title = "Armory" },
    { id = "cafeteria", position = Vector3.new(901.37, 99.99, 2299.91), title = "Cafeteria" },
    { id = "guard_station", position = Vector3.new(829.99, 99.99, 2295.10), title = "Guard Station" },
    { id = "cells", position = Vector3.new(920.01, 99.99, 2442.30), title = "Prison Cells" },
    { id = "roof", position = Vector3.new(932.23, 118.99, 2365.07), title = "Roof" },
    { id = "g_rem_crim", position = Vector3.new(-938.22, 94.31, 2039.17), title = "Remington (Criminal)", gun = true },
    { id = "g_ak47", position = Vector3.new(-931.39, 94.37, 2039.39), title = "AK-47", gun = true },
    { id = "g_m700_crim", position = Vector3.new(-919.96, 95.01, 2036), title = "M700 (Criminal)", gun = true },
    { id = "g_fal", position = Vector3.new(-902.34, 94.35, 2047.93), title = "FAL", gun = true },
    { id = "g_mp5", position = Vector3.new(813.16, 100.88, 2229), title = "MP5", gun = true },
    { id = "g_rem_cop", position = Vector3.new(820.64, 100.88, 2228.95), title = "Remington (Cop)", gun = true },
    { id = "g_m700_cop", position = Vector3.new(836.09, 100.74, 2229.32), title = "M700 (Cop)", gun = true },
    { id = "g_m4a1", position = Vector3.new(847.71, 100.74, 2229.33), title = "M4A1", gun = true },
}

local previous = _G.PrisonLifeWaypoints
if previous then
    if previous.connection then pcall(function() previous.connection:Disconnect() end) end
    for _, drawing in ipairs(previous.drawings) do pcall(function() drawing:Remove() end) end
end
local function rootPart()
    local character = LocalPlayer and LocalPlayer.Character
    return character and character:FindFirstChild("HumanoidRootPart")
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
    local travel = tab:Section("Teleport", "Left")
    local gunTravel = tab:Section("Gun Teleport", "Right")
    for _, waypoint in ipairs(WAYPOINTS) do
        local buttons = waypoint.gun and gunTravel or travel
        buttons:Button("Teleport: " .. waypoint.title, function()
            task.spawn(function() teleport(waypoint) end)
        end)
    end
end
end

-- Gun mods and spinbot
do
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local LocalPlayer = Players.LocalPlayer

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

    -- Attribute names (FireRate, ReloadTime, AutoFire, MaxAmmo, CurrentAmmo) come from the
    -- "Check It v2" script supplied by the owner.
    local originals = {} -- [tool name .. attribute] = value before this script changed it
    local reported = nil

    local function carriedTools(character)
        local tools = {}
        local function collect(container)
            if not container then return end
            for _, item in ipairs(container:GetChildren()) do
                if item.ClassName == "Tool" then tools[#tools + 1] = item end
            end
        end
        collect(character)
        collect(LocalPlayer:FindFirstChild("Backpack"))
        return tools
    end

    -- value == nil means the feature is off: put back what was there before.
    local function override(tool, attribute, value)
        local key = tool.Name .. "." .. attribute
        local current = tool:GetAttribute(attribute)
        if value == nil then
            value = originals[key]
        elseif originals[key] == nil and current ~= value then
            originals[key] = current
        end
        if value ~= nil and current ~= value then tool:SetAttribute(attribute, value) end
    end

    local gunsWereActive = false

    -- Used by unload: put back every gun value this script changed.
    run.restore = function()
        local character = LocalPlayer.Character
        if not character then return end
        for _, tool in ipairs(carriedTools(character)) do
            for _, attribute in ipairs({ "FireRate", "ReloadTime", "AutoFire" }) do
                local original = originals[tool.Name .. "." .. attribute]
                if original ~= nil then pcall(function() tool:SetAttribute(attribute, original) end) end
            end
        end
    end

    local function applyGunMods(character)
        local active = setting("gun_rate", false) or setting("gun_reload", false)
            or setting("gun_shotgun", false) or setting("gun_m9", false) or setting("gun_ammo", false)
        if not active and not gunsWereActive then return end
        gunsWereActive = active
        local names = {}
        for _, tool in ipairs(carriedTools(character)) do
            local ok, err = pcall(function()
                if tool:GetAttribute("FireRate") ~= nil then
                    override(tool, "FireRate", setting("gun_rate", false) and setting("gun_delay", 100) / 1000 or nil)
                    names[#names + 1] = tool.Name
                end
                if tool:GetAttribute("ReloadTime") ~= nil then
                    override(tool, "ReloadTime", setting("gun_reload", false) and setting("gun_reloadms", 10) / 1000 or nil)
                end
                if tool.Name == "Remington 870" then
                    override(tool, "AutoFire", setting("gun_shotgun", false) or nil)
                elseif tool.Name == "M9" then
                    override(tool, "AutoFire", setting("gun_m9", false) or nil)
                end
                if setting("gun_ammo", false) and GUNS[string.lower(tool.Name)] then
                    for _, attribute in ipairs({ "MaxAmmo", "CurrentAmmo" }) do
                        if tool:GetAttribute(attribute) ~= nil then
                            tool:SetAttribute(attribute, setting("gun_amount", 9999))
                        end
                    end
                end
            end)
            if not ok then warn("[Gun] " .. tool.Name .. ": " .. tostring(err)) end
        end
        table.sort(names)
        local summary = table.concat(names, ", ")
        if summary ~= "" and summary ~= reported then
            print("[Gun] weapons with a FireRate attribute: " .. summary)
            reported = summary
        end
    end

    local angle, lastFrame, lastApply, spinFailed = 0, tick(), 0, false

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

        if now - lastApply >= 0.3 then
            lastApply = now
            applyGunMods(character)
        end
    end)

    sections[#sections + 1] = function(tab)
        local gun = tab:Section("Gun Mods", "Left")
        gun:Toggle("gun_rate", "Custom fire rate", false)
        gun:SliderInt("gun_delay", "Shot delay ms (lower = faster)", 1, 1000, 100)
        gun:Toggle("gun_reload", "Custom reload time", false)
        gun:SliderInt("gun_reloadms", "Reload time ms (M9 / Taser)", 10, 5000, 10)
        gun:Toggle("gun_shotgun", "Shotgun full auto", false)
        gun:Toggle("gun_m9", "M9 full auto", false)
        gun:Toggle("gun_ammo", "Custom ammo", false)
        gun:SliderInt("gun_amount", "Ammo amount", 1, 9999, 9999)
    end
end

-- Auto handcuff, ported from the owner-supplied "Check It v2" script
do
    local Players = game:GetService("Players")
    local LocalPlayer = Players.LocalPlayer

    local run = {}
    _G.PrisonLifeArrest = run

    local ALL = "All Targets"
    local target, startedAt, offsetX, offsetZ = nil, 0, 0, 0
    local nextIndex, lastClick, lastWarning, lastDeath = 0, 0, 0, -10
    local lastList, lastListAt = "", 0

    -- Team name fragments. "inmate" is the assumed name of the prisoner team.
    local TEAMS = {
        Criminals = { "criminal" },
        Prisoners = { "inmate", "prisoner" },
        Police = { "guard", "police" },
    }
    local TEAM_CHOICES = { "Criminals", "Prisoners", "Police" }

    local function teamChoice(player)
        local teamName = player.Team and string.lower(player.Team.Name) or ""
        for choice, fragments in pairs(TEAMS) do
            for _, fragment in ipairs(fragments) do
                if string.find(teamName, fragment) then return choice end
            end
        end
        return nil
    end

    local function selected(id, choice)
        return choice ~= nil and (UI.GetValue(id) or {})[choice] == true
    end

    -- Prisoners count only while Hostile or Trespassing, as in the source script.
    local function arrestable(player)
        if player == LocalPlayer then return false end
        local choice = teamChoice(player)
        if not selected("cuffs_teams", choice) then return false end
        if choice ~= "Prisoners" then return true end
        local character = player.Character
        return character ~= nil and (character:GetAttribute("Hostile") or character:GetAttribute("Trespassing")) and true or false
    end

    local function candidates()
        local list = {}
        for _, player in ipairs(Players:GetPlayers()) do
            if arrestable(player) then list[#list + 1] = player end
        end
        return list
    end

    local raging = false -- which mode the current target belongs to

    local function hasForceField(character)
        for _, child in ipairs(character:GetChildren()) do
            if child.ClassName == "ForceField" then return true end
        end
        return false
    end

    -- Car layout from the in-game dump: seats live under workspace.CarContainer.
    local SEAT_RADIUS = 3 -- studs from a car seat that counts as sitting in it
    local carSeats, carSeatsAt = {}, -10

    local function inCar(character, humanoid)
        local root = character:FindFirstChild("HumanoidRootPart")
        if not root then return false end
        if tick() - carSeatsAt >= 2 then -- the list is rebuilt rarely; positions are read live
            carSeats, carSeatsAt = {}, tick()
            local container = workspace:FindFirstChild("CarContainer")
            if container then
                for _, item in ipairs(container:GetDescendants()) do
                    if item.ClassName == "VehicleSeat" or item.ClassName == "Seat" then
                        carSeats[#carSeats + 1] = item
                    end
                end
            end
        end
        local position = root.Position
        for _, seat in ipairs(carSeats) do
            if seat.Parent and (seat.Position - position).Magnitude <= SEAT_RADIUS then return true end
        end
        return false
    end

    -- Returns whether to attack, and whether the player was only skipped for now.
    local function rageTarget(player)
        if player == LocalPlayer then return false end
        local character = player.Character
        local humanoid = character and character:FindFirstChild("Humanoid")
        if not humanoid or humanoid.Health <= 0 then return false end
        if not selected("rage_teams", teamChoice(player)) then return false end
        if not UI.GetValue("rage_forcefield") and hasForceField(character) then return false, true end
        if not UI.GetValue("rage_cars") and inCar(character, humanoid) then return false, true end
        return true
    end

    local function turnOff(reason)
        target = nil
        UI.SetValue("cuffs_on", false)
        UI.SetValue("rage_on", false)
        notify(reason, raging and "Rage" or "Auto Arrest", 3)
    end

    local function refreshList()
        local names = { ALL }
        for _, player in ipairs(candidates()) do names[#names + 1] = player.Name end
        local key = table.concat(names, "|")
        if key ~= lastList then
            lastList = key
            UI.SetList("cuffs_target", names, ALL)
        end
    end

    -- One step. It never yields, so it is safe to run inside pcall.
    local function step()
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChild("Humanoid")
        if humanoid and humanoid.Health <= 0 then lastDeath = tick() end

        local rage = UI.GetValue("rage_on") == true
        if rage ~= raging then
            raging, target = rage, nil
            if rage then
                UI.SetValue("cuffs_on", false) -- only one of the two can drive your character
                notify("Rage enabled", "Rage", 3)
            end
        end
        if not rage and not UI.GetValue("cuffs_on") then target = nil return end
        if tick() - lastDeath < 5 then return turnOff("Wait 5 seconds after dying") end

        if not rage then
            local team = LocalPlayer.Team
            local teamName = team and string.lower(team.Name) or ""
            if not (string.find(teamName, "guard") or string.find(teamName, "police")) then
                return turnOff("You are not on the Guards team")
            end
        end

        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not root then return end
        -- Arrest needs the cuffs in hand; rage uses whatever you are holding.
        if not rage and not character:FindFirstChild("Cuffs") and not character:FindFirstChild("Handcuffs") then
            target = nil
            if tick() - lastWarning > 4 then
                lastWarning = tick()
                notify("Hold the handcuffs", "Auto Arrest", 3)
            end
            return
        end

        if target then
            if not rage and target.Parent and not arrestable(target) then
                notify("Arrested " .. target.Name, "Auto Arrest", 3)
                target = nil
            elseif not target.Parent or tick() - startedAt > 5.5 or (rage and not rageTarget(target)) then
                target = nil
            end
        end

        if not target then
            local wanted = UI.GetValue("cuffs_target") or ALL
            local list = {}
            if rage then
                local waiting = false
                for _, player in ipairs(Players:GetPlayers()) do
                    local attack, skipped = rageTarget(player)
                    if attack then list[#list + 1] = player end
                    waiting = waiting or skipped == true
                end
                -- Everyone left is protected or driving: stay on and check again.
                if #list == 0 and waiting then return end
            else
                for _, player in ipairs(candidates()) do
                    if wanted == ALL or player.Name == wanted then list[#list + 1] = player end
                end
            end
            if #list == 0 then return turnOff("No targets") end
            nextIndex = nextIndex % #list + 1 -- rotate, so one stuck target does not block the rest
            target, startedAt = list[nextIndex], tick()
            local angle, distance = math.random() * 2 * math.pi, 2.5 + math.random() * 1.5
            offsetX, offsetZ = math.cos(angle) * distance, math.sin(angle) * distance
            notify((rage and "Targeting " or "Arresting ") .. target.Name, rage and "Rage" or "Auto Arrest", 2)
        end

        local theirRoot = target.Character and target.Character:FindFirstChild("HumanoidRootPart")
        if not theirRoot then target = nil return end
        local p = theirRoot.Position
        root.Position = Vector3.new(p.X + offsetX, p.Y, p.Z + offsetZ)
        pcall(function() workspace.CurrentCamera.lookAt(root.Position, p) end)

        -- No clicking while the menu is open, or the click would land on the menu.
        if tick() - lastClick > 0.15 and isrbxactive() and not UI.IsOpen() then
            lastClick = tick()
            mouse1click()
        end
    end

    task.spawn(function()
        while _G.PrisonLifeArrest == run do
            local ok, err = pcall(step)
            if ok and tick() - lastListAt >= 1 then
                lastListAt = tick()
                ok, err = pcall(refreshList)
            end
            if not ok then
                warn("[Arrest] " .. tostring(err))
                UI.SetValue("cuffs_on", false)
                UI.SetValue("rage_on", false)
                task.wait(1)
            end
            local busy = UI.GetValue("cuffs_on") or UI.GetValue("rage_on")
            task.wait(busy and 0 or 0.1)
        end
    end)

    sections[#sections + 1] = function(tab)
        local section = tab:Section("Auto Arrest", "Left")
        section:Toggle("cuffs_on", "Auto handcuff", false)
        section:MultiDropdown("cuffs_teams", "Teams to arrest", TEAM_CHOICES, { "Criminals", "Prisoners" })
        section:Dropdown("cuffs_target", "Arrest target", { ALL })
        section:Text("Hold the handcuffs, then close the menu")

        local rage = tab:Section("Rage", "Right")
        rage:Toggle("rage_on", "Rage", false)
        rage:MultiDropdown("rage_teams", "Teams to target", TEAM_CHOICES, { "Criminals" })
        rage:Toggle("rage_forcefield", "Include force field players", false)
        rage:Toggle("rage_cars", "Include players in cars", false)
        rage:Text("Hold a weapon, then close the menu")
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

    local angularSupported = true -- some Matcha builds reject AssemblyAngularVelocity

    local function push(part, velocity)
        pcall(function() part.AssemblyLinearVelocity = velocity end)
        if angularSupported then
            angularSupported = pcall(function() part.AssemblyAngularVelocity = Vector3.new(0, 0, 0) end)
        end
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
        section:Button("Flip upright", function() if _G.PrisonLifeFlip then _G.PrisonLifeFlip() end end)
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

-- Return after death
do
    local Players = game:GetService("Players")
    local LocalPlayer = Players.LocalPlayer

    local run = {}
    _G.PrisonLifeReturn = run

    local lastPosition, deathPosition, aliveKey = nil, nil, nil
    local dead, returnAt, wasDown, requested = false, nil, false, false
    local keybind

    local function teleportBack(root)
        local target = Vector3.new(deathPosition.X, deathPosition.Y + 2, deathPosition.Z)
        local look = root.CFrame.LookVector
        root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        root.CFrame = CFrame.lookAt(target, Vector3.new(target.X + look.X, target.Y, target.Z + look.Z))
    end

    local function markDeath()
        if dead or not lastPosition then return end
        dead, deathPosition, returnAt = true, lastPosition, nil
        print("[Return] death position saved")
    end

    -- One pass. It never yields, so it is safe inside pcall.
    local function step()
        local down = keybind ~= nil and keybind:IsEnabled() == true
        if down and not wasDown then requested = true end
        wasDown = down

        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChild("Humanoid")
        if not root or not humanoid then return end
        local key = character.Address or character

        if humanoid.Health <= 0 then return markDeath() end

        if key ~= aliveKey then -- a new character has spawned
            if aliveKey ~= nil then
                markDeath() -- covers a death that happened between two passes
                if dead and UI.GetValue("return_auto") then returnAt = tick() + 1.5 end
            end
            aliveKey, dead = key, false
        end

        if returnAt and tick() >= returnAt then
            returnAt, requested = nil, true
        end
        if requested then
            requested = false
            if deathPosition then
                teleportBack(root)
                notify("Returned to where you died", "Return", 3)
            else
                notify("No death recorded yet", "Return", 3)
            end
        end
        if not returnAt then lastPosition = root.Position end
    end

    task.spawn(function()
        while _G.PrisonLifeReturn == run do
            local ok, err = pcall(step)
            if not ok then
                warn("[Return] " .. tostring(err))
                requested, returnAt = false, nil
                task.wait(1)
            end
            task.wait(0.1)
        end
    end)

    sections[#sections + 1] = function(tab)
        local section = tab:Section("Return After Death", "Left")
        section:Toggle("return_auto", "Return automatically", false)
        section:Button("Return to death spot", function() requested = true end)
        keybind = section:Keybind("return_key", 0x42, "Return to death spot") -- B
    end
end

UI.AddTab("Prison Life", function(tab)
    for _, draw in ipairs(sections) do draw(tab) end
end)
