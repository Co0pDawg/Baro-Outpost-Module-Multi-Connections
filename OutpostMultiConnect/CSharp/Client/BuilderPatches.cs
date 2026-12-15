using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using Barotrauma;
using Barotrauma.Networking;
using HarmonyLib;
using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Graphics;

namespace OutpostMultiConnect
{
    // Home & Harbor builder screen: snap released/placed modules so facing side doorways line up, colour doorway
    // squares green (will connect) or red (near miss) for placed, pending and ghost modules (live while placing or
    // dragging a pending module), draw planned side hallways in green, and mark existing side hallways in blue.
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
        const string PendingModuleName = "HomeAndHarbor.OutpostBuilder+PendingOutpostModule";
        const string PrefabName = "HomeAndHarbor.PurchasableOutpostModulePrefab";
        const string GapPositionInfoName = "HomeAndHarbor.PurchasableOutpostModulePrefab+GapPositionInfo";

        static Harmony harmony;
        static bool snapOn, markersOn, hallwaysOn, pendingGeometryOn, uiChecksOn, liveMarkersOn, placeSnapOn, pendingSnapOn;

        // Side links are blue, apart from the builder's green module outlines and the green/red doorway squares.
        static readonly Color SideLinkColor = new Color(80, 160, 255);
        const int HatchSpacing = 8; // px between the hatch lines of a side hallway strip

        struct SavedAppearance
        {
            public Color Color, OutlineColor, HoverColor, DisabledColor;
            public LocalizedString ToolTip;
        }

        sealed class GhostSpec
        {
            public object Prefab;
            public int ThisGapId;
            public Gap TargetGap;
            public int SideToAttachTo;
            public double HallwayLength;
        }

        sealed class BuiltView
        {
            public PairRules.View View;
            public Dictionary<object, int> PendingModuleIndices = new Dictionary<object, int>();
            public Dictionary<object, Dictionary<int, int>> PendingGapIds = new Dictionary<object, Dictionary<int, int>>();
            public int? GhostModuleIndex;
            public Dictionary<int, int> GhostGapIds;
        }

        // Cached prefab geometry (read once per PurchasableOutpostModulePrefab from OutpostInfo.SubmarineElement).
        static readonly Dictionary<object, PrefabData> prefabCache = new Dictionary<object, PrefabData>();
        static readonly HashSet<object> unreadablePrefabs = new HashSet<object>();

        // Strips from the last minimap rebuild (blue = existing side hallways, green = planned with a new module).
        static readonly List<(GUIComponent a, GUIComponent b, bool horizontal)> sideHallways =
            new List<(GUIComponent, GUIComponent, bool)>();
        static readonly List<(GUIComponent a, GUIComponent b, bool horizontal)> restingPlannedHallways =
            new List<(GUIComponent, GUIComponent, bool)>();
        static readonly List<(GUIComponent a, GUIComponent b, bool horizontal)> livePlannedHallways =
            new List<(GUIComponent, GUIComponent, bool)>();
        static object sideHallwaysUI;

        // Placed-module records and resting/vanilla doorway square appearances captured at the last CreateMiniMap.
        static OutpostRec cachedPlacedBase;
        static object cachedMiniMapUI;
        static readonly Dictionary<GUIComponent, SavedAppearance> vanillaAppearances =
            new Dictionary<GUIComponent, SavedAppearance>();
        static readonly Dictionary<GUIComponent, SavedAppearance> restingAppearances =
            new Dictionary<GUIComponent, SavedAppearance>();
        static readonly HashSet<GUIComponent> liveTouched = new HashSet<GUIComponent>();
        static readonly Dictionary<GUIComponent, SavedAppearance> ghostVanillaAppearances =
            new Dictionary<GUIComponent, SavedAppearance>();
        static GUIComponent ghostElementTracked;
        static bool liveActive;
        static string liveKey;
        static bool cachedGhostHasSnap;
        static double cachedGhostSnapDx, cachedGhostSnapDy;
        // The snap shown while hovering, for the click to keep. Lengths read from the screen are only close, so the
        // click counts as the same spot when its length is within HoverTolerance screen px of the hovered one.
        const double HoverTolerance = 3;
        static (int targetGapId, int thisGapId, double rawLength, double snappedLength, Snap snap)? hoverSnap;

        // Resolved members (null when missing).
        static MethodInfo clientWriteMove, canMoveWithoutOverlaps, createMiniMap, drawMiniMap;
        static MethodInfo updateMiniMap, tryPlaceModule, clientWriteMovePending;
        static MethodInfo uiOverlapsOtherModules, uiBelowAirlock, uiAboveRestricted;
        static FieldInfo managementInstance;
        static PropertyInfo managementBuilderUI;
        static FieldInfo uiOutpostData, pendingGap;
        static PropertyInfo dataPendingModules;
        static FieldInfo uiOutpost, uiModulesToMove, uiPendingModulesToMove, uiGapElements, uiModuleElements, uiContainer;
        static FieldInfo uiPendingModuleElements, uiHighlightedGap, uiModulePlacementElement, uiSelectedModulePrefab;
        static FieldInfo uiMovingPendingModule, uiStartDragElementPositions, uiMiniMap, uiMinimapScale, uiZoom, uiRecreateMiniMap;
        static FieldInfo prefabOutpostInfo, prefabGaps, gapInfoRect, gapInfoPosition, gapInfoGapId, pendingPrefab;
        static PropertyInfo pendingThisGap, pendingHallwayLength, pendingSideToAttachTo;
        static Type pendingModuleType, prefabType, gapPositionInfoType;

        public static bool AnyFeatureOn => snapOn || markersOn || hallwaysOn || liveMarkersOn || placeSnapOn || pendingSnapOn;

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
            prefabType = Find(PrefabName);
            gapPositionInfoType = Find(GapPositionInfoName);
            if (missing.Count > 0 && !logMissing) return false;

