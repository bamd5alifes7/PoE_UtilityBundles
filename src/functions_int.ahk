
class AutomationCancelled extends Error {
}

class QuickEnterInputGuard {
    Active := false
    KeyboardHook := 0
    MouseHook := 0
    KeyboardCallback := 0
    MouseCallback := 0

    Start() {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            this.KeyboardCallback := CallbackCreate(ObjBindMethod(this, "KeyboardEvent"), "", 3)
            this.MouseCallback := CallbackCreate(ObjBindMethod(this, "MouseEvent"), "", 3)
            module := DllCall("Kernel32\GetModuleHandleW", "Ptr", 0, "Ptr")
            if !module
                throw OSError()
            this.KeyboardHook := DllCall("User32\SetWindowsHookExW", "Int", 13, "Ptr", this.KeyboardCallback, "Ptr", module, "UInt", 0, "Ptr")
            if !this.KeyboardHook
                throw OSError()
            this.MouseHook := DllCall("User32\SetWindowsHookExW", "Int", 14, "Ptr", this.MouseCallback, "Ptr", module, "UInt", 0, "Ptr")
            if !this.MouseHook
                throw OSError()
            this.Active := true
        } finally {
            Critical(previousCritical)
        }
    }

    Stop() {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            this.Active := false
            try this.RemoveHook("Keyboard")
            finally this.RemoveHook("Mouse")
        } finally {
            Critical(previousCritical)
        }
    }

    RemoveHook(kind) {
        hookName := kind "Hook", callbackName := kind "Callback"
        if this.%hookName% {
            if !DllCall("User32\UnhookWindowsHookEx", "Ptr", this.%hookName%, "Int")
                throw OSError()
            this.%hookName% := 0
        }
        if this.%callbackName% {
            CallbackFree(this.%callbackName%)
            this.%callbackName% := 0
        }
    }

    KeyboardEvent(code, message, data) {
        code := code << 32 >> 32
        if this.Active && code = 0 && (message = 0x100 || message = 0x104) {
            ; Only discard physical key-downs; F12, releases and injected input pass through.
            if NumGet(data, 0, "UInt") != 0x7B && !(NumGet(data, 8, "UInt") & 0x10)
                return 1
        }
        return DllCall("User32\CallNextHookEx", "Ptr", 0, "Int", code, "UPtr", message, "Ptr", data, "Ptr")
    }

    MouseEvent(code, message, data) {
        code := code << 32 >> 32
        if this.Active && code = 0 {
            ; Button-downs and both wheel axes; button-up and movement remain visible.
            switch message {
                case 0x201, 0x204, 0x207, 0x20B, 0x20A, 0x20E:
                    if !(NumGet(data, 12, "UInt") & 1)
                        return 1
            }
        }
        return DllCall("User32\CallNextHookEx", "Ptr", 0, "Int", code, "UPtr", message, "Ptr", data, "Ptr")
    }
}

RunAutomation(handler, hotkeyName := "") {
    global automation_stop_version, quick_enter_input_guard
    if hotkeyName != "" && IsObject(quick_enter_input_guard) && quick_enter_input_guard.Active
        return
    if GetKeyState("F12", "P")
        return
    try handler(automation_stop_version)
    catch AutomationCancelled {
    }
}

CheckAutomation(stopVersion) {
    global automation_stop_version
    if stopVersion != automation_stop_version
        throw AutomationCancelled()
}

AutomationSleep(delay, stopVersion) {
    CheckAutomation(stopVersion)
    finishAt := A_TickCount + delay
    while A_TickCount < finishAt {
        Sleep Min(20, finishAt - A_TickCount)
        CheckAutomation(stopVersion)
    }
}

AutomationKeyWait(key, stopVersion) {
    while !KeyWait(key, "T0.02")
        CheckAutomation(stopVersion)
    CheckAutomation(stopVersion)
}

HoldAutomationKey(key, owner) {
    global automation_held_keys
    key := StrLower(Trim(key))
    if key = ""
        return
    owners := automation_held_keys.Get(key, 0)
    automation_held_keys[key] := owners | owner
    if !owners
        SendInput("{" key " down}")
}

; Owners: 1 = attack right-click, 2 = cycle holds, 4 = current attack skill.
ReleaseAutomationKeys(owner := 7) {
    global automation_held_keys
    for key, owners in automation_held_keys.Clone() {
        owners &= ~owner
        if owners {
            automation_held_keys[key] := owners
        } else {
            automation_held_keys.Delete(key)
            SendInput("{" key " up}")
        }
    }
}

StopAutoattack() {
    global auto_attack_active
    auto_attack_active := false
    SetTimer(AutoattackTick, 0)
    ReleaseAutomationKeys(5)
}

StopAutoCycle() {
    global auto_cycle_active
    auto_cycle_active := false
    SetTimer(AutoCycleTick, 0)
    ReleaseAutomationKeys(2)
}

StopAllAutomation(showNotice := true) {
    global automation_stop_version, auto_flask_active, quick_flask_active, auto_detonate_active, quick_enter_input_guard
    automation_stop_version += 1
    try {
        if IsObject(quick_enter_input_guard)
            quick_enter_input_guard.Stop()
    } finally {
        auto_flask_active := false
        quick_flask_active := false
        auto_detonate_active := false
        SetTimer(RunAutoFlaskTimer, 0)
        StopAutoattack()
        StopAutoCycle()
        BlockInput("Off")
        SendInput("{LControl up}{RControl up}{LShift up}{RShift up}{LAlt up}{RAlt up}")
        if showNotice
            ShowAutomationStatus("All automation: Off")
    }
}

