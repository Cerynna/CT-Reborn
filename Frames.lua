--[[--------------------------------------------------------------------------
  CT-Reborn -- Frames.lua
  Creation, placement and rendering of the scrolling text areas.
----------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
local format, floor = string.format, math.floor
local mmax, mmin = math.max, math.min

ns.frameOrder = { "outgoing", "critical", "incoming", "power", "general", "loot" }

ns.frameLabels = {
  outgoing = L["Outgoing"],
  critical = L["Critical hits"],
  incoming = L["Incoming"],
  power    = L["Resources"],
  general  = L["General"],
  loot     = L["Loot"],
}

ns.frameHints = {
  outgoing = L["Your non-critical damage and healing."],
  critical = L["Your critical hits (larger font)."],
  incoming = L["What you take: damage, healing received, misses."],
  power    = L["Mana / rage / energy / combo points and procs."],
  general  = L["Buffs, debuffs, interrupts, combat state, XP, reputation."],
  loot     = L["Items picked up, money, currencies."],
}

ns.frames = {}

local MIN_WIDTH, MIN_HEIGHT = 60, 40

local BACKDROP = {
  bgFile   = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

local TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

-- Pet battles take over the lower half of the screen; anchors are parked for
-- the duration and restored on close.
local inPetBattle = false

local function clamp(v, lo, hi)
  return mmax(lo, mmin(hi, v))
end

--------------------------------------------------------------------------------
-- Position / size
--------------------------------------------------------------------------------

-- The resize grip must not be able to produce a size the options sliders
-- cannot represent, so both are bounded by the real screen size.
local function ApplyResizeBounds(anchor)
  local maxW, maxH = ns.PositionLimit()
  if anchor.SetResizeBounds then
    anchor:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, maxW, maxH)
  else
    if anchor.SetMinResize then anchor:SetMinResize(MIN_WIDTH, MIN_HEIGHT) end
    if anchor.SetMaxResize then anchor:SetMaxResize(maxW, maxH) end
  end
end

local function SavePosition(anchor)
  local cfg = ns.db.frames[anchor.ctKey]
  local cx, cy = anchor:GetCenter()
  local px, py = UIParent:GetCenter()
  if not cx or not px then return end

  local maxX, maxY = ns.PositionLimit()
  cfg.x      = clamp(floor(cx - px + 0.5), -maxX, maxX)
  cfg.y      = clamp(floor(cy - py + 0.5), -maxY, maxY)
  cfg.width  = clamp(floor(anchor:GetWidth() + 0.5), MIN_WIDTH, maxX)
  cfg.height = clamp(floor(anchor:GetHeight() + 0.5), MIN_HEIGHT, maxY)

  anchor:ClearAllPoints()
  anchor:SetPoint("CENTER", UIParent, "CENTER", cfg.x, cfg.y)
end

--------------------------------------------------------------------------------
-- Construction
--------------------------------------------------------------------------------
local function BuildFrame(key)
  local cfg = ns.db.frames[key]

  local anchor = CreateFrame("Frame", "CTReborn_" .. key, UIParent, TEMPLATE)
  anchor.ctKey = key
  anchor:SetSize(cfg.width, cfg.height)
  anchor:SetPoint("CENTER", UIParent, "CENTER", cfg.x, cfg.y)
  anchor:SetMovable(true)
  anchor:SetResizable(true)
  anchor:SetClampedToScreen(true)
  anchor:EnableMouse(false)
  anchor:RegisterForDrag("LeftButton")

  ApplyResizeBounds(anchor)

  anchor:SetScript("OnDragStart", function(f)
    if not ns.db.locked then f:StartMoving() end
  end)
  anchor:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    SavePosition(f)
    ns:ApplyFrame(f.ctKey)
    ns:RefreshOptions()
  end)

  local label = anchor:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("TOP", anchor, "TOP", 0, -3)
  label:SetText(ns.frameLabels[key])
  label:Hide()
  anchor.label = label

  local grip = CreateFrame("Button", nil, anchor)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", 0, 0)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    if not ns.db.locked then anchor:StartSizing("BOTTOMRIGHT") end
  end)
  grip:SetScript("OnMouseUp", function()
    anchor:StopMovingOrSizing()
    SavePosition(anchor)
    ns:ApplyFrame(key)
    ns:RefreshOptions()
  end)
  grip:Hide()
  anchor.grip = grip

  local smf = CreateFrame("ScrollingMessageFrame", "CTReborn_" .. key .. "Text", anchor)
  smf:SetAllPoints(anchor)
  smf:SetFading(true)
  if smf.SetHyperlinksEnabled then smf:SetHyperlinksEnabled(false) end
  anchor.text = smf

  ns.frames[key] = anchor
  return anchor
end

--------------------------------------------------------------------------------
-- Applying the settings
--------------------------------------------------------------------------------