            T Member<T>(Type owner, string name, Func<T> get) where T : class
            {
                T member = owner == null ? null : get();
                if (member == null && owner != null) missing.Add(owner.FullName + "." + name);
                return member;
            }
            // Existing members.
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

            // New members for pending/ghost geometry, live preview and snap.
            prefabOutpostInfo = Member(prefabType, "OutpostInfo", () => AccessTools.Field(prefabType, "OutpostInfo"));
            prefabGaps = Member(prefabType, "Gaps", () => AccessTools.Field(prefabType, "Gaps"));
            gapInfoRect = Member(gapPositionInfoType, "Rect", () => AccessTools.Field(gapPositionInfoType, "Rect"));
            gapInfoPosition = Member(gapPositionInfoType, "Position", () => AccessTools.Field(gapPositionInfoType, "Position"));
            gapInfoGapId = Member(gapPositionInfoType, "GapId", () => AccessTools.Field(gapPositionInfoType, "GapId"));
            pendingPrefab = Member(pendingModuleType, "ModulePrefab", () => AccessTools.Field(pendingModuleType, "ModulePrefab"));
            pendingThisGap = Member(pendingModuleType, "ThisGap", () => AccessTools.Property(pendingModuleType, "ThisGap"));
            pendingHallwayLength = Member(pendingModuleType, "HallwayLength", () => AccessTools.Property(pendingModuleType, "HallwayLength"));
            pendingSideToAttachTo = Member(pendingModuleType, "SideToAttachTo", () => AccessTools.Property(pendingModuleType, "SideToAttachTo"));
            uiPendingModuleElements = Member(ui, "miniMapPendingModuleElements", () => AccessTools.Field(ui, "miniMapPendingModuleElements"));

            uiOverlapsOtherModules = Member(ui, "ModuleElementOverlapsWithOtherModules",
                () => AccessTools.Method(ui, "ModuleElementOverlapsWithOtherModules", new[] { typeof(GUIComponent), typeof(Gap) }));
            uiBelowAirlock = Member(ui, "ModuleElementBelowAirlock",
                () => AccessTools.Method(ui, "ModuleElementBelowAirlock", new[] { typeof(GUIComponent) }));
            uiAboveRestricted = Member(ui, "ModuleElementAboveRestrictedModule",
                () => AccessTools.Method(ui, "ModuleElementAboveRestrictedModule",
                    new[] { typeof(GUIComponent), typeof(GUIComponent).MakeByRefType() }));

            updateMiniMap = Member(ui, "UpdateMiniMap", () => AccessTools.Method(ui, "UpdateMiniMap",
                new[] { typeof(float), typeof(GUICustomComponent) }));
            uiHighlightedGap = Member(ui, "highlightedGapForModulePlacement", () => AccessTools.Field(ui, "highlightedGapForModulePlacement"));
            uiModulePlacementElement = Member(ui, "modulePlacementElement", () => AccessTools.Field(ui, "modulePlacementElement"));
            uiSelectedModulePrefab = Member(ui, "selectedModulePrefab", () => AccessTools.Field(ui, "selectedModulePrefab"));
            uiMovingPendingModule = Member(ui, "movingPendingModule", () => AccessTools.Field(ui, "movingPendingModule"));
            uiStartDragElementPositions = Member(ui, "startDragElementPositions", () => AccessTools.Field(ui, "startDragElementPositions"));
            uiMiniMap = Member(ui, "miniMap", () => AccessTools.Field(ui, "miniMap"));
            uiMinimapScale = Member(ui, "minimapScale", () => AccessTools.Field(ui, "minimapScale"));
            uiZoom = Member(ui, "zoom", () => AccessTools.Field(ui, "zoom"));
            uiRecreateMiniMap = Member(ui, "recreateMiniMap", () => AccessTools.Field(ui, "recreateMiniMap"));

            tryPlaceModule = (outpostData == null || prefabType == null || gapPositionInfoType == null) ? null
                : Member(builder, "TryPlaceModule", () => AccessTools.Method(builder, "TryPlaceModule",
                    new[] { outpostData, prefabType, gapPositionInfoType, typeof(Gap), typeof(float), typeof(bool), typeof(Client) }));
            clientWriteMovePending = (outpostData == null || pendingModuleType == null) ? null
                : Member(builder, "ClientWriteMovePendingOutpostModule",
                    () => AccessTools.Method(builder, "ClientWriteMovePendingOutpostModule", new[] { outpostData, pendingModuleType }));

            foreach (string name in missing) Log("not found in Home & Harbor: " + name);

            pendingGeometryOn = prefabType != null && gapPositionInfoType != null && prefabOutpostInfo != null
                && prefabGaps != null && gapInfoRect != null && gapInfoPosition != null && gapInfoGapId != null
                && pendingPrefab != null && pendingThisGap != null && pendingHallwayLength != null
                && pendingSideToAttachTo != null && uiPendingModuleElements != null;
            if (!pendingGeometryOn) Log("pending module colours and strips: off (a Home & Harbor name above is missing)");