RunStopAllHotkey(*) {
    StopAllAutomation()
    KeyWait("F12")
}

ShowAutomationStatus(message) {
    global mainGui, auto_attack_active, auto_cycle_active, quick_flask_active, auto_detonate_active, auto_flask_active
    status := "Attack: " (auto_attack_active ? "On" : "Off")
        . " | Cycle: " (auto_cycle_active ? "On" : "Off")
        . " | Flask remap: " (quick_flask_active ? "On" : "Off")
        . "`nMine detonation: " (auto_detonate_active ? "On" : "Off")
        . " | Low-life flask: " (auto_flask_active ? "On" : "Off")
    if IsSet(mainGui)
        mainGui["AutomationStatus"].Text := status
    ToolTip(message)
    SetTimer(ClearAutomationStatus, -1200)
}

ClearAutomationStatus(*) {
    ToolTip()
}

AutoDetonate(stopVersion){
    global auto_detonate_active, mine_laying_time
    if auto_detonate_active{
        while (auto_detonate_active && GetKeyState("RButton", "P")){
            Send "{RButton}"
            AutomationSleep(mine_laying_time, stopVersion)
            if !auto_detonate_active
                return
            Send "{d}"
            rand := Random(10, 40)
            AutomationSleep(rand, stopVersion)
        }
    }
    else{
    }
}

Activate_AutoDetonate(){
    global auto_detonate_active
    auto_detonate_active := !auto_detonate_active
    ShowAutomationStatus("Auto detonate: " (auto_detonate_active ? "On" : "Off"))
    return
}

Activate_AutoFlask(){
    global auto_flask_active
    auto_flask_active := !auto_flask_active
    if auto_flask_active{
        SetTimer(RunAutoFlaskTimer, 100)
    }
    else{
        SetTimer(RunAutoFlaskTimer, 0)
    }
    ShowAutomationStatus("Low-life flask: " (auto_flask_active ? "On" : "Off"))
    return
}

RunAutoFlaskTimer(*) {
    RunAutomation(AutoFlaskTick)
}

AutoFlaskTick(stopVersion){
    global auto_flask_active, low_life_X, low_life_Y, life_color, low_life_flask_list
    static readyAt := 0

    if !auto_flask_active || !WinActive("ahk_exe PathOfExile.exe")
        return

    if A_TickCount < readyAt
        return

    color := PixelGetColor(low_life_X, low_life_Y, "RGB")
    if color != life_color {
        QuickFlask(low_life_flask_list, stopVersion)
        readyAt := A_TickCount + 250
    }
}

Set_Autoflask(){
    global low_life_X, low_life_Y, life_color
    MouseGetPos(&low_life_X, &low_life_Y)
    life_color := PixelGetColor(low_life_X, low_life_Y, "RGB")
    MsgBox("Auto Flask reset. X: " low_life_X ". Y: " low_life_Y ". color: " life_color, , "T1")
    return
}


Activate_QuickFlask(){
    global quick_flask_active
    quick_flask_active := !quick_flask_active
    ShowAutomationStatus("Flask remap: " (quick_flask_active ? "On" : "Off"))
    return
}




QuickFlask(list, stopVersion){
    for item in StrSplit(list, "-") {
        if item == ""
            continue
        Send "{" item "}"
        AutomationSleep(50, stopVersion)
    }
    return
}

BuildGridCenters(topLeftX, topLeftY, bottomRightX, bottomRightY, columns, rows){
    positions := []
    cellWidth := (bottomRightX - topLeftX) / columns
    cellHeight := (bottomRightY - topLeftY) / rows

    Loop columns * rows
    {
        index := A_Index - 1
        column := Floor(index / rows)
        row := Mod(index, rows)
        positions.Push({
            x: topLeftX + cellWidth * column + cellWidth / 2,
            y: topLeftY + cellHeight * row + cellHeight / 2
        })
    }

    return positions
}

AutoTimeFlask(flasklist, attacklist, keepattacklist, AutoInterval){
    global auto_cycle_active, auto_cycle_state
    if auto_cycle_active {
        StopAutoCycle()
    } else {
        keys := []
        for item in StrSplit(flasklist "-" attacklist, "-") {
            if Trim(item) != ""
                keys.Push(Trim(item))
        }
        auto_cycle_state := {keys: keys, index: 1, nextAt: 0, interval: Max(200, Ceil(AutoInterval / 200) * 200)}
        auto_cycle_active := true
        for item in StrSplit(keepattacklist, "-")
            HoldAutomationKey(item, 2)
        SetTimer(AutoCycleTick, 20)
    }
    ShowAutomationStatus("Auto cycle: " (auto_cycle_active ? "On" : "Off"))
}

