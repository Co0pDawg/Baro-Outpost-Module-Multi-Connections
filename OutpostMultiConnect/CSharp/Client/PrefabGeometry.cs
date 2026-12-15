// Builder only: pure geometry reader and positioning for not-yet-built (pending / placement ghost) modules.
// Reads hull, gap, door and docking-port rects from a module prefab's XML (OutpostInfo.SubmarineElement) and shifts
// them into the prefab's GapPositionInfo.Rect coordinates using the single fixed offset between a GapPositionInfo
// and the XML Gap of the same GapId (no DLC centring recomputed).
// No game types here, so tests/csharp compiles this file on its own.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Xml.Linq;

namespace OutpostMultiConnect
{
    public readonly struct PrefabGap
    {
        public readonly int GapId;
        public readonly Box Rect;
        public readonly bool Horizontal;
        public readonly int Position;

        public PrefabGap(int gapId, Box rect, bool horizontal, int position)
        {
            GapId = gapId;
            Rect = rect;
            Horizontal = horizontal;
            Position = position;
        }
    }

    public sealed class PrefabDoorway
    {
        public int GapId;
        public Box Rect;
        public bool Horizontal;
        public int Position;
        public DoorRec Door;
    }

    public sealed class PrefabData
    {
        public string Name;
        public List<string> Flags = new List<string>();
        public List<Box> Hulls = new List<Box>();
        public List<PrefabDoorway> Doorways = new List<PrefabDoorway>();
        public List<Box> Docks = new List<Box>();
    }

    public sealed class RawXmlGeometry
    {
        public List<Box> Hulls = new List<Box>();
        public Dictionary<int, (Box Rect, bool Horizontal)> Gaps = new Dictionary<int, (Box, bool)>();
        public Dictionary<int, DoorRec> DoorsByGapId = new Dictionary<int, DoorRec>();
        public List<Box> Docks = new List<Box>();
    }

    public static class PrefabGeometry
    {
        // Synthetic IDs for pending/ghost entities: above ushort.MaxValue so they never clash with game IDs and
        // always sort after them, matching the order at load when newly built modules receive the highest IDs.
        public const int FirstSyntheticId = 1_000_000;

        public static bool TryParseRect(string text, out Box box)
        {
            box = default;
            if (string.IsNullOrWhiteSpace(text)) return false;
            string[] parts = text.Split(',');
            if (parts.Length != 4) return false;
            if (!double.TryParse(parts[0].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out double x)
                || !double.TryParse(parts[1].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out double y)
                || !double.TryParse(parts[2].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out double w)
                || !double.TryParse(parts[3].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out double h))
            {
                return false;
            }
            if (w <= 0 || h <= 0) return false;
            // Barotrauma XML rects: X = left, Y = top (y up).
            box = new Box(x, y - h, x + w, y);
            return true;
        }

        static string Attr(XElement el, string name)
        {
            foreach (XAttribute a in el.Attributes())
            {
                if (string.Equals(a.Name.LocalName, name, StringComparison.OrdinalIgnoreCase)) return a.Value;
            }
            return null;
        }

        static XElement Child(XElement el, string name)
        {
            foreach (XElement c in el.Elements())
            {
                if (string.Equals(c.Name.LocalName, name, StringComparison.OrdinalIgnoreCase)) return c;
            }
            return null;
        }

        static bool ParseBool(string text, bool fallback)
        {
            if (string.IsNullOrWhiteSpace(text)) return fallback;
            return bool.TryParse(text.Trim(), out bool v) ? v : fallback;
        }

        static Box Shift(Box b, double dx, double dy) => new Box(b.L + dx, b.B + dy, b.R + dx, b.T + dy);

