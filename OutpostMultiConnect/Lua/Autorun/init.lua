-- Outpost Module Multi-Connections: PROTOTYPE.
--
-- In a Home & Harbor player outpost, every module links only to its parent; the lock pass
-- (OutpostGenerator.LockUnusedDoors) seals every other doorway. This prototype finds pairs of sealed
-- doorways on different modules that face each other and sit close together, and builds the same hallway
-- the game builds for a parent link, through the public vanilla OutpostGenerator.GenerateHallway.
--
-- Hook: a prefix on the public vanilla OutpostGenerator.SetDevicesPlayerTeamInteractable(Submarine). The DLC
-- calls it only for player-owned outposts, on every load, after its lock pass; vanilla never calls it. Running
-- before it lets that method make the new hallway's items usable by the player team, as for every other item.
--
-- Prototype limits: connects at most MAX_PAIRS pairs; single player only; a removed neighbour leaves its
-- side hallway behind (listed by omc_pairs as an orphan). No decompiled DLC code is copied here.

local MAX_PAIRS = 2          -- prototype cap; raise once pairs are proven in game
-- The builder itself places modules up to 2500 px apart with a hallway between; side links stay shorter.
local MAX_HULL_DISTANCE = 600     -- px between the two modules' hull edges
local MAX_GAP_SPACING = MAX_HULL_DISTANCE + 128 -- px between the two doorway centres, along the passage
local MAX_MISALIGN_FRACTION = 0.25 -- doorway centres may be offset across the passage by this share of the
                                   -- narrower doorway (in game the Admin/Medical hatches were 17 px off of 128)
local TAG = "[OutpostMultiConnect]"
-- Module authors: add this to a module's moduleflags to keep the mod from ever side-connecting it.
local OPT_OUT_FLAG = "nomulticonnect"

local function log(text) print(TAG .. " " .. text) end

-- Iterate a C# collection (MoonSharp enumerates an IEnumerable in a generic for; pairs() fails on userdata).
local function each(collection)
    if collection == nil then error("collection is nil", 2) end
    return collection
end

-- Count by iterating, so it works whether or not the collection exposes Count to Lua.
local function count(collection)
    local n = 0
    for _ in each(collection) do n = n + 1 end
    return n
end

for _, name in ipairs({ "Barotrauma.PlacedModule", "Barotrauma.OutpostGenerator", "Barotrauma.Gap",
    "Barotrauma.Hull", "Barotrauma.WayPoint", "Barotrauma.Items.Components.Door",
    "Barotrauma.Items.Components.ConnectionPanel", "Barotrauma.OutpostGenerationParams",
    -- Generic lists Lua reads (Submarine.OutpostModules, PlacedModule.Entities/HallwayEntities, the hallway
    -- result). In game, Submarine.OutpostModules.Count read as nil before its list type was registered.
    "System.Collections.Generic.List`1[[Barotrauma.PlacedModule, Barotrauma]]",
    "System.Collections.Generic.List`1[[Barotrauma.MapEntity, Barotrauma]]" }) do
    local ok, err = pcall(LuaUserData.RegisterType, name)
    if not ok then log("could not register " .. name .. ": " .. tostring(err)) end
end
local PlacedModule = LuaUserData.CreateStatic("Barotrauma.PlacedModule", true)
local OutpostGenerator = LuaUserData.CreateStatic("Barotrauma.OutpostGenerator")
local MapEntityStatic = LuaUserData.CreateStatic("Barotrauma.MapEntity")
local GapPosition = LuaUserData.CreateEnumTable("Barotrauma.OutpostModuleInfo+GapPosition")

-- Geometry ------------------------------------------------------------------------------------------------
-- WorldRect: X = left, Y = top, Width, Height (y up). Returns left, bottom, right, top.
local function edges(entity)
    local r = entity.WorldRect
    return r.X, r.Y - r.Height, r.X + r.Width, r.Y
