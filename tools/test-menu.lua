-- Tests for Menu.lua: the menu descriptions GG builds, picking, and that
-- without the Gamepad UI every call goes to Blizzard's own menus and popups.
local function stub(name, value) _G[name] = value end
stub("Enum", { InputDeviceInterfaceType = { KeyboardAndMouse = 0, Gamepad = 1 } })
local style = 0
stub("C_InputInterfaceStyle", { GetCurrentStyle = function() return style end })
stub("MenuResponse", { Open = 1, Refresh = 2, Close = 3, CloseAll = 4 })
local reported
stub("geterrorhandler", function() return function(err) reported = err end end)

local calls = {}
stub("MenuUtil", { CreateContextMenu = function(owner, gen) calls[#calls + 1] = { "context", owner, gen } end })
stub("StaticPopup_Show", function(which, a1, a2, data) calls[#calls + 1] = { "popup", which, a1, a2, data } end)
stub("CreateFrame", function(kind, _, parent, template)
    calls[#calls + 1] = { "frame", kind, parent, template }
    return { SetWidth = function(self, w) self.width = w end }
end)
stub("StaticPopupDialogs", {})

local ns = {}
assert(loadfile("../GuildGatekeeper/Menu.lua"))("GuildGatekeeper", ns)
local Menu = ns.Menu

local function check(cond, msg) if not cond then error("FAIL: " .. msg, 2) end end

-- Keyboard and mouse: read at load.
check(Menu.GamepadUI() == false, "keyboard/mouse style is not the Gamepad UI")

-- Descriptions
local picked
local root = Menu.NewRoot()
root:CreateTitle("Pick one")
root:CreateRadio("Ten", function(v) return picked == v end, function(v) picked = v end, 10)
root:CreateRadio("Twenty", function(v) return picked == v end, function(v) picked = v end, 20)
root:CreateDivider()
local sub = root:CreateButton("More")
sub:CreateRadio("Thirty", function(v) return picked == v end, function(v) picked = v end, 30)
local off = root:CreateButton("Disabled", function() error("never runs") end)
off:SetEnabled(false)
check(#root.items == 6, "six top-level items")
check(root.items[1].kind == "title" and root.items[4].kind == "divider", "kinds")
check(#sub.items == 1, "submenu holds its own items")
check(off.enabled == false, "SetEnabled(false)")
check(Menu.FindSelected(root) == nil, "nothing selected yet")

-- Picking a radio runs its handler with its data; the menu closes (no Refresh).
check(Menu.Run(root.items[3]) == false, "radio pick closes the menu")
check(picked == 20, "radio handler got its data")
check(Menu.FindSelected(root).text == "Twenty", "selected radio found")
Menu.Run(sub.items[1])
check(Menu.FindSelected(root).text == "Thirty", "selected radio found in a submenu")

-- A handler returning MenuResponse.Refresh keeps the menu open.
local count = 0
local keep = root:CreateCheckbox("Keep open", function() return count > 0 end,
    function() count = count + 1 return MenuResponse.Refresh end)
check(Menu.Run(keep) == true, "Refresh keeps the menu open")
check(count == 1 and Menu.Selected(keep), "checkbox toggled")
local btn = root:CreateButton("Go", function(data) count = count + data end, 5)
check(Menu.Run(btn) == false and count == 6, "button runs with its data and closes")

-- A generator that errors still yields a (partial) root, and the error is reported.
local partial = Menu.Build(function(_, r) r:CreateTitle("x") error("boom") end, {})
check(reported and tostring(reported):find("boom") and #partial.items == 1, "generator errors reach the error handler")
local built = Menu.Build(function(owner, r) r:CreateButton(owner.name) end, { name = "Owner" })
check(built.items[1].text == "Owner", "generator gets the owner and the root")

-- Popup text: StaticPopup-style %s arguments.
check(Menu.PopupText({ text = "Delete \"%s\"?" }, "Raider") == "Delete \"Raider\"?", "one arg")
check(Menu.PopupText({ text = "In %s %s." }, "Trade", "just now") == "In Trade just now.", "two args")
check(Menu.PopupText({ text = "No args" }) == "No args", "no args")
check(Menu.PopupText({ text = "%s" }) == "", "missing arg becomes empty")

-- Without the Gamepad UI: Blizzard's own.
calls = {}
local owner = {}
local gen = function() end
Menu.Context(owner, gen)
check(calls[1][1] == "context" and calls[1][2] == owner and calls[1][3] == gen, "context menu goes to MenuUtil")
Menu.Popup("GUILDGATEKEEPER_X", "a", "b", 7)
check(calls[2][1] == "popup" and calls[2][2] == "GUILDGATEKEEPER_X" and calls[2][5] == 7, "popup goes to StaticPopup_Show")
local parent = {}
local dd = Menu.Dropdown(parent, 120)
check(calls[3][2] == "DropdownButton" and calls[3][3] == parent and calls[3][4] == "WowStyle1DropdownTemplate",
    "dropdown is Blizzard's DropdownButton")
check(dd.width == 120, "dropdown width set")

-- The Gamepad UI style is read at load.
style = 1
local ns2 = {}
assert(loadfile("../GuildGatekeeper/Menu.lua"))("GuildGatekeeper", ns2)
check(ns2.Menu.GamepadUI() == true, "Gamepad UI style detected")
-- Popup with no StaticPopupDialogs entry: nothing shown, no error.
calls = {}
check(ns2.Menu.Popup("MISSING") == nil and #calls == 0, "unknown popup is ignored with the Gamepad UI")

print("test-menu: all passed")
