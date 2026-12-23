-- Outpost Module Multi-Connections.
--
-- In a Home & Harbor player outpost, every module links only to its parent; the lock pass
-- (OutpostGenerator.LockUnusedDoors) seals every other doorway. This mod finds pairs of sealed doorways on
-- different modules that face each other, line up within MAX_MISALIGN px and sit more than MIN_HULL_DISTANCE px
-- apart, and builds the same hallway the game builds for a parent link, through the public vanilla
-- OutpostGenerator.GenerateHallway.
--
-- Two hooks on public vanilla methods:
-- 1. Before the Barotrauma.SubmarineBody constructor (Barotrauma.SubmarineBody(Submarine, bool)). Inside the
--    Submarine constructor, this runs after PlacedModule.InitializeLoadedModules, missing parent hallways, finished
--    module additions (ProcessAdditions), queued module removals, and centring, right before the physics body is
--    created. Until then SubBody is nil and the outpost's Position is zero, so world and local coordinates agree.
--    GenerateHallway mixes the two (it centres the piece on the gaps' local Position minus the hull's WorldPosition),
--    so it places a hallway correctly only there, as the DLC's own parent-link hallways are. Hallways must also exist
--    before SubmarineBody is built (it takes collision from hulls and walls). This hook first removes every side
--    hallway that no longer joins a pair that passes the rules, or no longer fits it (a module moved or was removed),
--    then builds the new hallways, so a newly finished module connects on its first load and a moved pair gets its
--    hallway rebuilt where the pair is now. It closes a seam of up to MAX_HULL_GAP px between a valid side hallway's
--    hull and the module hulls at its ends (fit_hallway).
-- 2. Before OutpostGenerator.SetDevicesPlayerTeamInteractable(Submarine). The DLC calls it on every load of a
--    player-owned outpost once the outpost is in place (after its lock pass, which it runs only when the outpost
--    changed) and when an outpost becomes player-owned. This hook keeps a second stale check (in case anything
--    removed a module after hook 1), runs the map-load setup on the new hallways, closes and locks doorways left
--    without a partner, reopens every side hallway, relinks oxygen, aligns ladders and logs near misses. Running
--    before that method lets it make the new hallway's items usable by the player team, as for every other item.
-- State passes from hook 1 to hook 2 by entity ID only.
--
-- Every attempt snapshots both doorways first. If it fails, it removes what it added and restores the snapshot, so
-- a failed pair stays exactly as it was.
--
-- Multiplayer (trial): every machine builds the outpost itself from the same saved XML, so the server and every
-- client run both hooks, doing the same steps in the same order on the same data (no step depends on CLIENT, SERVER
-- or the local player, and entity lists are walked in ID order), so the new entities get the same IDs and the game's
-- synced random numbers stay in step. filelist.xml lists one synced content file, so the game makes every player
-- have the same mod version. After hook 2 each machine logs a signature of the side hallways, and each client sends
-- its own to the server, which logs whether they match (diagnostics only).
--
-- Limits: builds at most MAX_PAIRS new hallways per load. No decompiled DLC code is copied here.

-- luacheck: read globals CLIENT SERVER Networking

local MAX_PAIRS = 10              -- cap on new hallways per load (enough for a module with several neighbours)
-- The builder itself places modules up to 2500 px apart with a hallway between; side links stay shorter.
local MAX_HULL_DISTANCE = 600     -- px between the two modules' hull edges
-- Vanilla MinTwoDoorHallwayLength: at or below it GenerateHallway stretches the modules' own hulls (or builds
-- nothing at all) instead of placing a hallway.
local MIN_HULL_DISTANCE = 32
local MAX_GAP_SPACING = MAX_HULL_DISTANCE + 128 -- px between the two doorway centres, along the passage
local MAX_MISALIGN = 4            -- px between the doorway centres, across the passage
local NEAR_MISALIGN = 64          -- px; a facing pair offset up to this much is reported as a near miss
local TAG = "[OutpostMultiConnect]"
-- Module authors: add this to a module's moduleflags to keep the mod from ever side-connecting it.
local OPT_OUT_FLAG = "nomulticonnect"
-- Registered only while the mod reads them (with_real_lists), because other mods rely on the table conversion.
local LIST_TYPES = {
    "System.Collections.Generic.List`1[[Barotrauma.PlacedModule, Barotrauma]]",
    "System.Collections.Generic.List`1[[Barotrauma.MapEntity, Barotrauma]]",
}

-- Vanilla's lock pass never toggles a PowerTransfer item (GetComponent<PowerTransfer> also matches its
-- subclasses); LuaCs's GetComponentString matches one class name, so list them all.
local POWER_TRANSFER_TYPES = { "PowerTransfer", "PowerDistributor", "RelayComponent" }

-- Game statics, set after the functions are exposed to the tests (end of file).
local PlacedModule, OutpostGenerator, MapEntityStatic, DoorStatic, DockingPortStatic, GapPosition, RectangleStatic

local function log(text) print(TAG .. " " .. text) end