end

local function centre(entity)
    local l, b, r, t = edges(entity)
    return (l + r) / 2, (b + t) / 2
end

local function touches(a, b, slack)
    local al, ab, ar, at = edges(a)
    local bl, bb, br, bt = edges(b)
    return al - slack <= br and bl - slack <= ar and ab - slack <= bt and bb - slack <= at
end

local function is_hull(entity) return LuaUserData.IsTargetType(entity, "Barotrauma.Hull") end
local function is_gap(entity) return LuaUserData.IsTargetType(entity, "Barotrauma.Gap") end

-- The hull of the gap's own module that touches the gap and is nearest its centre.
local function own_hull(module, gap)
    local gx, gy = centre(gap)
    local best, best_d
    for entity in each(module.Entities) do
        if is_hull(entity) and touches(gap, entity, 3) then
            local hx, hy = centre(entity)
            local d = (hx - gx) ^ 2 + (hy - gy) ^ 2
            if best_d == nil or d < best_d then best, best_d = entity, d end
        end
    end
    return best
end

-- True when a hull other than the pair's own two lies in the corridor between the two doorways, so a hallway
-- there would cut through another module or a parent-link hallway.
local function corridor_blocked(modules, first, second, horizontal, own_a, own_b)
    local fl, fb, fr, ft = edges(first.gap)
    local sl, sb, sr, st = edges(second.gap)
    local l, b, r, t
    if horizontal then
        l, r = math.min(fr, sl), math.max(fr, sl)
        b, t = math.max(fb, sb), math.min(ft, st)
    else
        b, t = math.min(ft, sb), math.max(ft, sb)
        l, r = math.max(fl, sl), math.min(fr, sr)
    end
    l, b, r, t = l + 2, b + 2, r - 2, t - 2 -- ignore edge contact
    if l >= r or b >= t then return false end
    for module in each(modules) do
        for _, list in ipairs({ module.Entities, module.HallwayEntities }) do
            for entity in each(list) do
                if is_hull(entity) and entity.ID ~= own_a.ID and entity.ID ~= own_b.ID then
                    local hl, hb, hr, ht = edges(entity)
                    if hl < r and l < hr and hb < t and b < ht then return true end
                end
            end
        end
    end
    return false
end

-- A hull that belongs to no module, neither as a module entity nor as a parent-link hallway: a side hallway.
local function is_side_hallway_hull(modules, hull)
    for module in each(modules) do
        if module.Entities:Contains(hull) or module.HallwayEntities:Contains(hull) then return false end
    end
    return true
end

local function has_side_hallway(modules, gap)
    for linked in each(gap.linkedTo) do
        if is_hull(linked) and is_side_hallway_hull(modules, linked) then return true end
    end
    return false
end

-- Candidates ------------------------------------------------------------------------------------------------
local function is_player_outpost(sub)
    if sub == nil or sub.Info == nil then return false end
    local params = sub.Info.OutpostGenerationParams
    return params ~= nil and tostring(params.Identifier) == "playeroutpost"
end

local function used_gaps(modules)
    local used = {}
    for module in each(modules) do
        if module.ThisGap ~= nil then used[module.ThisGap.ID] = true end
        if module.PreviousGap ~= nil then used[module.PreviousGap.ID] = true end
    end
    return used
end

-- Number of the module's hulls that touch the gap (2 means a doorway inside the module, not on its edge).
local function own_hull_count(module, gap)
    local count = 0
    for entity in each(module.Entities) do
        if is_hull(entity) and touches(gap, entity, 3) then count = count + 1 end
    end
    return count
end

local function opted_out(module)
    local info = module.Info and module.Info.OutpostModuleInfo
    if info == nil then return false end
    for flag in each(info.ModuleFlags) do
        if string.lower(tostring(flag)) == OPT_OUT_FLAG then return true end
    end
    return false
end

