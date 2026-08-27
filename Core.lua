--[[--------------------------------------------------------------------------
  CT-Reborn -- Floating combat text
  Core.lua : namespace, defaults, localization, utilities, event bus.
----------------------------------------------------------------------------]]

local ADDON, ns = ...
_G.CTReborn = ns

ns.addonName = ADDON

local format, floor, abs = string.format, math.floor, math.abs
local tostring, type, pairs, ipairs = tostring, type, pairs, ipairs
local mmax, mmin = math.max, math.min

--------------------------------------------------------------------------------
-- Version, read from the TOC so it always matches what was packaged.
--------------------------------------------------------------------------------
local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata

-- Shown when running straight from the git working copy, where the TOC still
-- holds the packager's substitution token. Bump it alongside the release tag;
-- packaged builds never read it.
local DEV_VERSION = "1.1.0"

do
  local v = GetMeta and GetMeta(ADDON, "Version")
  -- The token contains "@" and is not a version. (Spelling it out here would
  -- get it substituted too.)
  if not v or v == "" or v:find("@", 1, true) then
    v = DEV_VERSION .. "-dev"
  end
  -- The packager writes the tag verbatim, so "v1.0.0" arrives with its "v".
  -- Strip it here and let the UI own the prefix, otherwise it reads "vv1.0.0".
  ns.version = (v:gsub("^[vV]", ""))
end

--------------------------------------------------------------------------------
-- Localization
-- Keys are English. An untranslated key returns itself, so English clients
-- need no table at all. Translations live in Locale.lua.
--------------------------------------------------------------------------------
local L = setmetatable({}, { __index = function(_, k) return k end })
ns.L = L
ns.locale = GetLocale and GetLocale() or "enUS"

--------------------------------------------------------------------------------
-- API compatibility (MoP Classic runs on the modern 11.x engine)
--------------------------------------------------------------------------------
local _SetCVar = (C_CVar and C_CVar.SetCVar) or SetCVar
local _GetCVar = (C_CVar and C_CVar.GetCVar) or GetCVar

-- Spell icons are looked up on the hottest path in the addon (every damage,
-- heal and energize event), so the result is memoized. `false` caches a known
-- miss and keeps us from retrying the API call forever.
local iconCache = {}

function ns.SpellIcon(spellID)
  if not spellID then return nil end

  local cached = iconCache[spellID]
  if cached ~= nil then
    return cached or nil
  end

  local tex
  if C_Spell and C_Spell.GetSpellTexture then
    local ok, t = pcall(C_Spell.GetSpellTexture, spellID)
    if ok then tex = t end
  end
  if not tex and _G.GetSpellTexture then
    local ok, t = pcall(_G.GetSpellTexture, spellID)
    if ok then tex = t end
  end

  iconCache[spellID] = tex or false
  return tex
end

function ns.SpellName(spellID)
  if not spellID then return nil end
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
    if ok and info then return info.name, info.iconID end
  end
  if _G.GetSpellInfo then
    local ok, name, _, icon = pcall(_G.GetSpellInfo, spellID)
    if ok and name then return name, icon end
  end
  return nil
end

function ns.ItemIcon(link)
  local f = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
  if not f then return nil end
  local ok, _, _, _, _, icon = pcall(f, link)
  if ok then return icon end
  return nil
end

function ns.ItemQuality(link)
  local f = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
  if not f then return nil end
  local ok, _, _, quality = pcall(f, link)
  if ok then return quality end
  return nil
end

--------------------------------------------------------------------------------
-- Fonts
-- Font files differ per client locale: ARIALN.TTF simply does not exist on
-- koKR / zhCN / zhTW, and FRIZQT__.TTF is Cyrillic-less on ruRU. Offering a
-- path the client cannot load leaves the frame silently blank, so the list is
-- built per locale and then probed for real.
--------------------------------------------------------------------------------
local FALLBACK_FONT = STANDARD_TEXT_FONT
if not FALLBACK_FONT and GameFontNormal then
  FALLBACK_FONT = GameFontNormal:GetFont()
end
FALLBACK_FONT = FALLBACK_FONT or "Fonts\\FRIZQT__.TTF"
ns.fallbackFont = FALLBACK_FONT

