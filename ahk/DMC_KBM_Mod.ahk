#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook true
SendMode("Event")
SetKeyDelay(-1, -1)
ProcessSetPriority("AboveNormal")
A_MaxHotkeysPerInterval := 400

; ============================================================================
; DMC KBM Mod (AutoHotkey v2 Edition — v1.0.2)
; Supports: DMC4 / DMC4SE, DMC HD Collection (DMC1/2/3), and DmC (2013)
; 100% plain-text, open source: https://github.com/aanderdc/dmc-kbm-mod
; Compatible with dinput8.dll mods (DDMK, DMC3 Crimson, dmc4_hook, LauncherFix)
; ============================================================================

global ConfigPath := A_ScriptDir "\dmc_kbm_ahk.ini"

; --- Configuration State ---
global Cfg := Map(
    "Language", "auto",
    "Preset", "DMC5",            ; "DMC5" or "Classic"
    "Enabled", 1,
    "MouseCameraMaster", 1,
    "LockCursor", 1,
    "ShowToast", 1,
    "SensX", 1.0,
    "SensY", 0.85,
    "Deadzone", 2,
    "ReleaseDelayMs", 45,
    "WheelPulseMs", 45,
    "InvertX", 0,
    "InvertY", 0,
    "CamDMC4", 1,
    "CamDMC3", 1,
    "CamDMC3HorizOnly", 1,
    "CamDMC1", 0,
    "CamDMC2", 0,
    "CamDmC", 0
)

; --- Runtime State ---
global CurLang := "en"
global ActiveGameId := ""
global ActiveHwnd := 0
global CursorClipped := false
global SourceToTarget := Map()
global TargetRefCount := Map()
global PulseExpiry := Map()
global CamHeldX := ""
global CamHeldY := ""
global CamHoldUntilX := 0
global CamHoldUntilY := 0

; --- Supported Game Processes (dmcLauncher.exe intentionally excluded) ---
global ProcessToGame := Map(
    "devilmaycry4specialedition.exe", "DMC4",
    "devilmaycry4_dx9.exe", "DMC4",
    "devilmaycry4_dx10.exe", "DMC4",
    "dmc3.exe", "DMC3",
    "dmc1.exe", "DMC1",
    "dmc2.exe", "DMC2",
    "dmc-devilmaycry.exe", "DmC"
)

; --- Hardware DirectInput Scan Codes (reliable in MT Framework & DMC HDC) ---
global KeyScanMap := Map(
    "i", "sc017",
    "j", "sc024",
    "k", "sc025",
    "l", "sc026",
    "n", "sc031",
    "q", "sc010",
    "e", "sc012",
    "f", "sc021",
    "p", "sc019",
    "o", "sc018",
    "m", "sc032",
    "c", "sc02E",
    "v", "sc02F",
    "t", "sc014",
    "r", "sc013",
    "Space", "sc039",
    "Tab", "sc00F",
    "LShift", "sc02A",
    "Up", "sc148",
    "Down", "sc150",
    "Left", "sc14B",
    "Right", "sc14D"
)

; --- Per-Game Target Controls ---
global GameTargets := Map(
    "DMC4", Map(
        "Melee", "i", "Gun", "j", "Jump", "k", "Style", "l",
        "LockOn", "Space", "DT", "n", "ChangeGun", "q", "ChangeSword", "e",
        "CamReset", "p", "ChangeTarget", "o", "Taunt", "m",
        "CamUp", "Up", "CamDown", "Down", "CamLeft", "Left", "CamRight", "Right"
    ),
    "DMC3", Map(
        "Melee", "i", "Gun", "j", "Jump", "k", "Style", "l",
        "LockOn", "Space", "DT", "f", "ChangeGun", "q", "ChangeSword", "e",
        "CamReset", "c", "ChangeTarget", "o", "Taunt", "m",
        "CamUp", "Up", "CamDown", "Down", "CamLeft", "Left", "CamRight", "Right"
    ),
    "DMC1", Map(
        "Melee", "i", "Gun", "j", "Jump", "k", "Style", "l",
        "LockOn", "Space", "DT", "f", "ChangeGun", "q", "ChangeSword", "e",
        "CamReset", "c", "ChangeTarget", "o", "Taunt", "m",
        "CamUp", "Up", "CamDown", "Down", "CamLeft", "Left", "CamRight", "Right"
    ),
    "DMC2", Map(
        "Melee", "i", "Gun", "j", "Jump", "k", "Style", "l",
        "LockOn", "Space", "DT", "f", "ChangeGun", "q", "ChangeSword", "e",
        "CamReset", "c", "ChangeTarget", "o", "Taunt", "m",
        "CamUp", "Up", "CamDown", "Down", "CamLeft", "Left", "CamRight", "Right"
    ),
    "DmC", Map(
        "Melee", "LButton", "Gun", "RButton", "Jump", "Space", "Style", "f",
        "LockOn", "LShift", "DT", "v", "ChangeGun", "q", "ChangeSword", "e",
        "CamReset", "c", "ChangeTarget", "Tab", "Taunt", "t",
        "CamUp", "Up", "CamDown", "Down", "CamLeft", "Left", "CamRight", "Right"
    )
)

; --- UI Globals ---
global MainGui := 0
global ToastGui := 0
global Ctrl := Map()

; ============================================================================
; Initialization
; ============================================================================
LoadConfig()
ResolveLanguage()
BuildMainGui()
BuildTrayMenu()
RegisterRawMouse(MainGui.Hwnd)
OnMessage(0x00FF, OnRawInputMessage)
OnExit(CleanupOnExit)
SetTimer(PollActiveWindow, 120)
SetTimer(UpdateTimers, 15)
RefreshUi()
MainGui.Show("w760 h520")
return

