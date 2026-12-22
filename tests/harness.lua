-- harness.lua: the addon loader and chat helpers. dofile it after wow_stubs.lua.
-- GlassMail's harness (GlassChat's, trimmed): no plugins, one embedded library.
-- check / eq / done are WowTestKit's (tests/kit.lua loads them).

TOC = "GlassActionBars.toc"

-- Every file line of the TOC, in load order (our .lua files and the embedded
-- library's .xml).
function tocLines() return Kit.tocLines(TOC) end

-- Lua files listed in the TOC, in load order.
function tocFiles() return Kit.tocFiles(TOC) end

-- The embedded library comes from a checkout, not from Libs\ (gitignored,
-- filled by the packager): $LIBGLASS, else ..\LibGlass. No checkout fails the
-- run loudly; a silently skipped library would test nothing.
LIBGLASS_XML = "Libs\\LibGlass-1.0\\LibGlass-1.0.xml"
LIBS = {
    [LIBGLASS_XML] = { env = "LIBGLASS", dir = "../LibGlass", xml = "LibGlass-1.0.xml" },
}

function libRoot(line)
    local L = LIBS[line]
    local root = (os.getenv(L.env) or L.dir):gsub("\\", "/"):gsub("/$", "")
    local f = io.open(root .. "/" .. L.xml, "rb")
    if not f then
        error(L.xml .. " checkout not found at " .. root .. ": clone it there or set " .. L.env, 0)
    end
    f:close()
    return root
end
function libGlassRoot() return libRoot(LIBGLASS_XML) end

-- The Lua files a library's XML loads, as paths, in order.
function libScripts(line)
    local L, root = LIBS[line], libRoot(line)
    local f = assert(io.open(root .. "/" .. L.xml, "rb"))
    local xml = f:read("*a"):gsub("<!%-%-.-%-%->", "")   -- listed in a comment is not loaded
    f:close()
    local files = {}
    for file in xml:gmatch('<Script%s+file="([^"]+)"') do
        local path = root .. "/" .. file:gsub("\\", "/")
        local src = io.open(path, "rb")
        if not src then error(L.xml .. " at " .. root .. " is missing " .. file, 0) end
        src:close()
        files[#files + 1] = path
    end
    if #files == 0 then error(L.xml .. " at " .. root .. " lists no Script files", 0) end
    return files
end

-- The ForeverProbe host, for the probe's tests (GlassChat's loader): from
-- $FOREVERPROBE or ../ForeverProbe. It is private and local only, so with
-- FOREVERPROBE_OPTIONAL=1 (CI) a missing checkout skips the test file.
function loadForeverProbe()
    local root = (os.getenv("FOREVERPROBE") or "../ForeverProbe"):gsub("\\", "/"):gsub("/$", "")
    local toc = io.open(root .. "/ForeverProbe.toc", "rb")
    if not toc then
        if os.getenv("FOREVERPROBE_OPTIONAL") == "1" then
            io.write("SKIPPED: ForeverProbe isn't here (private, local only); the probe tests run locally\n")
            os.exit(0)
        end
        error("ForeverProbe checkout not found at " .. root .. ": clone it there or set FOREVERPROBE", 0)
    end
    local files = {}
    for line in toc:read("*a"):gmatch("[^\r\n]+") do
        if line:match("%.lua$") and not line:match("^#") then files[#files + 1] = root .. "/" .. line end
    end
    toc:close()
    for _, file in ipairs(files) do assert(loadfile(file))("ForeverProbe", {}) end
    WoW.fire("ADDON_LOADED", "ForeverProbe")
    return ForeverProbe
end

-- Load the addon the way the client does: every TOC file with (name, ns), the
-- library's XML expanded in place, then ADDON_LOADED, PLAYER_LOGIN,
-- PLAYER_ENTERING_WORLD (isInitialLogin, isReloadingUi: a login, or a /reload
-- with opts.initialLogin = false).
function loadAddon(opts)
    opts = opts or {}
    local ns = {}
    for _, line in ipairs(tocLines()) do
        local files = { line }
        if LIBS[line] then
            files = libScripts(line)
        elseif not line:match("%.lua$") then
            error("the harness can't load TOC line " .. line, 0)
        end
        for _, file in ipairs(files) do
            assert(loadfile((file:gsub("\\", "/"))))("GlassActionBars", ns)
        end
    end
    if opts.db then GlassActionBarsDB = opts.db end
    WoW.fire("ADDON_LOADED", "GlassActionBars")
    if opts.beforeLogin then opts.beforeLogin(GlassActionBars) end   -- e.g. a provider's own files
    WoW.fire("PLAYER_LOGIN")
    WoW.fire("PLAYER_ENTERING_WORLD", opts.initialLogin ~= false, opts.initialLogin == false)
    WoW.tick()
    return GlassActionBars
end

-- The skin's parity with GAB's own builder before LibGlass r13 (#105): its
-- numbers written out here, never read from the library, so the library's
-- paint is checked against them.
PARITY = { HIGHLIGHT = 0.4, EMPTY = { hidden = 0, faint = 0.25, half = 0.5, full = 1 } }

-- The frosted empty slot's fill: a neutral grey on Pearl, a cool one otherwise.
function PARITY.frost(GAB)
    local B = GAB.Buttons
    local g = B.Tune("frostGrey")
    if GAB.GlassPreset == "pearl" then return { g, g, g, B.Tune("frostAlpha") } end
    return { g, math.min(1, g + 0.01), math.min(1, g + 0.04), B.Tune("frostAlpha") }
end

-- One of the library's own textures (the skin's are there now).
function PARITY.media(name) return GlassActionBars.Glass.MEDIA .. name end

-- What the old theme callback returned for a button, read back from its
-- paint: the wash and body factors, and the frosted fill when it is the one
-- painted (body 1: the fill's own alpha).
function PARITY.scale(GAB, s)
    local g, STYLE = s.g, GAB.Glass.STYLE
    local built = g.tint.glassColor or STYLE.tint
    local c = g.tint._color or {}
    local grad = g.wash._gradient and g.wash._gradient[3]
    local wash = (STYLE.wash or 0) > 0 and (grad and grad.a or 0) / STYLE.wash or 0
    local frost = PARITY.frost(GAB)
    local function near(a, b) return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 1e-6 end
    if near(c[1], frost[1]) and near(c[2], frost[2]) and near(c[3], frost[3]) and near(c[4], frost[4]) then
        return wash, 1, { c[1], c[2], c[3], c[4] }
    end
    return wash, (c[4] or 0) / built[4], nil
end

-- Chat lines printed since the last call.
local seenChat = 0
function newChat()
    local lines = {}
    for i = seenChat + 1, #WoW.chat do lines[#lines + 1] = WoW.chat[i] end
    seenChat = #WoW.chat
    return lines
end

function chatHas(pattern)
    for _, line in ipairs(WoW.chat) do
        if line:find(pattern) then return true end
    end
    return false
end
