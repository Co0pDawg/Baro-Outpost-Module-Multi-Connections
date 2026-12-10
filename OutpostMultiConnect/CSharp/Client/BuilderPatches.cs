using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Barotrauma;
using HarmonyLib;
using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Graphics;

namespace OutpostMultiConnect
{
    // Home & Harbor builder screen: snap a released module so a facing side doorway lines up, colour the doorway
    // squares green (will connect) or red (near miss), and mark doorways that already have a side hallway, and the
    // side hallway between them, in blue.
    // The DLC types are internal, so every DLC type and member is found by name at run time; nothing here refers
    // to a DLC type at compile time. A missing name logs one line and turns off only the feature that needs it.
    // A patch body never throws: the first error is logged and that feature is off for the session.
    internal static class BuilderPatches
    {
        const string HarmonyId = "co0pdawg.outpostmulticonnect";
        const string BuilderName = "HomeAndHarbor.OutpostBuilder";
        const string BuilderUIName = "HomeAndHarbor.OutpostBuilderUI";
        const string ManagementUIName = "HomeAndHarbor.OutpostManagementUI";
        const string OutpostDataName = "HomeAndHarbor.PersistentOutpostData";
        const string PendingModuleName = "HomeAndHarbor.OutpostBuilder+PendingOutpostModule"; // nested class

        static Harmony harmony;
        static bool snapOn, markersOn, hallwaysOn;

        // Side links are blue, apart from the builder's green module outlines and the green/red doorway squares.
        static readonly Color SideLinkColor = new Color(80, 160, 255);
        const int HatchSpacing = 8; // px between the hatch lines of a side hallway strip

        // The side-linked pairs' boxes from the last minimap rebuild, drawn every frame as a strip between them.
        static readonly List<(GUIComponent a, GUIComponent b, bool horizontal)> sideHallways =
            new List<(GUIComponent, GUIComponent, bool)>();
        static object sideHallwaysUI;

        // Resolved members (null when missing).
        static MethodInfo clientWriteMove, canMoveWithoutOverlaps, createMiniMap, drawMiniMap;
        static FieldInfo managementInstance;
        static PropertyInfo managementBuilderUI;
        static FieldInfo uiOutpostData, pendingGap;
        static PropertyInfo dataPendingModules;
        static FieldInfo uiOutpost, uiModulesToMove, uiPendingModulesToMove, uiGapElements, uiModuleElements, uiContainer;
        static Type pendingModuleType;

        public static bool AnyFeatureOn => snapOn || markersOn || hallwaysOn;

        public static void Log(string text) => LuaCsLogger.LogMessage("[OutpostMultiConnect] " + text);

