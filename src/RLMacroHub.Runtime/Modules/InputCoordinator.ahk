class InputCoordinator {
    __New(state, configuration, context, inventory, abilitySelection, gateMacro, autoclicker, backwardsRun, logger) {
        this.State := state
        this.Configuration := configuration
        this.Context := context
        this.Inventory := inventory
        this.AbilitySelection := abilitySelection
        this.GateMacro := gateMacro
        this.Autoclicker := autoclicker
        this.BackwardsRun := backwardsRun
        this.Logger := logger
        this.RegisteredHotkeys := []
        this.RunCancelHotkeyNames := ["$*~v", "$*~g"]
        this.AbilityKeysDown := Map()
        this.ShiftKeysDown := Map()
        this.ShiftObserver := ""
        this.ToggleHotkey := ""
        this.ChatStartCallback := ObjBindMethod(this, "OnChatStart")
        this.ChatEndCallback := ObjBindMethod(this, "OnChatEnd")
        this.EscapeCallback := ObjBindMethod(this, "OnEscape")
        this.InventoryCallback := ObjBindMethod(this, "OnInventoryKey")
        this.LeftDownCallback := ObjBindMethod(this, "OnPhysicalLeftDown")
        this.LeftUpCallback := ObjBindMethod(this, "OnPhysicalLeftUp")
        this.RunCancelCallback := ObjBindMethod(this, "OnRunCancelInput")
        this.MouseRunCancelCallback := ObjBindMethod(this, "OnMouseRunCancelInput", "RButton")
        this.RunResetCallback := ObjBindMethod(this, "OnRunReset")
        this.DashDownCallback := ObjBindMethod(this, "OnDashDown")
        this.DashUpCallback := ObjBindMethod(this, "OnDashUp")
        this.AbilityCallback := ObjBindMethod(this, "OnAbilityKey")
        this.AbilityUpCallback := ObjBindMethod(this, "OnAbilityKeyUp")
        this.ToggleCallback := ObjBindMethod(this, "OnToggle")
    }

    Register() {
        HotIfWinActive RobloxContext.WindowSelector
        this.RegisterOne("~/", this.ChatStartCallback)
        this.RegisterOne("$*Enter", this.ChatEndCallback)
        this.RegisterOne("~Esc", this.EscapeCallback)
        this.RegisterOne("*~SC029", this.InventoryCallback)
        this.RegisterOne("$*~LButton", this.LeftDownCallback)
        this.RegisterOne("$*~LButton Up", this.LeftUpCallback)
        if this.Configuration.BackwardsRun.Enabled
            && this.Configuration.BackwardsRun.Mode = "MultiDirectional" {
            for hotkeyName in this.RunCancelHotkeyNames
                this.RegisterOne(hotkeyName, this.RunCancelCallback)
            this.RegisterOne("$*~RButton", this.MouseRunCancelCallback)
            if this.Configuration.BackwardsRun.ResetHotkey != ""
                this.RegisterOne("$*~" this.Configuration.BackwardsRun.ResetHotkey, this.RunResetCallback)
            ; Q must reach Roblox after the run's W hold is released.
            this.RegisterOne("$*q", this.DashDownCallback)
            this.RegisterOne("$*q Up", this.DashUpCallback)
        }
        for key in RuntimeConfiguration.AbilitySlotKeys {
            this.RegisterOne("*~" key, this.AbilityCallback)
            this.RegisterOne("*~" key " Up", this.AbilityUpCallback)
        }

        this.ToggleHotkey := "$*" this.Configuration.General.ToggleHotkey
        this.RegisterOne(this.ToggleHotkey, this.ToggleCallback)
        HotIfWinActive
        this.StartShiftObserver()
    }

    RegisterOne(hotkeyName, callback) {
        try {
            Hotkey hotkeyName, callback, "On"
            this.RegisteredHotkeys.Push(hotkeyName)
        } catch as error {
            this.Logger.Error("Could not register hotkey '" hotkeyName "': " error.Message)
        }
    }

    Unregister() {
        HotIfWinActive RobloxContext.WindowSelector
        for hotkeyName in this.RegisteredHotkeys {
            try Hotkey hotkeyName, "Off"
        }
        HotIfWinActive
        this.RegisteredHotkeys := []
        this.AbilityKeysDown := Map()
        if IsObject(this.ShiftObserver) {
            this.ShiftObserver.Stop()
            this.ShiftObserver := ""
        }
        this.ShiftKeysDown.Clear()
        this.State.ShiftLockActive := false
        this.GateMacro.CancelCapture()
    }

    StartShiftObserver() {
        try {
            ; Observe only the two Shift keys without replacing any hotkeys or collecting text.
            observer := InputHook("V L0 I1")
            observer.KeyOpt("{All}", "I")
            observer.KeyOpt("{LShift}{RShift}", "N")
            observer.OnKeyDown := ObjBindMethod(this, "OnShiftDown")
            observer.OnKeyUp := ObjBindMethod(this, "OnShiftUp")
            for key in ["LShift", "RShift"]
                this.ShiftKeysDown[GetKeyVK(key)] := GetKeyState(key, "P")
            observer.Start()
            this.ShiftObserver := observer
        } catch as error {
            this.Logger.Error("Shiftlock observer could not start: " error.Message)
        }
    }

    OnShiftDown(_, key, *) {
        if this.ShiftKeysDown.Get(key, false)
            return

        this.ShiftKeysDown[key] := true
        if this.Context.IsActive() && !this.State.TypingPaused
            this.State.ShiftLockActive := !this.State.ShiftLockActive
    }

    OnShiftUp(_, key, *) => this.ShiftKeysDown[key] := false

    OnChatStart(*) {
        this.State.TypingPaused := true
        this.Autoclicker.HardStop()
        this.GateMacro.BeginChatCapture()
    }

    OnChatEnd(*) {
        this.GateMacro.SubmitCapture()
        SendEvent "{Blind}{Enter}"
        if this.State.TypingPaused
            this.State.TypingPaused := false
    }

    OnEscape(*) {
        this.GateMacro.CancelCapture()
        this.State.TypingPaused := false
        this.Autoclicker.HardStop()
    }

    OnInventoryKey(*) {
        this.Inventory.Toggle()
        KeyWait "SC029"
    }

    OnPhysicalLeftDown(*) {
        ; A click can move focus away from chat. Do not let that capture survive
        ; into ordinary gameplay even if Roblox never exposes the focus change.
        this.GateMacro.CancelCapture()
        this.State.TypingPaused := false
        this.OnMouseRunCancelInput("LButton")
        this.State.PhysicalLButtonDown := true
        this.State.LastPhysicalDownTick := A_TickCount
        this.Autoclicker.Start()
    }

    OnPhysicalLeftUp(*) {
        this.State.PhysicalLButtonDown := false
        this.State.LastPhysicalDownTick := 0
        this.Autoclicker.HardStop()
    }

    OnMouseRunCancelInput(source, *) {
        if source = "RButton" && !this.State.ShiftLockActive && this.State.SelectedAbilitySlot = ""
            return

        ; M1 and M2 preserve the run while the ability policy shows HOLD.
        if this.State.AbilityAutoclickEnabled
            this.OnRunCancelInput(source)
    }

    OnRunReset(*) => this.BackwardsRun.ResetRun()

    OnRunCancelInput(source := "cancel") {
        if this.Configuration.BackwardsRun.Enabled
            && this.Configuration.BackwardsRun.Mode = "MultiDirectional" {
            this.State.TraceMovement("run cancel input " source)
            this.BackwardsRun.OnRunCancel()
        }
    }

    OnDashDown(*) {
        Critical "On"
        try {
            movementPrefix := this.BackwardsRun.PrepareDash()
            this.SendDashInput("{Blind}" movementPrefix "{q down}")
        } finally {
            Critical "Off"
        }
    }

    OnDashUp(*) {
        this.SendDashInput("{Blind}{q up}")
    }

    SendDashInput(keys) {
        if IsObject(this.State.MovementTrace)
            this.State.TraceMovement("send " keys " focus=" this.Context.IsActive())
        SendInput keys
    }

    OnAbilityKey(thisHotkey) {
        pressedKey := InputCoordinator.AbilityKeyFromHotkey(thisHotkey)
        if this.AbilityKeysDown.Get(pressedKey, false)
            return

        this.AbilityKeysDown[pressedKey] := true
        if this.State.TypingPaused || this.State.RemapBusy
            return

        this.AbilitySelection.Select(pressedKey)
    }

    OnAbilityKeyUp(thisHotkey) {
        releasedKey := InputCoordinator.AbilityKeyFromHotkey(thisHotkey)
        this.AbilityKeysDown[releasedKey] := false
    }

    static AbilityKeyFromHotkey(hotkeyName) => RegExReplace(
        RegExReplace(hotkeyName, "i)\s+Up$"),
        "^[*~$#!^+<>]+")

    OnToggle(*) {
        this.State.Enabled := !this.State.Enabled
        if !this.State.Enabled {
            this.Autoclicker.HardStop()
            this.Logger.Info("Runtime toggled off.")
            return
        }

        if this.Context.IsActive() && GetKeyState("LButton", "P") {
            this.State.PhysicalLButtonDown := true
            this.State.LastPhysicalDownTick := A_TickCount - this.Configuration.Autoclicker.HoldThresholdMs
        }
        this.Logger.Info("Runtime toggled on.")
    }
}