AutoCycleTick() {
    global auto_cycle_active, auto_cycle_state
    if !auto_cycle_active
        return
    if !WinActive("ahk_exe PathOfExile.exe") {
        StopAutoCycle()
        ShowAutomationStatus("Auto cycle: Off (game inactive)")
        return
    }
    state := auto_cycle_state
    if !state.keys.Length || A_TickCount < state.nextAt
        return
    SendInput("{" state.keys[state.index] "}")
    state.index += 1
    if state.index > state.keys.Length {
        state.index := 1
        state.nextAt := A_TickCount + 40 + state.interval
    } else {
        state.nextAt := A_TickCount + 40
    }
}


QuickEnter(channel, stopVersion){
    global quick_enter_input_guard
    CheckAutomation(stopVersion)
    if IsObject(quick_enter_input_guard)
        return
    guard := QuickEnterInputGuard()
    quick_enter_input_guard := guard
    try {
        guard.Start()
        CheckAutomation(stopVersion)
        ; Start immediately; Blind keeps physically held modifiers from being restored.
        SendInput("{Blind}{LControl up}{RControl up}{LShift up}{RShift up}{LAlt up}{RAlt up}{LWin up}{RWin up}{Enter}")
        AutomationSleep(50, stopVersion)
        SendInput("{Blind}{Text}" channel)
        AutomationSleep(50, stopVersion)
        SendInput("{Blind}{Enter}")
    } finally {
        try guard.Stop()
        finally {
            if quick_enter_input_guard = guard
                quick_enter_input_guard := 0
        }
    }
}

CheckMousePos(){
    MouseGetPos(&MouseX, &MouseY)
    color := PixelGetColor(MouseX, MouseY, "RGB")
    MsgBox("x=" MouseX " y=" MouseY " Color=" color ".")
    return
}

GetCoordinateSlots() {
    return [
        {id: "1", key: "deck", label: "Stacked Deck", guiLabel: "Stacked Deck", xVar: "DeckX", yVar: "DeckY"},
        {id: "2", key: "chance", label: "Orb of Chance", guiLabel: "Orb of Chance", xVar: "ChanceX", yVar: "ChanceY"},
        {id: "3", key: "scouring", label: "Orb of Scouring", guiLabel: "Orb of Scouring", xVar: "ScouringX", yVar: "ScouringY"},
        {id: "4", key: "alchemy", label: "Orb of Alchemy", guiLabel: "Orb of Alchemy", xVar: "AlchemyX", yVar: "AlchemyY"},
        {id: "5", key: "craftTarget", label: "Craft target item", guiLabel: "Craft Target", xVar: "ItemX", yVar: "ItemY"},
        {id: "6", key: "cardTrade", label: "Card trade inventory", guiLabel: "Card Trade Inv", xVar: "cardTradeX", yVar: "cardTradeY"},
        {id: "7", key: "bagTopLeft", label: "Bag top-left", guiLabel: "Bag top-left", xVar: "BagFirstX", yVar: "BagFirstY"},
        {id: "8", key: "bagBottomRight", label: "Bag bottom-right", guiLabel: "Bag bottom-right", xVar: "BagLastX", yVar: "BagLastY"},
        {id: "9", key: "tradeTopLeft", label: "Trade window top-left", guiLabel: "Trade window top-left", xVar: "tradeFirstX", yVar: "tradeFirstY"},
        {id: "10", key: "tradeBottomRight", label: "Trade window bottom-right", guiLabel: "Trade window bottom-right", xVar: "tradeLastX", yVar: "tradeLastY"},
        {id: "11", key: "stash1To5TopLeft", label: "Stash tabs 1-5 top-left", guiLabel: "Stash tabs 1-5 top-left", xVar: "stash1To5TopLeftX", yVar: "stash1To5TopLeftY"},
        {id: "12", key: "stash1To5BottomRight", label: "Stash tabs 1-5 bottom-right", guiLabel: "Stash tabs 1-5 bottom-right", xVar: "stash1To5BottomRightX", yVar: "stash1To5BottomRightY"},
        {id: "13", key: "stash6To10TopLeft", label: "Stash tabs 6-10 top-left", guiLabel: "Stash tabs 6-10 top-left", xVar: "stash6To10TopLeftX", yVar: "stash6To10TopLeftY"},
        {id: "14", key: "stash6To10BottomRight", label: "Stash tabs 6-10 bottom-right", guiLabel: "Stash tabs 6-10 bottom-right", xVar: "stash6To10BottomRightX", yVar: "stash6To10BottomRightY"},
        {id: "15", key: "stash11To12TopLeft", label: "Stash tabs 11-12 top-left", guiLabel: "Stash tabs 11-12 top-left", xVar: "stash11To12TopLeftX", yVar: "stash11To12TopLeftY"},
        {id: "16", key: "stash11To12BottomRight", label: "Stash tabs 11-12 bottom-right", guiLabel: "Stash tabs 11-12 bottom-right", xVar: "stash11To12BottomRightX", yVar: "stash11To12BottomRightY"},
        {id: "17", key: "autoFlaskProbe", label: "Auto flask life-color probe", guiLabel: "Auto Flask", xVar: "low_life_X", yVar: "low_life_Y"}
    ]
}

FindCoordinateSlotById(option) {
    for slot in GetCoordinateSlots() {
        if slot.id = option
            return slot
    }
    return ""
}

BuildCoordinateSlotListText() {
    text := ""

    for slot in GetCoordinateSlots() {
        if text != ""
            text .= "`r`n"
        text .= slot.id " = " slot.label
    }

    return text
}