            uiChecksOn = uiOverlapsOtherModules != null && uiBelowAirlock != null && uiAboveRestricted != null;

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
            if (markersOn && pendingGeometryOn)
            {
                liveMarkersOn = Patch(updateMiniMap, nameof(UpdateMiniMapPostfix), false, "live placement colours",
                    uiHighlightedGap, uiModulePlacementElement, uiSelectedModulePrefab, uiMovingPendingModule,
                    uiStartDragElementPositions, uiMiniMap, uiMinimapScale, uiZoom);
            }
            else if (!markersOn || !pendingGeometryOn)
            {
                Log("live placement colours: off (they need doorway colours and pending module geometry)");
            }
            if (pendingGeometryOn && uiChecksOn)
            {
                placeSnapOn = Patch(tryPlaceModule, nameof(SnapPlacePrefix), true, "snap on placement",
                    managementInstance, managementBuilderUI, uiOutpost, uiOutpostData, dataPendingModules, pendingGap,
                    uiSelectedModulePrefab, uiModulePlacementElement, uiMinimapScale, uiZoom);
                pendingSnapOn = Patch(clientWriteMovePending, nameof(SnapPendingPrefix), true, "snap for pending modules",
                    managementInstance, managementBuilderUI, uiOutpost, uiOutpostData, dataPendingModules, pendingGap,
                    uiPendingModuleElements, uiMiniMap, uiMinimapScale, uiZoom, uiRecreateMiniMap);
            }
            else
            {
                Log("snap on placement: off (a Home & Harbor name above is missing)");
                Log("snap for pending modules: off (a Home & Harbor name above is missing)");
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
            snapOn = markersOn = hallwaysOn = pendingGeometryOn = uiChecksOn = liveMarkersOn = placeSnapOn = pendingSnapOn = false;
            prefabCache.Clear();
            unreadablePrefabs.Clear();
            ClearMiniMapState();
        }

        static void ClearSideHallways()
        {
            sideHallways.Clear();
            restingPlannedHallways.Clear();
            livePlannedHallways.Clear();
            sideHallwaysUI = null;
        }

        static void ClearMiniMapState()
        {
            ClearSideHallways();
            cachedPlacedBase = null;
            cachedMiniMapUI = null;
            vanillaAppearances.Clear();
            restingAppearances.Clear();
            liveTouched.Clear();
            ghostVanillaAppearances.Clear();
            ghostElementTracked = null;
            liveActive = false;
            liveKey = null;
            hoverSnap = null;
            cachedGhostHasSnap = false;
            cachedGhostSnapDx = cachedGhostSnapDy = 0;
        }

        static PrefabData GetPrefabData(object prefab)
        {
            if (prefab == null) return null;
            if (prefabCache.TryGetValue(prefab, out PrefabData cached)) return cached;
            var info = prefabOutpostInfo.GetValue(prefab) as SubmarineInfo;
            var gapsList = new List<PrefabGap>();
            if (prefabGaps.GetValue(prefab) is IEnumerable rawGaps)
            {
                foreach (object g in rawGaps)
                {
                    if (g == null) continue;
                    var rect = (Rectangle)gapInfoRect.GetValue(g);
                    int pos = Convert.ToInt32(gapInfoPosition.GetValue(g));
                    int gapId = Convert.ToInt32(gapInfoGapId.GetValue(g));
                    bool horiz = pos == 1 || pos == 2;
                    gapsList.Add(new PrefabGap(gapId, GameView.BoxOf(rect, Vector2.Zero), horiz, pos));
                }
            }
            var flags = new List<string>();
            var moduleFlags = info?.OutpostModuleInfo?.ModuleFlags;
            if (moduleFlags != null)
            {
                foreach (Identifier flag in moduleFlags) flags.Add(flag.Value);
            }
            PrefabData data = PrefabGeometry.Read(info?.SubmarineElement, gapsList, info?.Name ?? "?", flags,
                GameView.IsDockingPortItem);
            prefabCache[prefab] = data;
            return data;
        }

        // Builds a PairRules view from placedBase plus the DLC's pending modules (in DLC order) and optional ghost
        // (last). When pendingGeometryOn is false, adds only PendingGapIds (matching v0.1.1 behaviour).
        static BuiltView BuildView(object ui, OutpostRec placedBase, object overridePending = null,
            double? overridePendingLength = null, GhostSpec ghost = null)
        {
            var built = new BuiltView();
            OutpostRec rec = GameView.CloneBase(placedBase);
            int nextModuleIndex = rec.Modules.Count > 0 ? rec.Modules.Max(m => m.Index) + 1 : 0;
            int nextEntityId = PrefabGeometry.FirstSyntheticId;

            // Adds one not-yet-built module. A prefab that cannot be read is logged once and left out, so it does not
            // turn off the colours and snaps of every other module.
            bool TryAdd(object prefab, Gap targetGap, Func<(int thisGapId, int side, double length)> read,
                out int moduleIndex, out Dictionary<int, int> gapMap)
            {
                moduleIndex = nextModuleIndex;
                gapMap = null;
                if (unreadablePrefabs.Contains(prefab)) return false;
                try
                {
                    if (!GameView.TryFindTargetGap(rec, targetGap.ID, out int? parentIdx, out Box targetGapBox,
                        out Box? parentHullBox))
                    {
                        return false;
                    }
                    var (thisGapId, side, length) = read();
                    ModuleRec m = PrefabGeometry.BuildModuleRec(GetPrefabData(prefab), moduleIndex, parentIdx,
                        targetGapBox, parentHullBox, targetGap.ID, thisGapId, side, length, ref nextEntityId,
                        out var docks, out gapMap);
                    if (m == null) return false;
                    rec.Modules.Add(m);
                    rec.Docks.AddRange(docks);
                    nextModuleIndex++;
                    return true;
                }
                catch (Exception e)
                {
                    unreadablePrefabs.Add(prefab);
                    Log("new module left out of the colours and snaps, could not read " + prefab + ": " + e.Message);
                    return false;
                }
            }

            object data = uiOutpostData.GetValue(ui);
            if (data != null && dataPendingModules.GetValue(data) is IEnumerable pending)
            {
                foreach (object pm in pending)
                {
                    if (pm == null || !(pendingGap.GetValue(pm) is Gap targetGap)) continue;
                    rec.PendingGapIds.Add(targetGap.ID);
                    if (!pendingGeometryOn) continue;
                    object prefab = pendingPrefab.GetValue(pm);
                    object thisGap = pendingThisGap.GetValue(pm);
                    if (prefab == null || thisGap == null) continue;
                    bool overridden = ReferenceEquals(pm, overridePending) && overridePendingLength.HasValue;
                    if (TryAdd(prefab, targetGap, () => (Convert.ToInt32(gapInfoGapId.GetValue(thisGap)),
                        Convert.ToInt32(pendingSideToAttachTo.GetValue(pm)),
                        overridden ? overridePendingLength.Value : Convert.ToDouble(pendingHallwayLength.GetValue(pm))),
                        out int index, out var gapMap))
                    {
                        built.PendingModuleIndices[pm] = index;
                        built.PendingGapIds[pm] = gapMap;
                    }
                }
            }
            if (ghost != null && pendingGeometryOn && ghost.TargetGap != null && ghost.Prefab != null)
            {
                rec.PendingGapIds.Add(ghost.TargetGap.ID);
                if (TryAdd(ghost.Prefab, ghost.TargetGap, () => (ghost.ThisGapId, ghost.SideToAttachTo, ghost.HallwayLength),
                    out int index, out var gapMap))
                {
                    built.GhostModuleIndex = index;
                    built.GhostGapIds = gapMap;
                }
            }
            built.View = PairRules.OutpostView(rec);
            return built;
        }