-- Iterate a collection: a C# enumerable (MoonSharp enumerates it in a generic for; pairs() fails on userdata) or
-- a Lua table, which is what MoonSharp hands over for a C# list whose type is not registered.
local function each(collection)
    if collection == nil then error("collection is nil", 2) end
    if type(collection) ~= "table" then return collection end
    local keys = {}
    for key in pairs(collection) do
        if type(key) == "number" then keys[#keys + 1] = key end
    end
    table.sort(keys)
    local i = 0
    return function()
        i = i + 1
        if keys[i] ~= nil then return collection[keys[i]] end
    end
end

-- Sort a list of entities by ID, in place, and return it: MapEntityList order can differ from machine to machine.
local function sort_by_id(list)
    table.sort(list, function(x, y) return x.ID < y.ID end)
    return list
end

-- Count by iterating, so it works whether or not the collection exposes Count to Lua.
local function count(collection)
    local n = 0
    for _ in each(collection) do n = n + 1 end
    return n
end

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

-- Vanilla Submarine.RectContains: edges excluded unless inclusive.
local function contains(entity, x, y, inclusive)
    local l, b, r, t = edges(entity)
    if inclusive then return x >= l and x <= r and y >= b and y <= t end
    return x > l and x < r and y > b and y < t
end

local function overlaps(l, b, r, t, ol, ob, o_r, ot)
    return ol < r and l < o_r and ob < t and b < ot
end

local function is_type(entity, name) return LuaUserData.IsTargetType(entity, name) end
local function is_hull(entity) return is_type(entity, "Barotrauma.Hull") end
local function is_gap(entity) return is_type(entity, "Barotrauma.Gap") end
local function is_item(entity) return is_type(entity, "Barotrauma.Item") end
local function is_structure(entity) return is_type(entity, "Barotrauma.Structure") end
local function is_waypoint(entity) return is_type(entity, "Barotrauma.WayPoint") end

local function is_on_sub(entity, sub)
    return entity.Submarine ~= nil and entity.Submarine.ID == sub.ID
end

-- The hull of the gap's own module that touches the gap and is nearest its centre, and how many of the module's
-- hulls touch the gap (2 means a doorway inside the module, not on its edge).
local function own_hull(module, gap)
    local gx, gy = centre(gap)
    local best, best_d, n = nil, nil, 0
    for entity in each(module.Entities) do
        if is_hull(entity) and touches(gap, entity, 3) then
            n = n + 1
            local hx, hy = centre(entity)
            local d = (hx - gx) ^ 2 + (hy - gy) ^ 2
            if best_d == nil or d < best_d then best, best_d = entity, d end
        end
    end
    return best, n
end

-- Structures that plug a doorless gap: what vanilla SetOverlappingWallsDisabled toggles.
local function overlapping_walls(module, gap)
    local gx, gy = centre(gap)
    local walls = {}
    for entity in each(module.Entities) do
        if is_structure(entity) and entity.HasBody and not entity.IsPlatform and entity.RemoveIfLinkedOutpostDoorInUse
            and contains(entity, gx, gy, false) then
            table.insert(walls, entity)
        end
    end
    return walls
end

-- Outpost view --------------------------------------------------------------------------------------------
-- What find_pairs reads from the outpost: its modules, the IDs that some module owns (its entities and its
-- parent-link hallway), the hulls and gaps on the outpost that no module owns (side hallways), and the docking
-- port items.
local function outpost_view(sub)
    local view = { modules = sub.OutpostModules, owned = {}, side_hulls = {}, side_ids = {}, side_gaps = {},
        docks = {} }
    for module in each(view.modules) do
        for entity in each(module.Entities) do view.owned[entity.ID] = true end
        for entity in each(module.HallwayEntities) do view.owned[entity.ID] = true end
    end
    for entity in each(MapEntityStatic.MapEntityList) do
        if not view.owned[entity.ID] and not entity.Removed and is_on_sub(entity, sub) then
            if is_hull(entity) then
                table.insert(view.side_hulls, entity)
                view.side_ids[entity.ID] = true
            elseif is_gap(entity) then
                table.insert(view.side_gaps, entity)
            end
        end
    end
    sort_by_id(view.side_hulls)
    sort_by_id(view.side_gaps)
    for port in each(DockingPortStatic.List) do
        if port.Item ~= nil then table.insert(view.docks, port.Item) end
    end
    return view
end

-- Vanilla LockUnusedDoors leaves a door alone when its item position lies inside a docking port item.
local function is_at_docking_port(view, door)
    local x, y = centre(door.Item)
    for _, port in ipairs(view.docks) do
        if contains(port, x, y, false) then return true end
    end
    return false
end

-- IDs of the side-hallway hulls on either side of a gap: those it links to, and those Gap.FindHulls would link it
-- to (it probes 1 px past each end), since the lock pass strips a sealed gap's links to other modules' hulls.
local function side_hulls_at(view, gap)
    local l, b, r, t = edges(gap)
    local probes
    if gap.IsHorizontal then
        probes = { { l - 1, (b + t) / 2 }, { r + 1, (b + t) / 2 } }
    else
        probes = { { (l + r) / 2, t + 1 }, { (l + r) / 2, b - 1 } }
    end
    local found = {}
    for linked in each(gap.linkedTo) do
        if view.side_ids[linked.ID] then found[linked.ID] = true end
    end
    for _, hull in ipairs(view.side_hulls) do
        for _, probe in ipairs(probes) do
            if contains(hull, probe[1], probe[2], true) then found[hull.ID] = true end
        end
    end
    return found
end

-- The given side-hallway hull IDs plus every side-hallway hull joined to them through enabled gaps: one hallway.
local function hallway_of(view, ids)
    local result = {}
    for id in pairs(ids) do result[id] = true end
    local changed = true
    while changed do
        changed = false
        for _, gap in ipairs(view.side_gaps) do
            if not gap.IsDisabled then
                local linked = {}
                for entity in each(gap.linkedTo) do
                    if view.side_ids[entity.ID] then table.insert(linked, entity.ID) end
                end
                if #linked == 2 and result[linked[1]] ~= result[linked[2]] then
                    result[linked[1]], result[linked[2]] = true, true
                    changed = true
                end
            end
        end
    end
    return result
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

local function is_opted_out(module)
    local info = module.Info and module.Info.OutpostModuleInfo
    if info == nil then return false end
    for flag in each(info.ModuleFlags) do
        if string.lower(tostring(flag)) == OPT_OUT_FLAG then return true end
    end
    return false
end

-- Every unused doorway on a module's edge: { gap, module, hull }. IDs are the keys: MoonSharp may wrap one C#
-- object in different userdata values, so userdata is not used as a table key or compared with ==.
local function unused_doorways(view)
    local used, list = used_gaps(view.modules), {}
    for module in each(view.modules) do
        if not is_opted_out(module) then
            for entity in each(module.Entities) do
                if is_gap(entity) and not used[entity.ID] then
                    local hull, n = own_hull(module, entity)
                    local door = entity.ConnectedDoor
                    if n == 1 and (door == nil
                        or (door.UseBetweenOutpostModules and not is_at_docking_port(view, door))) then
                        table.insert(list, { gap = entity, module = module, hull = hull })
                    end
                end
            end
        end
    end
    return list
end

-- Two doorways of the same orientation on different modules that face each other: { a, b, horizontal, distance,
-- offset, misalign, spacing }, where a is the left (or bottom) doorway, so its gap sits on its hull's right (top)
-- side, and b's gap on its hull's left (bottom) side. offset is b's centre minus a's, across the passage.
local function measure(x, y)
    if x.module.Index == y.module.Index or x.gap.IsHorizontal ~= y.gap.IsHorizontal then return nil end
    local horizontal = x.gap.IsHorizontal
    local xx, xy = centre(x.gap)
    local yx, yy = centre(y.gap)
    local a, b = x, y
    if (horizontal and xx > yx) or (not horizontal and xy > yy) then a, b = y, x end
    local _, _, a_right, a_top = edges(a.hull)
    local b_left, b_bottom = edges(b.hull)
    local ax, ay = centre(a.gap)
    local bx, by = centre(b.gap)
    local ahx, ahy = centre(a.hull)
    local bhx, bhy = centre(b.hull)
    local pair = { a = a, b = b, horizontal = horizontal }
    local faces
    if horizontal then
        pair.distance, pair.offset, pair.spacing = b_left - a_right, by - ay, bx - ax
        faces = ax > ahx and bx < bhx
    else
        pair.distance, pair.offset, pair.spacing = b_bottom - a_top, bx - ax, by - ay
        faces = ay > ahy and by < bhy
    end
    if not faces then return nil end
    pair.misalign = math.abs(pair.offset)
    return pair
end

-- The open space between the two doorways (shrunk by 2 px to ignore edge contact): left, bottom, right, top, or
-- nil when the doorways overlap along the passage.
local function corridor(pair)
    local al, ab, ar, at = edges(pair.a.gap)
    local bl, bb, br, bt = edges(pair.b.gap)
    local l, b, r, t
    if pair.horizontal then
        l, r = math.min(ar, bl), math.max(ar, bl)
        b, t = math.max(ab, bb), math.min(at, bt)
    else
        b, t = math.min(at, bb), math.max(at, bb)
        l, r = math.max(al, bl), math.min(ar, br)
    end
    l, b, r, t = l + 2, b + 2, r - 2, t - 2
    if l >= r or b >= t then return nil end
    return { l, b, r, t }
end

-- True when a hull lies in the corridor: any module's own or parent-link hull other than the pair's own two, or a
-- side-hallway hull outside the pair's own hallway.
local function is_corridor_blocked(view, pair, rect, own_hallway)
    if rect == nil then return false end
    local l, b, r, t = rect[1], rect[2], rect[3], rect[4]
    local function hits(hull)
        local hl, hb, hr, ht = edges(hull)
        return overlaps(l, b, r, t, hl, hb, hr, ht)
    end
    for module in each(view.modules) do
        for _, list in ipairs({ module.Entities, module.HallwayEntities }) do
            for entity in each(list) do
                if is_hull(entity) and entity.ID ~= pair.a.hull.ID and entity.ID ~= pair.b.hull.ID and hits(entity) then
                    return true
                end
            end
        end
    end
    for _, hull in ipairs(view.side_hulls) do
        if not own_hallway[hull.ID] and hits(hull) then return true end
    end
    return false
end

local function module_name(module) return tostring(module.Info.Name) end

local function offset_reason(pair)
    local direction
    if pair.horizontal then
        direction = pair.offset > 0 and "down" or "up"
    else
        direction = pair.offset > 0 and "left" or "right"
    end
    return string.format("offset %.0f px: move %s %.0f px %s", pair.misalign, module_name(pair.b.module),
        pair.misalign, direction)
end

-- How far to move module b away from a so the hulls end up more than MIN_HULL_DISTANCE apart.
local function too_close_reason(pair)
    local needed = MIN_HULL_DISTANCE + 1 - pair.distance
    return string.format("too close (%.0f px, needs > %.0f): move %s %.0f px %s", pair.distance, MIN_HULL_DISTANCE,
        module_name(pair.b.module), needed, pair.horizontal and "right" or "up")
end

-- Classify a pair's existing side hallway: pair.hallway is the set of hull IDs when both doorways open onto one
-- hallway; pair.orphan_gap is the ID of the doorway that opens onto a side hallway when only one end does.
-- Returns the hull IDs the corridor check must ignore (whatever side hallway touches either end).
local function classify_hallway(view, pair)
    local at_a, at_b = side_hulls_at(view, pair.a.gap), side_hulls_at(view, pair.b.gap)
    local hall_a = hallway_of(view, at_a)
    for id in pairs(at_b) do
        if hall_a[id] then
            pair.hallway = hallway_of(view, hall_a)
            return pair.hallway
        end
    end
    if next(at_a) ~= nil then
        pair.orphan_gap = pair.a.gap.ID
    elseif next(at_b) ~= nil then
        pair.orphan_gap = pair.b.gap.ID
    end
    local both = {}
    for id in pairs(at_a) do both[id] = true end
    for id in pairs(at_b) do both[id] = true end
    return hallway_of(view, both)
end

-- Priority when two pairs share a doorway: an existing hallway first, then an orphan, then the closest pair.
local function rank(pair)
    if pair.hallway ~= nil then return 0 end
    if pair.orphan_gap ~= nil then return 1 end
    return 2
end

-- Accepted pairs (each doorway in one pair at most) and near misses (facing pairs close enough to report, each
-- with pair.reason). An accepted pair may carry pair.hallway or pair.orphan_gap (classify_hallway).
local function find_pairs(view)
    local doorways, candidates, near = unused_doorways(view), {}, {}
    for i = 1, #doorways do
        for j = i + 1, #doorways do
            local pair = measure(doorways[i], doorways[j])
            if pair ~= nil and pair.distance <= MAX_HULL_DISTANCE and pair.misalign <= NEAR_MISALIGN then
                local own_hallway = classify_hallway(view, pair)
                pair.corridor = corridor(pair)
                local reasons = {}
                if pair.misalign > MAX_MISALIGN then table.insert(reasons, offset_reason(pair)) end
                if pair.distance <= MIN_HULL_DISTANCE then table.insert(reasons, too_close_reason(pair)) end
                if is_corridor_blocked(view, pair, pair.corridor, own_hallway) then
                    table.insert(reasons, "corridor blocked")
                end
                if #reasons > 0 then
                    pair.reason = table.concat(reasons, "; ")
                    table.insert(near, pair)
                elseif pair.spacing <= MAX_GAP_SPACING then
                    table.insert(candidates, pair)
                end
            end
        end
    end
    table.sort(candidates, function(x, y)
        if rank(x) ~= rank(y) then return rank(x) < rank(y) end
        if x.distance + x.misalign ~= y.distance + y.misalign then
            return x.distance + x.misalign < y.distance + y.misalign
        end
        if x.a.gap.ID ~= y.a.gap.ID then return x.a.gap.ID < y.a.gap.ID end
        return x.b.gap.ID < y.b.gap.ID
    end)
    -- Drop a pair that reuses a doorway; a pair whose corridor crosses one accepted before it is a near miss.
    local taken, accepted = {}, {}
    for _, pair in ipairs(candidates) do
        if not taken[pair.a.gap.ID] and not taken[pair.b.gap.ID] then
            local crossed = false
            for _, other in ipairs(accepted) do
                local o, c = other.corridor, pair.corridor
                if o ~= nil and c ~= nil and overlaps(c[1], c[2], c[3], c[4], o[1], o[2], o[3], o[4]) then
                    crossed = true
                end
            end
            if crossed then
                pair.reason = "corridor blocked"
                table.insert(near, pair)
            else
                taken[pair.a.gap.ID], taken[pair.b.gap.ID] = true, true
                table.insert(accepted, pair)
            end
        end
    end
    -- A near miss on a doorway that is already in an accepted pair would give stale advice: drop it.
    local listed = {}
    for _, pair in ipairs(near) do
        if not taken[pair.a.gap.ID] and not taken[pair.b.gap.ID] then table.insert(listed, pair) end
    end
    return accepted, listed
end

-- without_offset: for a near-miss line, whose reason states any offset itself.
local function describe(pair, without_offset)
    local text = string.format("%s %s (module %s, gap %s) <-> %s (module %s, gap %s): distance %.0f px",
        pair.horizontal and "left-right" or "up-down",
        module_name(pair.a.module), tostring(pair.a.module.Index), tostring(pair.a.gap.ID),
        module_name(pair.b.module), tostring(pair.b.module.Index), tostring(pair.b.gap.ID),
        pair.distance)
    if without_offset then return text end
    return text .. string.format(", offset %.0f px", pair.misalign)
end

-- Doorway state ---------------------------------------------------------------------------------------------
local function all_waypoints()
    local list = {}
    for entity in each(MapEntityStatic.MapEntityList) do
        if is_waypoint(entity) then table.insert(list, entity) end
    end
    return sort_by_id(list)
end

-- A waypoint in the doorway itself (vanilla matches ConnectedGap, or ConnectedDoor for a door).
local function is_doorway_waypoint(waypoint, gap, door)
    local wp_gap, wp_door = waypoint.ConnectedGap, waypoint.ConnectedDoor
    return (wp_gap ~= nil and wp_gap.ID == gap.ID)
        or (door ~= nil and wp_door ~= nil and wp_door.Item.ID == door.Item.ID)
end

local function is_ladder_waypoint(waypoint, ladder_item_id)
    return waypoint.Ladders ~= nil and waypoint.Ladders.Item.ID == ladder_item_id
end

local function wires_of(item)
    local wires = {}
    if item.Connections == nil then return wires end
    for connection in each(item.Connections) do
        for wire in each(connection.Wires) do
            if wire ~= nil then table.insert(wires, wire.Item) end
        end
    end
    return wires
end

local function linked_door_count(ladder)
    local n = 0
    for door in each(DoorStatic.DoorList) do
        for linked in each(door.Item.linkedTo) do
            if linked.ID == ladder.ID then n = n + 1 end
        end
    end
    return n
end

-- What vanilla's lock pass does to a door-linked entity when the door is in use (LockUnusedDoors, in-use branch,
-- through ShouldDisableLinkedEntity with doorInUse = true): true disables it, false enables it (undoing the
-- unused-door branch), nil leaves it alone (junction boxes and other power transfer items, other types).
-- A ladder linked to several doors stays enabled: vanilla keeps it while any of its doors is in use, and this
-- door is.
local function in_use_disabled(entity)
    if is_item(entity) then
        if entity.IsLadder then
            if linked_door_count(entity) > 1 then return false end
            return entity.RemoveIfLinkedOutpostDoorInUse == true
        end
        for _, name in ipairs(POWER_TRANSFER_TYPES) do
            if entity:GetComponentString(name) ~= nil then return nil end
        end
        return entity.RemoveIfLinkedOutpostDoorInUse == true
    elseif is_structure(entity) then
        return entity.RemoveIfLinkedOutpostDoorInUse == true
    end
    return nil
