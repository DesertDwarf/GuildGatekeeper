-- Guild Gatekeeper: a section in EllesmereUI's options window (EUI plugin API,
-- see PLUGINS_API.md in the EllesmereUI repo). Optional: without EUI this
-- file does nothing and GG's own Settings page is the only place for these
-- options. Both places read and write the same saved settings.
local ADDON_NAME, ns = ...

local EUIOptions = {}
ns.EUIOptions = EUIOptions

local PLUGIN_ID = ADDON_NAME   -- EUI asks for the folder name
local MODULE_KEY = "Settings"

local function Settings() return ns.db and ns.db.settings or {} end

-- Re-read the values shown on GG's EUI page, if it is the page on screen.
function EUIOptions.Refresh()
    if not (EllesmereUI and EllesmereUI.GetPluginModuleKey and EllesmereUI.GetActiveModule) then return end
    local key = EllesmereUI.GetPluginModuleKey(PLUGIN_ID, MODULE_KEY)
    if key and EllesmereUI:GetActiveModule() == key then EllesmereUI:RefreshPage() end
end

local function BuildPage(_, parent, yOffset)
    local W = EllesmereUI.Widgets
    local y = yOffset
    local _, h
    local hasSkinAPI = EllesmereUI.RegisterSkin and true or false

    _, h = W:SectionHeader(parent, "GUILD DATA", y); y = y - h
    _, h = W:Toggle(parent, "Share my spec, item level, gear, and professions", y,
        function() return ns.Comms.IsSharing() end,
        function(v) ns.Comms.SetSharing(v) end,
        "Only guildmates who also run Guild Gatekeeper receive it. Turning this off stops new updates; "
        .. "what you already shared stays with them, marked with the date it was shared. "
        .. "On or off, you still see what other guildmates share."); y = y - h

    _, h = W:Toggle(parent, "Inspect guildmates I target or group with", y,
        function() return ns.Inspect.IsEnabled() end,
        function(v) ns.Inspect.SetEnabled(v); ns.UI.RefreshSettings() end,
        "Fills in spec (retail only), item level, and gear for members who don't share, out of combat. "
        .. "Each member is inspected at most every 30 minutes."); y = y - h

    -- Declared main: the player's characters GG has seen log in.
    local values, order = { none = "Not set" }, { "none" }
    for _, c in ipairs(ns.Declared.MyCharacters()) do
        values[c.guid] = c.name
        order[#order + 1] = c.guid
    end
    _, h = W:Dropdown(parent, "My main character", y, values,
        function() return ns.Declared.MyMain() or "none" end,
        function(v) ns.Declared.SetMyMain(v ~= "none" and v or nil) end, order,
        "Shown to guildmates who run Guild Gatekeeper, as a hint for officers; it doesn't change their alt links. "
        .. "Log in once on each of your characters so Guild Gatekeeper knows they're yours."); y = y - h

    _, h = W:SectionHeader(parent, "APPEARANCE", y); y = y - h
    if hasSkinAPI then
        _, h = W:Toggle(parent, "Use the EllesmereUI theme", y,
            function() return Settings().useEllesmere ~= false end,
            function(v)
                ns.db.settings.useEllesmere = v and true or false
                -- EUI's own popup: Blizzard's would open behind EUI's window.
                if EllesmereUI.ShowConfirmPopup then
                    EllesmereUI:ShowConfirmPopup({
                        title = "Guild Gatekeeper",
                        message = "Reload the interface now to apply the theme change?",
                        confirmText = "Reload Now", cancelText = "Later",
                        reload = true,
                    })
                else
                    ns.UI.PromptReload()
                end
                ns.UI.RefreshSettings()
            end,
            "Takes effect after a reload. Without it, Guild Gatekeeper uses Blizzard's standard look."); y = y - h
    end
    _, h = W:Toggle(parent, "Show the guild crest in the sidebar", y,
        function() return Settings().showCrest ~= false end,
        function(v)
            ns.db.settings.showCrest = v and true or false
            ns.UI.RefreshGuildHeader()
            ns.UI.RefreshSettings()
        end,
        "Guilds that haven't designed a crest never show one."); y = y - h

    _, h = W:Toggle(parent, "Show the minimap button", y,
        function() return ns.Minimap.IsShown() end,
        function(v) ns.Minimap.SetShown(v) end,
        "Left-click opens or closes Guild Gatekeeper; right-click goes to a section. "
        .. "On retail, Guild Gatekeeper is also in the addons menu by the minimap."); y = y - h

    _, h = W:Toggle(parent, "Add rank and main/alt to guildmates' tooltips", y,
        function() return ns.Tooltips.IsEnabled() end,
        function(v) ns.Tooltips.SetEnabled(v); ns.UI.RefreshSettings() end,
        "Hovering a guildmate's character shows their rank, whether it's a main or an alt, "
        .. "and their spec and item level when Guild Gatekeeper knows them."); y = y - h

    _, h = W:Toggle(parent, "Show mains' names in guild chat", y,
        function() return ns.ChatMains.IsEnabled() end,
        function(v) ns.ChatMains.SetEnabled(v); ns.UI.RefreshSettings() end,
        "A message from an alt starts with its main's name in gray. Guild and officer chat; only you see it."); y = y - h

    _, h = W:Toggle(parent, "Show the Getting started page", y,
        function() return not ns.db.settings.hideGuide end,
        function(v) ns.UI.SetGuideHidden(not v) end,
        "Hide it once you're done with it; turn this back on to bring it back."); y = y - h

    _, h = W:Toggle(parent, "Tell me when a newer version is out", y,
        function() return ns.Version.Enabled() end,
        function(v) ns.Version.SetEnabled(v); ns.UI.RefreshSettings() end,
        "One line in chat per session when guildmates run a newer Guild Gatekeeper than you."); y = y - h

    _, h = W:SectionHeader(parent, "WINDOW", y); y = y - h
    local scaleValues, scaleOrder = {}, {}
    for _, pct in ipairs(ns.UI.SCALES) do
        scaleValues[pct] = pct .. "%"
        scaleOrder[#scaleOrder + 1] = pct
    end
    _, h = W:Dropdown(parent, "Window size", y, scaleValues,
        function() return ns.UI.GetScale() end,
        function(v) ns.UI.SetScale(v) end, scaleOrder,
        "Makes the whole Guild Gatekeeper window, text included, larger or smaller. Shortcut: hold Ctrl and scroll over the window."); y = y - h
    _, h = W:Dropdown(parent, "Member details", y, { inside = "Inside the window", beside = "Beside the window" },
        function() return ns.UI.DetailBeside() and "beside" or "inside" end,
        function(v) ns.UI.SetDetailBeside(v == "beside"); ns.UI.RefreshSettings() end, { "inside", "beside" },
        "Where the roster's member details go: at the right of the list, or in a panel of their own beside the window."); y = y - h
    _, h = W:WideButton(parent, "Reset window size and position", y, function() ns.UI.ResetWindow() end, 320); y = y - h
    _, h = W:WideButton(parent, "Open Guild Gatekeeper", y, function()
        -- EUI's options window sits above GG; close it so GG isn't hidden behind.
        if EllesmereUI.Hide then EllesmereUI:Hide() end
        ns.UI.Show()
    end, 320); y = y - h

    return math.abs(y)
end

if EllesmereUI and EllesmereUI.RegisterPlugin then
    EllesmereUI.RegisterPlugin(PLUGIN_ID, {
        label = "Guild Gatekeeper",
        modules = {
            {
                key = MODULE_KEY,
                title = "Settings",
                description = "Guild Gatekeeper's options. The same options are on the Settings page of the Guild Gatekeeper window.",
                pages = { "General" },
                buildPage = BuildPage,
                -- Rebuilt (not just re-read): the character list can change.
                onPageCacheRestore = function() EllesmereUI:RefreshPage(true) end,
            },
        },
    })
end