local LOCALE_FONTS = {
  zhCN = {
    { text = "ARKai",     value = "Fonts\\ARKai_T.ttf" },
    { text = "ARHei",     value = "Fonts\\ARHei.ttf"   },
    { text = "ARKai Show", value = "Fonts\\ARKai_C.ttf" },
  },
  zhTW = {
    { text = "BLEI",  value = "Fonts\\blei00d.TTF" },
    { text = "BHEI",  value = "Fonts\\bHEI01B.TTF" },
    { text = "BKAI",  value = "Fonts\\bKAI00M.TTF" },
  },
  koKR = {
    { text = "2002",      value = "Fonts\\2002.TTF"  },
    { text = "2002 Bold", value = "Fonts\\2002B.TTF" },
  },
  ruRU = {
    { text = "Friz Quadrata", value = "Fonts\\FRIZQT___CYR.TTF" },
    { text = "Arial Narrow",  value = "Fonts\\ARIALN.TTF"       },
    { text = "Skurri",        value = "Fonts\\SKURRI_CYR.TTF"   },
    { text = "Morpheus",      value = "Fonts\\MORPHEUS_CYR.TTF" },
  },
}

local DEFAULT_FONTS = {
  { text = "Arial Narrow",  value = "Fonts\\ARIALN.TTF"   },
  { text = "Friz Quadrata", value = "Fonts\\FRIZQT__.TTF" },
  { text = "Skurri",        value = "Fonts\\SKURRI.TTF"   },
  { text = "Morpheus",      value = "Fonts\\MORPHEUS.TTF" },
  { text = "2002",          value = "Fonts\\2002.TTF"     },
  { text = "2002 Bold",     value = "Fonts\\2002B.TTF"    },
}

ns.fonts = LOCALE_FONTS[ns.locale] or DEFAULT_FONTS

-- A FontString whose SetFont return value tells us whether a path is usable.
-- If the probe cannot even confirm the fallback font, the API is not reporting
-- reliably on this client and we stop filtering rather than empty the list.
local probe = UIParent:CreateFontString(nil, "BACKGROUND")
local probeTrustworthy = probe:SetFont(FALLBACK_FONT, 12, "") and true or false

function ns.FontUsable(path)
  if not path then return false end
  if not probeTrustworthy then return true end
  return probe:SetFont(path, 12, "") and true or false
end

-- Derived only once FontUsable exists, so the default is a font this client
-- can actually load rather than merely the first name in the list.
local function PickDefaultFont()
  for _, f in ipairs(ns.fonts) do
    if ns.FontUsable(f.value) then return f.value end
  end
  return FALLBACK_FONT
end
ns.defaultFont = PickDefaultFont()