end

-- Set a door-linked entity's state the way vanilla's SetLinkedEntityDisabled does: an item's wires follow it, and
-- a ladder's waypoints follow the ladder (before disabling them, their other neighbours are joined, so paths
-- through the ladder stay connected).
local function set_linked_disabled(entity, disabled, waypoints)
    if is_item(entity) then
        for _, wire in ipairs(wires_of(entity)) do wire:SetDisabled(disabled) end
        if entity.IsLadder then
            local ladder_points = {}
            for _, waypoint in ipairs(waypoints) do
                if is_ladder_waypoint(waypoint, entity.ID) then table.insert(ladder_points, waypoint) end
            end
            if disabled then
                for _, waypoint in ipairs(ladder_points) do
                    local others = {}
                    for linked in each(waypoint.linkedTo) do
                        if is_waypoint(linked) and not is_ladder_waypoint(linked, entity.ID) then
                            table.insert(others, linked)
                        end
                    end
                    for i = 1, #others do
                        for j = i + 1, #others do others[i]:ConnectTo(others[j]) end
                    end
                end
            end
            for _, waypoint in ipairs(ladder_points) do waypoint:SetDisabled(disabled) end
        end
    end
    entity:SetDisabled(disabled)
end

-- Put a doorway in the state vanilla's lock pass gives a doorway in use. A door: unstuck, interactable, panel
-- unlocked, enabled with its wires, and each door-linked entity set as in_use_disabled says. A doorless gap: the
-- walls that plug it disabled. Either way the gap and its doorway waypoints are enabled.
local function set_in_use(doorway)
    local gap = doorway.gap
    local door = gap.ConnectedDoor
    local waypoints = all_waypoints()
    if door == nil then
        for _, wall in ipairs(overlapping_walls(doorway.module, gap)) do wall:SetDisabled(true) end
    else
        -- Undo the lock pass's Stuck only where the lock pass set it (it also makes the door non-interactable).
        -- A door the player welded keeps its weld across reloads.
        if door.Item.NonInteractable then door.Stuck = 0 end
        door.Item.NonInteractable = false
        local panel = door.Item:GetComponentString("ConnectionPanel")
        if panel ~= nil then panel.TemporarilyLocked = false end
        for _, wire in ipairs(wires_of(door.Item)) do wire:SetDisabled(false) end
        door.Item:SetDisabled(false)
        for linked in each(door.Item.linkedTo) do
            local disabled = in_use_disabled(linked)
            if disabled ~= nil then set_linked_disabled(linked, disabled, waypoints) end
        end
    end
    gap:SetDisabled(false)
    for _, waypoint in ipairs(waypoints) do
        if is_doorway_waypoint(waypoint, gap, door) then waypoint:SetDisabled(false) end
    end
end

-- Snapshot and restore --------------------------------------------------------------------------------------
local function list_of(collection)
    local list = {}
    for entity in each(collection) do table.insert(list, entity) end
    return list
end

-- Everything an attempt on the pair can change, by ID: both gaps (disabled, linked hulls), both doors (stuck,
-- non-interactable, panel lock), the disabled state of the door items, door-linked entities, the wires and
-- contained items of those items, the walls that plug each gap and the doorway and ladder waypoints, the links of
-- those waypoints and of their neighbours, and the IDs of every entity on the outpost.
local function snapshot(sub, pair)
    -- flags are restored before cascaded (Item.SetDisabled also sets its wires and contained items).
    local snap = { gaps = {}, doors = {}, flags = {}, cascaded = {}, links = {}, ids = {} }
    local flagged, linked_seen = {}, {}
    local function keep_flag(entity, list)
        if flagged[entity.ID] then return end
        flagged[entity.ID] = true
        table.insert(list or snap.flags, { entity = entity, disabled = entity.IsDisabled })
    end
    local function keep_item(item)
        keep_flag(item)
        for _, wire in ipairs(wires_of(item)) do keep_flag(wire, snap.cascaded) end
        if item.ContainedItems ~= nil then
            for contained in each(item.ContainedItems) do keep_flag(contained, snap.cascaded) end
        end
    end
    local function keep_links(entity)
        if linked_seen[entity.ID] then return end
        linked_seen[entity.ID] = true
        table.insert(snap.links, { entity = entity, linked = list_of(entity.linkedTo) })
    end
    local waypoints = all_waypoints()
    for _, doorway in ipairs({ pair.a, pair.b }) do
        local gap = doorway.gap
        local door = gap.ConnectedDoor
        table.insert(snap.gaps, { gap = gap, disabled = gap.IsDisabled, linked = list_of(gap.linkedTo) })
        for _, wall in ipairs(overlapping_walls(doorway.module, gap)) do keep_flag(wall) end
        local ladders = {}
        if door ~= nil then
            local panel = door.Item:GetComponentString("ConnectionPanel")
            table.insert(snap.doors, { door = door, stuck = door.Stuck, non_interactable = door.Item.NonInteractable,
                panel = panel, locked = panel ~= nil and panel.TemporarilyLocked })
            keep_item(door.Item)
            for linked in each(door.Item.linkedTo) do
                if is_item(linked) then
                    keep_item(linked)
                    if linked.IsLadder then ladders[linked.ID] = true end
                elseif not is_gap(linked) then
                    keep_flag(linked)
                end
            end
        end
        for _, waypoint in ipairs(waypoints) do
            if is_doorway_waypoint(waypoint, gap, door)
                or (waypoint.Ladders ~= nil and ladders[waypoint.Ladders.Item.ID]) then
                keep_flag(waypoint)
                keep_links(waypoint)
                for linked in each(waypoint.linkedTo) do
                    if is_waypoint(linked) then keep_links(linked) end
                end
            end
        end
    end
    for entity in each(MapEntityStatic.MapEntityList) do
        if is_on_sub(entity, sub) then snap.ids[entity.ID] = true end
    end
    return snap
