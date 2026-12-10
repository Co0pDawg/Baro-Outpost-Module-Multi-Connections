// Tests for OutpostMultiConnect/CSharp/Client/PairRules.cs, run from the repo root:
//   dotnet run --project tests/csharp
// The pair-rule cases repeat the "Pair rules" section of tests/run_tests.lua with the same real fixture rects
// (Cooper's Research outpost, save-file IDs, left, bottom, right, top with y up), so the C# port must give the
// same accepted pairs and near misses as the Lua. The snap cases cover the builder-only snap, and the strip cases
// the side hallway strip drawn on the builder map.
using System;
using System.Collections.Generic;
using System.Linq;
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
}