        // Resolves the DLC members and patches what it can. With logMissing false (an early attempt) it patches
        // nothing unless every DLC type is there yet. Returns true once done (patched, or gave up and logged).
        public static bool TryApply(bool logMissing)
        {
            if (harmony != null) return true;
            var missing = new List<string>();
            Type Find(string name)
            {
                Type type = AccessTools.TypeByName(name);
                if (type == null) missing.Add(name);
                return type;
            }
            Type builder = Find(BuilderName), ui = Find(BuilderUIName), management = Find(ManagementUIName);
            Type outpostData = Find(OutpostDataName);
            pendingModuleType = Find(PendingModuleName);
            if (missing.Count > 0 && !logMissing) return false;

            T Member<T>(Type owner, string name, Func<T> get) where T : class
            {
                T member = owner == null ? null : get();
                if (member == null && owner != null) missing.Add(owner.FullName + "." + name);
                return member;
            }
            clientWriteMove = Member(builder, "ClientWriteMoveOutpostModule",
                () => AccessTools.Method(builder, "ClientWriteMoveOutpostModule", new[] { typeof(PlacedModule) }));
            canMoveWithoutOverlaps = pendingModuleType == null ? null : Member(builder, "CanMoveModulesWithoutOverlaps",
                () => AccessTools.Method(builder, "CanMoveModulesWithoutOverlaps", new[] { typeof(Submarine),
                    typeof(IEnumerable<PlacedModule>), typeof(IEnumerable<>).MakeGenericType(pendingModuleType),
                    typeof(Vector2) }));
            createMiniMap = Member(ui, "CreateMiniMap", () => AccessTools.Method(ui, "CreateMiniMap",
                new[] { typeof(Submarine), typeof(Location), typeof(GUIComponent) }));
            drawMiniMap = Member(ui, "DrawMiniMap", () => AccessTools.Method(ui, "DrawMiniMap",
                new[] { typeof(SpriteBatch), typeof(GUICustomComponent) }));
            managementInstance = Member(management, "Instance", () => AccessTools.Field(management, "Instance"));
            managementBuilderUI = Member(management, "OutpostBuilderUI", () => AccessTools.Property(management, "OutpostBuilderUI"));
            uiOutpost = Member(ui, "outpost", () => AccessTools.Field(ui, "outpost"));
            uiModulesToMove = Member(ui, "modulesToMove", () => AccessTools.Field(ui, "modulesToMove"));
            uiPendingModulesToMove = Member(ui, "pendingModulesToMove", () => AccessTools.Field(ui, "pendingModulesToMove"));
            uiGapElements = Member(ui, "miniMapGapElements", () => AccessTools.Field(ui, "miniMapGapElements"));
            uiModuleElements = Member(ui, "miniMapModuleElements", () => AccessTools.Field(ui, "miniMapModuleElements"));
            uiContainer = Member(ui, "miniMapContainer", () => AccessTools.Field(ui, "miniMapContainer"));
            uiOutpostData = Member(ui, "outpostData", () => AccessTools.Field(ui, "outpostData"));
            dataPendingModules = Member(outpostData, "PendingOutpostModules",
                () => AccessTools.Property(outpostData, "PendingOutpostModules"));
            pendingGap = Member(pendingModuleType, "Gap", () => AccessTools.Field(pendingModuleType, "Gap"));
            foreach (string name in missing) Log("not found in Home & Harbor: " + name);

            harmony = new Harmony(HarmonyId);
            snapOn = Patch(clientWriteMove, nameof(SnapPrefix), true, "snap on release",
                canMoveWithoutOverlaps, managementInstance, managementBuilderUI, uiOutpost, uiModulesToMove,
                uiPendingModulesToMove, pendingModuleType, uiOutpostData, dataPendingModules, pendingGap);
            markersOn = Patch(createMiniMap, nameof(MiniMapPostfix), false, "doorway colours and side-link markers",
                uiOutpost, uiGapElements, uiModuleElements, uiOutpostData, dataPendingModules, pendingGap);
            if (markersOn)
            {
                hallwaysOn = Patch(drawMiniMap, nameof(DrawMiniMapPostfix), false, "side hallway strips", uiContainer);
            }
            else
            {
                Log("side hallway strips: off (they need the side-link markers)");
            }
            return true;
        }

        static bool Patch(MethodInfo target, string patch, bool prefix, string feature, params object[] needs)
        {
            if (target == null || needs.Any(n => n == null))
            {
                Log(feature + ": off (a Home & Harbor name above is missing)");
                return false;
            }
            try
            {
                var method = new HarmonyMethod(typeof(BuilderPatches).GetMethod(patch, BindingFlags.Static | BindingFlags.NonPublic));
                if (prefix) harmony.Patch(target, prefix: method);
                else harmony.Patch(target, postfix: method);
                return true;
            }
            catch (Exception e)
            {
                Log(feature + ": off, patch failed: " + e.Message);
                return false;
            }
        }

        public static void Remove()
        {
            harmony?.UnpatchSelf(); // this plugin's patches only
            harmony = null;
            snapOn = markersOn = hallwaysOn = false;
            ClearSideHallways();
        }

        static void ClearSideHallways()
        {
            sideHallways.Clear();
            sideHallwaysUI = null;
        }