; ============================================================================
; Localization (EN / ES)
; ============================================================================
ResolveLanguage() {
    global Cfg, CurLang
    lang := StrLower(Cfg["Language"])
    if (lang = "es" || lang = "en") {
        CurLang := lang
        return
    }
    ; Detect Spanish Windows UI language (LCID ending in 0A)
    CurLang := (SubStr(A_Language, -2) = "0a" || SubStr(A_Language, -2) = "0A") ? "es" : "en"
}

T(enText, esText) {
    global CurLang
    return (CurLang = "es") ? esText : enText
}

; ============================================================================
; Configuration Load / Save
; ============================================================================
LoadConfig() {
    global Cfg, ConfigPath
    if !FileExist(ConfigPath) {
        SaveConfig()
        return
    }
    Cfg["Language"] := IniRead(ConfigPath, "General", "Language", Cfg["Language"])
    Cfg["Preset"] := IniRead(ConfigPath, "General", "Preset", Cfg["Preset"])
    Cfg["Enabled"] := Integer(IniRead(ConfigPath, "General", "Enabled", Cfg["Enabled"]))
    Cfg["MouseCameraMaster"] := Integer(IniRead(ConfigPath, "General", "MouseCameraMaster", Cfg["MouseCameraMaster"]))
    Cfg["LockCursor"] := Integer(IniRead(ConfigPath, "General", "LockCursor", Cfg["LockCursor"]))
    Cfg["ShowToast"] := Integer(IniRead(ConfigPath, "General", "ShowToast", Cfg["ShowToast"]))

    Cfg["SensX"] := Float(IniRead(ConfigPath, "Camera", "SensX", Cfg["SensX"]))
    Cfg["SensY"] := Float(IniRead(ConfigPath, "Camera", "SensY", Cfg["SensY"]))
    Cfg["Deadzone"] := Integer(IniRead(ConfigPath, "Camera", "Deadzone", Cfg["Deadzone"]))
    Cfg["ReleaseDelayMs"] := Integer(IniRead(ConfigPath, "Camera", "ReleaseDelayMs", Cfg["ReleaseDelayMs"]))
    Cfg["WheelPulseMs"] := Integer(IniRead(ConfigPath, "Camera", "WheelPulseMs", Cfg["WheelPulseMs"]))
    Cfg["InvertX"] := Integer(IniRead(ConfigPath, "Camera", "InvertX", Cfg["InvertX"]))
    Cfg["InvertY"] := Integer(IniRead(ConfigPath, "Camera", "InvertY", Cfg["InvertY"]))

    Cfg["CamDMC4"] := Integer(IniRead(ConfigPath, "Games", "CamDMC4", Cfg["CamDMC4"]))
    Cfg["CamDMC3"] := Integer(IniRead(ConfigPath, "Games", "CamDMC3", Cfg["CamDMC3"]))
    Cfg["CamDMC3HorizOnly"] := Integer(IniRead(ConfigPath, "Games", "CamDMC3HorizOnly", Cfg["CamDMC3HorizOnly"]))
    Cfg["CamDMC1"] := Integer(IniRead(ConfigPath, "Games", "CamDMC1", Cfg["CamDMC1"]))
    Cfg["CamDMC2"] := Integer(IniRead(ConfigPath, "Games", "CamDMC2", Cfg["CamDMC2"]))
    Cfg["CamDmC"] := Integer(IniRead(ConfigPath, "Games", "CamDmC", Cfg["CamDmC"]))
}

SaveConfig() {
    global Cfg, ConfigPath
    try {
        IniWrite(Cfg["Language"], ConfigPath, "General", "Language")
        IniWrite(Cfg["Preset"], ConfigPath, "General", "Preset")
        IniWrite(Cfg["Enabled"], ConfigPath, "General", "Enabled")
        IniWrite(Cfg["MouseCameraMaster"], ConfigPath, "General", "MouseCameraMaster")
        IniWrite(Cfg["LockCursor"], ConfigPath, "General", "LockCursor")
        IniWrite(Cfg["ShowToast"], ConfigPath, "General", "ShowToast")

        IniWrite(Format("{:.2f}", Cfg["SensX"]), ConfigPath, "Camera", "SensX")
        IniWrite(Format("{:.2f}", Cfg["SensY"]), ConfigPath, "Camera", "SensY")
        IniWrite(Cfg["Deadzone"], ConfigPath, "Camera", "Deadzone")
        IniWrite(Cfg["ReleaseDelayMs"], ConfigPath, "Camera", "ReleaseDelayMs")
        IniWrite(Cfg["WheelPulseMs"], ConfigPath, "Camera", "WheelPulseMs")
        IniWrite(Cfg["InvertX"], ConfigPath, "Camera", "InvertX")
        IniWrite(Cfg["InvertY"], ConfigPath, "Camera", "InvertY")

        IniWrite(Cfg["CamDMC4"], ConfigPath, "Games", "CamDMC4")
        IniWrite(Cfg["CamDMC3"], ConfigPath, "Games", "CamDMC3")
        IniWrite(Cfg["CamDMC3HorizOnly"], ConfigPath, "Games", "CamDMC3HorizOnly")
        IniWrite(Cfg["CamDMC1"], ConfigPath, "Games", "CamDMC1")
        IniWrite(Cfg["CamDMC2"], ConfigPath, "Games", "CamDMC2")
        IniWrite(Cfg["CamDmC"], ConfigPath, "Games", "CamDmC")
    }
}

; ============================================================================
; Game Window Detection & Cursor Confinement
; ============================================================================
GetCurrentGameId() {
    global ProcessToGame
    try {
        proc := StrLower(WinGetProcessName("A"))
        if ProcessToGame.Has(proc)
            return ProcessToGame[proc]
    }
    return ""
}

