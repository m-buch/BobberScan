--------------------------------------------------------------------
-- Bobber scanner for WoW 1.12
--------------------------------------------------------------------

-- CVars: integers >= 1, 1 is slowest
local PITCH_CVAR = 1
local YAW_CVAR   = 1

local DOWN_OFFSET_TIME = 0.5
local SWEEP_TIME       = 0.4
local ROW_STEP_TIME    = 0.1
local ROWS             = 10
local TIMEOUT          = 15

local SWEEP_TAPER = 1.0

local VIEW_SLOT   = 5
local BOX_SIZE    = 48
local BOX_OFFSET  = 150
local BOBBER_NAME = "Fishing Bobber"

local CAST_SCAN_DELAY = 0.7
local SCAN_ON_CAST    = true

local active, phase, phaseElapsed, totalElapsed = false, nil, 0, 0
local rowsLeft, movingLeft = 0, true
local savedPitch, savedYaw
local hasSavedView = false
local fishingMode = false
local resnapshotView = false
local pendingCast = nil
local detectSkip = 0

local driver = CreateFrame("Frame")

-- Restore player's CVars
local function applyRates()
    savedPitch = GetCVar("cameraPitchMoveSpeed")
    savedYaw   = GetCVar("cameraYawMoveSpeed")
    SetCVar("cameraPitchMoveSpeed", math.max(1, math.floor(PITCH_CVAR)))
    SetCVar("cameraYawMoveSpeed",   math.max(1, math.floor(YAW_CVAR)))
end

local function restoreRates()
    if savedPitch then SetCVar("cameraPitchMoveSpeed", savedPitch) end
    if savedYaw   then SetCVar("cameraYawMoveSpeed",   savedYaw)   end
    savedPitch, savedYaw = nil, nil
end

local function stopAllAxes()
    MoveViewUpStop()
    MoveViewDownStop()
    MoveViewLeftStop()
    MoveViewRightStop()
    MoveViewInStop()
    MoveViewOutStop()
end

-- Fishing mode --
-- Enabled by having a fishing road equipped
-- Approach borrowed from FishingBuddy/TackleBox
local MAINHAND_SLOT = GetInventorySlotInfo("MainHandSlot") or 16
-- Exclude Nat Pagle's Fish Terminator which is a weapon
local FISH_TERMINATOR_ID = "19944"

local function hasFishingPole()
    local texture = GetInventoryItemTexture("player", MAINHAND_SLOT)
    if not texture then return false end
    if not string.find(texture, "INV_Fishingpole") then return false end

    local link = GetInventoryItemLink("player", MAINHAND_SLOT)
    if link and string.find(link, "item:" .. FISH_TERMINATOR_ID) then
        return false
    end
    return true
end

-- Center your cursor in this frame so that it is positioned for the scan
local scanFrame = CreateFrame("Frame", "BobberScan_Frame", UIParent)
scanFrame:SetWidth(BOX_SIZE)
scanFrame:SetHeight(BOX_SIZE)
scanFrame:SetPoint("CENTER", UIParent, "CENTER", 0, BOX_OFFSET)
scanFrame:Hide()

local indicator = scanFrame:CreateTexture(nil, "ARTWORK")
indicator:SetAllPoints(scanFrame)
indicator:SetTexture(1, 0, 0, 0.4)

local statusText = scanFrame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
statusText:SetPoint("BOTTOM", scanFrame, "TOP", 0, 10)
statusText:SetText("Cursor here, then right-click")

local function isCursorInBox()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    if not x or not scale or scale == 0 then return false end
    x, y = x / scale, y / scale

    local left, right = scanFrame:GetLeft(), scanFrame:GetRight()
    local bottom, top = scanFrame:GetBottom(), scanFrame:GetTop()
    if not left or not right or not bottom or not top then return false end

    return x >= left and x <= right and y >= bottom and y <= top
end

local function stopScan(reason)
    active, phase = false, nil
    driver:SetScript("OnUpdate", nil)
    stopAllAxes()
    restoreRates()
    if reason then print("Bobber Scan: " .. reason) end
end

BobberScan_Stop = stopScan

local lastInside = nil

local function setFishingMode(on)
    if on == fishingMode then return end
    fishingMode = on
    if on then
        scanFrame:Show()
        lastInside = nil
    else
        if active then stopScan(nil) end
        pendingCast = nil
        scanFrame:Hide()
    end
end

local hintFrame, hintAccum = CreateFrame("Frame"), 0
hintFrame:SetScript("OnUpdate", function()
    if not fishingMode then return end
    hintAccum = hintAccum + arg1
    if hintAccum < 0.1 then return end
    hintAccum = 0
    local inside = isCursorInBox()
    if inside == lastInside then return end
    lastInside = inside
    if inside then
        indicator:SetTexture(0, 1, 0, 0.4)
        statusText:Hide()
    else
        indicator:SetTexture(1, 0, 0, 0.4)
        statusText:Show()
        resnapshotView = true
    end
end)

