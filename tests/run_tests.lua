-- Unit tests for Outpost Module Multi-Connections, run on a plain Lua interpreter from the repo root:
--   lua tests/run_tests.lua
-- Loads the real Lua/Autorun/init.lua against stub game globals. The fixture rects are Cooper's Research
-- outpost (campaign save, save-file IDs), written left, bottom, right, top with y up; the cases that need other
-- geometry shift those rects and say so.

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
        calls = { map_loaded = {}, oxygen = {}, ladders = {}, generate = 0 },
        registered = {}, unregistered = {}, offset = { x = 0, y = 0 },
    }
    world.sub = { ID = SUB_ID }
    return world
end

local function remove_entity(entity)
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
    entity.SetDisabled = entity.SetDisabled or function(self, disabled) self.IsDisabled = disabled end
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
local function item(fields)
    fields = fields or {}
    fields.components = fields.components or {}
    fields.Connections = fields.Connections or List.new()
    fields.WorldRect = fields.WorldRect or rect(0, 0, 10, 10)
    fields.RemoveIfLinkedOutpostDoorInUse = fields.RemoveIfLinkedOutpostDoorInUse or false
    fields.IsLadder = fields.IsLadder or false
    fields.GetComponentString = function(self, name) return self.components[name] end
    fields.SetDisabled = function(self, disabled)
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
            return world.generate(child)
        end,
        LinkOxygenGenerators = function(items, remove_existing)
            table.insert(world.calls.oxygen, { items = items, remove_existing = remove_existing })
        end,
        AlignLadders = function(modules)
            table.insert(world.calls.ladders, modules)
        end,
    },
    ["Barotrauma.MapEntity"] = setmetatable({
        MapLoaded = function(entities, update_hulls)
            table.insert(world.calls.map_loaded, { entities = entities, update_hulls = update_hulls })
        end,
    }, { __index = function(_, key) if key == "MapEntityList" then return world.entities end end }),
    ["Barotrauma.Items.Components.Door"] = setmetatable({}, {
        __index = function(_, key) if key == "DoorList" then return world.doors end end }),
    ["Barotrauma.Items.Components.DockingPort"] = setmetatable({}, {
        __index = function(_, key) if key == "List" then return world.docks end end }),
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
    Patch = function(id, class, method, fn, hook_type)
        patches[#patches + 1] = { id = id, class = class, method = method, fn = fn, hook_type = hook_type }
    end,
}
Game = {
    IsMultiplayer = false,
    AddCommand = function(name, _, fn) commands[name] = fn end,
}
Vector2 = { __new = function(x, y) return { X = x, Y = y } end }
Submarine = { Loaded = List.new() }
Level = { Loaded = nil }
OMC_TEST = {}
print = function(text) if world ~= nil then table.insert(world.logs, text) end end

new_world()
dofile(init_path)
local api = OMC_TEST.api

local function logs_text() return table.concat(world.logs, "\n") end

-- Loading ---------------------------------------------------------------------------------------------------

local function patch_for(method)
    for _, patch in ipairs(patches) do
        if patch.method == method then return patch end
    end
    return nil
end
local build_hook, finish_hook = patch_for("InitializeLoadedModules"), patch_for("SetDevicesPlayerTeamInteractable")
eq("two patches", #patches, 2)
eq("build hook class", build_hook and build_hook.class, "Barotrauma.PlacedModule")
eq("build hook runs after", build_hook and build_hook.hook_type, "After")
eq("finish hook class", finish_hook and finish_hook.class, "Barotrauma.OutpostGenerator")
eq("finish hook is a prefix", finish_hook and finish_hook.hook_type, "Before")

-- One outpost load: hook 1 inside the Submarine constructor (still loading, no body, at the origin), then hook 2
-- once the outpost is in place at `offset`.
local function load_outpost(sub, offset)
    sub.Loading, sub.SubBody = true, nil
    Submarine.Loaded = List.new({ sub })
    world.offset = { x = 0, y = 0 }
    build_hook.fn()
    sub.Loading, sub.SubBody = false, {}
    world.offset = offset or { x = 5000, y = -3000 }
    finish_hook.fn(nil, { outpost = sub })
end
check("omc_pairs command added", commands["omc_pairs"] ~= nil)
has("loaded line", logs_text(), "[OutpostMultiConnect] loaded (prototype)")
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
        fake(60, { orphan_gap = 60 }), fake(70) }
    local tried = {}
    local function try(pair, kind)
        table.insert(tried, kind .. " " .. pair.a.gap.ID)
        if pair.a.gap.ID == 10 then return false, "FAILED, left sealed: stub" end
        return true, kind == "reopen" and "reopened (hallway already there)" or "hallway built (1 entities)"
    end
    local built = api.build_pairs(found, try)
    eq("cap: builds counted", built, 2)
    eq("cap: build order", table.concat(tried, ","), "build 10,build 20,build 30")
    tried = {}
    api.reopen_pairs(found, try)
    eq("cap: reopen only the hallway pair", table.concat(tried, ","), "reopen 40")
    local text = logs_text()
    has("cap: failure logged", text, "FAILED, left sealed: stub")
    has("cap: orphan logged", text, "orphan hallway at gap 60")
    has("cap: later pair skipped", text, "skipped (prototype limit 2)")
    check("cap: orphan not attempted", not table.concat(tried, ","):find("60", 1, true))
    eq("cap: MAX_PAIRS", api.MAX_PAIRS, 2)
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
        return List.new({ hull({ 9400, -60, -157, 100, -124 }) })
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
    build_hook.fn()
    eq("hook 1: outpost in place: no build", world.calls.generate, 0)
    w.crew.Entities = List.new()
    w.sub.Loading, w.sub.SubBody = true, nil
    build_hook.fn()
    eq("hook 1: entrance-only: no build", world.calls.generate, 0)
end

do -- In multiplayer both hooks do nothing.
    local w = farming_crew()
    Game.IsMultiplayer = true
    load_outpost(w.sub)
    Game.IsMultiplayer = false
    eq("multiplayer: no log", #world.logs, 0)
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

real_print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