IsModActiveInGame() {
    global Cfg, ActiveGameId
    return Cfg["Enabled"] && (ActiveGameId != "")
}

IsCameraEnabledForGame(gameId) {
    global Cfg
    if !Cfg["MouseCameraMaster"]
        return false
    switch gameId {
        case "DMC4": return Cfg["CamDMC4"] = 1
        case "DMC3": return Cfg["CamDMC3"] = 1
        case "DMC1": return Cfg["CamDMC1"] = 1
        case "DMC2": return Cfg["CamDMC2"] = 1
        case "DmC":  return Cfg["CamDmC"] = 1
        default: return false
    }
}

IsHorizontalOnlyForGame(gameId) {
    global Cfg
    return (gameId = "DMC3" && Cfg["CamDMC3HorizOnly"] = 1) || gameId = "DMC1" || gameId = "DMC2"
}

PollActiveWindow() {
    global ActiveGameId, ActiveHwnd, Cfg
    prevGame := ActiveGameId
    newGame := GetCurrentGameId()
    newHwnd := 0
    if (newGame != "") {
        try newHwnd := WinGetID("A")
    }

    if (prevGame != "" && newGame = "") {
        ReleaseAllHeldInputs()
        UnclipCursor()
    }

    ActiveGameId := newGame
    ActiveHwnd := newHwnd

    if (prevGame != newGame)
        RefreshStatusOnly()

    if (Cfg["Enabled"] && ActiveGameId != "" && ActiveHwnd && Cfg["LockCursor"] && IsCameraEnabledForGame(ActiveGameId))
        ClipCursorToHwnd(ActiveHwnd)
    else
        UnclipCursor()
}

ClipCursorToHwnd(hwnd) {
    global CursorClipped
    rc := Buffer(16, 0)
    if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
        return
    w := NumGet(rc, 8, "Int")
    h := NumGet(rc, 12, "Int")
    if (w < 60 || h < 60)
        return
    ptTL := Buffer(8, 0)
    ptBR := Buffer(8, 0)
    NumPut("Int", 4, "Int", 4, ptTL, 0)
    NumPut("Int", w - 4, "Int", h - 4, ptBR, 0)
    DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", ptTL)
    DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", ptBR)
    clip := Buffer(16, 0)
    NumPut("Int", NumGet(ptTL, 0, "Int"), "Int", NumGet(ptTL, 4, "Int"),
           "Int", NumGet(ptBR, 0, "Int"), "Int", NumGet(ptBR, 4, "Int"), clip, 0)
    DllCall("ClipCursor", "Ptr", clip)
    CursorClipped := true
}

UnclipCursor() {
    global CursorClipped
    if CursorClipped {
        DllCall("ClipCursor", "Ptr", 0)
        CursorClipped := false
    }
}

; ============================================================================
; DirectInput-Safe Input Engine (Ref-Counted Holds + Wheel Pulses)
; ============================================================================
SendTargetEvent(target, isDown) {
    global KeyScanMap
    if (target = "")
        return
    state := isDown ? " down" : " up"
    if KeyScanMap.Has(target) {
        Send("{Blind}{" KeyScanMap[target] state "}")
    } else {
        Send("{Blind}{" target state "}")
    }
}

PressTarget(target) {
    global TargetRefCount
    cnt := TargetRefCount.Has(target) ? TargetRefCount[target] : 0
    TargetRefCount[target] := cnt + 1
    if (cnt = 0)
        SendTargetEvent(target, true)
}

ReleaseTarget(target) {
    global TargetRefCount
    if !TargetRefCount.Has(target)
        return
    cnt := TargetRefCount[target] - 1
    if (cnt <= 0) {
        TargetRefCount.Delete(target)
        SendTargetEvent(target, false)
    } else {
        TargetRefCount[target] := cnt
    }
}

HandleActionDown(sourceKey, actionName) {
    global ActiveGameId, GameTargets, SourceToTarget
    if !IsModActiveInGame() || !GameTargets.Has(ActiveGameId)
        return
    target := GameTargets[ActiveGameId][actionName]
    if (target = "")
        return
    if !SourceToTarget.Has(sourceKey) {
        SourceToTarget[sourceKey] := target
        PressTarget(target)
    }
}

HandleActionUp(sourceKey) {
    global SourceToTarget
    if SourceToTarget.Has(sourceKey) {
        target := SourceToTarget[sourceKey]
        SourceToTarget.Delete(sourceKey)
        ReleaseTarget(target)
    }
}

HandleActionPulse(actionName) {
    global ActiveGameId, GameTargets, PulseExpiry, Cfg
    if !IsModActiveInGame() || !GameTargets.Has(ActiveGameId)
        return
    target := GameTargets[ActiveGameId][actionName]
    if (target = "")
        return
    if !PulseExpiry.Has(target)
        PressTarget(target)
    PulseExpiry[target] := A_TickCount + Cfg["WheelPulseMs"]
}

ReleaseAllHeldInputs() {
    global TargetRefCount, SourceToTarget, PulseExpiry, CamHeldX, CamHeldY
    for target, _ in TargetRefCount.Clone() {
        SendTargetEvent(target, false)
    }
    TargetRefCount.Clear()
    SourceToTarget.Clear()
    PulseExpiry.Clear()
    CamHeldX := ""
    CamHeldY := ""
}

