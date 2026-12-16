// Tests for OutpostMultiConnect/CSharp/Client/PairRules.cs, run from the repo root:
//   dotnet run --project tests/csharp
// The pair-rule cases repeat the "Pair rules" section of tests/run_tests.lua with the same real fixture rects
// (Cooper's Research outpost, save-file IDs, left, bottom, right, top with y up), so the C# port must give the
// same accepted pairs and near misses as the Lua. The snap cases cover the builder-only snap, and the strip cases
// the side hallway strip drawn on the builder map.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Xml.Linq;
using OutpostMultiConnect;

static class Program
{
    static int passed, failed;

    static void Check(string name, bool condition, string detail = null)
    {
        if (condition) { passed++; return; }
        failed++;
        Console.WriteLine("FAIL " + name + (detail != null ? ": " + detail : ""));
    }

    static void Eq<T>(string name, T got, T want) =>
        Check(name, EqualityComparer<T>.Default.Equals(got, want), $"got {got}, want {want}");

    // Fixture world ------------------------------------------------------------------------------------------
    // Every hull and gap made here is on the outpost (as world.entities in the Lua tests).
    static OutpostRec world;

    static void NewWorld() => world = new OutpostRec();

    static Ent Hull(int id, double l, double b, double r, double t)
    {
        var e = new Ent { Id = id, Kind = EntKind.Hull, Rect = new Box(l, b, r, t) };
        world.OnSub.Add(e);
        return e;
    }

    static Ent Gap(int id, double l, double b, double r, double t, bool horizontal)
    {
        var e = new Ent { Id = id, Kind = EntKind.Gap, Rect = new Box(l, b, r, t), Horizontal = horizontal };
        world.OnSub.Add(e);
        return e;
    }

    // Real rects from the save: { ID, left, bottom, right, top }.
    static readonly double[] FARMING_HULL = { 4367, -1184, 823, 368, 1079 };
    static readonly double[] FARMING_GAP = { 4452, 343, 823, 377, 1031 };
    static readonly double[] CREW_HULL = { 3919, 528, 788, 1136, 1108 };
    static readonly double[] CREW_HULL_EAST = { 3918, 1136, 788, 2048, 1108 };
    static readonly double[] CREW_GAP = { 3776, 519, 820, 553, 1028 };
    static readonly double[] CREW_INTERNAL_GAP = { 3770, 1111, 820, 1145, 1028 };
    static readonly double[] ADMIN_HULL = { 3303, -241, -397, 191, -157 };
    static readonly double[] ADMIN_GAP = { 3158, -49, -190, 79, -141 };
    static readonly double[] MEDICAL_HULL = { 3550, -1152, -124, 192, 164 };
    static readonly double[] MEDICAL_GAP = { 3452, -32, -146, 96, -87 };

    static Ent Hull(double[] s, double dx = 0, double dy = 0, int? id = null) =>
        Hull(id ?? (int)s[0], s[1] + dx, s[2] + dy, s[3] + dx, s[4] + dy);

    static Ent Gap(double[] s, bool horizontal, double dx = 0, double dy = 0, int? id = null) =>
        Gap(id ?? (int)s[0], s[1] + dx, s[2] + dy, s[3] + dx, s[4] + dy, horizontal);

    static ModuleRec Module(int index, string name, IEnumerable<Ent> entities, params string[] flags)
    {
        var m = new ModuleRec { Index = index, Name = name, Entities = entities.ToList(), Flags = flags.ToList() };
        world.Modules.Add(m);
        return m;
    }

    sealed class FC { public ModuleRec Farming, Crew; public Ent FHull, FGap, CHull, CGap; }

    // Farming (module 7) left of Crew (module 5); crewDx/crewDy shift the Crew module.
    static FC FarmingCrew(double crewDx = 0, double crewDy = 0, double crewGapDx = 0, params string[] crewFlags)
    {
        NewWorld();
        var w = new FC { FHull = Hull(FARMING_HULL), FGap = Gap(FARMING_GAP, true) };
        w.CHull = Hull(CREW_HULL, crewDx, crewDy);
        w.CGap = Gap(CREW_GAP, true, crewDx + crewGapDx, crewDy);
        w.Farming = Module(7, "FarmingModule_01", new[] { w.FHull, w.FGap });
        w.Crew = Module(5, "CrewModule_02", new[] { w.CHull, w.CGap }, crewFlags);
        return w;
    }

    sealed class AM { public ModuleRec Admin, Medical; public Ent AGap, MGap; }

    static AM AdminMedical(double medicalDx = 0, double medicalDy = 0)
    {
        NewWorld();
        var w = new AM { AGap = Gap(ADMIN_GAP, false) };
        var aHull = Hull(ADMIN_HULL);
        var mHull = Hull(MEDICAL_HULL, medicalDx, medicalDy);
        w.MGap = Gap(MEDICAL_GAP, false, medicalDx, medicalDy);
        w.Admin = Module(3, "AdminModule_02L", new[] { aHull, w.AGap });
        w.Medical = Module(4, "MedicalModule_02", new[] { mHull, w.MGap });
        return w;
    }

    static (List<Pair> found, List<Pair> near) PairsOf() => PairRules.FindPairs(PairRules.OutpostView(world));