        // Reads raw Hull, Gap, Door and DockingPort rects directly from a module's SubmarineElement XML.
        public static RawXmlGeometry ReadRawXml(XElement submarineElement, Func<string, bool> isDockingPortItem = null)
        {
            var raw = new RawXmlGeometry();
            if (submarineElement == null) return raw;
            foreach (XElement el in submarineElement.Elements())
            {
                string kind = el.Name.LocalName;
                if (string.Equals(kind, "Hull", StringComparison.OrdinalIgnoreCase))
                {
                    if (TryParseRect(Attr(el, "rect"), out Box rect)) raw.Hulls.Add(rect);
                }
                else if (string.Equals(kind, "Gap", StringComparison.OrdinalIgnoreCase))
                {
                    if (int.TryParse(Attr(el, "id"), NumberStyles.Integer, CultureInfo.InvariantCulture, out int id)
                        && TryParseRect(Attr(el, "rect"), out Box rect))
                    {
                        bool horizontal = ParseBool(Attr(el, "horizontal"), rect.R - rect.L < rect.T - rect.B);
                        raw.Gaps[id] = (rect, horizontal);
                    }
                }
                else if (string.Equals(kind, "Item", StringComparison.OrdinalIgnoreCase))
                {
                    if (!TryParseRect(Attr(el, "rect"), out Box rect)) continue;
                    string identifier = Attr(el, "identifier");
                    bool isDock = Child(el, "DockingPort") != null
                        || (isDockingPortItem != null && !string.IsNullOrEmpty(identifier) && isDockingPortItem(identifier));
                    if (isDock) raw.Docks.Add(rect);

                    XElement doorEl = Child(el, "Door");
                    if (doorEl != null)
                    {
                        bool useBetween = ParseBool(Attr(doorEl, "usebetweenoutpostmodules"), true);
                        string linkedText = Attr(el, "linked");
                        if (!string.IsNullOrWhiteSpace(linkedText))
                        {
                            foreach (string part in linkedText.Split(','))
                            {
                                if (int.TryParse(part.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out int gapId))
                                {
                                    raw.DoorsByGapId[gapId] = new DoorRec { UseBetweenModules = useBetween, ItemRect = rect };
                                }
                            }
                        }
                    }
                }
            }
            return raw;
        }

        // Reads prefab geometry once from OutpostInfo.SubmarineElement and shifts XML rects into GapPositionInfo.Rect
        // coordinates by comparing one prefabGaps entry with the XML Gap of the same GapId.
        public static PrefabData Read(XElement submarineElement, IReadOnlyList<PrefabGap> prefabGaps, string name,
            IEnumerable<string> flags, Func<string, bool> isDockingPortItem = null)
        {
            var data = new PrefabData
            {
                Name = name ?? "?",
                Flags = flags != null ? flags.Where(f => !string.IsNullOrEmpty(f)).ToList() : new List<string>(),
            };
            RawXmlGeometry raw = ReadRawXml(submarineElement, isDockingPortItem);
            double shiftX = 0, shiftY = 0;
            if (prefabGaps != null)
            {
                foreach (PrefabGap g in prefabGaps)
                {
                    if (raw.Gaps.TryGetValue(g.GapId, out var xmlGap))
                    {
                        shiftX = g.Rect.L - xmlGap.Rect.L;
                        shiftY = g.Rect.T - xmlGap.Rect.T;
                        break;
                    }
                }
            }
            foreach (Box h in raw.Hulls) data.Hulls.Add(Shift(h, shiftX, shiftY));
            foreach (Box d in raw.Docks) data.Docks.Add(Shift(d, shiftX, shiftY));
            if (prefabGaps != null)
            {
                foreach (PrefabGap g in prefabGaps)
                {
                    DoorRec door = null;
                    if (raw.DoorsByGapId.TryGetValue(g.GapId, out DoorRec xmlDoor))
                    {
                        door = new DoorRec
                        {
                            UseBetweenModules = xmlDoor.UseBetweenModules,
                            ItemRect = Shift(xmlDoor.ItemRect, shiftX, shiftY),
                        };
                    }
                    data.Doorways.Add(new PrefabDoorway
                    {
                        GapId = g.GapId,
                        Rect = g.Rect,
                        Horizontal = g.Horizontal,
                        Position = g.Position,
                        Door = door,
                    });
                }
            }
            return data;
        }

