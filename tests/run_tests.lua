-- Unit tests for Outpost Module Multi-Connections, run on a plain Lua interpreter from the repo root:
--   lua tests/run_tests.lua
-- Loads the real Lua/Autorun/init.lua against stub game globals. The fixture rects are Cooper's Research
-- outpost (campaign save, save-file IDs), written left, bottom, right, top with y up; the cases that need other
-- geometry shift those rects and say so.

-- luacheck: globals CLIENT SERVER Networking

local script_dir = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local init_path = script_dir .. "/../OutpostMultiConnect/Lua/Autorun/init.lua"

local passed, failed = 0, 0
local real_print = print

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failed = failed + 1
        real_print("FAIL " .. name .. (detail and (": " .. detail) or ""))
    end
end

local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

local function has(name, text, part)
    check(name, type(text) == "string" and text:find(part, 1, true) ~= nil,
        "got " .. tostring(text) .. ", want it to contain " .. part)
end

-- Stub lists: elements in the array part, methods in the metatable (so the mod's each() sees only elements).
local List = {}
List.__index = List

function List.new(items)
    return setmetatable(items or {}, List)
end

function List:Add(entity) self[#self + 1] = entity end

function List:Remove(entity)
    for i, value in ipairs(self) do
        if value.ID == entity.ID then
            table.remove(self, i)
            return true
        end
    end
    return false
end

function List:Clear()
    for i = #self, 1, -1 do self[i] = nil end
end

function List:Contains(entity)
    for _, value in ipairs(self) do
        if value.ID == entity.ID then return true end
    end
    return false
end

-- Stub world --------------------------------------------------------------------------------------------

local world -- per-scenario state
local SUB_ID = 1

local function rect(l, b, r, t)
    return { X = l, Y = t, Width = r - l, Height = t - b }
end

local function new_world()
    world = {
        entities = List.new(), doors = List.new(), docks = List.new(), next_id = 20000, logs = {},
        calls = { map_loaded = {}, oxygen = {}, ladders = {}, lock = {}, generate = 0 },
        registered = {}, unregistered = {}, offset = { x = 0, y = 0 },
        actions = {}, sent = {}, -- what the mod did to entities, in order; net messages it sent
    }
    world.sub = { ID = SUB_ID }
    return world
end

local function remove_entity(entity)
    -- Hull.Remove re-links every gap unless the outpost is loading: count removals made outside a load.
    if not (world.sub and world.sub.Loading) then world.removed_unloaded = (world.removed_unloaded or 0) + 1 end
    table.insert(world.actions, "remove " .. entity.ID)
    entity.Removed = true
    world.entities:Remove(entity)
    for _, linked in ipairs(entity.linkedTo) do linked.linkedTo:Remove(entity) end
    entity.linkedTo:Clear()
end

-- Entities keep a local Rect; WorldRect and WorldPosition add the outpost's position (world.offset), which is zero
-- while the Submarine constructor runs and something else once the outpost is in place.
local ENTITY = {
    __index = function(entity, key)
        local r = rawget(entity, "Rect")
        if r == nil then return nil end
        local cx, cy = r.X + r.Width / 2, r.Y - r.Height / 2
        if key == "WorldRect" then
            return { X = r.X + world.offset.x, Y = r.Y + world.offset.y, Width = r.Width, Height = r.Height }
        elseif key == "Position" then
            return { X = cx, Y = cy }
        elseif key == "WorldPosition" then
            return { X = cx + world.offset.x, Y = cy + world.offset.y }
        end
        return nil
    end,
}

local function new_entity(type_name, fields)
    local entity = fields or {}
    if entity.WorldRect ~= nil then
        entity.Rect, entity.WorldRect = entity.WorldRect, nil
    end
    setmetatable(entity, ENTITY)
    entity._type = "Barotrauma." .. type_name
    if entity.ID == nil then
        world.next_id = world.next_id + 1
        entity.ID = world.next_id
    end
    entity.Submarine = entity.Submarine or world.sub
    entity.IsDisabled = entity.IsDisabled or false
    entity.Removed = false
    entity.linkedTo = List.new()
    entity.SetDisabled = entity.SetDisabled or function(self, disabled)
        table.insert(world.actions, "disable " .. self.ID .. " " .. tostring(disabled))
        self.IsDisabled = disabled
    end
    entity.Remove = function(self) remove_entity(self) end
    world.entities:Add(entity)
    return entity
end

local function link(a, b)
    if not a.linkedTo:Contains(b) then a.linkedTo:Add(b) end
    if not b.linkedTo:Contains(a) then b.linkedTo:Add(a) end
end

local function hull(spec)
    return new_entity("Hull", { ID = spec[1], WorldRect = rect(spec[2], spec[3], spec[4], spec[5]) })
end

local function contains(entity, x, y)
    local r = entity.WorldRect
    return x >= r.X and x <= r.X + r.Width and y >= r.Y - r.Height and y <= r.Y
end

-- Gap.Move stand-in: FindHulls probes 1 px past each end and links the hulls found there.
local function find_hulls(gap)
    gap.linkedTo:Clear()
    local r = gap.WorldRect
    local l, b, rr, t = r.X, r.Y - r.Height, r.X + r.Width, r.Y
    local probes = gap.IsHorizontal and { { l - 1, (b + t) / 2 }, { rr + 1, (b + t) / 2 } }
        or { { (l + rr) / 2, t + 1 }, { (l + rr) / 2, b - 1 } }
    for _, probe in ipairs(probes) do
        for _, entity in ipairs(world.entities) do
            if entity._type == "Barotrauma.Hull" and not entity.Removed and contains(entity, probe[1], probe[2])
                and not gap.linkedTo:Contains(entity) then
                gap.linkedTo:Add(entity)
            end
        end
    end
end

local function gap(spec)
    local entity = new_entity("Gap", { ID = spec[1], WorldRect = rect(spec[2], spec[3], spec[4], spec[5]),
        IsHorizontal = spec[6] })
    entity.Move = function(self, amount)
        world.relinked = world.relinked or {}
        table.insert(world.relinked, self.ID)
        check("relink moves by zero", amount.X == 0 and amount.Y == 0)
        find_hulls(self)
    end
    return entity
end

local function structure(l, b, r, t, remove_if_in_use, fields)
    fields = fields or {}
    fields.WorldRect = rect(l, b, r, t)
    fields.HasBody = fields.HasBody ~= false
    fields.IsPlatform = fields.IsPlatform or false
    fields.RemoveIfLinkedOutpostDoorInUse = remove_if_in_use
    return new_entity("Structure", fields)
end

-- Item.SetDisabled stand-in: the item's components, wires and contained items follow it (Item.cs).
-- GetComponentString returns components[name]; the real Item.GetComponent also matches a component's base types
-- (Holdable, Wearable and Door are Pickables), so an item that has one lists Pickable as well.
-- Move shifts the rect; FindHull sets CurrentHull to the hull holding the item's centre, as Hull.FindHull does.
local function item(fields)
    fields = fields or {}
    fields.components = fields.components or {}
    fields.Connections = fields.Connections or List.new()
    fields.WorldRect = fields.WorldRect or rect(0, 0, 10, 10)
    fields.RemoveIfLinkedOutpostDoorInUse = fields.RemoveIfLinkedOutpostDoorInUse or false
    fields.IsLadder = fields.IsLadder or false
    fields.GetComponentString = function(self, name) return self.components[name] end
    fields.Move = function(self, amount)
        table.insert(world.actions, "move " .. self.ID .. " " .. amount.X .. "," .. amount.Y)
        self.Rect.X, self.Rect.Y = self.Rect.X + amount.X, self.Rect.Y + amount.Y
    end
    fields.FindHull = function(self)
        local p = self.WorldPosition
        self.CurrentHull = nil
        for _, entity in ipairs(world.entities) do
            local r = entity.WorldRect
            if entity._type == "Barotrauma.Hull" and not entity.Removed and p.X >= r.X and p.X <= r.X + r.Width
                and p.Y >= r.Y - r.Height and p.Y <= r.Y then
                self.CurrentHull = entity
            end
        end
        return self.CurrentHull
    end
    fields.SetDisabled = function(self, disabled)
        table.insert(world.actions, "disable " .. self.ID .. " " .. tostring(disabled))
        self.IsDisabled = disabled
        if self.door ~= nil then self.door.gap:SetDisabled(disabled) end
        for _, connection in ipairs(self.Connections) do
            for _, wire in ipairs(connection.Wires) do wire.Item.IsDisabled = disabled end
        end
        for _, contained in ipairs(self.ContainedItems or {}) do contained.IsDisabled = disabled end
    end
    return new_entity("Item", fields)
end

local function wire_on(owner)
    local wire_item = item({})
    local connection = { Wires = List.new({ { Item = wire_item } }) }
    owner.Connections:Add(connection)
    return wire_item
end

-- A door in a gap: door item linked to the gap, ConnectionPanel component, sealed by default the way the lock
-- pass seals a door with no linked structure (stuck, non-interactable, panel locked).
local function door_in(g, fields)
    fields = fields or {}
    local panel = { TemporarilyLocked = true }
    local door_item = item({ WorldRect = g.WorldRect, components = { ConnectionPanel = panel },
        NonInteractable = fields.NonInteractable ~= false })
    local door = { Item = door_item, Stuck = fields.Stuck or 100, UseBetweenOutpostModules = fields.use ~= false,
        gap = g, panel = panel }
    door_item.door = door
    link(door_item, g)
    g.ConnectedDoor = door
    world.doors:Add(door)
    return door
end

local function waypoint(fields)
    fields = fields or {}
    fields.WorldRect = fields.WorldRect or rect(-3, -3, 3, 3) -- every map entity has a rect
    local entity = new_entity("WayPoint", fields)
    entity.ConnectedDoor = fields.ConnectedGap and fields.ConnectedGap.ConnectedDoor or nil
    entity.ConnectTo = function(self, other) link(self, other) end
    entity.RemoveConnectionTo = function(self, other)
        self.linkedTo:Remove(other)
        other.linkedTo:Remove(self)
    end
    return entity
end

local function module(index, name, entities, flags)
    return {
        Index = index,
        Info = { Name = name, OutpostModuleInfo = { ModuleFlags = List.new(flags or {}) } },
        Entities = List.new(entities),
        HallwayEntities = List.new(),
    }
end

local function outpost(modules)
    world.sub.OutpostModules = List.new(modules)
    world.sub.Info = { DisplayName = "Research", OutpostGenerationParams = { Identifier = "playeroutpost" } }
    world.sub.GetItems = function(_, connected)
        world.calls.get_items = connected
        return "items-of-outpost"
    end
    return world.sub
end

-- Real rects from the save: { ID, left, bottom, right, top [, horizontal] }.
local FARMING_HULL = { 4367, -1184, 823, 368, 1079 }
local FARMING_GAP = { 4452, 343, 823, 377, 1031, true }
local CREW_HULL = { 3919, 528, 788, 1136, 1108 }
local CREW_HULL_EAST = { 3918, 1136, 788, 2048, 1108 }
local CREW_GAP = { 3776, 519, 820, 553, 1028, true }
local CREW_INTERNAL_GAP = { 3770, 1111, 820, 1145, 1028, true }
local ADMIN_HULL = { 3303, -241, -397, 191, -157 }
local ADMIN_GAP = { 3158, -49, -190, 79, -141, false }
local MEDICAL_HULL = { 3550, -1152, -124, 192, 164 }
local MEDICAL_GAP = { 3452, -32, -146, 96, -87, false }

local function shift(spec, dx, dy, new_id)
    local copy = { new_id or spec[1], spec[2] + dx, spec[3] + dy, spec[4] + dx, spec[5] + dy, spec[6] }
    return copy
end

-- Farming (module 7) left of Crew (module 5); crew_dx/crew_dy shift the Crew module.
local function farming_crew(opts)
    opts = opts or {}
    new_world()
    local dx, dy = opts.crew_dx or 0, opts.crew_dy or 0
    local f_hull, f_gap = hull(FARMING_HULL), gap(FARMING_GAP)
    local c_hull, c_gap = hull(shift(CREW_HULL, dx, dy)), gap(shift(CREW_GAP, dx + (opts.crew_gap_dx or 0), dy))
    local farming = module(7, "FarmingModule_01", { f_hull, f_gap })
    local crew = module(5, "CrewModule_02", { c_hull, c_gap }, opts.crew_flags)
    local w = { farming = farming, crew = crew, f_hull = f_hull, f_gap = f_gap, c_hull = c_hull, c_gap = c_gap }
    w.sub = outpost({ farming, crew })
    return w
end

local function admin_medical(medical_dx, medical_dy)
    new_world()
    local dx, dy = medical_dx or 0, medical_dy or 0
    local a_hull, a_gap = hull(ADMIN_HULL), gap(ADMIN_GAP)
    local m_hull, m_gap = hull(shift(MEDICAL_HULL, dx, dy)), gap(shift(MEDICAL_GAP, dx, dy))
    local admin = module(3, "AdminModule_02L", { a_hull, a_gap })
    local medical = module(4, "MedicalModule_02", { m_hull, m_gap })
    return { admin = admin, medical = medical, a_hull = a_hull, a_gap = a_gap, m_hull = m_hull, m_gap = m_gap,
        sub = outpost({ admin, medical }) }
end

-- Stub globals --------------------------------------------------------------------------------------------

local patches, commands = {}, {}
local GAP_POSITION = { None = "None", Top = "Top", Bottom = "Bottom", Left = "Left", Right = "Right" }

local statics = {
    ["Barotrauma.PlacedModule"] = {
        __new = function(index, info, parent, gap_position)
            return { Index = index, Info = info, PreviousModule = parent, ThisGapPosition = gap_position,
                Entities = List.new(), HallwayEntities = List.new() }
        end,
    },
    ["Barotrauma.OutpostGenerator"] = {
        GenerateHallway = function(sub, location_type, child, params)
            world.calls.generate = world.calls.generate + 1
            world.calls.generate_args = { sub = sub, location_type = location_type, child = child, params = params }
            table.insert(world.actions, "generate " .. child.ThisGap.ID .. " " .. child.PreviousGap.ID)
            return world.generate(child)
        end,
        LinkOxygenGenerators = function(items, remove_existing)
            table.insert(world.calls.oxygen, { items = items, remove_existing = remove_existing })
            table.insert(world.actions, "link oxygen " .. tostring(items) .. " " .. tostring(remove_existing))
        end,
        AlignLadders = function(modules)
            table.insert(world.calls.ladders, modules)
            local m = modules[1]
            table.insert(world.actions, "align ladders " .. m.ThisGap.ID .. " " .. m.PreviousGap.ID .. " "
                .. tostring(m.ThisGapPosition))
        end,
        -- Vanilla LockUnusedDoors, mirrored for the doorways in these tests: every module doorway not in a parent
        -- link, whose door may be used between modules, is sealed the way a door with no linked structure is
        -- (stuck, non-interactable, panel locked); a doorless one is disabled (removeUnusedGaps). Not mirrored: the
        -- in-use branch, docking ports, gaps between two hulls of one module, doors with linked structures, waypoints.
        LockUnusedDoors = function(modules, remove_unused_gaps)
            table.insert(world.calls.lock, { modules = modules, remove_unused_gaps = remove_unused_gaps })
            table.insert(world.actions, "lock unused doors " .. #modules .. " " .. tostring(remove_unused_gaps))
            local used = {}
            for _, m in ipairs(modules) do
                if m.ThisGap then used[m.ThisGap.ID] = true end
                if m.PreviousGap then used[m.PreviousGap.ID] = true end
            end
            for _, m in ipairs(modules) do
                for _, entity in ipairs(m.Entities) do
                    if entity._type == "Barotrauma.Gap" and not used[entity.ID] then
                        local door = entity.ConnectedDoor
                        if door == nil then
                            if remove_unused_gaps then entity:SetDisabled(true) end
                        elseif door.UseBetweenOutpostModules then
                            door.Stuck, door.Item.NonInteractable, door.panel.TemporarilyLocked = 100, true, true
                        end
                    end
                end
            end
        end,
    },
    ["Barotrauma.MapEntity"] = setmetatable({
        MapLoaded = function(entities, update_hulls)
            table.insert(world.calls.map_loaded, { entities = entities, update_hulls = update_hulls })
            local ids = {}
            for _, entity in ipairs(entities) do ids[#ids + 1] = entity.ID end
            table.insert(world.actions, "map loaded " .. table.concat(ids, ",") .. " " .. tostring(update_hulls))
        end,
    }, { __index = function(_, key) if key == "MapEntityList" then return world.entities end end }),
    ["Barotrauma.Items.Components.Door"] = setmetatable({}, {
        __index = function(_, key) if key == "DoorList" then return world.doors end end }),
    ["Barotrauma.Items.Components.DockingPort"] = setmetatable({}, {
        __index = function(_, key) if key == "List" then return world.docks end end }),
    -- Rectangle(x, y, width, height); y is the top edge. Records whether the outpost was loading at each call.
    ["Microsoft.Xna.Framework.Rectangle"] = {
        __new = function(x, y, width, height)
            world.rects_made = world.rects_made or {}
            table.insert(world.rects_made, { loading = world.sub.Loading == true })
            table.insert(world.actions, "rect " .. x .. "," .. y .. "," .. width .. "," .. height)
            return { X = x, Y = y, Width = width, Height = height }
        end,
    },
}

LuaUserData = {
    RegisterType = function(name) world.registered[name] = true end,
    UnregisterType = function(name)
        world.registered[name] = nil
        table.insert(world.unregistered, name)
    end,
    IsRegistered = function(name) return world.registered[name] == true end,
    CreateStatic = function(name) return statics[name] end,
    CreateEnumTable = function() return GAP_POSITION end,
    IsTargetType = function(entity, name) return type(entity) == "table" and entity._type == name end,
}
Hook = {
    HookMethodType = { Before = "Before", After = "After" },
    Patch = function(id, class, method, a, b, c)
        if type(a) == "table" then
            patches[#patches + 1] = { id = id, class = class, method = method, params = a, fn = b, hook_type = c }
        else
            patches[#patches + 1] = { id = id, class = class, method = method, fn = a, hook_type = b }
        end
    end,
}
Game = {
    IsMultiplayer = false,
    AddCommand = function(name, _, fn) commands[name] = fn end,
}
Vector2 = { __new = function(x, y) return { X = x, Y = y } end }
Submarine = { Loaded = List.new() }
Level = { Loaded = nil }
-- LuaCs Networking: a message records what is written to it; Receive keeps the handler by message name.
local receives = {}
Networking = {
    Start = function(name)
        local message = { name = name, values = {} }
        message.WriteUInt16 = function(value) table.insert(message.values, value) end
        message.WriteString = function(value) table.insert(message.values, value) end
        return message
    end,
    Send = function(message) table.insert(world.sent, message) end,
    Receive = function(name, fn) receives[name] = fn end,
}
OMC_TEST = {}
print = function(text) if world ~= nil then table.insert(world.logs, text) end end

-- The LuaCs globals as each machine sees them: single player (CLIENT, not multiplayer), a server, a client.
local function set_role(role)
    Game.IsMultiplayer = role ~= "single"
    SERVER = role == "server"
    CLIENT = role ~= "server"
end

new_world()
set_role("server") -- loaded as a server, so the script registers its listener; single player from here on
dofile(init_path)
set_role("single")
local api = OMC_TEST.api

local function logs_text() return table.concat(world.logs, "\n") end

-- Loading ---------------------------------------------------------------------------------------------------

local function patch_for(method)
    for _, patch in ipairs(patches) do
        if patch.method == method then return patch end
    end
    return nil
end
local build_hook, finish_hook = patch_for(".ctor"), patch_for("SetDevicesPlayerTeamInteractable")
eq("two patches", #patches, 2)
eq("build hook class", build_hook and build_hook.class, "Barotrauma.SubmarineBody")
eq("build hook method", build_hook and build_hook.method, ".ctor")
eq("build hook param types", build_hook and build_hook.params and table.concat(build_hook.params, ","),
    "Barotrauma.Submarine,System.Boolean")
eq("build hook runs before", build_hook and build_hook.hook_type, "Before")
eq("finish hook class", finish_hook and finish_hook.class, "Barotrauma.OutpostGenerator")
eq("finish hook is a prefix", finish_hook and finish_hook.hook_type, "Before")

-- One outpost load: hook 1 before SubmarineBody..ctor inside the Submarine constructor (still loading, no body, at
-- the origin), then hook 2 once the outpost is in place at `offset`. between() runs after construction, before
-- hook 2 (the lock pass). before_body() runs between InitializeLoadedModules and SubmarineBody..ctor (ProcessAdditions
-- / ApplyPendingModuleRemovals).
local function load_outpost(sub, offset, between, before_body)
    sub.Loading, sub.SubBody = true, nil
    Submarine.Loaded = List.new({ sub })
    world.offset = { x = 0, y = 0 }
    if before_body then before_body() end
    local ret = build_hook.fn(nil, { sub = sub })
    eq("build hook returns nothing", ret, nil)
    sub.Loading, sub.SubBody = false, {}
    if between then between() end
    world.offset = offset or { x = 5000, y = -3000 }
    finish_hook.fn(nil, { outpost = sub })
end
check("omc_pairs command added", commands["omc_pairs"] ~= nil)
has("loaded line", logs_text(), "[OutpostMultiConnect] loaded (v0.3.0)")
check("server listens for client signatures", api.NET_SIGNATURE == "OutpostMultiConnect.signature"
    and receives[api.NET_SIGNATURE] == api.on_signature_message)
check("list types not left registered at load",
    not world.registered["System.Collections.Generic.List`1[[Barotrauma.PlacedModule, Barotrauma]]"]
    and not world.registered["System.Collections.Generic.List`1[[Barotrauma.MapEntity, Barotrauma]]"])

local function pairs_of(sub)
    return api.find_pairs(api.outpost_view(sub))
end

-- Pair rules ------------------------------------------------------------------------------------------------

do -- Farming/Crew in the save: 160 px apart, 3 px offset: accepted, left-right.
    local w = farming_crew()
    local found, near = pairs_of(w.sub)
    eq("farming/crew: one pair", #found, 1)
    eq("farming/crew: no near miss", #near, 0)
    local pair = found[1]
    if pair then
        eq("farming/crew: a is the left doorway (Farming)", pair.a.gap.ID, 4452)
        eq("farming/crew: b is Crew", pair.b.gap.ID, 3776)
        eq("farming/crew: horizontal", pair.horizontal, true)
        eq("farming/crew: hull distance", pair.distance, 160)
        eq("farming/crew: misalign", pair.misalign, 3)
        check("farming/crew: no hallway yet", pair.hallway == nil and pair.orphan_gap == nil)
        has("describe names modules", api.describe(pair), "FarmingModule_01 (module 7, gap 4452)")
    end
end

do -- Admin/Medical in the save: 33 px apart but 17 px offset: a near miss that says how to fix it.
    local w = admin_medical()
    local found, near = pairs_of(w.sub)
    eq("admin/medical: not accepted", #found, 0)
    eq("admin/medical: one near miss", #near, 1)
    if near[1] then
        eq("admin/medical: up-down", near[1].horizontal, false)
        eq("admin/medical: hull distance", near[1].distance, 33)
        eq("admin/medical: reason", near[1].reason, "offset 17 px: move MedicalModule_02 17 px left")
    end
end

do -- Admin/Medical with Medical moved 17 px left (as the reason says): accepted, up-down.
    local w = admin_medical(-17)
    local found, near = pairs_of(w.sub)
    eq("aligned admin/medical: accepted", #found, 1)
    eq("aligned admin/medical: no near miss", #near, 0)
    if found[1] then
        eq("aligned admin/medical: vertical", found[1].horizontal, false)
        eq("aligned admin/medical: a is the lower doorway (Admin)", found[1].a.gap.ID, 3158)
        eq("aligned admin/medical: distance", found[1].distance, 33)
    end
end

do -- Crew moved 140 px left: 20 px apart, too close for a hallway.
    local w = farming_crew({ crew_dx = -140 })
    local found, near = pairs_of(w.sub)
    eq("20 px: not accepted", #found, 0)
    eq("20 px: near miss", near[1] and near[1].reason, "too close (20 px, needs > 32): move CrewModule_02 13 px right")
    local _, up_down = pairs_of(admin_medical(-17, -10).sub)
    eq("23 px up-down: near miss", up_down[1] and up_down[1].reason,
        "too close (23 px, needs > 32): move MedicalModule_02 10 px up")
end

do -- The 32 px boundary: at 32 px vanilla stretches the hulls, at 33 px it builds a hallway.
    local _, near = pairs_of(farming_crew({ crew_dx = -128 }).sub)
    eq("32 px: too close", near[1] and near[1].reason, "too close (32 px, needs > 32): move CrewModule_02 1 px right")
    local found = pairs_of(farming_crew({ crew_dx = -127 }).sub)
    eq("33 px: accepted", #found, 1)
end

do -- Crew moved 8 px up: 5 px offset, over the 4 px limit; 7 px up: 4 px, accepted.
    local found, near = pairs_of(farming_crew({ crew_dy = 8 }).sub)
    eq("5 px offset: not accepted", #found, 0)
    eq("5 px offset: near miss", near[1] and near[1].reason, "offset 5 px: move CrewModule_02 5 px down")
    found = pairs_of(farming_crew({ crew_dy = 7 }).sub)
    eq("4 px offset: accepted", #found, 1)
    local _, far_off = pairs_of(farming_crew({ crew_dy = 70 }).sub)
    eq("67 px offset: not even a near miss", #far_off, 0)
end

do -- A far-side doorway level with Farming's: Crew's west hull alone with the real gap 3770 on its east edge,
   -- moved 100 px left so the hulls are 60 px apart and the doorway centres 668 px apart (inside every limit but
   -- the facing rule).
    new_world()
    local f = module(7, "FarmingModule_01", { hull(FARMING_HULL), gap(FARMING_GAP) })
    local c = module(5, "CrewModule_02", { hull(shift(CREW_HULL, -100, 0)), gap(shift(CREW_INTERNAL_GAP, -100, 0)) })
    local found, near = pairs_of(outpost({ f, c }))
    eq("far-side doorway: no pair", #found, 0)
    eq("far-side doorway: no near miss", #near, 0)
end

do -- The 600 px limit: Crew 440 px right (600 px apart) connects, 441 px right does not.
    eq("600 px: accepted", #pairs_of(farming_crew({ crew_dx = 440 }).sub), 1)
    local found, near = pairs_of(farming_crew({ crew_dx = 441 }).sub)
    eq("601 px: no pair", #found, 0)
    eq("601 px: no near miss", #near, 0)
end

do -- Doorway centres more than 728 px apart along the passage: Crew 400 px right (560 px apart) with its doorway
   -- 200 px inside its hull's west edge (centres 776 px apart) is dropped; 100 px inside (676 px) connects.
    local found, near = pairs_of(farming_crew({ crew_dx = 400, crew_gap_dx = 200 }).sub)
    eq("spacing 776 px: no pair", #found, 0)
    eq("spacing 776 px: no near miss", #near, 0)
    eq("spacing 676 px: accepted", #pairs_of(farming_crew({ crew_dx = 400, crew_gap_dx = 100 }).sub), 1)
end

do -- A near miss on a doorway that is already in an accepted pair is not listed (a second Crew doorway 10 px up).
    local w = farming_crew()
    w.crew.Entities:Add(gap(shift(CREW_GAP, 0, 10, 3777)))
    local found, near = pairs_of(w.sub)
    eq("stale near miss: pair kept", #found, 1)
    eq("stale near miss: not listed", #near, 0)
end

do -- Crew's real internal doorway (between its two hulls) is not an edge doorway.
    new_world()
    local f = module(7, "FarmingModule_01", { hull(FARMING_HULL), gap(FARMING_GAP) })
    local c = module(5, "CrewModule_02", { hull(CREW_HULL), hull(CREW_HULL_EAST), gap(CREW_GAP),
        gap(CREW_INTERNAL_GAP) })
    local ids = {}
    for _, doorway in ipairs(api.unused_doorways(api.outpost_view(outpost({ f, c })))) do
        ids[doorway.gap.ID] = true
    end
    check("internal doorway excluded", not ids[3770])
    check("edge doorways kept", ids[3776] and ids[4452])
end

do -- Both doorways on one module.
    new_world()
    local one = module(7, "FarmingModule_01", { hull(FARMING_HULL), gap(FARMING_GAP), hull(CREW_HULL), gap(CREW_GAP) })
    local found, near = pairs_of(outpost({ one, module(5, "Empty", {}) }))
    eq("same module: no pair", #found, 0)
    eq("same module: no near miss", #near, 0)
end

do -- A module flagged nomulticonnect is never side-connected.
    local found, near = pairs_of(farming_crew({ crew_flags = { "NoMultiConnect" } }).sub)
    eq("opted out: no pair", #found, 0)
    eq("opted out: no near miss", #near, 0)
end

do -- A doorway already in a parent link is not reused.
    local w = farming_crew()
    w.crew.PreviousGap = w.c_gap
    eq("parent-link doorway: no pair", #pairs_of(w.sub), 0)
end

do -- A door marked not for use between modules is skipped.
    local w = farming_crew()
    door_in(w.f_gap, { use = false })
    eq("door not for modules: no pair", #pairs_of(w.sub), 0)
end

do -- A door inside a docking port item (the save's docking hatch is 128 x 112) is left alone, as vanilla does.
    local w = farming_crew()
    door_in(w.f_gap)
    eq("door away from docking ports: pair", #pairs_of(w.sub), 1)
    world.docks:Add({ Item = { WorldRect = rect(296, 871, 424, 983) } })
    eq("door at a docking port: no pair", #pairs_of(w.sub), 0)
end

do -- A hull of a third module in the corridor blocks the pair.
    local w = farming_crew()
    world.sub.OutpostModules:Add(module(9, "StorageModule_01", { hull({ 9001, 400, 850, 480, 1000 }) }))
    local found, near = pairs_of(w.sub)
    eq("module hull in corridor: no pair", #found, 0)
    eq("module hull in corridor: near miss", near[1] and near[1].reason, "corridor blocked")
end

do -- A parent-link hallway hull in the corridor blocks the pair.
    local w = farming_crew()
    w.crew.HallwayEntities:Add(hull({ 9002, 400, 850, 480, 1000 }))
    eq("parent hallway in corridor: no pair", #pairs_of(w.sub), 0)
end

do -- A side hallway (no module owns it) in the corridor but touching neither doorway blocks the pair.
    farming_crew()
    hull({ 9003, 400, 850, 480, 1000 })
    local found, near = pairs_of(world.sub)
    eq("side hallway in corridor: no pair", #found, 0)
    eq("side hallway in corridor: near miss", near[1] and near[1].reason, "corridor blocked")
end

do -- One side hallway touching both doorways: the pair's own hallway, not a blocker.
    farming_crew()
    hull({ 9004, 368, 830, 528, 1020 })
    local found = pairs_of(world.sub)
    eq("existing hallway: pair kept", #found, 1)
    check("existing hallway: marked", found[1] and found[1].hallway and found[1].hallway[9004])
end

do -- A two-hull side hallway joined by an enabled gap is one hallway; with that gap disabled it is not.
    farming_crew()
    local west, east = hull({ 9005, 368, 830, 450, 1020 }), hull({ 9006, 450, 830, 528, 1020 })
    local joint = gap({ 9007, 445, 830, 455, 1020, true })
    joint.linkedTo:Add(west)
    joint.linkedTo:Add(east)
    local found = pairs_of(world.sub)
    check("two-hull hallway: one hallway", found[1] and found[1].hallway and found[1].hallway[9005]
        and found[1].hallway[9006])
    joint.IsDisabled = true
    found = pairs_of(world.sub)
    check("two-hull hallway, joint disabled: not one hallway", found[1] and found[1].hallway == nil)
    eq("two-hull hallway, joint disabled: orphan end", found[1] and found[1].orphan_gap, 4452)
end

do -- A side hallway at one doorway only: an orphan.
    farming_crew()
    hull({ 9008, 368, 830, 440, 1020 })
    local found = pairs_of(world.sub)
    eq("orphan: pair listed", #found, 1)
    eq("orphan: Farming end", found[1] and found[1].orphan_gap, 4452)
    check("orphan: no hallway", found[1] and found[1].hallway == nil)
end

do -- One doorway in two candidates (a second Crew doorway 2 px above the first): kept once.
    local w = farming_crew()
    w.crew.Entities:Add(gap(shift(CREW_GAP, 0, 2, 3777)))
    local found = pairs_of(w.sub)
    eq("shared doorway: one pair", #found, 1)
end

do -- An existing hallway keeps its doorway even when a closer pair would take it. The two-hull hallway reaches
   -- Crew's doorway 3776 (probe at y 924) but not the second doorway 2 px above it (probe at y 926).
    local w = farming_crew()
    local west, east = hull({ 9009, 368, 900, 450, 1000 }), hull({ 9010, 450, 830, 528, 925 })
    local joint = gap({ 9011, 445, 900, 455, 925, true })
    joint.linkedTo:Add(west)
    joint.linkedTo:Add(east)
    w.crew.Entities:Add(gap(shift(CREW_GAP, 0, 2, 3777)))
    local found = pairs_of(w.sub)
    eq("hallway priority: one pair", #found, 1)
    check("hallway priority: the kept pair is the existing hallway", found[1] and found[1].hallway ~= nil)
    eq("hallway priority: the hallway's doorway", found[1] and found[1].b.gap.ID, 3776)
end

-- Cap and order (stub attempts) -------------------------------------------------------------------------------

do
    new_world()
    local function fake(id, fields)
        local pair = { horizontal = true, distance = 100, misalign = 0,
            a = { gap = { ID = id }, module = { Index = 1, Info = { Name = "A" } } },
            b = { gap = { ID = id + 1 }, module = { Index = 2, Info = { Name = "B" } } } }
        for key, value in pairs(fields or {}) do pair[key] = value end
        return pair
    end
    local found = { fake(10), fake(20), fake(30), fake(40, { hallway = { [1] = true } }), fake(50),
        fake(60, { orphan_gap = 60 }), fake(70), fake(80), fake(90), fake(100), fake(110), fake(120), fake(130),
        fake(140), fake(150) }
    local tried = {}
    local function try(pair, kind)
        table.insert(tried, kind .. " " .. pair.a.gap.ID)
        if pair.a.gap.ID == 10 then return false, "FAILED, left sealed: stub" end
        return true, kind == "reopen" and "reopened (hallway already there)" or "hallway built (1 entities)"
    end
    local built = api.build_pairs(found, try)
    eq("cap: builds counted", built, 10)
    eq("cap: build order", table.concat(tried, ","),
        "build 10,build 20,build 30,build 50,build 70,build 80,build 90,build 100,build 110,build 120,build 130")
    tried = {}
    api.reopen_pairs(found, try)
    eq("cap: reopen only the hallway pair", table.concat(tried, ","), "reopen 40")
    local text = logs_text()
    has("cap: failure logged", text, "FAILED, left sealed: stub")
    has("cap: orphan logged", text, "orphan hallway at gap 60")
    has("cap: later pair skipped", text, "skipped (limit 10)")
    check("cap: orphan not attempted", not table.concat(tried, ","):find("60", 1, true))
    eq("cap: MAX_PAIRS", api.MAX_PAIRS, 10)
end

-- Attempts on stub entities ------------------------------------------------------------------------------------

-- Farming and Crew with doors, sealed the two ways the lock pass seals a door:
-- Farming: a door with linked structures (door item and wires disabled, plug wall enabled, light and ladder
-- disabled with the ladder's waypoints, junction box untouched, doorway waypoint disabled).
-- Crew: a door with no linked structure (stuck, non-interactable, panel locked).
local function sealed_doors()
    local w = farming_crew()
    local f_door, c_door = door_in(w.f_gap), door_in(w.c_gap)
    f_door.Stuck, f_door.Item.NonInteractable, f_door.panel.TemporarilyLocked = 0, false, false
    w.f_wire = wire_on(f_door.Item)
    f_door.Item:SetDisabled(true)
    w.f_gap:SetDisabled(true)
    w.plug = structure(330, 820, 390, 1035, true)
    w.light = item({ RemoveIfLinkedOutpostDoorInUse = false, IsDisabled = true })
    w.junction = item({ components = { PowerTransfer = {} } })
    w.relay = item({ components = { RelayComponent = {} }, RemoveIfLinkedOutpostDoorInUse = true })
    w.ladder = item({ IsLadder = true, IsDisabled = true })
    w.ladder_wire = wire_on(w.ladder)
    w.ladder_wire.IsDisabled = true
    for _, linked in ipairs({ w.plug, w.light, w.junction, w.relay, w.ladder }) do link(f_door.Item, linked) end
    w.farming.Entities:Add(w.plug)
    w.f_wp = waypoint({ ConnectedGap = w.f_gap, IsDisabled = true })
    w.f_wp_in = waypoint({})
    link(w.f_wp, w.f_wp_in)
    w.l1 = waypoint({ Ladders = { Item = w.ladder }, IsDisabled = true })
    w.l2 = waypoint({ Ladders = { Item = w.ladder }, IsDisabled = true })
    link(w.l1, w.l2)
    link(w.l1, w.f_wp_in)
    w.c_wp = waypoint({ ConnectedGap = w.c_gap })
    w.c_wp_in = waypoint({})
    link(w.c_wp, w.c_wp_in)
    w.f_gap.linkedTo:Add(w.f_hull)
    w.c_gap.linkedTo:Add(w.c_hull)
    w.f_door, w.c_door = f_door, c_door
    return w
end

-- Every state an attempt can touch, as one string.
local function state()
    local ids, lines = {}, {}
    for _, entity in ipairs(world.entities) do ids[#ids + 1] = entity.ID end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local entity
        for _, candidate in ipairs(world.entities) do if candidate.ID == id then entity = candidate end end
        local links = {}
        for _, linked in ipairs(entity.linkedTo) do links[#links + 1] = linked.ID end
        if entity._type ~= "Barotrauma.Gap" then table.sort(links) end
        local line = id .. " disabled=" .. tostring(entity.IsDisabled) .. " links=" .. table.concat(links, ",")
        if entity.door then
            line = line .. " stuck=" .. tostring(entity.door.Stuck) .. " nonint=" .. tostring(entity.NonInteractable)
                .. " locked=" .. tostring(entity.door.panel.TemporarilyLocked)
        end
        lines[#lines + 1] = line
    end
    return table.concat(lines, "\n")
end

local function first_pair(w)
    local found = pairs_of(w.sub)
    return found[1]
end

-- What GenerateHallway does before it gives up: changes both doorways, wires junction boxes, adds waypoints.
local function vandalise(w)
    w.plug:SetDisabled(true)
    w.ladder:SetDisabled(false)
    w.l1:SetDisabled(false)
    w.f_door.Item:SetDisabled(false)
    w.light:SetDisabled(false)
    w.c_door.Stuck = 0
    w.c_door.Item.NonInteractable = false
    w.c_door.panel.TemporarilyLocked = false
    w.c_gap:SetDisabled(true)
    w.f_wp:SetDisabled(false)
    local new_wire = item({})
    link(new_wire, w.junction)
    local new_wp = waypoint({})
    w.f_wp:ConnectTo(new_wp)
    w.f_wp:RemoveConnectionTo(w.f_wp_in)
    w.c_wp:ConnectTo(w.f_wp)
    w.f_gap.linkedTo:Add(w.c_hull)
    return new_wire
end

do -- No hallway piece: everything restored exactly, then "FAILED, left sealed".
    local w = sealed_doors()
    local pair = first_pair(w)
    local before = state()
    local added
    world.generate = function()
        added = vandalise(w)
        return List.new({ added })
    end
    local ok, message = api.attempt(w.sub, pair, "build")
    eq("no hallway: failed", ok, false)
    eq("no hallway: message", message, "FAILED, left sealed: no hallway was built (no suitable hallway module?)")
    eq("no hallway: state restored exactly", state(), before)
    check("no hallway: added wire removed", added and added.Removed)
end

do -- A hallway that does not link to a doorway: the hallway is removed and the doorways restored.
    local w = sealed_doors()
    local pair = first_pair(w)
    local before = state()
    local stray
    world.generate = function()
        vandalise(w)
        stray = hull({ 9100, 5000, 5000, 5100, 5100 })
        return List.new({ stray })
    end
    local ok, message = api.attempt(w.sub, pair, "build")
    eq("unlinked hallway: failed", ok, false)
    eq("unlinked hallway: message", message, "FAILED, left sealed: gap 4452 does not link to the hallway")
    eq("unlinked hallway: state restored exactly", state(), before)
    check("unlinked hallway: hull removed", stray and stray.Removed)
end

do -- A removal error is reported, with the doorway IDs, instead of "left sealed".
    local w = sealed_doors()
    local pair = first_pair(w)
    world.generate = function()
        local stuck = item({})
        stuck.Remove = function() error("cannot remove") end
        return List.new({ stuck })
    end
    local ok, message = api.attempt(w.sub, pair, "build")
    eq("removal error: failed", ok, false)
    has("removal error: restore failed", message, "RESTORE FAILED for gaps 4452 and 3776")
    check("removal error: not called sealed", not message:find("left sealed", 1, true))
    has("removal error: logged", logs_text(), "could not remove entity")
end

do -- A load that builds: hook 1 builds, hook 2 finishes (in-use state, map-load setup, oxygen).
    local w = sealed_doors()
    w.junction.IsDisabled = true -- the lock pass never touches a junction box; neither may the mod
    local hall
    world.generate = function(child)
        eq("build: child is Farming's stand-in", child.ThisGap.ID, 4452)
        eq("build: parent link is Crew's doorway", child.PreviousGap.ID, 3776)
        eq("build: horizontal gap position", child.ThisGapPosition, "Right")
        hall = hull({ 9200, 368, 830, 528, 1020 })
        return List.new({ hall })
    end
    load_outpost(w.sub)
    local text = logs_text()
    has("build: built in hook 1", text, "hallway built (1 entities)")
    has("build: reopened in hook 2", text, "reopened (hallway already there)")
    eq("build: GenerateHallway once", world.calls.generate, 1)
    local loaded = world.calls.map_loaded[1]
    eq("build: map-load setup without global relink", loaded and loaded.update_hulls, false)
    check("build: map-load setup on the new hallway", loaded and #loaded.entities == 1 and loaded.entities[1] == hall)
    check("build: Farming gap links the hallway", w.f_gap.linkedTo:Contains(hall))
    check("build: Crew gap links the hallway", w.c_gap.linkedTo:Contains(hall))
    eq("build: oxygen relinked like the DLC", world.calls.oxygen[1] and world.calls.oxygen[1].remove_existing, true)
    eq("build: oxygen over the outpost's own items", world.calls.get_items, false)
    eq("build: no ladder alignment for left-right", #world.calls.ladders, 0)
    eq("build: Farming door enabled", w.f_door.Item.IsDisabled, false)
    eq("build: Farming door wire enabled", w.f_wire.IsDisabled, false)
    eq("build: Farming gap enabled", w.f_gap.IsDisabled, false)
    eq("build: plug wall disabled", w.plug.IsDisabled, true)
    eq("build: light enabled", w.light.IsDisabled, false)
    eq("build: junction box untouched", w.junction.IsDisabled, true)
    eq("build: relay (a PowerTransfer subclass) untouched", w.relay.IsDisabled, false)
    eq("build: ladder enabled", w.ladder.IsDisabled, false)
    eq("build: ladder wire enabled", w.ladder_wire.IsDisabled, false)
    check("build: ladder waypoints enabled", not w.l1.IsDisabled and not w.l2.IsDisabled)
    eq("build: Farming doorway waypoint enabled", w.f_wp.IsDisabled, false)
    eq("build: Crew door unstuck", w.c_door.Stuck, 0)
    eq("build: Crew door interactable", w.c_door.Item.NonInteractable, false)
    eq("build: Crew panel unlocked", w.c_door.panel.TemporarilyLocked, false)
end

do -- Reopening an existing hallway (the lock pass resealed it): in-use state, no new hallway.
    local w = sealed_doors()
    local hall = hull({ 9300, 368, 830, 528, 1020 })
    local pair = first_pair(w)
    check("reopen: classified as existing", pair and pair.hallway ~= nil)
    world.generate = function() error("must not build") end
    local ok, message = api.attempt(w.sub, pair, "reopen")
    eq("reopen: ok", ok, true)
    eq("reopen: message", message, "reopened (hallway already there)")
    eq("reopen: no GenerateHallway", world.calls.generate, 0)
    check("reopen: both gaps link the hallway", w.f_gap.linkedTo:Contains(hall) and w.c_gap.linkedTo:Contains(hall))
    eq("reopen: Crew door unstuck", w.c_door.Stuck, 0)
    eq("reopen: plug wall disabled", w.plug.IsDisabled, true)
end

do -- A reopen that fails (the hallway is gone by the time it runs) restores the previous state and says so.
    local w = sealed_doors()
    local hall = hull({ 9310, 368, 830, 528, 1020 })
    local pair = first_pair(w)
    hall:Remove()
    local before = state()
    local ok, message = api.attempt(w.sub, pair, "reopen")
    eq("failed reopen: failed", ok, false)
    eq("failed reopen: message", message,
        "reopen FAILED, restored previous state: gap 4452 does not link to the hallway")
    eq("failed reopen: state restored exactly", state(), before)
end

do -- Up-down, doorless hatches: the walls that plug them are disabled; ladders aligned on the stand-in.
    local w = admin_medical(-17)
    local plug = structure(-60, -200, 90, -130, true)
    local platform = structure(-60, -200, 90, -130, true, { IsPlatform = true })
    local kept = structure(-60, -200, 90, -130, false)
    w.admin.Entities:Add(plug)
    w.admin.Entities:Add(platform)
    w.admin.Entities:Add(kept)
    world.generate = function(child)
        eq("up-down: gap position", child.ThisGapPosition, "Top")
        return List.new({ hull({ 9400, -50, -157, 80, -124 }) }) -- centred on the doorways, as vanilla places it
    end
    load_outpost(w.sub)
    has("up-down: built", logs_text(), "hallway built (1 entities)")
    eq("up-down: plug wall disabled", plug.IsDisabled, true)
    eq("up-down: platform untouched", platform.IsDisabled, false)
    eq("up-down: unflagged wall untouched", kept.IsDisabled, false)
    eq("up-down: AlignLadders called once", #world.calls.ladders, 1)
    local child = world.calls.ladders[1] and world.calls.ladders[1][1]
    eq("up-down: AlignLadders gets the stand-in child", child and child.ThisGap.ID, 3158)
    eq("up-down: stand-in child sits below", child and child.ThisGapPosition, "Top")
end

do -- Ladder rule: a ladder removed when its door is in use goes; linked to two doors it stays.
    local w = sealed_doors()
    local single = item({ IsLadder = true, RemoveIfLinkedOutpostDoorInUse = true })
    link(w.f_door.Item, single)
    local s1 = waypoint({ Ladders = { Item = single } })
    local above, below = waypoint({}), waypoint({})
    link(s1, above)
    link(s1, below)
    local shared = item({ IsLadder = true, RemoveIfLinkedOutpostDoorInUse = true, IsDisabled = true })
    link(w.f_door.Item, shared)
    link(w.c_door.Item, shared)
    api.set_in_use(first_pair(w).a)
    eq("ladder rule: single-door ladder disabled", single.IsDisabled, true)
    eq("ladder rule: its waypoint disabled", s1.IsDisabled, true)
    check("ladder rule: path joined around it", above.linkedTo:Contains(below))
    eq("ladder rule: two-door ladder kept", shared.IsDisabled, false)
end

-- Load hooks ---------------------------------------------------------------------------------------------------

-- GenerateHallway stand-in that places the piece the way vanilla GenerateHallways does: it centres the template on
-- the gaps' local Position minus the hull's WorldPosition, then stretches it between the two modules' hulls using
-- their local Rects, keeping its own (possibly shifted) cross-passage position.
local function vanilla_like_hallway(id, a_hull, b_hull, horizontal)
    return function(child)
        local h = hull({ id, -80, -95, 80, 95 })
        local tp, pp, hw = child.ThisGap.Position, child.PreviousGap.Position, h.WorldPosition
        local r = h.Rect
        r.X, r.Y = r.X + (tp.X + pp.X) / 2 - hw.X, r.Y + (tp.Y + pp.Y) / 2 - hw.Y
        if horizontal then
            local left, right = a_hull.Rect, b_hull.Rect
            r.X, r.Width = left.X + left.Width, right.X - (left.X + left.Width)
        else
            local below, above = a_hull.Rect, b_hull.Rect
            r.Y, r.Height = above.Y - above.Height, (above.Y - above.Height) - below.Y
        end
        return List.new({ h })
    end
end

do -- R16: built inside the constructor, the hallway lies between the two doorways in sub-local coordinates.
    local w = farming_crew()
    world.generate = vanilla_like_hallway(9700, w.f_hull, w.c_hull, true)
    load_outpost(w.sub, { x = 5000, y = -3000 })
    local hall
    for _, entity in ipairs(world.entities) do if entity.ID == 9700 then hall = entity end end
    local r = hall and hall.Rect
    check("R16: hallway built", r ~= nil, logs_text())
    if r then
        eq("R16: starts at Farming's hull edge", r.X, 368)
        eq("R16: ends at Crew's hull edge", r.X + r.Width, 528)
        check("R16: spans both doorway centres across the passage", r.Y - r.Height < 924 and r.Y > 927,
            "bottom " .. (r.Y - r.Height) .. ", top " .. r.Y)
    end
    check("R16: both doorways link it after the load",
        w.f_gap.linkedTo:Contains(hall) and w.c_gap.linkedTo:Contains(hall))
end

do -- Stub check: the same build after construction (outpost away from the origin) misplaces the piece, and the
   -- link check turns that into a restored failure.
    local w = farming_crew()
    world.generate = vanilla_like_hallway(9710, w.f_hull, w.c_hull, true)
    world.offset = { x = 5000, y = -3000 }
    local ok, message = api.attempt(w.sub, first_pair(w), "build")
    eq("offset build: fails", ok, false)
    eq("offset build: message", message, "FAILED, left sealed: gap 4452 does not link to the hallway")
end

do -- Hook 2 alone (an outpost that just became player-owned, or hook 1 found nothing) never builds.
    local w = farming_crew()
    world.generate = function() error("must not build after construction") end
    world.offset = { x = 5000, y = -3000 }
    finish_hook.fn(nil, { outpost = w.sub })
    eq("hook 2: no GenerateHallway", world.calls.generate, 0)
    check("hook 2: no error", not logs_text():find("error", 1, true), logs_text())
end

do -- Hook 1 ignores an outpost that is not under construction, and an entrance-only load (one module loaded).
    local w = farming_crew()
    world.generate = function() error("must not build") end
    w.sub.Loading, w.sub.SubBody = false, {}
    Submarine.Loaded = List.new({ w.sub })
    build_hook.fn(nil, { sub = w.sub })
    eq("hook 1: outpost in place: no build", world.calls.generate, 0)
    eq("hook 1: outpost in place: no list types registered", #world.unregistered, 0)
    w.crew.Entities = List.new()
    w.sub.Loading, w.sub.SubBody = true, nil
    build_hook.fn(nil, { sub = w.sub })
    eq("hook 1: entrance-only: no build", world.calls.generate, 0)
end

do -- Hook 1 on another submarine (not a player outpost): early exit, no list types registered, no logs.
    new_world()
    local other_sub = { ID = 99, Loading = true, SubBody = nil, Info = { DisplayName = "Dugong" } }
    world.generate = function() error("must not build") end
    build_hook.fn(nil, { sub = other_sub })
    eq("other sub: no build", world.calls.generate, 0)
    eq("other sub: no list types registered", #world.unregistered, 0)
    eq("other sub: no log", #world.logs, 0)
end

do -- A module added between InitializeLoadedModules and SubmarineBody..ctor (ProcessAdditions) gets its hallway
   -- on that same load.
    new_world()
    local f_hull, f_gap = hull(FARMING_HULL), gap(FARMING_GAP)
    local farming = module(7, "FarmingModule_01", { f_hull, f_gap })
    local sub = outpost({ farming })
    local c_hull, c_gap
    world.generate = function(child)
        return vanilla_like_hallway(9720, f_hull, c_hull, true)(child)
    end
    load_outpost(sub, { x = 5000, y = -3000 }, nil, function()
        -- ProcessAdditions adds CrewModule_02 before SubmarineBody..ctor runs.
        c_hull, c_gap = hull(CREW_HULL), gap(CREW_GAP)
        local crew = module(5, "CrewModule_02", { c_hull, c_gap })
        sub.OutpostModules:Add(crew)
    end)
    local text = logs_text()
    eq("added before body ctor: GenerateHallway once", world.calls.generate, 1)
    has("added before body ctor: built on same load", text, "hallway built (1 entities)")
    has("added before body ctor: reopened in hook 2", text, "reopened (hallway already there)")
    local hall
    for _, entity in ipairs(world.entities) do if entity.ID == 9720 then hall = entity end end
    check("added before body ctor: both gaps link hallway", hall and f_gap.linkedTo:Contains(hall)
        and c_gap.linkedTo:Contains(hall))
end

do -- The load hook says so when it gets no submarine (the game renamed the constructor's parameter), on every
   -- machine.
    for _, role in ipairs({ "single", "server", "client" }) do
        new_world()
        set_role(role)
        build_hook.fn(nil, {})
        set_role("single")
        has("load hook without a sub, " .. role .. ": logged", logs_text(), "error: ")
        has("load hook without a sub, " .. role .. ": why", logs_text(), "no side hallways are built")
    end
end

do -- A module removed between InitializeLoadedModules and SubmarineBody..ctor (ApplyPendingModuleRemovals) has its
   -- side hallway removed on that same load in hook 1 while still loading.
    new_world()
    local f_hull, f_gap = hull(FARMING_HULL), gap(FARMING_GAP)
    local c_hull, c_gap = hull(CREW_HULL), gap(CREW_GAP)
    local a_hull, a_gap = hull(ADMIN_HULL), gap(ADMIN_GAP)
    local f_door = door_in(f_gap, { Stuck = 0, NonInteractable = false })
    f_door.IsOpen, f_door.panel.TemporarilyLocked = true, false
    local farming = module(7, "FarmingModule_01", { f_hull, f_gap, f_door.Item })
    local crew = module(5, "CrewModule_02", { c_hull, c_gap })
    local admin = module(3, "AdminModule_02L", { a_hull, a_gap })
    local fc_hall = hull({ 9730, 368, 830, 528, 1020 })
    local sub = outpost({ farming, crew, admin })
    world.generate = function() error("must not build") end
    load_outpost(sub, nil, nil, function()
        -- ApplyPendingModuleRemovals removes Crew before SubmarineBody..ctor runs.
        c_hull:Remove()
        c_gap:Remove()
        sub.OutpostModules = List.new({ farming, admin })
    end)
    local text = logs_text()
    has("removed before body ctor: stale logged", text,
        "removed stale side hallway (no doorway at the other end) between FarmingModule_01 and nothing")
    check("removed before body ctor: hallway removed", fc_hall.Removed)
    eq("removed before body ctor: removed while loading (hook 1)", world.removed_unloaded, nil)
    eq("removed before body ctor: Farming door closed", f_door.IsOpen, false)
    eq("removed before body ctor: Farming door sealed", f_door.Stuck, 100)
end

do -- Single player: lists are registered only while each hook runs; the near miss is logged.
    local w = admin_medical()
    load_outpost(w.sub)
    local text = logs_text()
    has("hook: candidate count", text, "0 candidate pair(s) in Research")
    has("hook: near miss line", text, "near miss: up-down AdminModule_02L")
    has("hook: near miss states the offset once", text,
        "distance 33 px: offset 17 px: move MedicalModule_02 17 px left")
    eq("hook: both list types unregistered after each hook", #world.unregistered, 4)
    check("hook: nothing left registered", next(world.registered) == nil)
end

do -- A list type registered before the hooks stays registered.
    local w = farming_crew()
    local name = "System.Collections.Generic.List`1[[Barotrauma.MapEntity, Barotrauma]]"
    world.registered[name] = true
    world.generate = function() return List.new({ hull({ 9500, 368, 830, 528, 1020 }) }) end
    load_outpost(w.sub)
    check("pre-registered: kept", world.registered[name] == true)
    eq("pre-registered: only the other unregistered, once per hook", #world.unregistered, 2)
    has("hook: built", logs_text(), "hallway built (1 entities)")
end

do -- omc_pairs lists pairs, near misses and side hallway hulls.
    local w = farming_crew()
    hull({ 9600, 368, 830, 528, 1020 })
    Submarine.Loaded = List.new({ w.sub })
    commands["omc_pairs"]()
    local text = logs_text()
    has("omc_pairs: hallway present", text, "[hallway present]")
    has("omc_pairs: side hallway hull", text, "side hallway hull 9600")
end

-- Stale side hallways --------------------------------------------------------------------------------------------
-- Cooper's current save (21:11), Research outpost, save-file IDs: the two side hallways the mod built, the
-- doorways and module hulls at their ends, and the hallways' unowned structures, fixtures and waypoint. Save rects
-- are x, y (top), width, height; save_spec turns one into { ID, left, bottom, right, top }.
local function save_spec(id, x, y, w, h) return { id, x, y - h, x + w, y } end
local S_FARMING_HULL = { 4750, -1073, 438, 479, 694 }
local S_FARMING_GAP = { 4835, 454, 438, 488, 646, true }
local S_CREW_HULL = { 4302, 640, 404, 1248, 724 }
local S_CREW_GAP = { 4160, 631, 436, 665, 644, true }
local S_ADMIN_HULL = { 3687, -116, -781, 316, -541 }
local S_ADMIN_GAP = { 3542, 76, -574, 204, -525, false }
local S_MEDICAL_HULL = { 3934, -1041, -508, 303, -220 }
local S_MEDICAL_GAP = { 3836, 79, -530, 207, -471, false }
local S_FC_HALL = save_spec(5878, 480, 644, 160, 208)
local S_AM_HALL = save_spec(5955, 45, -508, 192, 33)
local S_FC_STRUCTURES = { { 5874, 480, 692, 160, 48 }, { 5875, 480, 436, 160, 48 }, { 5876, 480, 526, 160, 24 },
    { 5879, 480, 660, 80, 240 }, { 5880, 480, 492, 160, 72 }, { 5881, 480, 451, 160, 64 },
    { 5882, 480, 674, 160, 64 }, { 5883, 621, 660, 19, 240 }, { 5884, 480, 660, 18, 240 },
    { 5885, 560, 660, 80, 240 } }
local S_AM_STRUCTURES = { { 5953, 29, -508, 48, 33 }, { 5954, 205, -508, 48, 33 }, { 5956, 100, -508, 59, 33 },
    { 5957, 172, -508, 64, 33 }, { 5958, 66, -508, 64, 33 } }

local function rect_of(spec) return rect(spec[2], spec[3], spec[4], spec[5]) end

-- A Pickable item (Holdable by default) at a save rect; attached marks an attached Holdable. Holdable.DeattachFromWall
-- clears Attached.
local function pickable(spec, kind, fields)
    fields = fields or {}
    fields.ID, fields.WorldRect = spec[1], rect_of(save_spec(table.unpack(spec)))
    fields.components = { Pickable = {} }
    fields.components[kind or "Holdable"] = { Attached = fields.attached == true,
        DeattachFromWall = function(self) self.Attached = false end }
    return item(fields)
end

-- The save's Research outpost. opts: crew_dx / crew_dy / medical_dx shift a module; no_crew leaves the Crew module
-- out (removed in the builder); unloaded adds a module whose entities did not load.
local function save_outpost(opts)
    opts = opts or {}
    new_world()
    local w = {}
    w.f_hull, w.f_gap = hull(S_FARMING_HULL), gap(S_FARMING_GAP)
    w.a_hull, w.a_gap = hull(S_ADMIN_HULL), gap(S_ADMIN_GAP)
    local mdx = opts.medical_dx or 0
    w.m_hull, w.m_gap = hull(shift(S_MEDICAL_HULL, mdx, 0)), gap(shift(S_MEDICAL_GAP, mdx, 0))
    w.farming = module(7, "FarmingModule_01", { w.f_hull, w.f_gap })
    w.admin = module(3, "AdminModule_02L", { w.a_hull, w.a_gap })
    w.medical = module(4, "MedicalModule_02", { w.m_hull, w.m_gap })
    local modules = { w.farming, w.admin, w.medical }
    if not opts.no_crew then
        local cdx = opts.crew_dx or 0
        local cdy = opts.crew_dy or 0
        w.c_hull, w.c_gap = hull(shift(S_CREW_HULL, cdx, cdy)), gap(shift(S_CREW_GAP, cdx, cdy))
        w.crew = module(5, "CrewModule_02", { w.c_hull, w.c_gap })
        table.insert(modules, w.crew)
    end
    if opts.unloaded then table.insert(modules, module(0, "DockingModule_03", {})) end
    -- Within 64 px of hallway 5878 but not part of it: a wall Farming owns, and a structure on another submarine.
    w.f_wall = structure(440, 430, 478, 700, false)
    w.farming.Entities:Add(w.f_wall)
    w.foreign = structure(500, 450, 520, 470, false, { Submarine = { ID = 99 } })
    w.fc_hall, w.am_hall = hull(S_FC_HALL), hull(S_AM_HALL)
    w.fc_parts, w.am_parts = {}, {}
    for _, group in ipairs({ { S_FC_STRUCTURES, w.fc_parts }, { S_AM_STRUCTURES, w.am_parts } }) do
        for _, s in ipairs(group[1]) do
            local r = save_spec(table.unpack(s))
            table.insert(group[2], structure(r[2], r[3], r[4], r[5], false, { ID = s[1] }))
        end
    end
    w.vent = item({ ID = 5873, WorldRect = rect_of(save_spec(5873, 524, 499, 71, 71)), components = { Vent = {} } })
    w.light = item({ ID = 5877, WorldRect = rect_of(save_spec(5877, 536, 498, 48, 8)),
        components = { LightComponent = {} } })
    w.am_light = item({ ID = 5960, WorldRect = rect_of(save_spec(5960, 156, -519, 48, 8)),
        components = { LightComponent = {} } })
    w.waypoint = waypoint({ ID = 5886, WorldRect = rect(524, 546, 530, 552) })
    for _, part in ipairs({ w.vent, w.light, w.waypoint }) do table.insert(w.fc_parts, part) end
    table.insert(w.am_parts, w.am_light)
    -- The save's loose unowned items: a duffel bag (Holdable, ItemContainer) holding two oxygen tanks and clothes.
    w.bag = pickable({ 2662, 579, -996, 82, 45 })
    w.bag.components.ItemContainer = {}
    w.bag_contents = { pickable({ 5502, 613, -1002, 12, 33 }, "Holdable", { ParentInventory = {} }),
        pickable({ 5757, 588, -1002, 62, 33 }, "Wearable", { ParentInventory = {} }),
        pickable({ 5758, 614, -1003, 11, 32 }, "Holdable", { ParentInventory = {} }) }
    w.sub = outpost(modules)
    return w
end

local function cluster_with(clusters, hull_id)
    for _, cluster in ipairs(clusters) do
        if cluster.hull_ids[hull_id] then return cluster end
    end
    return nil
end

local function ids_of(list)
    local ids = {}
    for _, entity in ipairs(list or {}) do ids[#ids + 1] = entity.ID end
    table.sort(ids)
    return table.concat(ids, ",")
end

local function all_removed(list)
    for _, entity in ipairs(list) do
        if not entity.Removed then return false end
    end
    return true
end

local function none_removed(list)
    for _, entity in ipairs(list) do
        if entity.Removed then return false end
    end
    return true
end

-- In sub-local coordinates (the outpost moves away from the origin after construction).
local function centre_in(entity, spec)
    local p = entity.Position
    return p.X >= spec[2] and p.X <= spec[4] and p.Y >= spec[3] and p.Y <= spec[5]
end

do -- M1: the save's two side hallways are two clusters with their structures, fixtures and waypoint; the loose
   -- duffel bag and its contents belong to neither.
    local w = save_outpost()
    local clusters = api.side_clusters(api.outpost_view(w.sub), w.sub)
    eq("clusters: two", #clusters, 2)
    local fc, am = cluster_with(clusters, 5878), cluster_with(clusters, 5955)
    eq("clusters: 5878 structures", ids_of(fc and fc.structures),
        "5874,5875,5876,5879,5880,5881,5882,5883,5884,5885")
    eq("clusters: 5878 fixtures (vent, emergency light)", ids_of(fc and fc.fixtures), "5873,5877")
    eq("clusters: 5878 waypoint", ids_of(fc and fc.waypoints), "5886")
    eq("clusters: 5955 structures", ids_of(am and am.structures), "5953,5954,5956,5957,5958")
    eq("clusters: 5955 fixture (emergency light)", ids_of(am and am.fixtures), "5960")
    eq("clusters: no loose items in either", ids_of(fc and fc.loose) .. "|" .. ids_of(am and am.loose), "|")
end

do -- M1: hulls whose rects touch are one cluster; a hull apart from them is another.
    local w = save_outpost()
    local above = hull({ 9800, 480, 644, 640, 700 })
    local apart = hull({ 9801, 480, 720, 640, 800 })
    local clusters = api.side_clusters(api.outpost_view(w.sub), w.sub)
    eq("touching hulls: three clusters", #clusters, 3)
    local fc = cluster_with(clusters, 5878)
    check("touching hulls: 5878 and 9800 merged", fc and fc.hull_ids[9800] and not fc.hull_ids[9801])
    check("touching hulls: the apart hull alone", cluster_with(clusters, 9801) ~= fc)
    check("touching hulls: the stub hulls are distinct", above.ID ~= apart.ID)
end

-- Items inside hallway 5878: Pickables (a Holdable, a Wearable, a container holding an item, a Holdable a player
-- attached to the wall) are loose; a door (with its gap) is a fixture.
local function hallway_items(w)
    w.held = pickable({ 9901, 500, 470, 20, 20 })
    w.worn = pickable({ 9902, 540, 470, 20, 20 }, "Wearable")
    w.door_item = pickable({ 9903, 600, 600, 10, 100 }, "Door")
    w.door_gap = gap({ 9907, 600, 500, 610, 600, true })
    w.crate = pickable({ 9904, 560, 470, 30, 20 })
    w.crate.components.ItemContainer = {}
    w.crate_content = pickable({ 9905, 565, 465, 10, 10 }, "Holdable", { ParentInventory = {} })
    w.mounted = pickable({ 9906, 620, 560, 10, 20 }, "Holdable", { attached = true })
end

do -- M1: the fixture rule on items inside the hallway.
    local w = save_outpost()
    hallway_items(w)
    local fc = cluster_with(api.side_clusters(api.outpost_view(w.sub), w.sub), 5878)
    eq("item rule: loose items, attached Holdable included", ids_of(fc and fc.loose), "9901,9902,9904,9906")
    eq("item rule: vent, light and door are fixtures", ids_of(fc and fc.fixtures), "5873,5877,9903")
    eq("item rule: the door's gap is the hallway's", ids_of(fc and fc.gaps), "9907")
end

do -- M2: the save as it is: both hallways join accepted pairs, so nothing is removed and nothing is built.
    local w = save_outpost()
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    local text = logs_text()
    check("valid: nothing removed", none_removed(w.fc_parts) and none_removed(w.am_parts)
        and not w.fc_hall.Removed and not w.am_hall.Removed, text)
    check("valid: no stale line", not text:find("stale", 1, true), text)
    eq("valid: no GenerateHallway", world.calls.generate, 0)
    has("valid: Farming/Crew reopened", text, "FarmingModule_01 (module 7, gap 4835) <-> CrewModule_02 (module 5, "
        .. "gap 4160): distance 161 px, offset 2 px: reopened (hallway already there)")
    has("valid: Admin/Medical reopened", text, "AdminModule_02L (module 3, gap 3542) <-> MedicalModule_02 (module 4, "
        .. "gap 3836): distance 33 px, offset 3 px: reopened (hallway already there)")
end

do -- M2: Crew moved 50 px right: the hallway reaches only Farming's doorway, so it is removed (while the outpost is
   -- still loading) and the pair gets a new hallway where it is now. The Admin/Medical hallway stays.
    local w = save_outpost({ crew_dx = 50 })
    local f_door = door_in(w.f_gap, { Stuck = 0, NonInteractable = false })
    f_door.IsOpen = true
    w.farming.Entities:Add(f_door.Item)
    world.generate = vanilla_like_hallway(9950, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    local text = logs_text()
    has("moved: logged", text,
        "removed stale side hallway (no doorway at the other end) between FarmingModule_01 and nothing")
    check("moved: hallway, structures, fixtures and waypoint removed", w.fc_hall.Removed and all_removed(w.fc_parts))
    check("moved: other hallway kept", not w.am_hall.Removed and none_removed(w.am_parts))
    eq("moved: removed only while loading", world.removed_unloaded, nil)
    eq("moved: rebuilt once", world.calls.generate, 1)
    has("moved: rebuilt in hook 1", text, "hallway built (1 entities)")
    local hall
    for _, entity in ipairs(world.entities) do if entity.ID == 9950 then hall = entity end end
    eq("moved: new hallway starts at Farming's hull", hall and hall.Rect.X, 479)
    eq("moved: new hallway ends at Crew's moved hull", hall and hall.Rect.X + hall.Rect.Width, 690)
    check("moved: both doorways link the new hallway", hall and w.f_gap.linkedTo:Contains(hall)
        and w.c_gap.linkedTo:Contains(hall))
    check("moved: bag untouched", not w.bag.Removed and w.bag.Rect.X == 579)
    check("moved: module-owned doorways, hulls and wall kept", not w.f_gap.Removed and not w.c_gap.Removed
        and not w.f_hull.Removed and not w.c_hull.Removed and not w.f_wall.Removed)
    check("moved: other submarine's structure kept", not w.foreign.Removed)
    eq("moved: rebuilt pair's door left open", f_door.IsOpen, true)
end

do -- M2: Crew removed in the builder: the hallway is removed with its vent, light and door (with its gap), its loose
   -- items are moved into Farming's hull (the attached Holdable detached first), and an item in a container is left
   -- in it. After the lock pass seals Farming's doorway, hook 2 leaves it sealed.
    local w = save_outpost({ no_crew = true })
    hallway_items(w)
    -- Farming's door, owned by its module, open from the last load.
    local f_door = door_in(w.f_gap, { Stuck = 0, NonInteractable = false })
    f_door.panel.TemporarilyLocked = false
    w.farming.Entities:Add(f_door.Item)
    world.generate = function() error("must not build") end
    load_outpost(w.sub, nil, function() -- the DLC's lock pass on the changed outpost
        f_door.Stuck, f_door.Item.NonInteractable, f_door.panel.TemporarilyLocked = 100, true, true
    end)
    local text = logs_text()
    has("removed: logged", text,
        "removed stale side hallway (no doorway at the other end) between FarmingModule_01 and nothing")
    check("removed: hallway gone", w.fc_hall.Removed and all_removed(w.fc_parts))
    check("removed: vent and light removed", w.vent.Removed and w.light.Removed)
    eq("removed: attached Holdable detached", w.mounted.components.Holdable.Attached, false)
    check("removed: hallway door and its gap removed", w.door_item.Removed and w.door_gap.Removed)
    check("removed: module-owned doorway, hull, door and wall kept", not w.f_gap.Removed and not w.f_hull.Removed
        and not f_door.Item.Removed and not w.f_wall.Removed)
    check("removed: other submarine's structure kept", not w.foreign.Removed)
    for _, loose in ipairs({ w.held, w.worn, w.crate, w.mounted }) do
        local name = "removed: loose item " .. loose.ID
        check(name .. " kept", not loose.Removed)
        check(name .. " inside Farming's hull", centre_in(loose, S_FARMING_HULL), loose.Rect.X .. "," .. loose.Rect.Y)
        eq(name .. " current hull", loose.CurrentHull and loose.CurrentHull.ID, 4750)
        has(name .. " move logged", text, "moved loose item " .. loose.ID .. " into hull 4750")
    end
    check("removed: contained item neither removed nor moved", not w.crate_content.Removed
        and w.crate_content.Rect.X == 565)
    check("removed: no item left behind", not text:find("is not in hull", 1, true), text)
    eq("removed: Farming doorway still stuck", f_door.Stuck, 100)
    eq("removed: Farming door still non-interactable", f_door.Item.NonInteractable, true)
    eq("removed: Farming panel still locked", f_door.panel.TemporarilyLocked, true)
    check("removed: Farming doorway not reopened", not text:find("gap 4835", 1, true), text)
    eq("removed: removed only while loading", world.removed_unloaded, nil)
end

do -- M2: Medical moved 17 px right: both doorways still reach the hallway, but the pair is 20 px off: removed with
   -- the near-miss reason, and not rebuilt.
    local w = save_outpost({ medical_dx = 17 })
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    local text = logs_text()
    has("misaligned: logged", text, "removed stale side hallway (offset 20 px: move MedicalModule_02 20 px left) "
        .. "between AdminModule_02L and MedicalModule_02")
    check("misaligned: hallway gone", w.am_hall.Removed and all_removed(w.am_parts))
    check("misaligned: Farming/Crew hallway kept", not w.fc_hall.Removed)
    eq("misaligned: not rebuilt", world.calls.generate, 0)
end

local function entity_by_id(id)
    for _, entity in ipairs(world.entities) do if entity.ID == id then return entity end end
    return nil
end

do -- G1: Crew moved 50 px closer: both doorways still reach the hallway and the pair passes, but the hallway now
   -- overlaps Crew's hull: removed and rebuilt between the hulls where they are.
    local w = save_outpost({ crew_dx = -50 })
    world.generate = vanilla_like_hallway(9960, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    local text = logs_text()
    has("overlap: logged", text,
        "removed stale side hallway (overlaps CrewModule_02 by 50 px) between FarmingModule_01 and CrewModule_02")
    check("overlap: old hallway gone", w.fc_hall.Removed and all_removed(w.fc_parts))
    local hall = entity_by_id(9960)
    eq("overlap: rebuilt from Farming's hull", hall and hall.Rect.X, 479)
    eq("overlap: rebuilt to Crew's moved hull", hall and hall.Rect.X + hall.Rect.Width, 590)
end

do -- G1: Crew shifted 2 px up (now 0 px off, within the accept rule all along): the hallway's centre is 2 px from
   -- the doorways' centre: removed and rebuilt lined up. The Admin/Medical hallway, 0.5 px off, stays.
    local w = save_outpost({ crew_dy = 2 })
    world.generate = vanilla_like_hallway(9970, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    local text = logs_text()
    has("off centre: logged", text, "removed stale side hallway (off the doorways' centre by 2.0 px) between "
        .. "FarmingModule_01 and CrewModule_02")
    check("off centre: old hallway gone", w.fc_hall.Removed)
    check("off centre: Admin/Medical kept", not w.am_hall.Removed)
    local hall = entity_by_id(9970)
    eq("off centre: rebuilt on the doorways' centre", hall and hall.Rect.Y - hall.Rect.Height / 2, 542)
end

do -- G1 boundary: Medical snapped 3 px left onto Admin's doorway leaves hallway 5955 1 px off centre: kept.
    local w = save_outpost({ medical_dx = -3 })
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    check("1 px off: kept", not w.am_hall.Removed and not logs_text():find("stale", 1, true), logs_text())
end

-- Doors in the save's side-link doorways, owned by their modules, open from the last load.
local function open_door(g, m)
    local door = door_in(g, { Stuck = 0, NonInteractable = false })
    door.panel.TemporarilyLocked = false
    m.Entities:Add(door.Item)
    return door
end

do -- G2: a stale removal on a load where the DLC's lock pass does not run: hook 2 runs it, so Farming's orphaned
   -- doorway ends up sealed, and the valid Admin/Medical pair is reopened after it.
    local w = save_outpost({ no_crew = true })
    local f_door, a_door, m_door = open_door(w.f_gap, w.farming), open_door(w.a_gap, w.admin),
        open_door(w.m_gap, w.medical)
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    local text = logs_text()
    eq("lock pass: run once", #world.calls.lock, 1)
    check("lock pass: on the outpost's modules, removing unused gaps", world.calls.lock[1]
        and world.calls.lock[1].modules == w.sub.OutpostModules and world.calls.lock[1].remove_unused_gaps == true)
    eq("lock pass: Farming doorway stuck", f_door.Stuck, 100)
    eq("lock pass: Farming door non-interactable", f_door.Item.NonInteractable, true)
    eq("lock pass: Farming panel locked", f_door.panel.TemporarilyLocked, true)
    has("lock pass: Admin/Medical reopened", text, "gap 3836): distance 33 px, offset 3 px: reopened")
    check("lock pass: Admin/Medical doors open again", a_door.Stuck == 0 and m_door.Stuck == 0
        and not a_door.Item.NonInteractable and not m_door.Item.NonInteractable)
    check("lock pass: no failure", not text:find("LockUnusedDoors failed", 1, true), text)
end

do -- G2: no stale removal, no lock pass from the mod.
    local w = save_outpost()
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    eq("no stale removal: no lock pass", #world.calls.lock, 0)
end

do -- G2: a failing lock pass is logged by name and the reopen still runs.
    local w = save_outpost({ no_crew = true })
    local lock = statics["Barotrauma.OutpostGenerator"].LockUnusedDoors
    statics["Barotrauma.OutpostGenerator"].LockUnusedDoors = function() error("lock broke") end
    load_outpost(w.sub)
    statics["Barotrauma.OutpostGenerator"].LockUnusedDoors = lock
    local text = logs_text()
    has("lock failure: logged", text, "OutpostGenerator.LockUnusedDoors failed: ")
    has("lock failure: reopen still runs", text, "reopened (hallway already there)")
end

do -- S2: Crew moved away along the passage: 2 px short of Crew's hull is kept, 3 px is rebuilt.
    local w = save_outpost({ crew_dx = 2 })
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    check("2 px away: kept", not w.fc_hall.Removed and not logs_text():find("stale", 1, true), logs_text())
    w = save_outpost({ crew_dx = 3 })
    world.generate = vanilla_like_hallway(9980, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    has("3 px away: logged", logs_text(),
        "removed stale side hallway (3 px away from CrewModule_02) between FarmingModule_01 and CrewModule_02")
    check("3 px away: old hallway gone", w.fc_hall.Removed)
    local hall = entity_by_id(9980)
    eq("3 px away: rebuilt to Crew's hull", hall and hall.Rect.X + hall.Rect.Width, 643)
end

do -- G1 boundary: Crew moved closer: 2 px of overlap is kept, 3 px is rebuilt.
    local w = save_outpost({ crew_dx = -2 })
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    check("2 px overlap: kept", not w.fc_hall.Removed and not logs_text():find("stale", 1, true), logs_text())
    w = save_outpost({ crew_dx = -3 })
    world.generate = vanilla_like_hallway(9985, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    has("3 px overlap: logged", logs_text(), "removed stale side hallway (overlaps CrewModule_02 by 3 px)")
    check("3 px overlap: old hallway gone", w.fc_hall.Removed)
end

do -- S1: Crew removed by something after hook 1 (the hook 2 safety net): hook 1 still sees the pair, hook 2
   -- of the same load removes the hallway, closes and seals Farming's door, and touches nothing else.
    local w = save_outpost()
    local f_door = door_in(w.f_gap, { Stuck = 0, NonInteractable = false })
    f_door.IsOpen, f_door.panel.TemporarilyLocked = true, false
    w.farming.Entities:Add(f_door.Item)
    world.generate = function() error("must not build") end
    load_outpost(w.sub, nil, function() -- Crew goes between the two hooks
        w.c_hull:Remove()
        w.c_gap:Remove()
        w.sub.OutpostModules = List.new({ w.farming, w.admin, w.medical })
    end)
    local text = logs_text()
    local hook2 = text:find("1 candidate pair(s)", 1, true) or 0
    local line = text:find("removed stale side hallway (no doorway at the other end) between FarmingModule_01 and "
        .. "nothing", 1, true)
    check("same load: removed in hook 2", line ~= nil and line > hook2, text)
    check("same load: hallway gone", w.fc_hall.Removed and all_removed(w.fc_parts))
    eq("same load: Farming door closed", f_door.IsOpen, false)
    eq("same load: Farming door sealed", f_door.Stuck, 100)
    check("same load: Admin/Medical kept and reopened", not w.am_hall.Removed and none_removed(w.am_parts)
        and text:find("gap 3836): distance 33 px, offset 3 px: reopened", 1, true) ~= nil)
    local kept = { w.f_gap, w.f_hull, w.f_wall, f_door.Item, w.a_hull, w.a_gap, w.m_hull, w.m_gap, w.foreign, w.bag }
    check("same load: nothing of the remaining modules removed", none_removed(kept))
end

do -- V2: Medical's module file is missing, so the DLC drops the module but its entities load unowned. Its hull
   -- (the save's 3934) touches hallway 5955: one cluster far bigger than a hallway, left alone and logged.
    local w = save_outpost()
    w.sub.OutpostModules = List.new({ w.farming, w.admin, w.crew })
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    has("module-sized: logged", logs_text(), "unowned cluster at hull 3934 left alone (not shaped like a side hallway)")
    check("module-sized: nothing of it removed", not w.m_hull.Removed and not w.m_gap.Removed
        and not w.am_hall.Removed and none_removed(w.am_parts))
    check("module-sized: Farming/Crew hallway kept", not w.fc_hall.Removed)
end

do -- V2: four touching hulls, or one hull with more than 40 entities, is not a side hallway either.
    local w = save_outpost()
    local four = {}
    for i = 0, 3 do four[#four + 1] = hull({ 9840 + i, 2000 + 50 * i, 2000, 2050 + 50 * i, 2030 }) end
    local crowded = hull({ 9850, 3000, 2000, 3100, 2100 })
    for i = 1, 40 do structure(3000 + i, 2010, 3001 + i, 2020, false) end
    api.remove_stale_hallways(w.sub, {})
    local text = logs_text()
    has("four hulls: left alone", text, "unowned cluster at hull 9840 left alone")
    has("41 entities: left alone", text, "unowned cluster at hull 9850 left alone")
    check("four hulls and crowded hull kept", none_removed(four) and not crowded.Removed)
end

do -- A hull that is never saved (a docking hull) is no side hallway.
    local w = save_outpost()
    local docking = hull({ 9860, 2000, 2000, 2100, 2100 })
    docking.ShouldBeSaved = false
    eq("docking hull: not a cluster", cluster_with(api.side_clusters(api.outpost_view(w.sub), w.sub), 9860), nil)
end

do -- Loose items go to the hull of the end doorway nearest them: with both ends there (Crew 3 px away), an item by
   -- Farming's doorway goes to Farming even though Crew's hull centre is nearer, one by Crew's doorway to Crew.
    local w = save_outpost({ crew_dx = 3 })
    local west, east = pickable({ 9871, 490, 470, 20, 20 }), pickable({ 9872, 615, 470, 20, 20 })
    world.generate = vanilla_like_hallway(9990, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    eq("nearest end: west item to Farming", west.CurrentHull and west.CurrentHull.ID, 4750)
    eq("nearest end: east item to Crew", east.CurrentHull and east.CurrentHull.ID, 4302)
end

do -- Should-fix 3: a doorless doorway left without a partner gets the walls that plug it back; a valid pair's plug
   -- walls stay off.
    local w = save_outpost({ no_crew = true })
    local f_plug = structure(460, 440, 482, 640, true, { IsDisabled = true })
    w.farming.Entities:Add(f_plug)
    local a_plug = structure(100, -560, 180, -530, true, { IsDisabled = true })
    w.admin.Entities:Add(a_plug)
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    eq("plug walls: Farming's back on", f_plug.IsDisabled, false)
    eq("plug walls: Admin's (valid pair) still off", a_plug.IsDisabled, true)
end

do -- Should-fix 4: a stale check that throws is logged by name; the build step and the reopen still run.
    local w = save_outpost()
    new_entity("Structure", {}) -- an unowned entity with no rect makes the check throw
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    local text = logs_text()
    has("check throws: logged", text, "stale side hallway check failed: ")
    has("check throws: build step ran", text, "2 candidate pair(s) in Research")
    has("check throws: reopen ran", text, "reopened (hallway already there)")
end

do -- M3: a removal that throws stops there, logs the hull ID, and leaves the rest; the pair is not rebuilt.
    local w = save_outpost({ crew_dx = 50 })
    local stuck = w.fc_parts[3]
    stuck.Remove = function() error("cannot remove") end
    world.generate = function() error("must not build over a half-removed hallway") end
    load_outpost(w.sub)
    local text = logs_text()
    has("removal error: logged", text, "STALE REMOVAL FAILED for side hallway hull 5878")
    has("removal error: reason", text, "cannot remove")
    check("removal error: not called removed", not text:find("removed stale side hallway", 1, true), text)
    check("removal error: hull left", not w.fc_hall.Removed)
    check("removal error: later structures left", not w.fc_parts[4].Removed and not w.fc_parts[10].Removed)
    eq("removal error: no hallway built", world.calls.generate, 0)
end

do -- M3: a fixture that holds an item (removing it would drop the item outside any hull) stops the removal before
   -- anything changes, loose items included.
    local w = save_outpost({ crew_dx = 50 })
    local held = pickable({ 9831, 600, 520, 10, 10 }, "Holdable", { ParentInventory = {} })
    local bracket = item({ ID = 9830, WorldRect = rect(595, 505, 615, 525), components = { ItemContainer = {} },
        ContainedItems = List.new({ held }) })
    local loose = pickable({ 9832, 500, 470, 20, 20 })
    world.generate = function() error("must not build over a kept hallway") end
    load_outpost(w.sub)
    local text = logs_text()
    has("stocked fixture: logged", text, "STALE REMOVAL FAILED for side hallway hull 5878")
    has("stocked fixture: names it", text, "fixture 9830 holds items")
    check("stocked fixture: nothing removed", not w.fc_hall.Removed and none_removed(w.fc_parts)
        and not bracket.Removed and not held.Removed)
    check("stocked fixture: loose item not moved", loose.Rect.X == 500)
end

do -- M3: a cluster whose hull lies wholly inside a module's hull bounds is not a side hallway: skipped and logged.
    local w = save_outpost()
    local inner = hull({ 9810, 700, 450, 800, 600 })
    load_outpost(w.sub)
    has("inside module: logged", logs_text(),
        "skipped unowned hull 9810: inside CrewModule_02's hull bounds, not a side hallway")
    check("inside module: kept", not inner.Removed)
end

do -- An entrance-only or partial load (a module whose entities did not load) removes nothing, even with Crew moved.
    local w = save_outpost({ crew_dx = 50, unloaded = true })
    world.generate = function() return List.new() end
    load_outpost(w.sub)
    check("partial load: hallway kept", not w.fc_hall.Removed and none_removed(w.fc_parts))
    check("partial load: no stale line", not logs_text():find("stale", 1, true))
end

do -- A hallway at no doorway at all: removed, and a loose item in it goes to the nearest module hull.
    local w = save_outpost()
    local lone = hull({ 9820, 2000, 2000, 2160, 2100 })
    local thing = pickable({ 9821, 2050, 2050, 20, 20 })
    api.remove_stale_hallways(w.sub)
    has("no ends: logged", logs_text(),
        "removed stale side hallway (no doorway at either end) between nothing and nothing")
    check("no ends: hull removed", lone.Removed)
    check("no ends: item kept", not thing.Removed)
    eq("no ends: item in the nearest module hull (Crew)", thing.CurrentHull and thing.CurrentHull.ID, 4302)
end

-- Seams ---------------------------------------------------------------------------------------------------------
-- Cooper's save of 12-07 02:13 (Research outpost, save-file IDs): side hallway 5905 stops 1 px short of Farming's
-- hull (480 against 479) and is flush with Crew's; side hallway 7446 is flush with Admin's and Medical's hulls.
-- opts: crew_dx / medical_dy shift a module; fc_left moves hallway 5905's left edge; no_fc_hall leaves it out.
local function seam_outpost(opts)
    opts = opts or {}
    new_world()
    local w = {}
    w.f_hull, w.f_gap = hull({ 4812, -1073, 438, 479, 694 }), gap({ 4897, 454, 438, 488, 646, true })
    w.c_hull = hull(shift({ 4364, 640, 404, 1248, 724 }, opts.crew_dx or 0, 0))
    w.c_gap = gap(shift({ 4226, 631, 436, 665, 644, true }, opts.crew_dx or 0, 0))
    w.a_hull, w.a_gap = hull({ 3753, -113, -781, 319, -541 }), gap({ 3608, 79, -574, 207, -525, false })
    w.m_hull = hull(shift({ 4000, -1041, -508, 303, -220 }, 0, opts.medical_dy or 0))
    w.m_gap = gap(shift({ 3902, 79, -530, 207, -471, false }, 0, opts.medical_dy or 0))
    w.farming = module(7, "FarmingModule_01", { w.f_hull, w.f_gap })
    w.crew = module(5, "CrewModule_02", { w.c_hull, w.c_gap })
    w.admin = module(3, "AdminModule_02L", { w.a_hull, w.a_gap })
    w.medical = module(4, "MedicalModule_02", { w.m_hull, w.m_gap })
    if not opts.no_fc_hall then w.fc_hall = hull({ 5905, opts.fc_left or 480, 436, 640, 644 }) end
    w.am_hall = hull({ 7446, 47, -541, 239, -508 })
    w.sub = outpost({ w.farming, w.crew, w.admin, w.medical })
    return w
end

-- left, bottom, right, top of an entity's local Rect.
local function rect_edges(entity)
    local r = entity.Rect
    return string.format("%d,%d,%d,%d", r.X, r.Y - r.Height, r.X + r.Width, r.Y)
end

local function seam_lines(text)
    local lines = {}
    for line in text:gmatch("[^\n]+") do
        if line:find("seam", 1, true) then lines[#lines + 1] = line end
    end
    return lines
end

local function farming_crew_pair(sub)
    for _, pair in ipairs((pairs_of(sub))) do
        if pair.a.gap.ID == 4897 then return pair end
    end
    return nil
end

do -- Cooper's case: hallway 5905's left edge moves onto Farming's hull edge inside the constructor (hook 1), its
   -- right edge stays at Crew's and its height is kept; no module hull changes; the flush up-down hallway is untouched.
    local w = seam_outpost()
    world.generate = function() error("must not build") end
    local in_hook1, relinked_in_hook1
    load_outpost(w.sub, nil, function()
        in_hook1 = rect_edges(w.fc_hall)
        relinked_in_hook1 = table.concat(world.relinked or {}, ",")
    end)
    local text = logs_text()
    eq("seam: hallway fitted in hook 1", in_hook1, "479,436,640,644")
    eq("seam: hallway still fitted after the load", rect_edges(w.fc_hall), "479,436,640,644")
    eq("seam: Farming hull unchanged", rect_edges(w.f_hull), "-1073,438,479,694")
    eq("seam: Crew hull unchanged", rect_edges(w.c_hull), "640,404,1248,724")
    eq("seam: Admin hull unchanged", rect_edges(w.a_hull), "-113,-781,319,-541")
    eq("seam: Medical hull unchanged", rect_edges(w.m_hull), "-1041,-508,303,-220")
    eq("seam: flush up-down hallway untouched", rect_edges(w.am_hall), "47,-541,239,-508")
    eq("seam: one rect made, while loading", #(world.rects_made or {}) == 1 and world.rects_made[1].loading, true)
    eq("seam: both doorway gaps relinked in hook 1", relinked_in_hook1, "4897,4226")
    local lines = seam_lines(text)
    eq("seam: one seam line", #lines, 1)
    eq("seam: logged", lines[1], "[OutpostMultiConnect] closed a 1 px seam at FarmingModule_01")
    check("seam: not stale", not text:find("stale", 1, true), text)
    has("seam: pair reopened", text, "gap 4226): distance 161 px, offset 2 px: reopened (hallway already there)")
end

do -- Both ends short: Crew 2 px further (the stale limit) is fitted too; up-down, Medical 1 px up grows the hallway's
   -- top by 1 px and keeps its bottom on Admin's hull.
    local w = seam_outpost({ crew_dx = 2, medical_dy = 1 })
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    local text = logs_text()
    eq("both ends: hallway spans Farming to Crew", rect_edges(w.fc_hall), "479,436,642,644")
    eq("up-down: hallway spans Admin to Medical", rect_edges(w.am_hall), "47,-541,239,-507")
    has("both ends: Crew logged", text, "closed a 2 px seam at CrewModule_02")
    has("up-down: Medical logged", text, "closed a 1 px seam at MedicalModule_02")
    eq("both ends: three seam lines", #seam_lines(text), 3)
end

do -- 3 px short of Crew's hull is stale, not fitted: removed and rebuilt (flush) instead.
    local w = seam_outpost({ crew_dx = 3 })
    world.generate = vanilla_like_hallway(9995, w.f_hull, w.c_hull, true)
    load_outpost(w.sub)
    local text = logs_text()
    has("3 px: stale", text,
        "removed stale side hallway (3 px away from CrewModule_02) between FarmingModule_01 and CrewModule_02")
    check("3 px: old hallway removed", w.fc_hall.Removed)
    eq("3 px: no seam closed", #seam_lines(text), 0)
    local hall = entity_by_id(9995)
    eq("3 px: rebuilt hallway flush", hall and hall.Rect.X .. "," .. (hall.Rect.X + hall.Rect.Width), "479,643")
end

do -- The fit itself never fits a hallway 3 px short at one end, even with the other end flush.
    local w = seam_outpost({ fc_left = 482 })
    w.sub.Loading = true
    local pair = farming_crew_pair(w.sub)
    check("3 px direct: the pair has the hallway", pair and pair.hallway and pair.hallway[5905])
    api.fit_hallway(w.sub, pair, { [5905] = true })
    eq("3 px direct: hallway unchanged", rect_edges(w.fc_hall), "482,436,640,644")
    eq("3 px direct: nothing logged", #seam_lines(logs_text()), 0)
end

do -- Never once the outpost has loaded (the Hull.Rect setter would run Gap.UpdateHulls): an error, nothing changed.
    local w = seam_outpost()
    w.sub.Loading = false
    local pair = farming_crew_pair(w.sub)
    local ok, err = pcall(api.fit_hallway, w.sub, pair, { [5905] = true })
    eq("not loading: refused", ok, false)
    eq("not loading: reason", err, "the outpost is not loading")
    eq("not loading: hallway unchanged", rect_edges(w.fc_hall), "480,436,640,644")
    eq("not loading: no rect made", world.rects_made, nil)
end

do -- A new hallway built 1 px short of Farming's hull is fitted right after the build.
    local w = seam_outpost({ no_fc_hall = true })
    local built
    world.generate = function()
        built = hull({ 9996, 480, 436, 640, 644 })
        return List.new({ built })
    end
    load_outpost(w.sub)
    local text = logs_text()
    has("after build: built", text, "hallway built (1 entities)")
    eq("after build: hallway fitted", built and rect_edges(built), "479,436,640,644")
    has("after build: logged", text, "closed a 1 px seam at FarmingModule_01")
    eq("after build: Farming hull unchanged", rect_edges(w.f_hull), "-1073,438,479,694")
end

do -- A fit that throws logs one line and changes nothing; the build step and the reopen still run.
    local w = seam_outpost()
    local make = statics["Microsoft.Xna.Framework.Rectangle"].__new
    statics["Microsoft.Xna.Framework.Rectangle"].__new = function() error("no rectangle") end
    world.generate = function() error("must not build") end
    load_outpost(w.sub)
    statics["Microsoft.Xna.Framework.Rectangle"].__new = make
    local text = logs_text()
    local lines = seam_lines(text)
    eq("fit throws: one line", #lines, 1)
    has("fit throws: logged by name", lines[1], "seam fit at gap 4897 failed: ")
    eq("fit throws: hallway unchanged", rect_edges(w.fc_hall), "480,436,640,644")
    has("fit throws: build step ran", text, "2 candidate pair(s) in Research")
    has("fit throws: reopen ran", text, "gap 4226): distance 161 px, offset 2 px: reopened")
end

-- Multiplayer ------------------------------------------------------------------------------------------------------
-- Every machine loads the outpost itself, so the server and each client must do the same things in the same order.

-- Everything a load did to entities and every game call it made (with arguments and entity IDs), in order, the call
-- counts, its log lines but the multiplayer ones, and the end state with every rect and door. Links are sorted: the
-- stub relinks a gap in its entity list's order, where the game uses its hull list.
local function trace()
    local logs, entities, lines = {}, {}, {}
    for _, line in ipairs(world.logs) do
        if not line:find("multiplayer", 1, true) then logs[#logs + 1] = line end
    end
    for _, entity in ipairs(world.entities) do entities[#entities + 1] = entity end
    table.sort(entities, function(x, y) return x.ID < y.ID end)
    for _, entity in ipairs(entities) do
        local links = {}
        for _, linked in ipairs(entity.linkedTo) do links[#links + 1] = linked.ID end
        table.sort(links)
        local r = entity.Rect
        local line = string.format("%d disabled=%s links=%s rect=%s", entity.ID, tostring(entity.IsDisabled),
            table.concat(links, ","), r and (r.X .. "," .. r.Y .. "," .. r.Width .. "," .. r.Height) or "-")
        if entity.door then
            line = line .. " stuck=" .. tostring(entity.door.Stuck) .. " nonint=" .. tostring(entity.NonInteractable)
                .. " locked=" .. tostring(entity.door.panel.TemporarilyLocked)
                .. " open=" .. tostring(entity.door.IsOpen)
        end
        lines[#lines + 1] = line
    end
    local calls = world.calls
    local counts = string.format("generate=%d map_loaded=%d oxygen=%d ladders=%d lock=%d get_items=%s", calls.generate,
        #calls.map_loaded, #calls.oxygen, #calls.ladders, #calls.lock, tostring(calls.get_items))
    return table.concat(world.actions, "\n") .. "\n--\n" .. counts .. "\n--\n" .. table.concat(logs, "\n") .. "\n--\n"
        .. table.concat(lines, "\n")
end

local function signature_line()
    for _, line in ipairs(world.logs) do
        if line:find("side hallways, entity IDs", 1, true) then return line end
    end
    return nil
end

-- Cooper's save with Crew 2 px further right and the Admin/Medical hallway gone, plus a Storage module far away
-- whose open door leads into a side hallway with no other end, and a side hallway at no doorway. Each loose item in
-- those two is moved out and both are removed in hook 1; hook 1 closes the 2 px seam of the Farming/Crew hallway and
-- builds an up-down Admin/Medical hallway (a hull and a waypoint); hook 2 runs the map-load setup on it, closes the
-- Storage door, runs the lock pass, reopens both pairs (doors sealed, two waypoints in each Admin/Medical doorway),
-- relinks oxygen and aligns the new hallway's ladders. So every step of both hooks runs.
local function mp_outpost()
    local w = save_outpost({ crew_dx = 2 })
    w.am_hall:Remove()
    for _, part in ipairs(w.am_parts) do part:Remove() end
    w.s_hull, w.s_gap = hull({ 9710, 3000, 2000, 3400, 2200 }), gap({ 9711, 3383, 2010, 3417, 2190, true })
    w.storage = module(9, "StorageModule_01", { w.s_hull, w.s_gap })
    w.sub.OutpostModules:Add(w.storage)
    w.s_door = open_door(w.s_gap, w.storage)
    w.s_door.IsOpen = true
    w.s_hall = hull({ 9712, 3400, 2010, 3500, 2190 })
    w.s_wall = structure(3410, 2020, 3490, 2030, false, { ID = 9714 })
    w.s_loose = pickable({ 9713, 3420, 2120, 20, 20 })
    hull({ 9820, 2000, 2000, 2160, 2100 })
    pickable({ 9821, 2050, 2050, 20, 20 })
    w.f_door = open_door(w.f_gap, w.farming)
    for _, side in ipairs({ { w.a_gap, w.admin }, { w.m_gap, w.medical } }) do
        local door = door_in(side[1])
        side[2].Entities:Add(door.Item)
        waypoint({ ConnectedGap = side[1], IsDisabled = true })
        waypoint({ ConnectedGap = side[1], IsDisabled = true })
    end
    local up_down = vanilla_like_hallway(9960, w.a_hull, w.m_hull, false)
    world.generate = function(child)
        local list = up_down(child)
        list:Add(waypoint({ ID = 9961, WorldRect = rect(130, -530, 136, -524) }))
        return list
    end
    world.actions = {}
    return w
end

-- One load as `role`; reorder(list) reorders MapEntityList before each hook. Returns the trace and the world.
local function mp_run(role, reorder)
    local w = mp_outpost()
    if reorder then reorder(world.entities) end
    set_role(role)
    load_outpost(w.sub, nil, function()
        if reorder then reorder(world.entities) end
    end)
    set_role("single")
    return trace(), w
end

local function reverse(list)
    local n = #list
    for i = 1, math.floor(n / 2) do list[i], list[n + 1 - i] = list[n + 1 - i], list[i] end
end

-- A message as a client's arrives at the server: its values read back in order.
local function incoming(...)
    local values, i = { ... }, 0
    local function read()
        i = i + 1
        return values[i]
    end
    return { ReadUInt16 = read, ReadString = read }
end

do -- M1/M8: a server and a client load the same outpost with the same actions, the same game calls, the same end
   -- state and the same signature, and do what single player does.
    local server, w = mp_run("server")
    local server_line = signature_line()
    for _, step in ipairs({ "rect 479,644,163,208", "remove 9712", "move 9713 ", "remove 9820", "move 9821 ",
        "generate 3542 3836", "map loaded 9960,9961 false", "lock unused doors 5 true",
        "link oxygen items-of-outpost true", "align ladders 3542 3836 Top" }) do
        has("same load: step ran: " .. step, server, step)
    end
    eq("same load: Storage door closed", w.s_door.IsOpen, false)
    check("same load: signature line", server_line ~= nil and server_line:find(
        "^%[OutpostMultiConnect%] multiplayer: 2 side hallways, entity IDs 2662%-%d+, signature %d+$") ~= nil,
        tostring(server_line))
    local client = mp_run("client")
    check("same load: client does what the server does", client == server, client)
    eq("same load: client signature", signature_line(), server_line)
    local single = mp_run("single")
    check("same load: single player does the same", single == server, single)
    eq("same load: no signature line in single player", signature_line(), nil)
end

do -- M5: a different MapEntityList order (reversed) gives the same actions and the same signature.
    local server = mp_run("server")
    local line = signature_line()
    local reversed = mp_run("server", reverse)
    check("reordered list: same actions and state", reversed == server, reversed)
    eq("reordered list: same signature", signature_line(), line)
    local client = mp_run("client", reverse)
    check("reordered list on a client: same actions and state", client == server, client)
end

do -- M3: in multiplayer, hook 2 outside a load (the outpost became player-owned mid-round) does nothing; single
   -- player still reopens there, as before.
    local w = mp_outpost()
    set_role("client")
    load_outpost(w.sub)
    -- the doors sealed again, as a lock pass would, then the mid-round call
    statics["Barotrauma.OutpostGenerator"].LockUnusedDoors(w.sub.OutpostModules, true)
    world.actions, world.logs, world.sent = {}, {}, {}
    local before = trace()
    finish_hook.fn(nil, { outpost = w.sub })
    set_role("single")
    eq("mid-round: nothing changed", trace(), before)
    eq("mid-round: one line", #world.logs, 1)
    has("mid-round: why", world.logs[1], "multiplayer: Research was not loaded just now, nothing done")
    eq("mid-round: nothing sent", #world.sent, 0)
    finish_hook.fn(nil, { outpost = w.sub })
    has("mid-round, single player: reopened as before", logs_text(), "reopened (hallway already there)")
end

do -- M4: in multiplayer the hallway's location type is the loading level's start location's; single player keeps
   -- the campaign map's current location; with no level, multiplayer passes nil.
    for _, case in ipairs({ { "server", "start location" }, { "client", "start location" },
        { "single", "map location" } }) do
        local w = farming_crew()
        Level.Loaded = { StartLocation = { Type = "start location" } }
        Game.GameSession = { Map = { CurrentLocation = { Type = "map location" } } }
        world.generate = function() return List.new({ hull({ 9500, 368, 830, 528, 1020 }) }) end
        set_role(case[1])
        load_outpost(w.sub)
        set_role("single")
        eq("location type, " .. case[1], world.calls.generate_args and world.calls.generate_args.location_type,
            case[2])
    end
    local w = farming_crew()
    Level.Loaded = nil
    world.generate = function() return List.new({ hull({ 9500, 368, 830, 528, 1020 }) }) end
    set_role("client")
    load_outpost(w.sub)
    set_role("single")
    Game.GameSession = nil
    eq("location type, no level: built", world.calls.generate, 1)
    eq("location type, no level: nil", world.calls.generate_args and world.calls.generate_args.location_type, nil)
end

do -- M6: a client sends its signature; the server compares each client's with its own and logs the result.
    mp_run("client")
    local line = signature_line()
    local signature = (line or ""):match("signature (%d+)$")
    eq("client: one message", #world.sent, 1)
    local message = world.sent[1]
    eq("client: message name", message and message.name, "OutpostMultiConnect.signature")
    eq("client: message values", message and table.concat(message.values, " "), SUB_ID .. " " .. tostring(signature))
    mp_run("server")
    eq("server: sends nothing", #world.sent, 0)
    eq("server: same signature", signature_line(), line)
    api.on_signature_message(incoming(SUB_ID, signature), { Name = "Alice" })
    api.on_signature_message(incoming(SUB_ID, "123"), { Name = "Bob" })
    has("server: match logged", logs_text(), "[OutpostMultiConnect] multiplayer: Alice matches")
    has("server: mismatch logged", logs_text(),
        "[OutpostMultiConnect] multiplayer: MISMATCH with Bob: server " .. tostring(signature) .. ", client 123")
    mp_run("single")
    eq("single player: sends nothing", #world.sent, 0)
end

do -- M6: a client signature that reaches the server between its hooks is compared once the server's is known.
    local w = mp_outpost()
    set_role("server")
    load_outpost(w.sub, nil, function()
        api.on_signature_message(incoming(SUB_ID, "4"), { Name = "Carol" })
        check("early signature: waits", not logs_text():find("Carol", 1, true), logs_text())
    end)
    set_role("single")
    local signature = (signature_line() or ""):match("signature (%d+)$")
    has("early signature: compared after hook 2", logs_text(),
        "multiplayer: MISMATCH with Carol: server " .. tostring(signature) .. ", client 4")
end

do -- M6: a send that fails, or a message that does not read, only logs; the load is the same.
    local plain = mp_run("client")
    local send = Networking.Send
    Networking.Send = function() error("no connection") end
    local broken = mp_run("client")
    Networking.Send = send
    has("send fails: logged", logs_text(), "multiplayer signature failed: ")
    check("send fails: same load", broken == plain, broken)
    new_world()
    api.on_signature_message({ ReadUInt16 = function() error("short message") end }, { Name = "Dave" })
    has("unreadable message: logged", logs_text(), "multiplayer: could not read a client's signature: ")
end

do -- M5: a build that fails leaves the same state whatever order MapEntityList has when restore runs.
    local function failed_build(reorder)
        local w = mp_outpost()
        world.generate = function()
            local list = List.new({ hull({ 9972, 5000, 5000, 5100, 5100 }), item({ ID = 9974 }), item({ ID = 9973 }) })
            if reorder then reorder(world.entities) end
            return list
        end
        set_role("server")
        load_outpost(w.sub)
        set_role("single")
        return trace()
    end
    local plain = failed_build()
    has("failed build: restored", plain, "FAILED, left sealed: gap 3542 does not link to the hallway")
    has("failed build: added entities removed in ID order", plain, "remove 9972\nremove 9973\nremove 9974")
    local reordered = failed_build(reverse)
    check("failed build, reordered list: same actions and state", reordered == plain, reordered)
end

do -- M5: candidates tied on rank, distance and offset are taken in gap ID order, whatever the modules' entity order:
   -- Farming's doorway faces two Crew doorways 2 px above and 2 px below it (the lower ID wins), and two Farming
   -- doorways (2 px above and below) face Crew's one doorway (the lower ID wins).
    local function tied(order, crew_side)
        new_world()
        local f_hull, c_hull = hull(FARMING_HULL), hull(CREW_HULL)
        local f_gaps, c_gaps
        if crew_side then
            f_gaps = { gap(shift(FARMING_GAP, 0, -3)) } -- centre 924, level with Crew's real doorway
            c_gaps = { gap(shift(CREW_GAP, 0, 2, 3778)), gap(shift(CREW_GAP, 0, -2, 3777)) }
        else
            f_gaps = { gap(shift(FARMING_GAP, 0, -1, 4454)), gap(shift(FARMING_GAP, 0, -5, 4453)) }
            c_gaps = { gap(CREW_GAP) }
        end
        local list = crew_side and c_gaps or f_gaps
        if order then list[1], list[2] = list[2], list[1] end
        local f_entities, c_entities = { f_hull }, { c_hull }
        for _, g in ipairs(f_gaps) do f_entities[#f_entities + 1] = g end
        for _, g in ipairs(c_gaps) do c_entities[#c_entities + 1] = g end
        local found = pairs_of(outpost({ module(7, "FarmingModule_01", f_entities),
            module(5, "CrewModule_02", c_entities) }))
        return #found .. " " .. (found[1] and (found[1].a.gap.ID .. "-" .. found[1].b.gap.ID) or "none")
    end
    eq("tied on the a doorway: lower b gap", tied(false, true), "1 4452-3777")
    eq("tied on the a doorway, other order: lower b gap", tied(true, true), "1 4452-3777")
    eq("tied on the b doorway: lower a gap", tied(false, false), "1 4453-3776")
    eq("tied on the b doorway, other order: lower a gap", tied(true, false), "1 4453-3776")
end

do -- M6: the signature covers every saved unowned entity's type, ID and rect, and nothing else.
    local function signature_of(change)
        local w = save_outpost()
        if change then change(w) end
        return api.side_signature(w.sub)
    end
    local line, base = signature_of()
    eq("signature: line", line, "multiplayer: 2 side hallways, entity IDs 2662-5960, signature " .. tostring(base))
    eq("signature: same world, same signature", select(2, signature_of()), base)
    local changes = {
        { "hull 1 px wider", function(w) w.am_hall.Rect.Width = w.am_hall.Rect.Width + 1 end },
        { "hull 1 px lower", function(w) w.fc_hall.Rect.Y = w.fc_hall.Rect.Y - 1 end },
        { "one more gap", function() gap({ 9990, 500, 500, 510, 600, true }) end },
        { "hull ID shifted past a neighbour", function(w) w.am_hall.ID = 5959 end },
        { "loose item ID shifted, order kept", function(w) w.bag.ID = 2663 end },
        { "loose item moved", function(w) w.bag.Rect.X = w.bag.Rect.X + 1 end },
        { "fixture removed", function(w) w.vent:Remove() end },
        { "a structure became a waypoint", function(w) w.fc_parts[1]._type = "Barotrauma.WayPoint" end },
    }
    for _, case in ipairs(changes) do
        local _, changed = signature_of(case[2])
        check("signature differs: " .. case[1], changed ~= base, tostring(changed))
    end
    local unchanged = {
        { "item in an inventory moved", function(w) w.bag_contents[1].Rect.X = 0 end },
        { "module-owned wall moved", function(w) w.f_wall.Rect.X = 0 end },
        { "docking hull", function() hull({ 9991, 2000, 2000, 2100, 2100 }).ShouldBeSaved = false end },
        { "other submarine's structure moved", function(w) w.foreign.Rect.X = 0 end },
    }
    for _, case in ipairs(unchanged) do
        local _, same = signature_of(case[2])
        eq("signature unchanged: " .. case[1], same, base)
    end
end

do -- M2: filelist.xml lists the synced item file, the file exists and holds an empty item list, and modversion is
   -- the version in the load line.
    local root = script_dir .. "/../OutpostMultiConnect/"
    local function read(path)
        local file = io.open(path, "r")
        if file == nil then return nil end
        local text = file:read("a")
        file:close()
        return text
    end
    local filelist = read(root .. "filelist.xml") or ""
    local listed = filelist:match('<Item file="%%ModDir%%/([%w%-_%.]+)" />')
    eq("filelist: lists the sync file as an Item", listed, "multiplayer-sync.xml")
    local sync = listed and read(root .. listed)
    check("filelist: the sync file exists", sync ~= nil)
    check("filelist: the sync file is an empty item list", sync ~= nil and sync:find("<Items>%s*</Items>") ~= nil,
        tostring(sync))
    local modversion = filelist:match('modversion="([^"]+)"')
    local init = read(init_path) or ""
    eq("filelist: modversion matches the load line", init:match('log%("loaded %(v([^)]+)%)"%)'), modversion)
end

do -- omc_pairs prints the same signature line as hook 2.
    local _, w = mp_run("server")
    local line = signature_line()
    world.logs = {}
    Submarine.Loaded = List.new({ w.sub })
    commands["omc_pairs"]()
    eq("omc_pairs: signature line", signature_line(), line)
end

real_print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