-- Every unused doorway on a module's edge: { gap, module }. IDs are the keys: MoonSharp may wrap one C# object
-- in different userdata values, so userdata is not used as a table key or compared with ==.
local function unused_doorways(modules)
    local used, list = used_gaps(modules), {}
    for module in each(modules) do
        local skip = opted_out(module)
        for entity in each(module.Entities) do
            if not skip and is_gap(entity) and not used[entity.ID] and own_hull_count(module, entity) == 1 then
                local door = entity.ConnectedDoor
                if door == nil or door.UseBetweenOutpostModules then
                    table.insert(list, { gap = entity, module = module })
                end
            end
        end
    end
    return list
end

-- Pairs of facing doorways on different modules: { a, b, horizontal, distance, misalign }, where a is the left
-- (or bottom) doorway, so its gap sits on its module's Right (or Top) edge. A doorway is in one pair at most.
local function find_pairs(modules)
    local doorways, found = unused_doorways(modules), {}
    for i = 1, #doorways do
        for j = i + 1, #doorways do
            local a, b = doorways[i], doorways[j]
            if a.module.Index ~= b.module.Index and a.gap.IsHorizontal == b.gap.IsHorizontal then
                local ha, hb = own_hull(a.module, a.gap), own_hull(b.module, b.gap)
                if ha ~= nil and hb ~= nil then
                    local ax, ay = centre(a.gap)
                    local bx, by = centre(b.gap)
                    local horizontal = a.gap.IsHorizontal
                    local first, second, distance, misalign
                    if horizontal then
                        if ax <= bx then first, second = a, b else first, second = b, a end
                        local _, _, first_right = edges(first == a and ha or hb)
                        local second_left = edges(second == a and ha or hb)
                        distance, misalign = second_left - first_right, math.abs(ay - by)
                    else
                        if ay <= by then first, second = a, b else first, second = b, a end
                        local _, _, _, first_top = edges(first == a and ha or hb)
                        local _, second_bottom = edges(second == a and ha or hb)
                        distance, misalign = second_bottom - first_top, math.abs(ax - bx)
                    end
                    -- Both doorways must face each other: the first on the right (top) side of its own hull, the
                    -- second on the left (bottom) side of its own, and the two close along the passage. Otherwise
                    -- a far-side doorway of the second module, level with the near one, could be picked.
                    local fx, fy = centre(first.gap)
                    local fhx, fhy = centre(first == a and ha or hb)
                    local sx, sy = centre(second.gap)
                    local shx, shy = centre(second == a and ha or hb)
                    local faces, spacing
                    if horizontal then
                        faces, spacing = fx > fhx and sx < shx, sx - fx
                    else
                        faces, spacing = fy > fhy and sy < shy, sy - fy
                    end
                    local max_misalign = math.min(a.gap.Size, b.gap.Size) * MAX_MISALIGN_FRACTION
                    if faces and spacing <= MAX_GAP_SPACING and distance >= -1 and distance <= MAX_HULL_DISTANCE and misalign <= max_misalign
                        and not corridor_blocked(modules, first, second, horizontal, ha, hb) then
                        table.insert(found, { a = first, b = second, horizontal = horizontal,
                            distance = distance, misalign = misalign })
                    end
                end
            end
        end
    end
    -- Closest pairs first; then drop any pair that reuses a doorway.
    table.sort(found, function(x, y)
        if x.distance + x.misalign ~= y.distance + y.misalign then
            return x.distance + x.misalign < y.distance + y.misalign
        end
        return x.a.gap.ID < y.a.gap.ID
    end)
    local taken, result = {}, {}
    for _, pair in ipairs(found) do
        if not taken[pair.a.gap.ID] and not taken[pair.b.gap.ID] then
            taken[pair.a.gap.ID], taken[pair.b.gap.ID] = true, true
            table.insert(result, pair)
        end
    end
    return result
end