; ============================================================================
; Raw Input Mouse Camera (WM_INPUT)
; ============================================================================
RegisterRawMouse(hwnd) {
    rid := Buffer(8 + A_PtrSize, 0)
    NumPut("UShort", 0x01, rid, 0)          ; Generic Desktop
    NumPut("UShort", 0x02, rid, 2)          ; Mouse
    NumPut("UInt", 0x00000100, rid, 4)      ; RIDEV_INPUTSINK
    NumPut("Ptr", hwnd, rid, 8)
    DllCall("RegisterRawInputDevices", "Ptr", rid, "UInt", 1, "UInt", 8 + A_PtrSize)
}

OnRawInputMessage(wParam, lParam, msg, hwnd) {
    global ActiveGameId, Cfg, GameTargets, CamHeldX, CamHeldY, CamHoldUntilX, CamHoldUntilY
    if !IsModActiveInGame() || !IsCameraEnabledForGame(ActiveGameId)
        return

    hdrSize := 8 + A_PtrSize * 2
    pcbSize := 0
    DllCall("GetRawInputData", "Ptr", lParam, "UInt", 0x10000003, "Ptr", 0, "UInt*", &pcbSize, "UInt", hdrSize)
    if (pcbSize = 0 || pcbSize > 1024)
        return

    buf := Buffer(pcbSize, 0)
    if (DllCall("GetRawInputData", "Ptr", lParam, "UInt", 0x10000003, "Ptr", buf, "UInt*", &pcbSize, "UInt", hdrSize) != pcbSize)
        return

    ; RIM_TYPEMOUSE == 0
    if (NumGet(buf, 0, "UInt") != 0)
        return

    ; Ignore absolute pointers (tablets)
    if (NumGet(buf, hdrSize, "UShort") & 0x01)
        return

    dx := NumGet(buf, hdrSize + 12, "Int")
    dy := NumGet(buf, hdrSize + 16, "Int")
    if (dx = 0 && dy = 0)
        return

    dz := Cfg["Deadzone"]
    horizOnly := IsHorizontalOnlyForGame(ActiveGameId)
    effX := (Abs(dx) > dz) ? (dx * Cfg["SensX"]) : 0.0
    effY := (!horizOnly && Abs(dy) > dz) ? (dy * Cfg["SensY"]) : 0.0
    if Cfg["InvertX"]
        effX := -effX
    if Cfg["InvertY"]
        effY := -effY

    now := A_TickCount
    targets := GameTargets[ActiveGameId]

    if (Abs(effX) >= 1.5) {
        newKeyX := (effX > 0) ? targets["CamRight"] : targets["CamLeft"]
        CamHoldUntilX := now + Cfg["ReleaseDelayMs"] + Min(25, Integer(Abs(effX) * 0.5))
        if (CamHeldX != newKeyX) {
            if (CamHeldX != "")
                ReleaseTarget(CamHeldX)
            CamHeldX := newKeyX
            if (CamHeldX != "")
                PressTarget(CamHeldX)
        }
    }

    if (Abs(effY) >= 1.5) {
        newKeyY := (effY > 0) ? targets["CamDown"] : targets["CamUp"]
        CamHoldUntilY := now + Cfg["ReleaseDelayMs"] + Min(25, Integer(Abs(effY) * 0.5))
        if (CamHeldY != newKeyY) {
            if (CamHeldY != "")
                ReleaseTarget(CamHeldY)
            CamHeldY := newKeyY
            if (CamHeldY != "")
                PressTarget(CamHeldY)
        }
    }
}

UpdateTimers() {
    global CamHeldX, CamHeldY, CamHoldUntilX, CamHoldUntilY, PulseExpiry
    now := A_TickCount
    if (CamHeldX != "" && now >= CamHoldUntilX) {
        ReleaseTarget(CamHeldX)
        CamHeldX := ""
    }
    if (CamHeldY != "" && now >= CamHoldUntilY) {
        ReleaseTarget(CamHeldY)
        CamHeldY := ""
    }
    if (PulseExpiry.Count > 0) {
        expired := []
        for target, expAt in PulseExpiry {
            if (now >= expAt)
                expired.Push(target)
        }
        for target in expired {
            PulseExpiry.Delete(target)
            ReleaseTarget(target)
        }
    }
}

; ============================================================================
; Actions & Mode Toggles
; ============================================================================
ToggleModEnabled(showToast := true) {
    global Cfg
    Cfg["Enabled"] := Cfg["Enabled"] ? 0 : 1
    if !Cfg["Enabled"] {
        ReleaseAllHeldInputs()
        UnclipCursor()
    }
    SaveConfig()
    RefreshUi()
    if (showToast && Cfg["ShowToast"]) {
        ShowHudToast(
            Cfg["Enabled"] ? T("DMC KBM MOD: ENABLED", "DMC KBM MOD: ACTIVADO") : T("DMC KBM MOD: PAUSED", "DMC KBM MOD: PAUSADO"),
            Cfg["Enabled"] ? GetPresetLabel() : T("Press F1 to resume", "Pulsa F1 para reactivar")
        )
    }
}

SetPreset(presetName, showToast := false) {
    global Cfg
    if (Cfg["Preset"] = presetName)
        return
    ReleaseAllHeldInputs()
    Cfg["Preset"] := presetName
    SaveConfig()
    RefreshUi()
    if (showToast && Cfg["ShowToast"]) {
        detail := (presetName = "DMC5")
            ? T("LMB: Sword | RMB: Style/Buster | Side4/MMB: Gun", "LMB: Espada | RMB: Estilo/Buster | Lat4/MMB: Pistola")
            : T("LMB: Sword | RMB: Gun | Side4/MMB: Style/Buster", "LMB: Espada | RMB: Pistola | Lat4/MMB: Estilo/Buster")
        ShowHudToast(T("PRESET: ", "PERFIL: ") GetPresetLabel(), detail)
    }
}