        // The outpost as PairRules records, with the doorways that queued (pending) modules will attach to.
        static PairRules.View ReadView(object ui, Submarine outpost)
        {
            OutpostRec rec = GameView.Read(outpost);
            object data = uiOutpostData.GetValue(ui);
            if (data != null && dataPendingModules.GetValue(data) is IEnumerable pending)
            {
                foreach (object module in pending)
                {
                    if (module != null && pendingGap.GetValue(module) is Gap gap) rec.PendingGapIds.Add(gap.ID);
                }
            }
            return PairRules.OutpostView(rec);
        }

        static object BuilderUI()
        {
            object management = managementInstance.GetValue(null);
            return management == null ? null : managementBuilderUI.GetValue(management);
        }

        // Snap ---------------------------------------------------------------------------------------------------
        // Runs on mouse release, after the UI added the drag to TemporaryMoveOffset of every module in modulesToMove
        // and before the moved module's total offset is sent, so an extra move here is what the game keeps.
        static void SnapPrefix(PlacedModule module)
        {
            if (!snapOn) return;
            try
            {
                SnapOnRelease(module);
            }
            catch (Exception e)
            {
                snapOn = false;
                Log("snap error, snapping off for this session: " + e);
            }
        }

        static void SnapOnRelease(PlacedModule module)
        {
            string name = module?.Info?.Name ?? "?";
            object ui = BuilderUI();
            if (ui == null || module?.ThisGap == null || module.PreviousGap == null || module.PreviousModule == null)
            {
                Log("no snap for " + name + ": builder screen or parent link not found");
                return;
            }
            var outpost = (Submarine)uiOutpost.GetValue(ui);
            var moving = uiModulesToMove.GetValue(ui) as List<PlacedModule>;
            if (outpost == null || moving == null || !moving.Contains(module))
            {
                Log("no snap for " + name + ": the builder's list of moved modules is not ready");
                return;
            }
            bool alongX = module.ThisGap.IsHorizontal;
            var view = ReadView(ui, outpost);
            var movingIndices = new HashSet<int>(moving.Select(m => m.Index));
            Snap snap = PairRules.FindSnap(view, movingIndices, alongX, out string whyNot);
            if (snap == null)
            {
                Log("no snap for " + name + ": " + whyNot);
                return;
            }
            var d = new Vector2((float)snap.Dx, (float)snap.Dy);

            // The builder keeps a parent-link hallway between 0 and 2500 px long; so does the snap.
            Vector2 thisGap = module.ThisGap.WorldPosition + module.TemporaryMoveOffset + d;
            Vector2 previousGap = module.PreviousGap.WorldPosition + module.PreviousModule.TemporaryMoveOffset;
            double length = PairRules.HallwayLength((int)module.ThisGapPosition,
                alongX ? thisGap.X : thisGap.Y, alongX ? previousGap.X : previousGap.Y);
            if (!PairRules.IsHallwayLengthValid(length))
            {
                Log($"no snap for {name}: its hallway would be {length:0} px long (allowed 0 to 2500)");
                return;
            }
            object pending = uiPendingModulesToMove.GetValue(ui) ?? Array.CreateInstance(pendingModuleType, 0);
            bool free = (bool)canMoveWithoutOverlaps.Invoke(null, new object[] { outpost, moving, pending, d });
            if (!free)
            {
                Log("no snap for " + name + ": lining up with " + snap.Other.Name + " would overlap another module");
                return;
            }
            foreach (PlacedModule m in moving) m.TemporaryMoveOffset += d;
            Log(PairRules.SnapMessage(name, snap));
        }

        // Doorway squares ------------------------------------------------------------------------------------------
        // CreateMiniMap rebuilds every square from scratch, so this runs after each rebuild.
        static void MiniMapPostfix(object __instance)
        {
            ClearSideHallways(); // the old boxes are gone with the old minimap
            if (!markersOn) return;
            try
            {
                Decorate(__instance);
            }
            catch (Exception e)
            {
                markersOn = false;
                ClearSideHallways();
                Log("doorway marker error, doorway colours off for this session: " + e);
            }
        }

