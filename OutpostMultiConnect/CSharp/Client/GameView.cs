using System;
using System.Collections.Generic;
using System.Linq;
using Barotrauma;
using Barotrauma.Items.Components;
using Microsoft.Xna.Framework;

namespace OutpostMultiConnect
{
    // Reads the outpost into PairRules records (the thin adapter; the rules themselves are in PairRules.cs).
    // In the builder a dragged module has not moved yet: its entities stay put until the outpost is saved, and its
    // TemporaryMoveOffset says where it will be. So each module's own entities (doors and docking ports included)
    // are read at WorldRect + that module's offset; parent-link hallway entities and side hallways where they are.
    internal static class GameView
    {
        // leftOut picks the modules to read as if they were gone already (queued for removal: the game removes them on
        // the next load before the Lua looks for pairs). Their hulls, gaps and docking ports are skipped too, or
        // PairRules would take the hulls for side hallways.
        public static OutpostRec Read(Submarine sub, Func<PlacedModule, bool> leftOut = null)
        {
            var rec = new OutpostRec();
            var offsets = new Dictionary<int, Vector2>();
            var skipped = new HashSet<int>();
            var modules = new List<PlacedModule>();
            foreach (PlacedModule module in sub.OutpostModules)
            {
                if (leftOut != null && leftOut(module))
                {
                    foreach (MapEntity entity in module.Entities) skipped.Add(entity.ID);
                    foreach (MapEntity entity in module.HallwayEntities) skipped.Add(entity.ID);
                    continue;
                }
                modules.Add(module);
                foreach (MapEntity entity in module.Entities) offsets[entity.ID] = module.TemporaryMoveOffset;
            }
            foreach (PlacedModule module in modules)
            {
                var m = new ModuleRec
                {
                    Index = module.Index,
                    Name = module.Info?.Name ?? "?",
                    ThisGapId = module.ThisGap?.ID,
                    PreviousGapId = module.PreviousGap?.ID,
                };
                var flags = module.Info?.OutpostModuleInfo?.ModuleFlags;
                if (flags != null)
                {
                    foreach (Identifier flag in flags) m.Flags.Add(flag.Value);
                }
                foreach (MapEntity entity in module.Entities) Add(m.Entities, entity, offsets);
                foreach (MapEntity entity in module.HallwayEntities) Add(m.HallwayEntities, entity, null);
                rec.Modules.Add(m);
            }
            // Every hull and gap on the outpost; PairRules keeps the ones no module owns (side hallways).
            foreach (Hull hull in Hull.HullList)
            {
                if (!hull.Removed && hull.Submarine == sub && !skipped.Contains(hull.ID)) Add(rec.OnSub, hull, null);
            }
            foreach (Gap gap in Gap.GapList)
            {
                if (!gap.Removed && gap.Submarine == sub && !skipped.Contains(gap.ID)) Add(rec.OnSub, gap, null);
            }
            foreach (DockingPort port in DockingPort.List)
            {
                if (port.Item == null || skipped.Contains(port.Item.ID)) continue;
                rec.Docks.Add(BoxOf(port.Item.WorldRect, OffsetOf(port.Item, offsets)));
            }
            return rec;
        }

        // Shallow copy of a placed-only OutpostRec so pending/ghost modules can be appended per frame without
        // re-reading game entities.
        public static OutpostRec CloneBase(OutpostRec placedBase) => new OutpostRec
        {
            Modules = new List<ModuleRec>(placedBase.Modules),
            OnSub = placedBase.OnSub,
            Docks = new List<Box>(placedBase.Docks),
            PendingGapIds = new HashSet<int>(),
        };

        // Finds a target gap (already offset by its parent's TemporaryMoveOffset) and its touching hull on the parent.
        public static bool TryFindTargetGap(OutpostRec rec, int targetGapId, out int? parentModuleIndex,
            out Box targetGapBox, out Box? parentHullBox)
        {
            foreach (ModuleRec module in rec.Modules)
            {
                Ent gap = null;
                foreach (Ent e in module.Entities)
                {
                    if (e.Kind == EntKind.Gap && e.Id == targetGapId) { gap = e; break; }
                }
                if (gap == null) continue;
                parentModuleIndex = module.Index;
                targetGapBox = gap.Rect;
                parentHullBox = PairRules.NearestTouchingHull(
                    module.Entities.Where(e => e.Kind == EntKind.Hull).Select(e => e.Rect),
                    gap.Rect);
                return true;
            }
            parentModuleIndex = null;
            targetGapBox = default;
            parentHullBox = null;
            return false;
        }

        // True when the item prefab's XML defines a DockingPort component (fallback if a module XML omits <DockingPort>).
        public static bool IsDockingPortItem(string identifier)
        {
            if (string.IsNullOrEmpty(identifier)) return false;
            if (!ItemPrefab.Prefabs.TryGet(identifier.ToIdentifier(), out ItemPrefab prefab) || prefab?.ConfigElement == null)
            {
                return false;
            }
            foreach (var child in prefab.ConfigElement.Elements())
            {
                if (string.Equals(child.Name.LocalName, "DockingPort", StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }

        static Vector2 OffsetOf(MapEntity entity, Dictionary<int, Vector2> offsets) =>
            offsets != null && offsets.TryGetValue(entity.ID, out Vector2 offset) ? offset : Vector2.Zero;

        // WorldRect: X = left, Y = top (y up).
        public static Box BoxOf(Rectangle r, Vector2 o) => new Box(r.X + o.X, r.Y - r.Height + o.Y, r.X + r.Width + o.X, r.Y + o.Y);

        static void Add(List<Ent> list, MapEntity entity, Dictionary<int, Vector2> offsets)
        {
            Vector2 offset = OffsetOf(entity, offsets);
            if (entity is Hull)
            {
                list.Add(new Ent
                {
                    Id = entity.ID,
                    Kind = EntKind.Hull,
                    Rect = BoxOf(entity.WorldRect, offset),
                    Runtime = !entity.ShouldBeSaved,
                });
            }
            else if (entity is Gap gap)
            {
                var ent = new Ent
                {
                    Id = gap.ID,
                    Kind = EntKind.Gap,
                    Rect = BoxOf(gap.WorldRect, offset),
                    Horizontal = gap.IsHorizontal,
                    Disabled = gap.IsDisabled,
                };
                foreach (MapEntity linked in gap.linkedTo) ent.LinkedTo.Add(linked.ID);
                Door door = gap.ConnectedDoor;
                if (door != null)
                {
                    ent.Door = new DoorRec
                    {
                        UseBetweenModules = door.UseBetweenOutpostModules,
                        ItemRect = BoxOf(door.Item.WorldRect, OffsetOf(door.Item, offsets)),
                    };
                }
                list.Add(ent);
            }
        }
    }
}
