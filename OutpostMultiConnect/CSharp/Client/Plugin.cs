using System;
using Barotrauma;
using Barotrauma.LuaCs;

namespace OutpostMultiConnect
{
    // Optional C# part of the mod (needs CsForBarotrauma). Client only: the Home & Harbor builder screen is client
    // code. The Lua part works without it.
    public sealed class OutpostMultiConnectPlugin : IAssemblyPlugin
    {
        public void PreInitPatching() { }

        // The DLC's assembly may load after this one: if a DLC type is missing now, try again once loading is done
        // and only then log what is missing.
        public void Initialize() => Apply(false);

        public void OnLoadCompleted() => Apply(true);

        public void Dispose()
        {
            try
            {
                BuilderPatches.Remove();
            }
            catch (Exception e)
            {
                BuilderPatches.Log("unpatch failed: " + e.Message);
            }
        }

        static void Apply(bool logMissing)
        {
            try
            {
                if (!BuilderPatches.TryApply(logMissing) || !logMissing) return;
                BuilderPatches.Log(BuilderPatches.AnyFeatureOn ? "builder screen part loaded (C#)"
                    : "builder screen part loaded, all features off (Home & Harbor names not found)");
            }
            catch (Exception e)
            {
                BuilderPatches.Log("builder screen part failed to load: " + e);
            }
        }
    }
}