TogglePreset(showToast := true) {
    global Cfg
    SetPreset(Cfg["Preset"] = "DMC5" ? "Classic" : "DMC5", showToast)
}

ToggleMouseCamera(showToast := true) {
    global Cfg, CamHeldX, CamHeldY
    Cfg["MouseCameraMaster"] := Cfg["MouseCameraMaster"] ? 0 : 1
    if !Cfg["MouseCameraMaster"] {
        if (CamHeldX != "") {
            ReleaseTarget(CamHeldX)
            CamHeldX := ""
        }
        if (CamHeldY != "") {
            ReleaseTarget(CamHeldY)
            CamHeldY := ""
        }
        UnclipCursor()
    }
    SaveConfig()
    RefreshUi()
    if (showToast && Cfg["ShowToast"]) {
        ShowHudToast(
            Cfg["MouseCameraMaster"] ? T("MOUSE CAMERA: ON", "CAMARA RATON: ON") : T("MOUSE CAMERA: OFF", "CAMARA RATON: OFF"),
            Cfg["MouseCameraMaster"] ? T("Mouse movement -> Camera", "Movimiento de raton -> Camara") : T("Mouse buttons still active", "Solo botones del raton activos")
        )
    }
}

ToggleLanguage(*) {
    global Cfg, CurLang
    CurLang := (CurLang = "es") ? "en" : "es"
    Cfg["Language"] := CurLang
    SaveConfig()
    BuildTrayMenu()
    RefreshUi()
}

GetPresetLabel() {
    global Cfg
    return (Cfg["Preset"] = "DMC5") ? T("DMC5 Style", "Estilo DMC5") : T("Classic Style", "Estilo Clásico")
}

; ============================================================================
; In-Game Global Hotkeys (F1 / F2 / F3) & Game-Active Remaps
; ============================================================================
#HotIf (ActiveGameId != "" || (IsObject(MainGui) && WinActive("ahk_id " MainGui.Hwnd)))
F1::ToggleModEnabled(true)
F2::TogglePreset(true)
F3::ToggleMouseCamera(true)
#HotIf

; --- Non-DmC Games (DMC4 / DMC4SE / DMC1 / DMC2 / DMC3) ---
#HotIf (Cfg["Enabled"] && ActiveGameId != "" && ActiveGameId != "DmC")
*LButton::HandleActionDown("LButton", "Melee")
*LButton up::HandleActionUp("LButton")

*RButton::HandleActionDown("RButton", Cfg["Preset"] = "DMC5" ? "Style" : "Gun")
*RButton up::HandleActionUp("RButton")

*XButton1::HandleActionDown("XButton1", Cfg["Preset"] = "DMC5" ? "Gun" : "Style")
*XButton1 up::HandleActionUp("XButton1")

*MButton::HandleActionDown("MButton", Cfg["Preset"] = "DMC5" ? "Gun" : "Style")
*MButton up::HandleActionUp("MButton")

*XButton2::HandleActionDown("XButton2", "CamReset")
*XButton2 up::HandleActionUp("XButton2")

*WheelUp::HandleActionPulse("ChangeGun")
*WheelDown::HandleActionPulse("ChangeSword")

*Space::HandleActionDown("Space", "Jump")
*Space up::HandleActionUp("Space")

*LShift::HandleActionDown("LShift", "LockOn")
*LShift up::HandleActionUp("LShift")

*f::HandleActionDown("f", "DT")
*f up::HandleActionUp("f")

*r::HandleActionDown("r", "CamReset")
*r up::HandleActionUp("r")

*Tab::HandleActionDown("Tab", "ChangeTarget")
*Tab up::HandleActionUp("Tab")

*c::HandleActionDown("c", "ChangeTarget")
*c up::HandleActionUp("c")

*v::HandleActionDown("v", "Taunt")
*v up::HandleActionUp("v")
#HotIf

; --- DmC: Devil May Cry (2013) — Native LMB/Space/LShift/Q/E/Mouse Camera preserved ---
#HotIf (Cfg["Enabled"] && ActiveGameId = "DmC")
*RButton:: {
    if (Cfg["Preset"] = "DMC5")
        HandleActionDown("RButton", "Style")
    else
        Send("{Blind}{RButton down}")
}
*RButton up:: {
    if (Cfg["Preset"] = "DMC5")
        HandleActionUp("RButton")
    else
        Send("{Blind}{RButton up}")
}

*XButton1::HandleActionDown("XButton1", Cfg["Preset"] = "DMC5" ? "Gun" : "Style")
*XButton1 up::HandleActionUp("XButton1")

*MButton::HandleActionDown("MButton", Cfg["Preset"] = "DMC5" ? "Gun" : "Style")
*MButton up::HandleActionUp("MButton")

*XButton2::HandleActionDown("XButton2", "CamReset")
*XButton2 up::HandleActionUp("XButton2")

*WheelUp::HandleActionPulse("ChangeGun")
*WheelDown::HandleActionPulse("ChangeSword")

*f::HandleActionDown("f", "DT")
*f up::HandleActionUp("f")

*r::HandleActionDown("r", "CamReset")
*r up::HandleActionUp("r")

*v::HandleActionDown("v", "Taunt")
*v up::HandleActionUp("v")
#HotIf

; ============================================================================
; Floating Non-Focus-Stealing HUD Toast
; ============================================================================
ShowHudToast(title, subtitle) {
    global ToastGui
    if IsObject(ToastGui) {
        try ToastGui.Destroy()
    }
    ToastGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 +E0x08000000")
    ToastGui.BackColor := "181820"
    ToastGui.SetFont("s10 Bold cF5F5FA", "Segoe UI")
    ToastGui.AddText("x14 y10 w320", title)
    ToastGui.SetFont("s8.5 Norm cB4B9C8", "Segoe UI")
    ToastGui.AddText("x14 y32 w320", subtitle)
    xPos := A_ScreenWidth - 365
    ToastGui.Show("x" xPos " y22 w345 h58 NoActivate")
    WinSetTransparent(235, ToastGui)
    SetTimer(HideHudToast, -1800)
}