        static void Decorate(object ui)
        {
            var outpost = (Submarine)uiOutpost.GetValue(ui);
            var gapElements = uiGapElements.GetValue(ui) as Dictionary<PlacedModule.GapInfo, GUIComponent>;
            var moduleElements = uiModuleElements.GetValue(ui) as Dictionary<PlacedModule, GUIComponent>;
            if (gapElements == null || moduleElements == null)
            {
                markersOn = false;
                Log("doorway colours off: miniMapGapElements or miniMapModuleElements is not the expected type");
                return;
            }
            if (outpost == null) return;
            var view = ReadView(ui, outpost);
            var (accepted, near) = PairRules.FindPairs(view);
            var green = new HashSet<int>();
            // An orphan pair (a side hallway at one end only) is green too: the Lua removes the orphan hallway on the
            // next load and builds the pair a new one.
            foreach (Pair pair in accepted)
            {
                green.Add(pair.A.Gap.Id);
                green.Add(pair.B.Gap.Id);
            }
            var red = new Dictionary<int, string>();
            foreach (Pair pair in near)
            {
                foreach (int id in new[] { pair.A.Gap.Id, pair.B.Gap.Id })
                {
                    if (!red.ContainsKey(id)) red[id] = "near miss: " + pair.Reason;
                }
            }
            var marked = new HashSet<int>();
            foreach (var entry in gapElements)
            {
                Gap gap = entry.Key?.Gap;
                if (gap == null || entry.Value == null) continue;
                marked.Add(gap.ID);
                if (green.Contains(gap.ID))
                {
                    SetColour(entry.Value, GUIStyle.Green);
                }
                else if (red.TryGetValue(gap.ID, out string text))
                {
                    SetColour(entry.Value, GUIStyle.Red);
                    entry.Value.ToolTip = text;
                }
            }
            var boxes = AddSideLinkMarkers(ui, view, moduleElements, marked);
            // A pair whose doorways both open onto the same side hallway gets a strip between its two boxes.
            foreach (Pair pair in accepted.Concat(near))
            {
                if (pair.Hallway == null) continue;
                if (boxes.TryGetValue(pair.A.Gap.Id, out GUIComponent a) && boxes.TryGetValue(pair.B.Gap.Id, out GUIComponent b))
                {
                    sideHallways.Add((a, b, pair.Horizontal));
                }
            }
            sideHallwaysUI = ui;
        }

        static void SetColour(GUIComponent element, Color colour)
        {
            element.Color = colour;
            element.OutlineColor = colour;
            element.HoverColor = Color.Lerp(colour, Color.White, 0.5f);
            element.DisabledColor = colour;
        }