        static object BuilderUI()
        {
            object management = managementInstance.GetValue(null);
            return management == null ? null : managementBuilderUI.GetValue(management);
        }

        // UI validation (B7) -------------------------------------------------------------------------------------
        static bool RunUIChecks(object ui, GUIComponent element, Gap targetGap, out string reason)
        {
            if ((bool)uiOverlapsOtherModules.Invoke(ui, new object[] { element, targetGap }))
            {
                reason = "would overlap another module";
                return true;
            }
            if ((bool)uiBelowAirlock.Invoke(ui, new object[] { element }))
            {
                reason = "would place it below the airlock";
                return true;
            }
            var args = new object[] { element, null };
            if ((bool)uiAboveRestricted.Invoke(ui, args))
            {
                reason = "is blocked by a restricted module";
                return true;
            }
            reason = null;
            return false;
        }

        static bool CheckGhostUIBlocked(object ui, GUIComponent element, Gap targetGap, double dx, double dy, float scale,
            out string reason)
        {
            Point saved = element.RectTransform.ScreenSpaceOffset;
            var shift = new Point((int)Math.Round(dx * scale), (int)Math.Round(-dy * scale));
            try
            {
                element.RectTransform.ScreenSpaceOffset = saved + shift;
                element.RectTransform.RecalculateChildren(false);
                return RunUIChecks(ui, element, targetGap, out reason);
            }
            finally
            {
                element.RectTransform.ScreenSpaceOffset = saved;
                element.RectTransform.RecalculateChildren(false);
            }
        }

        static bool CheckPendingUIBlocked(object ui, GUIComponent element, Gap targetGap, double dx, double dy, float scale,
            GUIComponent miniMap, out string reason)
        {
            Vector2 saved = element.RectTransform.RelativeOffset;
            var shift = new Vector2((float)(dx * scale / miniMap.Rect.Width), (float)(-dy * scale / miniMap.Rect.Height));
            try
            {
                element.RectTransform.RelativeOffset = saved + shift;
                element.RectTransform.RecalculateChildren(false);
                return RunUIChecks(ui, element, targetGap, out reason);
            }
            finally
            {
                element.RectTransform.RelativeOffset = saved;
                element.RectTransform.RecalculateChildren(false);
            }
        }

        // Placed-module snap -------------------------------------------------------------------------------------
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
            BuiltView built = BuildView(ui, GameView.Read(outpost));
            var movingIndices = new HashSet<int>(moving.Select(m => m.Index));
            // Pending modules attached to a moved module move with it (B9).
            if (pendingGeometryOn && uiPendingModulesToMove.GetValue(ui) is IEnumerable movingPending)
            {
                foreach (object pm in movingPending)
                {
                    if (pm != null && built.PendingModuleIndices.TryGetValue(pm, out int idx)) movingIndices.Add(idx);
                }
            }
            Snap snap = PairRules.FindSnap(built.View, movingIndices, alongX, out string whyNot);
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

        // Placement snap (B6) ------------------------------------------------------------------------------------
        // Prefix on OutpostBuilder.TryPlaceModule(outpostData, module, thisGap, targetGap, hallwayLength, ...).
        static void SnapPlacePrefix(object __1, object __2, Gap __3, ref float __4)
        {
            if (!placeSnapOn) return;
            try
            {
                SnapOnPlace(__1, __2, __3, ref __4);
            }
            catch (Exception e)
            {
                placeSnapOn = false;
                Log("placement snap error, placement snap off for this session: " + e);
            }
        }