        // Builds a positioned ModuleRec (plus shifted docking ports and a prefab GapId -> synthetic entity ID map)
        // for a pending or ghost module attached at targetGapBox with signed hallwayLength (Right/Top >= 0,
        // Left/Bottom <= 0). Adds a synthetic parent-link hallway hull to HallwayEntities when outward length > 0.
        public static ModuleRec BuildModuleRec(PrefabData prefab, int moduleIndex, int? parentModuleIndex,
            Box targetGapBox, Box? parentHullBox, int targetGapId, int thisGapId, int sideToAttachTo,
            double hallwayLength, ref int nextEntityId, out List<Box> worldDocks,
            out Dictionary<int, int> prefabGapToSyntheticId)
        {
            worldDocks = new List<Box>();
            prefabGapToSyntheticId = new Dictionary<int, int>();
            if (prefab == null) return null;
            PrefabDoorway attached = prefab.Doorways.FirstOrDefault(d => d.GapId == thisGapId);
            if (attached == null) return null;

            bool horizontal = sideToAttachTo == 1 || sideToAttachTo == 2;
            if (!horizontal && sideToAttachTo != 4 && sideToAttachTo != 8) return null;
            double wantX = targetGapBox.CX + (horizontal ? hallwayLength : 0);
            double wantY = targetGapBox.CY + (horizontal ? 0 : hallwayLength);
            double dx = wantX - attached.Rect.CX;
            double dy = wantY - attached.Rect.CY;

            var module = new ModuleRec
            {
                Index = moduleIndex,
                Name = prefab.Name ?? "?",
                Flags = new List<string>(prefab.Flags),
                IsPending = true,
                ParentModuleIndex = parentModuleIndex,
                SideToAttachTo = sideToAttachTo,
                PreviousGapId = targetGapId,
            };
            var worldHulls = new List<Box>(prefab.Hulls.Count);
            foreach (Box h in prefab.Hulls)
            {
                Box shifted = Shift(h, dx, dy);
                worldHulls.Add(shifted);
                module.Entities.Add(new Ent { Id = nextEntityId++, Kind = EntKind.Hull, Rect = shifted });
            }
            Ent attachedEnt = null;
            foreach (PrefabDoorway d in prefab.Doorways)
            {
                int id = nextEntityId++;
                prefabGapToSyntheticId[d.GapId] = id;
                var ent = new Ent
                {
                    Id = id,
                    Kind = EntKind.Gap,
                    Rect = Shift(d.Rect, dx, dy),
                    Horizontal = d.Horizontal,
                    Disabled = true,
                    Door = d.Door == null ? null : new DoorRec
                    {
                        UseBetweenModules = d.Door.UseBetweenModules,
                        ItemRect = Shift(d.Door.ItemRect, dx, dy),
                    },
                };
                module.Entities.Add(ent);
                if (d.GapId == thisGapId)
                {
                    module.ThisGapId = id;
                    attachedEnt = ent;
                }
            }
            foreach (Box dock in prefab.Docks) worldDocks.Add(Shift(dock, dx, dy));

            double outward = PairRules.OutwardHallwayLength(sideToAttachTo, hallwayLength);
            if (outward > 0.001 && attachedEnt != null)
            {
                Box cHull = PairRules.NearestTouchingHull(worldHulls, attachedEnt.Rect, out _) ?? attachedEnt.Rect;
                Box pHull = parentHullBox ?? targetGapBox;
                Box? hallBox = ParentHallwayBox(sideToAttachTo, pHull, cHull, targetGapBox, attachedEnt.Rect);
                if (hallBox.HasValue)
                {
                    module.HallwayEntities.Add(new Ent { Id = nextEntityId++, Kind = EntKind.Hull, Rect = hallBox.Value });
                }
            }
            return module;
        }

        static Box? ParentHallwayBox(int sideToAttachTo, Box pHull, Box cHull, Box targetGap, Box attachedGap)
        {
            double l, b, r, t;
            switch (sideToAttachTo)
            {
                case 1: // Right: parent on left, child on right
                    l = pHull.R;
                    r = cHull.L;
                    b = Math.Min(targetGap.B, attachedGap.B);
                    t = Math.Max(targetGap.T, attachedGap.T);
                    break;
                case 2: // Left: child on left, parent on right
                    l = cHull.R;
                    r = pHull.L;
                    b = Math.Min(targetGap.B, attachedGap.B);
                    t = Math.Max(targetGap.T, attachedGap.T);
                    break;
                case 4: // Top: parent below, child above
                    l = Math.Min(targetGap.L, attachedGap.L);
                    r = Math.Max(targetGap.R, attachedGap.R);
                    b = pHull.T;
                    t = cHull.B;
                    break;
                case 8: // Bottom: child below, parent above
                    l = Math.Min(targetGap.L, attachedGap.L);
                    r = Math.Max(targetGap.R, attachedGap.R);
                    b = cHull.T;
                    t = pHull.B;
                    break;
                default:
                    return null;
            }
            if (r <= l || t <= b) return null;
            return new Box(l, b, r, t);
        }
    }
}