end

-- Put an entity's links back as snapshotted. Waypoint links change through ConnectTo / RemoveConnectionTo, which
-- update both ends.
local function restore_links(entry)
    local entity = entry.entity
    if entity.Removed then return end
    local want, have, extra = {}, {}, {}
    for _, linked in ipairs(entry.linked) do want[linked.ID] = true end
    for linked in each(entity.linkedTo) do
        have[linked.ID] = true
        if not want[linked.ID] then table.insert(extra, linked) end
    end
    for _, linked in ipairs(extra) do
        if is_waypoint(linked) then entity:RemoveConnectionTo(linked) else entity.linkedTo:Remove(linked) end
    end
    for _, linked in ipairs(entry.linked) do
        if not have[linked.ID] and not linked.Removed then
            if is_waypoint(linked) then entity:ConnectTo(linked) else entity.linkedTo:Add(linked) end
        end
    end
end

-- Undo a failed attempt: remove every entity on the outpost that was not there before, then put the snapshot
-- back. Returns the list of errors (empty when the restore is complete); every step runs even after an error.
local function restore(sub, snap)
    local errors = {}
    local function try(what, fn)
        local ok, err = pcall(fn)
        if not ok then table.insert(errors, what .. ": " .. tostring(err)) end
    end
    -- Detach both gaps from the hulls they link to now (Gap.SetDisabled updates Hull.ConnectedGaps).
    for _, entry in ipairs(snap.gaps) do
        try("detach gap " .. tostring(entry.gap.ID), function() entry.gap:SetDisabled(true) end)
    end
    local added = {}
    for entity in each(MapEntityStatic.MapEntityList) do
        if is_on_sub(entity, sub) and not snap.ids[entity.ID] and not entity.Removed then
            table.insert(added, entity)
        end
    end
    for _, entity in ipairs(sort_by_id(added)) do
        if not entity.Removed then
            local ok, err = pcall(function() entity:Remove() end)
            if not ok then
                log("  could not remove entity " .. tostring(entity.ID) .. ": " .. tostring(err))
                table.insert(errors, "remove entity " .. tostring(entity.ID) .. ": " .. tostring(err))
            end
        end
    end
    -- Items before their wires and contained items, and everything before the gaps (a door cascades to its gap).
    for _, list in ipairs({ snap.flags, snap.cascaded }) do
        for _, entry in ipairs(list) do
            try("disabled state of " .. tostring(entry.entity.ID), function()
                entry.entity:SetDisabled(entry.disabled)
            end)
        end
    end
    for _, entry in ipairs(snap.doors) do
        try("door " .. tostring(entry.door.Item.ID), function()
            entry.door.Stuck = entry.stuck
            entry.door.Item.NonInteractable = entry.non_interactable
            if entry.panel ~= nil then entry.panel.TemporarilyLocked = entry.locked end
        end)
    end
    for _, entry in ipairs(snap.links) do
        try("links of " .. tostring(entry.entity.ID), function() restore_links(entry) end)
    end
    for _, entry in ipairs(snap.gaps) do
        try("gap " .. tostring(entry.gap.ID), function()
            entry.gap:SetDisabled(true) -- detach again: a door's restore may have re-enabled it
            entry.gap.linkedTo:Clear()
            for _, hull in ipairs(entry.linked) do entry.gap.linkedTo:Add(hull) end
            entry.gap:SetDisabled(entry.disabled)
        end)
    end
    return errors
end

-- Connecting --------------------------------------------------------------------------------------------------
local function location_type()
    local ok, location = pcall(function()
        local session = Game.GameSession
        if session ~= nil and session.Map ~= nil and session.Map.CurrentLocation ~= nil then
            return session.Map.CurrentLocation
        end
        local level = Level.Loaded
        if level ~= nil then return level.StartLocation end
        return nil
    end)
    if ok and location ~= nil then return location.Type end
    return nil
end

-- Multiplayer: the type of the location whose outpost is loading, read the same way on every machine. Level.Generate
-- sets Level.Loaded and its StartLocation (the session's StartLocation) before it creates the outposts, and passes that
-- Location to the DLC's LoadOutpost for the start outpost, which a full player-outpost load is (an outpost level has
-- no end outpost). Every machine loads the same outpost only from the same Location. nil (the game then allows any
-- hallway module) when it cannot be read.
local function outpost_location_type()
    local ok, found_type = pcall(function()
        local level = Level.Loaded
        if level == nil or level.StartLocation == nil then return nil end
        return level.StartLocation.Type
    end)
    if ok then return found_type end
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

-- Run one step whose failure does not fail the attempt; log it by name.
local function guarded(name, fn)
    local ok, err = pcall(fn)
    if not ok then log("  " .. name .. " failed: " .. tostring(err)) end
end

-- Error unless both doorways' gaps link to one of the given hulls.
local function verify_links(pair, hull_ids)
    for _, doorway in ipairs({ pair.a, pair.b }) do
        local linked = false
        for entity in each(doorway.gap.linkedTo) do
            if hull_ids[entity.ID] then linked = true end
        end
        if not linked then error("gap " .. tostring(doorway.gap.ID) .. " does not link to the hallway", 0) end
    end
end

local function reopen(_, pair)
    set_in_use(pair.a)
    set_in_use(pair.b)
    relink(pair.a.gap)
    relink(pair.b.gap)
    verify_links(pair, pair.hallway)
    return "reopened (hallway already there)"
end

-- Runs inside the outpost's Submarine constructor (see the load hook), where the outpost still sits at the origin.
-- Records what it built in pair.built: the returned entity IDs, for the finishing steps after construction.
local function build(sub, pair)
    relink(pair.a.gap)
    relink(pair.b.gap)
    local parent = stand_in(pair.b.module, nil, GapPosition.None)
    local child = stand_in(pair.a.module, parent, pair.horizontal and GapPosition.Right or GapPosition.Top)
    child.ThisGap = pair.a.gap
    child.PreviousGap = pair.b.gap
    local hallway_location_type
    if Game.IsMultiplayer then
        hallway_location_type = outpost_location_type()
    else
        hallway_location_type = location_type()
    end
    local entities = OutpostGenerator.GenerateHallway(sub, hallway_location_type, child,
        sub.Info.OutpostGenerationParams)
    -- No hull means no hallway piece fit (GenerateHallway picks from the available hallway modules, modded ones
    -- included) or the game stopped early; it may have wired junction boxes and changed both doorways already.
    local hulls, ids = {}, {}
    for entity in each(entities) do
        table.insert(ids, entity.ID)
        if is_hull(entity) and not entity.Removed then hulls[entity.ID] = true end
    end
    if next(hulls) == nil then error("no hallway was built (no suitable hallway module?)", 0) end
    -- Link the two doorways and the hallway's own gaps to the hulls beside them, one gap at a time.
    guarded("relink gap " .. tostring(pair.a.gap.ID), function() relink(pair.a.gap) end)
    guarded("relink gap " .. tostring(pair.b.gap.ID), function() relink(pair.b.gap) end)
    for entity in each(entities) do
        if is_gap(entity) and not entity.Removed then
            guarded("relink gap " .. tostring(entity.ID), function() relink(entity) end)
        end
    end
    verify_links(pair, hulls)
    pair.built = { a = pair.a.gap.ID, b = pair.b.gap.ID, horizontal = pair.horizontal, entity_ids = ids }
    return "hallway built (" .. #ids .. " entities)"
end

-- One attempt on a pair ("reopen" or "build"). Returns ok, message. On failure everything the attempt changed is
-- undone before the message says "left sealed" (or, for a reopen, "restored previous state").
local function attempt(sub, pair, kind)
    local snapped, snap = pcall(snapshot, sub, pair)
    if not snapped then return false, "FAILED, left sealed (not touched): snapshot failed: " .. tostring(snap) end
    local ok, result = pcall(kind == "reopen" and reopen or build, sub, pair)
    if ok then return true, result end
    pair.built = nil
    local errors = restore(sub, snap)
    if #errors == 0 then
        -- A reopen starts from whatever state the doorways had (open after an unchanged load), so it is not sealed.
        if kind == "reopen" then return false, "reopen FAILED, restored previous state: " .. tostring(result) end
        return false, "FAILED, left sealed: " .. tostring(result)
    end
    return false, string.format("FAILED: %s; RESTORE FAILED for gaps %s and %s: %s", tostring(result),
        tostring(pair.a.gap.ID), tostring(pair.b.gap.ID), table.concat(errors, "; "))
end

-- Build new pairs in order until MAX_PAIRS succeed; a failure does not use a slot. Pairs with a hallway or an
-- orphan hallway are skipped (reopen_pairs handles them). try(pair, kind) returns ok, message. Returns the builds.
local function build_pairs(found, try)
    local built = 0
    for _, pair in ipairs(found) do
        if pair.hallway == nil and pair.orphan_gap == nil then
            if built >= MAX_PAIRS then
                log("  skipped (limit " .. MAX_PAIRS .. "): " .. describe(pair))
            else
                local ok, message = try(pair, "build")
                if ok then built = built + 1 end
                log("  " .. describe(pair) .. ": " .. message)
            end
        end
    end
    return built
end

-- Reopen every pair whose hallway is already there and log orphans. Never builds.
local function reopen_pairs(found, try)
    for _, pair in ipairs(found) do
        if pair.hallway ~= nil then
            local _, message = try(pair, "reopen")
            log("  " .. describe(pair) .. ": " .. message)
        end
    end
    for _, pair in ipairs(found) do
        if pair.orphan_gap ~= nil then
            log("  " .. describe(pair) .. ": orphan hallway at gap " .. tostring(pair.orphan_gap) .. ", left sealed")
        end
    end