-- SetFont returns false for a path the client cannot load and keeps the font
-- that was already in place, so GetFont() can never detect the failure: only
-- the return value can. A dead path is repaired in the config, not just on
-- screen, otherwise it would come back at every reload.
local warnedFonts = {}

local function ApplyFont(smf, cfg)
  local flags = (cfg.outline ~= "NONE") and cfg.outline or ""
  if type(cfg.font) ~= "string" or cfg.font == "" then cfg.font = ns.defaultFont end

  -- ns.FontUsable() is the only thing allowed to declare a path dead. On a
  -- client where SetFont returns nothing it degrades to "everything is
  -- usable", whereas testing SetFont's return value here directly would read
  -- that nil as failure and wipe the player's saved font on all six frames.
  if not ns.FontUsable(cfg.font) then
    local dead = cfg.font
    cfg.font = ns.FontUsable(ns.defaultFont) and ns.defaultFont or ns.fallbackFont
    if not warnedFonts[dead] then
      warnedFonts[dead] = true
      ns.Print(format(L["The font %s could not be loaded; the default font was restored."], tostring(dead)))
      ns:RefreshOptions()
    end
  end

  local sig = cfg.font .. "|" .. tostring(cfg.fontSize) .. "|" .. flags
  if smf.ctFontSig == sig then return end

  smf:SetFont(cfg.font, cfg.fontSize, flags)
  smf.ctFontSig = sig
end

function ns:ApplyFrame(key)
  local anchor = ns.frames[key]
  if not anchor then return end
  local cfg = ns.db.frames[key]
  local smf = anchor.text

  anchor:SetSize(cfg.width, cfg.height)
  anchor:ClearAllPoints()
  anchor:SetPoint("CENTER", UIParent, "CENTER", cfg.x, cfg.y)
  ApplyResizeBounds(anchor)

  local strata = cfg.strata or "MEDIUM"
  if anchor:GetFrameStrata() ~= strata then anchor:SetFrameStrata(strata) end

  ApplyFont(smf, cfg)

  smf:SetJustifyH(cfg.justify)
  smf:SetSpacing(cfg.spacing)

  -- SetMaxLines wipes the message buffer even when the value is unchanged, and
  -- ApplyFrame runs on every slider tick, so it must be strictly conditional.
  if smf.ctMaxLines ~= cfg.maxLines then
    smf:SetMaxLines(cfg.maxLines)
    smf.ctMaxLines = cfg.maxLines
  end

  smf:SetFading(cfg.fade)
  smf:SetFadeDuration(cfg.fadeDuration)
  smf:SetTimeVisible(cfg.timeVisible)
  smf:SetAlpha(cfg.alpha)
  if smf.SetInsertMode then smf:SetInsertMode(cfg.insert) end

  if cfg.shadow then
    smf:SetShadowColor(0, 0, 0, 0.85)
    smf:SetShadowOffset(1, -1)
  else
    smf:SetShadowColor(0, 0, 0, 0)
    smf:SetShadowOffset(0, 0)
  end

  ns:UpdateLockState(key)
end

function ns:UpdateLockState(key)
  local anchor = ns.frames[key]
  if not anchor then return end
  local cfg    = ns.db.frames[key]
  local locked = ns.db.locked and true or false

  if locked then
    if anchor.SetBackdrop then anchor:SetBackdrop(nil) end
    anchor.label:Hide()
    anchor.grip:Hide()
  else
    if anchor.SetBackdrop then
      anchor:SetBackdrop(BACKDROP)
      anchor:SetBackdropColor(0, 0, 0, 0.35)
      if cfg.enabled then
        anchor:SetBackdropBorderColor(0.35, 0.75, 1.00, 0.9)
      else
        anchor:SetBackdropBorderColor(0.60, 0.20, 0.20, 0.9)
      end
    end
    anchor.label:Show()
    anchor.grip:Show()
  end

  -- An unlocked anchor swallows every click over its area, so the mouse is
  -- only ever enabled on a frame that is on screen and showing its edit
  -- decoration: no invisible click-eater can survive here.
  local visible = (not locked) or cfg.enabled
  if inPetBattle then visible = false end

  anchor:EnableMouse(visible and not locked)
  if visible then anchor:Show() else anchor:Hide() end
end

function ns:RefreshAllFrames()
  for _, key in ipairs(ns.frameOrder) do
    ns:ApplyFrame(key)
  end
end

--------------------------------------------------------------------------------
-- Locking
--------------------------------------------------------------------------------
local testTicker

local function StopTestTicker()
  if testTicker then
    testTicker:Cancel()
    testTicker = nil
  end
end
ns.StopTest = StopTestTicker

local function RelockAll()
  ns.db.locked = true
  StopTestTicker()
  for _, key in ipairs(ns.frameOrder) do
    ns:UpdateLockState(key)
  end
  ns:RefreshOptions()