HideHudToast() {
    global ToastGui
    if IsObject(ToastGui) {
        try ToastGui.Hide()
    }
}

; ============================================================================
; Dark-Themed GUI & System Tray
; ============================================================================
BuildMainGui() {
    global MainGui, Ctrl, Cfg
    MainGui := Gui("+Resize +MinSize740x500", "DMC KBM Mod (AHK v2) — DMC4 / DMC4SE, DMC HD Collection & DmC")
    MainGui.BackColor := "121218"
    MainGui.SetFont("s10 cF2F4FA", "Segoe UI")

    ; Header
    MainGui.SetFont("s13 Bold cF2F4FA", "Segoe UI")
    MainGui.AddText("x18 y14 w380", "DEVIL MAY CRY — KBM MOD (AHK v2)")

    MainGui.SetFont("s9.5 Bold", "Segoe UI")
    Ctrl["BtnLang"] := MainGui.AddButton("x440 y14 w80 h32", "EN / ES")
    Ctrl["BtnLang"].OnEvent("Click", ToggleLanguage)

    Ctrl["BtnAdmin"] := MainGui.AddButton("x528 y14 w100 h32", "Run Admin")
    Ctrl["BtnAdmin"].OnEvent("Click", RestartAsAdmin)
    if A_IsAdmin
        Ctrl["BtnAdmin"].Visible := false

    Ctrl["BtnToggle"] := MainGui.AddButton("x636 y14 w110 h32", "MOD: ON (F1)")
    Ctrl["BtnToggle"].OnEvent("Click", (*) => ToggleModEnabled(false))

    MainGui.SetFont("s9 Norm cA4AABC", "Segoe UI")
    Ctrl["LblStatus"] := MainGui.AddText("x18 y46 w720", "")

    ; Preset Switch Section
    MainGui.SetFont("s8.5 Bold cA4AABC", "Segoe UI")
    Ctrl["LblSwitch"] := MainGui.AddText("x18 y78 w720", "")

    MainGui.SetFont("s9.5 Bold", "Segoe UI")
    Ctrl["BtnDmc5"] := MainGui.AddButton("x18 y100 w352 h36", "")
    Ctrl["BtnDmc5"].OnEvent("Click", (*) => SetPreset("DMC5", false))

    Ctrl["BtnClassic"] := MainGui.AddButton("x386 y100 w352 h36", "")
    Ctrl["BtnClassic"].OnEvent("Click", (*) => SetPreset("Classic", false))

    ; Controls Summary Box
    MainGui.SetFont("s9 Bold cE43448", "Segoe UI")
    Ctrl["LblMapHeader"] := MainGui.AddText("x18 y150 w720", "")

    MainGui.SetFont("s9 Norm cE2E6F0", "Consolas")
    Ctrl["LblMapBody"] := MainGui.AddText("x18 y174 w720 h112", "")

    ; Camera & Mouse Settings
    MainGui.SetFont("s9 Bold cE43448", "Segoe UI")
    Ctrl["LblCamHeader"] := MainGui.AddText("x18 y296 w720", "")

    MainGui.SetFont("s9 Norm cF2F4FA", "Segoe UI")
    Ctrl["ChkCamMaster"] := MainGui.AddCheckBox("x18 y320 w340 cF2F4FA", "")
    Ctrl["ChkLockCursor"] := MainGui.AddCheckBox("x380 y320 w360 cF2F4FA", "")
    Ctrl["ChkShowToast"] := MainGui.AddCheckBox("x18 y346 w340 cF2F4FA", "")
    Ctrl["ChkInvertX"] := MainGui.AddCheckBox("x380 y346 w160 cF2F4FA", "")
    Ctrl["ChkInvertY"] := MainGui.AddCheckBox("x550 y346 w180 cF2F4FA", "")

    Ctrl["LblSensX"] := MainGui.AddText("x18 y380 w170", "")
    Ctrl["SldSensX"] := MainGui.AddSlider("x190 y376 w155 Range10-300 NoTicks", Round(Cfg["SensX"] * 100))
    Ctrl["ValSensX"] := MainGui.AddText("x350 y380 w48 cE43448", "")

    Ctrl["LblSensY"] := MainGui.AddText("x405 y380 w165", "")
    Ctrl["SldSensY"] := MainGui.AddSlider("x570 y376 w125 Range10-300 NoTicks", Round(Cfg["SensY"] * 100))
    Ctrl["ValSensY"] := MainGui.AddText("x700 y380 w48 cE43448", "")

    Ctrl["LblDeadzone"] := MainGui.AddText("x18 y412 w170", "")
    Ctrl["SldDeadzone"] := MainGui.AddSlider("x190 y408 w155 Range0-20 NoTicks", Cfg["Deadzone"])
    Ctrl["ValDeadzone"] := MainGui.AddText("x350 y412 w48 cE43448", "")

    Ctrl["LblDelay"] := MainGui.AddText("x405 y412 w165", "")
    Ctrl["SldDelay"] := MainGui.AddSlider("x570 y408 w125 Range20-150 NoTicks", Cfg["ReleaseDelayMs"])
    Ctrl["ValDelay"] := MainGui.AddText("x700 y412 w48 cE43448", "")

    ; Per-game camera toggles
    Ctrl["ChkCamDMC4"] := MainGui.AddCheckBox("x18 y450 w170 cF2F4FA", "DMC4 / SE Cam")
    Ctrl["ChkCamDMC3"] := MainGui.AddCheckBox("x195 y450 w150 cF2F4FA", "DMC3 Cam")
    Ctrl["ChkCamDMC3H"] := MainGui.AddCheckBox("x350 y450 w175 cF2F4FA", "")
    Ctrl["ChkCamDMC12"] := MainGui.AddCheckBox("x535 y450 w205 cF2F4FA", "DMC1 / DMC2 Cam")

    MainGui.SetFont("s8.5 Italic cA4AABC", "Segoe UI")
    Ctrl["LblFooter"] := MainGui.AddText("x18 y486 w720", "")

    ; Bind events
    for k in ["ChkCamMaster", "ChkLockCursor", "ChkShowToast", "ChkInvertX", "ChkInvertY",
              "ChkCamDMC4", "ChkCamDMC3", "ChkCamDMC3H", "ChkCamDMC12"] {
        Ctrl[k].OnEvent("Click", OnSettingsChanged)
    }
    for k in ["SldSensX", "SldSensY", "SldDeadzone", "SldDelay"] {
        Ctrl[k].OnEvent("Change", OnSettingsChanged)
    }

    MainGui.OnEvent("Close", (*) => ExitApp())
    MainGui.OnEvent("Size", OnMainGuiSize)
}