SaveCoordinateSlotValue(slotKey, mouseX, mouseY) {
    global DeckX, DeckY, ChanceX, ChanceY, cardTradeX, cardTradeY, ScouringX, ScouringY, ItemX, ItemY, AlchemyX, AlchemyY
    global BagFirstX, BagFirstY, BagLastX, BagLastY
    global tradeFirstX, tradeFirstY, tradeLastX, tradeLastY
    global stash1To5TopLeftX, stash1To5TopLeftY, stash1To5BottomRightX, stash1To5BottomRightY
    global stash6To10TopLeftX, stash6To10TopLeftY, stash6To10BottomRightX, stash6To10BottomRightY
    global stash11To12TopLeftX, stash11To12TopLeftY, stash11To12BottomRightX, stash11To12BottomRightY
    global low_life_X, low_life_Y

    switch slotKey {
        case "deck":
            DeckX := mouseX, DeckY := mouseY
        case "chance":
            ChanceX := mouseX, ChanceY := mouseY
        case "scouring":
            ScouringX := mouseX, ScouringY := mouseY
        case "alchemy":
            AlchemyX := mouseX, AlchemyY := mouseY
        case "craftTarget":
            ItemX := mouseX, ItemY := mouseY
        case "cardTrade":
            cardTradeX := mouseX, cardTradeY := mouseY
        case "bagTopLeft":
            BagFirstX := mouseX, BagFirstY := mouseY
        case "bagBottomRight":
            BagLastX := mouseX, BagLastY := mouseY
        case "tradeTopLeft":
            tradeFirstX := mouseX, tradeFirstY := mouseY
        case "tradeBottomRight":
            tradeLastX := mouseX, tradeLastY := mouseY
        case "stash1To5TopLeft":
            stash1To5TopLeftX := mouseX, stash1To5TopLeftY := mouseY
        case "stash1To5BottomRight":
            stash1To5BottomRightX := mouseX, stash1To5BottomRightY := mouseY
        case "stash6To10TopLeft":
            stash6To10TopLeftX := mouseX, stash6To10TopLeftY := mouseY
        case "stash6To10BottomRight":
            stash6To10BottomRightX := mouseX, stash6To10BottomRightY := mouseY
        case "stash11To12TopLeft":
            stash11To12TopLeftX := mouseX, stash11To12TopLeftY := mouseY
        case "stash11To12BottomRight":
            stash11To12BottomRightX := mouseX, stash11To12BottomRightY := mouseY
        case "autoFlaskProbe":
            low_life_X := mouseX, low_life_Y := mouseY
        default:
            return false
    }

    return true
}

SaveCoordinatesTool(){
    global mainGui

    if !WinActive("ahk_exe PathOfExile.exe") {
        MsgBox("Please switch to Path of Exile first, then place your cursor on the spot you want to save.")
        return
    }

    MouseGetPos(&mouseX, &mouseY)
    option := PromptCoordinateSaveOption(mouseX, mouseY)
    if option = ""
        return

    slot := FindCoordinateSlotById(option)
    if !IsObject(slot) {
        MsgBox("Unknown option. Please enter a number from 1 to " GetCoordinateSlots().Length ".")
        return
    }

    if !SaveCoordinateSlotValue(slot.key, mouseX, mouseY) {
        MsgBox("Unable to save that coordinate slot.")
        return
    }

    mainGui[slot.xVar].Value := mouseX
    mainGui[slot.yVar].Value := mouseY
    SaveSettings()
    MsgBox("Saved " slot.label " at x=" mouseX " y=" mouseY, , "T1")
}

PromptCoordinateSaveOption(mouseX, mouseY) {
    choice := ""
    dialog := Gui("+AlwaysOnTop", "Save Cursor Position")
    dialog.SetFont("s9", "Segoe UI")
    dialog.Add("Text", "x16 y16 w700 h20", "Current cursor position: [" mouseX ", " mouseY "]")
    dialog.Add("Edit", "x16 y44 w700 h290 ReadOnly -Wrap", BuildCoordinateSlotListText())
    dialog.Add("Text", "x16 y350 w420 h20", "Enter the number for the position you want to save:")
    optionEdit := dialog.Add("Edit", "x16 y376 w96 h26 vselectedOption", "1")
    saveButton := dialog.Add("Button", "x500 y372 w100 h30 Default", "Save")
    cancelButton := dialog.Add("Button", "x616 y372 w100 h30", "Cancel")

    saveButton.OnEvent("Click", (*) => (
        submitted := dialog.Submit(false),
        choice := Trim(submitted.selectedOption),
        dialog.Destroy()
    ))
    cancelButton.OnEvent("Click", (*) => dialog.Destroy())
    dialog.OnEvent("Close", (*) => dialog.Destroy())
    dialog.OnEvent("Escape", (*) => dialog.Destroy())

    dialog.Show("w736 h424 Center")
    dialogHwnd := dialog.Hwnd
    optionEdit.Focus()
    WinWaitClose("ahk_id " dialogHwnd)
    return choice
}

GetCoordinateOptionLabel(option) {
    slot := FindCoordinateSlotById(option)
    return IsObject(slot) ? slot.label : "option " option
}