end

local function log_near_misses(near)
    for _, pair in ipairs(near) do log("  near miss: " .. describe(pair, true) .. ": " .. pair.reason) end
end

-- Stale side hallways -----------------------------------------------------------------------------------------
local FIXTURE_MARGIN = 64 -- px around a side-hallway hull in which its unowned fixtures lie
local LOOSE_INSET = 16    -- px a moved loose item's centre stays inside its new hull's edges

-- A fixture: an item in no inventory that is a door or has no Pickable component (GetComponent matches subclasses:
-- Holdable, Wearable, Door). Anything else a player can move, even attached to a wall, and is never removed.
local function is_fixture(item)
    if item.ParentInventory ~= nil then return false end
    if item:GetComponentString("Door") ~= nil then return true end
    return item:GetComponentString("Pickable") == nil
end

-- The item's Holdable when it is attached to a wall, else nil.
local function attached_holdable(item)
    local holdable = item:GetComponentString("Holdable")
    if holdable ~= nil and holdable.Attached then return holdable end
    return nil
end

local function is_within(entity, hulls, margin)
    local l, b, r, t = edges(entity)
    for _, hull in ipairs(hulls) do
        local hl, hb, hr, ht = edges(hull)
        if l >= hl - margin and r <= hr + margin and b >= hb - margin and t <= ht + margin then return true end
    end
    return false
end

-- Side hallways as clusters: the side-hallway hulls (no module owns them; docking hulls, which are never saved, are
-- left out), merged when their rects touch, each with the unowned structures, waypoints, gaps, fixture items and
-- attached Holdables lying within a hull's rect expanded by FIXTURE_MARGIN, and the other loose items (unowned, in
-- no inventory, not fixtures) whose centre lies in a hull. Attached Holdables count as loose items.
-- { hulls, hull_ids, fixtures, structures, waypoints, gaps, loose }. Collected in full before anything is removed.
local function side_clusters(view, sub)
    local hulls, group = {}, {}
    for _, hull in ipairs(view.side_hulls) do
        if hull.ShouldBeSaved ~= false then table.insert(hulls, hull) end
    end
    local function root(i)
        while group[i] ~= i do i = group[i] end
        return i
    end
    for i = 1, #hulls do group[i] = i end
    for i = 1, #hulls do
        for j = i + 1, #hulls do
            if touches(hulls[i], hulls[j], 1) then group[root(j)] = root(i) end
        end
    end
    local clusters, by_root = {}, {}
    for i, hull in ipairs(hulls) do
        local cluster = by_root[root(i)]
        if cluster == nil then
            cluster = { hulls = {}, hull_ids = {}, fixtures = {}, structures = {}, waypoints = {}, gaps = {},
                loose = {} }
            by_root[root(i)] = cluster
            table.insert(clusters, cluster)
        end
        table.insert(cluster.hulls, hull)
        cluster.hull_ids[hull.ID] = true
    end
    local on_sub = {}
    for entity in each(MapEntityStatic.MapEntityList) do
        if is_on_sub(entity, sub) then table.insert(on_sub, entity) end
    end
    for _, entity in ipairs(sort_by_id(on_sub)) do
        if not view.owned[entity.ID] and not entity.Removed and not is_hull(entity) then
            for _, cluster in ipairs(clusters) do
                local list
                if is_item(entity) then
                    if is_fixture(entity) then
                        if is_within(entity, cluster.hulls, FIXTURE_MARGIN) then list = cluster.fixtures end
                    elseif entity.ParentInventory == nil and attached_holdable(entity) ~= nil then
                        if is_within(entity, cluster.hulls, FIXTURE_MARGIN) then list = cluster.loose end
                    elseif entity.ParentInventory == nil then
                        local x, y = centre(entity)
                        for _, hull in ipairs(cluster.hulls) do
                            if contains(hull, x, y, true) then list = cluster.loose end
                        end
                    end
                elseif is_within(entity, cluster.hulls, FIXTURE_MARGIN) then
                    if is_structure(entity) then
                        list = cluster.structures
                    elseif is_waypoint(entity) then
                        list = cluster.waypoints
                    elseif is_gap(entity) then
                        list = cluster.gaps
                    end
                end
                if list ~= nil then
                    table.insert(list, entity)
                    break
                end
            end
        end
    end
    return clusters
end

-- True when the cluster is the size of a side hallway: at most MAX_SIDE_HULLS hulls and MAX_SIDE_ENTITIES entities,
-- its hull run at most MAX_HULL_DISTANCE + 64 px long along the passage and MAX_SIDE_WIDTH px wide across it. The
-- passage runs along the first end doorway's axis; with no end doorway, along the run's longer side. Anything
-- bigger (a module whose file is missing still loads its entities, unowned) is never removed.
local MAX_SIDE_HULLS = 3
local MAX_SIDE_ENTITIES = 40
local MAX_SIDE_WIDTH = 400
local function is_hallway_shaped(cluster, ends)
    if #cluster.hulls > MAX_SIDE_HULLS then return false end
    local n = 0
    for _, key in ipairs({ "hulls", "fixtures", "structures", "waypoints", "gaps", "loose" }) do
        n = n + #cluster[key]
    end
    if n > MAX_SIDE_ENTITIES then return false end
    local rl, rb, rr, rt
    for _, hull in ipairs(cluster.hulls) do
        local l, b, r, t = edges(hull)
        rl, rb = math.min(rl or l, l), math.min(rb or b, b)
        rr, rt = math.max(rr or r, r), math.max(rt or t, t)
    end
    local along_x
    if ends[1] ~= nil then
        along_x = ends[1].gap.IsHorizontal
    else
        along_x = rr - rl >= rt - rb
    end
    local length, width = rr - rl, rt - rb
    if not along_x then length, width = width, length end
    return length <= MAX_HULL_DISTANCE + 64 and width <= MAX_SIDE_WIDTH
end

-- The module whose own hulls' bounds wholly contain one of the cluster's hulls, or nil.
local function enclosing_module(view, cluster)
    for module in each(view.modules) do
        local ml, mb, mr, mt
        for entity in each(module.Entities) do
            if is_hull(entity) then
                local l, b, r, t = edges(entity)
                if ml == nil then
                    ml, mb, mr, mt = l, b, r, t
                else
                    ml, mb, mr, mt = math.min(ml, l), math.min(mb, b), math.max(mr, r), math.max(mt, t)
                end
            end
        end
        if ml ~= nil then
            for _, hull in ipairs(cluster.hulls) do
                local l, b, r, t = edges(hull)
                if l >= ml and r <= mr and b >= mb and t <= mt then return module, hull end
            end
        end
    end
    return nil
end

-- The module doorways whose 1 px probe (or link) reaches one of the cluster's hulls: { gap, module }.
local function cluster_ends(view, cluster)
    local ends = {}
    for module in each(view.modules) do
        for entity in each(module.Entities) do
            if is_gap(entity) then
                local reaches = false
                for id in pairs(side_hulls_at(view, entity)) do
                    if cluster.hull_ids[id] then reaches = true end
                end
                if reaches then table.insert(ends, { gap = entity, module = module }) end
            end
        end
    end
    return ends
end

-- Why the cluster no longer fits the accepted pair it joins, or nil: one of its hulls overlaps a module's own hull
-- by more than MAX_HULL_OVERLAP px (the module moved closer), an end of its hull run is more than MAX_HULL_GAP px
-- short of the doorway's module hull (the module moved away), or the centre of its hull run across the passage is
-- more than MAX_HALLWAY_SHIFT px from the centre between the two doorways (the pair was snapped or shifted).
local MAX_HULL_OVERLAP = 2
local MAX_HULL_GAP = 2
local MAX_HALLWAY_SHIFT = 1
local function misfit_reason(view, cluster, pair)
    local rl, rb, rr, rt
    for _, hull in ipairs(cluster.hulls) do
        local l, b, r, t = edges(hull)
        for module in each(view.modules) do
            for entity in each(module.Entities) do
                if is_hull(entity) then
                    local ml, mb, mr, mt = edges(entity)
                    local overlap = math.min(math.min(r, mr) - math.max(l, ml), math.min(t, mt) - math.max(b, mb))
                    if overlap > MAX_HULL_OVERLAP then
                        return string.format("overlaps %s by %.0f px", module_name(module), overlap)
                    end
                end
            end
        end
        if rl == nil then
            rl, rb, rr, rt = l, b, r, t
        else
            rl, rb, rr, rt = math.min(rl, l), math.min(rb, b), math.max(rr, r), math.max(rt, t)
        end
    end
    local _, _, a_right, a_top = edges(pair.a.hull)
    local b_left, b_bottom = edges(pair.b.hull)
    local ax, ay = centre(pair.a.gap)
    local bx, by = centre(pair.b.gap)
    local shift, gap_a, gap_b
    if pair.horizontal then
        shift = math.abs((rb + rt) / 2 - (ay + by) / 2)
        gap_a, gap_b = rl - a_right, b_left - rr
    else
        shift = math.abs((rl + rr) / 2 - (ax + bx) / 2)
        gap_a, gap_b = rb - a_top, b_bottom - rt
    end
    for _, side in ipairs({ { gap_a, pair.a.module }, { gap_b, pair.b.module } }) do
        if side[1] > MAX_HULL_GAP then
            return string.format("%.0f px away from %s", side[1], module_name(side[2]))
        end
    end
    if shift > MAX_HALLWAY_SHIFT then
        return string.format("off the doorways' centre by %.1f px", shift)
    end
    return nil