        // A blue hatched box over each doorway that opens onto a side hallway (the game draws no square there, since
        // the doorway is open and not a parent link): a button in the "ScanLines" style, as the game draws its
        // parent-link doorway squares, disabled so it takes no clicks but still shows its tooltip. Children of the
        // module's square, placed the way the game places its own doorway squares; never added to
        // miniMapGapElements, which the game reads as placement targets. A doorway that already has a game square is
        // left to it. Returns the boxes by gap ID.
        static Dictionary<int, GUIComponent> AddSideLinkMarkers(object ui, PairRules.View view,
            Dictionary<PlacedModule, GUIComponent> moduleElements, HashSet<int> marked)
        {
            var boxes = new Dictionary<int, GUIComponent>();
            var container = uiContainer?.GetValue(ui) as GUIComponent;
            Color blue = SideLinkColor;
            var gapsById = view.Modules.SelectMany(m => m.Entities).Where(e => e.Kind == EntKind.Gap)
                .GroupBy(e => e.Id).ToDictionary(g => g.Key, g => g.First());
            foreach (var entry in moduleElements)
            {
                PlacedModule module = entry.Key;
                Rectangle hullBounds = module.HullBounds;
                if (entry.Value == null || hullBounds.Width <= 0 || hullBounds.Height <= 0) continue;
                foreach (PlacedModule.GapInfo gapInfo in module.AllGaps)
                {
                    Gap gap = gapInfo.Gap;
                    if (gap == null || marked.Contains(gap.ID) || !gapsById.TryGetValue(gap.ID, out Ent ent)) continue;
                    if (!PairRules.IsSideLinked(view, ent)) continue;
                    // Size and centre as fractions of the module's square (see PairRules.MarkerOffset).
                    Rectangle rect = gapInfo.Rect;
                    var (offsetX, offsetY) = PairRules.MarkerOffset(rect.X, rect.Y, rect.Width, rect.Height,
                        hullBounds.Width, hullBounds.Height);
                    var size = new Vector2((float)gap.Rect.Width / hullBounds.Width, (float)gap.Rect.Height / hullBounds.Height);
                    var transform = new RectTransform(size, entry.Value.RectTransform, Anchor.Center)
                    {
                        RelativeOffset = new Vector2((float)offsetX, (float)offsetY),
                    };
                    boxes[gap.ID] = new GUIButton(transform, Alignment.Center, "ScanLines", blue)
                    {
                        ToolTip = "side hallway",
                        UserData = "omc-side-link",
                        ClampMouseRectToGUIComponent = container,
                        // Disabled, it draws DisabledColor and ignores clicks; hover still shows the tooltip.
                        Enabled = false,
                        DisabledColor = blue,
                        OutlineColor = blue,
                        OutlineThickness = 2f,
                    };
                }
            }
            return boxes;
        }

        // Side hallway strips ----------------------------------------------------------------------------------------
        // DrawMiniMap is the minimap container's draw callback, run every frame inside the container's scissor
        // rectangle (GUICustomComponent with HideElementsOutsideFrame), so the strips are clipped to the map as the
        // game's own hallways are. Each strip is drawn from the boxes' live screen rects, so it follows a drag.
        static void DrawMiniMapPostfix(object __instance, SpriteBatch __0)
        {
            if (!hallwaysOn || sideHallways.Count == 0 || __instance != sideHallwaysUI) return;
            try
            {
                DrawSideHallways(__instance, __0);
            }
            catch (Exception e)
            {
                hallwaysOn = false;
                ClearSideHallways();
                Log("side hallway strip error, strips off for this session: " + e);
            }
        }

        static void DrawSideHallways(object ui, SpriteBatch spriteBatch)
        {
            var container = uiContainer.GetValue(ui) as GUIComponent;
            if (container == null || spriteBatch == null) return;
            Color fill = SideLinkColor * 0.3f, hatch = SideLinkColor * 0.8f;
            foreach (var (boxA, boxB, horizontal) in sideHallways)
            {
                if (!IsInside(boxA, container) || !IsInside(boxB, container)) continue;
                ScreenRect? strip = PairRules.HallwayStrip(ToScreenRect(boxA.Rect), ToScreenRect(boxB.Rect), horizontal);
                if (strip == null) continue;
                ScreenRect s = strip.Value;
                var rect = new Rectangle(s.X, s.Y, s.W, s.H);
                GUI.DrawRectangle(spriteBatch, rect, fill, isFilled: true);
                foreach (var (x1, y1, x2, y2) in PairRules.HatchLines(s, HatchSpacing))
                {
                    GUI.DrawLine(spriteBatch, new Vector2(x1, y1), new Vector2(x2, y2), hatch);
                }
                GUI.DrawRectangle(spriteBatch, rect, SideLinkColor, isFilled: false, thickness: 2f);
            }
        }

        static ScreenRect ToScreenRect(Rectangle r) => new ScreenRect(r.X, r.Y, r.Width, r.Height);

        // False once the box is no longer in the builder's minimap (its parent chain does not reach the container).
        static bool IsInside(GUIComponent box, GUIComponent container)
        {
            for (GUIComponent c = box; c != null; c = c.Parent)
            {
                if (c == container) return true;
            }
            return false;
        }
    }
}