LootBigRegion(){
    global lootColor
    local Px, Py
    found := PixelSearch(&Px, &Py, 100, 100, A_ScreenWidth - 10, A_ScreenHeight - 150, lootColor, 5)
    if !found {
        return False
    }
    Click Px, Py
    return True
}

LootSmallRegion(){
    global lootColor
    local Px, Py
    found := PixelSearch(&Px, &Py, 650, 300, 950, 500, lootColor, 5)
    if !found {
        return False
    }
    Click Px, Py
    return True
}

LootAll(stopVersion){
    global loot_dalay
    smallDelay := 100
    largeDelay := IsNumber(loot_dalay) ? Round(loot_dalay) : 400

    while (GetKeyState("LControl", "P") && GetKeyState("a", "P")){
        if !LootSmallRegion(){
            break
        }
        AutomationSleep(smallDelay, stopVersion)
    }

    while (GetKeyState("LControl", "P") && GetKeyState("a", "P")){
        LootBigRegion()
        AutomationSleep(largeDelay, stopVersion)
        while (GetKeyState("LControl", "P") && GetKeyState("a", "P")){
            if !LootSmallRegion(){
                break
            }
            AutomationSleep(smallDelay, stopVersion)
        }
    }
}

Quickmoving(stopVersion){
    Send("{Ctrl down}")
    Loop
        {
		
        if not GetKeyState("F11", "P")
			{
			Send("{Ctrl up}")
            break
			}
			
		Click("left")
        AutomationSleep(40, stopVersion)
        }
	
    return
}

QuickJewellerandFusing(stopVersion){
	
	AutomationKeyWait("F2", stopVersion)
	
	Send("^{LShift Down}")

    Loop
        { 
        CheckAutomation(stopVersion)
        if GetKeyState("F12") 
            break
      
		;之前寫死在倉庫頁，何必咧
        ;Click left 441, 608
		
		Click("left")
		
		;台服 20ms即可
        ;Random, rand, 10, 20
		;Sleep, rand
		
		;國際服 
		rand := Random(190, 200)
		AutomationSleep(rand, stopVersion)
		
        }
    Send "^{LShift Up}"
    return
}

QuickChanceToUnique(stopVersion){
    global BagFirstX, BagFirstY, BagLastX, BagLastY
    global ChanceX, ChanceY, ScouringX, ScouringY

    beltSlots := [1, 2, 3, 4, 5, 11, 12, 13, 14, 15]
    bagPositions := BuildGridCenters(BagFirstX, BagFirstY, BagLastX, BagLastY, 12, 5)

    BlockInput("On")
    MouseGetPos(&startX, &startY)

    for slot in beltSlots {
        CheckAutomation(stopVersion)
        if GetKeyState("F12", "P")
            break

        while true {
            CheckAutomation(stopVersion)
            if GetKeyState("F12", "P")
                break

            sleepTime := Random(80, 100)
            MouseMove(bagPositions[slot].x, bagPositions[slot].y, 1)
            AutomationSleep(sleepTime, stopVersion)
            A_Clipboard := ""
            Send("^c")
            AutomationSleep(30, stopVersion)
            Send("^c")
            if !ClipWait(0.3) {
                AutomationSleep(sleepTime, stopVersion)
                continue
            }
            CheckAutomation(stopVersion)

            itemRarity := GetItemRarity(A_Clipboard)
            if itemRarity = 3
                break

            MouseMove(ScouringX, ScouringY, 1)
            AutomationSleep(sleepTime, stopVersion)
            Click("right")
            MouseMove(bagPositions[slot].x, bagPositions[slot].y, 1)
            AutomationSleep(sleepTime, stopVersion)
            Click("left")
            MouseMove(ChanceX, ChanceY, 1)
            AutomationSleep(sleepTime, stopVersion)
            Click("right")
            MouseMove(bagPositions[slot].x, bagPositions[slot].y, 1)
            AutomationSleep(sleepTime, stopVersion)
            Click("left")
        }
    }

    MouseMove(startX, startY, 1)
    BlockInput("Off")
}

QuickTradeCards(stopVersion){
    global BagFirstX, BagFirstY, BagLastX, BagLastY, cardTradeX, cardTradeY

    bagPositions := BuildGridCenters(BagFirstX, BagFirstY, BagLastX, BagLastY, 12, 5)

    BlockInput("On")
    Send("{Ctrl down}")
    MouseGetPos(&startX, &startY)

    for position in bagPositions {
        CheckAutomation(stopVersion)
        if GetKeyState("F12", "P")
            break

        sleepTime := Random(200, 220)
        MouseMove(position.x, position.y, 1)
        Click()
        AutomationSleep(sleepTime, stopVersion)
        MouseMove(cardTradeX, cardTradeY, 1)
        Click()
        AutomationSleep(sleepTime, stopVersion)
    }

    MouseMove(startX, startY, 1)
    Send("{Ctrl up}")
    BlockInput("Off")
}