end

-- nil when an accepted pair has both doorways among the cluster's ends and the cluster fits it (the hallway is
-- valid); otherwise why it is stale, and the names of the modules at its ends ("nothing" for a missing end).
local function stale_reason(view, cluster, ends, accepted, near)
    local at = {}
    for _, doorway in ipairs(ends) do at[doorway.gap.ID] = true end
    for _, pair in ipairs(accepted) do
        if at[pair.a.gap.ID] and at[pair.b.gap.ID] then
            local misfit = misfit_reason(view, cluster, pair)
            if misfit == nil then return nil end
            return misfit, module_name(pair.a.module), module_name(pair.b.module)
        end
    end
    local names, seen = {}, {}
    for _, doorway in ipairs(ends) do
        if not seen[doorway.module.Index] then
            seen[doorway.module.Index] = true
            table.insert(names, module_name(doorway.module))
        end
    end
    local first, second = names[1] or "nothing", names[2] or "nothing"
    if #names == 0 then return "no doorway at either end", first, second end
    if #names == 1 then return "no doorway at the other end", first, second end
    for _, pair in ipairs(near) do
        if at[pair.a.gap.ID] and at[pair.b.gap.ID] then return pair.reason, first, second end
    end
    return "its doorways no longer pass the pair rules", first, second
end

-- The hull a loose item moves to: the own module hull of the end doorway nearest the item; with no end doorway,
-- the nearest module hull.
local function loose_item_target(view, ends, item)
    local x, y = centre(item)
    local best, best_d
    local function consider(hull, px, py)
        local d = (px - x) ^ 2 + (py - y) ^ 2
        if best_d == nil or d < best_d then best, best_d = hull, d end
    end
    for _, doorway in ipairs(ends) do
        local hull = own_hull(doorway.module, doorway.gap)
        if hull ~= nil then consider(hull, centre(doorway.gap)) end
    end
    if best ~= nil then return best end
    for module in each(view.modules) do
        for entity in each(module.Entities) do
            if is_hull(entity) then consider(entity, centre(entity)) end
        end
    end
    return best
end

local function inset(lo, hi, value)
    if hi - lo < 2 * LOOSE_INSET then return (lo + hi) / 2 end
    return math.max(lo + LOOSE_INSET, math.min(hi - LOOSE_INSET, value))
end

-- Move an item so its centre lies inside the hull, as near as it can stay to where it was.
local function move_into(item, hull)
    local x, y = centre(item)
    local l, b, r, t = edges(hull)
    local dx = math.floor(inset(l, r, x) - x + 0.5)
    local dy = math.floor(inset(b, t, y) - y + 0.5)
    item:Move(Vector2.__new(dx, dy))
    item:FindHull() -- Item.Move skips it while the outpost is loading
    local now = item.CurrentHull
    if now == nil or now.ID ~= hull.ID then
        log("  loose item " .. tostring(item.ID) .. " is not in hull " .. tostring(hull.ID) .. " after the move")
    end
end

-- Move the loose items into module hulls first (detaching attached ones from the wall), then remove fixtures,
-- structures, waypoints, gaps and hulls.
-- An error stops the removal there; whatever is left stays. A fixture that holds items stops it before anything
-- changes: removing a container drops its items where it was, outside any hull once the hallway is gone.
local function remove_cluster(view, cluster, ends)
    for _, fixture in ipairs(cluster.fixtures) do
        if fixture.ContainedItems ~= nil and count(fixture.ContainedItems) > 0 then
            error("fixture " .. tostring(fixture.ID) .. " holds items", 0)
        end
    end
    for _, item in ipairs(cluster.loose) do
        local hull = loose_item_target(view, ends, item)
        if hull == nil then error("no module hull to move loose item " .. tostring(item.ID) .. " into", 0) end
        local holdable = attached_holdable(item)
        if holdable ~= nil then holdable:DeattachFromWall() end
        move_into(item, hull)
        log("  moved loose item " .. tostring(item.ID) .. " into hull " .. tostring(hull.ID))
    end
    for _, list in ipairs({ cluster.fixtures, cluster.structures, cluster.waypoints, cluster.gaps, cluster.hulls }) do
        for _, entity in ipairs(list) do
            if not entity.Removed then entity:Remove() end
        end
    end
end

-- On a load with every module's entities: remove each side hallway that no longer joins, or no longer fits, a pair
-- that passes the rules. Runs in load hook 1, inside the Submarine constructor after finished additions and queued
-- removals (so removing a hull re-links nothing), and again in hook 2 in case anything removed a module after hook 1
-- (there Hull.Remove makes the game re-link the outpost's items and gaps). Hook 2 seals the doorways left behind
-- (finish_on_load). Adds the IDs of the removed hallways' end doorways to lost and returns how many it removed.
local function remove_stale_hallways(sub, lost)
    local view = outpost_view(sub)
    local accepted, near = find_pairs(view)
    local removed = 0
    for _, cluster in ipairs(side_clusters(view, sub)) do
        local module, inner = enclosing_module(view, cluster)
        if module ~= nil then
            log("skipped unowned hull " .. tostring(inner.ID) .. ": inside " .. module_name(module)
                .. "'s hull bounds, not a side hallway")
        else
            local ends = cluster_ends(view, cluster)
            local reason, first, second
            if is_hallway_shaped(cluster, ends) then
                reason, first, second = stale_reason(view, cluster, ends, accepted, near)
            else
                log("unowned cluster at hull " .. tostring(cluster.hulls[1].ID)
                    .. " left alone (not shaped like a side hallway)")
            end
            if reason ~= nil then
                local ok, err = pcall(remove_cluster, view, cluster, ends)
                if ok then
                    removed = removed + 1
                    for _, doorway in ipairs(ends) do table.insert(lost, doorway.gap.ID) end
                    log(string.format("removed stale side hallway (%s) between %s and %s", reason, first, second))
                else
                    log(string.format("STALE REMOVAL FAILED for side hallway hull %s (%s between %s and %s): %s",
                        tostring(cluster.hulls[1].ID), reason, first, second, tostring(err)))
                end
            end
        end
    end
    return removed
end

-- Seams ---------------------------------------------------------------------------------------------------------
-- A side hallway end that stops MIN_SEAM to MAX_HULL_GAP px short of its module hull leaves a sliver outside every
-- hull in the doorway (a player crossing it gets wet); shorter is flush, longer is stale (misfit_reason).
local MIN_SEAM = 0.5

-- Close the seams of the pair's side hallway (the side-hallway hulls among hull_ids), when it fits the pair: at each
-- end that stops MIN_SEAM to MAX_HULL_GAP px short of the doorway's module hull along the passage, the hallway hull
-- whose edge ends the run there grows to meet the module hull; across the passage it keeps its size, and a module
-- hull never changes. Then both doorway gaps are relinked. Only while the outpost is loading: after that the
-- Hull.Rect setter runs Gap.UpdateHulls, which would relink the sealed gaps too.
local function fit_hallway(sub, pair, hull_ids)
    if not sub.Loading then error("the outpost is not loading", 0) end
    local view = outpost_view(sub)
    local hulls = {}
    for _, hull in ipairs(view.side_hulls) do
        if hull_ids[hull.ID] and hull.ShouldBeSaved ~= false then table.insert(hulls, hull) end
    end
    if #hulls == 0 or misfit_reason(view, { hulls = hulls }, pair) ~= nil then return end
    local rl, rb, rr, rt
    for _, hull in ipairs(hulls) do
        local l, b, r, t = edges(hull)
        rl, rb = math.min(rl or l, l), math.min(rb or b, b)
        rr, rt = math.max(rr or r, r), math.max(rt or t, t)
    end
    local _, _, a_right, a_top = edges(pair.a.hull)
    local b_left, b_bottom = edges(pair.b.hull)
    -- { px short, module, is the hull's edge the run's end, the grown Rect (X, Y = top, Width, Height) }
    local ends
    if pair.horizontal then
        ends = {
            { rl - a_right, pair.a.module, function(l) return l == rl end,
                function(r, d) return r.X - d, r.Y, r.Width + d, r.Height end },
            { b_left - rr, pair.b.module, function(_, _, r) return r == rr end,
                function(r, d) return r.X, r.Y, r.Width + d, r.Height end },
        }
    else
        ends = {
            { rb - a_top, pair.a.module, function(_, b) return b == rb end,
                function(r, d) return r.X, r.Y, r.Width, r.Height + d end },
            { b_bottom - rt, pair.b.module, function(_, _, _, t) return t == rt end,
                function(r, d) return r.X, r.Y + d, r.Width, r.Height + d end },
        }
    end
    local fitted = false
    for _, side in ipairs(ends) do
        if side[1] >= MIN_SEAM and side[1] <= MAX_HULL_GAP then
            local d = math.floor(side[1] + 0.5)
            for _, hull in ipairs(hulls) do
                if side[3](edges(hull)) then
                    hull.Rect = RectangleStatic.__new(side[4](hull.Rect, d))
                    fitted = true
                end
            end
            log(string.format("closed a %.0f px seam at %s", d, module_name(side[2])))
        end
    end
    if not fitted then return end
    guarded("relink gap " .. tostring(pair.a.gap.ID), function() relink(pair.a.gap) end)
    guarded("relink gap " .. tostring(pair.b.gap.ID), function() relink(pair.b.gap) end)
end

-- fit_hallway for every pair whose side hallway is already there.
local function fit_hallways(sub)
    for _, pair in ipairs((find_pairs(outpost_view(sub)))) do
        if pair.hallway ~= nil then
            guarded("seam fit at gap " .. tostring(pair.a.gap.ID), function() fit_hallway(sub, pair, pair.hallway) end)
        end
    end
end

-- Hallways built during this load's construction, by outpost ID: { a = gap ID, b = gap ID, horizontal,
-- entity_ids }. IDs only: userdata is not kept from one hook to the other. Hook 1 sets it (empty when it builds
-- nothing), so a record means hook 1 ran for the outpost in this load; hook 2 takes it and clears it.
local built_this_load = {}
-- End doorway IDs of the side hallways hook 1 removed this load, by outpost ID (set only when it removed one).
local stale_removed_this_load = {}
-- Multiplayer diagnostics on the server: its own side-hallway signature by outpost ID (set in hook 2), and the
-- clients' signatures that came before it: { sub_id, name, signature }. That queue is probably never used: the server
-- sends the start message and then builds its own level in the same call (GameServer.cs StartGame, SendStartMessage
-- then GameSession.StartRound), so it reads no client message before its hook 2; it is kept as a cheap safety net.
local server_signatures = {}
local early_signatures = {}

