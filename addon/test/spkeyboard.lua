-- What SPKeyboard says is under the cursor, against a mock WoW API: the message's last three bytes, read back from
-- the strip. Lua 5.1 code; run with any Lua (test.sh). Usage: lua spkeyboard.lua <path to SPKeyboard.lua>
local now, cx, cy, foci, strip = 0, 0, 0, {}, nil
local Frame = {}; Frame.__index = Frame
local function frame(kind, parent, fields)
    local f = setmetatable({ kind = kind, parent = parent }, Frame)
    for k, v in pairs(fields or {}) do f[k] = v end
    return f
end
function Frame:GetObjectType() return self.kind end
function Frame:GetParent() return self.parent end
function Frame:GetName() return self.name end
function Frame:IsForbidden() return self.forbidden or false end
function Frame:IsProtected() return self.protected or false end
function Frame:GetAttribute() return self.type end
function Frame:IsMouseWheelEnabled() return self.wheel or false end
function Frame:GetEffectiveScale() return 0.5 end
function Frame:GetWidth() return 2000 end
function Frame:GetHeight() return 1400 end
function Frame:SetScript(_, fn) self.update = fn end
for _, name in ipairs({ "SetFrameStrata", "SetFrameLevel", "EnableMouse", "SetPoint", "SetHeight" }) do Frame[name] = function() end end
function Frame:CreateTexture()
    self.blocks = self.blocks or {}
    local t = { ClearAllPoints = function() end, SetPoint = function() end, SetSize = function() end }
    function t:SetColorTexture(r, g, b) self.rgb = { r, g, b } end
    self.blocks[#self.blocks + 1] = t
    return t
end
UIParent, WorldFrame, Minimap = frame("Frame"), frame("Frame"), nil
Minimap = frame("Minimap", UIParent, { wheel = true })
function CreateFrame(kind, _, parent) strip = frame(kind, parent); return strip end
function GetPhysicalScreenSize() return 2000, 1400 end
function GetCurrentKeyBoardFocus() end
function GetMouseFoci() return foci end
function GetCursorPosition() return cx, cy end
function GetTime() return now end
dofile(assert(arg[1]))

local function byte(n)  -- of the message: the frame's header is 5 bytes
    local v = 0
    for bit = (n + 5) * 8, (n + 5) * 8 + 7 do
        v = v * 2 + strip.blocks[math.floor(bit / 3) + 1].rgb[bit % 3 + 1]
    end
    return v
end
local function at(f, x, y)
    foci, cx, cy = { f }, x or cx, y or cy
    strip.update()
    return byte(16)
end
local function check(ok, what) if not ok then error(what, 2) end end
local WORLD, WINDOW, LIST, BUTTON, MOVED = 1, 2, 3, 4, 5

check(at(nil, 500, 350) == WORLD and byte(17) == 32 and byte(18) == 32, "nothing there is the world, in the middle")
check(at(WorldFrame) == WORLD, "the world frame too")
local panel = frame("Frame", UIParent)
check(at(frame("Button", panel), 10, 690) == WINDOW and byte(17) == 0 and byte(18) == 63, "a window, top left")
local list = frame("Frame", panel, { wheel = true })
check(at(frame("Button", frame("Frame", list))) == LIST, "a row of a list")
check(at(Minimap) == WINDOW, "the minimap zooms, it doesn't scroll")
check(at(frame("Button", frame("ScrollFrame", panel, { wheel = true, ZoomIn = print }))) == WINDOW, "nor does the world map")
check(not strip.parent, "the strip stays when the UI is hidden")
local bar = frame("Frame", panel, { wheel = true, isScrollController = true, Track = {} })
check(at(frame("Button", frame("Frame", bar))) == BUTTON, "a scroll bar's thumb is dragged")
check(at(frame("Slider", list)) == BUTTON and at(frame("EditBox", list)) == BUTTON, "a slider and a text box")
check(at(frame("CheckButton", panel, { protected = true, action = 1 })) == BUTTON, "an action button")
check(at(frame("Button", panel, { protected = true, type = "spell" })) == BUTTON, "an addon's")
check(at(frame("Button", panel, { protected = true, type = "target" })) == WINDOW, "not a unit frame, which has a menu")
check(at(frame("Button", panel, { name = "SPTouchBarsMap" })) == BUTTON, "our own buttons")
check(at(frame("Button", list, { forbidden = true })) == WINDOW, "a forbidden frame is never asked")

local item, other = frame("Button", panel, { GetBagID = function() return 0 end }), frame("Button", panel, { GetBagID = function() return 0 end })
check(at(item, 300, 300) == WINDOW and at(other) == MOVED, "another item under a cursor that hasn't moved")
now = 0.5; check(at(other) == MOVED, "for a moment")
now = 0.9; check(at(other) == WINDOW and at(other) == WINDOW, "then it's what's there")
check(at(item, 310, 300) == WINDOW, "and a cursor that moved is on what it moved to")
check(at(frame("Button", panel), 320, 300) == WINDOW and at(frame("Button", panel)) == WINDOW, "only items: a menu may open under a finger")
print("SPKeyboard: ok (what's under the cursor)")
