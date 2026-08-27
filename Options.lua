--[[--------------------------------------------------------------------------
  CT-Reborn -- Options.lua
  Self-contained configuration panel (no external library).
----------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
local format, floor, min, max, abs = string.format, math.floor, math.min, math.max, math.abs

local COL_W, GAP = 230, 16
local CONTENT_W  = COL_W * 2 + GAP

--------------------------------------------------------------------------------
-- Decoration helpers
--------------------------------------------------------------------------------
local function Fill(frame, r, g, b, a)
  local t = frame:CreateTexture(nil, "BACKGROUND")
  t:SetAllPoints()
  t:SetColorTexture(r, g, b, a)
  return t
end

local function Border(frame, r, g, b, a)
  local parts = {}
  for i = 1, 4 do
    local t = frame:CreateTexture(nil, "BORDER")
    t:SetColorTexture(r, g, b, a)
    parts[i] = t
  end
  parts[1]:SetPoint("TOPLEFT");     parts[1]:SetPoint("TOPRIGHT");    parts[1]:SetHeight(1)
  parts[2]:SetPoint("BOTTOMLEFT");  parts[2]:SetPoint("BOTTOMRIGHT"); parts[2]:SetHeight(1)
  parts[3]:SetPoint("TOPLEFT");     parts[3]:SetPoint("BOTTOMLEFT");  parts[3]:SetWidth(1)
  parts[4]:SetPoint("TOPRIGHT");    parts[4]:SetPoint("BOTTOMRIGHT"); parts[4]:SetWidth(1)
  return parts
end

local function SetBorderColor(parts, r, g, b, a)
  for i = 1, #parts do parts[i]:SetColorTexture(r, g, b, a) end
end

--------------------------------------------------------------------------------
-- Shared dropdown popup
-- One list, one row pool and one click catcher for the whole panel. Building
-- them inside each dropdown meant ~38 fullscreen frames and ~145 rows, and WoW
-- never destroys a frame, so every profile reset leaked all of them again.
--------------------------------------------------------------------------------
local ROW_H, MAXROWS = 18, 12
local popup, catcher, rows
local owner       -- dropdown widget currently driving the popup
local popupItems  -- its item list, resolved at open time

local function UpdateRows()
  if not owner then return end
  local cur = owner.get()
  for i = 1, MAXROWS do
    local row = rows[i]
    local it  = (i <= popup.shown) and popupItems[i + popup.offset] or nil
    if it then
      row.value = it.value
      row.label:SetText(it.text)
      local sel = (cur == it.value)
      row.label:SetTextColor(sel and 1 or 0.85, sel and 0.82 or 0.85, sel and 0.15 or 0.85)
      row:Show()
    else
      row:Hide()
    end
  end
end

local function HidePopup()
  if popup then popup:Hide() end
end

local function BuildPopup()
  popup = CreateFrame("Frame", nil, UIParent)
  popup:SetFrameStrata("FULLSCREEN_DIALOG")
  popup:SetFrameLevel(50)
  popup:SetSize(COL_W, ROW_H + 8)
  Fill(popup, 0.04, 0.04, 0.06, 0.98)
  Border(popup, 0.40, 0.55, 0.70, 1)
  popup:EnableMouse(true)
  popup:EnableMouseWheel(true)
  popup:Hide()
  popup.offset, popup.shown = 0, 0

  rows = {}
  for i = 1, MAXROWS do
    local row = CreateFrame("Button", nil, popup)
    row:SetSize(COL_W - 8, ROW_H)
    row:SetPoint("TOPLEFT", 4, -4 - (i - 1) * ROW_H)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetPoint("LEFT", 4, 0)
    row.label:SetPoint("RIGHT", -4, 0)
    row.label:SetJustifyH("LEFT")
    row:SetScript("OnClick", function(self)
      local set = owner and owner.set
      popup:Hide()
      if set then set(self.value) end
      ns:RefreshOptions()
    end)
    rows[i] = row
  end

  popup:SetScript("OnMouseWheel", function(self, delta)
    self.offset = max(0, min(#popupItems - self.shown, self.offset - delta))
    UpdateRows()
  end)

  -- GLOBAL_MOUSE_DOWN lets a click outside close the list without being eaten,
  -- so the player's next click still reaches whatever they aimed at, and
  -- nothing ever covers the rest of the UI. Unknown events raise an error, so
  -- the probe doubles as the feature test for older clients.
  local globalMouse = pcall(popup.RegisterEvent, popup, "GLOBAL_MOUSE_DOWN")
  if globalMouse then
    popup:UnregisterEvent("GLOBAL_MOUSE_DOWN") -- only while the list is open
    popup:SetScript("OnEvent", function(self)
      if self:IsMouseOver() then return end
      -- Over the owning button: let its OnClick do the toggling instead.
      if owner and owner.btn:IsMouseOver() then return end
      self:Hide()
    end)
  else
    -- Fallback for clients without that event: a shared catcher. It covers the
    -- screen while a list is open, which is why it is the last resort.
    catcher = CreateFrame("Button", nil, UIParent)
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:SetFrameLevel(49)
    catcher:RegisterForClicks("AnyUp") -- right and middle click must close too
    catcher:Hide()
    catcher:SetScript("OnClick", HidePopup)
  end

  popup:SetScript("OnShow", function(self)
    if globalMouse then self:RegisterEvent("GLOBAL_MOUSE_DOWN") end
    if catcher then catcher:Show() end
  end)
  popup:SetScript("OnHide", function(self)
    if globalMouse then self:UnregisterEvent("GLOBAL_MOUSE_DOWN") end
    if catcher then catcher:Hide() end
    owner = nil
  end)
end

local function OpenPopup(dd)
  if popup and popup:IsShown() and owner == dd then popup:Hide() return end
  if not popup then BuildPopup() end
  popup:Hide() -- clears `owner` through OnHide

  local list = dd.items()
  if #list == 0 then return end

  owner, popupItems = dd, list
  popup.shown  = min(#list, MAXROWS)
  popup.offset = 0

  local cur = dd.get()
  for i = 1, #list do
    if list[i].value == cur then
      popup.offset = max(0, min(#list - popup.shown, i - 3))
      break
    end
  end

  local w = dd.btn:GetWidth()
  if not w or w < 40 then w = COL_W end
  popup:SetSize(w, popup.shown * ROW_H + 8)
  for i = 1, MAXROWS do rows[i]:SetWidth(w - 8) end
  popup:ClearAllPoints()
  popup:SetPoint("TOPLEFT", dd.btn, "BOTTOMLEFT", 0, -2)
  UpdateRows()
  popup:Show()
end

--------------------------------------------------------------------------------
-- Widgets
--------------------------------------------------------------------------------
local function NewHeader(parent, text)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(CONTENT_W, 30)
  local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetPoint("BOTTOMLEFT", 0, 6)
  fs:SetText("|cff5bc8ff" .. text .. "|r")
  local line = f:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(0.35, 0.55, 0.7, 0.5)
  line:SetPoint("BOTTOMLEFT", 0, 2)
  line:SetPoint("BOTTOMRIGHT", 0, 2)
  line:SetHeight(1)
  f.h, f.full = 30, true
  f.Refresh = function() end
  return f
end

local function NewText(parent, text)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(CONTENT_W, 26)
  local fs = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  fs:SetPoint("TOPLEFT", 0, -2)
  fs:SetPoint("RIGHT", 0, 0)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  f.h, f.full = 26, true
  f.Refresh = function() end
  return f
end

local function NewCheck(parent, text, get, set, full)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(full and CONTENT_W or COL_W, 26)

  local cb = CreateFrame("CheckButton", nil, f)
  cb:SetSize(24, 24)
  cb:SetPoint("TOPLEFT", 0, 0)
  cb:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  cb:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  cb:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  cb:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")

  local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  fs:SetPoint("RIGHT", f, "RIGHT", -2, 0)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)

  cb:SetScript("OnClick", function(self)
    set(self:GetChecked() and true or false)
    ns:RefreshOptions()
  end)

  f.h, f.full = 26, full
  f.Refresh = function() cb:SetChecked(get() and true or false) end
  return f
end

local function NewButton(parent, text, onClick, full)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(full and CONTENT_W or COL_W, 30)

  local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  b:SetSize(260, 24)
  b:SetPoint("TOPLEFT", 0, -2)
  b:SetText(text)
  b:SetScript("OnClick", onClick)

  f.h, f.full = 30, full
  f.Refresh = function() end
  return f
end

local function NewSlider(parent, text, minV, maxV, step, get, set, fmt)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(COL_W, 44)

  local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("TOPLEFT", 0, 0)
  label:SetText(text)

  local value = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  value:SetPoint("TOPRIGHT", 0, 0)

  -- Bounds may be functions: position and size limits follow UIParent, which
  -- changes with resolution and UI scale while the panel is open.
  local function bounds()
    local lo = type(minV) == "function" and minV() or minV
    local hi = type(maxV) == "function" and maxV() or maxV
    lo, hi = tonumber(lo) or 0, tonumber(hi) or 0
    if hi < lo then hi = lo end
    return lo, hi
  end

  local s = CreateFrame("Slider", nil, f)
  s:SetPoint("TOPLEFT", 0, -17)
  s:SetPoint("TOPRIGHT", 0, -17)
  s:SetHeight(16)
  s:SetOrientation("HORIZONTAL")
  s:SetMinMaxValues(bounds())
  s:SetValueStep(step)
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  local thumb = s:GetThumbTexture()
  if thumb then thumb:SetSize(14, 22) end

  local track = s:CreateTexture(nil, "BACKGROUND")
  track:SetColorTexture(0, 0, 0, 0.6)
  track:SetPoint("LEFT", 0, 0)
  track:SetPoint("RIGHT", 0, 0)
  track:SetHeight(5)

  local function display(v)
    value:SetText(fmt and format(fmt, v) or tostring(v))
  end

  s:SetScript("OnValueChanged", function(self, v)
    if step >= 1 then
      v = floor(v + 0.5)
    else
      v = floor(v / step + 0.5) * step
      v = floor(v * 1000 + 0.5) / 1000
    end
    display(v)
    if self.locked then return end
    set(v)
  end)

  f.h = 44
  f.Refresh = function()
    -- Clamp to what the slider can actually represent: showing a raw value the
    -- thumb cannot reach made the panel lie, and the next click on the bar
    -- teleported the frame back inside the old hard-coded range.
    local lo, hi = bounds()
    local v = max(lo, min(hi, tonumber(get()) or lo))
    s.locked = true
    s:SetMinMaxValues(lo, hi)
    s:SetValue(v)
    s.locked = false
    display(v)
  end
  return f
end

local function NewDropdown(parent, text, items, get, set)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(COL_W, 44)

  local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("TOPLEFT", 0, 0)
  label:SetText(text)

  local btn = CreateFrame("Button", nil, f)
  btn:SetPoint("TOPLEFT", 0, -16)
  btn:SetPoint("TOPRIGHT", 0, -16)
  btn:SetHeight(22)
  Fill(btn, 0.06, 0.06, 0.08, 0.95)
  Border(btn, 0.35, 0.35, 0.40, 1)
  btn:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

  local cur = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cur:SetPoint("LEFT", 6, 0)
  cur:SetPoint("RIGHT", -20, 0)
  cur:SetJustifyH("LEFT")

  local arrow = btn:CreateTexture(nil, "OVERLAY")
  arrow:SetSize(16, 16)
  arrow:SetPoint("RIGHT", -3, 0)
  arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")

  -- `items` may be a function. The font list is rebuilt at PLAYER_LOGIN and
  -- again whenever LibSharedMedia registers more, so capturing the table (and
  -- freezing the row count) at build time would pin the widget to a stale list.
  local resolve = (type(items) == "function") and items or function() return items end
  f.items, f.get, f.set, f.btn = resolve, get, set, btn

  btn:SetScript("OnClick", function() OpenPopup(f) end)

  f.h = 44
  f.Refresh = function()
    local v = get()
    local txt = tostring(v)
    for _, it in ipairs(resolve()) do
      if it.value == v then txt = it.text break end
    end
    cur:SetText(txt)
    if popup and popup:IsShown() and owner == f then UpdateRows() end
  end
  return f
end

local function NewColor(parent, text, get, set)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(COL_W, 26)

  local btn = CreateFrame("Button", nil, f)
  btn:SetSize(22, 18)
  btn:SetPoint("TOPLEFT", 1, -3)
  Border(btn, 0.5, 0.5, 0.5, 1)
  local swatch = btn:CreateTexture(nil, "ARTWORK")
  swatch:SetPoint("TOPLEFT", 1, -1)
  swatch:SetPoint("BOTTOMRIGHT", -1, 1)

  local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", btn, "RIGHT", 5, 0)
  fs:SetPoint("RIGHT", f, "RIGHT", -2, 0)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)

  btn:SetScript("OnClick", function()
    local r, g, b = get()
    local function apply()
      local nr, ng, nb = ColorPickerFrame:GetColorRGB()
      set(nr, ng, nb)
      swatch:SetColorTexture(nr, ng, nb)
    end
    local function cancel()
      set(r, g, b)
      swatch:SetColorTexture(r, g, b)
    end
    if ColorPickerFrame.SetupColorPickerAndShow then
      ColorPickerFrame:SetupColorPickerAndShow({
        r = r, g = g, b = b, hasOpacity = false,
        swatchFunc = apply, cancelFunc = cancel,
      })
    else
      ColorPickerFrame.func       = apply
      ColorPickerFrame.cancelFunc = cancel
      ColorPickerFrame.hasOpacity = false
      ColorPickerFrame:SetColorRGB(r, g, b)
      ColorPickerFrame:Hide()
      ColorPickerFrame:Show()
    end
  end)

  f.h = 26
  f.Refresh = function() swatch:SetColorTexture(get()) end
  return f
end

local function NewEditBox(parent, text, get, set)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(COL_W, 44)

  local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("TOPLEFT", 0, 0)
  label:SetText(text)

  local eb = CreateFrame("EditBox", nil, f)
  eb:SetPoint("TOPLEFT", 0, -16)
  eb:SetPoint("TOPRIGHT", 0, -16)
  eb:SetHeight(22)
  eb:SetAutoFocus(false)
  eb:SetMaxLetters(60)
  eb:SetFontObject("GameFontHighlightSmall")
  eb:SetTextInsets(6, 6, 0, 0)
  Fill(eb, 0.06, 0.06, 0.08, 0.95)
  local border = Border(eb, 0.35, 0.35, 0.40, 1)

  -- `set` returns the value that was actually stored. When it differs from what
  -- was typed the entry was sanitized away, and the player has to see it.
  local function Commit(self)
    local typed = self:GetText() or ""
    local kept  = set(typed)
    if kept ~= nil and kept ~= typed then
      self:SetText(kept)
      SetBorderColor(border, 0.85, 0.15, 0.15, 1)
      if C_Timer and C_Timer.After then
        C_Timer.After(2, function() SetBorderColor(border, 0.35, 0.35, 0.40, 1) end)
      end
    end
  end

  eb:SetScript("OnEnterPressed", function(self)
    Commit(self)
    self.abandoned = true -- already committed; the focus loss must not redo it
    self:ClearFocus()
  end)
  eb:SetScript("OnEscapePressed", function(self)
    -- ClearFocus fires OnEditFocusLost, which used to commit the very text the
    -- player just cancelled. Flag the edit as abandoned before letting go.
    self.abandoned = true
    self:ClearFocus()
  end)
  eb:SetScript("OnEditFocusLost", function(self)
    if self.abandoned then
      self.abandoned = nil
      f.Refresh()
      return
    end
    Commit(self)
  end)

  f.h = 44
  f.Refresh = function() if not eb:HasFocus() then eb:SetText(get() or "") end end
  return f
end

--------------------------------------------------------------------------------
-- Choice lists
--------------------------------------------------------------------------------
local OUTLINES = {
  { value = "NONE",               text = L["None"] },
  { value = "OUTLINE",            text = L["Thin"] },
  { value = "THICKOUTLINE",       text = L["Thick"] },
  { value = "OUTLINE,MONOCHROME", text = L["Thin + monochrome"] },
}

local JUSTIFY = {
  { value = "LEFT",   text = L["Left"] },
  { value = "CENTER", text = L["Center"] },
  { value = "RIGHT",  text = L["Right"] },
}

local INSERT = {
  { value = "BOTTOM", text = L["Upward"] },
  { value = "TOP",    text = L["Downward"] },
}

local SIDES = {
  { value = "LEFT",  text = L["Left of the text"] },
  { value = "RIGHT", text = L["Right of the text"] },
}

local STRATA = {
  { value = "BACKGROUND", text = "BACKGROUND" },
  { value = "LOW",        text = "LOW" },
  { value = "MEDIUM",     text = "MEDIUM" },
  { value = "HIGH",       text = "HIGH" },
  { value = "DIALOG",     text = "DIALOG" },
}

local SEPARATORS = {
  { value = "",  text = L["None"] },
  { value = ",", text = L["Comma (12,345)"] },
  { value = " ", text = L["Space (12 345)"] },
  { value = ".", text = L["Period (12.345)"] },
}

local function QualityList()
  local t = {}
  for i = 0, 5 do
    t[#t + 1] = { value = i, text = _G["ITEM_QUALITY" .. i .. "_DESC"] or tostring(i) }
  end
  return t
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------
local win, scroll, navButtons, pages, current

local function Layout(child, items)
  local yL, yR = -6, -6
  for _, it in ipairs(items) do
    it:ClearAllPoints()
    if it.full then
      local y = min(yL, yR)
      it:SetPoint("TOPLEFT", child, "TOPLEFT", 2, y)
      it:SetWidth(CONTENT_W)
      yL = y - it.h
      yR = yL
    elseif yL >= yR then
      it:SetPoint("TOPLEFT", child, "TOPLEFT", 2, yL)
      it:SetWidth(COL_W)
      yL = yL - it.h
    else
      it:SetPoint("TOPLEFT", child, "TOPLEFT", 2 + COL_W + GAP, yR)
      it:SetWidth(COL_W)
      yR = yR - it.h
    end
  end
  child:SetHeight(abs(min(yL, yR)) + 12)
end

--------------------------------------------------------------------------------
-- Pages
--------------------------------------------------------------------------------
local function BuildGlobalPage(child)
  -- Read the config through a function, never through a captured reference:
  -- a profile reset replaces every config table, and a page built earlier would
  -- keep reading and writing the discarded ones.
  local function D() return ns.db end
  local w = {}
  local function add(x) w[#w + 1] = x end

  add(NewHeader(child, L["Display"]))
  add(NewCheck(child, L["Hide Blizzard's floating combat text"],
    function() return D().disableBlizzardFCT end,
    function(v)
      local db = D()
      db.disableBlizzardFCT = v
      if v then
        ns:ApplyBlizzardFCT()
      else
        -- Same exit path as the button below and as /ctr cvars: the snapshot
        -- must go with the restore, because ApplyBlizzardFCT only ever takes a
        -- new one for a CVar it has not already recorded.
        ns:RestoreBlizzardFCT()
        wipe(db.savedCVars)
      end
    end, true))
  add(NewText(child, L["Those are client settings that outlive the addon, so here is the way back:"]))
  add(NewButton(child, L["Restore Blizzard's combat text"], function()
    local db = ns.db
    db.disableBlizzardFCT = false
    ns:RestoreBlizzardFCT()
    -- Drop the snapshot too: the CVars now hold the player's own values again,
    -- so a later re-disable must take a fresh one.
    wipe(db.savedCVars)
    ns:RefreshOptions()
    ns.Print(L["Blizzard's floating combat text has been restored."])
  end, true))

  add(NewCheck(child, L["Abbreviate large numbers (12.3K)"],
    function() return D().abbreviate end,
    function(v) D().abbreviate = v end))
  add(NewSlider(child, L["Abbreviate above"], 1000, 100000, 1000,
    function() return D().abbrevThreshold end,
    function(v) D().abbrevThreshold = v end))
  add(NewDropdown(child, L["Thousands separator"], SEPARATORS,
    function() return D().separator end,
    function(v) D().separator = v end))
  add(NewCheck(child, L["Color by spell school"],
    function() return D().colorBySchool end,
    function(v) D().colorBySchool = v end))
  add(NewEditBox(child, L["Crit format (%s = the number)"],
    function() return D().critFormat end,
    function(v)
      -- Free text goes straight into string.format, where anything but exactly
      -- one %s raises a hard Lua error on every crit. A rejected entry keeps
      -- the format that was already working instead of silently flattening it.
      if ns.SafeCritFormat(v) ~= v then
        ns.Print(L["Crit format rejected: it must contain exactly one %s and no other directive."])
        return D().critFormat
      end
      D().critFormat = v
      return v
    end))

  add(NewHeader(child, L["Filters and merging"]))
  add(NewCheck(child, L["Merge repeated hits"],
    function() return D().merge end,
    function(v) D().merge = v end))
  add(NewSlider(child, L["Merge window (s)"], 0.1, 2, 0.1,
    function() return D().mergeWindow end,
    function(v) D().mergeWindow = v end, "%.1f"))
  add(NewSlider(child, L["Minimum damage shown"], 0, 20000, 100,
    function() return D().damageThreshold end,
    function(v) D().damageThreshold = v end))
  add(NewSlider(child, L["Minimum healing shown"], 0, 20000, 100,
    function() return D().healThreshold end,
    function(v) D().healThreshold = v end))
  add(NewCheck(child, L["Show periodic effects (DoT / HoT)"],
    function() return D().showPeriodic end,
    function(v) D().showPeriodic = v end, true))
  add(NewCheck(child, L["Show your own misses and dodges"],
    function() return D().showMisses end,
    function(v) D().showMisses = v end))
  add(NewCheck(child, L["Show misses against you"],
    function() return D().showIncomingMisses end,
    function(v) D().showIncomingMisses = v end))
  add(NewCheck(child, L["Show overhealing"],
    function() return D().showOverheal end,
    function(v) D().showOverheal = v end))
  add(NewCheck(child, L["Show absorbs on you"],
    function() return D().showAbsorbs end,
    function(v) D().showAbsorbs = v end))
  add(NewCheck(child, L["Show healing you receive"],
    function() return D().showIncomingHeals end,
    function(v) D().showIncomingHeals = v end))
  add(NewCheck(child, L["Show pet damage"],
    function() return D().showPet end,
    function(v) D().showPet = v end))
  add(NewCheck(child, L["Distinct color for the pet"],
    function() return D().colorPet end,
    function(v) D().colorPet = v end))
  add(NewCheck(child, L["Show vehicle combat as your own"],
    function() return D().showVehicle end,
    function(v) D().showVehicle = v end, true))

  add(NewHeader(child, L["Minimap"]))
  add(NewCheck(child, L["Show the minimap button"],
    function() return not D().minimap.hide end,
    function(v) D().minimap.hide = not v; ns:UpdateMinimapButton() end, true))
  add(NewText(child, L["Left click opens the options, right click locks or unlocks the frames, and dragging moves the button around the ring."]))

  return w
end

local function BuildFramePage(child, key)
  -- Same rule as the global page: resolve the config on every access so a
  -- profile reset does not strand the widgets on orphaned tables.
  local function C() return ns.db.frames[key] end
  local function D() return ns.db end
  local w = {}
  local function add(x) w[#w + 1] = x end

  -- Position and size limits come from UIParent, not from constants: at 1440p,
  -- 4K or ultrawide the old +/-1600 could not reach the edges of the screen.
  local function maxX() local x = ns.PositionLimit() return x end
  local function maxY() local _, y = ns.PositionLimit() return y end
  local function minX() return -maxX() end
  local function minY() return -maxY() end

  add(NewHeader(child, ns.frameLabels[key]))
  add(NewText(child, ns.frameHints[key]))
  add(NewCheck(child, L["Enable this frame"],
    function() return C().enabled end,
    function(v) C().enabled = v; ns:ApplyFrame(key) end, true))

  add(NewHeader(child, L["Text"]))
  -- ns.fonts is rebuilt at PLAYER_LOGIN and on every LibSharedMedia
  -- registration, so the list has to be read at open time, not captured.
  add(NewDropdown(child, L["Font"], function() return ns.fonts end,
    function() return C().font end,
    function(v) C().font = v; ns:ApplyFrame(key) end))
  add(NewSlider(child, L["Size"], 8, 48, 1,
    function() return C().fontSize end,
    function(v) C().fontSize = v; ns:ApplyFrame(key) end))
  add(NewDropdown(child, L["Outline"], OUTLINES,
    function() return C().outline end,
    function(v) C().outline = v; ns:ApplyFrame(key) end))
  add(NewDropdown(child, L["Alignment"], JUSTIFY,
    function() return C().justify end,
    function(v) C().justify = v; ns:ApplyFrame(key) end))
  add(NewCheck(child, L["Drop shadow"],
    function() return C().shadow end,
    function(v) C().shadow = v; ns:ApplyFrame(key) end))
  add(NewCheck(child, L["Fixed color (ignores automatic colors)"],
    function() return C().customColor end,
    function(v) C().customColor = v end))
  add(NewColor(child, L["Fixed color"],
    function() local c = C().color return c[1], c[2], c[3] end,
    function(r, g, b) local c = C().color c[1], c[2], c[3] = r, g, b end))

  add(NewHeader(child, L["Frame and scrolling"]))
  add(NewSlider(child, L["Width"], 60, maxX, 5,
    function() return C().width end,
    function(v) C().width = v; ns:ApplyFrame(key) end))
  add(NewSlider(child, L["Height"], 40, maxY, 5,
    function() return C().height end,
    function(v) C().height = v; ns:ApplyFrame(key) end))
  add(NewSlider(child, L["Position X"], minX, maxX, 5,
    function() return C().x end,
    function(v) C().x = v; ns:ApplyFrame(key) end))
  add(NewSlider(child, L["Position Y"], minY, maxY, 5,
    function() return C().y end,
    function(v) C().y = v; ns:ApplyFrame(key) end))
  add(NewDropdown(child, L["Text direction"], INSERT,
    function() return C().insert end,
    function(v) C().insert = v; ns:ApplyFrame(key) end))
  add(NewDropdown(child, L["Frame strata"], STRATA,
    function() return C().strata end,
    function(v) C().strata = v; ns:ApplyFrame(key) end))
  add(NewSlider(child, L["Opacity"], 0.1, 1, 0.05,
    function() return C().alpha end,
    function(v) C().alpha = v; ns:ApplyFrame(key) end, "%.2f"))
  add(NewSlider(child, L["Line spacing"], 0, 12, 1,
    function() return C().spacing end,
    function(v) C().spacing = v; ns:ApplyFrame(key) end))
  add(NewSlider(child, L["Time visible (s)"], 0.5, 15, 0.5,
    function() return C().timeVisible end,
    function(v) C().timeVisible = v; ns:ApplyFrame(key) end, "%.1f"))
  add(NewSlider(child, L["Fade duration (s)"], 0, 3, 0.1,
    function() return C().fadeDuration end,
    function(v) C().fadeDuration = v; ns:ApplyFrame(key) end, "%.1f"))
  add(NewSlider(child, L["Maximum lines"], 10, 200, 5,
    function() return C().maxLines end,
    function(v) C().maxLines = v; ns:ApplyFrame(key) end))
  add(NewCheck(child, L["Fade out"],
    function() return C().fade end,
    function(v) C().fade = v; ns:ApplyFrame(key) end))

  add(NewHeader(child, L["Icons"]))
  add(NewCheck(child, L["Show spell icons"],
    function() return C().icons end,
    function(v) C().icons = v end))
  add(NewSlider(child, L["Icon size (0 = font size)"], 0, 40, 1,
    function() return C().iconSize end,
    function(v) C().iconSize = v end))
  add(NewDropdown(child, L["Icon position"], SIDES,
    function() return C().iconSide end,
    function(v) C().iconSide = v end))

  ------------------------------------------------------------- content ----
  if key == "power" then
    add(NewHeader(child, L["Content"]))
    add(NewCheck(child, L["Resource gains"],
      function() return D().power.energize end,
      function(v) D().power.energize = v end))
    add(NewCheck(child, L["Periodic gains (ticks)"],
      function() return D().power.periodic end,
      function(v) D().power.periodic = v end))
    add(NewCheck(child, L["Spell procs"],
      function() return D().power.procs end,
      function(v) D().power.procs = v end))
    add(NewSlider(child, L["Minimum gain shown"], 1, 500, 1,
      function() return D().power.threshold end,
      function(v) D().power.threshold = v end))

  elseif key == "general" then
    add(NewHeader(child, L["Content"]))
    add(NewCheck(child, L["Buffs gained / lost"],
      function() return D().general.buffs end,
      function(v) D().general.buffs = v end))
    add(NewCheck(child, L["Debuffs gained / lost"],
      function() return D().general.debuffs end,
      function(v) D().general.debuffs = v end))
    add(NewCheck(child, L["Interrupts"],
      function() return D().general.interrupts end,
      function(v) D().general.interrupts = v end))
    add(NewCheck(child, L["Killing blows"],
      function() return D().general.killingBlows end,
      function(v) D().general.killingBlows = v end))
    add(NewCheck(child, L["Dispels / spell steals"],
      function() return D().general.dispels end,
      function(v) D().general.dispels = v end))
    add(NewCheck(child, L["Entering / leaving combat"],
      function() return D().general.combatState end,
      function(v) D().general.combatState = v end))
    add(NewCheck(child, L["Low health warning"],
      function() return D().general.lowHealth end,
      function(v) D().general.lowHealth = v end))
    add(NewSlider(child, L["Low health threshold (%)"], 5, 90, 5,
      function() return D().general.lowHealthPct end,
      function(v) D().general.lowHealthPct = v end))
    add(NewCheck(child, L["Reputation"],
      function() return D().general.reputation end,
      function(v) D().general.reputation = v end))
    add(NewCheck(child, L["Honor"],
      function() return D().general.honor end,
      function(v) D().general.honor = v end))
    add(NewCheck(child, L["Experience"],
      function() return D().general.experience end,
      function(v) D().general.experience = v end))

  elseif key == "loot" then
    add(NewHeader(child, L["Content"]))
    add(NewCheck(child, L["Items looted"],
      function() return D().loot.items end,
      function(v) D().loot.items = v end))
    add(NewCheck(child, L["Money"],
      function() return D().loot.money end,
      function(v) D().loot.money = v end))
    add(NewCheck(child, L["Currencies"],
      function() return D().loot.currency end,
      function(v) D().loot.currency = v end))
    add(NewDropdown(child, L["Minimum quality"], QualityList(),
      function() return D().loot.quality end,
      function(v) D().loot.quality = v end))
  end

  return w
end

--------------------------------------------------------------------------------
-- Navigation
--------------------------------------------------------------------------------
local function ShowPage(key)
  HidePopup()
  local page = pages[key]
  if not page then
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(CONTENT_W + 8, 100)
    local widgets = (key == "global") and BuildGlobalPage(child) or BuildFramePage(child, key)
    Layout(child, widgets)
    page = { child = child, widgets = widgets }
    pages[key] = page
  end

  if current and pages[current] then pages[current].child:Hide() end
  current = key
  scroll:SetScrollChild(page.child)
  page.child:Show()
  scroll:SetVerticalScroll(0)

  for k, b in pairs(navButtons) do
    if k == key then b:LockHighlight() else b:UnlockHighlight() end
  end

  for _, wdg in ipairs(page.widgets) do wdg.Refresh() end
end

--------------------------------------------------------------------------------
-- Window construction
--------------------------------------------------------------------------------
local function BuildWindow()
  win = CreateFrame("Frame", "CTRebornOptions", UIParent)
  win:SetSize(660, 570)
  win:SetPoint("CENTER")
  win:SetFrameStrata("DIALOG")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetClampedToScreen(true)
  -- The dropdown popup lives on UIParent, so it would outlive ESC on its own.
  win:SetScript("OnHide", HidePopup)
  Fill(win, 0.05, 0.05, 0.07, 0.96)
  Border(win, 0.30, 0.50, 0.65, 1)
  win:Hide()

  tinsert(UISpecialFrames, "CTRebornOptions")

  local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 14, -13)
  title:SetText("|cff5bc8ffCT-Reborn|r  |cff888888v" .. ns.version .. "|r")

  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  -- navigation bar
  navButtons = {}
  local entries = { { "global", L["General (options)"] } }
  for _, k in ipairs(ns.frameOrder) do
    entries[#entries + 1] = { k, ns.frameLabels[k] }
  end

  local prev
  for _, e in ipairs(entries) do
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(122, 24)
    if prev then
      b:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -3)
    else
      b:SetPoint("TOPLEFT", 12, -46)
    end
    b:SetText(e[2])
    b:SetScript("OnClick", function() ShowPage(e[1]) end)
    navButtons[e[1]] = b
    prev = b
  end

  -- action buttons
  local lockBtn = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  lockBtn:SetSize(122, 24)
  lockBtn:SetPoint("BOTTOMLEFT", 12, 46)
  lockBtn:SetScript("OnClick", function() ns:SetLocked(not ns.db.locked) end)
  win.lockBtn = lockBtn

  local testBtn = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  testBtn:SetSize(122, 24)
  testBtn:SetPoint("BOTTOMLEFT", lockBtn, "TOPLEFT", 0, 4)
  testBtn:SetText(L["Test"])
  testBtn:SetScript("OnClick", function() ns:RunTest() end)

  local resetBtn = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  resetBtn:SetSize(122, 24)
  resetBtn:SetPoint("BOTTOMLEFT", 12, 16)
  resetBtn:SetText(L["Reset"])
  resetBtn:SetScript("OnClick", function() ns:ResetProfile() end)

  -- content area
  local box = CreateFrame("Frame", nil, win)
  box:SetPoint("TOPLEFT", 142, -44)
  box:SetPoint("BOTTOMRIGHT", -12, 14)
  Fill(box, 0, 0, 0, 0.35)
  Border(box, 0.25, 0.25, 0.30, 1)

  scroll = CreateFrame("ScrollFrame", nil, box)
  scroll:SetPoint("TOPLEFT", 6, -6)
  scroll:SetPoint("BOTTOMRIGHT", -6, 6)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local kid = self:GetScrollChild()
    if not kid then return end
    local limit = max(0, kid:GetHeight() - self:GetHeight())
    self:SetVerticalScroll(min(limit, max(0, self:GetVerticalScroll() - delta * 35)))
  end)

  local hint = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("BOTTOMLEFT", 142, 2)
  hint:SetText(L["Mouse wheel to scroll  |  /ctr lock to move the frames"])

  pages = {}
end

local function OpenOptions()
  if not win then BuildWindow() end
  if not win:IsShown() then
    win:Show()
    ShowPage(current or "global")
  end
  ns:RefreshOptions()
  win:Raise()
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------
function ns:ResetProfile()
  HidePopup()

  -- savedCVars holds the player's own Blizzard combat-text settings, which live
  -- in the client config and not in our SavedVariables. Wiping it made the next
  -- ApplyBlizzardFCT snapshot the zeroes this addon had just written, killing
  -- that combat text for good -- uninstalling included.
  local keptCVars   = (CTRebornDB and CTRebornDB.savedCVars) or {}
  local wasUnlocked = not (ns.db and ns.db.locked)

  for k in pairs(CTRebornDB) do CTRebornDB[k] = nil end
  ns.db = ns.CopyDefaults(CTRebornDB, ns.defaults)
  ns.db.savedCVars = keptCVars
  ns.db.dbVersion  = ns.DB_VERSION
  ns.db.locked     = true
  ns.Sanitize(ns.db)

  ns:ApplyBlizzardFCT()
  ns:RefreshAllFrames()

  -- Pages read the config live, so they survive the reset untouched; rebuilding
  -- them here would leak every frame they own.
  if wasUnlocked then
    -- SetLocked relocks the anchors, cancels the sample-text ticker and
    -- refreshes the panel, so the Lock button stops lying about its state.
    ns:SetLocked(true)
  else
    ns:RefreshOptions()
  end

  ns.Print(L["Settings restored to their defaults."])
end

function ns:RefreshOptions()
  if not win then return end
  if win.lockBtn then
    win.lockBtn:SetText(ns.db.locked and L["Unlock"] or L["Lock"])
  end
  if not win:IsShown() then return end
  local page = current and pages[current]
  if not page then return end
  for _, wdg in ipairs(page.widgets) do wdg.Refresh() end
end

function ns:ToggleOptions()
  if win and win:IsShown() then
    win:Hide()
  else
    OpenOptions()
  end
end

-- The slider bounds follow UIParent, so a resolution or scale change has to
-- re-derive them rather than leave the panel on stale limits. Wrapped: an
-- event a client does not know raises an error from RegisterEvent.
for _, ev in ipairs({ "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED" }) do
  pcall(ns.RegisterEvent, ev, function() ns:RefreshOptions() end)
end

--------------------------------------------------------------------------------
-- Entry in Blizzard's interface options, when that API exists
--------------------------------------------------------------------------------
local function RegisterSettingsShortcut()
  if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
    return
  end
  local panel = CreateFrame("Frame")
  panel.name = "CT-Reborn"

  local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  fs:SetPoint("TOPLEFT", 16, -16)
  fs:SetText("CT-Reborn")

  local desc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  desc:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -8)
  desc:SetText(L["Floating combat text. The settings open in their own window."])

  local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  b:SetSize(200, 24)
  b:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -16)
  b:SetText(L["Open CT-Reborn options"])
  b:SetScript("OnClick", function()
    -- No HideUIPanel here: calling it from an addon click taints Blizzard's
    -- panel manager, which later blocks protected frames in combat. Raising
    -- our own window over the settings panel is enough.
    OpenOptions()
  end)

  local cat = Settings.RegisterCanvasLayoutCategory(panel, "CT-Reborn")
  cat.ID = "CT-Reborn"
  Settings.RegisterAddOnCategory(cat)
end

local reg = CreateFrame("Frame")
reg:RegisterEvent("PLAYER_LOGIN")
reg:SetScript("OnEvent", function(self)
  pcall(RegisterSettingsShortcut)
  self:UnregisterEvent("PLAYER_LOGIN")
end)