        static void SnapOnPlace(object prefab, object thisGap, Gap targetGap, ref float hallwayLength)
        {
            object ui = BuilderUI();
            if (ui == null || prefab == null || thisGap == null || targetGap == null) return;
            // Only snap the local client's own placement in the builder UI.
            if (!ReferenceEquals(uiSelectedModulePrefab.GetValue(ui), prefab)) return;

            var outpost = uiOutpost.GetValue(ui) as Submarine;
            var ghostElement = uiModulePlacementElement.GetValue(ui) as GUIComponent;
            if (outpost == null || ghostElement == null) return;

            PrefabData pdata = GetPrefabData(prefab);
            string name = pdata?.Name ?? "?";
            int thisGapId = Convert.ToInt32(gapInfoGapId.GetValue(thisGap));
            int side = (int)OutpostGenerator.GetGapPosition(targetGap);
            bool alongX = targetGap.IsHorizontal;
            var spec = new GhostSpec
            {
                Prefab = prefab,
                ThisGapId = thisGapId,
                TargetGap = targetGap,
                SideToAttachTo = side,
                HallwayLength = hallwayLength,
            };
            BuiltView built = BuildView(ui, GameView.Read(outpost), ghost: spec);
            if (!built.GhostModuleIndex.HasValue) return;

            float scale = (float)uiMinimapScale.GetValue(ui) * (float)uiZoom.GetValue(ui);
            if (scale <= 0f) return;
            Snap snap;
            double newLength;
            if (hoverSnap is var (gapId, ownGapId, rawLength, snappedLength, shown) && gapId == targetGap.ID
                && ownGapId == thisGapId && Math.Abs(rawLength - hallwayLength) * scale <= HoverTolerance)
            {
                snap = shown;
                newLength = snappedLength;
            }
            else
            {
                snap = PairRules.FindSnap(built.View, new HashSet<int> { built.GhostModuleIndex.Value }, alongX,
                    out string whyNot, PairRules.NEAR_MISALIGN, allowDown: true);
                if (snap == null)
                {
                    Log("no snap for " + name + ": " + whyNot);
                    return;
                }
                newLength = hallwayLength + (alongX ? snap.Dx : snap.Dy);
            }
            double d = newLength - hallwayLength;
            double outward = PairRules.OutwardHallwayLength(side, newLength);
            if (!PairRules.IsHallwayLengthValid(outward))
            {
                Log($"no snap for {name}: its hallway would be {outward:0} px long (allowed 0 to 2500)");
                return;
            }
            if (CheckGhostUIBlocked(ui, ghostElement, targetGap, alongX ? d : 0, alongX ? 0 : d, scale, out string blockReason))
            {
                Log("no snap for " + name + ": lining up with " + snap.Other.Name + " " + blockReason);
                return;
            }
            hallwayLength = (float)newLength;
            Log(PairRules.SnapMessage(name, snap));
        }

        // Pending-module drag snap (B6) --------------------------------------------------------------------------
        // Prefix on OutpostBuilder.ClientWriteMovePendingOutpostModule(outpostData, module).
        static void SnapPendingPrefix(object __1)
        {
            if (!pendingSnapOn) return;
            try
            {
                SnapPendingOnRelease(__1);
            }
            catch (Exception e)
            {
                pendingSnapOn = false;
                Log("pending snap error, pending snap off for this session: " + e);
            }
        }

        static void SnapPendingOnRelease(object pendingModule)
        {
            object ui = BuilderUI();
            if (ui == null || pendingModule == null) return;
            try
            {
                var outpost = uiOutpost.GetValue(ui) as Submarine;
                var targetGap = pendingGap.GetValue(pendingModule) as Gap;
                object prefab = pendingPrefab.GetValue(pendingModule);
                var miniMap = uiMiniMap.GetValue(ui) as GUIComponent;
                if (outpost == null || targetGap == null || prefab == null || miniMap == null) return;
                if (!(uiPendingModuleElements.GetValue(ui) is IDictionary pendingElements)
                    || !(pendingElements[pendingModule] is GUIComponent element))
                {
                    return;
                }
                string name = GetPrefabData(prefab)?.Name ?? "?";
                int side = Convert.ToInt32(pendingSideToAttachTo.GetValue(pendingModule));
                double currentLength = Convert.ToDouble(pendingHallwayLength.GetValue(pendingModule));
                bool alongX = targetGap.IsHorizontal;

                BuiltView built = BuildView(ui, GameView.Read(outpost));
                if (!built.PendingModuleIndices.TryGetValue(pendingModule, out int modIdx)) return;

                Snap snap = PairRules.FindSnap(built.View, new HashSet<int> { modIdx }, alongX,
                    out string whyNot, PairRules.NEAR_MISALIGN, allowDown: true);
                if (snap == null)
                {
                    Log("no snap for " + name + ": " + whyNot);
                    return;
                }
                double d = alongX ? snap.Dx : snap.Dy;
                double newLength = currentLength + d;
                double outward = PairRules.OutwardHallwayLength(side, newLength);
                if (!PairRules.IsHallwayLengthValid(outward))
                {
                    Log($"no snap for {name}: its hallway would be {outward:0} px long (allowed 0 to 2500)");
                    return;
                }
                float scale = (float)uiMinimapScale.GetValue(ui) * (float)uiZoom.GetValue(ui);
                if (scale <= 0f || miniMap.Rect.Width <= 0 || miniMap.Rect.Height <= 0) return;
                if (CheckPendingUIBlocked(ui, element, targetGap, snap.Dx, snap.Dy, scale, miniMap, out string blockReason))
                {
                    Log("no snap for " + name + ": lining up with " + snap.Other.Name + " " + blockReason);
                    return;
                }
                pendingHallwayLength.SetValue(pendingModule, (float)newLength);
                Log(PairRules.SnapMessage(name, snap));
            }
            finally
            {
                // Always refresh the minimap so the pending square moves and resting colours/strips update.
                uiRecreateMiniMap.SetValue(ui, true);
            }
        }