-- Hide the previously found bobber tooltip to avoid false positive
-- when beginning new scan
local function foundBobber()
    if detectSkip > 0 then
        detectSkip = detectSkip - 1
        return false
    end
    if not GameTooltip:IsShown() then return false end
    return GameTooltipTextLeft1:GetText() == BOBBER_NAME
end

local function currentSweepTime()
    if ROWS <= 1 or SWEEP_TAPER == 1.0 then return SWEEP_TIME end
    local t = (ROWS - rowsLeft) / (ROWS - 1)
    return SWEEP_TIME * (1.0 + (SWEEP_TAPER - 1.0) * t)
end

-- drive() runs every frame, seems to be more consistent at avoiding jumps/stutters
local PHASES = {
    offsetPitch = {
        duration = function() return DOWN_OFFSET_TIME end,
        drive    = function() MoveViewUpStart(1) end,
        next     = "offsetYaw",
    },
    -- Half a sweep sideways
    offsetYaw = {
        duration = function() return currentSweepTime() / 2 end,
        drive    = function() MoveViewRightStart(1) end,
        next     = "sweep",
    },
    sweep = {
        duration = function() return currentSweepTime() end,
        drive    = function()
            if movingLeft then MoveViewLeftStart(1)
            else MoveViewRightStart(1) end
        end,
        next = "rowStep",
    },
    rowStep = {
        duration = function() return ROW_STEP_TIME end,
        drive    = function() MoveViewUpStart(1) end,
        next     = "sweep",
    },
}

-- Stop movement on every axis on entry
local function enterPhase(name)
    phase, phaseElapsed = name, 0
    stopAllAxes()
end

local function advancePhase()
    local nextPhase = PHASES[phase].next
    if phase == "sweep" then
        rowsLeft = rowsLeft - 1
        if rowsLeft <= 0 then
            stopScan("scan complete, no bobber found.")
            return
        end
    elseif phase == "rowStep" then
        movingLeft = not movingLeft
    end
    enterPhase(nextPhase)
end

local function onUpdate()
    totalElapsed = totalElapsed + arg1
    phaseElapsed = phaseElapsed + arg1

    if totalElapsed >= TIMEOUT then return stopScan("timed out.") end
    if not isCursorInBox() then return stopScan("cursor left the box.") end
    if foundBobber() then return stopScan("bobber found!") end

    local current = PHASES[phase]
    if not current then return stopScan("internal error: unknown phase.") end

    current.drive()
    if phaseElapsed >= current.duration() then advancePhase() end
end

function BobberScan_Start()
    if not fishingMode then
        print("Bobber Scan: equip a fishing pole first.")
        return
    end
    if not isCursorInBox() then
        print("Bobber Scan: put your cursor in the indicator box first.")
        return
    end
    if active then
        print("Bobber Scan: already running.")
        return
    end

    -- Return to scan origin, or if cursor has left box, save new view
    if hasSavedView and not resnapshotView then SetView(VIEW_SLOT) end
    SaveView(VIEW_SLOT)
    hasSavedView = true
    resnapshotView = false
    GameTooltip:Hide()
    detectSkip = 2
    active, totalElapsed = true, 0
    rowsLeft, movingLeft = ROWS, true
    applyRates()
    enterPhase("offsetPitch")
    driver:SetScript("OnUpdate", onUpdate)
end

-- Events -----------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UNIT_INVENTORY_CHANGED")
events:RegisterEvent("ITEM_LOCK_CHANGED")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("SPELLCAST_STOP")
events:RegisterEvent("SPELLCAST_FAILED")
events:RegisterEvent("SPELLCAST_INTERRUPTED")
events:SetScript("OnEvent", function()
    if event == "PLAYER_LOGOUT" then
        restoreRates()

    elseif event == "PLAYER_ENTERING_WORLD"
        or event == "UNIT_INVENTORY_CHANGED"
        or event == "ITEM_LOCK_CHANGED" then
        setFishingMode(hasFishingPole())

    elseif event == "SPELLCAST_STOP" then
        if fishingMode and SCAN_ON_CAST and not active then
            pendingCast = CAST_SCAN_DELAY
        end

    elseif event == "SPELLCAST_FAILED"
        or event == "SPELLCAST_INTERRUPTED" then
        pendingCast = nil
    end
end)

-- Countdown from cast completion to scan start.
local castTimer = CreateFrame("Frame")
castTimer:SetScript("OnUpdate", function()
    if not pendingCast then return end
    pendingCast = pendingCast - arg1
    if pendingCast > 0 then return end
    pendingCast = nil
    if fishingMode and not active and isCursorInBox() then
        BobberScan_Start()
    end
end)

-- reset function in case CVars somehow aren't restored
SLASH_BOBBERSCANRESET1 = "/bobberreset"
SlashCmdList["BOBBERSCANRESET"] = function()
    active, phase = false, nil
    driver:SetScript("OnUpdate", nil)
    stopAllAxes()
    pendingCast = nil
    SetCVar("cameraPitchMoveSpeed", 90)
    SetCVar("cameraYawMoveSpeed", 180)
    print("Bobber Scan: reset, CVars restored to 90/180.")
end
