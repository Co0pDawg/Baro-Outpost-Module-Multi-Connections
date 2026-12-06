using System.Collections.Generic;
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
        public static OutpostRec Read(Submarine sub)
        {
            var rec = new OutpostRec();
            var offsets = new Dictionary<int, Vector2>();
            foreach (PlacedModule module in sub.OutpostModules)
            {
                foreach (MapEntity entity in module.Entities) offsets[entity.ID] = module.TemporaryMoveOffset;
            }
            foreach (PlacedModule module in sub.OutpostModules)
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
                if (!hull.Removed && hull.Submarine == sub) Add(rec.OnSub, hull, null);
            }
            foreach (Gap gap in Gap.GapList)
            {
                if (!gap.Removed && gap.Submarine == sub) Add(rec.OnSub, gap, null);
            }
            foreach (DockingPort port in DockingPort.List)
            {
                if (port.Item != null) rec.Docks.Add(BoxOf(port.Item.WorldRect, OffsetOf(port.Item, offsets)));
            }
            return rec;
        }

        static Vector2 OffsetOf(MapEntity entity, Dictionary<int, Vector2> offsets) =>
            offsets != null && offsets.TryGetValue(entity.ID, out Vector2 offset) ? offset : Vector2.Zero;

        // WorldRect: X = left, Y = top (y up).
        static Box BoxOf(Rectangle r, Vector2 o) => new Box(r.X + o.X, r.Y - r.Height + o.Y, r.X + r.Width + o.X, r.Y + o.Y);

        static void Add(List<Ent> list, MapEntity entity, Dictionary<int, Vector2> offsets)
        {
            Vector2 offset = OffsetOf(entity, offsets);
            if (entity is Hull)
            {
                list.Add(new Ent { Id = entity.ID, Kind = EntKind.Hull, Rect = BoxOf(entity.WorldRect, offset) });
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
