#Requires AutoHotkey v2.0
#NoTrayIcon

; Replace desktop I/O with recorders; tests never send input or register real hotkeys.
events := []
timers := Map()
registeredHotkeys := Map()
keyStates := Map()
gameActive := true
stopOnSleep := false
inputBlocked := false
inputBlockEvents := []
logicalModifiers := Map()
logicalModifiers.CaseSense := false
modifierNames := ["LControl", "RControl", "LShift", "RShift", "LAlt", "RAlt", "LWin", "RWin"]
keyWaitCalls := 0
releaseModifiersOnSleep := false
failOnSend := 0
sleepCalls := 0
firstEnterSleepCalls := -1
quick_enter_input_guard := 0
nativeHooks := Map()
nativeCallbacks := Map()
nextNativeHandle := 1000
failHookType := 0
failUnhookType := 0
failOnCallback := 0
guardedSends := []
nextHookCalls := []
checks := 0
automation_stop_version := 0
automation_held_keys := Map()
auto_attack_active := false
auto_cycle_active := false
quick_flask_active := false
auto_detonate_active := false
auto_flask_active := false
auto_attack_state := {}
auto_cycle_state := {}

try {
    Autoattack("w-q")
    AutoattackTick()
    Assert(auto_attack_active && automation_held_keys.Has("w"), "Attack starts and holds its skill")
    auto_attack_state.nextAt := 0
    AutoattackTick()
    Assert(!automation_held_keys.Has("w") && automation_held_keys.Has("rbutton"), "Skill releases between casts")
    Autoattack("w-q")
    Assert(!auto_attack_active && automation_held_keys.Count = 0, "Same attack action toggles off")

    Autoattack("")
    AutoTimeFlask("1-2", "w", "RButton", 3500)
    AutoCycleTick()
    Assert(events[-1] = "{1}", "Cycle starts with its flask sequence")
    Autoattack("")
    Assert(automation_held_keys.Has("rbutton"), "Cycle keeps a key shared with attack")
    AutoTimeFlask("", "", "", 3500)
    Assert(automation_held_keys.Count = 0, "Last owner releases a shared key")

    Autoattack("--")
    AutoattackTick()
    Assert(auto_attack_active, "Empty attack list remains responsive")
    AutoTimeFlask("--", "--", "", 3500)
    AutoCycleTick()
    Assert(auto_cycle_active, "Empty cycle remains responsive")
    Activate_QuickFlask()
    Activate_AutoDetonate()
    Activate_AutoFlask()
    versionBefore := automation_stop_version
    RunStopAllHotkey()
    Assert(!auto_attack_active && !auto_cycle_active && !quick_flask_active && !auto_detonate_active && !auto_flask_active, "F12 turns all five modes off")
    Assert(automation_stop_version > versionBefore && automation_held_keys.Count = 0 && !inputBlocked, "F12 invalidates work and releases input")
    Assert(!timers.Has(AutoattackTick) && !timers.Has(AutoCycleTick) && !timers.Has(RunAutoFlaskTimer), "F12 removes automation timers")

    Autoattack("w")
    AutoTimeFlask("1", "w", "RButton", 1000)
    gameActive := false
    AutoattackTick()
    AutoCycleTick()
    Assert(!auto_attack_active && !auto_cycle_active && automation_held_keys.Count = 0, "Losing focus stops continuous actions")
    gameActive := true

    ; Stop while an action is sleeping, then release F12 before it resumes.
    stopOnSleep := true
    RunAutomation((version) => QuickFlask("1-2-3", version))
    Assert(events[-2] = "{1}", "A short F12 press cancels the rest of a sequence")
    stopOnSleep := false
    keyStates["F12"] := true
    RunAutomation((version) => Autoattack("w"))
    Assert(!auto_attack_active, "Holding F12 prevents new automation")
    keyStates.Clear()

    for held in [["LControl"], ["RControl"], modifierNames] {
        events := []
        inputBlockEvents := []
        logicalModifiers.Clear()
        keyStates.Clear()
        keyWaitCalls := 0
        sleepCalls := 0
        firstEnterSleepCalls := -1
        guardedSends := []
        for key in held {
            keyStates[key] := true
            logicalModifiers[key] := true
        }
        QuickEnter("/exit", automation_stop_version)
        Assert(keyWaitCalls = 0 && firstEnterSleepCalls = 0, "Emergency exit sends immediately while shortcut keys are held")
        Assert(inputBlockEvents.Length = 0, "Quick Enter never blocks physical key releases")
        Assert(guardedSends.Length = 3 && guardedSends[1] && guardedSends[2] && guardedSends[3], "Manual-input protection covers the entire Quick Enter sequence")
        Assert(nativeHooks.Count = 0 && nativeCallbacks.Count = 0 && !IsObject(quick_enter_input_guard), "Quick Enter releases its hooks and callbacks after success")
        for key in held
            Assert(!logicalModifiers.Get(key, false), "Quick Enter does not restore a held modifier: " key)
    }
    releaseModifiersOnSleep := true
    logicalModifiers["LControl"] := true
    keyStates["LControl"] := true
    QuickEnter("/exit", automation_stop_version)
    Assert(!logicalModifiers["LControl"] && !keyStates["LControl"], "Releasing Ctrl during Quick Enter reaches the logical key state")
    releaseModifiersOnSleep := false

    events := []
    QuickEnter("/global ^!+# {Enter}", automation_stop_version)
    Assert(events.Length = 3 && events[2] = "{Blind}{Text}/global ^!+# {Enter}", "Chat text is literal and does not restore modifiers")

    keyStates := Map("LControl", true, "RControl", true)
    logicalModifiers["LControl"] := true
    logicalModifiers["RControl"] := true
    failOnSend := 2
    caughtSendError := false
    try QuickEnter("/exit", automation_stop_version)
    catch Error as err
        caughtSendError := err.Message = "Simulated input failure"
    Assert(caughtSendError && !inputBlocked && !logicalModifiers["LControl"] && !logicalModifiers["RControl"], "Input errors leave no blocked input or synthetic Ctrl hold")
    Assert(nativeHooks.Count = 0 && nativeCallbacks.Count = 0 && !IsObject(quick_enter_input_guard), "Send failure removes all Quick Enter input protection")
    failOnSend := 0
    keyStates.Clear()

    events := []
    stopOnSleep := true
    RunAutomation((v) => QuickEnter("/exit", v))
    Assert(events.Length = 2 && !inputBlocked, "F12 cancels Quick Enter before text or a final Enter is sent")
    Assert(!guardedSends[-1] && nativeHooks.Count = 0 && nativeCallbacks.Count = 0, "F12 removes input protection before releasing keys")
    Assert(!IsObject(quick_enter_input_guard), "Cancelled Quick Enter clears its active guard")

    for failingHook in [13, 14] {
        failHookType := failingHook
        events := []
        caughtHookError := false
        try QuickEnter("/exit", automation_stop_version)
        catch OSError
            caughtHookError := true
        Assert(caughtHookError && events.Length = 0, "Hook setup failure is reported before sending a command")
        Assert(nativeHooks.Count = 0 && nativeCallbacks.Count = 0 && !IsObject(quick_enter_input_guard), "Partial hook setup is fully removed")
        Assert(!A_IsCritical, "Failed setup restores thread interruptibility")
    }
    failHookType := 0
    failOnCallback := 2
    caughtCallbackError := false
    try QuickEnter("/exit", automation_stop_version)
    catch Error as err
        caughtCallbackError := err.Message = "Simulated callback failure"
    Assert(caughtCallbackError && nativeHooks.Count = 0 && nativeCallbacks.Count = 0, "Partial callback allocation is cleaned up")
    failOnCallback := 0

    guard := QuickEnterInputGuard()
    quick_enter_input_guard := guard
    guard.Start()
    eventCountBefore := events.Length
    keyboardData := Buffer(16 + A_PtrSize, 0)
    mouseData := Buffer(A_PtrSize = 8 ? 32 : 24, 0)
    for vk in [0x41, 0xC0, 0xA2, 0xA3, 0xA0, 0xA4, 0x5B] {
        NumPut("UInt", vk, keyboardData, 0)
        for message in [0x100, 0x104]
            Assert(guard.KeyboardEvent(0, message, keyboardData.Ptr) = 1, "Physical key-down and auto-repeat are discarded")
        for message in [0x101, 0x105]
            Assert(guard.KeyboardEvent(0, message, keyboardData.Ptr) = -77, "Key releases reach the next hook")
    }
    NumPut("UInt", 0x7B, keyboardData, 0)
    Assert(guard.KeyboardEvent(0, 0x100, keyboardData.Ptr) = -77, "Physical F12 passes through protection")
    NumPut("UInt", 0x41, keyboardData, 0)
    for flags in [0x10, 0x12] {
        NumPut("UInt", flags, keyboardData, 8)
        Assert(guard.KeyboardEvent(0, 0x100, keyboardData.Ptr) = -77, "Injected keyboard input passes through")
    }
    Assert(guard.KeyboardEvent(0xFFFFFFFF, 0, 0) = -77 && nextHookCalls[-1].code = -1, "Signed negative keyboard hook codes pass through without reading data")
    Assert(guard.KeyboardEvent(1, 0x100, 0) = -77, "Non-action keyboard hook codes pass through")

    for message in [0x201, 0x204, 0x207, 0x20B, 0x20A, 0x20E]
        Assert(guard.MouseEvent(0, message, mouseData.Ptr) = 1, "Physical mouse clicks and both wheel axes are discarded")
    for message in [0x202, 0x205, 0x208, 0x20C, 0x200]
        Assert(guard.MouseEvent(0, message, mouseData.Ptr) = -77, "Mouse button releases and movement pass through")
    for flags in [1, 3] {
        NumPut("UInt", flags, mouseData, 12)
        Assert(guard.MouseEvent(0, 0x201, mouseData.Ptr) = -77, "Injected mouse input passes through")
    }
    Assert(guard.MouseEvent(0xFFFFFFFF, 0, 0) = -77 && nextHookCalls[-1].code = -1, "Signed negative mouse hook codes pass through without reading data")
    Assert(guard.MouseEvent(1, 0x201, 0) = -77, "Non-action mouse hook codes pass through")

    manualActions := []
    RunAutomation((v) => manualActions.Push("manual"), "^F1 up")
    Assert(manualActions.Length = 0, "A passed-through key-up cannot start another manual action during Quick Enter")
    RunAutomation((v) => manualActions.Push("timer"))
    Assert(manualActions.Length = 1, "Input protection does not pause existing timer work")
    callsBefore := events.Length
    QuickEnter("/exit", automation_stop_version)
    Assert(events.Length = callsBefore && guard.Active, "A second Quick Enter cannot interleave with the first")

    guard.Stop()
    guard.Stop()
    Assert(!guard.Active && nativeHooks.Count = 0 && nativeCallbacks.Count = 0, "Guard cleanup is idempotent")
    Assert(guard.KeyboardEvent(0, 0x100, 0) = -77 && guard.MouseEvent(0, 0x201, 0) = -77, "Inactive guards never consume events")
    Assert(events.Length = eventCountBefore, "Discarded manual input is never replayed")
    quick_enter_input_guard := 0

    for failingHook in [13, 14] {
        guard := QuickEnterInputGuard()
        guard.Start()
        failUnhookType := failingHook
        caughtUnhookError := false
        try guard.Stop()
        catch OSError
            caughtUnhookError := true
        Assert(caughtUnhookError && !guard.Active && nativeHooks.Count = 1 && nativeCallbacks.Count = 1, "Failed unhook disables filtering and still cleans the other hook")
        Assert(guard.KeyboardEvent(0, 0x100, 0) = -77 && guard.MouseEvent(0, 0x201, 0) = -77, "Cleanup failures cannot leave manual input blocked")
        Assert(!A_IsCritical, "Failed cleanup restores thread interruptibility")
        failUnhookType := 0
        guard.Stop()
        Assert(nativeHooks.Count = 0 && nativeCallbacks.Count = 0, "A retained callback is freed only after its hook is removed")
    }

    guard := QuickEnterInputGuard()
    quick_enter_input_guard := guard
    guard.Start()
    failUnhookType := 13
    auto_attack_active := true, auto_cycle_active := true, quick_flask_active := true
    auto_detonate_active := true, auto_flask_active := true
    caughtStopError := false
    try StopAllAutomation(false)
    catch OSError
        caughtStopError := true
    Assert(caughtStopError && !guard.Active && !auto_attack_active && !auto_cycle_active && !quick_flask_active && !auto_detonate_active && !auto_flask_active, "F12 still stops all modes if hook removal reports an error")
    failUnhookType := 0
    guard.Stop()
    quick_enter_input_guard := 0

    ; Each long-running action must reach a cancellable wait and leave input unblocked.
    BagFirstX := 0, BagFirstY := 0, BagLastX := 120, BagLastY := 50
    DeckX := 0, DeckY := 0, ChanceX := 0, ChanceY := 0, ScouringX := 0, ScouringY := 0
    cardTradeX := 0, cardTradeY := 0, lootColor := 0, loot_dalay := 400
    stashMoveDelayMin := 10, stashMoveDelayMax := 20, mine_laying_time := 300
    actions := [
        (v) => QuickEnter("/hideout", v),
        (v) => QuickBagmoving(0, 0, 120, 50, v),
        (v) => Quicktradescanning(0, 0, 120, 50, v),
        (v) => QuickScouringAndAlchemy(0, 0, 0, 0, 0, 0, v),
        (v) => MoveStashColumns1To5(0, 0, 50, 120, v),
        (v) => MoveStashColumns6To10(0, 0, 50, 120, v),
        (v) => MoveStashColumns11To12(0, 0, 20, 120, v),
        (v) => QuickJewellerandFusing(v),
        (v) => QuickChanceToUnique(v),
        (v) => QuickTradeCards(v),
        (v) => QuickOpenDeck(v),
        (v) => Quickmoving(v),
        (v) => LootAll(v),
        (v) => Announcement(v),
        (v) => AutoDetonate(v)
    ]
    keyStates := Map("F11", true, "LControl", true, "a", true, "RButton", true)
    for action in actions {
        auto_detonate_active := true
        stopOnSleep := true
        versionBefore := automation_stop_version
        RunAutomation(action)
        Assert(automation_stop_version > versionBefore && !inputBlocked, "Running action accepts a short F12 stop")
    }
    stopOnSleep := false
    keyStates.Clear()

    ApplyToggleHotkeyAction("^F1", RunAutoattackHotkey, "On")
    ApplyToggleHotkeyAction("^F1 up", RunAutoattackHotkey, "Off")
    Assert(registeredHotkeys.Count = 1 && registeredHotkeys["^F1 up"] = "Off", "Toggle registration uses release and can be disabled")
    ApplyToggleHotkeyAction("", RunAutoattackHotkey, "On")
    Assert(registeredHotkeys.Count = 1, "Blank toggle binding remains disabled")

    iniPath := A_Temp "\poe-toggle-test-" ProcessExist() ".ini"
    try {
        IniWrite("~XButton1", iniPath, "settings", "hotkeyAutoattack")
        IniWrite("~MButton", iniPath, "settings", "hotkeyAutoTimeFlask")
        IniWrite("~^l", iniPath, "settings", "hotkeyToggleQuickFlask")
        IniWrite("~^d", iniPath, "settings", "hotkeyActivateAutoDetonate")
        IniWrite("~^+l", iniPath, "settings", "hotkeyActivateAutoflask")
        IniWrite("~^F3", iniPath, "settings", "hotkeyQuickEnter1")
        IniWrite("~^F4", iniPath, "settings", "hotkeyQuickEnter2")
        IniWrite("123", iniPath, "settings", "BagFirstX")
        MigrateToggleHotkeys(iniPath)
        expected := Map("hotkeyAutoattack", "^F1", "hotkeyAutoTimeFlask", "^F2", "hotkeyToggleQuickFlask", "^F3", "hotkeyActivateAutoDetonate", "^F4", "hotkeyActivateAutoflask", "^F5", "hotkeyQuickEnter1", "+F3", "hotkeyQuickEnter2", "+F4")
        for key, value in expected
            Assert(IniRead(iniPath, "settings", key) = value, "Legacy binding migrates: " key)
        Assert(IniRead(iniPath, "settings", "BagFirstX") = "123", "Migration preserves coordinates")
        IniWrite("0", iniPath, "settings", "hotkeyLayoutVersion")
        IniWrite("^!a", iniPath, "settings", "hotkeyAutoattack")
        IniWrite("", iniPath, "settings", "hotkeyAutoTimeFlask")
        MigrateToggleHotkeys(iniPath)
        Assert(IniRead(iniPath, "settings", "hotkeyAutoattack") = "^!a" && IniRead(iniPath, "settings", "hotkeyAutoTimeFlask") = "", "Custom and disabled bindings survive migration")
        IniWrite("~XButton1", iniPath, "settings", "hotkeyAutoattack")
        MigrateToggleHotkeys(iniPath)
        Assert(IniRead(iniPath, "settings", "hotkeyAutoattack") = "~XButton1", "Migration only runs once")
    } finally {
        if FileExist(iniPath)
            FileDelete(iniPath)
    }
    FileAppend("PASS: " checks " automation checks`n", "*")
    if A_Args.Length && A_Args[1] = "--gui" {
        previewSettings := A_ScriptDir "\settings.ini"
        FileCopy(A_ScriptDir "\..\src\settings.ini", previewSettings)
        try ReadSettings()
        finally FileDelete(previewSettings)
        RunGUI()
        mainGui.Title := "PoE Utility Bundles - GUI test (input disabled)"
        return
    }
    ExitApp(0)
} catch Error as err {
    FileAppend("FAIL: " err.Message " (line " err.Line ")`n", "**")
    ExitApp(1)
}