        // Doorway squares (B4) -----------------------------------------------------------------------------------
        // CreateMiniMap rebuilds every square from scratch, so this runs after each rebuild.
        static void MiniMapPostfix(object __instance)
        {
            ClearMiniMapState(); // the old boxes are gone with the old minimap
            if (!markersOn) return;
            try
            {
                Decorate(__instance);
            }
            catch (Exception e)
            {
                markersOn = false;
                ClearMiniMapState();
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
            cachedPlacedBase = GameView.Read(outpost);
            cachedMiniMapUI = ui;

            BuiltView built = BuildView(ui, cachedPlacedBase);
            var allBoxes = CollectDoorwayBoxes(ui, gapElements, built, null, captureVanilla: true);
            var marked = new HashSet<int>();
            foreach (var entry in gapElements)
            {
                if (entry.Key?.Gap != null && entry.Value != null) marked.Add(entry.Key.Gap.ID);
            }

            var (accepted, near) = PairRules.FindPairs(built.View);
            ApplyPairColours(allBoxes, accepted, near, trackLive: false);

            foreach (GUIComponent comp in vanillaAppearances.Keys)
            {
                restingAppearances[comp] = CaptureAppearance(comp);
            }

            var sideBoxes = AddSideLinkMarkers(ui, built.View, moduleElements, marked);
            // Existing side hallways get blue strips; planned hallways with a pending module get green strips.
            foreach (Pair pair in accepted.Concat(near))
            {
                if (pair.Hallway == null) continue;
                if (sideBoxes.TryGetValue(pair.A.Gap.Id, out GUIComponent a) && sideBoxes.TryGetValue(pair.B.Gap.Id, out GUIComponent b))
                {
                    sideHallways.Add((a, b, pair.Horizontal));
                }
            }
            CollectPlannedHallways(accepted, allBoxes, restingPlannedHallways);
            sideHallwaysUI = ui;
        }

        static Dictionary<int, GUIComponent> CollectDoorwayBoxes(object ui,
            Dictionary<PlacedModule.GapInfo, GUIComponent> gapElements, BuiltView built, GUIComponent ghostElement,
            bool captureVanilla)
        {
            var boxes = new Dictionary<int, GUIComponent>();
            foreach (var entry in gapElements)
            {
                Gap gap = entry.Key?.Gap;
                if (gap == null || entry.Value == null) continue;
                boxes[gap.ID] = entry.Value;
                if (captureVanilla) vanillaAppearances[entry.Value] = CaptureAppearance(entry.Value);
            }
            if (pendingGeometryOn && uiPendingModuleElements.GetValue(ui) is IDictionary pendingElements)
            {
                foreach (DictionaryEntry entry in pendingElements)
                {
                    if (entry.Key == null || !(entry.Value is GUIComponent pendingBtn)) continue;
                    if (!built.PendingGapIds.TryGetValue(entry.Key, out var gapMap)) continue;
                    CollectPrefabGapChildren(pendingBtn, gapMap, boxes, captureVanilla ? vanillaAppearances : null);
                }
            }
            if (ghostElement != null && built.GhostGapIds != null)
            {
                CollectPrefabGapChildren(ghostElement, built.GhostGapIds, boxes, null);
            }
            return boxes;
        }

        static void CollectPrefabGapChildren(GUIComponent parent, Dictionary<int, int> gapMap,
            Dictionary<int, GUIComponent> boxes, Dictionary<GUIComponent, SavedAppearance> captureTo)
        {
            foreach (GUIComponent child in parent.Children)
            {
                if (child?.UserData == null || !gapPositionInfoType.IsInstanceOfType(child.UserData)) continue;
                int prefabGapId = Convert.ToInt32(gapInfoGapId.GetValue(child.UserData));
                if (gapMap.TryGetValue(prefabGapId, out int synId))
                {
                    boxes[synId] = child;
                    if (captureTo != null) captureTo[child] = CaptureAppearance(child);
                }
            }
        }

        static void ApplyPairColours(Dictionary<int, GUIComponent> boxes, List<Pair> accepted, List<Pair> near,
            bool trackLive)
        {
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
            foreach (var entry in boxes)
            {
                if (green.Contains(entry.Key))
                {
                    SetColour(entry.Value, GUIStyle.Green);
                    entry.Value.ToolTip = string.Empty;
                    if (trackLive) liveTouched.Add(entry.Value);
                }
                else if (red.TryGetValue(entry.Key, out string text))
                {
                    SetColour(entry.Value, GUIStyle.Red);
                    entry.Value.ToolTip = text;
                    if (trackLive) liveTouched.Add(entry.Value);
                }
            }
        }

        static void CollectPlannedHallways(List<Pair> accepted, Dictionary<int, GUIComponent> boxes,
            List<(GUIComponent a, GUIComponent b, bool horizontal)> dest)
        {
            dest.Clear();
            foreach (Pair pair in accepted)
            {
                if (pair.Hallway != null) continue;
                if (!pair.A.Module.IsPending && !pair.B.Module.IsPending) continue;
                if (boxes.TryGetValue(pair.A.Gap.Id, out GUIComponent a) && boxes.TryGetValue(pair.B.Gap.Id, out GUIComponent b))
                {
                    dest.Add((a, b, pair.Horizontal));
                }
            }
        }

        static SavedAppearance CaptureAppearance(GUIComponent c) => new SavedAppearance
        {
            Color = c.Color,
            OutlineColor = c.OutlineColor,
            HoverColor = c.HoverColor,
            DisabledColor = c.DisabledColor,
            ToolTip = c.ToolTip,
        };

        static void ApplyAppearance(GUIComponent c, SavedAppearance a)
        {
            c.Color = a.Color;
            c.OutlineColor = a.OutlineColor;
            c.HoverColor = a.HoverColor;
            c.DisabledColor = a.DisabledColor;
            c.ToolTip = a.ToolTip;
        }

        static void SetColour(GUIComponent element, Color colour)
        {
            element.Color = colour;
            element.OutlineColor = colour;
            element.HoverColor = Color.Lerp(colour, Color.White, 0.5f);
            element.DisabledColor = colour;
        }

        // Live preview while placing or dragging a pending module (B5, B6 hover, B8 live strips) -----------------
        static void UpdateMiniMapPostfix(object __instance)
        {
            if (!liveMarkersOn) return;
            try
            {
                UpdateLive(__instance);
            }
            catch (Exception e)
            {
                liveMarkersOn = false;
                RestoreRestingState();
                Log("live placement error, live placement colours off for this session: " + e);
            }
        }

        static void UpdateLive(object ui)
        {
            if (!ReferenceEquals(ui, cachedMiniMapUI) || cachedPlacedBase == null) return;
            var gapElements = uiGapElements.GetValue(ui) as Dictionary<PlacedModule.GapInfo, GUIComponent>;
            if (gapElements == null) return;

            var ghostHighlight = uiHighlightedGap.GetValue(ui) as GUIComponent;
            var ghostElement = uiModulePlacementElement.GetValue(ui) as GUIComponent;
            object selectedPrefab = uiSelectedModulePrefab.GetValue(ui);
            object movingPending = uiMovingPendingModule.GetValue(ui);

            bool ghostActive = ghostHighlight != null && ghostElement != null && ghostElement.Visible && selectedPrefab != null;
            if (ghostActive)
            {
                UpdateLiveGhost(ui, gapElements, ghostHighlight, ghostElement, selectedPrefab);
            }
            else if (movingPending != null)
            {
                UpdateLivePendingDrag(ui, gapElements, movingPending);
            }
            else if (liveActive)
            {
                RestoreRestingState();
            }
        }

        static void UpdateLiveGhost(object ui, Dictionary<PlacedModule.GapInfo, GUIComponent> gapElements,
            GUIComponent ghostHighlight, GUIComponent ghostElement, object selectedPrefab)
        {
            if (!ReferenceEquals(ghostElementTracked, ghostElement))
            {
                RestoreGhostVanilla();
                ghostElementTracked = ghostElement;
                foreach (GUIComponent child in ghostElement.Children)
                {
                    if (child?.UserData != null && gapPositionInfoType.IsInstanceOfType(child.UserData))
                    {
                        ghostVanillaAppearances[child] = CaptureAppearance(child);
                    }
                }
            }
            Gap targetGap = null;
            foreach (var entry in gapElements)
            {
                if (ReferenceEquals(entry.Value, ghostHighlight)) { targetGap = entry.Key?.Gap; break; }
            }
            if (targetGap == null) { if (liveActive) RestoreRestingState(); return; }

            var sidePos = OutpostGenerator.GetGapPosition(targetGap);
            int side = (int)sidePos;
            int opposing = (int)OutpostGenerator.GetOpposingGapPosition(sidePos);
            bool horizontal = targetGap.IsHorizontal;

            GUIComponent thisGapElement = null;
            int thisGapId = -1;
            float bestDist = float.PositiveInfinity;
            foreach (GUIComponent child in ghostElement.Children)
            {
                if (child?.UserData == null || !gapPositionInfoType.IsInstanceOfType(child.UserData)) continue;
                int pos = Convert.ToInt32(gapInfoPosition.GetValue(child.UserData));
                if (pos != opposing) continue;
                float dist = horizontal
                    ? Math.Abs(child.Center.Y - ghostHighlight.Center.Y)
                    : Math.Abs(child.Center.X - ghostHighlight.Center.X);
                if (dist < bestDist)
                {
                    bestDist = dist;
                    thisGapElement = child;
                    thisGapId = Convert.ToInt32(gapInfoGapId.GetValue(child.UserData));
                }
            }
            if (thisGapElement == null) { if (liveActive) RestoreRestingState(); return; }

            float scale = (float)uiMinimapScale.GetValue(ui) * (float)uiZoom.GetValue(ui);
            if (scale <= 0f) return;
            double rawLength = horizontal
                ? (thisGapElement.Center.X - ghostHighlight.Center.X) / scale
                : -(thisGapElement.Center.Y - ghostHighlight.Center.Y) / scale;
            rawLength = (side == 1 || side == 4)
                ? Math.Clamp(rawLength, 0.0, PairRules.MAX_HALLWAY_LENGTH)
                : Math.Clamp(rawLength, -PairRules.MAX_HALLWAY_LENGTH, 0.0);
            bool vanillaBlocked = ghostElement.OutlineColor == GUIStyle.Red;

            string key = $"G:{targetGap.ID}:{thisGapId}:{Math.Round(rawLength, 1)}:{vanillaBlocked}:{placeSnapOn}";
            if (liveActive && key == liveKey)
            {
                // Vanilla UpdatePlacingNewModule resets ScreenSpaceOffset every frame, so re-apply the hover shift
                // without recomputing pairs or snaps.
                if (cachedGhostHasSnap) ApplyScreenShift(ghostElement, cachedGhostSnapDx, cachedGhostSnapDy, scale);
                return;
            }

            var spec = new GhostSpec
            {
                Prefab = selectedPrefab,
                ThisGapId = thisGapId,
                TargetGap = targetGap,
                SideToAttachTo = side,
                HallwayLength = rawLength,
            };
            BuiltView built = BuildView(ui, cachedPlacedBase, ghost: spec);
            cachedGhostHasSnap = false;
            cachedGhostSnapDx = cachedGhostSnapDy = 0;
            hoverSnap = null;

            if (placeSnapOn && !vanillaBlocked && built.GhostModuleIndex.HasValue)
            {
                Snap snap = PairRules.FindSnap(built.View, new HashSet<int> { built.GhostModuleIndex.Value },
                    horizontal, out _, PairRules.NEAR_MISALIGN, allowDown: true);
                if (snap != null)
                {
                    double d = horizontal ? snap.Dx : snap.Dy;
                    double snappedLength = rawLength + d;
                    if (PairRules.IsPendingHallwayLengthValid(side, snappedLength)
                        && !CheckGhostUIBlocked(ui, ghostElement, targetGap, snap.Dx, snap.Dy, scale, out _))
                    {
                        cachedGhostHasSnap = true;
                        cachedGhostSnapDx = snap.Dx;
                        cachedGhostSnapDy = snap.Dy;
                        hoverSnap = (targetGap.ID, thisGapId, rawLength, snappedLength, snap);
                        spec.HallwayLength = snappedLength;
                        built = BuildView(ui, cachedPlacedBase, ghost: spec);
                        ApplyScreenShift(ghostElement, snap.Dx, snap.Dy, scale);
                    }
                }
            }

            ApplyLiveState(ui, gapElements, built, ghostElement, key);
        }

        static void UpdateLivePendingDrag(object ui, Dictionary<PlacedModule.GapInfo, GUIComponent> gapElements,
            object movingPending)
        {
            if (!(uiPendingModuleElements.GetValue(ui) is IDictionary pendingElements)
                || !(pendingElements[movingPending] is GUIComponent pendingBtn))
            {
                return;
            }
            var startPositions = uiStartDragElementPositions.GetValue(ui) as Dictionary<GUIComponent, Vector2>;
            var miniMap = uiMiniMap.GetValue(ui) as GUIComponent;
            var targetGap = pendingGap.GetValue(movingPending) as Gap;
            float scale = (float)uiMinimapScale.GetValue(ui) * (float)uiZoom.GetValue(ui);
            if (startPositions == null || !startPositions.TryGetValue(pendingBtn, out Vector2 startOffset)
                || miniMap == null || targetGap == null || scale <= 0f)
            {
                return;
            }

            Vector2 deltaRel = pendingBtn.RectTransform.RelativeOffset - startOffset;
            double baseLength = Convert.ToDouble(pendingHallwayLength.GetValue(movingPending));
            double deltaWorld = targetGap.IsHorizontal
                ? deltaRel.X * miniMap.Rect.Width / scale
                : -deltaRel.Y * miniMap.Rect.Height / scale;
            double liveLength = baseLength + deltaWorld;

            string key = $"P:{RuntimeHelpers.GetHashCode(movingPending)}:{Math.Round(liveLength, 1)}";
            if (liveActive && key == liveKey) return;

            cachedGhostHasSnap = false;
            BuiltView built = BuildView(ui, cachedPlacedBase, overridePending: movingPending, overridePendingLength: liveLength);
            ApplyLiveState(ui, gapElements, built, null, key);
        }

        static void ApplyLiveState(object ui, Dictionary<PlacedModule.GapInfo, GUIComponent> gapElements,
            BuiltView built, GUIComponent ghostElement, string key)
        {
            // Reset all doorway squares to vanilla before applying the live pair colours, so any pair that broke
            // during the move stops looking green/red while the move is in progress.
            foreach (var entry in vanillaAppearances) ApplyAppearance(entry.Key, entry.Value);
            foreach (var entry in ghostVanillaAppearances) ApplyAppearance(entry.Key, entry.Value);
            liveTouched.Clear();

            var boxes = CollectDoorwayBoxes(ui, gapElements, built, ghostElement, captureVanilla: false);
            var (accepted, near) = PairRules.FindPairs(built.View);
            ApplyPairColours(boxes, accepted, near, trackLive: true);
            CollectPlannedHallways(accepted, boxes, livePlannedHallways);

            liveActive = true;
            liveKey = key;
        }

        static void RestoreRestingState()
        {
            foreach (var entry in restingAppearances) ApplyAppearance(entry.Key, entry.Value);
            RestoreGhostVanilla();
            liveTouched.Clear();
            livePlannedHallways.Clear();
            liveActive = false;
            liveKey = null;
            hoverSnap = null;
            cachedGhostHasSnap = false;
            cachedGhostSnapDx = cachedGhostSnapDy = 0;
        }

        static void RestoreGhostVanilla()
        {
            foreach (var entry in ghostVanillaAppearances) ApplyAppearance(entry.Key, entry.Value);
            ghostVanillaAppearances.Clear();
            ghostElementTracked = null;
        }

        static void ApplyScreenShift(GUIComponent element, double dx, double dy, float scale)
        {
            var shift = new Point((int)Math.Round(dx * scale), (int)Math.Round(-dy * scale));
            element.RectTransform.ScreenSpaceOffset += shift;
            element.RectTransform.RecalculateChildren(false);
        }

        // Blue side-link boxes (existing side hallways) ----------------------------------------------------------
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

        // Side hallway strips (existing blue + planned green, B8) ------------------------------------------------
        // DrawMiniMap is the minimap container's draw callback, run every frame inside the container's scissor
        // rectangle (GUICustomComponent with HideElementsOutsideFrame), so the strips are clipped to the map as the
        // game's own hallways are. Each strip is drawn from the boxes' live screen rects, so it follows a drag.
        static void DrawMiniMapPostfix(object __instance, SpriteBatch __0)
        {
            if (!hallwaysOn || __instance != sideHallwaysUI) return;
            var planned = liveActive ? livePlannedHallways : restingPlannedHallways;
            if (sideHallways.Count == 0 && planned.Count == 0) return;
            try
            {
                DrawStrips(__instance, __0, sideHallways, SideLinkColor);
                DrawStrips(__instance, __0, planned, GUIStyle.Green);
            }
            catch (Exception e)
            {
                hallwaysOn = false;
                ClearSideHallways();
                Log("side hallway strip error, strips off for this session: " + e);
            }
        }

        static void DrawStrips(object ui, SpriteBatch spriteBatch,
            List<(GUIComponent a, GUIComponent b, bool horizontal)> strips, Color colour)
        {
            if (strips.Count == 0) return;
            var container = uiContainer.GetValue(ui) as GUIComponent;
            if (container == null || spriteBatch == null) return;
            Color fill = colour * 0.3f, hatch = colour * 0.8f;
            foreach (var (boxA, boxB, horizontal) in strips)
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
                GUI.DrawRectangle(spriteBatch, rect, colour, isFilled: false, thickness: 2f);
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