OnMainGuiSize(guiObj, minMax, w, h) {
    if (minMax = -1) ; minimized -> hide to tray
        guiObj.Hide()
}

OnSettingsChanged(*) {
    global Cfg, Ctrl
    Cfg["MouseCameraMaster"] := Ctrl["ChkCamMaster"].Value
    Cfg["LockCursor"] := Ctrl["ChkLockCursor"].Value
    Cfg["ShowToast"] := Ctrl["ChkShowToast"].Value
    Cfg["InvertX"] := Ctrl["ChkInvertX"].Value
    Cfg["InvertY"] := Ctrl["ChkInvertY"].Value
    Cfg["SensX"] := Ctrl["SldSensX"].Value / 100.0
    Cfg["SensY"] := Ctrl["SldSensY"].Value / 100.0
    Cfg["Deadzone"] := Ctrl["SldDeadzone"].Value
    Cfg["ReleaseDelayMs"] := Ctrl["SldDelay"].Value
    Cfg["CamDMC4"] := Ctrl["ChkCamDMC4"].Value
    Cfg["CamDMC3"] := Ctrl["ChkCamDMC3"].Value
    Cfg["CamDMC3HorizOnly"] := Ctrl["ChkCamDMC3H"].Value
    Cfg["CamDMC1"] := Ctrl["ChkCamDMC12"].Value
    Cfg["CamDMC2"] := Ctrl["ChkCamDMC12"].Value
    SaveConfig()
    RefreshCameraValuesOnly()
}

RefreshStatusOnly() {
    global Cfg, Ctrl, ActiveGameId
    if !Cfg["Enabled"] {
        Ctrl["LblStatus"].Text := T("● PAUSED — Press F1 to resume", "● PAUSADO — Pulsa F1 para reactivar")
    } else if (ActiveGameId != "") {
        Ctrl["LblStatus"].Text := T("● ACTIVE in game profile: ", "● ACTIVO en perfil: ") ActiveGameId
    } else {
        Ctrl["LblStatus"].Text := T(
            "● Waiting — Launch DMC4/SE, DMC HD Collection (DMC1/2/3) or DmC (2013)",
            "● En espera — Abre DMC4/SE, DMC HD Collection (DMC1/2/3) o DmC (2013)"
        )
    }
}

RefreshCameraValuesOnly() {
    global Cfg, Ctrl
    Ctrl["ValSensX"].Text := Format("{:.2f}x", Cfg["SensX"])
    Ctrl["ValSensY"].Text := Format("{:.2f}x", Cfg["SensY"])
    Ctrl["ValDeadzone"].Text := Cfg["Deadzone"] " px"
    Ctrl["ValDelay"].Text := Cfg["ReleaseDelayMs"] " ms"
}