Assert(condition, message) {
    global checks
    checks += 1
    if !condition
        throw Error(message)
}

SendInput(keys) {
    global events, logicalModifiers, keyStates, modifierNames, failOnSend, firstEnterSleepCalls, sleepCalls, guardedSends, nativeHooks
    if failOnSend && --failOnSend = 0
        throw Error("Simulated input failure")
    events.Push(keys)
    guardedSends.Push(nativeHooks.Count = 2)
    ; Model AHK's documented restoration of physically held modifiers without Blind.
    textAt := InStr(keys, "{Text}")
    commands := textAt ? SubStr(keys, 1, textAt - 1) : keys
    if firstEnterSleepCalls = -1 && InStr(commands, "{Enter}")
        firstEnterSleepCalls := sleepCalls
    position := 1
    while position := RegExMatch(commands, "i)\{(LControl|RControl|LShift|RShift|LAlt|RAlt|LWin|RWin) (up|down)\}", &match, position) {
        logicalModifiers[match[1]] := StrLower(match[2]) = "down"
        position += match.Len
    }
    if SubStr(keys, 1, 7) != "{Blind}" {
        for key in modifierNames {
            if keyStates.Get(key, false)
                logicalModifiers[key] := true
        }
    }
}
Send(keys) => SendInput(keys)
SendText(keys) => SendInput(keys)
Click(*) => SendInput("click")
MouseClick(*) => SendInput("click")
MouseMove(*) => 0
MouseGetPos(&x, &y, *) {
    x := 0, y := 0
}
BlockInput(mode) {
    global inputBlocked, inputBlockEvents
    inputBlockEvents.Push(mode)
    inputBlocked := mode = "On"
}
SetTimer(callback, period := 250, *) {
    global timers
    if period
        timers[callback] := period
    else if timers.Has(callback)
        timers.Delete(callback)
}
ToolTip(*) => 0
WinActive(*) {
    global gameActive
    return gameActive
}
GetKeyState(key, *) {
    global keyStates
    return keyStates.Get(key, false)
}
KeyWait(key, *) {
    global keyWaitCalls
    keyWaitCalls += 1
    return !GetKeyState(key)
}
Sleep(*) {
    global stopOnSleep, releaseModifiersOnSleep, modifierNames, keyStates, logicalModifiers, inputBlocked, sleepCalls
    sleepCalls += 1
    if releaseModifiersOnSleep {
        for key in modifierNames {
            keyStates[key] := false
            if !inputBlocked
                logicalModifiers[key] := false
        }
    }
    if stopOnSleep {
        stopOnSleep := false
        StopAllAutomation(false)
    }
}
PixelSearch(&x, &y, *) {
    x := 0, y := 0
    return true
}
Hotkey(key, callback, action) {
    global registeredHotkeys
    registeredHotkeys[key] := action
}