QuickOpenDeck(stopVersion){
    global DeckX, DeckY, BagFirstX, BagFirstY, BagLastX, BagLastY

    bagSlot := BuildGridCenters(BagFirstX, BagFirstY, BagLastX, BagLastY, 12, 5)[1]

    BlockInput("On")

    Loop 5000
    {
        CheckAutomation(stopVersion)
        if GetKeyState("F12", "P") {
            Send("{Ctrl up}")
            BlockInput("Off")
            return
        }

        sleepTime := Random(260, 300)
        Send("{Ctrl up}")
        MouseMove(DeckX, DeckY, 1)
        Click("right")
        AutomationSleep(sleepTime, stopVersion)

        MouseMove(bagSlot.x, bagSlot.y, 1)
        Click()
        AutomationSleep(sleepTime, stopVersion)

        Send("{Ctrl down}")
        MouseMove(bagSlot.x, bagSlot.y, 1)
        Click()
        AutomationSleep(sleepTime, stopVersion)
    }

    Send("{Ctrl up}")
    BlockInput("Off")
}

GetItemRarity(text){
    if InStr(text, "稀有度: 普通") || InStr(text, "Rarity: Normal")
        return 0
    if InStr(text, "稀有度: 魔法") || InStr(text, "Rarity: Magic")
        return 1
    if InStr(text, "稀有度: 稀有") || InStr(text, "Rarity: Rare")
        return 2
    if InStr(text, "稀有度: 傳奇") || InStr(text, "Rarity: Unique")
        return 3
    return -1
}

QuickScouringAndAlchemy(ScouringX,ScouringY,ItemX,ItemY,AlchemyX,AlchemyY, stopVersion){
    MouseMove(ItemX, ItemY, 2)
    AutomationSleep(50, stopVersion)
	
    BlockInput("On")
	;3.17重鑄石的座標更改
    MouseMove(ScouringX, ScouringY, 1)
    AutomationSleep(50, stopVersion)
    Click("right")
    AutomationSleep(50, stopVersion)
    MouseMove(ItemX, ItemY, 1)
    AutomationSleep(50, stopVersion)
    Click("left")
    AutomationSleep(50, stopVersion)
	;3.17點金石的座標更改
    MouseMove(AlchemyX, AlchemyY, 1)
    AutomationSleep(50, stopVersion)
    Click("right")
    AutomationSleep(50, stopVersion)
    MouseMove(ItemX, ItemY, 1)
    AutomationSleep(50, stopVersion)
    Click("left")

    BlockInput("Off")
    return
}



QuickBagmoving(BagFirstX,BagFirstY,BagLastX,BagLastY, stopVersion){
    bagPositions := BuildGridCenters(BagFirstX, BagFirstY, BagLastX, BagLastY, 12, 5)

    BlockInput("On")
    Send("{Ctrl down}")
	MouseGetPos(&tempX, &tempY)
	
    for position in bagPositions
		{	
		
		CheckAutomation(stopVersion)
		if GetKeyState("F12", "P") 
		break 
		
		MouseMove(position.x, position.y, 1)
		; 國際服間隔個時間增加
		rand := Random(20, 40)
		
		AutomationSleep(rand, stopVersion)
		MouseClick()
		AutomationSleep(rand, stopVersion)
		}
	
	MouseMove(tempX, tempY, 1)
    Send("{Ctrl up}")
    BlockInput("Off")
    return

}

Quicktradescanning(tradeFirstX,tradeFirstY,tradeLastX,tradeLastY, stopVersion){
tradePositions := BuildGridCenters(tradeFirstX, tradeFirstY, tradeLastX, tradeLastY, 12, 5)

	MouseGetPos(&tempMouseX, &tempMouseY)

    for position in tradePositions
    {	
	
	;會使判斷在第七物件之後重新一遍，所以取消按住判定，改為按鍵取消
    CheckAutomation(stopVersion)
    if GetKeyState("F12") 
		break 
	
    MouseMove(position.x, position.y, 1)
    rand := Random(30, 40)
    AutomationSleep(rand, stopVersion)

    }
	
	MouseMove(tempMouseX, tempMouseY, 1)
    Send("{Shift up}")
    return

}

MoveStashColumns1To5(stash1To5TopLeftX,stash1To5TopLeftY,stash1To5BottomRightX,stash1To5BottomRightY, stopVersion)
{
    global stashMoveDelayMin, stashMoveDelayMax
    tabPositions := BuildGridCenters(stash1To5TopLeftX, stash1To5TopLeftY, stash1To5BottomRightX, stash1To5BottomRightY, 5, 12)
    minDelay := Min(stashMoveDelayMin, stashMoveDelayMax)
    maxDelay := Max(stashMoveDelayMin, stashMoveDelayMax)
	
BlockInput("On")
    Send("{Ctrl down}")
	MouseGetPos(&tempX, &tempY)
	
    for position in tabPositions
    {    
    
	;台服設置MouseMove,1  Random, 10, 20 (待測)
	;國際服設置MouseMove,1  Random, 600, 620 (實測)
	
    CheckAutomation(stopVersion)
    if GetKeyState("F12", "P") 
		break 

	rand := Random(minDelay, maxDelay)
	AutomationSleep(rand, stopVersion)
    MouseMove(position.x, position.y, 1)
	rand := Random(minDelay, maxDelay)
	AutomationSleep(rand, stopVersion)
    MouseClick()
	
	
    }
	
	MouseMove(tempX, tempY, 1)
    Send("{Ctrl up}")
	Send("{Shift up}")
    BlockInput("Off")
    return
	
}