RefreshUi() {
    global Cfg, Ctrl, CurLang
    Ctrl["BtnLang"].Text := (CurLang = "es") ? "ES / EN" : "EN / ES"
    Ctrl["BtnAdmin"].Text := T("Run Admin", "Modo Admin")
    Ctrl["BtnToggle"].Text := Cfg["Enabled"] ? T("MOD: ON (F1)", "MOD: ON (F1)") : T("MOD: OFF (F1)", "MOD: OFF (F1)")

    Ctrl["LblSwitch"].Text := T(
        "CONTROL PRESET (In-game hotkeys: F1 Enable/Pause | F2 Switch Preset | F3 Mouse Camera)",
        "ESQUEMA DE CONTROLES (Atajos en juego: F1 Activar/Pausar | F2 Cambiar Esquema | F3 Cámara Ratón)"
    )

    markDmc5 := (Cfg["Preset"] = "DMC5") ? "✓ " : ""
    markClassic := (Cfg["Preset"] = "Classic") ? "✓ " : ""
    Ctrl["BtnDmc5"].Text := markDmc5 T("DMC5 Style (LMB Sword · RMB Style)", "Estilo DMC5 (LMB Espada · RMB Estilo)")
    Ctrl["BtnClassic"].Text := markClassic T("Classic Style (LMB Sword · RMB Gun)", "Estilo Clásico (LMB Espada · RMB Pistola)")

    Ctrl["LblMapHeader"].Text := T("ACTIVE CONTROLS — ", "CONTROLES ACTIVOS — ") GetPresetLabel()
    if (Cfg["Preset"] = "DMC5") {
        Ctrl["LblMapBody"].Text := T(
            "LMB: Sword/Melee     | RMB: Style/Buster      | Mouse4 / MMB: Gun/Shoot`n"
            . "Space: Jump          | LShift: Lock-On        | F: Devil Trigger`n"
            . "Q / WheelUp: Gun/Ex  | E / WheelDown: Sword   | Mouse5 / R: Reset Camera`n"
            . "Tab / C: Target      | V: Taunt               | WASD & 1-4: Native | Mouse: Camera",
            "Clic Izq: Espada     | Clic Der: Estilo/Bust. | Lat4 / MMB: Pistola`n"
            . "Espacio: Saltar      | Shift Izq: Lock-On     | F: Devil Trigger`n"
            . "Q / RuedaArr: Pist.  | E / RuedaAbj: Espada   | Lat5 / R: Centrar Cámara`n"
            . "Tab / C: Objetivo    | V: Burla               | WASD y 1-4: Nativo | Ratón: Cámara"
        )
    } else {
        Ctrl["LblMapBody"].Text := T(
            "LMB: Sword/Melee     | RMB: Gun/Shoot         | Mouse4 / MMB: Style/Buster`n"
            . "Space: Jump          | LShift: Lock-On        | F: Devil Trigger`n"
            . "Q / WheelUp: Gun/Ex  | E / WheelDown: Sword   | Mouse5 / R: Reset Camera`n"
            . "Tab / C: Target      | V: Taunt               | WASD & 1-4: Native | Mouse: Camera",
            "Clic Izq: Espada     | Clic Der: Pistola      | Lat4 / MMB: Estilo/Buster`n"
            . "Espacio: Saltar      | Shift Izq: Lock-On     | F: Devil Trigger`n"
            . "Q / RuedaArr: Pist.  | E / RuedaAbj: Espada   | Lat5 / R: Centrar Cámara`n"
            . "Tab / C: Objetivo    | V: Burla               | WASD y 1-4: Nativo | Ratón: Cámara"
        )
    }

    Ctrl["LblCamHeader"].Text := T("CAMERA & MOUSE SETTINGS", "AJUSTES DE CÁMARA Y RATÓN")
    Ctrl["ChkCamMaster"].Text := T("Enable Mouse Camera (F3)", "Activar Cámara Ratón (F3)")
    Ctrl["ChkLockCursor"].Text := T("Confine cursor inside game window", "Confinar cursor en la ventana del juego")
    Ctrl["ChkShowToast"].Text := T("Show floating HUD toast on toggle", "Mostrar aviso flotante al cambiar")
    Ctrl["ChkInvertX"].Text := T("Invert X", "Invertir X")
    Ctrl["ChkInvertY"].Text := T("Invert Y", "Invertir Y")
    Ctrl["LblSensX"].Text := T("Horizontal Sens (X):", "Sensibilidad X:")
    Ctrl["LblSensY"].Text := T("Vertical Sens (Y):", "Sensibilidad Y:")
    Ctrl["LblDeadzone"].Text := T("Mouse Deadzone:", "Zona Muerta:")
    Ctrl["LblDelay"].Text := T("Hold Smooth (ms):", "Suavizado (ms):")
    Ctrl["ChkCamDMC3H"].Text := T("DMC3 Horiz-Only", "DMC3 Solo Horiz.")

    Ctrl["ChkCamMaster"].Value := Cfg["MouseCameraMaster"]
    Ctrl["ChkLockCursor"].Value := Cfg["LockCursor"]
    Ctrl["ChkShowToast"].Value := Cfg["ShowToast"]
    Ctrl["ChkInvertX"].Value := Cfg["InvertX"]
    Ctrl["ChkInvertY"].Value := Cfg["InvertY"]
    Ctrl["ChkCamDMC4"].Value := Cfg["CamDMC4"]
    Ctrl["ChkCamDMC3"].Value := Cfg["CamDMC3"]
    Ctrl["ChkCamDMC3H"].Value := Cfg["CamDMC3HorizOnly"]
    Ctrl["ChkCamDMC12"].Value := Cfg["CamDMC1"]

    Ctrl["LblFooter"].Text := T(
        "Minimize to send to System Tray. Keep default in-game keyboard bindings. Config: dmc_kbm_ahk.ini",
        "Minimiza para ocultar en la bandeja del sistema. Deja teclas por defecto en el juego. Config: dmc_kbm_ahk.ini"
    )

    RefreshCameraValuesOnly()
    RefreshStatusOnly()
}

BuildTrayMenu() {
    global MainGui
    A_TrayMenu.Delete()
    A_TrayMenu.Add(T("Open Window", "Abrir Ventana"), (*) => MainGui.Show())
    A_TrayMenu.Add()
    A_TrayMenu.Add(T("Enable / Pause Mod (F1)", "Activar / Pausar Mod (F1)"), (*) => ToggleModEnabled(true))
    A_TrayMenu.Add(T("Switch Preset DMC5 / Classic (F2)", "Cambiar Estilo DMC5 / Clásico (F2)"), (*) => TogglePreset(true))
    A_TrayMenu.Add(T("Toggle Mouse Camera (F3)", "Activar / Desactivar Cámara Ratón (F3)"), (*) => ToggleMouseCamera(true))
    A_TrayMenu.Add()
    A_TrayMenu.Add(T("Exit", "Salir"), (*) => ExitApp())
    A_TrayMenu.Default := T("Open Window", "Abrir Ventana")
    A_IconTip := "DMC KBM Mod (AHK v2)"
}

RestartAsAdmin(*) {
    if !A_IsAdmin {
        try {
            Run('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '"')
            ExitApp()
        }
    }
}

CleanupOnExit(*) {
    ReleaseAllHeldInputs()
    UnclipCursor()
}