-- Connecting --------------------------------------------------------------------------------------------------
-- Undo what the lock pass did to one doorway and put it in the in-use state: unstick and unlock its door,
-- enable door, gap and waypoints, and set each structure or item linked to the door the way the lock pass sets
-- it for a doorway in use (disabled when flagged RemoveIfLinkedOutpostDoorInUse; junction boxes untouched).
-- A doorless gap's overlapping walls are disabled by GenerateHallway itself.
local function unseal(gap)
    gap:SetDisabled(false)
    local door = gap.ConnectedDoor
    if door ~= nil then
        door.Stuck = 0
        door.Item.NonInteractable = false
        door.IsEnabled = true
        door.Item:SetDisabled(false)
        local panel = door.Item:GetComponentString("ConnectionPanel")
        if panel ~= nil then panel.TemporarilyLocked = false end
        for linked in each(door.Item.linkedTo) do
            if LuaUserData.IsTargetType(linked, "Barotrauma.Structure") then
                linked:SetDisabled(linked.RemoveIfLinkedOutpostDoorInUse)
            elseif LuaUserData.IsTargetType(linked, "Barotrauma.Item")
                and linked:GetComponentString("PowerTransfer") == nil then
                linked:SetDisabled(linked.RemoveIfLinkedOutpostDoorInUse)
            end
        end
    end
    for entity in each(MapEntityStatic.MapEntityList) do
        if LuaUserData.IsTargetType(entity, "Barotrauma.WayPoint") then
            local wp_gap, wp_door = entity.ConnectedGap, entity.ConnectedDoor
            if (wp_gap ~= nil and wp_gap.ID == gap.ID)
                or (door ~= nil and wp_door ~= nil and wp_door.Item.ID == door.Item.ID) then
                entity:SetDisabled(false)
            end
        end
    end
end

local function location_type()
    local level = Level.Loaded
    if level ~= nil and level.StartLocation ~= nil then return level.StartLocation.Type end
    local session = Game.GameSession
    if session ~= nil and session.Map ~= nil and session.Map.CurrentLocation ~= nil then
        return session.Map.CurrentLocation.Type
    end
    return nil
end

-- A stand-in module record that carries a real module's info and entities. The vanilla constructor marks the
-- parent's UsedGapPositions, so the stand-in parent is a throwaway too: no real module is changed.
local function stand_in(real, parent, gap_position)
    local copy = PlacedModule.__new(-1, real.Info, parent, gap_position)
    for entity in each(real.Entities) do copy.Entities:Add(entity) end
    return copy
end

-- Re-link one gap to the hulls beside it (Gap.Move runs FindHulls for that gap only). Gap.UpdateHulls would
-- re-link every gap, including the sealed ones the lock pass unlinked on purpose.
local function relink(gap)
    gap:Move(Vector2.__new(0, 0))
end

local function remove_all(entities)
    for entity in each(entities) do
        if not entity.Removed then pcall(function() entity:Remove() end) end
    end
end

local function connect(sub, pair)
    unseal(pair.a.gap)
    unseal(pair.b.gap)
    relink(pair.a.gap)
    relink(pair.b.gap)
    if has_side_hallway(sub.OutpostModules, pair.a.gap) then
        return "reopened (hallway already there)"
    end
    local parent = stand_in(pair.b.module, nil, GapPosition.None)
    local child = stand_in(pair.a.module, parent, pair.horizontal and GapPosition.Right or GapPosition.Top)
    child.ThisGap = pair.a.gap
    child.PreviousGap = pair.b.gap
    local entities = OutpostGenerator.GenerateHallway(sub, location_type(), child, sub.Info.OutpostGenerationParams)
    local built = false
    for entity in each(entities) do
        if is_hull(entity) then built = true end
    end
    if not built then
        -- No hallway piece fits this pair (GenerateHallway picks from the available hallway modules, modded
        -- ones included). It wires the junction boxes before picking the piece and keeps those wires in the
        -- stand-in's HallwayEntities, so remove them and anything returned, then report failure so the
        -- doorways are sealed again.
        remove_all(entities)
        remove_all(child.HallwayEntities)
        error("no hallway was built (no suitable hallway module?)", 0)
    end
    return "hallway built (" .. tostring(count(entities)) .. " entities)"
