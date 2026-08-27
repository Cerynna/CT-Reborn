--[[--------------------------------------------------------------------------
  CT-Reborn -- Events.lua
  Tout ce qui ne vient pas du journal de combat : butin, argent, XP,
  reputation, honneur, etat de combat, vie faible, procs de sorts.
----------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
local format = string.format
local ipairs, pairs, next, type, tonumber = ipairs, pairs, next, type, tonumber
local mmin, mmax = math.min, math.max

--------------------------------------------------------------------------------
-- Motifs Lua construits depuis les chaines globales de Blizzard
--
-- Two things break the naive approach outside enUS. Locales encode grammar in
-- the strings themselves (|3-N(...) declensions on ruRU, |1a;b; particles on
-- koKR, |4sing:plur; plurals everywhere) and the client resolves that markup
-- before the message reaches us, so copying it verbatim into a pattern is a
-- guaranteed miss. And several locales reorder arguments with %1$s / %2$d, so a
-- capture's position no longer tells us what it holds.
--
-- ToPattern therefore neutralises the markup and reports the KIND of each
-- capture; callers read captures by kind ("s" or "d"), never by index.
--------------------------------------------------------------------------------

-- Sentinels are control characters: no game string contains them, so they pass
-- through the magic-character escaping untouched.
local CAP_S, CAP_D, ANY, PCT = "\1", "\2", "\3", "\4"

local function StripGrammar(s)
  s = s:gsub("|3%-%d+%((.-)%)", "%1") -- ruRU declension wraps the real argument
  s = s:gsub("|1[^;]*;[^;]*;", ANY)   -- koKR particles
  s = s:gsub("|4[^;]*;", ANY)         -- plural forms
  s = s:gsub("|2%s?", ANY)
  return s
end

local function ToPattern(s, anchorEnd)
  if type(s) ~= "string" or s == "" then return nil end
  s = StripGrammar(s)

  s = s:gsub("%%%%", PCT)
  -- One pass over every printf directive, positional forms included.
  s = s:gsub("%%[%d%$%-%+ #%.]*(%a)", function(conv)
    if conv == "s" then return CAP_S end
    if conv == "d" or conv == "i" or conv == "u" then return CAP_D end
    return ANY -- floats and the rest: matched, never read back
  end)

  s = s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")

  local kinds = {}
  s = s:gsub("[\1\2\3\4]", function(c)
    if c == CAP_S then
      kinds[#kinds + 1] = "s"
      return "(.-)"
    elseif c == CAP_D then
      kinds[#kinds + 1] = "d"
      return "([%-%+]?%d+)"
    elseif c == ANY then
      return ".-"
    end
    return "%%"
  end)

  return "^" .. s .. (anchorEnd and "$" or ""), kinds
end

-- Runs of literal text in a global string. Whatever the client does with the
-- grammar markup and the arguments around them, these fragments survive
-- verbatim in the message the player receives.
local function LiteralChunks(s)
  if type(s) ~= "string" then return nil end
  s = StripGrammar(s)
  s = s:gsub("%%%%", ANY)
  s = s:gsub("%%[%d%$%-%+ #%.]*%a", ANY)

  local list = {}
  for chunk in s:gmatch("[^|\1\2\3\4]+") do
    chunk = chunk:gsub("^%s+", ""):gsub("%s+$", "")
    if #chunk >= 3 then list[#list + 1] = chunk end
  end
  return list
end

-- Longest fragment of the "decreased" strings that appears in none of the
-- "increased" ones. That difference is what tells a loss from a gain when every
-- pattern has failed, without hardcoding a single word of any language.
local function BuildDownAnchors(upNames, downNames)
  local shared = {}
  for _, name in ipairs(upNames) do
    local chunks = LiteralChunks(_G[name])
    if chunks then
      for _, c in ipairs(chunks) do shared[c] = true end
    end
  end

  local list = {}
  for _, name in ipairs(downNames) do
    local chunks = LiteralChunks(_G[name])
    local best
    if chunks then
      for _, c in ipairs(chunks) do
        if not shared[c] and (not best or #c > #best) then best = c end
      end
    end
    if best then list[#list + 1] = best end
  end
  return list
end

-- Builds a list of {p = pattern, kinds = {...}} from global string NAMES: some
-- of these globals do not exist on every client, and a nil in a table would cut
-- ipairs short. Longest source first, so the most specific variant wins.
-- How much of a source string is literal text rather than a placeholder.
-- This is what makes one matching pattern more specific than another:
-- "You receive loot: %s." explains more of a message than "%s receives loot: %s."
local function LiteralWeight(raw)
  local stripped = raw:gsub("%%%d+%$[sd]", ""):gsub("%%[sd]", "")
  return #stripped
end

local function BuildPatterns(names, anchorEnd)
  local list = {}
  for _, name in ipairs(names) do
    local raw = _G[name]
    if type(raw) == "string" and raw ~= "" then
      local p, kinds = ToPattern(raw, anchorEnd)
      if p then
        list[#list + 1] = { p = p, kinds = kinds, len = #raw, lit = LiteralWeight(raw) }
      end
    end
  end
  table.sort(list, function(a, b) return a.len > b.len end)
  return list
end

-- Returns matched, firstTextCapture, firstNumericCapture.
local function MatchEntry(msg, e)
  local caps = { msg:match(e.p) }
  if caps[1] == nil then return false end
  local text, num
  for i = 1, #e.kinds do
    if e.kinds[i] == "s" then
      if text == nil then text = caps[i] end
    elseif num == nil then
      num = tonumber(caps[i])
    end
  end
  return true, text, num
end

local function MatchAmount(msg, list)
  for i = 1, #list do
    local ok, _, num = MatchEntry(msg, list[i])
    if ok and num then return num end
  end
  return nil
end

-- Fallback when no pattern matched, which happens whenever a client emits a
-- variant whose global string is missing from our list. The LAST number is
-- taken, not the first: in every gain message the amount comes after the
-- subject, so "Electrocutioner 6000 dies, you gain 1500 experience" reads 1500.
local function LastNumber(msg)
  local found
  for n in msg:gmatch("(%d+)") do found = n end
  return tonumber(found)
end

--------------------------------------------------------------------------------
-- Butin
--------------------------------------------------------------------------------

-- Deformatting the whole message replaces the old "does it start with the
-- localized prefix" test, which could not work at all on SOV locales (koKR puts
-- the item first, so the prefix is empty and every entry was dropped).
-- Other-player strings are tested FIRST: on those same locales the self string
-- is a suffix of the other-player one and would otherwise match it.
local LOOT_SELF = {
  "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE", "LOOT_ITEM_BONUS_ROLL_SELF",
  "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF",
  "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF",
  "LOOT_ITEM_CREATED_SELF_MULTIPLE", "LOOT_ITEM_CREATED_SELF",
  "LOOT_ITEM_REFUND_MULTIPLE", "LOOT_ITEM_REFUND",
}

local LOOT_OTHER = {
  "LOOT_ITEM_BONUS_ROLL_MULTIPLE", "LOOT_ITEM_BONUS_ROLL",
  "LOOT_ITEM_MULTIPLE", "LOOT_ITEM",
  "LOOT_ITEM_PUSHED_MULTIPLE", "LOOT_ITEM_PUSHED",
  "LOOT_ITEM_CREATED",
}

local selfLoot, otherLoot = {}, {}

-- Quality colors live in the link itself, so the filter no longer depends on
-- the item being in the client's cache.
local QUALITY_HEX = {
  ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3,
  ["a335ee"] = 4, ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7,
}

local function BuildQualityHex()
  local src = _G.ITEM_QUALITY_COLORS
  if type(src) ~= "table" then return end
  for q = 0, 8 do
    local c = src[q]
    local hex = type(c) == "table" and c.hex
    if type(hex) == "string" and #hex >= 6 then
      QUALITY_HEX[hex:lower():sub(-6)] = q
    end
  end
end

local function LinkQuality(link)
  local hex = link:match("^|c%x%x(%x%x%x%x%x%x)")
  return hex and QUALITY_HEX[hex:lower()] or nil
end

local function ItemLink(msg)
  return msg:match("(|c%x+|Hitem:[^|]+|h%[.-%]|h|r)")
end

local function PushLoot(link, count)
  local tex
  if ns.db.frames.loot.icons then tex = ns.ItemIcon(link) end
  local body = link
  if count and count > 1 then body = body .. " |cffffffffx" .. count .. "|r" end
  local c = ns.colors.loot
  ns.Push("loot", ns.Compose("loot", body, tex), c[1], c[2], c[3])
end

-- An uncached item has no quality yet. Showing it anyway defeats the filter the
-- player explicitly asked for, so the line waits for the client's answer.
local pendingItems = {}
local itemWatcher = CreateFrame("Frame")

local function DeferQuality(link, count)
  local id = tonumber(link:match("|Hitem:(%d+)"))
  if not id then return end

  local now = GetTime()
  for k, e in pairs(pendingItems) do
    if now - e.t > 10 then pendingItems[k] = nil end
  end

  pendingItems[id] = { link = link, count = count, t = now }
  itemWatcher:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  if C_Item and C_Item.RequestLoadItemDataByID then
    pcall(C_Item.RequestLoadItemDataByID, id)
  end
end

itemWatcher:SetScript("OnEvent", function(self, _, itemID)
  local e = pendingItems[itemID]
  if e then
    pendingItems[itemID] = nil
    if GetTime() - e.t <= 10 then
      local q = ns.ItemQuality(e.link) or LinkQuality(e.link)
      if q and q >= (ns.db.loot.quality or 0) then PushLoot(e.link, e.count) end
    end
  end
  if not next(pendingItems) then self:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
end)

local function OnLoot(msg, _, _, _, _, _, _, _, _, _, _, guid)
  local cfg = ns.db.loot
  if not cfg.items then return end

  -- Both lists are tested and the most specific match wins. A fixed order
  -- cannot work: on ptBR and zhCN the player's own message also matches the
  -- other-player pattern (its leading capture swallows the pronoun), while on
  -- koKR the reverse holds. Whichever pattern explains more literal text is
  -- the one that actually describes the message.
  local mine, count, bestLit = false, nil, -1

  for i = 1, #selfLoot do
    local e = selfLoot[i]
    local ok, _, num = MatchEntry(msg, e)
    if ok and e.lit > bestLit then
      mine, count, bestLit = true, num, e.lit
    end
  end

  for i = 1, #otherLoot do
    local e = otherLoot[i]
    if e.lit > bestLit and MatchEntry(msg, e) then
      mine, bestLit = false, e.lit
    end
  end

  -- Last resort, only when the client gave us no usable loot strings at all:
  -- CHAT_MSG_LOOT's GUID is frequently nil, so it is never the primary test.
  if not mine and #selfLoot == 0 then
    mine = guid ~= nil and guid == ns.playerGUID
  end
  if not mine then return end

  local link = ItemLink(msg)
  if not link then return end

  count = count or tonumber(msg:match("|r%s*[xX]%s*(%d+)")) or 1

  local wanted = cfg.quality or 0
  local quality = ns.ItemQuality(link) or LinkQuality(link)
  if quality then
    if quality < wanted then return end
  elseif wanted > 0 then
    DeferQuality(link, count)
    return
  end

  PushLoot(link, count)
end

local function CurrencyIcon(link)
  local id = tonumber(link:match("|Hcurrency:(%d+)"))
  if not id then return nil end
  if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo then
    local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, id)
    if ok and type(info) == "table" then return info.iconFileID or info.icon end
  end
  return nil
end

local function OnCurrency(msg)
  local cfg = ns.db.loot
  if not cfg.currency then return end

  local full = msg:match("(|c%x+|Hcurrency:[^|]+|h%[.-%]|h|r)")
  if not full then return end
  local count = tonumber(msg:match("|r%s*[xX]%s*(%d+)")) or 1

  local body = full
  if count > 1 then body = body .. " |cffffffffx" .. count .. "|r" end

  local tex
  if ns.db.frames.loot.icons then tex = CurrencyIcon(full) end

  local c = ns.colors.money
  ns.Push("loot", ns.Compose("loot", body, tex), c[1], c[2], c[3])
end

--------------------------------------------------------------------------------
-- Argent (mesure exacte via GetMoney, insensible a la langue)
--------------------------------------------------------------------------------
local lastMoney, pendingMoney, moneyTimer = 0, 0, false

-- PLAYER_MONEY fires once per item sold and once per mail attachment taken:
-- emitting a line each time buries the actual loot. A short window turns a
-- vendor trip into a single total.
local function FlushMoney()
  moneyTimer = false
  local gain = pendingMoney
  pendingMoney = 0
  if gain <= 0 then return end
  if not ns.db.loot.money then return end
  local c = ns.colors.money
  ns.Push("loot", GetCoinTextureString(gain), c[1], c[2], c[3])
end

local function OnMoney()
  local now = GetMoney() or 0
  local delta = now - lastMoney
  lastMoney = now
  if delta <= 0 then return end

  pendingMoney = pendingMoney + delta
  if moneyTimer then return end
  if C_Timer and C_Timer.After then
    moneyTimer = true
    C_Timer.After(1, FlushMoney)
  else
    FlushMoney()
  end
end

--------------------------------------------------------------------------------
-- Experience / reputation / honneur
--------------------------------------------------------------------------------

-- "%s dies, you gain %d experience.": the first number in the message belongs
-- to the creature name whenever that name contains a digit ("Electrocutioner
-- 6000"). The amount is taken from the pattern's numeric capture instead.
local XP_GLOBALS = {
  "COMBATLOG_XPGAIN_EXHAUSTION1_RAID", "COMBATLOG_XPGAIN_EXHAUSTION1_GROUP", "COMBATLOG_XPGAIN_EXHAUSTION1",
  "COMBATLOG_XPGAIN_EXHAUSTION2_RAID", "COMBATLOG_XPGAIN_EXHAUSTION2_GROUP", "COMBATLOG_XPGAIN_EXHAUSTION2",
  "COMBATLOG_XPGAIN_EXHAUSTION4_RAID", "COMBATLOG_XPGAIN_EXHAUSTION4_GROUP", "COMBATLOG_XPGAIN_EXHAUSTION4",
  "COMBATLOG_XPGAIN_EXHAUSTION5_RAID", "COMBATLOG_XPGAIN_EXHAUSTION5_GROUP", "COMBATLOG_XPGAIN_EXHAUSTION5",
  "COMBATLOG_XPGAIN_FIRSTPERSON_RAID", "COMBATLOG_XPGAIN_FIRSTPERSON_GROUP", "COMBATLOG_XPGAIN_FIRSTPERSON",
  "COMBATLOG_XPGAIN_FIRSTPERSON_UNNAMED_RAID", "COMBATLOG_XPGAIN_FIRSTPERSON_UNNAMED_GROUP",
  "COMBATLOG_XPGAIN_FIRSTPERSON_UNNAMED",
  "COMBATLOG_XPGAIN_QUEST",
}

-- _NO_RANK is the form used since PvP ranks were removed, so it is the one
-- that actually fires on this client.
local HONOR_GLOBALS = {
  "COMBATLOG_HONORAWARD",
  "COMBATLOG_HONORGAIN_NO_RANK",
  "COMBATLOG_HONORGAIN",
}

-- Bonus reputation (MoP guild perk, commendations, WHEE!) is reported through
-- entirely different global strings, and the base one used to be anchored with
-- ^...$ so the bonus suffix made it fail. All variants are registered, longest
-- first, and none of them is anchored at the end.
local REP_UP = {
  "FACTION_STANDING_INCREASED_DOUBLE_BONUS",
  "FACTION_STANDING_INCREASED_ACH_BONUS",
  "FACTION_STANDING_INCREASED_BONUS",
  "FACTION_STANDING_INCREASED_ACCOUNT_WIDE",
  "FACTION_STANDING_INCREASED_GENERIC",
  "FACTION_STANDING_INCREASED",
}

local REP_DOWN = {
  "FACTION_STANDING_DECREASED_ACCOUNT_WIDE",
  "FACTION_STANDING_DECREASED_GENERIC",
  "FACTION_STANDING_DECREASED",
}

local xpPatterns, honorPatterns = {}, {}
local repUp, repDown = {}, {}
local repDownAnchors = {}

local function OnXP(msg)
  if not ns.db.general.experience then return end

  -- The fallback applies to any unmatched message, not only to a client with
  -- no XP strings at all: a single missing global would otherwise make XP
  -- vanish entirely rather than degrade.
  local amount = MatchAmount(msg, xpPatterns) or LastNumber(msg)
  if not amount or amount <= 0 then return end

  local c = ns.colors.experience
  ns.Push("general", "+" .. ns.FormatNumber(amount) .. " " .. (_G.XP or "XP"), c[1], c[2], c[3])
end

local function OnReputation(msg)
  if not ns.db.general.reputation then return end
  local c = ns.colors.reputation

  for i = 1, #repUp do
    local ok, faction, amount = MatchEntry(msg, repUp[i])
    if ok and amount then
      ns.Push("general", format("+%s %s", ns.FormatNumber(amount), faction or ""), c[1], c[2], c[3])
      return
    end
  end

  for i = 1, #repDown do
    local ok, faction, amount = MatchEntry(msg, repDown[i])
    if ok and amount then
      ns.Push("general", format("-%s %s", ns.FormatNumber(amount), faction or ""), 1, 0.3, 0.3)
      return
    end
  end

  -- Fallback: no pattern survived this client's grammar. The amount is still
  -- readable, and the literal fragment of the "decreased" strings tells us the
  -- direction without hardcoding a single word of any language.
  local amount = tonumber(msg:match("(%d+)"))
  if not amount then return end

  local down = false
  for i = 1, #repDownAnchors do
    if msg:find(repDownAnchors[i], 1, true) then
      down = true
      break
    end
  end

  local label = _G.REPUTATION or L["Reputation"]
  if down then
    ns.Push("general", format("-%s %s", ns.FormatNumber(amount), label), 1, 0.3, 0.3)
  else
    ns.Push("general", format("+%s %s", ns.FormatNumber(amount), label), c[1], c[2], c[3])
  end
end

local function OnHonor(msg)
  if not ns.db.general.honor then return end

  local amount = MatchAmount(msg, honorPatterns) or LastNumber(msg)
  if not amount or amount <= 0 then return end

  local c = ns.colors.honor
  ns.Push("general", "+" .. ns.FormatNumber(amount) .. " " .. (_G.HONOR or "Honor"), c[1], c[2], c[3])
end

--------------------------------------------------------------------------------
-- Etat de combat
--------------------------------------------------------------------------------
local function OnCombatStart()
  if not ns.db.general.combatState then return end
  local c = ns.colors.combatIn
  ns.Push("general", "+ " .. L["Combat"], c[1], c[2], c[3])
end

local function OnCombatEnd()
  if not ns.db.general.combatState then return end
  local c = ns.colors.combatOut
  ns.Push("general", "- " .. L["Combat"], c[1], c[2], c[3])
end

--------------------------------------------------------------------------------
-- Vie faible
--------------------------------------------------------------------------------
local lowHealthWarned = false

local function OnHealth()
  local g = ns.db.general
  if not g.lowHealth then return end

  -- Dying would otherwise push the warning at 0% health, after the fact.
  if UnitIsDeadOrGhost("player") then
    lowHealthWarned = false
    return
  end

  local max = UnitHealthMax("player")
  if not max or max <= 0 then return end
  local cur = UnitHealth("player") or 0
  if cur <= 0 then
    lowHealthWarned = false
    return
  end

  local pct = cur / max * 100
  local threshold = g.lowHealthPct or 35
  -- Relative re-arm band: a flat +10 is unreachable at the slider's 90% max,
  -- which would fire the warning exactly once per session.
  local rearm = mmin(threshold + mmax(5, threshold * 0.15), 99)

  if pct <= threshold then
    if not lowHealthWarned then
      lowHealthWarned = true
      local c = ns.colors.lowResource
      ns.Push("general", L["Low health!"], c[1], c[2], c[3])
    end
  elseif pct > rearm then
    lowHealthWarned = false
  end
end

--------------------------------------------------------------------------------
-- Procs de sorts (contour lumineux Blizzard)
--------------------------------------------------------------------------------
local function OnProc(spellID)
  if not ns.db.power.procs then return end
  local name, icon = ns.SpellName(spellID)
  if not name then return end

  local tex
  if ns.db.frames.power.icons then tex = icon or ns.SpellIcon(spellID) end

  local c = ns.colors.proc
  ns.Push("power", ns.Compose("power", name .. "!", tex), c[1], c[2], c[3])
end

--------------------------------------------------------------------------------
-- Enregistrement
--------------------------------------------------------------------------------
function ns:InitEvents()
  BuildQualityHex()

  selfLoot  = BuildPatterns(LOOT_SELF, true)
  otherLoot = BuildPatterns(LOOT_OTHER, true)

  xpPatterns    = BuildPatterns(XP_GLOBALS)
  honorPatterns = BuildPatterns(HONOR_GLOBALS)
  repUp         = BuildPatterns(REP_UP)
  repDown       = BuildPatterns(REP_DOWN)

  repDownAnchors = BuildDownAnchors(REP_UP, REP_DOWN)

  lastMoney = GetMoney() or 0

  ns.RegisterEvent("CHAT_MSG_LOOT", OnLoot)
  ns.RegisterEvent("CHAT_MSG_CURRENCY", OnCurrency)
  ns.RegisterEvent("PLAYER_MONEY", OnMoney)
  ns.RegisterEvent("CHAT_MSG_COMBAT_XP_GAIN", OnXP)
  ns.RegisterEvent("CHAT_MSG_COMBAT_FACTION_CHANGE", OnReputation)
  ns.RegisterEvent("CHAT_MSG_COMBAT_HONOR_GAIN", OnHonor)
  ns.RegisterEvent("PLAYER_REGEN_DISABLED", OnCombatStart)
  ns.RegisterEvent("PLAYER_REGEN_ENABLED", OnCombatEnd)
  ns.RegisterEvent("SPELL_ACTIVATION_OVERLAY_SHOW", OnProc)
  ns.RegisterUnitEvent("UNIT_HEALTH", "player", OnHealth)
end
