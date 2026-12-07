-- luacheck config for Outpost Module Multi-Connections. Run from the repo root:
--   luacheck OutpostMultiConnect/Lua tests/run_tests.lua
-- MoonSharp (the LuaCs interpreter) is close to Lua 5.2.
std = "lua52"
max_line_length = 120

-- Engine globals provided by LuaCs, read-only for the mod.
local luacs_globals = {
    "Hook", "Game", "LuaUserData", "Vector2", "Submarine", "Level",
}

-- The mod defines no global. It reads OMC_TEST, which only the test runner sets, and stores its test API there
-- (a field write, so OMC_TEST is listed as a global, not a read-only one).
files["OutpostMultiConnect/Lua"] = {
    globals = { "OMC_TEST" },
    read_globals = luacs_globals,
}

-- The test runner defines stubs for the same globals, sets OMC_TEST, and swaps print to capture log lines.
files["tests/run_tests.lua"] = {
    globals = {
        "Hook", "Game", "LuaUserData", "Vector2", "Submarine", "Level", "OMC_TEST", "print",
    },
}