; Strict native API replacements: an unexpected call fails instead of touching Windows.
CallbackCreate(callback, options := "", count := 3) {
    global nativeCallbacks, nextNativeHandle, failOnCallback
    if failOnCallback && --failOnCallback = 0
        throw Error("Simulated callback failure")
    handle := ++nextNativeHandle
    nativeCallbacks[handle] := callback
    return handle
}

CallbackFree(handle) {
    global nativeCallbacks
    nativeCallbacks.Delete(handle)
}

DllCall(functionName, args*) {
    global nativeHooks, nativeCallbacks, nextNativeHandle, failHookType, failUnhookType, nextHookCalls
    switch functionName {
        case "Kernel32\GetModuleHandleW":
            return 1
        case "User32\SetWindowsHookExW":
            kind := args[2], callback := args[4]
            if kind = failHookType
                return 0
            Assert(nativeCallbacks.Has(callback) && args[8] = 0, "Hook registration uses a live callback")
            handle := ++nextNativeHandle
            nativeHooks[handle] := {kind: kind, callback: callback}
            return handle
        case "User32\UnhookWindowsHookEx":
            handle := args[2]
            if nativeHooks[handle].kind = failUnhookType
                return 0
            nativeHooks.Delete(handle)
            return 1
        case "User32\CallNextHookEx":
            nextHookCalls.Push({code: args[4], message: args[6], data: args[8]})
            return -77
        default:
            throw Error("Unexpected native API call: " functionName)
    }
}

; Definitions are loaded, but production startup is never executed after ExitApp.
#Include ..\src\PoE_UtilityBundles.ahk