-- Merges in LibSharedMedia fonts when the user happens to have it. Must run
-- after every addon has loaded, otherwise LSM has registered nothing yet.
function ns.RefreshFontList()
  local list, seen = {}, {}

  for _, f in ipairs(ns.fonts) do
    if not seen[f.value] and ns.FontUsable(f.value) then
      seen[f.value] = true
      list[#list + 1] = f
    end
  end

  if LibStub then
    local ok, LSM = pcall(LibStub, "LibSharedMedia-3.0", true)
    if ok and LSM then
      for _, name in ipairs(LSM:List("font")) do
        local path = LSM:Fetch("font", name, true)
        if path and not seen[path] and ns.FontUsable(path) then
          seen[path] = true
          list[#list + 1] = { text = name, value = path }
        end
      end
    end
  end

  if #list == 0 then
    list[1] = { text = "Default", value = FALLBACK_FONT }
  end

  table.sort(list, function(a, b) return a.text < b.text end)
  ns.fonts = list

  -- The list just changed, so the default may no longer be in it.
  if not ns.FontUsable(ns.defaultFont) then
    ns.defaultFont = list[1].value
  end

  return list
end

--------------------------------------------------------------------------------
-- Colors
--------------------------------------------------------------------------------
local schoolColors = {
  [1]  = { 1.00, 1.00, 1.00 }, -- Physical
  [2]  = { 1.00, 0.90, 0.50 }, -- Holy
  [4]  = { 1.00, 0.50, 0.00 }, -- Fire
  [8]  = { 0.30, 1.00, 0.30 }, -- Nature
  [16] = { 0.50, 1.00, 1.00 }, -- Frost
  [32] = { 0.50, 0.50, 1.00 }, -- Shadow
  [64] = { 1.00, 0.50, 1.00 }, -- Arcane
}
ns.schoolColors = schoolColors

function ns.SchoolColor(school, fr, fg, fb)
  if not ns.db.colorBySchool then
    return fr or 1, fg or 1, fb or 1
  end
  local c = schoolColors[school or 1]
  if c then return c[1], c[2], c[3] end
  return 1.00, 0.80, 0.30 -- blended schools (frostfire, spellfire, ...)
end

ns.colors = {
  healing      = { 0.10, 0.90, 0.20 },
  overheal     = { 0.50, 0.65, 0.50 },
  damageTaken  = { 0.90, 0.15, 0.15 },
  miss         = { 0.65, 0.65, 0.65 },
  absorb       = { 0.60, 0.65, 1.00 },
  buff         = { 0.40, 0.90, 0.40 },
  debuff       = { 1.00, 0.35, 0.35 },
  fade         = { 0.55, 0.55, 0.55 },
  interrupt    = { 1.00, 0.60, 0.00 },
  killingBlow  = { 0.20, 1.00, 0.20 },
  dispel       = { 0.00, 0.90, 0.70 },
  loot         = { 0.90, 0.90, 0.90 },
  money        = { 1.00, 0.85, 0.10 },
  experience   = { 0.70, 0.45, 1.00 },
  reputation   = { 0.40, 0.60, 1.00 },
  honor        = { 0.35, 0.60, 1.00 },
  combatIn     = { 1.00, 0.20, 0.20 },
  combatOut    = { 0.30, 1.00, 0.30 },
  lowResource  = { 1.00, 0.30, 0.30 },
  proc         = { 1.00, 0.80, 0.20 },
  pet          = { 0.70, 0.85, 1.00 },
}

--------------------------------------------------------------------------------
-- Defaults
--------------------------------------------------------------------------------
local function frameDefaults(o)
  local t = {
    enabled      = true,
    x            = 0,
    y            = 0,
    width        = 220,
    height       = 300,
    strata       = "MEDIUM",
    font         = ns.defaultFont,
    fontSize     = 18,
    outline      = "OUTLINE",
    justify      = "LEFT",
    insert       = "BOTTOM",  -- BOTTOM: text scrolls upward
    alpha        = 1,
    fade         = true,
    fadeDuration = 0.4,
    timeVisible  = 3.0,
    spacing      = 1,
    shadow       = true,
    maxLines     = 60,
    icons        = true,
    iconSize     = 0,         -- 0 follows the font size
    iconSide     = "RIGHT",
    customColor  = false,
    color        = { 1, 1, 1 },
  }
  for k, v in pairs(o) do t[k] = v end
  return t
end

ns.DB_VERSION = 1

ns.defaults = {
  dbVersion          = ns.DB_VERSION,
  locked             = true,
  disableBlizzardFCT = true,
  savedCVars         = {},

  -- formatting
  abbreviate         = true,
  abbrevThreshold    = 10000,
  separator          = ",",
  colorBySchool      = true,
  critFormat         = "*%s*",

  -- global filters
  merge              = true,
  mergeWindow        = 0.4,
  damageThreshold    = 0,
  healThreshold      = 0,
  showPeriodic       = true,
  showMisses         = true,
  showOverheal       = false,
  showAbsorbs        = true,
  showPet            = true,
  colorPet           = false,
  showIncomingHeals  = true,
  showIncomingMisses = true,
  showVehicle        = true,

  power = {
    energize  = true,
    periodic  = false,
    procs     = true,
    threshold = 1,
  },

  general = {
    -- Auras default to off: in a 25-man raid they bury everything else.
    buffs        = false,
    debuffs      = false,
    interrupts   = true,
    killingBlows = true,
    dispels      = true,
    combatState  = true,
    lowHealth    = true,
    lowHealthPct = 35,
    reputation   = true,
    honor        = true,
    experience   = true,
  },

  loot = {
    items    = true,
    money    = true,
    currency = true,
    quality  = 1, -- 0 poor, 1 common, 2 uncommon, ...
  },

  -- Minimap button. The angle is where it sits on the ring, in degrees.
  minimap = {
    hide  = false,
    angle = 202,
  },

  frames = {
    outgoing = frameDefaults{ x =  280, y =  -40, width = 220, height = 300, justify = "LEFT",   iconSide = "RIGHT" },
    critical = frameDefaults{ x =  280, y =  240, width = 220, height = 140, justify = "LEFT",   iconSide = "RIGHT", fontSize = 26 },
    incoming = frameDefaults{ x = -280, y =  -40, width = 220, height = 300, justify = "RIGHT",  iconSide = "LEFT"  },
    power    = frameDefaults{ x =    0, y = -200, width = 300, height = 100, justify = "CENTER", iconSide = "LEFT",  fontSize = 16 },
    general  = frameDefaults{ x =    0, y =  240, width = 320, height = 140, justify = "CENTER", iconSide = "LEFT",  fontSize = 16 },
    loot     = frameDefaults{ x = -280, y =  240, width = 220, height = 140, justify = "RIGHT",  iconSide = "LEFT",  fontSize = 16 },
  },
}

local function copyDefaults(dst, src)
  if type(dst) ~= "table" then dst = {} end
  for k, v in pairs(src) do
    if type(v) == "table" then
      dst[k] = copyDefaults(dst[k], v)
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
  return dst
end
ns.CopyDefaults = copyDefaults

--------------------------------------------------------------------------------
-- Migration and sanitizing
-- Declared from 1.0.0 even while empty: having the hook from the start is what
-- makes future released versions migratable at all.
--------------------------------------------------------------------------------
ns.migrations = {}

-- The thousands separator is inserted straight into a gsub replacement, so an
-- arbitrary saved value could corrupt every number the addon prints.
local SEPARATORS = { [""] = 1, [","] = 1, [" "] = 1, ["."] = 1 }

local ENUMS = {
  strata   = { BACKGROUND = 1, LOW = 1, MEDIUM = 1, HIGH = 1, DIALOG = 1 },
  justify  = { LEFT = 1, CENTER = 1, RIGHT = 1 },
  insert   = { TOP = 1, BOTTOM = 1 },
  outline  = { NONE = 1, OUTLINE = 1, THICKOUTLINE = 1, ["OUTLINE,MONOCHROME"] = 1 },
  iconSide = { LEFT = 1, RIGHT = 1 },
}

local function clamp(v, lo, hi, fallback)
  v = tonumber(v)
  if not v then return fallback end
  return mmax(lo, mmin(hi, v))
end

-- Screen-relative bounds so ultrawide and 4K setups can actually reach the edges.
function ns.PositionLimit()
  local w = UIParent:GetWidth() or 1920
  local h = UIParent:GetHeight() or 1080
  return floor(w), floor(h)
end

local function Sanitize(db)
  local ref = ns.defaults.frames.outgoing
  local limX, limY = ns.PositionLimit()

  for _, cfg in pairs(db.frames) do
    for field, allowed in pairs(ENUMS) do
      if not allowed[cfg[field]] then cfg[field] = ref[field] end
    end
    -- Same guard Frames.lua applies, so both files agree on what a usable
    -- font is instead of one repairing what the other rejects.
    if not ns.FontUsable(cfg.font) then
      cfg.font = ns.FontUsable(ns.defaultFont) and ns.defaultFont or ns.fallbackFont
    end

    cfg.fontSize     = clamp(cfg.fontSize, 6, 64, ref.fontSize)
    cfg.maxLines     = clamp(cfg.maxLines, 5, 300, ref.maxLines)
    cfg.width        = clamp(cfg.width, 60, limX, ref.width)
    cfg.height       = clamp(cfg.height, 40, limY, ref.height)
    cfg.x            = clamp(cfg.x, -limX, limX, 0)
    cfg.y            = clamp(cfg.y, -limY, limY, 0)
    cfg.alpha        = clamp(cfg.alpha, 0.05, 1, 1)
    cfg.spacing      = clamp(cfg.spacing, 0, 20, ref.spacing)
    cfg.timeVisible  = clamp(cfg.timeVisible, 0.2, 30, ref.timeVisible)
    cfg.fadeDuration = clamp(cfg.fadeDuration, 0, 5, ref.fadeDuration)
    cfg.iconSize     = clamp(cfg.iconSize, 0, 64, 0)

    if type(cfg.color) ~= "table" or #cfg.color < 3 then cfg.color = { 1, 1, 1 } end
  end

  db.critFormat      = ns.SafeCritFormat(db.critFormat)
  if not SEPARATORS[db.separator] then db.separator = "," end
  db.mergeWindow     = clamp(db.mergeWindow, 0.05, 3, 0.4)
  db.abbrevThreshold = clamp(db.abbrevThreshold, 100, 1000000, 10000)
  db.damageThreshold = clamp(db.damageThreshold, 0, 1000000, 0)
  db.healThreshold   = clamp(db.healThreshold, 0, 1000000, 0)
  db.general.lowHealthPct = clamp(db.general.lowHealthPct, 5, 90, 35)
  db.minimap.angle        = clamp(db.minimap.angle, 0, 360, 202)
  db.power.threshold      = clamp(db.power.threshold, 1, 5000, 1)
  db.loot.quality         = clamp(db.loot.quality, 0, 5, 1)
end
ns.Sanitize = Sanitize

--------------------------------------------------------------------------------
-- Number formatting
--------------------------------------------------------------------------------
function ns.Comma(n)
  local sep = ns.db and ns.db.separator or ""
  local s = tostring(n)
  if sep == "" then return s end
  local k
  repeat
    s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1" .. sep .. "%2")
  until k == 0
  return s
end

function ns.FormatNumber(v)
  local db = ns.db
  v = floor(abs(v) + 0.5)
  if db.abbreviate and v >= (db.abbrevThreshold or 10000) then
    if v >= 1000000000 then
      return format("%.1f|cffff3333G|r", v / 1000000000)
    elseif v >= 1000000 then
      return format("%.1f|cffff8000M|r", v / 1000000)
    else
      return format("%.1f|cffffd100K|r", v / 1000)
    end
  end
  return ns.Comma(v)
end

--------------------------------------------------------------------------------
-- Crit format
-- The pattern comes from a free-text box, and string.format raises a hard Lua
-- error on a bad directive. Since crits are formatted inside an OnUpdate, one
-- bad character would otherwise spam an error every single frame. Anything
-- that does not survive a dry run is rejected outright.
--------------------------------------------------------------------------------
function ns.SafeCritFormat(fmt)
  if type(fmt) ~= "string" or fmt == "" then return "%s" end
  -- Exactly one %s, and no other directive.
  local directives = select(2, fmt:gsub("%%%%", ""):gsub("%%.", ""))
  local placeholders = select(2, fmt:gsub("%%%%", ""):gsub("%%s", ""))
  if directives ~= 1 or placeholders ~= 1 then return "%s" end
  if not pcall(format, fmt, "0") then return "%s" end
  return fmt
end

function ns.FormatCrit(text)
  local fmt = ns.db.critFormat
  local ok, out = pcall(format, fmt, text)
  if ok then return out end
  -- Should be unreachable thanks to SafeCritFormat, but a corrupt saved
  -- variable must never be able to break combat output.
  ns.db.critFormat = "%s"
  return text
end

--------------------------------------------------------------------------------
-- Event bus
--------------------------------------------------------------------------------
local bus = CreateFrame("Frame")
local handlers = {}

function ns.RegisterEvent(event, fn)
  local list = handlers[event]
  if not list then
    list = {}
    handlers[event] = list
    bus:RegisterEvent(event)
  end
  list[#list + 1] = fn
end

bus:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do list[i](...) end
end)

function ns.RegisterUnitEvent(event, unit, fn)
  local f = CreateFrame("Frame")
  f:RegisterUnitEvent(event, unit)
  f:SetScript("OnEvent", function(_, _, ...) fn(...) end)
  return f
end

--------------------------------------------------------------------------------
-- Blizzard floating combat text
-- These CVars persist in the client config, so leaving them at 0 would keep a
-- player's combat text dead long after they uninstall the addon. The values on
-- disk are therefore always the player's own: we disable at login and restore
-- at logout.
--------------------------------------------------------------------------------
local FCT_CVARS = {
  "enableFloatingCombatText",
  "floatingCombatTextCombatDamage",
  "floatingCombatTextCombatHealing",
  "floatingCombatTextCombatLogPeriodicSpells",
  "floatingCombatTextPetMeleeDamage",
  "floatingCombatTextPetSpellDamage",
  "floatingCombatTextEnergyGains",
  "floatingCombatTextPeriodicEnergyGains",
  "floatingCombatTextComboPoints",
  "floatingCombatTextReactives",
  "floatingCombatTextFriendlyHealers",
  "floatingCombatTextSpellMechanics",
  "floatingCombatTextAuras",
  "floatingCombatTextHonorGains",
  "floatingCombatTextRepChanges",
  "floatingCombatTextDodgeParryMiss",
  "floatingCombatTextLowManaHealth",
  "floatingCombatTextCombatState",
  "floatingCombatTextDamageReduction",
  "floatingCombatTextHealAbsorbTarget",
  "floatingCombatTextSpellMechanicsOther",
}
ns.FCT_CVARS = FCT_CVARS

function ns:ApplyBlizzardFCT()
  local db = ns.db
  if not db.disableBlizzardFCT then
    ns:RestoreBlizzardFCT()
    return
  end

  for _, cv in ipairs(FCT_CVARS) do
    if db.savedCVars[cv] == nil then
      local ok, val = pcall(_GetCVar, cv)
      -- Never record "0" as the original: a CVar already off needs no
      -- restoring, and recording it would make a second pass overwrite the
      -- real value we saved the first time.
      if ok and val ~= nil and val ~= "0" then
        db.savedCVars[cv] = val
      end
    end
    pcall(_SetCVar, cv, "0")
  end
end

function ns:RestoreBlizzardFCT()
  local db = ns.db
  if not db.savedCVars then return end
  for cv, val in pairs(db.savedCVars) do
    pcall(_SetCVar, cv, val)
  end
end

--------------------------------------------------------------------------------
-- Misc
--------------------------------------------------------------------------------
function ns.Print(...)
  print("|cff44bbffCT-Reborn|r:", ...)
end

--------------------------------------------------------------------------------
-- Bootstrap
--------------------------------------------------------------------------------
local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_LOGOUT")
boot:SetScript("OnEvent", function(self, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 ~= ADDON then return end

    CTRebornDB = CTRebornDB or {}

    -- Run migrations before merging defaults, so a migration sees the old
    -- shape exactly as it was written.
    local from = CTRebornDB.dbVersion or 0
    if from > 0 and from < ns.DB_VERSION then
      for v = from + 1, ns.DB_VERSION do
        local m = ns.migrations[v]
        if m then pcall(m, CTRebornDB) end
      end
    end

    CTRebornDB = copyDefaults(CTRebornDB, ns.defaults)
    CTRebornDB.dbVersion = ns.DB_VERSION
    ns.db = CTRebornDB

    -- Unlocked anchors capture the mouse. Persisting that state means a
    -- player who unlocks, reloads and forgets ends up with a third of the
    -- screen swallowing clicks with no visible cause.
    ns.db.locked = true

    Sanitize(ns.db)
    ns.firstRun = (from == 0)

    ns:InitFrames()
    self:UnregisterEvent("ADDON_LOADED")

  elseif event == "PLAYER_LOGIN" then
    ns.playerGUID = UnitGUID("player")

    -- Only now has every other addon loaded, so LibSharedMedia has finally
    -- registered its fonts.
    ns.RefreshFontList()
    if LibStub then
      local ok, LSM = pcall(LibStub, "LibSharedMedia-3.0", true)
      if ok and LSM and LSM.RegisterCallback then
        pcall(LSM.RegisterCallback, ns, "LibSharedMedia_Registered", function()
          ns.RefreshFontList()
        end)
      end
    end

    ns:ApplyBlizzardFCT()
    ns:InitCombat()
    ns:InitEvents()
    ns:InitMinimap()

    if ns.firstRun then
      ns.Print(format(L["Welcome! Type %s to open the options."], "|cffffd100/ctr|r"))
      if ns.db.disableBlizzardFCT then
        ns.Print(L["Blizzard's own floating combat text has been turned off. Untick that option, or type /ctr cvars, to bring it back."])
      end
    end

    self:UnregisterEvent("PLAYER_LOGIN")

  elseif event == "PLAYER_LOGOUT" then
    -- CVar writes during PLAYER_LOGOUT do reach config-cache.wtf, so the
    -- player's own settings are what survives on disk.
    if ns.db and ns.db.disableBlizzardFCT then
      ns:RestoreBlizzardFCT()
    end
  end
end)

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------
local function HandleSlash(msg)
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")

  if msg == "" or msg == "config" or msg == "options" then
    ns:ToggleOptions()

  elseif msg == "lock" or msg == "unlock" then
    ns:SetLocked(not ns.db.locked)

  elseif msg == "test" then
    ns:RunTest()

  elseif msg == "cvars" then
    ns.db.disableBlizzardFCT = false
    ns:RestoreBlizzardFCT()
    wipe(ns.db.savedCVars)
    ns:RefreshOptions()
    ns.Print(L["Blizzard's floating combat text has been restored."])

  elseif msg == "reset" then
    ns:ResetProfile()

  else
    ns.Print(L["Available commands:"])
    print("  |cffffd100/ctr|r - " .. L["open the options"])
    print("  |cffffd100/ctr lock|r - " .. L["lock / unlock the frames"])
    print("  |cffffd100/ctr test|r - " .. L["show sample text"])
    print("  |cffffd100/ctr cvars|r - " .. L["restore Blizzard's combat text"])
    print("  |cffffd100/ctr reset|r - " .. L["restore default settings"])
  end
end

SLASH_CTREBORN1 = "/ctr"
SLASH_CTREBORN2 = "/ctreborn"
SlashCmdList["CTREBORN"] = HandleSlash