-- True when sub is the player outpost whose Submarine constructor is running: still loading, no physics body yet.
-- While its body is missing its Position is zero, so world and local coordinates agree (Submarine.Position).
local function is_outpost_under_construction(sub)
    return sub ~= nil and sub.Loading and sub.SubBody == nil and is_player_outpost(sub)
end

-- Modules whose entities are loaded: an entrance-only load initialises the first module alone.
local function loaded_module_count(sub)
    local n = 0
    for module in each(sub.OutpostModules) do
        if count(module.Entities) > 0 then n = n + 1 end
    end
    return n
end

-- Load hook 1, before Barotrauma.SubmarineBody..ctor inside the Submarine constructor (after finished additions,
-- queued removals and centring): remove stale side hallways, close the seams of the valid ones, then build the new
-- hallways (closing each one's seams).
local function build_on_load(sub)
    built_this_load[sub.ID] = {} -- hook 1 ran for this load; never let a stale record reach hook 2
    stale_removed_this_load[sub.ID] = nil
    server_signatures[sub.ID] = nil
    early_signatures = {}
    if loaded_module_count(sub) < 2 then return end
    -- With a module not loaded, every side hallway at it would look stale.
    local lost, removed = {}, 0
    if loaded_module_count(sub) == count(sub.OutpostModules) then
        guarded("stale side hallway check", function() removed = remove_stale_hallways(sub, lost) end)
    end
    if removed > 0 or #lost > 0 then stale_removed_this_load[sub.ID] = lost end
    guarded("seam fit", function() fit_hallways(sub) end)
    local found = find_pairs(outpost_view(sub))
    log(#found .. " candidate pair(s) in " .. tostring(sub.Info.DisplayName))
    local built = {}
    build_pairs(found, function(pair, kind)
        local ok, message = attempt(sub, pair, kind)
        if ok and pair.built ~= nil then
            table.insert(built, pair.built)
            local ids = {}
            for _, id in ipairs(pair.built.entity_ids) do ids[id] = true end
            guarded("seam fit at gap " .. tostring(pair.a.gap.ID), function() fit_hallway(sub, pair, ids) end)
        end
        return ok, message
    end)
    built_this_load[sub.ID] = built
end

local function entities_by_id(ids)
    local wanted, list = {}, {}
    for _, id in ipairs(ids) do wanted[id] = true end
    for entity in each(MapEntityStatic.MapEntityList) do
        if wanted[entity.ID] and not entity.Removed then table.insert(list, entity) end
    end
    return sort_by_id(list)
end

-- Close each listed doorway that is not in a pair with a side hallway now: shut its door (the lock pass makes a
-- door stuck but leaves an open one open), or for a doorless one enable again the walls that plug it (the lock
-- pass only disables the gap; set_in_use disabled those walls).
local function close_lost_doors(sub, lost)
    local view = outpost_view(sub)
    local kept, owner = {}, {}
    for _, pair in ipairs(find_pairs(view)) do
        if pair.hallway ~= nil then kept[pair.a.gap.ID], kept[pair.b.gap.ID] = true, true end
    end
    for module in each(view.modules) do
        for entity in each(module.Entities) do owner[entity.ID] = module end
    end
    for _, gap in ipairs(entities_by_id(lost)) do
        if is_gap(gap) and not kept[gap.ID] then
            local door = gap.ConnectedDoor
            if door ~= nil and door.IsOpen then
                guarded("close door at gap " .. tostring(gap.ID), function() door.IsOpen = false end)
            elseif door == nil and owner[gap.ID] ~= nil then
                guarded("plug walls at gap " .. tostring(gap.ID), function()
                    for _, wall in ipairs(overlapping_walls(owner[gap.ID], gap)) do wall:SetDisabled(false) end
                end)
            end
        end
    end
end

-- Multiplayer diagnostics ---------------------------------------------------------------------------------------
-- Read and logged only: nothing here changes the outpost.
local NET_SIGNATURE = "OutpostMultiConnect.signature"

local function type_code(entity)
    if is_hull(entity) then return 1 end
    if is_gap(entity) then return 2 end
    if is_item(entity) then return 3 end
    if is_structure(entity) then return 4 end
    if is_waypoint(entity) then return 5 end
    return 6
end

-- The side hallways' signature line and hash: every saved entity on the outpost that no module owns (the side
-- hallways, their fixtures and the loose items; docking hulls and gaps are never saved), except items in an
-- inventory, by ID, hashing each one's type, ID and local Rect. Once players move loose items it changes.
local function side_signature(sub)
    local view = outpost_view(sub)
    local saved = {}
    for entity in each(MapEntityStatic.MapEntityList) do
        if not view.owned[entity.ID] and not entity.Removed and is_on_sub(entity, sub) and entity.ShouldBeSaved ~= false
            and not (is_item(entity) and entity.ParentInventory ~= nil) then
            table.insert(saved, entity)
        end
    end
    sort_by_id(saved)
    local hash = 0
    for _, entity in ipairs(saved) do
        local r = entity.Rect
        for _, value in ipairs({ type_code(entity), entity.ID, r.X, r.Y, r.Width, r.Height }) do
            hash = (hash * 31 + math.floor(value)) % 2147483647
        end
    end
    local signature = string.format("%d", hash)
    local ids = "none"
    if #saved > 0 then ids = string.format("%d-%d", saved[1].ID, saved[#saved].ID) end
    return string.format("multiplayer: %d side hallways, entity IDs %s, signature %s", #side_clusters(view, sub), ids,
        signature), signature
end

local function compare_signature(name, server_signature, client_signature)
    if server_signature == client_signature then
        log("multiplayer: " .. name .. " matches")
    else
        log(string.format("multiplayer: MISMATCH with %s: server %s, client %s", name, server_signature,
            client_signature))
    end
end

-- Server: a client's signature message (outpost ID, signature). One that comes before the server's own hook 2 waits.
local function on_signature_message(message, client)
    local ok, err = pcall(function()
        local sub_id, signature = message.ReadUInt16(), message.ReadString()
        local name = tostring(client.Name)
        if server_signatures[sub_id] == nil then
            table.insert(early_signatures, { sub_id = sub_id, name = name, signature = signature })
        else
            compare_signature(name, server_signatures[sub_id], signature)
        end
    end)
    if not ok then log("multiplayer: could not read a client's signature: " .. tostring(err)) end
end

-- After hook 2 in multiplayer: log the signature line; the server keeps its signature and compares the clients' that
-- came early, a client sends its own to the server.
local function report_signature(sub)
    local line, signature = side_signature(sub)
    log(line)
    if SERVER then
        server_signatures[sub.ID] = signature
        local waiting = early_signatures
        early_signatures = {}
        for _, entry in ipairs(waiting) do
            if entry.sub_id == sub.ID then
                compare_signature(entry.name, signature, entry.signature)
            else
                table.insert(early_signatures, entry)
            end
        end
    elseif CLIENT then
        local message = Networking.Start(NET_SIGNATURE)
        message.WriteUInt16(sub.ID)
        message.WriteString(signature)
        Networking.Send(message)
    end
end

-- Load hook 2, before SetDevicesPlayerTeamInteractable once the outpost is in place: finish the hallways built in
-- hook 1 (map-load setup; the constructor ran it only on the DLC's own entity list), reopen every side hallway (the
-- DLC's lock pass may have sealed it), relink oxygen and align ladders for the new ones, and log near misses.
-- Hook 1 already saw finished additions and applied removals, and hook 2 keeps a second stale check (it only removes,
-- never builds) in case anything removed a module after hook 1. After a stale removal in either hook it closes the
-- door of each doorway left without a side hallway, then runs the vanilla lock pass itself: the DLC runs it only on
-- loads where the outpost changed, and a doorway left without a partner must be sealed either way. It seals every
-- doorway not in a parent link; the reopen below puts each valid side pair back in use.
-- In multiplayer it acts only when hook 1 ran for the outpost in this load: the DLC also calls the method mid-round
-- when the outpost becomes player-owned, which on a client comes from a network message, at a different moment on
-- each machine.
local function finish_on_load(sub)
    if not is_player_outpost(sub) or count(sub.OutpostModules) < 2 then return end
    local from_hook1 = built_this_load[sub.ID]
    local lost = stale_removed_this_load[sub.ID]
    built_this_load[sub.ID] = nil
    stale_removed_this_load[sub.ID] = nil
    if from_hook1 == nil and Game.IsMultiplayer then
        log("multiplayer: " .. tostring(sub.Info.DisplayName) .. " was not loaded just now, nothing done")
        return
    end
    local built = from_hook1 or {}
    local lost_here, removed = {}, 0
    if loaded_module_count(sub) == count(sub.OutpostModules) then
        guarded("stale side hallway check", function() removed = remove_stale_hallways(sub, lost_here) end)
    end
    if removed > 0 or #lost_here > 0 then
        lost = lost or {}
        for _, id in ipairs(lost_here) do table.insert(lost, id) end
    end
    for _, record in ipairs(built) do
        guarded("MapEntity.MapLoaded", function()
            MapEntityStatic.MapLoaded(entities_by_id(record.entity_ids), false)
        end)
    end
    if lost ~= nil then
        close_lost_doors(sub, lost)
        guarded("OutpostGenerator.LockUnusedDoors", function()
            OutpostGenerator.LockUnusedDoors(sub.OutpostModules, true)
        end)
    end
    local found, near = find_pairs(outpost_view(sub))
    log_near_misses(near)
    reopen_pairs(found, function(pair, kind) return attempt(sub, pair, kind) end)
    if #built > 0 then
        guarded("OutpostGenerator.LinkOxygenGenerators", function()
            OutpostGenerator.LinkOxygenGenerators(sub:GetItems(false), true)
        end)
        for _, record in ipairs(built) do
            if not record.horizontal then
                for _, pair in ipairs(found) do
                    if pair.a.gap.ID == record.a and pair.b.gap.ID == record.b then
                        local parent = stand_in(pair.b.module, nil, GapPosition.None)
                        local child = stand_in(pair.a.module, parent, GapPosition.Top)
                        child.ThisGap = pair.a.gap
                        child.PreviousGap = pair.b.gap
                        guarded("OutpostGenerator.AlignLadders", function()
                            OutpostGenerator.AlignLadders({ child })
                        end)
                    end
                end
            end
        end
    end
    if Game.IsMultiplayer then guarded("multiplayer signature", function() report_signature(sub) end) end
end

-- Debug aid only: list candidate pairs, near misses and side hallways in the loaded player outpost.
local function list_pairs()
    for sub in each(Submarine.Loaded) do
        if is_player_outpost(sub) then
            local view = outpost_view(sub)
            local found, near = find_pairs(view)
            log(tostring(sub.Info.DisplayName) .. ": " .. #found .. " candidate pair(s), " .. #near .. " near miss(es)")
            for _, pair in ipairs(found) do
                local note = ""
                if pair.hallway ~= nil then note = " [hallway present]" end
                if pair.orphan_gap ~= nil then note = " [orphan hallway at gap " .. tostring(pair.orphan_gap) .. "]" end
                log("  " .. describe(pair) .. note)
            end
            log_near_misses(near)
            for _, hull in ipairs(view.side_hulls) do log("  side hallway hull " .. tostring(hull.ID)) end
            log((side_signature(sub)))
        end
    end
end

-- Registers the list types only while fn runs, unless they were registered already.
local function with_real_lists(fn, ...)
    local registered = {}
    for _, name in ipairs(LIST_TYPES) do
        if not LuaUserData.IsRegistered(name) then
            local ok, err = pcall(LuaUserData.RegisterType, name)
            if ok then
                table.insert(registered, name)
            else
                log("could not register " .. name .. ": " .. tostring(err))
            end
        end
    end
    local ok, err = pcall(fn, ...)
    for _, name in ipairs(registered) do
        local unregistered, unregister_err = pcall(LuaUserData.UnregisterType, name)
        if not unregistered then log("could not unregister " .. name .. ": " .. tostring(unregister_err)) end
    end
    if not ok then error(err, 0) end
end

-- Tests (tests/run_tests.lua) set OMC_TEST before loading this file; the game never does.
if OMC_TEST then
    OMC_TEST.api = {
        MAX_PAIRS = MAX_PAIRS,
        each = each,
        outpost_view = outpost_view,
        unused_doorways = unused_doorways,
        find_pairs = find_pairs,
        describe = describe,
        build_pairs = build_pairs,
        reopen_pairs = reopen_pairs,
        attempt = attempt,
        snapshot = snapshot,
        restore = restore,
        set_in_use = set_in_use,
        with_real_lists = with_real_lists,
        side_clusters = side_clusters,
        remove_stale_hallways = remove_stale_hallways,
        fit_hallway = fit_hallway,
        on_signature_message = on_signature_message,
        side_signature = side_signature,
        NET_SIGNATURE = NET_SIGNATURE,
    }
end

-- Game setup ------------------------------------------------------------------------------------------------
for _, name in ipairs({ "Barotrauma.PlacedModule", "Barotrauma.OutpostGenerator", "Barotrauma.Gap",
    "Barotrauma.Hull", "Barotrauma.WayPoint", "Barotrauma.Items.Components.Door",
    "Barotrauma.Items.Components.ConnectionPanel", "Barotrauma.OutpostGenerationParams",
    "Barotrauma.Items.Components.DockingPort", "Barotrauma.Items.Components.Ladder",
    "Barotrauma.Items.Components.Connection", "Barotrauma.Items.Components.Wire",
    "Barotrauma.Items.Components.Pickable", "Barotrauma.Items.Components.Holdable" }) do
    local ok, err = pcall(LuaUserData.RegisterType, name)
    if not ok then log("could not register " .. name .. ": " .. tostring(err)) end
end
PlacedModule = LuaUserData.CreateStatic("Barotrauma.PlacedModule", true)
OutpostGenerator = LuaUserData.CreateStatic("Barotrauma.OutpostGenerator")
MapEntityStatic = LuaUserData.CreateStatic("Barotrauma.MapEntity")
DoorStatic = LuaUserData.CreateStatic("Barotrauma.Items.Components.Door")
DockingPortStatic = LuaUserData.CreateStatic("Barotrauma.Items.Components.DockingPort")
GapPosition = LuaUserData.CreateEnumTable("Barotrauma.OutpostModuleInfo+GapPosition")
RectangleStatic = LuaUserData.CreateStatic("Microsoft.Xna.Framework.Rectangle", true)

-- Cheap early exit for SubmarineBody..ctor, which runs for every submarine: no list types registered and no entity
-- loop unless sub is the player outpost under construction.
local function try_build_on_load(sub)
    if sub == nil then error("the new submarine was not passed to the load hook, no side hallways are built") end
    if not is_outpost_under_construction(sub) then return end
    with_real_lists(build_on_load, sub)
end

local ok_build, build_err = pcall(Hook.Patch, "OutpostMultiConnect.buildOnLoad",
    "Barotrauma.SubmarineBody", ".ctor", { "Barotrauma.Submarine", "System.Boolean" },
    function(_, ptable)
        local ok, err = pcall(try_build_on_load, ptable["sub"])
        if not ok then log("error: " .. tostring(err)) end
    end, Hook.HookMethodType.Before)
local ok_finish, finish_err = pcall(Hook.Patch, "OutpostMultiConnect.playerOutpostLoaded",
    "Barotrauma.OutpostGenerator", "SetDevicesPlayerTeamInteractable",
    function(_, ptable)
        local ok, err = pcall(with_real_lists, finish_on_load, ptable["outpost"])
        if not ok then log("error: " .. tostring(err)) end
    end, Hook.HookMethodType.Before)
if ok_build and ok_finish then
    log("loaded (v0.3.0)")
else
    log("patch FAILED: " .. tostring(ok_build and finish_err or build_err))
end

-- Multiplayer diagnostics: the server listens for the clients' side-hallway signatures.
if SERVER then
    local ok_net, net_err = pcall(function() Networking.Receive(NET_SIGNATURE, on_signature_message) end)
    if not ok_net then log("multiplayer: could not listen for client signatures: " .. tostring(net_err)) end
end

Game.AddCommand("omc_pairs",
    "Outpost Module Multi-Connections: list candidate module doorway pairs and near misses in the player outpost.",
    function()
        local ok, err = pcall(with_real_lists, list_pairs)
        if not ok then log("omc_pairs error: " .. tostring(err)) end
    end)

-- Debug aid only: can LuaCs reach the Home & Harbor builder screen (internal DLC types)? Each step is guarded and
-- printed, so one failure does not hide the others. It reads; it changes nothing.
Game.AddCommand("omc_probe", "Outpost Module Multi-Connections: check access to the Home & Harbor builder screen.",
    function()
        local function step(name, fn)
            local ok, result = pcall(fn)
            log("probe " .. name .. ": " .. (ok and ("ok " .. tostring(result)) or ("FAILED " .. tostring(result))))
            return ok and result or nil
        end
        for _, name in ipairs({ "HomeAndHarbor.OutpostBuilderUI", "HomeAndHarbor.OutpostBuilder",
            "HomeAndHarbor.OutpostManagementUI" }) do
            step("register " .. name, function() return LuaUserData.RegisterType(name) end)
        end
        local management = step("static OutpostManagementUI",
            function() return LuaUserData.CreateStatic("HomeAndHarbor.OutpostManagementUI") end)
        local instance = management
            and step("OutpostManagementUI.Instance", function() return management.Instance end)
        local builder_ui = instance
            and step("Instance.OutpostBuilderUI", function() return instance.OutpostBuilderUI end)
        step("field access movingModule", function()
            local descriptor = LuaUserData.RegisterType("HomeAndHarbor.OutpostBuilderUI")
            LuaUserData.MakeFieldAccessible(descriptor, "movingModule")
            LuaUserData.MakeFieldAccessible(descriptor, "miniMapGapElements")
            return builder_ui and tostring(builder_ui.miniMapGapElements) or "no builder screen open"
        end)
    end)