MoveStashColumns6To10(stash6To10TopLeftX,stash6To10TopLeftY,stash6To10BottomRightX,stash6To10BottomRightY, stopVersion)
{
	global stashMoveDelayMin, stashMoveDelayMax
Tab2ndPositions := BuildGridCenters(stash6To10TopLeftX, stash6To10TopLeftY, stash6To10BottomRightX, stash6To10BottomRightY, 5, 12)
    minDelay := Min(stashMoveDelayMin, stashMoveDelayMax)
    maxDelay := Max(stashMoveDelayMin, stashMoveDelayMax)
	
BlockInput("On")
    Send("{Ctrl down}")
	MouseGetPos(&tempX, &tempY)
	
    for position in Tab2ndPositions
    {    
    
	;台服設置MouseMove,1  Random, 10, 20 (待測)
	;國際服設置MouseMove,1  Random, 600, 620 (實測)
	
    CheckAutomation(stopVersion)
    if GetKeyState("F12", "P") 
		break 

	rand := Random(minDelay, maxDelay)
	AutomationSleep(rand, stopVersion)
    MouseMove(position.x, position.y, 1)
	rand := Random(minDelay, maxDelay)
	AutomationSleep(rand, stopVersion)
    MouseClick()
	
	
    }
	
	MouseMove(tempX, tempY, 1)
    Send("{Ctrl up}")
	Send("{Shift up}")
	Send("{Alt up}")
    BlockInput("Off")
    return
	
}

MoveStashColumns11To12(stash11To12TopLeftX,stash11To12TopLeftY,stash11To12BottomRightX,stash11To12BottomRightY, stopVersion)
{
    global stashMoveDelayMin, stashMoveDelayMax
    Tab3rdPositions := BuildGridCenters(stash11To12TopLeftX, stash11To12TopLeftY, stash11To12BottomRightX, stash11To12BottomRightY, 2, 12)
    minDelay := Min(stashMoveDelayMin, stashMoveDelayMax)
    maxDelay := Max(stashMoveDelayMin, stashMoveDelayMax)

    BlockInput("On")
    Send("{Ctrl down}")
    MouseGetPos(&tempX, &tempY)

    for position in Tab3rdPositions
    {
        CheckAutomation(stopVersion)
        if GetKeyState("F12", "P")
            break

        rand := Random(minDelay, maxDelay)
        AutomationSleep(rand, stopVersion)
        MouseMove(position.x, position.y, 1)
        rand := Random(minDelay, maxDelay)
        AutomationSleep(rand, stopVersion)
        MouseClick()
    }

    MouseMove(tempX, tempY, 1)
    Send("{Ctrl up}")
    Send("{Shift up}")
    Send("{Alt up}")
    BlockInput("Off")
    return
}

;這功能原本是寫給公倉用的，慢速版的移動倉庫物品。但實際上用不著，已廢棄
QuickGuadmoving(){
	
GuadFirstX := 15
GuadFirstY := 170
GuadLastX := 650
GuadLastY := 380
GuadPosX := []
GuadPosY := []

	Loop 60
	{
        i := A_Index

	TempX := GuadFirstX + ((GuadLastX - GuadFirstX) / 12) * Floor((i - 1) / 5) + (GuadLastX - GuadFirstX) / 12 / 2
	GuadPosX.Push(TempX)
	TempY := GuadFirstY + (GuadLastY - GuadFirstY) / 4 * Mod(i - 1, 5) + (GuadLastY - GuadFirstY) / 4 / 2
	GuadPosY.Push(TempY)
	}
	
    BlockInput("On")
    Send("{Ctrl down}")
	MouseGetPos(&tempMouseX, &tempMouseY)
	
    for k, v in GuadPosX
    {	
	
    if GetKeyState("F12", "P") 
    break 

    MouseMove(GuadPosX[k],GuadPosY[k],1)
	rand := Random(10, 20)
    Sleep rand
    MouseClick()
    rand := Random(10, 20)
    Sleep rand
    }
	
	MouseMove(tempMouseX,tempMouseY,1)
    Send("{Ctrl up}")
    BlockInput("Off")
    return
	
}

Quick2ndGuadmoving()
{
	
GuadFirstX := 15
GuadFirstY := 390
GuadLastX := 540
GuadLastY := 600
GuadPosX := []
GuadPosY := []

	Loop 60
	{
        i := A_Index

	TempX := GuadFirstX + ((GuadLastX - GuadFirstX) / 12) * Floor((i - 1) / 5) + (GuadLastX - GuadFirstX) / 12 / 2
	GuadPosX.Push(TempX)
	TempY := GuadFirstY + (GuadLastY - GuadFirstY) / 4 * Mod(i - 1, 5) + (GuadLastY - GuadFirstY) / 4 / 2
	GuadPosY.Push(TempY)
	}
	
    BlockInput("On")
    Send("{Ctrl down}")
	MouseGetPos(&tempMouseX, &tempMouseY)
	
    for k, v in GuadPosX
    {	
	
    if GetKeyState("F12", "P") 
    break 

    MouseMove(GuadPosX[k],GuadPosY[k],1)
	rand := Random(10, 20)
    Sleep rand
    MouseClick()
    rand := Random(10, 20)
    Sleep rand
    }
	
	MouseMove(tempMouseX,tempMouseY,1)
    Send("{Ctrl up}")
    BlockInput("Off")
    return
	
	
}


