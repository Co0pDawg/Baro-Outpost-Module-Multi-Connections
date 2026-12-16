// Side-link pair rules for the builder screen: a C# port of the pure geometry in Lua/Autorun/init.lua.
//
// THE LUA FILE IS THE REFERENCE. init.lua decides which doorways the mod connects when the outpost loads; this
// file only shows that decision on the builder map and snaps a moved module. The two must change together: same
// constants, same rules, same reason wording. Function names follow the Lua ones (own_hull -> OwnHull).
//
// No game types here (plain records in, plain records out), so tests/csharp compiles this file on its own.
// Rects are left, bottom, right, top with y up, as in the Lua.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace OutpostMultiConnect
{
    public readonly struct Box
    {
        public readonly double L, B, R, T;

        public Box(double l, double b, double r, double t) { L = l; B = b; R = r; T = t; }

        public double CX => (L + R) / 2;
        public double CY => (B + T) / 2;
    }

    // Builder only: a rectangle on the screen in pixels, as the GUI has it (x right, y down, X and Y the top left).
    public readonly struct ScreenRect
    {
        public readonly int X, Y, W, H;

        public ScreenRect(int x, int y, int w, int h) { X = x; Y = y; W = w; H = h; }

        public int Right => X + W;
        public int Bottom => Y + H;

        public override string ToString() => $"({X}, {Y}, {W} x {H})";
    }

    public enum EntKind { Hull, Gap }

    public sealed class DoorRec
    {
        public bool UseBetweenModules = true;
        public Box ItemRect;
    }

    // A hull or a gap. LinkedTo holds the IDs of the gap's linked entities.
    public sealed class Ent
    {
        public int Id;
        public EntKind Kind;
        public Box Rect;
        public bool Horizontal;
        public bool Disabled;
        public DoorRec Door;
        public List<int> LinkedTo = new List<int>();
        // A hull the game makes while running and never saves, such as at a docking port with a submarine docked.
        public bool Runtime;
    }

    public sealed class ModuleRec
    {
        public int Index;
        public string Name;
        public List<string> Flags = new List<string>();
        public List<Ent> Entities = new List<Ent>();
        public List<Ent> HallwayEntities = new List<Ent>();
        public int? ThisGapId, PreviousGapId;
        // Builder only: true for pending modules and the placement ghost (not yet built).
        public bool IsPending;
        public int? ParentModuleIndex;
        public int SideToAttachTo;
    }

    // What the adapter reads from the game: the modules, every hull and gap on the outpost (owned or not) and the
    // docking port items.
    public sealed class OutpostRec
    {
        public List<ModuleRec> Modules = new List<ModuleRec>();
        public List<Ent> OnSub = new List<Ent>();
        public List<Box> Docks = new List<Box>();
        // Builder only: doorways a queued (pending) module will attach to. They count as used.
        public HashSet<int> PendingGapIds = new HashSet<int>();
    }

    public sealed class Doorway
    {
        public Ent Gap;
        public ModuleRec Module;
        public Ent Hull;
    }

    public sealed class Pair
    {
        public Doorway A, B;
        public bool Horizontal;
        public double Distance, Offset, Misalign, Spacing;
        public Box? Corridor;
        public HashSet<int> Hallway;
        public int? OrphanGap;
        public string Reason;
        public bool OffsetOnly; // the offset is the only reason this pair is a near miss
    }

    public sealed class Snap
    {
        public Pair Pair;
        public double Dx, Dy, Amount;
        public string Direction;
        public ModuleRec Other;
    }

    public static class PairRules
    {
        public const double MAX_HULL_DISTANCE = 600;
        public const double MIN_HULL_DISTANCE = 32;
        public const double MAX_GAP_SPACING = MAX_HULL_DISTANCE + 128;
        public const double MAX_MISALIGN = 4;
        public const double NEAR_MISALIGN = 64;
        public const string OPT_OUT_FLAG = "nomulticonnect";
        // Builder only (not in the Lua): the largest offset a release snaps away, and the smallest worth snapping.
        public const double SNAP_RANGE = 24;
        public const double SNAP_MIN = 0.5;
        // The builder's own clamp on a parent-link hallway's length.
        public const double MAX_HALLWAY_LENGTH = 2500;

        // View: what find_pairs reads (Lua outpost_view).
        public sealed class View
        {
            public List<ModuleRec> Modules;
            public HashSet<int> Owned = new HashSet<int>();
            public List<Ent> SideHulls = new List<Ent>();
            public HashSet<int> SideIds = new HashSet<int>();
            public List<Ent> SideGaps = new List<Ent>();
            public List<Box> Docks;
            public HashSet<int> PendingGapIds = new HashSet<int>();
        }

        public static View OutpostView(OutpostRec outpost)
        {
            var view = new View { Modules = outpost.Modules, Docks = outpost.Docks, PendingGapIds = outpost.PendingGapIds };
            foreach (var module in outpost.Modules)
            {
                foreach (var e in module.Entities) view.Owned.Add(e.Id);
                foreach (var e in module.HallwayEntities) view.Owned.Add(e.Id);
            }
            foreach (var e in outpost.OnSub)
            {
                if (view.Owned.Contains(e.Id)) continue;
                if (e.Kind == EntKind.Hull)
                {
                    view.SideHulls.Add(e);
                    view.SideIds.Add(e.Id);
                }
                else
                {
                    view.SideGaps.Add(e);
                }
            }
            return view;
        }

        static bool Touches(Box a, Box b, double slack) =>
            a.L - slack <= b.R && b.L - slack <= a.R && a.B - slack <= b.T && b.B - slack <= a.T;

        static bool Contains(Box e, double x, double y, bool inclusive)
        {
            if (inclusive) return x >= e.L && x <= e.R && y >= e.B && y <= e.T;
            return x > e.L && x < e.R && y > e.B && y < e.T;
        }

        static bool Overlaps(Box a, Box o) => o.L < a.R && a.L < o.R && o.B < a.T && a.B < o.T;

        // Builder only: the hull touching gapRect (within 3 px) whose centre is nearest gapRect's centre (same rule as
        // OwnHull).
        public static Box? NearestTouchingHull(IEnumerable<Box> hulls, Box gapRect)
        {
            Box? best = null;
            double bestD = 0;
            foreach (var h in hulls)
            {
                if (!Touches(gapRect, h, 3)) continue;
                double d = Math.Pow(h.CX - gapRect.CX, 2) + Math.Pow(h.CY - gapRect.CY, 2);
                if (best == null || d < bestD) { best = h; bestD = d; }
            }
            return best;
        }

        // The module's hull that touches the gap and is nearest its centre, and how many of its hulls touch it.
        static Ent OwnHull(ModuleRec module, Ent gap, out int n)
        {
            Ent best = null;
            double bestD = 0;
            n = 0;
            foreach (var e in module.Entities)
            {
                if (e.Kind != EntKind.Hull || !Touches(gap.Rect, e.Rect, 3)) continue;
                n++;
                double d = Math.Pow(e.Rect.CX - gap.Rect.CX, 2) + Math.Pow(e.Rect.CY - gap.Rect.CY, 2);
                if (best == null || d < bestD) { best = e; bestD = d; }
            }
            return best;
        }

        static bool IsAtDockingPort(View view, DoorRec door)
        {
            foreach (var port in view.Docks)
            {
                if (Contains(port, door.ItemRect.CX, door.ItemRect.CY, false)) return true;
            }
            return false;
        }

        static HashSet<int> SideHullsAt(View view, Ent gap)
        {
            var r = gap.Rect;
            var probes = gap.Horizontal
                ? new[] { (r.L - 1, r.CY), (r.R + 1, r.CY) }
                : new[] { (r.CX, r.T + 1), (r.CX, r.B - 1) };
            var found = new HashSet<int>();
            foreach (int id in gap.LinkedTo)
            {
                if (view.SideIds.Contains(id)) found.Add(id);
            }
            foreach (var hull in view.SideHulls)
            {
                foreach (var (x, y) in probes)
                {
                    if (Contains(hull.Rect, x, y, true)) found.Add(hull.Id);
                }
            }
            return found;
        }

        // True when the gap opens onto a side hallway (a hull no module owns), by the Lua side_hulls_at test. Runtime
        // hulls are not side hallways: the Lua leaves them out of its hallway clusters too.
        public static bool IsSideLinked(View view, Ent gap)
        {
            var at = SideHullsAt(view, gap);
            return view.SideHulls.Any(hull => !hull.Runtime && at.Contains(hull.Id));
        }

        static HashSet<int> HallwayOf(View view, IEnumerable<int> ids)
        {
            var result = new HashSet<int>(ids);
            bool changed = true;
            while (changed)
            {
                changed = false;
                foreach (var gap in view.SideGaps)
                {
                    if (gap.Disabled) continue;
                    var linked = gap.LinkedTo.Where(view.SideIds.Contains).ToList();
                    if (linked.Count == 2 && result.Contains(linked[0]) != result.Contains(linked[1]))
                    {
                        result.Add(linked[0]);
                        result.Add(linked[1]);
                        changed = true;
                    }
                }
            }
            return result;
        }

        static bool IsOptedOut(ModuleRec module) =>
            module.Flags.Any(f => string.Equals(f, OPT_OUT_FLAG, StringComparison.OrdinalIgnoreCase));

        public static List<Doorway> UnusedDoorways(View view)
        {
            var used = new HashSet<int>(view.PendingGapIds); // empty at load: the Lua never sees pending modules
            foreach (var module in view.Modules)
            {
                if (module.ThisGapId.HasValue) used.Add(module.ThisGapId.Value);
                if (module.PreviousGapId.HasValue) used.Add(module.PreviousGapId.Value);
            }
            var list = new List<Doorway>();
            foreach (var module in view.Modules)
            {
                if (IsOptedOut(module)) continue;
                foreach (var e in module.Entities)
                {
                    if (e.Kind != EntKind.Gap || used.Contains(e.Id)) continue;
                    var hull = OwnHull(module, e, out int n);
                    var door = e.Door;
                    if (n == 1 && (door == null || (door.UseBetweenModules && !IsAtDockingPort(view, door))))
                    {
                        list.Add(new Doorway { Gap = e, Module = module, Hull = hull });
                    }
                }
            }
            return list;
        }

        static Pair Measure(Doorway x, Doorway y)
        {
            if (x.Module.Index == y.Module.Index || x.Gap.Horizontal != y.Gap.Horizontal) return null;
            bool horizontal = x.Gap.Horizontal;
            Doorway a = x, b = y;
            if ((horizontal && x.Gap.Rect.CX > y.Gap.Rect.CX) || (!horizontal && x.Gap.Rect.CY > y.Gap.Rect.CY))
            {
                a = y;
                b = x;
            }
            var pair = new Pair { A = a, B = b, Horizontal = horizontal };
            Box ag = a.Gap.Rect, bg = b.Gap.Rect, ah = a.Hull.Rect, bh = b.Hull.Rect;
            bool faces;
            if (horizontal)
            {
                pair.Distance = bh.L - ah.R;
                pair.Offset = bg.CY - ag.CY;
                pair.Spacing = bg.CX - ag.CX;
                faces = ag.CX > ah.CX && bg.CX < bh.CX;
            }
            else
            {
                pair.Distance = bh.B - ah.T;
                pair.Offset = bg.CX - ag.CX;
                pair.Spacing = bg.CY - ag.CY;
                faces = ag.CY > ah.CY && bg.CY < bh.CY;
            }
            if (!faces) return null;
            pair.Misalign = Math.Abs(pair.Offset);
            return pair;
        }

        static Box? CorridorOf(Pair pair)
        {
            Box a = pair.A.Gap.Rect, b = pair.B.Gap.Rect;
            double l, bo, r, t;
            if (pair.Horizontal)
            {
                l = Math.Min(a.R, b.L);
                r = Math.Max(a.R, b.L);
                bo = Math.Max(a.B, b.B);
                t = Math.Min(a.T, b.T);
            }
            else
            {
                bo = Math.Min(a.T, b.B);
                t = Math.Max(a.T, b.B);
                l = Math.Max(a.L, b.L);
                r = Math.Min(a.R, b.R);
            }
            l += 2;
            bo += 2;
            r -= 2;
            t -= 2;
            if (l >= r || bo >= t) return null;
            return new Box(l, bo, r, t);
        }

        static bool IsCorridorBlocked(View view, Pair pair, Box? rect, HashSet<int> ownHallway)
        {
            if (rect == null) return false;
            var c = rect.Value;
            foreach (var module in view.Modules)
            {
                foreach (var e in module.Entities.Concat(module.HallwayEntities))
                {
                    if (e.Kind == EntKind.Hull && e.Id != pair.A.Hull.Id && e.Id != pair.B.Hull.Id && Overlaps(c, e.Rect))
                    {
                        return true;
                    }
                }
            }
            foreach (var hull in view.SideHulls)
            {
                if (!ownHallway.Contains(hull.Id) && Overlaps(c, hull.Rect)) return true;
            }
            return false;
        }

        // Lua string.format("%.0f"): round half to even, invariant digits.
        static string F0(double v) => Math.Round(v, MidpointRounding.ToEven).ToString("0", CultureInfo.InvariantCulture);

        static string OffsetReason(Pair pair)
        {
            string direction = pair.Horizontal ? (pair.Offset > 0 ? "down" : "up") : (pair.Offset > 0 ? "left" : "right");
            return $"offset {F0(pair.Misalign)} px: move {pair.B.Module.Name} {F0(pair.Misalign)} px {direction}";
        }

        static string TooCloseReason(Pair pair)
        {
            double needed = MIN_HULL_DISTANCE + 1 - pair.Distance;
            return $"too close ({F0(pair.Distance)} px, needs > {F0(MIN_HULL_DISTANCE)}): move {pair.B.Module.Name} "
                + $"{F0(needed)} px {(pair.Horizontal ? "right" : "up")}";
        }

        static HashSet<int> ClassifyHallway(View view, Pair pair)
        {
            var atA = SideHullsAt(view, pair.A.Gap);
            var atB = SideHullsAt(view, pair.B.Gap);
            var hallA = HallwayOf(view, atA);
            if (atB.Any(hallA.Contains))
            {
                pair.Hallway = HallwayOf(view, hallA);
                return pair.Hallway;
            }
            if (atA.Count > 0) pair.OrphanGap = pair.A.Gap.Id;
            else if (atB.Count > 0) pair.OrphanGap = pair.B.Gap.Id;
            return HallwayOf(view, atA.Concat(atB));
        }

        static int Rank(Pair pair) => pair.Hallway != null ? 0 : pair.OrphanGap != null ? 1 : 2;

        // Accepted pairs (each doorway in one pair at most) and near misses, as the Lua find_pairs.
        public static (List<Pair> accepted, List<Pair> near) FindPairs(View view)
        {
            var doorways = UnusedDoorways(view);
            var candidates = new List<Pair>();
            var near = new List<Pair>();
            for (int i = 0; i < doorways.Count; i++)
            {
                for (int j = i + 1; j < doorways.Count; j++)
                {
                    var pair = Measure(doorways[i], doorways[j]);
                    if (pair == null || pair.Distance > MAX_HULL_DISTANCE || pair.Misalign > NEAR_MISALIGN) continue;
                    var ownHallway = ClassifyHallway(view, pair);
                    pair.Corridor = CorridorOf(pair);
                    var reasons = new List<string>();
                    if (pair.Misalign > MAX_MISALIGN) reasons.Add(OffsetReason(pair));
                    if (pair.Distance <= MIN_HULL_DISTANCE) reasons.Add(TooCloseReason(pair));
                    if (IsCorridorBlocked(view, pair, pair.Corridor, ownHallway)) reasons.Add("corridor blocked");
                    if (reasons.Count > 0)
                    {
                        pair.Reason = string.Join("; ", reasons);
                        pair.OffsetOnly = reasons.Count == 1 && pair.Misalign > MAX_MISALIGN;
                        near.Add(pair);
                    }
                    else if (pair.Spacing <= MAX_GAP_SPACING)
                    {
                        candidates.Add(pair);
                    }
                }
            }
            candidates = candidates.OrderBy(Rank).ThenBy(p => p.Distance + p.Misalign).ThenBy(p => p.A.Gap.Id).ToList();
            var taken = new HashSet<int>();
            var accepted = new List<Pair>();
            foreach (var pair in candidates)
            {
                if (taken.Contains(pair.A.Gap.Id) || taken.Contains(pair.B.Gap.Id)) continue;
                bool crossed = accepted.Any(other => other.Corridor != null && pair.Corridor != null
                    && Overlaps(pair.Corridor.Value, other.Corridor.Value));
                if (crossed)
                {
                    pair.Reason = "corridor blocked";
                    near.Add(pair);
                }
                else
                {
                    taken.Add(pair.A.Gap.Id);
                    taken.Add(pair.B.Gap.Id);
                    accepted.Add(pair);
                }
            }
            var listed = near.Where(p => !taken.Contains(p.A.Gap.Id) && !taken.Contains(p.B.Gap.Id)).ToList();
            return (accepted, listed);
        }

        // Builder only. The snap for a module released after a drag or placed: among pairs between a doorway on a
        // moving module and one on a non-moving module that are accepted, or a near miss for the offset alone, the one
        // with the smallest offset along the drag axis, above SNAP_MIN and at most range (SNAP_RANGE for placed
        // modules, NEAR_MISALIGN for new/pending modules). A pair that already has a side hallway, or an orphan
        // hallway at one doorway, may snap: the Lua checks every side hallway again on the next load and rebuilds it
        // if it no longer fits. Dx/Dy move the moving modules so that offset becomes 0. Null with whyNot when there is
        // none, when it would move the modules down and allowDown is false (placed-module drags do not re-run the
        // builder's own checks below a module), or when it would leave fewer accepted pairs than before (it breaks an
        // aligned pair).
        public static Snap FindSnap(View view, ISet<int> movingModules, bool dragAlongX, out string whyNot,
            double range = SNAP_RANGE, bool allowDown = false)
        {
            var (accepted, near) = FindPairs(view);
            Snap best = null;
            foreach (var pair in accepted.Concat(near.Where(p => p.OffsetOnly)))
            {
                if (pair.Spacing > MAX_GAP_SPACING) continue;
                bool aMoves = movingModules.Contains(pair.A.Module.Index);
                bool bMoves = movingModules.Contains(pair.B.Module.Index);
                if (aMoves == bMoves) continue;
                // A left-right pair is off across the passage in y, an up-down pair in x.
                bool offsetAlongX = !pair.Horizontal;
                if (offsetAlongX != dragAlongX) continue;
                if (pair.Misalign <= SNAP_MIN || pair.Misalign > range) continue;
                if (best != null && pair.Misalign >= best.Amount) continue;
                // Offset is b minus a: move b back by it, or a forward by it.
                double d = bMoves ? -pair.Offset : pair.Offset;
                best = new Snap
                {
                    Pair = pair,
                    Amount = pair.Misalign,
                    Dx = dragAlongX ? d : 0,
                    Dy = dragAlongX ? 0 : d,
                    Direction = dragAlongX ? (d > 0 ? "right" : "left") : (d > 0 ? "up" : "down"),
                    Other = bMoves ? pair.A.Module : pair.B.Module,
                };
            }
            if (best == null)
            {
                whyNot = $"no facing side doorway within {F0(range)} px along the drag axis";
                return null;
            }
            if (!allowDown && best.Dy < 0)
            {
                whyNot = "would move down";
                return null;
            }
            int after = FindPairs(Shifted(view, movingModules, best.Dx, best.Dy)).accepted.Count;
            if (after < accepted.Count)
            {
                whyNot = $"lining up with {best.Other.Name} would leave fewer connecting pairs ({accepted.Count} -> {after})";
                return null;
            }
            whyNot = null;
            return best;
        }

        // The view with the moving modules' own entities moved by (dx, dy). Placed modules' parent-link hallway
        // entities, side hallways and docking ports stay where they are; a pending module's synthetic parent-link
        // hallway moves with its parent when both move, or stretches/shrinks along its attach axis when only it moves.
        internal static View Shifted(View view, ISet<int> movingModules, double dx, double dy)
        {
            Box Move(Box b) => new Box(b.L + dx, b.B + dy, b.R + dx, b.T + dy);
            Ent MoveEnt(Ent e) => new Ent
            {
                Id = e.Id,
                Kind = e.Kind,
                Rect = Move(e.Rect),
                Horizontal = e.Horizontal,
                Disabled = e.Disabled,
                Door = e.Door == null ? null : new DoorRec { UseBetweenModules = e.Door.UseBetweenModules, ItemRect = Move(e.Door.ItemRect) },
                LinkedTo = e.LinkedTo,
            };
            List<Ent> ShiftPendingHallway(ModuleRec m)
            {
                if (m.HallwayEntities.Count == 0) return m.HallwayEntities;
                if (m.ParentModuleIndex.HasValue && movingModules.Contains(m.ParentModuleIndex.Value))
                {
                    return m.HallwayEntities.Select(MoveEnt).ToList();
                }
                var list = new List<Ent>();
                foreach (var e in m.HallwayEntities)
                {
                    Box r = e.Rect;
                    Box next = m.SideToAttachTo switch
                    {
                        1 => new Box(r.L, r.B, r.R + dx, r.T),
                        2 => new Box(r.L + dx, r.B, r.R, r.T),
                        4 => new Box(r.L, r.B, r.R, r.T + dy),
                        8 => new Box(r.L, r.B + dy, r.R, r.T),
                        _ => r,
                    };
                    if (next.R > next.L && next.T > next.B)
                    {
                        list.Add(new Ent { Id = e.Id, Kind = e.Kind, Rect = next, Horizontal = e.Horizontal, Disabled = e.Disabled, LinkedTo = e.LinkedTo });
                    }
                }
                return list;
            }
            ModuleRec MoveModule(ModuleRec m) => !movingModules.Contains(m.Index) ? m : new ModuleRec
            {
                Index = m.Index,
                Name = m.Name,
                Flags = m.Flags,
                Entities = m.Entities.Select(MoveEnt).ToList(),
                HallwayEntities = m.IsPending ? ShiftPendingHallway(m) : m.HallwayEntities,
                ThisGapId = m.ThisGapId,
                PreviousGapId = m.PreviousGapId,
                IsPending = m.IsPending,
                ParentModuleIndex = m.ParentModuleIndex,
                SideToAttachTo = m.SideToAttachTo,
            };
            return new View
            {
                Modules = view.Modules.Select(MoveModule).ToList(),
                Owned = view.Owned,
                SideHulls = view.SideHulls,
                SideIds = view.SideIds,
                SideGaps = view.SideGaps,
                Docks = view.Docks,
                PendingGapIds = view.PendingGapIds,
            };
        }

        // Builder only: where to draw a doorway square on its module's square, as a GUI RelativeOffset (the
        // offset of the square's centre from the module square's centre, as a fraction of the module square's
        // size; GUI y points down). gapX/gapY are the doorway rect's left and top in the module's own coordinates
        // (y up), whose origin the builder draws at the centre of the module's square. The doorway's centre is
        // (left + width / 2, top - height / 2); flipping y for the GUI and dividing each axis by the module's hull
        // bounds gives the fraction.
        public static (double x, double y) MarkerOffset(double gapX, double gapY, double gapWidth, double gapHeight,
            double boundsWidth, double boundsHeight)
        {
            double centreX = gapX + gapWidth / 2;
            double centreYUp = gapY - gapHeight / 2;
            return (centreX / boundsWidth, -centreYUp / boundsHeight);
        }

        // Builder only: the side hallway's strip on the builder map, between the two doorway boxes of a side-linked
        // pair. horizontal (the passage runs left-right): from the right edge of the left box to the left edge of
        // the right box; otherwise from the bottom edge of the upper box to the top edge of the lower one. Across the
        // passage it covers both boxes (the union of their spans), the full doorway width. Null when the boxes touch
        // or overlap along the passage, so there is no gap to draw.
        public static ScreenRect? HallwayStrip(ScreenRect a, ScreenRect b, bool horizontal)
        {
            if (horizontal)
            {
                bool aFirst = 2 * a.X + a.W <= 2 * b.X + b.W;
                int left = aFirst ? a.Right : b.Right, right = aFirst ? b.X : a.X;
                if (right <= left) return null;
                int top = Math.Min(a.Y, b.Y), bottom = Math.Max(a.Bottom, b.Bottom);
                return new ScreenRect(left, top, right - left, bottom - top);
            }
            else
            {
                bool aFirst = 2 * a.Y + a.H <= 2 * b.Y + b.H;
                int top = aFirst ? a.Bottom : b.Bottom, bottom = aFirst ? b.Y : a.Y;
                if (bottom <= top) return null;
                int left = Math.Min(a.X, b.X), right = Math.Max(a.Right, b.Right);
                return new ScreenRect(left, top, right - left, bottom - top);
            }
        }

        // Builder only: the hatch lines across a strip at 45 degrees (bottom left to top right on the screen), each
        // clipped to the strip: the points with x + y = k inside it, for k from X + Y + spacing in steps of spacing
        // while k < Right + Bottom. Each line runs from its lower-left end (x1, y1) to its upper-right end (x2, y2).
        public static List<(int x1, int y1, int x2, int y2)> HatchLines(ScreenRect strip, int spacing)
        {
            var lines = new List<(int, int, int, int)>();
            if (spacing <= 0 || strip.W <= 0 || strip.H <= 0) return lines;
            for (int k = strip.X + strip.Y + spacing; k < strip.Right + strip.Bottom; k += spacing)
            {
                int x1 = Math.Max(strip.X, k - strip.Bottom);
                int x2 = Math.Min(strip.Right, k - strip.Y);
                lines.Add((x1, k - x1, x2, k - x2));
            }
            return lines;
        }

        public static string SnapMessage(string movedModule, Snap snap) =>
            $"snapped {movedModule} {F0(snap.Amount)} px {snap.Direction} to line up with {snap.Other.Name}"
            + (snap.Pair?.Hallway != null ? " (its side hallway is rebuilt when the outpost next loads)" : "");

        // The parent-link hallway length the builder clamps to [0, MAX_HALLWAY_LENGTH], from the module's
        // ThisGapPosition (OutpostModuleInfo.GapPosition: Right 1, Left 2, Top 4, Bottom 8) and the two doorway
        // positions along the attach axis. NaN for any other position.
        public static double HallwayLength(int thisGapPosition, double thisGapAlongAxis, double previousGapAlongAxis)
        {
            double num = thisGapAlongAxis - previousGapAlongAxis;
            switch (thisGapPosition)
            {
                case 2:
                case 8:
                    return num;
                case 1:
                case 4:
                    return -num;
                default:
                    return double.NaN;
            }
        }

        public static bool IsHallwayLengthValid(double length) =>
            !double.IsNaN(length) && length >= -0.001 && length <= MAX_HALLWAY_LENGTH + 0.001;

        // Builder only: signed HallwayLength for a pending/new module (0..2500 when SideToAttachTo is Right 1 or
        // Top 4, -2500..0 when Left 2 or Bottom 8) turned into its outward distance from the parent gap.
        public static double OutwardHallwayLength(int sideToAttachTo, double signedLength)
        {
            switch (sideToAttachTo)
            {
                case 1:
                case 4:
                    return signedLength;
                case 2:
                case 8:
                    return -signedLength;
                default:
                    return double.NaN;
            }
        }

        public static bool IsPendingHallwayLengthValid(int sideToAttachTo, double signedLength) =>
            IsHallwayLengthValid(OutwardHallwayLength(sideToAttachTo, signedLength));

        // Builder only: the signed HallwayLength of the placement ghost, from the screen offset (y down) of its
        // attached doorway from the parent doorway, never inwards. It can be over MAX_HALLWAY_LENGTH: zoomed far out, the
        // builder lets the mouse go further than that.
        public static double GhostHallwayLength(int sideToAttachTo, double screenDx, double screenDy, double scale)
        {
            double length = (sideToAttachTo == 1 || sideToAttachTo == 2 ? screenDx : -screenDy) / scale;
            return sideToAttachTo == 1 || sideToAttachTo == 4 ? Math.Max(length, 0.0) : Math.Min(length, 0.0);
        }

        // Builder only: a move in the outpost (y up) as a move on the screen (y down), in whole pixels.
        public static (int x, int y) ScreenShift(double dx, double dy, double scale) =>
            ((int)Math.Round(dx * scale), (int)Math.Round(-dy * scale));

        // Builder only: true when a click is at the spot the preview was last worked out for. The preview's length is
        // read from whole screen pixels, so the two are only close.
        public const double HOVER_TOLERANCE = 3; // screen px
        public static bool IsHoveredSpot(double hoveredLength, double clickedLength, double scale) =>
            Math.Abs(hoveredLength - clickedLength) * scale <= HOVER_TOLERANCE;
    }
}