end

local function describe(pair)
    return string.format("%s gap %d (module %d %s) <-> gap %d (module %d %s): distance %.0f px, misalign %.0f px",
        pair.horizontal and "left-right" or "up-down",
        pair.a.gap.ID, pair.a.module.Index, tostring(pair.a.module.Info.Name),
        pair.b.gap.ID, pair.b.module.Index, tostring(pair.b.module.Info.Name),
        pair.distance, pair.misalign)
end

local function run(sub)
    -- Multiplayer is not designed yet: each client would build its own hallway with its own entity IDs.
    if Game.IsMultiplayer then return end
    if not is_player_outpost(sub) or count(sub.OutpostModules) < 2 then return end
    local pairs_found = find_pairs(sub.OutpostModules)
    log(#pairs_found .. " candidate pair(s) in " .. tostring(sub.Info.DisplayName))
    local connected, failed = {}, false
    for index, pair in ipairs(pairs_found) do
        if index > MAX_PAIRS then
            log("  skipped (prototype limit " .. MAX_PAIRS .. "): " .. describe(pair))
        else
            local ok, result = pcall(connect, sub, pair)
            local label = pcall(describe, pair) and describe(pair) or "pair"
            log("  " .. label .. ": " .. (ok and result or ("FAILED, left sealed: " .. tostring(result))))
            if ok then table.insert(connected, pair) else failed = true end
        end
    end
    if failed then
        -- A failed pair may have been unsealed already. Run the game's own lock pass again to seal every doorway
        -- not in a parent link, then reopen the pairs that did connect (their hallways are already there).
        local ok, err = pcall(OutpostGenerator.LockUnusedDoors, sub.OutpostModules, true)
        if not ok then log("re-seal FAILED: " .. tostring(err)) end
        for _, pair in ipairs(connected) do
            local reopened, reopen_err = pcall(connect, sub, pair)
            if not reopened then log("  reopen FAILED: " .. tostring(reopen_err)) end
        end
    end
end

local ok_patch, patch_err = pcall(Hook.Patch, "OutpostMultiConnect.playerOutpostLoaded",
    "Barotrauma.OutpostGenerator", "SetDevicesPlayerTeamInteractable",
    function(_, ptable)
        local ok, err = pcall(run, ptable["outpost"])
        if not ok then log("error: " .. tostring(err)) end
    end, Hook.HookMethodType.Before)
log(ok_patch and "loaded (prototype)" or ("patch FAILED: " .. tostring(patch_err)))

-- Debug aid only: list candidate pairs and side hallways in the loaded player outpost.
Game.AddCommand("omc_pairs", "Outpost Module Multi-Connections: list candidate module doorway pairs in the player outpost.",
    function()
        for sub in each(Submarine.Loaded) do
            if is_player_outpost(sub) then
                local pairs_found = find_pairs(sub.OutpostModules)
                log(tostring(sub.Info.DisplayName) .. ": " .. #pairs_found .. " candidate pair(s)")
                for _, pair in ipairs(pairs_found) do
                    log("  " .. describe(pair) .. (has_side_hallway(sub.OutpostModules, pair.a.gap)
                        and " [hallway present]" or ""))
                end
                for entity in each(MapEntityStatic.MapEntityList) do
                    if is_hull(entity) and entity.Submarine ~= nil and entity.Submarine.ID == sub.ID and is_side_hallway_hull(sub.OutpostModules, entity) then
                        log("  side hallway hull " .. entity.ID)
                    end
                end
            end
        end
    end)