    static Snap SnapOf(bool dragAlongX, params int[] moving) =>
        PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int>(moving), dragAlongX, out _);

    static void Main()
    {
        PairRuleCases();
        SnapCases();
        HallwayStripCases();
        PendingAndGhostCases();
        Console.WriteLine($"{passed} passed, {failed} failed");
        Environment.Exit(failed == 0 ? 0 : 1);
    }

    static void PairRuleCases()
    {
        { // Farming/Crew in the save: 160 px apart, 3 px offset: accepted, left-right.
            FarmingCrew();
            var (found, near) = PairsOf();
            Eq("farming/crew: one pair", found.Count, 1);
            Eq("farming/crew: no near miss", near.Count, 0);
            var pair = found.FirstOrDefault();
            if (pair != null)
            {
                Eq("farming/crew: a is the left doorway (Farming)", pair.A.Gap.Id, 4452);
                Eq("farming/crew: b is Crew", pair.B.Gap.Id, 3776);
                Eq("farming/crew: horizontal", pair.Horizontal, true);
                Eq("farming/crew: hull distance", pair.Distance, 160.0);
                Eq("farming/crew: misalign", pair.Misalign, 3.0);
                Check("farming/crew: no hallway yet", pair.Hallway == null && pair.OrphanGap == null);
            }
        }
        { // Admin/Medical in the save: 33 px apart but 17 px offset: a near miss that says how to fix it.
            AdminMedical();
            var (found, near) = PairsOf();
            Eq("admin/medical: not accepted", found.Count, 0);
            Eq("admin/medical: one near miss", near.Count, 1);
            if (near.Count > 0)
            {
                Eq("admin/medical: up-down", near[0].Horizontal, false);
                Eq("admin/medical: hull distance", near[0].Distance, 33.0);
                Eq("admin/medical: reason", near[0].Reason, "offset 17 px: move MedicalModule_02 17 px left");
            }
        }
        { // Admin/Medical with Medical moved 17 px left (as the reason says): accepted, up-down.
            AdminMedical(-17);
            var (found, near) = PairsOf();
            Eq("aligned admin/medical: accepted", found.Count, 1);
            Eq("aligned admin/medical: no near miss", near.Count, 0);
            if (found.Count > 0)
            {
                Eq("aligned admin/medical: vertical", found[0].Horizontal, false);
                Eq("aligned admin/medical: a is the lower doorway (Admin)", found[0].A.Gap.Id, 3158);
                Eq("aligned admin/medical: distance", found[0].Distance, 33.0);
            }
        }
        { // Crew moved 140 px left: 20 px apart, too close for a hallway.
            FarmingCrew(-140);
            var (found, near) = PairsOf();
            Eq("20 px: not accepted", found.Count, 0);
            Eq("20 px: near miss", near.FirstOrDefault()?.Reason,
                "too close (20 px, needs > 32): move CrewModule_02 13 px right");
            AdminMedical(-17, -10);
            Eq("23 px up-down: near miss", PairsOf().near.FirstOrDefault()?.Reason,
                "too close (23 px, needs > 32): move MedicalModule_02 10 px up");
        }
        { // The 32 px boundary: at 32 px vanilla stretches the hulls, at 33 px it builds a hallway.
            FarmingCrew(-128);
            Eq("32 px: too close", PairsOf().near.FirstOrDefault()?.Reason,
                "too close (32 px, needs > 32): move CrewModule_02 1 px right");
            FarmingCrew(-127);
            Eq("33 px: accepted", PairsOf().found.Count, 1);
        }
        { // Crew moved 8 px up: 5 px offset, over the 4 px limit; 7 px up: 4 px, accepted.
            FarmingCrew(0, 8);
            var (found, near) = PairsOf();
            Eq("5 px offset: not accepted", found.Count, 0);
            Eq("5 px offset: near miss", near.FirstOrDefault()?.Reason, "offset 5 px: move CrewModule_02 5 px down");
            FarmingCrew(0, 7);
            Eq("4 px offset: accepted", PairsOf().found.Count, 1);
            FarmingCrew(0, 70);
            Eq("67 px offset: not even a near miss", PairsOf().near.Count, 0);
        }
        { // A far-side doorway level with Farming's: Crew's west hull alone with the real gap 3770 on its east edge,
          // moved 100 px left (inside every limit but the facing rule).
            NewWorld();
            Module(7, "FarmingModule_01", new[] { Hull(FARMING_HULL), Gap(FARMING_GAP, true) });
            Module(5, "CrewModule_02", new[] { Hull(CREW_HULL, -100), Gap(CREW_INTERNAL_GAP, true, -100) });
            var (found, near) = PairsOf();
            Eq("far-side doorway: no pair", found.Count, 0);
            Eq("far-side doorway: no near miss", near.Count, 0);
        }
        { // The 600 px limit: Crew 440 px right (600 px apart) connects, 441 px right does not.
            FarmingCrew(440);
            Eq("600 px: accepted", PairsOf().found.Count, 1);
            FarmingCrew(441);
            var (found, near) = PairsOf();
            Eq("601 px: no pair", found.Count, 0);
            Eq("601 px: no near miss", near.Count, 0);
        }
        { // Doorway centres more than 728 px apart along the passage are dropped; 676 px connects.
            FarmingCrew(400, 0, 200);
            var (found, near) = PairsOf();
            Eq("spacing 776 px: no pair", found.Count, 0);
            Eq("spacing 776 px: no near miss", near.Count, 0);
            FarmingCrew(400, 0, 100);
            Eq("spacing 676 px: accepted", PairsOf().found.Count, 1);
        }
        { // A near miss on a doorway already in an accepted pair is not listed (a second Crew doorway 10 px up).
            var w = FarmingCrew();
            w.Crew.Entities.Add(Gap(CREW_GAP, true, 0, 10, 3777));
            var (found, near) = PairsOf();
            Eq("stale near miss: pair kept", found.Count, 1);
            Eq("stale near miss: not listed", near.Count, 0);
        }
        { // Crew's real internal doorway (between its two hulls) is not an edge doorway.
            NewWorld();
            Module(7, "FarmingModule_01", new[] { Hull(FARMING_HULL), Gap(FARMING_GAP, true) });
            Module(5, "CrewModule_02", new[] { Hull(CREW_HULL), Hull(CREW_HULL_EAST), Gap(CREW_GAP, true),
                Gap(CREW_INTERNAL_GAP, true) });
            var ids = PairRules.UnusedDoorways(PairRules.OutpostView(world)).Select(d => d.Gap.Id).ToHashSet();
            Check("internal doorway excluded", !ids.Contains(3770));
            Check("edge doorways kept", ids.Contains(3776) && ids.Contains(4452));
        }
        { // Both doorways on one module.
            NewWorld();
            Module(7, "FarmingModule_01", new[] { Hull(FARMING_HULL), Gap(FARMING_GAP, true), Hull(CREW_HULL),
                Gap(CREW_GAP, true) });
            Module(5, "Empty", new Ent[0]);
            var (found, near) = PairsOf();
            Eq("same module: no pair", found.Count, 0);
            Eq("same module: no near miss", near.Count, 0);
        }
        { // A module flagged nomulticonnect is never side-connected.
            FarmingCrew(0, 0, 0, "NoMultiConnect");
            var (found, near) = PairsOf();
            Eq("opted out: no pair", found.Count, 0);
            Eq("opted out: no near miss", near.Count, 0);
        }
        { // A doorway already in a parent link is not reused.
            var w = FarmingCrew();
            w.Crew.PreviousGapId = w.CGap.Id;
            Eq("parent-link doorway: no pair", PairsOf().found.Count, 0);
        }
        { // A door marked not for use between modules is skipped.
            var w = FarmingCrew();
            w.FGap.Door = new DoorRec { UseBetweenModules = false, ItemRect = w.FGap.Rect };
            Eq("door not for modules: no pair", PairsOf().found.Count, 0);
        }
        { // A door inside a docking port item (the save's docking hatch is 128 x 112) is left alone.
            var w = FarmingCrew();
            w.FGap.Door = new DoorRec { ItemRect = w.FGap.Rect };
            Eq("door away from docking ports: pair", PairsOf().found.Count, 1);
            world.Docks.Add(new Box(296, 871, 424, 983));
            Eq("door at a docking port: no pair", PairsOf().found.Count, 0);
        }
        { // A hull of a third module in the corridor blocks the pair.
            FarmingCrew();
            Module(9, "StorageModule_01", new[] { Hull(9001, 400, 850, 480, 1000) });
            var (found, near) = PairsOf();
            Eq("module hull in corridor: no pair", found.Count, 0);
            Eq("module hull in corridor: near miss", near.FirstOrDefault()?.Reason, "corridor blocked");
        }
        { // A parent-link hallway hull in the corridor blocks the pair.
            var w = FarmingCrew();
            w.Crew.HallwayEntities.Add(Hull(9002, 400, 850, 480, 1000));
            Eq("parent hallway in corridor: no pair", PairsOf().found.Count, 0);
        }
        { // A side hallway (no module owns it) in the corridor but touching neither doorway blocks the pair.
            FarmingCrew();
            Hull(9003, 400, 850, 480, 1000);
            var (found, near) = PairsOf();
            Eq("side hallway in corridor: no pair", found.Count, 0);
            Eq("side hallway in corridor: near miss", near.FirstOrDefault()?.Reason, "corridor blocked");
        }
        { // One side hallway touching both doorways: the pair's own hallway, not a blocker.
            FarmingCrew();
            Hull(9004, 368, 830, 528, 1020);
            var found = PairsOf().found;
            Eq("existing hallway: pair kept", found.Count, 1);
            Check("existing hallway: marked", found.FirstOrDefault()?.Hallway?.Contains(9004) == true);
        }
        { // A two-hull side hallway joined by an enabled gap is one hallway; with that gap disabled it is not.
            FarmingCrew();
            var west = Hull(9005, 368, 830, 450, 1020);
            var east = Hull(9006, 450, 830, 528, 1020);
            var joint = Gap(9007, 445, 830, 455, 1020, true);
            joint.LinkedTo.Add(west.Id);
            joint.LinkedTo.Add(east.Id);
            var found = PairsOf().found;
            var hall = found.FirstOrDefault()?.Hallway;
            Check("two-hull hallway: one hallway", hall != null && hall.Contains(9005) && hall.Contains(9006));
            joint.Disabled = true;
            found = PairsOf().found;
            Check("two-hull hallway, joint disabled: not one hallway", found.Count > 0 && found[0].Hallway == null);
            Eq("two-hull hallway, joint disabled: orphan end", found.FirstOrDefault()?.OrphanGap, 4452);
        }
        { // A side hallway at one doorway only: an orphan.
            FarmingCrew();
            Hull(9008, 368, 830, 440, 1020);
            var found = PairsOf().found;
            Eq("orphan: pair listed", found.Count, 1);
            Eq("orphan: Farming end", found.FirstOrDefault()?.OrphanGap, 4452);
            Check("orphan: no hallway", found.Count > 0 && found[0].Hallway == null);
        }
        { // A docked submarine's hatch opens onto a hull the game never saves: not a side hallway.
            var w = FarmingCrew();
            var hull = Hull(9012, 368, 830, 440, 1020);
            var doorway = w.Farming.Entities.First(e => e.Id == 4452);
            Check("side hallway doorway: side linked", PairRules.IsSideLinked(PairRules.OutpostView(world), doorway));
            hull.Runtime = true;
            Check("docking hull doorway: not side linked", !PairRules.IsSideLinked(PairRules.OutpostView(world), doorway));
            doorway.LinkedTo.Add(hull.Id);
            Check("docking hull linked to a doorway: not side linked",
                !PairRules.IsSideLinked(PairRules.OutpostView(world), doorway));
        }
        { // One doorway in two candidates (a second Crew doorway 2 px above the first): kept once.
            var w = FarmingCrew();
            w.Crew.Entities.Add(Gap(CREW_GAP, true, 0, 2, 3777));
            Eq("shared doorway: one pair", PairsOf().found.Count, 1);
        }
        { // An existing hallway keeps its doorway even when a closer pair would take it.
            var w = FarmingCrew();
            var west = Hull(9009, 368, 900, 450, 1000);
            var east = Hull(9010, 450, 830, 528, 925);
            var joint = Gap(9011, 445, 900, 455, 925, true);
            joint.LinkedTo.Add(west.Id);
            joint.LinkedTo.Add(east.Id);
            w.Crew.Entities.Add(Gap(CREW_GAP, true, 0, 2, 3777));
            var found = PairsOf().found;
            Eq("hallway priority: one pair", found.Count, 1);
            Check("hallway priority: the kept pair is the existing hallway", found.FirstOrDefault()?.Hallway != null);
            Eq("hallway priority: the hallway's doorway", found.FirstOrDefault()?.B.Gap.Id, 3776);
        }
    }

    static void SnapCases()
    {
        { // The save's 17 px Admin/Medical near miss, Medical dragged along x: snaps 17 px left.
            AdminMedical();
            var snap = SnapOf(true, 4);
            Check("snap 17 px: found", snap != null);
            if (snap != null)
            {
                Eq("snap 17 px: dx", snap.Dx, -17.0);
                Eq("snap 17 px: dy", snap.Dy, 0.0);
                Eq("snap 17 px: message", PairRules.SnapMessage("MedicalModule_02", snap),
                    "snapped MedicalModule_02 17 px left to line up with AdminModule_02L");
            }
            var adminMoves = SnapOf(true, 3);
            Eq("snap 17 px, Admin moved instead: dx", adminMoves?.Dx, 17.0);
            Eq("snap 17 px, Admin moved instead: direction", adminMoves?.Direction, "right");
        }
        { // 20 px snaps; 30 px does not.
            AdminMedical(3);
            Eq("snap 20 px: dx", SnapOf(true, 4)?.Dx, -20.0);
            AdminMedical(13);
            Check("snap 30 px: none", SnapOf(true, 4) == null);
        }
        { // The offset lies across the drag axis: a drag along y cannot fix an x offset.
            AdminMedical();
            var view = PairRules.OutpostView(world);
            var snap = PairRules.FindSnap(view, new HashSet<int> { 4 }, false, out string whyNot);
            Check("snap across the drag axis: none", snap == null);
            Eq("snap across the drag axis: why", whyNot, "no facing side doorway within 24 px along the drag axis");
        }
        { // A parent-link doorway is never snapped.
            var w = AdminMedical();
            w.Medical.PreviousGapId = w.MGap.Id;
            Check("snap parent-link doorway: none", SnapOf(true, 4) == null);
        }
        { // An accepted pair 3 px off still snaps to 0: Crew dragged along y moves 3 px up.
            FarmingCrew();
            var snap = SnapOf(false, 5);
            Eq("snap accepted pair: dy", snap?.Dy, 3.0);
            Eq("snap accepted pair: direction", snap?.Direction, "up");
        }
        { // A connected pair (its side hallway is there) 3 px off snaps to 0; the hallway is checked on the next load.
            FarmingCrew();
            Hull(9004, 368, 830, 528, 1020);
            var snap = SnapOf(false, 5);
            Eq("snap connected pair: dy", snap?.Dy, 3.0);
            Check("snap connected pair: has its hallway", snap?.Pair.Hallway?.Contains(9004) == true);
            Eq("snap connected pair: message", snap == null ? null : PairRules.SnapMessage("CrewModule_02", snap),
                "snapped CrewModule_02 3 px up to line up with FarmingModule_01 "
                + "(its side hallway is rebuilt when the outpost next loads)");
        }
        { // Cooper's current save: Admin/Medical connected through hallway 5955, 3 px off; Medical dragged along x.
            NewWorld();
            Module(3, "AdminModule_02L", new[] { Hull(3687, -116, -781, 316, -541), Gap(3542, 76, -574, 204, -525, false) });
            Module(4, "MedicalModule_02", new[] { Hull(3934, -1041, -508, 303, -220), Gap(3836, 79, -530, 207, -471, false) });
            Hull(5955, 45, -541, 237, -508);
            var snap = SnapOf(true, 4);
            Eq("snap save admin/medical: dx", snap?.Dx, -3.0);
            Eq("snap save admin/medical: message", snap == null ? null : PairRules.SnapMessage("MedicalModule_02", snap),
                "snapped MedicalModule_02 3 px left to line up with AdminModule_02L "
                + "(its side hallway is rebuilt when the outpost next loads)");
        }
        { // An orphan pair (a side hallway at one doorway only) snaps too; the Lua removes the orphan on the next load.
            FarmingCrew();
            Hull(9008, 368, 830, 440, 1020);
            var snap = SnapOf(false, 5);
            Eq("snap orphan pair: dy", snap?.Dy, 3.0);
            Eq("snap orphan pair: is the orphan", snap?.Pair.OrphanGap, 4452);
        }
        { // Both doorways on moving modules: nothing to line up against.
            AdminMedical();
            Check("snap both modules moving: none", SnapOf(true, 3, 4) == null);
        }
        { // Too close is not an offset-only near miss: no snap.
            AdminMedical(0, -10);
            Check("snap too close: none", SnapOf(true, 4) == null);
        }
        { // The 24 px edge: 24 px snaps, 24.5 px does not.
            AdminMedical(7);
            Eq("snap 24 px: dx", SnapOf(true, 4)?.Dx, -24.0);
            AdminMedical(7.5);
            Check("snap 24.5 px: none", SnapOf(true, 4) == null);
        }
        { // SNAP_MIN: 0.5 px is already lined up; 1 px snaps.
            AdminMedical(-16.5);
            Check("snap 0.5 px: none", SnapOf(true, 4) == null);
            AdminMedical(-16);
            Eq("snap 1 px: dx", SnapOf(true, 4)?.Dx, -1.0);
        }
        { // An offset-only near miss whose doorway centres are 776 px apart along the passage is not snapped.
            FarmingCrew(400, 8, 200);
            var near = PairsOf().near;
            Check("snap spacing 776 px: is an offset-only near miss", near.Count == 1 && near[0].OffsetOnly);
            Check("snap spacing 776 px: none", SnapOf(false, 5) == null);
        }
        { // Two candidates: the smaller offset wins (a module above Medical, its doorway 10 px right of Medical's).
            var w = AdminMedical();
            w.Medical.Entities.Add(Gap(5001, -564, 150, -436, 190, false));
            Module(6, "UpperModule", new[] { Hull(6001, -800, 250, 0, 600), Gap(6002, -554, 230, -426, 270, false) });
            Eq("snap smallest of 10 and 17 px: dx", SnapOf(true, 4)?.Dx, 10.0);
        }
        { // A snap that fixes one near miss but breaks two aligned pairs is refused.
            var w = AdminMedical();
            w.Medical.Entities.Add(Gap(5001, -564, 150, -436, 190, false));
            w.Medical.Entities.Add(Gap(5002, -164, 150, -36, 190, false));
            Module(6, "UpperModule", new[] { Hull(6001, -800, 250, 0, 600), Gap(6002, -564, 230, -436, 270, false),
                Gap(6003, -164, 230, -36, 270, false) });
            Eq("fewer pairs: two aligned pairs before", PairsOf().found.Count, 2);
            var snap = PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 4 }, true, out string whyNot);
            Check("fewer pairs: no snap", snap == null);
            Eq("fewer pairs: why", whyNot, "lining up with AdminModule_02L would leave fewer connecting pairs (2 -> 1)");
        }
        { // A snap that would move the module down is refused (Crew 1 px high, dragged along y).
            FarmingCrew(0, 4);
            var snap = PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 5 }, false, out string whyNot);
            Check("snap down: none", snap == null);
            Eq("snap down: why", whyNot, "would move down");
        }
        { // A doorway a queued (pending) module will attach to is in no pair and never snapped.
            FarmingCrew(0, -10);
            world.PendingGapIds.Add(3776);
            var (found, near) = PairsOf();
            Check("pending doorway: no pair, no near miss", found.Count == 0 && near.Count == 0);
            Check("pending doorway: no snap", SnapOf(false, 5) == null);
        }
        { // Doorway square placement: Admin's real doorway rect (left -49, top -141, 128 x 49) on a 432 x 240 module.
            var (x, y) = PairRules.MarkerOffset(-49, -141, 128, 49, 432, 240);
            Eq("marker offset x", x, 15.0 / 432);
            Eq("marker offset y (GUI y down)", y, 165.5 / 240);
            Eq("marker offset centred", PairRules.MarkerOffset(-5, 5, 10, 10, 100, 100), (0.0, 0.0));
        }
        { // Hallway length: ThisGapPosition Left (2) / Bottom (8) count up, Right (1) / Top (4) count down.
            Eq("hallway length Left", PairRules.HallwayLength(2, 100, 0), 100.0);
            Eq("hallway length Right", PairRules.HallwayLength(1, -100, 0), 100.0);
            Check("hallway length valid at 0 and 2500", PairRules.IsHallwayLengthValid(0)
                && PairRules.IsHallwayLengthValid(2500));
            Check("hallway length negative invalid", !PairRules.IsHallwayLengthValid(PairRules.HallwayLength(4, 5, 0)));
            Check("hallway length over 2500 invalid", !PairRules.IsHallwayLengthValid(2501));
            Check("hallway length unknown position invalid", !PairRules.IsHallwayLengthValid(PairRules.HallwayLength(0, 1, 0)));
        }
    }

    static void HallwayStripCases()
    {
        // Two 20 x 40 doorway boxes 100 px apart, the right one 3 px lower (screen y down).
        var left = new ScreenRect(100, 200, 20, 40);
        var right = new ScreenRect(220, 203, 20, 40);
        var want = new ScreenRect(120, 200, 100, 43);
        Eq("strip left-right", PairRules.HallwayStrip(left, right, true), want);
        Eq("strip left-right, boxes swapped", PairRules.HallwayStrip(right, left, true), want);

        // Two 40 x 20 boxes 60 px apart up-down, the lower one 2 px to the left.
        var upper = new ScreenRect(300, 100, 40, 20);
        var lower = new ScreenRect(298, 180, 40, 20);
        var wantV = new ScreenRect(298, 120, 42, 60);
        Eq("strip up-down", PairRules.HallwayStrip(upper, lower, false), wantV);
        Eq("strip up-down, boxes swapped", PairRules.HallwayStrip(lower, upper, false), wantV);

        Eq("strip boxes overlapping left-right: empty",
            PairRules.HallwayStrip(left, new ScreenRect(110, 200, 20, 40), true), null);
        Eq("strip boxes overlapping up-down: empty",
            PairRules.HallwayStrip(upper, new ScreenRect(300, 110, 40, 20), false), null);
        Eq("strip boxes touching: empty", PairRules.HallwayStrip(left, new ScreenRect(120, 200, 20, 40), true), null);
        Eq("strip boxes on one spot: empty", PairRules.HallwayStrip(left, left, true), null);

        // Hatch lines at 45 degrees, clipped to the strip: k = x + y from 328 to 456 in steps of 8.
        var lines = PairRules.HatchLines(want, 8);
        Eq("hatch count", lines.Count, 17);
        Check("hatch lines inside the strip", lines.All(l =>
            l.x1 >= want.X && l.x1 <= want.Right && l.x2 >= want.X && l.x2 <= want.Right
            && l.y1 >= want.Y && l.y1 <= want.Bottom && l.y2 >= want.Y && l.y2 <= want.Bottom));
        Check("hatch lines at 45 degrees, lower left to upper right",
            lines.All(l => l.x1 + l.y1 == l.x2 + l.y2 && l.x1 <= l.x2 && l.y1 >= l.y2));
        Check("hatch lines 8 px apart",
            lines.Select((l, i) => l.x1 + l.y1 - (want.X + want.Y) == 8 * (i + 1)).All(ok => ok));
        Eq("hatch first line (corner)", lines.FirstOrDefault(), (120, 208, 128, 200));
        Eq("hatch a full-height line", lines.ElementAtOrDefault(6), (133, 243, 176, 200));
        Eq("hatch empty strip: none", PairRules.HatchLines(new ScreenRect(0, 0, 0, 10), 8).Count, 0);
    }

    // Builds a synthetic prefab XML (shifted by xmlShift from centred prefab-local coords) with one hull 400 x 200
    // centred at (0, 0) in GapPositionInfo coords, and four edge doorways (Left 101, Right 102, Bottom 103, Top 104).
    static PrefabData SamplePrefab(string name, double xmlShiftX = 1000, double xmlShiftY = -500,
        string[] flags = null, bool rightDoorAtDock = false)
    {
        double hx = -200 + xmlShiftX, hy = 100 + xmlShiftY; // top = +100, bottom = -100
        var subEl = new XElement("Submarine",
            new XElement("Hull", new XAttribute("rect", $"{hx},{hy},400,200")),
            new XElement("Gap", new XAttribute("id", "101"), new XAttribute("rect", $"{-216 + xmlShiftX},{80 + xmlShiftY},32,160"), new XAttribute("horizontal", "true")),
            new XElement("Gap", new XAttribute("id", "102"), new XAttribute("rect", $"{184 + xmlShiftX},{80 + xmlShiftY},32,160"), new XAttribute("horizontal", "true")),
            new XElement("Gap", new XAttribute("id", "103"), new XAttribute("rect", $"{-64 + xmlShiftX},{-80 + xmlShiftY},128,40"), new XAttribute("horizontal", "false")),
            new XElement("Gap", new XAttribute("id", "104"), new XAttribute("rect", $"{-64 + xmlShiftX},{120 + xmlShiftY},128,40"), new XAttribute("horizontal", "false"))
        );
        if (rightDoorAtDock)
        {
            subEl.Add(new XElement("Item",
                new XAttribute("identifier", "dockinghatch"),
                new XAttribute("rect", $"{150 + xmlShiftX},{90 + xmlShiftY},100,180"),
                new XAttribute("linked", "102"),
                new XElement("Door", new XAttribute("usebetweenoutpostmodules", "true")),
                new XElement("DockingPort")));
        }
        var prefabGaps = new List<PrefabGap>
        {
            new PrefabGap(101, new Box(-216, -80, -184, 80), true),  // Left
            new PrefabGap(102, new Box(184, -80, 216, 80), true),    // Right
            new PrefabGap(103, new Box(-64, -120, 64, -80), false),  // Bottom
            new PrefabGap(104, new Box(-64, 80, 64, 120), false),    // Top
        };
        return PrefabGeometry.Read(subEl, prefabGaps, name, flags);
    }

    static void PendingAndGhostCases()
    {
        { // XML shift & positioning from HallwayLength on all four sides (Right 1, Left 2, Top 4, Bottom 8).
            var prefab = SamplePrefab("BoxModule");
            Eq("prefab xml shift: hull left", prefab.Hulls[0].L, -200.0);
            Eq("prefab xml shift: hull top", prefab.Hulls[0].T, 100.0);
            var parentHull = new Box(-200, -100, 200, 100);
            int nextId = PrefabGeometry.FirstSyntheticId;

            // Right (1): parent gap at (200, 0), HallwayLength = +100 -> attached Left gap centre at (300, 0), hull L=300..700.
            var rightMod = PrefabGeometry.BuildModuleRec(prefab, 10, 0, new Box(184, -80, 216, 80), parentHull, 500, 101, 1, 100, ref nextId, out _, out _);
            var rightAttached = rightMod.Entities.First(e => e.Id == rightMod.ThisGapId);
            Eq("pos Right: attached gap CX", rightAttached.Rect.CX, 300.0);
            Eq("pos Right: attached gap CY", rightAttached.Rect.CY, 0.0);
            Eq("pos Right: hull L", rightMod.Entities.First(e => e.Kind == EntKind.Hull).Rect.L, 300.0);
            Check("pos Right: synthetic IDs sort after ushort", rightAttached.Id > ushort.MaxValue);
            Eq("pos Right: parent-link hallway hull created", rightMod.HallwayEntities.Count, 1);
            Eq("pos Right: hallway spans parent R to child L", (rightMod.HallwayEntities[0].Rect.L, rightMod.HallwayEntities[0].Rect.R), (200.0, 300.0));

            // Left (2): parent gap at (-200, 0), HallwayLength = -120 -> attached Right gap centre at (-320, 0), hull R=-320.
            var leftMod = PrefabGeometry.BuildModuleRec(prefab, 11, 0, new Box(-216, -80, -184, 80), parentHull, 501, 102, 2, -120, ref nextId, out _, out _);
            var leftAttached = leftMod.Entities.First(e => e.Id == leftMod.ThisGapId);
            Eq("pos Left: attached gap CX", leftAttached.Rect.CX, -320.0);
            Eq("pos Left: attached gap CY", leftAttached.Rect.CY, 0.0);
            Eq("pos Left: hull R", leftMod.Entities.First(e => e.Kind == EntKind.Hull).Rect.R, -320.0);
            Eq("pos Left: hallway spans child R to parent L", (leftMod.HallwayEntities[0].Rect.L, leftMod.HallwayEntities[0].Rect.R), (-320.0, -200.0));

            // Top (4): parent gap at (0, 100), HallwayLength = +80 -> attached Bottom gap centre at (0, 180), hull B=180.
            var topMod = PrefabGeometry.BuildModuleRec(prefab, 12, 0, new Box(-64, 80, 64, 120), parentHull, 502, 103, 4, 80, ref nextId, out _, out _);
            var topAttached = topMod.Entities.First(e => e.Id == topMod.ThisGapId);
            Eq("pos Top: attached gap CX", topAttached.Rect.CX, 0.0);
            Eq("pos Top: attached gap CY", topAttached.Rect.CY, 180.0);
            Eq("pos Top: hull B", topMod.Entities.First(e => e.Kind == EntKind.Hull).Rect.B, 180.0);
            Eq("pos Top: hallway spans parent T to child B", (topMod.HallwayEntities[0].Rect.B, topMod.HallwayEntities[0].Rect.T), (100.0, 180.0));

            // Bottom (8): parent gap at (0, -100), HallwayLength = -90 -> attached Top gap centre at (0, -190), hull T=-190.
            var botMod = PrefabGeometry.BuildModuleRec(prefab, 13, 0, new Box(-64, -120, 64, -80), parentHull, 503, 104, 8, -90, ref nextId, out _, out _);
            var botAttached = botMod.Entities.First(e => e.Id == botMod.ThisGapId);
            Eq("pos Bottom: attached gap CX", botAttached.Rect.CX, 0.0);
            Eq("pos Bottom: attached gap CY", botAttached.Rect.CY, -190.0);
            Eq("pos Bottom: hull T", botMod.Entities.First(e => e.Kind == EntKind.Hull).Rect.T, -190.0);
            Eq("pos Bottom: hallway spans child T to parent B", (botMod.HallwayEntities[0].Rect.B, botMod.HallwayEntities[0].Rect.T), (-190.0, -100.0));

            // Zero length produces no parent-link hallway hull.
            var zeroMod = PrefabGeometry.BuildModuleRec(prefab, 14, 0, new Box(184, -80, 216, 80), parentHull, 504, 101, 1, 0, ref nextId, out _, out _);
            Eq("pos zero length: no parent hallway hull", zeroMod.HallwayEntities.Count, 0);
        }

        { // Pair found for a pending module and for a ghost module (L-shaped layout: placed Hub at (0,0), placed North
          // above Hub, pending East attached to Hub's Right; ghost attached to North's Right faces pending East's Top).
            NewWorld();
            var hubHull = Hull(10, -200, -100, 200, 100);
            var hubRight = Gap(11, 184, -80, 216, 80, true);
            var hubTop = Gap(12, -64, 80, 64, 120, false);
            var hub = Module(0, "Hub", new[] { hubHull, hubRight, hubTop });

            var northHull = Hull(20, -200, 200, 200, 400);
            var northBot = Gap(21, -64, 180, 64, 220, false);
            var northRight = Gap(22, 184, 220, 216, 380, true);
            var north = Module(1, "North", new[] { northHull, northBot, northRight });
            north.ThisGapId = 21;
            north.PreviousGapId = 12;

            var prefab = SamplePrefab("PendingWing");
            int nextId = PrefabGeometry.FirstSyntheticId;
            // Pending East attached to Hub's Right gap (200, 0) at length 100 -> hull X=300..700, Y=-100..100, Top gap at (500, 100).
            var east = PrefabGeometry.BuildModuleRec(prefab, 2, 0, hubRight.Rect, hubHull.Rect, 11, 101, 1, 100, ref nextId, out _, out _);
            world.PendingGapIds.Add(11);
            world.Modules.Add(east);
            // Placed PlacedNE above pending East, at X=300..700, Y=200..400.
            var placedNEHull = Hull(30, 300, 200, 700, 400);
            var placedNEBot = Gap(31, 436, 180, 564, 220, false);
            var placedNE = Module(3, "PlacedNE", new[] { placedNEHull, placedNEBot });
            placedNE.PreviousGapId = 22;
            var (found, near) = PairsOf();
            Eq("pending + placed: one pair", found.Count, 1);
            Eq("pending + placed: no near miss", near.Count, 0);
            Check("pending + placed: pending module is in pair", found.Count == 1 && (found[0].A.Module.IsPending || found[0].B.Module.IsPending));

            // Ghost pairing with pending East (remove PlacedNE, attach ghost to North's Right at length 100).
            world.Modules.Remove(placedNE);
            var ghostPrefab = SamplePrefab("GhostNE");
            var ghost = PrefabGeometry.BuildModuleRec(ghostPrefab, 4, 1, northRight.Rect, northHull.Rect, 22, 101, 1, 100, ref nextId, out _, out _);
            world.PendingGapIds.Add(22);
            world.Modules.Add(ghost);
            (found, near) = PairsOf();
            Eq("pending + ghost (two pending modules pairing): one pair", found.Count, 1);
            Check("two pending modules pairing: both IsPending", found.Count == 1 && found[0].A.Module.IsPending && found[0].B.Module.IsPending);
            Eq("two pending modules pairing: vertical distance 100", found.FirstOrDefault()?.Distance, 100.0);
        }

        { // Opt-out flag on a prefab (nomulticonnect) prevents pairing.
            NewWorld();
            var hubHull = Hull(10, -200, -100, 200, 100);
            var hubRight = Gap(11, 184, -80, 216, 80, true);
            Module(0, "Hub", new[] { hubHull, hubRight });
            Module(1, "PlacedNE", new[] { Hull(30, 300, 200, 700, 400), Gap(31, 436, 180, 564, 220, false) });
            var optedOut = SamplePrefab("OptOutMod", flags: new[] { "NoMultiConnect" });
            int nextId = PrefabGeometry.FirstSyntheticId;
            var pending = PrefabGeometry.BuildModuleRec(optedOut, 2, 0, hubRight.Rect, hubHull.Rect, 11, 101, 1, 100, ref nextId, out _, out _);
            world.PendingGapIds.Add(11);
            world.Modules.Add(pending);
            var (found, near) = PairsOf();
            Eq("pending opt-out: no pair", found.Count, 0);
            Eq("pending opt-out: no near miss", near.Count, 0);
        }

        { // Docking port on prefab XML excludes doorway inside it.
            NewWorld();
            var hubHull = Hull(10, -200, -100, 200, 100);
            var hubRight = Gap(11, 184, -80, 216, 80, true);
            Module(0, "Hub", new[] { hubHull, hubRight });
            // Neighbour to the right of pending's Right gap (at X=800..1200, Y=-100..100).
            Module(1, "FarEast", new[] { Hull(30, 800, -100, 1200, 100), Gap(31, 784, -80, 816, 80, true) });
            var dockPrefab = SamplePrefab("DockMod", rightDoorAtDock: true);
            int nextId = PrefabGeometry.FirstSyntheticId;
            var pending = PrefabGeometry.BuildModuleRec(dockPrefab, 2, 0, hubRight.Rect, hubHull.Rect, 11, 101, 1, 100, ref nextId, out var docks, out _);
            world.PendingGapIds.Add(11);
            world.Modules.Add(pending);
            world.Docks.AddRange(docks);
            Eq("pending docking port: no pair", PairsOf().found.Count, 0);
        }

        { // Corridor blocked by a pending module's parent-link hallway (when length > 0).
            NewWorld();
            var hubHull = Hull(10, -200, -100, 200, 100);
            var hubRight = Gap(11, 184, -80, 216, 80, true);
            Module(0, "Hub", new[] { hubHull, hubRight });
            // Two placed modules north and south of the parent-link corridor (X=200..400) facing each other vertically.
            Module(1, "South", new[] { Hull(20, 200, -350, 400, -150), Gap(21, 236, -170, 364, -130, false) });
            Module(2, "North", new[] { Hull(30, 200, 150, 400, 350), Gap(31, 236, 130, 364, 170, false) });
            // Pending module attached to Hub's Right at HallwayLength = 250 -> parent-link hallway spans X=200..450, Y=-80..80.
            var prefab = SamplePrefab("FarRight");
            int nextId = PrefabGeometry.FirstSyntheticId;
            var pending = PrefabGeometry.BuildModuleRec(prefab, 3, 0, hubRight.Rect, hubHull.Rect, 11, 101, 1, 250, ref nextId, out _, out _);
            world.PendingGapIds.Add(11);
            world.Modules.Add(pending);
            var (found, near) = PairsOf();
            Eq("pending parent link blocks corridor: no pair", found.Count, 0);
            Eq("pending parent link blocks corridor: reason", near.FirstOrDefault()?.Reason, "corridor blocked");
        }

        { // Snap range: 24 px for placed, 64 px for new modules; down allowed only for new modules.
            AdminMedical(20); // Medical 37 px right of Admin (within 64, outside 24).
            Check("placed snap 37 px: none (range 24)", SnapOf(true, 4) == null);
            var newSnap = PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 4 }, true, out _, PairRules.NEAR_MISALIGN, allowDown: true);
            Eq("new module snap 37 px: dx", newSnap?.Dx, -37.0);
            AdminMedical(47); // 64 px off: boundary of NEAR_MISALIGN
            Eq("new module snap 64 px: dx", PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 4 }, true, out _, PairRules.NEAR_MISALIGN, allowDown: true)?.Dx, -64.0);
            AdminMedical(48); // 65 px off: outside NEAR_MISALIGN
            Check("new module snap 65 px: none", PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 4 }, true, out _, PairRules.NEAR_MISALIGN, allowDown: true) == null);

            // Downward move: FarmingCrew(0, 4) -> Crew is 1 px high, needs dy = -1 (down).
            FarmingCrew(0, 4);
            Check("placed snap down: refused", SnapOf(false, 5) == null);
            var downSnap = PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 5 }, false, out _, PairRules.NEAR_MISALIGN, allowDown: true);
            Eq("new module snap down: allowed dy", downSnap?.Dy, -1.0);
            Eq("new module snap down: direction", downSnap?.Direction, "down");
        }

        { // Length limits per side (Right 1, Top 4: [0, 2500]; Left 2, Bottom 8: [-2500, 0]).
            Check("pending length Right valid 0..2500", PairRules.IsPendingHallwayLengthValid(1, 0) && PairRules.IsPendingHallwayLengthValid(1, 2500));
            Check("pending length Right invalid -1 or 2501", !PairRules.IsPendingHallwayLengthValid(1, -1) && !PairRules.IsPendingHallwayLengthValid(1, 2501));
            Check("pending length Top valid 0..2500", PairRules.IsPendingHallwayLengthValid(4, 0) && PairRules.IsPendingHallwayLengthValid(4, 2500));
            Check("pending length Top invalid -1 or 2501", !PairRules.IsPendingHallwayLengthValid(4, -1) && !PairRules.IsPendingHallwayLengthValid(4, 2501));
            Check("pending length Left valid -2500..0", PairRules.IsPendingHallwayLengthValid(2, 0) && PairRules.IsPendingHallwayLengthValid(2, -2500));
            Check("pending length Left invalid +1 or -2501", !PairRules.IsPendingHallwayLengthValid(2, 1) && !PairRules.IsPendingHallwayLengthValid(2, -2501));
            Check("pending length Bottom valid -2500..0", PairRules.IsPendingHallwayLengthValid(8, 0) && PairRules.IsPendingHallwayLengthValid(8, -2500));
            Check("pending length Bottom invalid +1 or -2501", !PairRules.IsPendingHallwayLengthValid(8, 1) && !PairRules.IsPendingHallwayLengthValid(8, -2501));
            Check("pending length unknown side invalid", !PairRules.IsPendingHallwayLengthValid(0, 0));
        }

        { // Fewer-pairs refusal for new module snap (range 64, allowDown true).
            var w = AdminMedical(20); // 37 px off along X
            w.Medical.Entities.Add(Gap(5001, -564, 150, -436, 190, false));
            w.Medical.Entities.Add(Gap(5002, -164, 150, -36, 190, false));
            Module(6, "UpperModule", new[] { Hull(6001, -800, 250, 0, 600), Gap(6002, -564, 230, -436, 270, false),
                Gap(6003, -164, 230, -36, 270, false) });
            var snap = PairRules.FindSnap(PairRules.OutpostView(world), new HashSet<int> { 4 }, true, out string whyNot,
                PairRules.NEAR_MISALIGN, allowDown: true);
            Check("new module fewer pairs: refused", snap == null);
            Eq("new module fewer pairs: why", whyNot, "lining up with AdminModule_02L would leave fewer connecting pairs (2 -> 1)");
        }

        { // Placed-module drag can snap to a stationary pending module, and moving pending child moves in Shifted.
            NewWorld();
            var hubHull = Hull(10, -200, -100, 200, 100);
            var hubRight = Gap(11, 184, -80, 216, 80, true);
            Module(0, "Hub", new[] { hubHull, hubRight });
            // Stationary pending East attached to Hub's Right at length 100 -> Top gap at (500, 100).
            var prefab = SamplePrefab("PendingEast");
            int nextId = PrefabGeometry.FirstSyntheticId;
            var pendingEast = PrefabGeometry.BuildModuleRec(prefab, 2, 0, hubRight.Rect, hubHull.Rect, 11, 101, 1, 100, ref nextId, out _, out _);
            world.PendingGapIds.Add(11);
            world.Modules.Add(pendingEast);
            // Placed module NE sitting 15 px right of PendingEast's Top gap -> dragging NE along X snaps 15 px left to PendingEast.
            Module(1, "PlacedNE", new[] { Hull(30, 315, 200, 715, 400), Gap(31, 451, 180, 579, 220, false) });
            var snap = SnapOf(true, 1);
            Eq("placed drag snaps to pending neighbour: dx", snap?.Dx, -15.0);
            Eq("placed drag snaps to pending neighbour: other", snap?.Other.Name, "PendingEast");
            // When pendingEast moves WITH its parent (Hub + pendingEast both moving), neither snaps to the other;
            // dragging Hub + pendingEast along X snaps pendingEast to stationary PlacedNE (+15 px right)!
            var groupSnap = SnapOf(true, 0, 2);
            Eq("placed drag with pending child moving: dx", groupSnap?.Dx, 15.0);
            Eq("placed drag with pending child moving: other", groupSnap?.Other.Name, "PlacedNE");
        }

        { // Shifted: a pending module moving on its own stretches or shrinks its parent-link hallway at its own end
          // only, on all four sides; the hallway goes when nothing is left of it.
            var prefab = SamplePrefab("Stretch");
            var parentHull = new Box(-200, -100, 200, 100);
            (Box l, Box r) Sides(int side, Box targetGap, int ownGap, double length, double dx, double dy, out int left)
            {
                NewWorld();
                int nextId = PrefabGeometry.FirstSyntheticId;
                var m = PrefabGeometry.BuildModuleRec(prefab, 3, 0, targetGap, parentHull, 11, ownGap, side, length, ref nextId, out _, out _);
                world.Modules.Add(m);
                var moved = PairRules.Shifted(PairRules.OutpostView(world), new HashSet<int> { 3 }, dx, dy).Modules[0];
                left = moved.HallwayEntities.Count;
                return (m.HallwayEntities[0].Rect, left == 0 ? default : moved.HallwayEntities[0].Rect);
            }
            string Text(Box b) => $"{b.L},{b.B},{b.R},{b.T}";
            Box rightGap = new Box(184, -80, 216, 80), leftGap = new Box(-216, -80, -184, 80);
            Box topGap = new Box(-64, 80, 64, 120), bottomGap = new Box(-64, -120, 64, -80);

            var (was, now) = Sides(1, rightGap, 101, 100, 30, 0, out _);
            Eq("stretch Right: before", Text(was), "200,-80,300,80");
            Eq("stretch Right: 30 px further", Text(now), "200,-80,330,80");
            Eq("stretch Left: 30 px further", Text(Sides(2, leftGap, 102, -100, -30, 0, out _).r), "-330,-80,-200,80");
            Eq("stretch Top: 30 px further", Text(Sides(4, topGap, 103, 100, 0, 30, out _).r), "-64,100,64,230");
            Eq("stretch Bottom: 30 px further", Text(Sides(8, bottomGap, 104, -100, 0, -30, out _).r), "-64,-230,64,-100");
            Eq("shrink Right: 30 px closer", Text(Sides(1, rightGap, 101, 100, -30, 0, out _).r), "200,-80,270,80");
            Eq("shrink Left: 30 px closer", Text(Sides(2, leftGap, 102, -100, 30, 0, out _).r), "-270,-80,-200,80");
            Sides(1, rightGap, 101, 50, -50, 0, out int left);
            Eq("shrink Right to nothing: hallway gone", left, 0);
            Sides(8, bottomGap, 104, -50, 0, 50, out left);
            Eq("shrink Bottom to nothing: hallway gone", left, 0);
        }

        { // The preview's length from screen offsets (y down) on all four sides, never inwards.
            Eq("ghost length Right", PairRules.GhostHallwayLength(1, 25, 7, 0.1), 250.0);
            Eq("ghost length Left", PairRules.GhostHallwayLength(2, -25, 7, 0.1), -250.0);
            Eq("ghost length Top (up on the screen)", PairRules.GhostHallwayLength(4, 7, -25, 0.1), 250.0);
            Eq("ghost length Bottom (down on the screen)", PairRules.GhostHallwayLength(8, 7, 25, 0.1), -250.0);
            Eq("ghost length Right: not inwards", PairRules.GhostHallwayLength(1, -5, 0, 0.1), 0.0);
            Eq("ghost length Bottom: not inwards", PairRules.GhostHallwayLength(8, 0, -5, 0.1), 0.0);
            Eq("ghost length Top: over 2500 as the builder has it", PairRules.GhostHallwayLength(4, 0, -300, 0.1), 3000.0);
            Eq("ghost length Left: over 2500 as the builder has it", PairRules.GhostHallwayLength(2, -300, 0, 0.1), -3000.0);

            // A snap right and up shows right and up on the screen.
            Eq("screen shift", PairRules.ScreenShift(40, 60, 0.1), (4, -6));
            Eq("screen shift: rounds to whole pixels", PairRules.ScreenShift(-37, 0, 0.1), (-4, 0));

            // The click keeps the preview's decision within 3 screen px of it, whatever the zoom.
            Check("hovered spot: same", PairRules.IsHoveredSpot(250, 250, 0.1));
            Check("hovered spot: 2.9 screen px off", PairRules.IsHoveredSpot(250, 279, 0.1) && PairRules.IsHoveredSpot(250, 221, 0.1));
            Check("hovered spot: 3.1 screen px off is another spot", !PairRules.IsHoveredSpot(250, 281, 0.1));
            Check("hovered spot: zoomed in, 10 px off is another spot", !PairRules.IsHoveredSpot(250, 260, 1));
        }

        { // A prefab file nothing could be placed right from gives no geometry, and no module.
            var gaps = new List<PrefabGap> { new PrefabGap(101, new Box(-216, -80, -184, 80), true) };
            XElement Sub(string hull, string gapId) => new XElement("Submarine",
                hull == null ? null : new XElement("Hull", new XAttribute("rect", hull)),
                new XElement("Gap", new XAttribute("id", gapId), new XAttribute("rect", "784,-420,32,160")));
            Check("prefab: read", PrefabGeometry.Read(Sub("800,-400,400,200", "101"), gaps, "M", null) != null);
            Check("prefab without rooms: none", PrefabGeometry.Read(Sub(null, "101"), gaps, "M", null) == null);
            Check("prefab with a malformed room: none", PrefabGeometry.Read(Sub("800,-400,0,200", "101"), gaps, "M", null) == null);
            Check("prefab without a matching doorway: none", PrefabGeometry.Read(Sub("800,-400,400,200", "7"), gaps, "M", null) == null);
            Check("prefab without a file: none", PrefabGeometry.Read(null, gaps, "M", null) == null);
            int nextId = PrefabGeometry.FirstSyntheticId;
            Box gap = new Box(184, -80, 216, 80);
            Check("module without prefab geometry: none", PrefabGeometry.BuildModuleRec(null, 1, 0, gap, null, 11, 101, 1, 0, ref nextId, out _, out _) == null);
            Check("module with an unknown own doorway: none", PrefabGeometry.BuildModuleRec(SamplePrefab("M"), 1, 0, gap, null, 11, 999, 1, 0, ref nextId, out _, out _) == null);
            Check("module on an unknown side: none", PrefabGeometry.BuildModuleRec(SamplePrefab("M"), 1, 0, gap, null, 11, 101, 0, 0, ref nextId, out _, out _) == null);
        }
    }
}
