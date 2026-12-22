-- The manifest, the embedded material and a silent login. WowTestKit's
-- Kit.checkToc first (interface, version token, every file exists, listed
-- once), then GAB's own.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

Kit.checkToc(TOC)
local toc = io.open(TOC):read("*a")
check(toc:find("## SavedVariables: GlassActionBarsDB", 1, true), "saved variables declared")
check(toc:find("## X-Curse-Project-ID: 1744070", 1, true), "the CurseForge project")
check(toc:find("## X%-Wago%-ID: aND9586o\r?\n"), "the Wago project")
-- Dependencies go provider -> GAB only: GAB never names a provider.
check(not toc:find("## OptionalDeps", 1, true) and not toc:find("## Dependencies", 1, true),
    "no dependency on any other addon")
-- The embedded material loads before any of our files: Glass.lua calls
-- LibStub("LibGlass-1.0") at file scope.
eq(tocLines()[1], LIBGLASS_XML, "LibGlass-1.0 loads first")
eq(tocFiles()[1], "Compat.lua", "Compat is the first of our own files")
eq(tocFiles()[#tocFiles()], "GlassActionBars.lua", "the bootstrap loads last")

loadAddon()

-- Every texture the material names ships with the library.
local root = libGlassRoot()
for size, S in pairs(GlassActionBars.Glass.SIZES) do
    for _, key in ipairs({ "mask", "rim", "dark", "shadow" }) do
        local f = root .. "/Media/" .. S[key] .. ".tga"
        check(io.open(f, "rb") ~= nil, size .. " texture exists: " .. f)
    end
end
-- Glass.MEDIA points into the embedded copy, where the packager puts it.
eq(GlassActionBars.Glass.STYLE.thinRim, true, "the clean material (LibGlass r6): thin rims")
eq(GlassActionBars.Glass.STYLE.grain, 0, "  no grain")
eq(GlassActionBars.Glass.MEDIA, "Interface\\AddOns\\GlassActionBars\\Libs\\LibGlass-1.0\\Media\\",
    "MEDIA is the embedded copy's")
eq(GlassActionBars.MEDIA, "Interface\\AddOns\\GlassActionBars\\Media\\", "our own media folder")

-- The button skin's textures ship with the library (LibGlass r13, #105), as
-- uncompressed 32-bit TGA; the sizes GAB's builder had (body_mask_small's 32).
for _, asset in ipairs({ { "button_rim", 32 }, { "button_gloss", 64 }, { "button_socket_rim", 32 },
                         { "button_socket_shade", 32 }, { "button_halo" }, { "button_ripple" }, { "button_mask" } }) do
    local f = io.open(root .. "/Media/" .. asset[1] .. ".tga", "rb")
    check(f ~= nil, "the skin's texture ships with the library: " .. asset[1])
    if f then
        local h = f:read(18)
        f:close()
        eq(h:byte(3), 2, asset[1] .. ": uncompressed truecolour")
        if asset[2] then
            eq(h:byte(13) + 256 * h:byte(14), asset[2], asset[1] .. ": width")
            eq(h:byte(15) + 256 * h:byte(16), asset[2], asset[1] .. ": height")
        end
        eq(h:byte(17), 32, asset[1] .. ": alpha channel")
    end
end

-- No build is recorded or announced (#114): the whole login, on a build nobody
-- measured, prints nothing, whatever the version. The token is put together
-- here, or the packager would replace it.
for _, version in ipairs({ "dev", "@project" .. "-version@", "v1.2.1" }) do
    for _, initial in ipairs({ true, false }) do
        dofile("tests/wow_stubs.lua")
        GlassActionBars, GlassActionBarsDB = nil, nil
        WoW.addonVersion = version
        GetBuildInfo = function() return "1.60.1", "79999", "x", 16001 end
        local from = #WoW.chat
        loadAddon({ initialLogin = initial })
        WoW.fire("SPELLS_CHANGED")
        WoW.fire("PLAYER_ENTERING_WORLD", false, false)   -- then a zone change
        WoW.step(1)   -- its timers too
        local what = version .. (initial and " at login" or " on a /reload")
        eq(GlassActionBars.API.ClientBuild(), "1.60.1.79999", what .. ": another build")
        eq(table.concat(WoW.chat, " / ", from + 1), "", "  prints nothing")
    end
end

done("test_toc")