checkChannel(stopVersion)
{
    global check
    check := 1

    ;以下動作為，點選交易頻道按鈕，複製並檢查對話欄的內容是否包含trade字眼
rand := Random(100, 200)

Send("{LShift Up}")
Send("{Enter}")
    AutomationSleep(rand, stopVersion)

;世界頻按鈕，因台服已不可在世界頻提供服務，移除
;MouseMove, 203, 533, 1

;交易頻按鈕	
MouseMove(620, 500, 1)

    AutomationSleep(rand, stopVersion)
MouseClick("right")
    AutomationSleep(rand, stopVersion)
Send("^a")	
    AutomationSleep(rand, stopVersion)
Send("^c")
    AutomationSleep(rand, stopVersion)
Send("{Enter}")
    AutomationSleep(rand, stopVersion)
	
;MsgBox ,clipboard `= %clipboard%
FoundPos := RegExMatch(A_Clipboard, "trade")
;MsgBox ,FoundPos `= " FoundPos
if FoundPos == 0
{
	check := 0
	MsgBox("失敗了!請在關閉對話欄及倉庫頁的情況下使用快捷鍵")
	return 0
}

}

Announcement(stopVersion)
{
    global AnnounceChannel, Announce, check

    ;BlockInput On

    ;為了避免按鍵沾黏，等按鍵釋放後才發動效果
    AutomationKeyWait("Shift", stopVersion)


    ;呼叫checkChannel確認是否對話狀態處在交易頻道下
    checkChannel(stopVersion)
    if check == 0
        return
	
	;針對指定的頻道們，依次切換頻道並輸入內容
	
    for Pushindex, element in AnnounceChannel 
	{
		
		for index, element in AnnounceChannel[Pushindex] 
		{
			;檢查是否有按住F12，有則終止動作
			CheckAutomation(stopVersion)
			if GetKeyState("F12", "P")
			{
			;BlockInput Off		
			break 
			} 
		
			;MsgBox % "Element number " . index . " is " . element
			
			;準備切頻道，製作切頻道用的字串
			Channel := "/trade " element
			;MsgBox ,type = %Channel%
			
			;切頻道，並確認處在交易頻中。
		
			loop{
			
				;檢查是否有按住F12，有則終止動作
				CheckAutomation(stopVersion)
				if GetKeyState("F12", "P"){
				;BlockInput Off		
				break 
				}
			
				;設置動作間的休息時間
				rand := Random(100, 200)
				
				Send("{Enter}")
				AutomationSleep(rand, stopVersion)
				;貼上切頻道用的字串
				Send(Channel)
				AutomationSleep(rand, stopVersion)
				Send("{Enter}")
				AutomationSleep(rand, stopVersion)
				
				checkChannel(stopVersion)
				if check == 0
					return
				if Channel == A_Clipboard
					break
				}
				
			;輸入廣播內容
			Send "{Enter}"
			AutomationSleep(rand, stopVersion)
			Send(Announce)
			AutomationSleep(rand, stopVersion)
			Send("{Enter}")
			AutomationSleep(rand, stopVersion)

		
		}
		
	}
	
BlockInput("Off")
}


Autoattack(AutoTimeattacklist)
{
    global auto_attack_active, auto_attack_state
    if auto_attack_active {
        StopAutoattack()
    } else {
        keys := []
        for item in StrSplit(AutoTimeattacklist, "-") {
            if Trim(item) != ""
                keys.Push(Trim(item))
        }
        auto_attack_state := {keys: keys, index: 1, keyDown: false, nextAt: 0}
        auto_attack_active := true
        HoldAutomationKey("RButton", 1)
        SetTimer(AutoattackTick, 20)
    }
    ShowAutomationStatus("Auto attack: " (auto_attack_active ? "On" : "Off"))
}

AutoattackTick() {
    global auto_attack_active, auto_attack_state
    if !auto_attack_active
        return
    if !WinActive("ahk_exe PathOfExile.exe") {
        StopAutoattack()
        ShowAutomationStatus("Auto attack: Off (game inactive)")
        return
    }
    state := auto_attack_state
    if !state.keys.Length || A_TickCount < state.nextAt
        return
    if state.keyDown {
        ReleaseAutomationKeys(4)
        state.keyDown := false
        state.index := Mod(state.index, state.keys.Length) + 1
        state.nextAt := A_TickCount + 1000
    } else {
        HoldAutomationKey(state.keys[state.index], 4)
        state.keyDown := true
        state.nextAt := A_TickCount + 300
    }
}

RunAsAdmin()
{
    params := ""
    for index, param in A_Args
        params .= A_Space . param

    ShellExecute := "shell32\ShellExecute"
    if !A_IsAdmin
    {
        if A_IsCompiled {
            DllCall(ShellExecute, "ptr", 0, "str", "RunAs", "str", A_ScriptFullPath, "str", params, "str", A_WorkingDir, "int", 1)
        } else {
            quote := Chr(34)
            scriptArgs := quote . A_ScriptFullPath . quote . A_Space . params
            DllCall(ShellExecute, "ptr", 0, "str", "RunAs", "str", A_AhkPath, "str", scriptArgs, "str", A_WorkingDir, "int", 1)
        }
        ExitApp()
    }
}
