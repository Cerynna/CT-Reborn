--[[--------------------------------------------------------------------------
  CT-Reborn -- Combat.lua
  Combat log parsing: damage, healing, misses, resources, auras.
----------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
local band = bit.band

local AFF_MINE     = COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001
local TYPE_PET     = COMBATLOG_OBJECT_TYPE_PET         or 0x00001000
local TYPE_GUARD   = COMBATLOG_OBJECT_TYPE_GUARDIAN    or 0x00002000
local TYPE_VEHICLE = COMBATLOG_OBJECT_TYPE_VEHICLE     or 0x00004000
local CTRL_PLAYER  = COMBATLOG_OBJECT_CONTROL_PLAYER   or 0x00000100

local MELEE_ICON = 135274

--------------------------------------------------------------------------------
-- Power types
-- 5.5.x still fires the three Mists resources retail dropped, and none of the
-- Legion+ ones. Indices cross-checked on this client against xCT+
-- (POWER_LOOKUP) and ElvUI; Enum.PowerType overrides them where it exists.
-- Post-Mists tokens are left out on purpose: a generic label beats a wrong one.
--------------------------------------------------------------------------------
local POWER_TOKENS = {
  [0]  = "MANA",
  [1]  = "RAGE",
  [2]  = "FOCUS",
  [3]  = "ENERGY",
  [4]  = "COMBO_POINTS",
  [5]  = "RUNES",
  [6]  = "RUNIC_POWER",
  [7]  = "SOUL_SHARDS",
  [8]  = "ECLIPSE",
  [9]  = "HOLY_POWER",
  [10] = "ALTERNATE_POWER",
  [12] = "CHI",
  [14] = "BURNING_EMBERS",
  [15] = "DEMONIC_FURY",
  [28] = "SHADOW_ORBS",
}

do
  local E = Enum and Enum.PowerType
  if E then
    local fields = {
      Mana = "MANA", Rage = "RAGE", Focus = "FOCUS", Energy = "ENERGY",
      ComboPoints = "COMBO_POINTS", Runes = "RUNES", RunicPower = "RUNIC_POWER",
      SoulShards = "SOUL_SHARDS", HolyPower = "HOLY_POWER", Chi = "CHI",
      Balance = "ECLIPSE", Alternate = "ALTERNATE_POWER",
      BurningEmbers = "BURNING_EMBERS", DemonicFury = "DEMONIC_FURY",
      ShadowOrbs = "SHADOW_ORBS",
    }
    for field, token in pairs(fields) do
      local index = E[field]
      if type(index) == "number" then POWER_TOKENS[index] = token end
    end
  end
end

-- Blizzard's own global string when the client has one, a translatable English
-- key otherwise.
local POWER_LABELS = {
  MANA            = MANA,
  RAGE            = RAGE,
  FOCUS           = FOCUS,
  ENERGY          = ENERGY,
  COMBO_POINTS    = COMBO_POINTS,
  RUNES           = RUNES,
  RUNIC_POWER     = RUNIC_POWER,
  SOUL_SHARDS     = SOUL_SHARDS,
  HOLY_POWER      = HOLY_POWER,
  CHI             = CHI,
  ECLIPSE         = _G.ECLIPSE              or L["Eclipse"],
  ALTERNATE_POWER = _G.ALTERNATE_POWER_TEXT or L["Alternate power"],
  BURNING_EMBERS  = _G.BURNING_EMBERS       or L["Burning Embers"],
  DEMONIC_FURY    = _G.DEMONIC_FURY         or L["Demonic Fury"],
  SHADOW_ORBS     = _G.SHADOW_ORBS          or L["Shadow Orbs"],
}

-- PowerBarColor does not carry the Mists-only tokens on every client.
local POWER_COLORS = {
  ECLIPSE        = { 0.30, 0.52, 0.90 },
  BURNING_EMBERS = { 0.88, 0.45, 0.16 },
  DEMONIC_FURY   = { 0.66, 0.31, 0.86 },
  SHADOW_ORBS    = { 0.58, 0.51, 0.79 },
}

local function PowerInfo(powerType)
  local token = POWER_TOKENS[powerType]
  local label = (token and (POWER_LABELS[token] or _G[token])) or L["Resource"]

  -- PowerBarColor.RUNES is a nested table with no r/g/b of its own.
  local c = token and PowerBarColor and PowerBarColor[token]
  if c and c.r then return label, c.r, c.g, c.b end

  c = token and POWER_COLORS[token]
  if c then return label, c[1], c[2], c[3] end

  return label, 0.6, 0.6, 1.0
end

--------------------------------------------------------------------------------
-- Environmental damage
--------------------------------------------------------------------------------
local ENV_LABELS = {
  DROWNING = L["Drowning"],
  FALLING  = L["Falling"],
  FATIGUE  = L["Fatigue"],
  FIRE     = L["Fire"],
  LAVA     = L["Lava"],
  SLIME    = L["Slime"],
}

local ENV_ICONS = {
  DROWNING = "Interface\\Icons\\Ability_Suffocate",
  FALLING  = "Interface\\Icons\\Spell_Magic_FeatherFall",
  FATIGUE  = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
  FIRE     = "Interface\\Icons\\Spell_Fire_Fire",
  LAVA     = "Interface\\Icons\\Spell_Fire_Volcano",
  SLIME    = "Interface\\Icons\\Ability_Creature_Poison_02",
}

--------------------------------------------------------------------------------
-- Output zones
--------------------------------------------------------------------------------

-- Config of a zone, or nil when it is switched off. Checked before anything
-- else so a disabled zone costs no icon lookup, no merge entry and no string.
local function Zone(key)
  local cfg = ns.db.frames[key]
  if cfg and cfg.enabled then return cfg end
  return nil
end

-- Icon lookup, skipped entirely when the zone draws no icons.
local function ZoneIcon(cfg, spellId, fallback)
  if not cfg.icons then return nil end
  if spellId then return ns.SpellIcon(spellId) end
  return fallback
end

--------------------------------------------------------------------------------
-- Merging repeated hits
--------------------------------------------------------------------------------
local pending = {}
local flusher = CreateFrame("Frame")
flusher:Hide()

-- Sends one formatted line to a zone.
local function Emit(key, amount, tex, r, g, b, crit, count, sign, prefix)
  local body = (prefix or "") .. (sign or "") .. ns.FormatNumber(amount)
  if crit then
    body = ns.FormatCrit(body)
  end
  if count and count > 1 then
    body = body .. "|cffb0b0b0 x" .. count .. "|r"
  end
  ns.Push(key, ns.Compose(key, body, tex), r, g, b)
end

-- Buffers (or sends straight away) a numeric amount.
local function Queue(mergeKey, key, amount, tex, r, g, b, crit, sign, prefix)
  local db = ns.db
  if not Zone(key) then return end

  if not db.merge or not mergeKey then
    Emit(key, amount, tex, r, g, b, crit, 1, sign, prefix)
    return
  end

  local e = pending[mergeKey]
  if e then
    e.amount = e.amount + amount
    e.count  = e.count + 1
    return
  end

  pending[mergeKey] = {
    key = key, amount = amount, count = 1, tex = tex,
    r = r, g = g, b = b, crit = crit, sign = sign, prefix = prefix,
    expires = GetTime() + (db.mergeWindow or 0.4),
  }
  flusher:Show()
end

flusher:SetScript("OnUpdate", function()
  local now, any = GetTime(), false
  for k, e in pairs(pending) do
    if now >= e.expires then
      -- Removed before it is emitted, and emitted under pcall: an error here
      -- would otherwise leave the entry pending and replay itself every frame.
      pending[k] = nil
      local ok, err = pcall(Emit, e.key, e.amount, e.tex,
                            e.r, e.g, e.b, e.crit, e.count, e.sign, e.prefix)
      if not ok then geterrorhandler()(err) end
    else
      any = true
    end
  end
  if not any then flusher:Hide() end
end)

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- GUID of the vehicle the player pilots. The combat log reports the vehicle,
-- never the player, so without this the addon is silent in every vehicle fight.
local vehicleGUID

local function UpdateVehicle()
  if UnitInVehicle and UnitInVehicle("player") then
    vehicleGUID = UnitGUID("vehicle")
  else
    vehicleGUID = nil
  end
end

local function IsVehicle(guid)
  return vehicleGUID ~= nil and guid == vehicleGUID and ns.db.showVehicle
end

-- true, isPet : the source is the player, their vehicle or one of their minions.
local function IsMine(guid, flags)
  if guid == ns.playerGUID then return true, false end
  if IsVehicle(guid) then return true, false end
  if not flags or band(flags, AFF_MINE) == 0 then return false, false end

  -- A piloted vehicle is flagged MINE|VEHICLE, and on several Mists encounters
  -- only MINE|CONTROL_PLAYER|GUARDIAN. Either shape is the player driving, not
  -- a minion, so it answers to showVehicle and never to showPet.
  if band(flags, TYPE_VEHICLE) ~= 0
     or (vehicleGUID and band(flags, CTRL_PLAYER) ~= 0 and band(flags, TYPE_GUARD) ~= 0) then
    return ns.db.showVehicle and true or false, false
  end
  if band(flags, TYPE_PET) ~= 0 or band(flags, TYPE_GUARD) ~= 0 then
    return ns.db.showPet and true or false, true
  end
  return false, false
end

local function IsMe(guid)
  if guid == ns.playerGUID then return true end
  return IsVehicle(guid) and true or false
end

-- Destination zone for an outgoing event.
local function OutFrame(crit)
  if crit and ns.db.frames.critical.enabled then return "critical" end
  return "outgoing"
end

local function MissLabel(missType)
  return (missType and _G[missType]) or missType or "?"
end

--------------------------------------------------------------------------------
-- Damage
--------------------------------------------------------------------------------
local function DamageOut(spellId, school, amount, crit, periodic, isPet)
  local db = ns.db
  if periodic and not db.showPeriodic then return end
  if amount < (db.damageThreshold or 0) then return end

  local key = OutFrame(crit)
  local cfg = Zone(key)
  if not cfg then return end

  local r, g, b = ns.SchoolColor(school, 1, 1, 1)
  if isPet and db.colorPet then
    local c = ns.colors.pet
    r, g, b = c[1], c[2], c[3]
  end

  local tex = ZoneIcon(cfg, spellId, MELEE_ICON)
  local mk  = db.merge and
    (key .. "|d|" .. tostring(spellId or 0) .. (crit and "c" or "") .. (isPet and "p" or "")) or nil
  Queue(mk, key, amount, tex, r, g, b, crit, nil)
end

local function DamageIn(spellId, school, amount, crit, periodic)
  local db = ns.db
  if periodic and not db.showPeriodic then return end
  if amount < (db.damageThreshold or 0) then return end

  local cfg = Zone("incoming")
  if not cfg then return end

  local c = ns.colors.damageTaken
  local r, g, b = ns.SchoolColor(school, c[1], c[2], c[3])
  local tex = ZoneIcon(cfg, spellId, MELEE_ICON)
  local mk  = db.merge and
    ("incoming|d|" .. tostring(spellId or 0) .. (crit and "c" or "")) or nil
  Queue(mk, "incoming", amount, tex, r, g, b, crit, "-")
end

--------------------------------------------------------------------------------
-- Healing
--------------------------------------------------------------------------------
local function HealOut(spellId, amount, over, crit, isPet)
  local db = ns.db
  over = over or 0
  local eff = amount - over
  if eff <= 0 and not db.showOverheal then return end

  -- A fully overhealed cast is still a number on screen: it goes through the
  -- same threshold and the same merge buffer as anything else.
  local shown = (eff > 0) and eff or over
  if shown <= 0 then return end
  if shown < (db.healThreshold or 0) then return end

  local key = OutFrame(crit)
  local cfg = Zone(key)
  if not cfg then return end

  local tex = ZoneIcon(cfg, spellId)
  local c   = (eff > 0) and ns.colors.healing or ns.colors.overheal
  local mk  = db.merge and
    (key .. "|h|" .. tostring(spellId or 0) .. (crit and "c" or "") .. (eff > 0 and "" or "o")) or nil
  Queue(mk, key, shown, tex, c[1], c[2], c[3], crit, "+")
end

local function HealIn(spellId, amount, over, crit)
  local db = ns.db
  if not db.showIncomingHeals then return end
  local eff = amount - (over or 0)
  if eff <= 0 then return end
  if eff < (db.healThreshold or 0) then return end

  local cfg = Zone("incoming")
  if not cfg then return end

  local c   = ns.colors.healing
  local tex = ZoneIcon(cfg, spellId)
  local mk  = db.merge and
    ("incoming|h|" .. tostring(spellId or 0) .. (crit and "c" or "")) or nil
  Queue(mk, "incoming", eff, tex, c[1], c[2], c[3], crit, "+")
end

--------------------------------------------------------------------------------
-- Auras
-- Raid auras re-apply several times a second; without a short guard the general
-- zone shows nothing but the same line over and over.
--------------------------------------------------------------------------------
local AURA_DEDUP = 0.5
local auraSeen = {}

--------------------------------------------------------------------------------
-- Combat log dispatcher
--------------------------------------------------------------------------------
local function Handle(timestamp, subevent, hideCaster,
                     srcGUID, srcName, srcFlags, srcRaidFlags,
                     dstGUID, dstName, dstFlags, dstRaidFlags, ...)

  local db = ns.db
  local mine, isPet = IsMine(srcGUID, srcFlags)
  local onMe = IsMe(dstGUID)
  if not mine and not onMe then return end

  ----------------------------------------------------------------- damage ----
  -- `mine and not onMe`: damage the player deals to themselves belongs in the
  -- incoming zone with a minus sign, not in outgoing as if it hit an enemy.
  if subevent == "SWING_DAMAGE" then
    local amount, _, school, _, _, _, crit = ...
    if mine and not onMe then DamageOut(nil, school or 1, amount, crit, false, isPet)
    elseif onMe then DamageIn(nil, school or 1, amount, crit, false) end

  elseif subevent == "SPELL_DAMAGE" or subevent == "RANGE_DAMAGE"
      or subevent == "SPELL_BUILDING_DAMAGE" or subevent == "DAMAGE_SHIELD"
      or subevent == "DAMAGE_SPLIT" then
    local spellId, _, spellSchool, amount, _, school, _, _, _, crit = ...
    if mine and not onMe then DamageOut(spellId, school or spellSchool, amount, crit, false, isPet)
    elseif onMe then DamageIn(spellId, school or spellSchool, amount, crit, false) end

  elseif subevent == "SPELL_PERIODIC_DAMAGE" then
    local spellId, _, spellSchool, amount, _, school, _, _, _, crit = ...
    if mine and not onMe then DamageOut(spellId, school or spellSchool, amount, crit, true, isPet)
    elseif onMe then DamageIn(spellId, school or spellSchool, amount, crit, true) end

  elseif subevent == "ENVIRONMENTAL_DAMAGE" then
    if not onMe then return end
    local envType, amount = ...
    if type(amount) ~= "number" or amount <= 0 then return end
    if amount < (db.damageThreshold or 0) then return end

    local cfg = Zone("incoming")
    if not cfg then return end

    local c = ns.colors.damageTaken
    -- The combat log spells environmentalType capitalised ("Falling"), not
    -- upper case, so it has to be normalised before hitting the tables.
    local envKey = (type(envType) == "string") and envType:upper() or nil
    local tex = cfg.icons and ((envKey and ENV_ICONS[envKey]) or MELEE_ICON) or nil
    local label = (envKey and ENV_LABELS[envKey]) or envType or L["Environment"]
    local mk = db.merge and ("incoming|e|" .. tostring(envType)) or nil
    Queue(mk, "incoming", amount, tex, c[1], c[2], c[3], false, "-", label .. " ")

  ---------------------------------------------------------------- healing ----
  elseif subevent == "SPELL_HEAL" or subevent == "SPELL_PERIODIC_HEAL" then
    local periodic = (subevent == "SPELL_PERIODIC_HEAL")
    if periodic and not db.showPeriodic then return end
    local spellId, _, _, amount, over, _, crit = ...
    if mine then
      HealOut(spellId, amount, over, crit, isPet)
    elseif onMe then
      HealIn(spellId, amount, over, crit)
    end

  ------------------------------------------------------------------ misses ---
  elseif subevent == "SWING_MISSED" then
    if not db.showMisses then return end
    local missType = ...
    local c = ns.colors.miss
    if mine then
      local cfg = Zone("outgoing")
      if not cfg then return end
      ns.Push("outgoing", ns.Compose("outgoing", MissLabel(missType),
              ZoneIcon(cfg, nil, MELEE_ICON)), c[1], c[2], c[3])
    elseif onMe and db.showIncomingMisses then
      -- A fully absorbed hit fires this AND SPELL_ABSORBED; only the latter
      -- carries the amount, so the miss line would be a bare duplicate.
      if missType == "ABSORB" and db.showAbsorbs then return end
      local cfg = Zone("incoming")
      if not cfg then return end
      ns.Push("incoming", ns.Compose("incoming", MissLabel(missType),
              ZoneIcon(cfg, nil, MELEE_ICON)), c[1], c[2], c[3])
    end

  elseif subevent == "SPELL_MISSED" or subevent == "RANGE_MISSED"
      or subevent == "SPELL_PERIODIC_MISSED" then
    if not db.showMisses then return end
    if subevent == "SPELL_PERIODIC_MISSED" and not db.showPeriodic then return end
    local spellId, _, _, missType = ...
    local c = ns.colors.miss
    if mine then
      local cfg = Zone("outgoing")
      if not cfg then return end
      ns.Push("outgoing", ns.Compose("outgoing", MissLabel(missType),
              ZoneIcon(cfg, spellId)), c[1], c[2], c[3])
    elseif onMe and db.showIncomingMisses then
      if missType == "ABSORB" and db.showAbsorbs then return end
      local cfg = Zone("incoming")
      if not cfg then return end
      ns.Push("incoming", ns.Compose("incoming", MissLabel(missType),
              ZoneIcon(cfg, spellId)), c[1], c[2], c[3])
    end

  --------------------------------------------------------------- absorbs -----
  elseif subevent == "SPELL_ABSORBED" then
    if not db.showAbsorbs or not onMe then return end
    -- Two shapes: with or without the spell that dealt the damage.
    -- Long form -> arg 1 = spellId (number) ; melee form -> arg 1 = GUID.
    local off = (type((select(1, ...))) == "number") and 4 or 1
    local absorbSpellId = select(off + 4, ...)
    local amount        = select(off + 7, ...)
    if type(amount) ~= "number" or amount <= 0 then return end
    if amount < (db.damageThreshold or 0) then return end

    local cfg = Zone("incoming")
    if not cfg then return end

    local c = ns.colors.absorb
    local mk = db.merge and ("incoming|a|" .. tostring(absorbSpellId or 0)) or nil
    Queue(mk, "incoming", amount, ZoneIcon(cfg, absorbSpellId), c[1], c[2], c[3],
          false, nil, (ABSORB or L["Absorbed"]) .. " ")

  ------------------------------------------------------------- resources -----
  elseif subevent == "SPELL_ENERGIZE" or subevent == "SPELL_PERIODIC_ENERGIZE" then
    if not onMe then return end
    local p = db.power
    if not p.energize then return end
    if subevent == "SPELL_PERIODIC_ENERGIZE" and not p.periodic then return end

    local spellId, _, _, amount, over, powerType = ...
    if type(powerType) ~= "number" then powerType, over = over, 0 end
    amount = (amount or 0) - (over or 0)
    if amount < (p.threshold or 1) then return end

    local cfg = Zone("power")
    if not cfg then return end

    local label, r, g, b = PowerInfo(powerType)
    local body = "+" .. ns.FormatNumber(amount) .. " " .. label
    ns.Push("power", ns.Compose("power", body, ZoneIcon(cfg, spellId)), r, g, b)

  ------------------------------------------------------------- interrupts ----
  elseif subevent == "SPELL_INTERRUPT" then
    if not mine or not db.general.interrupts then return end
    local cfg = Zone("general")
    if not cfg then return end
    local _, _, _, extraId, extraName = ...
    local c = ns.colors.interrupt
    local body = (INTERRUPTED or L["Interrupted"]) .. " " .. (extraName or "?")
    ns.Push("general", ns.Compose("general", body, ZoneIcon(cfg, extraId)), c[1], c[2], c[3])

  ---------------------------------------------------------------- dispels ----
  elseif subevent == "SPELL_DISPEL" or subevent == "SPELL_STOLEN" then
    if not mine or not db.general.dispels then return end
    local cfg = Zone("general")
    if not cfg then return end
    local _, _, _, extraId, extraName = ...
    local c = ns.colors.dispel
    local verb = (subevent == "SPELL_STOLEN") and L["Stolen"] or L["Dispelled"]
    ns.Push("general", ns.Compose("general", verb .. " " .. (extraName or "?"),
            ZoneIcon(cfg, extraId)), c[1], c[2], c[3])

  ---------------------------------------------------------- killing blows ----
  elseif subevent == "PARTY_KILL" then
    if not mine or not db.general.killingBlows then return end
    local c = ns.colors.killingBlow
    ns.Push("general", L["Killing blow"] .. " : " .. (dstName or "?"), c[1], c[2], c[3])

  ------------------------------------------------------------------ auras ----
  elseif subevent == "SPELL_AURA_APPLIED" or subevent == "SPELL_AURA_REMOVED"
      or subevent == "SPELL_AURA_APPLIED_DOSE" then
    if not onMe then return end
    local spellId, spellName, _, auraType, amount = ...
    local isBuff = (auraType == "BUFF")
    if isBuff and not db.general.buffs then return end
    if not isBuff and not db.general.debuffs then return end

    local cfg = Zone("general")
    if not cfg then return end

    if spellId then
      local seen = tostring(spellId) .. subevent
      local now = GetTime()
      if auraSeen[seen] and (now - auraSeen[seen]) < AURA_DEDUP then return end
      auraSeen[seen] = now
    end

    local removed = (subevent == "SPELL_AURA_REMOVED")
    local c
    if removed then
      c = ns.colors.fade
    else
      c = isBuff and ns.colors.buff or ns.colors.debuff
    end

    local body = (removed and "-" or "+") .. (spellName or "?")
    if subevent == "SPELL_AURA_APPLIED_DOSE" and amount then
      body = body .. " (" .. amount .. ")"
    end
    ns.Push("general", ns.Compose("general", body, ZoneIcon(cfg, spellId)), c[1], c[2], c[3])
  end
end

--------------------------------------------------------------------------------
-- Registration
--------------------------------------------------------------------------------
function ns:InitCombat()
  UpdateVehicle()
  ns.RegisterUnitEvent("UNIT_ENTERED_VEHICLE", "player", UpdateVehicle)
  ns.RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player", UpdateVehicle)

  ns.RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED", function()
    return Handle(CombatLogGetCurrentEventInfo())
  end)
end