end

function ns:SetLocked(locked)
  ns.db.locked = locked and true or false

  StopTestTicker()

  for _, key in ipairs(ns.frameOrder) do
    ns:UpdateLockState(key)
  end

  if ns.db.locked then
    ns.Print(L["Frames locked."])
  else
    ns.Print(L["Frames unlocked: drag them with the mouse, resize from the bottom-right corner."])
    ns:RunTest()
    if C_Timer and C_Timer.NewTicker then
      testTicker = C_Timer.NewTicker(2, function()
        if ns.db.locked or inPetBattle then
          StopTestTicker()
          return
        end
        ns:RunTest()
      end)
    end
  end

  ns:RefreshOptions()
end

local function OnPetBattleStart()
  inPetBattle = true
  if not ns.db.locked then
    ns.Print(L["Pet battle started: the frames have been locked."])
    RelockAll()
  else
    for _, key in ipairs(ns.frameOrder) do
      ns:UpdateLockState(key)
    end
  end
end

local function OnPetBattleEnd()
  inPetBattle = false
  for _, key in ipairs(ns.frameOrder) do
    ns:UpdateLockState(key)
  end
end

function ns:InitFrames()
  if C_PetBattles and C_PetBattles.IsInBattle then
    inPetBattle = C_PetBattles.IsInBattle() and true or false
  end

  for _, key in ipairs(ns.frameOrder) do
    BuildFrame(key)
  end
  ns:RefreshAllFrames()

  if not ns.petBattleHooked then
    ns.petBattleHooked = true
    ns.RegisterEvent("PET_BATTLE_OPENING_START", OnPetBattleStart)
    ns.RegisterEvent("PET_BATTLE_CLOSE", OnPetBattleEnd)
  end
end

--------------------------------------------------------------------------------
-- Output
--------------------------------------------------------------------------------

-- Builds the inline icon escape for a given frame.
function ns.IconString(tex, cfg)
  if not tex or not cfg.icons then return nil end
  local size = cfg.iconSize
  if not size or size <= 0 then size = cfg.fontSize end
  return format("|T%s:%d:%d:0:0:64:64:5:59:5:59|t", tostring(tex), size, size)
end

-- Sticks the icon on the side the frame is configured for.
function ns.Compose(key, body, tex)
  local cfg  = ns.db.frames[key]
  local icon = ns.IconString(tex, cfg)
  if not icon then return body end
  if cfg.iconSide == "LEFT" then
    return icon .. " " .. body
  end
  return body .. " " .. icon
end

function ns.Push(key, text, r, g, b)
  local anchor = ns.frames[key]
  if not anchor then return end
  local cfg = ns.db.frames[key]
  if not cfg.enabled then return end
  if cfg.customColor then
    r, g, b = cfg.color[1], cfg.color[2], cfg.color[3]
  end
  anchor.text:AddMessage(text, r or 1, g or 1, b or 1)
end

function ns.Clear(key)
  local anchor = ns.frames[key]
  if anchor then anchor.text:Clear() end
end

--------------------------------------------------------------------------------
-- Sample text
--------------------------------------------------------------------------------
local TEST_ICONS = { 135808, 136048, 135932, 135819, 132333, 135963 }

local function testIcon(i)
  return TEST_ICONS[(i % #TEST_ICONS) + 1]
end

function ns:RunTest()
  local c = ns.colors
  local n = math.random(1, 6)
  local F = ns.FormatNumber

  ns.Push("outgoing", ns.Compose("outgoing", F(math.random(4000, 90000)), testIcon(n)), ns.SchoolColor(4))
  ns.Push("outgoing", ns.Compose("outgoing", "+" .. F(math.random(2000, 40000)), testIcon(n + 1)), c.healing[1], c.healing[2], c.healing[3])
  ns.Push("critical", ns.Compose("critical", ns.FormatCrit(F(math.random(90000, 400000))), testIcon(n + 2)), ns.SchoolColor(32))
  ns.Push("incoming", ns.Compose("incoming", "-" .. F(math.random(3000, 50000)), testIcon(n + 3)), c.damageTaken[1], c.damageTaken[2], c.damageTaken[3])
  ns.Push("incoming", ns.Compose("incoming", MISS or L["Miss"], testIcon(n + 4)), c.miss[1], c.miss[2], c.miss[3])
  ns.Push("power", ns.Compose("power", "+" .. math.random(10, 120) .. " " .. (MANA or L["Mana"]), testIcon(n)), 0.2, 0.4, 1)
  ns.Push("general", ns.Compose("general", "+" .. L["Example buff"], testIcon(n + 1)), c.buff[1], c.buff[2], c.buff[3])
  ns.Push("loot", ns.Compose("loot", L["Example item"] .. " |cffffffffx2|r", testIcon(n + 2)), c.loot[1], c.loot[2], c.loot[3])
end
